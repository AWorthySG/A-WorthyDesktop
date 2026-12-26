"""Offline tests for the Mac's iPhone Air renewal checks."""
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from uuid import UUID

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Packaging"))
import inbox_renewal as r


APP = "sg.aworthy.inbox.air"
WIDGET = APP + ".widget"
TEAM = "TESTTEAM01"
AIR = "00000000-00000000000000AA"
NOW = 1_800_000_000
DAY = 86400


def profiles(days, generation=1):
    return {
        bundle: {"uuid": str(UUID(int=256 * generation + n + 0xab)), "expiry": NOW + days * DAY}
        for n, bundle in enumerate((APP, WIDGET))
    }


def records(expected):
    return [
        {
            "uuid": p["uuid"].upper(),
            "teamIdentifier": TEAM,
            "expirationDate": datetime.fromtimestamp(p["expiry"], timezone.utc)
            .strftime("%Y-%m-%dT%H:%M:%S.000Z"),
            "hasExpired": False,
        }
        for p in expected.values()
    ]


def device_details():
    return {
        "hardwareProperties": {"udid": AIR, "marketingName": "iPhone Air", "reality": "physical"},
        "deviceProperties": {"developerModeStatus": "enabled"},
        "connectionProperties": {"pairingState": "paired"},
    }


class RenewalTests(unittest.TestCase):
    def test_earlier_profile_starts_renewal_at_48_hours(self):
        for bundle in (APP, WIDGET):
            with self.subTest(bundle=bundle):
                pair = profiles(7)
                pair[bundle]["expiry"] = NOW + 2 * DAY
                self.assertFalse(r.due(pair, NOW - 1))
                self.assertTrue(r.due(pair, NOW))
                self.assertTrue(r.due(pair, NOW + 3 * DAY))

    def test_both_profiles_must_be_fresh_and_outside_retry_window(self):
        old = profiles(1)
        self.assertTrue(r.advanced(old, profiles(7, 2), NOW))
        self.assertFalse(r.advanced(old, old, NOW))
        for bundle in (APP, WIDGET):
            for field, value in (
                ("uuid", old[bundle]["uuid"]),
                ("expiry", old[bundle]["expiry"]),
                ("expiry", NOW),
                ("expiry", NOW + 2 * DAY),
            ):
                with self.subTest(bundle=bundle, field=field, value=value):
                    candidate = profiles(7, 2)
                    candidate[bundle][field] = value
                    self.assertFalse(r.advanced(old, candidate, NOW))

    def test_only_paired_physical_air_with_developer_mode_qualifies(self):
        r.verify_device(device_details(), AIR)
        for section, field, value in (
            ("hardwareProperties", "udid", AIR[:-1] + "B"),
            ("hardwareProperties", "marketingName", "iPhone 13 Pro Max"),
            ("hardwareProperties", "reality", "simulated"),
            ("connectionProperties", "pairingState", "unpaired"),
            ("deviceProperties", "developerModeStatus", "disabled"),
        ):
            with self.subTest(field=field):
                details = device_details()
                details[section][field] = value
                with self.assertRaises(r.RenewalError):
                    r.verify_device(details, AIR)

    def test_phone_must_report_both_exact_profiles(self):
        expected = profiles(7, 2)
        valid = records(expected)
        r.verify_install(records(profiles(1)) + valid[::-1], expected, TEAM)
        for i in range(2):
            for change in (None, {"teamIdentifier": "OTHER12345"},
                           {"expirationDate": records(profiles(1))[i]["expirationDate"]},
                           {"uuid": str(UUID(int=900))}, {"hasExpired": True}):
                with self.subTest(index=i, change=change):
                    actual = records(expected)
                    if change is None:
                        actual.pop(i)
                    else:
                        actual[i].update(change)
                    with self.assertRaises(r.RenewalError):
                        r.verify_install(actual, expected, TEAM)


class WorkerTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        for attr in ("ROOT", "CACHE"):
            folder = Path(tmp.name) / attr
            folder.mkdir()
            override = patch.object(r, attr, folder)
            override.start()
            self.addCleanup(override.stop)
        guard = patch.object(r, "run", side_effect=AssertionError("External process in offline test"))
        guard.start()
        self.addCleanup(guard.stop)
        self.cfg = dict(device=AIR, team=TEAM, version="1.0", build="8", profiles=profiles(1))

    def invoke(self, mode="--background", now=NOW):
        with patch.object(sys, "argv", ["inbox_renewal.py", mode]), patch.object(os, "umask"), \
                patch("builtins.print"), patch.object(r.time, "time", return_value=now):
            return r.main()

    def test_background_and_probe_no_writes_when_unconfigured_or_paused(self):
        for mode in ("--background", "--probe"):
            self.assertEqual(self.invoke(mode), 0)
        self.assertFalse(list(r.ROOT.iterdir()))
        r.save("config.json", self.cfg)
        (r.ROOT / "paused").touch()
        (r.ROOT / "check-requested").touch()
        before = {f.name: f.read_bytes() for f in r.ROOT.iterdir()}
        for mode in ("--background", "--probe"):
            self.assertEqual(self.invoke(mode), 0)
        self.assertEqual(before, {f.name: f.read_bytes() for f in r.ROOT.iterdir()})

    def test_one_requested_check_while_desktop_closed_never_forces_early_install(self):
        self.cfg["profiles"] = profiles(7)
        r.save("config.json", self.cfg)
        request = r.ROOT / "check-requested"
        request.write_text("--renew-now")
        with (r.ROOT / "worker.lock").open("a") as lock:
            r.fcntl.flock(lock, r.fcntl.LOCK_EX)
            self.assertEqual(self.invoke(), 2)
            self.assertTrue(request.is_file())
        with patch.object(r, "inspect_phone", return_value=records(self.cfg["profiles"])) as inspect, \
                patch.object(r, "build") as build:
            self.assertEqual(self.invoke(), 0)
            self.assertFalse(request.exists())
            self.assertEqual(self.invoke(now=NOW + 120), 0)
            request.symlink_to(r.ROOT / "config.json")
            self.assertEqual(self.invoke(now=NOW + 240), 0)
            self.assertTrue(request.is_symlink())
            inspect.assert_called_once()
            build.assert_not_called()
        report = r.previous_status()
        self.assertEqual((report["status"], report["lastSuccess"], report["nextCheck"]),
                         ("healthy", NOW, NOW + 5 * DAY))

    def test_probe_confirms_only_paired_air_and_preserves_healthy_schedule(self):
        self.cfg["profiles"] = profiles(7)
        r.save("config.json", self.cfg)
        r.save("status.json", dict(checked=NOW - DAY, expiry=NOW + DAY * 7,
                                   nextCheck=NOW + DAY * 5, ok=True, message="Verified."))
        with patch.object(r, "run", return_value=json.dumps({"result": device_details()}).encode()) as run:
            self.assertEqual(self.invoke("--probe"), 0)
            run.assert_called_once()
            cmd, _, timeout = run.call_args.args
            self.assertEqual(cmd[2:5], ["device", "info", "details"])
            self.assertEqual(cmd[cmd.index("--device") + 1], AIR)
            self.assertLessEqual(timeout, 8)
        self.assertTrue(r.previous_status()["reachable"])
        with patch.object(r, "run", side_effect=r.RenewalError(r.CONNECT)) as unreachable:
            self.assertEqual(self.invoke("--probe", NOW + 60), 1)
            unreachable.assert_called_once()
        report = r.previous_status()
        self.assertFalse(report["reachable"])
        self.assertEqual(report["lastReachable"], NOW)
        self.assertEqual(report["reachabilityChecked"], NOW + 60)
        self.assertEqual(report["checked"], NOW - DAY)
        self.assertEqual(report["nextCheck"], NOW + 5 * DAY)
        self.assertTrue(report["ok"])
        other = device_details()
        other["hardwareProperties"]["udid"] = AIR[:-1] + "B"
        with patch.object(r, "phone", return_value=other):
            self.assertEqual(self.invoke("--probe", NOW + 120), 1)

    def test_due_offline_reconnect_renews_once_before_two_hours(self):
        old = records(self.cfg["profiles"])
        fresh = profiles(7, 2)
        r.save("config.json", self.cfg)
        r.save("status.json", dict(checked=NOW - DAY, expiry=NOW + DAY, nextCheck=NOW,
                                   ok=True, message="Verified."))
        with patch.object(r, "inspect_phone", side_effect=r.RenewalError(r.CONNECT)):
            self.assertEqual(self.invoke(), 1)
        report = r.previous_status()
        self.assertEqual(report["status"], "waiting")
        self.assertEqual(report["lastSuccess"], NOW - DAY)
        self.assertEqual(report["nextCheck"], NOW + r.RETRY)
        with patch.object(r, "phone", side_effect=r.RenewalError(r.CONNECT)) as offline:
            self.assertEqual(self.invoke(now=NOW + 120), 0)
            offline.assert_called_once_with(AIR, "info details", timeout=5, retry=False)
        self.assertEqual(r.previous_status()["checked"], NOW)
        (r.ROOT / "Test.app").mkdir()
        with patch.object(r, "phone", return_value=device_details()) as phone, \
                patch.object(r, "inspect_phone", side_effect=[old, old, records(fresh)]), \
                patch.object(r, "build", return_value=(r.ROOT / "Test.app", fresh)) as build:
            self.assertEqual(self.invoke(now=NOW + 240), 0)
            self.assertEqual(self.invoke(now=NOW + 360), 0)
            build.assert_called_once()
            self.assertEqual([c.args[1] for c in phone.call_args_list],
                             ["info details", "install app", "process launch"])
            self.assertEqual(json.loads(phone.call_args.args[-2]),
                             {"AW_INBOX_SAMPLE_CHECK": "report", "AW_INBOX_AUTO_RENEW": "1"})
        report = r.previous_status()
        self.assertEqual(report["status"], "healthy")
        self.assertEqual(report["lastSuccess"], NOW + 240)
        self.assertEqual(report["nextCheck"], NOW + 5 * DAY)

    def test_no_extra_work_during_signing_or_locked_phone_backoff(self):
        r.save("config.json", self.cfg)
        with patch.object(r, "check", side_effect=r.RenewalError(r.SIGN)) as sign:
            self.assertEqual(self.invoke(), 1)
            self.assertEqual(r.previous_status()["status"], "attention")
            self.assertEqual(self.invoke(now=NOW + r.RETRY - 1), 0)
            sign.assert_called_once()
        with patch.object(r, "check", side_effect=r.RenewalError(r.UNLOCK)) as unlock:
            self.assertEqual(self.invoke(now=NOW + r.RETRY), 1)
            self.assertEqual(self.invoke(now=NOW + r.RETRY + 120), 0)
            unlock.assert_called_once()
            self.assertEqual(r.previous_status()["status"], "waiting")

    def test_user_pausing_mid_build_prevents_install(self):
        (r.ROOT / "Test.app").mkdir()
        def fake_build(cfg, _stage):
            (r.ROOT / "paused").touch()
            return r.ROOT / "Test.app", profiles(7, 2)
        r.save("config.json", self.cfg)
        with patch.object(r, "inspect_phone", return_value=records(self.cfg["profiles"])), \
                patch.object(r, "build", side_effect=fake_build), patch.object(r, "phone") as phone:
            self.assertEqual(self.invoke(), 0)
            phone.assert_not_called()
        self.assertTrue((r.ROOT / "Ready.app").exists())

    def test_failed_manual_check_cannot_skip_start_of_window(self):
        self.cfg["profiles"] = profiles(2)
        r.save("config.json", self.cfg)
        with patch.object(r, "check", side_effect=r.RenewalError(r.SIGN)) as check:
            self.assertEqual(self.invoke("--check", NOW - 60), 1)
            self.assertEqual(self.invoke(now=NOW), 1)
            self.assertEqual(check.call_count, 2)

    def test_failed_build_restores_only_staged_profiles(self):
        items = self.cfg["profiles"]
        paths = [r.CACHE / (item["uuid"] + ".mobileprovision") for item in items.values()]
        unrelated = r.CACHE / "other.mobileprovision"
        for path in paths + [unrelated]:
            path.write_bytes(b"original")
        with patch.object(r, "profile", side_effect=lambda path, key, *args: items[key]):
            with self.assertRaises(r.RenewalError), r.request_fresh_profiles(self.cfg):
                self.assertEqual(list(r.CACHE.iterdir()), [unrelated])
                raise r.RenewalError("Simulated signing failure")
        for path in paths + [unrelated]:
            self.assertEqual(path.read_bytes(), b"original")
        self.assertEqual(list(r.ROOT.iterdir()), [])

    def test_changed_source_stops_before_build(self):
        self.cfg["digest"] = "0" * 64
        (r.ROOT / "Source.zip").write_bytes(b"unexpected source")
        with self.assertRaises(r.RenewalError):
            r.build(self.cfg, r.ROOT / "stage")

    def test_newer_installed_build_cannot_be_overwritten(self):
        newer = {"bundleIdentifier": APP, "builtByDeveloper": True, "version": "1.0", "bundleVersion": "9"}
        with patch.object(r, "phone", side_effect=[device_details(), {"apps": [newer]}]):
            with self.assertRaises(r.RenewalError):
                r.inspect_phone(self.cfg)

    @patch.object(r, "phone")
    @patch.object(r, "build")
    @patch.object(r.time, "time", return_value=NOW)
    def test_only_verified_update_replaces_expiries(self, clock, build, phone):
        previous = self.cfg["profiles"]
        candidate = profiles(7, 2)
        (r.ROOT / "Inbox.app").mkdir()
        build.return_value = (r.ROOT / "Inbox.app", candidate)
        old = records(previous)
        # Initially iOS confirms only one of the new profiles. The next
        # check must finish verification without reinstalling the update.
        with patch.object(r, "inspect_phone", side_effect=[old, old, records(candidate)[:1]]):
            with self.assertRaises(r.RenewalError):
                r.check(self.cfg)
        saved = json.loads((r.ROOT / "config.json").read_text())
        self.assertEqual(saved["profiles"], previous)
        self.assertEqual(saved["pending"], candidate)
        with patch.object(r, "inspect_phone", return_value=records(candidate)):
            r.check(saved)
        saved = json.loads((r.ROOT / "config.json").read_text())
        self.assertEqual(saved["profiles"], candidate)
        self.assertNotIn("pending", saved)
        build.assert_called_once()
        installs = [c.args[:2] for c in phone.call_args_list if c.args[1] == "install app"]
        self.assertEqual(installs, [(AIR, "install app")])

    @patch.object(r, "phone")
    @patch.object(r, "build")
    @patch.object(r.time, "time", return_value=NOW)
    def test_no_install_outside_window_or_with_reused_profile(self, clock, build, phone):
        self.cfg["profiles"] = profiles(5)
        with patch.object(r, "inspect_phone", return_value=records(self.cfg["profiles"])):
            r.check(self.cfg)
            build.assert_not_called()
            candidate = profiles(7, 2)
            candidate[WIDGET] = self.cfg["profiles"][WIDGET]
            build.return_value = (r.ROOT / "Inbox.app", candidate)
            with self.assertRaises(r.RenewalError):
                r.check(self.cfg, force=True)
        phone.assert_not_called()
        self.assertNotIn("pending", self.cfg)

    @patch.object(sys, "argv", ["inbox_renewal.py"])
    @patch.object(os, "umask")
    @patch("builtins.print")
    @patch.object(r.time, "time", return_value=NOW)
    def test_paused_worker_stays_idle_and_offline_phone_retries(self, *_):
        r.save("config.json", self.cfg)
        pause = r.ROOT / "paused"
        pause.touch()
        with patch.object(r, "inspect_phone", side_effect=r.RenewalError(r.CONNECT)) as inspect:
            self.assertEqual(r.main(), 0)
            inspect.assert_not_called()
            pause.unlink()
            self.assertEqual(r.main(), 1)
        status = json.loads((r.ROOT / "status.json").read_text())
        self.assertFalse(status["ok"])
        self.assertEqual(status["expiry"], NOW + DAY)
        self.assertEqual(status["nextCheck"], NOW + 2 * 3600)

    @patch.object(r, "phone")
    @patch.object(r, "build")
    @patch.object(r.time, "time", return_value=NOW)
    def test_offline_after_build_reuses_verified_app(self, clock, build, phone):
        candidate = profiles(7, 2)
        (r.ROOT / "Inbox.app").mkdir()
        build.return_value = (r.ROOT / "Inbox.app", candidate)
        old = records(self.cfg["profiles"])
        with patch.object(r, "inspect_phone", side_effect=[old, r.RenewalError("offline")]):
            with self.assertRaises(r.RenewalError):
                r.check(self.cfg)
        phone.assert_not_called()
        self.assertTrue((r.ROOT / "Ready.app").is_dir())
        saved = json.loads((r.ROOT / "config.json").read_text())
        with patch.object(r, "inspect_phone", side_effect=[old, old, records(candidate)]), \
                patch.object(r, "inspect_build", return_value=dict(build="8", version="1.0", profiles=candidate)):
            r.check(saved)
        build.assert_called_once()
        self.assertFalse((r.ROOT / "Ready.app").exists())
        self.assertEqual(saved["profiles"], candidate)
        self.assertEqual(len([c for c in phone.call_args_list if c.args[1] == "install app"]), 1)


if __name__ == "__main__":
    unittest.main()
