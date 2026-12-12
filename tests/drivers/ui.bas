' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' STU-2B headless driver for the interaction INTENT layer (studio_ui).
'
' Every interaction the shell wires is decided by a function in studio_ui, so this
' driver drives the interactions themselves — not a widget, and not a mock of one.
' A handler adds only "read the row index off the GtkListBoxRow", which the display
' tier covers with a real synthesised signal; everything a click MEANS is asserted
' here, headlessly, with no GTK and no display.
'
' args: mode home projdir. Output is path-free (only basenames are ever printed),
' so the goldens are byte-stable against a throwaway home.

function map_ids(entries)
  out = []
  for each e in entries
    out = append(out, e.id)
  end for
  return out
end function

function banner(title)
  print "== " + title + " =="
end function

function show(app)
  print studio_ui.summary(app)
end function

' Report an intent result compactly, then the state it produced. A detail may
' carry a filesystem path (the directory a dir-row toggled), and the goldens must
' stay path-free, so every "/"-bearing token is reduced to its last segment.
function safe_detail(detail)
  out = []
  for each tok in split(detail, " ")
    ' `contains` is array-only in gBASIC; substring search is `find`, which
    ' returns `nothing` (not -1) for a string miss — so the natural
    ' `find(s, x) >= 0` raises and the test must be against `nothing`.
    hit = find(tok, "/")
    seg = tok
    if hit != nothing then
      parts = split(tok, "/")
      seg = parts[count(parts) - 1]
    end if
    out = append(out, seg)
  end for
  return join(out, " ")
end function

function act(label, r)
  line = "-> " + label + ": " + r.action
  d = safe_detail(r.detail)
  if d != "" then
    line = line + " " + d
  end if
  print line
  return r.app
end function

function read_file_text(p)
  f{file} = p
  return read(f)
end function

' Make an already-open document the active tab again, by its file name --
' what clicking its tab does.
function back_to(app, leaf)
  for each d in app.dm.docs
    if d.display_name = leaf then
      return studio.set_active_document(app, d.id)
    end if
  end for
  return app
end function

' Which tab is active, and whether it holds what is on disk.
function shown(app)
  d = studio_docs.active_doc(app.dm)
  f{file} = d.path
  return d.display_name + " (matches the file: " + string(d.content = read(f)) + ")"
end function

' A `ui.replace_text` edit applied to text, as the editor would: lines and
' columns 1-based, columns in characters.
function edit_applied(content, ed)
  lines = split(content, "\n")
  before = 0
  i = 0
  while i < ed.line - 1
    before = before + len(lines[i]) + 1
    i = i + 1
  end while
  a = before + ed.column - 1
  before = 0
  i = 0
  while i < ed.line2 - 1
    before = before + len(lines[i]) + 1
    i = i + 1
  end while
  b = before + ed.column2 - 1
  return left(content, a) + ed.text + mid(content, b, len(content) - b)
end function

' The active document's sections, one line each.
function show_sections(app)
  v = studio_ui.view_for(app)
  for each s in v.st.sections
    print "  " + s.id + " " + s.kind + " lines " + s.start_line + "-" + s.end_line
  end for
  return v.app
end function

' Open a project file and press Check Lesson, then Export Student Edition.
function open_and_lesson(app, leaf)
  rows = studio_ui.nav_rows(app)
  r = studio_ui.activate_row(app, rows, row_index(rows, "file", leaf))
  app = r.app
  r = studio_ui.check_lesson(app)
  app = r.app
  print "  " + leaf + ", Check Lesson: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
  r = studio_ui.export_student(app)
  app = r.app
  print "  " + leaf + ", Export Student Edition: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
  return app
end function

' Open a project file and press Export as Measured Program on it: the
' notice, and the block when one was written.
function open_and_measure(app, projdir, leaf)
  rows = studio_ui.nav_rows(app)
  r = studio_ui.activate_row(app, rows, row_index(rows, "file", leaf))
  app = r.app
  r = studio_ui.export_measured(app)
  app = r.app
  print "  " + leaf + ": " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
  if r.action = "measured-exported" then
    for each ml in split(read_file_text(studio_ui.measured_path(projdir + "/" + leaf)), "\n")
      print "  | " + ml
    end for
  end if
  return app
end function

' The section ids of a state, in order — what a result is filed against.
function secids(st)
  out = []
  for each s in st.sections
    out = append(out, s.id)
  end for
  return join(out, ",")
end function

' `join` requires string elements, so a list of line numbers needs converting.
function numlist(nums)
  out = []
  for each n in nums
    out = append(out, string(n))
  end for
  return join(out, ",")
end function

' Poll an in-flight run to completion, exactly as the GTK timer does — the only
' difference is that nothing here waits between ticks.
function drive(app)
  r = studio_ui.tick_run(app)
  app = r.app
  while r.active
    r = studio_ui.tick_run(app)
    app = r.app
  end while
  print "   " + studio_ui.exec_summary(app)
  return app
end function

' A LIVE run to its end, on a real deadline: the kernel answers in its own
' time, and a tick count would fall out of the loop before it had (the
' `acts_task` lesson in CLAUDE.md).
function drive_live(app)
  r = studio_ui.tick_run(app)
  app = r.app
  t0 = monotonic()
  while r.active and monotonic() - t0 < 20
    sleep(0.02)
    r = studio_ui.tick_run(app)
    app = r.app
  end while
  if r.active then
    print "   (timed out waiting for the live run)"
  end if
  print "   " + studio_ui.exec_summary(app)
  return app
end function

' Put the caret on a 1-based line and press Run, live or not.
function run_at(app, id, line1)
  c = studio_ui.sync_cursor(app, id, line1 - 1, 0)
  app = c.app
  r = studio_ui.run_section(app, line1 - 1, 0)
  app = r.app
  print "-> Run at line " + line1 + ": " + r.action + " " + r.detail
  if r.active then
    app = drive_live(app)
    ex = app.exec
    print "   output: <" + ex.session.out_target + ">"
    if ex.session.out_prefix != "" then
      print "   replayed first: <" + ex.session.out_prefix + ">"
    end if
    for each a in ex.session.attribution
      print "   ! " + a.where + " " + a.line + ":" + a.column + " " + a.message
    end for
  end if
  return app
end function

' Index of the first nav row whose kind matches and whose label ends with `suffix`.
' Tests address rows the way a user does — by what they see — so an index shift
' shows up as a changed action rather than a silently different row.
' STU-8: a row source's shape, minus the paths, which are temp directories.
function show_source(src)
  for each l in studio_table.summary(src)
    print l
  end for
end function

function row_index(rows, kind, suffix)
  i = 0
  while i < count(rows)
    r = rows[i]
    if r.kind = kind then
      lab = r.label
      tail = mid(lab, len(lab) - len(suffix), len(suffix))
      if tail = suffix then
        return i
      end if
    end if
    i = i + 1
  end while
  return -1
end function

' The plan's file list, which is the whole of what a set of options MEANS.
function planfiles(plan)
  out = []
  for each f in plan.files
    out = append(out, f.name)
  end for
  if count(out) = 0 then
    return "(none)"
  end if
  return join(out, ",")
end function

function leafof(p)
  parts = split(p, "/")
  return parts[count(parts) - 1]
end function

' What is actually in a directory, sorted, so the golden does not depend on
' the order the filesystem hands entries back.
function dirlist(d)
  h{dir} = d
  names = []
  for each e in list(h)
    names = append(names, e.name)
  end for
  return sort(names)
end function

function head3(text)
  lines = split(text, "\n")
  out = []
  i = 0
  while i < 3
    if i < count(lines) then
      out = append(out, lines[i])
    end if
    i = i + 1
  end while
  return join(out, "\n")
end function

' The menu a row offers, as a flat string.
' Left-pad to a column so the action ids line up beside their labels. Named
' `padto` and not `pad`: a driver function that shadows a loaded library's
' earns a note on stderr at every load, and several tiers capture it.
function padto(text, width)
  out = text
  while byte_count(out) < width
    out = out + " "
  end while
  return out
end function

function acts(rows, i)
  a = studio_ui.context_actions(rows, i)
  if count(a) = 0 then
    return "(no menu)"
  end if
  return join(a, ",")
end function

' The tab row, by basename, which is what a user reads off it.
' What a document's project state holds, as the ACTIVE workspace reaches
' it: which project, the section ids, the branches and the overlay.
function identity(app)
  vw = studio_ui.view_for(app)
  app = vw.app
  ps = studio_ui.project_state(app)
  app = ps.app
  d = studio_docs.active_doc(app.dm)
  print "  project " + leafof(ps.path) + ", sections " + secids(vw.st)
  tree = studio_ui.branch_tree(app)
  for each l in split(studio_branches.summary(tree, studio_ui.doc_key(d), vw.st), "\n")
    print "  " + l
  end for
  ab = studio_ui.active_branch(app)
  app = ab.app
  for each l in studio_overlays.summary(studio_ui.overlays(app), ab.id, vw.st)
    print "  " + l
  end for
  return { app: app, key: ps.key }
end function

' The table block for a variable under the active document's sections, as
' the editor is sent it: { app, id, title }, id "" when there is none.
function table_block(app, name)
  p = studio_ui.inline_plan(app)
  it = studio_ui.inline_items(app, p)
  app = it.app
  for each b in it.items
    if b.kind = "table" and ends_with(b.id, "-" + name) then
      return { app: app, id: b.id, title: b.title }
    end if
  end for
  return { app: app, id: "", title: "" }
end function

' Release a stub request (see tests/drivers/stub_assistant.bas) and tick
' until it is answered, under a clock.
function release_and_wait(app, gate, rid)
  g{file} = gate + "/release-" + rid
  write(g, "go")
  deadline = monotonic() + 30
  while true
    t = studio_ui.assistant_tick(app)
    app = t.app
    for each d in t.done
      if d.id = rid then
        return app
      end if
    end for
    if monotonic() > deadline then
      print "TIMED OUT waiting for " + rid
      return app
    end if
    sleep(0.05)
  end while
  return app
end function

' The Workflow tab's next step, in a line: head | text [the button lit].
function next_step(app)
  n = studio_ui.workflow_next(app)
  return "next: " + n.head + " | " + n.text + " [" + n.press + "]"
end function

' One workspace's conversation, a message a line: who, and what.
function show_conv(app, ws_id)
  c = studio_assistant.conversation(app, ws_id)
  print "  " + ws_id + ":"
  for each m in c.conv.messages
    line = "    " + m.id + " " + m.role + ": " + m.text
    if m.role = "user" then
      line = line + "   [sent from " + leafof(m.cwd) + "]"
    end if
    print line
  end for
end function

' The last `n` non-blank lines of a text.
function qt_tail_lines(text, n)
  lines = []
  for each l in split(text, "\n")
    if trim(l) != "" then
      lines = append(lines, l)
    end if
  end for
  if count(lines) > n then
    lines = slice(lines, count(lines) - n, n)
  end if
  return join(lines, "\n")
end function

' Tick the Assistant until a workspace's Claude Code request has streamed
' something, under a clock.
function until_streamed(app, ws_id)
  deadline = monotonic() + 30
  while monotonic() < deadline
    t = studio_ui.assistant_tick(app)
    app = t.app
    for each r in studio_assistant.pending(app, ws_id)
      if trim(default(r["live"], "")) != "" then
        return app
      end if
    end for
    sleep(0.05)
  end while
  print "TIMED OUT waiting for " + ws_id + " to stream"
  return app
end function

' Release a workspace's stand-in CLI request (its gate is its session) and
' tick until it is filed.
function release_cli(app, gate, ws_id)
  ps = studio_assistant.pending(app, ws_id)
  if count(ps) = 0 then
    print "nothing pending in " + ws_id
    return app
  end if
  rid = ps[0].id
  g{file} = gate + "/release-" + ps[0].session
  write(g, "go")
  deadline = monotonic() + 30
  while monotonic() < deadline
    t = studio_ui.assistant_tick(app)
    app = t.app
    for each d in t.done
      if d.id = rid then
        return app
      end if
    end for
    sleep(0.05)
  end while
  print "TIMED OUT waiting for " + rid
  return app
end function

' Paths out of a line: the two folders by their names.
function scrub_paths(t, a, b)
  return replace(replace(t, studio_docs._canonical(a), "<alpha>"), studio_docs._canonical(b), "<beta>")
end function

' A line with each workspace's CLI session id named by its workspace: the ids
' are random, which workspace holds which is the claim.
function scrub_sessions(app, t)
  for each w in ["ws-1", "ws-2"]
    for each b in studio_assistant.cli_backends()
      cli = studio_assistant.session_of(studio_assistant.conversation(app, w).conv, b)
      if cli.session != "" then
        t = replace(t, mid(cli.session, 0, 8), "<" + w + "'s " + b + " session>")
      end if
    end for
  end for
  return t
end function

' The LAST row of a kind whose label ends in `suffix` -- for a name that
' two roots both hold, the second root's.
function row_index_last(rows, kind, suffix)
  found = 0 - 1
  i = 0
  while i < count(rows)
    r = rows[i]
    if r.kind = kind and ends_with(r.label, suffix) then
      found = i
    end if
    i = i + 1
  end while
  return found
end function

' Tick until a request in a workspace has started a step (a tool), under a
' clock: the stand-ins start one before they wait to be released.
function until_steps(app, ws_id)
  deadline = monotonic() + 30
  while monotonic() < deadline
    t = studio_ui.assistant_tick(app)
    app = t.app
    for each r in studio_assistant.pending(app, ws_id)
      if find(default(r["now"], ""), "running") != nothing then
        return app
      end if
    end for
    sleep(0.05)
  end while
  print "TIMED OUT waiting for " + ws_id + " to start a step"
  return app
end function

' The active workspace, its tabs and its active tab, path-free.
function wsline(app)
  ws = app.model.workspace
  act_leaf = "(none)"
  d = studio_docs.active_doc(app.dm)
  if d != nothing then
    act_leaf = leafof(d.path)
  end if
  print ws.id + " " + ws.name + ": tabs=" + tabnames(app) + " active=" + act_leaf
end function

'' The launch diagnostics about workspaces and drafts. The rest (viewers)
' depend on what this machine has installed.
function diagnosed(app)
  out = []
  for each d in app.diagnostics
    if starts_with(d, "workspace:") or starts_with(d, "drafts:") then
      out = append(out, d)
    end if
  end for
  return join(out, " ")
end function

' Every workspace the session holds, in order, the active one marked.
function wsnames(app)
  out = []
  for each w in studio.workspace_list(app)
    mark = ""
    if w.active then
      mark = "*"
    end if
    out = append(out, mark + w.id + " " + w.name)
  end for
  return join(out, ", ")
end function

' One document's buffer and place, as the ACTIVE workspace sees it.
function docline(app, id)
  d = studio_docs.doc_by_id(app.dm, id)
  text = replace(d.content, "\n", "\\n")
  s = leafof(d.path) + " caret=" + d.cursor.line + ":" + d.cursor.column
  s = s + " scroll=" + d.scroll + " dirty=" + string(studio_docs.is_dirty(d))
  return s + " text=" + text
end function

function tabnames(app)
  out = []
  for each t in studio_ui.tab_rows(app)
    d = studio_docs.doc_by_id(app.dm, t.doc_id)
    out = append(out, leafof(d.path))
  end for
  if count(out) = 0 then
    return "(none)"
  end if
  return join(out, ",")
end function

' The connection a .sql document resolves to, path-free: what matters is which
' name won and whether the path landed under the project, not where the test
' directory happens to be.
' What the window can SAY about a connection -- and a standing check that the
' record it says it from holds no credential at all. `sql_connection` drops a
' `password` written into `.gstudio.json` and never puts the resolved one in,
' which is what makes "a password cannot reach a golden" a property rather than
' a promise: this function prints that record, and so do the panes.
' What the snippet picker would offer, and why not when it would not.
function snips(app)
  r = studio_ui.snippet_rows(app)
  if not r.ok then
    print "  refused=" + r.why + "  " + studio_ui.action_notice(r.why, r.name)
  else
    print "  engine=" + r.engine + " via " + r.name + ", " + count(r.rows) + " snippet(s):"
    for each row in r.rows
      fs = []
      for each f in row.fields
        mark = f.name
        if f.secret then
          ' The one field whose value is going to be written into the user's
          ' own file in plain text, because CREATE ROLE takes it in the
          ' statement and there is nowhere else for it to go. Marked so the
          ' form can say so rather than letting it be a surprise.
          mark = mark + "!"
        end if
        fs = append(fs, mark)
      end for
      print "    " + row.id + " — " + row.name + " (" + join(fs, ", ") + ")"
    end for
  end if
end function

function ins(app, id, values)
  r = studio_ui.insert_snippet(app, id, values)
  print "-> " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
  return r.app
end function

function dbline(app, projdir)
  doc = studio_docs.active_doc(app.dm)
  r = studio_ui.sql_connection(app, doc)
  if not r.ok then
    print "  refused=" + r.why + "  " + studio_ui.action_notice(r.why, r.name)
  else
    print "  " + replace(studio_ui.connection_line(r), projdir, "<proj>")
    print "    secret looked for: " + r.secret.name + "   password in the record: " + has(r.conn, "password")
  end if
end function

' The line the CHILD would actually run. The credential is an expression there
' and a value only in the child's environment, so this is the whole of what
' lands on disk in the scratch file.
function connectline(app)
  doc = studio_docs.active_doc(app.dm)
  r = studio_ui.sql_connection(app, doc)
  c = studio_ui.sql_credential(app, doc)
  pw = studio_sql.password_expr(r.conn.driver, c.value)
  fp = studio_sql.file_program(r.conn, [{ sql: "select 1", tier: "read", line: 1, column: 1 }],
                               studio_session.vars_prefix(), "", pw)
  for each l in split(fp.text, "\n")
    if find(l, ".connect(") != nothing then
      print "    runs: " + trim(l)
    end if
  end for
end function

function conn(app)
  doc = studio_docs.active_doc(app.dm)
  r = studio_ui.sql_connection(app, doc)
  line = "  " + leafof(doc.path) + ": ok=" + r.ok
  if r.ok then
    line = line + " name=" + r.name + " driver=" + r.conn.driver
    line = line + " path=" + leafof(r.conn.path) + " under-project=" + (find(r.conn.path, "_proj/data/") != nothing)
  else
    line = line + " refused=" + r.why
    if r.name != "" then
      line = line + " (" + r.name + ")"
    end if
    line = line + "  status=" + studio_ui.action_notice(r.why, r.name)
  end if
  print line
end function

' The latest result at each of these lines, which is what a user gets by
' clicking down the file after a Run All.
function walk(app, id, lines)
  for each ln in lines
    c = studio_ui.sync_cursor(app, id, ln - 1, 0)
    app = c.app
    print "  line " + ln + " (" + studio_ui.section_label(app) + "):"
    for each rl in split(studio_ui.results_body(app), "\n")
      print "    " + rl
    end for
  end for
  return app
end function

' Run every cell of the active .sql document, and poll to the end.
function runall(app)
  r = studio_ui.run_all(app)
  app = r.app
  print "-> Run All: action=" + r.action + " active=" + r.active
  if r.active then
    t = studio_ui.tick_run(app)
    app = t.app
    while t.active
      t = studio_ui.tick_run(app)
      app = t.app
    end while
    print "   " + studio_ui.exec_summary(app)
    print "   status: " + studio_ui.action_notice(t.action, t.detail)
  end if
  return app
end function

' Run the cell the caret is in, exactly as the window does: sync the caret,
' press Run, poll to the end. `line1` is 1-based, like everything a user sees.
function sqlrun(app, id, line1)
  c = studio_ui.sync_cursor(app, id, line1 - 1, 0)
  app = c.app
  print "-> Run at line " + line1 + " (" + studio_ui.section_label(app) + ")"
  r = studio_ui.run_section(app, line1 - 1, 0)
  app = r.app
  print "   action=" + r.action + " active=" + r.active
  if r.active then
    app = drive(app)
  end if
  return app
end function

program main(args)
  load persist
  load filetree
  load studio_model
  load studio_docs
  load studio
  load studio_lesson
  load studio_paths
  load studio_ui
  load studio_kernel
  load studio_find
  load studio_table
  load studio_overlays
  load studio_drafts
  load studio_assistant
  load studio_workflow
  load studio_branches
  load studio_sections
  load studio_projects
  load studio_projfile
  load studio_secrets
  load studio_templates
  load studio_schema
  load studio_style
  load studio_sql
  load studio_session

  mode = args[0]
  home = args[1]
  projdir = ""
  if count(args) > 2 then
    projdir = args[2]
  end if

  ' ---- the standard fixture: one workspace, one project over projdir --------
  ' The cold-start modes build their own state, because what they are testing IS
  ' what happens with no workspace open.
  fixture = true
  if mode = "newproj" then
    fixture = false
  end if
  if mode = "adopt" then
    fixture = false
  end if
  if mode = "show" then
    fixture = false
  end if
  if mode = "panes" then
    fixture = false
  end if
  if mode = "wsmigrate" then
    fixture = false
  end if
  if fixture then
    app = studio.launch(home)
    app = studio.create_registered_workspace(app, "ws")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "Alpha", projdir)
    app = studio.set_workspace(app, ws)
  end if

  ' ---- rows: the browser row model the renderer and dispatcher share --------
  if mode = "rows" then
    banner("initial rows")
    show(app)

    banner("a second root, shown beside the first")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "Beta", projdir + "/ghost")
    app = studio.set_workspace(app, ws)
    show(app)
  end if

  ' ---- open: THE vertical slice, headless half -----------------------------
  ' click a browser row -> the document opens -> a tab appears -> that tab is
  ' the active document in the model.
  if mode = "open" then
    banner("before: no tabs")
    show(app)

    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "file", "main.bas")
    print "main.bas is row " + i
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate main.bas", r)
    banner("after: one tab, active")
    show(app)

    banner("a second file opens a second tab and takes activation")
    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "file", "README.md")
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate README.md", r)
    show(app)

    banner("re-activating an open file reuses its tab rather than duplicating it")
    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "file", "main.bas")
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate main.bas again", r)
    show(app)
  end if

  ' ---- expand: a directory row toggles, and the rows around it move ---------
  if mode = "expand" then
    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "dir", "src")
    print "src is row " + i
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate src", r)
    banner("expanded")
    show(app)

    banner("collapse it again")
    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "dir", "src")
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate src again", r)
    show(app)

    ' Made HERE and not in mkproj_ui: a new entry in the shared fixture puts a
    ' new row in every other ui_* golden.
    '
    ' An expanded directory with nothing to show used to change the arrow and
    ' nothing else, and the rows below it -- its SIBLINGS, which sort after it
    ' because directories come first -- stayed exactly where they were. That
    ' reads as a control that does not work, and was reported as one.
    banner("a directory with nothing in it says so")
    persist.ensure_dir(projdir + "/hollow")
    persist.ensure_dir(projdir + "/dots")
    df{file} = projdir + "/dots/.secret"
    write(df, "shh\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "hollow"))
    app = act("expand hollow", r)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "dots"))
    app = act("expand dots", r)
    show(app)

    banner("the notes are not rows you can act on")
    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "info", "(empty)")
    print "the (empty) note is row " + i
    print "its menu: " + acts(rows, i)
    r = studio_ui.activate_row(app, rows, i)
    app = act("click it", r)
    print "selection unchanged=[" + leafof(app.model.workspace.nav.selected_path) + "]"

    banner("and a directory that HAS something gets no note at all")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = r.app
    show(app)
  end if

  ' ---- project: a root row opens and closes its own tree --------------------
  '
  ' Every root is on show at once (there is no active project). Beta is
  ' rooted at Alpha's src/, the same folder twice, so this is also the case
  ' that a root's expansion is its OWN: collapsing Beta leaves Alpha's src
  ' row as it was, and opening Alpha's src leaves Beta closed.
  if mode = "project" then
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "Beta", projdir + "/src")
    app = studio.set_workspace(app, ws)
    banner("two roots, both open")
    show(app)

    rows = studio_ui.nav_rows(app)
    i = row_index(rows, "project", "Beta")
    print "Beta is row " + i
    r = studio_ui.activate_row(app, rows, i)
    app = act("activate Beta", r)
    banner("Beta closed; Alpha's src untouched")
    show(app)

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = act("activate Alpha's src", r)
    banner("Alpha's src open; Beta still closed")
    show(app)
  end if

  ' ---- bounds: rows that must do nothing, and indexes that do not exist ----
  if mode = "bounds" then
    rows = studio_ui.nav_rows(app)
    ' (Row 0 was the inert "Workspace:" heading; the workspace drop-down
    ' replaced it. The inert rows left are the notes, which ui_expand clicks.)
    r = studio_ui.activate_row(app, rows, -1)
    app = act("row -1", r)
    r = studio_ui.activate_row(app, rows, 9999)
    app = act("row 9999", r)
    r = studio_ui.activate_row(app, rows, count(rows))
    app = act("row count(rows)", r)
    banner("model untouched by every one of them")
    show(app)

    ' The same for tabs, with no document open at all.
    tabs = studio_ui.tab_rows(app)
    print "tab rows=" + count(tabs)
    r = studio_ui.select_tab(app, tabs, 0)
    app = act("select tab 0 with nothing open", r)
    r = studio_ui.select_tab(app, tabs, -1)
    app = act("select tab -1", r)
  end if

  ' ---- tabs: switching the active document ---------------------------------
  if mode = "tabs" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "README.md"))
    app = r.app
    banner("two tabs, the second active")
    show(app)

    tabs = studio_ui.tab_rows(app)
    r = studio_ui.select_tab(app, tabs, 0)
    app = act("select page 0", r)
    show(app)

    r = studio_ui.select_tab(app, tabs, 1)
    app = act("select page 1", r)
    show(app)
  end if

  ' ---- edit: buffer text -> document dirty --------------------------------
  if mode = "edit" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    d = studio_docs.active_doc(app.dm)
    id = d.id
    original = d.content
    banner("opened clean")
    show(app)

    r = studio_ui.apply_edit(app, id, "edited by the user\n")
    app = act("apply_edit (new text)", r)
    show(app)

    r = studio_ui.apply_edit(app, id, "edited by the user\n")
    app = act("apply_edit (identical text, a redundant signal)", r)
    show(app)

    r = studio_ui.apply_edit(app, id, original)
    app = act("apply_edit (typed back to the saved text)", r)
    show(app)

    ' GtkTextBuffer emits "changed" twice for a programmatic set_text (delete then
    ' insert), and the first fire sees an EMPTY buffer. The empty state must be an
    ' ordinary edit, not a crash and not a lost document.
    r = studio_ui.apply_edit(app, id, "")
    app = act("apply_edit (empty — the mid-set_text fire)", r)
    r = studio_ui.apply_edit(app, id, original)
    app = act("apply_edit (the settled text)", r)
    show(app)

    r = studio_ui.apply_edit(app, "doc-999", "text for a document that is gone")
    app = act("apply_edit on a closed document", r)
  end if

  ' ---- save ----------------------------------------------------------------
  if mode = "save" then
    r = studio_ui.save_active(app, "")
    app = act("save with nothing open", r)

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    d = studio_docs.active_doc(app.dm)
    r = studio_ui.apply_edit(app, d.id, "saved through the Save button\n")
    app = act("edit", r)
    show(app)

    r = studio_ui.save_active(app, "")
    app = act("save", r)
    banner("clean again, and the tab marker is gone")
    show(app)

    f{file} = projdir + "/main.bas"
    print "on disk: " + read(f)
  end if

  ' ---- newproj: the cold-home path -----------------------------------------
  if mode = "newproj" then
    app = studio.launch(home)
    banner("a cold home — this is what a user actually starts with")
    show(app)

    r = studio_ui.new_project(app, home)
    app = act("New Project", r)
    banner("a workspace and a project now exist, and the browser is live")
    show(app)
    ' The directory must be real: a project whose path does not exist scans to an
    ' empty browser and is indistinguishable from a broken one.
    ws = app.model.workspace
    p1 = studio_model.last_project(ws)
    pd{file} = p1.path
    print "project dir created=" + exists(pd)
    print "project dir leaf=" + studio_ui._leaf(p1.path)

    r = studio_ui.new_project(app, home)
    app = act("New Project again", r)
    show(app)
  end if

  ' ---- show: open a home and print what is in it ---------------------------
  ' Used by the display tier to reopen the home the GUI just closed, which is the
  ' only way to prove from outside the process that closing the window saved it.
  if mode = "show" then
    app = studio.launch(home)
    show(app)
  end if

  ' ---- newfile: STU-2C's reason for existing -------------------------------
  ' New Project made an empty directory and there was no way to put anything in
  ' it, so a cold start dead-ended after one click. This is the way out.
  if mode = "newfile" then
    banner("before")
    show(app)

    r = studio_ui.new_file(app, "")
    app = act("New File", r)
    banner("created at the project root, selected, and already open to type in")
    show(app)

    r = studio_ui.new_file(app, "")
    app = act("New File again — the name does not collide", r)
    show(app)

    ' The target follows the browser selection, so clicking a directory first is
    ' how you choose where the file goes.
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = act("activate src", r)
    r = studio_ui.new_file(app, "")
    app = act("New File", r)
    banner("inside src, which the creation expanded so the row is visible")
    show(app)

    ' A FILE selection targets the directory holding it, not the file.
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "a.bas"))
    app = act("activate src/a.bas", r)
    r = studio_ui.new_file(app, "")
    app = act("New File with a file selected", r)
    show(app)

    ' New File follows the SELECTED folder, whichever root it is in -- there is
    ' no active project to override it (docs/ROADMAP.md, "Replacing the active
    ' project"). The old hazard, a file in one folder recorded as another
    ' project's, cannot arise: the document is filed under the root that
    ' holds its path, looked up from the path itself.
    banner("the selection is in one root; another root was added after")
    ws2 = app.model.workspace
    ws2 = studio_model.add_project(ws2, "Beta", projdir + "/docs")
    app = studio.set_workspace(app, ws2)
    print "selection still points at " + studio_ui._leaf(app.model.workspace.nav.selected_path)
    r = studio_ui.new_file(app, "")
    app = act("New File", r)
    print "landed under " + studio_ui._leaf(studio_docs._dirname(studio_docs.active_doc(app.dm).path))
    print "filed under " + studio_docs.active_doc(app.dm).project_id

    ' With nothing open there is nowhere to create, and saying so beats writing
    ' a file into whatever directory happened to be current.
    cold = studio.launch(home + "/cold")
    rc = studio_ui.new_file(cold, "")
    print "-> New File with no workspace: " + rc.action
  end if

  ' ---- newfolder -----------------------------------------------------------
  if mode = "newfolder" then
    r = studio_ui.new_folder(app, "")
    app = act("New Folder", r)
    banner("a sibling of the project's own files, and the selection has not moved")
    show(app)

    ' Because the selection did not move, a second click makes a SIBLING. A new
    ' folder that stole the selection would nest each click inside the last.
    r = studio_ui.new_folder(app, "")
    app = act("New Folder again", r)
    show(app)

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "new-folder-1"))
    app = act("activate new-folder-1", r)
    r = studio_ui.new_file(app, "")
    app = act("New File", r)
    banner("clicking the folder first is what puts the file inside it")
    show(app)
  end if

  ' ---- adopt: an existing directory becomes a project ----------------------
  if mode = "adopt" then
    app = studio.launch(home)
    banner("a cold home")
    show(app)

    r = studio_ui.adopt_folder(app, projdir)
    app = act("Open Folder", r)
    banner("the folder is a project now, named after itself, and browsable")
    show(app)

    r = studio_ui.adopt_folder(app, projdir)
    app = act("Open Folder on the folder already open", r)
    banner("activated rather than duplicated")
    show(app)

    ' The path arrives however it was typed at a shell, and two spellings of one
    ' directory must not become two projects.
    r = studio_ui.adopt_folder(app, projdir + "/")
    app = act("Open Folder, trailing slash", r)
    r = studio_ui.adopt_folder(app, projdir + "/src/..")
    app = act("Open Folder, by way of a subdirectory", r)
    print "projects=" + count(app.model.workspace.projects)

    r = studio_ui.adopt_folder(app, projdir + "/nowhere")
    app = act("Open Folder on a path that is not there", r)
    r = studio_ui.adopt_folder(app, projdir + "/main.bas")
    app = act("Open Folder on a file", r)
    r = studio_ui.adopt_folder(app, "")
    app = act("Open Folder on an empty path", r)
    banner("untouched by all three")
    show(app)

    banner("and what those two SAY, which is the whole point of them")
    ' The full path, not its last segment: "gdash is not there" about
    ' `~/development/gdash` blames the folder for a `~` nobody expanded. Literal
    ' arguments, so the golden holds the sentence rather than this machine.
    print "no folder: " + studio_ui.action_notice("no-folder", "/srv/projects/ghost")
    print "no path:   " + studio_ui.action_notice("no-path", "")

    banner("a path as a PERSON types it")
    ' Pure over three strings, so this asserts the expansion and not whatever
    ' HOME this machine happens to have. A GtkEntry is not a shell; before this,
    ' the first thing anyone types was the one thing that did not work.
    print "~             -> " + studio_ui.expand_path("~", "/home/u", "/w")
    print "~/dev/gdash   -> " + studio_ui.expand_path("~/dev/gdash", "/home/u", "/w")
    print "/abs/path     -> " + studio_ui.expand_path("/abs/path", "/home/u", "/w")
    print "dev/gdash     -> " + studio_ui.expand_path("dev/gdash", "/home/u", "/w")
    ' NOT expanded: another user's home needs a passwd lookup, and a wrong guess
    ' is worse than a path that fails honestly.
    print "~someone/x    -> " + studio_ui.expand_path("~someone/x", "/home/u", "/w")
    print "(empty)       -> [" + studio_ui.expand_path("", "/home/u", "/w") + "]"
    ' Neither is guaranteed to be set, and building a confident path out of an
    ' empty string is how "/x" becomes a plausible answer for "~/x".
    print "~/x, no HOME  -> " + studio_ui.expand_path("~/x", "", "/w")
    print "rel, no cwd   -> " + studio_ui.expand_path("rel", "/home/u", "")
  end if

  ' ---- names: the header's name field feeding creation ---------------------
  if mode = "names" then
    print "empty     -> " + studio_ui.name_problem("")
    print "hello.bas -> [" + studio_ui.name_problem("hello.bas") + "]"
    print "a/b.bas   -> " + studio_ui.name_problem("a/b.bas")
    print "..        -> " + studio_ui.name_problem("..")
    print ".         -> " + studio_ui.name_problem(".")
    print "  spaces  -> " + studio_ui.name_problem("  ")

    r = studio_ui.new_file(app, "notes.bas")
    app = act("New File named notes.bas", r)
    show(app)

    ' A name already on disk is refused rather than truncating what is there.
    r = studio_ui.new_file(app, "notes.bas")
    app = act("New File named notes.bas again", r)
    r = studio_ui.new_file(app, "a/b.bas")
    app = act("New File named a/b.bas", r)
    r = studio_ui.new_folder(app, "vendor")
    app = act("New Folder named vendor", r)
    show(app)
  end if

  ' ---- rename --------------------------------------------------------------
  if mode = "rename" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = act("activate main.bas", r)

    r = studio_ui.rename_selected(app, "")
    app = act("Rename to nothing", r)
    r = studio_ui.rename_selected(app, "sub/dir.bas")
    app = act("Rename with a separator in it", r)
    r = studio_ui.rename_selected(app, "README.md")
    app = act("Rename onto a name already taken", r)
    r = studio_ui.rename_selected(app, "main.bas")
    app = act("Rename to what it is already called", r)
    banner("nothing moved")
    show(app)

    r = studio_ui.rename_selected(app, "entry.bas")
    app = act("Rename to entry.bas", r)
    banner("the row, the selection AND the open tab follow it")
    show(app)

    ' An unsaved buffer is refused: renaming means closing and reopening the
    ' document, and that would throw the edits away.
    d = studio_docs.active_doc(app.dm)
    app = studio.edit_document(app, d.id, "half-typed\n")
    r = studio_ui.rename_selected(app, "renamed-while-dirty.bas")
    app = act("Rename an unsaved document", r)
    show(app)

    ' A directory renames too, and the expansion state comes with it.
    sv = studio_ui.save_active(app, "")
    app = sv.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = act("activate src (expanding it)", r)
    r = studio_ui.rename_selected(app, "source")
    app = act("Rename src to source", r)
    banner("still expanded, under its new name")
    show(app)

    ' ...unless something inside it is open, which a rename would strand.
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "a.bas"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "source"))
    app = r.app
    r = studio_ui.rename_selected(app, "src")
    app = act("Rename a directory with an open document inside it", r)

    r = studio_ui.rename_selected(app, "docs")
    app = act("Rename onto a directory that exists", r)
  end if

  ' ---- delete: two clicks, never one --------------------------------------
  if mode = "delete" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "README.md"))
    app = r.app

    armed = ""
    r = studio_ui.delete_selected(app, armed)
    app = act("Delete (first click)", r)
    armed = r.armed
    print "armed=" + studio_ui._leaf(armed)
    banner("nothing is gone yet")
    show(app)

    r = studio_ui.delete_selected(app, armed)
    app = act("Delete (second click)", r)
    armed = r.armed
    print "armed=[" + studio_ui._leaf(armed) + "]"
    banner("gone, and its tab with it")
    show(app)

    ' Arming is keyed to the path, so moving the selection between the two
    ' clicks re-arms on the new row instead of deleting it.
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    r = studio_ui.delete_selected(app, armed)
    app = act("Delete main.bas (first click)", r)
    armed = r.armed
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "docs"))
    app = r.app
    r = studio_ui.delete_selected(app, armed)
    app = act("Delete after clicking a different row", r)
    armed = r.armed
    banner("main.bas is still here")
    show(app)

    ' A directory with anything in it is refused: recursive deletion needs a real
    ' confirmation, not a second click on the same button.
    r = studio_ui.delete_selected(app, armed)
    app = act("Delete docs (confirmed)", r)
    armed = r.armed

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "docs"))
    app = r.app
    e{file} = projdir + "/docs/guide.md"
    delete(e)
    r = studio_ui.delete_selected(app, "")
    app = act("Delete the now-empty docs (first click)", r)
    r = studio_ui.delete_selected(app, r.armed)
    app = act("Delete the now-empty docs (second click)", r)
    show(app)
  end if

  ' ---- closetab ------------------------------------------------------------
  if mode = "closetab" then
    r = studio_ui.close_active(app, "")
    app = act("Close with nothing open", r)

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "README.md"))
    app = r.app
    banner("two tabs")
    show(app)

    r = studio_ui.close_active(app, "")
    app = act("Close a clean tab", r)
    banner("closed on the first click, because nothing was at stake")
    show(app)

    d = studio_docs.active_doc(app.dm)
    app = studio.edit_document(app, d.id, "typed and not saved\n")
    r = studio_ui.close_active(app, "")
    app = act("Close an unsaved tab (first click)", r)
    armed = r.armed
    banner("still open")
    show(app)

    r = studio_ui.close_active(app, armed)
    app = act("Close an unsaved tab (second click)", r)
    banner("discarded")
    show(app)
  end if

  ' ---- run: the execution strip, driven exactly as the shell drives it ------
  ' Run, then poll until the machine leaves an active state — the same loop the
  ' GTK timer runs, minus the timer. A real child interpreter really runs.
  if mode = "run" then
    ' Written here rather than added to the shared fixture: a new file in
    ' mkproj_ui would put a new row in every other ui_* golden.
    ' Three sections, so a run of the last one replays the two before it.
    rf{file} = projdir + "/runme.bas"
    write(rf, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nsum = add(2, 3)\nprint sum\n")

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "runme.bas"))
    app = r.app
    ' Pinning the clock is what lets a result's timestamps sit in a golden.
    app.clock_fixed = 1000

    ' The caret is synced first because that is what the window does: Run READS
    ' the caret, and the panes are keyed to it. A run without a caret there would
    ' assert a state a user can never be in.
    id = studio_docs.active_doc(app.dm).id
    print "-> Run with the cursor at the top (line 0)"
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    r = studio_ui.run_section(app, 0, 0)
    app = r.app
    print "   action=" + r.action + " active=" + r.active
    app = drive(app)

    print "-> Run with the cursor in the last section"
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    print "   action=" + r.action + " active=" + r.active
    app = drive(app)

    banner("prefix and target output are kept apart")
    print "prefix=<" + studio_ui.prefix_body(app) + ">"
    print "target=<" + studio_ui.target_body(app) + ">"
    print "errors=<" + studio_ui.error_body(app) + ">"
    banner("and the run is now a durable result")
    print studio_ui.results_body(app)

    ' A second run of the same section adds to the history rather than replacing it.
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)
    print studio_ui.results_body(app)
  end if

  ' ---- overlay: code-overlay branches, end to end through the run path -----
  if mode = "overlay" then
    of{file} = projdir + "/overlaid.bas"
    write(of, "threshold = 0.5\n\nfunction score(t)\n  return t * 100\nend function\n\nprint \"score is \" + score(threshold)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "overlaid.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    ' Everything the acceptance criterion is about: the file on disk must be
    ' byte-identical after running an overlay. Recorded before anything happens.
    before_size = file_size(of)
    before_text = read(of)

    banner("the baseline is the file itself, and cannot carry an overlay")
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    b = studio_ui.begin_overlay(app)
    app = b.app
    print "action=" + b.action + " — " + b.detail

    banner("so: a branch at the top section, then an overlay below it")
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows = studio_ui.branch_rows(app)
    app = brows.app
    r = studio_ui.activate_branch_row(app, brows.rows, count(brows.rows) - 1, "Robust")
    app = r.app
    print "action=" + r.action + " " + r.detail

    r = studio_ui.sync_cursor(app, id, 2, 0)
    app = r.app
    b = studio_ui.begin_overlay(app)
    app = b.app
    print "action=" + b.action + " on " + b.detail
    print "  an overlay opens as a COPY of what is there:"
    for each l in split(b.text, "\n")
      print "    |" + l
    end for

    banner("typing into it")
    r = studio_ui.save_overlay(app, "function score(t)\n  if t < 0 then\n    return 0\n  end if\n  return t * 1000\nend function")
    app = r.app
    print "action=" + r.action + " " + r.detail
    print "branch kind: " + studio_ui.branch_kind(app, studio_ui.active_branch(app).id)

    banner("and it is VISIBLY MARKED experimental (§9.2)")
    ' The selector shows the branches AT the caret's section, so this reads the
    ' point the branch hangs off — not the section the overlay changed, which is
    ' below it.
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows3 = studio_ui.branch_rows(app)
    app = brows3.app
    for each row in brows3.rows
      mk = "  "
      if row.selected then
        mk = "* "
      end if
      print "  " + mk + row.label + studio_ui.overlay_mark(row)
    end for
    print "  " + studio_ui.branch_label(app)
    r = studio_ui.sync_cursor(app, id, 2, 0)
    app = r.app

    banner("the branch sees different source; the DOCUMENT does not")
    ps = studio_ui.projected_source(app)
    app = ps.app
    print "overlaid=" + string(ps.overlaid) + " applied=" + join(ps.applied, ",")
    print "document still says:"
    for each l in split(studio_docs.active_doc(app.dm).content, "\n")
      print "    |" + l
    end for

    banner("compare")
    d = studio_ui.overlay_diff(app)
    app = d.app
    for each l in d.lines
      print l
    end for

    banner("running the branch runs the OVERLAY")
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = drive(r.app)
    print "target=<" + studio_ui.target_body(app) + ">"

    banner("and the canonical file on disk was never touched")
    after_size = file_size(of)
    after_text = read(of)
    print "  size unchanged:  " + string(after_size = before_size)
    print "  bytes unchanged: " + string(after_text = before_text)

    banner("an overlay survives a close and a relaunch")
    persist_result = studio.persist(app)
    again = studio.launch(home)
    ov2 = studio_ui.overlays(again)
    print "edits restored: " + count(ov2.edits)
    for each e in ov2.edits
      print "  " + e.branch + " / " + e.section_id
    end for
    ' The branch tree comes back too, or the overlay would be addressed to a
    ' branch that no longer exists — which is why the two live in the same record.
    print "branches restored: " + count(studio_ui.branch_tree(again).branches)

    banner("the baseline still runs the file")
    brows2 = studio_ui.branch_rows(app)
    app = brows2.app
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows2 = studio_ui.branch_rows(app)
    app = brows2.app
    r = studio_ui.activate_branch_row(app, brows2.rows, 0, "")
    app = r.app
    print "action=" + r.action
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = drive(r.app)
    print "target=<" + studio_ui.target_body(app) + ">"
  end if

  ' ---- overlay_conflict: §9.3, the part that must not guess ----------------
  if mode = "overlay_conflict" then
    cf{file} = projdir + "/conflicted.bas"
    write(cf, "threshold = 0.5\n\nfunction score(t)\n  return t * 100\nend function\n\nprint \"score is \" + score(threshold)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "conflicted.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows = studio_ui.branch_rows(app)
    app = brows.app
    r = studio_ui.activate_branch_row(app, brows.rows, count(brows.rows) - 1, "Robust")
    app = r.app
    r = studio_ui.sync_cursor(app, id, 2, 0)
    app = r.app
    b = studio_ui.begin_overlay(app)
    app = b.app
    r = studio_ui.save_overlay(app, "function score(t)\n  if t < 0 then\n    return 0\n  end if\n  return t * 1000\nend function")
    app = r.app

    banner("now the user edits the SAME section canonically")
    app.dm = studio_docs.edit(app.dm, id, "threshold = 0.5\n\nfunction score(t)\n  return t * 7\nend function\n\nprint \"score is \" + score(threshold)\n")
    c = studio_ui.overlay_conflicts(app)
    app = c.app
    for each p in c.problems
      print "  " + p.name + " / " + p.section_id + ": " + p.why + " — " + p.detail
    end for

    banner("promote is refused while it conflicts, and says what to do")
    r = studio_ui.promote_overlay(app)
    app = r.app
    print "action=" + r.action + " — " + r.detail

    banner("compare shows exactly what the overlay is shadowing")
    d = studio_ui.overlay_diff(app)
    app = d.app
    for each l in d.lines
      print l
    end for

    banner("rebase is the explicit act, and it does not claim to merge")
    r = studio_ui.rebase_overlay(app)
    app = r.app
    print "action=" + r.action + " — " + r.detail
    c2 = studio_ui.overlay_conflicts(app)
    app = c2.app
    print "conflicts now: " + count(c2.problems)

    banner("and now promote writes it into the document — as an unsaved edit")
    r = studio_ui.promote_overlay(app)
    app = r.app
    print "action=" + r.action + " — " + r.detail
    print "the document now reads:"
    for each l in split(studio_docs.active_doc(app.dm).content, "\n")
      print "    |" + l
    end for
    print "dirty (promote is an edit, not a save): " + string(studio_docs.is_dirty(studio_docs.active_doc(app.dm)))
    print "the file on disk still says:"
    for each l in split(read(cf), "\n")
      print "    |" + l
    end for
    print "overlay after promote: " + count(studio_overlays.for_branch(studio_ui.overlays(app), studio_ui.active_branch(app).id))

    ' The acceptance criterion's second half (§9.2/§18): once promoted and SAVED,
    ' the experiment is an ordinary working-tree edit — nothing about it is
    ' special any more, which is the point of promoting it.
    banner("Save turns it into an ordinary working-tree edit")
    r = studio_ui.save_active(app, "")
    app = r.app
    print "action=" + r.action + " " + r.detail
    on_disk = read(cf)
    print "the file on disk now says:"
    for each l in split(on_disk, "\n")
      print "    |" + l
    end for
    buffered = studio_docs.active_doc(app.dm).content
    print "buffer and file agree: " + string(on_disk = buffered)
    print "dirty: " + string(studio_docs.is_dirty(studio_docs.active_doc(app.dm)))
  end if

  ' ---- table: the tabular tier, end to end through the run path ------------
  if mode = "table" then
    tf{file} = projdir + "/table.bas"
    write(tf, "rows = []\nn = 0\nwhile n < 1200\n  rows = append(rows, { id: n, name: \"row \" + n, score: n * 1.5 })\n  n = n + 1\nend while\ntotal = count(rows)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "table.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app

    ' The table is reached as a person reaches it: the block under the
    ' section, and Open Table on it (`open_block_table`); Fetch all rows is
    ' the grid window's (`fetch_block_table`), and acts on that block.
    banner("nothing has run, so there is no table under the section")
    tb = table_block(app, "rows")
    app = tb.app
    print "table block: [" + tb.id + "]"

    print "-> Run"
    r = studio_ui.run_section(app, 0, 0)
    app = drive(r.app)

    banner("the table under the section")
    tb = table_block(app, "rows")
    app = tb.app
    print "  " + tb.id + "  [" + tb.title + "]"

    banner("Open Table WITHOUT fetching shows the capture sample, and says so")
    o = studio_ui.open_block_table(app, tb.id)
    app = o.app
    print "caption: " + o.caption
    show_source(o.src)

    banner("Fetch all rows runs the section again and writes the whole table out")
    f = studio_ui.fetch_block_table(app, tb.id)
    app = f.app
    print "action=" + f.action + " " + f.detail
    app = drive(app)

    banner("now Open Table on the same block opens the whole table")
    tb = table_block(app, "rows")
    app = tb.app
    o2 = studio_ui.open_block_table(app, tb.id)
    app = o2.app
    print "caption: " + o2.caption
    show_source(o2.src)

    banner("and it is still lazy: a cell decodes its row and no others")
    c = studio_table.cell(o2.src, 1100, 1)
    print "  [1100][1] = " + c.text + "   rows decoded: " + c.src.decodes

    banner("a block nobody showed is refused, not guessed at")
    print "open: " + studio_ui.open_block_table(app, "res-nothing").action
    print "fetch: " + studio_ui.fetch_block_table(app, "res-nothing").action

    ' The failure this guards against: an export is keyed by document and
    ' variable name, so editing the code and running again would otherwise serve
    ' rows produced by source that no longer exists — captioned with their own row
    ' count, and with nothing to say they describe a different program.
    banner("editing the code and running again abandons the old export")
    app = studio.edit_document(app, id, "rows = []\nn = 0\nwhile n < 1300\n  rows = append(rows, { id: n, name: \"row \" + n, score: n * 2 })\n  n = n + 1\nend while\ntotal = count(rows)\n")
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    r = studio_ui.run_section(app, 0, 0)
    app = drive(r.app)
    tb = table_block(app, "rows")
    app = tb.app
    o4 = studio_ui.open_block_table(app, tb.id)
    app = o4.app
    print "caption: " + o4.caption
    print "  (the 1200-row export is still on disk; it is an export of other code)"

    banner("fetching again re-stamps it, and the whole table comes back")
    f2 = studio_ui.fetch_block_table(app, tb.id)
    app = drive(f2.app)
    tb = table_block(app, "rows")
    app = tb.app
    o5 = studio_ui.open_block_table(app, tb.id)
    print "caption: " + o5.caption
  end if

  ' ---- inline: each section's last result, under the section --------------
  if mode = "prose" then
    nf{file} = projdir + "/prose.bas"
    write(nf, "'' # Rates\n''\n'' Rates are **read** from the file.\n' an ordinary comment\n'' - one\n''   - nested\nx = \"it's '' not prose\"  '' after code\nfunction f()\n    '' Inside a function.\n    return 1\nend function\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "prose.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id

    banner("the prose runs: consecutive '' lines, as the parser read them")
    print "  (an ordinary ' line splits two runs; a string and a comment after code are not prose)"
    pr = studio_ui.prose_runs_of(studio_docs.active_doc(app.dm).content)
    for each x in pr.runs
      print "  lines " + x.start_line + "-" + x.end_line
      for each ml in split(x.markdown, "\n")
        print "    | " + ml
      end for
    end for

    banner("the caret on code: every run is prose, a fold for each longer than a line")
    r = studio_ui.sync_cursor(app, id, 7, 0)
    app = r.app
    p = studio_ui.prose_plan(app)
    app = p.app
    sig1 = json_encode(p.entries)
    for each b in studio_ui.prose_items(p)
      print "  " + b.id + " @" + b.line + " " + b.kind + " covers=" + string(b.covers)
    end for
    for each f in studio_ui.prose_folds(p)
      print "  fold " + f.from + "-" + f.to
    end for
    p = studio_ui.prose_plan(app)
    app = p.app
    print "  asked again, the same plan: " + string(json_encode(p.entries) = sig1)

    banner("the caret moves into a run: that run is text again, and only that one")
    r = studio_ui.sync_cursor(app, id, 4, 0)
    app = r.app
    print "  onto line 5: reveal=" + string(r.reveal)
    p = studio_ui.prose_plan(app)
    app = p.app
    print "  open run: " + p.open + "   prose: " + join(map_ids(p.entries), ", ")
    r = studio_ui.sync_cursor(app, id, 5, 0)
    app = r.app
    print "  within it, to line 6: reveal=" + string(r.reveal)
    r = studio_ui.sync_cursor(app, id, 7, 0)
    app = r.app
    print "  out to code, line 8: reveal=" + string(r.reveal)
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    print "  code to code, line 7: reveal=" + string(r.reveal)

    banner("a click on prose asks to edit it; a click on a result does not")
    r = studio_ui.block_event(app, { id: "doc-5", action: "click", target: unknown })
    print "  " + r.action + " " + r.detail + " line " + r.line
    r = studio_ui.block_event(app, { id: "res-sec-1", action: "click", target: unknown })
    print "  " + r.action
    r = studio_ui.block_event(app, { id: "doc-1", action: "link", target: "#rates" })
    print "  a link: " + r.action
    ' PROSE HAS NO HEADER (gBASIC ace47a0d; Matthew, 2026-12-08), so it
    ' has no collapse control and nothing to fold.
    p = studio_ui.prose_plan(app)
    app = p.app
    for each b in studio_ui.prose_items(p)
      print "  " + b.id + "  header: " + string(b.header) + ", collapsed: " + string(has(b, "collapsed"))
    end for

    banner("a half-typed line that does not parse keeps the prose below it")
    t = studio_docs.active_doc(app.dm).content
    broken = replace(t, "x = \"it's", "y = (\nx = \"it's")
    print "  parses: " + string(studio_ui.prose_runs_of(broken).ok) + ", runs still found: " + count(studio_ui.prose_runs_of(broken).runs)
    r = studio_ui.sync_buffers(app, [ { doc_id: id, text: broken } ])
    app = r.app
    p = studio_ui.prose_plan(app)
    app = p.app
    print "  the plan: " + join(map_ids(p.entries), ", ")
    r = studio_ui.sync_buffers(app, [ { doc_id: id, text: replace(broken, "'' Inside", "' Inside") } ])
    app = r.app
    p = studio_ui.prose_plan(app)
    app = p.app
    print "  that line made an ordinary comment: " + join(map_ids(p.entries), ", ")
    r = studio_ui.sync_buffers(app, [ { doc_id: id, text: t } ])
    app = r.app

    banner("the setting")
    print "  shown: " + string(studio_ui.shows_prose(app)) + ", menu checked: " + string(studio_ui.menu_checked(app, "show-prose"))
    r = studio_ui.toggle_prose(app)
    app = r.app
    p = studio_ui.prose_plan(app)
    app = p.app
    print "  " + r.action + ": " + count(p.entries) + " runs as prose, notice: " + studio_ui.action_notice(r.action, r.detail)
    print "  sync_cursor never reveals with it off: " + string(studio_ui.sync_cursor(app, id, 0, 0).reveal)
    app.model.settings.show_doc_prose = "yes"
    print "  hand-edited \"yes\" reads as on: " + string(studio_ui.shows_prose(app))
    r = studio_ui.toggle_prose(app)
    print "  toggled from there: " + r.action

    banner("a file that is not gBASIC has no prose")
    mf{file} = projdir + "/notes.md"
    write(mf, "'' not a comment here\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "notes.md"))
    app = r.app
    p = studio_ui.prose_plan(app)
    print "  entries: " + count(p.entries)
  end if

  if mode = "export" then
    nf{file} = projdir + "/nb.bas"
    write(nf, "'' # Doubling\n''\n'' A function, and what it **gives**.\nfunction twice(x)\n  return x * 2\nend function\n\nprint \"twice 21 is \" + twice(21)\nprint \"a fence: ```\"\n\n'' ## A table\n''\n'' Two rows, one with a | in a cell.\nrows = []\nrows = append(rows, { id: 1, name: \"a|b\" })\nrows = append(rows, { id: 20, name: \"c\" })\n' an ordinary comment stays in the listing\nprint \"done\"\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "nb.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("nothing has run: the prose and the listings, no results")
    e = studio_ui.export_markdown_text(app)
    app = e.app
    print "  ok=" + string(e.ok) + " results=" + e.results + " left out=" + e.left_out
    for each ml in split(e.text, "\n")
      print "  | " + ml
    end for

    banner("every section run: each result under the section that made it")
    v = studio_ui.view_for(app)
    app = v.app
    print "  (a paragraph between statements starts a new section, as a cell)"
    starts = []
    for each s in v.st.sections
      print "  " + s.id + " " + s.kind + " lines " + s.start_line + "-" + s.end_line
      starts = append(starts, s.start_line - 1)
    end for
    for each l in starts
      r = studio_ui.sync_cursor(app, id, l, 0)
      app = r.app
      r = studio_ui.run_section(app, l, 0)
      app = drive(r.app)
    end for
    e = studio_ui.export_markdown_text(app)
    app = e.app
    print "  ok=" + string(e.ok) + " results=" + e.results + " left out=" + e.left_out
    for each ml in split(e.text, "\n")
      print "  | " + ml
    end for

    banner("written beside the file, and written again over its own export")
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  first line: " + split(read_file_text(projdir + "/nb.md"), "\n")[0]
    print "  same text as decided: " + string(read_file_text(projdir + "/nb.md") = e.text)
    print "  the export is the active tab: " + shown(app)
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  pressed again on it: " + r.action
    app = back_to(app, "nb.bas")
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  again from nb.bas: " + r.action + ", active: " + shown(app)
    app = back_to(app, "nb.bas")

    banner("a section edited since it ran: its result is left out, and counted")
    app = studio.edit_document(app, id, replace(studio_docs.active_doc(app.dm).content, "print \"done\"", "print \"done, edited\""))
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  \"done\" still in the export: " + string(contains(read_file_text(projdir + "/nb.md"), "```text\ndone\n```"))
    print "  and the open tab was reloaded with it: " + shown(app)

    banner("the export open with unsaved edits is not written over")
    mdid = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, mdid, "my notes\n")
    app = back_to(app, "nb.bas")
    before = read_file_text(projdir + "/nb.md")
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  nb.md on disk untouched: " + string(read_file_text(projdir + "/nb.md") = before)
    print "  still active: " + studio_docs.active_doc(app.dm).display_name

    banner("refusals")
    mf{file} = projdir + "/notes.bas"
    write(mf, "print 1\n")
    hf{file} = projdir + "/notes.md"
    write(hf, "# My own notes\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "notes.bas"))
    app = r.app
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  over a hand-written notes.md: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  notes.md untouched: " + string(read_file_text(projdir + "/notes.md") = "# My own notes\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "notes.md"))
    app = r.app
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  a Markdown file: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    bf{file} = projdir + "/broken.bas"
    write(bf, "'' Prose.\nprint (\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "broken.bas"))
    app = r.app
    r = studio_ui.export_markdown(app)
    app = r.app
    print "  a file that does not parse: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  export path of a.b.bas: " + studio_ui._leaf(studio_ui.export_path("/x/a.b.bas"))
  end if

  if mode = "builders" then
    ' A builder's insertion is applied in the window as an EDIT (undoable);
    ' the model computes the new text itself. The two must agree exactly, at
    ' the top, the middle and past the end of a file, with and without a
    ' final newline.
    banner("an inserted statement, as an edit, gives exactly the model's text")
    for each content in ["a = 1\nb = 2\n", "a = 1\nb = 2"]
      for each line1 in [0, 1, 2, 3, 9]
        add = "select x\nfrom t;\n"
        want = studio_ui._insert_at_line(content, line1, add)
        ed = studio_ui._insert_edit(content, line1, add)
        got = edit_applied(content, ed)
        print "  " + quote(content) + " at line " + line1 + ": " + string(got = want) + "  " + json_encode(ed)
      end for
    end for
  end if

  if mode = "tableblock" then
    ' A table under a section, WIDE and TALL (the user's design): the content
    ' gBASIC is sent. Wide aligns by column; tall is the transpose and aligns
    ' by row, a field being one row there. A short row (a record without a
    ' field) is a blank, in both.
    src = { kind: "preview", cols: ["region", "units", "price"],
            rows: [["North", "50", "9.5"], ["South", "8", "10.5"], ["East"]],
            n: 3, known: 3, sampled: false, cache: {}, decodes: 0, reads: 0,
            path: "", stamp: "", offsets: [], size: 0, blocks: {}, order: [] }
    banner("wide")
    print "  " + json_encode(studio_ui.table_block_content(src, false))
    banner("tall")
    print "  " + json_encode(studio_ui.table_block_content(src, true))
    banner("the corner and the grip, as block events")
    nf{file} = projdir + "/t.bas"
    write(nf, "x = 1\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "t.bas"))
    app = r.app
    for each a in ["corner", "corner", "title", "resize"]
      r = studio_ui.block_event(app, { id: "res-sec-1-rows", action: a, target: "" })
      app = r.app
      print "  " + a + " -> " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    end for
    r = studio_ui.set_block_height(app, "res-sec-1-rows", 360)
    app = r.app
    p = studio_ui.inline_plan(app)
    print "  the plan keeps it: tall " + json_encode(p.tall) + ", heights " + json_encode(p.heights)
    print "  an unknown block's title opens nothing: " + studio_ui.open_block_table(app, "res-nothing").action
  end if

  ' LIVE MODE: a section run alone in a kept `gbasic --kernel` session.
  if mode = "live" then
    lf{file} = projdir + "/flow.bas"
    write(lf, "'' setup\nprint \"setup ran\"\nx = 20\nrows = [{a: 1}, {a: 2}]\n\nfunction twice(v)\n  return v * 2\nend function\n'' the work\nprint twice(x) + 2\n'' a loop\nn = 0\nwhile n >= 0\n  n = n + 1\nend while\n'' after the loop\nprint n > 0\nprint later(1)\n\nfunction later(v)\n  return v\nend function\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "flow.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id
    v = studio_ui.view_for(app)
    app = v.app
    for each sec in v.st.sections
      print "  " + sec.id + "  " + sec.kind + "  lines " + sec.start_line + "-" + sec.end_line
    end for

    banner("Live on: nothing runs until a section does")
    t = studio_ui.toggle_live(app)
    app = t.app
    print "  " + studio_ui.action_notice(t.action, t.detail)
    print "  " + studio_ui.live_line(app)

    banner("the work, before the setup: x is not there, and the strip says what has not run")
    app = run_at(app, id, 10)
    print "  " + studio_ui.live_line(app)

    banner("the setup, then the work: the setup is NOT run again")
    app = run_at(app, id, 2)
    print "   variables: " + app.exec.session.vars_status
    for each vv in app.exec.session.vars
      print "     " + vv.name + " " + vv.kind
    end for
    app = run_at(app, id, 10)
    print "  " + studio_ui.live_line(app)

    banner("a function edited: sent again by the next run, never named as stale")
    doc = studio_docs.active_doc(app.dm)
    app = studio.edit_document(app, id, replace(doc.content, "return v * 2", "return v * 3"))
    app = run_at(app, id, 10)
    print "  " + studio_ui.live_line(app)

    banner("the setup edited: the session no longer matches it, and says so")
    doc = studio_docs.active_doc(app.dm)
    app = studio.edit_document(app, id, replace(doc.content, "x = 20", "x = 30"))
    c = studio_ui.sync_cursor(app, id, 9, 0)
    app = c.app
    print "  " + studio_ui.live_line(app)

    banner("Stop interrupts the loop and KEEPS the session")
    c = studio_ui.sync_cursor(app, id, 11, 0)
    app = c.app
    r = studio_ui.run_section(app, 11, 0)
    app = r.app
    print "-> Run at line 12: " + r.action
    t0 = monotonic()
    while monotonic() - t0 < 0.5
      tk = studio_ui.tick_run(app)
      app = tk.app
      sleep(0.02)
    end while
    sp = studio_ui.stop_run(app)
    app = sp.app
    print "   stop: " + sp.action
    app = drive_live(app)
    ' Where the loop was when it stopped is timing, so the line is not shown.
    for each a in app.exec.session.attribution
      print "   ! " + a.where + " " + a.message
    end for
    ' `later` is below and this file has no program block, so replay could
    ' not call it, and neither may live: it is not sent.
    app = run_at(app, id, 17)

    banner("Restart: a fresh session, so x is gone again")
    rs = studio_ui.restart_live(app)
    app = rs.app
    print "  " + studio_ui.action_notice(rs.action, rs.detail)
    print "  " + studio_ui.live_line(app)
    app = run_at(app, id, 10)

    banner("Force Stop ends the session, and says its variables are gone")
    app = run_at(app, id, 2)
    c = studio_ui.sync_cursor(app, id, 11, 0)
    app = c.app
    r = studio_ui.run_section(app, 11, 0)
    app = r.app
    t0 = monotonic()
    while monotonic() - t0 < 0.3
      tk = studio_ui.tick_run(app)
      app = tk.app
      sleep(0.02)
    end while
    fs = studio_ui.force_stop_run(app)
    app = fs.app
    print "   force: " + fs.action + "  " + app.exec.session.message
    print "   " + studio_ui.exec_summary(app)
    tk = studio_ui.tick_run(app)
    app = tk.app
    print "  " + studio_ui.live_line(app)

    banner("Live off: replay again, the setup replayed above the work")
    t = studio_ui.toggle_live(app)
    app = t.app
    print "  " + studio_ui.action_notice(t.action, t.detail)
    app = run_at(app, id, 10)
    print "  live line in replay: <" + studio_ui.live_line(app) + ">"

    banner("closing a live tab ends its session")
    t = studio_ui.toggle_live(app)
    app = t.app
    app = run_at(app, id, 2)
    print "  before the close, a session: " + string(studio_kernel.alive(studio_ui.kernel_of(app, id)))
    cl = studio_ui.close_doc(app, id, id)
    app = cl.app
    print "  " + cl.action + "; the session alive: " + string(studio_kernel.alive(studio_ui.kernel_of(app, id))) + ", still marked live: " + string(studio_ui.is_live(app, id))
  end if

  ' FIND AND REPLACE: what each press in the Find window means. The engine
  ' has its own tier (find_engine); this is the document, the selection, the
  ' model kept in step, the results pane and Find in Files.
  if mode = "find" then
    ff{file} = projdir + "/calc.bas"
    write(ff, "total = 0\nfor each n in [1, 2, 3]\n  total = total + n\nend for\nprint total\n")
    persist.ensure_dir(projdir + "/lib")
    lb{file} = projdir + "/lib/util.bas"
    write(lb, "function total_of(a)\r\n  return sum(a)\r\nend function\r\n")
    mb{file} = projdir + "/lib/more.bas"
    write(mb, "x = total_of([1])\r\n")
    nb{file} = projdir + "/notes.txt"
    write(nb, "total is not code\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "calc.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id

    o = studio_find.default_options()
    o.what = "total"
    o.whole_word = true
    banner("Find Next from the top, and on, and round the end")
    sel = { line: 1, column: 1 }
    i = 0
    while i < 5
      f = studio_ui.find_next(app, o, sel)
      app = f.app
      print "  " + f.action + "  " + studio_ui.action_notice(f.action, f.detail)
      sel = f.select
      i = i + 1
    end while
    o.backward = true
    f = studio_ui.find_next(app, o, sel)
    print "  backward: " + studio_ui.action_notice(f.action, f.detail)
    o.backward = false
    o.wrap = false
    f = studio_ui.find_next(app, o, { line: 5, column: 12 })
    print "  no wrap, from the end: " + studio_ui.action_notice(f.action, f.detail)
    o.wrap = true

    banner("Count and Mark All, and In selection")
    f = studio_ui.find_count(app, o, nothing)
    print "  " + studio_ui.action_notice(f.action, f.detail)
    o.in_selection = true
    f = studio_ui.find_count(app, o, { line: 3, column: 1, line2: 3, column2: 99 })
    print "  in line 3 selected: " + studio_ui.action_notice(f.action, f.detail)
    o.in_selection = false
    f = studio_ui.mark_all(app, o, nothing)
    print "  " + studio_ui.action_notice(f.action, f.detail) + ": " + json_encode(f.highlight)

    banner("Replace: the first press finds, the second replaces and moves on")
    o.with = "sum"
    f = studio_ui.replace_one(app, o, { line: 1, column: 1 })
    app = f.app
    print "  " + f.action + " select " + json_encode(f.select)
    f = studio_ui.replace_one(app, o, f.select)
    app = f.app
    print "  " + f.action + " edits " + json_encode(f.edits) + " then select " + json_encode(f.select)
    print "  the model: " + replace(studio_docs.active_doc(app.dm).content, "\n", " / ")

    banner("Replace All, as one edit, in the model too")
    f = studio_ui.replace_all_doc(app, o, nothing)
    app = f.app
    print "  " + studio_ui.action_notice(f.action, f.detail) + ": " + count(f.edits) + " ranges"
    print "  the model: " + replace(studio_docs.active_doc(app.dm).content, "\n", " / ")
    o2 = studio_find.default_options()
    o2.what = "(?<!\\w)n(?!\\w)"
    o2.mode = "regex"
    o2.with = "k"
    f = studio_ui.replace_all_doc(app, o2, nothing)
    app = f.app
    print "  regex n -> k: " + replace(studio_docs.active_doc(app.dm).content, "\n", " / ")
    o3 = studio_find.default_options()
    o3.what = "(ab"
    o3.mode = "regex"
    f = studio_ui.find_next(app, o3, nothing)
    print "  " + studio_ui.action_notice(f.action, f.detail)

    banner("Find All: the open documents, then Find in Files")
    o4 = studio_find.default_options()
    o4.what = "sum"
    f = studio_ui.find_all_open(app, o4)
    app = f.app
    res = studio_ui.find_results(app)
    print "  " + studio_ui.action_notice(f.action, f.detail) + " -- " + res.title
    for each row in res.rows
      print "    " + studio_ui.find_row_label(res, row)
    end for
    o4.what = "total"
    o4.folder = projdir
    o4.filters = "*.bas"
    f = studio_ui.find_in_files(app, o4)
    app = f.app
    res = studio_ui.find_results(app)
    print "  " + res.title
    for each row in res.rows
      print "    " + studio_ui.find_row_label(res, row)
    end for
    o4.filters = ""
    f = studio_ui.find_in_files(app, o4)
    app = f.app
    print "  no filter: " + studio_ui.find_results(app).title

    banner("a row opens its file, the match selected")
    o4.filters = "*.bas"
    f = studio_ui.find_in_files(app, o4)
    app = f.app
    res = studio_ui.find_results(app)
    last = count(res.rows) - 1
    op = studio_ui.open_find_row(app, last)
    app = op.app
    print "  " + studio_ui.action_notice(op.action, op.detail) + " select " + json_encode(op.select) + ", now active: " + studio_ui._leaf(studio_docs.active_doc(app.dm).path)

    banner("Replace in Files arms, then writes: the open file in its tab, the closed one on disk, its CRLF kept")
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "calc.bas"))
    app = r.app
    o5 = studio_find.default_options()
    o5.what = "total_of"
    o5.with = "sum_of"
    o5.folder = projdir
    rf = studio_ui.replace_in_files(app, o5, "")
    app = rf.app
    print "  " + studio_ui.action_notice(rf.action, rf.detail)
    rf2 = studio_ui.replace_in_files(app, o5, rf.armed)
    app = rf2.app
    print "  " + rf2.action + " " + rf2.detail + "; open docs changed in their tabs: " + count(rf2.docs)
    raw = read(lb)
    print "  util.bas on disk, untouched: " + replace(replace(raw, "\r", "\\r"), "\n", "\\n")
    print "  util.bas in its tab: " + replace(studio_docs.doc_by_id(app.dm, studio_docs.find_open(app.dm, projdir + "/lib/util.bas")).content, "\n", "\\n")
    raw = read(mb)
    print "  more.bas on disk: " + replace(replace(raw, "\r", "\\r"), "\n", "\\n")
    op = studio_ui.open_find_row(app, 99)
    print "  a row that is not there: " + op.action

    banner("the window's one press: Do x Apply to x Replace, through find_do")
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "calc.bas"))
    app = r.app
    od = studio_find.default_options()
    od.what = "sum"
    for each sc in studio_find.scopes()
      for each opn in studio_find.ops()
        od.op = opn
        od.apply_to = sc
        od.folder = projdir
        d = studio_ui.find_do(app, od, { line: 1, column: 1 }, false, "")
        print "  " + opn + " / " + sc + ": " + studio_ui.action_notice(d.action, d.detail) + "  results=" + d.results
      end for
    end for
    od.replace = true
    od.with = "acc"
    od.op = "all"
    od.apply_to = "folder"
    d = studio_ui.find_do(app, od, nothing, false, "")
    print "  all / folder, Replace: " + studio_ui.action_notice(d.action, d.detail)
    d2 = studio_ui.find_do(d.app, od, nothing, false, d.armed)
    app = d2.app
    print "  pressed again: " + studio_ui.action_notice(d2.action, d2.detail) + ", tabs changed: " + count(d2.docs)
    od.op = "count"
    d = studio_ui.find_do(app, od, nothing, false, "")
    print "  count / folder with Replace ticked counts, changes nothing: " + studio_ui.action_notice(d.action, d.detail)
  end if

  ' AN EDITOR'S EDIT LOG applied to a copy of its text
  ' (`studio_ui.apply_edits`): what the window does instead of reading the
  ' whole text per keystroke. Each answer is checked against the text the
  ' same edit gives by plain string surgery.
  if mode = "edits" then
    t = "first line" + chr(10) + "naïve café" + chr(10) + "third" + chr(10) + "fourth"
    steps = [
      ["type x at 2:7", [{ line: 2, column: 7, removed: "", inserted: "x" }]],
      ["delete a line break", [{ line: 1, column: 11, removed: chr(10), inserted: "" }]],
      ["replace across lines", [{ line: 1, column: 13, removed: "ïve xcafé" + chr(10) + "th", inserted: "IVE" + chr(10) + "TH" }]],
      ["two edits, in order", [{ line: 3, column: 1, removed: "", inserted: "> " }, { line: 3, column: 3, removed: "fo", inserted: "FO" }]],
      ["at the very end", [{ line: 3, column: 9, removed: "", inserted: chr(10) + "fifth" }]] ]
    hint = nothing
    for each s in steps
      r = studio_ui.apply_edits(t, s[1], hint)
      print s[0] + ": ok " + string(r.ok) + ", hint " + json_encode(r.hint)
      print "  " + json_encode(r.text)
      t = r.text
      hint = r.hint
    end for
    r = studio_ui.apply_edits(t, [{ line: 2, column: 1, removed: "zzz", inserted: "" }], hint)
    print "removed text that is not there (drift): ok " + string(r.ok) + ", " + r.why + ", text kept " + string(r.text = t)
    r = studio_ui.apply_edits(t, [{ line: 9, column: 1, removed: "", inserted: "x" }], nothing)
    print "a line past the end: ok " + string(r.ok) + ", " + r.why
    r = studio_ui.apply_edits(t, [{ line: 1, column: 40, removed: "", inserted: "x" }], nothing)
    print "a column past its line: ok " + string(r.ok) + ", " + r.why
    big = repeat("line" + chr(10), studio_ui.edit_walk_limit() + 10)
    r = studio_ui.apply_edits(big, [{ line: studio_ui.edit_walk_limit() + 5, column: 1, removed: "", inserted: "x" }], nothing)
    print "a line too far to walk to from the top: ok " + string(r.ok) + ", " + r.why
    r = studio_ui.apply_edits(big, [{ line: studio_ui.edit_walk_limit() + 5, column: 1, removed: "", inserted: "x" }], { line: studio_ui.edit_walk_limit(), at: 5 * (studio_ui.edit_walk_limit() - 1) })
    print "  the same from a hint near it: ok " + string(r.ok) + ", the line now " + json_encode(split(r.text, chr(10))[studio_ui.edit_walk_limit() + 4])
  end if

  ' A LARGE FILE is asked about before the editor loads it (Matthew,
  ' 2026-12-01): `activate_row` answers `big-file` and opens nothing; a file
  ' just under the line opens as ever; the assistant is told it did not open.
  if mode = "bigfile" then
    bf{file} = projdir + "/big.log"
    write(bf, repeat("2026-12-01 10:00:00 INFO a line of a large log, padded to sixty\n", 340000))
    sf{file} = projdir + "/under.log"
    write(sf, repeat("x", studio_ui.big_file_bytes() - 1))
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "big.log"))
    app = r.app
    print "big.log clicked: " + r.action + ", tabs open: " + count(app.dm.docs)
    print "  the question: " + replace(studio_ui.big_file_question(r.detail), "\n", " / ")
    print "  the notice after No: " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "under.log"))
    app = r.app
    print "under.log, one byte under the line: " + r.action
    o = studio_ui.open_anyway(app, r["project_id"], projdir + "/big.log")
    app = o.app
    print "Yes, open it anyway: " + o.action + ", tabs open: " + count(app.dm.docs)
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "big.log"))
    print "clicked again, already in a tab: " + r.action
  end if

  if mode = "steps" then
    sf{file} = projdir + "/flow.bas"
    write(sf, "rows = [3, 1, 2]\nprint count(rows)\nfor each r in rows\n    print r\nnext\nprint \"done\"\n\nfunction twice(x)\n    return x * 2\nend function\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "flow.bas"))
    app = r.app
    banner("one run of statements is one section, however long")
    app = show_sections(app)

    banner("a click beside the loop's first line: a step break above it")
    r = studio_ui.toggle_step_break(app, 3)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  the edit the window applies, undoably: " + json_encode(r.edit)
    print "  the clicked statement is now on line " + r.line
    app = show_sections(app)
    print "  the margin's break marks (0-based): " + json_encode(studio_ui.step_break_lines(app))
    for each l in split(studio_docs.active_doc(app.dm).content, "\n")
      print "  | " + l
    end for

    banner("where a break does not go (the marker is above line 4 now)")
    for each at in [5, 6, 9, 1, 8]
      r = studio_ui.toggle_step_break(app, at)
      app = r.app
      print "  line " + at + ": " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    end for

    banner("a click on the line under the marker -- or on the marker -- takes it out")
    r = studio_ui.toggle_step_break(app, 4)
    app = r.app
    print "  line 4 (under it): " + r.action + ": " + studio_ui.action_notice(r.action, r.detail) + "  edit " + json_encode(r.edit)
    app = show_sections(app)
    r = studio_ui.toggle_step_break(app, 3)
    app = r.app
    r = studio_ui.toggle_step_break(app, 3)
    app = r.app
    print "  added, then clicked ON it: " + r.action + "; the text is as it began: " + string(studio_docs.active_doc(app.dm).content = read_file_text(projdir + "/flow.bas"))

    banner("indented statements keep their indentation; a marker on the last line")
    pf{file} = projdir + "/prog.bas"
    write(pf, "program main(args)\n    a = 1\n    print a\nend program\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "prog.bas"))
    app = r.app
    r = studio_ui.toggle_step_break(app, 3)
    app = r.app
    print "  " + r.action + "; line 3 now: [" + split(studio_docs.active_doc(app.dm).content, "\n")[2] + "]"
    app = show_sections(app)
    lf{file} = projdir + "/last.bas"
    write(lf, "print 1\n'' ---")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "last.bas"))
    app = r.app
    r = studio_ui.toggle_step_break(app, 2)
    app = r.app
    print "  a marker as the last line, clicked: " + r.action + " edit " + json_encode(r.edit) + " text now [" + studio_docs.active_doc(app.dm).content + "]"
  end if

  if mode = "portable" then
    banner("a path from the OS, on Windows and on Linux")
    for each p in ["/home/a/b.bas", "C:\\gbt\\sc\\h5", "C:/gbt/sc", "c:\\x", "C:x", "\\\\srv\\share\\x", "a\\b.bas", "rel/x", "~/p"]
      print "  " + p + "  windows: " + studio_paths.from_os_on(p, "windows") + " absolute=" + string(studio_paths.is_absolute_on(p, "windows")) + "  linux: " + studio_paths.from_os_on(p, "linux") + " absolute=" + string(studio_paths.is_absolute_on(p, "linux"))
    end for
    print "  this build says: " + studio_paths.os_name()

    banner("one document per file, however the path was spelled")
    for each p in ["\\\\srv\\share\\a\\..\\x", "C:\\gbt\\sc\\h5/samples", "C:/a/b/../c.bas", "C:/a/../../x", "c:\\A\\.\\b.bas", "/a/./b/../c", "C:/", "rel\\x/../y"]
      print "  " + p + "  windows: " + studio_docs._canonical_on(p, "windows") + "  linux: " + studio_docs._canonical_on(p, "linux")
    end for
    a = "C:\\Proj\\Main.bas"
    b = "c:/proj/./main.BAS"
    print "  " + a + " and " + b + " are one file -- windows: " + string(studio_docs._same_key_on(a, "windows") = studio_docs._same_key_on(b, "windows")) + ", linux: " + string(studio_docs._same_key_on(a, "linux") = studio_docs._same_key_on(b, "linux"))

    banner("a CRLF file: LF in the buffer, CRLF back on disk")
    cr{file} = projdir + "/crlf.bas"
    write(cr, "'' @exercise a\r\n' @check\r\nprint 1 = 1\r\n' @end\r\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "crlf.bas"))
    app = r.app
    d = studio_docs.active_doc(app.dm)
    print "  buffer has a CR: " + string(contains(d.content, "\r")) + ", eol: " + d.eol + ", dirty: " + string(studio_docs.is_dirty(d))
    l = studio_lesson.parse(d.content)
    print "  the lesson markers are read: " + count(l.exercises) + " exercise, " + count(l.problems) + " problems"
    app = studio.edit_document(app, d.id, d.content + "print 2 = 2\n")
    sv = studio.save_document(app, d.id)
    app = sv.app
    raw = read_file_text(projdir + "/crlf.bas")
    print "  saved: " + sv.status + "; on disk, every line ends CRLF: " + string(count(split(raw, "\r\n")) = 6 and not contains(replace(raw, "\r\n", ""), "\n"))
    lf{file} = projdir + "/unix.bas"
    write(lf, "print 1\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "unix.bas"))
    app = r.app
    d = studio_docs.active_doc(app.dm)
    app = studio.edit_document(app, d.id, d.content + "print 2\n")
    sv = studio.save_document(app, d.id)
    app = sv.app
    print "  an LF file stays LF: " + string(read_file_text(projdir + "/unix.bas") = "print 1\nprint 2\n") + ", eol: " + studio_docs.active_doc(app.dm).eol
    mx{file} = projdir + "/mixed.bas"
    write(mx, "print 1\r\nprint 2\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "mixed.bas"))
    app = r.app
    d = studio_docs.active_doc(app.dm)
    print "  a file with both: eol " + d.eol + ", buffer has a CR: " + string(contains(d.content, "\r"))
    wf{file} = projdir + "/crlf.bas"
    write(wf, "print 9\r\n")
    cp = studio.checkpoint_documents(app)
    app = cp.app
    for each x in app.dm.docs
      if x.display_name = "crlf.bas" then
        print "  changed on disk and reloaded: " + string(x.content = "print 9\n") + ", eol " + x.eol
      end if
    end for
  end if

  if mode = "lesson" then
    lesson_src = read_file_text(env("GBASIC_STUDIO_SHARE") + "/samples/08_lesson.gbas")
    lf{file} = projdir + "/lesson.bas"
    write(lf, lesson_src)

    banner("the markers, read: three exercises and where each one's note goes")
    l = studio_lesson.parse(lesson_src)
    print "  problems: " + count(l.problems) + ", has solutions: " + string(l.has_solutions)
    for each x in l.exercises
      ps = 0
      for each c in x.checks
        if c.private then
          ps = ps + 1
        end if
      end for
      print "  " + x.id + " \"" + x.title + "\" line " + x.line + ": solution " + x.solution.first + "-" + x.solution.last + ", starter " + x.starter.first + "-" + x.starter.last + ", " + count(x.checks) + " check region(s), " + ps + " private, hints " + count(x.hints) + ", tutor notes " + count(x.tutors) + ", note at " + x.end_line
    end for
    print "  in the prose view: " + studio_lesson.prose_line("@exercise mean \"The mean\"") + " | " + studio_lesson.prose_line("@hint Add them up.") + " | " + studio_lesson.prose_line("@tutor Ask first.")
    print "  an ordinary line is left alone: " + string(studio_lesson.prose_line("@ alone") = nothing) + " " + string(studio_lesson.prose_line("plain") = nothing)

    banner("what is wrong with a lesson is said by line")
    bad = []
    bad = append(bad, "'' @exercise a\n' @solution\nx = 1\n")
    bad = append(bad, "' @end\n")
    bad = append(bad, "'' @exercise a\n' @starter\nfunction f()\n' @end\n' @solution\nx = 1\n' @end\n' @check\nprint x = 1\n' @end\n")
    bad = append(bad, "'' @exercise a\n' @check\nprint x = 1 ' a remark\n' @end\n")
    bad = append(bad, "'' @exercise a\n' @check\nx = 1\n' @end\n")
    bad = append(bad, "'' @exercise a\n' @check\nprint 1 = 1\n' @end\n'' @exercise a\n' @check\nprint 1 = 1\n' @end\n")
    bad = append(bad, "'' @exercise Mean!\n' @check\nprint 1 = 1\n' @end\n")
    bad = append(bad, "'' @exercise a\n' @check\nprint 1 = 1\n' @solution\n' @end\n")
    bad = append(bad, "' @solution\n' @end\n")
    bad = append(bad, "'' @exercise a\n' @check public\nprint 1 = 1\n' @end\n' @answer\n")
    bad = append(bad, "'' @exercise a\n")
    bad = append(bad, "'' @exercise a\n' @starter\n' x = 1\n' @end\n' @check\nprint 1 = 1\n' @end\n")
    for each b in bad
      for each p in studio_lesson.parse(b).problems
        print "  line " + p.line + ": " + p.message
      end for
      print "  --"
    end for

    banner("the student edition: solutions replaced by starters, private checks gone")
    ed = studio_lesson.student_text(lesson_src, l, "lesson.bas")
    print "  lines: " + count(split(lesson_src, "\n")) + " -> " + count(split(ed, "\n"))
    print "  first line: " + split(ed, "\n")[0]
    print "  solution lines left: " + string(contains(ed, "total / count(xs)")) + ", private checks left: " + string(contains(ed, "@check private")) + string(contains(ed, "= mean(commute)"))
    print "  leaks found in it: " + json_encode(studio_lesson.leaks(lesson_src, l, ed))
    print "  and in the instructor's own text, which is all solution: " + json_encode(studio_lesson.leaks(lesson_src, l, lesson_src))
    i = 0
    for each el in split(ed, "\n")
      i = i + 1
      if i >= 26 and i <= 46 then
        print "  | " + el
      end if
    end for

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "lesson.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id

    banner("Check Lesson on the instructor's file")
    r = studio_ui.check_lesson(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    for each e in studio_ui.lesson_plan(app).entries
      print "  " + e.id + " at line " + e.line + " (" + e.title + "): " + e.note
    end for
    print "  as blocks: " + json_encode(studio_ui.lesson_items(studio_ui.lesson_plan(app))[0])

    banner("an edit makes the notes stale, and they go")
    app = studio.edit_document(app, id, studio_docs.active_doc(app.dm).content + "\n")
    print "  notes: " + count(studio_ui.lesson_plan(app).entries)
    app = studio.edit_document(app, id, lesson_src)

    banner("what the notes say when the lesson itself is wrong")
    wrong = replace(lesson_src, "    return total / count(xs)", "    return total / (count(xs) + 1)")
    wrong = replace(wrong, "' function middle(xs)\n'     return 0", "' function middle(xs)\n'     return median(xs)")
    app = studio.edit_document(app, id, wrong)
    r = studio_ui.check_lesson(app)
    app = r.app
    print "  a wrong solution, and a starter that is the answer:"
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    for each e in studio_ui.lesson_plan(app).entries
      print "  " + e.id + ": " + e.note
    end for
    crash = replace(lesson_src, "' function spread(xs)\n'     return 0", "' function spread(xs)\n'     return 1 / 0")
    app = studio.edit_document(app, id, crash)
    r = studio_ui.check_lesson(app)
    app = r.app
    print "  a starter that divides by zero -- and the summary at the end calls it, so every run of the edition stops there:"
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    for each e in studio_ui.lesson_plan(app).entries
      print "  " + e.id + ": " + e.note
    end for
    app = studio.edit_document(app, id, lesson_src)

    banner("Export Student Edition, and the student's side of Check Lesson")
    r = studio_ui.export_student(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  active: " + shown(app)
    print "  the file is the edition decided above: " + string(read_file_text(projdir + "/lesson.student.bas") = ed)
    r = studio_ui.check_lesson(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    for each e in studio_ui.lesson_plan(app).entries
      print "  " + e.id + ": " + e.note
    end for
    sid = studio_docs.active_doc(app.dm).id
    stext = studio_docs.active_doc(app.dm).content
    stext = replace(stext, "function average(xs)\n    return 0", "function average(xs)\n    return sum(xs) / count(xs)")
    stext = replace(stext, "function middle(xs)\n    return 0", "function middle(xs)\n    return sort(xs)[1]")
    app = studio.edit_document(app, sid, stext)
    r = studio_ui.check_lesson(app)
    app = r.app
    print "  two written, one wrongly: " + studio_ui.action_notice(r.action, r.detail)
    for each e in studio_ui.lesson_plan(app).entries
      print "  " + e.id + ": " + e.note
    end for
    r = studio_ui.export_student(app)
    app = r.app
    print "  Export Student Edition on it: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)

    banner("refusals")
    app = back_to(app, "lesson.bas")
    r = studio_ui.export_student(app)
    app = r.app
    print "  over the student's edited copy, open: " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  the file on disk is as it was: " + string(read_file_text(projdir + "/lesson.student.bas") = ed) + "; their unsaved work is still in the tab: " + string(contains(stext, "sum(xs) / count(xs)"))
    nf{file} = projdir + "/notes.bas"
    write(nf, "print 1\n")
    nl{file} = projdir + "/notes.student.bas"
    write(nl, "' mine\n")
    app = open_and_lesson(app, "notes.bas")
    pf{file} = projdir + "/broken.bas"
    write(pf, "'' @exercise a\n' @check\nprint 1 = 1\n")
    app = open_and_lesson(app, "broken.bas")
    sf{file} = projdir + "/syntax.bas"
    write(sf, "'' @exercise a\n' @starter\n' function f(\n' @end\n' @solution\nfunction f()\n  return 1\nend function\n' @end\n' @check\nprint f() = 1\n' @end\n")
    app = open_and_lesson(app, "syntax.bas")
    of{file} = projdir + "/own.bas"
    write(of, "'' @exercise a\n' @solution\nfunction f()\n  return 1\nend function\n' @end\n' @check\nprint f() = 1\n' @end\n")
    ow{file} = projdir + "/own.student.bas"
    write(ow, "' mine\n")
    app = open_and_lesson(app, "own.bas")
    print "  own.student.bas untouched: " + string(read_file_text(projdir + "/own.student.bas") = "' mine\n")
    app = open_and_lesson(app, "own.student.bas")
    print "  student path of a.b.bas: " + studio_ui._leaf(studio_ui.student_path("/x/a.b.bas"))
    print "  student path of stats.gbas: " + studio_ui._leaf(studio_ui.student_path("/x/stats.gbas")) + ", of old.gb: " + studio_ui._leaf(studio_ui.student_path("/x/old.gb"))
  end if

  if mode = "measured" then
    nf{file} = projdir + "/nb.bas"
    write(nf, "\n\n' Doubling, measured.\nfunction twice(x)\n  return x * 2\nend function\n\nprint \"twice 21 is \" + twice(21)\nprint \"trailing   \"\nprint \"\"\nprint \"done\"\n\n\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "nb.bas"))
    app = r.app

    banner("a whole file, run twice alone, written as one measured block")
    r = studio_ui.export_measured(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    for each ml in split(read_file_text(projdir + "/nb.measured.md"), "\n")
      print "  | " + ml
    end for
    print "  the block is the active tab: " + shown(app)
    app = back_to(app, "nb.bas")
    r = studio_ui.export_measured(app)
    app = r.app
    print "  again, over its own export: " + r.action + ", active: " + shown(app)

    banner("stderr too: the lines are listed, not their order")
    ff{file} = projdir + "/fails.bas"
    write(ff, "print \"before\"\ny = 1 / 0\nprint \"never\"\n")
    app = open_and_measure(app, projdir, "fails.bas")

    banner("run alone: a library beside it, or on Studio's own path, is not found")
    hf{file} = projdir + "/helper.bas"
    write(hf, "library helper\n  function hi()\n    return \"hi\"\n  end function\nend library\n")
    lf{file} = projdir + "/loads.bas"
    write(lf, "load studio_model\nprint \"loaded\"\n")
    app = open_and_measure(app, projdir, "loads.bas")
    sf{file} = projdir + "/sibling.bas"
    write(sf, "load helper from \"helper.bas\"\nprint helper.hi()\n")
    app = open_and_measure(app, projdir, "sibling.bas")

    banner("refusals")
    uf{file} = projdir + "/clock.bas"
    write(uf, "print monotonic()\n")
    app = open_and_measure(app, projdir, "clock.bas")
    af{file} = projdir + "/asks.bas"
    write(af, "name = input()\nprint \"got [\" + name + \"]\"\n")
    app = open_and_measure(app, projdir, "asks.bas")
    tf{file} = projdir + "/tab.bas"
    write(tf, "print \"a\\tb\"\n")
    app = open_and_measure(app, projdir, "tab.bas")
    cf{file} = projdir + "/clash.bas"
    write(cf, "print 1\n```\n")
    app = open_and_measure(app, projdir, "clash.bas")
    of{file} = projdir + "/oclash.bas"
    write(of, "print \"--- exit 0\"\n")
    app = open_and_measure(app, projdir, "oclash.bas")
    ef{file} = projdir + "/empty.bas"
    write(ef, "\n\n")
    app = open_and_measure(app, projdir, "empty.bas")
    mf{file} = projdir + "/notes.bas"
    write(mf, "print 1\n")
    hm{file} = projdir + "/notes.measured.md"
    write(hm, "# mine\n")
    app = open_and_measure(app, projdir, "notes.bas")
    print "  notes.measured.md untouched: " + string(read_file_text(projdir + "/notes.measured.md") = "# mine\n")
    app = open_and_measure(app, projdir, "notes.measured.md")
    print "  measured path of a.b.bas: " + studio_ui._leaf(studio_ui.measured_path("/x/a.b.bas"))
  end if

  if mode = "inline" then
    nf{file} = projdir + "/nb.bas"
    write(nf, "function twice(x)\n  return x * 2\nend function\n\nprint \"twice 21 is \" + twice(21)\nprint \"second line\"\nrows = []\nrows = append(rows, { id: 1, name: \"a\" })\nrows = append(rows, { id: 2, name: \"b\" })\n\nfunction half(x)\n  return x / 2\nend function\n\ny = 1 / 0\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "nb.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("nothing has run: no blocks")
    p = studio_ui.inline_plan(app)
    app = p.app
    print "entries: " + count(p.entries) + "   shown: " + string(studio_ui.shows_inline(app))

    banner("run every section, then the plan: one entry per section with a result")
    for each l in [0, 4, 10, 14]
      r = studio_ui.sync_cursor(app, id, l, 0)
      app = r.app
      r = studio_ui.run_section(app, l, 0)
      app = drive(r.app)
    end for
    p = studio_ui.inline_plan(app)
    app = p.app
    for each e in p.entries
      print "  " + e.id + " under line " + e.line + "  standing=" + e.standing
    end for
    sig1 = studio_ui.inline_signature(p)

    banner("the blocks: printed output and errors as text, a table as a table")
    print "  (a function that printed nothing gets no block)"
    it = studio_ui.inline_items(app, p)
    app = it.app
    for each b in it.items
      print "  " + b.id + " @" + b.line + " " + b.kind + "  [" + b.title + "]"
      if b.kind = "text" then
        for each cl in split(b.content, "\n")
          print "    | " + cl
        end for
      else
        names = []
        for each c in b.content.columns
          names = append(names, c.name)
        end for
        print "    columns " + join(names, ",") + ", " + count(b.content.rows) + " rows"
      end if
    end for

    banner("asking again with nothing changed: the same signature")
    p = studio_ui.inline_plan(app)
    app = p.app
    print "  same: " + string(studio_ui.inline_signature(p) = sig1)

    banner("the collapse control folds a block, and only that one")
    r = studio_ui.block_event(app, { id: "res-sec-2", action: "collapse", target: unknown })
    app = r.app
    print "  " + r.action + " " + r.detail
    r = studio_ui.block_event(app, { id: "res-sec-2", action: "click", target: unknown })
    app = r.app
    print "  a click on the body: " + r.action
    r = studio_ui.block_event(app, { id: "res-sec-2-rows", action: "collapse", target: unknown })
    app = r.app
    print "  " + r.action + " " + r.detail
    p = studio_ui.inline_plan(app)
    app = p.app
    print "  folded: " + join(p.folded, ", ")
    it = studio_ui.inline_items(app, p)
    app = it.app
    for each b in it.items
      print "  " + b.id + " collapsed=" + string(b.collapsed)
    end for
    print "  signature moved: " + string(studio_ui.inline_signature(p) != sig1)
    r = studio_ui.block_event(app, { id: "res-sec-2-rows", action: "collapse", target: unknown })
    app = r.app
    r = studio_ui.block_event(app, { id: "res-sec-2", action: "collapse", target: unknown })
    app = r.app
    print "  " + r.action + " " + r.detail

    banner("editing a section marks its block stale, and a line typed above moves them all")
    app = studio.edit_document(app, id, "' a heading\nfunction twice(x)\n  return x * 2\nend function\n\nprint \"twice 21 is \" + twice(21)\nprint \"second line, edited\"\nrows = []\nrows = append(rows, { id: 1, name: \"a\" })\nrows = append(rows, { id: 2, name: \"b\" })\n\nfunction half(x)\n  return x / 2\nend function\n\ny = 1 / 0\n")
    p = studio_ui.inline_plan(app)
    app = p.app
    for each e in p.entries
      print "  " + e.id + " under line " + e.line + "  standing=" + e.standing
    end for
    it = studio_ui.inline_items(app, p)
    app = it.app
    for each b in it.items
      print "  " + b.id + "  [" + b.title + "]"
    end for

    banner("a long output is cut at the cap, and says where the rest is")
    print "  cap " + studio_ui.inline_line_cap()
    long = []
    n = 0
    while n < 205
      long = append(long, "l" + n)
      n = n + 1
    end while
    cut = split(studio_ui._cap_lines(join(long, "\n") + "\n"), "\n")
    print "  " + count(cut) + " lines, last: " + cut[count(cut) - 1]

    banner("the setting turns it off, and on")
    r = studio_ui.toggle_inline(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    p = studio_ui.inline_plan(app)
    app = p.app
    print "  entries: " + count(p.entries) + ", menu checked: " + string(studio_ui.menu_checked(app, "show-inline"))
    r = studio_ui.toggle_inline(app)
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    app.model.settings.show_results_inline = "yes"
    print "  a hand-edited \"yes\" reads as: " + string(studio_ui.shows_inline(app))
  end if

  ' ---- cursor: the panes follow the caret, not the last run ----------------
  if mode = "cursor" then
    cf{file} = projdir + "/three.bas"
    write(cf, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nprint add(2, 3)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "three.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("which section each caret position is in (editor 0-based lines)")
    l = 0
    while l < 8
      r = studio_ui.sync_cursor(app, id, l, 0)
      app = r.app
      print "  line " + l + " -> " + r.detail + "   | " + studio_ui.section_label(app)
      l = l + 1
    end while

    ' STU-5: what the editor draws. Lines are the editor's own 0-based ones.
    banner("gutter marks, and the extent of the section at the caret")
    m = studio_ui.section_marks(app)
    app = m.app
    print "marks at lines " + numlist(m.lines) + " (revision " + m.revision + ")"
    l = 0
    while l < 7
      r = studio_ui.sync_cursor(app, id, l, 0)
      app = r.app
      cr = studio_ui.current_range(app)
      app = cr.app
      print "  caret " + l + " -> highlight " + cr.start0 + ".." + cr.end0
      l = l + 1
    end while
    ' An edit moves the revision, so the marks are redrawn — and only then.
    app = studio.edit_document(app, id, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nnewvar = 1\nprint add(2, 3)\n")
    m2 = studio_ui.section_marks(app)
    app = m2.app
    print "after an edit: marks at " + numlist(m2.lines) + " (revision " + m2.revision + ")"
    app = studio.edit_document(app, id, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nprint add(2, 3)\n")

    banner("nothing has run, so every section says so")
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    print studio_ui.results_body(app)

    ' Put the caret where the run is going to happen, which is what pressing Run
    ' in the window means — Run reads the caret and does not move it.
    banner("run the LAST section, with the caret in it")
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)

    banner("the caret has not moved, so the pane shows that section's result")
    print studio_ui.results_body(app)

    banner("move the caret up to the first section — the pane follows")
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    print studio_ui.results_body(app)

    ' STU-5: the OUTPUT panes are per-section too. The caret is on a section that
    ' has never run, so they say so rather than showing the other section's output.
    banner("and so does the output")
    print "prefix=<" + studio_ui.prefix_body(app) + ">"
    print "target=<" + studio_ui.target_body(app) + ">"
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    print "-- back on the section that ran --"
    print "prefix=<" + studio_ui.prefix_body(app) + ">"
    print "target=<" + studio_ui.target_body(app) + ">"
    print "errors=<" + studio_ui.error_body(app) + ">"

    ' Editing the section a result describes must show up as a mark, and that
    ' means the pane's section model has to be re-derived from the new text.
    banner("edit the run section; its id survives but its fingerprint does not")
    app = studio.edit_document(app, id, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nprint add(2, 4)\n")
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    print studio_ui.results_body(app)

    ' STU-5 §10.3: a result from an EARLIER session is cold — real, readable, and
    ' backed by no live state. Reopening the home is what makes it so.
    banner("standing, in the session that ran it")
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    st = studio_ui.run_standing(app)
    app = st.app
    print "standing=" + st.standing + " | " + studio_ui.standing_line(app)
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    st = studio_ui.run_standing(app)
    app = st.app
    print "a section that never ran: " + st.standing + " | " + studio_ui.standing_line(app)

    banner("reopened in a new session — the same result, now cold")
    ' Closing writes the home; relaunching is a genuinely new session with no
    ' live run in it, which is what makes the stored result cold rather than warm.
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    persist_result = studio.persist(app)
    again = studio.launch(home)
    ad = studio_docs.active_doc(again.dm)
    rr = studio_ui.sync_cursor(again, ad.id, 6, 0)
    again = rr.app
    st = studio_ui.run_standing(again)
    again = st.app
    print "standing=" + st.standing + " | " + studio_ui.standing_line(again)
    print "the result is still there:"
    print studio_ui.results_body(again)

    ' A caret in a document with nothing runnable in it at all.
    banner("an empty document")
    ef{file} = projdir + "/empty.bas"
    write(ef, "")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "empty.bas"))
    app = r.app
    print studio_ui.section_label(app)
    print studio_ui.results_body(app)
  end if

  ' ---- runerr: a section that fails, and what the window says about it -----
  ' The failure a user actually hits: the program parses, runs, and raises. The
  ' diagnostic arrives as structured JSON on the child's stderr and is parsed OUT
  ' of it, so the raw capture is EMPTY — a pane showing only stderr reported
  ' "(none)" about a run that had just failed.
  if mode = "runerr" then
    ef{file} = projdir + "/bad.bas"
    write(ef, "print \"Hello\"\n\nx = 0\nwhile x < 3\n  print \"Counting \" + X\n  x = x + 1\nend while\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "bad.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id
    r = studio_ui.sync_cursor(app, id, 4, 0)
    app = r.app
    r = studio_ui.run_section(app, 4, 0)
    app = r.app
    app = drive(app)
    print "strip:   " + studio_ui.run_line(studio_ui.exec_session(app))
    print "target:  <" + studio_ui.target_body(app) + ">"
    print "errors:  <" + studio_ui.error_body(app) + ">"
    print "results:"
    print studio_ui.results_body(app)
  end if

  ' ---- anchors: section identity must survive closing a tab ----------------
  ' STU-3 exists so that a result recorded against sec-4 still means sec-4 after
  ' the source is edited. It does that by RE-MATCHING sections across edits, so
  ' the ids stop being in file order — which is the whole point.
  '
  ' But the persisted anchors were keyed by the document's minted id (doc-N),
  ' and closing a tab throws that id away: reopening the same file mints doc-N+1,
  ' finds no anchors under it, and derives a fresh state numbered in file order.
  ' The ids then land on DIFFERENT sections than the ones the results were filed
  ' against, so the results pane confidently shows you another function's
  ' history. That is worse than losing them.
  '
  ' Anchors are keyed by PATH now, which a close does not change.
  if mode = "anchors" then
    af{file} = projdir + "/anchors.bas"
    write(af, "function one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "anchors.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    vw = studio_ui.view_for(app)
    app = vw.app
    print "opened     : " + secids(vw.st)

    banner("two edits, each inserting a function above the others")
    ' Ids advance as sections are re-matched; after this they are deliberately
    ' NOT in file order, which is what makes the bug visible.
    app = studio.edit_document(app, id, "function zero()\n  return 0\nend function\n\nfunction one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    vw = studio_ui.view_for(app)
    app = vw.app
    print "after edit : " + secids(vw.st)
    app = studio.edit_document(app, id, "function minus()\n  return -1\nend function\n\nfunction zero()\n  return 0\nend function\n\nfunction one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    vw = studio_ui.view_for(app)
    app = vw.app
    print "after edit : " + secids(vw.st)
    before = secids(vw.st)
    sv = studio_ui.save_active(app, "")
    app = sv.app

    banner("close the tab and open the same file again")
    cl = studio_ui.close_active(app, true)
    app = cl.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "anchors.bas"))
    app = r.app
    vw = studio_ui.view_for(app)
    app = vw.app
    print "reopened   : " + secids(vw.st)
    print "identical to before the close=" + (secids(vw.st) = before)
  end if

  ' ---- projfile: the project's own file, which Studio never writes uninvited -
  '
  ' `.gstudio.json` is the opposite of the per-project state store: declared,
  ' small, hand-edited, committed, and IN the project directory. The asserted
  ' properties are the ones that make it acceptable to put a file there at all:
  '   - nothing creates it but the one action that says it will
  '   - the browser SHOWS it afterwards, alone among dotfiles
  '   - it gives the project a stable id, and the anchors filed under the old
  '     path key come with it rather than being silently renumbered
  '   - the ignore list takes effect, by name, at any depth
  if mode = "projfile" then
    ' The clock seam, so a minted id has a shape a golden can hold.
    app["clock_fixed"] = 1758600000

    banner("nothing there, and nothing put it there")
    print "spec: " + studio_projfile.summary(studio_projfile.read_spec(projdir))
    rows = studio_ui.nav_rows(app)
    print "browser sees it=" + (row_index(rows, "file", ".gstudio.json") >= 0)

    banner("open a file and give it sections, filed under the PATH key")
    pf{file} = projdir + "/work.bas"
    write(pf, "function one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "work.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    vw = studio_ui.view_for(app)
    app = vw.app
    ' Re-match the ids out of file order, which is what makes a renumbering
    ' visible rather than harmless.
    app = studio.edit_document(app, id, "function zero()\n  return 0\nend function\n\nfunction one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    vw = studio_ui.view_for(app)
    app = vw.app
    print "sections   : " + secids(vw.st)
    before = secids(vw.st)
    sv = studio_ui.save_active(app, "")
    app = sv.app
    ps = studio_ui.project_state(app)
    app = ps.app
    pst = ps.state
    pst.sections = studio_sections.persist_into(pst.sections, vw.st)
    app = studio_ui.set_project_state(app, pst)
    print "state docs=" + count(pst.sections)

    banner("Project File")
    r = studio_ui.add_project_file(app, "")
    app = act("Project File", r)
    print "   " + studio_ui.action_notice(r.action, safe_detail(r.detail))
    spec = studio_projfile.read_spec(projdir)
    print "spec: " + studio_projfile.summary(spec)

    banner("the one dotfile the browser shows")
    rows = studio_ui.nav_rows(app)
    print "browser sees it=" + (row_index(rows, "file", ".gstudio.json") >= 0)
    print "browser sees .hidden=" + (row_index(rows, "file", ".hidden") >= 0)

    banner("the key moved, and the anchors moved with it")
    oldk = studio_projects.key_for(projdir, "")
    newk = studio_projects.key_for(projdir, spec.id)
    print "key changed=" + (oldk != newk)
    ' A fresh app, reading from disk: the in-memory cache cannot be what is
    ' answering here.
    app2 = studio.launch(home)
    ws2 = app2.model.workspace
    carried = studio_projects.open(home, newk)
    print "carried: " + studio_projects.summary(carried)
    ' By PATH, which is what studio_ui.doc_key answers and what the anchors
    ' were filed under — the key INSIDE the state, unchanged by any of this.
    ' Only the file the state lives in moved.
    st2 = studio_sections.restore_from(carried.sections, projdir + "/work.bas")
    st2 = studio_sections.refresh(st2, read_file_text(projdir + "/work.bas"))
    print "restored   : " + secids(st2)
    print "identical to before the file=" + (secids(st2) = before)

    banner("asking twice does not rewrite it")
    r = studio_ui.add_project_file(app, "")
    app = act("Project File again", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)

    banner("the ignore list, by name, at any depth")
    ig{file} = projdir + "/.gstudio.json"
    write(ig, "{\"schema_version\":1,\"id\":\"" + spec.id + "\",\"name\":\"Alpha\",\"ignore\":[\"docs\",\"*.md\"]}")
    rows = studio_ui.nav_rows(app)
    print "docs hidden=" + (row_index(rows, "dir", "docs") < 0)
    print "README.md hidden=" + (row_index(rows, "file", "README.md") < 0)
    print "main.bas still shown=" + (row_index(rows, "file", "main.bas") >= 0)

    banner("a file that is not JSON at all")
    write(ig, "this is not json")
    print "spec: " + studio_projfile.summary(studio_projfile.read_spec(projdir))
    rows = studio_ui.nav_rows(app)
    print "browser recovers, rows=" + (count(rows) > 3)
    r = studio_ui.add_project_file(app, "")
    app = act("Project File over the broken one", r)
  end if

  ' ---- projpin: the one thing in .gstudio.json that changes what a run DOES -
  '
  ' A pinned interpreter is the reason the project file travels: a project that
  ' needs a particular gBASIC gets it on whoever's machine, rather than
  ' whatever their shell exported. The assertion has to be that the pin CHOSE
  ' what ran, not merely that something ran, so the pin points at a stand-in
  ' that records itself and then hands over to the real interpreter.
  if mode = "projpin" then
    real = env("GBASIC")
    stub = home + "/pinned.sh"
    marker = home + "/pin-marker"
    sf{file} = stub
    write(sf, "#!/bin/sh\nprintf 'ran\\n' >> " + quote(marker) + "\nexec " + quote(real) + " \"$@\"\n")
    ch = process.run({ command: "chmod", args: ["+x", stub] })

    ' It LOADS something. A program that needs no library would run identically
    ' whatever GBASIC_PATH said, so the library-path half of the pin would have
    ' nothing to prove.
    rf{file} = projdir + "/pinned.bas"
    write(rf, "load dates\n\nprint \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nsum = add(2, 3)\nprint sum\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "pinned.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("no pin: the ambient interpreter, and nothing recorded")
    r = studio_ui.sync_cursor(app, id, 8, 0)
    app = r.app
    r = studio_ui.run_section(app, 8, 0)
    app = r.app
    app = drive(app)
    mk{file} = marker
    print "the stand-in ran=" + exists(mk)

    banner("pinned: the same run, through the stand-in")
    gf{file} = projdir + "/.gstudio.json"
    write(gf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"interpreter\":" + quote(stub) + "}")
    print "spec: " + studio_projfile.summary(studio_projfile.read_spec(projdir))
    r = studio_ui.run_section(app, 8, 0)
    app = r.app
    app = drive(app)
    print "the stand-in ran=" + exists(mk)

    banner("a pinned library path is the path the child actually sees")
    ' Proof that `gbasic_path` REACHES the child and REPLACES what Studio's own
    ' launcher exported, by asking the child: the section prints its own
    ' GBASIC_PATH. Asserting a FAILED load instead would have proved nothing —
    ' measured, gBASIC finds its stdlib with GBASIC_PATH pointed at an empty
    ' directory, so a program that merely loads something runs either way.
    ef{file} = projdir + "/envy.bas"
    write(ef, "print \"one\"\n\nfunction f()\n  return 1\nend function\n\nprint env(\"GBASIC_PATH\")\n")
    write(gf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"gbasic_path\":\"/pinned/libs\"}")
    print "spec: " + studio_projfile.summary(studio_projfile.read_spec(projdir))
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "envy.bas"))
    app = r.app
    id2 = studio_docs.active_doc(app.dm).id
    r = studio_ui.sync_cursor(app, id2, 6, 0)
    app = r.app
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)
    print "the child saw=<" + studio_ui.target_body(app) + ">"
  end if

  ' ---- newproj2: New Project with the questions asked ----------------------
  '
  ' The window collects an options record; `project_plan` says what that record
  ' MEANS, as the exact list of files; `create_project` carries it out. The
  ' whole of "what does ticking that box do" is therefore assertable with no
  ' widget in sight, which is the point of the split.
  '
  ' Every default is the minimal one. main.bas is on because an empty project
  ' dead-ends — no rows to click. The project file is OFF: Studio writing
  ' `.gstudio.json` by default would be the exact behaviour that file exists to
  ' avoid, and a box you had to untick is not consent.
  if mode = "newproj2" then
    app["clock_fixed"] = 1758600000
    where = projdir + "/made"
    ' The boilerplate is DECLARED, in share/templates/, and rendered rather
    ' than written out in gBASIC -- so the registry is what `project_plan`
    ' takes, and a broken install refuses by name instead of writing a
    ' main.bas that is not the boilerplate.
    tpl = studio_ui.templates_for(app, "")

    banner("the defaults")
    o = studio_ui.default_options(app, home)
    o.location = where
    o.author = "A. Author"
    print "main=" + o.main + " projfile=" + o.projfile + " readme=" + o.readme + " git=" + o.git + " license=" + o.license
    plan = studio_ui.project_plan(o, 1758600000, tpl)
    print "plan: " + plan.reason + " files=" + planfiles(plan)

    banner("a name, and the directory is its slug")
    o.name = "My Thing"
    plan = studio_ui.project_plan(o, 1758600000, tpl)
    print "dir=" + leafof(plan.path) + " name=" + plan.name

    banner("everything on")
    o.projfile = true
    o.readme = true
    o.git = true
    o.license = "MIT"
    plan = studio_ui.project_plan(o, 1758600000, tpl)
    print "plan: " + plan.reason + " files=" + planfiles(plan) + " git=" + plan.git + " projfile=" + plan.projfile

    banner("refusals, none of which create anything")
    bad = studio_ui.default_options(app, home)
    bad.location = where
    bad.name = ""
    print "-> " + studio_ui.project_plan(bad, 1758600000, tpl).reason + ": " + studio_ui.action_notice("no-name", "")
    bad.name = "a/b"
    print "-> " + studio_ui.project_plan(bad, 1758600000, tpl).reason
    bad.name = "ok"
    bad.location = ""
    print "-> " + studio_ui.project_plan(bad, 1758600000, tpl).reason
    bad.location = where
    bad.license = "MIT"
    bad.author = ""
    r2 = studio_ui.project_plan(bad, 1758600000, tpl)
    print "-> " + r2.reason + ": " + studio_ui.action_notice(r2.reason, r2.detail)
    bad.license = "Nonesuch"
    bad.author = "A. Author"
    r2 = studio_ui.project_plan(bad, 1758600000, tpl)
    print "-> " + r2.reason + ": " + studio_ui.action_notice(r2.reason, r2.detail)
    mk{file} = where
    print "nothing was created=" + (not exists(mk))

    banner("create it for real")
    r = studio_ui.create_project(app, o)
    app = act("Create", r)
    show(app)
    print "on disk: " + join(dirlist(where + "/my-thing"), " ")
    print "-- main.gbas --"
    print read_file_text(where + "/my-thing/main.gbas")
    print "-- README.md --"
    print read_file_text(where + "/my-thing/README.md")
    print "-- LICENSE, first three lines --"
    print head3(read_file_text(where + "/my-thing/LICENSE"))

    banner("the same name again lands on a directory that is there")
    r = studio_ui.create_project(app, o)
    app = act("Create again", r)

    banner("a licence copied verbatim carries no placeholder")
    o2 = studio_ui.default_options(app, home)
    o2.location = where
    o2.name = "Second"
    o2.author = ""
    o2.license = "Apache-2.0"
    r = studio_ui.create_project(app, o2)
    app = act("Create Apache", r)
    txt = read_file_text(where + "/second/LICENSE")
    print "has a placeholder=" + (find(txt, "[fullname]") != nothing)
    print "is the Apache licence=" + (find(txt, "Apache License") != nothing)
  end if


  ' ---- panes: the divider arithmetic, and what a bad stored value does -----
  if mode = "panes" then
    sess = studio_model.default_session()
    print "defaults: " + studio_model.pane_at(sess, "browser", -1) + " " + studio_model.pane_at(sess, "console", -1) + " " + studio_model.pane_at(sess, "right", -1)
    sess = studio_model.set_panes(sess, 340, 300, 700)
    print "set:      " + studio_model.pane_at(sess, "browser", -1) + " " + studio_model.pane_at(sess, "console", -1) + " " + studio_model.pane_at(sess, "right", -1)

    banner("a session written before panes existed")
    old = { schema_version: 1, window: { width: 10, height: 10, maximized: false } }
    print "browser falls back=" + studio_model.pane_at(old, "browser", 260)

    banner("and a file somebody edited")
    ' This is JSON in a user's home: a string where a number belongs, a key
    ' missing, a zero left behind by a truncated write. A divider read as any
    ' of those is a pane collapsed to its floor on startup with nothing saying
    ' why, so each one falls back to the built-in instead.
    bad = { schema_version: 1, panes: { browser: "wide", console: 0, right: 700 } }
    print "a string:  " + studio_model.pane_at(bad, "browser", 260)
    print "a zero:    " + studio_model.pane_at(bad, "console", 380)
    print "a number:  " + studio_model.pane_at(bad, "right", 620)
    print "missing:   " + studio_model.pane_at(bad, "nothere", 99)
    notrec = { schema_version: 1, panes: "no" }
    print "not even a record: " + studio_model.pane_at(notrec, "browser", 260)
  end if

  ' ---- context: what a right-click offers, and closing a project -----------
  '
  ' The menu's CONTENT is a function over the row model, so it is asserted here
  ' with no popover in sight. Every item maps onto a function the toolbar
  ' already calls — the menu is an adapter, not a second implementation — which
  ' matters most for Delete, where a second implementation would quietly undo
  ' the two-click rule on the same file.
  if mode = "settings" then
    banner("the settings the menu offers, and the one it deliberately does not")
    for each m in studio_ui.menus()
      if m.id = "settings" then
        for each a in m.items
          if a = "-" then
            print "  --"
          else
            print "  " + padto(a, 16) + studio_ui.menu_text(app, a)
          end if
        end for
      end if
    end for
    print "  recent_limit is offered: " + string(contains(studio_ui.menu_all(), "recent-limit"))

    banner("choosing a theme")
    for each t in ["dark", "dark", "system"]
      r = studio_ui.set_theme(app, t)
      app = r.app
      print "  set " + padto(t, 8) + "-> " + padto(r.action, 12) + studio_ui.action_notice(r.action, r.detail)
      print "      in force: " + studio_ui.theme_of(app) + "   menu: " + studio_ui.menu_text(app, "theme-" + studio_ui.theme_of(app))
    end for

    banner("a theme nobody defined is refused, and changes nothing")
    r = studio_ui.set_theme(app, "solarized")
    app = r.app
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    print "  still in force: " + studio_ui.theme_of(app)

    banner("a hand-edited file with rubbish in it READS as system")
    for each bad in ["", "DARK", "nonsense", "light"]
      app.model.settings.theme = bad
      print "  <" + bad + "> reads as " + studio_ui.theme_of(app)
    end for
    app.model.settings.theme = "dark"

    banner("and what the editor and the tint do with each of the two")
    for each t in ["system", "dark"]
      r = studio_ui.set_theme(app, t)
      app = r.app
      ' Under Qt "system" sets no sheet of Studio's own and builds a light
      ' editor -- Qt gives Studio no way to ask whether the desktop is dark --
      ' and "dark" is Studio's sheet with a dark editor.
      d = studio_style.qt_dark_for(studio_ui.theme_of(app))
      print "  " + padto(t, 8) + "dark=" + padto(string(d), 6) + "editor=" + studio_style.qt_source_theme(studio_ui.theme_of(app))
    end for

    banner("print is a FIGURE theme: not on the menu, honoured from the file, gray")
    r = studio_ui.set_theme(app, "print")
    print "  the menu's route: " + r.action
    app = r.app
    app.model.settings.theme = "print"
    print "  <print> reads as " + studio_ui.theme_of(app) + "   editor=" + studio_style.qt_source_theme("print") + "   dark=" + string(studio_style.qt_dark_for("print"))
    print "  editor built: " + studio_style.editor_theme(app) + " (theme not probed)"
    app["qt_print_theme_ok"] = false
    print "  editor built: " + studio_style.editor_theme(app) + " (probe refused it)"
    app["qt_print_theme_ok"] = true
    print "  editor built: " + studio_style.editor_theme(app) + " (probe took it)"
    app.model.settings.theme = "dark"
    print "  and under dark, probed: " + studio_style.editor_theme(app)
    ' The dark editor's own theme only where KSyntaxHighlighting will look:
    ' share/ on XDG_DATA_DIRS (what the launcher does), not a path without it,
    ' and never on Windows, where Qt does not read that variable.
    share = env("GBASIC_STUDIO_SHARE")
    print "  dark theme found with share/ on the path: " + string(studio_style.dark_editor_theme_on(share, "linux"))
    print "  ... with a path that lacks it: " + string(studio_style.dark_editor_theme_on("/nonexistent", "linux"))
    print "  ... on Windows: " + string(studio_style.dark_editor_theme_on(share, "windows"))
    app.model.settings.theme = "print"
    th = studio_style.qt_theme_for("print")
    print "  theme is the print one: " + string(th.bg = studio_style.print_palette().bg) + "   not the dark one: " + string(th.bg != studio_style.dark_bg())
    print "  system sets no theme: " + string(studio_style.qt_theme_for("system") = "")
    pal = studio_style.print_palette()
    grays = []
    for each k in ["bg", "base", "ctl", "hi", "fg", "faint", "line", "sel", "on_sel", "accent", "error"]
      c = pal[k]
      if mid(c, 1, 2) = mid(c, 3, 2) and mid(c, 3, 2) = mid(c, 5, 2) then
        grays = append(grays, k)
      else
        grays = append(grays, k + " IS NOT GRAY (" + c + ")")
      end if
    end for
    print "  gray: " + join(grays, ", ")
    app.model.settings.theme = "dark"

    banner("the editor's text size")
    print "  starts at " + studio_ui.zoom_label(studio_ui.editor_zoom(app)) + "   a 10pt editor is " + string(studio_style.qt_zoomed_size(10, studio_ui.editor_zoom(app))) + "pt"
    for each d in [1, 1, 1]
      r = studio_ui.zoom_by(app, d)
      app = r.app
      print "  bigger -> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail)
    end for
    for each d in [0 - 1, 0 - 1]
      r = studio_ui.zoom_by(app, d)
      app = r.app
      print "  smaller -> " + padto(r.action, 10) + studio_ui.action_notice(r.action, r.detail)
    end for
    r = studio_ui.zoom_reset(app)
    app = r.app
    print "  reset   -> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.zoom_reset(app)
    app = r.app
    print "  again   -> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail)

    banner("and it stops at both ends rather than running off")
    for each d in [1, 1, 1, 1, 1, 1, 1, 1]
      r = studio_ui.zoom_by(app, 1)
      app = r.app
    end for
    print "  top:    " + studio_ui.zoom_label(studio_ui.editor_zoom(app)) + "  " + studio_ui.action_notice(r.action, r.detail)
    for each d in [1, 1, 1, 1, 1, 1, 1, 1]
      r = studio_ui.zoom_by(app, 0 - 1)
      app = r.app
    end for
    print "  bottom: " + studio_ui.zoom_label(studio_ui.editor_zoom(app)) + "  " + studio_ui.action_notice(r.action, r.detail)

    banner("a hand-edited size is SNAPPED to the ladder, never used raw")
    for each bad in [1.07, 47, 0 - 3, 0.5]
      app.model.settings.editor_zoom = bad
      print "  " + padto(string(bad), 7) + "reads as " + studio_ui.zoom_label(studio_ui.editor_zoom(app))
    end for
    app.model.settings.editor_zoom = "big"
    print "  \"big\"  reads as " + studio_ui.zoom_label(studio_ui.editor_zoom(app))
    r = studio_ui.zoom_reset(app)
    app = r.app

    banner("the window's text size: its own setting on the same ladder")
    print "  starts at " + studio_ui.zoom_label(studio_ui.window_zoom(app)) + "   a 9pt window is " + string(studio_style.qt_zoomed_size(9, studio_ui.window_zoom(app))) + "pt"
    for each d in [1, 1, 0 - 1]
      r = studio_ui.window_zoom_by(app, d)
      app = r.app
      print "  " + padto(string(d), 3) + "-> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail) + "   (editor still " + studio_ui.zoom_label(studio_ui.editor_zoom(app)) + ")"
    end for
    print "  a 9pt window is now " + string(studio_style.qt_zoomed_size(9, studio_ui.window_zoom(app))) + "pt"
    for each d in [1, 1, 1, 1, 1, 1, 1]
      r = studio_ui.window_zoom_by(app, 1)
      app = r.app
    end for
    print "  top:   " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.window_zoom_reset(app)
    app = r.app
    print "  reset -> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.window_zoom_reset(app)
    app = r.app
    print "  again -> " + padto(r.action, 11) + studio_ui.action_notice(r.action, r.detail)
    app.model.settings.window_zoom = "huge"
    print "  \"huge\" reads as " + studio_ui.zoom_label(studio_ui.window_zoom(app))
    app.model.settings.window_zoom = 1.2
    print "  1.2    reads as " + studio_ui.zoom_label(studio_ui.window_zoom(app))

    banner("reopening the last session")
    print "  starts as: " + string(studio_ui.restores_session(app)) + "   menu: " + studio_ui.menu_text(app, "restore-session")
    for each i in [1, 2]
      r = studio_ui.toggle_restore(app)
      app = r.app
      print "  toggled -> " + padto(r.action, 14) + studio_ui.action_notice(r.action, r.detail)
      print "      menu: " + studio_ui.menu_text(app, "restore-session")
    end for

    banner("invisible characters")
    print "  starts as: " + string(studio_ui.shows_whitespace(app)) + "   menu: " + studio_ui.menu_text(app, "show-whitespace")
    for each i in [1, 2]
      r = studio_ui.toggle_whitespace(app)
      app = r.app
      print "  toggled -> " + padto(r.action, 16) + studio_ui.action_notice(r.action, r.detail)
      print "      menu: " + studio_ui.menu_text(app, "show-whitespace")
    end for
    for each bad in ["yes", 1]
      app.model.settings.show_whitespace = bad
      print "  " + padto(string(bad), 5) + "reads as " + string(studio_ui.shows_whitespace(app))
    end for
    app.model.settings.show_whitespace = false

    banner("both survive a save and a reload")
    r = studio_ui.set_theme(app, "dark")
    app = r.app
    r = studio_ui.toggle_restore(app)
    app = r.app
    r = studio_ui.zoom_by(app, 1)
    app = r.app
    r = studio_ui.toggle_whitespace(app)
    app = r.app
    saved = studio.shutdown(app)
    print "  written: " + join(saved, ", ")
    fresh = studio.startup(home)
    print "  theme after reload:   " + studio_ui.theme_of(fresh)
    print "  restore after reload: " + string(studio_ui.restores_session(fresh))
    print "  zoom after reload:    " + studio_ui.zoom_label(studio_ui.editor_zoom(fresh))
    print "  window text after reload: " + studio_ui.zoom_label(studio_ui.window_zoom(fresh))
    print "  invisibles after reload: " + string(studio_ui.shows_whitespace(fresh))
  end if

  if mode = "menus" then
    banner("the header menus")
    for each m in studio_ui.menus()
      print m.label + " (" + m.id + ")"
      for each a in m.items
        if a = "-" then
          print "  --"
        else
          print "  " + padto(a, 18) + studio_ui.menu_label(a)
        end if
      end for
    end for

    banner("every item has a label and a hint, and no two share a label")
    seen = []
    bad = 0
    for each a in studio_ui.menu_all()
      lb = studio_ui.menu_label(a)
      if lb = a then
        print "  UNLABELLED " + a
        bad = bad + 1
      end if
      if studio_ui.menu_hint(a) = "" then
        print "  NO HINT " + a
        bad = bad + 1
      end if
      if contains(seen, lb) then
        print "  DUPLICATE LABEL " + lb
        bad = bad + 1
      end if
      seen = append(seen, lb)
    end for
    print "items=" + string(count(studio_ui.menu_all())) + " problems=" + string(bad)

    banner("an item nobody declared")
    print "  unknown -> " + studio_ui.menu_label("no-such-item")
    print "  hint    -> [" + studio_ui.menu_hint("no-such-item") + "]"

    banner("what the menus say about themselves")
    print "  Save is not in a menu: " + string(contains(studio_ui.menu_all(), "save"))
    print "  every selection verb says so:"
    for each a in ["rename", "delete"]
      print "    " + studio_ui.menu_label(a)
    end for
    print "  and the two that used to read as something else:"
    for each a in ["reload", "close-tab"]
      print "    " + studio_ui.menu_label(a) + " — " + studio_ui.menu_hint(a)
    end for
  end if

  if mode = "context" then
    rows = studio_ui.nav_rows(app)
    banner("what each kind of row offers")
    print "info:    " + acts(rows, row_index(rows, "info", "ws"))
    print "project: " + acts(rows, row_index(rows, "project", "Alpha"))
    print "dir:     " + acts(rows, row_index(rows, "dir", "src"))
    print "file:    " + acts(rows, row_index(rows, "file", "main.bas"))
    print "off the end: " + acts(rows, 999)
    print "before the start: " + acts(rows, -1)

    banner("the labels")
    for each a in studio_ui.context_all()
      print "  " + a + " -> " + studio_ui.context_label(a)
    end for

    banner("right-click selects, it does not open")
    i = row_index(rows, "file", "main.bas")
    r = studio_ui.select_row(app, rows, i)
    app = act("select main.bas", r)
    print "tabs=" + count(app.dm.docs)

    banner("Close project refuses while something under it is unsaved")
    r = studio_ui.activate_row(app, rows, i)
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "print \"typed, never saved\"\n")
    r = studio_ui.close_project(app, "proj-1")
    app = act("Close project", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    print "still open=" + count(app.model.workspace.projects)

    banner("saved, and then it closes")
    sv = studio_ui.save_active(app, "")
    app = sv.app
    r = studio_ui.close_project(app, "proj-1")
    app = act("Close project", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    print "projects=" + count(app.model.workspace.projects)
    print "tabs=" + count(app.dm.docs)
    print "selection=[" + app.model.workspace.nav.selected_path + "]"
    r = studio_ui.close_project(app, "proj-1")
    app = act("Close it again", r)
  end if

  ' ---- workspaces: one file in two workspaces -------------------------------
  '
  ' Matthew's acceptance test (docs/ROADMAP.md, "Workspaces"): the same file
  ' open in two workspaces is ONE live buffer, so an unsaved edit made in one
  ' is there in the other, while each workspace remembers its OWN caret and
  ' scroll in that file. And all of it survives a save and a second launch.
  if mode = "workspaces" then
    main = projdir + "/main.bas"

    banner("the first workspace opens main.bas")
    o = studio.open_file(app, "proj-1", main)
    app = o.app
    id = o.id
    app = studio.set_document_cursor(app, id, 7, 3)
    app = studio.set_document_scroll(app, id, 5)
    wsline(app)

    banner("a second workspace, holding the same folder")
    app = studio.create_workspace(app, "Second")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "Alpha again", projdir)
    app = studio.set_workspace(app, ws)
    wsline(app)
    o = studio.open_file(app, "proj-1", main)
    app = o.app
    print "open main.bas: " + o.status + ", the same buffer=" + string(o.id = id)
    app = studio.set_document_cursor(app, id, 1, 9)
    app = studio.set_document_scroll(app, id, 0)
    app = studio.edit_document(app, id, "print \"edited in Second\"\n")
    wsline(app)
    print "   " + docline(app, id)

    banner("back to the first")
    app = studio.switch_workspace(app, "ws-1")
    wsline(app)
    print "   " + docline(app, id)

    banner("and to the second again")
    app = studio.switch_workspace(app, "ws-2")
    wsline(app)
    print "   " + docline(app, id)

    banner("saved, and launched again")
    saved = studio.persist(app)
    app = studio.launch(home)
    print "workspaces: " + wsnames(app)
    wsline(app)
    print "   " + docline(app, id)
    app = studio.switch_workspace(app, "ws-1")
    wsline(app)
    print "   " + docline(app, id)

    banner("closing the tab in one workspace leaves it open in the other")
    c = studio.close_document(app, id, "discard")
    app = c.app
    print "close in First: " + c.status
    wsline(app)
    app = studio.switch_workspace(app, "ws-2")
    wsline(app)
    print "   " + docline(app, id)
  end if

  ' ---- roots: several folders and a loose file in one workspace --------------
  '
  ' Matthew's browser test (docs/ROADMAP.md, "Workspaces"): two independent
  ' folders and one loose file; both folders expanded at once; a file opened
  ' from each; and selecting a folder moves Git's target while both editor
  ' tabs stay on show.
  if mode = "roots" then
    beta = projdir + "/../ui_roots_beta"
    persist.ensure_dir(beta + "/lib")
    uf{file} = beta + "/lib/util.bas"
    write(uf, "print \"util\"\n")
    nf{file} = beta + "/notes.md"
    write(nf, "# notes\n")
    loose = projdir + "/../ui_roots_loose.txt"
    lf{file} = loose
    write(lf, "a loose note\n")

    banner("Add Folder, Add File, and what Add File refuses")
    r = studio_ui.adopt_folder(app, beta)
    app = act("Add Folder", r)
    r = studio_ui.add_loose_file(app, loose)
    app = act("Add File", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.add_loose_file(app, beta)
    app = act("Add File on a folder", r)
    r = studio_ui.add_loose_file(app, projdir + "/nope.txt")
    app = act("Add File on nothing", r)
    show(app)

    banner("a folder expanded in EACH root, both at once")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = act("expand Alpha's src", r)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "lib"))
    app = act("expand beta's lib", r)
    show(app)

    banner("a file opened from each")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "a.bas"))
    app = act("open src/a.bas", r)
    print "git follows: " + studio_ui._leaf(studio_ui.git_root(app))
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "util.bas"))
    app = act("open lib/util.bas", r)
    print "git follows: " + studio_ui._leaf(studio_ui.git_root(app))
    print "tabs: " + tabnames(app) + "  active: " + leafof(studio_docs.active_doc(app.dm).path)

    banner("selecting a folder moves Git's target, and both tabs stay")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.select_row(app, rows, row_index(rows, "dir", "docs"))
    app = act("select Alpha's docs", r)
    print "git follows: " + studio_ui._leaf(studio_ui.git_root(app))
    print "tabs: " + tabnames(app) + "  active: " + leafof(studio_docs.active_doc(app.dm).path)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.select_row(app, rows, row_index(rows, "project", "ui_roots_beta"))
    app = act("select the beta root", r)
    print "git follows: " + studio_ui._leaf(studio_ui.git_root(app))
    print "tabs: " + tabnames(app) + "  active: " + leafof(studio_docs.active_doc(app.dm).path)
    print "the header acts on: " + studio_ui.root_in_focus(app)

    banner("activating a tab moves it back to that file's folder")
    for each d in app.dm.docs
      if d.display_name = "a.bas" then
        app = studio.set_active_document(app, d.id)
      end if
    end for
    print "git follows: " + studio_ui._leaf(studio_ui.git_root(app))
    print "the header acts on: " + studio_ui.root_in_focus(app)

    banner("the loose file: opened from its row, and taken out of the workspace")
    rows = studio_ui.nav_rows(app)
    li = row_index(rows, "file", "ui_roots_loose.txt")
    print "its menu: " + join(studio_ui.context_actions(rows, li), ", ")
    r = studio_ui.activate_row(app, rows, li)
    app = act("open it", r)
    print "git follows its folder=" + string(studio_ui.git_root(app) = studio_docs._dirname(studio_docs._canonical(loose)))
    r = studio_ui.remove_loose_file(app, studio_docs._canonical(loose))
    app = act("Remove from workspace", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    show(app)
  end if

  ' ---- nested: a project's src/ as a reference root elsewhere ---------------
  '
  ' Project identity must not depend on which workspace shows a file, nor on
  ' which of its folders that workspace holds: a file reached through a root
  ' that is only the project's src/ is still that project's -- its section
  ' ids, its branches, its overlays -- with no project file and with one.
  if mode = "nested" then
    calc = projdir + "/src/calc.bas"
    cf{file} = calc
    write(cf, "function one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")

    banner("the first workspace holds the whole project")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "calc.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    vw = studio_ui.view_for(app)
    app = vw.app
    ' An insertion above, so the ids are NOT in file order: a state derived
    ' afresh would number them 1, 2, 3 and could not pass for this one.
    app = studio.edit_document(app, id, "function zero()\n  return 0\nend function\n\nfunction one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    sv = studio_ui.save_active(app, "")
    app = sv.app
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows = studio_ui.branch_rows(app)
    app = brows.app
    r = studio_ui.activate_branch_row(app, brows.rows, count(brows.rows) - 1, "Experiment")
    app = r.app
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    b = studio_ui.begin_overlay(app)
    app = b.app
    r = studio_ui.save_overlay(app, "function two()\n  return 22\nend function")
    app = r.app
    print "overlay: " + r.action
    key1 = ""
    i1 = identity(app)
    app = i1.app
    key1 = i1.key

    banner("a second workspace holds only the project's src/")
    app = studio.create_workspace(app, "Reference")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "src only", projdir + "/src")
    app = studio.set_workspace(app, ws)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "calc.bas"))
    app = act("open calc.bas through that root", r)
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i2 = identity(app)
    app = i2.app
    print "the same project state=" + string(i2.key = key1)

    banner("and after a save and a second launch")
    saved = studio.persist(app)
    app = studio.launch(home)
    print "in front: " + app.model.workspace.name
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i3 = identity(app)
    app = i3.app
    print "the same project state=" + string(i3.key = key1)

    banner("with a .gstudio.json in the project, both roots agree again")
    app = studio.switch_workspace(app, "ws-1")
    app["clock_fixed"] = 1758600000
    r = studio_ui.add_project_file(app, "proj-1")
    app = act("Add Project File", r)
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i4 = identity(app)
    app = i4.app
    app = studio.switch_workspace(app, "ws-2")
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i5 = identity(app)
    app = i5.app
    print "the same project state in both=" + string(i4.key = i5.key)
  end if

  ' ---- asstwo: one conversation per workspace, replies out of order ----------
  '
  ' Matthew's acceptance test for the Assistant: a message sent in A, a
  ' switch to B while A's reply is pending, a message sent in B, and the
  ' replies released B first, then A (the stub backend waits for a release
  ' file per request). Each reply must land in the conversation that sent
  ' it, and each request must have run in the folder it was sent from -- the
  ' stub quotes the WHERE.txt it finds by a relative path. Then both
  ' transcripts come back on a relaunch.
  if mode = "asstwo" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    wa{file} = projdir + "/WHERE.txt"
    write(wa, "alpha\n")
    beta = projdir + "/../ui_asstwo_beta"
    persist.ensure_dir(beta)
    wb{file} = beta + "/WHERE.txt"
    write(wb, "beta\n")
    bf{file} = beta + "/b.bas"
    write(bf, "print 2\n")

    banner("A: a message sent, the reply pending")
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = act("Open Assistant", r)
    r = studio_ui.assistant_send(app, "hello from A")
    app = act("Send", r)
    rid_a = r.detail
    print "waiting in A: " + string(count(studio_assistant.pending(app, "ws-1")))

    banner("B, while A waits: a message sent there too")
    app = studio.create_workspace(app, "B")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    o = studio.open_file(app, "", beta + "/b.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    r = studio_ui.assistant_send(app, "hello from B")
    app = act("Send", r)
    rid_b = r.detail
    print "waiting: A " + string(count(studio_assistant.pending(app, "ws-1"))) + ", B " + string(count(studio_assistant.pending(app, "ws-2")))

    banner("B's reply released first")
    app = release_and_wait(app, gate, rid_b)
    print "waiting: A " + string(count(studio_assistant.pending(app, "ws-1"))) + ", B " + string(count(studio_assistant.pending(app, "ws-2")))
    show_conv(app, "ws-1")
    show_conv(app, "ws-2")

    banner("then A's, with B still in front")
    app = release_and_wait(app, gate, rid_a)
    print "in front: " + app.model.workspace.name
    show_conv(app, "ws-1")
    show_conv(app, "ws-2")

    banner("A's tab, back in A")
    app = studio.switch_workspace(app, "ws-1")
    v = studio_ui.assistant_view(app)
    app = v.app
    print "open=" + string(studio_ui.assistant_open(app)) + " front=" + string(studio_ui.assistant_front(app)) + " waiting=" + string(v.waiting)
    print replace(v.transcript, projdir, "<proj>")

    banner("the conversation continues: a second message in A carries A's history")
    r = studio_ui.assistant_send(app, "and again")
    app = act("Send", r)
    app = release_and_wait(app, gate, r.detail)
    show_conv(app, "ws-1")

    banner("and both after a save and a second launch")
    saved = studio.persist(app)
    app = studio.launch(home)
    print "in front: " + app.model.workspace.name + ", its Assistant tab open=" + string(studio_ui.assistant_open(app))
    show_conv(app, "ws-1")
    show_conv(app, "ws-2")

    banner("a message still waiting when Studio closes says so on the next launch")
    r = studio_ui.assistant_send(app, "left waiting")
    app = act("Send", r)
    saved = studio.persist(app)
    app = studio.launch(home)
    v = studio_ui.assistant_view(app)
    print qt_tail_lines(replace(v.transcript, projdir, "<proj>"), 2)
  end if

  ' ---- asttray: attachments wait in THEIR workspace's composer -------------
  '
  ' Matthew (2026-12-06): pending attachments are a workspace's, like its
  ' unsent text. A file attached in A; B sends a message -- which must carry
  ' no attachment -- and A's attachment is still waiting when A is back.
  if mode = "asttray" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    beta = projdir + "/../ui_asttray_beta"
    persist.ensure_dir(beta)

    banner("A: README.md attached, nothing sent")
    r = studio_ui.open_assistant(app)
    app = r.app
    r = studio_ui.attach_file(app, projdir + "/README.md")
    app = act("Attach", r)
    v = studio_ui.assistant_view(app)
    app = v.app
    print "A's composer carries " + string(v.attached) + " attachment(s)"

    banner("B: a message sent")
    app = studio.create_workspace(app, "B")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    r = studio_ui.open_assistant(app)
    app = r.app
    v = studio_ui.assistant_view(app)
    app = v.app
    print "B's composer carries " + string(v.attached) + " attachment(s)"
    r = studio_ui.assistant_send(app, "hello from B")
    app = act("Send", r)
    c = studio_assistant.conversation(app, "ws-2")
    app = c.app
    m = c.conv.messages[0]
    print "B's message attached " + string(count(m.attachments)) + "; README in what it sent: " + string(find(m.sent, "# readme") != nothing)
    app = release_and_wait(app, gate, r.detail)

    banner("back in A")
    app = studio.switch_workspace(app, "ws-1")
    v = studio_ui.assistant_view(app)
    app = v.app
    print "A's composer carries " + string(v.attached) + " attachment(s):"
    print replace(v.tray, projdir, "<proj>")
    r = studio_ui.assistant_send(app, "what is this?")
    app = act("Send", r)
    c = studio_assistant.conversation(app, "ws-1")
    app = c.app
    m = c.conv.messages[0]
    print "A's message attached " + string(count(m.attachments)) + "; README in what it sent: " + string(find(m.sent, "# readme") != nothing)
    app = release_and_wait(app, gate, r.detail)
    v = studio_ui.assistant_view(app)
    print "and A's composer is empty again: " + string(v.attached)
  end if

  ' ---- astcli: the Assistant on Claude Code, one CLI conversation per workspace -
  '
  ' The CLI is the stand-in (tests/drivers/stub_claude). Two workspaces in
  ' two folders, each asking; a switch while one is streaming; replies
  ' released out of order; a relaunch and a follow-up that must RESUME the
  ' same CLI conversation in the same folder -- with the active file now in
  ' another folder; then Let AI Sessions Connect off (no Studio tools), and
  ' an operation the CLI's own permissions deny.
  if mode = "astcli" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    wa{file} = projdir + "/WHERE.txt"
    write(wa, "alpha\n")
    beta = projdir + "/../ui_astcli_beta"
    persist.ensure_dir(beta)
    wb{file} = beta + "/WHERE.txt"
    write(wb, "beta\n")
    bf{file} = beta + "/b.bas"
    write(bf, "print 2\n")
    r = studio_ui.set_assistant_backend(app, "claude-code")
    app = act("Answer with Claude Code", r)
    r = studio_ui.toggle_ai_connect(app)
    app = act("Let AI Sessions Connect", r)

    banner("A asks; the reply streams and is held")
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    v = studio_ui.assistant_view(app)
    print scrub_sessions(app, scrub_paths(v.agent, projdir, beta))
    r = studio_ui.assistant_send(app, "report your workspace")
    app = act("Send", r)
    app = until_streamed(app, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 3)

    banner("B, while A is still answering: B asks too")
    app = studio.create_workspace(app, "B")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    o = studio.open_file(app, "", beta + "/b.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    r = studio_ui.assistant_send(app, "report your workspace from B")
    app = act("Send", r)
    r = studio_ui.assistant_send(app, "and another")
    app = act("Send again while B answers", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    app = until_streamed(app, "ws-2")
    v = studio_ui.assistant_view(app)
    print scrub_sessions(app, scrub_paths(v.agent, projdir, beta))
    print qt_tail_lines(v.transcript, 3)

    banner("A's reply released, with B in front; then B's")
    app = release_cli(app, gate, "ws-1")
    print "in front: " + app.model.workspace.name + "; still answering in B: " + string(count(studio_assistant.pending(app, "ws-2")))
    app = release_cli(app, gate, "ws-2")
    show_conv(app, "ws-1")
    show_conv(app, "ws-2")
    ca = studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code")
    cb = studio_assistant.session_of(studio_assistant.conversation(app, "ws-2").conv, "claude-code")
    print "two CLI conversations: " + string(ca.session != cb.session) + "; A's in " + leafof(ca.cwd) + ", B's in " + leafof(cb.cwd)

    banner("relaunched: a follow-up in A, its active file now in beta")
    saved = studio.persist(app)
    app = studio.launch(home)
    app = studio.switch_workspace(app, "ws-1")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    o = studio.open_file(app, "", beta + "/b.bas")
    app = o.app
    print "the active file's folder: " + leafof(studio_ui.work_dir(app))
    print scrub_sessions(app, scrub_paths(studio_ui.assistant_view(app).agent, projdir, beta))
    r = studio_ui.assistant_send(app, "what did I ask you before?")
    app = act("Send", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 2)
    print "the same CLI conversation: " + string(studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code").session = ca.session)

    banner("Let AI Sessions Connect off: no Studio tools reach it")
    r = studio_ui.toggle_ai_connect(app)
    app = act("Let AI Sessions Connect", r)
    print scrub_sessions(app, scrub_paths(studio_ui.assistant_view(app).agent, projdir, beta))
    r = studio_ui.assistant_send(app, "report your workspace again")
    app = act("Send", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)

    banner("an operation Claude Code's own permissions deny")
    r = studio_ui.assistant_send(app, "please run a shell command")
    app = act("Send", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 2)

    banner("Claude Code's own commands: sent as typed, with no context")
    r = studio_ui.attach_file(app, beta + "/b.bas")
    app = r.app
    before = studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code").session
    for each c in ["/context", "/compact"]
      r = studio_ui.assistant_send(app, c)
      app = act("Send " + c, r)
      app = release_cli(app, gate, "ws-1")
      print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    end for
    print "the attachment still waits: " + string(count(studio_assistant.tray(app, "ws-1")))
    r = studio_ui.assistant_send(app, "/clear")
    app = act("Send /clear", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    now = studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code").session
    print "a new CLI session after /clear: " + string(now = before + "-cleared")
    r = studio_ui.assistant_send(app, "what did I ask you before?")
    app = act("Send", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    banner("/model is kept by Studio and passed on every later message")
    for each c in ["/model sonnet", "which model now?"]
      r = studio_ui.assistant_send(app, c)
      app = act("Send " + c, r)
      app = release_cli(app, gate, "ws-1")
      print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    end for
    print scrub_sessions(app, scrub_paths(studio_ui.assistant_view(app).agent, projdir, beta))
    for each c in ["/model default", "and now?"]
      r = studio_ui.assistant_send(app, c)
      app = act("Send " + c, r)
      app = release_cli(app, gate, "ws-1")
      print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    end for

    banner("signed out: said as what to do")
    r = studio_ui.assistant_send(app, "pretend you are signed out")
    app = act("Send", r)
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)
    print "   Sign In offered for: " + studio_ui.assistant_view(app).signin + " -- " + studio_ui.signin_label(studio_ui.assistant_view(app).signin)
    r = studio_ui.assistant_signin(app)
    app = act("Sign In…", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    tf{file} = gate + "/terminal-args"
    waited = monotonic() + 10
    while not exists(tf) and monotonic() < waited
      sleep(0.05)
    end while
    if exists(tf) then
      for each l in split(trim(read(tf)), "\n")
        print "   the terminal was asked: " + replace(l, env("GBASIC_STUDIO_CLAUDE"), "<claude>")
      end for
    else
      print "   the terminal was never started"
    end if
    la{file} = gate + "/last-args-claude"
    print "   Claude Code was started with --add-dir for the workspace's folder: " + string(contains(read(la), "--add-dir\n" + projdir))
    print "   what each CLI may change: " + json_encode(studio_assistant.access_args("codex", ["/p/one", "/p/two \"q\""], "run", false)) + " " + json_encode(studio_assistant.access_args("claude-code", ["/p/one", "/p/two"], "run", false)) + " " + json_encode(studio_assistant.access_args("codex", [], "run", false))
    print "   refused in the last reply: " + json_encode(studio_assistant.last_refusals({ messages: [{ role: "assistant", denied: ["Write"], steps: [{ tool: "Bash", status: "REFUSED by Claude Code's permissions" }, { tool: "Read", status: "ran" }, { tool: "Write", status: "REFUSED by Claude Code's permissions" }] }] })) + ", none: " + json_encode(studio_assistant.last_refusals({ messages: [{ role: "assistant", steps: [] }] }))
    banner("a time limit for a run: the host's own bound")
    for each v in ["0", "abc", "2000", " 45 "]
      r = studio_ui.set_run_limit(app, v)
      app = r.app
      print "   " + json_encode(v) + ": " + r.action + " -- " + studio_ui.action_notice(r.action, r.detail)
    end for
    print "   now: " + string(studio_ui.run_limit_s(app)) + " s; the clock: " + studio_ui.assistant_clock([{ began: 100, heard: 100, limit: 2700 }], 183)
    r = studio_ui.set_run_limit_s(app, 1)
    app = r.app
    r = studio_ui.assistant_send(app, "please run a shell command and wait")
    app = act("Send, with a 1-second limit", r)
    deadline = monotonic() + 30
    while count(studio_assistant.pending(app, "ws-1")) > 0 and monotonic() < deadline
      t = studio_ui.assistant_tick(app)
      app = t.app
      sleep(0.05)
    end while
    print replace(qt_tail_lines(studio_ui.assistant_view(app).transcript, 5), projdir, "<proj>")
    r = studio_ui.set_run_limit_s(app, 1800)
    app = r.app

    banner("AI access: what each level gives each CLI, set from the menu")
    for each lv in studio_assistant.access_levels()
      print "   " + lv + ", Claude Code: " + json_encode(studio_assistant.access_args("claude-code", ["/p/one"], lv, true))
      print "   " + lv + ", Codex: " + json_encode(studio_assistant.access_args("codex", ["/p/one"], lv, false))
    end for
    print "   before any choice: " + studio_ui.ai_access(app) + "; " + studio_ui.access_line(app)
    for each lv in ["network", "network", "bogus"]
      r = studio_ui.set_ai_access(app, lv)
      app = r.app
      print "   " + lv + ": " + r.action + " -- " + studio_ui.action_notice(r.action, r.detail)
    end for
    for each it in ["access-read", "access-edit", "access-run", "access-network"]
      print "   " + studio_ui.menu_label(it) + " checked: " + string(studio_ui.menu_checked(app, it))
    end for
    r = studio_ui.assistant_send(app, "please run a shell command and wait")
    app = act("Send, with Also the Network", r)
    app = until_streamed(app, "ws-1")
    la{file} = gate + "/last-args-claude"
    print "   started with the web tools allowed: " + string(contains(read(la), "--allowedTools\nEdit,Write,NotebookEdit,Bash,WebFetch,WebSearch") and not contains(read(la), "--disallowedTools")) + ", and the person's MCP servers: " + string(not contains(read(la), "--strict-mcp-config"))
    r = studio_ui.set_ai_access(app, "read")
    app = r.app
    print "   lowered to read while it runs: " + r.action + " -- " + studio_ui.action_notice(r.action, r.detail)
    deadline = monotonic() + 30
    while count(studio_assistant.pending(app, "ws-1")) > 0 and monotonic() < deadline
      t = studio_ui.assistant_tick(app)
      app = t.app
      sleep(0.05)
    end while
    print replace(qt_tail_lines(studio_ui.assistant_view(app).transcript, 4), projdir, "<proj>")
    r = studio_ui.assistant_send(app, "what is in this folder?")
    app = act("Send, Read only", r)
    app = until_streamed(app, "ws-1")
    print "   started with every changing tool taken away: " + string(contains(read(la), "--disallowedTools\nEdit,Write,NotebookEdit,Bash,WebFetch,WebSearch")) + ", only Studio's MCP server: " + string(contains(read(la), "--strict-mcp-config"))
    lastm = studio_assistant.conversation(app, "ws-1").conv.messages
    print "   the message's context says so: " + string(contains(lastm[count(lastm) - 1].sent, "AI access: Read only -- it may read"))
    app = release_cli(app, gate, "ws-1")
    agl = studio_ui.assistant_agent_line(app, studio_assistant.conversation(app, "ws-1").conv)
    print "   the agent line: " + mid(agl, find(agl, "AI access:"), 200)
    r = studio_ui.set_ai_access(app, "run")
    app = r.app

    banner("what was sent")
    bigf{file} = projdir + "/big.txt"
    write(bigf, repeat("0123456789", 7000))
    r = studio_ui.attach_file(app, projdir + "/big.txt")
    app = r.app
    r = studio_ui.assistant_send(app, "what is in big.txt?")
    app = act("Send with an attachment", r)
    app = release_cli(app, gate, "ws-1")
    rows = studio_ui.sent_list(app)
    print "   messages listed: " + string(count(rows)) + ", newest: " + rows[0].label
    v = studio_ui.sent_view(app, rows[0].index)
    for each l in v.head
      l = replace(l, projdir, "<proj>")
      ' The size counts the project's path, which is the machine's.
      sz = match(l, "^Size: [0-9]+ bytes")
      if not is_unknown(sz) then
        l = replace(l, sz.text, "Size: N bytes")
      end if
      m = match(l, "session [0-9a-f-]{8}")
      if not is_unknown(m) then
        l = replace(l, m.text, "session <id>")
      end if
      print "   | " + left(l, 160)
    end for
    print "   the text sent starts: " + json_encode(left(replace(v.text, projdir, "<proj>"), 60)) + ", ends: " + json_encode(right(replace(v.text, projdir, "<proj>"), 40))
    for each rw in rows
      if find(rw.label, "/model") != nothing then
        print "   a command: " + studio_ui.sent_view(app, rw.index).head[4]
        break
      end if
    end for

    print "   how each terminal is told: " + json_encode(studio_assistant.terminal_args("konsole", ["claude"])) + " " + json_encode(studio_assistant.terminal_args("gnome-terminal", ["codex", "login"])) + " " + json_encode(studio_assistant.terminal_args("xfce4-terminal", ["claude"])) + " " + json_encode(studio_assistant.terminal_args("kitty", ["claude"]))

    r = studio_ui.set_assistant_backend(app, "codex")
    app = r.app
    r = studio_ui.assistant_send(app, "/compact")
    app = act("Send /compact to Codex", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
  end if

  ' ---- workflow: the engine's first slice (docs/workflow_engine.md) ---------
  '
  ' The Application Development pack read as data; an instance made from the
  ' menu's press; the agent's tools working Discovery, Scarecrow and
  ' Evaluation, each gate checked by the pack's own requirements and decided
  ' by the person (sent back once, with its reason reaching the next message);
  ' the store kept across a relaunch; an agent's proposal; the tab's pages.
  if mode = "workflow" then
    banner("the pack, read as data")
    lp = studio_workflow.load_pack("appdev")
    names = []
    for each ph in lp.pack.phases
      names = append(names, ph.name)
    end for
    print "appdev: " + string(lp.ok) + ", " + lp.pack.name + " " + lp.pack.version + ": " + join(names, ", ")
    print "no such pack: " + studio_workflow.load_pack("nope").why
    bad = studio_workflow.check_pack({ id: "x", name: "x", version: "1", record_kinds: { a: { statuses: ["s"] } },
                                       phases: [{ id: "p", name: "P", objective: "o", guidance: "g",
                                                  gate: { question: "q", requires: [{ kind: "nope", min: 1 }] } }] })
    print "a gate naming an undeclared kind: " + bad.why
    bad = studio_workflow.check_pack({ id: "x", name: "x", version: "1", record_kinds: { a: { statuses: ["s"] } },
                                       phases: [{ id: "p", name: "P", objective: "o", guidance: "g", access: "everything",
                                                  gate: { question: "q", requires: [] } }] })
    print "an access that is not a level: " + bad.why

    banner("New Workflow")
    r = studio_ui.open_workflow(app)
    app = act("Show Workflow, none yet", r)
    r = studio_ui.new_workflow(app, "  ")
    app = act("New Workflow with no name", r)
    r = studio_ui.new_workflow(app, "Guess the Animal")
    app = act("New Workflow", r)
    r = studio_ui.new_workflow(app, "Guess the Animal")
    app = act("the same name again", r)
    print "the tab: open " + string(studio_ui.workflow_open(app)) + ", in front " + string(studio_ui.workflow_front(app))
    print studio_ui.workflow_view(app).text
    print next_step(app)

    banner("Continue: the Assistant working, then stopped")
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    r = studio_ui.workflow_continue(app)
    app = act("Continue with the Assistant", r)
    print next_step(app)
    app = release_and_wait(app, gate, studio_assistant.pending(app, app.model.workspace.id)[0].id)
    print next_step(app)
    r = studio_ui.open_workflow(app)
    app = r.app

    banner("the agent works Discovery")
    t = studio_ui.agent_workflow(app, "workflow", {})
    print "workflow tool: ok " + string(t.ok) + ", carries the phase's guidance: " + string(find(t.text, "How to work:") != nothing)
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "too soon" })
    app = g.app
    print "gate asked too soon: " + g.text
    for each rec in [{ kind: "problem", text: "People like a game that learns; the old BASIC one is lost." },
                     { kind: "stakeholder", text: "Matthew, and anyone who likes the 1970s classic" },
                     { kind: "question", text: "Should what it learns be kept between runs?" },
                     { kind: "colour", text: "a kind the pack does not have" },
                     { kind: "assumption", text: "plain text is enough", status: "certain" },
                     { kind: "objective", text: "A console game: guess, learn a new animal, remember it." }]
      w = studio_ui.agent_workflow(app, "workflow_record", rec)
      app = w.app
      if w.ok then
        print "  added " + try_decode(w.text).value.id + " " + rec.kind
      else
        print "  refused: " + w.text
      end if
    end for
    w = studio_ui.agent_workflow(app, "workflow_record", { id: "r-3", status: "answered", detail: "Yes, in a file beside the program." })
    app = w.app
    print "  r-3 answered: " + string(w.ok)
    w = studio_ui.agent_workflow(app, "workflow_record", { id: "r-99", status: "answered" })
    print "  no such record: " + w.text
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "The problem and a scarecrow objective are written down; one question answered." })
    app = g.app
    print "gate: ok " + string(g.ok)
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "again" })
    print "asked again: " + g.text
    v = studio_ui.workflow_view(app)
    print "the tab: waiting " + string(v.waiting) + ", needs " + string(v.needs) + ", summary: " + v.summary
    print next_step(app)
    r = studio_ui.open_assistant(app)
    app = r.app
    print "the gate asked with the Assistant in front: " + studio_ui.front_page(app).kind + ", then " + studio_ui.front_page(studio_ui.workflow_gate_asked(app)).kind
    app = studio_ui.workflow_gate_asked(app)
    r = studio_ui.workflow_continue(app)
    app = act("Continue while the gate waits", r)

    banner("the person decides")
    r = studio_ui.workflow_decide(app, false, "")
    app = act("Send Back with no reason", r)
    r = studio_ui.workflow_decide(app, false, "Name the people it is for more exactly.")
    app = act("Send Back", r)
    print next_step(app)
    t = studio_ui.agent_workflow(app, "workflow", {})
    print "the next message carries the reason: " + string(find(t.text, "Name the people it is for more exactly.") != nothing)
    print "Discovery holds the AI to: " + studio_ui.ai_access_now(app).level + " (this workspace allows " + studio_ui.ai_access(app) + ")"
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "Stakeholders named." })
    app = g.app
    r = studio_ui.workflow_decide(app, true, "")
    app = act("Approve", r)
    print next_step(app)

    banner("AI access: Scarecrow needs Edit and run")
    r = studio_ui.set_assistant_backend(app, "claude-code")
    app = r.app
    r = studio_ui.set_ai_access(app, "read")
    app = act("AI Access: Read Only", r)
    print next_step(app)
    r = studio_ui.set_ai_access(app, "network")
    app = act("AI Access: Also the Network", r)
    print studio_ui.access_line(app)
    print next_step(app)
    r = studio_ui.set_ai_access(app, "run")
    app = r.app
    r = studio_ui.set_assistant_backend(app, "provider")
    app = r.app

    banner("Scarecrow, then Evaluation")
    for each rec in [{ kind: "artifact", text: "animals/main.bas", detail: "gbasic main.bas" },
                     { kind: "check", text: "teach a dog, then guess it", status: "failed" },
                     { kind: "assumption", text: "yes/no questions only" }]
      w = studio_ui.agent_workflow(app, "workflow_record", rec)
      app = w.app
    end for
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "Try it." })
    print "gate with only a failing check: " + g.text
    w = studio_ui.agent_workflow(app, "workflow_record", { id: "r-8", status: "passed" })
    app = w.app
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "Runs; teach it a dog and it guesses the dog next time." })
    app = g.app
    r = studio_ui.workflow_decide(app, true, "Plays well.")
    app = act("Approve", r)
    for each rec in [{ kind: "feedback", text: "wants a LIST command" },
                     { kind: "requirement", text: "LIST shows what it knows" },
                     { kind: "backlog", text: "LIST command" },
                     { kind: "question", text: "Mixed case or capitals?" }]
      w = studio_ui.agent_workflow(app, "workflow_record", rec)
      app = w.app
    end for
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "Requirements drafted." })
    print "gate with a question open: " + g.text
    w = studio_ui.agent_workflow(app, "workflow_record", { id: "r-14", status: "answered" })
    app = w.app
    g = studio_ui.agent_workflow(app, "workflow_gate", { summary: "Requirements and a first backlog." })
    app = g.app
    print "the last gate's button: " + studio_ui.workflow_approve_label(app).label
    print next_step(app)
    r = studio_ui.workflow_decide(app, true, "")
    app = act("Approve", r)
    r = studio_ui.workflow_continue(app)
    app = act("Continue a finished workflow", r)
    print studio_ui.workflow_view(app).text
    print next_step(app)
    banner("kept across a relaunch")
    saved = studio.persist(app)
    app = studio.launch(home)
    r = studio_ui.open_workflow(app)
    app = act("Show Workflow", r)
    v = studio_ui.workflow_view(app)
    print "shown: " + v.names[v.index] + ", done " + string(v.done)
    inst = studio_workflow.lookup(app, app.model.workspace.id, "wf-1").inst
    print "its log, " + string(count(inst.log)) + " entries, the last: " + inst.log[count(inst.log) - 1].what

    banner("an agent's proposal, and two in progress")
    pr = studio_ui.agent_act(app, "propose_workflow", { title: "Weather Logger", objective: "Record the shed's temperature every hour." }, home)
    app = pr.app
    print "proposed: " + pr.action + " -- " + pr.text
    print "  the ask says: " + studio_ui.agent_ask_text(app, "propose_workflow", { title: "Another", objective: "x" }, "")
    t = studio_ui.agent_workflow(app, "workflow", {})
    print "  the one in progress is found without its id: " + string(find(t.text, "# Weather Logger") != nothing)
    pr = studio_ui.agent_act(app, "propose_workflow", { title: "Budget Tool" }, home)
    app = pr.app
    t = studio_ui.agent_workflow(app, "workflow", {})
    print "  with two: " + t.text
    r = studio_ui.workflow_pick(app, 1)
    app = act("pick the second", r)

    banner("the notebook's pages: documents, Assistant, Workflow")
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    print "after Open Assistant: " + studio_ui.front_page(app).kind + " at " + string(studio_ui.front_page(app).index)
    r = studio_ui.select_page(app, 2)
    app = act("page 2", r)
    print "  front: " + studio_ui.front_page(app).kind
    r = studio_ui.select_page(app, 0)
    app = act("page 0", r)
    print "  front: " + studio_ui.front_page(app).kind + "; the tabs stay open: " + string(studio_ui.assistant_open(app) and studio_ui.workflow_open(app))
    r = studio_ui.close_workflow(app)
    app = act("Close Workflow Tab", r)

    banner("Start the Next Round")
    r = studio_ui.workflow_pick(app, 0)
    app = act("pick the finished one", r)
    print next_step(app)
    r = studio_ui.workflow_next_round(app)
    app = act("Start the Next Round", r)
    sh = studio_ui._wf_shown(app)
    print "the new one: " + sh.inst.title + ", " + sh.inst.phase + ", " + sh.inst.state
    print "its idea: " + sh.inst.objective
    print next_step(app)
    r = studio_ui.workflow_next_round(app)
    app = act("Start the Next Round of an unfinished one", r)
  end if

  ' ---- astcodex: Codex beside Claude Code, sessions kept apart --------------
  '
  ' Stand-ins for both CLIs. A talks to Claude Code, then switches to Codex;
  ' A and B both ask Codex while the visible workspace is switched between
  ' them, each tab showing only its own stream; replies land where they were
  ' asked. After a relaunch, Codex in A resumes ITS thread and still calls
  ' the Studio tool; switching A back to Claude Code resumes Claude's
  ' session, the Codex thread untouched.
  if mode = "astcodex" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    wa{file} = projdir + "/WHERE.txt"
    write(wa, "alpha\n")
    beta = projdir + "/../ui_astcodex_beta"
    persist.ensure_dir(beta)
    wb{file} = beta + "/WHERE.txt"
    write(wb, "beta\n")
    bf{file} = beta + "/b.bas"
    write(bf, "print 2\n")
    r = studio_ui.toggle_ai_connect(app)
    app = r.app
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app

    banner("A talks to Claude Code first")
    r = studio_ui.set_assistant_backend(app, "claude-code")
    app = act("Answer with Claude Code", r)
    r = studio_ui.assistant_send(app, "hello claude")
    app = act("Send", r)
    app = until_streamed(app, "ws-1")
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 1)

    banner("then Codex, in A and in B, the window switching between them")
    r = studio_ui.set_assistant_backend(app, "codex")
    app = act("Answer with Codex", r)
    print scrub_sessions(app, scrub_paths(studio_ui.assistant_view(app).agent, projdir, beta))
    r = studio_ui.assistant_send(app, "report your workspace")
    app = act("Send in A", r)
    app = until_streamed(app, "ws-1")
    app = studio.create_workspace(app, "B")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    o = studio.open_file(app, "", beta + "/b.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    r = studio_ui.assistant_send(app, "report your workspace from B")
    app = act("Send in B", r)
    app = until_streamed(app, "ws-2")
    for each front in ["ws-1", "ws-2"]
      app = studio.switch_workspace(app, front)
      v = studio_ui.assistant_view(app)
      app = v.app
      print "-- " + app.model.workspace.name + " in front, its tab:"
      print scrub_sessions(app, scrub_paths(v.agent, projdir, beta))
      print qt_tail_lines(v.transcript, 4)
    end for
    app = release_cli(app, gate, "ws-2")
    app = release_cli(app, gate, "ws-1")
    show_conv(app, "ws-1")
    show_conv(app, "ws-2")
    ca = studio_assistant.conversation(app, "ws-1").conv
    cb = studio_assistant.conversation(app, "ws-2").conv
    xa = studio_assistant.session_of(ca, "codex")
    print "A's sessions: Claude Code " + string(studio_assistant.session_of(ca, "claude-code").session != "") + ", Codex " + xa.session + " in " + leafof(xa.cwd)
    print "B's sessions: Claude Code " + string(studio_assistant.session_of(cb, "claude-code").session != "") + ", Codex " + studio_assistant.session_of(cb, "codex").session + " in " + leafof(studio_assistant.session_of(cb, "codex").cwd)
    claude_a = studio_assistant.session_of(ca, "claude-code").session
    la{file} = gate + "/last-args-codex"
    print "Codex was started in workspace-write, with the workspace's folders writable: " + string(contains(read(la), "sandbox_mode=\"workspace-write\"")) + ", " + string(contains(read(la), "sandbox_workspace_write.writable_roots=["))

    banner("relaunched: Codex in A resumes its thread and still calls the Studio tool")
    saved = studio.persist(app)
    app = studio.launch(home)
    app = studio.switch_workspace(app, "ws-1")
    print "backend: " + studio_ui.assistant_backend(app)
    r = studio_ui.assistant_send(app, "what did I ask you before?")
    app = act("Send", r)
    app = until_streamed(app, "ws-1")
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 2)
    print "the same Codex thread: " + string(studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "codex").session = xa.session)

    banner("back to Claude Code in A: its own session, resumed")
    r = studio_ui.set_assistant_backend(app, "claude-code")
    app = act("Answer with Claude Code", r)
    print scrub_sessions(app, scrub_paths(studio_ui.assistant_view(app).agent, projdir, beta))
    r = studio_ui.assistant_send(app, "and what did I say to you?")
    app = act("Send", r)
    app = until_streamed(app, "ws-1")
    app = release_cli(app, gate, "ws-1")
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 2)
    ca = studio_assistant.conversation(app, "ws-1").conv
    print "the same Claude Code session: " + string(studio_assistant.session_of(ca, "claude-code").session = claude_a) + "; the Codex thread untouched: " + string(studio_assistant.session_of(ca, "codex").session = xa.session)
  end if

  ' ---- gitfocus: the Git label follows the focus and names the repository --
  '
  ' Two repositories on the same branch (main) and a folder in neither, all
  ' roots of one workspace. The label must say WHICH repository, following
  ' the last folder selected or file activated. args: home, the plain
  ' folder, and the two repositories (the runner makes them with git).
  if mode = "gitfocus" then
    r1 = args[3]
    r2 = args[4]
    for each p in [r1, r2]
      r = studio_ui.adopt_folder(app, p)
      app = r.app
    end for
    sayg = "  (none: the status bar says nothing)"
    rows = studio_ui.nav_rows(app)
    r = studio_ui.select_row(app, rows, row_index(rows, "project", "repo_one"))
    app = act("select the repo_one folder", r)
    print "  " + studio_ui.git_label(app)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index_last(rows, "file", "untracked.bas"))
    app = act("activate repo_two's untracked.bas", r)
    print "  " + studio_ui.git_label(app)
    print "  the pane: " + replace(join(studio_ui.git_lines(app).lines, " | "), r2, "<repo_two>")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.select_row(app, rows, row_index(rows, "project", "repo_one"))
    app = act("select the repo_one folder again", r)
    print "  " + studio_ui.git_label(app)
    print "  the pane: " + replace(join(studio_ui.git_lines(app).lines, " | "), r1, "<repo_one>")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.select_row(app, rows, row_index(rows, "dir", "src"))
    app = act("select src, in the folder that is no repository", r)
    lab = studio_ui.git_label(app)
    if lab = "" then
      print sayg
    else
      print "  " + lab
    end if
    for each d in app.dm.docs
      if d.display_name = "untracked.bas" then
        app = studio.set_active_document(app, d.id)
      end if
    end for
    print "-> activate untracked.bas's tab again"
    print "  " + studio_ui.git_label(app)
  end if

  ' ---- showcode: a place in a file shown to the person -----------------------
  ' (Matthew, 2026-12-08): show_code, a line link in the transcript, the
  ' highlight kept with Find's marks, and the transcript's file:line links.
  if mode = "showcode" then
    cf{file} = projdir + "/ten.bas"
    write(cf, "print 1\nprint 2\nprint 3\nprint 4\nprint 5\nprint 6\nprint 7\nprint 8\nprint 9\nprint 10\n")
    r = studio_ui.show_code(app, projdir + "/ten.bas", 3, 5)
    app = act("show ten.bas 3-5", r)
    d = studio_docs.active_doc(app.dm)
    print "  active: " + d.display_name + ", caret line " + string(d.cursor.line) + ", note marks " + json_encode(studio_ui.shown_lines(app, d))
    print "  highlights: " + json_encode(studio_ui.highlights_for(app, d))
    print "  notice: " + studio_ui.action_notice(r.action, r.detail)
    app = act("show it again, 8 to 6 (reversed)", studio_ui.show_code(app, "ten.bas", 8, 6))
    app = act("line 40", studio_ui.show_code(app, "ten.bas", 40, 40))
    app = act("line 9 to 40 (clamped)", studio_ui.show_code(app, "ten.bas", 9, 40))
    app = act("a folder", studio_ui.show_code(app, projdir + "/src", 1, 1))
    app = act("a file that is not there", studio_ui.show_code(app, "gone.bas", 1, 1))
    app = act("no path", studio_ui.show_code(app, "", 1, 1))
    print "-- Find's marks and the shown range, one list --"
    app = studio_ui.show_code(app, "ten.bas", 2, 2).app
    d = studio_docs.active_doc(app.dm)
    app = studio_ui.set_marks(app, d.id, [{ line: 7, column: 1, line2: 7, column2: 6 }])
    print "  " + json_encode(studio_ui.highlights_for(app, d))
    print "-- an edit elsewhere keeps the highlight; one inside the range takes it off --"
    app = studio.edit_document(app, d.id, replace(d.content, "print 9", "print 99"))
    d = studio_docs.active_doc(app.dm)
    print "  after editing line 9: " + json_encode(studio_ui.shown_lines(app, d))
    app = studio.edit_document(app, d.id, replace(d.content, "print 2", "print 22"))
    d = studio_docs.active_doc(app.dm)
    print "  after editing line 2: " + json_encode(studio_ui.shown_lines(app, d)) + ", highlights " + string(count(studio_ui.highlights_for(app, d)))
    app = studio_ui.show_code(app, "ten.bas", 4, 4).app
    r = studio_ui.clear_marks(app)
    app = act("Clear Marks", r)
    d = studio_docs.active_doc(app.dm)
    print "  highlights left: " + json_encode(studio_ui.highlights_for(app, d))
    print "-- a link pressed in the transcript --"
    r = studio_ui.open_link(app, projdir + "/ten.bas:6-7")
    app = act("ten.bas:6-7", r)
    d = studio_docs.active_doc(app.dm)
    print "  caret line " + string(d.cursor.line) + ", note marks " + json_encode(studio_ui.shown_lines(app, d))
    r = studio_ui.open_link(app, projdir + "/src/a.bas")
    app = act("a link with no line", r)
    print "-- file:line in a reply, as links --"
    reply = "See `ten.bas:3` and src/a.bas:1-2, not gone.bas:4 nor version 1.2:3.\n```\nten.bas:5 in a fence\n```\nAlready [here](<x.bas:2>)."
    print replace(studio_assistant.line_links(reply, projdir), projdir, "<proj>")
  end if

  ' ---- astclock: the Assistant's "still working" clock ----------------------
  if mode = "astclock" then
    print "nothing out: [" + studio_ui.assistant_clock([], 50) + "]"
    rq = [{ began: 100, heard: 100 }]
    for each t in [100, 101.4, 104.9, 105, 159, 3700]
      print "at +" + string(t - 100) + " s: " + studio_ui.assistant_clock(rq, t)
    end for
    rq = [{ began: 100, heard: 158 }]
    print "output at +58 s, asked at +61 s: " + studio_ui.assistant_clock(rq, 161)
    print "asked at +70 s: " + studio_ui.assistant_clock(rq, 170)
    print "a request with no times yet: " + studio_ui.assistant_clock([{}], 10)
  end if

  ' ---- aisessions: Settings > Connected AI Sessions…, its rows and who --
  ' a session is, read from its MCP initialize (2026-12-08).
  if mode = "aisessions" then
    load studio_bridge
    lines = []
    lines = append(lines, json_encode({ jsonrpc: "2.0", id: 1, method: "initialize", params: { clientInfo: { name: "claude-code", version: "2.1.0" } } }))
    lines = append(lines, json_encode({ jsonrpc: "2.0", id: 1, method: "initialize", params: { clientInfo: { name: "codex-mcp-client" } } }))
    lines = append(lines, json_encode({ jsonrpc: "2.0", id: 1, method: "initialize", params: {} }))
    lines = append(lines, json_encode({ jsonrpc: "2.0", id: 2, method: "tools/list" }))
    lines = append(lines, json_encode({ studio_bridge: { workspace: "A" } }))
    lines = append(lines, "not json")
    for each l in lines
      print "client of " + l + ": [" + studio_bridge.client_of(l) + "]"
    end for
    print studio_ui.ai_session_label({ ws_name: "Payroll", client: "claude-code 2.1.0", own: false })
    print studio_ui.ai_session_label({ ws_name: "Payroll", client: "claude-code 2.1.0", own: true })
    print studio_ui.ai_session_label({ ws_name: "Scratch", client: "", own: false })
    print "menu: " + studio_ui.menu_label("ai-sessions") + " -- " + studio_ui.menu_hint("ai-sessions")
    for each a in ["ai-dropped", "ai-none", "ai-none-chosen"]
      print a + ": " + studio_ui.action_notice(a, "Payroll")
    end for
  end if

  ' ---- newprojws: where New Project puts a project, on disk and in Studio ----
  ' (Matthew, 2026-12-07): ~/projects unless the setting says otherwise, its
  ' own workspace by default, this one when asked or when this one is empty.
  if mode = "newprojws" then
    app["clock_fixed"] = 1758600000
    where = projdir + "/made"
    o = studio_ui.default_options(app, home)
    print "the default folder, unset: " + o.location + ", open in: " + o.place
    r = studio_ui.set_projects_dir(app, where)
    app = act("Default Project Folder…", r)
    o = studio_ui.default_options(app, home)
    print "  New Project now starts in: " + replace(o.location, where, "<made>")
    print "  places offered: " + json_encode(studio_ui.places())
    print "-- a project in its own workspace (the default) --"
    o.name = "Alpha"
    r = studio_ui.create_project(app, o)
    app = act("Create", r)
    print "  " + studio_ui.action_notice(r.action, r.detail)
    print "  workspaces: " + json_encode(studio_ui.workspace_names(app)) + ", in front: " + app.model.workspace.name
    print "  its folders: " + string(count(app.model.workspace.projects)) + ", tabs: " + json_encode(studio_ui.tab_rows(app)) + ", active: " + studio_docs.active_doc(app.dm).display_name
    print "-- another, into this workspace --"
    o = studio_ui.default_options(app, home)
    o.name = "Beta"
    o.place = studio_ui.place_this()
    r = studio_ui.create_project(app, o)
    app = act("Create", r)
    print "  workspaces: " + json_encode(studio_ui.workspace_names(app)) + ", in front: " + app.model.workspace.name + ", its folders: " + string(count(app.model.workspace.projects))
    print "-- a project named like a workspace that exists --"
    o = studio_ui.default_options(app, home)
    o.name = "Alpha"
    o.location = projdir + "/elsewhere"
    r = studio_ui.create_project(app, o)
    app = act("Create", r)
    print "  workspaces: " + json_encode(studio_ui.workspace_names(app)) + ", in front: " + app.model.workspace.name
    print "-- from an empty workspace with a made-up name --"
    r = studio_ui.new_workspace(app, "")
    app = act("New Workspace", r)
    o = studio_ui.default_options(app, home)
    print "  open in, offered: " + o.place
    o.name = "Gamma"
    o.place = studio_ui.place_new()
    r = studio_ui.create_project(app, o)
    app = act("Create, asking for a new workspace", r)
    print "  workspaces: " + json_encode(studio_ui.workspace_names(app)) + ", in front: " + app.model.workspace.name + ", its folders: " + string(count(app.model.workspace.projects))
    print "-- the menus --"
    for each m in studio_ui.menus()
      if m.id = "workspace" or m.id = "file" then
        labels = []
        for each a in m.items
          if a = "-" then
            labels = append(labels, "|")
          else
            labels = append(labels, studio_ui.menu_label(a))
          end if
        end for
        print "  " + m.label + ": " + join(labels, ", ")
      end if
    end for
  end if

  ' ---- openfile: File > Open File…, and a link pressed in the transcript ------
  ' args: home proj outside. `outside` holds loose.txt and a folder `elsewhere`.
  if mode = "openfile" then
    outside = args[3]
    r = studio_ui.open_file_at(app, projdir + "/src/a.bas")
    app = act("Open File… src/a.bas, inside the workspace's folder", r)
    print "  loose files: " + string(count(app.model.workspace.files)) + ", selected: " + replace(app.model.workspace.nav.selected_path, projdir, "<proj>")
    r = studio_ui.open_file_at(app, outside + "/loose.txt")
    app = act("Open File… a file outside every folder", r)
    print "  loose files: " + string(count(app.model.workspace.files)) + ", tabs: " + string(count(studio_ui.tab_rows(app)))
    r = studio_ui.open_file_at(app, outside + "/loose.txt")
    app = act("Open File… it again", r)
    print "  loose files: " + string(count(app.model.workspace.files)) + ", tabs: " + string(count(studio_ui.tab_rows(app)))
    r = studio_ui.open_file_at(app, outside + "/elsewhere")
    app = act("Open File… a folder", r)
    r = studio_ui.open_file_at(app, outside + "/gone.txt")
    app = act("Open File… a file that is not there", r)
    print "-- links in the transcript --"
    st = { tool: "Write", detail: outside + "/new.bas", file: outside + "/new.bas", status: "ran" }
    print "  " + replace(studio_assistant._step_line(st), outside, "<out>")
    st = { tool: "Bash", detail: "ls -la", status: "ran" }
    print "  " + studio_assistant._step_line(st)
    print "  " + replace(studio_assistant.link("x", "/a<b"), outside, "<out>") + "   (a path with < is not linked)"
    print "  a relative path is the request's directory's: " + studio_assistant._file_of({ file_path: "src/x.bas" }, "/w") + ", " + studio_assistant._file_of({ path: "/abs/y" }, "/w") + ", [" + studio_assistant._file_of({ command: "ls" }, "/w") + "]"
    r = studio_ui.open_link(app, outside + "/elsewhere")
    app = act("a folder link pressed", r)
    print "  roots: " + string(count(app.model.workspace.projects))
    r = studio_ui.open_link(app, outside + "/elsewhere")
    app = act("pressed again", r)
    print "  roots: " + string(count(app.model.workspace.projects))
    r = studio_ui.open_link(app, outside + "/elsewhere/inside.bas")
    app = act("a file link, now under a folder of the workspace", r)
    print "  loose files: " + string(count(app.model.workspace.files))
  end if

  ' ---- aststop: Stop in one workspace leaves another's request running ------
  if mode = "aststop" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    wa{file} = projdir + "/WHERE.txt"
    write(wa, "alpha\n")
    beta = projdir + "/../ui_aststop_beta"
    persist.ensure_dir(beta)
    wb{file} = beta + "/WHERE.txt"
    write(wb, "beta\n")
    r = studio_ui.set_assistant_backend(app, "claude-code")
    app = r.app
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app

    banner("A and B both answering")
    r = studio_ui.assistant_send(app, "a long question in A")
    app = act("Send in A", r)
    app = until_streamed(app, "ws-1")
    app = studio.create_workspace(app, "B")
    r = studio_ui.adopt_folder(app, beta)
    app = r.app
    r = studio_ui.open_assistant(app)
    app = r.app
    r = studio_ui.assistant_send(app, "a question in B")
    app = act("Send in B", r)
    app = until_streamed(app, "ws-2")

    banner("Stop, in A")
    app = studio.switch_workspace(app, "ws-1")
    r = studio_ui.assistant_stop(app)
    app = act("Stop", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    deadline = monotonic() + 20
    while count(studio_assistant.pending(app, "ws-1")) > 0 and monotonic() < deadline
      t = studio_ui.assistant_tick(app)
      app = t.app
      sleep(0.05)
    end while
    print "A waiting: " + string(count(studio_assistant.pending(app, "ws-1"))) + ", B waiting: " + string(count(studio_assistant.pending(app, "ws-2")))
    print qt_tail_lines(studio_ui.assistant_view(app).transcript, 2)
    r = studio_ui.assistant_stop(app)
    app = act("Stop again, nothing waiting", r)

    banner("B answers, unaffected")
    app = release_cli(app, gate, "ws-2")
    show_conv(app, "ws-2")

    banner("and A's next message resumes its session")
    s1 = studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code").session
    r = studio_ui.assistant_send(app, "the question again")
    app = act("Send in A", r)
    app = release_cli(app, gate, "ws-1")
    show_conv(app, "ws-1")
    print "the same session: " + string(studio_assistant.session_of(studio_assistant.conversation(app, "ws-1").conv, "claude-code").session = s1)
  end if

  ' ---- aststeps: what the agent is doing, and what it did --------------------
  '
  ' Matthew (2026-12-07): a line reading *(Bash)* said nothing about WHAT
  ' ran or WHETHER. Each step shows its command and how it ended, and the
  ' tab says what the agent is doing now -- for both CLIs (stand-ins).
  if mode = "aststeps" then
    gate = env("GBASIC_STUDIO_STUB_GATE")
    persist.ensure_dir(gate)
    r = studio_ui.toggle_ai_connect(app)
    app = r.app
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    r = studio_ui.open_assistant(app)
    app = r.app
    for each b in ["claude-code", "codex"]
      banner(studio_assistant.backend_label(b))
      r = studio_ui.set_assistant_backend(app, b)
      app = r.app
      for each ask in ["please list the files", "please run a shell command", "please run a forbidden command"]
        if b = "claude-code" and ask = "please run a forbidden command" then
          continue
        end if
        if b = "codex" and ask = "please run a shell command" then
          continue
        end if
        r = studio_ui.assistant_send(app, ask)
        app = act("Send: " + ask, r)
        app = until_steps(app, "ws-1")
        v = studio_ui.assistant_view(app)
        app = v.app
        print "  while it works: " + v.now
        print qt_tail_lines(v.transcript, 2)
        app = release_cli(app, gate, "ws-1")
        print "  when it is done:"
        print qt_tail_lines(studio_ui.assistant_view(app).transcript, 4)
      end for
      v = studio_ui.assistant_view(app)
      print "  " + scrub_sessions(app, scrub_paths(v.agent, projdir, projdir))
    end for
  end if

  ' ---- nestedgrow: the folder list changes UNDER existing work -------------
  '
  ' Matthew's edge case: src/ is added FIRST and work is done there (section
  ' ids out of file order, a branch, an overlay); its PARENT is added later
  ' as a root of another workspace, and later removed again. No change to
  ' a workspace's folder list may make that work disappear -- in the same
  ' session (the state still in memory) or after a relaunch.
  if mode = "nestedgrow" then
    calc = projdir + "/src/calc.bas"
    cf{file} = calc
    write(cf, "function one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    ws = app.model.workspace
    ws = studio_model.remove_project(ws, "proj-1")
    ws = studio_model.add_project(ws, "src", projdir + "/src")
    app = studio.set_workspace(app, ws)

    banner("work in src/, the only root there is")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "calc.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    vw = studio_ui.view_for(app)
    app = vw.app
    app = studio.edit_document(app, id, "function zero()\n  return 0\nend function\n\nfunction one()\n  return 1\nend function\n\nfunction two()\n  return 2\nend function\n")
    sv = studio_ui.save_active(app, "")
    app = sv.app
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    brows = studio_ui.branch_rows(app)
    app = brows.app
    r = studio_ui.activate_branch_row(app, brows.rows, count(brows.rows) - 1, "Experiment")
    app = r.app
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    b = studio_ui.begin_overlay(app)
    app = b.app
    r = studio_ui.save_overlay(app, "function two()\n  return 22\nend function")
    app = r.app
    i1 = identity(app)
    app = i1.app

    banner("its PARENT added as a root of another workspace, same session")
    app = studio.create_workspace(app, "Parent")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "whole project", projdir)
    app = studio.set_workspace(app, ws)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "src"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "calc.bas"))
    app = act("open calc.bas through the parent", r)
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i2 = identity(app)
    app = i2.app
    print "the same work=" + string(i2.key = i1.key)
    app = studio.switch_workspace(app, "ws-1")
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i3 = identity(app)
    app = i3.app
    print "back in the first workspace, the same work=" + string(i3.key = i1.key)

    banner("after a save and a second launch, through the parent")
    saved = studio.persist(app)
    app = studio.launch(home)
    app = studio.switch_workspace(app, "ws-2")
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i4 = identity(app)
    app = i4.app
    print "the same work=" + string(i4.key = i1.key)

    banner("the parent root removed again")
    r = studio_ui.close_project(app, "proj-1")
    app = act("Remove Folder", r)
    app = studio.switch_workspace(app, "ws-1")
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i5 = identity(app)
    app = i5.app
    print "the same work=" + string(i5.key = i1.key)
    saved = studio.persist(app)
    app = studio.launch(home)
    r = studio_ui.sync_cursor(app, id, 9, 0)
    app = r.app
    i6 = identity(app)
    app = i6.app
    print "and after another launch=" + string(i6.key = i1.key)

    banner("the other way: work filed under the parent, then the parent removed")
    other = projdir + "/src/other.bas"
    of{file} = other
    write(of, "function a()\n  return 1\nend function\n\nfunction b()\n  return 2\nend function\n")
    app = studio.switch_workspace(app, "ws-2")
    r = studio_ui.adopt_folder(app, projdir)
    app = act("Add Folder, the parent again", r)
    o = studio.open_file(app, "", other)
    app = o.app
    oid = o.id
    vw = studio_ui.view_for(app)
    app = vw.app
    app = studio.edit_document(app, oid, "function z()\n  return 0\nend function\n\nfunction a()\n  return 1\nend function\n\nfunction b()\n  return 2\nend function\n")
    sv = studio_ui.save_active(app, "")
    app = sv.app
    j1 = identity(app)
    app = j1.app
    saved = studio.persist(app)
    app = studio.launch(home)
    app = studio.switch_workspace(app, "ws-2")
    r = studio_ui.close_project(app, studio_ui.root_in_focus(app))
    app = act("Remove Folder, the parent", r)
    app = studio.switch_workspace(app, "ws-1")
    o = studio.open_file(app, "", other)
    app = o.app
    j2 = identity(app)
    app = j2.app
    print "only src/ is a root now, and the work is found above it=" + string(j2.key = j1.key)
  end if

  ' ---- wsmenu: the Workspace menu and the drop-down's model --------------------
  '
  ' New (named, or "Workspace N"), Rename (unique names), switching by the
  ' picker's index, and Remove: armed first; the only workspace kept; a
  ' document only the removed workspace had open closed, its unsaved text
  ' KEPT as a draft first -- and a removal that cannot keep it refused -- and
  ' a document another workspace has open left alone.
  if mode = "wsmenu" then
    app["clock_fixed"] = 1000
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    shared = o.id
    app = studio.edit_document(app, shared, "print \"shared, unsaved\"\n")

    banner("New Workspace, Rename Workspace")
    r = studio_ui.new_workspace(app, "")
    app = act("New Workspace, nothing typed", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.new_workspace(app, "ws")
    app = act("New Workspace called ws", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.rename_workspace(app, "")
    app = act("Rename, nothing typed", r)
    r = studio_ui.rename_workspace(app, "ws")
    app = act("Rename to a taken name", r)
    r = studio_ui.rename_workspace(app, "Research")
    app = act("Rename to Research", r)
    print "picker: " + join(studio_ui.workspace_names(app), " | ") + "  at " + string(studio_ui.workspace_index(app))

    banner("Research opens main.bas too, and a file only it has")
    ws = app.model.workspace
    ws = studio_model.add_project(ws, "Alpha", projdir)
    app = studio.set_workspace(app, ws)
    o = studio.open_file(app, "proj-1", projdir + "/main.bas")
    app = o.app
    o = studio.open_file(app, "proj-1", projdir + "/README.md")
    app = o.app
    mine = o.id
    app = studio.edit_document(app, mine, "# readme, only in Research\n")
    wsline(app)

    banner("switching by the picker's index")
    r = studio_ui.switch_workspace_at(app, 0)
    app = act("pick 0", r)
    wsline(app)
    r = studio_ui.switch_workspace_at(app, 0)
    app = act("pick 0 again", r)
    r = studio_ui.switch_workspace_at(app, 9)
    app = act("pick 9", r)
    r = studio_ui.switch_workspace_at(app, 1)
    app = act("pick 1", r)
    wsline(app)

    banner("Remove Workspace, when its draft cannot be kept")
    persist.ensure_dir(home + "/drafts")
    blocker{file} = home + "/drafts/kept"
    write(blocker, "a file where the kept folder would go")
    r = studio_ui.remove_workspace(app, "")
    app = act("Remove", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.remove_workspace(app, r.armed)
    app = r.app
    print "-> Remove again: " + r.action
    print "   " + replace(studio_ui.action_notice(r.action, r.detail), home, "<home>")
    print "workspaces: " + wsnames(app)
    delete(blocker)

    banner("Remove Workspace")
    r = studio_ui.remove_workspace(app, "")
    app = act("Remove", r)
    r = studio_ui.remove_workspace(app, r.armed)
    app = r.app
    print "-> Remove again: " + r.action
    print "   " + replace(studio_ui.action_notice(r.action, r.detail), home, "<home>")
    print "workspaces: " + wsnames(app)
    wsline(app)
    print "README.md still open=" + string(studio_docs.doc_by_id(app.dm, mine) != nothing)
    print "   " + docline(app, shared)
    kd = home + "/drafts/kept/1000-research"
    print "kept: " + join(dirlist(kd), ", ")
    kf{file} = kd + "/README.md"
    print "kept README.md: " + replace(read(kf), "\n", "\\n")
    ff{file} = kd + "/FROM.txt"
    print "FROM.txt: " + replace(read(ff), projdir, "<proj>")

    banner("the only workspace stays")
    r = studio_ui.remove_workspace(app, "")
    app = act("Remove", r)
    print "   " + studio_ui.action_notice(r.action, r.detail)

    banner("Show Kept Drafts, and the kept draft opened from there")
    r = studio_ui.show_kept_drafts(app)
    app = act("Show Kept Drafts", r)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "dir", "1000-research"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    for each rw in rows
      print rw.label
    end for

    banner("and all of it after a save and a second launch")
    saved = studio.persist(app)
    app = studio.launch(home)
    print "workspaces: " + wsnames(app)
    print "kept: " + join(dirlist(kd), ", ")
    print "   " + docline(app, shared)
  end if

  ' ---- wsmigrate: a home from before workspaces -----------------------------
  '
  ' One workspace in session.json, two projects, three open documents: one
  ' shown, one HIDDEN by the old active-project filter (it is in the other
  ' project), and one with an unsaved draft. All three must come back as tabs
  ' of the first workspace, the draft unsaved, and stay that way across a
  ' save and a second launch. The old session is kept beside the new one.
  if mode = "wsmigrate" then
    other = projdir + "/../ui_wsmigrate_beta"
    persist.ensure_dir(other)
    bf{file} = other + "/beta.bas"
    write(bf, "print \"beta\"\n")

    dm = studio_docs.create()
    o = studio_docs.open(dm, "proj-1", projdir + "/main.bas")
    dm = o.dm
    o = studio_docs.open(dm, "proj-2", other + "/beta.bas")
    dm = o.dm
    o = studio_docs.open(dm, "proj-1", projdir + "/README.md")
    dm = o.dm
    dm = studio_docs.set_cursor(dm, "doc-1", 4, 2)
    dm = studio_docs.edit(dm, "doc-3", "# readme, edited and never saved\n")
    dm = studio_docs.set_active(dm, "doc-1")
    idx = studio_drafts.capture(home, dm)

    old_ws = {
      schema_version: 1, id: "ws-1", name: "old-home", next_seq: 3,
      active_project: "proj-1",
      projects: [ { id: "proj-1", name: "Alpha", path: projdir },
                  { id: "proj-2", name: "Beta", path: other } ],
      nav: { selected_path: "", expanded: [] },
      docs: studio_docs.to_meta(dm)
    }
    old_session = {
      schema_version: 1, workspace: old_ws, active_workspace: "ws-1", next_ws: 2,
      window: studio_model.default_window(), panes: studio_model.default_panes(),
      recent_files: []
    }
    persist.write_atomic(home + "/session.json", old_session)

    banner("launching the old home")
    app = studio.launch(home)
    print "diagnostics: " + diagnosed(app)
    print "workspaces: " + wsnames(app)
    wsline(app)
    print "hidden: " + studio_ui.hidden_docs(app)
    for each t in studio_ui.tab_rows(app)
      print "   " + docline(app, t.doc_id)
    end for
    kept{file} = home + "/session-v1.json"
    print "the old session is kept beside it=" + string(exists(kept))

    banner("saved, and launched again")
    saved = studio.persist(app)
    app = studio.launch(home)
    print "diagnostics: " + diagnosed(app)
    print "workspaces: " + wsnames(app)
    wsline(app)
    print "hidden: " + studio_ui.hidden_docs(app)
    for each t in studio_ui.tab_rows(app)
      print "   " + docline(app, t.doc_id)
    end for
    print "the old session is kept beside it=" + string(exists(kept))
  end if

  ' ---- projtabs: tabs belong to the WORKSPACE, not to a project -----------
  '
  ' This case used to hold the opposite: the notebook followed the browser,
  ' and clicking one project hid the other's tabs. A workspace now holds its
  ' tabs itself (docs/ROADMAP.md, "Workspaces"), so clicking a root changes
  ' which tree is shown and NOTHING about the tabs -- and no document is
  ' hidden, so none needs counting. (Tabs hidden by another WORKSPACE are
  ' `ui_workspaces`'s.)
  if mode = "projtabs" then
    other = projdir + "/../ui_projtabs_beta"
    persist.ensure_dir(other)
    bf{file} = other + "/beta.bas"
    write(bf, "print \"beta\"\n")

    banner("two projects, a file open in each")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    r = studio_ui.adopt_folder(app, other)
    app = act("open the second folder", r)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "beta.bas"))
    app = r.app
    print "documents open: " + count(app.dm.docs)
    print "tabs shown:     " + tabnames(app)
    print "active:         " + leafof(studio_docs.active_doc(app.dm).path)
    print "hidden:         " + studio_ui.hidden_docs(app)

    banner("clicking the first root")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "project", "Alpha"))
    app = act("click Alpha", r)
    print "documents open: " + count(app.dm.docs)
    print "tabs shown:     " + tabnames(app)
    print "active:         " + leafof(studio_docs.active_doc(app.dm).path)
    print "hidden:         " + studio_ui.hidden_docs(app)

    banner("switching roots leaves every tab and its unsaved text")
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "print \"edited in Alpha\"\n")
    print "Alpha's file is dirty=" + studio_docs.is_dirty(studio_docs.active_doc(app.dm))
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "project", "ui_projtabs_beta"))
    app = r.app
    print "away: tabs shown=" + tabnames(app) + " hidden=" + studio_ui.hidden_docs(app)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "project", "Alpha"))
    app = r.app
    back = studio_docs.active_doc(app.dm)
    print "back: tabs shown=" + tabnames(app) + " still dirty=" + studio_docs.is_dirty(back)
    print "text=" + back.content

    banner("a file opened under NO project is a tab too")
    loose = projdir + "/../ui_projtabs_loose.bas"
    lf{file} = loose
    write(lf, "print \"loose\"\n")
    ' project_id "" -- a loose file, belonging to no project.
    o = studio.open_from_browser(app, "", loose)
    app = o.app
    print "tabs shown: " + tabnames(app)
  end if

  ' ---- sqlconn: which database a .sql cell runs against ---------------------
  '
  ' The file NAMES its connection and the project says what that name means.
  ' In the file rather than in a picker, because opening somebody else's .sql
  ' must not silently point it at your database -- a picker remembers what YOU
  ' chose last; a line in the file travels with it and shows up in the diff.
  '
  ' Every refusal is named, so the status line can say which of the four things
  ' is wrong instead of "cannot run".
  if mode = "sqlconn" then
    pf{file} = projdir + "/.gstudio.json"
    sf{file} = projdir + "/notes.sql"

    banner("a project that declares nothing")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"name\":\"Alpha\"}")
    write(sf, "select 1;\n")
    o = studio.open_from_browser(app, "proj-1", projdir + "/notes.sql")
    app = o.app
    conn(app)

    banner("one connection, and a file that names none")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    conn(app)

    banner("two connections, and a file that names none — a question, not a guess")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"},\"reporting\":{\"driver\":\"sqlite\",\"path\":\"data/rep.db\"}}}")
    conn(app)

    banner("and the same two with the file naming one")
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "-- @database reporting\n\nselect 1;\n")
    conn(app)

    banner("naming one the project does not declare")
    app = studio.edit_document(app, id, "-- @database nosuch\n\nselect 1;\n")
    conn(app)

    banner("a driver Studio has no module for")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"oracle\",\"path\":\"x\"}}}")
    app = studio.edit_document(app, id, "select 1;\n")
    conn(app)

    banner("and an entry with no driver at all")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"path\":\"x\"}}}")
    conn(app)

    banner("a .sql file under NO project")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    loose = projdir + "/../ui_sqlconn_loose.sql"
    lf{file} = loose
    write(lf, "select 1;\n")
    o = studio.open_from_browser(app, "", loose)
    app = o.app
    conn(app)

    banner("what counts as a .sql document")
    for each p in ["notes.sql", "NOTES.SQL", "notes.sql.txt", "notes.bas", "sql"]
      print "  " + p + " -> " + studio_ui.is_sql(p)
    end for
  end if

  ' ---- sqlpg: a .sql document run against a real PostgreSQL ----------------
  '
  ' OPT-IN, and deliberately so. Every other tier in this suite builds what it
  ' needs in a temp directory and takes it away again; this one connects to a
  ' database SERVER that belongs to somebody, creates a table on it and drops
  ' it. A test suite that does that to a developer's machine because it
  ' happened to find a socket open is not a test suite anyone should trust, so
  ' `GBASIC_STUDIO_TEST_PG` has to NAME the connection before this runs at all.
  ' It holds the `databases` entry verbatim, e.g.
  '     {"driver":"pg","host":"/var/run/postgresql","database":"postgres","user":"me"}
  '
  ' What it prints is only what the SQL determines. The host, the database and
  ' the role are whoever ran it, and a golden cannot hold those -- so the
  ' connection LINE, which `ui_sqlcred` asserts in full against a fixture, is
  ' not printed here. What is asserted here is the half a fixture cannot reach:
  ' that a real PostgreSQL round trip comes back as ordinary per-cell results.
  if mode = "sqlpg" then
    entry = env("GBASIC_STUDIO_TEST_PG")
    pf{file} = projdir + "/.gstudio.json"
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"pgtest\":" + entry + "}}")

    ' TEMP tables, which is not a way of tiptoeing around the server -- it is
    ' the strongest form this test can take. A temp table exists only inside
    ' the session that made it, so a `select` in the third cell finding two
    ' rows PROVES the three statements shared one connection, which is the
    ' whole claim Run All makes and the one a per-cell child would break. It
    ' also needs no privilege beyond connecting, and it is gone the moment the
    ' child exits -- so this leaves nothing behind on anybody's server.
    sf{file} = projdir + "/pg.sql"
    write(sf, "-- @database pgtest\n\ncreate temp table gbstudio_widgets (id integer primary key, label text);\n\ninsert into gbstudio_widgets (id, label) values (1, 'left'), (2, 'right');\n\nselect id, label from gbstudio_widgets order by id;\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "pg.sql"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("a schema built on a real server, in one child on one connection")
    app = runall(app)
    app = walk(app, id, [3, 5, 7])

    ' `$1` must not open a dollar-quoted body, or one parameter placeholder
    ' swallows the rest of the file into a single statement. PostgreSQL is the
    ' engine that has both, which makes it the one that can tell them apart.
    banner("a dollar-quoted body and a parameter placeholder are different things")
    app = studio.edit_document(app, id, "-- @database pgtest\n\nselect $$a ; b$$ as quoted;\n\nselect 1 where 1 = 2;\n")
    app = runall(app)
    app = walk(app, id, [3, 5])

    ' The engine's own message, at the line of the USER'S file -- never the
    ' scratch path or the generated program's line numbers.
    banner("and an engine error is addressed to the cell it came from")
    app = studio.edit_document(app, id, "-- @database pgtest\n\nselect 1 as ok;\n\nselect * from gbstudio_nosuch;\n")
    app = runall(app)
    c = studio_ui.sync_cursor(app, id, 4, 0)
    app = c.app
    print "  with the caret on line 5: <" + studio_ui.error_body(app) + ">"

    ' And the temp table is gone, because the child that made it is. Running
    ' the same file again finds nothing to collide with -- which is also why
    ' this tier can be run twice in a row on the same server.
    banner("and the next run starts from nothing, because the session ended")
    app = studio.edit_document(app, id, "-- @database pgtest\n\nselect count(*) as n from pg_class where relname = 'gbstudio_widgets';\n")
    app = runall(app)
    app = walk(app, id, [3])
  end if

  ' ---- snippets: a builder that writes the code instead of running it ------
  '
  ' The whole point, and the reason it needs so little machinery: a builder
  ' RENDERS a statement into the document and stops. The Run that was already
  ' there runs it, the scanner makes it a cell, the cell gets an id and a
  ' result -- and the user is left holding the statement rather than holding
  ' the effect of one they never saw.
  if mode = "snippets" then
    pf{file} = projdir + "/.gstudio.json"
    sf{file} = projdir + "/work.sql"
    write(sf, "-- @database prod\n\nselect 1;\n")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"database\":\"acme\",\"user\":\"matthew\"}}}")
    o = studio.open_from_browser(app, "proj-1", projdir + "/work.sql")
    app = o.app
    id = studio_docs.active_doc(app.dm).id

    ' `pg` and `sqlite` reach exactly one engine each, so those are derived.
    ' `odbc` is a TRANSPORT -- the same driver name reaches SQL Server,
    ' MariaDB, Oracle and SQLite -- so it has to be declared, and offering a
    ' T-SQL login statement to somebody connected to MariaDB is the class of
    ' wrong answer that looks right until it runs.
    banner("which engine a connection speaks")
    for each c in [{ driver: "pg" }, { driver: "sqlite" }, { driver: "odbc" },
                   { driver: "odbc", engine: "mssql" }, { driver: "odbc", engine: "MariaDB" },
                   { driver: "pg", engine: "postgres" }]
      e = studio_ui.sql_engine(c)
      if e = "" then
        e = "(not said)"
      end if
      said = studio_sql._sfield(c, "engine")
      if said = "" then
        said = "-"
      end if
      print "  driver=" + c.driver + " engine=" + said + " -> " + e
    end for

    banner("what PostgreSQL is offered")
    snips(app)

    banner("and SQLite, which has no users at all")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    snips(app)

    banner("SQL Server, once the connection says so")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"odbc\",\"dsn\":\"ERP\"}}}")
    snips(app)
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"odbc\",\"dsn\":\"ERP\",\"engine\":\"mssql\"}}}")
    snips(app)

    banner("insert one, and it is just text in the file")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"database\":\"acme\",\"user\":\"matthew\"}}}")
    c = studio_ui.sync_cursor(app, id, 2, 0)
    app = c.app
    app = ins(app, "sql.pg.create_role", { role: "reporting", password: "hunter2" })
    print studio_docs.active_doc(app.dm).content

    ' And it is a CELL, with an id, which Run would run -- the caret was moved
    ' to its first line, so the strip names the statement that was just
    ' written rather than the one it was written above.
    banner("the inserted statement is an ordinary cell")
    print "  " + studio_ui.section_label(app)
    v = studio_ui.view_for(app)
    app = v.app
    for each sec in v.st.sections
      print "  " + sec.id + " [" + sec.sql_tier + "] lines " + sec.start_line + "-" + sec.end_line
    end for

    ' A template holding two statements stays two statements. SQL Server's
    ' LOGIN and USER are genuinely two things -- a login with no user in the
    ' database can connect and see nothing -- and a builder that hid the
    ' second would be teaching the wrong shape.
    banner("a template that is two statements becomes two cells")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"odbc\",\"dsn\":\"ERP\",\"engine\":\"mssql\"}}}")
    app = studio.edit_document(app, id, "-- @database prod\n\nselect 1;\n")
    c = studio_ui.sync_cursor(app, id, 2, 0)
    app = c.app
    app = ins(app, "sql.mssql.create_login", { login: "app", password: "hunter2" })
    v = studio_ui.view_for(app)
    app = v.app
    print "  cells: " + count(v.st.sections)
    for each sec in v.st.sections
      nm = "-"
      if sec.name != nothing then
        nm = sec.name
      end if
      print "    " + sec.id + " [" + sec.sql_tier + "] " + nm
    end for

    ' Substitution is LITERAL -- it has to be, because a template is never
    ' evaluated -- so a value carrying a quote or a semicolon changes the
    ' SHAPE of the statement rather than filling a hole in it. Refused by
    ' name, not escaped: the right escape depends on where the hole is, and
    ' any single rule would be silently wrong somewhere.
    banner("a value that would change the statement's shape")
    for each v in ["O'Brien", "a;b", "x--y", "he said \"hi\"", "ordinary"]
      r = studio_ui.insert_snippet(app, "sql.pg.create_role", { role: "r", password: v })
      print "  password <" + v + "> -> " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    end for

    banner("and a hole with nothing to put in it")
    r = studio_ui.insert_snippet(app, "sql.pg.create_role", { role: "r" })
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)
    r = studio_ui.insert_snippet(app, "sql.nosuch", {})
    print "  " + r.action + ": " + studio_ui.action_notice(r.action, r.detail)

    banner("a gBASIC file is offered none of this")
    gf{file} = projdir + "/main.bas"
    write(gf, "program main(args)\n  print 1\nend program\n")
    o = studio.open_from_browser(app, "proj-1", projdir + "/main.bas")
    app = o.app
    snips(app)
    print "  shows the button: " + studio_ui.shows_snippets(app)
  end if

  ' ---- sqlodbc: a .sql document run through ODBC, for real -----------------
  '
  ' The whole slice against a live driver: a project declares an ODBC
  ' connection by its PARTS, the password is in the encrypted store, Studio
  ' joins the parts into a connection string, puts the password in the CHILD'S
  ' ENVIRONMENT, runs every cell in one child on one connection, and files a
  ' result under each statement.
  '
  ' Through the SQLite3 ODBC driver, because that one runs anywhere -- gBASIC's
  ' own odbc cookbook does the same, and for the same reason. Nothing about the
  ' shape is SQLite-specific: the fixture below is a FreeTDS connection to SQL
  ' Server one `.gstudio.json` apart, which is why the driver and the options
  ' go in as declared fields rather than as a string somebody typed.
  '
  ' It is the ONLY tier that proves the credential path end to end. `ui_sqlcred`
  ' asserts where a password comes from; this asserts where it goes -- into the
  ' environment of one child, and not into the program on disk.
  if mode = "sqlodbc" then
    dbpath = projdir + "/data/odbc.db"
    persist.ensure_dir(projdir + "/data")
    old{file} = dbpath
    if exists(old) then
      delete(old)
    end if
    pf{file} = projdir + "/.gstudio.json"
    ' The connection by its PARTS. A password cannot be one of them: this file
    ' is committed, and there is no way to keep one field of a typed-out
    ' connection string out of a git repository.
    spec = "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"erp\":{"
    spec = spec + "\"driver\":\"odbc\",\"odbc_driver\":\"SQLite3\","
    spec = spec + "\"database\":\"" + dbpath + "\",\"user\":\"app\"}}}"
    write(pf, spec)

    key = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
    app.secret_key = studio_secrets.key_from_hex(key)
    sp = studio_secrets.put(app.paths.home, app.secret_key, "db:erp", "hunter2")
    print "stored a password for the connection: ok=" + sp.ok

    sf{file} = projdir + "/erp.sql"
    write(sf, "-- @database erp\n\ndrop table if exists widgets;\n\ncreate table widgets (id integer primary key, label varchar(20));\n\ninsert into widgets (id, label) values (1, 'left');\n\nselect id, label from widgets order by id;\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "erp.sql"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("what the window can say about it, and what it will not")
    dbline(app, projdir)

    ' Launched but not yet driven, so the scratch file is still there to read.
    ' This is the assertion the whole design is for: the program on disk names
    ' the variable, and only the child's environment holds the value.
    banner("the password is in the child's environment and nowhere else")
    rr = studio_ui.run_all(app)
    app = rr.app
    print "  action=" + rr.action + " active=" + rr.active
    sess = app.exec.session
    gen{file} = sess.prefix_path
    text = read(gen)
    print "  child env: " + join(keys(sess.env), ", ")
    print "  the child is handed the password:      " + (sess.env[studio_sql.password_var()] = "hunter2")
    print "  the program on disk contains it:       " + (find(text, "hunter2") != nothing)
    print "  the program on disk reads it from env: " + (find(text, "env(\"GBSTUDIO_DB_PASSWORD\")") != nothing)
    t = studio_ui.tick_run(app)
    app = t.app
    while t.active
      t = studio_ui.tick_run(app)
      app = t.app
    end while
    print "  " + studio_ui.exec_summary(app)

    banner("one result per cell, from one connection")
    app = walk(app, id, [3, 5, 7, 9])

    ' `odbc.exec` REFUSES a statement that returns rows, so the read/write tier
    ' decides more here than it does for sqlite or pg: a statement Studio
    ' called a write and the driver hands rows back for is the driver's error,
    ' not a silent one.
    banner("and a statement the engine refuses says so, at its own line")
    app = studio.edit_document(app, id, "-- @database erp\n\nselect id from widgets;\n\nselect * from nosuchtable;\n")
    app = runall(app)
    c = studio_ui.sync_cursor(app, id, 4, 0)
    app = c.app
    print "  with the caret on line 5: <" + studio_ui.error_body(app) + ">"

    ' STU-17 against a LIVE driver, which is the only way the catalog claims
    ' can be checked. `odbc.tables` / `odbc.columns` / `odbc.primary_keys` read
    ' through the driver manager rather than through `information_schema`, and
    ' every normalisation this asserts -- TABLE_SCHEM with no A, the numeric
    ' NULLABLE, TYPE_NAME over DATA_TYPE, and a qualifier that is absent rather
    ' than empty -- is a claim about what a real driver returns.
    banner("the catalog, through the same connection")
    app = studio.edit_document(app, id, "-- @database erp\n\nselect 1;\n")
    st = studio_ui.schema_tables(app)
    print "  ok=" + string(st.ok) + " why=" + st.why
    print "  asked: " + st.source
    for each tb in st.tables
      print "    " + studio_schema.table_label(tb)
    end for
    pick = nothing
    for each tb in st.tables
      if tb.name = "widgets" then
        pick = tb
      end if
    end for
    sc = studio_ui.schema_columns(app, pick)
    print "  ok=" + string(sc.ok) + " why=" + sc.why
    for each q in split(sc.source, "\n")
      print "  asked: " + q
    end for
    for each col in sc.columns
      print "    " + col.position + ". " + studio_schema.column_label(col)
    end for
    ' SQLite reports a primary key as NULLABLE through ODBC, which is wrong, so
    ' Studio declines to state nullability on this engine at all rather than
    ' repeating it. The `engine` that decides this is DECLARED, which is the
    ' same field the SQL builders read.
    print "  nullability is reported: " + string(sc.columns[0].nullable != "")
  end if

  ' ---- sqlcred: where a database password comes from -----------------------
  '
  ' Its own tier because two of its cases read the ENCRYPTED STORE, and
  ' `crypto` is behind HAVE_LIBCRYPTO -- a build without it would answer
  ' "unusable" where this answers "ready", and a byte-exact golden cannot hold
  ' both. `run_studio.sh` probes and skips, the same shape as the sqlite probe
  ' that guards `ui_sqlrun`.
  if mode = "sqlcred" then
    pf{file} = projdir + "/.gstudio.json"
    sf{file} = projdir + "/notes.sql"
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"name\":\"Alpha\"}")
    write(sf, "select 1;\n")
    o = studio.open_from_browser(app, "proj-1", projdir + "/notes.sql")
    app = o.app
    id = studio_docs.active_doc(app.dm).id

    '
    ' `.gstudio.json` is COMMITTED, so it names connections and not
    ' credentials. Three sources, tried in the order of how private they are,
    ' and the window says every time which one answered -- because the
    ' connection is named in a comment three lines up and the credential is in
    ' none of the places a user can see.
    key = "00112233445566778899aabbccddeeff00112233445566778899aabbccddeeff"
    app.secret_key = studio_secrets.key_from_hex(key)
    print ""
    print "the secret store on this build: " + studio_secrets.state_for(app.secret_key)

    banner("PostgreSQL, with no credential anywhere")
    ' Not a refusal. A unix-socket server with peer auth, a ~/.pgpass and a DSN
    ' whose credentials live in odbc.ini all connect with no password at all --
    ' measured against a real local PostgreSQL. Refusing here would break the
    ' case that already works, and the engine's own error names the role and
    ' the auth method better than Studio could.
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"port\":5432,\"database\":\"acme\",\"user\":\"matthew\"}}}")
    app = studio.edit_document(app, id, "-- @database prod\n\nselect 1;\n")
    dbline(app, projdir)
    connectline(app)

    banner("a password in the project file — honoured, and said out loud")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"database\":\"acme\",\"user\":\"matthew\",\"password\":\"in-the-repo\"}}}")
    dbline(app, projdir)
    connectline(app)

    banner("an environment variable the file NAMES — never one Studio guessed")
    ' Studio does not reach for PGPASSWORD on its own. A variable nobody wrote
    ' down is the hidden magic this project keeps refusing, and libpq reads
    ' PGPASSWORD and ~/.pgpass by itself anyway -- a password Studio never
    ' touches is a password Studio cannot spill.
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"database\":\"acme\",\"user\":\"matthew\",\"password\":\"in-the-repo\",\"password_env\":\"GBSTUDIO_TEST_DBPASS\"}}}")
    dbline(app, projdir)

    banner("and the secret store beats both")
    sp = studio_secrets.put(app.paths.home, app.secret_key, "db:prod", "from-the-store")
    print "  stored: ok=" + sp.ok
    dbline(app, projdir)

    banner("a connection naming its own entry, because names collide across projects")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"prod\":{\"driver\":\"pg\",\"host\":\"db.example\",\"database\":\"acme\",\"user\":\"matthew\",\"secret\":\"acme-prod\"}}}")
    dbline(app, projdir)
    sp = studio_secrets.put(app.paths.home, app.secret_key, "acme-prod", "named-outright")
    dbline(app, projdir)

    banner("SQL Server through ODBC — the string is BUILT, never typed")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"erp\":{\"driver\":\"odbc\",\"odbc_driver\":\"FreeTDS\",\"server\":\"sql.example\",\"port\":1433,\"database\":\"sales\",\"user\":\"sa\",\"options\":{\"TDS_Version\":\"7.4\",\"ClientCharset\":\"UTF-8\"}}}}")
    app = studio.edit_document(app, id, "-- @database erp\n\nselect 1;\n")
    dbline(app, projdir)
    sp = studio_secrets.put(app.paths.home, app.secret_key, "db:erp", "hunter2")
    dbline(app, projdir)
    connectline(app)

    banner("SQLite has nobody to authenticate to")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    app = studio.edit_document(app, id, "-- @database app\n\nselect 1;\n")
    dbline(app, projdir)

    banner("a password an ODBC connection string cannot carry")
    for each pw in ["hunter2", "p;wd", "p}wd"]
      print "  " + pw + " -> ok=" + studio_sql.odbc_password_ok(pw)
    end for
    print "  " + studio_ui.action_notice("bad-password", "erp")

  end if

  ' ---- sqlrun: a .sql cell actually runs -----------------------------------
  '
  ' The whole slice, against a REAL SQLite file: the scanner splits the
  ' document into cells, the caret picks one, the project says which database,
  ' Studio generates a program, a child runs it, and what comes back is an
  ' ordinary result. Nothing downstream of the run knows this was SQL --
  ' `rows` is a captured variable like any other, which is why the results
  ' pane and the table offer needed no SQL in them.
  '
  ' A cell runs ALONE. There is no prefix to replay: the database holds the
  ' state, and re-running the inserts above the cursor would duplicate rows.
  if mode = "schema" then
    pf{file} = projdir + "/.gstudio.json"
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    persist.ensure_dir(projdir + "/data")
    sf{file} = projdir + "/work.sql"
    write(sf, "-- @database app\n\nselect 1;\n")

    ' Build the database the way a user would -- by running SQL through
    ' Studio -- so what the schema read finds is what a run put there, and
    ' nothing was placed behind its back.
    setup{file} = projdir + "/setup.sql"
    write(setup, "-- @database app\n\ncreate table customers (id integer primary key, name text not null, note text default 'none');\n\ncreate table orders (id integer primary key, customer_id integer, total real);\n\ncreate view big_orders as select * from orders where total > 100;\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "setup.sql"))
    app = r.app
    app.clock_fixed = 1000
    app = runall(app)

    banner("the tables this connection has")
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "work.sql"))
    app = r.app
    t = studio_ui.schema_tables(app)
    print "ok=" + string(t.ok) + " why=" + t.why
    print "asked: " + t.source
    for each tb in t.tables
      print "  " + studio_schema.table_label(tb)
    end for

    banner("and the columns of one of them")
    pick = nothing
    for each tb in t.tables
      if tb.name = "customers" then
        pick = tb
      end if
    end for
    c = studio_ui.schema_columns(app, pick)
    print "ok=" + string(c.ok) + " why=" + c.why
    print "asked: " + c.source
    for each col in c.columns
      print "  " + col.position + ". " + studio_schema.column_label(col)
    end for

    banner("the program it ran is on disk, and carries no password")
    doc = studio_docs.active_doc(app.dm)
    ptext = read_file_text(app.paths.home + "/scratch/schema-" + doc.id + ".bas")
    ' The connect line holds the project's absolute path, which is a different
    ' string on every machine. Reduced to <project> rather than dropped: that
    ' the SQLite path was resolved against the PROJECT is the thing worth
    ' asserting about it.
    for each ln in split(ptext, "\n")
      if ln != "" then
        print "  " + replace(ln, projdir, "<project>")
      end if
    end for

    banner("a document with no connection refuses by the same names a run does")
    lf{file} = projdir + "/loose.txt"
    write(lf, "not sql\n")
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "loose.txt"))
    app = r.app
    bad = studio_ui.schema_tables(app)
    print "  ok=" + string(bad.ok) + " why=" + bad.why
    print "  shows_schema=" + string(studio_ui.shows_schema(app))
  end if

  ' G-SQL as a fourth driver: a `.sql` notebook runs against it, and the
  ' schema browser reads it through gBASIC's catalog, which answers under
  ' ODBC's names. The database is made EMPTY by a gBASIC program, as a
  ' user's own would make it (a connection without `create` is refused), and
  ' its tables by running SQL through Studio.
  if mode = "schemagsql" then
    pf{file} = projdir + "/.gstudio.json"
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"shop\":{\"driver\":\"gsql\",\"path\":\"data/shop.gsql\"}}}")
    persist.ensure_dir(projdir + "/data")
    mk{file} = projdir + "/make.bas"
    write(mk, "load gsql\nprogram main(args)\n  db = gsql.connect(\"data/shop.gsql\", { create: true })\n  gsql.close(db)\nend program\n")
    made = process.run({ command: env("GBASIC"), args: ["make.bas"], cwd: projdir, timeout: 30 })
    print "made the empty database: " + string(made.ok)
    sf{file} = projdir + "/work.sql"
    write(sf, "-- @database shop\n\nselect 1;\n")
    setup{file} = projdir + "/setup.sql"
    write(setup, "-- @database shop\n\ncreate table customer (id integer primary key, name string not null, city string default 'Rome');\n\ncreate table invoice (id integer primary key, customer integer references customer(id), total money);\n\ncreate view big as select id from invoice;\n\ninsert into customer (id, name) values (1, 'Acme');\n\nselect id, name from customer;\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "setup.sql"))
    app = r.app
    app.clock_fixed = 1000
    print "connection: " + replace(studio_ui.connection_line(studio_ui.sql_connection(app, studio_docs.active_doc(app.dm))), projdir, "<project>")
    print "engine: " + studio_ui.sql_engine(studio_ui.sql_connection(app, studio_docs.active_doc(app.dm)).conn)
    app = runall(app)

    banner("the tables, asked of the catalog")
    r = studio_ui.activate_row(app, studio_ui.nav_rows(app), row_index(studio_ui.nav_rows(app), "file", "work.sql"))
    app = r.app
    t = studio_ui.schema_tables(app)
    print "ok=" + string(t.ok) + " why=" + t.why
    print "asked: " + t.source
    for each tb in t.tables
      print "  " + studio_schema.table_label(tb)
    end for

    banner("the columns of one, its key, and what may be null")
    pick = nothing
    for each tb in t.tables
      if tb.name = "invoice" then
        pick = tb
      end if
    end for
    c = studio_ui.schema_columns(app, pick)
    print "ok=" + string(c.ok) + " why=" + c.why
    print "asked: " + c.source
    for each col in c.columns
      print "  " + col.position + ". " + studio_schema.column_label(col)
    end for
    for each tb in t.tables
      if tb.name = "customer" then
        cu = studio_ui.schema_columns(app, tb)
        for each col in cu.columns
          print "  customer " + col.position + ". " + studio_schema.column_label(col)
        end for
      end if
    end for

    banner("the program it ran")
    doc = studio_docs.active_doc(app.dm)
    ptext = read_file_text(app.paths.home + "/scratch/schema-" + doc.id + ".bas")
    for each ln in split(ptext, "\n")
      if ln != "" then
        print "  " + replace(ln, projdir, "<project>")
      end if
    end for

    banner("Insert writes every column, never select *")
    ins = studio_ui.insert_schema_select(app, pick, c.columns)
    app = ins.app
    print "  " + ins.action + " " + ins.detail
    for each ln in split(studio_docs.active_doc(app.dm).content, "\n")
      print "  | " + ln
    end for
  end if

  if mode = "sqlrun" then
    pf{file} = projdir + "/.gstudio.json"
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"databases\":{\"app\":{\"driver\":\"sqlite\",\"path\":\"data/app.db\"}}}")
    persist.ensure_dir(projdir + "/data")
    sf{file} = projdir + "/schema.sql"
    write(sf, "-- @database app\n\ncreate table customers (id int, name text);\n\ninsert into customers values (1, 'Acme');\n\nselect id, name from customers order by id;\n\nselect * from nosuch;\n")

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "schema.sql"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id

    banner("the document splits into cells, each with an id and a tier")
    v = studio_ui.view_for(app)
    app = v.app
    for each sec in v.st.sections
      print "  " + sec.id + "  " + sec.kind + " [" + sec.sql_tier + "]  lines " + sec.start_line + "-" + sec.end_line
    end for

    ' Which cell the caret is in, including the places it is in NONE of them.
    ' Single-line cells make the gaps far likelier than gBASIC's multi-line
    ' blocks do: the caret sits just past a `;` every time you finish typing
    ' one. A gap resolves BACKWARDS, to the statement it follows, which is the
    ' one the user just wrote.
    banner("where the caret lands, gaps included")
    for each probe in [[1, 1], [3, 1], [3, 44], [4, 1], [5, 1], [9, 22], [10, 1]]
      c = studio_ui.sync_cursor(app, id, probe[0] - 1, probe[1] - 1)
      app = c.app
      print "  line " + probe[0] + " col " + probe[1] + " -> " + studio_ui.section_label(app)
    end for

    banner("run the create, then the insert")
    app = sqlrun(app, id, 3)
    app = sqlrun(app, id, 5)

    banner("run the select: its rows are an ordinary captured variable")
    app = sqlrun(app, id, 7)
    tb = table_block(app, "rows")
    app = tb.app
    print "  the table under the select: " + tb.id
    ot = studio_ui.open_block_table(app, tb.id)
    app = ot.app
    print "  grid: " + ot.caption
    src = ot.src
    print "  columns: " + join(src.cols, " | ")
    i = 0
    while i < src.known
      cells = []
      ci = 0
      while ci < count(src.cols)
        cr = studio_table.cell(src, i, ci)
        src = cr.src
        cells = append(cells, cr.text)
        ci = ci + 1
      end while
      print "  row " + i + ": " + join(cells, " | ")
      i = i + 1
    end while

    ' The engine's own message, at the line of the DOCUMENT the statement is
    ' on. The child reports a position in a program Studio generated in a
    ' scratch directory, and neither that path nor its line numbers belong in
    ' a window about the user's file.
    banner("an engine error comes back addressed to the cell it came from")
    app = sqlrun(app, id, 9)
    print "  errors: <" + studio_ui.error_body(app) + ">"

    banner("and the whole run is a durable result like any other")
    print studio_ui.results_body(app)

    ' The connection is resolved BEFORE anything is generated, and its refusal
    ' is what the status line says. A cell that cannot name a database is not
    ' a cell that failed to run.
    ' Run All: every cell, in order, against ONE connection. That is the whole
    ' difference from pressing Run four times -- a schema rebuilt from nothing
    ' and a transaction spanning cells both only mean anything to the session
    ' that ran the statements before them, and a child per cell would connect
    ' four times and roll the `begin` back before the second statement.
    banner("Run All: a schema rebuilt from the top, in one child")
    bf{file} = projdir + "/rebuild.sql"
    write(bf, "-- @database app\n\ndrop table if exists widgets;\n\ncreate table widgets (id integer primary key, label text);\n\ninsert into widgets (id, label) values (1, 'left'), (2, 'right');\n\nselect id, label from widgets order by id;\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "rebuild.sql"))
    app = r.app
    bid = studio_docs.active_doc(app.dm).id
    app = runall(app)

    ' ONE RESULT PER CELL. Every statement reported itself the moment it
    ' completed, so a run that rebuilt the schema leaves a result under each of
    ' the statements that did it -- and the panes, which follow the caret, have
    ' something to show wherever it lands. That is the notebook picture.
    app = walk(app, bid, [3, 5, 7, 9])

    ' Again, unchanged. A rebuild you cannot re-run is not a rebuild, and
    ' `drop table if exists` is what makes it one -- Studio adds nothing to the
    ' user's SQL to achieve that.
    banner("and again, because a rebuild that only works once is not one")
    app = runall(app)

    ' Nothing CATCHES: gBASIC cannot catch a raise and a database error is one,
    ' so the run ends where it failed and the statements after it never
    ' execute. For a schema rebuild that is the behaviour you want, and the
    ' attribution names the cell it stopped at -- which is a different fact
    ' from the cell the result is filed against.
    banner("a run stops at the statement that fails, and says which")
    app = studio.edit_document(app, bid, "-- @database app\n\ndrop table if exists widgets;\n\ncreate table widgets (id integer primary key, label text);\n\ninsert into nosuchtable (id) values (1);\n\nselect id, label from widgets order by id;\n")
    app = runall(app)
    ' The panes are keyed to the CARET (STU-5A'), so the message is where the
    ' failure is -- which is what the status line just said to do.
    c = studio_ui.sync_cursor(app, bid, 6, 0)
    app = c.app
    print "  with the caret on line 7: <" + studio_ui.error_body(app) + ">"
    ' And the two cells ABOVE it did run, and say so. The one BELOW it never
    ' started and has no result from this run at all -- it still shows the one
    ' the last Run All gave it, which is the truth about that statement: it has
    ' not been re-run. A result reading "not run" would be a row in a history
    ' about an execution that did not happen.
    app = walk(app, bid, [3, 5, 7, 9])

    banner("Run All is offered for a .sql document and for nothing else")
    print "  rebuild.sql -> " + studio_ui.shows_run_all(app)
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    print "  main.bas    -> " + studio_ui.shows_run_all(app)
    ra = studio_ui.run_all(app)
    app = ra.app
    print "  -> " + ra.action + "  status=" + studio_ui.action_notice(ra.action, safe_detail(ra.detail))

    banner("a project that declares no database refuses by name")
    write(pf, "{\"schema_version\":1,\"id\":\"gsp-1-1\",\"name\":\"Alpha\"}")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "schema.sql"))
    app = r.app
    c = studio_ui.sync_cursor(app, id, 6, 0)
    app = c.app
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    print "  -> " + r.action + "  status=" + studio_ui.action_notice(r.action, r.detail)
    ra = studio_ui.run_all(app)
    app = ra.app
    print "  -> Run All: " + ra.action + "  status=" + studio_ui.action_notice(ra.action, ra.detail)
  end if

  ' ---- filetypes: a project is not only its .bas files ---------------------
  ' Studio opens a README, a Makefile, a JSON fixture — they are part of the
  ' project. But every document was handed to `source_outline` regardless, so
  ' opening README.md answered "this file does not parse — error 1:1 unexpected
  ' token" and marked line 1 in the gutter. A pane asserting that a markdown
  ' document is broken gBASIC is worse than a pane saying nothing.
  if mode = "filetypes" then
    print "-- what counts as gBASIC --"
    ' The suffixes are gbasic.lang's own globs, so the thing Studio runs and the
    ' thing the editor highlights cannot drift apart.
    print "  main.gbas       -> " + studio_ui.is_gbasic("main.gbas")
    print "  main.bas        -> " + studio_ui.is_gbasic("main.bas")
    print "  OLD.GBAS        -> " + studio_ui.is_gbasic("OLD.GBAS")
    print "  what Studio makes: " + studio_ui.gbasic_ext() + ", New Project's file: " + studio_ui.main_file()
    print "  lib/thing.gb    -> " + studio_ui.is_gbasic("lib/thing.gb")
    ' Case-insensitive: the only thing a case-sensitive check would decide is
    ' whether Studio can run README.BAS, and it can.
    print "  SHOUT.BAS       -> " + studio_ui.is_gbasic("SHOUT.BAS")
    print "  README.md       -> " + studio_ui.is_gbasic("README.md")
    print "  Makefile        -> " + studio_ui.is_gbasic("Makefile")
    ' Suffix, not substring: these two were the ways a looser check went wrong.
    print "  notes.bas.txt   -> " + studio_ui.is_gbasic("notes.bas.txt")
    print "  dialect.basic   -> " + studio_ui.is_gbasic("dialect.basic")

    mf{file} = projdir + "/NOTES.md"
    write(mf, "# Notes\n\nThis is *markdown*, and it is not a program.\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "NOTES.md"))
    app = r.app

    banner("a markdown file: open, editable, and NOT a broken program")
    print "strip:   " + studio_ui.section_label(app)
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "errors:  <" + studio_ui.error_body(app) + ">"
    em = studio_ui.error_marks(app)
    app = em.app
    print "gutter:  error marks=" + numlist(em.lines) + " section marks=" + numlist(studio_ui.section_marks(app).lines)
    r = studio_ui.run_section(app, 0, 0)
    app = r.app
    print "-> Run: " + r.action
    print "   status: " + studio_ui.action_notice(r.action, r.detail)

    banner("editing and saving one works exactly as before")
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "# Notes\n\nEdited.\n")
    print "dirty=" + studio_ui.dirty_count(app)
    sv = studio_ui.save_active(app, "")
    app = sv.app
    print "save: " + sv.action + " dirty=" + studio_ui.dirty_count(app)
    print "on disk=<" + read_file_text(projdir + "/NOTES.md") + ">"

    banner("and the .bas beside it is untouched by all of this")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    print "strip:   " + studio_ui.section_label(app)
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "section marks=" + numlist(studio_ui.section_marks(app).lines)
  end if

  ' ---- badsyntax: a file that does not parse, which says so ----------------
  ' `studio_sections.refresh` has recorded the parser's diagnostics since STU-3
  ' and nothing displayed them. A file that does not parse yields no sections,
  ' so the strip said "section: (none)", Run answered "the cursor is not inside
  ' a runnable section" — true, and useless, because the cursor is plainly
  ' inside a function — and the LINE AND COLUMN of the syntax error, the one
  ' actionable fact in the window, was thrown away on every keystroke.
  if mode = "badsyntax" then
    bf{file} = projdir + "/bad_syntax.bas"
    write(bf, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n\nprint add(2, 3)\nif x = then\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "bad_syntax.bas"))
    app = r.app
    app.clock_fixed = 1000

    banner("opened from cold: there are no sections because there is no parse")
    print "strip:   " + studio_ui.section_label(app)
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "errors:  <" + studio_ui.error_body(app) + ">"
    ' The gutter. 0-based, because a text buffer counts lines from 0 and the
    ' parser counts them from 1 — an off-by-one here puts the marker on the line
    ' above the mistake, which is worse than no marker.
    em = studio_ui.error_marks(app)
    app = em.app
    print "marks:   lines=" + numlist(em.lines) + " signature=" + em.signature
    sm = studio_ui.section_marks(app)
    app = sm.app
    print "         section marks=" + numlist(sm.lines) + " (none: there are no sections)"
    ' The caret is INSIDE add(). Blaming the cursor would send the user to move
    ' it, which cannot help.
    r = studio_ui.run_section(app, 3, 2)
    app = r.app
    print "-> Run with the caret inside add(): " + r.action
    print "   status: " + studio_ui.action_notice(r.action, r.detail)

    banner("the marks MOVE with the error and go when it is fixed")
    ' The signature is what the shell gates its redraw on, so these three values
    ' are the whole of "the gutter keeps up". A count would not do it: the first
    ' two errors are both one error, on different lines.
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "print \"one\"\n\nif q = then\n  return a + b\nend function\n")
    em = studio_ui.error_marks(app)
    app = em.app
    print "moved:   lines=" + numlist(em.lines) + " signature=" + em.signature
    app = studio.edit_document(app, id, "print \"one\"\n\nfunction add(a, b)\n  return a + b\nend function\n")
    em = studio_ui.error_marks(app)
    app = em.app
    print "fixed:   lines=" + numlist(em.lines) + " signature=<" + em.signature + ">"
    print "         section marks back=" + numlist(studio_ui.section_marks(app).lines)

    banner("a file that DOES parse is unaffected — no parse line, no heading count")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    ' Thread the view back, exactly as `studio_shell.refresh_run` does. A caller
    ' that drops it does not merely re-parse: on the NEXT failed parse there is
    ' no cached state to retain last-known-good sections from, so the state is
    ' rebuilt from the workspace and comes back empty. That is the difference
    ' between this case reaching `refused` (what the window does) and reaching
    ' `no-parse`.
    vw = studio_ui.view_for(app)
    app = vw.app
    print "strip:   " + studio_ui.section_label(app)
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "errors:  <" + studio_ui.error_body(app) + ">"

    banner("broken by TYPING into a file that parsed a moment ago")
    ' On a failed parse the state keeps its last-known-good sections — it must,
    ' or a user mid-keystroke would have every result renumbered out from under
    ' them — but they describe the OLD text, so the caret's new byte offset need
    ' not land in one. Either way the answer is the same sentence with the same
    ' address, which is the point: one fact, one message, however you got here.
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "print \"main\"\nif y = then\n")
    r = studio_ui.sync_cursor(app, id, 0, 0)
    app = r.app
    vw = studio_ui.view_for(app)
    app = vw.app
    print "sections retained=" + count(vw.st.sections) + " valid=" + vw.st.valid
    r = studio_ui.run_section(app, 0, 0)
    app = r.app
    print "-> Run: " + r.action
    print "   status: " + studio_ui.action_notice(r.action, r.detail)
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "errors:  <" + studio_ui.error_body(app) + ">"

    banner("REOPENED broken: restored anchors have no position, and no mark")
    ' What a relaunch meets: anchors saved while the file parsed, no cached
    ' view, and text that does not parse. The restored sections are
    ' anchor-only -- `start_line` 0 means "not known until a parse places it"
    ' -- and the failed parse keeps them. Marked anyway, that was line -1
    ' here and line 0 under Qt, which `qt.mark` REFUSES: the user's
    ' `./studio qt` raised out of the first render with a file left broken.
    app.view = nothing
    vw = studio_ui.view_for(app)
    app = vw.app
    placed = 0
    for each s in vw.st.sections
        if s.start_line > 0 then
            placed = placed + 1
        end if
    end for
    print "sections restored=" + count(vw.st.sections) + " placed=" + placed + " valid=" + vw.st.valid
    sm = studio_ui.section_marks(app)
    app = sm.app
    print "section marks=" + numlist(sm.lines) + " (none: nothing says where they are)"
  end if

  ' ---- runrefuse: a run Studio DECLINES, and where its sentence goes -------
  ' `refused` and `failed` both return from `run_section` with `active` false,
  ' so `tick_run` is never polled and `add_result` is never reached. Nothing
  ' executed, so there is correctly no result -- but that left the message with
  ' exactly one home, the run strip, which is a single row beside three buttons
  ' and ellipsizes. A user saw "run: refused [sec-3] — that sec…" and the rest
  ' of the sentence existed nowhere on screen, while the pane whose whole job is
  ' to say what went wrong answered "(none)".
  if mode = "runrefuse" then
    df{file} = projdir + "/dup.bas"
    write(df, "function mul(a, b)\n  return a * b\nend function\n\nprint mul(2, 3)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "dup.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id
    r = studio_ui.sync_cursor(app, id, 1, 0)
    app = r.app
    print "at the caret: " + studio_ui.section_label(app)

    banner("mul() duplicated verbatim — neither copy is `the` mul() any more")
    app = studio.edit_document(app, id, "function mul(a, b)\n  return a * b\nend function\n\nfunction mul(a, b)\n  return a * b\nend function\n\nprint mul(2, 3)\n")
    r = studio_ui.sync_cursor(app, id, 1, 0)
    app = r.app
    r = studio_ui.run_section(app, 1, 0)
    app = r.app
    print "-> Run: action=" + r.action + " active=" + r.active

    banner("the strip says it in one line; the pane says it in full")
    print "strip:   " + studio_ui.run_line(studio_ui.exec_session(app))
    print "heading: " + studio_ui.error_heading(studio_ui.error_body(app))
    print "errors:  <" + studio_ui.error_body(app) + ">"
    ' NOT the previous run's output. A refusal produced none, and output from an
    ' earlier run shown beside "refused:" reads as output of the run that was
    ' refused.
    print "prefix:  <" + studio_ui.prefix_body(app) + ">"
    print "target:  <" + studio_ui.target_body(app) + ">"

    banner("the heading counts, so a pane below the fold still says there is one")
    print "nothing:  " + studio_ui.error_heading("(none)")
    print "in flight: " + studio_ui.error_heading("(running)")
    print "one:      " + studio_ui.error_heading("target [sec-3] 8:1  undefined variable: x")
    ' A raw stderr capture ends in a newline; the blank line it leaves behind is
    ' not a third error.
    print "two:      " + studio_ui.error_heading("first\nsecond\n")
  end if

  ' ---- runstop: refusal, stopping, and the states around a run -------------
  if mode = "runstop" then
    print "-> Run with nothing open: " + studio_ui.run_section(app, 0, 0).action
    print "-> Stop with nothing running: " + studio_ui.stop_run(app).action
    print "-> Force Stop with nothing running: " + studio_ui.force_stop_run(app).action
    print "-> a tick with nothing running: " + studio_ui.tick_run(app).action

    ' Never ends on its own, so only a stop can finish it.
    lf{file} = projdir + "/loop.bas"
    write(lf, "print \"started\"\n\nwhile true\n  sleep(0.05)\nend while\n")

    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "loop.bas"))
    app = r.app
    app.clock_fixed = 1000

    ' loop.bas never ends on its own, so only a stop can finish it.
    r = studio_ui.run_section(app, 0, 0)
    app = r.app
    print "-> Run: action=" + r.action + " active=" + r.active

    ' A second Run while one is in flight is refused rather than queued or
    ' silently dropped — two children writing the same scratch prefix is not a
    ' thing to find out about later.
    r2 = studio_ui.run_section(app, 0, 0)
    print "-> Run again while it is running: " + r2.action + " (" + r2.detail + ")"

    r = studio_ui.stop_run(app)
    app = r.app
    print "-> Stop: action=" + r.action
    app = drive(app)
    sess = studio_ui.exec_session(app)
    print "state=" + sess.state + " signalled=" + (sess.signal != 0)
    print studio_ui.exec_summary(app)
  end if

  ' ---- drafts: unsaved work survives closing the window --------------------
  ' The hazard this closes: Studio used to discard every unsaved buffer on exit
  ' and warn on stderr, which a GUI user never sees.
  if mode = "drafts" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    id = studio_docs.active_doc(app.dm).id
    app = studio.edit_document(app, id, "half-typed, never saved\n")
    print "dirty before closing: " + studio_ui.dirty_count(app)

    saved = studio.persist(app)
    print "saved=" + join(saved, ",")

    banner("reopened — the typing is back, and still unsaved")
    again = studio.launch(home)
    d = studio_docs.doc_by_id(again.dm, id)
    print "content=" + d.content
    print "still dirty=" + studio_docs.is_dirty(d)
    print "file on disk is untouched=" + (read_file_text(projdir + "/main.bas") = "print \"main\"\n")

    banner("saving it clears the draft")
    sv = studio_ui.save_active(again, "")
    again = sv.app
    persist_result = studio.persist(again)
    idx = studio_drafts.open_index(home)
    print studio_drafts.summary(idx)
    third = studio.launch(home)
    d3 = studio_docs.doc_by_id(third.dm, id)
    print "after a clean save, reopened dirty=" + studio_docs.is_dirty(d3)

    banner("a file that changed underneath the draft is a CONFLICT, not a silent overwrite")
    app2 = studio.launch(home)
    app2 = studio.edit_document(app2, id, "typed again\n")
    persist_result = studio.persist(app2)
    ' Someone else edits the file while Studio is closed.
    w{file} = projdir + "/main.bas"
    write(w, "changed by someone else\n")
    app3 = studio.launch(home)
    d4 = studio_docs.doc_by_id(app3.dm, id)
    print "buffer=" + d4.content
    print "external=" + d4.external
    print "on disk=" + read_file_text(projdir + "/main.bas")
    print "the tab says: " + studio_ui.tab_label(d4)

    ' Saving over a conflict OVERWRITES whoever else wrote the file, so it takes
    ' two clicks — the same shape as Delete and Close, and for a bigger reason.
    banner("Save over a conflict arms first")
    sv = studio_ui.save_active(app3, "")
    app3 = sv.app
    print "-> Save: " + sv.action + " | " + studio_ui.action_notice(sv.action, sv.detail)
    print "on disk still=" + read_file_text(projdir + "/main.bas")
    sv2 = studio_ui.save_active(app3, sv.armed)
    app3 = sv2.app
    print "-> Save again: " + sv2.action
    print "on disk now=" + read_file_text(projdir + "/main.bas")
    print "arm kinds: " + studio_ui.arm_kind("armed-save") + " (save) vs " + studio_ui.arm_kind("saved") + " (none)"
  end if

  ' ---- branch: two continuations over identical source ---------------------
  ' The whole claim of a state-only branch: the SAME code, run twice, producing
  ' different answers because the bindings injected at the branch point differ.
  if mode = "branch" then
    bf{file} = projdir + "/branchy.bas"
    write(bf, "threshold = 0.5\n\nfunction score(t)\n  return t * 100\nend function\n\nprint \"score is \" + score(threshold)\n")
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "branchy.bas"))
    app = r.app
    app.clock_fixed = 1000
    id = studio_docs.active_doc(app.dm).id
    r = studio_ui.sync_cursor(app, id, 6, 0)
    app = r.app
    v = studio_ui.view_for(app)
    app = v.app
    point = v.sid
    print "the branch point is the section at the caret: " + point

    banner("baseline: no branch selected, the document as written")
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)
    print "target=<" + studio_ui.target_body(app) + ">"

    banner("two branches at that point, each binding threshold differently")
    ' Keyed the way studio_ui keys them — by the document's PATH, not its minted
    ' id. This driver reaches past studio_ui into studio_branches to build the
    ' fixture, so it has to use the same key the window does or it builds a tree
    ' the window cannot find. (That is the layering rule earning its keep: the
    ' one place that skipped studio_ui is the one place this broke.)
    dockey = studio_ui.doc_key(studio_docs.active_doc(app.dm))
    tree = studio_ui.branch_tree(app)
    a = studio_branches.add(tree, dockey, point, "Low", "", v.st)
    tree = studio_branches.bind(a.tree, a.id, "threshold", "0.25").tree
    b = studio_branches.add(tree, dockey, point, "High", "", v.st)
    tree = studio_branches.bind(b.tree, b.id, "threshold", "0.9").tree
    app = studio_ui.set_branch_tree(app, tree)

    tree = studio_branches.select(tree, a.id).tree
    app = studio_ui.set_branch_tree(app, tree)
    print "-> selected " + studio_ui.active_branch(app).name
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)
    print "target=<" + studio_ui.target_body(app) + ">"

    tree = studio_branches.select(tree, b.id).tree
    app = studio_ui.set_branch_tree(app, tree)
    print "-> selected " + studio_ui.active_branch(app).name
    r = studio_ui.run_section(app, 6, 0)
    app = r.app
    app = drive(app)
    print "target=<" + studio_ui.target_body(app) + ">"

    banner("the file on disk never changed")
    print read_file_text(projdir + "/branchy.bas")

    banner("each branch keeps its OWN history; they do not interleave")
    print "-- High (selected)"
    print studio_ui.results_body(app)
    tree = studio_branches.select(tree, a.id).tree
    app = studio_ui.set_branch_tree(app, tree)
    print "-- Low"
    print studio_ui.results_body(app)
    tree = studio_branches.clear_point(tree, point)
    app = studio_ui.set_branch_tree(app, tree)
    print "-- baseline"
    print studio_ui.results_body(app)

    banner("branches survive a save and a relaunch")
    ' And they survive it keyed by PATH, so the doc id the relaunch mints for
    ' this file — which is a different one — no longer decides whether the
    ' branches can be found.
    persist_result = studio.persist(app)
    again = studio.launch(home)
    back = studio_ui.branch_tree(again)
    print studio_branches.summary(back, dockey, v.st)
  end if

  ' ---- notice: what the status bar says about each outcome -----------------
  ' Every action the shell can produce has to say something, or a refusal looks
  ' exactly like a button that is not wired.
  if mode = "notice" then
    ' An array literal may span lines; `+` on two arrays raises, so this is one
    ' literal rather than a few concatenated groups.
    actions = ["open", "expand", "collapse", "project", "none", "out-of-range",
               "created", "renamed", "deleted", "closed", "saved", "error",
               "armed", "armed-close", "invalid", "exists", "unchanged",
               "missing", "not-empty", "dirty", "in-use", "adopted",
               "activated", "refreshed", "select", "synced", "unknown"]
    for each a in actions
      print a + " | " + studio_ui.action_notice(a, "thing.bas")
    end for
    print "arm kinds: " + studio_ui.arm_kind("armed") + " " + studio_ui.arm_kind("armed-close") + " [" + studio_ui.arm_kind("open") + "]"
    print "clears the name field: " + studio_ui.clears_name("created") + " " + studio_ui.clears_name("renamed") + " " + studio_ui.clears_name("open")
  end if

  ' ---- exit: what gui mode now does when the window closes -----------------
  ' The GTK loop returning is not a test hook, but everything it triggers is an
  ' ordinary function call, so the sequence is asserted here and the display tier
  ' only has to prove the loop actually reaches it.
  if mode = "exit" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    print "dirty documents: " + studio_ui.dirty_count(app)
    app = studio.edit_document(app, "doc-1", "unsaved when the window closed\n")
    print "dirty documents after typing: " + studio_ui.dirty_count(app)

    saved = studio.persist(app)
    print "saved=" + join(saved, ",")

    banner("relaunching the same home")
    again = studio.launch(home)
    show(again)
    ' This used to pin a limitation — the tab came back and the unsaved text did
    ' not — and now pins its absence. Closing preserves both which documents were
    ' open AND what was typed into them; the buffer comes back UNSAVED, so the
    ' decision to write it to the file is still the user's.
    d = studio_docs.doc_by_id(again.dm, "doc-1")
    print "doc-1 content after restart=" + d.content
    print "still unsaved=" + studio_docs.is_dirty(d)
    print "the file itself is untouched=" + (read_file_text(projdir + "/main.bas") = "print \"main\"\n")
  end if

  ' ---- refresh -------------------------------------------------------------
  if mode = "refresh" then
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "main.bas"))
    app = r.app
    rows = studio_ui.nav_rows(app)
    r = studio_ui.activate_row(app, rows, row_index(rows, "file", "README.md"))
    app = r.app
    banner("two tabs open")
    show(app)

    ' main.bas: clean here, changed on disk -> reloads.
    ' README.md: dirty here, changed on disk -> a conflict, buffer preserved.
    a{file} = projdir + "/main.bas"
    write(a, "changed on disk while Studio was clean\n")
    b{file} = projdir + "/README.md"
    write(b, "changed on disk while Studio was dirty\n")
    app = studio.edit_document(app, "doc-2", "my unsaved edits\n")

    r = studio_ui.refresh(app)
    app = act("Refresh", r)
    show(app)
    d1 = studio_docs.doc_by_id(app.dm, "doc-1")
    print "doc-1 content=" + d1.content
    d2 = studio_docs.doc_by_id(app.dm, "doc-2")
    print "doc-2 content=" + d2.content
    print "doc-2 external=" + d2.external
  end if
end program
