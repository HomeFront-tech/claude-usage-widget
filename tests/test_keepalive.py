"""bin/buddy-keepalive: opens the app only when it's there, not running and wasn't quit on purpose."""
import os
import subprocess
import tempfile
import time
import unittest
from pathlib import Path

SCRIPT = Path(__file__).resolve().parent.parent / "bin" / "buddy-keepalive"


class KeepaliveTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.base = Path(self.tmp.name)
        self.app = self.base / "My Buddy.app"
        (self.app / "Contents/MacOS").mkdir(parents=True)
        self.note, self.log = self.base / "stay-quit", self.base / "log"
        opener = self.base / "open"
        opener.write_text('#!/bin/sh\necho "$@" >> "%s"\n' % self.log)
        opener.chmod(0o755)
        self.env = dict(os.environ, BUDDY_OPEN=str(opener))

    def tearDown(self):
        self.tmp.cleanup()

    def run_it(self):
        subprocess.run(["/bin/sh", str(SCRIPT), str(self.app), "test.buddy", str(self.note)], env=self.env, check=True)
        return self.log.read_text() if self.log.exists() else ""

    def test_opens_a_stopped_app_in_the_background(self):
        self.assertEqual(self.run_it(), "-g -b test.buddy\n")

    def test_leaves_it_shut_after_quit_or_when_trashed(self):
        self.note.write_text("x")
        self.assertEqual(self.run_it(), "")
        self.note.unlink()
        self.app.rename(self.base / "gone")
        self.assertEqual(self.run_it(), "")

    def test_does_nothing_while_it_runs(self):
        binary = self.app / "Contents/MacOS/engine"
        binary.symlink_to("/bin/sleep")
        running = subprocess.Popen([str(binary), "20"])
        try:
            time.sleep(0.2)
            self.assertEqual(self.run_it(), "")
        finally:
            running.kill()
            running.wait()


if __name__ == "__main__":
    unittest.main()
