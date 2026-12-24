#!/usr/bin/env python3
"""Hands out private, already compiled copies of the Ride code, so that reviews and experiments need not build from scratch.

  ./scripts/warm-copy.py claim [TREE]    copy a checkout (default: this one) exactly as it is on disk, and print the copy's path
  ./scripts/warm-copy.py release PATH    give a copy back; this deletes it
  ./scripts/warm-copy.py refresh         rebuild the masters from main, if it moved; release also does this in the background
  ./scripts/warm-copy.py status          list the slots
  ./scripts/warm-copy.py clean           delete everything that is not claimed

The compiler only reuses a build at the path where it was made. So there are a few numbered slots with fixed paths, each with a
master: a tree of main that was built in that slot and then moved aside. A claim clones the master back into its slot, then makes
the source files match the caller's. Changed files get a new modification time, so the next build recompiles what they affect.

A claimed path is a link to the slot. It stops working when the claim ends, so nobody can test in a copy that is now someone
else's. A claim ends on release, or when another needs the slot and nothing in it has changed for IDLE_SECONDS. A process that is
setting up a slot holds its lock, as does the test run it starts. If both are killed, in_use() still sees any compilers they left.
"""
import argparse
import contextlib
import ctypes
import fcntl
import os
import secrets
import shutil
import stat
import subprocess
import sys
import time
from pathlib import Path

SCRIPT = Path(__file__).resolve()
ROOT = SCRIPT.parent.parent
HOME = Path(os.environ.get("RIDE_WARM_COPIES") or Path.home() / "Library/Caches/ride-warm-copies").resolve()
FOLDERS = [HOME / name for name in ("slots", "masters", "sources", "stamps", "claims", "locks")]
SLOTS, MASTERS, SOURCES, STAMPS, CLAIMS, LOCKS = FOLDERS
MAX_SLOTS = 8
READY_SLOTS = 4  # refresh builds masters for this many; claims add more only when these are all taken
IDLE_SECONDS = 3600
MAX_MASTER_BYTES = 1_000_000_000  # a new one takes about 350 MB; repeated updates leave old build products behind
WARM_UP = ["./scripts/test.sh", "--filter", "testMetalShadersCompileCleanly"]


def say(message):
    print(message, file=sys.stderr, flush=True)


def output(*command, cwd=None):
    result = subprocess.run(command, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    if result.returncode != 0:
        sys.exit(f"{result.stderr}Error: '{' '.join(command)}' failed.")
    return result.stdout


def try_lock(name):
    """Returns the open lock file, or None if it is taken. The lock lasts until this process and any it passes the file to exit."""
    file = open(LOCKS / name, "w")
    try:
        fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
        return file
    except BlockingIOError:
        file.close()
        return None


def delete(path):
    if path.exists():
        shutil.rmtree(path)


def clone(folder, copy):
    """One system call that takes 0.1 s and either copies the whole folder or nothing. `cp -c -R -p` does the same in 1 to 2 s."""
    library = ctypes.CDLL(None, use_errno=True)
    if library.clonefile(os.fsencode(folder), os.fsencode(copy), 0) != 0:
        sys.exit(f"Error: could not clone {folder} to {copy}: {os.strerror(ctypes.get_errno())}.")


def files_in(root):
    """Every file and link under root, as relative paths, except the build folder."""
    found = set()
    for folder, subfolders, names in os.walk(root):
        if folder == str(root) and ".build" in subfolders:
            subfolders.remove(".build")
        links = [name for name in subfolders if os.path.islink(os.path.join(folder, name))]
        found.update(os.path.relpath(os.path.join(folder, name), root) for name in names + links)
    return found


def checkout_files(tree):
    """What git tracks or would add, plus ignored files among the sources, because SwiftPM compiles those too."""
    listing = output("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", cwd=tree)
    listing += output("git", "ls-files", "-z", "--others", "--", "Sources", "Tests", cwd=tree)
    names = set()
    for name in filter(None, listing.split("\0")):
        path = tree / name
        if path.is_dir() and not path.is_symlink():
            say(f"Note: left out {name}, which is a separate git repository.")
        elif os.path.lexists(path):  # a deleted file stays listed until the deletion is staged
            names.add(name)
    return names


def same_file(a, b):
    if a.is_symlink() or b.is_symlink():
        return a.is_symlink() and b.is_symlink() and os.readlink(a) == os.readlink(b)
    if not b.is_file() or (a.stat().st_mode ^ b.stat().st_mode) & stat.S_IXUSR:
        return False
    return a.read_bytes() == b.read_bytes()


def make_match(slot, tree, names):
    """Makes the slot's files the same as the named files in the tree. Returns how many it had to change."""
    if not same_file(tree / "Package.swift", slot / "Package.swift"):
        delete(slot / ".build")  # otherwise code could still import the leftover build of a target that was removed
    extra = files_in(slot) - names
    for name in extra:
        (slot / name).unlink()
    for folder, _, _ in os.walk(slot, topdown=False):
        if Path(folder).relative_to(slot).parts[:1] != (".build",) and folder != str(slot):
            with contextlib.suppress(OSError):  # not empty
                os.rmdir(folder)
    changed = 0
    for name in names:
        source, copy = tree / name, slot / name
        if same_file(source, copy):
            continue
        changed += 1
        copy.parent.mkdir(parents=True, exist_ok=True)
        if os.path.lexists(copy):
            copy.unlink()
        shutil.copyfile(source, copy, follow_symlinks=False)  # leaves the modification time at now, which the build relies on
        if not source.is_symlink():
            shutil.copymode(source, copy)
    return changed + len(extra)


def toolchain():
    return output("swift", "--version") + output("xcrun", "--show-sdk-path") + output("xcrun", "--show-sdk-build-version")


def main_commit(tree):
    return output("git", "rev-parse", "--verify", "main^{commit}", cwd=tree).strip()


def stamp(slot):
    """What the slot's master was built from: (commit, toolchain), or None without a complete master."""
    try:
        commit, tools = (STAMPS / slot).read_text().split("\n", 1)
        return commit, tools
    except OSError:
        return None


def claims_on(slot):
    return list(CLAIMS.glob(f"{slot}-*"))


def in_use(slot):
    """True while a process still names the slot in its command line, such as a test run that outlived its claim."""
    pattern = f"{HOME.name}/(slots/{slot}(/| |$)|claims/{slot}-)"  # pgrep leaves out itself and the processes that started it
    return subprocess.run(["pgrep", "-f", pattern], stdout=subprocess.DEVNULL).returncode != 1


def is_idle(slot):
    """True if nothing was written to the slot, and it was not claimed, for a while. Builds and tests write logs as they go."""
    paths = claims_on(slot)
    for folder, _, names in os.walk(SLOTS / slot):
        paths += [folder] + [os.path.join(folder, name) for name in names]
    newest = 0.0
    for path in paths:
        with contextlib.suppress(FileNotFoundError):  # the claim can be released, or a build can delete files, at any time
            newest = max(newest, os.lstat(path).st_mtime)
    return newest < time.time() - IDLE_SECONDS


def take(slot, or_idle=True):
    """Returns the slot's lock if nobody is using the slot, after ending any abandoned claim on it. Otherwise returns None."""
    lock = try_lock(slot)
    if not lock:
        return None
    if claims_on(slot) and not (or_idle and is_idle(slot)) or in_use(slot):
        lock.close()
        return None
    for claim in claims_on(slot):
        claim.unlink(missing_ok=True)
    return lock


def build_master(slot, lock, tree, commit, tools):
    """Builds main in the slot and moves the result aside as its master. Starts from the old master if there is a usable one."""
    path, master, sources, old = SLOTS / slot, MASTERS / slot, SOURCES / slot, stamp(slot)
    delete(path)
    delete(sources)
    if old and old[1] == tools and sum(os.lstat(file).st_blocks * 512 for file in master.rglob("*")) < MAX_MASTER_BYTES:
        clone(master, path)
    path.mkdir(exist_ok=True)
    sources.mkdir()
    archive = subprocess.run(["git", "archive", commit], cwd=tree, stdout=subprocess.PIPE, check=True)
    subprocess.run(["tar", "-x", "-C", str(sources)], input=archive.stdout, check=True)
    make_match(path, sources, files_in(sources))
    delete(sources)
    build = subprocess.run(WARM_UP, cwd=path, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, pass_fds=[lock.fileno()])
    if build.returncode != 0:
        say(f"{build.stdout[-3000:]}\nWarning: could not build main ({commit[:7]}) for slot {slot}.")
        return False
    (STAMPS / slot).unlink(missing_ok=True)
    delete(master)
    path.rename(master)
    new = STAMPS / f"{slot}.new"
    new.write_text(f"{commit}\n{tools}")
    new.rename(STAMPS / slot)
    return True


def claim(tree):
    tree = Path(output("git", "rev-parse", "--show-toplevel", cwd=tree).strip())
    if not (tree / "Package.swift").is_file():
        sys.exit(f"Error: {tree} is not a checkout of Ride.")
    commit, tools = main_commit(tree), toolchain()

    def preference(slot):  # built from this main, then from an older one, then not built; unclaimed before abandoned
        built = stamp(slot)
        usable = built is not None and built[1] == tools
        return (not usable, not usable or built[0] != commit, bool(claims_on(slot)), int(slot))

    for slot in sorted(map(str, range(1, MAX_SLOTS + 1)), key=preference):
        lock = take(slot)
        if lock:
            break
    else:
        sys.exit(f"Error: all {MAX_SLOTS} slots are in use. Release one that is no longer needed; see '{SCRIPT} status'.")

    path = SLOTS / slot
    if preference(slot)[0]:
        say(f"Slot {slot} has no usable build yet, so it is being made now. This takes about a minute, once.")
        built = build_master(slot, lock, tree, commit, tools)
    else:
        built = True
    if built:
        delete(path)
        clone(MASTERS / slot, path)
    changed = make_match(path, tree, checkout_files(tree))
    link = CLAIMS / f"{slot}-{secrets.token_hex(3)}"
    link.symlink_to(path)
    base = stamp(slot)
    say(f"Copied {tree}, which differs from the compiled copy" + (f" of {base[0][:7]}" if base else "") + f" in {changed} files.\n"
        f"It has no .git. When done: {SCRIPT} release {link}")
    print(link)


def release(link):
    link = Path(os.path.abspath(link))
    if link.parent.resolve() != CLAIMS or not link.is_symlink():
        sys.exit(f"Error: {link} is not a claimed copy. Pass the path that claim printed; it may have been released already.")
    slot = link.name.split("-")[0]
    link.unlink(missing_ok=True)
    lock = take(slot, or_idle=False)
    if lock:  # otherwise the next claim cleans up
        delete(SLOTS / slot)
        lock.close()
    if (ROOT / ".git").exists():
        with open(HOME / "refresh.log", "a") as log:  # in the background, so that release returns at once
            subprocess.Popen([sys.executable, str(SCRIPT), "refresh"], stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                             start_new_session=True, preexec_fn=lambda: os.nice(10))


def refresh():
    only_one = try_lock("refresh")
    if not only_one:
        sys.exit("Another refresh is running.")
    commit, tools = None, toolchain()
    while commit != main_commit(ROOT):  # again if main moved meanwhile, as the refresh started for that has given up
        commit = main_commit(ROOT)
        for slot in map(str, range(1, MAX_SLOTS + 1)):
            built = stamp(slot)
            if built == (commit, tools) or (built is None and int(slot) > READY_SLOTS):
                continue
            lock = take(slot)
            if not lock:
                say(f"Slot {slot} is in use.")
                continue
            started = time.monotonic()
            if not build_master(slot, lock, ROOT, commit, tools):
                sys.exit(1)
            lock.close()
            say(f"Slot {slot} is ready with {commit[:7]} ({time.monotonic() - started:.0f} s).")


def status():
    for slot in map(str, range(1, MAX_SLOTS + 1)):
        built, claims = stamp(slot), claims_on(slot)
        if built or claims:
            state = ", ".join(f"claimed {(time.time() - os.lstat(claim).st_mtime) / 60:.0f} min ago as {claim}" for claim in claims)
            print(f"{slot}: {'built from ' + built[0][:7] if built else 'not built'}, {state or 'free'}")


def clean():
    for slot in map(str, range(1, MAX_SLOTS + 1)):
        lock = take(slot)
        if lock:
            (STAMPS / slot).unlink(missing_ok=True)
            for folder in (MASTERS, SLOTS, SOURCES):
                delete(folder / slot)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("action", choices=["claim", "release", "refresh", "status", "clean"])
    parser.add_argument("path", nargs="?", type=Path)
    options = parser.parse_args()
    if options.action == "release" and not options.path or options.path and options.action not in ("claim", "release"):
        parser.error("release needs a PATH, claim takes an optional TREE, and the others take none")
    for folder in FOLDERS:
        folder.mkdir(parents=True, exist_ok=True)
    if options.action == "claim":
        claim(options.path or ROOT)
    elif options.action == "release":
        release(options.path)
    else:
        {"refresh": refresh, "status": status, "clean": clean}[options.action]()


if __name__ == "__main__":
    main()
