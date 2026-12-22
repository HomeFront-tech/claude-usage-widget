"""app/glass.sh and app/glass.m: the library behind the usage card's glass builds here, for both
kinds of Mac, and isn't built again until its source changes.

Run: /usr/bin/python3 -m unittest tests.test_glass -v
"""
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TOOLS = subprocess.run(["xcode-select", "-p"], capture_output=True).returncode == 0


@unittest.skipUnless(TOOLS, "Apple's Command Line Tools aren't installed")
class Glass(unittest.TestCase):
    def test_builds_once_for_both_macs(self):
        with tempfile.TemporaryDirectory() as out:
            build = [str(ROOT / "app/glass.sh"), "--if-stale", out]
            subprocess.run(build, check=True, capture_output=True, timeout=120)
            lib = Path(out) / "glass.dylib"
            archs = subprocess.run(["/usr/bin/lipo", "-archs", str(lib)], capture_output=True, text=True).stdout.split()
            self.assertEqual(sorted(archs), ["arm64", "x86_64"])
            names = subprocess.run(["/usr/bin/nm", "-gU", str(lib)], capture_output=True, text=True).stdout
            self.assertIn("_claude_buddy_glass", names)
            before = lib.stat().st_mtime_ns
            subprocess.run(build, check=True, capture_output=True, timeout=120)
            self.assertEqual(lib.stat().st_mtime_ns, before)


if __name__ == "__main__":
    unittest.main()
