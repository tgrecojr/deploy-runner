#!/usr/bin/env bash
# Tests for the two job hooks. No dependencies: bash only.
#
# The hooks keep their state directory as a constant (nothing about them is
# configurable from the environment, on purpose), so each test runs a copy with
# only that one path pointed at a temporary directory. The decision logic and the
# allowed values are the shipped ones.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

for hook in job-started job-completed; do
  grep -q '^readonly STATE=/home/runner/state$' "$here/../src/hooks/$hook.sh" || {
    echo "FAIL  $hook.sh no longer declares STATE the way this test expects"
    exit 1
  }
  sed "s|^readonly STATE=/home/runner/state\$|readonly STATE=$work/state|" \
    "$here/../src/hooks/$hook.sh" >"$work/$hook.sh"
done

# The one job that must be accepted.
good=(
  GITHUB_REPOSITORY=tgrecojr/greco-home-builder
  GITHUB_REF=refs/heads/main
  GITHUB_EVENT_NAME=push
  GITHUB_WORKFLOW_REF=tgrecojr/greco-home-builder/.github/workflows/deploy.yml@refs/heads/main
  GITHUB_RUN_ID=42
  GITHUB_ACTOR=someone
)

run_started() { # run_started <VAR=value overrides...>; later values win
  env -i PATH="$PATH" "${good[@]}" "$@" bash "$work/job-started.sh" >"$work/out" 2>&1
}

fresh() { rm -rf "$work/state" && mkdir "$work/state"; }

expect() { # expect <description> <accepted|rejected> <reason> <overrides...>
  local description=$1 decision=$2 reason=$3 status want=0
  shift 3
  fresh
  run_started "$@"
  status=$?
  [ "$decision" = accepted ] || want=1
  if [ "$status" -eq "$want" ] &&
    grep -q "^deploy-runner hook=job-started decision=$decision reason=\"$reason\" " "$work/out" &&
    [ "$(wc -l <"$work/out")" -eq 1 ]; then
    echo "ok    $description"
  else
    echo "FAIL  $description (exit $status, expected $want, decision $decision, reason $reason)"
    sed 's/^/      /' "$work/out"
    failures=$((failures + 1))
  fi
}

deploy=tgrecojr/greco-home-builder/.github/workflows/deploy.yml

expect "push to main of the deploy workflow" accepted ok
expect "manual run of the deploy workflow" accepted ok GITHUB_EVENT_NAME=workflow_dispatch

expect "another repository" rejected repository GITHUB_REPOSITORY=tgrecojr/other
expect "a fork with the same name" rejected repository GITHUB_REPOSITORY=someone/greco-home-builder
expect "repository differing only in case" rejected repository GITHUB_REPOSITORY=TGRECOJR/greco-home-builder
expect "repository with a suffix" rejected repository GITHUB_REPOSITORY=tgrecojr/greco-home-builder-fork
expect "no repository at all" rejected repository GITHUB_REPOSITORY=

expect "a feature branch" rejected ref GITHUB_REF=refs/heads/feature
expect "a pull request ref" rejected ref GITHUB_REF=refs/pull/1/merge
expect "a tag named main" rejected ref GITHUB_REF=refs/tags/main
expect "a branch that only starts with main" rejected ref GITHUB_REF=refs/heads/main-2

expect "pull_request event" rejected event GITHUB_EVENT_NAME=pull_request
expect "pull_request_target event" rejected event GITHUB_EVENT_NAME=pull_request_target
expect "schedule event" rejected event GITHUB_EVENT_NAME=schedule
expect "workflow_run event" rejected event GITHUB_EVENT_NAME=workflow_run
expect "no event" rejected event GITHUB_EVENT_NAME=

expect "another workflow file" rejected workflow "GITHUB_WORKFLOW_REF=tgrecojr/greco-home-builder/.github/workflows/ci.yml@refs/heads/main"
expect "the deploy workflow from another branch" rejected workflow "GITHUB_WORKFLOW_REF=$deploy@refs/heads/feature"
expect "the deploy workflow at a commit" rejected workflow "GITHUB_WORKFLOW_REF=$deploy@0123456789abcdef"
expect "a deploy workflow in another repository" rejected workflow "GITHUB_WORKFLOW_REF=tgrecojr/other/.github/workflows/deploy.yml@refs/heads/main"
expect "no workflow ref" rejected workflow GITHUB_WORKFLOW_REF=

# Nothing in the environment can change what is allowed.
expect "ALLOWED_* in the environment is ignored" rejected repository \
  GITHUB_REPOSITORY=tgrecojr/other ALLOWED_REPOSITORY=tgrecojr/other
expect "STATE in the environment is ignored" accepted ok STATE=/nonexistent

# One job per container.
fresh
run_started
run_started
status=$?
if [ "$status" -eq 1 ] && grep -q 'decision=rejected reason="container already used"' "$work/out"; then
  echo "ok    a second job in the same container is refused"
else
  echo "FAIL  a second job in the same container is refused (exit $status)"
  failures=$((failures + 1))
fi

fresh
run_started GITHUB_REPOSITORY=tgrecojr/other
run_started
if [ $? -eq 1 ] && grep -q 'reason="container already used"' "$work/out"; then
  echo "ok    a good job after a rejected one is still refused"
else
  echo "FAIL  a good job after a rejected one is still refused"
  failures=$((failures + 1))
fi

# The log line stays one line whatever the values hold.
fresh
run_started "GITHUB_ACTOR=$(printf 'a\nb decision=accepted')" GITHUB_REPOSITORY=tgrecojr/other
if [ "$(wc -l <"$work/out")" -eq 1 ] && grep -q '^deploy-runner hook=job-started decision=rejected ' "$work/out"; then
  echo "ok    control characters cannot split the log line"
else
  echo "FAIL  control characters cannot split the log line"
  sed 's/^/      /' "$work/out"
  failures=$((failures + 1))
fi

# job-completed leaves the marker the entrypoint waits for.
fresh
env -i PATH="$PATH" GITHUB_RUN_ID=42 bash "$work/job-completed.sh" >"$work/out" 2>&1
status=$?
if [ "$status" -eq 0 ] && [ -e "$work/state/job-completed" ] &&
  grep -q '^deploy-runner hook=job-completed run_id=42$' "$work/out"; then
  echo "ok    job-completed writes its marker"
else
  echo "FAIL  job-completed writes its marker (exit $status)"
  sed 's/^/      /' "$work/out"
  failures=$((failures + 1))
fi

[ "$failures" -eq 0 ] && echo "all hook tests passed"
exit "$((failures > 0))"
