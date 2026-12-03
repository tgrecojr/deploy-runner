#!/usr/bin/env bash
# Registers this runner with a repository. Run once, by hand, as a one-off
# container with /credentials mounted writable (README, Registering). It leaves
# the three registration files there; every later container reads them read-only.
#
#   REGISTRATION_TOKEN   required, from the environment so it is in no command line.
#                        Short-lived (one hour) and only good for registering.
#   RUNNER_REPOSITORY    default tgrecojr/greco-home-builder
#   RUNNER_NAME          default fridge-deploy
#   RUNNER_LABELS        default fridge
set -euo pipefail

readonly RUNNER_ROOT=/opt/actions-runner
readonly REGISTER_ROOT=/home/runner/register
readonly CREDENTIALS=/credentials

repository=${RUNNER_REPOSITORY:-tgrecojr/greco-home-builder}
name=${RUNNER_NAME:-fridge-deploy}
labels=${RUNNER_LABELS:-fridge}

if [ -z "${REGISTRATION_TOKEN:-}" ]; then
  echo "REGISTRATION_TOKEN is not set" >&2
  exit 64
fi
if [ ! -w "$CREDENTIALS" ]; then
  echo "$CREDENTIALS is not writable: mount it without readonly for this one run" >&2
  exit 73
fi

# The runner is configured from a copy of its binaries on tmpfs, not from
# $RUNNER_ROOT. There the registration files are symlinks into the tmpfs state
# folder (Dockerfile), which point at nothing before a registration exists, and
# the runner aborts on a `.credentials` it can see but not read. It writes its
# files to the folder above its `bin`, so here they land in $REGISTER_ROOT.
mkdir -p "$REGISTER_ROOT"
cp -a "$RUNNER_ROOT/bin" "$REGISTER_ROOT/bin"
cd "$REGISTER_ROOT"

# --work is the tmpfs folder itself, not `_work` (which the runner would resolve
# to a symlink under $RUNNER_ROOT): actions/checkout keeps its token in a git
# include that is keyed on the path of the work folder, and git does not follow
# a symlink when matching it, so every fetch would fail for want of credentials.
# The entrypoint refuses a registration with any other work folder.
#
# --disableupdate: the image is the unit that is reviewed and pinned, so the
# runner must never replace itself. The entrypoint refuses a registration
# without it. Not --ephemeral: that registration dies with its first job, and
# this one is reused by a fresh container per job.
"$REGISTER_ROOT/bin/Runner.Listener" configure --unattended \
  --url "https://github.com/$repository" \
  --token "$REGISTRATION_TOKEN" \
  --name "$name" \
  --labels "$labels" --no-default-labels \
  --work /home/runner/state/_work \
  --disableupdate

for file in .runner .credentials .credentials_rsaparams; do
  install -m 0600 "$REGISTER_ROOT/$file" "$CREDENTIALS/$file"
done
echo "registered $name for $repository; registration written to $CREDENTIALS"
