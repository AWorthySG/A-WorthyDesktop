"""Check job configuration without changing launchd or accessing a paired phone."""
from pathlib import Path
import plistlib
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Packaging"))
import inbox_service as s


class ServiceTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        path = Path(folder.name)
        self.loaded = False
        self.calls = []
        private = path / 'Test App' / 'InboxRenewal'
        private.mkdir(parents=True)
        override = patch.multiple(s, ROOT=private, AGENT=path/'LaunchAgents'/'test.plist',
                                  WORKER=private/'inbox_renewal.py', SOURCE=path/'worker.py',
                                  launch=self.launch)
        override.start()
        self.addCleanup(override.stop)
        s.SOURCE.write_bytes(b'test build')
        (private/'config.json').write_text('{}')

    def launch(self, action, *args):
        self.calls.append(action)
        if action == 'print':
            return self.loaded
        if action == 'bootstrap':
            self.loaded = True
        elif action == 'bootout':
            self.loaded = False
        return True

    def test_installs_privately_and_uninstalls_without_removing_pairing(self):
        self.assertTrue(s.manage('--install'))
        self.assertTrue(s.manage('--status'))
        job = plistlib.loads(s.AGENT.read_bytes())
        self.assertEqual(job['ProgramArguments'], ['/usr/bin/python3','-I','-B',str(s.WORKER),'--background'])
        self.assertEqual(job['StartInterval'],120)
        self.assertTrue(job['RunAtLoad'])
        for path in (s.WORKER, s.AGENT):
            self.assertEqual(path.stat().st_mode & 0o077,0)
        self.assertTrue(s.manage('--remove'))
        self.assertFalse(self.loaded)
        self.assertFalse(s.AGENT.exists())
        self.assertFalse(s.WORKER.exists())
        self.assertTrue((s.ROOT/'config.json').exists())

    def test_refresh_never_reenables_a_disabled_job(self):
        self.assertFalse(s.manage('--refresh'))
        self.assertTrue(s.manage('--install'))
        s.SOURCE.write_bytes(b'updated')
        self.assertTrue(s.manage('--refresh'))
        self.assertEqual(s.WORKER.read_bytes(),b'updated')
        self.loaded = False
        self.assertFalse(s.manage('--refresh'))
        self.assertEqual(self.calls.count('bootstrap'),1)

    def test_refuses_unpaired_or_unrelated_job(self):
        (s.ROOT/'config.json').unlink()
        self.assertFalse(s.manage('--install'))
        (s.ROOT/'config.json').write_text('{}')
        s.AGENT.parent.mkdir()
        existing = plistlib.dumps({'Label':'another-job'})
        s.AGENT.write_bytes(existing)
        self.assertFalse(s.manage('--install'))
        self.assertFalse(s.manage('--remove'))
        self.assertEqual(s.AGENT.read_bytes(),existing)

    def test_failed_registration_leaves_no_startup_item(self):
        with patch.object(s, 'launch', return_value=False):
            self.assertFalse(s.manage('--install'))
        self.assertFalse(s.AGENT.exists())


if __name__ == '__main__':
    unittest.main()
