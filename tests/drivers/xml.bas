' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' The data view's XML half (lib/studio_xml.bas through lib/studio_data.bas),
' headless, over a file xmlgen.bas made with its breakage at known orders.
'
'   xml.bas FILE DIR     FILE from xmlgen (2,000 orders); DIR scratch

function index_all(src)
  while not src.done
    src = studio_data.index_step(src)
  end while
  return src
end function

function small(dir, name, text)
  f{file} = dir + "/" + name
  write(f, text)
  return dir + "/" + name
end function

' The first line holding `text`, from line `from`.
function line_of(src, text, from)
  n = from
  while n <= src.lines
    r = studio_data.line_text(src, n)
    src = r.src
    if contains(r.text, text) then
      return n
    end if
    n = n + 1
  end while
  return 0
end function

' The status line at `line`, the caret on the first `at` in it (0: none).
function where(src, line, at)
  r = studio_data.line_text(src, line)
  col = 0
  if at != "" then
    col = find(r.text, at) + 1
  end if
  st = studio_data.status_of(r.src, line, r.text, col)
  return st.text
end function

program main(args)
  load studio_data
  load studio_xml
  path = args[0]
  dir = args[1]

  print "== what kind of file =="
  src = studio_data.open_data(path)
  print "  " + src.kind + ", " + src.expected + " column: " + join(src.cols, " | ")

  print "== indexed: the planted faults, and nothing else =="
  src = index_all(src)
  print "  " + studio_data.title_of(src, "orders.xml")
  for each p in src.problems
    print "  " + p.kind + ": " + studio_data.problem_label(src, p)
  end for

  print "== the same answer in 4 KB steps =="
  s2 = studio_data.open_data(path)
  s2.step = 4096
  k = 0
  while not s2.done
    s2 = studio_data.index_step(s2)
    k = k + 1
  end while
  print "  " + k + " steps; lines equal " + (s2.lines = src.lines) + ", offsets equal " + (json_encode(s2.offsets) = json_encode(src.offsets)) + ", problems equal " + (json_encode(s2.problems) = json_encode(src.problems)) + ", marks " + count(s2.xml.marks) + " = " + count(src.xml.marks)

  print "== the element at the caret =="
  o5 = line_of(src, "<order id=\"A5\">", 1)
  print "  order 5 starts at line " + o5
  print "  " + where(src, o5, "")
  print "  " + where(src, o5, "id=")
  print "  " + where(src, o5, "A5")
  print "  " + where(src, o5 + 1, "<customer")
  print "  " + where(src, o5 + 1, "García")
  print "  " + where(src, o5 + 1, "</customer")
  ' Inside the comment of order 5, 300 lines across block boundaries.
  print "  " + where(src, o5 + 3, "")
  print "  " + where(src, o5 + 200, "<sku")
  ' After it: the first item of order 5, in a block past the comment.
  i5 = line_of(src, "<sku>SKU-51</sku>", o5)
  print "  " + where(src, i5, "")
  print "  " + where(src, i5, "51")
  o40 = line_of(src, "<order id=\"A40\">", o5)
  print "  " + where(src, o40 + 1, "")
  print "  " + where(src, o40 + 2, "company")
  o45 = line_of(src, "<?audit", o40)
  print "  " + where(src, o45, "audit")
  o1500 = line_of(src, "<order id=\"A1500\">", o45)
  print "  " + where(src, o1500 + 7, "")
  print "  " + where(src, 1, "version")
  print "  " + where(src, 5, "batch")
  print "  " + where(src, src.lines - 1, "")

  print "== a cell is the raw line; a chosen cell puts the caret on its mark =="
  r = studio_data.cell_of(src, o5 + 1, 1)
  src = r.src
  print "  [" + r.text + "]"
  t = studio_data.line_text(src, o5 + 1)
  print "  caret column " + studio_data.caret_of_cell(src, t.text, 1)

  print "== each <order> a row =="
  print "  repeating under the root: " + json_encode(src.xml.names)
  r = studio_data.show_type(src, "order")
  src = r.src
  print "  " + studio_data.title_of(src, "orders.xml") + "; columns " + json_encode(src.cols)
  for each row in [0, 4, 19, 29, 39, 99, 299, 399, 499, 599, 1500, 1999, 2000]
    rl = studio_data.row_line_of(src, row)
    src = rl.src
    cells = []
    c = 0
    while c <= count(src.cols)
      x = studio_data.cell_of(src, row, c)
      src = x.src
      cells = append(cells, x.text)
      c = c + 1
    end while
    print "  row " + row + " at line " + rl.line + ": " + json_encode(cells)
  end for
  for each ln in [6, 18, 19, 1600, 26297, 26310, 26311, 3]
    b = studio_data.row_of(src, ln)
    src = b.src
    print "  line " + ln + " is row " + b.row
  end for
  print "  no such element: " + studio_data.show_type(src, "item").why
  r = studio_data.show_type(src, "")
  src = r.src
  print "  back to lines: " + studio_data.title_of(src, "orders.xml") + "; columns " + json_encode(src.cols)

  print "== a fault fixed in place and saved, then the file read again =="
  p100 = line_of(src, "Smith & Sons", 1)
  src = studio_data.set_line(src, p100, "    <customer>Smith &amp; Sons</customer>")
  print "  flag at " + p100 + ": " + studio_data.flag_of(src, p100)
  sv = studio_data.save(src)
  print "  saved: " + sv.ok
  again = index_all(studio_data.open_data(path))
  print "  " + studio_data.title_of(again, "orders.xml")
  print "  line " + p100 + " now: " + studio_data.flag_of(again, p100)

  print "== read as delimited, then as XML again =="
  d = studio_data.set_shape(again, "", false)
  print "  " + d.kind + ", xml state kept: " + (d.xml != nothing)
  x = index_all(studio_data.set_xml(d))
  print "  " + studio_data.title_of(x, "orders.xml")

  print "== what is XML and what is not =="
  print "  declaration, .txt: " + studio_data.open_data(small(dir, "a.txt", "<?xml version=\"1.0\"?>\n<a/>\n")).kind
  print "  BOM and space, .txt: " + studio_data.open_data(small(dir, "b.txt", from_bytes([239, 187, 191]) + "  <?xml version=\"1.0\"?>\n<a/>\n")).kind
  print "  no declaration, .xml: " + studio_data.open_data(small(dir, "c.xml", "<a>\n<b/>\n</a>\n")).kind
  print "  no declaration, .txt: " + studio_data.open_data(small(dir, "d.txt", "<a>\n<b/>\n</a>\n")).kind
  print "  tab-delimited, .xml: " + studio_data.open_data(small(dir, "e.xml", "a\tb\n1\t2\n")).kind

  print "== small documents, every fault named =="
  for each doc in ["<a/>\n", "<a>\n", "<?xml version=\"1.0\"?>\n", "<a></a>\n<b/>\n", "<a>\n  <b>\n</a>\n", "<a x=\"1\" y='2'/>\n", "<a x=\"1\" x2/>\n", "<a>&amp;&lt;&#65;&#x41;&nope</a>\n", "<a><!-- -- --></a>\n", "<a>\n<b\n"]
    s = index_all(studio_data.open_data(small(dir, "t.xml", doc)))
    out = []
    for each p in s.problems
      out = append(out, string(p.line) + " " + p.kind + ": " + p.detail)
    end for
    if count(out) = 0 then
      out = ["well-formed"]
    end if
    print "  " + json_encode(doc) + " -> " + join(out, "; ")
  end for
end program
