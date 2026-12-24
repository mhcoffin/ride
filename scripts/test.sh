#!/usr/bin/env bash
# Runs the release test suite: ordinary tests in parallel, then the *TimingTests classes alone. See --help.
exec python3 "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/run_tests.py" "$@"
