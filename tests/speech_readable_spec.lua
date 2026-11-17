-- Read aloud's text: what you selected, made ready to be said (speech.lua's S.readable).
-- Nothing is left out for privacy, since you picked it; marks and drawings go, wrapped lines
-- join, and headings, list items and table rows are sentences of their own.
return function(t, dir)
  local S = dofile(dir .. "/speech.lua")
  t.eq(S.readable("Call 555-555-0100 today. Email test@example.com. Pay $20."),
    "Call 555-555-0100 today. Email test@example.com. Pay $20.", "private details are read: you picked them")
  t.eq(S.readable("The file is /tmp/test.txt and `x = 1` sets it."),
    "The file is /tmp/test.txt and x = 1 sets it.", "paths and inline code are read, without the backticks")
  t.eq(S.readable("Before.\n```lua\nlocal x = 1\n```\nAfter."), "Before. local x = 1. After.",
    "a code block is read, without its fence")
  t.eq(S.readable("  This line was wrapped by\n  the window, twice\n  over.\n\n  Next paragraph"),
    "This line was wrapped by the window, twice over. Next paragraph.",
    "wrapped lines join; a blank line ends the sentence")
  t.eq(S.readable("⏺ Here's what I found:\n\n  - **Buddy has the parts.** He has\n    the voice\n  - Second item"),
    "Here's what I found: Buddy has the parts. He has the voice. Second item.",
    "Claude Code's dot, bold marks and list markers go; each item is a sentence")
  t.eq(S.readable("1. Keyboard shortcut\n2. A mouse button"), "1. Keyboard shortcut. 2. A mouse button.",
    "numbered items keep their numbers")
  t.eq(S.readable("## Next steps\nDo it"), "Next steps. Do it.", "a heading is said as a sentence of its own")
  t.eq(S.readable("See https://github.com/a/b/pull/12. Then [the docs](https://www.example.com/x) too."),
    "See link to github.com. Then the docs too.", "a web address is its site; a Markdown link is its words")
  t.eq(S.readable("(https://www.example.com:8080/path?q=1)"), "(link to example.com).", "www, port and path go")
  t.eq(S.readable("┌──────┬──────┐\n│ Name │ Size │\n├──────┼──────┤\n│ a.txt │ 4 KB │\n└──────┴──────┘"),
    "Name, Size. a.txt, 4 KB.", "a drawn table: each row a sentence, cells with a pause")
  t.eq(S.readable("| Name | Size |\n|------|------|\n| a.txt | 4 KB |"), "Name, Size. a.txt, 4 KB.",
    "a Markdown table the same")
  t.eq(S.readable("Done ✅ and → next 😊 step"), "Done and next step.", "emoji and arrows go")
  t.eq(S.readable("⎿  Read 20 lines\n────────\n> quoted words"), "Read 20 lines. quoted words.",
    "a tool-result corner starts a sentence, a rule ends one, a quote mark goes")
  t.eq(S.readable("It is *really* done, 2 * 3 is 6."), "It is really done, 2 * 3 is 6.",
    "italics marks go, a times sign stays")
  t.eq(S.readable("Sonnet 5.5 · high · 41%"), "Sonnet 5.5, high, 41%.", "a status line's dots are pauses")
  t.eq(S.readable("He said \"stop.\"\nShe left!"), "He said \"stop.\" She left!", "no second full stop after a closing quote")
  t.eq(S.readable("Ça marche très bien"), "Ça marche très bien.", "accents stay")
  t.eq(S.readable("```\n```"), nil, "an empty fence is nothing")
  t.eq(S.readable("│ ─── │\n────\n — "), nil, "only lines and dashes is nothing")
  t.eq(S.readable(""), nil, "empty is nothing")
  t.eq(S.readable(nil), nil, "nil is nothing")
  local long = {}
  for i = 1, 60 do long[#long + 1] = "  Sentence number " .. i .. " of a long\n  answer in a terminal." end
  local read = S.readable(table.concat(long, "\n"))
  t.ok(read and read:match("^Sentence number 1 of a long answer in a terminal%. Sentence number 2 "), "a long pick is read whole, joined")
  t.ok(read and read:match("Sentence number 60 of a long answer in a terminal%.$"), "to its last sentence")
  t.eq(table.concat(S.chunks(read), " "), read, "and splits into pieces without loss")
end
