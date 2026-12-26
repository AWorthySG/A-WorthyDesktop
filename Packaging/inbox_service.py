"""Manage the signed Desktop bundle's optional, per-user Inbox renewal job."""
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

LABEL = "sg.aworthy.desktop.inbox-renewal"
ROOT = Path.home() / "Library/Application Support/A-Worthy Desktop/InboxRenewal"
AGENT = Path.home() / "Library/LaunchAgents" / (LABEL + ".plist")
DOMAIN = "gui/" + str(os.getuid())
WORKER = ROOT / "inbox_renewal.py"
SOURCE = Path(__file__).with_name("inbox_renewal.py")


def job():
    # A short scheduler tick. The worker checks its local deadline before contacting Xcode.
    return dict(Label=LABEL, ProgramArguments=["/usr/bin/python3", "-I", "-B", str(WORKER), "--background"],
                RunAtLoad=True, StartInterval=120, ProcessType="Background",
                LimitLoadToSessionType="Aqua", AssociatedBundleIdentifiers=["sg.aworthy.desktop"],
                StandardOutPath="/dev/null", StandardErrorPath="/dev/null")


def launch(*args):
    return subprocess.run(["/bin/launchctl", *args], stdin=subprocess.DEVNULL,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=15).returncode == 0


def replace(path, data):
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        f.write(data)
    os.replace(f.name, path)


def manage(option):
    if AGENT.is_symlink() or ROOT.is_symlink() or WORKER.is_symlink():
        return False
    exists = AGENT.is_file()
    if exists and plistlib.loads(AGENT.read_bytes()) != job():
        return False  # An independently configured job must not be overwritten.
    if not exists and option in ("--refresh", "--status"):
        return False
    target = DOMAIN + "/" + LABEL
    loaded = launch("print", target)
    if option == "--remove":
        if not exists:
            return not loaded
        if loaded and not launch("bootout", target):
            return False
        AGENT.unlink()
        WORKER.unlink(missing_ok=True)
        return True
    if not (ROOT / "config.json").is_file() or (loaded and not exists):
        return False
    data = SOURCE.read_bytes()
    current = WORKER.is_file() and WORKER.read_bytes() == data
    if option == "--status":
        return exists and loaded and current
    if option == "--refresh" and not loaded:
        return False  # Respect a job disabled in macOS settings.
    if not current:
        replace(WORKER, data)
    if loaded:
        return True
    if not exists:
        AGENT.parent.mkdir(parents=True, exist_ok=True)
        replace(AGENT, plistlib.dumps(job()))
    if launch("bootstrap", DOMAIN, str(AGENT)):
        return True
    if not exists and not launch("print", target):
        AGENT.unlink(missing_ok=True)
    return False


if __name__ == "__main__":
    os.umask(0o077)
    if len(sys.argv) != 2 or sys.argv[1] not in ("--install", "--refresh", "--remove", "--status"):
        sys.exit(64)
    try:
        ok = manage(sys.argv[1])
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError):
        ok = False
    sys.exit(0 if ok else 1)
