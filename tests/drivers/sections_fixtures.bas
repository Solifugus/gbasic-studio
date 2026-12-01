' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' The SHARED ORACLE for a document's sections (tests/sections_fixtures/).
' gBASIC's proposed `source_sections(text)` is to derive exactly what
' `studio_sections.derive` does, and both repositories test against these
' files: NAME.bas, and NAME.expected.json holding the agreed fields
' (docs: tests/sections_fixtures/README.md). Studio's own derivation is the
' oracle, so:
'
'   sections_fixtures.bas write DIR   regenerates every NAME.expected.json
'   sections_fixtures.bas check DIR   says, per fixture, whether Studio's
'                                     derivation still gives the file's answer
'
' The fields are derivation only -- no ids, no persistence -- and the prose
' text is RAW: `''` and one space removed, nothing done to a lesson's `@`.

function fixture_names()
  return ["functions_and_statements", "blank_lines_do_not_split",
          "compound_is_atomic", "prose_splits_statements",
          "plain_comment_does_not_split", "step_breaks",
          "one_program_unwrapped", "two_programs_stay_whole",
          "gsql_declarations", "library_is_one",
          "lesson_markers_are_raw", "unicode_offsets", "does_not_parse", "prose_after_the_error"]
end function

' The prose runs with their text as written: each line trimmed of its
' indentation, then `''` and ONE following space removed.
function prose_of(text)
  lines = split(text, "\n")
  out = []
  for each r in studio_sections.prose_runs(text).runs
    md = []
    i = r.start_line
    while i <= r.end_line
      t = trim(lines[i - 1])
      t = mid(t, 2, len(t) - 2)
      if starts_with(t, " ") then
        t = mid(t, 1, len(t) - 1)
      end if
      md = append(md, t)
      i = i + 1
    end while
    out = append(out, { start_line: r.start_line, end_line: r.end_line, text: join(md, "\n") })
  end for
  return out
end function

' The prose run directly above a section -- after the section before it --
' is exactly `'' ---`.
function step_break_of(prose, prev_end, sec)
  last = nothing
  for each p in prose
    if p.end_line < sec.start_line and p.start_line > prev_end then
      last = p
    end if
  end for
  if last = nothing then
    return false
  end if
  return last.text = "---"
end function

function answer(text)
  o = source_outline(text)
  prose = prose_of(text)
  secs = []
  if o.ok then
    prev_end = 0
    for each s in studio_sections.derive(o, text)
      secs = append(secs, { kind: s.kind, name: s.name, ancestry: s.anchor.ancestry,
                            start_line: s.start_line, start_column: s.start_column,
                            end_line: s.end_line, end_column: s.end_column,
                            start_offset: s.start_offset, end_offset: s.end_offset,
                            member_kinds: s.member_kinds,
                            step_break: step_break_of(prose, prev_end, s),
                            header_fp: s.anchor.header_fp, body_fp: s.anchor.body_fp })
      prev_end = s.end_line
    end for
  end if
  return { ok: o.ok, diagnostics: o.diagnostics, sections: secs, prose: prose }
end function

' One field a line where it reads better: a section, a prose run and a
' diagnostic each on a line of its own, so a diff points at the one that moved.
function render(a)
  out = "{\n  \"ok\": " + json_encode(a.ok) + ",\n  \"diagnostics\": ["
  out = out + join_lines(a.diagnostics) + "],\n  \"sections\": ["
  out = out + join_lines(a.sections) + "],\n  \"prose\": ["
  out = out + join_lines(a.prose) + "]\n}\n"
  return out
end function

function join_lines(items)
  if count(items) = 0 then
    return ""
  end if
  parts = []
  for each x in items
    parts = append(parts, "\n    " + json_encode(x))
  end for
  return join(parts, ",") + "\n  "
end function

program main(args)
  load studio_sections
  mode = args[0]
  dir = args[1]
  bad = 0
  for each nm in fixture_names()
    src{file} = dir + "/" + nm + ".bas"
    got = render(answer(read(src)))
    exp{file} = dir + "/" + nm + ".expected.json"
    if mode = "write" then
      write(exp, got)
      print "wrote " + nm
    else
      if not exists(exp) then
        print "MISSING " + nm
        bad = bad + 1
      else
        if read(exp) = got then
          print "same    " + nm
        else
          print "DIFFERS " + nm
          bad = bad + 1
        end if
      end if
    end if
  end for
  if bad > 0 then
    exit(1)
  end if
end program
