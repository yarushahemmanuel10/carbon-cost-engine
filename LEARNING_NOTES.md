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
```
The **triggers**. `push` runs the workflow whenever commits are pushed to any branch. `pull_request` runs it when a pull request is opened or updated, testing the code as it would look after merging. Leaving each one empty means "no filters".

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

**Why `ubuntu-24.04` and not `ubuntu-latest`?** It is the same moving-label problem as action tags (see "Why a long SHA" below). `ubuntu-latest` is a label that GitHub moves to newer Ubuntu releases over time, so the operating system can change with no commit in this repository. That is exactly what broke the first CI run: `ubuntu-latest` had moved to Ubuntu 26.04, GitHub has no ready-built Python 3.9 for 26.04, and the 3.9 job failed before any test ran, while the code itself was fine. Naming the version (`ubuntu-24.04`) means the environment only changes when we change this line. The trade-off: GitHub will eventually retire 24.04 runners, and the line must then be updated by hand.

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
        python-version: ["3.9", "3.14"]
```
A **matrix** runs the same job once per value, in parallel: one copy on Python 3.9 (the oldest version `pyproject.toml` allows) and one on 3.14 (the current release). `fail-fast: false` lets both copies finish even if one fails, so you can see whether a failure is version-specific. That is how the first run showed 3.14 passing while 3.9 failed.

The checkout, set-up and install steps are the same as in the `lint` job, except that `python-version: ${{ matrix.python-version }}` takes the version from the matrix.

```yaml
      - name: Run tests
        run: pytest -q
```
Runs the test suite. pytest finds the tests through the settings in `pyproject.toml` (`testpaths` and `pythonpath`). If any test fails, pytest exits with a non-zero code, the step fails, the job fails, and GitHub marks the commit or pull request with a red cross. `-q` makes the output shorter.

## `pyproject.toml`: ruff settings

```toml
[tool.ruff]
target-version = "py39"
```
Tells ruff the oldest Python the code must run on, matching `requires-python = ">=3.9"`, so it judges the code against 3.9's syntax and features.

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

## Code change: the `l` renames

ruff's rule E741 flags variables named `l`, `I` or `O`, because in many fonts they look like `1` and `0`. Nine loop variables named `l` were renamed to say what they hold: `line` where the loop goes over assessment carbon lines, and `carbon_line` / `cost_line` in `sensitivity.py`, where one expression loops over carbon lines and then cost lines. Each was the variable of a single comprehension or generator expression, such as `sum(line["carbon_kgco2e"] for line in before)`. In Python 3 that variable exists only inside the expression, so renaming it cannot affect any other code. All 194 tests passed afterwards.
