# deploy-runner

The container image of the self-hosted GitHub Actions runner that deploys
[`tgrecojr/greco-home-builder`](https://github.com/tgrecojr/greco-home-builder).
Published, signed, as `ghcr.io/tgrecojr/deploy-runner`.

It is deliberately small and deliberately rigid:

- **One job per container.** The entrypoint starts the runner for a single job and
  exits. Docker's restart policy starts it again, and everything a job wrote was
  on tmpfs, which Docker empties on every restart, so nothing is there for the
  next job.
- **One workflow.** A hook that runs before the first step refuses every job that is
  not the deploy workflow of `tgrecojr/greco-home-builder`, on `main`, started by a
  push or by hand. The allowed values are constants in the image.
- **Nothing to modify.** The root file system is read-only, the runner, entrypoint
  and hooks are root-owned, and the container runs as uid 1000 with no capabilities.
- **No Docker socket, no cache, no self-update.**

This repository holds no secret and no host detail. A runner registration is a
credential and lives only on the host that runs the container.

## What is in the image

| Component | From | Why |
|---|---|---|
| GitHub Actions runner | `ghcr.io/actions/actions-runner` | Runs the job |
| git, OpenSSH client, curl | Debian | Checkout, Ansible's transport, the token exchange with AWS |
| uv and Python 3.15 | `ghcr.io/astral-sh/uv` | Installs and runs Ansible from the lock file |
| cosign | `ghcr.io/sigstore/cosign/cosign` | Verifies image signatures before deploying |
| `entrypoint.sh`, two hooks | `src/` | One job per container, one workflow |

Every upstream is pinned by digest in the `Dockerfile` and updated by Renovate, in
pull requests that are never merged automatically.

## How a job is decided

`src/hooks/job-started.sh` accepts a job only when all of these hold:

| Value | Must be |
|---|---|
| `GITHUB_REPOSITORY` | `tgrecojr/greco-home-builder` |
| `GITHUB_REF` | `refs/heads/main` |
| `GITHUB_EVENT_NAME` | `push` or `workflow_dispatch` |
| `GITHUB_WORKFLOW_REF` | `tgrecojr/greco-home-builder/.github/workflows/deploy.yml@refs/heads/main` |
| Jobs this container has already started | none |

Anything else fails before its first step. Either way the hook writes one line to
the container's output, which is what alerting matches:

```text
deploy-runner hook=job-started decision=accepted reason="ok" repository="…" ref="…" event="…" workflow_ref="…" run_id="…" actor="…"
deploy-runner hook=job-started decision=rejected reason="workflow" repository="…" …
```

`reason` is one of `ok`, `repository`, `ref`, `event`, `workflow`,
`container already used`.

## Running it

It is deployed by Ansible from `greco-home-builder` (role `deploy_runner`) as an
ordinary container with a restart policy. The equivalent command:

```bash
docker run -d --name deploy-runner --network runner --restart unless-stopped \
  --read-only --cap-drop ALL --security-opt no-new-privileges \
  --user 1000:1000 --memory 2g \
  --tmpfs /home/runner:exec,uid=1000,gid=1000,size=2g \
  --tmpfs /tmp:exec,size=1g \
  --mount type=bind,src=/opt/docker/deploy-runner/credentials,dst=/credentials,readonly \
  ghcr.io/tgrecojr/deploy-runner:latest@sha256:<digest>
```

The read-only root and the tmpfs mounts are what make a restarted container
clean: do not run this image with a writable root or a volume in their place.
`docker stop deploy-runner` keeps it stopped until it is started again.

Exit status: the runner's own, or `78` when the registration is missing, was made
without `--disableupdate`, or has a work folder other than `/home/runner/state/_work`
(`register.sh` sets both).

## Registering

Once, by hand, on the host. The registration token is short-lived and is passed in
the environment, not on a command line.

```bash
export REGISTRATION_TOKEN=$(gh api -X POST \
  repos/tgrecojr/greco-home-builder/actions/runners/registration-token --jq .token)

docker run --rm --network runner \
  --read-only --cap-drop ALL --security-opt no-new-privileges --user 1000:1000 \
  --tmpfs /home/runner:exec,uid=1000,gid=1000,size=2g --tmpfs /tmp:exec,size=1g \
  --mount type=bind,src=/opt/docker/deploy-runner/credentials,dst=/credentials \
  -e REGISTRATION_TOKEN --entrypoint /opt/register.sh \
  ghcr.io/tgrecojr/deploy-runner:latest@sha256:<digest>

unset REGISTRATION_TOKEN
```

The credentials directory must be writable by uid 1000 for this run. Afterwards it
holds `.runner`, `.credentials` and `.credentials_rsaparams`, and every later
container mounts it read-only. To retire the runner, remove it under the
repository's Settings → Actions → Runners and delete the directory.

## Developing

```bash
scripts/check.sh           # shellcheck, actionlint, hook tests, build, smoke test
scripts/check.sh --quick   # without Docker
```

`tests/test_hooks.sh` covers the hook's decisions; `tests/smoke.sh` runs a built
image under the flags above. Neither can run a real job, which needs a
registration: that is checked on the host when a new image is first rolled out.

There are no environment variables to configure and no `.env` file.
