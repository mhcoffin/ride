"""Ride's test runner, started by scripts/test.sh.

Each test runs in its own process. Ordinary tests run in parallel; classes named *TimingTests assert on elapsed time, so they
run one at a time afterwards. Every test the build contains must report a result, or the run fails.

By default the tests are built file by file with optimization on, in their own folder, so an edit recompiles only what it
affects. run.sh packages the app from the same build. --release builds them the way the app ships, which recompiles everything.

A full run that builds first fails if any app function or expression takes too long to type-check; see docs/swift-build-performance.md.

A clean full run is recorded for the exact code it tested. A later full run of the same code, in any folder on this Mac, reports
that pass instead of running the tests again, unless --force is given. See pass_records.py.
"""
import argparse
import filecmp
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from collections import namedtuple
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

sys.dont_write_bytecode = True  # leave no __pycache__ in the checkout
import pass_records
from type_check_time import check_type_checking_time

ROOT = Path(__file__).resolve().parent.parent
LOG_DIR = ROOT / ".build" / "test-logs"
DURATIONS = LOG_DIR / "durations.json"
XCTEST_NAME = re.compile(r"^\w+\.\w+/\w+$")
TIMING_NAME = re.compile(r"TimingTests/")
TEST_TIMEOUT_SECONDS = 900

release_build = False  # otherwise the incremental build that scripts/swift-incremental.sh defines and run.sh also uses

Result = namedtuple("Result", "name status seconds output problem")
running = set()  # live test processes, so an interrupted run leaves none behind
stopping = False


def swift(*args):
    command = [str(ROOT / "scripts" / "swift-incremental.sh"), *args]
    if release_build:
        command = ["swift", *args, "--package-path", str(ROOT), "-c", "release"]
    return subprocess.run(command, stdout=subprocess.PIPE, text=True)


def build_and_list(skip_build):
    """Returns every test in the build. `swift test list` is what builds: `swift build --build-tests` omits @testable support."""
    if not skip_build:
        build = swift("test", "list")
        if build.returncode != 0:
            sys.exit(build.stdout + "\nError: the test build failed.")
    listing = swift("test", "list", "--skip-build")
    names = listing.stdout.split("\n")
    names = [name.strip() for name in names if name.strip()]
    unknown = [name for name in names if not XCTEST_NAME.match(name)]
    if listing.returncode != 0 or not names:
        sys.exit(listing.stdout + "\nError: could not list the tests.")
    if unknown:
        sys.exit("Error: this runner only knows XCTest methods and would leave these out:\n  " + "\n  ".join(unknown))
    return names


def find_bundle():
    location = swift("build", "--show-bin-path")
    if location.returncode != 0 or not location.stdout.strip():
        sys.exit("Error: could not locate the build products.")
    products = Path(location.stdout.strip())
    bundles = list(products.glob("*.xctest"))
    if len(bundles) != 1:
        sys.exit(f"Error: expected one .xctest bundle in {products}, found {len(bundles)}.")
    return bundles[0]


def check_shaders(products):
    """Tests read the shader files copied by the last build, so --skip-build must not quietly test old ones."""
    source = ROOT / "Sources/Ride/Resources/Shaders"
    names = {path.name for path in source.glob("*.metal")}
    copies = [path for path in products.glob("**/Ride_Ride.bundle/**/Shaders") if path.is_dir()]
    for copy in copies:
        if names != {path.name for path in copy.glob("*.metal")} or filecmp.cmpfiles(source, copy, names, shallow=False)[1:] != ([], []):
            sys.exit(f"Error: the built shader files in {copy} do not match {source}. "
                     "Run without --skip-build; if this persists, delete that folder and build again.")
    if not copies:
        sys.exit(f"Error: no built shader files found in {products}.")


def run_one(name, bundle):
    started = time.monotonic()
    home = tempfile.mkdtemp()  # so that no test depends on this user's files
    process = subprocess.Popen(["xcrun", "xctest", "-XCTest", name, str(bundle)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                               env={**os.environ, "CFFIXED_USER_HOME": home})
    running.add(process)
    if stopping:
        process.kill()
    timed_out = False
    try:
        output = process.communicate(timeout=TEST_TIMEOUT_SECONDS)[0]
    except subprocess.TimeoutExpired:
        timed_out = True
        process.kill()
        output = process.communicate()[0]
    finally:
        running.discard(process)
        shutil.rmtree(home, ignore_errors=True)
    output = output.decode(errors="replace")
    seconds = time.monotonic() - started
    # XCTest exits 0 when nothing matched, so only an explicit result line for this very test counts.
    result = re.search(r"Test Case '-\[" + re.escape(name.replace("/", " ")) + r"\]' (passed|failed|skipped) \(", output)
    status = result.group(1) if result and process.returncode == 0 and not timed_out else "failed"
    if timed_out:
        problem = f"Timed out after {TEST_TIMEOUT_SECONDS} s."
    elif not result:
        problem = f"No result was reported (exit code {process.returncode})."
    elif process.returncode != (1 if result.group(1) == "failed" else 0):  # XCTest exits 1 after a failed test
        problem = f"Reported {result.group(1)}, then exited with code {process.returncode}."
    else:
        problem = ""
    (LOG_DIR / (name.replace("/", ".") + ".log")).write_text(output)
    return Result(name, status, seconds, output, problem)


def run_all(names, bundle, jobs):
    global stopping
    results = []
    with ThreadPoolExecutor(jobs) as pool:
        try:
            for future in as_completed([pool.submit(run_one, name, bundle) for name in names]):
                result = future.result()
                results.append(result)
                if result.status != "passed":
                    print(f"{result.status.upper():8}{result.name} ({result.seconds:.1f} s)", flush=True)
        except BaseException:
            stopping = True
            pool.shutdown(wait=False, cancel_futures=True)
            for process in list(running):
                process.kill()
            raise
    return results


def failure_excerpt(result):
    lines = result.output.strip().split("\n")
    errors = [line for line in lines if "error:" in line]
    return "\n".join((errors or lines)[-20:] + ([result.problem] if result.problem else []))


def report_earlier_pass(key):
    """Exits successfully if this exact code already passed."""
    record = pass_records.find(key)
    if record:
        when = time.strftime("%Y-%m-%d at %H:%M", time.localtime(record["passed_at"]))
        print(f"ALREADY PASSED on {when}: {record['summary']}\n"
              "No tests ran now, because exactly this code, with the same settings, tools and system, passed the full suite then.\n"
              f"Results by test: {pass_records.record_path(key)}\n"
              f"Full output: {record['logs']} (unless a later run there replaced it)\n"
              "To run the tests anyway, add --force.")
        sys.exit(0)


def record_pass(key, code, summary, results):
    if any(result.status != "passed" for result in results):
        reason = "some tests were skipped"  # as GPU tests are in some sandboxes, which must not vouch for a normal run
    elif not code.is_unchanged():
        reason = "files changed during the run"
    else:
        reason = pass_records.save(key, summary=summary, logs=str(LOG_DIR), seconds={result.name: round(result.seconds, 2) for result in results})
    print(f"This pass was not recorded: {reason}." if reason else "Recorded: test.sh will report this pass while the code stays the same.")


def main():
    global release_build
    parser = argparse.ArgumentParser(prog="scripts/test.sh", description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--filter", metavar="REGEX", help="only run tests whose Module.Class/method name matches (a partial run)")
    parser.add_argument("--skip-build", action="store_true", help="use the existing test build, even if Swift files changed since (refused if shaders did)")
    parser.add_argument("--release", action="store_true", help="test with the shipped app's compiler settings (slow to build; used for releases)")
    parser.add_argument("--force", action="store_true", help="run everything even if this exact code already passed")
    parser.add_argument("--jobs", type=int, default=os.cpu_count() or 1, help="parallel tests (default: one per CPU core)")
    options = parser.parse_args()
    release_build = options.release
    for interrupt in (signal.SIGINT, signal.SIGTERM):  # unwind on either, so running tests are stopped
        signal.signal(interrupt, lambda number, _: sys.exit(128 + number))

    pass_records.limit_environment()
    code = None
    if options.filter is None and not options.skip_build:  # only a full run of a fresh build can give or use a record
        try:
            code = pass_records.Code(ROOT)
            key = code.key("tests", "release" if options.release else "default")
        except pass_records.Unrecordable as reason:
            print(f"This run cannot use or record passes: {reason}.", flush=True)
    if code and not options.force:
        report_earlier_pass(key)

    started = time.monotonic()
    listed = build_and_list(options.skip_build)
    bundle = find_bundle()
    check_shaders(bundle.parent)
    if not (options.filter or options.release or options.skip_build):
        check_type_checking_time(code, options.force)
    build_seconds = time.monotonic() - started
    selected = [name for name in listed if not options.filter or re.search(options.filter, name)]
    if not selected:
        sys.exit(f"Error: no test matches '{options.filter}'.")
    LOG_DIR.mkdir(parents=True, exist_ok=True)
    try:
        durations = json.loads(DURATIONS.read_text())
    except (OSError, ValueError):
        durations = {}

    timing = [name for name in selected if TIMING_NAME.search(name)]
    ordinary = [name for name in selected if name not in timing]
    ordinary.sort(key=lambda name: -durations.get(name, 1e9))  # longest first, so none is left to finish alone

    jobs = max(1, options.jobs)
    print(f"Running {len(ordinary)} tests, {jobs} at a time...", flush=True)
    started = time.monotonic()
    results = run_all(ordinary, bundle, jobs)
    parallel_seconds = time.monotonic() - started

    if timing:
        others = subprocess.run(["pgrep", "-lx", "Ride|xctest"], stdout=subprocess.PIPE, text=True).stdout.split("\n")
        others = sorted({line.split(" ", 1)[1] for line in others if " " in line})
        if others:
            print(f"Warning: {' and '.join(others)} is also running, which can fail the timing tests.", flush=True)
        print(f"Running {len(timing)} timing tests alone...", flush=True)
    started = time.monotonic()
    results += run_all(timing, bundle, 1)
    timing_seconds = time.monotonic() - started

    durations.update({result.name: round(result.seconds, 2) for result in results})
    DURATIONS.write_text(json.dumps(durations, indent=0, sort_keys=True))

    failed = [result for result in results if result.status == "failed"]
    skipped = [result for result in results if result.status == "skipped"]
    missing = sorted(set(selected) - {result.name for result in results})
    for result in failed:
        print(f"\n--- {result.name}\n{failure_excerpt(result)}")
    if failed:
        print(f"\nFull output: {LOG_DIR}")
        if any(TIMING_NAME.search(result.name) for result in failed):
            print("Re-run timing tests with Ride closed and nothing else running: "
                  f"./scripts/test.sh {'--release ' if options.release else ''}--skip-build --filter TimingTests/")
    if missing:
        print("\nError: no result for " + ", ".join(missing))
    print(f"\nBuild and checks {build_seconds:.0f} s, parallel tests {parallel_seconds:.0f} s, timing tests {timing_seconds:.0f} s.")
    if len(selected) < len(listed):
        print(f"PARTIAL RUN: {len(selected)} of {len(listed)} tests selected.")
    ok = not failed and not missing
    summary = (f"{len(results) - len(failed) - len(skipped)} passed, {len(failed)} failed, {len(skipped)} skipped, "
               f"of {len(listed)} tests.")
    print(f"{'PASSED' if ok else 'FAILED'}: {summary}")
    if ok and code:
        record_pass(key, code, summary, results)
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    main()
