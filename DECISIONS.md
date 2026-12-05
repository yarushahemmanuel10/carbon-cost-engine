# Decisions

Design choices for this repository, each with the options considered and the reason.

## CI pipeline

### 1. Run CI on every push and every pull request

- **Decision:** the workflow triggers on `push` (any branch) and `pull_request`.
- **Options considered:** (a) push to `main` only; (b) pull requests only; (c) every push and every pull request.
- **Reason:** (c) gives feedback on feature branches before a pull request exists, and checks the merge result once one does. The suite takes seconds, so running it twice for a pull request costs little.

### 2. Least-privilege token: `permissions: contents: read`

- **Decision:** set `permissions: contents: read` at the top level of the workflow.
- **Options considered:** (a) leave the default token permissions, which can include write access depending on repository settings; (b) read-only at the top level, widening per job only if a later job needs it.
- **Reason:** the jobs only read code. If a step or a third-party action were compromised, a read-only token limits what it could do to the repository.

### 3. Pin actions to full commit SHAs, with the release tag as a comment

- **Decision:** `actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1` and `actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0`. These were the latest release tags on 3 December 2026; the SHAs were read from `git ls-remote --tags` and confirmed to be commit objects.
- **Options considered:** (a) a major tag such as `@v7` (moves with every release); (b) an exact tag such as `@v7.0.1`; (c) the full commit SHA.
- **Reason:** a tag, even an exact one, can be moved to point at different code by anyone who controls the action's repository. A commit SHA cannot be changed, so the workflow runs exactly the code that was reviewed. The tag comment keeps it readable, and Dependabot (Step 6) can update SHA pins and their comments together.

### 4. `persist-credentials: false` on checkout

- **Decision:** the checkout step sets `persist-credentials: false`.
- **Options considered:** (a) the default (`true`), which writes the job's GitHub token into the local git config so later steps can run `git push`; (b) `false`.
- **Reason:** no step needs to push. With the default, any later step (including test code or a dependency's install script) could read the token from `.git/config`. Turning it off removes that exposure.

### 5. Python matrix: 3.9 and 3.14

- **Decision:** test on Python 3.9 and 3.14, with `fail-fast: false` so one failing version does not cancel the other.
- **Options considered:** (a) one version only; (b) every version from 3.9 to 3.14; (c) the oldest supported and the newest.
- **Reason:** `pyproject.toml` declares `requires-python = ">=3.9"`, so 3.9 proves that claim and 3.14 proves the code works on the current release. The versions in between are very likely to pass if both ends do, so (c) gives most of the confidence at a third of the cost of (b).
- **Note:** Python 3.9 reached end-of-life in October 2025 and no longer receives security fixes. It is kept only to prove `requires-python`. A future decision should be to raise `requires-python` and drop 3.9 from the matrix.
- **Checked locally:** 194 tests passed on 3.9.25, 3.13.18 and 3.14.6 before this workflow was written.

### 6. Install from `requirements.txt`, cache pip downloads

- **Decision:** `pip install -r requirements.txt`, with `actions/setup-python`'s `cache: pip` keyed on `requirements.txt`.
- **Options considered:** (a) `pip install -r requirements.txt`; (b) `pip install .[dev]` from `pyproject.toml`.
- **Reason:** (a) is the install route that was tested locally. (b) would also test packaging, but the tests import the package from the source folder (`pythonpath = ["."]`), so it adds little for now. The cache saves download time; it does not change which versions are installed.

### 7. `requirements.txt` uses minimum versions, not exact pins

- **Decision:** keep the current form (`openpyxl>=3.1`, `flask>=3.0`, `pytest>=8`) for now, and record its effect.
- **Options considered:** (a) minimum versions (`>=`); (b) exact pins (`==`) for direct dependencies; (c) a full lock file with every transitive dependency pinned and hashed (for example `pip-compile --generate-hashes`).
- **What this means for reproducibility:** with (a), each CI run installs the newest versions available on that day, including transitive packages such as Werkzeug and Jinja2. Two runs of the same commit on different days can install different code, so a run can fail (or pass) because of a dependency release rather than a change in this repository. It does have an upside: CI finds incompatibilities with new releases early.
- **Reason for keeping it now:** it is a small learning prototype, and Step 3 (pip-audit) and Step 6 (Dependabot) are still to come. Whether to move to (c) is a decision to revisit at Step 3.

### 8. Housekeeping: `flask` moved under `# Runtime` in `requirements.txt`

- **Decision:** move `flask>=3.0` from the `# Tests` group to `# Runtime`.
- **Reason:** the web app needs Flask to run, and `pyproject.toml` already lists it as a runtime dependency. Only the comment grouping changed; the installed packages are the same.

### 9. Pin the runner to `ubuntu-24.04` instead of `ubuntu-latest`

- **Decision:** every job uses `runs-on: ubuntu-24.04`.
- **What happened:** the first CI run (run #1, commit `3cf949e`, 5 December 2026) passed on Python 3.14 but failed on 3.9 before any test ran: *"The version '3.9' with architecture 'x64' was not found for Ubuntu 26.04."* `ubuntu-latest` had moved to Ubuntu 26.04. `actions/setup-python` installs pre-built Pythons listed in GitHub's `actions/python-versions` manifest, and on 5 December 2026 that manifest had 3.9 builds (latest 3.9.25) for Ubuntu 22.04 and 24.04 only, not 26.04. 3.10, 3.11 and 3.14 had 26.04 builds.
- **Options considered:** (a) pin every job to `ubuntu-24.04`; (b) use `ubuntu-24.04` for 3.9 only and keep `ubuntu-latest` for 3.14; (c) drop 3.9 and raise `requires-python`.
- **Reason:** (a) keeps the 3.9 check (entry 10) with a one-line change, and it removes a second moving label: like an action tag, `ubuntu-latest` can change under the workflow without any commit in this repository. (b) tests the newest OS too, but makes the matrix harder to read. (c) changes the project's stated support, not just CI.
- **Cost:** GitHub will retire the 24.04 runner image at some point; this line will need updating then. Dependabot does not update `runs-on`.

### 10. Keep the Python 3.9 floor for now, to be revisited

- **Decision:** keep `requires-python = ">=3.9"` and the 3.9 job.
- **Reason:** the code passes on 3.9 locally (194 tests; the CI run with entry 9 in place is still to be checked), and a previous commit deliberately added 3.9 support. Changing it is a project decision, not a CI fix.
- **To revisit:** 3.9 reached end-of-life in October 2025 and 3.10 in October 2026, so neither receives security fixes. The likely next step is `requires-python = ">=3.11"` with a 3.11 + 3.14 matrix, which would also allow `ubuntu-latest` again if that is still wanted.

### 11. Pin ruff to one exact version: `ruff==0.17.6`

- **Decision:** `ruff==0.17.6` is listed in `requirements.txt`, and CI installs ruff only from that file. Version 0.17.6 was the newest on PyPI on 3 December 2026.
- **Options considered:** (a) a separate `pip install ruff` step in the workflow (always newest); (b) a minimum version (`ruff>=0.17`); (c) an exact pin in `requirements.txt`.
- **Reason:** linters add and change rules between releases, so an unpinned ruff can fail a build with no change to the code. With (c), a local `pip install -r requirements.txt` and CI run the same ruff. This is the one exact pin in the file; the other dependencies stay as minimum versions (entry 7), and Dependabot (Step 6) can propose ruff upgrades as reviewable pull requests.

### 12. Ruff rules: `E4`, `E7`, `E9`, `F`, listed explicitly

- **Decision:** `[tool.ruff.lint] select = ["E4", "E7", "E9", "F"]` in `pyproject.toml`, with `target-version = "py39"` to match `requires-python`.
- **What was measured (ruff 0.17.6, 3 December 2026):** with no configuration, ruff 0.17.6's default rule set (about 40 rule families) reported 40 issues across 13 rules. With `E` and `F`: 841 issues, of which 832 were E501 (line too long at 88 characters) and 9 were E741 (variable named `l`). `F` (pyflakes) alone: 0 issues.
- **Options considered:** (a) ruff's defaults; (b) all of `E` and `F`; (c) `E4`, `E7`, `E9`, `F`: syntax errors, import and statement problems, and pyflakes checks such as undefined names and unused imports.
- **Reason:** (c) catches real bugs without hundreds of style-only failures. Listing the rules, rather than relying on defaults, means a ruff upgrade cannot silently change what the build enforces.

### 13. Line length (E501) not enforced, for now

- **Decision:** leave E501 out of the selected rules.
- **What was measured:** 832 lines over 88 characters, 145 over 120, 33 over 130, 3 over 140; the longest is 155 characters, in `carbon_cost/charts.py`.
- **To revisit:** a later step could enable E501 with `line-length = 120` and fix the 145 long lines, or adopt the formatter (entry 15).

### 14. Fix E741 by renaming, not ignoring

- **Decision:** rename the 9 variables named `l` to names that say what they hold, rather than adding `ignore = ["E741"]`.
- **Renames:** `carbon_cost/app/__init__.py` (1), `carbon_cost/engine.py` (4) and `tests/test_engine.py` (2): `l` → `line` (each loops over assessment carbon lines); `carbon_cost/sensitivity.py` (2, in one expression): `l` → `carbon_line` and `cost_line`, because one loop is over carbon lines and the other over cost lines.
- **Reason:** `l` is easily misread as `1` or `I`. Every `l` was a loop variable inside a single comprehension or generator expression, so each rename is local to one line and cannot change behaviour. All 194 tests passed afterwards on Python 3.9.25, 3.13.18 and 3.14.6.

### 15. Formatter not enforced, for now

- **Decision:** CI runs `ruff check` only, not `ruff format`.
- **Reason:** running the formatter would rewrite much of the code base in one commit, which would bury real changes in the history and is a bigger change than adding CI. It can be adopted later in a single, separate commit.

### 16. Lint in its own job, on one Python version

- **Decision:** a separate `lint` job runs `ruff check .` on Python 3.14; the `test` job runs pytest on 3.9 and 3.14.
- **Options considered:** (a) a ruff step inside the test job (runs twice, once per Python version); (b) a separate job.
- **Reason:** ruff's result does not depend on the Python version running it (its target is set by `target-version`), so running it twice adds nothing. A separate job also shows a lint failure and a test failure as different red crosses, and both jobs run in parallel.
