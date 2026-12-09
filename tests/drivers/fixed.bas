' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' The data view's FIXED-WIDTH half, headless: the layout guessed by
' `studio_fixed` from a file fwgen.bas made with its layout and breakage
' known, then read, checked, corrected, edited and saved through
' `studio_data`.
'
'   fixed.bas FILE DIR     FILE from fwgen (10,000 records); DIR scratch

function index_all(src)
  while not src.done
    src = studio_data.index_step(src)
  end while
  return src
end function

function show_layout(lay)
  for each s in studio_fixed.summary(lay)
    print "  " + s
  end for
  for each t in lay.types
    print "  -- \"" + t.key + "\""
    for each d in studio_fixed.describe(t)
      print "     " + d
    end for
  end for
end function

function row_cells(src, row)
  out = []
  c = 0
  while c <= src.expected + 1
    r = studio_data.cell_of(src, row, c)
    src = r.src
    out = append(out, r.text)
    c = c + 1
  end while
  return { src: src, text: json_encode(out) }
end function

function problem_lines(src)
  out = []
  for each p in src.problems
    out = append(out, p.line)
  end for
  return out
end function

function small(dir, name, text)
  f{file} = dir + "/" + name
  write(f, text)
  return dir + "/" + name
end function

program main(args)
  load studio_data
  load studio_fixed
  path = args[0]
  dir = args[1]

  print "== guessed: record types, and each type's fields =="
  src = studio_data.open_data(path)
  print "  kind " + src.kind + ", units " + src.layout.units + ", code width " + src.layout.key_width + ", non-ASCII " + src.layout.non_ascii
  show_layout(src.layout)
  print "  grid columns: " + join(src.cols, " | ")

  print "== the D ruler =="
  for each t in src.layout.types
    if t.key = "D" then
      print studio_fixed.ruler(t, 80)
    end if
  end for

  print "== indexed: the planted faults, and nothing else =="
  src = index_all(src)
  print "  " + src.lines + " lines"
  for each p in src.problems
    print "  " + studio_data.problem_label(src, p)
  end for

  print "== cells: a D row, an E row, the header, an unknown type =="
  for each row in [1, 4500, 0, 3000, 1000]
    r = row_cells(src, row)
    src = r.src
    print "  row " + row + ": " + r.text
  end for

  print "== the status line along a D line and an E line =="
  ln = studio_data.line_text(src, 2).text
  for each c in [1, 5, 20, 40, 50, 55, 61, 85]
    st = studio_data.status_of(src, 2, ln, c)
    src = st.src
    print "  " + st.text
  end for
  ln = studio_data.line_text(src, 4501).text
  for each c in [3, 40]
    st = studio_data.status_of(src, 4501, ln, c)
    src = st.src
    print "  " + st.text
  end for

  print "== corrected at a column: split, merge, rename =="
  ln = studio_data.line_text(src, 2).text
  r = studio_data.edit_layout(src, "split", ln, 60, "")
  print "  split the status at 60 (its start): " + r.why
  r = studio_data.edit_layout(src, "split", ln, 63, "")
  print "  split the D status at 63: " + r.why
  src = r.src
  r = studio_data.edit_layout(src, "rename", ln, 61, "status")
  src = r.src
  r = studio_data.edit_layout(src, "rename", ln, 20, "name")
  src = r.src
  r = studio_data.edit_layout(src, "rename", ln, 40, "amount")
  src = r.src
  r = studio_data.edit_layout(src, "merge", ln, 5, "")
  print "  merge the account into the name: " + r.why + " (not kept)"
  r = studio_data.edit_layout(src, "merge", ln, 1, "")
  print "  merge the record code: " + r.why
  r = studio_data.edit_layout(src, "merge", ln, 70, "")
  print "  merge the last field: " + r.why
  r = studio_data.edit_layout(src, "rename", ln, 50, "x")
  print "  rename a gap: " + r.why
  for each t in src.layout.types
    if t.key = "D" then
      for each d in studio_fixed.describe(t)
        print "     " + d
      end for
      print studio_fixed.ruler(t, 80)
    end if
  end for
  print "  grid columns: " + join(src.cols, " | ")
  src = index_all(src)
  print "  problems after: " + (count(src.problems) + src.more_problems)
  r = studio_data.edit_layout(src, "merge", ln, 61, "")
  src = r.src
  print "  merged back: " + r.why + ", columns " + join(src.cols, " | ")

  print "== an edit fixes the shifted line; Save keeps the layout =="
  cp = dir + "/copy.txt"
  c{file} = cp
  write(c, read({file}path))
  s2 = index_all(studio_data.open_data(cp))
  bad = studio_data.line_text(s2, 1001).text
  fixed = left(bad, 37) + mid(bad, 38, 42) + " "
  s2 = studio_data.set_line(s2, 1001, fixed)
  sv = studio_data.save(s2)
  s2 = index_all(sv.src)
  print "  " + sv.why + " " + sv.written + ", still " + s2.kind + ", problems at lines " + json_encode(problem_lines(s2))

  print "== bytes, when asked: the accented names are wider =="
  s3 = index_all(studio_data.set_units(studio_data.open_data(path), "bytes"))
  print "  " + studio_data.title_of(s3, "fw.txt")

  print "== a numeric record start is not a record type =="
  t = ""
  i = 0
  while i < 60
    t = t + string(10000000 + i * 499997) + " " + mid("ALICE BROWN         BOB                 CARLOS DE LA CRUZ   ", (i - floor(i / 3) * 3) * 20, 20) + right("          " + string(i * 37) + ".25", 10) + "\n"
    i = i + 1
  end while
  s4 = studio_data.open_data(small(dir, "ids.txt", t))
  print "  kind " + s4.kind + ", code width " + s4.layout.key_width + ", columns " + join(s4.cols, " | ")

  print "== one record type shown: its lines only, under its own names =="
  s6 = index_all(studio_data.open_data(path))
  all_rows = studio_data.data_rows(s6)
  r = studio_data.show_type(s6, "E")
  s6 = r.src
  while not studio_data.show_done(s6)
    s6 = studio_data.show_step(s6)
  end while
  print "  " + string(r.ok) + ": " + string(studio_data.data_rows(s6)) + " rows of " + string(all_rows) + ", columns " + join(s6.cols, " | ")
  print "  " + studio_data.title_of(s6, "fw.txt")
  for each row in [0, 1, 255, 256, 1999]
    rl = studio_data.row_line_of(s6, row)
    s6 = rl.src
    rc = row_cells(s6, row)
    s6 = rc.src
    back = studio_data.row_of(s6, rl.line)
    s6 = back.src
    print "  row " + string(row) + " is line " + string(rl.line) + ", back to row " + string(back.row) + ": " + rc.text
  end for
  print "  past the end: line " + string(studio_data.row_line_of(s6, 2000).line)
  d = studio_data.row_of(s6, 2)
  print "  line 2 (a D) as a row: " + string(d.row)
  r = studio_data.show_type(s6, "Z")
  print "  type Z: " + string(r.ok) + " " + r.why
  r = studio_data.show_type(s6, "")
  print "  every type again: " + string(studio_data.data_rows(r.src)) + " rows, columns " + join(r.src.cols, " | ")

  print "== a vendor's specification as the layout =="
  spec = "Record,Field Name,Start,Length,Type\n"
  spec = spec + "H,record type,1,1,A\nH,header text,2,79,A\n"
  spec = spec + "D,record type,1,1,A\nD,account,2,10,N\nD,name,13,25,A\nD,amount,38,12,N\nD,date,51,8,DATE\nD,status,60,3,A\n"
  spec = spec + "E,sku,2,14,A\nE,qty,16,6,N\nE,price,22,10,N\nE,description,34,47,A\n"
  spec = spec + "T,trailer,2,79,A\n"
  r = studio_data.import_spec(studio_data.open_data(path), spec)
  s7 = index_all(r.src)
  print "  " + r.why + " " + r.detail + ": " + studio_data.title_of(s7, "fw.txt")
  show_layout(s7.layout)
  print "  grid columns: " + join(s7.cols, " | ")
  print "  problems at lines " + json_encode(problem_lines(s7))
  rc = row_cells(s7, 1)
  print "  row 2: " + rc.text
  ' Tabs, an end column, a description beside the name, no record column.
  r = studio_data.import_spec(studio_data.open_data(path), "Description\tField name\tFrom\tTo\n\tcode\t1\t1\nthe account\taccount\t2\t11\n")
  print "  tabs, From/To, one type: " + r.why + ", columns " + join(r.src.cols, " | ")
  r = studio_data.import_spec(studio_data.open_data(path), "Name,Start,Length\na,1,5\nb,4,3\n")
  print "  overlapping: " + r.why + " -- " + r.detail
  r = studio_data.import_spec(studio_data.open_data(path), "Name,Size\na,5\n")
  print "  no start column: " + r.why
  r = studio_data.import_spec(studio_data.open_data(path), "just some words\n")
  print "  not a table: " + r.why

  print "== prose and one-column files stay one column =="
  s5 = studio_data.open_data(small(dir, "words.txt", "alpha beta\ngamma delta\n"))
  print "  words.txt: " + s5.kind + ", " + studio_data.delimiter_name(s5.delim)
end program
