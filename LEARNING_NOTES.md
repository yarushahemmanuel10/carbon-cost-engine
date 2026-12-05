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
  workflow_dispatch:
```
The **triggers**. `push` runs the workflow whenever commits are pushed to any branch. `pull_request` runs it when a pull request is opened or updated, testing the code as it would look after merging. Leaving each one empty means "no filters".

`schedule` runs the workflow on a timer, with no push needed. The timer is a **cron expression**: five fields, read left to right as minute, hour, day of the month, month, and day of the week. `17 6 * * 1` means minute 17, hour 6, any day of the month, any month, Monday (Sunday is 0), so 06:17 every Monday. GitHub uses UTC, which is the same as UK time in winter and an hour behind it in summer.

**Why run on a schedule?** The code may not change for weeks, but new vulnerabilities are published every day about packages it already uses. Without a schedule, a quiet repository would never be re-checked, and the green tick from the last push would stay green while being out of date. The weekly run repeats every job, so it also catches a new release of a dependency that breaks lint or the tests. The minute is 17 rather than 0 because many workflows are scheduled on the hour, and GitHub can delay those when it is busy. Two limits:
- Scheduled runs only happen on the default branch (`main`), so this starts once the branch is merged.
- In a public repository, GitHub **disables** scheduled workflows automatically after 60 days without repository activity (no commits, for example). The weekly audit then silently stops. It is turned back on from the workflow's page in the Actions tab ("Enable workflow"), and any new activity also keeps it alive.

`workflow_dispatch` adds a **"Run workflow"** button to the workflow's page in the Actions tab, so the whole pipeline can be run by hand without pushing a commit: for example, to re-run the dependency audit as soon as a new vulnerability is announced. It takes no inputs, so there is no typed-in text that could end up inside a shell command. Only people with write access can press it, and the run gets the same read-only token as any other run.

```yaml
permissions:
  contents: read
```
Every run gets a temporary `GITHUB_TOKEN` that can act on this repository. This line limits it to reading the code and nothing else: no pushing, no editing issues or releases. This is the **principle of least privilege**: if anything in the run were compromised, the token could not be used to change the repository. Set at the top level, it applies to every job.

```yaml
concurrency:
  group: ${{ github.workflow }}-${{ github.ref }}
  cancel-in-progress: ${{ github.event_name == 'pull_request' }}
```
**Concurrency** controls what happens when a new run starts while an older one for the same thing is still going. `group` names "the same thing": here the workflow's name plus the branch or pull request (`github.ref`), so runs for different branches never affect each other. `cancel-in-progress` decides whether the new run cancels the old one. The expression is `true` only for pull request runs: if you push twice to a pull request, the first run is out of date, so it is stopped to save time. For pushes and the weekly schedule it is `false`, so a run that has started (perhaps halfway through a dependency audit or secret scan) is always allowed to finish. GitHub keeps at most one waiting run per group, so a newer waiting run replaces an older waiting one. This was added because zizmor (below) flagged its absence as a low-severity finding.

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

### The `secrets` job

```yaml
  secrets:
    name: Secret scan (gitleaks)
    runs-on: ubuntu-24.04
    env:
      GITLEAKS_VERSION: "8.30.1"
      # From the official gitleaks_8.30.1_checksums.txt release file; see DECISIONS.md, entry 24
      GITLEAKS_SHA256: "551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"
```
A job that looks for secrets (passwords, API keys, private keys, tokens) committed to the repository. `env:` sets two variables that every step in this job can read: which gitleaks version to use, and the SHA-256 checksum that version's download must have. A **checksum** is a fingerprint of a file's exact bytes: change one byte and the checksum is completely different. The expected value was copied once from the checksums file that gitleaks publishes with each release, not calculated from a download, because a value calculated from a download only proves the file matches itself.

```yaml
      - name: Check out the code (full history)
        uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
        with:
          fetch-depth: 0
          persist-credentials: false
```
By default checkout downloads only the latest commit (`fetch-depth: 1`), to save time. `fetch-depth: 0` means "all of it": every commit of every branch and tag. That matters here because a secret deleted in a later commit is still in the history, and anyone can read the history of a public repository.

```yaml
      - name: Download gitleaks and verify its checksum
        run: |
          curl -sSfL -o gitleaks.tar.gz \
            "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"
          echo "${GITLEAKS_SHA256}  gitleaks.tar.gz" | sha256sum --check --strict
          tar -xzf gitleaks.tar.gz gitleaks
          ./gitleaks version
```
`run: |` lets one step run several shell lines. `curl` downloads the release: `-s` silent, `-S` still show errors, `-f` fail on an HTTP error instead of saving an error page, `-L` follow redirects, `-o` the file name to save to. The next line hands `sha256sum` the expected checksum and file name; `--check` recalculates the checksum of the downloaded file and compares, and `--strict` treats a badly formatted line as a failure. If they differ, the command fails and the job stops before gitleaks ever runs. This is the same idea as pinning an action to a commit SHA, applied to a downloaded program. `tar -xzf` unpacks just the `gitleaks` program, and `./gitleaks version` prints its version into the log as a record.

We use this command-line tool rather than the `gitleaks/gitleaks-action` Action because the Action needs a token that can comment on pull requests and sends the repository's name to a licence service; the command-line tool needs neither (DECISIONS.md, entry 24).

```yaml
      - name: Scan the full git history
        run: ./gitleaks git --log-opts="--all" --redact --no-banner --verbose .
```
`gitleaks git` reads commits rather than just the current files, so it finds secrets that were added and later deleted. `--log-opts="--all"` passes `--all` to git's log, meaning every branch and tag, not only the branch being tested; in a public repository every branch is public. `--redact` masks the secret in the output, because Actions logs on a public repository are public too: without it, the scan that found a secret would publish it again. `--verbose` prints details of each finding (file, line, commit, rule) so it can be found and fixed. If gitleaks finds anything, it exits with an error and the job fails.

**What gitleaks catches and misses.** It uses rules: patterns for known secret formats (AWS keys, GitHub tokens, private key headers and many more) and checks for random-looking, high-**entropy** strings near words like `password` or `token`. So it can flag things that are not secrets (a random test value, a hash), called **false positives**, and it can miss secrets in unusual formats, called **false negatives**. A false positive is handled by ignoring that one finding in a `.gitleaksignore` file, with a written reason (DECISIONS.md, entry 26). A real finding means revoking the secret first: once pushed to a public repository it must be treated as stolen, whatever happens to the history afterwards (entry 27).

**Two layers.** GitHub's own **push protection** checks a push *before* GitHub accepts it and blocks it if it contains a recognised type of secret; **secret scanning** alerts on secrets already in the repository. Those are repository settings. gitleaks in CI is the second layer: different rules, the whole history, and a visible failed build.

### The `workflow-audit` job

```yaml
  workflow-audit:
    name: Audit workflows (zizmor)
    runs-on: ubuntu-24.04
```
The other jobs check the project's code and dependencies. This one checks the CI configuration itself, because a badly written workflow can be attacked too: for example by a pull request title containing shell commands that a workflow pastes into a script, or by an over-powerful token. **zizmor** is a static analysis tool for GitHub Actions: it reads the YAML and reports known dangerous patterns. Checkout and Python set-up are the same as in the other jobs, and the pip cache is keyed on `requirements-audit.txt`.

```yaml
      - name: Install zizmor
        run: pip install -r requirements-audit.txt
```
Installs zizmor at the exact version pinned in `requirements-audit.txt` (it also installs pip-audit, which this job does not use).

```yaml
      - name: Audit GitHub Actions configuration
        env:
          GH_TOKEN: ${{ secrets.GITHUB_TOKEN }}
        run: zizmor .
```
`zizmor .` finds the workflow files under `.github/` and audits them. If it finds anything, it exits with an error and the job fails. `GH_TOKEN` gives zizmor the job's read-only token, which switches on its **online** audits that ask GitHub's API about the actions we use. The most relevant is `impostor-commit`: GitHub lets you fetch a commit from a fork using the original repository's name, so a SHA that looks like it belongs to `actions/checkout` could really be an attacker's commit in a fork. This audit checks that each pinned SHA really is in the action's own repository, which covers part of what SHA pinning alone cannot prove. The token is set only on this step, and it can only read (`permissions: contents: read`). If the online audits ever fail because of the API rather than a real problem, the fallback is `zizmor --offline .` (DECISIONS.md, entry 28).

### The `docker` job

```yaml
  docker:
    name: Docker build and smoke test
    runs-on: ubuntu-24.04
```
Builds the container image from the `Dockerfile` (explained below) and checks it actually works. GitHub's Ubuntu runners have Docker installed. Checkout is the same as in the other jobs; no Python set-up is needed, because Python is inside the image.

```yaml
      - name: Build the image (not pushed anywhere)
        run: docker build --tag carbon-cost-engine:ci .
```
`docker build` follows the `Dockerfile` in `.` (the repository root) and saves the result on the runner under the name `carbon-cost-engine` with the tag `ci`. Nothing is uploaded to a registry: there is no login and the token is read-only.

```yaml
      - name: Check the image contains no licensed data or databases
        run: |
          container_id=$(docker create carbon-cost-engine:ci)
          docker export "$container_id" | tar -t > image-files.txt
          docker rm "$container_id" > /dev/null
          echo "Files in image: $(wc -l < image-files.txt)"
          if grep -E -i '\.(xlsx|xls|db)$|(^|/)data/raw/' image-files.txt; then
            echo "::error::Forbidden files found in the image (listed above)"
            exit 1
          fi
          echo "No .xlsx, .xls, .db or data/raw files found in the image."
```
A guard against the licensed ICE data, or any database, ending up in the image. `docker create` makes a container from the image without starting it. `docker export` streams that container's whole file system as a tar archive, and `tar -t` lists the paths instead of unpacking them, so `image-files.txt` holds every file in the image. `docker rm` deletes the unused container. `grep -E -i` searches the list with an extended regular expression, ignoring upper and lower case: `\.(xlsx|xls|db)$` matches any path ending in `.xlsx`, `.xls` or `.db`, and `(^|/)data/raw/` matches a `data/raw/` folder at any depth. If grep finds anything it prints the paths, the `::error::` line shows as a red annotation on the run, and `exit 1` fails the job. `.dockerignore` should already keep these files out; this step proves it on the built result. It was tested both ways before committing: with `.dockerignore` removed it listed six planted files and failed, and on the clean image it passed.

```yaml
      - name: Create an empty database (schema only, no ICE data)
        run: |
          docker volume create carbon-data
          docker run --rm --volume carbon-data:/data carbon-cost-engine:ci \
            python -m carbon_cost.db /data/carbon_cost.db
```
The app needs a database or every page returns 500, but the licensed data must not be used here. A **volume** is storage managed by Docker that outlives any one container. The second command starts a short-lived container (`--rm` deletes it afterwards) with the volume mounted at `/data`, and runs the project's own database tool instead of the web server, creating the tables and the NRM1 element list with no carbon factors. The `\` at the end of a line continues the command on the next line.

```yaml
      - name: Start the app
        run: |
          docker run --detach --name app --publish 127.0.0.1:8000:8000 \
            --volume carbon-data:/data carbon-cost-engine:ci
```
Starts the real container in the background (`--detach`), named `app` so later steps can refer to it, with the same volume, so it finds the empty database. `--publish 127.0.0.1:8000:8000` connects port 8000 on the runner to port 8000 in the container, but only on the runner's loopback address, so nothing outside the runner can reach it.

```yaml
      - name: Smoke test
        run: |
          for attempt in $(seq 1 30); do
            if curl -sf -o /dev/null http://127.0.0.1:8000/; then
              break
            fi
            echo "Waiting for the app (attempt ${attempt} of 30)..."
            sleep 1
          done
          curl -sSf -o page.html -w "HTTP %{http_code}\n" http://127.0.0.1:8000/
          grep -F "<title>Carbon-Cost Engine</title>" page.html
          uid=$(docker exec app id -u)
          echo "App runs as user ID ${uid}"
          test "${uid}" != "0"
```
A **smoke test** is a quick check that the thing starts and responds at all; the detailed testing is done by pytest. The loop tries the home page once a second for up to 30 seconds, because the server takes a moment to start; `curl -f` fails on an HTTP error, so the loop stops at the first success. Then one final request saves the page and prints the status code (`-w`); if it fails, the step fails. `grep -F` looks for the exact title text (`-F` means plain text, not a pattern), proving it is really this app answering. Finally `docker exec app id -u` asks the running container which user ID it runs as, and `test ... != "0"` fails the job if that is 0, which is root.

```yaml
      - name: Show the app's log
        if: always()
        run: docker logs app || true

      - name: Remove the container
        if: always()
        run: docker rm --force app || true
```
`if: always()` runs a step even when an earlier step failed; normally later steps are skipped after a failure. So the server's log is always printed, which is where the reason for a failure would be, and the container is always removed. `|| true` stops these clean-up steps from failing themselves if the container never started.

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
gunicorn==27.0.1
# Tests and linting
pytest>=8
ruff==0.17.6
```
`>=` means "this version or newer", so pip installs the newest available on the day. `==` means exactly this version. ruff is pinned exactly because linters change their rules between releases; the others are minimum versions (`DECISIONS.md`, entries 7 and 11). `gunicorn`, the web server used in the container, is pinned exactly too, so the image always runs the version that was tested and audited (entry 30). `flask` moved under `# Runtime` in Step 1 because the web app needs it to run.

## `requirements-audit.txt`

```text
# Audit tools, installed only in the CI audit jobs (see DECISIONS.md, entries 19 and 28)
pip-audit==2.10.1
zizmor==1.33.1
```
A separate requirements file holding only the audit tools, each pinned to one exact version so every run uses the same tools. Only the `audit` and `workflow-audit` jobs install it. Keeping it separate means `pip-audit -r requirements.txt` checks the project's dependencies and not pip-audit's own. The vulnerability data itself is downloaded fresh on every run, so a pinned tool still sees newly published vulnerabilities.

## `pyproject.toml`: Python version floor

```toml
requires-python = ">=3.11"
```
The oldest Python the package can be installed on. pip refuses to install it on anything older, with "requires a different Python". It was `>=3.9` until Step 3; the dependency audit found 13 known vulnerabilities that only affected Python 3.9 and had no fix that runs on 3.9, so the floor was raised to 3.11, the oldest Python version still receiving security fixes (`DECISIONS.md`, entry 17).

## Code change: the `l` renames

ruff's rule E741 flags variables named `l`, `I` or `O`, because in many fonts they look like `1` and `0`. Nine loop variables named `l` were renamed to say what they hold: `line` where the loop goes over assessment carbon lines, and `carbon_line` / `cost_line` in `sensitivity.py`, where one expression loops over carbon lines and then cost lines. Each was the variable of a single comprehension or generator expression, such as `sum(line["carbon_kgco2e"] for line in before)`. In Python 3 that variable exists only inside the expression, so renaming it cannot affect any other code. All 194 tests passed afterwards.

## `Dockerfile`

A **container image** is a packaged file system plus instructions for starting a program in it, so the app runs the same way on any machine with Docker. The `Dockerfile` is the recipe: each instruction adds a layer on top of the one before.

```dockerfile
FROM python:3.14-slim
```
Start from the official Python 3.14 image, "slim" variant: Debian Linux with Python installed and little else. Fewer packages means fewer things that can have vulnerabilities. Python 3.14 is the newest release, with security support to 2030, and is tested in CI. `python:3.14-slim` is a tag, which is a moving label like `@v7` and `ubuntu-latest`: the image behind it is rebuilt from time to time. Pinning it by digest (`@sha256:...`) is a recorded follow-up (DECISIONS.md, entry 32).

```dockerfile
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PIP_NO_CACHE_DIR=1 \
    PIP_DISABLE_PIP_VERSION_CHECK=1 \
    PIP_ROOT_USER_ACTION=ignore
```
Environment variables for everything that follows, and for the running container. `PYTHONDONTWRITEBYTECODE` stops Python writing `.pyc` cache files. `PYTHONUNBUFFERED` sends output straight to the log instead of holding it in a buffer, so `docker logs` shows messages immediately. `PIP_NO_CACHE_DIR` stops pip keeping downloaded packages, which would only make the image bigger. The last two silence pip's update reminder and its warning about running as root, which is expected while building.

```dockerfile
WORKDIR /build
COPY pyproject.toml README.md LICENSE requirements.txt ./
COPY carbon_cost ./carbon_cost
RUN pip install --constraint requirements.txt . gunicorn \
    && rm -rf /build
```
`WORKDIR` creates `/build` and makes it the current folder. `COPY` brings in only the files needed to install the package (`README.md` and `LICENSE` are needed because `pyproject.toml` refers to them). `RUN` executes a command while building. `pip install .` installs this project with its runtime dependencies from `pyproject.toml` (openpyxl and Flask), plus gunicorn. `--constraint requirements.txt` uses `requirements.txt` as a **constraints file**: it fixes the version of anything being installed (so gunicorn is exactly 27.0.1) but does not install anything by itself, so pytest and ruff never enter the image. `&& rm -rf /build` deletes the source copy in the same step, because the package is now installed in Python's own folders and the copy is not needed.

```dockerfile
RUN useradd --system --user-group --uid 10001 --no-create-home --shell /usr/sbin/nologin app \
    && mkdir /data \
    && chown app:app /data
```
Creates an ordinary user called `app` to run the program, so it does not run as root: `--system` marks it as a service account, `--user-group` gives it its own group, `--uid 10001` fixes its user ID, `--no-create-home` gives it no home folder, and `--shell /usr/sbin/nologin` means nobody can log in as it. Then it makes the `/data` folder, where the database will go, and gives it to that user so the app can write to it.

```dockerfile
USER 10001:10001
WORKDIR /data
EXPOSE 8000
```
`USER` switches every later step, and the running container, to that user and group by number. A number lets a platform confirm the container is not root (root is 0) without needing to look up a name. `WORKDIR /data` sets the folder the app starts in. `EXPOSE 8000` documents that the app listens on port 8000; it does not open anything by itself (`docker run --publish` does that).

```dockerfile
CMD ["gunicorn", "--bind", "0.0.0.0:8000", "--workers", "1", "--threads", "4", "--no-control-socket", "carbon_cost.app:create_app('/data/carbon_cost.db')"]
```
The command the container runs when it starts, written as a list so no shell is involved. **gunicorn** is a production web server for Python apps; Flask's built-in server is only meant for development. `--bind 0.0.0.0:8000` listens on all the container's network interfaces, which is needed for a published port to reach it (`127.0.0.1` inside a container is only reachable from inside that container). `--workers 1 --threads 4` runs one process handling up to four requests at once: one process because the app makes a new random `SECRET_KEY` each time it starts, so several processes would each have a different key and reject each other's session cookies, and because SQLite works best with a single writer (DECISIONS.md, entry 31). `--no-control-socket` turns off gunicorn's admin socket, which would otherwise be created in a home folder this user does not have. The last argument tells gunicorn to call `create_app()` in `carbon_cost.app` with the database path, using the app's existing code unchanged.

## `.dockerignore`

When you run `docker build`, Docker first sends the folder (the **build context**) to the builder. `.dockerignore` says what to leave out, using the same pattern style as `.gitignore`.

```text
*
!pyproject.toml
!README.md
!LICENSE
!requirements.txt
!carbon_cost/
```
**Default deny:** `*` excludes everything, then each `!` line allows one thing back in. A new file, such as a data export someone saves in the repository folder, is left out unless someone deliberately allows it.

```text
data/raw/
data/staging/
db/
exports/
**/*.xlsx
**/*.xls
**/*.db
**/*.sqlite
**/*.sqlite3
**/.env*
**/__pycache__/
**/*.pyc
**/*.egg-info/
```
Later lines win, so these exclude again anything matching them, even inside an allowed folder; `**/` means "in any folder". They cover the licensed ICE data and anything built from it, databases, spreadsheets, `.env` files (which often hold secrets), and Python build leftovers. These mostly repeat what default deny already does, on purpose: if someone later allows a whole folder, these still apply. This matters most on a developer's own computer, where the licensed ICE file exists in `data/raw/`; in CI it does not. The `docker` job's file check then proves the result.

## `.github/dependabot.yml`

**Dependabot** is GitHub's built-in bot for keeping dependencies up to date. This file tells it what to check and how often. For each update it finds, it opens a pull request that changes the version, and the full CI pipeline runs on that pull request, so an update is tested and reviewed before anyone merges it. Pinning everything makes builds repeatable; Dependabot stops the pins going stale. It only reads this file from the default branch (`main`), so it starts after the merge.

```yaml
version: 2
updates:
```
`version: 2` is the file format version (required). `updates` is a list with one entry per **package ecosystem** (type of dependency) and folder.

```yaml
  - package-ecosystem: "pip"
    directory: "/"
```
Python packages, looked for in the repository root: `requirements.txt` and `requirements-audit.txt`.

```yaml
    schedule:
      interval: "weekly"
      day: "monday"
      time: "05:47"
      timezone: "Europe/London"
```
Check once a week, on Monday at 05:47 UK time. `timezone` uses a standard name from the time zone database, so the time follows British Summer Time automatically. This is before the weekly CI run at 06:17 UTC, all year round, so the new pull requests are already open when the audit runs.

```yaml
    cooldown:
      default-days: 7
```
Only propose a release once it is at least 7 days old. Attackers sometimes publish a malicious version of a real package, and such versions are often noticed and removed within days; waiting a week avoids picking one up in that window. GitHub's documentation says cooldown applies to routine version updates only, not to security updates, so a fix for a known vulnerability is never delayed.

```yaml
    versioning-strategy: "increase-if-necessary"
```
Only change a requirement if the new release does not already fit it. An exact pin such as `gunicorn==27.0.1` never fits a new release, so it gets a pull request. A minimum such as `flask>=3.0` already allows every newer Flask, so it is left alone: CI already installs the newest Flask on every run. This avoids pull requests that only change a number without changing anything installed.

```yaml
    open-pull-requests-limit: 5
```
At most 5 open update pull requests for this ecosystem; when the limit is reached, Dependabot waits until some are merged or closed. 5 is also GitHub's default; it is written down so the choice is visible. The Actions entry uses 3 and Docker 2, because they have fewer things to update. According to GitHub's documentation, security updates have their own separate limit.

```yaml
    groups:
      pip-minor-and-patch:
        applies-to: version-updates
        update-types:
          - "minor"
          - "patch"
```
Combine all **minor** and **patch** updates (in version `major.minor.patch`, the two smaller kinds of change) into one weekly pull request called `pip-minor-and-patch`, instead of one per package. **Major** updates are not in the group, so each gets its own pull request; a major version is the kind most likely to break something, and it should not hide inside a bundle. `applies-to: version-updates` means the group is for routine updates, not security fixes.

```yaml
  - package-ecosystem: "github-actions"
    directory: "/"
```
The actions used in `.github/workflows/`. Our actions are pinned to a commit SHA with the version as a comment (`@3d3c42e... # v7.0.1`); Dependabot recognises this and updates both the SHA and the comment, so the pin stays readable. Same schedule, cooldown and grouping as pip, with a limit of 3.

```yaml
  - package-ecosystem: "docker"
    directory: "/"
    ...
    ignore:
      - dependency-name: "python"
        update-types:
          - "version-update:semver-major"
          - "version-update:semver-minor"
```
The base image in the `Dockerfile`. `ignore` stops Dependabot proposing a new Python **minor** or **major** version, such as `python:3.15-slim`, because changing the Python version is a project decision (it affects the CI matrix and `requires-python`), not a routine update. Right now the image is pinned by tag only, so this entry has nothing to update; once it is pinned by digest (`python:3.14-slim@sha256:...`), Dependabot will propose new digests of the same `3.14-slim` tag, which is how security fixes to the base image will arrive.

**Dependabot and permissions.** GitHub's documentation says workflow runs triggered by Dependabot get a read-only `GITHUB_TOKEN` and no access to the repository's normal secrets, even if someone else re-runs them. That protects the repository if a malicious package version ever ends up in a Dependabot pull request: the code runs in CI, but cannot push, change settings, or read secrets. This pipeline already works within that: every job is read-only and uses no stored secrets.

**What this file does not do.** It handles routine version updates. Dependabot **alerts** (a warning when a dependency has a known vulnerability) and **security updates** (automatic fix pull requests) are separate switches in the repository's settings. Some things are updated by hand, because Dependabot cannot see them: the gitleaks version and checksum in `ci.yml`, the Python versions, and the `ubuntu-24.04` runner.

## Protecting `main` with a ruleset (a GitHub setting, not a file)

A **ruleset** is a set of rules GitHub enforces on a branch. Without one, CI only *reports* a failure: someone can still merge a red pull request or push straight to `main`. The ruleset for this repository:

- **Require a pull request before merging**, with **0** required approvals. Every change must go through a pull request, so CI always runs first. No approvals are required because there is one maintainer, and GitHub does not let you approve your own pull request.
- **Require status checks to pass**, listing all eight jobs by name: `Lint (ruff)`, `Tests (Python 3.11)`, `Tests (Python 3.14)`, `Audit dependencies (Python 3.11)`, `Audit dependencies (Python 3.14)`, `Secret scan (gitleaks)`, `Audit workflows (zizmor)`, `Docker build and smoke test`. The merge button stays disabled until all of them are green.
- **Block force pushes**, so nobody can rewrite the history of `main` (which would also break the commit references in `DECISIONS.md`).
- Not "Require linear history", because that forbids merge commits, and this repository merges with a merge commit so the original commits stay on `main` (DECISIONS.md, entry 47).

**Required checks are matched by job name.** GitHub knows a check only by the name shown in the run, which comes from the job's `name:` (and, for matrix jobs, the matrix value, as in `Tests (Python 3.11)`). If a job is renamed, or the Python versions in the matrix change, the old name never reports again; GitHub keeps waiting for it, and **every merge is blocked** until the ruleset is edited to use the new name. So any change to a job name or the matrix must come with a ruleset update.
