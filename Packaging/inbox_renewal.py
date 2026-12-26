"""Local Xcode worker for A-Worthy Desktop. No Apple credentials or messages are read."""
import argparse
import contextlib
import datetime
import fcntl
import hashlib
import io
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import uuid
import zipfile

HOME = Path.home()
ROOT = HOME / "Library/Application Support/A-Worthy Desktop/InboxRenewal"
CACHE = HOME / "Library/Developer/Xcode/UserData/Provisioning Profiles"
APP = "sg.aworthy.inbox.air"
TARGETS = (APP, APP + ".widget")
PROJECT = "A-Worthy Inbox.xcodeproj"
WINDOW = 48 * 3600
RETRY = 2 * 3600
# A phone can be visible to Xcode while a lock or trust prompt blocks installation.
LINK_BACKOFF = 10 * 60
UNLOCK = "Unlock your iPhone Air and keep it connected to finish installing."
PAIR = "Check the paired iPhone Air and enable Developer Mode before trying again."
CONNECT = "Connect your paired iPhone Air by Wi-Fi or cable and unlock it."
SIGN = "Check the Personal Team in Xcode and your internet connection."
UNKNOWN = "Couldn’t verify both Inbox profiles on the phone. Check the installation in Xcode."


class RenewalError(Exception):
    pass


class Paused(Exception):
    pass


def ensure_enabled():
    if (ROOT / "paused").exists():
        raise Paused()


def require(condition, reason):
    if not condition:
        raise RenewalError(reason)


def earliest(profiles):
    return min(profiles[k]["expiry"] for k in TARGETS)


def due(profiles, now):
    return earliest(profiles) <= now + WINDOW


def advanced(previous, candidate, now):
    return not due(candidate, now) and all(
        candidate[k]["expiry"] > previous[k]["expiry"] and
        candidate[k]["uuid"].lower() != previous[k]["uuid"].lower() for k in TARGETS)


def verify_device(details, device):
    hw = details.get("hardwareProperties", {})
    require(hw.get("udid") == device and hw.get("marketingName") == "iPhone Air" and
            hw.get("reality") == "physical" and
            details.get("connectionProperties", {}).get("pairingState") == "paired" and
            details.get("deviceProperties", {}).get("developerModeStatus") == "enabled", PAIR)


def verify_install(records, expected, team):
    for key in TARGETS:
        target = expected[key]
        rows = [p for p in records if p.get("teamIdentifier") == team and
                p.get("uuid", "").lower() == target["uuid"].lower()]
        require(len(rows) == 1 and rows[0].get("hasExpired") is False, UNKNOWN)
        try:
            stamp = datetime.datetime.fromisoformat(rows[0]["expirationDate"].replace("Z", "+00:00"))
            require(stamp.timestamp() == target["expiry"], UNKNOWN)
        except (KeyError, ValueError, TypeError, AttributeError) as exc:
            raise RenewalError(UNKNOWN) from exc


def save(name, value):
    dest = ROOT / name
    with tempfile.NamedTemporaryFile(dir=ROOT, delete=False) as f:
        f.write(json.dumps(value).encode())
    os.replace(f.name, dest)


def run(args, failure, timeout=30):
    # Keep verbose Xcode output (including signing and pairing details) out of logs.
    try:
        return subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                              stderr=subprocess.DEVNULL, timeout=timeout, check=True).stdout
    except (subprocess.SubprocessError, OSError) as exc:
        raise RenewalError(failure) from exc


def phone(device, action, *args, timeout=20, failure=CONNECT, retry=True):
    cmd = ["/usr/bin/xcrun", "devicectl", "device", *action.split(), "--device", device,
           "--timeout", str(timeout), "--json-output", "-", *args]
    try:
        return json.loads(run(cmd, failure, timeout + (10 if retry else 2)))["result"]
    except RenewalError:
        # The first connection to a sleeping wireless phone sometimes times out.
        if not retry or (not action.startswith("info ") and action != "profile list"):
            raise
        return json.loads(run(cmd, failure, timeout + 10))["result"]


def device_id(cfg):
    device = cfg["device"]
    require(re.fullmatch(r"[0-9a-fA-F][0-9a-fA-F-]{15,48}", device), PAIR)
    return device


def reachable(cfg):
    # Read only the paired device details. No app listing, signing, builds or installs.
    try:
        device = device_id(cfg)
        verify_device(phone(device, "info details", timeout=5, retry=False), device)
        return True
    except (RenewalError, KeyError, TypeError, AttributeError, ValueError):
        return False


def inspect_phone(cfg):
    device = device_id(cfg)
    verify_device(phone(device, "info details"), device)
    apps = phone(device, "info apps", "--bundle-id", APP)["apps"]
    require(len(apps) == 1 and apps[0].get("bundleIdentifier") == APP and
            apps[0].get("builtByDeveloper") is True and
            (apps[0].get("version"), apps[0].get("bundleVersion")) == (cfg["version"], cfg["build"]),
            "Inbox is missing or its version has changed. Pair the new build before renewing.")
    return phone(device, "profile list", "--type", "provisioning")["provisioningProfiles"]


def profile(path, key, device, team):
    p = plistlib.loads(run(["/usr/bin/security", "cms", "-D", "-i", path], SIGN))
    ent = p["Entitlements"]
    require(p.get("IsXcodeManaged") and p.get("LocalProvision") and
            p.get("TeamIdentifier") == [team] and device in p["ProvisionedDevices"] and
            ent.get("application-identifier") == team + "." + key and ent.get("get-task-allow"), SIGN)
    expiry = p["ExpirationDate"].replace(tzinfo=datetime.timezone.utc).timestamp()
    return {"uuid": str(uuid.UUID(p["UUID"])), "expiry": expiry}


def inspect_build(app, device, team=None):
    run(["/usr/bin/codesign", "--verify", "--strict", "--deep", app], SIGN)
    widget = app / "PlugIns/AWorthyInboxWidget.appex"
    info = plistlib.loads((app / "Info.plist").read_bytes())
    if team is None:
        p = plistlib.loads(run(["/usr/bin/security", "cms", "-D", "-i",
                               app / "embedded.mobileprovision"], SIGN))
        team = p["TeamIdentifier"][0]
    require(re.fullmatch("[A-Z0-9]{10}", team), SIGN)
    profiles = {}
    for key, bundle in zip(TARGETS, (app, widget)):
        data = plistlib.loads((bundle / "Info.plist").read_bytes())
        require(data["CFBundleIdentifier"] == key and data["CFBundleVersion"] == info["CFBundleVersion"]
                and data["CFBundleShortVersionString"] == info["CFBundleShortVersionString"], SIGN)
        profiles[key] = profile(bundle / "embedded.mobileprovision", key, device, team)
    return dict(team=team, device=device, profiles=profiles, version=info["CFBundleShortVersionString"],
                build=info["CFBundleVersion"])


def configure(project, app, device):
    # Enrol only a signed build whose two exact profiles can be matched on this phone.
    cfg = inspect_build(app, device)
    verify_install(inspect_phone(cfg), cfg["profiles"], cfg["team"])
    # Never build from a moving checkout or sync folder in the background.
    paths = [project / "InboxCounts.entitlements", project / PROJECT / "project.pbxproj",
             project / PROJECT / "xcshareddata/xcschemes/A-Worthy Inbox.xcscheme"]
    for directory in ("Inbox", "Widget"):
        paths.extend(p for p in (project / directory).rglob("*") if p.is_file() and p.name != ".DS_Store")
    bell = project / "Inbox/Resources/Assets.xcassets/bell.imageset/bell@2x.png"
    data = io.BytesIO()
    with zipfile.ZipFile(data, "w", zipfile.ZIP_DEFLATED) as archive:
        for p in paths:
            require(not p.is_symlink() and project.resolve() in p.resolve().parents, SIGN)
            archive.write(p, p.relative_to(project))
    cfg["digest"] = hashlib.sha256(data.getvalue()).hexdigest()
    with tempfile.NamedTemporaryFile(dir=ROOT, delete=False) as tmp:
        tmp.write(data.getvalue())
    os.replace(tmp.name, ROOT / "Source.zip")
    if bell.is_file():
        shutil.copyfile(bell, ROOT / "bell.png")
    save("config.json", cfg)
    return cfg


def restore_cache(cfg):
    # Also recover if a previous build was interrupted. Never replace a profile Xcode wrote.
    for item in list(cfg["profiles"].values()) + list(cfg.get("previous", {}).values()):
        filename = str(uuid.UUID(item["uuid"])) + ".mobileprovision"
        saved, original = ROOT / filename, CACHE / filename
        if saved.is_file():
            if not original.exists():
                saved.rename(original)
            elif saved.read_bytes() == original.read_bytes():
                saved.unlink()


@contextlib.contextmanager
def request_fresh_profiles(cfg):
    # During a build, set aside only the matched app/widget cache entries for the
    # current and preceding installations. Never revoke profiles or remove them on iOS.
    try:
        for key, item in list(cfg["profiles"].items()) + list(cfg.get("previous", {}).items()):
            filename = str(uuid.UUID(item["uuid"])) + ".mobileprovision"
            original, saved = CACHE / filename, ROOT / filename
            if original.is_file():
                require(not original.is_symlink() and not saved.exists() and
                        profile(original, key, cfg["device"], cfg["team"]) == item, SIGN)
                original.rename(saved)
        yield
    finally:
        restore_cache(cfg)


def build(cfg, stage):
    source = (ROOT / "Source.zip").read_bytes()
    require(hashlib.sha256(source).hexdigest() == cfg["digest"], "Reconfigure the Inbox source copy.")
    with zipfile.ZipFile(io.BytesIO(source)) as archive:
        archive.extractall(stage)
    derived = stage / "Build"
    with request_fresh_profiles(cfg):
        run(["/usr/bin/xcodebuild", "-quiet", "-project", stage / PROJECT, "-scheme", "A-Worthy Inbox",
             "-configuration", "Debug", "-destination", "platform=iOS,id=" + cfg["device"],
             "-derivedDataPath", derived, "-allowProvisioningUpdates", "-allowProvisioningDeviceRegistration",
             "CODE_SIGN_STYLE=Automatic",
             "DEVELOPMENT_TEAM=" + cfg["team"], "build"], SIGN, 300)
    app = derived / "Build/Products/Debug-iphoneos/AWorthyInbox.app"
    new = inspect_build(app, cfg["device"], cfg["team"])
    require((new["version"], new["build"]) == (cfg["version"], cfg["build"]), SIGN)
    return app, new["profiles"]


def complete(cfg, records):
    verify_install(records, cfg["pending"], cfg["team"])
    cfg["previous"] = cfg["profiles"]
    cfg["profiles"] = cfg.pop("pending")
    save("config.json", cfg)
    shutil.rmtree(ROOT / "Ready.app", ignore_errors=True)
    # Paired devices get a 24-hour fallback reminder. Do not raise the app window.
    try:
        # This build's report path refreshes the reminder even when the scene is inactive.
        # It never schedules samples and the report stays on the phone.
        phone(cfg["device"], "process launch", "--no-activate", "--environment-variables",
              json.dumps({"AW_INBOX_SAMPLE_CHECK": "report", "AW_INBOX_AUTO_RENEW": "1"}), APP)
    except (RenewalError, ValueError, KeyError):
        return "Renewed both profiles. Open A-Worthy Inbox once to refresh its reminder."
    return "Renewed and verified the app and widget on your iPhone Air."


def check(cfg, force=False):
    restore_cache(cfg)
    records = inspect_phone(cfg)
    if "pending" in cfg:
        # The connection may have dropped after iOS accepted an update.
        try:
            return complete(cfg, records)
        except RenewalError:
            pass
    if earliest(cfg["profiles"]) > time.time():
        verify_install(records, cfg["profiles"], cfg["team"])
    if not force and "pending" not in cfg and not due(cfg["profiles"], time.time()):
        return "App and widget verified. Desktop will check again two days before expiry."
    ensure_enabled()
    ready = ROOT / "Ready.app"
    if ready.exists() and "pending" in cfg and advanced(cfg["profiles"], cfg["pending"], time.time()):
        cached = inspect_build(ready, cfg["device"], cfg["team"])
        require(cached["profiles"] == cfg["pending"] and cached["build"] == cfg["build"]
                and cached["version"] == cfg["version"], SIGN)
    else:
        with tempfile.TemporaryDirectory(dir=ROOT) as tmp:
            app, candidate = build(cfg, Path(tmp))
            require(advanced(cfg["profiles"], candidate, time.time()),
                    "Xcode hasn’t extended both dates yet. Your installed app is unchanged.")
            if ready.exists():
                shutil.rmtree(ready)
            app.rename(ready)
        cfg["pending"] = candidate
        save("config.json", cfg)
    # Recheck the device and installed version before sending the signed update.
    inspect_phone(cfg)
    ensure_enabled()
    phone(cfg["device"], "install app", str(ready), timeout=100, failure=UNLOCK)
    return complete(cfg, inspect_phone(cfg))


def previous_status():
    try:
        report = json.loads((ROOT / "status.json").read_bytes())
        if (isinstance(report, dict) and isinstance(report.get("ok"), bool) and
                all(isinstance(report.get(k), (int, float)) for k in ("expiry", "checked", "nextCheck"))):
            return report
    except (OSError, ValueError):
        pass
    return {}


def record_link(report, online, now):
    report.update(reachable=online, reachabilityChecked=now)
    if online:
        report["lastReachable"] = now


def probe(cfg, report):
    online = reachable(cfg)
    if report:
        record_link(report, online, time.time())
        ensure_enabled()
        save("status.json", report)
    return online


def take_check_request():
    # Consume a single local request under worker.lock. Its contents are never used.
    path = ROOT / "check-requested"
    try:
        if not stat.S_ISREG(path.lstat().st_mode):
            return False
        path.unlink()
        return True
    except FileNotFoundError:
        return False


def background_action(cfg, report, now):
    """Choose a full check, a single cheap reconnection probe, or no device contact."""
    expiry = earliest(cfg["profiles"])
    needed = due(cfg["profiles"], now) or "pending" in cfg
    if not report or report["expiry"] != expiry or report["ok"] or report["checked"] > now:
        return "check" if needed else None
    # A failed manual check shortly before the renewal window cannot postpone renewal.
    if now >= report["nextCheck"] or report["checked"] < expiry - WINDOW <= now:
        return "check"
    if needed and report.get("status") == "waiting" and now >= report.get("retryOnLinkAfter", 0):
        return "probe"
    return None


def report_result(cfg, previous, ok, message, recovered):
    now = time.time()
    expiry = earliest(cfg["profiles"])
    waiting = not ok and message in (CONNECT, UNLOCK)
    report = dict(checked=now, expiry=expiry, nextCheck=expiry - WINDOW if ok else now + RETRY,
                  ok=ok, message=message, status="healthy" if ok else "waiting" if waiting else "attention")
    for key in ("lastSuccess", "lastReachable", "reachable", "reachabilityChecked"):
        if key in previous:
            report[key] = previous[key]
    if previous.get("ok"):  # Migrate a report saved by the original Mac scheduler.
        report.setdefault("lastSuccess", previous["checked"])
        report.setdefault("lastReachable", previous["checked"])
    if ok:
        report["lastSuccess"] = now
        record_link(report, True, now)
    elif waiting:
        record_link(report, False, now)
        if recovered or message == UNLOCK:
            report["retryOnLinkAfter"] = now + LINK_BACKOFF
    elif message == PAIR:
        record_link(report, False, now)
    save("status.json", report)


def main():
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--configure", nargs=3, metavar=("PROJECT", "SIGNED_APP", "DEVICE"))
    mode.add_argument("--renew-now", action="store_true", help="Explicit early device test")
    mode.add_argument("--check", action="store_true", help="Verify now, even outside the renewal window")
    mode.add_argument("--background", action="store_true", help="Check on schedule and retry on reconnect")
    mode.add_argument("--probe", action="store_true", help="Check only paired iPhone reachability")
    opts = parser.parse_args()
    os.umask(0o077)
    if opts.configure:
        ROOT.mkdir(parents=True, exist_ok=True)
    elif (ROOT / "paused").exists() or not (ROOT / "config.json").is_file():
        if not opts.background:
            print("Automatic renewal is off or has not been configured.")
        return 0
    with (ROOT / "worker.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            print("An Inbox check is already in progress.")
            return 2
        cfg = None
        recovered = False
        previous = previous_status()
        try:
            if opts.configure:
                source, signed, device = opts.configure
                cfg = configure(Path(source), Path(signed), device)
                message = "Verified A-Worthy Inbox and its widget on this iPhone Air."
            else:
                ensure_enabled()
                settings = json.loads((ROOT / "config.json").read_bytes())
                expiry = earliest(settings["profiles"])
                require(isinstance(expiry, (int, float)), SIGN)
                cfg = settings
                if opts.probe:
                    return 0 if probe(cfg, previous) else 1
                if opts.background:
                    action = "check" if take_check_request() else background_action(cfg, previous, time.time())
                    if not action:
                        return 0
                    if action == "probe":
                        if not probe(cfg, previous):
                            return 0
                        recovered = True
                elif not (opts.check or opts.renew_now or due(cfg["profiles"], time.time()) or "pending" in cfg):
                    print("Outside the renewal window. No connection needed.")
                    return 0
                ensure_enabled()
                message = check(cfg, opts.renew_now)
            ok = True
        except Paused:
            return 0
        except RenewalError as exc:
            message, ok = str(exc), False
        except (OSError, KeyError, TypeError, IndexError, ValueError, plistlib.InvalidFileException, zipfile.BadZipFile):
            message, ok = "Check Xcode and the private Inbox build on this Mac.", False
        if cfg:
            report_result(cfg, previous, ok, message, recovered)
        print(message)
        return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
