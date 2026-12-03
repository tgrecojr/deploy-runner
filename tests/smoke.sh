#!/usr/bin/env bash
# shellcheck disable=SC2016  # the snippets in single quotes expand inside the container
# Smoke test of a built image, run with the flags it is deployed with (read-only
# root, no capabilities, uid 1000, tmpfs home) and no network.
#
#   tests/smoke.sh [image]      default image: deploy-runner:dev
#
# It cannot test a real job: that needs a registration. What it checks is that the
# image starts under those flags, holds the tools the deploy job uses, cannot be
# modified by the runner user, and refuses to start without a usable registration.
set -uo pipefail

image=${1:-deploy-runner:dev}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

# shellcheck disable=SC2054  # the commas belong to the --tmpfs options
flags=(--rm --network none --read-only --cap-drop ALL --security-opt no-new-privileges
  --user 1000:1000 --memory 2g
  --tmpfs /home/runner:exec,uid=1000,gid=1000,size=2g --tmpfs /tmp:exec,size=1g)

check() { # check <description> <expected exit status> <command...>
  local description=$1 expected=$2 status
  shift 2
  "$@" >"$work/out" 2>&1
  status=$?
  if [ "$status" -eq "$expected" ]; then
    echo "ok    $description"
  else
    echo "FAIL  $description (exit $status, expected $expected)"
    sed 's/^/      /' "$work/out"
    failures=$((failures + 1))
  fi
}

# shellcheck disable=SC2329  # called through check
inside() { docker run "${flags[@]}" --entrypoint /bin/bash "$image" -c "$1"; }

check "runs as uid 1000, gid 1000" 0 inside '[ "$(id -u):$(id -g)" = 1000:1000 ]'
for tool in git ssh ssh-agent ssh-add curl uv cosign; do
  check "has $tool" 0 inside "command -v $tool"
done
check "git runs" 0 inside 'git --version'
check "uv runs" 0 inside 'uv --version'
check "cosign runs" 0 inside 'cosign version'
check "Python 3.15 is installed, no download needed" 0 inside 'uv run --no-project --python 3.15 python -c "import sys; assert sys.version_info[:2] == (3, 15)"'
check "hooks are not writable by the runner user" 1 inside 'echo x >>/opt/hooks/job-started.sh'
check "hooks directory is not writable" 1 inside 'touch /opt/hooks/extra'
check "entrypoint is not writable" 1 inside 'echo x >>/opt/entrypoint.sh'
check "runner directory is not writable" 1 inside 'touch /opt/actions-runner/extra'
check "runner state links point into the tmpfs" 0 inside '
  for name in _diag _work .runner .credentials .credentials_rsaparams; do
    [ "$(readlink "/opt/actions-runner/$name")" = "/home/runner/state/$name" ] || exit 1
  done'

mkdir "$work/empty" "$work/updatable" "$work/relative" "$work/dummy"
check "exits 78 when there is no registration" 78 \
  docker run "${flags[@]}" --mount "type=bind,src=$work/empty,dst=/credentials,readonly" "$image"

# Made-up registrations that point at a closed local port: nothing leaves the container.
registration() { # registration <dir> <extra json> [work folder]
  printf '{"agentId":1,"agentName":"smoke","poolId":1,"serverUrl":"http://127.0.0.1:9","gitHubUrl":"http://127.0.0.1:9/o/r","workFolder":"%s"%s}\n' \
    "${3:-/home/runner/state/_work}" "$2" >"$1/.runner"
  echo '{}' >"$1/.credentials"
  echo '{}' >"$1/.credentials_rsaparams"
  chmod 0644 "$1"/.runner "$1"/.credentials "$1"/.credentials_rsaparams
}
registration "$work/updatable" ''
check "exits 78 when the registration allows self-update" 78 \
  docker run "${flags[@]}" --mount "type=bind,src=$work/updatable,dst=/credentials,readonly" "$image"

registration "$work/relative" ',"disableUpdate":true' _work
check "exits 78 when the work folder is not the tmpfs path itself" 78 \
  docker run "${flags[@]}" --mount "type=bind,src=$work/relative,dst=/credentials,readonly" "$image"

# With a registration that passes the checks the runner itself is started. The
# registration is not real, so the runner gives up; what matters is that it ran
# on the read-only root without complaint and that the entrypoint passed its exit
# status on instead of hanging.
registration "$work/dummy" ',"disableUpdate":true'
check "starts the runner and exits when the runner does" 0 bash -c '
  out=$(timeout 120 docker run "$@" 2>&1); status=$?
  echo "$out"
  [ "$status" -ne 124 ] && [ "$status" -ne 78 ] &&
    grep -q "runner started" <<<"$out" && grep -q "runner exited with status" <<<"$out" &&
    ! grep -Eqi "read-only file system|unhandled exception|permission denied" <<<"$out"
' _ "${flags[@]}" --mount "type=bind,src=$work/dummy,dst=/credentials,readonly" "$image"

# Registration needs GitHub and a real token, so this stops at the first network
# call. What it proves is that the runner gets that far: on a read-only root,
# before any registration exists, without aborting.
mkdir "$work/register" && chmod 0777 "$work/register"
check "register.sh starts the runner's configure step" 0 bash -c '
  out=$(timeout 120 docker run "$@" 2>&1); status=$?
  echo "$out"
  [ "$status" -ne 0 ] && [ "$status" -ne 124 ] &&
    grep -q "Self-hosted runner registration" <<<"$out" &&
    ! grep -Eqi "read-only file system|unhandled exception|permission denied|core dumped" <<<"$out"
' _ "${flags[@]}" --mount "type=bind,src=$work/register,dst=/credentials" \
  -e REGISTRATION_TOKEN=not-a-token --entrypoint /opt/register.sh "$image"

[ "$failures" -eq 0 ] && echo "all smoke checks passed"
exit "$((failures > 0))"
