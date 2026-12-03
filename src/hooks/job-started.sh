#!/usr/bin/env bash
# Runs before the first step of every job (ACTIONS_RUNNER_HOOK_JOB_STARTED). A
# non-zero exit fails the job before any step runs, and nothing in a workflow can
# override that. Baked into the image, root-owned, not writable by the runner.
#
# The only job this runner executes: the deploy workflow of
# tgrecojr/greco-home-builder, from main, started by a push or by hand.
#
# What is allowed is written here as constants on purpose. Nothing is read from an
# environment variable a workflow could set, and changing it means a new image.
set -u

readonly ALLOWED_REPOSITORY="tgrecojr/greco-home-builder"
readonly ALLOWED_REF="refs/heads/main"
readonly ALLOWED_WORKFLOW_REF="tgrecojr/greco-home-builder/.github/workflows/deploy.yml@refs/heads/main"
readonly STATE=/home/runner/state

repository=${GITHUB_REPOSITORY:-}
ref=${GITHUB_REF:-}
event=${GITHUB_EVENT_NAME:-}
workflow_ref=${GITHUB_WORKFLOW_REF:-}

reason=""
if [ -e "$STATE/job-started" ]; then
  # One job per container. A second one means the entrypoint has not stopped the
  # runner yet; refuse it instead of running it in a used filesystem.
  reason="container already used"
elif [ "$repository" != "$ALLOWED_REPOSITORY" ]; then
  reason="repository"
elif [ "$ref" != "$ALLOWED_REF" ]; then
  reason="ref"
elif [ "$event" != "push" ] && [ "$event" != "workflow_dispatch" ]; then
  reason="event"
elif [ "$workflow_ref" != "$ALLOWED_WORKFLOW_REF" ]; then
  reason="workflow"
fi

decision=accepted
[ -z "$reason" ] || decision=rejected

# One line per job, the same shape every time: it is what the Loki alert rules
# match. Values come from GitHub but are still treated as untrusted text.
line="deploy-runner hook=job-started decision=$decision reason=\"${reason:-ok}\""
line+=" repository=\"$repository\" ref=\"$ref\" event=\"$event\""
line+=" workflow_ref=\"$workflow_ref\" run_id=\"${GITHUB_RUN_ID:-}\" actor=\"${GITHUB_ACTOR:-}\""
line=${line//[^[:print:]]/_}
echo "$line"
# The hook's own output goes to the job log. Container stdout (which Alloy ships to
# Loki) is PID 1's, so write there too.
{ echo "$line" >/proc/1/fd/1; } 2>/dev/null || true

: >"$STATE/job-started"

[ "$decision" = accepted ]
