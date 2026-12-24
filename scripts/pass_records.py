"""Remembers which exact code has passed, so that scripts/test.sh need not test it again. Every copy of Ride on this Mac shares it.

A record's name is a digest of everything that can change the result: the content of the code, the tools, the system and the
environment. Any difference leads to another name, so no record is found and the tests run. When unsure whether something
matters, include it: a needless run is cheap and a false pass is not.
"""
import hashlib
import json
import os
import subprocess
import tempfile
import time
from pathlib import Path

FOLDER = Path.home() / "Library/Caches/ride-test-passes"
KEEP_SECONDS = 14 * 24 * 3600

# Everything else in the checkout counts, tracked by Git or not. These are build outputs and documents, which no test reads.
# So are .DS_Store files and scripts/__pycache__.
IGNORED_AT_TOP = {".git", ".build", "build", "dist", "DerivedData", "previews", "docs", "AGENTS.md", "README.md", "REVIEW_LOG.md"}

# Builds and tests see only these environment variables, so no other can affect a result unnoticed. The first group differs
# between agents without changing results; the second is part of the digest.
HARMLESS_VARIABLES = {"USER", "LOGNAME", "SHELL", "TMPDIR"}
COUNTED_VARIABLES = {"PATH", "HOME", "TZ", "DEVELOPER_DIR", "SDKROOT", "TOOLCHAINS"}
COUNTED_PREFIXES = ("RIDE_", "MTL_", "METAL_", "DYLD_", "SWIFT", "CLANG_", "XC")


class Unrecordable(Exception):
    """The code cannot be identified with certainty, so its result must not be recorded or looked up."""


def limit_environment():
    for name in list(os.environ):
        if name not in HARMLESS_VARIABLES | COUNTED_VARIABLES and not name.startswith(COUNTED_PREFIXES):
            del os.environ[name]
    os.environ["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin"  # PATH differs between agents, and tests start other programs
    if "SDKROOT" not in os.environ:  # Apple's python3 sets it and others do not, so without this the digest would differ
        sdk = subprocess.run(["xcrun", "--show-sdk-path"], stdout=subprocess.PIPE, text=True)
        if sdk.returncode == 0:
            os.environ["SDKROOT"] = sdk.stdout.strip()


def output_of(*command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    if result.returncode != 0 or not result.stdout.strip():
        raise Unrecordable(f"`{' '.join(command)}` failed")
    return result.stdout


class Code:
    """The checkout as it is now, with the machine it runs on."""

    def __init__(self, root):
        self.root = root
        self.files = {}  # path: digest of the content, and whether it is executable
        self.stamps = {}  # path: file dates and identity, which reveal an edit even if it was undone
        if any(name.startswith("RIDE_") for name in os.environ):
            raise Unrecordable("a RIDE_ variable is set, which can make tests read or write other files")
        try:
            self.read()
        except OSError as error:
            raise Unrecordable(str(error))
        # Apple's `swift --version` fails in a read-only sandbox, where its frontend still works.
        self.machine = [output_of("xcrun", "swift-frontend", "--version"), output_of("xcrun", "--show-sdk-build-version"),
                        output_of("sw_vers"), os.path.realpath("/etc/localtime"),
                        sorted((name, value) for name, value in os.environ.items() if name not in HARMLESS_VARIABLES)]

    def read(self):
        def fail(error):
            raise error
        for folder, subfolders, names in os.walk(self.root, onerror=fail):
            ignored = {str(self.root): IGNORED_AT_TOP, str(self.root / "scripts"): {"__pycache__"}}.get(folder, set())
            subfolders[:] = [name for name in subfolders if name not in ignored]
            if folder != str(self.root):  # builds add folders to the root
                self.stamps[folder] = os.stat(folder).st_mtime_ns
            for name in subfolders + [name for name in names if name not in ignored and name != ".DS_Store"]:
                path = os.path.join(folder, name)
                if os.path.islink(path) or not (os.path.isdir(path) or os.path.isfile(path)):
                    raise Unrecordable(f"{path} is a link or special file, which can lead outside the checkout")
                if name in subfolders:
                    continue
                with open(path, "rb") as file:
                    digest = hashlib.sha256(file.read()).hexdigest()
                    status = os.fstat(file.fileno())
                self.files[os.path.relpath(path, self.root)] = [digest, bool(status.st_mode & 0o100)]
                self.stamps[path] = [status.st_ino, status.st_mtime_ns, status.st_ctime_ns]

    def key(self, kind, *settings, files=None):
        """Names the record for this code. `files` limits it to those paths; the default is all of them."""
        contents = sorted(self.files.items()) if files is None else [(path, self.files[path]) for path in sorted(files)]
        return f"{kind}-{hashlib.sha256(json.dumps([settings, self.machine, contents]).encode()).hexdigest()[:32]}"

    def is_unchanged(self):
        try:
            now = Code(self.root)
        except Unrecordable:
            return False
        return (now.files, now.stamps, now.machine) == (self.files, self.stamps, self.machine)


def record_path(key):
    return FOLDER / f"{key}.json"


def find(key):
    """Returns the record of an earlier pass, or None."""
    try:
        record = json.loads(record_path(key).read_text())
        return record if 0 <= time.time() - record["passed_at"] < KEEP_SECONDS else None
    except (OSError, ValueError, KeyError, TypeError):
        return None


def save(key, **details):
    """Records a pass, and removes old records. Returns why it could not (a sandbox may not allow it), or None."""
    for old in FOLDER.glob("*"):
        try:
            if time.time() - old.stat().st_mtime > KEEP_SECONDS:
                old.unlink()
        except OSError:
            pass  # another run removed it first, or this is a sandbox
    try:
        FOLDER.mkdir(parents=True, exist_ok=True)
        with tempfile.NamedTemporaryFile("w", dir=FOLDER, prefix="unfinished-", delete=False) as file:
            json.dump({"passed_at": time.time(), **details}, file, indent=1)
        os.replace(file.name, record_path(key))  # in one step, so nobody can read half a record
    except OSError as error:
        return str(error)
