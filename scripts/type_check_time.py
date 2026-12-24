"""Finds app code that takes too long to type-check, for scripts/run_tests.py. See docs/swift-build-performance.md.

A pass is recorded for the content of the app's Swift files and of this file, so keep everything that affects the result here."""
import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

import pass_records

ROOT = Path(__file__).resolve().parent.parent

# On an M2 Ultra the slowest function takes about 1500 ms (1900 ms with every core busy) and the slowest expression 250 ms.
FUNCTION_LIMIT_MS = 2500
EXPRESSION_LIMIT_MS = 1000  # also covers property initializers, which belong to no function
SLOW_CODE = re.compile(r"^(.+?\.swift:\d+):\d+: warning: (.+) took (\d+)ms to type-check", re.MULTILINE)


def app_targets():
    """Returns every target except the tests, each after the targets it imports, so that a new one is never left unchecked."""
    description = subprocess.run(["swift", "package", "--package-path", str(ROOT), "describe", "--type", "json"],
                                 stdout=subprocess.PIPE, text=True)
    if description.returncode != 0:
        sys.exit(description.stdout + "\nError: could not list the package's targets.")
    waiting = [target for target in json.loads(description.stdout)["targets"] if target["type"] != "test"]
    ordered = []
    while waiting:
        names = {target["name"] for target in waiting}
        ready = [target for target in waiting if names.isdisjoint(target.get("target_dependencies", []))]
        ordered += ready
        waiting = [target for target in waiting if target not in ready]
    return ordered


def time_type_checking(targets):
    """Returns {code: milliseconds} for app code over a limit. A separate pass, as builds only warn about files they recompile."""
    output = ""
    with tempfile.TemporaryDirectory() as modules:
        for target in targets:  # emitting a module type-checks it in full, and the targets that import it need the result
            name = target["name"]
            sources = [str(ROOT / target["path"] / source) for source in target["sources"]]
            check = subprocess.run(["swiftc", "-emit-module", "-emit-module-path", f"{modules}/{name}.swiftmodule", "-I", modules,
                                    "-enable-batch-mode", "-j", str(os.cpu_count() or 1), "-module-name", name,
                                    "-package-name", "ride", "-swift-version", "5", "-target", "arm64-apple-macos14.0",
                                    "-Xfrontend", f"-warn-long-function-bodies={FUNCTION_LIMIT_MS}",
                                    "-Xfrontend", f"-warn-long-expression-type-checking={EXPRESSION_LIMIT_MS}", *sources],
                                   cwd=modules, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)  # swiftc leaves files in cwd
            if check.returncode != 0:
                sys.exit(check.stdout + f"\nError: the type-checking time check could not compile the target {name}. If it needs "
                         "other compiler settings than the rest, time_type_checking() in scripts/type_check_time.py must use them.")
            output += check.stdout.replace(f"{ROOT}/", "")
    slow = {}
    for place, code, ms in SLOW_CODE.findall(output):  # one expression can be timed several times
        slow[f"{place} {code}"] = max(int(ms), slow.get(f"{place} {code}", 0))
    return slow


def check_type_checking_time(code, force):
    """`code` is the pass_records.Code being tested, or None if passes cannot be recorded."""
    targets = app_targets()
    if code:
        files = [os.path.join(target["path"], source) for target in targets for source in target["sources"]]
        settings = [[target["name"], target["path"], target["sources"]] for target in targets]
        try:
            key = code.key("type-check", settings, files=files + ["scripts/type_check_time.py"])
        except KeyError:  # a file appeared since the run started
            code = None
    if code and not force and pass_records.find(key):
        print("Type-checking time: this app code already passed, so it was not checked again.", flush=True)
        return
    slow = time_type_checking(targets)
    if slow:  # measure again, so that only code that is slow both times counts
        again = time_type_checking(targets)
        slow = {place: min(ms, again[place]) for place, ms in slow.items() if place in again}
    if slow:
        listing = "\n".join(f"  {ms} ms  {place}" for place, ms in sorted(slow.items(), key=lambda item: -item[1]))
        sys.exit(f"Error: this code is too slow to type-check (limits: {FUNCTION_LIMIT_MS} ms per function, {EXPRESSION_LIMIT_MS} ms per "
                 f"expression), which slows every build:\n{listing}\n"
                 "See docs/swift-build-performance.md for the usual causes and fixes. Do not raise the limits.\n"
                 "If your change did not touch this code, run again when the machine is less busy.")
    if code and code.is_unchanged():
        pass_records.save(key)
