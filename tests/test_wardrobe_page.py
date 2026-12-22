"""wardrobe.html: the placeholders wardrobe.lua fills, the messages the page sends, nothing
loaded from outside, scripts that parse, and (with Chrome) every skin drawn.

Run: /usr/bin/python3 -m unittest tests.test_wardrobe_page -v
To look at it: /usr/bin/python3 tests/test_wardrobe_page.py OUT.html  (writes a sample page)
"""
import html
import json
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PAGE = (ROOT / "wardrobe.html").read_text(encoding="utf-8")
DRAW = (ROOT / "buddy_draw.js").read_text(encoding="utf-8")
CHROME = Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")


def build(current="classic", shuffle=0, extra=()):
    """The page as wardrobe.lua builds it, from the repo's skins. extra: (id, name, text)."""
    skins, tags, groups = [], [], {}
    rows = [(p.stem, None, p.read_text(encoding="utf-8")) for p in sorted((ROOT / "skins").glob("*.json"))]
    for skin_id, name, text in rows + list(extra):
        if name is None:
            data = json.loads(text)
            name, group = data["name"], data["group"]
        else:
            group = "outfits"
        skins.append({"id": skin_id, "name": name, "group": group})
        groups[group] = True
        tags.append('<script type="application/json" data-skin="%s">%s</script>' % (skin_id, text.replace("<", "\\u003c")))
    lua = (ROOT / "skins.lua").read_text(encoding="utf-8")
    labels = [{"group": g, "label": n} for g, n in re.findall(r'\{ group = "(\w+)", label = "([^"]+)" \}', lua)]
    order = [g["group"] for g in labels]
    skins.sort(key=lambda s: (s["id"] != "classic", order.index(s["group"]), s["name"].lower()))
    init = {"skins": skins, "groups": labels, "current": current, "shuffle": shuffle,
            "choices": [1, 2, 3, 4, 6, 12, 24]}
    out = PAGE.replace("/*__THEME__*/", (ROOT / "theme.css").read_text(encoding="utf-8"))
    out = out.replace("/*__BUDDY_DRAW__*/", DRAW)
    out = out.replace("/*__INIT__*/null", json.dumps(init).replace("<", "\\u003c"))
    return out.replace("<!--__SKINS__-->", "\n".join(tags))


class Page(unittest.TestCase):
    def test_placeholders_present(self):
        for mark in ("/*__THEME__*/", "/*__INIT__*/null", "/*__BUDDY_DRAW__*/", "<!--__SKINS__-->"):
            self.assertEqual(PAGE.count(mark), 1, mark)

    def test_message_types(self):
        sent = set(re.findall(r'post\("([a-z]+)"', PAGE))
        self.assertEqual(sent, {"ready", "pick", "surprise", "shuffle", "close"})

    def test_no_outside_resources(self):
        self.assertNotRegex(PAGE, r'<(script|link|img)[^>]+(src|href)=["\']?https?:')
        self.assertNotIn("url(http", PAGE)
        self.assertNotIn("fetch(", PAGE)
        self.assertNotIn("XMLHttpRequest", PAGE)

    def test_skin_text_is_never_html(self):
        self.assertNotIn("innerHTML", PAGE)

    @unittest.skipUnless(shutil.which("node"), "node isn't installed")
    def test_scripts_parse(self):
        scripts = re.findall(r"<script>(.*?)</script>", build(), re.S)
        self.assertEqual(len(scripts), 2)
        with tempfile.TemporaryDirectory() as tmp:
            for i, text in enumerate(scripts):
                path = Path(tmp) / ("%d.js" % i)
                path.write_text(text, encoding="utf-8")
                out = subprocess.run(["node", "--check", str(path)], capture_output=True, text=True)
                self.assertEqual(out.returncode, 0, out.stderr)

    @unittest.skipUnless(CHROME.exists(), "Chrome isn't installed")
    def test_renders_and_skips_a_broken_skin(self):
        count = len(list((ROOT / "skins").glob("*.json")))
        extra = [("broken", "Broken One", "{ not json </script><b>x")]
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "page.html"
            path.write_text(build(current="santa" if (ROOT / "skins/santa.json").exists() else "classic",
                                  extra=extra), encoding="utf-8")
            out = subprocess.run([str(CHROME), "--headless=new", "--disable-gpu", "--user-data-dir=" + tmp + "/profile",
                                  "--window-size=1000,740", "--virtual-time-budget=2000", "--dump-dom", path.as_uri()],
                                 capture_output=True, text=True, timeout=60)
        dom = out.stdout
        self.assertEqual(len(re.findall(r'class="card( on)?" data-id=', dom)), count)
        self.assertNotIn('data-id="broken"', dom)
        self.assertIn("%d looks" % count, dom)
        self.assertIn("Wearing it now", html.unescape(dom))


if __name__ == "__main__":
    if len(sys.argv) > 1 and sys.argv[1].endswith(".html"):
        Path(sys.argv[1]).write_text(build(current="santa", shuffle=4), encoding="utf-8")
    else:
        unittest.main()
