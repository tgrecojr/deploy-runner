#!/usr/bin/env bash
# PID 1 of the deploy runner container. One container runs at most one job:
#
#   1. copy the runner's registration from /credentials (read-only bind mount)
#      into the state directory, which is on tmpfs
#   2. start the runner for a single job
#   3. when that job is over, make sure the runner stops, and exit
#
# Docker's restart policy then starts the container again. Everything a job wrote
# was on tmpfs, which is emptied on restart, so nothing survives into the next job.
set -euo pipefail

readonly RUNNER_ROOT=/opt/actions-runner
readonly STATE=/home/runner/state
readonly CREDENTIALS=/credentials
# How long the runner gets to report a finished job before it is stopped anyway.
readonly REPORT_GRACE_SECONDS=60

log() { printf 'deploy-runner entrypoint: %s\n' "$*"; }

mkdir -p "$STATE/_diag" "$STATE/_work"

for file in .runner .credentials .credentials_rsaparams; do
  if [ ! -r "$CREDENTIALS/$file" ]; then
    log "cannot read $CREDENTIALS/$file: the runner is not registered or the mount is missing (README, Registering)"
    exit 78
  fi
  install -m 0600 "$CREDENTIALS/$file" "$STATE/$file"
done

# GitHub must not replace the runner inside a running container: the image is the
# unit that is reviewed and pinned. This is fixed at registration (--disableupdate).
if ! grep -Eq '"disableUpdate"[[:space:]]*:[[:space:]]*true' "$STATE/.runner"; then
  log "the registration does not have disableUpdate set: register again with --disableupdate"
  exit 78
fi

# The work folder must be the tmpfs path itself. Through the `_work` symlink in
# the runner directory, actions/checkout's fetch fails: git does not follow a
# symlink when matching the include that holds the job's token (register.sh).
if ! grep -Eq '"workFolder"[[:space:]]*:[[:space:]]*"/home/runner/state/_work"' "$STATE/.runner"; then
  log "the registration's workFolder is not /home/runner/state/_work: set it in .runner in the credentials directory, or register again"
  exit 78
fi

export ACTIONS_RUNNER_HOOK_JOB_STARTED=/opt/hooks/job-started.sh
export ACTIONS_RUNNER_HOOK_JOB_COMPLETED=/opt/hooks/job-completed.sh

# Runner.Listener directly, not run.sh: run.sh rewrites files next to itself to
# support self-update, and the runner's own directory is read-only here.
"$RUNNER_ROOT/bin/Runner.Listener" run --once &
listener=$!
echo "$listener" >/home/runner/listener.pid
log "runner started (pid $listener), waiting for one job"

# shellcheck disable=SC2329  # called from the trap below
stop_listener() {
  log "stopping the runner: $1"
  kill -TERM "$listener" 2>/dev/null || true
}
trap 'stop_listener "container asked to stop"' TERM INT

# --once already makes the runner exit after its job. This is the backstop: once
# the job-completed hook has left its marker, the runner has a grace period to
# report the result and exit by itself, and is then stopped.
(
  while kill -0 "$listener" 2>/dev/null; do
    if [ -e "$STATE/job-completed" ]; then
      sleep "$REPORT_GRACE_SECONDS"
      kill -0 "$listener" 2>/dev/null && kill -TERM "$listener" 2>/dev/null
      exit 0
    fi
    sleep 2
  done
) &

code=0
while kill -0 "$listener" 2>/dev/null; do
  wait "$listener" && code=0 || code=$?
done
log "runner exited with status $code"
exit "$code"
