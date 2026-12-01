' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' Find and Replace's ENGINE (lib/studio_find.bas), headless: every mode and
' option over fixed text. What a press in the window does with it is
' `ui_find`'s; this is only what a search means.

function show(label, text, o)
  c = studio_find.compile(o)
  if not c.ok then
    print label + ": refused " + c.why + " " + c.detail
    return nothing
  end if
  parts = []
  for each m in studio_find.matches(text, c.re, nothing)
    parts = append(parts, m.line + ":" + m.column + "-" + m.line2 + ":" + m.column2 + "[" + replace(m.text, "\n", "\\n") + "]")
  end for
  print label + ": " + count(parts) + "  " + join(parts, " ")
  return nothing
end function

function opts(what, mode)
  o = studio_find.default_options()
  o.what = what
  o.mode = mode
  return o
end function

function repl(label, text, o)
  c = studio_find.compile(o)
  r = studio_find.replace_all(text, o, c.re, nothing)
  print label + ": " + r.count + " -> <" + replace(r.text, "\n", "\\n") + ">"
  return r
end function

program main(args)
  load studio_find
  text = "Total = total + 1\n' a.b is not aXb\nprice = 9.50 * qty\ntotals(1)\n"

  print "== Normal: every character means itself =="
  show("total", text, opts("total", "normal"))
  o = opts("total", "normal")
  o.match_case = true
  show("total, match case", text, o)
  o = opts("total", "normal")
  o.whole_word = true
  show("total, whole word", text, o)
  show("a.b (a dot is a dot)", text, opts("a.b", "normal"))
  show("( and *", text, opts("(1)", "normal"))
  show("\\E inside the text", "x\\Ey", opts("\\E", "normal"))

  print "== Extended: Notepad++'s escapes =="
  show("1\\n' (a line end)", text, opts("1\\n'", "extended"))
  show("1\\r\\n' (CRLF typed, read as the buffer's LF)", text, opts("1\\r\\n'", "extended"))
  show("\\x41\\u0062", "Ab ab", opts("\\x41\\u0062", "extended"))
  show("\\d065 and \\o101 are A", "zAz", opts("\\d065", "extended"))
  show("an unknown escape stays as typed", "a\\qb", opts("\\q", "extended"))

  print "== Regular expression =="
  show("\\d+(\\.\\d+)?", text, opts("\\d+(\\.\\d+)?", "regex"))
  show("^\\w+ (^ at every line)", text, opts("^\\w+", "regex"))
  show("1.' without . matches newline", text, opts("1.'", "regex"))
  o = opts("1.'", "regex")
  o.dot_newline = true
  show("1.' with it", text, o)
  show("lookbehind (?<=\\* )\\w+", text, opts("(?<=\\* )\\w+", "regex"))
  show("a bad pattern is refused with PCRE2's reason", text, opts("(ab", "regex"))
  show("an empty search is refused", text, opts("", "normal"))

  print "== Find Next: after the selection, wrapping =="
  c = studio_find.compile(opts("total", "normal"))
  all = studio_find.matches(text, c.re, nothing)
  n = studio_find.next_match(all, { start: 0, end: 0 }, false, true)
  print "from 0: " + n.match.start + " wrapped=" + n.wrapped
  n = studio_find.next_match(all, { start: n.match.start, end: n.match.start + n.match.length }, false, true)
  print "again: " + n.match.start + " wrapped=" + n.wrapped
  n = studio_find.next_match(all, { start: 54, end: 54 }, false, true)
  print "a caret just before a match finds it: " + n.match.start + " wrapped=" + n.wrapped
  n = studio_find.next_match(all, { start: 59, end: 59 }, false, true)
  print "after the last: " + n.match.start + " wrapped=" + n.wrapped
  n = studio_find.next_match(all, { start: 59, end: 59 }, false, false)
  print "after the last, no wrap: found=" + n.found
  n = studio_find.next_match(all, { start: 10, end: 10 }, true, true)
  print "backward from 10: " + n.match.start
  n = studio_find.next_match(all, { start: 0, end: 5 }, true, true)
  print "backward from the first: " + n.match.start + " wrapped=" + n.wrapped
  ez = studio_find.compile(opts("x*", "regex"))
  za = studio_find.matches("ab", ez.re, nothing)
  n = studio_find.next_match(za, { start: 0, end: 0 }, false, false)
  print "a zero-length match at the caret is passed over: " + n.match.start

  print "== In selection =="
  c = studio_find.compile(opts("total", "normal"))
  print "inside 0..20: " + count(studio_find.matches(text, c.re, { start: 0, end: 20 }))

  print "== Replace All =="
  o = opts("total", "normal")
  o.whole_word = true
  o.with = "sum"
  r = repl("whole word total -> sum", text, o)
  for each e in r.edits
    print "  edit " + e.line + ":" + e.column + "-" + e.line2 + ":" + e.column2 + " <" + e.text + ">"
  end for
  o = opts("(\\w+) = (\\w+)", "regex")
  o.with = "$2 = $1"
  r = repl("$2 = $1", text, o)
  o.with = "\\2 := \\1"
  r = repl("\\2 := \\1", text, o)
  o = opts("(?<name>\\w+)\\(1\\)", "regex")
  o.with = "${name}[0] ($0, $&)"
  r = repl("${name} and $0 and $&", text, o)
  o = opts("\\n", "regex")
  o.with = "\\n\\n"
  r = repl("\\n -> \\n\\n (the replacement's escapes)", "a\nb", o)
  o = opts("+", "extended")
  o.with = "\\t+\\t"
  r = repl("Extended replacement escapes", "a+b", o)
  o = opts("$1", "normal")
  o.with = "$1"
  r = repl("Normal is literal both ways", "cost $1", o)

  print "== Find in Files: the filter =="
  fp = studio_find.filter_parts("*.bas *.MD; !test_*")
  for each nm in ["main.bas", "README.md", "notes.txt", "test_a.bas", "x.bass"]
    print "  " + nm + " " + studio_find.name_wanted(nm, fp)
  end for
  print "  no filter takes everything: " + studio_find.name_wanted("any.thing", studio_find.filter_parts(""))
end program
