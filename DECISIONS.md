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
