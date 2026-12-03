# deploy-runner

## Overview
The container image of the self-hosted GitHub Actions runner that deploys
`tgrecojr/greco-home-builder`. One container runs one job and exits; a job-started
hook baked into the image refuses every job except that repository's deploy workflow
on `main`. Design: `greco-home-builder/docs/deploy-on-merge-plan.md`.

## Tech Stack
- Language: Bash (entrypoint, hooks, tests)
- Framework: none. Docker image built on `debian:trixie-slim`
- In the image: GitHub Actions runner, git, OpenSSH client, curl, uv + Python 3.15, cosign
- Database: none

## Commands
- `scripts/check.sh` — everything CI runs: shellcheck, actionlint, hook tests, build, smoke test
- `scripts/check.sh --quick` — lint and hook tests only (no Docker)
- `bash tests/test_hooks.sh` — hook tests
- `docker build -t deploy-runner:dev .` — build
- `bash tests/smoke.sh deploy-runner:dev` — run the built image under the flags it is deployed with

## Architecture
- `Dockerfile` — multi-stage. Runner, uv and cosign are copied from their publishers'
  images, each pinned by digest; nothing is downloaded by URL
- `src/entrypoint.sh` — PID 1: copies the registration from `/credentials` into tmpfs,
  starts the runner for one job, makes sure it stops afterwards
- `src/hooks/job-started.sh` — the gate. Allowed repository, ref, events and workflow
  are constants in this file
- `src/hooks/job-completed.sh` — leaves the marker that ends the container
- `src/register.sh` — one-off registration, run by hand
- `tests/test_hooks.sh` — hook tests, bash only
- `tests/smoke.sh` — checks a built image: tools, read-only root, file ownership, refusal
  to start without a usable registration
- `.github/workflows/ci.yml` — `Lint / Workflows`, `Test`, `Smoke` on pull requests;
  on `main` the shared workflow publishes and signs `ghcr.io/tgrecojr/deploy-runner`

## Rules
- The hook's allowed values stay constants. Never read them, or any path the hooks
  use, from the environment: a workflow can set environment variables.
- Everything under `/opt` in the image is root-owned and the container runs as uid
  1000. Do not add a writable path outside `/home/runner` and `/tmp`.
- No Docker socket, no cache volume, no state kept between jobs.
- The runner never updates itself. A new runner version is a new image, reviewed here
  and then pinned by digest in `greco-home-builder`.
- Every upstream is an image pinned by digest. Do not add a `curl | sh` or a download
  by URL.
- The hook log line (`deploy-runner hook=job-started decision=…`) is matched by Loki
  alert rules in `greco-home-builder`. Change its shape in both places or not at all.
- Renovate automerge is off here: every change is reviewed.
- Never weaken a hook test to get a run green.

## Environment Variables
None at run time: the image takes no configuration. `src/register.sh` reads
`REGISTRATION_TOKEN` (required) and optionally `RUNNER_REPOSITORY`, `RUNNER_NAME`,
`RUNNER_LABELS`, for the one-off registration only.
