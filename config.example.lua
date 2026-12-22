-- The setup wizard (Option-click the buddy) writes config.lua for you. To set things
-- by hand instead, copy this file to config.lua (same folder), edit it, and reload
-- Hammerspoon. config.lua is gitignored. Every setting is optional.
return {
  -- The buddy greets you by name ("Hi Sam!").
  name = "Sam",

  -- true floats the buddy above your windows instead of sitting on the desktop.
  buddy_on_top = false,

  -- The card in the menu bar: a little Buddy and your tightest limit by the clock, with
  -- every AI's limits and quick actions when you click it. false leaves it out. (Its menu
  -- switches between the % and just the icon.)
  menubar = true,

  -- The IDE (Beta): a local web workbench (say, a dashboard of your projects and Claude Code
  -- sessions) that the menu bar opens in its own window; Option-click opens it in your browser.
  -- url must be on this Mac. With start and dir, Buddy starts it when nothing answers yet.
  -- ide = { url = "http://127.0.0.1:8750/", dir = "~/dev/my-hub", start = "python3 hub.py" },

  -- In Claude Buddy.app (tools/build-app): false hides its Dock icon, so it runs from the
  -- menu bar only.
  dock_icon = true,

  -- How often it talks on its own: "chatty", "normal", "quiet" or "silent" (only when clicked).
  -- At any setting it waits longer the longer you stay in one window, never repeats a line
  -- within 40 minutes, and treats going back and forth between two windows as one job.
  chatter = "normal",

  -- Personality dials, 0 to 100 like TARS. Leave one out for its default (humor 75, sarcasm 60,
  -- honesty 60, warmth 60, wordiness 30). They need a brain; plain rules don't change.
  -- personality = { humor = 90, sarcasm = 40, honesty = 90, warmth = 60, wordiness = 20 },

  -- Voice switches and the Talk out loud slider live in the setup wizard and right-click
  -- menu, saved in Hammerspoon's settings. These optional timings change listening:
  -- gap = seconds of quiet that end what you're saying; timeout = seconds Buddy waits
  -- after "okay Buddy" alone for you to continue.
  -- live = false: one question per "okay Buddy" (the default is a live chat that goes on until
  -- you say "we're done"); liveTimeout = seconds of quiet that end a live chat (default: never);
  -- dumpTimeout = seconds of quiet that end a brain dump and keep it as a draft (default 600).
  -- voice = { gap = 1.0, timeout = 6, phrase = "okay Buddy", live = true, liveTimeout = 600 },

  -- Read aloud: a shortcut that reads the text you've selected in any app, in Buddy's voice
  -- (press it again to stop). true = Control-Option-R, or name your own keys. Off unless
  -- set; right-click > Read the selected text out loud works either way. Needs Accessibility.
  -- read_aloud = true,
  -- read_aloud = "ctrl+alt+s",

  -- Tile my sessions: one shortcut puts every Claude Code window on your tall screen (a
  -- monitor turned on its side; with none, the biggest screen), side by side in a grid so
  -- each one is in view, however many there are. true = Control-Option-Command-T, or name
  -- your own keys, and the screen by part of its name. Off unless set; right-click > Tile
  -- my Claude sessions works either way. Needs Accessibility.
  -- tile_sessions = true,
  -- tile_sessions = { key = "ctrl+alt+t", screen = "DELL" },

  -- Claude Code voice calls: the card shows "● On a voice call" while one is live, and
  -- right-click > Start a voice call opens a new session with `/voice call` already on.
  -- Buddy only watches: mute and hang up in the session. Off unless set; needs a claude.ai login.
  -- voice_call = true,

  -- What's going on: every few hours Buddy reads headline feeds, and the brain picks light
  -- topics (no tragedies or politics) and writes fresh lines from them. Needs a brain; off
  -- unless set. share = how often a canned line gives way to a fresh one (0 to 1).
  -- topics = true,
  -- topics = { every_hours = 4, share = 0.5,
  --   feeds = { "https://news.google.com/rss/headlines/section/topic/ENTERTAINMENT" } },

  -- The Halloween theme turns itself on October 24–31. true keeps it on all year, false keeps it off.
  -- halloween = true,
  -- Christmas theme: on by itself Dec 1–26; true or false forces it.
  -- christmas = true,

  -- Minutes without keyboard or mouse before it naps (0 = never).
  sleep_after = 10,

  -- Claude uses your Claude plan. Choose "auto" (Haiku for short work, Opus for
  -- chat and jobs, Sonnet helpers for research) or one alias for all work:
  -- "haiku", "sonnet", "opus", "fable". Leave `ai` out for plain rules, or remove
  -- `engine` and use model = "gemma3:4b" for local Ollama (ollama pull gemma3:4b).
  -- "Plain rules" in the menu or setup keeps this table (your private folders and words
  -- stay) and adds off = true; picking a brain again takes it out.
  ai = {
    engine = "claude",
    model = "auto",
    daily_unprompted = 300,            -- daily cap on lines Buddy starts on its own
    watch_min = 15,                    -- shortest watch interval, in minutes
    watch_runs = 40,                   -- most watch runs in one day, across all watches
    web_search = true,                 -- allow web search in chat
    notes_limit = 1400,                -- total characters Buddy may keep in editable notes
    -- search = { "/usr/bin/mdfind", "-name" }, -- optional file search command
    -- private_paths = { "~/Private" }, -- extra folders Buddy may never read
    -- hands_off = { "deploy" }, -- Claude Code sessions with this in their name are never typed into
    sources = {
      date = { cmd = { "/bin/date" }, about = "Current date and time" },
    },
    -- url = "http://localhost:11434", -- where Ollama runs, if using Ollama
    peek_every = 0,                    -- seconds between unprompted looks at the screen; 0 = only unknown windows
    -- unknown = false,                -- don't look at windows it doesn't know
    -- private = { "payroll" },        -- extra words in an app or title it never takes a picture of
    -- dictation = { model = "~/.cache/whisper.cpp/ggml-base.en.bin", language = "en" }, -- hold space to talk in the chat; false = off
  },

  -- The new wizard writes this switch. false stops screenshots and screen learning;
  -- the Watching menu can also pause temporarily. Older configs without this key
  -- keep their earlier behaviour until you save the new wizard.
  watch = true,
  -- With a brain, learn reactions for apps and sites. Needs watching on.
  auto_reactions = true,
  -- Bundle IDs of apps Buddy must never look at; also set per app in the wizard.
  never_look = { "com.example.private-app" },
  -- Health check-ins have their own switch and eight-per-day cap. Leave this out
  -- to keep them off. Defaults: move after 60 min; breakfast 8-10, lunch 12-14,
  -- dinner 17-19. Meal windows use local hours.
  -- health = { sit_minutes = 60, meals = {
  --   breakfast = { 8, 10 }, lunch = { 12, 14 }, dinner = { 17, 19 },
  -- }, daily_cap = 8 },

  -- Let other programs on this Mac hand Buddy a line to say, like a meal tracker's
  -- check-ins. They append a JSON line such as {"text": "Lunch time! What's on the plate?",
  -- "bubble": "Lunch time?", "mood": "food", "telegram": true, "at": <unix time>} to
  -- ~/Library/Application Support/claude-usage-widget/notices-new.jsonl. Buddy puts it in
  -- the chat, the speech bubble and on Telegram. Off unless set.
  -- notices = true,

  -- Open Buddy again by himself within five minutes if the app stops (a crash, or another
  -- program quit it), so the plan-limit history has no holes. Quit in his own menu still
  -- keeps him shut. Adds one small launchd job; needs Claude Buddy.app. Off unless set.
  -- keep_running = true,

  -- The usage window loads in the background a few seconds after start, so it opens at once.
  -- false saves its memory and loads it on the first click instead.
  -- chart_ready = false,

  -- Ask Buddy in chat to make standing jobs. After four hours away, a sit-down job
  -- runs when you return after 5 AM; daily jobs run at their set time while you're here.
  -- /watch 30m <what to check> makes a temporary watch until tonight; /watches lists
  -- them and /unwatch 2 stops one. Watches that find nothing new stay quiet.

  -- Grok Bot as a teammate. Say "ask Grok …" in the chat and the buddy passes your words
  -- (only your words) to the bot through the gbot CLI and brings the answer back. Grok
  -- can borrow Claude Opus through bin/buddy-opus, which uses your Claude plan: it reads
  -- and thinks freely, but edits, commands and anything that sends wait for your Approve
  -- or Deny next to the buddy. Leave it out to turn all of this off.
  -- grok = {
  --   bot = "Grok Bot",            -- the bot's exact name
  --   gbot = "/path/to/gbot",      -- the gbot CLI on this Mac
  --   app = "Grok Bot",            -- opened in the background when it's closed
  --   opus_daily_cap = 10,         -- Opus runs Grok may ask for per day
  --   approve_timeout = 600,       -- seconds to answer Approve / Deny; no answer = Deny
  --   deny_read = { "~/Private" }, -- extra folders Opus may never read
  -- },

  -- Text the buddy from your phone. The setup wizard pairs a Telegram bot and writes this;
  -- the bot token goes in your Keychain, never here. Only this chat gets answers.
  -- telegram = {
  --   chat_id = 123456789,  -- your private chat with the bot (your Telegram account's id)
  --   bot = "MyBuddyBot",   -- the bot's username, shown in the wizard
  --   name = "Sam",         -- your first name on Telegram, shown in the wizard
  --   status = true,         -- show awake/asleep in the bot's short description
  --   reactions = true,      -- mark received messages and show when an answer is ready
  --   voice_replies = "voice", -- "voice" speaks replies to voice notes; "always" speaks every reply, including tasks; false = text only
  --   tts = { "/path/to/tts", "{in}", "{out}" }, -- optional speech command; defaults to macOS say
  --   approvals = true,     -- Allow once / Deny for task permission questions; the Mac prompt still works
  --   -- Long requests only offer Deny; questions and plan-mode changes stay on the Mac.
  --   -- A tap says Passing it on until the session confirms it; text waits for open approvals.
  --   topics = true,        -- put each task in its own topic when Topics is enabled for the chat
  --   -- Deleted topics fall back to the main chat; Buddy commands still work in a task topic.
  --   jobs = true,          -- send finished jobs when you're away; phone-made watches always send
  --   streaming = true,     -- preview Claude chat replies as they arrive; false waits for the full answer
  --   -- A failed preview still delivers the finished answer.
  --   -- streaming = "draft", -- use Telegram's private-chat draft preview; falls back to edits if unavailable
  -- },

  -- Cmd-click opens a new Claude Code session here: "Terminal" or "iTerm".
  terminal = "Terminal",
  -- Folders for the menu's "New Claude Code session". Default: your most recently
  -- changed folders in ~/dev, ~/Projects, ~/code or ~/src.
  -- projects = { "~/dev/my-app", "~/work/site" },

  -- Task sessions: hand the buddy a bigger job in the chat or over Telegram ("start a
  -- session to add a dark mode to my app", or /task and what it's for). After your yes it
  -- opens a Claude Code session for it in a new Terminal window, with Remote Control on, and
  -- passes its updates on. With tmux (brew install tmux) you can answer it through the
  -- buddy too. On by default; tasks = false turns it off. Optional: the sessions' model
  -- (Sonnet 5.6 when left out, false for your Claude Code default) and effort (low, medium,
  -- high, xhigh or max; left out, your Claude Code default). Ask for others when you hand
  -- over a job, like "start a Fable 5.2 session at medium effort" or "use Opus 4.7". When you
  -- neither set nor name a model, Sonnet reads the job and picks Sonnet, Opus or Fable for it (one quick
  -- call on your plan); route = false skips that and always uses the default model.
  -- tasks = { model = "claude-sonnet-5-6", effort = "high", route = false },

  -- Reach ANY running Claude Code session, not only the ones the buddy started: it can list
  -- them, read the end of their transcripts (in ~/.claude) to summarise, and, after your yes
  -- every time, type a message into one (tmux or Terminal.app only; macOS asks once to let
  -- Hammerspoon control Terminal). Messages start with a "relayed by Buddy" line. Sessions in
  -- ai.private_paths folders are hidden; ones named in ai.hands_off are only read. Off unless you set it; needs tasks left on.
  -- sessions = true,

  -- false turns off the built-in Mac events (wake, USB, headphones, screenshots,
  -- downloads, crashes, internet down...).
  -- system_events = false,

  -- Your own events. `log`: a file it checks for new text matching `match` (a Lua
  -- pattern; captures become %1, %2 in the lines). `folder`: new files whose name
  -- matches `match` (%f is the file name). `mood` is any mood below, or an action:
  -- joy, startle, hop, wave, dance. `ai`: with a brain, it makes up a line about this
  -- description instead. `cooldown`: seconds before the same event can fire again (60).
  events = {
    { log = "~/logs/deploy.log", match = "deployed (%w+)", mood = "proud",
      lines = { "%1 is live!", "Shipped %1!" }, ai = "the app %1 was just deployed" },
    { folder = "~/Invoices", match = "%.pdf$", mood = "money", lines = { "New invoice: %f" } },
  },

  -- Notify me when a new version is released (checks GitHub every 6 hours). Buddy's
  -- "Check for updates…" menu item works either way.
  check_updates = true,

  -- Bring Claude Code's older history into the chart's History tab: its /stats daily
  -- totals and the time of each prompt you typed (numbers only, never the prompt).
  -- Claude Code deletes its logs after about 30 days; this keeps the numbers for good.
  import_history = true,
  -- Your Claude plan's monthly price in US dollars, for "× your plan" on the card's API
  -- value line. A billing.json with your receipts takes over where it has them.
  -- plan_price = 100,

  -- The other AIs on the usage card, under Claude (the wizard's "Which AIs do you use?" and
  -- "Set up your card" steps write this). Leave it out for Claude only, exactly as before.
  -- order: the AIs that are on, top first ("claude", "codex", "openrouter", "xai",
  -- "grok_plan"); with Claude off, the first one takes Claude's place at the top.
  -- warn_at / hot_at: the percent where bars turn yellow and red (Claude's too).
  -- alert_red: Buddy says when a limit turns red (and texts it, if Telegram is paired),
  -- once per limit until it drops back below yellow.
  -- Per AI: refresh (seconds; Claude no faster than 300, the others no faster than 60),
  -- hide (limit labels left off the card and out of /usage and the alerts), budget (a
  -- monthly USD budget, used only when an OpenRouter or xAI key has no cap of its own),
  -- team_id (xAI), and for a Grok subscription its plan name and renewal day of the month.
  -- Keys never go here: the wizard puts OpenRouter's API key and xAI's Management key in
  -- this Mac's Keychain. Codex uses its own login through `codex app-server`.
  -- usage = {
  --   order = { "claude", "codex", "openrouter", "grok_plan" },
  --   warn_at = 70, hot_at = 90,
  --   alert_red = false,
  --   providers = {
  --     claude     = { hide = { "Week · Sonnet" } },
  --     codex      = { refresh = 300 },
  --     openrouter = { refresh = 900, budget = 50 },
  --     xai        = { refresh = 1800, team_id = "your-team-id" },
  --     grok_plan  = { plan = "SuperGrok", renews_day = 14 },
  --   },
  -- },
  -- Which GitHub repo to check for releases; change it if you run your own fork.
  -- update_repo = "HomeFront-tech/claude-usage-widget",
  -- Where the What's New window sends ratings and ideas, if you run your own copy of
  -- worker/feedback. Without it, ideas open a GitHub issue for you to check and post.
  -- feedback_url = "https://buddy-feedback.example.workers.dev/feedback",

  -- Extra browser-tab rules, checked before the built-in ones.
  -- { "text in the tab title (lower case)", "mood" }
  title_rules = {
    { "my-company.com", "proud" },
    { "jira", "reading" },
  },

  -- Words in a Claude Code session's name -> lines the buddy says when you click into
  -- it (%t is the session's name). Checked before the built-in ones. A word matches at
  -- the start of a word in the name: "pay" fits "payments", not "repay".
  session_topics = {
    { { "checkout", "payments" }, { "Money code! Careful now.", "%t: don't break checkout!" } },
  },

  -- Extra apps, by app name or bundle id -> mood.
  apps = {
    ["Figma"] = "curious",
    ["com.spotify.client"] = "music",
  },

  -- Replace what the buddy says in a mood. " {name}" becomes your name, "%s" the app name.
  -- Besides the moods: click (a click with no brain), joke, shake, dizzy, grumpy (shaken
  -- a few times), fresh (your usage just reset), workflow (you keep going back and forth
  -- between two windows, first-time lines only: %1 and %2 are their names, %m the minutes
  -- so far) and focus (a long stretch in one app: %s and %m). An empty list keeps the built-in lines.
  lines = {
    proud = { "Hey, that's us!", "Ship it, team!" },
    shake = { "Easy, I'm not a snow globe!", "Put me down, {name}!" },
  },
}

-- Moods: idle, coding, claudeWork, claudeWait, love, jealous, watching, gaming, mail,
-- chat, reading, curious, tinker, browsing, snow, proud, music, home, generic, worried,
-- money, call, health, food.
