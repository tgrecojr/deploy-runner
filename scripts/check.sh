#!/usr/bin/env bash
# Everything CI runs, locally. Stops at the first failure.
#
#   scripts/check.sh            lint, hook tests, build, smoke test
#   scripts/check.sh --quick    lint and hook tests only (no Docker)
set -euo pipefail
cd "$(dirname "$0")/.."

shellcheck src/*.sh src/hooks/*.sh tests/*.sh scripts/*.sh
if command -v actionlint >/dev/null; then actionlint; fi
bash tests/test_hooks.sh

[ "${1:-}" = --quick ] && exit 0

docker build -t deploy-runner:dev .
bash tests/smoke.sh deploy-runner:dev
