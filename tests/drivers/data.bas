' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' The data view's engine (lib/studio_data.bas), headless, over a file
' datagen.bas made with its breakage at known rows.
'
'   data.bas FILE DIR     FILE from datagen (10,000 rows); DIR scratch

function index_all(src)
  while not src.done
    src = studio_data.index_step(src)
  end while
  return src
end function

function show_problems(src)
  for each p in src.problems
    print "  line " + p.line + " " + p.kind + ": " + p.detail
  end for
end function

function small(dir, name, text)
  f{file} = dir + "/" + name
  write(f, text)
  return dir + "/" + name
end function

program main(args)
  load studio_data
  path = args[0]
  dir = args[1]

  print "== what kind of file: guessed from its first 64 KB =="
  src = studio_data.open_data(path)
  print "  " + studio_data.delimiter_name(src.delim) + ", header " + src.header + ", " + src.expected + " fields: " + join(src.cols, " | ")

  print "== indexed: the planted rows, and nothing else =="
  src = index_all(src)
  print "  " + src.lines + " lines, ends with a line end: " + src.ends_with_newline
  show_problems(src)

  print "== the same answer in 4 KB steps, lines split across every step =="
  small_steps = studio_data.open_data(path)
  small_steps.step = 4096
  k = 0
  while not small_steps.done
    small_steps = studio_data.index_step(small_steps)
    k = k + 1
  end while
  print "  " + k + " steps; lines equal " + (small_steps.lines = src.lines) + ", offsets equal " + (json_encode(small_steps.offsets) = json_encode(src.offsets)) + ", problems equal " + (json_encode(small_steps.problems) = json_encode(src.problems))
  p = studio_data.progress(small_steps)
  print "  progress at the end: " + json_encode(p)

  print "== a line, read from its block; its byte offset reads it back =="
  for each n in [1, 2, 257, 1001, 4001, 9999, 10001]
    r = studio_data.line_text(src, n)
    src = r.src
    o = studio_data.offset_of(src, n)
    src = o.src
    f{file} = path
    back = read_at(f, o.offset, byte_count(r.text))
    shown = replace(r.text, "\t", " | ")
    if not valid_utf8(shown) then
      shown = "(not UTF-8 from byte " + (first_invalid_utf8(r.text) + 1) + ")"
    end if
    print "  line " + n + " at byte " + o.offset + ": " + shown + "  (read back " + (back = r.text) + ")"
  end for
  r = studio_data.line_text(src, 10002)
  print "  past the end: " + is_unknown(r.text) + " " + (r.text = nothing)

  print "== which field a cursor column is in =="
  ln = studio_data.line_text(src, 2).text
  for each c in [1, 2, 3, 15, 40, 99]
    fi = studio_data.field_at(ln, src.delim, src.quote, c)
    print "  column " + c + " -> field " + fi + " (" + src.cols[fi] + ")"
  end for

  print "== quoted fields, as a delimited file spells them =="
  print "  " + json_encode(studio_data.split_fields("a,\"b,c\",\"say \"\"hi\"\"\",d", ",", "\""))
  print "  " + json_encode(studio_data.split_fields("a,\"unclosed,b", ",", "\""))
  print "  " + studio_data.with_field("1,x,3", ",", "\"", 1, "has, comma")
  print "  " + studio_data.with_field("1\tx", "\t", "\"", 3, "far")

  print "== other shapes =="
  for each t in [["comma.csv", "name,qty,price\napple,3,0.50\npear,1,1.25\n"],
                 ["pipe.txt", "a|b|c\n1|2|3\n4|5|6\n"],
                 ["semi.csv", "x;y\n1;2\n"],
                 ["words.txt", "alpha beta\ngamma delta\n"],
                 ["noheader.tsv", "1\t2\t3\n4\t5\t6\n"]]
    s2 = studio_data.open_data(small(dir, t[0], t[1]))
    print "  " + t[0] + ": " + studio_data.delimiter_name(s2.delim) + ", header " + s2.header + ", columns " + join(s2.cols, " | ")
  end for
  s2 = studio_data.open_data(dir + "/noheader.tsv")
  s2 = studio_data.set_shape(s2, "\t", true)
  print "  said to have a header after all: " + join(s2.cols, " | ")

  print "== a CRLF file: line ends are not problems, a CR inside one is =="
  cp = small(dir, "crlf.csv", "a,b\r\n1,2\r\n3\r4,5\r\n\r\n6,7\r\n")
  s3 = index_all(studio_data.open_data(cp))
  print "  crlf " + s3.crlf + ", " + s3.lines + " lines"
  show_problems(s3)
  r = studio_data.line_text(s3, 2)
  print "  line 2 has no CR: [" + r.text + "]"

  print "== edits are an overlay; Save streams them in and keeps the line ends =="
  s3 = studio_data.set_line(s3, 3, "3,4.5")
  s3 = studio_data.set_line(s3, 4, "8,9")
  s3 = studio_data.revert_line(s3, 4)
  r = studio_data.line_text(s3, 3)
  print "  line 3 shown as edited: [" + r.text + "] " + r.edited + ", " + studio_data.edited_count(s3) + " edit"
  sv = studio_data.save(s3)
  s3 = index_all(sv.src)
  f{file} = cp
  print "  " + sv.why + " " + sv.written + "; on disk: " + replace(replace(read(f), "\r", "\\r"), "\n", "\\n")
  show_problems(s3)
  nl = small(dir, "noend.tsv", "a\tb\n1\t2")
  s4 = index_all(studio_data.open_data(nl))
  s4 = studio_data.set_line(s4, 2, studio_data.with_field(studio_data.line_text(s4, 2).text, "\t", "\"", 1, "20"))
  sv = studio_data.save(s4)
  g{file} = nl
  print "  a file with no last line end keeps none: " + replace(replace(read(g), "\t", "\\t"), "\n", "\\n")
  sv = studio_data.save(sv.src)
  print "  nothing to save: " + sv.why

  print "== find: a block at a time, wrapping, an edited line as edited =="
  re = regex("SKU-12999", "m")
  at = 0
  hits = []
  k = 0
  while k < 5
    fr = studio_data.find_line(src, re, at, false, true)
    src = fr.src
    mark = ""
    if fr.wrapped then
      mark = " (wrapped)"
    end if
    hits = append(hits, string(fr.line) + mark)
    at = fr.line
    k = k + 1
  end while
  print "  SKU-12999 downward from the top: " + join(hits, " ")
  fr = studio_data.find_line(src, re, 2000, true, true)
  print "  upward from line 2000: " + fr.line
  fr = studio_data.find_line(src, regex("unclosed", "m"), 0, false, false)
  print "  the unbalanced quote: line " + fr.line
  fr = studio_data.find_line(src, regex("nowhere at all", "m"), 10, false, true)
  print "  no match: line " + fr.line + ", wrapped " + fr.wrapped
  ed = studio_data.set_line(src, 7, "found only in the overlay")
  fr = studio_data.find_line(ed, regex("only in the overlay", "m"), 0, false, false)
  print "  an edit is searched as edited: line " + fr.line
  fr = studio_data.find_line(src, regex("^9000\t", "m"), 0, false, false)
  print "  ^ at a line's start, mid-block: line " + fr.line

  print "== the big file's edits: one row fixed, everything else as it was =="
  big = dir + "/copy.tsv"
  b{file} = big
  write(b, read({file}path))
  s5 = index_all(studio_data.open_data(big))
  fixed = studio_data.with_field(studio_data.line_text(s5, 2001).text, "\t", "\"", 7, "ok")
  s5 = studio_data.set_line(s5, 2001, fixed)
  sv = studio_data.save(s5)
  s5 = index_all(sv.src)
  print "  lines " + s5.lines + "; line 2001 now " + replace(studio_data.line_text(s5, 2001).text, "\t", " | ")
  remaining = []
  for each p in s5.problems
    remaining = append(remaining, p.line)
  end for
  print "  problems left at lines " + json_encode(remaining)
  print "  every other line unchanged: " + (replace(read(b), fixed + "\n", "") = replace(read({file}path), studio_data.line_text(src, 2001).text + "\n", ""))
end program
