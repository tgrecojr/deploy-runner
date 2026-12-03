#!/usr/bin/env bash
# Runs after every job, accepted or rejected (ACTIONS_RUNNER_HOOK_JOB_COMPLETED).
# Leaves the marker the entrypoint watches for: this container has had its one
# job and must stop. Baked into the image, root-owned, not writable by the runner.
set -u

readonly STATE=/home/runner/state

line="deploy-runner hook=job-completed run_id=${GITHUB_RUN_ID:-none}"
line=${line//[^[:print:]]/_}
echo "$line"
# The hook's own output goes to the job log. Container stdout (which Alloy ships to
# Loki) is PID 1's, so write there too.
{ echo "$line" >/proc/1/fd/1; } 2>/dev/null || true

: >"$STATE/job-completed"
