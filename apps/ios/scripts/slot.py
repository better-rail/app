"""Machine-wide job queue for iOS builds and simulator runs, shared by every worktree. Run it through slot.sh."""

import fcntl
import json
import os
import re
import signal
import subprocess
import sys
import time
from datetime import datetime

SLOT_DIR = os.environ.get("BR_SLOT_DIR", "/tmp/betterrail-slots")
LIMITS = {"build": 2, "sim": 1}
SIM_NAME = "BR-Test"
SIM_RUNTIME = "com.apple.CoreSimulator.SimRuntime.iOS-27-1"
# Preferred models; otherwise the first iPhone the runtime supports (the 27.1 beta runtime only runs the iPhone Duo)
SIM_DEVICE_TYPES = ("iPhone-17-Pro", "iPhone-18-Pro")

IOS_DIR = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
REPO_ROOT = os.path.dirname(os.path.dirname(IOS_DIR))
WORKTREE = os.path.basename(REPO_ROOT)
LOG_DIR = os.path.join(IOS_DIR, ".logs")
# The kinds a job's ancestors hold, so a nested slot.sh doesn't wait on its own parent's lock
HELD_ENV = "BR_SLOT_HELD"

USAGE = """usage: slot.sh build -- <cmd...>   at most 2 at once (xcodebuild, swift build/test)
       slot.sh sim -- <cmd...>     at most 1 at once, also holds a build slot; exports SIM_UDID (BR-Test)
       slot.sh status              held and queued slots"""


def say(message):
    print(f"slot: {message}", flush=True)


def lock_path(kind, index):
    return os.path.join(SLOT_DIR, f"{kind}.{index}.lock")


def try_lock(kind):
    for index in range(LIMITS[kind]):
        fd = os.open(lock_path(kind, index), os.O_RDWR | os.O_CREAT, 0o666)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            os.close(fd)
            continue
        return fd
    return None


def acquire(kind, info):
    fd = try_lock(kind)
    if fd is None:
        queue_file = os.path.join(SLOT_DIR, "queue", f"{os.getpid()}-{kind}.json")
        with open(queue_file, "w") as f:
            json.dump(info, f)
        say(f"queued for a {kind} slot (all {LIMITS[kind]} busy; `slot.sh status` lists them)")
        try:
            while fd is None:
                time.sleep(1)
                fd = try_lock(kind)
        finally:
            os.unlink(queue_file)
    # The holder's details, for `status`; the kernel drops the lock itself if this process dies
    os.ftruncate(fd, 0)
    os.pwrite(fd, json.dumps(info).encode(), 0)
    return fd


def simctl(*args):
    return subprocess.run(["xcrun", "simctl", *args], check=True, capture_output=True, text=True).stdout


def ensure_simulator():
    devices = json.loads(simctl("list", "devices", "-j"))["devices"].get(SIM_RUNTIME, [])
    device = next((d for d in devices if d["name"] == SIM_NAME and d.get("isAvailable", True)), None)
    if device is None:
        runtimes = json.loads(simctl("list", "runtimes", "-j"))["runtimes"]
        runtime = next((r for r in runtimes if r["identifier"] == SIM_RUNTIME), None)
        if runtime is None:
            raise RuntimeError(f"runtime {SIM_RUNTIME} is not installed")
        iphones = [d["identifier"] for d in runtime.get("supportedDeviceTypes", []) if ".iPhone" in d["identifier"]]
        preferred = [t for name in SIM_DEVICE_TYPES for t in iphones if t.endswith("." + name)]
        if not preferred and not iphones:
            raise RuntimeError(f"{SIM_RUNTIME} supports no iPhone")
        device_type = (preferred or iphones)[0]
        say(f"creating simulator {SIM_NAME} ({device_type.rsplit('.', 1)[-1]})")
        udid = simctl("create", SIM_NAME, device_type, SIM_RUNTIME).strip()
        state = "Shutdown"
    else:
        udid, state = device["udid"], device["state"]
    if state != "Booted":
        say(f"booting {SIM_NAME} ({udid})")
        simctl("bootstatus", udid, "-b")
    return udid


DIAGNOSTIC = re.compile(r"^(/[^:]+):\d+(?::\d+)?: (?:fatal )?(error|warning): ")
BARE_ERROR = re.compile(r"^(?:[\w.-]+: )?(?:fatal )?error: |^ld: ")
TEST_LINE = re.compile(
    r"✘|Test Case '.*' failed|Test case '.*' failed|Test run with \d+ tests?|Executed \d+ tests?|\*\* (BUILD|TEST|ARCHIVE) \w+ \*\*"
)
DEPENDENCY_DIRS = ("/.build/", "/DerivedData/", "/SourcePackages/", "/checkouts/")
ANSI = re.compile(r"\x1b\[[0-9;]*m")


def clip(line, width=400):
    return line if len(line) <= width else line[:width] + " …"


def is_own_file(path):
    real = os.path.realpath(path)
    return real.startswith(REPO_ROOT + os.sep) and not any(d in real for d in DEPENDENCY_DIRS)


def summarize(log_path, failed):
    with open(log_path, errors="replace") as f:
        lines = [clip(ANSI.sub("", line.rstrip("\n"))) for line in f]
    picked, seen = [], set()
    for line in lines:
        match = DIAGNOSTIC.match(line)
        keep = is_own_file(match.group(1)) if match else bool(BARE_ERROR.match(line) or TEST_LINE.search(line))
        if keep and line not in seen:
            seen.add(line)
            picked.append(line)
    if len(picked) > 80:
        picked = picked[:80] + [f"… {len(picked) - 80} more in the log"]
    for line in picked:
        print(line)
    if failed and lines:
        print("--- last 30 lines ---")
        for line in lines[-30:]:
            print(line)


def run(kind, cmd):
    inherited = {k for k in os.environ.get(HELD_ENV, "").split(",") if k}
    if kind in inherited:
        # The enclosing job already holds this kind of slot (a sim job holds a build slot too): run inside it
        say(f"already inside a {kind} slot; running directly")
        try:
            os.execvp(cmd[0], cmd)
        except OSError as error:
            say(f"cannot run {cmd[0]}: {error}")
            return 127
    if inherited:
        say(f"can't take a {kind} slot inside a {','.join(sorted(inherited))} job: it could deadlock. Run it as its own slot.sh job.")
        return 2
    os.makedirs(os.path.join(SLOT_DIR, "queue"), exist_ok=True)
    started = datetime.now()
    info = {"pid": os.getpid(), "worktree": WORKTREE, "cwd": os.getcwd(), "cmd": " ".join(cmd), "since": started.isoformat()}
    held = []
    if kind == "sim":
        held.append(acquire("sim", info))
    held.append(acquire("build", info))
    waited = (datetime.now() - started).total_seconds()

    env = dict(os.environ)
    env[HELD_ENV] = "sim,build" if kind == "sim" else "build"
    if kind == "sim":
        try:
            env["SIM_UDID"] = ensure_simulator()
        except subprocess.CalledProcessError as error:
            say(f"simulator setup failed: {(error.stderr or '').strip()}")
            return 1
        except RuntimeError as error:
            say(f"simulator setup failed: {error}")
            return 1

    os.makedirs(LOG_DIR, exist_ok=True)
    name = re.sub(r"[^\w.-]+", "_", os.path.basename(cmd[0]))[:40]
    log_path = os.path.join(LOG_DIR, f"{datetime.now():%Y%m%d-%H%M%S}-{WORKTREE}-{kind}-{name}-{os.getpid()}.log")
    begin = time.monotonic()
    with open(log_path, "wb") as log:
        log.write(f"$ {' '.join(cmd)}\n# cwd {os.getcwd()}\n".encode())
        if "SIM_UDID" in env and kind == "sim":
            log.write(f"# SIM_UDID {env['SIM_UDID']}\n".encode())
        log.flush()
        # A holder process keeps the locks until the command exits, even if this wrapper is killed
        holder = [sys.executable, "-I", os.path.realpath(__file__), "_hold", ",".join(map(str, held)), "--", *cmd]
        proc = subprocess.Popen(
            holder, stdout=log, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, env=env, start_new_session=True, pass_fds=held
        )

        def forward(signum, _frame):
            try:
                os.killpg(proc.pid, signum)
            except ProcessLookupError:
                pass

        for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            signal.signal(signum, forward)
        code = proc.wait()
    if code < 0:
        code = 128 - code
    queued = f", queued {waited:.0f}s" if waited >= 1 else ""
    say(f"{kind} job exited {code} after {time.monotonic() - begin:.1f}s{queued}")
    print(f"log: {log_path}")
    summarize(log_path, code != 0)
    return code


def hold(cmd):
    """Runs in the holder process: owns the inherited lock fds (not passed on) and waits for the command."""
    try:
        proc = subprocess.Popen(cmd)
    except OSError as error:
        say(f"cannot run {cmd[0]}: {error}")
        return 127
    # The wrapper signals the whole process group, so the command gets it too; keep the locks until it has exited
    for signum in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(signum, lambda *_: None)
    code = proc.wait()
    return 128 - code if code < 0 else code


def status():
    os.makedirs(os.path.join(SLOT_DIR, "queue"), exist_ok=True)
    now = datetime.now()
    for kind, limit in LIMITS.items():
        print(f"{kind} slots ({limit}):")
        for index in range(limit):
            path = lock_path(kind, index)
            fd = os.open(path, os.O_RDWR | os.O_CREAT, 0o666)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                print(f"  #{index} free")
            except BlockingIOError:
                try:
                    with open(path) as f:
                        info = json.load(f)
                    since = datetime.fromisoformat(info["since"])
                    elapsed = int((now - since).total_seconds())
                    print(f"  #{index} {info['worktree']} pid {info['pid']}, {elapsed}s: {info['cmd']}")
                except (OSError, ValueError, KeyError):
                    print(f"  #{index} held")
            finally:
                os.close(fd)
    queued = []
    queue_dir = os.path.join(SLOT_DIR, "queue")
    for entry in sorted(os.listdir(queue_dir)):
        path = os.path.join(queue_dir, entry)
        try:
            with open(path) as f:
                info = json.load(f)
            os.kill(info["pid"], 0)
        except ProcessLookupError:
            os.unlink(path)
            continue
        except (OSError, ValueError, KeyError):
            continue
        kind = entry.rsplit("-", 1)[-1].removesuffix(".json")
        queued.append(f"  {info['worktree']} pid {info['pid']} waits for {kind}: {info['cmd']}")
    print("queued:" if queued else "queued: none")
    for line in queued:
        print(line)
    return 0


def main(argv):
    if argv[:1] == ["status"]:
        return status()
    if argv[:1] == ["_hold"] and argv[2:3] == ["--"]:
        return hold(argv[3:])
    if len(argv) < 2 or argv[0] not in LIMITS:
        print(USAGE, file=sys.stderr)
        return 2
    cmd = argv[2:] if argv[1] == "--" else argv[1:]
    if not cmd:
        print(USAGE, file=sys.stderr)
        return 2
    return run(argv[0], cmd)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
