# Learning notes

Plain-English explanations of the files added for continuous integration (CI), so each line can be explained in an interview. The reasons behind each choice are in `DECISIONS.md`.

## `.github/workflows/ci.yml`

GitHub Actions reads every YAML file in `.github/workflows/`. Each file is a **workflow**: a set of **jobs**, each made of **steps**, run on a fresh virtual machine (a **runner**) that is thrown away afterwards. Jobs run in parallel unless one is told to wait for another.

```yaml
name: CI
```
The workflow's display name in the Actions tab and on the status badge.

```yaml
on:
  push:
  pull_request:
  schedule:
    - cron: "17 6 * * 1" # every Monday at 06:17 UTC
```
The **triggers**. `push` runs the workflow whenever commits are pushed to any branch. `pull_request` runs it when a pull request is opened or updated, testing the code as it would look after merging. Leaving each one empty means "no filters".

`schedule` runs the workflow on a timer, with no push needed. The timer is a **cron expression**: five fields, read left to right as minute, hour, day of the month, month, and day of the week. `17 6 * * 1` means minute 17, hour 6, any day of the month, any month, Monday (Sunday is 0), so 06:17 every Monday. GitHub uses UTC, which is the same as UK time in winter and an hour behind it in summer.

**Why run on a schedule?** The code may not change for weeks, but new vulnerabilities are published every day about packages it already uses. Without a schedule, a quiet repository would never be re-checked, and the green tick from the last push would stay green while being out of date. The weekly run repeats every job, so it also catches a new release of a dependency that breaks lint or the tests. The minute is 17 rather than 0 because many workflows are scheduled on the hour, and GitHub can delay those when it is busy. Two limits: scheduled runs only happen on the default branch (`main`), so this starts once the branch is merged; and GitHub pauses scheduled workflows in public repositories after 60 days with no activity in the repository.

```yaml
permissions:
  contents: read
```
Every run gets a temporary `GITHUB_TOKEN` that can act on this repository. This line limits it to reading the code and nothing else: no pushing, no editing issues or releases. This is the **principle of least privilege**: if anything in the run were compromised, the token could not be used to change the repository. Set at the top level, it applies to every job.

### The `lint` job

```yaml
jobs:
  lint:
    name: Lint (ruff)
    runs-on: ubuntu-24.04
```
A job with the ID `lint`. `name` is what appears in the GitHub interface. `runs-on` chooses the runner's operating system: GitHub-hosted Ubuntu 24.04.

**Why `ubuntu-24.04` and not `ubuntu-latest`?** It is the same moving-label problem as action tags (see "Why a long SHA" below). `ubuntu-latest` is a label that GitHub moves to newer Ubuntu releases over time, so the operating system can change with no commit in this repository. That is exactly what broke the first CI run: `ubuntu-latest` had moved to Ubuntu 26.04, GitHub has no ready-built Python 3.9 for 26.04, and the 3.9 job failed before any test ran, while the code itself was fine. (3.9 was later dropped for a different reason, in Step 3, but the pin stays: the operating system should change only when this repository changes it.) Naming the version (`ubuntu-24.04`) means the environment only changes when we change this line. The trade-off: GitHub will eventually retire 24.04 runners, and the line must then be updated by hand.

```yaml
    steps:
      - name: Check out the code
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
```
The runner starts empty, so the first step downloads this repository at the commit being tested. `uses:` runs a published **action** (reusable code from another repository), here GitHub's official checkout action. `with:` passes inputs to it.

**Why a long SHA instead of `@v7`?** An action is referenced by a git ref in its own repository. A tag like `v7` or even `v7.0.1` is just a movable label: whoever controls `actions/checkout` (or an attacker who takes it over) can point it at different code, and every workflow using that tag would run the new code without any change on our side. This happened in a real supply-chain attack on the `tj-actions/changed-files` action in March 2025, where existing tags were repointed to code that leaked secrets from CI logs. A full 40-character commit SHA identifies one exact snapshot of code and cannot be changed. The `# v7.0.1` comment is for humans, and Dependabot updates the SHA and the comment together.

**What SHA pinning does not prove.** Pinning protects against *future* tag moves: from now on, the workflow runs this exact code whatever happens to the tag. It cannot prove that the tag was never moved *before* we copied the SHA. If `v7.0.1` had already been repointed to malicious code on the day we looked it up, we would have pinned the malicious commit. Pinning freezes what we reviewed; it does not review it for us. Reducing that risk means using actions from trusted publishers (both of these are GitHub's own), checking that a tag's commit matches the release, and keeping Dependabot updates reviewable.

**Why `persist-credentials: false`?** By default the checkout action saves the job's `GITHUB_TOKEN` into the cloned repository's `.git/config`, so that later steps can run `git push`. Nothing in this workflow pushes, but every later step (installing packages, running tests) could read that file, and so could any code a dependency runs during installation. Setting this to `false` means the token is never written to disk. Combined with `contents: read`, the token is both weak and hard to reach.

```yaml
      - name: Set up Python
        uses: actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0
        with:
          python-version: "3.14"
          cache: pip
          cache-dependency-path: requirements.txt
```
Installs Python 3.14 and puts it on the `PATH`, pinned by SHA for the same reason as checkout. The version is quoted because YAML would otherwise read it as a number (and `3.10` would become `3.1`). `cache: pip` saves pip's download cache between runs, so packages are not downloaded from PyPI every time. `cache-dependency-path` says which file the cache key is based on: when `requirements.txt` changes, a new cache is built. The cache only speeds up downloads; pip still decides which versions to install.

```yaml
      - name: Install dependencies
        run: pip install -r requirements.txt
```
`run:` executes a shell command on the runner. This installs everything in `requirements.txt`, including the pinned `ruff==0.17.6`, so CI uses exactly the ruff version you get locally from the same file.

```yaml
      - name: Run ruff
        run: ruff check .
```
**ruff** is a **linter**: it reads the code without running it and reports likely mistakes. `.` means "this folder and everything under it". Which rules it checks comes from `[tool.ruff.lint]` in `pyproject.toml` (below). If ruff finds any issue it exits with a non-zero code, so the step and the job fail. Linting runs once, on one Python version, because ruff's result does not depend on the Python running it.

### The `test` job

```yaml
  test:
    name: Tests (Python ${{ matrix.python-version }})
    runs-on: ubuntu-24.04
```
A second job, with the ID `test`, running in parallel with `lint`. `${{ ... }}` is an expression GitHub fills in, here the Python version from the matrix. Same pinned runner as above.

```yaml
    strategy:
      fail-fast: false
      matrix:
        python-version: ["3.11", "3.14"]
```
A **matrix** runs the same job once per value, in parallel: one copy on Python 3.11 (the oldest version `pyproject.toml` allows) and one on 3.14 (the current release). Testing both ends of the supported range checks the `requires-python` claim and the newest release. `fail-fast: false` lets both copies finish even if one fails, so you can see whether a failure is version-specific. That is how the first run showed 3.14 passing while 3.9 (then the oldest version) failed.

The checkout, set-up and install steps are the same as in the `lint` job, except that `python-version: ${{ matrix.python-version }}` takes the version from the matrix.

```yaml
      - name: Run tests
        run: pytest -q
```
Runs the test suite. pytest finds the tests through the settings in `pyproject.toml` (`testpaths` and `pythonpath`). If any test fails, pytest exits with a non-zero code, the step fails, the job fails, and GitHub marks the commit or pull request with a red cross. `-q` makes the output shorter.

### The `audit` job

```yaml
  audit:
    name: Audit dependencies (Python ${{ matrix.python-version }})
    runs-on: ubuntu-24.04
    strategy:
      fail-fast: false
      matrix:
        python-version: ["3.11", "3.14"]
```
A third job, running in parallel with the other two, once per Python version. It checks the project's dependencies against public databases of known vulnerabilities. Checkout and Python set-up are the same as in the other jobs, except that the pip cache is keyed on `requirements-audit.txt`, the file this job installs from.

**Why on both Python versions?** `pip-audit -r` asks pip which versions it *would* install, and pip only chooses versions that support the Python it is running on. So different Pythons can end up with different versions of the same package. This happened in Step 3: on Python 3.9, pytest resolved to 8.4.2, which has a known vulnerability, while on 3.14 it resolved to the fixed 9.2.0. An audit on 3.14 alone would have reported nothing. Auditing every version we test checks what each one really installs.

```yaml
      - name: Install pip-audit
        run: pip install -r requirements-audit.txt
```
Installs only the audit tool, at the exact version pinned in `requirements-audit.txt`. It is kept out of `requirements.txt` so that the audit is about this project's dependencies and not about the audit tool's own dependencies.

```yaml
      - name: Audit requirements.txt
        run: pip-audit -r requirements.txt --strict
```
`-r requirements.txt` makes pip-audit build a temporary environment, let pip resolve everything in `requirements.txt` (including indirect dependencies such as Werkzeug and Jinja2), and look up every resolved package and version in the vulnerability database. If any has a known vulnerability, pip-audit prints it with its ID and the version that fixes it, and exits with an error, so the job fails. `--strict` also fails the job if a package cannot be checked at all, instead of skipping it quietly.

**Reading a finding.** Each finding has one or more IDs, all naming the same vulnerability in different databases:
- **CVE** (Common Vulnerabilities and Exposures), e.g. `CVE-2025-71176`: the industry-wide ID, assigned by the CVE programme. Used across all languages and products.
- **GHSA** (GitHub Security Advisory), e.g. `GHSA-6w46-j5rx-g56g`: GitHub's advisory database ID. It exists even for issues that never get a CVE.
- **PYSEC**, e.g. `PYSEC-2026-1845`: the Python Packaging Advisory Database ID, maintained by the Python Packaging Authority. This is the database PyPI publishes, and the one pip-audit queries by default.

If a finding cannot be fixed, the written policy in `DECISIONS.md` (entry 20) allows ignoring that one ID with `--ignore-vuln <ID>`, with a reason and a review date. Nothing is ignored at the moment.

**What the audit cannot do.**
- It only knows about vulnerabilities that have been *publicly reported* and added to the database. A flaw nobody has reported yet (a "zero-day") will not appear.
- It checks *packages*, not this project's own code. A bug or injection flaw in `carbon_cost/` is invisible to it; that needs code review, tests, and tools such as static analysis.
- It reports that a vulnerable version is installed, not whether this project actually uses the vulnerable part. Each finding still needs a person to judge it.
- Its result is true for the day it ran, because `requirements.txt` uses minimum versions and the database keeps growing. That is why it also runs weekly.

## `pyproject.toml`: ruff settings

```toml
[tool.ruff]
target-version = "py311"
```
Tells ruff the oldest Python the code must run on, matching `requires-python = ">=3.11"`, so it judges the code against 3.11's syntax and features.

```toml
[tool.ruff.lint]
select = ["E4", "E7", "E9", "F"]
```
The rules to check. `E4`, `E7` and `E9` come from pycodestyle: import problems, statement problems (such as the ambiguous name `l`) and syntax errors. `F` is pyflakes: undefined names, unused imports and similar real bugs. Listing them explicitly means a ruff upgrade cannot change what the build checks. Line length (`E501`) and the formatter are deliberately left out for now (`DECISIONS.md`, entries 13 and 15).

## `requirements.txt`

```text
# Runtime
openpyxl>=3.1
flask>=3.0
# Tests and linting
pytest>=8
ruff==0.17.6
```
`>=` means "this version or newer", so pip installs the newest available on the day. `==` means exactly this version. ruff is pinned exactly because linters change their rules between releases; the others are minimum versions (`DECISIONS.md`, entries 7 and 11). `flask` moved under `# Runtime` in Step 1 because the web app needs it to run.

## `requirements-audit.txt`

```text
# Audit tool, installed only in the CI audit job (see DECISIONS.md, entry 19)
pip-audit==2.10.1
```
A separate requirements file holding only the audit tool, pinned to one exact version so every run uses the same pip-audit. Only the `audit` job installs it. Keeping it separate means `pip-audit -r requirements.txt` checks the project's dependencies and not pip-audit's own. The vulnerability data itself is downloaded fresh on every run, so a pinned tool still sees newly published vulnerabilities.

## `pyproject.toml`: Python version floor

```toml
requires-python = ">=3.11"
```
The oldest Python the package can be installed on. pip refuses to install it on anything older, with "requires a different Python". It was `>=3.9` until Step 3; the dependency audit found 13 known vulnerabilities that only affected Python 3.9 and had no fix that runs on 3.9, so the floor was raised to 3.11, the oldest Python version still receiving security fixes (`DECISIONS.md`, entry 17).

## Code change: the `l` renames

ruff's rule E741 flags variables named `l`, `I` or `O`, because in many fonts they look like `1` and `0`. Nine loop variables named `l` were renamed to say what they hold: `line` where the loop goes over assessment carbon lines, and `carbon_line` / `cost_line` in `sensitivity.py`, where one expression loops over carbon lines and then cost lines. Each was the variable of a single comprehension or generator expression, such as `sum(line["carbon_kgco2e"] for line in before)`. In Python 3 that variable exists only inside the expression, so renaming it cannot affect any other code. All 194 tests passed afterwards.
