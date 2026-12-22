"""Subprocess tests for Buddy's stdio MCP tools."""
import json
import importlib.util
import os
import subprocess
import sys
import tempfile
import time
import unittest
import threading
from unittest import mock
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SERVER = ROOT / "bin" / "buddy-tools"
sys.path.insert(0, str(ROOT / "bin"))
import buddy_agent


def load_server():
    spec = importlib.util.spec_from_file_location("buddy_tools_test", SERVER)
    if spec is None:
        from importlib.machinery import SourceFileLoader
        spec = importlib.util.spec_from_loader("buddy_tools_test", SourceFileLoader("buddy_tools_test", str(SERVER)))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class BuddyToolsTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name) / "home"
        self.home.mkdir()
        self.agent = Path(self.tmp.name) / "agent"
        self.agent.mkdir()
        self.tasks = Path(self.tmp.name) / "tasks"
        self.env = dict(os.environ, HOME=str(self.home), BUDDY_AGENT_DIR=str(self.agent),
                        BUDDY_TASKS_DIR=str(self.tasks))
        self.proc = None
        self.seq = 0

    def tearDown(self):
        if self.proc:
            self.proc.kill()
            self.proc.wait()
            self.proc.stdin.close()
            self.proc.stdout.close()
        self.tmp.cleanup()

    def config(self, **values):
        (self.agent / "config.json").write_text(json.dumps(values))

    def start(self, **env):
        self.env.update(env)
        self.proc = subprocess.Popen([sys.executable, str(SERVER)], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, text=True, env=self.env)

    def rpc(self, method, params=None):
        self.seq += 1
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.seq,
                                          "method": method, "params": params or {}}) + "\n")
        self.proc.stdin.flush()
        reply = json.loads(self.proc.stdout.readline())
        self.assertEqual(reply["id"], self.seq)
        return reply.get("result", reply.get("error"))

    def call(self, tool_name, **args):
        return self.rpc("tools/call", {"name": tool_name, "arguments": args})

    def text(self, result):
        return result["content"][0]["text"]

    def test_ai_list_answers_in_chat(self):
        fake = self.home / ".local/bin/codex"
        fake.parent.mkdir(parents=True)
        fake.write_text("#!/bin/sh\n")
        fake.chmod(0o755)
        self.start(BUDDY_AI_HOME=str(self.home))  # a temp home: never the real one
        result = self.call("ai_list")
        self.assertFalse(result["isError"], result)
        self.assertIn("Codex: command-line tool", result["content"][0]["text"])

    def test_ai_list_not_offered_to_jobs(self):
        self.start(BUDDY_TOOLS_MODE="job")
        self.assertNotIn("ai_list", [t["name"] for t in self.rpc("tools/list")["tools"]])

    def test_initialize_and_list_chat_mode(self):
        self.start()
        init = self.rpc("initialize", {"protocolVersion": "2025-06-18"})
        self.assertEqual(init["protocolVersion"], "2025-06-18")
        self.assertEqual(init["serverInfo"]["name"], "buddy")
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertEqual(names, {"find_files", "list_folder", "read_file", "reveal", "open",
                                 "read_source", "automations_list", "automations_add",
                                 "automations_change", "automations_remove", "remember", "chat_search", "ai_list"})

    def test_chat_mode_lists_health_tools_only_with_health_on(self):
        self.health_dir()
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertTrue({"health_log", "health_get"} <= names)

    def test_job_mode_has_no_open_or_reveal(self):
        self.start(BUDDY_TOOLS_MODE="job")
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertEqual(names, {"find_files", "list_folder", "read_file", "read_source",
                                 "automations_list", "remember", "chat_search"})
        out = self.call("open", target="Calculator")
        self.assertTrue(out["isError"])
        self.assertEqual(self.text(out), "That tool isn't available.")

    def test_chat_search_ranks_words_and_includes_neighbors(self):
        archive = self.agent.parent / "chat-archive.jsonl"
        entries = [
            {"role": "user", "content": "Before", "at": 1},
            {"role": "assistant", "content": "Purple kettle", "at": 2},
            {"role": "user", "content": "After", "at": 3},
            {"role": "user", "content": "purple kettle, purple kettle", "via": "telegram", "at": 4},
        ]
        archive.write_text("\n".join(json.dumps(entry) for entry in entries) + "\n")
        self.start(BUDDY_TOOLS_MODE="job")
        out = self.text(self.call("chat_search", query="PURPLE kettle", limit=2))
        self.assertLess(out.index("telegram"), out.index("Buddy | desktop"))
        self.assertIn("Before: Before", out)
        self.assertIn("After: After", out)
        self.assertNotIn("Before: purple", out)

    def test_chat_search_empty_and_word_boundaries(self):
        self.start()
        self.assertEqual(self.text(self.call("chat_search", query="hello")), "No archived chat yet.")
        (self.agent.parent / "chat-archive.jsonl").write_text(
            json.dumps({"role": "user", "content": "helloworld", "at": 1}) + "\n")
        self.assertEqual(self.text(self.call("chat_search", query="hello")), "No matching chat lines.")

    def test_no_send_or_shell_tool_exists(self):
        self.start()
        banned = {"send", "mail", "email", "message", "post", "reply", "shell", "exec",
                  "run", "bash", "write", "edit", "delete", "move", "rename"}
        for tool in self.rpc("tools/list")["tools"]:
            self.assertFalse(set(tool["name"].split("_")) & banned)

    def test_open_rejects_other_schemes(self):
        self.start(BUDDY_OPEN="/usr/bin/true")
        for target in ("mailto:a@b.c", "sms:1", "tel:1", "imessage:x",
                       "file:///etc/passwd", "javascript:x"):
            self.assertTrue(self.call("open", target=target)["isError"])

    def test_reveal_odd_name(self):
        target = self.home / 'a "b" ü \'c\'.txt'
        target.write_text("hello")
        stub = Path(self.tmp.name) / "open-stub"
        argv_file = Path(self.tmp.name) / "argv.json"
        stub.write_text("#!/usr/bin/python3\nimport json,os,sys\nopen(os.environ['ARGV_FILE'],'w').write(json.dumps(sys.argv[1:]))\n")
        stub.chmod(0o755)
        self.start(BUDDY_OPEN=str(stub), ARGV_FILE=str(argv_file))
        self.assertFalse(self.call("reveal", path=str(target))["isError"])
        self.assertEqual(json.loads(argv_file.read_text()), ["-R", str(target.resolve())])

    def test_known_login_stores_deny_direct_symlink_and_hardlink_reads(self):
        self.start()
        for index, relative in enumerate(buddy_agent.BANNED_FILES):
            with self.subTest(path=relative):
                target = self.home / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_text("fixture")
                alias = self.home / ("alias-%d" % index)
                alias.symlink_to(target)
                hardlink = self.home / ("copy-%d" % index)
                os.link(target, hardlink)
                for path in (target, alias, hardlink):
                    out = self.call("read_file", path=str(path))
                    self.assertTrue(out["isError"])
                    self.assertEqual(self.text(out), "That path is private.")
        session = self.home / ".claude" / "sessions" / "example.json"
        session.parent.mkdir()
        session.write_text("ordinary session")
        self.assertFalse(self.call("read_file", path=str(session))["isError"])

    def test_read_file_refuses_symlink_into_ssh(self):
        ssh = self.home / ".ssh"
        ssh.mkdir()
        (ssh / "id").write_text("private")
        (self.home / "link").symlink_to(ssh / "id")
        self.start()
        self.assertTrue(self.call("read_file", path="~/link")["isError"])

    def test_read_file_refuses_private_glob(self):
        target = self.home / "x" / "payroll-2026.txt"
        target.parent.mkdir()
        target.write_text("private")
        self.config(private_paths=["*payroll*"])
        self.start()
        self.assertTrue(self.call("read_file", path=str(target))["isError"])

    def test_read_file_binary_refused(self):
        target = self.home / "binary"
        target.write_bytes(b"hi\0there")
        self.start()
        out = self.call("read_file", path=str(target))
        self.assertTrue(out["isError"])
        self.assertEqual(self.text(out), "That's not a text file.")

    def test_read_file_truncates(self):
        target = self.home / "large.txt"
        target.write_text("x" * 50000)
        self.start()
        out = self.call("read_file", path=str(target))
        self.assertFalse(out["isError"])
        self.assertEqual(self.text(out), "x" * 20000 + "\n[… truncated, about 30000 more bytes]")

    def test_private_folder_blocks_descendants_in_every_path_tool(self):
        folder = self.home / "Private Folder"
        folder.mkdir()
        target = folder / "notes.txt"
        target.write_text("private")
        alias = self.home / "alias.txt"
        alias.symlink_to(target)
        search = Path(self.tmp.name) / "search"
        search.write_text("#!/usr/bin/python3\nprint(%r)\n" % str(target))
        search.chmod(0o755)
        self.config(private_paths=[str(folder)], search=[str(search)])
        self.start(BUDDY_OPEN="/usr/bin/true")
        for name, key in (("read_file", "path"), ("list_folder", "path"),
                          ("open", "target"), ("reveal", "path")):
            for path in (target, alias):
                with self.subTest(tool=name, path=path):
                    out = self.call(name, **{key: str(path)})
                    self.assertTrue(out["isError"])
                    self.assertEqual(self.text(out), "That path is private.")
        self.assertNotIn(str(target), self.text(self.call("find_files", query="notes")))

    def test_private_folder_data_volume_alias(self):
        folder = self.home / "Private Folder"
        folder.mkdir()
        target = folder / "notes.txt"
        target.write_text("private")
        alias = Path("/System/Volumes/Data" + str(target.resolve()))
        if not alias.exists():
            self.skipTest("Data volume alias is unavailable")
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(alias), [str(folder)]))

    def test_private_glob_folder_blocks_nested_file(self):
        folder = self.home / "Clients" / "A"
        folder.mkdir(parents=True)
        target = folder / "nested" / "notes.txt"
        target.parent.mkdir()
        target.write_text("private")
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(target), ["~/Clients/*"]))

    def test_private_glob_uses_real_path_of_symlinked_prefix(self):
        folder = self.home / "Real Folder"
        folder.mkdir()
        target = folder / "notes.txt"
        target.write_text("private")
        (self.home / "alias").symlink_to(folder, target_is_directory=True)
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(target), ["~/alias/*"]))

    def test_private_glob_blocks_data_volume_alias(self):
        folder = self.home / "Private Folder"
        folder.mkdir()
        target = folder / "notes.txt"
        target.write_text("private")
        alias = Path("/System/Volumes/Data" + str(target.resolve()))
        if not alias.exists():
            self.skipTest("Data volume alias is unavailable")
        self.assertTrue(buddy_agent.denied(str(alias), [str(self.home / "Private*")]))

    def test_find_files_drops_denied(self):
        (self.home / ".ssh").mkdir()
        (self.home / ".ssh" / "id_rsa").write_text("private")
        (self.home / "ok.txt").write_text("ok")
        stub = Path(self.tmp.name) / "search"
        stub.write_text("#!/usr/bin/python3\nprint('Search results:')\nprint('~/.ssh/id_rsa  (doc, 1K) [private]')\nprint('~/ok.txt  (doc, 1K)')\n")
        stub.chmod(0o755)
        self.config(search=[str(stub)])
        self.start()
        out = self.call("find_files", query="ok", limit=2)
        self.assertFalse(out["isError"])
        self.assertEqual(self.text(out), str((self.home / "ok.txt").resolve()))

    def test_source_runs_fixed_argv(self):
        self.config(sources={"echo_src": {"cmd": ["/bin/echo", "hi", "{arg}"], "arg": "[0-9]+"}})
        self.start()
        self.assertEqual(self.text(self.call("read_source", name="echo_src", arg="42")), "hi 42")
        self.assertTrue(self.call("read_source", name="echo_src", arg="4; rm")["isError"])

    def test_source_timeout_returns_error(self):
        self.config(sources={"slow": {"cmd": ["/bin/sleep", "5"]}})
        self.start(BUDDY_SOURCE_TIMEOUT="1")
        began = time.monotonic()
        out = self.call("read_source", name="slow")
        self.assertTrue(out["isError"])
        self.assertIn("slow", self.text(out))
        self.assertLess(time.monotonic() - began, 3)

    def test_source_output_truncated(self):
        self.config(sources={"long": {"cmd": ["/usr/bin/python3", "-c", "print('x'*200000)"]}})
        self.start()
        out = self.call("read_source", name="long")
        self.assertFalse(out["isError"])
        self.assertTrue(self.text(out).startswith("x" * 60000))
        self.assertIn("truncated", self.text(out))

    def test_exited_source_still_returns_truncated_output(self):
        module = load_server()
        config = {"sources": {"short_overflow": {"cmd": ["/usr/bin/python3", "-c",
            "import sys; sys.stdout.write('x'*61000)"]}}}
        with mock.patch.object(module.agent, "load_config", return_value=config), \
             mock.patch.object(module.os, "killpg", side_effect=ProcessLookupError):
            out = module.read_source({"name": "short_overflow"})
        self.assertEqual(out, "x" * 60000 + "\n[… truncated]")

    def test_noisy_source_is_stopped_at_output_cap(self):
        pid_file = Path(self.tmp.name) / "source.pid"
        script = Path(self.tmp.name) / "noisy"
        script.write_text("#!/usr/bin/python3\nimport os,sys,time\n"
                          "open(sys.argv[1], 'w').write(str(os.getpid()))\n"
                          "sys.stdout.write('x'*5000000); sys.stdout.flush()\n"
                          "time.sleep(10)\n")
        script.chmod(0o755)
        self.config(sources={"noisy": {"cmd": [str(script), str(pid_file)]}})
        self.start()
        began = time.monotonic()
        out = self.call("read_source", name="noisy")
        self.assertFalse(out["isError"])
        self.assertLessEqual(len(self.text(out).split("\n[… truncated")[0]), 60000)
        self.assertIn("truncated", self.text(out))
        self.assertLess(time.monotonic() - began, 3)
        pid = int(pid_file.read_text())
        with self.assertRaises(ProcessLookupError):
            os.kill(pid, 0)

    def test_tools_list_includes_source_catalog(self):
        self.config(sources={"inbox": {"cmd": ["/bin/echo"], "about": "Recent messages", "arg": "[0-9]+"},
                             "weather": {"cmd": ["/bin/echo"], "about": "Current conditions"}})
        self.start()
        specs = {tool["name"]: tool["description"] for tool in self.rpc("tools/list")["tools"]}
        for name in ("read_source", "automations_add", "automations_change"):
            self.assertIn("inbox", specs[name])
            self.assertIn("Recent messages", specs[name])
            self.assertIn("[0-9]+", specs[name])
            self.assertIn("weather", specs[name])
            self.assertIn("Current conditions", specs[name])
            self.assertIn("names from this list", specs[name])

    def test_job_catalog_only_shows_allowed_sources(self):
        self.config(sources={"inbox": {"cmd": ["/bin/echo"], "about": "Recent messages"},
                             "weather": {"cmd": ["/bin/echo"], "about": "Current conditions"}})
        self.start(BUDDY_TOOLS_MODE="job", BUDDY_ALLOWED_SOURCES="weather")
        desc = {tool["name"]: tool["description"] for tool in self.rpc("tools/list")["tools"]}
        self.assertIn("weather", desc["read_source"])
        self.assertNotIn("inbox", desc["read_source"])

    def test_empty_source_catalog_says_none_configured(self):
        self.start()
        desc = {tool["name"]: tool["description"] for tool in self.rpc("tools/list")["tools"]}
        self.assertIn("No sources configured", desc["read_source"])

    def test_job_mode_sources_limited(self):
        self.config(sources={"a": {"cmd": ["/bin/echo", "a"]},
                             "b": {"cmd": ["/bin/echo", "b"]}})
        self.start(BUDDY_TOOLS_MODE="job", BUDDY_ALLOWED_SOURCES="a")
        self.assertTrue(self.call("read_source", name="b")["isError"])
        self.assertFalse(self.call("read_source", name="a")["isError"])

    def test_automations_roundtrip(self):
        self.config(sources={"a": {"cmd": ["/bin/echo", "a"]}})
        self.start()
        added = self.call("automations_add", name="Morning check", trigger={"type": "sit_down"},
                          instructions="Check status", sources=["a"])
        self.assertFalse(added["isError"])
        job = json.loads(self.text(added))
        self.assertIn(job["id"], self.text(self.call("automations_list")))
        changed = self.call("automations_change", id=job["id"], enabled=False)
        self.assertFalse(json.loads(self.text(changed))["enabled"])
        self.assertIn("Removed Morning check.", self.text(self.call("automations_remove", id=job["id"])))
        self.assertNotIn(job["id"], self.text(self.call("automations_list")))
        self.assertTrue(self.call("automations_add", name="Bad", trigger={"type": "daily_at", "at": "25:00"},
                                  instructions="x", sources=[])["isError"])

    def test_automation_trigger_schema_and_error(self):
        self.start()
        specs = {tool["name"]: tool["inputSchema"]["properties"]
                 for tool in self.rpc("tools/list")["tools"]}
        expected = {"type": "object", "properties": {
            "type": {"type": "string", "enum": ["sit_down", "daily_at", "every"],
                     "description": "sit_down = after a long break; daily_at = each day at a set time; every = a temporary watch"},
            "at": {"type": "string", "pattern": "^([01][0-9]|2[0-3]):[0-5][0-9]$",
                   "description": "24-hour HH:MM, only for daily_at"},
            "minutes": {"type": "integer", "description": "Interval in minutes, at least ai.watch_min (15 by default)"},
            "until": {"type": "integer", "description": "Unix time when the watch ends, at most 7 days ahead; defaults to tonight"}}, "required": ["type"]}
        for name in ("automations_add", "automations_change"):
            self.assertEqual(specs[name]["trigger"], expected)
            for field in ("name", "instructions", "sources"):
                self.assertTrue(specs[name][field].get("description"))
        out = self.call("automations_add", name="Bad", trigger={"type": "daily_at"},
                        instructions="Check", sources=[])
        self.assertEqual(self.text(out), 'Invalid trigger. Use sit_down, daily_at with HH:MM, or every with minutes and optional until.')

    def test_every_trigger_defaults_and_limits(self):
        self.config(watch_min=20)
        self.start()
        before = int(time.time())
        added = self.call("automations_add", name="Check weather", trigger={"type": "every", "minutes": 30},
                          instructions="Check the forecast", sources=[])
        self.assertFalse(added["isError"], self.text(added))
        job = json.loads(self.text(added))
        self.assertGreater(job["trigger"]["until"], before)
        self.assertLessEqual(job["trigger"]["until"], before + 86400)
        self.assertGreaterEqual(job["createdAt"], before)
        self.assertIn("every 30m", self.text(self.call("automations_list")))
        for trigger in ({"type": "every", "minutes": 15},
                        {"type": "every", "minutes": True},
                        {"type": "every", "minutes": 30, "until": before + 8 * 86400},
                        {"type": "every", "minutes": 30, "until": before - 1}):
            out = self.call("automations_add", name="Bad", trigger=trigger,
                            instructions="Check", sources=[])
            self.assertTrue(out["isError"], trigger)

    def test_converting_legacy_job_to_every_sets_persistent_start(self):
        legacy = {"id": "old", "name": "Old check", "trigger": {"type": "sit_down"},
                  "instructions": "Check", "sources": [], "enabled": True}
        (self.agent / "automations.json").write_text(json.dumps([legacy]))
        self.start()
        before = int(time.time())
        changed = self.call("automations_change", id="old",
                            trigger={"type": "every", "minutes": 15})
        self.assertFalse(changed["isError"], self.text(changed))
        start = json.loads(self.text(changed))["createdAt"]
        self.assertGreaterEqual(start, before)
        self.assertLessEqual(start, int(time.time()))
        saved = json.loads((self.agent / "automations.json").read_text())[0]
        self.assertEqual(saved["createdAt"], start)
        renamed = self.call("automations_change", id="old", name="New check")
        self.assertEqual(json.loads(self.text(renamed))["createdAt"], start)

    def test_telegram_tool_watch_keeps_origin(self):
        self.start(BUDDY_TOOLS_ORIGIN="telegram")
        added = self.call("automations_add", name="Check", trigger={"type": "every", "minutes": 30},
                          instructions="Check status", sources=[])
        self.assertEqual(json.loads(self.text(added))["origin"], "telegram")

    def test_automations_list_shows_finished_run_outcome(self):
        self.start()
        (self.agent / "automations.json").write_text(json.dumps([{"id": "daily", "name": "Daily",
            "trigger": {"type": "sit_down"}, "sources": [], "enabled": True}]))
        (self.agent / "runs.json").write_text(json.dumps({"daily": {"day": "2026-10-20",
            "startedAt": 100, "finishedAt": 110, "ok": False, "result": "error", "delivered": False}}))
        line = self.text(self.call("automations_list"))
        self.assertIn("last run: 110", line)
        self.assertIn("failed", line)

    def test_concurrent_adds_keep_both_jobs(self):
        module = load_server()
        first_loaded = threading.Event()
        second_attempt = threading.Event()
        original = buddy_agent.load_jobs
        errors = []
        loads = []
        def racing_load():
            jobs = original()
            loads.append([job["name"] for job in jobs])
            if len(loads) == 1:
                first_loaded.set()
                if not second_attempt.wait(timeout=2):
                    raise AssertionError("second add never attempted")
                time.sleep(0.1)
            return jobs
        def add(name):
            try:
                if name == "Second":
                    second_attempt.set()
                module.automations_add({"name": name, "trigger": {"type": "sit_down"},
                    "instructions": "Check", "sources": []})
            except Exception as exc:
                errors.append(exc)
        with mock.patch.object(buddy_agent, "AGENT", self.agent), \
             mock.patch.object(buddy_agent, "load_jobs", side_effect=racing_load):
            threads = [threading.Thread(target=add, args=("First",)),
                       threading.Thread(target=add, args=("Second",))]
            threads[0].start()
            self.assertTrue(first_loaded.wait(timeout=2))
            threads[1].start()
            for thread in threads: thread.join(timeout=4)
        self.assertFalse(any(thread.is_alive() for thread in threads))
        self.assertEqual(errors, [])
        self.assertEqual(loads, [[], ["First"]])
        self.assertEqual({job["name"] for job in json.loads((self.agent / "automations.json").read_text())},
                         {"First", "Second"})

    def test_remember_appends(self):
        self.start()
        self.call("remember", note="one")
        self.call("remember", note="two")
        notes = [json.loads(x) for x in (self.agent / "notes-new.jsonl").read_text().splitlines()]
        self.assertEqual([n["note"] for n in notes], ["one", "two"])

    def health_dir(self):
        folder = Path(self.tmp.name) / "health"
        self.start(BUDDY_HEALTH_DIR=str(folder))
        return folder

    def test_health_log_writes_one_line(self):
        folder = self.health_dir()
        before = int(time.time())
        result = self.call("health_log", kind="goal", text="Run 5k by June")
        self.assertFalse(result["isError"], self.text(result))
        lines = (folder / "health-new.jsonl").read_text().splitlines()
        self.assertEqual(len(lines), 1)
        entry = json.loads(lines[0])
        self.assertEqual((entry["kind"], entry["text"]), ("goal", "Run 5k by June"))
        self.assertGreaterEqual(entry["at"], before)
        self.call("health_log", kind="meal", text="lunch: soup")
        self.assertEqual(len((folder / "health-new.jsonl").read_text().splitlines()), 2)

    def test_health_log_refuses_other_kinds_and_empty_text(self):
        folder = self.health_dir()
        self.assertTrue(self.call("health_log", kind="shell", text="rm -rf /")["isError"])
        self.assertTrue(self.call("health_log", kind="goal", text="  ")["isError"])
        self.assertFalse((folder / "health-new.jsonl").exists())

    def test_health_off_means_no_tools_and_calls_rejected(self):
        self.env.pop("BUDDY_HEALTH_DIR", None)
        self.start()
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertFalse({"health_log", "health_get"} & names)
        self.assertEqual(self.text(self.call("health_log", kind="goal", text="x")), "That tool isn't available.")
        self.assertEqual(self.text(self.call("health_get")), "That tool isn't available.")
        self.assertTrue(self.call("health_log", kind="goal", text="x")["isError"])
        self.assertTrue(self.call("health_get")["isError"])

    def test_health_get_returns_goals_plans_and_a_week(self):
        folder = self.health_dir()
        folder.mkdir()
        now = time.time()
        (folder / "health.json").write_text(json.dumps({
            "goals": [{"text": "Sleep 8 hours", "at": now - 100}],
            "plans": [{"text": "Mon: run", "at": now - 100}],
            "log": [{"kind": "meal", "text": "old", "at": now - 8 * 86400},
                    {"kind": "workout", "text": "yoga", "at": now - 86400}],
            "eaten": {"2026-01-01": {"lunch": True}}}))
        self.call("health_log", kind="break", text="walked")
        got = json.loads(self.text(self.call("health_get")))
        self.assertEqual([g["text"] for g in got["goals"]], ["Sleep 8 hours"])
        self.assertEqual([p["text"] for p in got["plans"]], ["Mon: run"])
        self.assertEqual([e["text"] for e in got["log"]], ["yoga", "walked"])
        self.assertNotIn("eaten", got)

    def test_health_get_empty_and_corrupt(self):
        folder = self.health_dir()
        self.assertEqual(json.loads(self.text(self.call("health_get"))),
                         {"goals": [], "plans": [], "log": []})
        folder.mkdir()
        (folder / "health.json").write_text("{nope")
        self.assertEqual(json.loads(self.text(self.call("health_get")))["goals"], [])

    def test_job_mode_has_no_health_tools(self):
        self.start(BUDDY_TOOLS_MODE="job", BUDDY_HEALTH_DIR=str(Path(self.tmp.name) / "health"))
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertFalse({"health_log", "health_get"} & names)
        self.assertTrue(self.call("health_log", kind="goal", text="x")["isError"])
        self.assertTrue(self.call("health_get")["isError"])

    def tasks_on(self, **config):
        self.config(tasks=True, **config)
        tasks = Path(self.tmp.name) / "tasks"
        self.start(BUDDY_TASKS_DIR=str(tasks))
        return tasks

    def test_task_tools_only_when_tasks_are_on(self):
        self.config()
        self.start(BUDDY_TASKS_DIR=str(Path(self.tmp.name) / "tasks"))
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertFalse({"task_start", "task_send", "task_list"} & names)
        self.assertTrue(self.call("task_start", task="x", name="y")["isError"])

    def test_job_mode_has_no_task_tools(self):
        self.config(tasks=True)
        self.start(BUDDY_TOOLS_MODE="job", BUDDY_TASKS_DIR=str(Path(self.tmp.name) / "tasks"))
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertFalse({"task_start", "task_send", "task_list"} & names)

    def test_task_start_only_proposes(self):
        project = self.home / "dev" / "app"
        project.mkdir(parents=True)
        tasks = self.tasks_on(projects=[str(project)])
        start = next(t for t in self.rpc("tools/list")["tools"] if t["name"] == "task_start")
        self.assertIn(str(project), start["inputSchema"]["properties"]["folder"]["description"])
        result = self.call("task_start", task="Add a dark mode", name="Dark mode", folder=str(project))
        self.assertFalse(result["isError"], self.text(result))
        self.assertIn("yes or no", self.text(result))
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending["kind"], pending["name"], pending["folder"]),
                         ("start", "Dark mode", os.path.realpath(project)))
        self.assertEqual(sorted(p.name for p in tasks.iterdir()), ["pending.json", "pending.lock"], "nothing opened")
        self.call("task_start", task="Tidy up", name="Tidy")
        self.assertEqual(json.loads((tasks / "pending.json").read_text())[-1]["folder"], os.path.realpath(self.home))
        self.assertNotIn("model", json.loads((tasks / "pending.json").read_text())[-1], "no model asked for: the default")
        self.assertNotIn("effort", json.loads((tasks / "pending.json").read_text())[-1], "no effort asked for: the default")

    def test_task_start_takes_a_model_by_name(self):
        tasks = self.tasks_on()
        start = next(t for t in self.rpc("tools/list")["tools"] if t["name"] == "task_start")
        self.assertIn("model", start["inputSchema"]["properties"])
        for said, model in (("Sonnet", "claude-sonnet-5-6"), ("opus 5.5", "claude-opus-5-5"),
                            ("claude-haiku-5-5", "claude-haiku-5-5"), ("Fable 5.2", "claude-fable-5-2"),
                            ("Fable", "claude-fable-5-2")):
            result = self.call("task_start", task="Tidy up", name="Tidy", model=said)
            self.assertFalse(result["isError"], self.text(result))
            self.assertEqual(json.loads((tasks / "pending.json").read_text())[-1].get("model"), model, said)
        self.assertIn("Fable 5.2", self.text(result))
        for said in ("gpt-5", "opus 4.1", "sonnet; rm -rf /"):
            result = self.call("task_start", task="Tidy up", name="Tidy", model=said)
            self.assertFalse(result["isError"], "an unknown model falls back, it doesn't fail")
            self.assertNotIn("model", json.loads((tasks / "pending.json").read_text())[-1], said)
            self.assertIn("isn't a model", self.text(result))

    def test_task_start_takes_an_effort_and_any_version(self):
        tasks = self.tasks_on()
        start = next(t for t in self.rpc("tools/list")["tools"] if t["name"] == "task_start")
        self.assertIn("effort", start["inputSchema"]["properties"])
        result = self.call("task_start", task="Tidy up", name="Tidy", model="Fable 5.2", effort="medium")
        self.assertFalse(result["isError"], self.text(result))
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending.get("model"), pending.get("effort")), ("claude-fable-5-2", "medium"))
        self.assertIn("Fable 5.2", self.text(result))
        self.assertIn("medium effort", self.text(result))
        self.call("task_start", task="Tidy up", name="Tidy", model="Opus 4.7", effort="Extra high")
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending.get("model"), pending.get("effort")), ("claude-opus-4-7", "xhigh"))
        result = self.call("task_start", task="Tidy up", name="Tidy", effort="ultra")
        self.assertFalse(result["isError"], "an unknown effort falls back, it doesn't fail")
        self.assertNotIn("effort", json.loads((tasks / "pending.json").read_text())[-1])
        self.assertIn("isn't an effort level", self.text(result))

    def test_task_start_lets_sonnet_pick_when_no_model_is_named(self):
        fake, log = Path(self.tmp.name) / "router", Path(self.tmp.name) / "route.json"
        fake.write_text('#!/usr/bin/python3\nimport json, os, sys\nopen(os.environ["ROUTE_LOG"], "w").write(json.dumps({"argv": sys.argv[1:], "job": sys.stdin.read(), "cwd": os.getcwd()}))\nprint(json.dumps({"type": "result", "result": open(os.environ["ROUTE_SAYS"]).read()}))\n')
        fake.chmod(0o755)
        says = Path(self.tmp.name) / "says"
        says.write_text('{"model": "opus", "why": "hard multi-step debugging"}')
        self.env.update(BUDDY_CLAUDE=str(fake), ROUTE_LOG=str(log), ROUTE_SAYS=str(says))
        tasks = self.tasks_on(task_route=True)
        result = self.call("task_start", task="Find why the voice helper hangs", name="Voice hang", effort="high")
        self.assertFalse(result["isError"], self.text(result))
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending.get("model"), pending.get("effort"), pending.get("routed")),
                         ("claude-opus-5-6", "high", "hard multi-step debugging"))
        self.assertIn("picked that", self.text(result))
        log.unlink()
        self.call("task_start", task="Tidy up", name="Tidy", model="Sonnet")
        self.assertFalse(log.exists(), "a model they named is never second-guessed")
        self.assertNotIn("routed", json.loads((tasks / "pending.json").read_text())[-1])
        says.write_text('{"model": "opus", "why": ""}')
        result = self.call("task_start", task="Tidy up", name="Tidy")
        self.assertEqual(json.loads((tasks / "pending.json").read_text())[-1].get("routed"), "its pick")
        self.assertNotIn("()", self.text(result), "no reason: no empty brackets")
        says.write_text("not sure")
        self.call("task_start", task="Tidy up", name="Tidy")
        self.assertNotIn("model", json.loads((tasks / "pending.json").read_text())[-1], "no pick: the default model")

    def test_task_start_refuses_private_and_missing_folders(self):
        private = self.home / ".ssh"
        private.mkdir()
        tasks = self.tasks_on()
        self.assertTrue(self.call("task_start", task="x", name="y", folder=str(private))["isError"])
        self.assertTrue(self.call("task_start", task="x", name="y", folder=str(self.home / "nope"))["isError"])
        self.assertTrue(self.call("task_start", task=" ", name="y")["isError"])
        self.assertFalse((tasks / "pending.json").exists())

    def test_task_send_and_list(self):
        tasks = self.tasks_on()
        self.assertTrue(self.call("task_send", id="nope", text="hi")["isError"])
        (tasks / "meal-1a2b").mkdir(parents=True)
        (tasks / "meal-1a2b" / "task.json").write_text(json.dumps({
            "id": "meal-1a2b", "name": "Meal tracker", "state": "waiting", "folder": str(self.home),
            "created": time.time(), "pid": os.getpid(), "tmux": False, "url": "https://claude.ai/code/s1",
            "last": "Which file should meals go in?"}))
        listed = self.text(self.call("task_list"))
        self.assertIn("meal-1a2b | Meal tracker | waiting | model: Claude Code default | effort: Claude Code default", listed)
        self.assertIn("Which file should meals go in?", listed)
        result = self.call("task_send", id="meal-1a2b", text="A new one")
        self.assertFalse(result["isError"], self.text(result))
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending["kind"], pending["id"], pending["text"]), ("send", "meal-1a2b", "A new one"))
        self.assertIs(pending["confirm"], True)
        self.assertIn("ask for confirmation", self.text(result))

    def sessions_on(self, **config):
        if self.proc:
            self.proc.terminate()
        self.config(tasks=True, **config)
        tasks = Path(self.tmp.name) / "tasks"
        sessions = Path(self.tmp.name) / "sessions"
        sessions.mkdir(exist_ok=True)
        (sessions / ("%d.json" % os.getpid())).write_text(json.dumps({
            "pid": os.getpid(), "sessionId": "sid-1", "cwd": str(self.home), "name": "Auction hunt",
            "status": "busy", "entrypoint": "cli", "kind": "interactive"}))
        self.start(BUDDY_TASKS_DIR=str(tasks), BUDDY_SESSIONS_DIR=str(sessions),
                   BUDDY_PROJECTS_DIR=str(Path(self.tmp.name) / "projects"))
        return tasks

    def test_session_tools_are_off_unless_sessions_is_true(self):
        for config in ({}, {"sessions": False}):
            self.sessions_on(**config)
            names = {t["name"] for t in self.rpc("tools/list")["tools"]}
            self.assertFalse({"session_list", "session_read", "session_send"} & names)
            self.assertTrue(self.call("session_list")["isError"])

    def test_session_tools_are_off_while_watching_is_off(self):
        self.sessions_on(sessions=True)
        self.proc.terminate()
        self.start(BUDDY_TASKS_DIR=str(Path(self.tmp.name) / "tasks"), BUDDY_WATCHING="0")
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertFalse({"session_list", "session_read", "session_send"} & names)

    def test_session_tools_reach_sessions_buddy_did_not_start(self):
        tasks = self.sessions_on(sessions=True)
        names = {t["name"] for t in self.rpc("tools/list")["tools"]}
        self.assertTrue({"session_list", "session_read", "session_send"} <= names)
        self.assertIn("pid-%d | Auction hunt | busy" % os.getpid(), self.text(self.call("session_list")))
        self.assertTrue(self.call("session_read", ref="Auction hunt")["isError"], "no transcript yet")
        result = self.call("session_send", ref="Auction hunt", text="Try the other site too")
        self.assertFalse(result["isError"], self.text(result))
        pending = json.loads((tasks / "pending.json").read_text())[-1]
        self.assertEqual((pending["kind"], pending["id"], pending["text"], pending["confirm"], pending["folder"]),
                         ("send", "pid-%d" % os.getpid(), "Try the other site too", True, str(self.home)))
        self.assertTrue(self.call("session_send", ref="nobody", text="hi")["isError"])

    def test_only_generic_denied_folders_are_built_in(self):
        self.assertEqual(set(buddy_agent.BANNED_FOLDERS),
                         {".ssh", ".aws", ".gnupg", "Library/Keychains"})

    def test_all_generic_denials(self):
        folders = (".ssh", ".aws", ".gnupg", "Library/Keychains")
        for folder in folders:
            target = self.home / folder / "plain.txt"
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text("private")
            with mock.patch.dict(os.environ, HOME=str(self.home)):
                self.assertTrue(buddy_agent.denied(str(target), []), folder)
                self.assertTrue(buddy_agent.denied(str(target.parent), []), folder)
        for name in (".env.local", "item.pem", "item.key", "MyCredentialFile", "mySECRETfile", "myTOKENfile"):
            target = self.home / name
            target.write_text("private")
            self.assertTrue(buddy_agent.denied(str(target), []), name)

    def test_private_patterns_match_basename_and_spaced_path(self):
        nested = self.home / "any" / "dir" / "payroll.txt"
        nested.parent.mkdir(parents=True)
        nested.write_text("private")
        spaced = self.home / "Folder Name" / "plain.txt"
        spaced.parent.mkdir()
        spaced.write_text("private")
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(nested), ["*payroll.txt"]))
            self.assertTrue(buddy_agent.denied(str(spaced), ["~/Folder Name/*"]))

    def test_denied_folder_via_parent_alias(self):
        protected = self.home / ".ssh"
        protected.mkdir()
        target = protected / "plain.txt"
        target.write_text("private")
        alias = self.home / "alias"
        alias.symlink_to(protected, target_is_directory=True)
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(alias / "plain.txt"), []))
            volume_alias = Path("/System/Volumes/Data" + str(self.home.resolve())) / ".ssh" / "plain.txt"
            if volume_alias.exists():
                self.assertTrue(buddy_agent.denied(str(volume_alias), []))

    def test_denied_folder_via_symlink_to_volume_alias(self):
        protected = self.home / ".ssh"
        protected.mkdir()
        nested = protected / "nested"
        nested.mkdir()
        (nested / "plain.txt").write_text("private")
        volume_alias = Path("/System/Volumes/Data" + str(self.home.resolve())) / ".ssh"
        if not volume_alias.is_dir():
            self.skipTest("Data volume alias is unavailable")
        alias = self.home / "alias"
        alias.symlink_to(volume_alias / "nested", target_is_directory=True)
        file_alias = self.home / "file-alias"
        file_alias.symlink_to(volume_alias / "nested" / "plain.txt")
        with mock.patch.dict(os.environ, HOME=str(self.home)):
            self.assertTrue(buddy_agent.denied(str(alias), []))
            self.assertTrue(buddy_agent.denied(str(file_alias), []))
        self.start()
        out = self.call("list_folder", path=str(alias))
        self.assertTrue(out["isError"])
        self.assertEqual(self.text(out), "That path is private.")

    def open_stub(self):
        marker = Path(self.tmp.name) / "opened"
        stub = Path(self.tmp.name) / "open-stub"
        stub.write_text("#!/usr/bin/python3\nimport json, os, sys\n"
                        "open(os.environ['OPEN_MARKER'], 'w').write(json.dumps(sys.argv[1:]))\n")
        stub.chmod(0o755)
        self.start(BUDDY_OPEN=str(stub), OPEN_MARKER=str(marker))
        return marker

    def test_open_links_and_documents_wait_for_yes(self):
        self.config(tasks=True)
        marker = self.open_stub()
        document = self.home / "notes.txt"
        document.write_text("hello")
        alias = self.home / "alias.txt"
        alias.symlink_to(document)
        for target in ("https://example.com/?q=hello", "HTTP://example.com/", "https://example.com/" + "x" * 2028,
                       str(alias), str(self.home)):
            with self.subTest(target=target):
                out = self.call("open", target=target)
                self.assertFalse(out["isError"], out)
                self.assertIn("Buddy will ask them for a yes or no", self.text(out))
                proposal = json.loads((self.tasks / "pending.json").read_text())[-1]
                self.assertEqual(proposal["kind"], "open")
                self.assertEqual(proposal["target"], str(Path(target).resolve()) if target.startswith("/") else target)
                self.assertFalse(marker.exists())

    def test_open_links_and_documents_refused_with_tasks_off(self):
        self.config(tasks=False)
        marker = self.open_stub()
        document = self.home / "notes.txt"
        document.write_text("hello")
        for target in ("https://example.com/", str(document)):
            out = self.call("open", target=target)
            self.assertTrue(out["isError"])
            self.assertIn("Buddy can't ask first right now", self.text(out))
            self.assertIn(str(Path(target).resolve()) if target.startswith("/") else target, self.text(out))
        self.assertFalse(marker.exists())
        self.assertFalse((self.tasks / "pending.json").exists())

    def test_open_refuses_bad_links(self):
        self.config(tasks=True)
        marker = self.open_stub()
        for tail in ("has space", "\n", "\t", "\x00", "\x1f", "\x7f", "\x85", "\u00a0", "x" * 2048,
                     "\u202egnp.exe", "a\u200bb", "caf\u00e9", "\u2066x\u2069"):
            with self.subTest(tail=tail):
                out = self.call("open", target="https://example.com/" + tail)
                self.assertTrue(out["isError"])
                self.assertEqual(self.text(out), "That link looks wrong.")
        out = self.call("open", target="https://\u0430ccounts.example/")  # a Cyrillic a
        self.assertTrue(out["isError"])
        self.assertEqual(self.text(out), "That link looks wrong.")
        self.assertFalse(marker.exists())
        self.assertFalse((self.tasks / "pending.json").exists())

    def test_open_app_name_resolves_before_opening_checked_path(self):
        module = load_server()
        app = self.home / "Applications" / "BuddyTestCalculator.app"
        app.mkdir(parents=True)
        with mock.patch.dict(os.environ, HOME=str(self.home)), \
             mock.patch.object(module.agent, "load_config", return_value={}), \
             mock.patch.object(module, "child", side_effect=[
                 subprocess.CompletedProcess([], 0, str(app) + "\n", ""),
                 subprocess.CompletedProcess([], 0, "", "")]) as child:
            module.open_target({"target": "BuddyTestCalculator"})
        self.assertEqual(child.call_args_list[0].args[0], ["/usr/bin/mdfind",
                         "kMDItemContentType == 'com.apple.application-bundle' && kMDItemFSName == 'BuddyTestCalculator.app'c"])
        self.assertEqual(child.call_args_list[1].args[0], ["/usr/bin/open", str(app.resolve())])

    def test_ambiguous_app_name_never_opens(self):
        module = load_server()
        apps = [self.home / folder / "Demo.app" for folder in ("Applications", "Downloads")]
        for app in apps:
            app.mkdir(parents=True)
        with mock.patch.dict(os.environ, HOME=str(self.home)), mock.patch.object(module, "child", return_value=
                subprocess.CompletedProcess([], 0, "\n".join(map(str, apps)), "")) as child:
            with self.assertRaisesRegex(ValueError, "full app path"):
                module.open_target({"target": "Demo"})
        self.assertEqual(child.call_count, 1)
        self.assertEqual(child.call_args.args[0][0], "/usr/bin/mdfind")

    def test_unknown_app_name_only_queries_spotlight(self):
        module = load_server()
        with mock.patch.object(module, "child", return_value=subprocess.CompletedProcess([], 0, "", "")) as child:
            with self.assertRaisesRegex(ValueError, "full app path"):
                module.open_target({"target": "BuddyMissingAppForTest"})
        self.assertEqual(child.call_count, 1)
        self.assertEqual(child.call_args.args[0][0], "/usr/bin/mdfind")

    def test_expanded_auth_denials_match_task_denials(self):
        import buddy_tasks
        for relative in (".docker/config.json", ".kube/config", ".local/share/opencode/auth.json",
                         ".config/github-copilot/session.json", ".claude.json", ".netrc"):
            with mock.patch.dict(os.environ, HOME=str(self.home)):
                self.assertTrue(buddy_agent.denied(str(self.home / relative), []), relative)
        expected = {"~/" + path + "/**" for path in buddy_agent.BANNED_FOLDERS}
        expected.update("~/" + path + ("/**" if path == ".config/github-copilot" else "")
                        for path in buddy_agent.BANNED_FILES)
        expected.add("~/.claude/sessions/*.key")  # read tools refuse every *.key by name
        self.assertEqual(set(buddy_tasks.TASK_DENY_PATHS), expected)

    def test_named_app_outside_applications_waits_for_yes(self):
        module = load_server()
        app = self.home / "Downloads" / "Loose.app"
        app.mkdir(parents=True)
        with mock.patch.dict(os.environ, HOME=str(self.home)), \
             mock.patch.object(module.agent, "load_config", return_value={}), \
             mock.patch.object(module, "child", return_value=
                 subprocess.CompletedProcess([], 0, str(app), "")) as child, \
             mock.patch.object(module, "propose_open", return_value="Waiting") as propose:
            self.assertEqual(module.open_target({"target": "Loose"}), "Waiting")
        self.assertEqual(child.call_count, 1)
        propose.assert_called_once_with(str(app.resolve()))

    def test_unresolved_app_name_never_launches(self):
        module = load_server()
        with mock.patch.object(module, "child", return_value=
                 subprocess.CompletedProcess([], 1, "", "not found")) as child:
            with self.assertRaisesRegex(ValueError, "full app path"):
                module.open_target({"target": 'No such app; "quoted"'})
        self.assertEqual(child.call_count, 1)

    def test_open_refuses_scripts_and_executable_files(self):
        script = self.home / "start.command"
        script.write_text("hello")
        executable = self.home / "plain"
        executable.write_text("hello")
        executable.chmod(0o755)
        shortcuts = [self.home / name for name in ("site.webloc", "old.inetloc", "doc.fileloc", "LOUD.WEBLOC")]
        for shortcut in shortcuts:
            shortcut.write_text("<plist/>")
        app = self.home / "Applications" / "Example.app"
        app.mkdir(parents=True)
        self.config(tasks=True)
        marker = self.open_stub()
        for target in [script, executable] + shortcuts:
            with self.subTest(target=target.name):
                out = self.call("open", target=str(target))
                self.assertTrue(out["isError"])
                self.assertEqual(self.text(out), "I don't open scripts or installers.")
                self.assertFalse(marker.exists())
        self.assertFalse(self.call("open", target=str(app))["isError"])
        self.assertEqual(json.loads(marker.read_text()), [str(app.resolve())])
        self.assertFalse((self.tasks / "pending.json").exists())

    def test_open_asks_before_apps_outside_applications_folders(self):
        downloads = self.home / "Downloads"
        downloads.mkdir()
        loose = downloads / "Invoice.app"
        loose.mkdir()
        (self.home / "Applications").mkdir()
        disguised = self.home / "Applications" / "Invoice.app"  # a link into Downloads
        disguised.symlink_to(loose, target_is_directory=True)
        self.config(tasks=True)
        marker = self.open_stub()
        for target in (loose, disguised, "~/Downloads/Invoice.app"):
            with self.subTest(target=str(target)):
                out = self.call("open", target=str(target))
                self.assertFalse(out["isError"], out)
                self.assertIn("Buddy will ask them for a yes or no", self.text(out))
                proposal = json.loads((self.tasks / "pending.json").read_text())[-1]
                self.assertEqual((proposal["kind"], proposal["target"]), ("open", str(loose.resolve())))
                (self.tasks / "pending.json").unlink()
        self.assertFalse(marker.exists())

    def test_open_and_reveal_refuse_private_paths(self):
        target = self.home / ".ssh" / "plain.txt"
        target.parent.mkdir()
        target.write_text("private")
        self.config(tasks=True)
        marker = self.open_stub()
        for name, key in (("open", "target"), ("reveal", "path")):
            out = self.call(name, **{key: str(target)})
            self.assertTrue(out["isError"])
            self.assertEqual(self.text(out), "That path is private.")
        self.assertFalse(marker.exists())
        self.assertFalse((self.tasks / "pending.json").exists())

    def test_read_file_allows_100000_characters(self):
        target = self.home / "large.txt"
        target.write_text("x" * 110000)
        self.start()
        out = self.call("read_file", path=str(target), max_chars=100000)
        self.assertEqual(self.text(out), "x" * 100000 + "\n[… truncated, about 10000 more bytes]")

    def test_read_file_limit_counts_unicode_characters(self):
        target = self.home / "unicode.txt"
        target.write_text("ü" * 30000)
        self.start()
        out = self.call("read_file", path=str(target), max_chars=20000)
        self.assertEqual(self.text(out), "ü" * 20000 + "\n[… truncated, about 20000 more bytes]")

    def test_read_file_stops_after_cap(self):
        import io
        module = load_server()
        class CountingStream(io.BytesIO):
            def __init__(self, content):
                super().__init__(content)
                self.bytes_read = 0

            def read(self, size=-1):
                data = super().read(size)
                self.bytes_read += len(data)
                return data

            def read1(self, size=-1):
                data = super().read1(size)
                self.bytes_read += len(data)
                return data

        stream = CountingStream(b"x" * (5 * 1024 * 1024))
        with mock.patch.object(module, "path_of", return_value="/tmp/plain"), \
             mock.patch.object(module.os.path, "isfile", return_value=True), \
             mock.patch("builtins.open", return_value=stream):
            module.read_file({"path": "/tmp/plain", "max_chars": 20000})
        self.assertGreater(stream.bytes_read, 0)
        self.assertLessEqual(stream.bytes_read, 20000 * 4 + 8192)

    def test_child_timeout_returns_tool_error(self):
        module = load_server()
        with mock.patch.object(module, "child", side_effect=subprocess.TimeoutExpired(["/usr/bin/open"], 15)), \
             mock.patch.object(module, "path_of", return_value=str(self.home)), \
             mock.patch.object(module.agent, "log"):
            # An app name opens at once; a folder or link would become a proposal, written to
            # the real tasks folder by this in-process server.
            for name, arguments in (("open", {"target": "Calculator"}),
                                    ("reveal", {"path": str(self.home)})):
                out = module.handle({"method": "tools/call", "params": {"name": name, "arguments": arguments}})
                self.assertTrue(out["isError"])
                self.assertIsInstance(self.text(out), str)


if __name__ == "__main__":
    unittest.main()
