"""Task sessions (bin/buddy_tasks.py, bin/buddy-task) against fake open, tmux and claude.

The fake open runs the .command file the way Terminal would; the fake tmux runs the
session's command in place and writes down what gets typed; the fake claude writes the
session file Claude Code keeps (with a Remote Control id) and waits to be stopped.
"""
import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "bin"))
import buddy_tasks as bt  # noqa: E402

FAKE_OPEN = """#!/usr/bin/python3
import os, subprocess, sys
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write("open " + " ".join(sys.argv[1:]) + "\\n")
subprocess.Popen([sys.argv[-1]], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
"""
FAKE_TMUX = """#!/usr/bin/python3
import os, signal, sys
args = sys.argv[1:]
while args and args[0] in ("-L", "-f"):
    args = args[2:]
state = os.environ["FAKE_STATE"]
def opt(flag):
    return args[args.index(flag) + 1]
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write("tmux " + " ".join(args) + "\\n")
cmd = args[0]
if cmd == "new-session":
    with open(os.path.join(state, opt("-s")), "w") as out:
        out.write(str(os.getpid()))
    os.environ["TMUX_PANE"] = "%1"
    with open(os.path.join(state, "pane-session"), "w") as out:
        out.write(opt("-s"))
    os.chdir(opt("-c"))
    os.execv("/bin/bash", ["/bin/bash", "-c", args[-1]])
marker = os.path.join(state, opt("-t") if "-t" in args else "none")
if cmd == "has-session":
    try:
        os.kill(int(open(marker).read()), 0)
    except (OSError, ValueError):
        sys.exit(1)
elif cmd == "kill-session":
    try:
        os.kill(int(open(marker).read()), signal.SIGTERM)
        os.remove(marker)
    except (OSError, ValueError):
        sys.exit(1)
elif cmd == "list-panes":
    print("%1")
    print("%2")
elif cmd == "display":
    if opt("-t") != "%1":
        sys.exit(1)
    session = open(os.path.join(state, "pane-session")).read()
    pid = open(os.path.join(state, session)).read()
    print(session + " " + os.environ.get("FAKE_FOREGROUND", "claude") + " 0 " + os.environ.get("FAKE_PANE_PID", pid))
elif cmd == "load-buffer":
    with open(os.path.join(state, "buffer"), "w") as out:
        out.write(sys.stdin.read())
elif cmd == "paste-buffer":
    with open(os.path.join(state, "typed"), "a") as out:
        out.write(open(os.path.join(state, "buffer")).read())
elif cmd == "send-keys":
    with open(os.path.join(state, "typed"), "a") as out:
        out.write("<" + args[-1] + ">")
"""
FAKE_CLAUDE = """#!/usr/bin/python3
import json, os, signal, sys, time
with open(os.environ["FAKE_LOG"], "a") as log:
    log.write("claude " + json.dumps(sys.argv[1:]) + "\\n")
sessions = os.environ["BUDDY_SESSIONS_DIR"]
with open(os.path.join(sessions, "%d.json" % os.getpid()), "w") as out:
    json.dump({"pid": os.getpid(), "sessionId": "sess-1", "bridgeSessionId": os.environ.get("FAKE_BRIDGE") or None}, out)
signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
for _ in range(300):
    time.sleep(0.1)
"""


class TaskTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.tasks, self.sessions, self.state = root / "tasks", root / "sessions", root / "state"
        for d in (self.sessions, self.state, root / "fakes", root / "work"):
            d.mkdir()
        self.work = str((root / "work").resolve())
        self.log = root / "log"
        fakes = {}
        for name, body in (("open", FAKE_OPEN), ("tmux", FAKE_TMUX), ("claude", FAKE_CLAUDE)):
            path = root / "fakes" / name
            path.write_text(body)
            path.chmod(0o755)
            fakes[name] = str(path)
        self.env = {"BUDDY_OPEN": fakes["open"], "BUDDY_TMUX": fakes["tmux"], "BUDDY_CLAUDE": fakes["claude"],
                    "BUDDY_AGENT_DIR": str(root / "agent"),
                    "BUDDY_SESSIONS_DIR": str(self.sessions), "BUDDY_TASKS_DIR": str(self.tasks),
                    "FAKE_LOG": str(self.log), "FAKE_STATE": str(self.state), "FAKE_BRIDGE": "session_abc"}
        patches = [mock.patch.dict(os.environ, self.env), mock.patch.object(bt, "TASKS", self.tasks),
                   mock.patch.object(bt.agent, "AGENT", root / "agent"),
                   mock.patch.object(bt, "SESSIONS", self.sessions), mock.patch.object(bt, "PID_WAIT", 10),
                   mock.patch.object(bt, "pid_start", return_value="Mon Jan  1 00:00:00 2024"),
                   mock.patch.object(bt, "LINK_WAIT", 5)]
        for p in patches:
            p.start()
            self.addCleanup(p.stop)
        self.started = []

    def tearDown(self):
        for task in self.started:
            try:
                bt.stop(task["id"])
                # A synthetic SessionEnd may precede the fake process exiting.
                if bt.task_pid_alive(task):
                    os.kill(task["pid"], 15)
            except (bt.TaskError, OSError):
                pass
        self.tmp.cleanup()

    def start(self, **req):
        task = bt.start(dict({"task": "Build a meal tracker", "name": "Meal tracker", "folder": self.work,
                              "origin": "telegram", "owner": "Sam"}, **req))
        self.started.append(task)
        return task

    def events(self, task_id):
        lines = (self.tasks / task_id / "events.jsonl").read_text().splitlines()
        return [json.loads(line) for line in lines]

    def typed(self):
        path = self.state / "typed"
        return path.read_text() if path.exists() else ""

    def test_start_opens_a_remote_session_in_tmux(self):
        task = self.start()
        self.assertTrue(task["id"].startswith("meal-tracker-"))
        self.assertEqual(task["url"], "https://claude.ai/code/session_abc")
        self.assertEqual(task["state"], "working")
        self.assertTrue(task["tmux"])
        self.assertEqual(task["pane"], "%1")
        self.assertTrue(bt.pid_alive(task["pid"]))
        log = self.log.read_text()
        self.assertIn("open -a Terminal", log)
        self.assertIn("tmux new-session -A -s buddy-" + task["id"] + " -c " + self.work, log)
        argv = json.loads(next(l for l in log.splitlines() if l.startswith("claude "))[7:])
        self.assertEqual(argv[:4], ["--remote-control", "Meal tracker", "-n", "Meal tracker"])
        self.assertEqual(argv[4], "--settings")
        self.assertTrue(argv[-1].startswith("Build a meal tracker"), "the task is its first message")
        self.assertIn("over Telegram", argv[-1])
        self.assertIn("Sam can follow along", argv[-1])
        hooks = json.loads(Path(argv[5]).read_text())["hooks"]
        self.assertEqual(set(hooks), set(bt.HOOKED))
        command = hooks["Stop"][0]["hooks"][0]["command"]
        self.assertTrue(command.endswith("hook " + task["id"]))
        self.assertTrue(command.startswith("BUDDY_TASKS_DIR=" + str(self.tasks)), "the hook knows the folder without Buddy's environment")
        quiet = subprocess.run(command, shell=True, input=json.dumps({"hook_event_name": "Stop", "last_assistant_message": "hi"}),
                               capture_output=True, text=True, env={"PATH": "/usr/bin:/bin"})
        self.assertEqual((quiet.returncode, quiet.stdout), (0, ""))
        self.assertEqual(self.events(task["id"])[-1]["text"], "hi")
        self.assertEqual(hooks["PostToolUse"][0]["matcher"], "*")
        self.assertTrue(bt.alive(bt.load(task["id"])))

    def test_start_saves_topic_and_enabled_permission_hook(self):
        task = self.start(approvals=True, thread=77, thread_bot="123")
        self.assertEqual(bt.load(task["id"])["thread"], 77)
        self.assertEqual(bt.describe(task)["thread"], 77)
        self.assertEqual(bt.describe(task)["thread_bot"], "123")
        settings = json.loads((self.tasks / task["id"] / "settings.json").read_text())
        self.assertIn("PermissionRequest", settings["hooks"])

    def test_pick_model_knows_the_names_they_say(self):
        for said, model in (("Opus", "claude-opus-5-6"), ("Opus 5.6", "claude-opus-5-6"), ("sonnet 5.6", "claude-sonnet-5-6"),
                            ("opus 5.5", "claude-opus-5-5"), ("Opus 5", "claude-opus-5"),
                            ("claude-opus-5-5", "claude-opus-5-5"), ("sonnet", "claude-sonnet-5-6"),
                            ("Haiku 5.5", "claude-haiku-5-5"), ("fable", "claude-fable-5-2"),
                            ("Fable 5.2", "claude-fable-5-2"), ("claude-fable-5-2", "claude-fable-5-2"),
                            ("opus 4.7", "claude-opus-4-7"), ("fable 5.1", "claude-fable-5-1"), ("Sonnet 5", "claude-sonnet-5"),
                            ("fable five point two", "claude-fable-5-2"), ("Claude Haiku 4.5", "claude-haiku-4-5"),
                            ("claude-sonnet-4-5-20250929", "claude-sonnet-4-5"), ("Opus 4.7 please", "claude-opus-4-7"),
                            ("Sonnet 5.5 at medium effort", "claude-sonnet-5-5")):
            self.assertEqual(bt.pick_model(said), model, said)
        for said in ("", None, "claude", "gpt-5", "opus 4.1", "sonnet 5.5.5", "fable 6", "the best one", "medium"):
            self.assertIsNone(bt.pick_model(said), said)
        for model in bt.MODEL_NAMES:
            if model.startswith("claude-"):
                self.assertEqual(bt.pick_model(model), model, "every named model can be asked for by its id")
                self.assertEqual(bt.pick_model(bt.MODEL_NAMES[model]), model, "and by its name")

    def test_route_asks_the_newest_sonnet_isolated(self):
        fake, log = Path(self.work) / "router", Path(self.work) / "route.json"
        fake.write_text('#!/usr/bin/python3\nimport json, os, sys\nopen(os.environ["ROUTE_LOG"], "w").write(json.dumps({"argv": sys.argv[1:], "job": sys.stdin.read(), "cwd": os.getcwd()}))\nprint(json.dumps({"type": "result", "result": os.environ.get("ROUTE_SAYS", "")}))\n')
        fake.chmod(0o755)
        agent_dir = Path(self.work) / "agent"
        with mock.patch.object(bt.bc, "CLAUDE", str(fake)), mock.patch.object(bt.agent, "AGENT", agent_dir), \
                mock.patch.dict(os.environ, ROUTE_LOG=str(log),
                                ROUTE_SAYS='Sure: {"model": "Fable", "why": "Deep design across the whole system."}'):
            self.assertEqual(bt.route("Redesign the app", "/tmp"),
                             {"model": "claude-fable-5-2", "why": "Deep design across the whole system"})
        seen = json.loads(log.read_text())
        argv = seen["argv"]
        self.assertEqual(argv[argv.index("--model") + 1], bt.MODELS["sonnet"], "the newest Sonnet decides")
        for flag in ("--setting-sources", "--strict-mcp-config", "--no-session-persistence"):
            self.assertIn(flag, argv, "isolated: no settings, hooks or MCP, nothing saved")
        self.assertEqual(argv[argv.index("--tools") + 1], "", "and no tools")
        self.assertIn("Redesign the app", seen["job"])
        self.assertEqual(os.path.realpath(seen["cwd"]), os.path.realpath(agent_dir / "work"), "away from any CLAUDE.md")
        for says in ('{"model": "gpt-5"}', "no idea", ""):
            with mock.patch.object(bt.bc, "CLAUDE", str(fake)), mock.patch.object(bt.agent, "AGENT", agent_dir), \
                    mock.patch.dict(os.environ, ROUTE_LOG=str(log), ROUTE_SAYS=says):
                self.assertIsNone(bt.route("x", "/tmp"), says)
        with mock.patch.object(bt.bc, "CLAUDE", str(Path(self.work) / "missing")), \
                mock.patch.object(bt.agent, "AGENT", agent_dir):
            self.assertIsNone(bt.route("x", "/tmp"), "no Claude Code: no pick, the default model")

    def test_pick_effort_knows_the_levels_they_say(self):
        for said, effort in (("low", "low"), ("Medium", "medium"), ("med", "medium"), ("high effort", "high"),
                             ("xhigh", "xhigh"), ("x-high", "xhigh"), ("Extra high", "xhigh"), ("max", "max"),
                             ("maximum effort", "max"), ("at medium effort", "medium")):
            self.assertEqual(bt.pick_effort(said), effort, said)
        for said in ("", None, "ultra", "super", "fable", "very very high"):
            self.assertIsNone(bt.pick_effort(said), said)
        self.assertEqual(bt.effort_name("medium"), "medium")
        self.assertEqual(bt.effort_name(None), "Claude Code default")
        self.assertEqual(bt.model_name("claude-sonnet-5-5"), "Sonnet 5.5")
        self.assertEqual(bt.model_name("claude-fable-5-2"), "Fable 5.2")
        self.assertEqual(bt.model_name("claude-fable-5-1"), "Fable 5.1", "a task started before 5.2 still reads right")
        self.assertEqual(bt.model_name("claude-opus-4-1"), "claude-opus-4-1")
        self.assertEqual(bt.model_name(None), "Claude Code default")

    def test_model_and_effort_pass_through_and_bad_ones_drop(self):
        task = self.start(model="claude-opus-5-5", effort="xhigh")
        argv = json.loads(next(l for l in self.log.read_text().splitlines() if l.startswith("claude "))[7:])
        self.assertEqual(argv[argv.index("--model") + 1], "claude-opus-5-5")
        self.assertIn("xhigh", argv)
        self.assertEqual(bt.load(task["id"])["model"], "claude-opus-5-5", "task_list can say which model it runs on")
        self.assertEqual(bt.load(task["id"])["effort"], "xhigh", "and at which effort")
        self.assertEqual(bt.describe(bt.load(task["id"]))["effort"], "xhigh", "Buddy's card and /tasks get it too")
        self.log.write_text("")
        self.start(model="opus; rm -rf /", effort="ultra")
        argv = json.loads(next(l for l in self.log.read_text().splitlines() if l.startswith("claude "))[7:])
        self.assertNotIn("--model", argv)
        self.assertNotIn("--effort", argv)

    def test_start_without_tmux_runs_in_terminal(self):
        with mock.patch.dict(os.environ, {"BUDDY_TMUX": ""}):
            task = self.start(origin="chat")
        self.assertFalse(task["tmux"])
        self.assertTrue(task["pid_start"])
        self.assertEqual(task["pid_start"], bt.pid_start(task["pid"]))
        self.assertNotIn("tmux", self.log.read_text())
        self.assertIn("in Buddy's chat", (self.tasks / task["id"] / "prompt.md").read_text())
        with self.assertRaises(bt.TaskError) as err:
            bt.send(task["id"], "hello")
        self.assertIn("tmux", str(err.exception))

    def test_start_needs_a_real_folder_and_a_task(self):
        with self.assertRaises(bt.TaskError):
            bt.start({"task": "x", "name": "x", "folder": self.work + "/nope"})
        with self.assertRaises(bt.TaskError):
            bt.start({"task": "  ", "name": "x", "folder": self.work})

    def test_no_link_yet_still_starts(self):
        with mock.patch.dict(os.environ, {"FAKE_BRIDGE": ""}):
            task = self.start()
        self.assertIsNone(task["url"])
        self.assertTrue(task["pid"])

    def test_claude_never_starting_is_an_error(self):
        broken = Path(self.tmp.name) / "fakes" / "dead-claude"
        broken.write_text("#!/bin/sh\nexit 1\n")
        broken.chmod(0o755)
        with mock.patch.dict(os.environ, {"BUDDY_CLAUDE": str(broken)}), \
                mock.patch.object(bt, "launcher", lambda *a: "#!/bin/bash\nexit 1\n"), \
                mock.patch.object(bt, "PID_WAIT", 1):
            with self.assertRaises(bt.TaskError):
                bt.start({"task": "x", "name": "Broken", "folder": self.work})
        task = next(t for t in bt.all_tasks() if t["name"] == "Broken")
        self.assertEqual(task["state"], "ended")

    def test_hooks_track_state_and_report_what_matters(self):
        task = self.start()
        tid = task["id"]
        bt.hook(tid, {"hook_event_name": "UserPromptSubmit", "session_id": "s"})
        self.assertEqual(bt.load(tid)["state"], "working")
        bt.hook(tid, {"hook_event_name": "Notification", "notification_type": "idle_prompt", "message": "waiting"})
        self.assertEqual(self.events(tid), [], "idle reminders aren't news")
        bt.hook(tid, {"hook_event_name": "Notification", "notification_type": "permission_prompt",
                      "message": "Claude needs your permission to use Bash"})
        self.assertEqual(bt.load(tid)["state"], "asking")
        bt.hook(tid, {"hook_event_name": "PostToolUse"})
        self.assertEqual(bt.load(tid)["state"], "working", "the tool ran, so the question was answered")
        bt.hook(tid, {"hook_event_name": "Stop", "last_assistant_message": "Done: added the meal log."})
        self.assertEqual(bt.load(tid)["state"], "waiting")
        self.assertEqual(bt.load(tid)["last"], "Done: added the meal log.")
        self.assertEqual([(e["kind"], e["text"]) for e in self.events(tid)],
                         [("asking", "Claude needs your permission to use Bash"), ("done", "Done: added the meal log.")])
        bt.hook(tid, {"hook_event_name": "SessionEnd"})
        bt.hook(tid, {"hook_event_name": "SessionEnd"})
        self.assertEqual([e["kind"] for e in self.events(tid)].count("ended"), 1)
        bt.hook(tid, {"hook_event_name": "Stop", "last_assistant_message": "late"})
        self.assertEqual(len(self.events(tid)), 3, "nothing after the end")

    def test_a_task_remembers_every_session_id_it_has_had(self):
        task = self.start()
        first = bt.load(task["id"])["session_ids"]
        self.assertEqual(first, [bt.load(task["id"])["session_id"]])
        bt.hook(task["id"], {"hook_event_name": "UserPromptSubmit", "session_id": "new-id-after-clear"})
        bt.hook(task["id"], {"hook_event_name": "UserPromptSubmit", "session_id": "new-id-after-clear"})
        saved = bt.load(task["id"])
        self.assertEqual(saved["session_id"], "new-id-after-clear")
        self.assertEqual(saved["session_ids"], first + ["new-id-after-clear"])

    def test_stop_hook_without_the_message_reads_the_transcript(self):
        task = self.start()
        transcript = Path(self.tmp.name) / "t.jsonl"
        transcript.write_text("\n".join(json.dumps(x) for x in [
            {"type": "user", "message": {"role": "user", "content": "hi"}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "Working on it"}]}},
            {"type": "assistant", "message": {"content": [{"type": "tool_use", "name": "Bash"}]}},
            {"type": "assistant", "message": {"content": [{"type": "text", "text": "All done."}]}},
        ]) + "\nnot json\n")
        bt.hook(task["id"], {"hook_event_name": "Stop", "transcript_path": str(transcript)})
        self.assertEqual(self.events(task["id"])[-1]["text"], "All done.")

    def test_clear_and_resume_keep_the_task_alive(self):
        task = self.start()
        for reason in ("clear", "resume"):
            bt.hook(task["id"], {"hook_event_name": "SessionEnd", "reason": reason})
            self.assertEqual(bt.load(task["id"])["state"], "waiting", reason)
        bt.hook(task["id"], {"hook_event_name": "SessionEnd", "reason": "prompt_input_exit"})
        self.assertEqual(bt.load(task["id"])["state"], "ended")

    def test_only_real_questions_mean_asking(self):
        task = self.start()
        before = len(self.events(task["id"]))
        for kind in ("idle_prompt", "auth_success", "agent_completed", "elicitation_complete", "quota_auto_resume_fired"):
            bt.hook(task["id"], {"hook_event_name": "Notification", "notification_type": kind, "message": "fyi"})
            self.assertEqual(bt.load(task["id"])["state"], "working", kind)
        self.assertEqual(len(self.events(task["id"])), before)
        bt.hook(task["id"], {"hook_event_name": "Notification", "notification_type": "agent_needs_input", "message": "?"})
        self.assertEqual(bt.load(task["id"])["state"], "asking")

    def test_not_done_while_background_agents_run(self):
        task = self.start()
        with bt.edit(task["id"]) as t:
            t["state"] = "working"
        bt.hook(task["id"], {"hook_event_name": "Stop", "last_assistant_message": "Started two agents.",
                             "background_tasks": [{"id": "a"}]})
        self.assertEqual(bt.load(task["id"])["state"], "working")
        self.assertNotIn("done", [e["kind"] for e in self.events(task["id"])])
        bt.hook(task["id"], {"hook_event_name": "Stop", "last_assistant_message": "All done.", "background_tasks": []})
        self.assertEqual(self.events(task["id"])[-1]["kind"], "done")

    def test_send_never_answers_a_dialog_on_the_screen(self):
        task = self.start()
        real = bt.tmux
        def fake(*args, **kw):
            if args[0] == "capture-pane":
                return subprocess.CompletedProcess([], 0, "What do you want to do?\n❯ 1. Stop and wait for limit to reset\n  2. Upgrade")
            return real(*args, **kw)
        with mock.patch.object(bt, "tmux", side_effect=fake), self.assertRaisesRegex(bt.TaskError, "showing a question"):
            bt.send(task["id"], "hello")
        self.assertEqual(self.typed(), "")

    def test_send_pastes_then_presses_enter(self):
        task = self.start()
        with mock.patch("buddy_agent.load_config", return_value={"owner": "Sam"}):
            bt.send(task["id"], "Use a new file.\nAnd add water tracking.")
        self.assertEqual(self.typed(), "[Relayed by Buddy, Sam's desktop sidekick, at Sam's request; not typed by Sam] "
                         "Use a new file.\nAnd add water tracking.<Enter>")
        self.assertIn("paste-buffer -p -d -b buddy-send-%s -t %%1" % task["id"], self.log.read_text())

    def test_old_task_uses_first_pane_and_checks_foreground(self):
        task = self.start()
        with bt.edit(task["id"]) as old:
            old.pop("pane")
        bt.send(task["id"], "hello")
        self.assertIn("list-panes -s -t buddy-" + task["id"], self.log.read_text())
        self.assertIn("-t %1", self.log.read_text())
        with mock.patch.dict(os.environ, {"FAKE_FOREGROUND": "zsh"}):
            with self.assertRaisesRegex(bt.TaskError, "Claude isn't in front"):
                bt.send(task["id"], "do not run this")
        self.assertNotIn("do not run this", self.typed())

    def test_shell_in_recorded_pane_refuses_paste(self):
        task = self.start()
        with mock.patch.dict(os.environ, {"FAKE_FOREGROUND": "zsh"}):
            with self.assertRaisesRegex(bt.TaskError, "Claude isn't in front"):
                bt.send(task["id"], "echo unsafe")
        self.assertEqual(self.typed(), "")
        self.assertNotIn("load-buffer", self.log.read_text())

    def test_version_and_node_foregrounds_accept_replies(self):
        task = self.start()
        for command in ("2.1.321", "2.1.319", "node", "claude"):
            with self.subTest(command=command), mock.patch.dict(os.environ, FAKE_FOREGROUND=command):
                bt.send(task["id"], "hello " + command)
        self.assertEqual(self.typed().count("<Enter>"), 4)

    def test_foreground_rejects_shell_editor_wrong_pid_or_session(self):
        task = {"id": "demo", "pid": 123}
        for command in ("zsh", "bash", "vim", "2.1.321-beta"):
            with self.subTest(command=command), mock.patch.object(bt, "tmux", return_value=
                    subprocess.CompletedProcess([], 0, "buddy-demo %s 0 123" % command)):
                with self.assertRaises(bt.TaskError):
                    bt.check_foreground(task, "%1")
        for output in ("buddy-demo node 0 456", "buddy-other claude 0 123", "buddy-demo 2.1.321 1 123"):
            with mock.patch.object(bt, "tmux", return_value=subprocess.CompletedProcess([], 0, output)):
                with self.assertRaises(bt.TaskError):
                    bt.check_foreground(task, "%1")
        with mock.patch.object(bt, "tmux", return_value=subprocess.CompletedProcess([], 0, "buddy-demo node 0 456")):
            bt.check_foreground({"id": "demo"}, "%1")

    def test_foreground_change_after_paste_refuses_enter(self):
        task = self.start()
        def switch(_):
            os.environ["FAKE_FOREGROUND"] = "zsh"
        with mock.patch.dict(os.environ, {"FAKE_FOREGROUND": "claude"}), \
                mock.patch.object(bt.time, "sleep", side_effect=switch):
            with self.assertRaisesRegex(bt.TaskError, "Claude isn't in front"):
                bt.send(task["id"], "hello")
        self.assertIn("hello", self.typed())
        self.assertNotIn("<Enter>", self.typed())

    def test_send_waits_while_a_permission_question_is_open(self):
        task = self.start()
        bt.hook(task["id"], {"hook_event_name": "Notification", "notification_type": "permission_prompt", "message": "?"})
        with self.assertRaises(bt.TaskError) as err:
            bt.send(task["id"], "yes")
        self.assertIn("permission", str(err.exception))
        self.assertEqual(self.typed(), "")

    def test_stop_ends_it_once(self):
        task = self.start()
        bt.stop(task["id"])
        bt.hook(task["id"], {"hook_event_name": "SessionEnd"})
        self.assertEqual(bt.load(task["id"])["state"], "ended")
        self.assertEqual([e["kind"] for e in self.events(task["id"])], ["ended"])
        self.assertFalse(bt.alive(bt.load(task["id"])))
        with self.assertRaises(bt.TaskError):
            bt.send(task["id"], "hello?")

    def test_sweep_marks_a_vanished_session_ended(self):
        task = self.start()
        os.kill(task["pid"], 15)
        time.sleep(0.3)
        shown = bt.sweep()
        self.assertEqual([t["state"] for t in shown], ["ended"], "ended today, so still listed")
        self.assertEqual([e["kind"] for e in self.events(task["id"])], ["ended"])
        with bt.edit(task["id"]) as old:
            old["ended"] = time.time() - 2 * bt.KEEP_ENDED
        self.assertEqual(bt.sweep(), [])

    def test_sweep_recovers_late_link_once_and_tracks_session_changes(self):
        with mock.patch.dict(os.environ, {"FAKE_BRIDGE": ""}), mock.patch.object(bt, "LINK_WAIT", 0):
            task = self.start()
        self.assertIsNone(task["url"])
        path = self.sessions / (str(task["pid"]) + ".json")
        for sid, bridge in (("sess-1", "late"), ("sess-2", "new")):
            path.write_text(json.dumps({"sessionId": sid, "bridgeSessionId": bridge}))
            self.assertEqual(bt.sweep()[0]["url"], "https://claude.ai/code/" + bridge)
            bt.sweep()
            path.write_text(json.dumps({"sessionId": sid}))
            self.assertEqual(bt.sweep()[0]["url"], "https://claude.ai/code/" + bridge)
            path.write_text(json.dumps({"sessionId": sid, "bridgeSessionId": bridge}))
            bt.sweep()
        path.write_text(json.dumps({"sessionId": "sess-3"}))
        self.assertEqual(bt.sweep()[0]["url"], "https://claude.ai/code/new")
        path.write_text(json.dumps({"sessionId": "sess-3", "bridgeSessionId": "new"}))
        bt.sweep()
        events = [e for e in self.events(task["id"]) if e["kind"] == "link_ready"]
        self.assertEqual([e["url"] for e in events], ["https://claude.ai/code/late", "https://claude.ai/code/new"])
        self.assertEqual(bt.load(task["id"])["session_ids"], ["sess-1", "sess-2", "sess-3"])

    def test_reopen_attaches_a_new_window(self):
        task = self.start()
        bt.reopen(task["id"], "Terminal")
        time.sleep(0.5)
        self.assertIn("tmux attach -t buddy-" + task["id"], self.log.read_text())

    def test_propose_and_unknown_ids(self):
        bt.propose({"kind": "start", "task": "x", "name": "y"})
        pending = json.loads((self.tasks / bt.PENDING).read_text())
        self.assertEqual(pending[0]["kind"], "start")
        self.assertGreater(pending[0]["at"], time.time() - 5)
        self.assertIsNone(bt.load("../../etc"))
        with self.assertRaises(bt.TaskError):
            bt.stop("nope")

    def test_proposals_preserve_order_and_read_legacy_record(self):
        self.tasks.mkdir()
        bt.write_json(self.tasks / bt.PENDING, {"kind": "open", "target": "first", "at": time.time()})
        bt.propose({"kind": "open", "target": "second"})
        bt.propose({"kind": "open", "target": "third"})
        self.assertEqual([bt.take_proposal()["target"] for _ in range(3)], ["first", "second", "third"])
        self.assertIsNone(bt.take_proposal())

    def test_cli_takes_one_proposal_at_a_time(self):
        bt.propose({"kind": "open", "target": "first"})
        bt.propose({"kind": "open", "target": "second"})
        cli = [sys.executable, str(ROOT / "bin" / "buddy-task"), "take-proposal"]
        for expected in ("first", "second", None):
            out = subprocess.run(cli, capture_output=True, text=True, timeout=5)
            reply = json.loads(out.stdout)
            self.assertTrue(reply["ok"])
            self.assertEqual(reply["proposal"]["target"] if reply["proposal"] else None, expected)

    def test_folders_prefers_configured_projects(self):
        self.assertEqual(bt.folders({"projects": [self.work, self.work + "/missing"]}), [self.work])

    def test_cli(self):
        env = dict(os.environ)
        cli = [sys.executable, str(ROOT / "bin" / "buddy-task")]
        out = subprocess.run(cli + ["hook", "nope"], input="not json", capture_output=True, text=True, env=env)
        self.assertEqual((out.returncode, out.stdout), (0, ""), "a hook is silent and never fails")
        out = subprocess.run(cli + ["send", "nope"], input="hi", capture_output=True, text=True, env=env)
        self.assertEqual(json.loads(out.stdout), {"ok": False, "error": "That session has ended."})
        out = subprocess.run(cli + ["start"], input=json.dumps({"task": "Fix the build", "name": "Fix build",
                             "folder": self.work}), capture_output=True, text=True, env=env, timeout=30)
        reply = json.loads(out.stdout)
        self.started.append(reply["task"])
        self.assertTrue(reply["ok"])
        self.assertEqual(reply["task"]["url"], "https://claude.ai/code/session_abc")
        out = subprocess.run(cli + ["list"], capture_output=True, text=True, env=env)
        self.assertEqual([t["name"] for t in json.loads(out.stdout)["tasks"]], ["Fix build"])
        hook = subprocess.run(cli + ["hook", reply["task"]["id"]], capture_output=True, text=True, env=env,
                              input=json.dumps({"hook_event_name": "Stop", "last_assistant_message": "ok"}))
        self.assertEqual(hook.stdout, "")
        self.assertEqual(self.events(reply["task"]["id"])[-1]["text"], "ok")


class TaskIdentityTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.tasks = Path(self.tmp.name)
        patch = mock.patch.object(bt, "TASKS", self.tasks)
        patch.start()
        self.addCleanup(patch.stop)
        self.tid = "job-1234"
        self.folder = self.tasks / self.tid
        self.folder.mkdir()
        (self.folder / "events.jsonl").touch()

    def seed(self, **fields):
        task = dict(id=self.tid, state="working", tmux=False, pid=123, created=100)
        task.update(fields)
        bt.write_json(self.folder / "task.json", task)
        return task

    def test_ended_record_never_signals_or_stops_tmux(self):
        for tmux in (False, True):
            task = self.seed(state="ended", tmux=tmux)
            with mock.patch.object(bt.os, "kill") as kill, mock.patch.object(bt, "tmux") as call:
                self.assertEqual(bt.stop(self.tid), task)
                kill.assert_not_called()
                call.assert_not_called()

    def test_reused_or_unverifiable_pid_never_receives_sigterm(self):
        for recorded, current in (("original", "replacement"), ("original", None), (None, "replacement")):
            with self.subTest(recorded=recorded, current=current):
                self.seed(pid_start=recorded)
                with mock.patch.object(bt, "pid_alive", return_value=True), \
                        mock.patch.object(bt, "pid_start", return_value=current), \
                        mock.patch.object(bt.os, "kill") as kill:
                    self.assertEqual(bt.stop(self.tid)["state"], "ended")
                    kill.assert_not_called()

    def test_matching_process_and_active_legacy_record_remain_stoppable(self):
        for fields in ({"pid_start": "original"}, {}):
            with self.subTest(fields=fields):
                self.seed(**fields)
                with mock.patch.object(bt, "pid_alive", return_value=True), \
                        mock.patch.object(bt, "pid_start", return_value="original"), \
                        mock.patch.object(bt.os, "kill") as kill:
                    self.assertEqual(bt.stop(self.tid)["state"], "ended")
                    kill.assert_called_once_with(123, bt.signal.SIGTERM)

    def test_identity_mismatch_also_ends_swept_bare_pid(self):
        self.seed(pid_start="original")
        with mock.patch.object(bt, "pid_alive", return_value=True), \
                mock.patch.object(bt, "pid_start", return_value="replacement"), \
                mock.patch.object(bt.os, "kill") as kill:
            self.assertEqual(bt.sweep()[0]["state"], "ended")
            kill.assert_not_called()

    def test_pid_start_query_is_stable_and_fails_closed(self):
        result = subprocess.CompletedProcess([], 0, "Mon Jan  1 00:00:00 2024\n")
        with mock.patch.object(bt.subprocess, "run", return_value=result) as run:
            self.assertEqual(bt.pid_start(123), "Mon Jan  1 00:00:00 2024")
            self.assertEqual(run.call_args.args[0], ["/bin/ps", "-p", "123", "-o", "lstart="])
            self.assertEqual(run.call_args.kwargs["env"]["LC_ALL"], "C")
        for result in (subprocess.CompletedProcess([], 1, ""), subprocess.CompletedProcess([], 0, "\n")):
            with mock.patch.object(bt.subprocess, "run", return_value=result):
                self.assertIsNone(bt.pid_start(123))
        with mock.patch.object(bt.subprocess, "run", side_effect=subprocess.TimeoutExpired("ps", 5)):
            self.assertIsNone(bt.pid_start(123))


class PermitTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.tasks = Path(self.tmp.name)
        config = mock.patch.object(bt.agent, "load_config", return_value={})
        self.config = config.start()
        self.addCleanup(config.stop)
        patch = mock.patch.object(bt, "TASKS", self.tasks)
        patch.start()
        self.addCleanup(patch.stop)
        self.tid = "job-1234"
        self.folder = self.tasks / self.tid
        self.folder.mkdir()
        bt.write_json(self.folder / "task.json", {"id": self.tid, "state": "working"})
        (self.folder / "events.jsonl").touch()
        self.payload = {"hook_event_name": "PermissionRequest", "tool_name": "Bash",
                        "tool_input": {"command": "printf hello"}}

    def events(self):
        return [json.loads(s) for s in (self.folder / "events.jsonl").read_text().splitlines()]

    def pending(self):
        return self.events()[-1]["rid"]

    def test_hook_settings_deny_rules_apply_with_approvals_off_and_on(self):
        off = bt.hook_settings(self.tid)
        self.assertEqual(off, bt.hook_settings(self.tid, False))
        self.assertEqual(set(off["hooks"]), set(bt.HOOKED))
        on = bt.hook_settings(self.tid, True)
        for name in bt.HOOKED:
            self.assertEqual(on["hooks"][name], off["hooks"][name])
        hook = on["hooks"]["PermissionRequest"][0]
        self.assertEqual(hook["matcher"], "*")
        self.assertEqual(hook["hooks"][0]["timeout"], 600)
        self.assertIn(" permit " + self.tid, hook["hooks"][0]["command"])
        self.assertEqual(bt.PERMIT_WAIT, 570)
        self.assertIn("PostToolUseFailure", on["hooks"])
        commands = (
            "security find-generic-password *", "security find-internet-password *", "security dump-keychain*",
            "security export *", "gh auth token*", "gh ssh-key add *", "git push --force*", "git push -f*",
            "git push * --force*", "git push * -f", "git push * -f *", "git push --delete *",
            "git push * --delete *", "git push --mirror*", "git push * --mirror*",
            # short and refspec forms of delete and force, -C, global flags, token printing
            "git push -d *", "git push * -d *", "git push * +*", "git -C * push --force*", "git -C * push -f*",
            "security -q find-*", "security -i*", "gh auth status -t*", "gh auth status --show-token*",
        )
        paths = ("~/.ssh/**", "~/.aws/**", "~/.gnupg/**", "~/Library/Keychains/**",
                 "~/.codex/auth.json", "~/.claude/.credentials.json", "~/.config/gh/hosts.yml",
                 "~/.netrc", "~/.npmrc", "~/.pypirc", "~/.git-credentials", "~/.docker/config.json",
                 "~/.kube/config", "~/.local/share/opencode/auth.json", "~/.config/github-copilot/**", "~/.claude.json",
                 "~/.claude/sessions/*.key")
        expected = {"Bash(%s)" % command for command in commands}
        expected.update("%s(%s)" % (tool, path) for tool in ("Read", "Edit") for path in paths)
        self.assertEqual(set(off["permissions"]["deny"]), expected)
        expected.update("%s(/%s/**)" % (tool, self.tasks.resolve()) for tool in ("Read", "Edit"))
        self.assertEqual(set(on["permissions"]["deny"]), expected)

    def test_hook_settings_private_paths_include_files_folders_and_globs(self):
        secret = self.tasks / "Secret"
        secret.mkdir()
        (self.tasks / "alias").symlink_to(secret, target_is_directory=True)
        self.config.return_value = {"private_paths": ["~/alias", "~/note.txt", "~/Docs/*.txt", "relative/**", "", None, 7]}
        with mock.patch.dict(os.environ, HOME=str(self.tasks)):
            for approvals in (False, True):
                deny = bt.hook_settings(self.tid, approvals)["permissions"]["deny"]
                for tool in ("Read", "Edit"):
                    for path in ("/" + str(secret.resolve()), "/" + str(secret.resolve()) + "/**",
                                 "/" + str(self.tasks.resolve() / "note.txt"), "/" + str(self.tasks.resolve() / "note.txt") + "/**",
                                 "/" + str(self.tasks / "Docs/*.txt"), "relative/**"):
                        self.assertIn("%s(%s)" % (tool, path), deny)
                self.assertEqual(len(deny), 58 + 12 + (2 if approvals else 0))
                self.assertFalse([rule for rule in deny if rule.startswith("Write(")])

    def test_hook_settings_escapes_literal_globs_in_resolved_paths(self):
        secret = self.tasks / "Secret[1]"
        secret.mkdir()
        (self.tasks / "alias").symlink_to(secret, target_is_directory=True)
        self.config.return_value = {"private_paths": [str(self.tasks / "alias")]}
        with mock.patch.object(bt, "TASKS", secret):
            deny = bt.hook_settings(self.tid, True)["permissions"]["deny"]
        escaped = "/" + str(secret.resolve()).replace("[", "\\[").replace("]", "\\]")
        for tool in ("Read", "Edit"):
            self.assertIn("%s(%s)" % (tool, escaped), deny)
            self.assertIn("%s(%s/**)" % (tool, escaped), deny)

    def test_allow_and_deny_are_one_call_only(self):
        for choice in ("allow", "deny"):
            with self.subTest(choice=choice):
                def tap(_):
                    rid = self.pending()
                    self.assertRegex(rid, r"^[0-9a-f]{12}$")
                    self.assertTrue(bt.answer(self.tid, rid, choice))
                    self.assertFalse(bt.answer(self.tid, rid, choice))
                with mock.patch.object(bt.time, "sleep", tap):
                    result = bt.permit(self.tid, self.payload)
                decision = {"behavior": choice}
                if choice == "deny":
                    decision["message"] = "The owner said no from Buddy."
                self.assertEqual(result, {"hookSpecificOutput": {
                    "hookEventName": "PermissionRequest", "decision": decision}})
                rid = self.pending()
                self.assertFalse(bt.answer(self.tid, rid, "allow"))
                self.assertEqual(bt.read_permit(self.tid, rid)["state"], "closed")
                self.assertEqual(bt.load(self.tid)["open_permits"], [])

    def test_matching_later_hook_closes_an_unanswered_permit(self):
        def elsewhere(_):
            bt.hook(self.tid, dict(self.payload, hook_event_name="PostToolUse"))
        with mock.patch.object(bt.time, "sleep", elsewhere):
            self.assertIsNone(bt.permit(self.tid, self.payload))
        self.assertEqual(self.events()[-1]["reason"], "Answered on the Mac")

    def test_timeout_leaves_prompt_alone_and_refuses_late_tap(self):
        with mock.patch.object(bt, "PERMIT_WAIT", 0):
            self.assertIsNone(bt.permit(self.tid, self.payload))
        rid = self.pending()
        self.assertEqual(self.events()[-1]["reason"], "Timed out")
        self.assertFalse(bt.answer(self.tid, rid, "allow"))
        self.assertFalse((self.folder / "permits" / (rid + ".decision")).exists())

    def test_expired_open_permit_is_rejected(self):
        def expire(_):
            rid = self.pending()
            with mock.patch.object(bt, "now", return_value=time.time() + 600):
                self.assertFalse(bt.answer(self.tid, rid, "allow"))
        with mock.patch.object(bt.time, "sleep", expire):
            self.assertIsNone(bt.permit(self.tid, self.payload))
        self.assertEqual(self.events()[-1]["reason"], "Timed out")

    def test_unknown_malformed_wrong_task_and_invalid_decisions(self):
        for rid in ("../task", "A" * 12, "0" * 11, "0" * 12):
            self.assertFalse(bt.answer(self.tid, rid, "allow"))
        def tap(_):
            rid = self.pending()
            self.assertFalse(bt.answer("other-1234", rid, "allow"))
            self.assertFalse(bt.answer(self.tid, rid, "always"))
            self.assertFalse(bt.answer("../escape", rid, "allow"))
            bt.hook(self.tid, dict(self.payload, hook_event_name="PostToolUse"))
        with mock.patch.object(bt.time, "sleep", tap):
            self.assertIsNone(bt.permit(self.tid, self.payload))

    def test_notification_is_not_duplicated_while_permit_open(self):
        def notify(_):
            rid = self.pending()
            bt.hook(self.tid, {"hook_event_name": "Notification", "notification_type": "permission_prompt"})
            self.assertEqual([e["kind"] for e in self.events()], ["permit"])
            bt.answer(self.tid, rid, "deny")
        with mock.patch.object(bt.time, "sleep", notify):
            self.assertIsNotNone(bt.permit(self.tid, self.payload))

    def test_internal_error_is_silent_and_closes_pending_permit(self):
        with mock.patch.object(bt.time, "sleep", side_effect=OSError("failed")):
            self.assertIsNone(bt.permit(self.tid, self.payload))
        self.assertEqual(self.events()[-1]["kind"], "permit_closed")
        self.assertEqual(bt.load(self.tid)["open_permits"], [])
        self.assertIsNone(bt.permit("missing", self.payload))

    def test_busy_lock_obeys_deadline(self):
        with bt.edit(self.tid), mock.patch.object(bt, "PERMIT_WAIT", 0):
            self.assertIsNone(bt.permit(self.tid, self.payload))
        self.assertEqual(self.events(), [])

    def test_summaries_are_tool_specific_and_keep_visible_commands(self):
        for tool, args, expected in (
            ("Bash", {"command": "ls -la", "description": "List files"}, 'ls -la\nalso: {"description":"List files"}'),
            ("Bash", {"command": "ls", "dangerouslyDisableSandbox": True}, 'ls\nalso: {"dangerouslyDisableSandbox":true}'),
            ("Bash", {"command": "echo one\necho two"}, r"echo one\necho two"),
            ("Edit", {"file_path": "src/app.lua"}, 'Edit: {"file_path":"src/app.lua"}'),
            ("Write", {"file_path": "src/app.lua"}, 'Write: {"file_path":"src/app.lua"}'),
            ("MultiEdit", {"file_path": "src/app.lua"}, 'MultiEdit: {"file_path":"src/app.lua"}'),
            ("NotebookEdit", {"notebook_path": "demo.ipynb"}, 'NotebookEdit: {"notebook_path":"demo.ipynb"}'),
            ("WebFetch", {"url": "https://example.com"}, 'WebFetch: {"url":"https://example.com"}'),
            ("mcp__demo__run", {}, "demo / run: {}"),
            ("Read", {"file_path": "notes.txt"}, 'Read: {"file_path":"notes.txt"}'),
        ):
            self.assertEqual(bt.permit_summary({"tool_name": tool, "tool_input": args}), expected)
        self.assertEqual(len(bt.permit_summary({"tool_name": "Bash", "tool_input": {"command": "é" * 400}})), 400)

    def test_real_cli_allow_and_malformed_payloads(self):
        cli = [sys.executable, str(ROOT / "bin/buddy-task")]
        env = dict(os.environ, BUDDY_TASKS_DIR=str(self.tasks))
        for payload in ("bad json", "[]", "{}"):
            out = subprocess.run(cli + ["permit", self.tid], input=payload, text=True,
                                 capture_output=True, env=env, timeout=5)
            self.assertEqual((out.returncode, out.stdout, out.stderr), (0, "", ""))
        proc = subprocess.Popen(cli + ["permit", self.tid], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.PIPE, text=True, env=env)
        try:
            proc.stdin.write(json.dumps(self.payload))
            proc.stdin.close()
            deadline = time.monotonic() + 5
            while not self.events() and time.monotonic() < deadline:
                time.sleep(0.02)
            rid = self.pending()
            for accepted in (True, False):
                out = subprocess.run(cli + ["answer", self.tid, rid, "allow"], capture_output=True,
                                     text=True, env=env, timeout=5)
                self.assertEqual(json.loads(out.stdout), {"ok": True, "answered": accepted})
            proc.wait(timeout=5)
            self.assertEqual(proc.returncode, 0)
            self.assertEqual(json.loads(proc.stdout.read())["hookSpecificOutput"]["decision"], {"behavior": "allow"})
            self.assertEqual(proc.stderr.read(), "")
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            proc.stdout.close()
            proc.stderr.close()


if __name__ == "__main__":
    unittest.main()
