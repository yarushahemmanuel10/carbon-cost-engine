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

> **Superseded by entry 17** (5 December 2026): the matrix is now 3.11 and 3.14. The reasoning about testing the oldest and newest supported versions still applies.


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
- **Update (5 December 2026, entry 17):** 3.9 has been dropped, so the original trigger for this pin no longer applies; 3.11 and 3.14 both have Ubuntu 26.04 builds. The pin is kept anyway, for the second reason above: the runner's operating system should change only when this repository changes it.

### 10. Keep the Python 3.9 floor for now, to be revisited

> **Superseded by entry 17** (5 December 2026). Kept here as the record of the earlier decision.


- **Decision:** keep `requires-python = ">=3.9"` and the 3.9 job.
- **Reason:** the code passes on 3.9 (194 tests locally, and CI run #2 on commit `3f9b17e` passed on 3.9 on `ubuntu-24.04`), and a previous commit deliberately added 3.9 support. Changing it is a project decision, not a CI fix.
- **To revisit:** 3.9 reached end-of-life in October 2025 and 3.10 in October 2026, so neither receives security fixes. The likely next step is `requires-python = ">=3.11"` with a 3.11 + 3.14 matrix, which would also allow `ubuntu-latest` again if that is still wanted.

### 11. Pin ruff to one exact version: `ruff==0.17.6`

- **Decision:** `ruff==0.17.6` is listed in `requirements.txt`, and CI installs ruff only from that file. Version 0.17.6 was the newest on PyPI on 3 December 2026.
- **Options considered:** (a) a separate `pip install ruff` step in the workflow (always newest); (b) a minimum version (`ruff>=0.17`); (c) an exact pin in `requirements.txt`.
- **Reason:** linters add and change rules between releases, so an unpinned ruff can fail a build with no change to the code. With (c), a local `pip install -r requirements.txt` and CI run the same ruff. This is the one exact pin in the file; the other dependencies stay as minimum versions (entry 7), and Dependabot (Step 6) can propose ruff upgrades as reviewable pull requests.

### 12. Ruff rules: `E4`, `E7`, `E9`, `F`, listed explicitly

- **Decision:** `[tool.ruff.lint] select = ["E4", "E7", "E9", "F"]` in `pyproject.toml`, with `target-version = "py39"` to match `requires-python`. **Update (entry 17):** now `target-version = "py311"`, to match `requires-python = ">=3.11"`.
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

### 17. Raise the Python floor to 3.11 (supersedes entries 5 and 10)

- **Decision:** `requires-python = ">=3.11"`, ruff `target-version = "py311"`, and a CI matrix of 3.11 and 3.14 (still on `ubuntu-24.04`, entry 9). README updated to match.
- **What the Step 3 audit found (5 December 2026, pip-audit 2.9.0, PyPI vulnerability data):** 13 known vulnerabilities, **all on Python 3.9, none fixable there**, and none on 3.14:
  - In the project's own dependencies: 1. pytest resolves to 8.4.2 on 3.9 (the last version that supports 3.9) and has PYSEC-2026-1845 (also GHSA-6w46-j5rx-g56g, CVE-2025-71176): on UNIX, its `/tmp/pytest-of-{user}` directories let another local user cause a denial of service or possibly gain privileges. Fixed in 9.0.3, which requires Python 3.10 or newer.
  - In pip-audit 2.9.0's own dependencies, had it been pinned in `requirements.txt`: 12 more (filelock 3.19.1 ×4, msgpack 1.1.2 ×2, requests 2.32.5 ×1, urllib3 2.6.3 ×5). Every fixed version requires Python 3.10 or newer (filelock 4.2.1 requires 3.11).
- **Options considered:** (a) keep 3.9 and ignore PYSEC-2026-1845 in the 3.9 audit only, under the policy in entry 20; (b) raise the floor to 3.10; (c) raise it to 3.11.
- **Reason:** the audit showed that supporting 3.9 now means running with known, unfixable vulnerabilities, because the fixes are only published for newer Pythons. Ignoring them would have been defensible for pytest (a test tool only), but it would make the exception the rule. 3.10 was rejected because it also reached end-of-life in October 2026. 3.11 is the oldest version still receiving security fixes.
- **Effect:** installing the package on 3.9 or 3.10 now fails with "requires a different Python". This reverses the earlier "Support Python 3.9" commit. The code itself was not changed.
- **Checked locally after the change:** `pip-audit -r requirements.txt` (pip-audit 2.10.1, also with `--strict`) reported "No known vulnerabilities found" on Python 3.11.18 and 3.14.6. The exact versions audited were the same on both: Flask 3.1.3, Werkzeug 3.1.9, Jinja2 3.1.6, openpyxl 3.1.5, pytest 9.2.0, ruff 0.17.6, plus their dependencies. ruff passed, and all 194 tests passed on both versions.

### 18. Audit on both Python versions in the matrix

- **Decision:** the `audit` job runs `pip-audit -r requirements.txt` on 3.11 and on 3.14.
- **Options considered:** (a) audit once, on the newest Python; (b) audit on every Python in the test matrix.
- **Reason:** `pip-audit -r` asks pip which versions it would install, and pip only picks versions that support the Python running it. With `>=` requirements (entry 7), an older Python can resolve older releases. Entry 17 is the proof: on 3.9, pytest resolved to the vulnerable 8.4.2, while 3.14 resolved to 9.2.0, and an audit on 3.14 alone found nothing. Auditing every version we test is the only way to check what each one would really install.

### 19. pip-audit pinned in a separate `requirements-audit.txt`

- **Decision:** `pip-audit==2.10.1` (the newest release on 5 December 2026) is pinned in `requirements-audit.txt`. Only the `audit` job installs it, and it audits `requirements.txt`.
- **Options considered:** (a) add pip-audit to `requirements.txt`; (b) a separate file; (c) install it unpinned in the workflow.
- **Reason:** with (a), the audit would also check pip-audit's own dependencies, which are not part of the project; on 3.9 that added 12 findings (entry 17). (b) keeps the audit about the project while still pinning one version, the same approach as ruff (entry 11). (c) would let the tool change between runs.
- **Cost:** pip-audit's own dependencies are not audited. They exist only on single-use CI runners, never in the app.
- **Vulnerability data:** pip-audit's default source, the PyPI JSON API, which publishes advisories from the Python Packaging Advisory Database (PYSEC IDs) with their GHSA and CVE aliases. The data is fetched fresh on every run, so a pinned pip-audit still sees new advisories.
- **`--strict`:** the job also fails if a dependency cannot be audited at all (for example, a package that is not on PyPI), rather than silently skipping it.
- **Update (Step 4, entry 28):** `requirements-audit.txt` now also pins `zizmor==1.33.1`, so all audit tools are pinned in one file. The audit job still audits only `requirements.txt`.

### 20. Policy for findings that cannot be fixed

- **Decision:** the audit fails on every known vulnerability by default (pip-audit exits with an error). A finding may be ignored only when no fixed version can be used, and then:
  1. ignore **that one finding**, by ID, with `--ignore-vuln <ID>`, in the job where it occurs; never switch the audit off or ignore a whole package;
  2. record it here, in a new entry: the ID and its aliases, the package and version, why it cannot be fixed, why the risk is acceptable for this project, and a **review date** (no more than three months ahead);
  3. on or before the review date, remove the ignore if a fix can now be used, or renew it with a new date and reason.
- **Current ignores:** none. The entry 17 findings were resolved by raising the floor, so nothing is ignored.
- **Reason:** a blanket ignore hides future vulnerabilities as well as the current one. Ignoring by ID keeps every other finding failing the build, and a review date stops an exception becoming permanent by default.

### 21. The audit covers development tools as well as runtime dependencies

- **Note:** `requirements.txt` lists runtime dependencies (openpyxl, Flask) and development tools (pytest, ruff) together, so the audit checks both. A vulnerability in pytest or ruff fails the build even though they never run inside the app.
- **Reason for accepting this:** development tools run on developers' machines and on CI runners, so their vulnerabilities still matter. If it ever causes noise, the fix is to split the file into runtime and development requirements, not to stop auditing the tools.

### 22. Weekly scheduled run

- **Decision:** a `schedule:` trigger runs the whole workflow every Monday at 06:17 UTC (`cron: "17 6 * * 1"`).
- **Options considered:** (a) push and pull request only; (b) add a weekly schedule; (c) daily.
- **Reason:** new vulnerabilities are published about code that has not changed. Without a schedule, a quiet repository would never be re-audited. Weekly matches the planned Dependabot interval (Step 6). The minute is not 0 because many workflows are scheduled on the hour and GitHub can delay those. The schedule also re-runs lint and tests, which catches a new dependency release breaking the code.
- **Limits:** GitHub only runs scheduled workflows from the default branch, so this starts once the branch is merged into `main`. GitHub also disables scheduled workflows in a public repository after 60 days without repository activity; re-enabling is one click in the Actions tab.

### 23. Two layers of secret protection

- **Decision:** use both GitHub's own secret protection and a gitleaks scan in CI.
- **Layer 1, before a push lands (GitHub settings, managed by the repository owner):** push protection blocks a push that contains a recognised type of secret before it reaches GitHub, and secret scanning alerts on secrets already in the repository. On 5 December 2026 the owner confirmed that account-level push protection was on and was turning on repository-level secret scanning and push protection. These are settings, not files, so they are not visible in this repository.
- **Layer 2, after a push (gitleaks in CI, entries 24 to 27):** scans the full history of every branch on every push, pull request and weekly run, using gitleaks' own rules, and fails the build on a finding.
- **Reason:** neither layer is complete on its own. Push protection only knows GitHub's supported secret types and can be bypassed by the person pushing; gitleaks uses a different, broader rule set, checks history that existed before push protection was turned on, and makes a finding visible as a failed build. Neither can make a secret safe once it has been pushed (entry 27).
- **Local result before adding the job:** gitleaks 8.30.1 found no leaks in all 11 commits (`--log-opts="--all"`) or in the current files (`gitleaks dir`), on 5 December 2026.

### 24. gitleaks command-line tool, pinned by version and SHA-256 checksum

- **Decision:** the `secrets` job downloads the gitleaks 8.30.1 release for Linux x64 and checks it with `sha256sum --check --strict` against a checksum written in the workflow, before running it. A mismatch stops the job.
- **Where the checksum came from:** the value `551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb` was copied once from the official `gitleaks_8.30.1_checksums.txt` file published with the v8.30.1 release on GitHub. It was **not** computed from a downloaded copy of the tool: a checksum computed from a download only proves the file matches itself. The downloaded file was then checked against it (it matched), and a deliberately wrong value was confirmed to fail the check.
- **Options considered:** (a) `gitleaks/gitleaks-action`; (b) the command-line tool, pinned as above.
- **Licence check:** the README of `gitleaks/gitleaks-action` v3.0.0 says a `GITLEAKS_LICENSE` key is only required for organisation accounts, not personal accounts, so no key would have been needed.
- **Reason for (b) anyway:** the Action needs a `GITHUB_TOKEN` with permission to comment on pull requests, which conflicts with the read-only token (entry 2), and it sends the repository name and owner to a licence service. The command-line tool needs no extra permissions or secrets. The checksum pins the binary the same way a commit SHA pins an action, with the same limit: it proves we run the file the publisher listed, not that the publisher's file is safe.
- **Updating:** a new gitleaks version needs both `GITLEAKS_VERSION` and `GITLEAKS_SHA256` changed, with the new checksum copied from that release's checksums file. Dependabot cannot do this.

### 25. Scan the full history of every branch

- **Decision:** check out with `fetch-depth: 0` and run `gitleaks git --log-opts="--all"`, the same scope as the local scan.
- **Options considered:** (a) only the commits being pushed; (b) the history of the branch being tested; (c) every commit on every branch and tag that checkout fetches.
- **Reason:** a secret stays readable in history after the file is changed, and in a public repository every branch is public, not just the one being pushed. (c) costs little here: the 11 commits took about a quarter of a second locally. It was tested on a fresh clone of the GitHub repository, with `origin/main` and `origin/ci-pipeline`, and found no leaks.
- **`--redact`:** findings are printed with the secret value masked, because Actions logs on a public repository are public. Without it, the scan that found a secret would publish it a second time.

### 26. False-positive allowlist: `.gitleaksignore`, one finding at a time

- **Decision:** if gitleaks reports something that is not a secret, it will be ignored only by adding that finding's fingerprint to a `.gitleaksignore` file at the repository root. The file does not exist yet; it is created only when needed.
- **Options considered:** (a) `.gitleaksignore`, which matches one exact finding by its fingerprint (commit, file, rule and line); (b) an allowlist in `.gitleaks.toml`, which can exclude whole paths, rules or regular expressions.
- **Reason:** (a) is the gitleaks version of pip-audit's `--ignore-vuln <ID>` (entry 20): it cannot hide a different, real secret added later. (b) can, because a path or pattern allowlist also matches future content.
- **Rule:** every fingerprint added needs a new entry here giving what was flagged, why it is not a secret, and a review date, following entry 20.

### 27. If a real secret is ever found

- **Decision:** revoke or rotate it first, at the service that issued it; then remove it from the code; only then consider whether to rewrite history.
- **Reason:** in a public repository, anything pushed may already have been copied (by forks, clones, caches, or bots that watch GitHub for keys). Deleting it from the history does not make it safe; revoking it does. Rewriting history is a separate decision for the owner, because it changes every later commit ID.

### 28. Audit the workflow itself with zizmor

- **Decision:** a `workflow-audit` job installs `zizmor==1.33.1` (the newest release on 5 December 2026, pinned in `requirements-audit.txt`) and runs `zizmor .`, which finds and audits the repository's GitHub Actions files. zizmor exits with an error on any finding, so the build fails.
- **What it checks:** security problems in GitHub Actions configuration: for example over-broad token permissions, persisted credentials, actions not pinned to a SHA, template injection (untrusted input placed in a shell command), dangerous triggers, and cache poisoning.
- **Local result (5 December 2026, offline mode):** zizmor 1.33.1 reported no findings with its default settings and one suppressed finding, `concurrency-limits` (low severity, high confidence; visible with the `pedantic` and `auditor` personas). After entry 29 was added, it reported no findings even with the `pedantic` persona.
- **Online mode, with the job's read-only `GITHUB_TOKEN`:** passed as `GH_TOKEN` to that one step only. Online mode adds audits that query GitHub, including `impostor-commit`, which checks that each pinned SHA really belongs to the action's own repository and is not a commit pushed to a fork (a fork's commits can be fetched through the parent repository's name). That covers part of what entry 3 says SHA pinning alone cannot prove. The token cannot change anything, because the workflow's permissions are read-only (entry 2).
- **Not yet tested:** online mode could not be run locally, because the GitHub API cannot be reached from the environment where this was prepared. Its first real run is in CI.
- **Fallback rule:** if the online run fails because of the GitHub API (for example rate limits or authentication errors) rather than a real finding, switch the step to `zizmor --offline .` and record here what failed and why. A real finding is fixed, or handled like entry 20, not avoided by going offline.

### 29. Cancel superseded runs on pull requests only

- **Decision:** a workflow-level `concurrency` group per workflow and branch (`${{ github.workflow }}-${{ github.ref }}`), with `cancel-in-progress` true only for `pull_request` events.
- **Reason:** this fixes zizmor's `concurrency-limits` finding. When a pull request is updated twice quickly, the older run is cancelled, because its result is already out of date. For direct pushes and the weekly schedule, a run that has started is never cancelled, so a dependency audit or secret scan is never cut short part-way. One GitHub rule still applies to them: a group holds at most one running and one waiting run, so if a third run arrives while one is waiting, the waiting one is replaced by the newer one. The newer run checks newer code, so no check is lost.
- **Note:** the group includes `github.ref`, and a pull request's ref (`refs/pull/<n>/merge`) differs from its branch's (`refs/heads/<branch>`), so a push run and the pull request run for the same commit do not cancel each other.

### 30. Serve the app with gunicorn in the container

- **Decision:** the image runs the app with gunicorn, a production WSGI server, using the existing `create_app()` factory: `gunicorn ... "carbon_cost.app:create_app('/data/carbon_cost.db')"`. `gunicorn==27.0.1` (the newest release on 5 December 2026; it requires Python 3.10 or newer and has no required dependencies) is pinned exactly in `requirements.txt` under `# Runtime`.
- **Options considered:** (a) add a `--host` option to `carbon_cost/app/__main__.py`, which hard-codes `127.0.0.1`, and keep Flask's development server; (b) gunicorn; (c) `flask run --host 0.0.0.0`.
- **Reason:** Flask's documentation says its built-in server is for development, not production. (b) needs no change to application code, because gunicorn calls the existing factory with the database path. Pinning it in `requirements.txt` means pip-audit checks it on every run, and Dependabot (Step 6) can propose upgrades. Local use is unchanged: `python -m carbon_cost.app` still runs the development server on `127.0.0.1`.
- **Checked:** pip-audit reported no known vulnerabilities on Python 3.11 and 3.14 with gunicorn added, and all 194 tests passed on both.

### 31. One gunicorn worker process with four threads

- **Decision:** `--workers 1 --threads 4`.
- **Reason 1, `SECRET_KEY`:** `create_app()` sets `SECRET_KEY=secrets.token_hex(16)`, a new random key each time it runs. Each gunicorn worker is a separate process that calls `create_app()` itself, so with several workers each one would have a different key. Flask signs its session cookie (used for the flash messages after an upload or a what-if) with that key, so a cookie signed by one worker would be rejected by another, and messages would disappear at random. One process means one key. (A restart still creates a new key, which only loses any pending messages.)
- **Reason 2, SQLite:** the database is a single SQLite file. SQLite allows many readers but only one writer at a time, and writers in different processes wait on a file lock. One process with threads keeps all writes in one place; each request still opens its own connection, so the threads do not share one.
- **Reason for threads:** four threads let the one process answer several requests at once (for example, a slow export alongside page loads).
- **To revisit:** more than one worker would need a fixed `SECRET_KEY` supplied at run time (an environment variable, never baked into the image) and a database that handles concurrent writers.

### 32. Base image: `python:3.14-slim`, pinned by tag for now

- **Decision:** `FROM python:3.14-slim`, the official Python image on Debian, without compilers or documentation.
- **Why 3.14:** it is the newest Python release, so it has the longest remaining security support (the CPython project supports each release for five years, to October 2030 for 3.14). It is also one of the two versions the CI tests and audits on every run (entries 17 and 18), and the version the lint and zizmor jobs use.
- **Why slim:** fewer packages means fewer components that can have vulnerabilities, and a smaller download. The app needs no compiler: every dependency installs as a pre-built wheel.
- **Known gap, a moving label:** `python:3.14-slim` is a tag, and the image behind it is rebuilt regularly (for new Python patch releases and Debian security updates). Like an action tag or `ubuntu-latest` (entries 3 and 9), the build can change with no commit here. The fix is to pin by digest (`python:3.14-slim@sha256:...`), but the digest could not be looked up where this was prepared: pulling from Docker Hub was refused. The digest can be read with `docker buildx imagetools inspect python:3.14-slim`; once it is pinned, Dependabot's Docker support (Step 6) can keep it current with reviewable pull requests.
- **Trade-off of pinning:** a pinned digest stops receiving Debian and Python security fixes until it is updated, so a digest pin needs Dependabot (or another update routine) to be safe.

### 33. What goes into the image, and the check that enforces it

- **Decision:** the image contains the installed app and its runtime dependencies only: no tests, no development tools, no database, no ICE data, no secrets.
- **How:**
  - `requirements.txt` is used as a pip **constraints** file: `pip install --constraint requirements.txt . gunicorn`. A constraints file only fixes versions of packages that something else asks for, so gunicorn gets its pinned version while pytest and ruff, which nothing asks for, are never installed. `requirements.txt` remains the single place where versions are set.
  - The source code is copied to `/build`, installed, and deleted in the same step.
  - `.dockerignore` is **default deny**: it excludes everything (`*`), then allows only `pyproject.toml`, `README.md`, `LICENSE`, `requirements.txt` and `carbon_cost/`, then excludes again `data/raw/`, `data/staging/`, `db/`, `exports/`, `*.xlsx`, `*.xls`, `*.db`, `*.sqlite`, `*.sqlite3`, `.env*` and Python caches, anywhere. A default-deny list means a new file is left out unless someone deliberately allows it. This matters most on a developer's own machine, where the licensed ICE file does exist in `data/raw/`.
  - **CI check:** after building, the `docker` job lists every file in the image (`docker create` then `docker export | tar -t`) and fails if any path ends in `.xlsx`, `.xls` or `.db` (case-insensitive) or contains `data/raw/`.
- **Tested before committing:** `.dockerignore` was checked by building a test image `FROM scratch` (no download needed) from a copy of the repository containing planted files (`data/raw/ICE_DB.xlsx`, `db/carbon_cost.db`, `exports/out.xlsx`, `carbon_cost/stray.db`, `carbon_cost/stray.xls`, `carbon_cost/.env`, `.env.local`, `secret.env`). None reached the image. With `.dockerignore` removed, the same content check listed all six data files and exited with an error; on the clean image it passed.
- **Possible false positive:** the check also scans the base image's own files. If Debian or Python ever ship a file ending in `.db`, the check will fail and list it; the response is to look at the file and narrow the check by path, with the reason recorded here, not to delete the check.

### 34. Run as a non-root user, with the database supplied at run time

- **Decision:** the image creates a system user `app` (user and group ID 10001, no home folder, no login shell) and switches to it with `USER 10001:10001`. The database lives in `/data`, owned by that user, and is supplied when the container runs (for example, as a volume containing a database built with the README's ingestion steps).
- **Reason:** if the app were compromised, a non-root process cannot install software, change system files, or easily escape the container. The numeric `USER` lets a platform confirm the user is not root without looking up a name; hadolint 2.15.1 flagged the named form (`USER app`) as DL3066 ("Non-numeric user-id may not be resolvable by host system"), and the numeric form cleared it. (hadolint was run once locally as a reading aid; its download could not be checked against a published checksum, so it is not part of CI.)
- **`--no-control-socket`:** gunicorn 27 opens a control socket for administration in the user's home folder by default. The `app` user has no home folder, and the container does not need an admin interface, so it is switched off. Without this, a local rehearsal showed gunicorn creating `~/.gunicorn/gunicorn.ctl`.
- **Rehearsed before committing:** because the base image could not be pulled locally, the image's steps were rehearsed outside Docker: the same `pip install --constraint` command installed only the runtime packages (no pytest or ruff); the source folder was deleted; an empty database was created with `python -m carbon_cost.db`; and gunicorn, run as an unprivileged user with no home folder and the same arguments, answered `GET /` with HTTP 200 and the page title `Carbon-Cost Engine`.

### 35. Smoke test design

- **Decision:** the `docker` job creates an empty database (schema and NRM1 elements only, no ICE data) in a Docker volume with `python -m carbon_cost.db /data/carbon_cost.db`, starts the container with the port published on `127.0.0.1` only, waits up to 30 seconds for `GET /` to succeed, then requires HTTP 200, the exact title `<title>Carbon-Cost Engine</title>`, and a non-zero user ID inside the container. The container's log is printed and the container removed whether the test passed or failed.
- **Reason:** without a database every page returns 500 (checked locally: 500 with no database, 200 with an empty one), and the ICE data must never be used in CI (licence). An empty database proves the image starts, gunicorn serves the app, templates load, and the app can open SQLite, without any licensed data. Inside the container gunicorn listens on `0.0.0.0` (all of the container's network interfaces, which is required for the published port to reach it); publishing on `127.0.0.1` keeps it off the runner's external network.

### 36. Image vulnerability scanning: deferred

- **Decision:** do not add an image scanner in Step 5. Planned tool, when added: **Grype** (Anchore), run as a command-line tool downloaded and verified by version and SHA-256 from its release checksums file, the same pattern as gitleaks (entry 24), so no extra action or token is needed.
- **Reason for deferring:** pip-audit already covers the Python packages. An image scanner adds the operating-system packages of the Debian base image, which nearly always include known vulnerabilities with no fixed version available yet. Choosing a failure threshold (for example, fail only on high or critical findings that have a fix) needs the real numbers from this image, and the image could not be built where this was prepared. Adding a scanner with a guessed threshold would either fail on every run or be set so loose it means nothing.
- **When:** after the first green `docker` job, scan the built image once, report every finding, then decide the threshold and any ignores under entry 20.

### 37. The image is built and tested, never published

- **Decision:** CI builds and runs the image on the runner only. There is no registry login and no push, and the workflow's token stays read-only (entry 2).
- **Reason:** publishing images is outside the scope of this pipeline (no deployment). A publish step would need write permissions and registry credentials, which would be a separate decision.

### 38. Dependabot version updates: three ecosystems, weekly

- **Decision:** `.github/dependabot.yml` checks three ecosystems every Monday at 05:47 UK time (`timezone: "Europe/London"`):
  - `pip`, directory `/`: `requirements.txt` and `requirements-audit.txt` (gunicorn, ruff, pip-audit and zizmor are exact pins);
  - `github-actions`: the actions in `.github/workflows/`, which are pinned by commit SHA with the release tag as a comment (entry 3). Dependabot updates the SHA and the comment together;
  - `docker`: the base image in the `Dockerfile` (entry 41).
- **Reason:** pinning everything (entries 3, 11, 19, 24, 30) makes builds repeatable, but pins go stale and stop receiving fixes. Dependabot turns each update into a pull request that runs the full CI pipeline before anyone merges it, so updates are reviewed rather than silent.
- **Timing:** weekly matches the scheduled CI run (entry 22). 05:47 UK time is before the 06:17 UTC CI run in both winter (UTC) and summer (UTC+1), so new pull requests are already open when the weekly audit runs. The minute avoids the top of the hour, as in entry 22.
- **To confirm after merging:** Dependabot only reads this file from the default branch, so nothing happens until Step 7's merge. It is expected to find `requirements-audit.txt` as well as `requirements.txt`; its first run (Insights → Dependency graph → Dependabot) will show which files it read.
- **Validated before committing:** the file passed check-jsonschema 0.40.0 against its bundled Dependabot schema (from the SchemaStore project, not published by GitHub); a deliberately misspelt key was rejected. zizmor 1.33.1 audited it with no findings, including the `pedantic` persona.

### 39. Cooldown of 7 days for version updates

- **Decision:** `cooldown: default-days: 7` on every ecosystem: Dependabot waits until a release is 7 days old before proposing it.
- **Reason:** in several supply-chain attacks a malicious version of a real package was published and then found and removed within days. A cooldown means a version is only proposed after that window, when it is more likely that a bad release has been noticed. 7 days is a common choice and the threshold some security checkers use.
- **What GitHub's documentation says (checked 5 December 2026):** cooldown is "only available for *version* updates, not *security* updates", so a fix for a known vulnerability is not delayed. Values must be between 1 and 90 days. If `default-days` is not set, Dependabot now applies a default of 3 days; setting it makes the value explicit.
- **Trade-off:** routine updates arrive at least a week late. Security updates are unaffected (above), and the weekly pip-audit run (entry 22) still reports new vulnerabilities in the meantime.

### 40. pip: `versioning-strategy: increase-if-necessary`

- **Decision:** for pip, Dependabot leaves a requirement unchanged if it already allows the new release, and only changes it when it does not.
- **Effect:** exact pins (`==`: gunicorn, ruff, pip-audit, zizmor) get a pull request for every new release that passes the cooldown. Minimum versions (`>=`: openpyxl, Flask, pytest) normally get none, because a new release already satisfies them; CI installs the newest each run anyway (entry 7), and the weekly scheduled run tests them.
- **Options considered:** `auto` (GitHub's documentation says that for an application it raises the minimum version on each release), `increase`, `widen`, and `increase-if-necessary`.
- **Reason:** with `auto` or `increase`, every Flask or openpyxl release would open a pull request that only raises a `>=` number, without changing what is installed. That is noise, and noise trains people to merge without reading. The exact pins are the ones where an update changes behaviour, so they are the ones that get pull requests.

### 41. Docker: ignore new Python minor and major versions

- **Decision:** the `docker` entry ignores `version-update:semver-minor` and `version-update:semver-major` for the `python` image.
- **Reason:** with the image pinned by tag only (`python:3.14-slim`, entry 32), Dependabot's only possible update is a newer tag such as `3.15-slim`. That changes the Python version the app runs on, which affects the CI matrix, `requires-python` and the audit (entries 17 and 18), so it is a project decision, not a routine bump.
- **Effect today:** this entry proposes nothing until the base image is pinned by digest. Once it is (`python:3.14-slim@sha256:...`), Dependabot can propose new digests for the same tag, which is how Debian and Python patch fixes would reach the image (the trade-off in entry 32).

### 42. Grouping and pull request limits

- **Decision:** in each of the pip and Actions ecosystems, minor and patch version updates are grouped into one pull request (`applies-to: version-updates`, `update-types: minor, patch`); major updates are not grouped, so each gets its own pull request. `open-pull-requests-limit` is set explicitly: pip 5, github-actions 3, docker 2.
- **Reason for grouping:** one weekly pull request per ecosystem is easier to review than one per package, and a major update, which is the kind most likely to break something, is never hidden inside a bundle.
- **Reason for the limits:** GitHub's default is 5 open version-update pull requests per ecosystem. The numbers are set explicitly, and scaled to how many pinned items each ecosystem has: pip has four exact pins plus the minimum-version packages; Actions has two actions (checkout and setup-python); Docker has one image. When a limit is reached, Dependabot waits until pull requests are merged or closed. According to GitHub's documentation the limit covers version updates only; security updates have a separate, fixed limit of 10.

### 43. Workflows on Dependabot pull requests get a read-only token and no secrets

- **What GitHub's documentation says (checked 5 December 2026):** workflow runs triggered by Dependabot on `pull_request` and `push` events "receive a read-only `GITHUB_TOKEN` and do not have access to any secrets that are normally available"; "the only secrets available to the workflow are Dependabot secrets". A manual re-run "will run with the same privileges as before", whoever starts it.
- **Effect on this pipeline:** none. Every job already uses a read-only token (entry 2) and no stored secrets: zizmor's `GH_TOKEN` is the job's own `GITHUB_TOKEN`, which is still issued (read-only). So Dependabot pull requests run every check, exactly as other pushes do.
- **Rule:** never switch a workflow to the `pull_request_target` trigger, or add secrets as Dependabot secrets, to give Dependabot pull requests more access. `pull_request_target` runs with the base repository's permissions, which is a well-known way for untrusted pull-request code to gain write access, and zizmor flags it.

### 44. What Dependabot does not update, and repository settings

- **Updated by hand:** the gitleaks version and SHA-256 in `ci.yml` (entry 24), because Dependabot does not track downloaded binaries; the Python versions in the CI matrix and `requires-python` (entries 17 and 41); the runner image `ubuntu-24.04` (entry 9); and the base image digest, once pinned (entry 32), is the only Docker item Dependabot will maintain.
- **Repository settings, managed by the owner:** this file controls version updates only. Dependabot **alerts** (notices about known-vulnerable dependencies) and Dependabot **security updates** (automatic pull requests that fix them) are separate settings. The owner plans to turn both on in this repository's settings after the merge. Security updates are not delayed by the cooldown (entry 39) and have their own limit (entry 42).

### 45. Manual runs with `workflow_dispatch`

- **Decision:** add `workflow_dispatch:` to the triggers, which adds a "Run workflow" button to the workflow's page in the Actions tab.
- **Reason:** to re-run every check on demand without pushing a commit: for example, to audit again straight after a new vulnerability is announced, to check the weekly schedule's jobs after a pause (entry 22), or to test the workflow after changing a repository setting.
- **Security:** the trigger takes no inputs, so there is no user-supplied text that could reach a shell command (the template-injection risk zizmor looks for). Only people with write access to the repository can start a manual run, and it runs with the same read-only token as every other run (entry 2). Manual runs are never cancelled by newer ones (entry 29 cancels pull request runs only).
- **Checked:** actionlint found no issues, and zizmor 1.33.1 (offline) reported no findings with the default, `pedantic` and `auditor` personas.

### 46. README: what CI checks, how to run the checks, how to run the image

- **Decision:** the README gets a CI status badge, a "Continuous integration" section listing every job and what it does not check, a "Run the checks locally" block, and a "Run with Docker" block.
- **Badge:** it shows the latest result for the `main` branch, so it shows no status until the workflow exists on `main`.
- **Local checks:** `pip install -r requirements.txt -r requirements-audit.txt`, then `ruff check .`, `pytest`, `pip-audit -r requirements.txt --strict` and `zizmor --offline .`: the same tools at the same pinned versions as CI. The block was run exactly as written in a fresh Python 3.14 environment before committing: ruff passed, 194 tests passed, pip-audit found no known vulnerabilities, and zizmor found nothing.
- **Docker:** states that the image contains no ICE data and no database, and that each user must build their own database from their own licensed copy (the licence forbids redistribution). Two ways to run it are given: with the user's own database (`--volume "$PWD/db:/data"`), or with an empty schema-only database in a Docker volume, the same as the CI smoke test.
- **`--user "$(id -u):$(id -g)"` for the user's own database:** the image's default user (10001, entry 34) usually cannot write to a folder on the host that belongs to someone else, and the app needs to write (importing projects, running assessments; SQLite also writes a journal file next to the database). Running as the host user keeps the container non-root while letting it write to the user's own folder.
- **Not tested before committing:** the Docker commands could not be run where this was prepared, because the base image cannot be pulled there (entry 32). The empty-database variant matches what the CI `docker` job runs successfully; the bind-mount variant with `--user` has not been run.

### 47. Merge the pull request with a merge commit

- **Decision:** merge `ci-pipeline` into `main` with "Create a merge commit", not "Squash and merge" or "Rebase and merge".
- **Reason:** entries in this file cite specific commits (for example `3cf949e` in entry 9 and `3f9b17e` in entry 10). Squashing or rebasing creates new commits with different IDs, so those references would no longer point at anything on `main`. A merge commit keeps the original commits, and the step-by-step history, on `main`.

### 48. Protect `main` with a ruleset (repository setting, applied by the owner)

- **Decision:** a branch ruleset on `main` that requires a pull request (with **no** required approvals, because there is one maintainer and GitHub does not let authors approve their own pull requests), requires all eight CI checks to pass, and blocks force pushes.
- **Required checks, by name:** `Lint (ruff)`, `Tests (Python 3.11)`, `Tests (Python 3.14)`, `Audit dependencies (Python 3.11)`, `Audit dependencies (Python 3.14)`, `Secret scan (gitleaks)`, `Audit workflows (zizmor)`, `Docker build and smoke test`.
- **Reason:** without it the pipeline only reports problems; it cannot stop a failing change reaching `main`. Requiring a pull request makes every change go through CI first. Blocking force pushes stops history on `main` being rewritten, which would also break the commit references in entry 47.
- **Not chosen:** "Require linear history", because it would forbid the merge commit in entry 47.
- **Maintenance rule:** required checks are matched by the job's displayed name. Renaming a job, or changing a matrix value (which changes names such as `Tests (Python 3.11)`), means the old required check never reports, and merges are blocked until the ruleset is updated to the new name. Any change to a job `name` or the matrix must include updating the ruleset.
