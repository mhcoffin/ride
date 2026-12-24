#!/usr/bin/env bash
# Usage: swift-incremental.sh <swift subcommand> [options]. Runs it on the incremental build in .build/tests.
#
# The only place these settings are defined: test.sh and run.sh both use them, so whichever runs second has nothing to compile.
#
# SwiftPM's release configuration always compiles a module as one unit, so optimized incremental builds start from debug.
# That defines DEBUG: app and test code must not branch on it, or the tests would check something that never ships.
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)" # as run_tests.py resolves it: another spelling of the path would rebuild everything
unset NO_COLOR # Codex sets it. It becomes a compiler flag, so every switch between shells with and without it would rebuild.
exec swift "$@" --package-path "$ROOT_DIR" -c debug -Xswiftc -O --scratch-path "$ROOT_DIR/.build/tests"
