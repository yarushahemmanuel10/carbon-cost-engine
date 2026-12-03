# Learning notes

Plain-English explanations of the files added for continuous integration (CI), so each line can be explained in an interview. The reasons behind each choice are in `DECISIONS.md`.

## `.github/workflows/ci.yml`

GitHub Actions reads every YAML file in `.github/workflows/`. Each file is a **workflow**: a set of **jobs**, each made of **steps**, run on a fresh virtual machine (a **runner**) that is thrown away afterwards.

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

```yaml
jobs:
  test:
    name: Tests (Python ${{ matrix.python-version }})
    runs-on: ubuntu-latest
```
One job, with the ID `test`. `name` is what appears in the GitHub interface; `${{ ... }}` is an expression GitHub fills in, here the Python version from the matrix. `runs-on: ubuntu-latest` asks for a GitHub-hosted Linux runner.

```yaml
    strategy:
      fail-fast: false
      matrix:
        python-version: ["3.9", "3.14"]
```
A **matrix** runs the same job once per value, in parallel: one copy on Python 3.9 (the oldest version `pyproject.toml` allows) and one on 3.14 (the current release). The versions are quoted because YAML would otherwise read them as numbers, and `3.10` would become `3.1`. `fail-fast: false` lets both copies finish even if one fails, so you can see whether a failure is version-specific.

```yaml
    steps:
      - name: Check out the code
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          persist-credentials: false
```
The runner starts empty, so the first step downloads this repository at the commit being tested. `uses:` runs a published **action** (reusable code from another repository), here GitHub's official checkout action. `with:` passes inputs to it.

**Why a long SHA instead of `@v7`?** An action is referenced by a git ref in its own repository. A tag like `v7` or even `v7.0.1` is just a movable label: whoever controls `actions/checkout` (or an attacker who takes it over) can point it at different code, and every workflow using that tag would run the new code without any change on our side. This happened in a real supply-chain attack on the `tj-actions/changed-files` action in March 2025, where existing tags were repointed to code that leaked secrets from CI logs. A full 40-character commit SHA identifies one exact snapshot of code and cannot be changed. The `# v7.0.1` comment is for humans, and Dependabot updates the SHA and the comment together.

**Why `persist-credentials: false`?** By default the checkout action saves the job's `GITHUB_TOKEN` into the cloned repository's `.git/config`, so that later steps can run `git push`. Nothing in this workflow pushes, but every later step (installing packages, running tests) could read that file, and so could any code a dependency runs during installation. Setting this to `false` means the token is never written to disk. Combined with `contents: read`, the token is both weak and hard to reach.

```yaml
      - name: Set up Python ${{ matrix.python-version }}
        uses: actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0
        with:
          python-version: ${{ matrix.python-version }}
          cache: pip
          cache-dependency-path: requirements.txt
```
Installs the Python version for this copy of the job and puts it on the `PATH`, pinned by SHA for the same reason as checkout. `cache: pip` saves pip's download cache between runs, so packages are not downloaded from PyPI every time. `cache-dependency-path` says which file the cache key is based on: when `requirements.txt` changes, a new cache is built. The cache only speeds up downloads; pip still decides which versions to install.

```yaml
      - name: Install dependencies
        run: pip install -r requirements.txt
```
`run:` executes a shell command on the runner. This installs openpyxl, Flask and pytest. Because `requirements.txt` uses minimum versions (`>=`), each run gets the newest versions available that day (see `DECISIONS.md`, entry 7).

```yaml
      - name: Run tests
        run: pytest -q
```
Runs the test suite. pytest finds the tests through the settings in `pyproject.toml` (`testpaths` and `pythonpath`). If any test fails, pytest exits with a non-zero code, the step fails, the job fails, and GitHub marks the commit or pull request with a red cross. `-q` makes the output shorter.

## `requirements.txt` change

`flask>=3.0` moved from under `# Tests` to under `# Runtime`, because the web app needs Flask to run. Only the comments' grouping changed; pip installs the same packages.
