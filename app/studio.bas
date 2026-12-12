' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio.bas — gBASIC Studio's window (STU-22: gBASIC's Qt GUI system).
'
' The window and its own test modes (`probe`, `press`, `reopen`, `tables`,
' `snippet`, `schema`, `branch`, `overlay`, `assistant`). The headless
' lifecycle and navigation modes are `app/studio_cli.bas`, which loads no
' toolkit; `./studio` picks between the two by mode. This file was
' `app/studio_qt.bas`, a second entry beside the GTK one, until GTK went
' (2026-10-22) and it took the name.
'
' THE INTERACTION RULE. A handler here is an
' ADAPTER: read one plain value off the window, call one `studio_ui` function,
' ask for a redraw. Every decision is in `studio_ui` over plain data, which is
' what the headless suite asserts and what made this port 1.3% of the source
' rather than a rewrite. A handler cannot close over state -- gBASIC functions
' do not -- so each reads the program global `G`, the same two-line wrapper
' shape the agent tool adapters use.
'
' `ui.run()` IS CALLED FROM THE TOP LEVEL OF `program`, and that is load-bearing
' rather than tidy: from inside a function every loop-delivered source is
' silently starved -- a timer tick is appended to `timer.ticks` and never
' delivered, the schedule advances so it looks like it is working, and the
' program HANGS with no output. gBASIC's own open-ledger item, with a probe.

' ---------------------------------------------------------------------------
' THE HANDLERS.
'
' Every one is an ADAPTER and nothing else: read one plain value off the window,
' call one `studio_ui` function, record the outcome, ask for a redraw. That is
' STU-2B's rule unchanged, and it is the whole reason this port is small -- the
' decisions are all in `studio_ui` over plain data, where the headless suite
' asserts them, so moving toolkits moves only the reading.
'
' A HANDLER TAKES NO ARGUMENTS. `qt.invoke` passes none and a connected handler
' is called with none, so anything a handler needs it ASKS the window for by
' name -- `qt.selected`, `qt.read`. Nor can it close over state (gBASIC
' functions do not), so each reads the program global `G`, the shape the agent
' tool adapters use too.
'
' WIRING IS A RECORD, NOT A CALL. A handler is `{ kind: "handler", target,
' signal, handler }` carried in the window's own `items` -- `qt_wire` is the
' one readable list of them, and this is the only file that attaches one.
' ---------------------------------------------------------------------------

' The full redraw, and the three decisions it makes are all `studio_ui`'s: what
' the status bar says about the last outcome, whether the name field has been
' consumed, and which pending confirmation survives. Clearing the arms HERE
' rather than in each handler is what stops one outliving an unrelated click.
function qt_redraw()
    notice = studio_ui.action_notice(G.last_action, G.last_detail)
    return qt_redraw_saying(notice)
end function

' The same, with a sentence `studio_ui` has no vocabulary for. ONE caller: the
' Run button, until a `source`'s caret is readable. See `on_qt_run`.
function qt_redraw_saying(notice)
    if not ui.is_open(G.win) then
        return nothing
    end if
    ' THE RE-ENTRANCY GUARD, and leaving it out SEGFAULTED.
    '
    ' Our own writes echo back as signals: a redraw rewrites the tree, which
    ' changes its selection, which fires `itemSelectionChanged`, whose handler
    ' redraws -- unbounded, inside Qt's own event dispatch, so it took the
    ' process down with exit 139 and NO OUTPUT AT ALL, stdout being block
    ' buffered. Fourth time that signature has appeared in this project, and
    ' the rule was already written down: `app/studio.bas` carries `G.redrawing`
    ' for exactly this, "because our own `set_current_page`/`set_text` echo back
    ' as signals". Located with `print to error`, which is unbuffered and so
    ' survives the crash -- the trick CLAUDE.md also already records.
    if G.redrawing then
        return nothing
    end if
    G.redrawing = true
    kind = studio_ui.arm_kind(G.last_action)
    if kind != "path" then
        G.armed_path = ""
    end if
    if kind != "doc" then
        G.armed_doc = ""
    end if
    if kind != "save" then
        G.armed_save = ""
    end if
    if kind != "workspace" then
        G.armed_ws = ""
    end if
    nav = studio_ui.nav_rows(G.app)
    ' A REDRAW THAT RAISES IS SAID, AND THE GUARD IS LET GO. Uncaught, the
    ' raise abandoned this function with `G.redrawing` still true, and
    ' every handler after it returned at its guard: a window that drew but
    ' answered no click (Matthew, 2026-12-10). It is a defect either way;
    ' this makes it one you are told about rather than a dead window.
    on error goto next
    G.app = studio_view_qt.render(G.win, G.app, notice)
    if error then
        why = error.message
        error.clear()
        print to error "gBASIC Studio: a redraw failed: " + why
        z = ui.set(G.win, studio_shell_qt.part_status(), "text", "Studio could not finish redrawing the window (" + why + ") -- please report it")
    end if
    on error stop
    G.mirrors = qt_live_mirrors()
    if studio_ui.clears_name(G.last_action) then
        z = ui.write(G.win, studio_shell_qt.part_name_field(), "")
    end if
    G.redrawing = false
    return nothing
end function

' A REDRAW THAT DOES NOT TOUCH THE BROWSER.
'
' For a SELECTION change, which cannot alter the row set -- so refreshing the
' tree would be work for nothing, and under GTK it is work the full redraw does
' anyway because a GtkListBox has to be rebuilt to be re-rendered. A tree does
' not.
'
' IT ALSO AVOIDS A LIVE gBASIC CRASH, and that is worth saying because the
' design reason came first and the bug confirmed it. Refreshing the tree from
' inside its own selection handler frees every QTreeWidgetItem while the
' `qt.select` that provoked the handler is still finishing, and
' `gb_qt_table_select` then calls `setSelected` on freed memory --
' `QTreeWidgetItem::treeModel`, invalid read of size 8, named by valgrind at
' qt_backend.cpp:3550 against the free at qt_backend.cpp:4611. It segfaults
' about three runs in five and, when it does not, answers `unknown` for a row
' that was just selected. Reported upstream with a thirty-line reproduction.
function qt_redraw_selection()
    if not ui.is_open(G.win) then
        return nothing
    end if
    if G.redrawing then
        return nothing
    end if
    G.redrawing = true
    notice = studio_ui.action_notice(G.last_action, G.last_detail)
    kind = studio_ui.arm_kind(G.last_action)
    if kind != "path" then
        G.armed_path = ""
    end if
    if kind != "doc" then
        G.armed_doc = ""
    end if
    if kind != "save" then
        G.armed_save = ""
    end if
    if kind != "workspace" then
        G.armed_ws = ""
    end if
    G.app = studio_view_qt.render_run(G.win, G.app)
    ' The NOTICE when the last outcome has one, and otherwise what the model
    ' says about itself -- the same fallback `studio_shell.refresh` has, and
    ' leaving it out blanked the status bar on every selection.
    line = notice
    if line = "" then
        line = studio_ui.status_text(G.app)
    end if
    z = ui.set(G.win, studio_shell_qt.part_status(), "text", line)
    G.redrawing = false
    return nothing
end function

' What the header's name field currently holds. The whole of the
' widget-to-value read for every naming action.
function qt_typed_name()
    return ui.read(G.win, studio_shell_qt.part_name_field(), "text")
end function

function qt_note(kind, target, detail)
    G.log = studio_history.note(G.log, kind, target, detail, to_epoch(now()))
    return nothing
end function

' Record an outcome and redraw. Every handler below ends in this.
function qt_took(r)
    G.app = r.app
    G.last_action = r.action
    G.last_detail = r.detail
    return qt_redraw()
end function

' ---- the browser ----------------------------------------------------------

' SELECTION FOLLOWS, AND DOES NOT ACTIVATE. `itemSelectionChanged` fires for a
' click and for an arrow key alike, and activating on an arrow key would open
' every file you passed on the way down the tree. Studio already separates the
' two -- the browser's right-click menu selects without activating for exactly
' this reason -- so this is `select_row` and the click below is `activate_row`.
function on_qt_nav_selected()
    ' Our own redraw provokes this signal, so it must not act on one.
    if G.redrawing then
        return nothing
    end if
    idx = ui.selected(G.win, studio_shell_qt.part_browser())
    if is_unknown(idx) then
        return nothing
    end if
    r = studio_ui.select_row(G.app, studio_ui.nav_rows(G.app), idx)
    G.app = r.app
    G.last_action = r.action
    G.last_detail = r.detail
    ' NOT `qt_redraw`. A selection cannot change the row set, and refreshing
    ' the tree from inside its own selection handler is a live crash -- see
    ' `qt_redraw_selection`.
    return qt_redraw_selection()
end function

' A SINGLE CLICK ACTIVATES, which is what the GTK browser does.
'
' AND THIS ONE HAS NO TIER, which is stated rather than hidden. `qt.select`
' fires `itemSelectionChanged` and nothing can synthesise `itemClicked` --
' measured, all three tree signals connect and only the selection one is
' drivable. gBASIC added `qt.right_click` for precisely this argument (§0.20),
' so a left-click helper is asked for upstream. Meanwhile what keeps this
' honest is that it is an adapter over `activate_row`, which `ui_open`,
' `ui_expand`, `ui_project` and `qtview_probe` all cover -- the same sanctioned
' exception Ctrl+wheel already carries: the logic is tested and only the wiring
' is not.
function on_qt_nav_clicked()
    idx = ui.selected(G.win, studio_shell_qt.part_browser())
    if is_unknown(idx) then
        return nothing
    end if
    rows = studio_ui.nav_rows(G.app)
    r = studio_ui.activate_row(G.app, rows, idx)
    if r.action = "big-file" then
        return qt_big_file(r)
    end if
    if r.action = "open" then
        qt_note("file_opened", rows[idx].path, "")
    end if
    if r.action = "project" then
        qt_note("project_opened", rows[idx].path, rows[idx].label)
    end if
    return qt_took(r)
end function

' A LARGE FILE, opened from the browser: asked about first. Yes loads it into
' the editor after all; No -- the default, so Return without reading is the
' safe answer -- opens the data view (`studio_ui.big_file_question`).
function qt_big_file(r)
    yes = ui.confirm(G.win, studio_ui.big_file_question(r.detail))
    if yes then
        res = studio_ui.open_anyway(G.app, r.project_id, r.detail)
        qt_note("file_opened", r.detail, "")
        return qt_took(res)
    end if
    z = qt_data_show(r.detail, 0)
    G.last_action = "big-file"
    G.last_detail = r.detail
    return qt_redraw()
end function

' ---- the browser's right-click menu ---------------------------------------

' THE RIGHT-CLICK, which asks for the menu and does not act.
'
' `customContextMenuRequested` is the signal, and naming the handler is what
' ASKS for it: every widget starts at Qt's `DefaultContextMenu` policy, under
' which that signal is never emitted -- so gBASIC sets the policy when it sees
' the handler rather than making the request take two lines.
'
' MEASURED, A RIGHT-CLICK FIRES ONLY THIS. Not `itemClicked` and not
' `itemSelectionChanged`, so it cannot open the file it is about -- which is
' Studio's rule ("right-click SELECTS and does not activate") arriving from the
' toolkit rather than being enforced here.
'
' THE ROW IS REMEMBERED, because every item acts on the row that was clicked
' rather than on whatever is selected when the item is pressed. That is the same
' reason the GTK shell keeps `G.ctx_index`.
function on_qt_nav_context()
    idx = ui.selected(G.win, studio_shell_qt.part_browser())
    if is_unknown(idx) then
        return nothing
    end if
    G.ctx_index = idx
    rows = studio_ui.nav_rows(G.app)
    offered = studio_ui.context_actions(rows, idx)
    for each action in studio_ui.context_all()
        z = ui.set(G.win, studio_shell_qt.part_ctx(action), "visible",
                   contains(offered, action))
    end for
    ' AN EMPTY MENU IS NOT SHOWN, and Qt is what refuses: an all-hidden QMenu
    ' is `isEmpty()` and `popup()` leaves it invisible, so this answers false
    ' for a row that offers nothing -- which is an ordinary outcome and not a
    ' failure, exactly as the GTK `context_for` reports it.
    G.ctx_shown = ui.popup(G.win, studio_shell_qt.part_nav_menu())
    return nothing
end function

' The row the menu was raised on, or `nothing`.
function qt_ctx_row()
    rows = studio_ui.nav_rows(G.app)
    if G.ctx_index < 0 then
        return nothing
    end if
    if G.ctx_index >= count(rows) then
        return nothing
    end if
    return rows[G.ctx_index]
end function

function on_qt_ctx_open()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    res = studio_ui.activate_row(G.app, studio_ui.nav_rows(G.app), G.ctx_index)
    if res.action = "big-file" then
        return qt_big_file(res)
    end if
    if res.action = "open" then
        qt_note("file_opened", r.path, "")
    end if
    return qt_took(res)
end function

function on_qt_ctx_new_file()
    return on_qt_new_file()
end function

function on_qt_ctx_new_folder()
    return on_qt_new_folder()
end function

' RENAME DOES NOT RENAME. It fills the header field with the current name and
' focuses it, because that field is where a name comes from and a second route
' to one is two places to get naming rules wrong. The item says "Rename…" for
' that reason.
function on_qt_ctx_rename()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    z = ui.write(G.win, studio_shell_qt.part_name_field(), r.name)
    ' FOCUS IT AND SELECT WHAT IS IN IT, so the next keystroke replaces the
    ' name rather than appending to it -- which is what the GTK handler's
    ' `grab_focus` + `select_region(0, -1)` does. `qt.select` is a TABLE's verb
    ' and raises on a field; `selectAll` is an ordinary zero-argument method,
    ' which is what `qt.invoke` passes.
    z = ui.invoke(G.win, studio_shell_qt.part_name_field(), "focus")
    z = ui.invoke(G.win, studio_shell_qt.part_name_field(), "select_all")
    G.last_action = "rename-ready"
    G.last_detail = r.name
    return qt_redraw()
end function

function on_qt_ctx_delete()
    return on_qt_delete()
end function

' THE ITEM NAMES THE ROW IT CAME FROM, where the menu item in the header acts
' on the ACTIVE project -- because a right-click must not change which project
' you are in.
function on_qt_ctx_project_file()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    res = studio_ui.add_project_file(G.app, r.project_id)
    if res.action = "created" then
        qt_note("file_created", res.detail, "")
    end if
    return qt_took(res)
end function

function on_qt_ctx_remove_file()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    return qt_took(studio_ui.remove_loose_file(G.app, r.path))
end function

function on_qt_ctx_close_project()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    return qt_took(studio_ui.close_project(G.app, r.project_id))
end function

' ---- the branch pane ------------------------------------------------------

' A BRANCH ROW CHOSEN. The rows are DATA that changes, which is why the pane is
' a table rather than a row of buttons -- the same argument the browser rests
' on, and `qt.selected` answers the index against the array that produced them.
function on_qt_branch_row()
    if G.redrawing then
        return nothing
    end if
    idx = ui.selected(G.win, studio_shell_qt.part_branches())
    if is_unknown(idx) then
        return nothing
    end if
    br = studio_ui.branch_rows(G.app)
    G.app = br.app
    ' The header field names a new branch the way it names a new file, which is
    ' what the `+` row reads.
    return qt_took(studio_ui.activate_branch_row(G.app, br.rows, idx, qt_typed_name()))
end function

' ---- the notebook ---------------------------------------------------------

function on_qt_tab_changed()
    ' Our own redraw provokes this signal, so it must not act on one.
    if G.redrawing then
        return nothing
    end if
    at = ui.read(G.win, studio_shell_qt.part_tabs(), "index")
    return qt_took(studio_ui.select_page(G.app, at))
end function

' ---- a tab's own menu (STU-21) --------------------------------------------
'
' Both items act on the tab that was CLICKED, not the active one: right-clicking
' a background tab to close it must not first switch you to it -- the rule the
' browser's menu follows.
'
' AND THAT IS WHY `currentIndex` IS THE WRONG QUESTION HERE. Measured upstream
' (gBASIC §0.33): a right-press moves a tree's current row but correctly does
' NOT move a tab bar's current index, so reading it would close whichever tab
' was already active, in silence. `ui.event().tab` answers the tab the event is
' about -- or `unknown` for a right-click that landed on no tab, which gets no
' menu, as under GTK where the gesture lives on the tab label only.
'
' The DOCUMENT is remembered, not the index: a redraw between the click and the
' press can move the tab set, and an index would then name a neighbour.
function on_qt_tab_context()
    idx = ui.event().tab
    if is_unknown(idx) then
        return nothing
    end if
    id = studio_ui.tab_doc_at(studio_ui.tab_rows(G.app), idx)
    if id = "" then
        return nothing
    end if
    G.tab_ctx_doc = id
    G.tab_ctx_shown = ui.popup(G.win, studio_shell_qt.part_tab_menu())
    return nothing
end function

' The SAME arming slot the header's Close Tab uses, deliberately: two slots
' would let a document be armed from the menu and closed from the header with
' no second click anywhere.
function on_qt_tab_close()
    r = studio_ui.close_doc(G.app, G.tab_ctx_doc, G.armed_doc)
    G.armed_doc = r.armed
    if r.action = "closed" then
        qt_note("file_closed", r.detail, "")
    end if
    return qt_took(r)
end function

' `qt.copy` copies EAGERLY (measured upstream), so there is no buffer to keep
' alive the way the GTK route has to keep one on the shell -- the text is on
' the clipboard when the call returns.
function on_qt_tab_copy_path()
    r = studio_ui.tab_path(G.app, G.tab_ctx_doc)
    if r.ok then
        z = ui.copy(r.text)
    end if
    ' Not `qt_took`: `tab_path` changes nothing, so it hands back no app.
    G.last_action = r.action
    G.last_detail = r.detail
    return qt_redraw()
end function

' ---- Ctrl+wheel: the editor's text size (STU-20) ---------------------------
'
' A WHEEL IS AN EVENT, NOT A SIGNAL, so the handler asks `ui.event()` for it.
' Ctrl held: one step along the same ladder the menu items climb, through the
' same `studio_ui.zoom_by` -- and `ui.swallow()`, or the editor ALSO scrolls,
' faster than a plain wheel, while the text resizes under it. No Ctrl: decline
' and leave it alone, which is what keeps ordinary scrolling working.
'
' ACCUMULATED, because a trackpad sends fractions of a notch: stepping once
' per event would climb the ladder several rungs on one gentle swipe. Positive
' is AWAY from you (Qt's sign), which is bigger, as in every editor.
'
' `dy_exact` is the UNROUNDED turn (gBASIC 1963388, asked for by Studio). `dy`
' rounds a sub-notch turn away from zero, which is right for a program reading
' only the sign and wrong for this one -- measured, a half-notch arrived as
' dy=1. An interpreter older than 1963388 has no `dy_exact`, and there the
' rounded `dy` is used, which is the one-step-per-event behaviour it had.
'
' A reversal starts the count again: leftover turn in the old direction is not
' a reason to resist the new one. A fast wheel can carry several notches in one
' event, so each whole one is a step.
'
' Every editor's wheel lands here and none of them needs telling apart: the
' size is the application's, not one tab's.
function on_qt_editor_wheel()
    ev = ui.event()
    if not ev.ctrl then
        return nothing
    end if
    z = ui.swallow()
    turn = ev.dy_exact
    if turn * G.wheel_acc < 0 then
        G.wheel_acc = 0
    end if
    G.wheel_acc = G.wheel_acc + turn
    r = nothing
    while G.wheel_acc >= 1
        G.wheel_acc = G.wheel_acc - 1
        r = studio_ui.zoom_by(G.app, 1)
        G.app = r.app
    end while
    while G.wheel_acc <= 0 - 1
        G.wheel_acc = G.wheel_acc + 1
        r = studio_ui.zoom_by(G.app, 0 - 1)
        G.app = r.app
    end while
    if r = nothing then
        return nothing
    end if
    return qt_took(r)
end function

' ---- results under their sections (gBASIC §0.38) ---------------------------
'
' A block's collapse control was pressed. Studio owns `collapsed:` and the
' control changes nothing by itself, so this decides (`studio_ui.block_event`)
' and the redraw sends the blocks again. A click on a block's body is reading
' it, and is not an act. Only the active editor has blocks sent to it, so the
' event is about the active document; `qt.block_event` does not say which.
' A CLICK IN THE MARGIN: a step break, added or taken out
' (`studio_ui.toggle_step_break`).
' An editor's text changed: a keystroke, a paste, an undo, or Studio's own
' write echoing back. Only a flag -- this fires per keystroke, and the read it
' asks for happens once, on the next tick.
function on_qt_editor_changed()
    G.buffer_dirty = true
    return nothing
end function

function on_qt_editor_gutter()
    if G.redrawing then
        return nothing
    end if
    c = ui.event()
    if c.kind != "gutter" then
        return nothing
    end if
    r = studio_ui.toggle_step_break(G.app, c.line)
    ' The change goes into the editor as ONE UNDOABLE EDIT first, so the
    ' redraw finds the editor already holding the model's text and writes
    ' nothing -- Ctrl+Z takes a step break back out.
    if has(r, "edit") then
        doc = studio_docs.active_doc(G.app.dm)
        z = ui.replace_text(G.win, studio_shell_qt.part_editor(doc.id), r.edit)
    end if
    return qt_took(r)
end function

' THE POINTER RESTS ON A WORD in an editor: its value from the last run, as a
' tip there (`studio_ui.hover_text`). Only the active document's editor is
' asked about, since the panes and the results follow it.
function on_qt_editor_hover()
    ev = ui.event()
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return nothing
    end if
    text = studio_ui.hover_text(G.app, ev.line, ev.column, ev.word)
    if text != "" then
        z = ui.tip(G.win, studio_shell_qt.part_editor(doc.id), text)
    end if
    return nothing
end function

function on_qt_editor_block()
    if G.redrawing then
        return nothing
    end if
    r = studio_ui.block_event(G.app, ui.event())
    if r.action = "block-none" then
        return nothing
    end if
    if r.action = "prose-edit" then
        return qt_prose_edit(r)
    end if
    ' A table's TITLE: the whole table in the grid window.
    if r.action = "block-open-table" then
        t = studio_ui.open_block_table(G.app, r.detail)
        G.app = t.app
        if t.action = "table" then
            z = qt_open_grid(t.caption, t.src, r.detail)
        end if
        return qt_took(t)
    end if
    ' The GRIP was let go: keep the height Qt now has, so the next send (and
    ' a redraw) gives it back rather than the default.
    if r.action = "block-resized" then
        doc = studio_docs.active_doc(G.app.dm)
        for each b in ui.blocks(G.win, studio_shell_qt.part_editor(doc.id))
            if b.id = r.detail then
                r = studio_ui.set_block_height(G.app, r.detail, b.max_height)
            end if
        end for
    end if
    return qt_took(r)
end function

' A click on prose: the caret goes to the comment's first line and the editor
' takes the keyboard, and the caret poll -- called here rather than waited
' for -- sees it inside the run and shows the run as text.
function qt_prose_edit(r)
    G.app = r.app
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return nothing
    end if
    part = studio_shell_qt.part_editor(doc.id)
    z = ui.set(G.win, part, "caret", { line: r.line, column: 1 })
    z = ui.invoke(G.win, part, "focus")
    G.app = qt_sync_caret(G.app)
    return nothing
end function

' Does this backend draw blocks between a source's lines? gBASIC 0.12.0's
' `notebook` group says so directly. It replaced a probe that called the verb
' on a window never opened and matched the refusal's WORDING ("does not
' define"), which answered yes on a backend that has the verb and not the
' group. Without it the results stay in their panes, as they always did, and
' no `block` handler is attached -- the handler itself is the group's.
function qt_blocks_probe()
    return studio_ui.ui_can(G.app, "notebook")
end function

' ---- the grid window (STU-8) ------------------------------------------------
'
' Opened by Open Table, the bar of a table under its section (the Tables pane
' is gone). `open_block_table` decides what is on screen -- an export when one
' matches, the capture's sample otherwise, and the caption saying which -- and
' this is the adapter around it.
'
' ONE GRID WINDOW AT A TIME, the GTK constraint kept for the same reason: the
' cell function is handed (row, column) and nothing else, so it cannot tell
' which grid is asking, and every grid would read the one `G.table_src`. A
' second open window would repaint itself with the newest table's rows the
' moment it scrolled. Replacing the window keeps the invariant the callback has.
'
' The grid window for a table block (`block`, its id): the sample offers
' Fetch all rows, which acts on that block's section.
function qt_open_grid(caption, src, block)
    if G.tablewin != nothing then
        if ui.is_open(G.tablewin) then
            z = ui.close(G.tablewin)
        end if
    end if
    G.table_src = src
    G.grid_block = block
    fetchable = false
    if src.kind != "none" then
        fetchable = src.sampled and block != ""
    end if
    w = studio_shell_qt.table_window(caption, studio_table.caption_note(src), src.cols,
                                     studio_table.numeric_columns(src), fetchable)
    if fetchable then
        w = qt_on(w, studio_shell_qt.part_grid_fetch(), "pressed", on_qt_grid_fetch)
    end if
    if count(src.cols) > 0 then
    end if
    G.tablewin = w
    z = ui.open(G.tablewin)
    ' FOCUS GOES TO THE CONTENT. Left to Qt it lands on the first focusable
    ' part, which is the caption -- a keyboard-selectable label, so the window
    ' opened with a text caret blinking after its title.
    if count(src.cols) > 0 then
        z = ui.invoke(G.tablewin, studio_shell_qt.part_grid(), "focus")
    end if
    if count(src.cols) > 0 then
        ' The choice's list is DATA (the columns), so it is filled after the
        ' open -- and inside the guard, because filling it is a change too.
        G.redrawing = true
        G.redrawing = false
        ' HOW MANY ROWS, which is the one thing a `to ask` table is told rather
        ' than asks: `known` is what the source can actually show -- the
        ' sample's rows, or an export's lines -- and never the run's total,
        ' which the caption states beside it.
        z = ui.rows(G.tablewin, studio_shell_qt.part_grid(), src.known)
        ' COLUMNS SIZED TO WHAT THEY HOLD. Qt measures the rows in view rather
        ' than the whole table, so this costs a screenful whatever the size;
        ' a table wider than the window scrolls sideways (the asking table's
        ' scrollbars are "as needed").
        z = ui.invoke(G.tablewin, studio_shell_qt.part_grid(), "fit_columns")
    end if
    return nothing
end function

' THE GRID'S CELL FUNCTION, resolved BY NAME (`studio_shell_qt.grid_cell_fn`)
' and called per VISIBLE cell -- so it cannot close over a source and reads the
' global, exactly like the GTK `table_cell`. It WRITES the source back because
' decoding an export row is what fills its cache; dropping it would re-decode
' the same row on every paint.
' A FETCHED TABLE UNDER ITS SECTION asks for each cell it shows, with the
' block's id last (gBASIC 26d0ee26): the export kept for that block on
' `G.app.inline_srcs`, a window at a time, the decoded block written back
' so a scroll does not decode it again. `block_asks` counts what Qt asked,
' for a tier to see that it did.
function qt_block_cell(row, column, block)
    G.block_asks = G.block_asks + 1
    srcs = G.app["inline_srcs"]
    if is_unknown(srcs) then
        return ""
    end if
    src = srcs[block]
    if is_unknown(src) then
        return ""
    end if
    r = studio_table.cell(src, row, column)
    srcs[block] = r.src
    G.app["inline_srcs"] = srcs
    return r.text
end function

' The tall view: a row a field, a column a record.
function qt_block_cell_tall(row, column, block)
    return qt_block_cell(column, row, block)
end function

function qt_block_row_name(row, block)
    src = default(G.app["inline_srcs"], {})[block]
    if is_unknown(src) then
        return ""
    end if
    return studio_ui.asking_row_name(src, row)
end function

function qt_block_row_align(row, block)
    src = default(G.app["inline_srcs"], {})[block]
    if is_unknown(src) then
        return "left"
    end if
    return studio_ui.asking_row_align(src, row)
end function

function qt_table_cell(row, column)
    if G.table_src = nothing then
        return ""
    end if
    r = studio_table.cell(G.table_src, row, column)
    G.table_src = r.src
    return r.text
end function

' FETCH re-runs the section with one extra epilogue writing the variable out,
' and polls like Run, because it IS a run. It acts on the row last opened --
' the GTK shell's "selected row, or the first" -- since a refresh between the
' click and the press can clear the table's own selection.
' FETCH ALL ROWS, in the grid window: the section of the block the window
' was opened from runs again, writing the whole table out, and polls like
' Run because it IS a run. When it ends the poller opens the grid again on
' the export (`qt_fetch_done`) -- not here: a window is never rebuilt from
' its own handler.
function on_qt_grid_fetch()
    r = studio_ui.fetch_block_table(G.app, G.grid_block)
    G.polling = r.active
    if r.action = "fetching" then
        G.fetch_block = G.grid_block
    end if
    return qt_took(r)
end function

' A finished fetch: the grid window again, on the same block, which now
' finds the export.
function qt_fetch_done()
    if G.fetch_block = "" then
        return nothing
    end if
    id = G.fetch_block
    G.fetch_block = ""
    t = studio_ui.open_block_table(G.app, id)
    G.app = t.app
    if t.action = "table" then
        z = qt_open_grid(t.caption, t.src, id)
    end if
    return nothing
end function

' The `tables` mode's two helpers. A run is waited for on a CLOCK, never a
' tick count -- `acts_task` drove one with `while n < 400` and read an empty
' result whenever the child had not been scheduled yet -- and the backstop SAYS
' it timed out rather than reporting an empty pane as the answer.
function qt_tables_wait()
    return qt_run_wait(60)
end function

' The run in flight, ticked to its end under a deadline of `secs` -- the
' poller's work, done in line because nothing here is inside `ui.run()`.
' Answers the run's final action, or "TIMED OUT" with the run still going.
function qt_run_wait(secs)
    deadline = monotonic() + secs
    active = true
    while active
        t = studio_ui.tick_run(G.app)
        G.app = t.app
        active = t.active
        if active then
            if monotonic() > deadline then
                return "TIMED OUT"
            end if
            sleep(0.0625)
        else
            G.last_action = t.action
            G.last_detail = t.detail
        end if
    end while
    z = qt_redraw()
    z = qt_fetch_done()
    return G.last_action
end function

function qt_tables_report()
    tw = G.tablewin
    g = studio_shell_qt.part_grid()
    print "  caption: " + ui.read(tw, "grid_caption", "text")
    print "  note:    [" + ui.read(tw, "grid_note", "text") + "]"
    n = ui.rows(tw, g)
    print "  rows:    " + string(n)
    print "  columns: " + ui.heading(tw, g, 0) + ", " + ui.heading(tw, g, 1) + ", " + ui.heading(tw, g, 2)
    print "  aligned: " + ui.alignment(tw, g, 0, "c0") + " | " + ui.alignment(tw, g, 0, "c1") + " | " + ui.alignment(tw, g, 0, "c2")
    print "  first:   " + ui.cell(tw, g, 0, "c0") + " | " + ui.cell(tw, g, 0, "c1") + " | " + ui.cell(tw, g, 0, "c2")
    print "  last:    " + ui.cell(tw, g, n - 1, "c0") + " | " + ui.cell(tw, g, n - 1, "c1") + " | " + ui.cell(tw, g, n - 1, "c2")
    return nothing
end function

' ---- STU-15: Insert SQL… ----------------------------------------------------
'
' The snippet window. `studio_ui.snippet_rows` decides what is offered (or why
' nothing is, refused BY NAME before a window opens), `insert_snippet` writes
' it; this is the adapter, plus the show/hide of the picked snippet's fields.
function on_qt_snippet()
    if G.snipwin != nothing then
        if ui.is_open(G.snipwin) then
            return nothing
        end if
    end if
    r = studio_ui.snippet_rows(G.app)
    if not r.ok then
        G.last_action = r.why
        G.last_detail = r.name
        return qt_redraw()
    end if
    G.snip_rows = r.rows
    G.snipwin = qt_wire_snippet(studio_shell_qt.snippet_window(r.rows, r.engine, r.name))
    z = ui.open(G.snipwin)
    z = ui.invoke(G.snipwin, "sn_pick", "focus")
    names = []
    for each row in r.rows
        names = append(names, row.name)
    end for
    z = ui.options(G.snipwin, "sn_pick", names)
    ' DEFAULTS ARE STATE, written after the open like an editor's text.
    for each f in studio_shell_qt.snippet_fields(r.rows)
        z = ui.write(G.snipwin, f.part, f.default)
    end for
    if count(names) > 0 then
        z = ui.write(G.snipwin, "sn_pick", names[0])
    end if
    return qt_snip_show()
end function

function qt_wire_snippet(win)
    win = qt_on(win, "sn_pick", "changed", qt_snip_show)
    win = qt_on(win, "sn_insert", "pressed", on_qt_snip_insert)
    win = qt_on(win, "sn_cancel", "pressed", on_qt_snip_cancel)
    return win
end function

' Which snippet is picked: an index into `G.snip_rows`, or -1.
function qt_snip_index()
    at = ui.read(G.snipwin, "sn_pick", "index")
    if at < 0 then
        return 0 - 1
    end if
    if at >= count(G.snip_rows) then
        return 0 - 1
    end if
    return at
end function

' Show the picked snippet's fields and its description, hide the rest -- one
' function, so "which fields belong to this snippet" has one answer.
function qt_snip_show()
    sel = qt_snip_index()
    for each f in studio_shell_qt.snippet_fields(G.snip_rows)
        z = ui.set(G.snipwin, f.line, "visible", f.row = sel)
    end for
    desc = ""
    if sel >= 0 then
        desc = G.snip_rows[sel].description
    end if
    z = ui.set(G.snipwin, "sn_desc", "text", desc)
    return nothing
end function

' Every field of the picked snippet, as `{ name: text }` -- the whole of this
' window's widget-to-value read.
function qt_snip_values(sel)
    vals = {}
    for each f in studio_shell_qt.snippet_fields(G.snip_rows)
        if f.row = sel then
            vals[f.name] = ui.read(G.snipwin, f.part, "text")
        end if
    end for
    return vals
end function

' INSERT. A refusal keeps the window open with what was typed still in it and
' the reason beside the fields; success closes it and puts the caret on the
' statement's first line, so the strip names the new cell and Run runs it.
function on_qt_snip_insert()
    sel = qt_snip_index()
    if sel < 0 then
        return nothing
    end if
    r = studio_ui.insert_snippet(G.app, G.snip_rows[sel].id, qt_snip_values(sel))
    if r.action != "inserted" then
        z = ui.set(G.snipwin, "sn_note", "text", studio_ui.action_notice(r.action, r.detail))
        return nothing
    end if
    z = ui.close(G.snipwin)
    z = qt_insert_edit(r)
    z = qt_took(r)
    return qt_caret_to_model()
end function

' A builder's text goes into the editor as ONE UNDOABLE EDIT, before the
' redraw, which then finds the editor already holding the model's text -- so
' Ctrl+Z takes it back out (the step break's route).
function qt_insert_edit(r)
    if has(r, "edit") then
        doc = studio_docs.active_doc(G.app.dm)
        z = ui.replace_text(G.win, studio_shell_qt.part_editor(doc.id), r.edit)
    end if
    return nothing
end function

function on_qt_snip_cancel()
    return ui.close(G.snipwin)
end function

' The names of the fields the snippet window is SHOWING, read off the window.
function qt_snip_shown()
    out = []
    for each f in studio_shell_qt.snippet_fields(G.snip_rows)
        if ui.read(G.snipwin, f.line, "visible") then
            out = append(out, f.name)
        end if
    end for
    return out
end function

' ---- Find and Replace -------------------------------------------------------
'
' The window's one press is Up or Down: `studio_ui.find_do` runs the chosen
' operation over the chosen scope, and its answer -- always one shape -- is
' applied here and nowhere else: `edits` through `ui.replace_text` (one
' undoable step), `docs` likewise per open editor, `select` through
' `ui.select_text`, `highlight` through `ui.highlight_text`. The model was
' edited in step, so the redraw after finds the editors already holding it.

function qt_find_open()
    if G.findwin = nothing then
        return false
    end if
    return ui.is_open(G.findwin)
end function

' The parts the window holds, by the options field each one is.
function qt_find_fields()
    return ["what", "with", "folder", "filters"]
end function

function qt_find_checks()
    return ["replace", "match_case", "whole_word", "wrap", "in_selection",
            "dot_newline", "subfolders", "hidden"]
end function

' The options: read off the window while it is open, else the last used.
function qt_find_opts()
    if not qt_find_open() then
        return studio_ui.find_options(G.app)
    end if
    f = studio_find.default_options()
    for each k in qt_find_fields()
        f[k] = ui.read(G.findwin, k, "text")
    end for
    for each k in qt_find_checks()
        f[k] = ui.read(G.findwin, k, "checked")
    end for
    f.mode = ui.read(G.findwin, "mode", "text")
    f.op = ui.read(G.findwin, "op", "text")
    f.apply_to = ui.read(G.findwin, "apply_to", "text")
    return studio_ui.find_from_form(f)
end function

function qt_find_put(o)
    f = studio_ui.find_form(o)
    for each k in qt_find_fields()
        z = ui.write(G.findwin, k, f[k])
    end for
    for each k in qt_find_checks()
        z = ui.set(G.findwin, k, "checked", f[k])
    end for
    z = ui.write(G.findwin, "mode", f.mode)
    z = ui.write(G.findwin, "op", f.op)
    z = ui.write(G.findwin, "apply_to", f.apply_to)
    return qt_find_scope_shown()
end function

' The folder fields are shown only for Files in a folder.
function qt_find_scope_shown()
    o = qt_find_opts()
    return ui.set(G.findwin, "fw_files_box", "visible", o.apply_to = "folder")
end function

function qt_find_editor()
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return ""
    end if
    return studio_shell_qt.part_editor(doc.id)
end function

' The editor's selection, or its caret, as 1-based caret positions.
function qt_find_sel()
    ed = qt_find_editor()
    if ed = "" then
        return nothing
    end if
    s = ui.read(G.win, ed, "selection")
    if not is_unknown(s) then
        return { line: s.line, column: s.column, line2: s.line2, column2: s.column2 }
    end if
    c = ui.read(G.win, ed, "caret")
    return { line: c.line, column: c.column }
end function

' Put what a press answered into the editors, the note, the status line and
' the Search results pane.
function qt_find_apply(r)
    ed = qt_find_editor()
    if ed != "" then
        if count(r.edits) > 0 then
            z = ui.replace_text(G.win, ed, r.edits)
        end if
        ' Find's marks are kept in the model -- in the press's OWN answer,
        ' which `qt_took` below makes the app -- with any range shown there,
        ' and sent as one list after it (gBASIC replaces an editor's
        ' highlights whole).
        if r.highlight != nothing then
            d = studio_docs.active_doc(r.app.dm)
            if d != nothing then
                r.app = studio_ui.set_marks(r.app, d.id, r.highlight)
            end if
        end if
    end if
    if count(r.docs) > 0 then
        shown = []
        for each t in studio_ui.tab_rows(G.app)
            shown = append(shown, t.doc_id)
        end for
        for each d in r.docs
            if contains(shown, d.doc_id) then
                z = ui.replace_text(G.win, studio_shell_qt.part_editor(d.doc_id), d.edits)
            end if
        end for
    end if
    G.find_armed = r.armed
    if qt_find_open() then
        z = ui.set(G.findwin, "fw_note", "text", studio_ui.action_notice(r.action, r.detail))
    end if
    z = qt_took(r)
    if r.highlight != nothing then
        G.app = studio_view_qt.send_highlights(G.win, G.app)
    end if
    if r.results then
        z = ui.invoke(G.win, studio_shell_qt.part_find_dock(), "raise")
    end if
    if ed != "" and r.select != nothing then
        z = ui.set(G.win, ed, "selection", { line: r.select.line, column: r.select.column, line2: r.select.line2, column2: r.select.column2 })
        G.app = qt_sync_caret(G.app)
    end if
    return nothing
end function

function qt_find_go(backward)
    return qt_find_apply(studio_ui.find_do(G.app, qt_find_opts(), qt_find_sel(), backward, G.find_armed))
end function

function on_qt_fw_up()
    return qt_find_go(true)
end function

function on_qt_fw_down()
    return qt_find_go(false)
end function

function on_qt_fw_scope()
    return qt_find_scope_shown()
end function

' Open the window -- or bring the open one forward -- with the selected text
' to find when it is one line, as Notepad++ does; `how` says which menu item
' asked: Find leaves Replace unticked, Replace ticks it, Find in Files
' chooses Files in a folder.
function qt_find_show(how)
    o = studio_ui.find_options(G.app)
    if qt_find_open() then
        o = qt_find_opts()
    end if
    ed = qt_find_editor()
    if ed != "" then
        s = ui.read(G.win, ed, "selection")
        if not is_unknown(s) then
            if s.line = s.line2 and s.text != "" then
                o.what = s.text
            end if
        end if
    end if
    focus = "what"
    if how = "find" then
        o.replace = false
    end if
    if how = "replace" then
        o.replace = true
        focus = "with"
    end if
    if how = "files" then
        o.apply_to = "folder"
        o.op = "all"
        focus = "folder"
    end if
    if not qt_find_open() then
        w = studio_shell_qt.find_window()
        w = qt_on(w, "fw_up", "pressed", on_qt_fw_up)
        w = qt_on(w, "fw_down", "pressed", on_qt_fw_down)
        w = qt_on(w, "what", "entered", on_qt_fw_down)
        w = qt_on(w, "apply_to", "changed", on_qt_fw_scope)
        w = qt_on(w, "fw_unmark", "pressed", on_qt_clear_marks)
        w = qt_on(w, "fw_close", "pressed", on_qt_fw_close)
        G.findwin = w
        z = ui.open(G.findwin)
            labels = []
        for each m in studio_find.modes()
            labels = append(labels, studio_find.mode_label(m))
        end for
        z = ui.options(G.findwin, "mode", labels)
        labels = []
        for each m in studio_find.ops()
            labels = append(labels, studio_find.op_label(m))
        end for
        z = ui.options(G.findwin, "op", labels)
        labels = []
        for each m in studio_find.scopes()
            labels = append(labels, studio_find.scope_label(m))
        end for
        z = ui.options(G.findwin, "apply_to", labels)
    end if
    z = qt_find_put(o)
    G.find_armed = ""
    z = ui.invoke(G.findwin, focus, "focus")
    return nothing
end function

function on_qt_find()
    return qt_find_show("find")
end function

function on_qt_replace()
    return qt_find_show("replace")
end function

function on_qt_find_in_files()
    return qt_find_show("files")
end function

' F3 and Shift+F3: the next or previous match of the last search, no window
' needed -- and the window when there has been no search to repeat. Always a
' plain Next, whatever Do and Replace say: a key that replaced would be a
' surprise.
function qt_find_again(backward)
    o = qt_find_opts()
    if o.what = "" then
        return qt_find_show("find")
    end if
    o.op = "next"
    o.replace = false
    return qt_find_apply(studio_ui.find_do(G.app, o, qt_find_sel(), backward, ""))
end function

function on_qt_find_next()
    return qt_find_again(false)
end function

function on_qt_find_prev()
    return qt_find_again(true)
end function

function on_qt_clear_marks()
    r = studio_ui.clear_marks(G.app)
    return qt_find_apply(studio_ui._find_shape(r, false))
end function

function on_qt_fw_close()
    return ui.close(G.findwin)
end function

' A row of the Search results pane: its file opened, the match selected. The
' selection is let go afterwards, so the same row can be clicked again.
function on_qt_find_row()
    if G.redrawing then
        return nothing
    end if
    idx = ui.selected(G.win, studio_shell_qt.part_finds())
    if is_unknown(idx) then
        return nothing
    end if
    r = studio_ui.open_find_row(G.app, idx)
    z = qt_took(r)
    if r.select != nothing then
        ed = studio_shell_qt.part_editor(r.doc_id)
        z = ui.set(G.win, ed, "selection", { line: r.select.line, column: r.select.column, line2: r.select.line2, column2: r.select.column2 })
        z = ui.invoke(G.win, ed, "focus")
        G.app = qt_sync_caret(G.app)
    end if
    G.redrawing = true
    z = ui.select(G.win, studio_shell_qt.part_finds(), unknown)
    G.redrawing = false
    return nothing
end function

' ---- the data view -----------------------------------------------------------
'
' A large data file read a window at a time (`studio_data`). Every decision
' is the library's -- the cell, the flag, the status, the title; these read a
' value off the window and hand it over. Indexing runs a step per tick of the
' window's timer (`qt_data_tick`), so the first rows are there at once.

function qt_data_open()
    if G.datawin = nothing then
        return false
    end if
    return ui.is_open(G.datawin)
end function

' The grid's cell function, named in the record and asked per cell shown.
function qt_data_cell(row, column)
    if G.data_src = nothing then
        return ""
    end if
    r = studio_data.cell_of(G.data_src, row, column)
    G.data_src = r.src
    return r.text
end function

function qt_data_show(path, line)
    src = studio_data.open_data(path)
    if not src.ok then
        G.last_action = src.why
        G.last_detail = path
        return qt_redraw()
    end if
    return qt_data_build(src, line)
end function

' (Re)build the window over `src` -- the columns are the record's, so a new
' shape is a new window -- and select `line` once it is indexed.
function qt_data_build(src, line)
    if qt_data_open() then
        z = ui.close(G.datawin)
    end if
    G.data_src = studio_data.show_step(studio_data.index_step(src))
    G.data_nprob = -1
    G.data_caret = -1
    G.data_line = 0
    ' The Problems list's subject, bound out of THIS frame by the name the
    ' record declares.
    dproblems = []
    w = studio_shell_qt.data_window(G.data_src)
    w = qt_on(w, "dw_problems", "chosen", on_qt_data_problem)
    w = qt_on(w, "dw_grid", "chosen", on_qt_data_cell)
    w = qt_on(w, "dw_apply", "pressed", on_qt_data_apply)
    w = qt_on(w, "dw_revert", "pressed", on_qt_data_revert)
    w = qt_on(w, "dw_save", "pressed", on_qt_data_save)
    w = qt_on(w, "dw_find", "entered", on_qt_data_find_down)
    w = qt_on(w, "dw_find_down", "pressed", on_qt_data_find_down)
    w = qt_on(w, "dw_find_up", "pressed", on_qt_data_find_up)
    w = qt_on(w, "dw_delim", "changed", on_qt_data_shape)
    w = qt_on(w, "dw_header", "changed", on_qt_data_shape)
    w = qt_on(w, "dw_code", "changed", on_qt_data_code)
    w = qt_on(w, "dw_units", "changed", on_qt_data_units)
    w = qt_on(w, "dw_show", "changed", on_qt_data_show)
    w = qt_on(w, "dw_spec", "pressed", on_qt_data_spec)
    w = qt_on(w, "dw_split", "pressed", on_qt_data_split)
    w = qt_on(w, "dw_merge", "pressed", on_qt_data_merge)
    w = qt_on(w, "dw_rename", "pressed", on_qt_data_rename)
    w = qt_on(w, "dw_fname", "entered", on_qt_data_rename)
    w = qt_on(w, "dw_lsave", "pressed", on_qt_data_layout_save)
    w = qt_on(w, "dw_luse", "pressed", on_qt_data_layout_use)
    G.datawin = w
    z = ui.open(G.datawin)
    ' The raw line shows its tabs and spaces: a stray tab or a trailing space
    ' is often the very fault.
    on error goto next
    z = ui.set(G.datawin, "dw_line", "whitespace", true)
    if error then
        print to error "data view: whitespace on the raw line: " + error.message
        error.clear()
    end if
    on error stop
    fixed = G.data_src.kind = "fixed"
    G.redrawing = true
    z = ui.options(G.datawin, "dw_delim", studio_shell_qt.data_delimiter_labels())
    shown = G.data_src.delim
    if fixed or G.data_src.kind = "xml" then
        shown = G.data_src.kind
    end if
    z = ui.write(G.datawin, "dw_delim", studio_data.label_of_delimiter(shown))
    z = ui.set(G.datawin, "dw_header", "checked", G.data_src.header)
    z = ui.options(G.datawin, "dw_code", studio_shell_qt.data_code_labels())
    z = ui.options(G.datawin, "dw_units", studio_shell_qt.data_units_labels())
    z = ui.options(G.datawin, "dw_lchoice", qt_data_layout_choices())
    if fixed then
        z = ui.write(G.datawin, "dw_code", studio_shell_qt.data_code_labels()[G.data_src.layout.key_width])
        units = "Characters"
        if G.data_src.layout.units = "bytes" then
            units = "Bytes"
        end if
        z = ui.write(G.datawin, "dw_units", units)
        z = ui.options(G.datawin, "dw_show", studio_shell_qt.data_show_labels(G.data_src))
        shown = "All record types"
        if studio_data.shown_type(G.data_src) != "" then
            shown = studio_shell_qt.data_show_label(studio_data.shown_type(G.data_src))
        end if
        z = ui.write(G.datawin, "dw_show", shown)
    end if
    for each pn in studio_shell_qt.data_fixed_parts()
        z = ui.set(G.datawin, pn, "visible", fixed)
    end for
    ' After the loop, which would show it again: Show only when there are
    ' record types to choose between.
    if fixed then
        z = ui.set(G.datawin, "dw_show_box", "visible", G.data_src.layout.key_width > 0)
    end if
    ' XML shows its lines, or each record of a repeating element a row.
    if G.data_src.kind = "xml" then
        z = ui.options(G.datawin, "dw_show", studio_shell_qt.data_show_labels(G.data_src))
        shown = studio_shell_qt.data_lines_label()
        if studio_data.shown_type(G.data_src) != "" then
            shown = studio_shell_qt.data_record_label(studio_data.shown_type(G.data_src))
        end if
        z = ui.write(G.datawin, "dw_show", shown)
        z = ui.set(G.datawin, "dw_show_box", "visible", count(G.data_src.xml.names) > 0)
    end if
    for each pn in studio_shell_qt.data_delimited_parts()
        z = ui.set(G.datawin, pn, "visible", G.data_src.kind = "delimited")
    end for
    G.redrawing = false
    z = qt_data_refresh()
    z = ui.invoke(G.datawin, "dw_grid", "fit_columns")
    G.last_action = "data-opened"
    G.last_detail = studio_ui._leaf(src.path)
    if G.data_after != nothing then
        z = qt_data_note(G.data_after.action, G.data_after.detail)
        G.data_after = nothing
    end if
    if line > 0 then
        while G.data_src.lines < line and not G.data_src.done
            G.data_src = studio_data.index_step(G.data_src)
        end while
        G.data_src = studio_data.show_step(G.data_src)
        ' Rebuilt to show one type with a line of another selected: the
        ' type's first line, not every type again (that is a JUMP's rule).
        if studio_data.row_of(G.data_src, line).row < 0 then
            line = studio_data.row_line_of(G.data_src, 0).line
        end if
        z = qt_data_refresh()
        if line > 0 then
            z = qt_data_select(line)
        end if
    end if
    return nothing
end function

' The grid's row count, the Problems list, the title and the edit count.
function qt_data_refresh()
    src = G.data_src
    z = ui.rows(G.datawin, "dw_grid", studio_data.data_rows(src))
    n = count(src.problems)
    if n != G.data_nprob then
        dproblems = []
        for each p in src.problems
            dproblems = append(dproblems, { label: studio_data.problem_label(src, p) })
        end for
        if count(dproblems) = 0 then
            dproblems = [{ label: "(none so far)" }]
        end if
        z = ui.refresh(G.datawin, "dw_problems")
        G.data_nprob = n
        head = "Problems (" + string(n + src.more_problems) + ")"
        if src.more_problems > 0 then
            head = head + " -- the first " + string(n) + " listed"
        end if
        z = ui.set(G.datawin, "dw_problems_head", "text", head)
    end if
    z = ui.set(G.datawin, "dw_title", "text", studio_data.title_of(src, studio_ui._leaf(src.path)))
    z = ui.set(G.datawin, "dw_edits", "text", string(studio_data.edited_count(src)) + " line(s) edited")
    return nothing
end function

' A REBUILD IS NEVER DONE FROM THE WINDOW'S OWN HANDLER. Closing the data
' window inside its delimiter choice's `changed` (or its Save button's
' `pressed`) deleted the widget whose signal Qt was still delivering: a
' segmentation fault in nine runs of ten, measured. So a handler asks, and
' the next tick of the window's timer rebuilds, after the signal is done --
' the rule the browser's selection handler already follows.
function qt_data_rebuild_later(src, line)
    G.data_pending = { src: src, line: line }
    return nothing
end function

' The same, with the notice the rebuilt window is to show: a note written
' into the window being replaced would go with it.
function qt_data_rebuild_saying(src, line, action, detail)
    G.data_after = { action: action, detail: detail }
    G.last_action = action
    G.last_detail = detail
    return qt_data_rebuild_later(src, line)
end function

' One step of indexing, from the window's timer (and a tier's loop).
function qt_data_tick()
    if G.data_pending != nothing then
        p = G.data_pending
        G.data_pending = nothing
        z = qt_data_build(p.src, p.line)
        return nothing
    end if
    if not qt_data_open() then
        return nothing
    end if
    if not G.data_src.done or not studio_data.show_done(G.data_src) then
        G.data_src = studio_data.show_step(studio_data.index_step(G.data_src))
        z = qt_data_refresh()
    end if
    return qt_data_caret_poll()
end function

' Select a file line: the grid's row, scrolled to, and its raw line shown.
function qt_data_select(line)
    r = studio_data.row_of(G.data_src, line)
    G.data_src = r.src
    row = r.row
    if row < 0 and studio_data.shown_type(G.data_src) != "" then
        ' A line of another type (a problem, a find): every type again.
        s = studio_data.show_type(G.data_src, "")
        if G.data_src.kind = "xml" then
            return qt_data_rebuild_saying(s.src, line, "show-not-record", "line " + string(line) + " is in no <" + studio_data.shown_type(G.data_src) + ">")
        end if
        return qt_data_rebuild_saying(s.src, line, "show-other", "line " + string(line) + " is not type " + studio_data.shown_type(G.data_src))
    end if
    if row < 0 then
        row = 0
    end if
    G.redrawing = true
    z = ui.select(G.datawin, "dw_grid", row)
    G.redrawing = false
    top = row - 3
    if top < 0 then
        top = 0
    end if
    z = ui.scroll_to(G.datawin, "dw_grid", top)
    return qt_data_show_line(line)
end function

function qt_data_show_line(line)
    G.data_line = line
    r = studio_data.line_text(G.data_src, line)
    G.data_src = r.src
    t = r.text
    if t = nothing then
        t = ""
    end if
    z = ui.write(G.datawin, "dw_line", t)
    if G.data_src.kind = "fixed" then
        z = ui.write(G.datawin, "dw_ruler", studio_data.ruler_of(G.data_src, r.text))
    end if
    G.data_caret = -1
    return qt_data_status(0)
end function

function qt_data_status(col)
    r = studio_data.line_text(G.data_src, G.data_line)
    G.data_src = r.src
    st = studio_data.status_of(G.data_src, G.data_line, r.text, col)
    G.data_src = st.src
    return ui.set(G.datawin, "dw_status", "text", st.text)
end function

' THE CURRENT CELL (gBASIC 0ebbce30, asked for Matthew's "deep down in the
' rows, I cannot easily tell what column my cursor is on"): a cell chosen
' in the grid, by a click or the arrows along a row, shows its line and puts
' the raw line's caret on that field, so the status line names the column
' by the caret's own rule. Until then the grid's selection was POLLED a tick
' at a time, an asking table having had no `chosen`.
function on_qt_data_cell()
    if G.redrawing or not qt_data_open() then
        return nothing
    end if
    c = ui.current(G.datawin, "dw_grid")
    if is_unknown(c) then
        return nothing
    end if
    p = studio_data.cell_place(G.data_src, c.row, c.column)
    G.data_src = p.src
    line = p.line
    if line < 1 then
        return nothing
    end if
    if line != G.data_line then
        z = qt_data_show_line(line)
    end if
    col = p.caret
    if col > 0 then
        z = ui.set(G.datawin, "dw_line", "caret", { line: 1, column: col })
    end if
    G.data_caret = col
    return qt_data_status(col)
end function

' THE COLUMN UNDER THE CARET, from the raw line's editor, as the caret moves
' along the line itself.
function qt_data_caret_poll()
    if G.data_line < 1 then
        return nothing
    end if
    c = ui.read(G.datawin, "dw_line", "caret")
    if is_unknown(c) then
        return nothing
    end if
    if c.line > 1 then
        return nothing
    end if
    if c.column != G.data_caret then
        G.data_caret = c.column
        z = qt_data_status(c.column)
    end if
    return nothing
end function

' Where a part is drawn, from its window's corner (gBASIC 02225d7d): the
' Find window's tier asserts its layout by these, since a caption right-
' justified or a pair centred is otherwise only seen in a capture.
function qt_right_edges_agree(w, parts)
    edges = []
    for each p in parts
        edges = append(edges, ui.read(w, p, "x") + ui.read(w, p, "width"))
    end for
    for each e in edges
        if abs(e - edges[0]) > 1 then
            return false
        end if
    end for
    return true
end function

function qt_centred_under(w, a, b, column_part)
    left = ui.read(w, a, "x")
    right = ui.read(w, b, "x") + ui.read(w, b, "width")
    mid_pair = (left + right) / 2
    mid_col = ui.read(w, column_part, "x") + ui.read(w, column_part, "width") / 2
    return abs(mid_pair - mid_col) <= 2
end function

' The tier's helpers: a pending rebuild done and the file indexed; the
' caret put in the raw line and read by the poll, as a person's would be;
' the grid's headings and one row's cells.
function qt_data_index_all()
    z = qt_data_tick()
    deadline = monotonic() + 60
    while not (G.data_src.done and studio_data.show_done(G.data_src)) and monotonic() < deadline
        z = qt_data_tick()
    end while
    return nothing
end function

function qt_data_caret_at(col)
    z = ui.set(G.datawin, "dw_line", "caret", { line: 1, column: col })
    return qt_data_tick()
end function

function qt_data_headings()
    out = []
    i = 1
    while i <= G.data_src.expected
        out = append(out, ui.heading(G.datawin, "dw_grid", i))
        i = i + 1
    end while
    return join(out, " | ")
end function

function qt_data_row_cells(row)
    out = ["[" + ui.cell(G.datawin, "dw_grid", row, "flag") + "]"]
    i = 0
    while i < G.data_src.expected
        out = append(out, ui.cell(G.datawin, "dw_grid", row, "c" + string(i)))
        i = i + 1
    end while
    if G.data_src.kind != "xml" then
        out = append(out, "(more: " + ui.cell(G.datawin, "dw_grid", row, "more") + ")")
    end if
    return join(out, " ")
end function

function on_qt_data_problem()
    if G.redrawing then
        return nothing
    end if
    idx = ui.selected(G.datawin, "dw_problems")
    if is_unknown(idx) then
        return nothing
    end if
    if idx < count(G.data_src.problems) then
        z = qt_data_select(G.data_src.problems[idx].line)
    end if
    G.redrawing = true
    z = ui.select(G.datawin, "dw_problems", unknown)
    G.redrawing = false
    return nothing
end function

function qt_data_note(action, detail)
    G.last_action = action
    G.last_detail = detail
    return ui.set(G.datawin, "dw_note", "text", studio_ui.action_notice(action, detail))
end function

function on_qt_data_apply()
    if G.data_line < 1 then
        return nothing
    end if
    G.data_src = studio_data.set_line(G.data_src, G.data_line, ui.read(G.datawin, "dw_line", "text"))
    z = qt_data_refresh()
    z = qt_data_status(G.data_caret)
    return qt_data_note("data-applied", string(G.data_line))
end function

function on_qt_data_revert()
    if G.data_line < 1 then
        return nothing
    end if
    G.data_src = studio_data.revert_line(G.data_src, G.data_line)
    z = qt_data_refresh()
    z = qt_data_show_line(G.data_line)
    return qt_data_note("data-reverted", string(G.data_line))
end function

function on_qt_data_save()
    sv = studio_data.save(G.data_src)
    if sv.why = "data-nothing-to-save" then
        return qt_data_note(sv.why, "")
    end if
    G.last_action = sv.why
    G.last_detail = string(sv.written)
    z = ui.set(G.datawin, "dw_note", "text", studio_ui.action_notice(sv.why, string(sv.written)))
    return qt_data_rebuild_later(sv.src, G.data_line)
end function

function qt_data_find(backward)
    o = studio_find.default_options()
    o.what = ui.read(G.datawin, "dw_find", "text")
    o.match_case = ui.read(G.datawin, "dw_find_case", "checked")
    if ui.read(G.datawin, "dw_find_regex", "checked") then
        o.mode = "regex"
    end if
    c = studio_find.compile(o)
    if not c.ok then
        return qt_data_note(c.why, c.detail)
    end if
    ' Multi-line, as `find_line` requires: Normal has no anchors to differ
    ' over, and Regular expression is compiled with "m".
    fr = studio_data.find_line(G.data_src, c.re, G.data_line, backward, true)
    G.data_src = fr.src
    if fr.line = 0 then
        return qt_data_note("data-not-found", "")
    end if
    z = qt_data_select(fr.line)
    if fr.wrapped then
        return qt_data_note("data-found-wrapped", string(fr.line))
    end if
    return qt_data_note("data-found", string(fr.line))
end function

function on_qt_data_find_down()
    return qt_data_find(false)
end function

function on_qt_data_find_up()
    return qt_data_find(true)
end function

' A new delimiter or header: the columns change, so the window is rebuilt
' over the same file, re-indexed, at the same line.
function on_qt_data_shape()
    if G.redrawing then
        return nothing
    end if
    d = studio_data.delimiter_of_label(ui.read(G.datawin, "dw_delim", "text"))
    h = ui.read(G.datawin, "dw_header", "checked")
    if d = "fixed" then
        if G.data_src.kind = "fixed" then
            return nothing
        end if
        return qt_data_rebuild_later(studio_data.set_code_width(G.data_src, -1), G.data_line)
    end if
    if d = "xml" then
        if G.data_src.kind = "xml" then
            return nothing
        end if
        return qt_data_rebuild_later(studio_data.set_xml(G.data_src), G.data_line)
    end if
    src = studio_data.set_shape(G.data_src, d, h)
    return qt_data_rebuild_later(src, G.data_line)
end function

' ---- the data view's fixed-width layout: every decision `studio_data`'s and
' `studio_fixed`'s; the caret in the raw line is the pointer.

function qt_data_layout_choices()
    names = studio_ui.layout_names(G.app)
    if count(names) = 0 then
        return ["(no saved layouts)"]
    end if
    return names
end function

function on_qt_data_code()
    if G.redrawing then
        return nothing
    end if
    label = ui.read(G.datawin, "dw_code", "text")
    labels = studio_shell_qt.data_code_labels()
    kw = 0
    i = 0
    for each l in labels
        if l = label then
            kw = i
        end if
        i = i + 1
    end for
    return qt_data_rebuild_saying(studio_data.set_code_width(G.data_src, kw), G.data_line, "data-code", label)
end function

' SHOW ONE RECORD TYPE: the columns become that type's, so the window is
' rebuilt, on the next tick (never from its own handler).
function on_qt_data_show()
    if G.redrawing then
        return nothing
    end if
    label = ui.read(G.datawin, "dw_show", "text")
    key = ""
    if G.data_src.kind = "fixed" then
        for each t in G.data_src.layout.types
            if studio_shell_qt.data_show_label(t.key) = label then
                key = t.key
            end if
        end for
    end if
    if G.data_src.kind = "xml" then
        for each n in G.data_src.xml.names
            if studio_shell_qt.data_record_label(n) = label then
                key = n
            end if
        end for
    end if
    r = studio_data.show_type(G.data_src, key)
    if not r.ok then
        if G.data_src.kind = "xml" then
            return qt_data_note(r.why, key)
        end if
        return qt_data_note(r.why, label)
    end if
    if G.data_src.kind = "xml" then
        if key = "" then
            return qt_data_rebuild_saying(r.src, G.data_line, "show-lines", "")
        end if
        return qt_data_rebuild_saying(r.src, G.data_line, "show-records", key)
    end if
    if key = "" then
        return qt_data_rebuild_saying(r.src, G.data_line, "show-all", "")
    end if
    return qt_data_rebuild_saying(r.src, G.data_line, "show-type", key)
end function

' IMPORT SPEC…: a vendor's field table, chosen with Qt's file chooser,
' read as the layout (`studio_data.import_spec`); the columns change, so
' the window is rebuilt on the next tick. A refusal says why, in place.
function on_qt_data_spec()
    if not qt_data_open() then
        return nothing
    end if
    chosen = ui.choose_file(G.datawin, { title: "Import Specification", folder: studio_docs._dirname(G.data_src.path) })
    if is_unknown(chosen) then
        return qt_data_note("folder-cancelled", "")
    end if
    f{file} = studio_paths.from_os(chosen)
    r = studio_data.import_spec(G.data_src, read(f))
    if not r.ok then
        return qt_data_note(r.why, r.detail)
    end if
    return qt_data_rebuild_saying(r.src, G.data_line, r.why, r.detail)
end function

function on_qt_data_units()
    if G.redrawing then
        return nothing
    end if
    units = "chars"
    if ui.read(G.datawin, "dw_units", "text") = "Bytes" then
        units = "bytes"
    end if
    return qt_data_rebuild_saying(studio_data.set_units(G.data_src, units), G.data_line, "data-units", studio_fixed.unit_word(units))
end function

' Split, merge or rename at the raw line's caret. The line's record type is
' read from the FILE's line, not the editor's text, which may be mid-edit.
function qt_data_layout(op, name)
    r = studio_data.line_text(G.data_src, G.data_line)
    G.data_src = r.src
    col = G.data_caret
    if G.data_line < 1 then
        col = 0
    end if
    e = studio_data.edit_layout(G.data_src, op, r.text, col, name)
    if not e.ok then
        return qt_data_note(e.why, "")
    end if
    if op = "rename" then
        ' The columns' names are the record's: a rebuild, as for a split.
        z = ui.write(G.datawin, "dw_fname", "")
    end if
    return qt_data_rebuild_saying(e.src, G.data_line, e.why, "")
end function

function on_qt_data_split()
    return qt_data_layout("split", "")
end function

function on_qt_data_merge()
    return qt_data_layout("merge", "")
end function

function on_qt_data_rename()
    return qt_data_layout("rename", ui.read(G.datawin, "dw_fname", "text"))
end function

function on_qt_data_layout_save()
    r = studio_ui.save_layout(G.app, ui.read(G.datawin, "dw_lname", "text"), G.data_src.layout)
    if r.why = "layout-saved" then
        G.redrawing = true
        z = ui.options(G.datawin, "dw_lchoice", qt_data_layout_choices())
        z = ui.write(G.datawin, "dw_lchoice", r.detail)
        G.redrawing = false
    end if
    return qt_data_note(r.why, r.detail)
end function

function on_qt_data_layout_use()
    name = ui.read(G.datawin, "dw_lchoice", "text")
    lay = studio_ui.load_layout(G.app, name)
    if lay = nothing then
        return qt_data_note("layout-none", "")
    end if
    return qt_data_rebuild_saying(studio_data.set_layout(G.data_src, lay), G.data_line, "layout-used", name)
end function

' File ▸ Open Data File…: Qt's file chooser, starting at the active project.
function on_qt_open_data()
    start = studio_ui.folder_start(G.app, "")
    chosen = ui.choose_file(G.win, { title: "Open Data File", folder: start })
    if is_unknown(chosen) then
        G.last_action = "folder-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    z = qt_data_show(studio_paths.from_os(chosen), 0)
    return qt_redraw()
end function

' The browser's Open as Data, on the row the menu was raised on.
function on_qt_ctx_open_data()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    z = qt_data_show(r.path, 0)
    return qt_redraw()
end function

' ---- STU-17: Schema… --------------------------------------------------------
'
' A BLOCKING catalog read with a timeout, refused by name before a window
' opens (`studio_ui.schema_tables`); a table's columns are read ON DEMAND when
' it is picked (`schema_columns`), so the question shown is always about the
' table on screen. `insert_schema_select` writes `select <every column>`.
function on_qt_schema()
    if G.schemawin != nothing then
        if ui.is_open(G.schemawin) then
            return nothing
        end if
    end if
    r = studio_ui.schema_tables(G.app)
    if not r.ok then
        G.last_action = r.why
        G.last_detail = r.detail
        return qt_redraw()
    end if
    c = studio_ui.sql_connection(G.app, studio_docs.active_doc(G.app.dm))
    G.schema_tables = r.tables
    G.schema_columns = []
    w = studio_shell_qt.schema_window(c.name, c.conn.driver)
    w = qt_on(w, "sc_pick", "changed", qt_schema_pick)
    w = qt_on(w, "sc_insert", "pressed", on_qt_schema_insert)
    w = qt_on(w, "sc_close", "pressed", on_qt_schema_close)
    G.schemawin = w
    z = ui.open(G.schemawin)
    z = ui.invoke(G.schemawin, "sc_pick", "focus")
    z = ui.set(G.schemawin, "sc_asked", "text", r.source)
    names = []
    for each t in r.tables
        names = append(names, studio_schema.table_label(t))
    end for
    ' Filling the list picks its first entry, which fires the pick handler --
    ' so the window opens on the first table's columns and not a blank pane
    ' that reads as still loading.
    z = ui.options(G.schemawin, "sc_pick", names)
    return qt_schema_pick()
end function

function qt_schema_index()
    at = ui.read(G.schemawin, "sc_pick", "index")
    if at < 0 then
        return 0 - 1
    end if
    if at >= count(G.schema_tables) then
        return 0 - 1
    end if
    return at
end function

function qt_schema_pick()
    i = qt_schema_index()
    if i < 0 then
        return nothing
    end if
    r = studio_ui.schema_columns(G.app, G.schema_tables[i])
    if not r.ok then
        z = ui.write(G.schemawin, "sc_cols", "")
        z = ui.set(G.schemawin, "sc_note", "text", studio_ui.action_notice(r.why, r.detail))
        G.schema_columns = []
        return nothing
    end if
    lines = []
    for each col in r.columns
        lines = append(lines, studio_schema.column_label(col))
    end for
    text = join(lines, chr(10))
    if count(lines) = 0 then
        ' An empty answer means the name did not match, which is worth saying.
        text = "(the database returned no columns for this table)"
    end if
    z = ui.write(G.schemawin, "sc_cols", text)
    z = ui.set(G.schemawin, "sc_asked", "text", r.source)
    z = ui.set(G.schemawin, "sc_note", "text", "")
    G.schema_columns = r.columns
    return nothing
end function

' Kept OPEN on a refusal, like the snippet window: the thing to fix is here.
function on_qt_schema_insert()
    i = qt_schema_index()
    t = nothing
    if i >= 0 then
        t = G.schema_tables[i]
    end if
    r = studio_ui.insert_schema_select(G.app, t, G.schema_columns)
    if r.action != "inserted" then
        z = ui.set(G.schemawin, "sc_note", "text", studio_ui.action_notice(r.action, r.detail))
        return nothing
    end if
    z = ui.close(G.schemawin)
    z = qt_insert_edit(r)
    z = qt_took(r)
    return qt_caret_to_model()
end function

function on_qt_schema_close()
    return ui.close(G.schemawin)
end function

' PUT THE WIDGET'S CARET WHERE THE MODEL SAYS. An insert moves the caret in the
' model; the renderer writes text and never a caret, so without this the next
' caret poll reads the widget and syncs the model away from what was written.
function qt_caret_to_model()
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return nothing
    end if
    line = doc.cursor.line
    if line < 1 then
        line = 1
    end if
    col = doc.cursor.column
    if col < 1 then
        col = 1
    end if
    z = ui.set(G.win, studio_shell_qt.part_editor(doc.id), "caret", { line: line, column: col })
    G.app = qt_sync_caret(G.app)
    return nothing
end function

' Two spaces before every line, so a block reads as belonging to its heading.
' The blocks Qt holds in one editor, as "id@line kind" with the flags that
' are not the default. Every value is Qt's own readback.
' One table block as Qt draws it: wide or tall (its row names), its column
' headings, its alignment, and its height.
function qt_table_block(win, ed, id)
    for each b in ui.blocks(win, ed)
        if b.id = id then
            t = "columns " + json_encode(default(b["column_names"], []))
            t = t + " rows " + json_encode(default(b["row_names"], []))
            if has(b, "align") then
                t = t + " align " + json_encode(b.align)
            end if
            if has(b, "row_align") then
                t = t + " row_align " + json_encode(b.row_align)
            end if
            return t + " height " + string(b.max_height)
        end if
    end for
    return "(no such block)"
end function

' Is a second window open? `ui.is_open` refuses `nothing`.
function qt_np_open(w)
    if is_nothing(w) then
        return false
    end if
    return ui.is_open(w)
end function

function qt_inline_report(win, ed)
    out = []
    for each b in ui.blocks(win, ed)
        t = b.id + "@" + string(b.line) + " " + b.kind
        if default(b["tone"], "plain") != "plain" then
            t = t + " " + b.tone
        end if
        if b.collapsed then
            t = t + " collapsed"
        end if
        if b.height <= 0 then
            t = t + " NO-HEIGHT"
        end if
        out = append(out, t)
    end for
    if count(out) = 0 then
        return "(no blocks)"
    end if
    return join(out, ", ")
end function

function qt_fold_report(win, ed)
    out = []
    for each f in ui.fold(win, ed)
        out = append(out, string(f.from) + "-" + string(f.to))
    end for
    if count(out) = 0 then
        return "no folds"
    end if
    return "folds " + join(out, ", ")
end function

function qt_prose_report(win, ed)
    return qt_inline_report(win, ed) + "; " + qt_fold_report(win, ed)
end function

function qt_indent(text)
    out = []
    for each l in split(text, chr(10))
        out = append(out, "  " + l)
    end for
    return join(out, chr(10))
end function

' ---- STU-7 / STU-9: Bind, and the overlay acts --------------------------------
'
' Adapters, all seven. The DECISIONS -- may this branch carry an overlay, does
' this section sit below the point, does anything conflict, may this be
' promoted -- live in studio_ui, where the headless suite presses them.

' BIND reads `name = value` from the header's name field, which is where a
' typed value comes from everywhere else in this window.
function on_qt_bind()
    return qt_took(studio_ui.bind_selected(G.app, qt_typed_name()))
end function

function on_qt_overlay_edit()
    r = studio_ui.begin_overlay(G.app)
    opened = false
    if r.action = "overlay-began" then
        opened = true
    end if
    if r.action = "overlay-open" then
        opened = true
    end if
    if opened then
        z = ui.write(G.win, "ov_editor", r.text)
        z = ui.set(G.win, "ov_editor", "visible", true)
    end if
    return qt_took(r)
end function

' Save what the OVERLAY editor holds -- never the source editor's text.
function on_qt_overlay_save()
    return qt_took(studio_ui.save_overlay(G.app, ui.read(G.win, "ov_editor", "text")))
end function

function on_qt_overlay_compare()
    d = studio_ui.overlay_diff(G.app)
    G.app = d.app
    z = ui.write(G.win, "ov_diff", join(d.lines, chr(10)))
    G.last_action = "overlay-compared"
    G.last_detail = string(count(d.lines)) + " line(s)"
    return qt_redraw()
end function

function on_qt_overlay_rebase()
    return qt_took(studio_ui.rebase_overlay(G.app))
end function

' PROMOTE writes the overlay into the document as an unsaved edit; the source
' editor follows on the redraw because the renderer writes what the model holds.
function on_qt_overlay_promote()
    r = studio_ui.promote_overlay(G.app)
    ' PROMOTE CONSUMES THE BRANCH'S OVERLAYS (`drop_branch`), so the overlay
    ' editor would be left showing an overlay that no longer exists -- which
    ' the GTK window does, and which reads as one still waiting to be saved.
    if r.action = "overlay-promoted" then
        z = ui.set(G.win, "ov_editor", "visible", false)
    end if
    return qt_took(r)
end function

function on_qt_overlay_discard()
    r = studio_ui.discard_overlay(G.app)
    if r.action = "overlay-discarded" then
        z = ui.set(G.win, "ov_editor", "visible", false)
    end if
    return qt_took(r)
end function

'' The pane sizes on screen, to the nearest 10 pixels -- the layout's own
' margins are Qt's; what matters is which workspace's sizes are showing.
function qt_panes_text()
    p = qt_panes_read()
    return "files " + string(round(p.files / 10) * 10) + ", side " + string(round(p.side / 10) * 10) + ", console " + string(round(p.console / 10) * 10)
end function

' The last `n` non-blank lines of a text.
function qt_tail(text, n)
    lines = []
    for each l in split(text, chr(10))
        if trim(l) != "" then
            lines = append(lines, l)
        end if
    end for
    if count(lines) > n then
        lines = slice(lines, count(lines) - n, n)
    end if
    return join(lines, chr(10))
end function

' Every line of a block behind a bar, so blank lines and trailing spaces in an
' editor's text show in a golden rather than vanishing.
function qt_bar(text)
    out = []
    for each l in split(text, chr(10))
        out = append(out, "    |" + l)
    end for
    return join(out, chr(10))
end function

' ---- STU-6: Where was I? ------------------------------------------------------
'
' THE PROVIDER COMES FROM `studio_providers.resolve`: the secret store first,
' the environment second, and it says which -- where the GTK button read
' ANTHROPIC_API_KEY itself. A missing key is a SENTENCE in the pane, never a
' raise. `agent_handle` on the app is a test seam of the shape `secret_key`
' already is: a handle with a scripted transport, so the tier presses the real
' button with no network.
function on_qt_ask()
    ' A CLI backend is asked like any other message: not here, and not of the
    ' API provider.
    if contains(studio_assistant.cli_backends(), studio_ui.assistant_backend(G.app)) then
        z = qt_ai_own_listen()
        return qt_took(studio_ui.assistant_send(G.app, studio_ui.where_was_i_message(G.app)))
    end if
    h = G.app["agent_handle"]
    if is_unknown(h) then
        r = studio_providers.resolve(G.app.paths.home, studio_ui._secret_key(G.app),
                                     studio_providers.default_id(), "")
    else
        r = { ok: true, handle: h, why: "" }
    end if
    ws = G.app.model.workspace
    if ws = nothing then
        return nothing
    end if
    text = ""
    ok = false
    if not r.ok then
        text = "not configured — " + r.why
    else
        if studio_ui.assistant_open(G.app) then
            z = ui.set(G.win, "asst_state", "text", "asking here in Studio…")
        end if
        m = studio_agent.model(r.handle, qt_agent_tools())
        ' A FAILED REQUEST RAISES (llm), and a raise here ended Studio: it is
        ' caught, and becomes Studio's note in the conversation.
        on error goto next
        a = studio_agent.ask(m, G.app, G.log, studio_agent.default_question())
        if error then
            a = { ok: false, text: "", why: error.message, failed: true }
        end if
        on error stop
        if a.ok then
            text = a.text
            ok = true
        else
            text = studio_ui.provider_failure(a.why)
        end if
    end if
    ' INTO THE CONVERSATION, as an exchange like any other.
    G.app = studio_assistant.add_local(G.app, ws.id, studio_agent.default_question(), text, ok)
    G.last_action = ""
    G.last_detail = ""
    return qt_redraw()
end function

' ---- AI sessions through the bridge (studio_bridge) --------------------------
'
' The window LISTENS, when Settings > Let AI Sessions Connect is on, on a
' Unix socket in Studio's home that only this user can open (0600). Each
' connection is one MCP session, BOUND to a workspace by its first line --
' the bridge's hello naming one, or none for the workspace in front then --
' and every tool call is answered against THAT workspace, on a copy of the
' app with it in front: what the person has on screen does not move it.

function qt_ai_start()
    if G.ai_listener != nothing then
        return nothing
    end if
    path = studio_bridge.socket_path(G.app.paths.home)
    f{file} = path
    on error goto next
    ' A socket left at the path is replaced: from a Studio that crashed, or
    ' another Studio on this home, which is unsupported anyway (the last one
    ' to close writes the home).
    if exists(f) then
        delete(f)
    end if
    l = net.listen({ path: path, mode: "0600" })
    if error then
        G.last_action = "ai-listen-failed"
        G.last_detail = error.message
        return nothing
    end if
    on error stop
    G.ai_listener = l
    return nothing
end function

' The Assistant's own CLI agent reaches Studio through the same socket, so
' the window listens before one is started, whatever Let AI Sessions Connect
' says; other sessions are still refused at their hello while it is off.
function qt_ai_own_listen()
    if contains(studio_assistant.cli_backends(), studio_ui.assistant_backend(G.app)) then
        z = qt_ai_start()
    end if
    return nothing
end function

' Let AI Sessions Connect turned OFF: the other sessions are closed; the
' Assistant's own stay, and so does the listener while one is connected
' (the next Assistant message starts it again otherwise).
function qt_ai_stop_others()
    kept = []
    for each s in G.ai_sessions
        if s.own then
            kept = append(kept, s)
        else
            if G.ai_ask != nothing then
                if G.ai_ask.sid = s.id then
                    G.ai_ask = nothing
                    z = ui.close(G.aiaskwin)
                end if
            end if
            z = s.conn.close()
        end if
    end for
    G.ai_sessions = kept
    G.app["ai_sessions"] = qt_ai_names()
    z = qt_ais_refresh()
    if count(kept) = 0 then
        return qt_ai_stop()
    end if
    return nothing
end function

function qt_ai_stop()
    if G.ai_ask != nothing then
        G.ai_ask = nothing
        z = ui.close(G.aiaskwin)
    end if
    for each s in G.ai_sessions
        z = s.conn.close()
    end for
    G.ai_sessions = []
    if G.ai_listener != nothing then
        z = G.ai_listener.close()
        G.ai_listener = nothing
    end if
    G.app["ai_sessions"] = []
    z = qt_ais_refresh()
    return nothing
end function

' CONNECTED AI SESSIONS…: the sessions that were let in, one row each,
' and Disconnect for the one chosen. The rows are `studio_ui`'s labels;
' the list is redrawn whenever a session comes or goes.
function qt_ai_listed()
    out = []
    for each s in G.ai_sessions
        if s.bound and s.refused = "" then
            out = append(out, s)
        end if
    end for
    return out
end function

function on_qt_ai_sessions()
    if count(qt_ai_listed()) = 0 then
        G.last_action = "ai-none"
        G.last_detail = ""
        return qt_redraw()
    end if
    if G.aisesswin != nothing then
        if ui.is_open(G.aisesswin) then
            return qt_ais_refresh()
        end if
    end if
    aisessions = []
    w = studio_shell_qt.ai_sessions_window()
    w = qt_on(w, "ais_drop", "pressed", on_qt_ais_drop)
    w = qt_on(w, "ais_close", "pressed", on_qt_ais_close)
    G.aisesswin = w
    z = ui.open(G.aisesswin)
    return qt_ais_refresh()
end function

function qt_ais_refresh()
    if G.aisesswin = nothing then
        return nothing
    end if
    if not ui.is_open(G.aisesswin) then
        return nothing
    end if
    aisessions = []
    for each s in qt_ai_listed()
        aisessions = append(aisessions, { label: studio_ui.ai_session_label(s) })
    end for
    z = ui.refresh(G.aisesswin, "ais_list")
    return nothing
end function

function on_qt_ais_drop()
    listed = qt_ai_listed()
    i = ui.selected(G.aisesswin, "ais_list")
    if is_unknown(i) or i >= count(listed) then
        z = ui.set(G.aisesswin, "ais_note", "text", studio_ui.action_notice("ai-none-chosen", ""))
        return nothing
    end if
    s = listed[i]
    if G.ai_ask != nothing then
        if G.ai_ask.sid = s.id then
            G.ai_ask = nothing
            z = ui.close(G.aiaskwin)
        end if
    end if
    z = s.conn.close()
    kept = []
    for each x in G.ai_sessions
        if x.id != s.id then
            kept = append(kept, x)
        end if
    end for
    G.ai_sessions = kept
    G.app["ai_sessions"] = qt_ai_names()
    G.last_action = "ai-dropped"
    G.last_detail = s.ws_name
    z = ui.set(G.aisesswin, "ais_note", "text", studio_ui.action_notice("ai-dropped", s.ws_name))
    z = qt_ais_refresh()
    return qt_redraw()
end function

function on_qt_ais_close()
    if G.aisesswin != nothing then
        if ui.is_open(G.aisesswin) then
            z = ui.close(G.aisesswin)
        end if
    end if
    return nothing
end function

function qt_ai_names()
    out = []
    for each s in G.ai_sessions
        if s.bound and s.refused = "" then
            out = append(out, s.ws_name)
        end if
    end for
    return out
end function

function on_qt_ai_connect()
    r = studio_ui.toggle_ai_connect(G.app)
    G.app = r.app
    if r.action = "ai-connect-on" then
        z = qt_ai_start()
        if G.last_action = "ai-listen-failed" then
            return qt_redraw()
        end if
    else
        z = qt_ai_stop_others()
    end if
    return qt_took(r)
end function

function qt_ai_event(e)
    if e.kind = "accepted" then
        G.ai_sessions = append(G.ai_sessions, { id: e.connection.id, conn: e.connection,
                                                ws_id: "", ws_name: "", bound: false, refused: "", own: false,
                                                client: "" })
        return nothing
    end if
    if e.kind = "data" then
        l = e.connection.take_line()
        while not is_unknown(l)
            z = qt_ai_line(e.connection.id, l)
            l = e.connection.take_line()
        end while
        return nothing
    end if
    if e.kind = "closed" then
        kept = []
        gone = ""
        if G.ai_ask != nothing then
            if G.ai_ask.sid = e.connection.id then
                G.ai_ask = nothing
                z = ui.close(G.aiaskwin)
            end if
        end if
        for each s in G.ai_sessions
            if s.id = e.connection.id then
                gone = s.ws_name
            else
                kept = append(kept, s)
            end if
        end for
        if count(kept) != count(G.ai_sessions) then
            G.ai_sessions = kept
            G.app["ai_sessions"] = qt_ai_names()
            z = qt_ais_refresh()
            if ui.is_open(G.win) then
                G.last_action = "ai-session-closed"
                G.last_detail = gone
                z = qt_redraw()
            end if
        end if
    end if
    return nothing
end function

function qt_ai_session(cid)
    for each s in G.ai_sessions
        if s.id = cid then
            return s
        end if
    end for
    return nothing
end function

function qt_ai_put(s)
    out = []
    for each x in G.ai_sessions
        if x.id = s.id then
            out = append(out, s)
        else
            out = append(out, x)
        end if
    end for
    G.ai_sessions = out
    return nothing
end function

' A workspace by its NAME (what a person types after --workspace) or its ID
' (what the Assistant's own Claude Code session is given: a name can be
' changed under a running session, an id cannot).
function qt_ai_workspace(name)
    for each w in studio.workspace_list(G.app)
        if w.name = name or w.id = name then
            return w
        end if
    end for
    return nothing
end function

function qt_ai_line(cid, line)
    s = qt_ai_session(cid)
    if s = nothing then
        return nothing
    end if
    if not s.bound then
        h = studio_bridge.hello_of(line)
        want = ""
        if h.hello then
            want = h.workspace
        end if
        if want = "" then
            ws = G.app.model.workspace
            if ws = nothing then
                s.refused = "gBASIC Studio has no workspace open"
            else
                s.ws_id = ws.id
                s.ws_name = ws.name
            end if
        else
            w = qt_ai_workspace(want)
            if w = nothing then
                s.refused = studio_bridge.no_workspace(want)
            else
                s.ws_id = w.id
                s.ws_name = w.name
            end if
        end if
        ' Studio's OWN Assistant comes in with the window's key; any other
        ' session only while Let AI Sessions Connect is on.
        s.own = h.key != "" and h.key = G.app.bridge_key
        if s.refused = "" and not s.own and not studio_ui.ai_connect(G.app) then
            s.refused = "gBASIC Studio is not taking connections from AI sessions: Settings > Let AI Sessions Connect is off. Ask the person to turn it on."
        end if
        s.bound = true
        z = qt_ai_put(s)
        if s.refused = "" then
            G.app["ai_sessions"] = qt_ai_names()
            z = qt_ais_refresh()
            G.last_action = "ai-session-connected"
            G.last_detail = s.ws_name
            z = qt_redraw()
        end if
        if h.hello then
            return nothing
        end if
    end if
    if s.client = "" then
        c = studio_bridge.client_of(line)
        if c != "" then
            s.client = c
            z = qt_ai_put(s)
            z = qt_ais_refresh()
        end if
    end if
    if s.refused != "" then
        id = studio_bridge.request_id(line)
        if not is_unknown(id) then
            n = s.conn.write(studio_bridge.error_reply(id, s.refused) + chr(10))
        end if
        return nothing
    end if
    d = studio_mcp.bridge_request(line, s.ws_name)
    if has(d, "reply") then
        if d.reply != "" then
            n = s.conn.write(d.reply + chr(10))
        end if
        return nothing
    end if
    ' "" is a reply DEFERRED: the person is being asked (`qt_ai_ask`).
    reply = qt_ai_call(s, d.call)
    if reply != "" then
        n = s.conn.write(reply + chr(10))
    end if
    return nothing
end function

' One tool call, answered about the session's OWN workspace: on a copy of
' the app with that workspace in front (`studio.switch_workspace` is a
' function of its argument), so the window is untouched.
function qt_ai_call(s, c)
    if not studio_mcp.is_bridge_tool(c.name) then
        why = "no such tool: " + c.name
        if studio_tools.is_tool(c.name) then
            why = c.name + " is not offered through the bridge: it reads, and adds to its own workspace (new_project, add_folder), and nothing else"
        end if
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block(why)], true)
    end if
    found = false
    for each w in studio.workspace_list(G.app)
        if w.id = s.ws_id then
            found = true
        end if
    end for
    if not found then
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block("the workspace this session is bound to (" + s.ws_name + ") was removed from Studio")], true)
    end if
    if studio_mcp.is_change_tool(c.name) then
        return qt_ai_change(s, c)
    end if
    if c.name = "show_code" then
        return qt_ai_show(s, c)
    end if
    if studio_mcp.is_workflow_tool(c.name) then
        return qt_ai_workflow(s, c)
    end if
    a = studio.switch_workspace(G.app, s.ws_id)
    if c.name = "workspace" then
        v = qt_ai_workspace_info(a, s)
    else
        r = studio_tools.call(a, G.log, c.name, c.args)
        if not r.ok then
            return studio_mcp.call_reply(c.id, [studio_mcp.text_block(r.why)], true)
        end if
        v = r.value
    end if
    return studio_mcp.call_reply(c.id, [studio_mcp.text_block(json_encode(v))], false)
end function

' A CHANGE TO THE SESSION'S OWN WORKSPACE (`studio_ui.agent_act`), only
' while Let AI Change the Workspace is on. The act is done with that
' workspace in front -- the same model switch a person's makes -- and the
' one on screen is put back after, so the window does not jump. The status
' line says what an AI session did.
function qt_ai_change(s, c)
    if not studio_ui.ai_change(G.app) then
        return qt_ai_ask(s, c)
    end if
    return qt_ai_do(s, c)
end function

' THE PERSON IS ASKED (2026-12-08; it was a refusal, and Matthew's agent
' made a project it then could not add). A small ordinary window says what
' the session wants; the reply waits until it is answered -- "" here means
' deferred -- and is written by `qt_ai_answer`. One question at a time: a
' second request while one waits is refused, saying so.
function qt_ai_ask(s, c)
    if G.ai_ask != nothing then
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block(c.name + " is refused: another AI request is already waiting for the person's answer. Try again once they have answered it.")], true)
    end if
    a = G.app
    if a.model.workspace.id != s.ws_id then
        a = studio.switch_workspace(G.app, s.ws_id)
    end if
    text = studio_ui.agent_ask_text(a, c.name, default(c.args, {}), studio_ui.home_dir())
    G.ai_ask = { sid: s.id, c: c, text: text }
    G.aiaskwin = qt_on(qt_on(qt_on(studio_shell_qt.ai_ask_window(text),
                 "ask_once", "pressed", on_qt_ask_once),
                 "ask_always", "pressed", on_qt_ask_always),
                 "ask_no", "pressed", on_qt_ask_no)
    z = ui.open(G.aiaskwin)
    z = ui.invoke(G.aiaskwin, "ask_once", "focus")
    G.last_action = "ai-asks"
    G.last_detail = s.ws_name
    z = qt_redraw()
    return ""
end function

function on_qt_ask_once()
    return qt_ai_answer("once")
end function

function on_qt_ask_always()
    return qt_ai_answer("always")
end function

function on_qt_ask_no()
    return qt_ai_answer("no")
end function

' The answer, from a button or from the window being closed (the poller's
' `qt_ai_ask_tick`: closing is Don't Allow). The session's reply is written
' now; a session that went away meanwhile gets nothing, and nothing is done.
function qt_ai_answer(answer)
    if G.ai_ask = nothing then
        return nothing
    end if
    p = G.ai_ask
    G.ai_ask = nothing
    if ui.is_open(G.aiaskwin) then
        z = ui.close(G.aiaskwin)
    end if
    r = studio_ui.agent_answer(G.app, answer)
    G.app = r.app
    s = qt_ai_session(p.sid)
    if s = nothing then
        return qt_redraw()
    end if
    if r.allow then
        reply = qt_ai_do(s, p.c)
    else
        reply = studio_mcp.call_reply(p.c.id, [studio_mcp.text_block(p.c.name + " was not allowed: the person was asked in Studio and said no. Do not try it another way; they can add it themselves with Workspace > Add Existing Project or Folder…")], true)
        G.last_action = "ai-ask-declined"
        G.last_detail = s.ws_name
    end if
    n = s.conn.write(reply + chr(10))
    return qt_redraw()
end function

function qt_ai_ask_tick()
    if G.ai_ask = nothing then
        return nothing
    end if
    if not ui.is_open(G.aiaskwin) then
        return qt_ai_answer("no")
    end if
    return nothing
end function

' The act itself, the session's workspace in front.
function qt_ai_do(s, c)
    G.app = qt_sync_buffer(G.app)
    G.app = qt_sync_caret(G.app)
    front = G.app.model.workspace.id
    a = G.app
    if front != s.ws_id then
        a = studio.switch_workspace(G.app, s.ws_id)
    end if
    r = studio_ui.agent_act(a, c.name, default(c.args, {}), G.app.paths.home)
    if not r.ok then
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block(r.text)], true)
    end if
    b = r.app
    if front != s.ws_id then
        b = studio.switch_workspace(b, front)
    end if
    G.app = b
    if r.action != "none" then
        kind = "folder_opened"
        if c.name = "new_project" then
            kind = "project_created"
        end if
        if c.name = "propose_workflow" then
            kind = "agent_action"
        end if
        qt_note(kind, r.detail, "an AI session")
        G.last_action = r.action
        G.last_detail = r.detail
        z = qt_redraw()
    end if
    return studio_mcp.call_reply(c.id, [studio_mcp.text_block(r.text)], false)
end function

' A WORKFLOW TOOL from an AI session, on its own workspace's workflows.
' Only the workflow store is taken back from the answer: the rest of the
' copy is the session's workspace in front, which the window must not
' adopt. A gate asked for is said in the status line -- it waits on the
' person -- and the tab redraws if it shows that workspace.
function qt_ai_workflow(s, c)
    a = G.app
    if a.model.workspace.id != s.ws_id then
        a = studio.switch_workspace(G.app, s.ws_id)
    end if
    r = studio_ui.agent_workflow(a, c.name, default(c.args, {}))
    G.app["workflows"] = r.app["workflows"]
    if c.name != "workflow" and r.ok then
        if c.name = "workflow_gate" then
            G.last_action = "ai-workflow-gate"
            G.last_detail = s.ws_name
            qt_note("agent_action", "workflow_gate", s.ws_name)
            ' Its turn is the person's: the tab comes forward when the
            ' workspace is in front, and the status line says where otherwise.
            if G.app.model.workspace.id = s.ws_id then
                G.app = studio_ui.workflow_gate_asked(G.app)
            else
                G.last_action = "ai-workflow-gate-behind"
            end if
        end if
        z = qt_redraw()
    end if
    return studio_mcp.call_reply(c.id, [studio_mcp.text_block(r.text)], not r.ok)
end function

' SHOW_CODE from an AI session: the file opened in ITS workspace with the
' lines highlighted. In front, the caret is put there in the editor at once;
' behind, the window stays where it is and the status line says what is
' waiting -- the caret is pushed when that workspace is shown.
function qt_ai_show(s, c)
    a0 = default(c.args, {})
    G.app = qt_sync_buffer(G.app)
    G.app = qt_sync_caret(G.app)
    front = G.app.model.workspace.id
    a = G.app
    if front != s.ws_id then
        a = studio.switch_workspace(G.app, s.ws_id)
    end if
    r = studio_ui.show_code(a, default(a0["path"], ""), default(a0["line"], 1), default(a0["line2"], default(a0["line"], 1)))
    if r.action != "code-shown" then
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block(studio_ui.action_notice(r.action, r.detail))], true)
    end if
    b = r.app
    if front != s.ws_id then
        G.app = studio.switch_workspace(b, front)
        G.last_action = "ai-code-waiting"
        G.last_detail = r.detail + " in " + s.ws_name
        z = qt_redraw()
        return studio_mcp.call_reply(c.id, [studio_mcp.text_block("shown in workspace " + s.ws_name + ", which is not on the person's screen: it is waiting there (" + r.detail + "), and the status line says so")], false)
    end if
    G.app = b
    G.last_action = "ai-code-shown"
    G.last_detail = r.detail
    z = qt_redraw()
    z = qt_shot_push_caret()
    return studio_mcp.call_reply(c.id, [studio_mcp.text_block("shown: " + r.detail + ", highlighted, in a tab on the person's screen")], false)
end function

function on_qt_ai_change()
    return qt_took(studio_ui.toggle_ai_change(G.app))
end function

function qt_ai_workspace_info(a, s)
    ws = a.model.workspace
    folders = []
    for each pr in ws.projects
        folders = append(folders, { name: pr.name, path: pr.path })
    end for
    files = []
    for each t in studio_ui.tab_rows(a)
        files = append(files, studio_docs.doc_by_id(a.dm, t.doc_id).path)
    end for
    active = ""
    d = studio_docs.active_doc(a.dm)
    if d != nothing then
        active = d.path
    end if
    front = G.app.model.workspace
    on_screen = false
    if front != nothing then
        on_screen = front.id = ws.id
    end if
    return { workspace: ws.name, on_screen: on_screen,
             folders: folders, loose_files: ws.files, open_files: files, active_file: active }
end function

' The bridge tier's hand on the window (mode `bridgedemo`): a request is a
' file in the control folder, done as a person would do it, and answered by
' a file saying so.
function qt_control_tick()
    sw{file} = G.control + "/switch"
    if exists(sw) then
        name = trim(read(sw))
        delete(sw)
        z = ui.write(G.win, studio_shell_qt.part_ws_pick(), name)
        ok{file} = G.control + "/switched-" + name
        write(ok, G.app.model.workspace.name)
    end if
    off{file} = G.control + "/ai-off"
    if exists(off) then
        delete(off)
        z = ui.invoke(G.win, qt_item("ai-connect"), "press")
        ok{file} = G.control + "/ai-off-done"
        write(ok, G.last_action)
    end if
    ' "send": "<workspace>\t<message>" -- that workspace brought to the front
    ' through the picker, its Assistant opened, the message typed into the
    ' composer and Send pressed.
    sd{file} = G.control + "/send"
    if exists(sd) then
        parts = split(read(sd), chr(9))
        delete(sd)
        z = ui.write(G.win, studio_shell_qt.part_ws_pick(), parts[0])
        z = ui.invoke(G.win, qt_item("open-assistant"), "press")
        z = ui.write(G.win, "asst_input", parts[1])
        z = ui.invoke(G.win, "asst_send", "press")
        ok{file} = G.control + "/sent-" + parts[0]
        write(ok, G.last_action + " " + G.last_detail + chr(10) + ui.read(G.win, "asst_agent", "text"))
    end if
    ' "backend": claude | codex | provider -- chosen through the menu.
    bk{file} = G.control + "/backend"
    if exists(bk) then
        b = trim(read(bk))
        delete(bk)
        item = "backend-provider"
        if b = "claude" then
            item = "backend-claude"
        end if
        if b = "codex" then
            item = "backend-codex"
        end if
        z = ui.invoke(G.win, qt_item(item), "press")
        ok{file} = G.control + "/backend-done"
        write(ok, G.last_action + " " + G.last_detail)
    end if
    ' "ai-change": Let AI Change the Workspace pressed, as a person would.
    ac{file} = G.control + "/ai-change"
    if exists(ac) then
        delete(ac)
        z = ui.invoke(G.win, qt_item("ai-change"), "press")
        ok{file} = G.control + "/ai-change-done"
        write(ok, G.last_action)
    end if
    ' "ai-ask": once | always | no -- the asking window's button pressed,
    ' once that window is up (the request may still be on its way).
    aa{file} = G.control + "/ai-ask"
    if exists(aa) and G.ai_ask != nothing then
        if ui.is_open(G.aiaskwin) then
            b = trim(read(aa))
            delete(aa)
            text = G.ai_ask.text
            if b = "close" then
                z = ui.close(G.aiaskwin)
            else
                z = ui.invoke(G.aiaskwin, "ask_" + b, "press")
            end if
            ok{file} = G.control + "/ai-ask-done"
            write(ok, text)
        end if
    end if
    ' "ai-sessions": Settings > Connected AI Sessions… pressed; the rows
    ' it lists. "ai-drop": row N chosen and Disconnect pressed; the note,
    ' then the rows left.
    sl{file} = G.control + "/ai-sessions"
    if exists(sl) then
        delete(sl)
        z = ui.invoke(G.win, qt_item("ai-sessions"), "press")
        ok{file} = G.control + "/ai-sessions-done"
        write(ok, qt_ais_rows())
    end if
    ad{file} = G.control + "/ai-drop"
    if exists(ad) then
        n = number(trim(read(ad)))
        delete(ad)
        z = ui.select(G.aisesswin, "ais_list", n)
        z = ui.invoke(G.aisesswin, "ais_drop", "press")
        ok{file} = G.control + "/ai-drop-done"
        write(ok, ui.read(G.aisesswin, "ais_note", "text") + chr(10) + qt_ais_rows())
    end if
    q{file} = G.control + "/quit"
    if exists(q) then
        delete(q)
        z = ui.close(G.win)
    end if
    return nothing
end function

' The sessions window's rows, read back off it, one a line.
function qt_ais_rows()
    out = []
    i = 0
    while i < count(qt_ai_listed())
        out = append(out, ui.cell(G.aisesswin, "ais_list", i, "label"))
        i = i + 1
    end while
    return join(out, chr(10))
end function

' ---- the Assistant tab ------------------------------------------------------

function on_qt_backend_provider()
    return qt_took(studio_ui.set_assistant_backend(G.app, "provider"))
end function

function on_qt_backend_claude()
    return qt_took(studio_ui.set_assistant_backend(G.app, "claude-code"))
end function

function on_qt_backend_codex()
    return qt_took(studio_ui.set_assistant_backend(G.app, "codex"))
end function

' AI ACCESS: the workspace's level (`studio_ui.set_ai_access`); a lower one
' stops a run that was given more.
function on_qt_access_read()
    return qt_took(studio_ui.set_ai_access(G.app, "read"))
end function

function on_qt_access_edit()
    return qt_took(studio_ui.set_ai_access(G.app, "edit"))
end function

function on_qt_access_run()
    return qt_took(studio_ui.set_ai_access(G.app, "run"))
end function

function on_qt_access_network()
    return qt_took(studio_ui.set_ai_access(G.app, "network"))
end function

function on_qt_open_assistant()
    return qt_took(studio_ui.open_assistant(G.app))
end function

function on_qt_close_assistant()
    return qt_took(studio_ui.close_assistant(G.app))
end function

' SEND: the composer's text, with the attachments, from the workspace in
' front and in its working directory. The composer empties only when the
' message went.
function on_qt_asst_send()
    z = qt_ai_own_listen()
    text = ui.read(G.win, "asst_input", "text")
    r = studio_ui.assistant_send(G.app, text)
    if r.action = "assistant-sent" or r.action = "assistant-failed" then
        z = ui.write(G.win, "asst_input", "")
    end if
    return qt_took(r)
end function

' The Workflow tab's next step as a tier reads it: the head, the sentence,
' and which button is lit.
function qt_wf_next(win)
    return "  next: " + ui.read(win, "wf_next_head", "text") + " | " + ui.read(win, "wf_next", "text") + " [Continue " + ui.read(win, "wf_continue", "emphasis") + ", Approve " + ui.read(win, "wf_approve", "emphasis") + "]"
end function

' SHOW WHAT WAS SENT…: this workspace's messages in a picker, the chosen
' one's facts and its text exactly as sent (`studio_ui.sent_view`).
function on_qt_show_sent()
    rows = studio_ui.sent_list(G.app)
    if count(rows) = 0 then
        G.last_action = "no-sent"
        G.last_detail = ""
        return qt_redraw()
    end if
    G.sent_rows = rows
    if G.sentwin != nothing then
        if ui.is_open(G.sentwin) then
            z = ui.close(G.sentwin)
        end if
    end if
    w = studio_shell_qt.sent_window()
    w = qt_on(w, "sent_pick", "changed", on_qt_sent_pick)
    w = qt_on(w, "sent_close", "pressed", on_qt_sent_close)
    G.sentwin = w
    z = ui.open(G.sentwin)
    labels = []
    for each r in rows
        labels = append(labels, r.label)
    end for
    G.redrawing = true
    z = ui.options(G.sentwin, "sent_pick", labels)
    z = ui.write(G.sentwin, "sent_pick", labels[0])
    G.redrawing = false
    return qt_sent_fill(0)
end function

function qt_sent_fill(k)
    if k < 0 or k >= count(G.sent_rows) then
        return nothing
    end if
    v = studio_ui.sent_view(G.app, G.sent_rows[k].index)
    z = ui.set(G.sentwin, "sent_head", "text", join(v.head, chr(10)))
    z = ui.write(G.sentwin, "sent_text", v.text)
    return nothing
end function

function on_qt_sent_pick()
    if G.redrawing or G.sentwin = nothing then
        return nothing
    end if
    return qt_sent_fill(ui.read(G.sentwin, "sent_pick", "index"))
end function

function on_qt_sent_close()
    if G.sentwin != nothing then
        if ui.is_open(G.sentwin) then
            z = ui.close(G.sentwin)
        end if
    end if
    return nothing
end function

' TIME LIMIT FOR A RUN…: minutes, asked; this workspace's.
function on_qt_run_limit()
    now_s = studio_ui.run_limit_s(G.app)
    text = ui.ask(G.win, "How many minutes may one Assistant request in this workspace run before Studio stops it?", string(floor(now_s / 60)))
    if is_unknown(text) then
        return nothing
    end if
    return qt_took(studio_ui.set_run_limit(G.app, text))
end function

' SIGN IN…: a terminal running the CLI's own sign-in (`studio_ui.
' assistant_signin`); the status line says what to do there.
function on_qt_asst_signin()
    return qt_took(studio_ui.assistant_signin(G.app))
end function

function on_qt_asst_stop()
    return qt_took(studio_ui.assistant_stop(G.app))
end function

function on_qt_asst_clear()
    return qt_took(studio_ui.clear_attachments(G.app))
end function

' ATTACH, and show it: the Assistant tab comes to the front with the
' attachment in its composer, so what will be sent is seen before Send.
function qt_attached(r)
    if r.action = "attached" then
        o = studio_ui.open_assistant(r.app)
        r.app = o.app
    end if
    return qt_took(r)
end function

function on_qt_attach_active()
    return qt_attached(studio_ui.attach_active_file(G.app))
end function

function on_qt_attach_result()
    return qt_attached(studio_ui.attach_result(G.app))
end function

' A file from ANYWHERE, chosen: how something outside this workspace's
' folders is brought into its conversation.
function on_qt_attach_pick()
    if not studio_ui.ui_can(G.app, "file_dialogs") then
        return qt_attached(studio_ui.attach_file(G.app, qt_typed_name()))
    end if
    chosen = ui.choose_file(G.win, { title: "Attach to Assistant", folder: studio_ui.folder_start(G.app, "") })
    if is_unknown(chosen) then
        G.last_action = "file-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    return qt_attached(studio_ui.attach_file(G.app, studio_paths.from_os(chosen)))
end function

function on_qt_ctx_attach()
    r = qt_ctx_row()
    if r = nothing then
        return nothing
    end if
    return qt_attached(studio_ui.attach_file(G.app, r.path))
end function

' Replies that arrived, collected on the poller's tick. A reply for a
' workspace not in front is said in the status line, since its tab is not
' on screen.
function qt_assistant_tick()
    if count(studio_assistant.pending(G.app, "")) = 0 then
        return nothing
    end if
    t = studio_ui.assistant_tick(G.app)
    G.app = t.app
    if count(t.done) > 0 then
        G.last_action = "assistant-replied"
        G.last_detail = studio_ui.workspace_name_of(G.app, t.done[0].ws_id)
        z = qt_redraw()
        return nothing
    end if
    ' A reply STREAMING in: only the Assistant page, which shows the
    ' workspace in front -- a reply for another workspace goes on filling its
    ' own conversation, out of sight until that workspace is shown.
    if t.streamed and ui.is_open(G.win) then
        G.app = studio_view_qt.render_assistant(G.win, G.app)
    end if
    ' THE CLOCK MOVES WHILE NOTHING ELSE DOES, which is how a long think is
    ' told from a reply that ended.
    if ui.is_open(G.win) then
        z = studio_view_qt.render_assistant_clock(G.win, G.app)
    end if
    return nothing
end function

' THE TOOLS, one wrapper per READ tool. They cannot be one shared function:
' `llm` calls a tool's callable with its ARGUMENTS only, so the callable is the
' only place the tool's own name can live. EVERY tool in `studio_tools.registry`
' READ tool has one -- the GTK table covered eleven, and offered the whole
' registry (acts included), so its button raised on the first tool it had no
' wrapper for the moment it was pressed, and nothing tested it. `qt_tool_fn`
' raises on a missing name, and the `assistant` tier builds the whole list, so
' a fifteenth tool without a wrapper fails a test instead of a person.
function qt_agent_tools()
    out = []
    for each t in studio_tools.registry()
        ' READ TOOLS ONLY: this assistant is read-only, and the registry lists
        ' the acts as well. `studio_tools.call` would refuse an act anyway; not
        ' offering one is the stronger statement.
        if not studio_tools.is_act(t.name) then
            out = append(out, llm.tool(t.name, t.description, t.schema, qt_tool_fn(t.name)))
        end if
    end for
    return out
end function

function qt_read_tool_count()
    n = 0
    for each t in studio_tools.registry()
        if not studio_tools.is_act(t.name) then
            n = n + 1
        end if
    end for
    return n
end function

function qt_tool(name, a)
    r = studio_tools.call(G.app, G.log, name, a)
    if r.ok then
        return r.value
    end if
    ' `error` is a keyword and cannot be a record key; the model sees `refused`.
    return { refused: r.why }
end function

function qtt_current_project(a)
    return qt_tool("current_project", a)
end function
function qtt_open_files(a)
    return qt_tool("open_files", a)
end function
function qtt_active_file(a)
    return qt_tool("active_file", a)
end function
function qtt_list_sections(a)
    return qt_tool("list_sections", a)
end function
function qtt_section_at_cursor(a)
    return qt_tool("section_at_cursor", a)
end function
function qtt_run_state(a)
    return qt_tool("run_state", a)
end function
function qtt_section_results(a)
    return qt_tool("section_results", a)
end function
function qtt_section_output(a)
    return qt_tool("section_output", a)
end function
function qtt_section_variables(a)
    return qt_tool("section_variables", a)
end function
function qtt_recent_actions(a)
    return qt_tool("recent_actions", a)
end function
function qtt_where_was_i(a)
    return qt_tool("where_was_i", a)
end function
function qtt_git_status(a)
    return qt_tool("git_status", a)
end function
function qtt_git_history(a)
    return qt_tool("git_history", a)
end function
function qtt_list_widgets(a)
    return qt_tool("list_widgets", a)
end function

function qt_tool_fn(name)
    if name = "current_project" then
        return qtt_current_project
    end if
    if name = "open_files" then
        return qtt_open_files
    end if
    if name = "active_file" then
        return qtt_active_file
    end if
    if name = "list_sections" then
        return qtt_list_sections
    end if
    if name = "section_at_cursor" then
        return qtt_section_at_cursor
    end if
    if name = "run_state" then
        return qtt_run_state
    end if
    if name = "section_results" then
        return qtt_section_results
    end if
    if name = "section_output" then
        return qtt_section_output
    end if
    if name = "section_variables" then
        return qtt_section_variables
    end if
    if name = "recent_actions" then
        return qtt_recent_actions
    end if
    if name = "where_was_i" then
        return qtt_where_was_i
    end if
    if name = "git_status" then
        return qtt_git_status
    end if
    if name = "git_history" then
        return qtt_git_history
    end if
    if name = "list_widgets" then
        return qtt_list_widgets
    end if
    error "the assistant has no callable for tool '" + name + "'"
end function

' Take a pulse off once its deadline has passed. `now` is a parameter so the
' tier can say "later" without waiting for it.
function qt_expire_pulse(app, now)
    due = app["qt_pulse_until"]
    if is_unknown(due) then
        return app
    end if
    if due = nothing then
        return app
    end if
    if now > due then
        app = studio_view_qt.clear_cue(G.win, app)
    end if
    return app
end function

' The `assistant` mode's helpers. A pointing request goes through the TOOL --
' `studio_tools.invoke`, the permission gate -- and not by calling the renderer,
' because what the tier is for is the path a model's request actually takes.
function qt_point(widget, gesture, detail)
    pol = studio_permissions.effective({ local: "auto" }, nothing, nothing)
    r = studio_tools.invoke(G.app, G.log, pol, "point_at",
                            { widget: widget, gesture: gesture, detail: detail }, "")
    G.app = r.app
    G.log = r.log
    G.last_action = "point_at"
    G.last_detail = r.why
    if r.ok then
        G.last_detail = studio_teaching.describe(r.value)
    end if
    return qt_redraw()
end function

' A scripted provider: asks for `git_status` once -- the tool the GTK wrapper
' table never covered -- and then answers. The counter is a record FIELD, since
' a function cannot rebind a top-level scalar.
function qt_scripted_reply(m, req)
    G.agent_round = G.agent_round + 1
    if G.agent_round = 1 then
        b = "{\"model\":\"c\",\"content\":[{\"type\":\"tool_use\",\"id\":\"t1\",\"name\":\"git_status\",\"input\":{}}],\"usage\":{\"input_tokens\":1,\"output_tokens\":1},\"stop_reason\":\"tool_use\"}"
        return { status: 200, headers: {}, body: b }
    end if
    b = "{\"model\":\"c\",\"content\":[{\"type\":\"text\",\"text\":\"You were in main.bas; nothing has run yet.\"}],\"usage\":{\"input_tokens\":1,\"output_tokens\":1},\"stop_reason\":\"end_turn\"}"
    return { status: 200, headers: {}, body: b }
end function

' A provider that refuses every request, as one does whose key cannot pay.
' Ten looks at the transcript over a fifth of a second: Qt lays a long one
' out a piece at a time, and gBASIC keeps a following view at its end as
' it does (ba005bc0), as the running window would between ticks.
function qt_log_settle(win)
    for i = 1 to 10
        pos = ui.scrolled(win, "asst_log")
        sleep(0.02)
    end for
    return nothing
end function

' Whether the Assistant's transcript is scrolled to its end. It asks by
' scrolling as far as Qt allows and comparing, then puts the view back.
function qt_log_at_end(win)
    pos = ui.scrolled(win, "asst_log")
    z = ui.scroll_to(win, "asst_log", 1000000000)
    far = ui.scrolled(win, "asst_log")
    z = ui.scroll_to(win, "asst_log", pos)
    return far > 0 and far - pos <= 8
end function

function qt_refusing_reply(m, req)
    return { status: 400, headers: {}, body: "{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"Your credit balance is too low\"}}" }
end function

' Every row of the browser as the WIDGET holds it: depth, then text.
function qt_nav_cells(win)
    out = []
    i = 0
    for each r in studio_ui.nav_rows(G.app)
        out = append(out, string(ui.depth(win, studio_shell_qt.part_browser(), i)) + " " + ui.cell(win, studio_shell_qt.part_browser(), i, "text"))
        i = i + 1
    end for
    return out
end function

' A choice's items, read back off the widget.
function qt_choice_items(win, part)
    out = []
    n = ui.read(win, part, "count")
    i = 0
    while i < n
        z = ui.set(win, part, "index", i)
        out = append(out, ui.read(win, part))
        i = i + 1
    end while
    z = ui.set(win, part, "index", 0)
    return out
end function

' HELP > ABOUT: a small window saying which Studio and which gBASIC, with
' Byte Beaver. A second press while it is open brings it forward. The
' portrait's file is set after the open (`studio_shell_qt.about_window`).
function on_qt_about()
    if G.aboutwin != nothing then
        if ui.is_open(G.aboutwin) then
            z = ui.invoke(G.aboutwin, "about_close", "focus")
            return nothing
        end if
    end if
    G.aboutwin = qt_on(studio_shell_qt.about_window(G.app, runtime().version),
                       "about_close", "pressed", on_qt_about_close)
    z = ui.open(G.aboutwin)
    if studio_ui.ui_can(G.app, "figures") then
        f = studio_style.art_file(studio_ui.theme_of(G.app), "portrait")
        if f != "" then
            z = ui.set(G.aboutwin, "about_pic", "file", f)
        end if
    end if
    z = ui.invoke(G.aboutwin, "about_close", "focus")
    return nothing
end function

function on_qt_about_close()
    if G.aboutwin != nothing then
        if ui.is_open(G.aboutwin) then
            z = ui.close(G.aboutwin)
        end if
    end if
    return nothing
end function

' OPEN SAMPLES: the copy, the project, and the first sample in a tab.
function on_qt_open_samples()
    r = studio_ui.open_samples(G.app)
    if r.action = "samples-opened" then
        qt_note("project_opened", r.detail, "samples")
        rows = studio_ui.nav_rows(r.app)
        at = studio_qt_row_index(rows, "file", "01_sections.gbas")
        if at >= 0 then
            o = studio_ui.activate_row(r.app, rows, at)
            r.app = o.app
        end if
    end if
    return qt_took(r)
end function

' The `samples` mode's helpers.
' The notes Check Lesson put under the exercises, as the plan has them --
' and, on a gBASIC that draws blocks, whether the editor holds one for each.
function qt_lesson_notes(ed)
    lp = studio_ui.lesson_plan(G.app)
    for each e in lp.entries
        print "    line " + string(e.line) + ": " + e.note
    end for
    if default(G.app["qt_blocks_ok"], false) then
        n = 0
        for each b in ui.blocks(G.win, ed)
            if starts_with(b.id, "lesson-") then
                n = n + 1
            end if
        end for
        if n != count(lp.entries) then
            print "    the editor holds " + string(n) + " lesson note(s), not " + string(count(lp.entries))
        end if
    end if
    return nothing
end function

function qt_sample_open(name)
    rows = studio_ui.nav_rows(G.app)
    o = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", name))
    G.app = o.app
    z = qt_redraw()
    return studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
end function

' The 1-based line of the first line that STARTS with `prefix`, or 0.
function qt_line_of(ed, prefix)
    n = 1
    for each l in split(ui.read(G.win, ed, "text"), chr(10))
        if starts_with(l, prefix) then
            return n
        end if
        n += 1
    end for
    return 0
end function

function qt_sample_caret(ed, prefix)
    z = ui.set(G.win, ed, "caret", { line: qt_line_of(ed, prefix), column: 1 })
    G.app = qt_sync_caret(G.app)
    return nothing
end function

function qt_sample_run()
    z = ui.invoke(G.win, "run_btn", "press")
    G.polling = false
    return qt_tables_wait()
end function

' Whether a window has a part by this name -- asked of the window, whose
' refusal of an unknown name is the answer. For a tier, never a renderer.
function qt_has_part(w, name)
    on error goto next
    v = ui.read(w, name, "visible")
    if error then
        return false
    end if
    return true
end function

' The TABLE blocks under the active editor's sections, by id, as Qt holds them.
function qt_table_blocks(win)
    out = []
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return out
    end if
    for each b in ui.blocks(win, studio_shell_qt.part_editor(doc.id))
        if b.kind = "table" then
            out = append(out, b.id)
        end if
    end for
    return out
end function

' Open Table on the first table block whose id ends in `name` ("" for the
' first of all), as a person's press on its header's Open Table button.
function qt_open_table_block(win, name)
    doc = studio_docs.active_doc(G.app.dm)
    for each id in qt_table_blocks(win)
        if name = "" or ends_with(id, "-" + name) then
            z = ui.block_press(win, studio_shell_qt.part_editor(doc.id), id, "act", "open-table")
            return id
        end if
    end for
    return ""
end function

' THE FIRST ARRANGEMENT, for a home with no saved layout. Two things a
' capture of the real window showed were wrong with the declaration's default:
'   * the right-hand tabs opened on the ASSISTANT, the last pane declared,
'     where the results of the section at the cursor are what Studio is for;
'   * the console took half the height and left the editor a strip.
' gBASIC has no verb to size a dock, so the console is CAPPED for the first
' layout and the cap lifted on the first tick: Qt keeps the size it chose,
' and the user can drag it anywhere after. Lifted after ~16 ticks, once Qt
' has laid the window out with it.
' The figures `showcase` writes under GBASIC_STUDIO_SHOT, at 2x -- print wants
' about 1,800 pixels across a 6-inch text block.
function qt_shoot(win, dir)
    shots = [ { file: "window.png", part: "" },
              { file: "files.png", part: "dock_files" },
              { file: "editor.png", part: studio_shell_qt.part_tabs() },
              { file: "results.png", part: "dock_results" },
              { file: "console.png", part: "dock_console" } ]
    for each sh in shots
        opts = { scale: 2 }
        if sh.part != "" then
            opts.part = sh.part
        end if
        r = ui.capture(win, dir + "/" + sh.file, opts)
        print sh.file + "  " + string(r.width) + "x" + string(r.height)
    end for
    return nothing
end function

' ---- ./studio shoot <script> <out> ------------------------------------------
'
' A FIGURE AS A SCRIPT of Studio's own actions (docs/gbasic_studio_book_snapshots.md
' §4.3). Every decision -- what a step means, whether the script may run, what
' a capture's part is called -- is `studio_shots`', over plain data; what is
' here is the adapter, one `qt.` call or one `studio_tools.invoke` per step.

function qt_shot_load(args)
    if count(args) < 4 then
        print to error "usage: ./studio shoot <script> <out-dir>"
        return nothing
    end if
    sp{file} = args[2]
    if not exists(sp) then
        print to error "shoot: no script at " + args[2]
        return nothing
    end if
    r = studio_shots.script_steps(read(sp))
    if count(r.errors) > 0 then
        for each e in r.errors
            print to error "shoot: " + args[2] + ": " + e
        end for
        print to error "shoot: nothing was run"
        return nothing
    end if
    return { steps: r.steps, dir: studio_shots.dir_of(args[2]), out: args[3],
             frame: studio_shots.frame_of(r.steps), policy: studio_shots.policy(),
             wait: 60, clip: true, run_on: false }
end function

' The frame, applied to the model BEFORE the window is built from it. The
' clock is pinned for the reason showcase's shot mode pins it: the Results
' pane prints when a run happened, and a real time makes every retake a
' changed image.
function qt_shot_frame(app, f)
    app.model.session.window = { width: f.width, height: f.height, maximized: false }
    app.model.settings.theme = f.theme
    app.model.settings.editor_zoom = f.zoom
    app.model.settings.show_whitespace = f.whitespace
    app.clock_fixed = 1767607200
    return app
end function

' Every step, in order, stopping at the FIRST that fails: a figure built past
' a step that did not happen is a plausible wrong picture.
function qt_shot_run(plan)
    for each st in plan.steps
        r = qt_step(plan, st.tool, st.args)
        if r.why != "" then
            print to error "shoot: line " + string(st.line) + ": " + st.tool + ": " + r.why
            return false
        end if
        z = qt_shot_say(st, r.text)
    end for
    return true
end function

function qt_shot_say(st, text)
    print "line " + string(st.line) + "  " + st.tool + "  " + text
    return nothing
end function

' ONE STEP, performed: a frame verb or a Studio tool. Shared by `shoot` and
' `mcp` -- a session an AI drives is made of the same steps a figure is, done
' the same way, which is what lets the session come back as a script that
' replays. Answers { why, text, file }: `why` is "" or the reason it failed,
' `text` what it did, `file` the picture a capture wrote.
function qt_did(text)
    return { why: "", text: text, file: "" }
end function

function qt_failed(why)
    return { why: why, text: "", file: "" }
end function

function qt_step(plan, tool, a)
    if tool = "frame" then
        f = plan.frame
        return qt_did(string(f.width) + "x" + string(f.height) + " " + f.theme + " zoom " + string(f.zoom) + " whitespace " + string(f.whitespace))
    end if
    if tool = "open_samples" then
        z = ui.invoke(G.win, qt_item("open-samples"), "press")
        if G.last_action != "samples-opened" then
            return qt_failed(G.last_action + " " + G.last_detail)
        end if
        return qt_did("samples")
    end if
    if tool = "open_folder" then
        r = studio_ui.adopt_folder(G.app, studio_shots.resolve(plan.dir, a.path))
        if not contains(["adopted", "activated"], r.action) then
            return qt_failed(r.action + " " + r.detail)
        end if
        z = qt_took(r)
        return qt_did(a.path)
    end if
    if tool = "caret_to" then
        doc = studio_docs.active_doc(G.app.dm)
        if is_nothing(doc) then
            return qt_failed("no document is open")
        end if
        ed = studio_shell_qt.part_editor(doc.id)
        n = studio_shots.line_of(ui.read(G.win, ed, "text"), a.text)
        if n = 0 then
            return qt_failed("no line of " + doc.display_name + " starts with \"" + a.text + "\"")
        end if
        col = default(a["column"], 1)
        z = ui.set(G.win, ed, "caret", { line: n, column: col })
        G.app = qt_sync_caret(G.app)
        return qt_did(doc.display_name + ":" + string(n) + "  " + studio_ui.section_label(studio_ui.view_for(G.app).app))
    end if
    if tool = "raise" then
        z = ui.invoke(G.win, studio_shell_qt.part_side_dock(a.pane), "raise")
        return qt_did(a.pane)
    end if
    if tool = "open_window" then
        return qt_shot_window(a)
    end if
    if tool = "capture" then
        if not studio_ui.ui_can(G.app, "figures") then
            return qt_failed("capture: this backend draws no figures -- ui.can(\"figures\") is false")
        end if
        return qt_shot_capture(plan, a)
    end if
    return qt_shot_tool(plan, tool, a)
end function

function qt_shot_window(a)
    w = a.window
    if w = "table" then
        ' The first table under a section, opened from its bar.
        z = qt_open_table_block(G.win, "")
    end if
    if w = "newproject" then
        z = ui.invoke(G.win, qt_item("new-project"), "press")
    end if
    if w = "snippet" then
        z = ui.invoke(G.win, "snippet_btn", "press")
    end if
    if w = "schema" then
        z = ui.invoke(G.win, "schema_btn", "press")
    end if
    if w = "about" then
        z = ui.invoke(G.win, qt_item("about"), "press")
    end if
    if is_nothing(qt_shot_win(w)) then
        return qt_failed("the " + w + " window did not open: " + G.last_action + " " + G.last_detail)
    end if
    return qt_did(w)
end function

' A window by the name a script uses, or nothing when it is not open.
function qt_shot_win(w)
    if w = "main" then
        return G.win
    end if
    if w = "table" then
        return qt_shot_if_open(G.tablewin)
    end if
    if w = "newproject" then
        return qt_shot_if_open(G.npwin)
    end if
    if w = "about" then
        return qt_shot_if_open(G.aboutwin)
    end if
    if w = "snippet" then
        return qt_shot_if_open(G.snipwin)
    end if
    if w = "schema" then
        return qt_shot_if_open(G.schemawin)
    end if
    return nothing
end function

function qt_shot_if_open(w)
    if is_nothing(w) then
        return nothing
    end if
    if not ui.is_open(w) then
        return nothing
    end if
    return w
end function

' THE ONE CATCH ON THIS PATH, and it is not hiding anything: `qt.capture`
' refuses an unknown or hidden part by RAISING, with the window's parts
' listed, and the script runner's job is to say which line asked for it and
' stop. The refusal is printed whole.
function qt_shot_capture(plan, a)
    wn = default(a["window"], "main")
    w = qt_shot_win(wn)
    if is_nothing(w) then
        return qt_failed("the " + wn + " window is not open")
    end if
    opts = { scale: default(a["scale"], studio_shots.default_scale()) }
    part = studio_shots.part_for(default(a["part"], ""))
    if part != "" then
        opts.part = part
    end if
    on error goto next
    r = ui.capture(w, plan.out + "/" + a.file, opts)
    if error then
        return qt_failed(error.message)
    end if
    on error stop
    return { why: "", text: a.file + "  " + string(r.width) + "x" + string(r.height),
             file: plan.out + "/" + a.file }
end function

' A Studio tool, through THE GATE -- the same `studio_tools.invoke` an MCP
' client's call takes. The window is then brought up to the model, which
' is the half a tool call cannot do itself: a caret the model moved is put in
' the editor (or the next caret poll would move it back), and a run is waited
' for, under a deadline, as a person waits for one. The policy is the
' caller's: a figure's (`studio_shots.policy`) or the MCP session's.
function qt_shot_tool(plan, tool, a)
    r = studio_tools.invoke(G.app, G.log, plan.policy, tool, a, "")
    G.app = r.app
    G.log = r.log
    if not r.ok then
        return qt_failed(r.why)
    end if
    G.last_action = tool
    G.last_detail = ""
    if tool = "move_cursor" then
        why = qt_shot_push_caret()
        if why != "" then
            return qt_failed(why)
        end if
    end if
    if tool = "execute_section" then
        G.polling = false
        how = qt_run_wait(plan.wait)
        if how = "TIMED OUT" then
            ' A figure must not be taken of a run half done, so `shoot` stops
            ' here. A session ANSWERS: the run goes on, and is not a failure.
            if plan.run_on then
                return qt_did("still running after " + string(plan.wait) + " seconds; run_state reports it and stop_execution stops it")
            end if
            return qt_failed("the run did not finish in " + string(plan.wait) + " seconds")
        end if
        return qt_did(how + " " + G.last_detail)
    end if
    text = ""
    if tool = "point_at" then
        G.last_detail = studio_teaching.describe(r.value)
        text = G.last_detail
    end if
    z = qt_redraw()
    if studio_tools.is_act(tool) then
        ' What the act left in front of the reader: the document and the
        ' caret, which is what every later step and the picture depend on.
        doc = studio_docs.active_doc(G.app.dm)
        if text = "" then
            if not is_nothing(doc) then
                ' The caret as the EDITOR holds it, read back off the widget
                ' -- not the model's, which `move_cursor` sets whether or not
                ' the editor follows. Line 0 is "never placed": just opened.
                text = doc.display_name
                if doc.cursor.line > 0 then
                    c = ui.read(G.win, studio_shell_qt.part_editor(doc.id), "caret")
                    text = text + ":" + string(c.line)
                end if
            end if
        end if
    else
        text = encode(r.value)
        if plan.clip then
            if len(text) > 160 then
                text = left(text, 157) + "..."
            end if
        end if
    end if
    return qt_did(text)
end function

' The model's caret, put in the editor. `doc.cursor` is 1-based, as
' `qt.caret_to` is; a line past the end is refused by `qt.caret_to`, so it is
' checked here first and named.
function qt_shot_push_caret()
    doc = studio_docs.active_doc(G.app.dm)
    if is_nothing(doc) then
        return "no document is open"
    end if
    n = count(split(doc.content, chr(10)))
    if doc.cursor.line > n then
        return "line " + string(doc.cursor.line) + " is past the end of " + doc.display_name + " (" + string(n) + " lines)"
    end if
    z = ui.set(G.win, studio_shell_qt.part_editor(doc.id), "caret", { line: max([doc.cursor.line, 1]), column: max([doc.cursor.column, 1]) })
    G.app = qt_sync_caret(G.app)
    return ""
end function

' Every window closed, the main one last, so the process can end.
function qt_shot_close()
    for each w in ["table", "newproject", "snippet", "schema"]
        o = qt_shot_win(w)
        if not is_nothing(o) then
            z = ui.close(o)
        end if
    end for
    z = ui.close(G.win)
    return nothing
end function

' Can an editor be built in the print theme here? Asked by BUILDING one: a
' one-editor window opened and closed, offscreen like the figure it is for.
' `qt.check` does not look at a theme; `qt.open` refuses a name it cannot
' have, on a gBASIC that takes only "dark" and "light" and on one where the
' theme file is not on the path, and either way the figure falls back to the
' light editor it had before and SAYS so on stderr. A capability probe, not
' a hidden failure.
function qt_print_theme_probe()
    w = { kind: "window", name: "studio_theme_probe", options: { title: "probe" },
          items: [ studio_shell_qt.part("source", "probe_ed",
                       { language: "gBASIC", theme: studio_style.print_editor_theme() }) ] }
    on error goto next
    z = ui.open(w)
    if error then
        print to error "Studio: the print editor theme is not available here (" + error.message + "); the editor is drawn light"
        return false
    end if
    on error stop
    z = ui.close(w)
    return true
end function

' ---- ./studio mcp [home] [folder] --------------------------------------------
'
' STUDIO AS AN MCP SERVER on stdio (docs/gbasic_studio_book_snapshots.md
' §4.4). The protocol is `studio_mcp`'s; this is the adapter: read a line,
' perform the call through `qt_step` -- the performer `shoot` uses -- and
' print the reply. Nothing else may reach STDOUT while it serves, because
' stdout IS the protocol: every line printed there is read by the client as
' JSON-RPC. Notes go to stderr.
'
' Requests arrive through a watch on standard input inside `ui.run()`, so the
' window is LIVE between them and may be visible (see the `mcp` branch in the
' program block); a run a call waits for is still ticked in line
' (`qt_run_wait`). It must run under `--line-buffered` or a reply sits in a
' block buffer while the client waits for it -- a deadlock -- which the
' launcher sees to.

' The plan a session runs under: what a relative path is relative to (where
' `./studio mcp` was started), where captures go, and the policy.
function qt_mcp_plan(frame)
    cwd = env("GBASIC_STUDIO_CWD")
    if not is_string(cwd) then
        cwd = "."
    end if
    out = G.app.paths.home + "/captures"
    persist.ensure_dir(out)
    ext = env("GBASIC_STUDIO_MCP_EXTERNAL")
    if not is_string(ext) then
        ext = "deny"
    end if
    return { steps: [], dir: cwd, out: out, frame: frame,
             policy: studio_mcp.policy(ext), wait: studio_mcp.run_wait(env("GBASIC_STUDIO_MCP_WAIT")),
             clip: false, run_on: true }
end function

' The frame the window was built in, as a script's first line would say it:
' the size and the settings the session started with.
function qt_mcp_frame(app)
    w = app.model.session.window
    return { width: default(w["width"], 1200), height: default(w["height"], 800),
             theme: studio_ui.theme_of(app), zoom: studio_ui.editor_zoom(app),
             whitespace: studio_ui.shows_whitespace(app) }
end function

' ONE REQUEST LINE, answered. Called from the stdin watch in the program
' block, so the window goes on painting between requests -- it used to be a
' loop blocked on `input()`, which drove Qt only call by call and so had to be
' offscreen. Answers false when the session is over: a BLANK line ends it,
' because JSON-RPC never sends one.
function qt_mcp_line(line)
    if line = "" then
        return false
    end if
    ' A run left going by a call that stopped waiting for it moves on with
    ' every request, as the poller would move it.
    t = studio_ui.tick_run(G.app)
    G.app = t.app
    if not t.active then
        if t.action != "idle" then
            G.last_action = t.action
            G.last_detail = t.detail
            z = qt_redraw()
        end if
    end if
    plan = G.mcp
    d = studio_mcp.request(plan.policy, line)
    if has(d, "reply") then
        if d.reply != "" then
            print d.reply
        end if
    else
        r = qt_mcp_call(plan, d.call)
        plan.steps = r.steps
        G.mcp = plan
        print r.reply
        ' A run the call stopped waiting for is the POLLER's from here, as
        ' a pressed Run's is: the window shows it finishing on its own, with
        ' no request needed to move it -- which is what watching is for.
        sess = studio_ui.exec_session(G.app)
        if sess != nothing then
            if studio_session.is_active(sess) then
                G.polling = true
            end if
        end if
    end if
    return true
end function

' One tools/call, performed. Answers { reply, steps }: the reply line, and
' the session's steps with this one recorded if it changed the window.
function qt_mcp_call(plan, c)
    name = c.name
    a = c.args
    if not studio_mcp.is_offered(plan.policy, name) then
        why = "no such tool: " + name
        if studio_tools.is_tool(name) then
            why = name + " is not offered in this session: it is " + studio_tools.tier_of(name) + ", and " + studio_tools.tier_of(name) + " tools are denied"
        end if
        return qt_mcp_refused(plan, c, why)
    end if
    if studio_mcp.is_verb(name) then
        a = studio_mcp.verb_args(name, a, studio_mcp.captures(plan.steps) + 1)
        why = studio_mcp.verb_problem(name, a)
        if why != "" then
            return qt_mcp_refused(plan, c, why)
        end if
    end if
    if name = "shot_script" then
        text = studio_mcp.script_text(plan.frame, plan.steps)
        return { steps: plan.steps, reply: studio_mcp.call_reply(c.id, [studio_mcp.text_block(text)], false) }
    end if
    ' A folder is recorded where it RESOLVED to: a script's own paths are
    ' relative to the script, which is not where this session started.
    if name = "open_folder" then
        a.path = studio_shots.resolve(plan.dir, a.path)
    end if
    r = qt_step(plan, name, a)
    if r.why != "" then
        return qt_mcp_refused(plan, c, r.why)
    end if
    text = r.text
    if r.file = "" then
        ' What a person would read after doing it: the status line.
        ' Not after a run: its answer already says how it ended, and while
        ' one goes on the status line has not caught up with it.
        if studio_tools.is_act(name) or studio_mcp.is_verb(name) then
            if name != "execute_section" then
                text = text + chr(10) + "status: " + ui.read(G.win, studio_shell_qt.part_status(), "text")
            end if
        end if
    end if
    blocks = [studio_mcp.text_block(text)]
    if r.file != "" then
        ' The picture itself, so the client SEES what it did. base64 is a
        ' libcrypto builtin; a build without it says where the file is.
        if has_builtin("base64_encode") then
            png{file} = r.file
            blocks = append(blocks, studio_mcp.image_block(base64_encode(read(png))))
        else
            blocks = [studio_mcp.text_block(text + chr(10) + "(this gBASIC has no base64_encode, so the picture is not attached; it is at " + r.file + ")")]
        end if
    end if
    return { steps: studio_mcp.record(plan.steps, name, a),
             reply: studio_mcp.call_reply(c.id, blocks, false) }
end function

function qt_mcp_refused(plan, c, why)
    return { steps: plan.steps,
             reply: studio_mcp.call_reply(c.id, [studio_mcp.text_block(why)], true) }
end function

function qt_first_layout(win)
    z = ui.invoke(win, studio_shell_qt.part_side_dock("results"), "raise")
    z = ui.set(win, studio_shell_qt.part_console_dock(), "max_height", 230)
    G.console_capped = 16
    return nothing
end function

' ---- the header -----------------------------------------------------------

function on_qt_save()
    r = studio_ui.save_active(G.app, G.armed_save)
    G.armed_save = r.armed
    if r.action = "saved" then
        qt_note("file_saved", r.detail, "")
    end if
    return qt_took(r)
end function

' ---- the run strip --------------------------------------------------------

' RUN REFUSES, AND SAYS WHY, UNTIL A `source`'S CARET CAN BE READ.
'
' Studio's panes are caret-keyed (STU-5A'): the strip answers which section the
' caret is in, Run runs that one, and the results, variables, errors and branch
' panes all follow it. `run_section(app, 0, 0)` would resolve through
' `section_for`'s fall-through to the FIRST section -- a plausible wrong answer,
' which is this project's named failure class, and far worse than a refusal.
'
' Measured: none of `cursorPosition`, `textCursor`, `currentLine` or
' `caretPosition` is a Q_PROPERTY of a QPlainTextEdit, which is right -- a
' QTextCursor is an object, the same shape as §0.14's highlighter. Asked
' upstream as request 1. THIS IS THE ONE SENTENCE IN THE QT SHELL THAT
' `studio_ui` DOES NOT COMPOSE, deliberately: "no caret under Qt" is a fact
' about a toolkit mid-migration and not a thing Studio's model knows, so it
' does not earn a place in that vocabulary. It goes when the caret arrives.
' WHERE THE CARET IS, in Studio's numbering.
'
' `qt.caret` answers `{ line, column, selecting }` and is ONE-BASED -- the same
' numbering `source_outline`, a parse diagnostic and `qt.mark` all use. Studio's
' own `run_section` and `sync_cursor` take ZERO-BASED coordinates (they add one
' internally, because the GTK editor's `cursor()` is a GtkTextBuffer position).
' So the minus one goes here, at the ONE place the two numberings meet, exactly
' as the plus one for the gutter lives at the one call site in
' `studio_view_qt._gutter`.
'
' `unknown` for a part that is not a text editor, and `nothing` when there is no
' document -- the welcome page has no editor to ask.
function qt_caret_now()
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return nothing
    end if
    c = ui.read(G.win, studio_shell_qt.part_editor(doc.id), "caret")
    if is_unknown(c) then
        return nothing
    end if
    return { line0: c.line - 1, column0: c.column - 1, sid: doc.id }
end function

' RUN, which is what this whole conversion was waiting for.
'
' It refused by name for four phases, and the refusal was right: the panes are
' caret-keyed (STU-5A'), so the strip names the section the caret is in and Run
' runs that one. `run_section(app, 0, 0)` would have resolved through
' `section_for`'s fall-through to the FIRST section -- a plausible wrong answer,
' which is worse than a refusal. gBASIC built `qt.caret` (its §0.32) and the
' sentence goes away.
'
' With no document there is no caret, and `run_section` is still the one that
' says so: it answers `none` for an empty document set, which reaches the status
' line by name like every other refusal here.
function on_qt_run()
    at = qt_caret_now()
    if at = nothing then
        return qt_took(studio_ui.run_section(G.app, 0, 0))
    end if
    r = studio_ui.run_section(G.app, at.line0, at.column0)
    G.polling = r.active
    z = qt_console_forward()
    return qt_took(r)
end function

' A run's output is in the console, which may be behind Search results.
function qt_console_forward()
    return ui.invoke(G.win, studio_shell_qt.part_console_dock(), "raise")
end function

function on_qt_run_all()
    r = studio_ui.run_all(G.app)
    G.polling = r.active
    z = qt_console_forward()
    return qt_took(r)
end function

function on_qt_stop()
    return qt_took(studio_ui.stop_run(G.app))
end function

' Esc, the Run menu's Stop: stop, then force; with nothing running it does
' nothing at all -- no redraw, no status line -- so Esc is not Studio's then.
function on_qt_stop_key()
    r = studio_ui.stop_key(G.app)
    if r.action = "idle" then
        return nothing
    end if
    return qt_took(r)
end function

function on_qt_force_stop()
    return qt_took(studio_ui.force_stop_run(G.app))
end function

' The Live box. The render writes `checked` from the model, and a write can
' echo back as `changed`, so this acts only when the box and the model
' DISAGREE -- an echo finds them agreeing and does nothing.
function on_qt_live()
    if G.redrawing then
        return nothing
    end if
    want = ui.read(G.win, "live_chk", "checked")
    if want = studio_ui.live_now(G.app) then
        return nothing
    end if
    return qt_took(studio_ui.toggle_live(G.app))
end function

' Shift+Enter in a box for writing: the line break the box would have typed,
' as one undoable edit over the selection (empty: at the caret), the caret
' then at the start of the new line.
function qt_line_break(part)
    sel = ui.read(G.win, part, "selection")
    c = ui.read(G.win, part, "caret")
    e = { line: c.line, column: c.column, line2: c.line, column2: c.column, text: chr(10) }
    if is_record(sel) then
        if has(sel, "line2") then
            e = { line: sel.line, column: sel.column, line2: sel.line2, column2: sel.column2, text: chr(10) }
        end if
    end if
    z = ui.replace_text(G.win, part, e)
    z = ui.set(G.win, part, "caret", { line: e.line + 1, column: 1 })
    return nothing
end function

' Run Section and Go to the Next (Shift+Enter): the run, then the caret put
' where `run_and_advance` says, in the editor and the model both.
function on_qt_run_advance()
    for each lb in studio_ui.line_break_parts(G.app)
        if ui.read(G.win, lb, "focused") = true then
            return qt_line_break(lb)
        end if
    end for
    at = qt_caret_now()
    if at = nothing then
        return qt_took(studio_ui.run_section(G.app, 0, 0))
    end if
    r = studio_ui.run_and_advance(G.app, at.line0, at.column0)
    G.polling = r.active
    z = qt_console_forward()
    z = qt_took(r)
    if r.caret != nothing then
        doc = studio_docs.active_doc(G.app.dm)
        z = ui.set(G.win, studio_shell_qt.part_editor(doc.id), "caret", { line: r.caret.line, column: r.caret.column })
        G.app = qt_sync_caret(G.app)
    end if
    return nothing
end function

' The Run menu's Live: a checkable item, which Qt ticks on the press; the
' redraw then sets it from the model, so an echo cannot loop.
function on_qt_live_item()
    return qt_took(studio_ui.toggle_live(G.app))
end function

function on_qt_restart_live()
    return qt_took(studio_ui.restart_live(G.app))
end function

' ---- the menus ------------------------------------------------------------
'
' ONE FUNCTION PER ITEM, because a handler takes no arguments and so cannot be
' told which item fired. The GTK shell has the same list for the same reason.

' NEW PROJECT OPENS A WINDOW, and the window is built ONCE and presented
' again on a second press -- minting a second set of parts over the same
' handlers is the doubling `ui_gui_solo` exists to catch one level up, and
' under Qt a second `qt.open` of the same name refuses by name anyway.
function on_qt_new_project()
    if qt_np_is_open() then
        return nothing
    end if
    ' THE SUBJECT HAS TO BE IN THIS FRAME, by the name the record declares --
    ' `qt.open` binds a `form to edit` out of the frame that calls it.
    opts = studio_ui.default_options(G.app, G.app.paths.home)
    G.npwin = qt_wire_newproj(studio_shell_qt.new_project_window(opts, studio_ui.license_ids()))
    z = ui.open(G.npwin)
    z = ui.invoke(G.npwin, "name", "focus")
    ' A `choice`'s own list, which is data rather than declaration -- the
    ' licences Studio actually SHIPS, so an id whose text is missing cannot be
    ' offered in the first place.
    z = ui.options(G.npwin, "license", studio_ui.license_ids())
    z = ui.write(G.npwin, "license", opts.license)
    z = ui.options(G.npwin, "place", studio_ui.places())
    z = ui.write(G.npwin, "place", opts.place)
    return nothing
end function

' CREATE. `project_plan` decides and `create_project` acts, so a refused plan
' has touched nothing -- and the refusals are NAMED, each reaching this window's
' own note by name, so a New Project that will not go through says which field
' to change.
function on_qt_np_create()
    ' ONE VERB IS THE WHOLE WIDGET-TO-VALUE READ. The GTK shell walks eight
    ' widgets and maps a drop-down index back to a licence id; a `form to edit`
    ' binds the record and `qt.subject` hands it back.
    opts = ui.subject(G.npwin, studio_shell_qt.newproj_subject())
    ' The workspace being left (when the project gets one of its own)
    ' keeps its text, caret and pane sizes, as on any switch.
    z = qt_ws_leave()
    r = studio_ui.create_project(G.app, opts)
    if r.action = "project-created" then
        G.app = r.app
        qt_note("project_created", r.detail, "")
        z = ui.close(G.npwin)
        G.last_action = r.action
        G.last_detail = r.detail
        return qt_redraw()
    end if
    ' REFUSED: the window stays open with what was typed still in it, and the
    ' reason goes in the note beside the fields rather than in a status line
    ' behind the window.
    z = ui.set(G.npwin, "np_note", "text", studio_ui.action_notice(r.action, r.detail))
    return nothing
end function

function on_qt_np_cancel()
    return ui.close(G.npwin)
end function

' Whether the New Project window is up.
'
' `qt.is_open` takes a window RECORD and refuses `nothing` -- correctly, there
' being no window to ask about -- so "has it ever been opened" is a separate
' question from "is it open", and conflating them raised on the FIRST press.
function qt_np_is_open()
    if G.npwin = nothing then
        return false
    end if
    return ui.is_open(G.npwin)
end function

function qt_wire_newproj(win)
    win = qt_on(win, "np_create", "pressed", on_qt_np_create)
    win = qt_on(win, "np_cancel", "pressed", on_qt_np_cancel)
    return win
end function

' OPEN FOLDER ASKS, with Qt's folder chooser (gBASIC's `file_dialogs`),
' starting where the name field points if it points at a folder. A dialog
' was refused here once because no test could answer one; `ui.answer` can,
' and `qtview_open` does. A backend with no file dialogs keeps the old
' route: the path typed in the name field.
' SETTINGS > DEFAULT PROJECT FOLDER…: where New Project starts, chosen with
' the folder chooser. Cancel changes nothing.
function on_qt_projects_dir()
    start = studio_ui.expand_path(studio_ui.projects_dir(G.app), studio_ui.home_dir(), studio_ui.launch_dir())
    sd{dir} = start
    if not exists(sd) then
        start = studio_ui.home_dir()
    end if
    chosen = ui.choose_folder(G.win, { title: "Default Project Folder", folder: start })
    if is_unknown(chosen) then
        G.last_action = "projects-dir-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    return qt_took(studio_ui.set_projects_dir(G.app, studio_paths.from_os(chosen)))
end function

function on_qt_open_folder()
    path = qt_typed_name()
    if studio_ui.ui_can(G.app, "file_dialogs") then
        start = studio_ui.folder_start(G.app, qt_typed_name())
        chosen = ui.choose_folder(G.win, { title: "Add Folder", folder: start })
        if is_unknown(chosen) then
            G.last_action = "folder-cancelled"
            G.last_detail = ""
            return qt_redraw()
        end if
        path = studio_paths.from_os(chosen)
    end if
    r = studio_ui.adopt_folder(G.app, path)
    if r.action = "adopted" then
        qt_note("folder_opened", path, r.detail)
    end if
    return qt_took(r)
end function

' ---- a workspace's pane sizes ----------------------------------------------
'
' Each workspace keeps the width of the Files dock and of the side panes, and
' the console's height, and gets them back when it is shown -- its OWN record
' and not Qt's layout blob: restoring a blob moves the docks' arrangement but
' (measured, offscreen) not their sizes until some later pass, while a size
' forced through min/max and released takes at once and stays.

function qt_side_dock_names()
    out = []
    for each p in studio_shell_qt.side_panes()
        out = append(out, studio_shell_qt.part_side_dock(p.id))
    end for
    return out
end function

function qt_panes_read()
    side = 0
    for each d in qt_side_dock_names()
        if ui.read(G.win, d, "visible") then
            w = ui.read(G.win, d, "width")
            if w > side then
                side = w
            end if
        end if
    end for
    return { files: ui.read(G.win, studio_shell_qt.part_browser_dock(), "width"), side: side,
             console: ui.read(G.win, studio_shell_qt.part_console_dock(), "height") }
end function

' Hold a size, then let go: the pane stays where it was put and drags freely.
function qt_force(part, lo, hi, v)
    z = ui.set(G.win, part, lo, v)
    z = ui.set(G.win, part, hi, v)
    z = ui.set(G.win, part, lo, 0)
    z = ui.set(G.win, part, hi, 16777215)
    return nothing
end function

function qt_panes_apply(p)
    if is_unknown(p) or p = nothing then
        return nothing
    end if
    if not ui.is_open(G.win) then
        return nothing
    end if
    if default(p["files"], 0) > 0 then
        z = qt_force(studio_shell_qt.part_browser_dock(), "min_width", "max_width", p.files)
    end if
    if default(p["side"], 0) > 0 then
        for each d in qt_side_dock_names()
            z = qt_force(d, "min_width", "max_width", p.side)
        end for
    end if
    if default(p["console"], 0) > 0 then
        z = qt_force(studio_shell_qt.part_console_dock(), "min_height", "max_height", p.console)
    end if
    return nothing
end function

' The workspace in front keeps the sizes on screen now.
function qt_panes_keep()
    ws = G.app.model.workspace
    if ws = nothing or not ui.is_open(G.win) then
        return nothing
    end if
    ws.panes = qt_panes_read()
    G.app = studio.set_workspace(G.app, ws)
    return nothing
end function

' ---- workspaces ------------------------------------------------------------
'
' A SWITCH IS ALSO A CARET PUSH. A file open in both workspaces keeps ONE
' editor across the switch (its page is named after the document), so the
' widget still has the caret of the workspace just left; each tab's editor is
' given the caret the arriving workspace remembers, or the caret poll would
' read the old one straight back into the model. The text and caret are
' synced first, so the workspace being left keeps where you were.
function qt_ws_leave()
    G.app = qt_sync_buffer(G.app)
    G.app = qt_sync_caret(G.app)
    z = qt_panes_keep()
    ' The composer is ONE widget for every workspace: what was typed in this
    ' one's is kept for it, and the next one's put back on arrival.
    if studio_ui.assistant_open(G.app) then
        G.app = studio_assistant.set_draft(G.app, G.app.model.workspace.id, ui.read(G.win, "asst_input", "text"))
    end if
    return nothing
end function

function qt_ws_arrive(r)
    z = qt_took(r)
    if r.action = "workspace-switched" or r.action = "workspace-removed" then
        z = qt_panes_apply(G.app.model.workspace.panes)
    end if
    if studio_ui.assistant_open(G.app) then
        want = studio_assistant.draft(G.app, G.app.model.workspace.id)
        if ui.read(G.win, "asst_input", "text") != want then
            z = ui.write(G.win, "asst_input", want)
        end if
    end if
    if r.action = "workspace-switched" or r.action = "workspace-created" or r.action = "workspace-removed" then
        for each t in studio_ui.tab_rows(G.app)
            d = studio_docs.doc_by_id(G.app.dm, t.doc_id)
            ' A line past the end (the file shrank) is refused by `ui.set`;
            ' the editor then keeps its own.
            if d.cursor.line <= count(split(d.content, chr(10))) then
                z = ui.set(G.win, studio_shell_qt.part_editor(d.id), "caret", { line: max([d.cursor.line, 1]), column: max([d.cursor.column, 1]) })
            end if
        end for
    end if
    return nothing
end function

' THE PICKER: our own `ui.options` and `ui.write` echo back as `changed`, so
' a redraw's writes are ignored, as the tree's selection is.
function on_qt_ws_pick()
    if G.redrawing then
        return nothing
    end if
    at = ui.read(G.win, studio_shell_qt.part_ws_pick(), "index")
    if is_unknown(at) then
        return nothing
    end if
    z = qt_ws_leave()
    return qt_ws_arrive(studio_ui.switch_workspace_at(G.app, at))
end function

' NEW WORKSPACE asks for its name (Matthew, 2026-12-07: "I am not sure how
' to create a workspace" -- it took the header field's text, which nothing
' said). Cancel makes nothing.
' ---- the Workflow tab -----------------------------------------------------

' NEW WORKFLOW asks for its name, as New Workspace does; Cancel makes none.
function on_qt_new_workflow()
    name = ui.ask(G.win, "A name for the new Application Development workflow:", "")
    if is_unknown(name) then
        G.last_action = "workflow-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    return qt_took(studio_ui.new_workflow(G.app, name))
end function

function on_qt_open_workflow()
    return qt_took(studio_ui.open_workflow(G.app))
end function

function on_qt_close_workflow()
    return qt_took(studio_ui.close_workflow(G.app))
end function

function on_qt_wf_pick()
    if G.redrawing then
        return nothing
    end if
    at = ui.read(G.win, "wf_pick", "index")
    if is_unknown(at) then
        return nothing
    end if
    return qt_took(studio_ui.workflow_pick(G.app, at))
end function

' CONTINUE: the phase goes to the Assistant as a message, so its listener
' must be up for the agent's Studio tools first.
function on_qt_wf_continue()
    z = qt_ai_own_listen()
    return qt_took(studio_ui.workflow_continue(G.app))
end function

function on_qt_wf_next_round()
    return qt_took(studio_ui.workflow_next_round(G.app))
end function

function on_qt_wf_approve()
    return qt_wf_decide(true)
end function

function on_qt_wf_back()
    return qt_wf_decide(false)
end function

' The decision, with what is in the reason box; the box empties only when
' the decision was taken.
function qt_wf_decide(approve)
    r = studio_ui.workflow_decide(G.app, approve, ui.read(G.win, "wf_comment", "text"))
    if r.action != "workflow-refused" then
        z = ui.write(G.win, "wf_comment", "")
    end if
    return qt_took(r)
end function

function on_qt_new_workspace()
    name = ui.ask(G.win, "A name for the new workspace:", studio_ui.next_workspace_name(G.app))
    if is_unknown(name) then
        G.last_action = "workspace-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    z = qt_ws_leave()
    return qt_ws_arrive(studio_ui.new_workspace(G.app, name))
end function

function on_qt_rename_workspace()
    ws = G.app.model.workspace
    if ws = nothing then
        return nothing
    end if
    name = ui.ask(G.win, "A new name for this workspace:", ws.name)
    if is_unknown(name) then
        G.last_action = "workspace-cancelled"
        G.last_detail = ""
        return qt_redraw()
    end if
    return qt_took(studio_ui.rename_workspace(G.app, name))
end function

' VIEW: show a pane again, and bring it to the front.
function qt_show_pane(action)
    d = studio_shell_qt.view_dock(action)
    z = ui.set(G.win, d, "visible", true)
    z = ui.invoke(G.win, d, "raise")
    G.last_action = "pane-shown"
    G.last_detail = action
    return qt_redraw()
end function

function on_qt_show_files()
    return qt_show_pane("show-files")
end function

function on_qt_show_console()
    return qt_show_pane("show-console")
end function

function on_qt_show_search()
    return qt_show_pane("show-search")
end function

function on_qt_show_section()
    return qt_show_pane("show-section")
end function

function on_qt_show_branches()
    return qt_show_pane("show-branches")
end function

function on_qt_show_git()
    return qt_show_pane("show-git")
end function

' The picker focused and its list opened, for the keyboard: the arrows move
' through it, Return switches, Escape leaves it.
function on_qt_switch_workspace()
    pick = studio_shell_qt.part_ws_pick()
    z = ui.invoke(G.win, pick, "focus")
    G.ws_list_opened = ui.key(G.win, pick, "F4")
    return nothing
end function

function on_qt_remove_workspace()
    z = qt_ws_leave()
    r = studio_ui.remove_workspace(G.app, G.armed_ws)
    G.armed_ws = r.armed
    return qt_ws_arrive(r)
end function

function on_qt_kept_drafts()
    return qt_took(studio_ui.show_kept_drafts(G.app))
end function

' ADD FILE: a single file beside the roots, chosen like a folder is.
function on_qt_add_file()
    path = qt_typed_name()
    if studio_ui.ui_can(G.app, "file_dialogs") then
        start = studio_ui.folder_start(G.app, "")
        chosen = ui.choose_file(G.win, { title: "Open File", folder: start })
        if is_unknown(chosen) then
            G.last_action = "file-cancelled"
            G.last_detail = ""
            return qt_redraw()
        end if
        path = studio_paths.from_os(chosen)
    end if
    return qt_opened(studio_ui.open_file_at(G.app, path), path)
end function

' What Open File… and a transcript link answer: a large file is asked about,
' an opened one is noted for the history.
function qt_opened(r, path)
    if r.action = "big-file" then
        return qt_big_file(r)
    end if
    if r.action = "file-opened" or r.action = "file-added" then
        qt_note("file_opened", r.detail, "")
    end if
    if r.action = "adopted" then
        qt_note("folder_opened", path, r.detail)
    end if
    return qt_took(r)
end function

' A LINK IN THE ASSISTANT'S TRANSCRIPT, pressed: the file or folder it names
' opened in Studio (a markdown part's link never navigates).
function on_qt_asst_link()
    target = ui.event().target
    r = studio_ui.open_link(G.app, target)
    z = qt_opened(r, target)
    ' A line link put the model's caret on the line: the editor's goes too,
    ' or the caret poll would read the old one straight back.
    if r.action = "code-shown" then
        z = qt_shot_push_caret()
    end if
    return nothing
end function

function on_qt_project_file()
    r = studio_ui.add_project_file(G.app, "")
    if r.action = "created" then
        qt_note("file_created", r.detail, "")
    end if
    return qt_took(r)
end function

function on_qt_close_project()
    return qt_took(studio_ui.close_project(G.app, studio_ui.root_in_focus(G.app)))
end function

function on_qt_new_file()
    r = studio_ui.new_file(G.app, qt_typed_name())
    if r.action = "created" then
        qt_note("file_created", r.detail, "")
    end if
    return qt_took(r)
end function

function on_qt_new_folder()
    r = studio_ui.new_folder(G.app, qt_typed_name())
    if r.action = "created" then
        qt_note("folder_created", r.detail, "")
    end if
    return qt_took(r)
end function

function on_qt_rename()
    r = studio_ui.rename_selected(G.app, qt_typed_name())
    if r.action = "renamed" then
        qt_note("file_renamed", r.detail, "")
    end if
    return qt_took(r)
end function

function on_qt_delete()
    r = studio_ui.delete_selected(G.app, G.armed_path)
    G.armed_path = r.armed
    if r.action = "deleted" then
        qt_note("file_deleted", r.detail, "")
    end if
    return qt_took(r)
end function

function on_qt_reload()
    return qt_took(studio_ui.refresh(G.app))
end function

function on_qt_close_tab()
    r = studio_ui.close_active(G.app, G.armed_doc)
    G.armed_doc = r.armed
    if r.action = "closed" then
        qt_note("file_closed", r.detail, "")
    end if
    return qt_took(r)
end function

' THE APPLICATION'S DARK SHEET. One call, and the only `qt.` verb in Studio
' that touches no part: `qt.theme` belongs to the QApplication, which is what
' makes it the counterpart of the display-wide GTK provider rather than of a
' per-widget one.
'
' "Follow the desktop" sets NO SHEET, which is the honest reading of the words
' under a toolkit that gives Studio no way to ask whether the desktop is dark
' -- see `studio_style.qt_dark_for`. Clearing is the same call with "", which
' gBASIC's own cookbook establishes.
' THE TOOLBAR'S LOOK, which is the one piece of chrome that follows the theme.
'
' NOT IN THE RENDERER, and not in `dress` either. Not `dress`, because that
' runs once and this changes when the theme does; not the renderer, because
' this is the one place in the Qt path that has to CATCH -- and a renderer that
' catches is how a window draws half of itself and says nothing, which is the
' rule CLAUDE.md states for exactly this.
'
' WHAT IT CATCHES is a build of Qt with no SVG support. Studio's dark icons are
' SVG, `qt.set` REFUSES a file Qt cannot read (measured: a malformed one comes
' back "is not an image Qt can read", with Qt's parser error on stderr), and
' `dark_icons_available` can only answer whether the FILE is there. So the
' refusal is the signal, and the fallback is the labels the toolbar wore before
' these icons existed -- five blank buttons being the one outcome worse than
' either.
function qt_apply_toolbar(app)
    theme = app.model.settings.theme
    style = studio_style.qt_tool_button_style(theme)
    ok = true
    on error goto next
    for each ti in studio_style.toolbar_icons()
        want = studio_style.toolbar_icon(ti.part, theme, studio_ui.ui_can(G.app, "icons"))
        if want != "" then
            z = ui.set(G.win, ti.part, "icon", want)
            if error then
                print to error "Studio (Qt): this Qt cannot read " + want + " — falling back to labels"
                error.clear()
                ok = false
            end if
        end if
    end for
    on error stop
    if not ok then
        style = "text"
    end if
    z = ui.set(G.win, studio_shell_qt.part_toolbar(), "toolbar_shows", style)
    return ok
end function

' What `ui.theme()` answers is the record last set, or the text last set
' ("" when nothing): a theme is SET when it is a record or a non-empty text.
function qt_theme_is_set()
    t = ui.theme()
    if is_string(t) then
        return len(t) > 0
    end if
    return true
end function

' And it is Studio's dark when it is the record with Studio's dark ground.
function qt_theme_is_ours()
    t = ui.theme()
    if is_string(t) then
        return false
    end if
    return t.bg = studio_style.dark_bg()
end function

' The theme, and with it the WINDOW'S TEXT SIZE (gBASIC 7810578b): a theme
' record's `font_size` is the application's font, reaching every window,
' menu and part that has no size of its own -- the editors keep theirs. It
' is the desktop's size (`qt_ui_base`, read off the main window before any
' size is set) times Settings' window text, and absent at 100% or before
' the desktop's size is known. Under Follow the desktop there is no record,
' so the desktop's font setting decides.
function qt_apply_theme(app)
    t = studio_style.qt_theme_for(app.model.settings.theme)
    base = app["qt_ui_base"]
    zoom = studio_ui.window_zoom(app)
    if is_record(t) and not is_unknown(base) and zoom != studio_ui.default_zoom() then
        t.font_size = studio_style.qt_zoomed_size(base, zoom)
    end if
    return ui.theme(t)
end function

' The two theme items. Each one is still an ADAPTER -- `studio_ui.set_theme`
' makes the decision and records it -- with the sheet applied after, because
' the setting is what the sheet is derived from.
'
' THE WHOLE WINDOW RE-THEMES, EDITORS INCLUDED, and the editors cost something
' to do it.
'
' `theme:` on a `source` is construction-only -- measured, `qt.set` refuses it
' by name -- so an open editor can only change colour by being REBUILT, which
' `studio_shell_qt.part_page_for` arranges by putting the theme in the page's
' name. The redraw that follows this press is what does it.
'
' WHAT THAT COSTS, said in the notice because it is the user's to notice: each
' open tab's caret and undo stack reset. Unsaved text does NOT -- Studio's
' model owns the buffer and `_tabs` writes it back wherever it differs, which
' is the same mechanism that fills a newly opened tab. The user was offered the
' alternative (chrome now, editors next launch, nothing lost) and chose this,
' because a light window around a dark editor is the STU-19 defect wearing the
' other shoe.
function qt_theme_to(name)
    r = studio_ui.set_theme(G.app, name)
    ' From `r.app` and not from `G`: the sheet is derived from the setting the
    ' decision just made, and `qt_took` below is what installs it on the global.
    themed = qt_apply_theme(r.app)
    ' The icons and the button style follow the sheet, because the stock ones
    ' are the thing the sheet cannot reach.
    barred = qt_apply_toolbar(r.app)
    if r.action = "theme-set" then
        r.detail = r.detail + " — open editors were rebuilt, so their undo history starts again"
    end if
    return qt_took(r)
end function

function on_qt_theme_system()
    return qt_theme_to("system")
end function

function on_qt_theme_dark()
    return qt_theme_to("dark")
end function

function on_qt_text_bigger()
    return qt_took(studio_ui.zoom_by(G.app, 1))
end function

function on_qt_text_smaller()
    return qt_took(studio_ui.zoom_by(G.app, 0 - 1))
end function

function on_qt_text_reset()
    return qt_took(studio_ui.zoom_reset(G.app))
end function

function on_qt_ui_bigger()
    r = studio_ui.window_zoom_by(G.app, 1)
    themed = qt_apply_theme(r.app)
    return qt_took(r)
end function

function on_qt_ui_smaller()
    r = studio_ui.window_zoom_by(G.app, 0 - 1)
    themed = qt_apply_theme(r.app)
    return qt_took(r)
end function

function on_qt_ui_reset()
    r = studio_ui.window_zoom_reset(G.app)
    themed = qt_apply_theme(r.app)
    return qt_took(r)
end function

function on_qt_restore_session()
    return qt_took(studio_ui.toggle_restore(G.app))
end function

function on_qt_whitespace()
    return qt_took(studio_ui.toggle_whitespace(G.app))
end function

function on_qt_inline()
    return qt_took(studio_ui.toggle_inline(G.app))
end function

function on_qt_prose()
    return qt_took(studio_ui.toggle_prose(G.app))
end function

function on_qt_export_md()
    return qt_took(studio_ui.export_markdown(G.app))
end function

function on_qt_export_measured()
    return qt_took(studio_ui.export_measured(G.app))
end function

function on_qt_check_lesson()
    return qt_took(studio_ui.check_lesson(G.app))
end function

function on_qt_export_student()
    return qt_took(studio_ui.export_student(G.app))
end function

' ---- closing --------------------------------------------------------------

' THE WINDOW IS CLOSING, AND THIS IS THE ONLY MOMENT ITS LAYOUT CAN BE READ.
'
' `on <win>.closed` fires BEFORE gBASIC forgets the window, which is what §0.17
' built it for: afterwards every verb refuses, correctly, because a window the
' person dismissed must not go on answering with the values it was showing.
' The GTK shell has the same problem and the same shape of answer -- it reads
' its geometry in `close-request`, because the loop returns only once the
' window is gone.
function on_qt_closed()
    if not ui.is_open(G.win) then
        return nothing
    end if
    ' Every AI session ends with the window, and the socket goes with it.
    z = qt_ai_stop()
    ' The workspace in front keeps its pane sizes, as one left by a switch does.
    z = qt_panes_keep()
    ' The grid window goes with the main one: it shows a result of THIS
    ' window's run, and left open it would keep the loop alive after the
    ' window the user closed -- with the session not yet written.
    if G.tablewin != nothing then
        if ui.is_open(G.tablewin) then
            z = ui.close(G.tablewin)
        end if
    end if
    ' About, likewise: left open it would keep the loop alive.
    z = on_qt_about_close()
    z = on_qt_ais_close()
    z = on_qt_sent_close()
    w = ui.read(G.win, studio_shell_qt.window_name(), "width")
    h = ui.read(G.win, studio_shell_qt.window_name(), "height")
    session = G.app.model.session
    session.window.width = w
    session.window.height = h
    ' The whole arrangement, base64 -- see `studio_model.qt_layout_of` for why
    ' it is one opaque string and not a record of numbers.
    session.qt_layout = ui.layout(G.win)
    G.app.model.session = session
    return nothing
end function

' ---- the wiring -----------------------------------------------------------

' Append a handler record to a window record.
'
' THE ENTRY WIRES AND THE SHELL DOES NOT, which is the layering rather than an
' accident: a handler record carries a FUNCTION VALUE, and these functions live
' here. `studio_shell_qt.window_for` stays a pure function over the model that
' a machine with no Qt can call, and the wiring is one readable list -- the same
' arrangement `app/studio.bas`'s single `connect_signals` has, for the same
' reason.
function qt_on(win, target, event, fn)
    win.items = append(win.items, { kind: "handler", target: target,
                                    event: event, handler: fn })
    return win
end function

function qt_wire(win)
    files = studio_shell_qt.part_browser()
    win = qt_on(win, files, "chosen", on_qt_nav_selected)
    win = qt_on(win, files, "activated", on_qt_nav_clicked)
    win = qt_on(win, files, "context", on_qt_nav_context)
    win = qt_on(win, studio_shell_qt.part_branches(), "chosen", on_qt_branch_row)
    win = qt_on(win, studio_shell_qt.part_tabs(), "changed", on_qt_tab_changed)
    ' Naming the handler is what asks for the context-menu policy, as for the
    ' browser.
    win = qt_on(win, studio_shell_qt.part_tabs(), "context", on_qt_tab_context)
    win = qt_on(win, studio_shell_qt.part_tab_item("tab-close"), "pressed", on_qt_tab_close)
    win = qt_on(win, studio_shell_qt.part_tab_item("tab-copy-path"), "pressed", on_qt_tab_copy_path)
    ' SAVE IS A `QAction` ON THE TOOLBAR NOW, so its signal is `triggered`
    ' rather than `clicked` -- the part name is unchanged, which is what kept
    ' every other reference to it working.
    win = qt_on(win, studio_shell_qt.part_save(), "pressed", on_qt_save)
    win = qt_on(win, "tb_reload", "pressed", on_qt_reload)
    win = qt_on(win, "tb_open_folder", "pressed", on_qt_open_folder)
    win = qt_on(win, "tb_new_file", "pressed", on_qt_new_file)
    win = qt_on(win, "tb_new_folder", "pressed", on_qt_new_folder)
    win = qt_on(win, studio_shell_qt.window_name(), "closed", on_qt_closed)
    win = qt_on(win, "run_btn", "pressed", on_qt_run)
    win = qt_on(win, "run_all_btn", "pressed", on_qt_run_all)
    win = qt_on(win, "stop_btn", "pressed", on_qt_stop)
    win = qt_on(win, "force_btn", "pressed", on_qt_force_stop)
    win = qt_on(win, "live_chk", "changed", on_qt_live)
    win = qt_on(win, "restart_btn", "pressed", on_qt_restart_live)
    win = qt_on(win, "snippet_btn", "pressed", on_qt_snippet)
    win = qt_on(win, "schema_btn", "pressed", on_qt_schema)
    win = qt_on(win, "bind_btn", "pressed", on_qt_bind)
    win = qt_on(win, qt_item("open-assistant"), "pressed", on_qt_open_assistant)
    win = qt_on(win, qt_item("backend-provider"), "pressed", on_qt_backend_provider)
    win = qt_on(win, qt_item("backend-claude"), "pressed", on_qt_backend_claude)
    win = qt_on(win, qt_item("backend-codex"), "pressed", on_qt_backend_codex)
    win = qt_on(win, qt_item("close-assistant"), "pressed", on_qt_close_assistant)
    win = qt_on(win, qt_item("new-workflow"), "pressed", on_qt_new_workflow)
    win = qt_on(win, qt_item("open-workflow"), "pressed", on_qt_open_workflow)
    win = qt_on(win, qt_item("close-workflow"), "pressed", on_qt_close_workflow)
    win = qt_on(win, qt_item("attach-active"), "pressed", on_qt_attach_active)
    win = qt_on(win, qt_item("attach-pick"), "pressed", on_qt_attach_pick)
    win = qt_on(win, qt_item("attach-result"), "pressed", on_qt_attach_result)
    win = qt_on(win, qt_item("clear-attachments"), "pressed", on_qt_asst_clear)
    win = qt_on(win, qt_ctx("attach"), "pressed", on_qt_ctx_attach)
    win = qt_on(win, "ov_edit", "pressed", on_qt_overlay_edit)
    win = qt_on(win, "ov_save", "pressed", on_qt_overlay_save)
    win = qt_on(win, "ov_compare", "pressed", on_qt_overlay_compare)
    win = qt_on(win, "ov_rebase", "pressed", on_qt_overlay_rebase)
    win = qt_on(win, "ov_promote", "pressed", on_qt_overlay_promote)
    win = qt_on(win, "ov_discard", "pressed", on_qt_overlay_discard)

    ' A QAction's signal is `triggered`, and `ui.invoke(win, item, "press")`
    ' is a REAL PRESS -- where an unmapped `Gtk.Button` inside a popover
    ' silently ignores `activate()`, which cost STU-16 two rounds.
    win = qt_on(win, qt_item("new-project"), "pressed", on_qt_new_project)
    win = qt_on(win, qt_item("open-folder"), "pressed", on_qt_open_folder)
    win = qt_on(win, qt_item("add-file"), "pressed", on_qt_add_file)
    win = qt_on(win, qt_item("new-workspace"), "pressed", on_qt_new_workspace)
    win = qt_on(win, studio_shell_qt.part_ws_new(), "pressed", on_qt_new_workspace)
    win = qt_on(win, qt_item("show-files"), "pressed", on_qt_show_files)
    win = qt_on(win, qt_item("show-console"), "pressed", on_qt_show_console)
    win = qt_on(win, qt_item("show-search"), "pressed", on_qt_show_search)
    win = qt_on(win, qt_item("show-section"), "pressed", on_qt_show_section)
    win = qt_on(win, qt_item("show-branches"), "pressed", on_qt_show_branches)
    win = qt_on(win, qt_item("show-git"), "pressed", on_qt_show_git)
    win = qt_on(win, qt_item("rename-workspace"), "pressed", on_qt_rename_workspace)
    win = qt_on(win, qt_item("switch-workspace"), "pressed", on_qt_switch_workspace)
    win = qt_on(win, qt_item("remove-workspace"), "pressed", on_qt_remove_workspace)
    win = qt_on(win, qt_item("kept-drafts"), "pressed", on_qt_kept_drafts)
    win = qt_on(win, studio_shell_qt.part_ws_pick(), "changed", on_qt_ws_pick)
    win = qt_on(win, qt_item("open-samples"), "pressed", on_qt_open_samples)
    win = qt_on(win, qt_item("about"), "pressed", on_qt_about)
    win = qt_on(win, qt_item("project-file"), "pressed", on_qt_project_file)
    win = qt_on(win, qt_item("close-project"), "pressed", on_qt_close_project)
    win = qt_on(win, qt_item("new-file"), "pressed", on_qt_new_file)
    win = qt_on(win, qt_item("new-folder"), "pressed", on_qt_new_folder)
    win = qt_on(win, qt_item("rename"), "pressed", on_qt_rename)
    win = qt_on(win, qt_item("delete"), "pressed", on_qt_delete)
    win = qt_on(win, qt_item("reload"), "pressed", on_qt_reload)
    win = qt_on(win, qt_item("close-tab"), "pressed", on_qt_close_tab)
    win = qt_on(win, qt_item("open-data"), "pressed", on_qt_open_data)
    win = qt_on(win, qt_item("run-section"), "pressed", on_qt_run)
    win = qt_on(win, qt_item("run-advance"), "pressed", on_qt_run_advance)
    win = qt_on(win, qt_item("run-all"), "pressed", on_qt_run_all)
    win = qt_on(win, qt_item("stop"), "pressed", on_qt_stop_key)
    win = qt_on(win, qt_item("force-stop"), "pressed", on_qt_force_stop)
    win = qt_on(win, qt_item("live"), "pressed", on_qt_live_item)
    win = qt_on(win, qt_item("restart-live"), "pressed", on_qt_restart_live)
    win = qt_on(win, qt_item("find"), "pressed", on_qt_find)
    win = qt_on(win, qt_item("replace"), "pressed", on_qt_replace)
    win = qt_on(win, qt_item("find-in-files"), "pressed", on_qt_find_in_files)
    win = qt_on(win, qt_item("find-next"), "pressed", on_qt_find_next)
    win = qt_on(win, qt_item("find-prev"), "pressed", on_qt_find_prev)
    win = qt_on(win, qt_item("clear-marks"), "pressed", on_qt_clear_marks)
    win = qt_on(win, studio_shell_qt.part_finds(), "chosen", on_qt_find_row)
    win = qt_on(win, qt_item("theme-system"), "pressed", on_qt_theme_system)
    win = qt_on(win, qt_item("theme-dark"), "pressed", on_qt_theme_dark)
    win = qt_on(win, qt_item("text-bigger"), "pressed", on_qt_text_bigger)
    win = qt_on(win, qt_item("text-smaller"), "pressed", on_qt_text_smaller)
    win = qt_on(win, qt_item("text-reset"), "pressed", on_qt_text_reset)
    win = qt_on(win, qt_item("ui-bigger"), "pressed", on_qt_ui_bigger)
    win = qt_on(win, qt_item("ui-smaller"), "pressed", on_qt_ui_smaller)
    win = qt_on(win, qt_item("ui-reset"), "pressed", on_qt_ui_reset)
    win = qt_on(win, qt_item("restore-session"), "pressed", on_qt_restore_session)
    win = qt_on(win, qt_item("show-whitespace"), "pressed", on_qt_whitespace)
    win = qt_on(win, qt_item("ai-connect"), "pressed", on_qt_ai_connect)
    win = qt_on(win, qt_item("ai-change"), "pressed", on_qt_ai_change)
    win = qt_on(win, qt_item("ai-sessions"), "pressed", on_qt_ai_sessions)
    win = qt_on(win, qt_item("show-sent"), "pressed", on_qt_show_sent)
    win = qt_on(win, qt_item("run-limit"), "pressed", on_qt_run_limit)
    win = qt_on(win, qt_item("access-read"), "pressed", on_qt_access_read)
    win = qt_on(win, qt_item("access-edit"), "pressed", on_qt_access_edit)
    win = qt_on(win, qt_item("access-run"), "pressed", on_qt_access_run)
    win = qt_on(win, qt_item("access-network"), "pressed", on_qt_access_network)
    win = qt_on(win, qt_item("projects-dir"), "pressed", on_qt_projects_dir)
    win = qt_on(win, qt_item("show-inline"), "pressed", on_qt_inline)
    win = qt_on(win, qt_item("show-prose"), "pressed", on_qt_prose)
    win = qt_on(win, qt_item("export-md"), "pressed", on_qt_export_md)
    win = qt_on(win, qt_item("export-measured"), "pressed", on_qt_export_measured)
    win = qt_on(win, qt_item("check-lesson"), "pressed", on_qt_check_lesson)
    win = qt_on(win, qt_item("export-student"), "pressed", on_qt_export_student)
    win = qt_on(win, studio_shell_qt.part_tb_whitespace(), "pressed", on_qt_whitespace)

    ' The browser's own menu. Every item dispatches to the SAME `studio_ui`
    ' function the header item does -- which is what keeps Delete armed from
    ' here, because a second implementation would quietly undo the two-click
    ' rule on the same file from a different control.
    win = qt_on(win, qt_ctx("open"), "pressed", on_qt_ctx_open)
    win = qt_on(win, qt_ctx("open-data"), "pressed", on_qt_ctx_open_data)
    win = qt_on(win, qt_ctx("new-file-here"), "pressed", on_qt_ctx_new_file)
    win = qt_on(win, qt_ctx("new-folder-here"), "pressed", on_qt_ctx_new_folder)
    win = qt_on(win, qt_ctx("rename"), "pressed", on_qt_ctx_rename)
    win = qt_on(win, qt_ctx("delete"), "pressed", on_qt_ctx_delete)
    win = qt_on(win, qt_ctx("project-file"), "pressed", on_qt_ctx_project_file)
    win = qt_on(win, qt_ctx("close-project"), "pressed", on_qt_ctx_close_project)
    win = qt_on(win, qt_ctx("remove-file"), "pressed", on_qt_ctx_remove_file)
    return win
end function

' A tier's dialog answerer, called on a timer tick: whatever dialog is open
' is answered with `G.answer` (a path), or cancelled when that is "".
function qt_answer_dialog()
    d = ui.dialog()
    if is_unknown(d) then
        return nothing
    end if
    G.dialog_seen = d
    ' A path answers a chooser; `true` / `false` a question; "" cancels.
    if is_boolean(G.answer) then
        ok = ui.answer(G.answer)
    else
        if G.answer = "" then
            ok = ui.answer(false)
        else
            ok = ui.answer(G.answer)
        end if
    end if
    return nothing
end function

' What the last dialog the tier answered said it was, with the folder it
' started in told RELATIVE to `base`, which is a temp directory.
function qt_dialog_said(base)
    d = G.dialog_seen
    if d = nothing then
        return "(no dialog was raised)"
    end if
    f = default(d["folder"], "")
    if f = base then
        f = "<the folder>"
    end if
    return d.kind + " \"" + d.title + "\" starting at " + f
end function

function qt_ctx(action)
    return studio_shell_qt.part_ctx(action)
end function

function qt_item(action)
    return studio_shell_qt.part_item(action)
end function

program main(args)
    load persist
    load filetree
    load studio_model
    load studio_docs
    load studio
    load studio_ui
    load studio_sections
    load studio_projects
    load studio_projfile
    load studio_secrets
    load studio_templates
    load studio_results
    load studio_table
    load studio_session
    load studio_sql
    load studio_schema
    load studio_find
    load studio_paths
    load studio_data
    load studio_fixed
    load studio_branches
    load studio_overlays
    load studio_drafts
    load studio_history
    load studio_style
    load studio_shell_qt
    load studio_view_qt
    load studio_teaching
    load studio_tools
    load studio_agent
    load studio_assistant
    load studio_providers
    load llm
    load studio_permissions
    load studio_shots
    load studio_mcp
    load studio_bridge
    load net

    mode = "gui"
    if count(args) > 0 then
        mode = args[0]
    end if
    home = ""
    if count(args) > 1 then
        home = args[1]
    end if
    if home = "" then
        home = studio_qt_default_home()
    end if

    ' `launch`, NOT `startup` -- and getting this wrong meant the Qt window had
    ' never once opened on a home that had been used before. `startup` is the
    ' STU-0 model load; `launch` is that plus the live document manager, the
    ' restored drafts and the viewer registry. `app.dm` was reaching this entry
    ' point only as a SIDE EFFECT of `create_registered_workspace`, which
    ' `startup` calls only when there is no workspace yet -- so every one of the
    ' Qt tiers, each building an empty home, had a document manager by accident,
    ' and the first real home raised `unknown record field: dm` out of
    ' `studio_ui.tab_rows` before the window was built. The GTK entry has called
    ' `launch` since STU-2.
    app = studio.launch(home)
    ' THE WINDOW'S OWN KEY, for this run only: the Assistant's CLI agent
    ' carries it into its bridge, so its session is Studio's own and gets
    ' Studio's tools whatever Let AI Sessions Connect says (that setting is
    ' about OTHER AI sessions). Never written anywhere.
    app["bridge_key"] = studio_assistant.uuid4()

    ' An explicit project, the way `./studio gui <home> <dir>` takes one.
    if count(args) > 2 then
        if args[2] != "" then
            a = studio_ui.adopt_folder(app, args[2])
            app = a.app
        end if
    end if

    ' The callback-scope global. Assigned INSIDE the block, because a top-level
    ' assignment never runs -- the top level is read only for declarations --
    ' and read by every handler, which cannot close over state.
    G = { app: app, win: nothing, log: studio_history.open(home),
          last_action: "", last_detail: "",
          ' The three pending confirmations, keyed to the THING rather than to a
          ' flag: moving the selection between two clicks re-arms on the new row
          ' instead of deleting it.
          armed_path: "", armed_doc: "", armed_save: "", armed_ws: "", ws_list_opened: false,
          ' Help > About's window, while it is open.
          aboutwin: nothing,
          aisesswin: nothing,
          sentwin: nothing,
          sent_rows: [],
          ' Cells a fetched table under its section was asked for.
          block_asks: 0,
          ' AI sessions through `./studio bridge`: the listener, and each
          ' connection with the workspace it is bound to.
          ai_listener: nothing, ai_sessions: [],
          ' The front workspace's pane sizes, applied again on the first tick.
          panes_at_launch: nothing,
          ' A test's control folder (mode `bridgedemo`), or "".
          control: "",
          list_in: 0,
          ' Set across every render, because our own writes echo back as
          ' signals -- see `qt_redraw_saying`.
          redrawing: false,
          ' The browser row a right-click was raised on, and whether the menu
          ' actually appeared. Every item acts on THAT row rather than on
          ' whatever is selected when the item is pressed.
          ctx_index: 0 - 1, ctx_shown: false,
          ' The DOCUMENT a tab's right-click menu was raised on, and whether
          ' it appeared -- see `on_qt_tab_context`.
          tab_ctx_doc: "", tab_ctx_shown: false,
          ' The grid window, the source its cells are read from, the table
          ' block it was opened from, and a fetch in flight for one.
          tablewin: nothing, table_src: nothing, grid_block: "", fetch_block: "",
          ' The snippet window and the rows it was built from.
          snipwin: nothing, snip_rows: [],
          ' The schema window, its tables, and the picked table's columns.
          schemawin: nothing, schema_tables: [], schema_columns: [],
          findwin: nothing, find_armed: "",
          ' The data view (`studio_data`): its window, the source, the file line
          ' selected, the raw line's caret last seen, and the problem count the
          ' list was last filled with.
          datawin: nothing, data_src: nothing, data_line: 0, data_caret: -1, data_nprob: -1, data_after: nothing,
          ' A rebuild asked for from INSIDE the data window's own handler, done
          ' on the next tick -- see `qt_data_rebuild_later`.
          data_pending: nothing,
          ' A tier's answer for the next dialog (a path, or "" to cancel) and
          ' what that dialog said it was -- `qtview_open` answers the chooser.
          answer: "", dialog_seen: nothing,
          ' An AI session's change waiting for the person's answer
          ' ({ sid, c, text }), and the window asking it -- `qt_ai_ask`.
          ai_ask: nothing, aiaskwin: nothing,
          ' Wheel turn not yet spent as a zoom step -- see `on_qt_editor_wheel`.
          wheel_acc: 0,
          ' Ticks left before the console's first-layout height cap comes off
          ' (0 = no cap): about a second, so Qt has laid the window out with it.
          console_capped: 0,
          ' The scripted provider's round counter, for the `assistant` mode.
          agent_round: 0,
          ' The New Project window, which is a SECOND ordinary window rather
          ' than a modal one -- see `studio_shell_qt.new_project_window`.
          npwin: nothing,
          ' Whether a run is in flight. The GTK shell lets its timer remove
          ' itself by returning `active`; a `timer.every` keeps ticking, so the
          ' flag is what stops the poller doing work between runs.
          polling: false,
          ' THE BUFFER SYNC IS EVENT-DRIVEN (2026-12-01): an editor's `changed`
          ' raises this flag, and the poller reads the text only then -- an
          ' idle window costs nothing at any file size. `sync_tick` counts
          ' ticks to the safety-net read; `buffer_reads` counts reads, for the
          ' tier that asserts an idle window does none.
          buffer_dirty: true, sync_tick: 0, buffer_reads: 0,
          mirrors: {}, edit_applies: 0, edit_misses: [],
          ' The MCP session's plan while `./studio mcp` serves -- see
          ' `qt_mcp_line`; `nothing` in every other mode.
          mcp: nothing }
    ' AI SESSIONS, through `./studio bridge` (studio_bridge): watched as soon
    ' as G exists, BEFORE anything can listen -- a listener made with no
    ' watcher is a waited one, and the connections it takes never arrive as
    ' events (measured: a bridge connected and waited for an answer forever).
    watch(net.events)
        while count(net.events) > 0
            e = take_first(net.events)
            z = qt_ai_event(e)
        end while
    end watch

    ' SHOOT: the script is read and CHECKED before the window exists, because
    ' its first step can say what the window is -- size, theme, text size,
    ' invisible characters -- and an editor's theme is construction-only. A
    ' script that will not run is refused here, whole, with its line numbers,
    ' and nothing is opened (see `studio_shots`).
    ' WHAT THIS BACKEND CAN DO, asked once (gBASIC 0.12.0's `ui.can`) and
    ' carried on the app, so the shell decides by it without calling `ui.`
    ' (`studio_ui.ui_can`). Qt has every group; a smaller backend -- or Qt with
    ' groups withheld by GBASIC_UI_WITHHOLD -- gets a plain editor, file icons,
    ' results kept in their panes, and no figures (docs/whisker_readiness.md).
    G.app["ui_can"] = { highlighting: ui.can("highlighting"), notebook: ui.can("notebook"),
                        icons: ui.can("icons"), figures: ui.can("figures") }
    shot_plan = nothing
    ' A FIGURE IS A CAPTURE, so a backend that draws none is told before the
    ' script is read, the window built, or anything written.
    if mode = "shoot" and not studio_ui.ui_can(G.app, "figures") then
        print to error "shoot: the " + default(ui.backend(), "(no)") + " backend draws no figures here -- ui.can(\"figures\") is false"
        exit(2)
    end if
    if mode = "shoot" then
        shot_plan = qt_shot_load(args)
        if is_nothing(shot_plan) then
            exit(2)
        end if
        G.app = qt_shot_frame(G.app, shot_plan.frame)
    end if
    ' MCP in a FRESH home (the launcher's default) is built in a figure's
    ' default frame, clock pinned, so what the client sees is what the
    ' recorded script replays to. In a home somebody named, it is their window.
    if mode = "mcp" then
        if default(env("GBASIC_STUDIO_MCP_FRESH"), "") = "1" then
            G.app = qt_shot_frame(G.app, studio_shots.frame_of([]))
        end if
    end if

    ' THE PRINT EDITOR'S THEME, if this gBASIC can have it -- see
    ' `qt_print_theme_probe`. Only under `print`, which only a figure asks for.
    if studio_ui.theme_of(G.app) = "print" and studio_ui.ui_can(G.app, "highlighting") then
        G.app["qt_print_theme_ok"] = qt_print_theme_probe()
    end if

    ' EACH EDITOR'S HANDLERS, as data the renderer puts into every page --
    ' see `studio_view_qt.editor_handlers`. Before the window is built, so the
    ' editors open at launch carry them as well as every one built later.
    G.app["qt_blocks_ok"] = qt_blocks_probe()
    ' The Assistant page's buttons, put into the page whenever it is built.
    G.app["qt_assistant_handlers"] = [ { target: "asst_where", event: "pressed", handler: on_qt_ask },
                                       { target: "asst_send", event: "pressed", handler: on_qt_asst_send },
                                       { target: "asst_clear", event: "pressed", handler: on_qt_asst_clear },
                                       { target: "asst_stop", event: "pressed", handler: on_qt_asst_stop },
                                       { target: "asst_signin", event: "pressed", handler: on_qt_asst_signin },
                                       { target: "asst_log", event: "link", handler: on_qt_asst_link } ]
    ' The welcome page's buttons press what the menu items press.
    G.app["qt_welcome_handlers"] = [ { target: "welcome_new", event: "pressed", handler: on_qt_new_project },
                                     { target: "welcome_add", event: "pressed", handler: on_qt_open_folder },
                                     { target: "welcome_open", event: "pressed", handler: on_qt_add_file } ]
    ' The Workflow page's, likewise.
    G.app["qt_workflow_handlers"] = [ { target: "wf_pick", event: "changed", handler: on_qt_wf_pick },
                                      { target: "wf_continue", event: "pressed", handler: on_qt_wf_continue },
                                      { target: "wf_approve", event: "pressed", handler: on_qt_wf_approve },
                                      { target: "wf_next_round", event: "pressed", handler: on_qt_wf_next_round },
                                      { target: "wf_back", event: "pressed", handler: on_qt_wf_back } ]
    G.app["qt_editor_handlers"] = [ { event: "wheel", handler: on_qt_editor_wheel },
                                    { event: "gutter", handler: on_qt_editor_gutter },
                                    { event: "changed", handler: on_qt_editor_changed } ]
    if G.app.qt_blocks_ok then
        G.app["qt_editor_handlers"] = append(G.app.qt_editor_handlers, { event: "block", handler: on_qt_editor_block })
        ' A fetched table under its section asks for its cells (gBASIC
        ' 26d0ee26): these read the block's export, `studio_ui.table_block_asking`.
        G.app["qt_block_ask"] = { wide: qt_block_cell, tall: qt_block_cell_tall,
                                  tall_name: qt_block_row_name, tall_align: qt_block_row_align }
        ' Hovering is the notebook group's too (gBASIC 8b618550).
        G.app["qt_editor_handlers"] = append(G.app.qt_editor_handlers, { event: "hover", handler: on_qt_editor_hover })
    end if
    win = qt_wire(studio_view_qt.with_editor_handlers(G.app, studio_shell_qt.window_for(G.app)))
    ' REFUSED BEFORE OPENED, always. `qt.open` validates too, but a validator
    ' nobody is obliged to call is necessary and not sufficient -- and a raise
    ' out of `qt.check` names the part and the path, where a half-built window
    ' names whatever Qt tripped over first.
    ' A WINDOW THAT WILL NOT VALIDATE SAYS WHY AND EXITS CLEANLY.
    '
    ' `qt.check` RAISES rather than answering, which made it a test gate --
    ' and a raise IS catchable (`on error goto next`, frame-scoped; CLAUDE.md
    ' used to say otherwise in five places and it is measured false). Caught, it
    ' is a runtime guard as well: a malformed record names the part and the path
    ' it is at, which is worth printing at a user where a runtime error dump is
    ' not. `qt.open` validates too, so this is the message and not the
    ' protection.
    '
    ' NOTHING ELSE ON THIS PATH CATCHES. A `qt.read` of a part that is not there
    ' is a bug in the record, and catching one is how a window renders half of
    ' itself and says nothing.
    on error goto next
    ok = ui.check(win)
    if error then
        print to error "gBASIC Studio: this window will not build — " + error.message
        return nothing
    end if
    on error stop
    ' THE BROWSER'S SUBJECT HAS TO BE IN THIS FRAME BEFORE THE OPEN, not after
    ' it: `qt.open` binds a `table to show` by reading the named variable out of
    ' the frame that calls it, and refuses the whole window when it is not
    ' there. Found by running it -- the refusal says so in as many words, which
    ' is the difference between a minute and an afternoon.
    nav = studio_ui.nav_rows(G.app)
    ' THE BRANCH PANE'S SUBJECT, bound at open for the same reason `nav` is:
    ' `qt.open` reads a `table to show` out of the frame that calls it and
    ' refuses the whole window when the variable is not there.
    branches = []
    for each br in studio_ui.branch_rows(G.app).rows
        branches = append(branches, { line: studio_ui.branch_line(br) })
    end for
    finds = studio_shell_qt.find_subject(G.app)
    ' THEMED BEFORE IT OPENS. `qt.theme` needs no display and is remembered
    ' until there is a QApplication to put it on, which is upstream's stated
    ' reason for that design: refusing until a window existed would make the
    ' first window appear unthemed and then change under the user.
    themed = qt_apply_theme(G.app)
    z = ui.open(win)
    G.win = win
    ' The desktop's text size, before Studio sets one: the base the window
    ' text setting multiplies. Then the theme again, with the size, when the
    ' setting is not 100% -- before the loop, so nothing is drawn twice.
    G.app["qt_ui_base"] = ui.read(win, studio_shell_qt.window_name(), "font_size")
    if studio_ui.window_zoom(G.app) != studio_ui.default_zoom() then
        themed = qt_apply_theme(G.app)
    end if

    ' THE FIRST PAINT AND EVERY LATER ONE ARE THE SAME CODE. The record carries
    ' shape and no state, so the window opens empty and one render fills it --
    ' a separate initial-population path is how a view starts disagreeing with
    ' its refresh.
    G.app = studio_view_qt.render(win, G.app, "")
    ' The chrome, once. Not in the record because the browser spends its one
    ' slot on being named with a subject, and not per render because none of it
    ' changes while Studio runs.
    dressed = studio_view_qt.dress(win, G.app)
    barred = qt_apply_toolbar(G.app)

    ' THE LAYOUT THE USER LAST LEFT, restored whole.
    '
    ' This replaces the three divider numbers the GTK shell stores, and it is a
    ' strictly larger thing: `QMainWindow` saves which dock is at which edge,
    ' which are tabbed together, which are closed or floating, and every size.
    ' A `Gtk.Paned` could offer one number per divider and nothing about
    ' arrangement, which is why dragging a dock somewhere useful was never
    ' something Studio could remember.
    '
    ' A BLOB IT DOES NOT RECOGNISE IS REPORTED, NOT RAISED -- `qt.restore_layout`
    ' answers false, which is exactly what a launch meets after the window's
    ' own declaration changed. Losing a saved arrangement is not worth stopping
    ' a program for, so this is noted on stderr and nothing else.
    saved_layout = studio_model.qt_layout_of(G.app.model.session)
    restored = false
    if saved_layout != "" then
        took = ui.restore_layout(win, saved_layout)
        if not took then
            print to error "Studio (Qt): the saved window layout was not recognised — starting from the declaration"
        end if
        restored = took
    end if
    ' A FIRST LOOK WORTH HAVING, only when there is no arrangement of the
    ' user's to honour -- found by looking at the window (CLAUDE.md, "Seeing
    ' the window").
    if not restored then
        z = qt_first_layout(win)
    end if
    ' THE WORKSPACE IN FRONT GETS ITS OWN PANE SIZES -- now, and once more on
    ' the poller's first tick, in case Qt applies the restored arrangement's
    ' sizes after this (it sets dock sizes on a later pass of the loop).
    if G.app.model.workspace != nothing then
        z = qt_panes_apply(G.app.model.workspace.panes)
        G.panes_at_launch = G.app.model.workspace.panes
    end if

    bo = false
    if mode = "branch" then
        bo = true
    end if
    if mode = "overlay" then
        bo = true
    end if
    if bo then
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "branchy.bas"))
        G.app = ro.app
        G.app.clock_fixed = 1000
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
    end if

    if mode = "branch" then
        ' BRANCHES AND BIND, pressed for real: the GTK `ui_gui_branch` script.
        ' The rows are read off the WIDGET -- the selection mark is part of
        ' `studio_ui.branch_line` -- so a pane that drew the wrong rows fails.
        bl = studio_shell_qt.part_branches()
        print "rows as drawn:"
        print qt_indent(join(qt_branch_cells(win), chr(10)))
        print "typing a name and clicking +"
        z = ui.write(win, studio_shell_qt.part_name_field(), "Low")
        z = ui.select(win, bl, count(qt_branch_cells(win)) - 1)
        print "action=" + G.last_action + " status=" + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  " + ui.read(win, "run_branch", "text")
        print "binding a value onto it"
        z = ui.write(win, studio_shell_qt.part_name_field(), "threshold = 0.25")
        z = ui.invoke(win, "bind_btn", "press")
        print "action=" + G.last_action + " status=" + ui.read(win, studio_shell_qt.part_status(), "text")
        print "rows now:"
        print qt_indent(join(qt_branch_cells(win), chr(10)))
        print "clicking Baseline"
        z = ui.select(win, bl, 0)
        print "action=" + G.last_action + " status=" + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  " + ui.read(win, "run_branch", "text")
        return nothing
    end if

    if mode = "overlay" then
        ' THE OVERLAY STRIP, pressed for real: the GTK `ui_gui_overlay` script.
        ' The claim worth the most is the last pair -- the SOURCE editor shows
        ' the file while the branch runs the overlay, and shows the overlay
        ' only once it is promoted, as an unsaved edit.
        ed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        print "an overlay needs a branch: the baseline is the file"
        z = ui.invoke(win, "ov_edit", "press")
        print "  action=" + G.last_action + " — " + G.last_detail
        print "  the overlay editor is hidden=" + string(not ui.read(win, "ov_editor", "visible"))
        print "making a branch, then overlaying the section below it"
        z = ui.write(win, studio_shell_qt.part_name_field(), "Robust")
        z = ui.select(win, studio_shell_qt.part_branches(), count(qt_branch_cells(win)) - 1)
        print "  action=" + G.last_action
        z = ui.set(win, ed, "caret", { line: 3, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "ov_edit", "press")
        print "  action=" + G.last_action + " on " + G.last_detail
        print "the overlay editor opened, visible=" + string(ui.read(win, "ov_editor", "visible")) + ", with the canonical text:"
        print qt_bar(ui.read(win, "ov_editor", "text"))
        print "typing into it, for real"
        z = ui.write(win, "ov_editor", "function score(t)" + chr(10) + "  return t * 1000" + chr(10) + "end function")
        z = ui.invoke(win, "ov_save", "press")
        print "  action=" + G.last_action
        print "the selector marks it experimental:"
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = qt_redraw()
        print qt_indent(join(qt_branch_cells(win), chr(10)))
        print "comparing"
        z = ui.invoke(win, "ov_compare", "press")
        print qt_bar(ui.read(win, "ov_diff", "text"))
        print "running the branch"
        z = ui.set(win, ed, "caret", { line: 7, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        print "  target=<" + ui.read(win, "target_body", "text") + ">"
        print "the source editor still shows the FILE:"
        print qt_bar(ui.read(win, ed, "text"))
        print "promoting"
        z = ui.invoke(win, "ov_promote", "press")
        print "  action=" + G.last_action + " — " + G.last_detail
        print "and NOW the source editor shows it, as an unsaved edit:"
        print qt_bar(ui.read(win, ed, "text"))
        print "  the title says unsaved=" + string(starts_with(ui.read(win, studio_shell_qt.window_name(), "title"), "* "))
        print "  promoting consumed the overlay, so its editor is hidden=" + string(not ui.read(win, "ov_editor", "visible"))
        ' DISCARD acts on the section UNDER THE CARET, so the caret goes back
        ' into score() and a fresh overlay is begun there to throw away.
        print "a fresh overlay on score(), then Discard"
        z = ui.set(win, ed, "caret", { line: 3, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "ov_edit", "press")
        print "  action=" + G.last_action + ", visible=" + string(ui.read(win, "ov_editor", "visible"))
        z = ui.invoke(win, "ov_discard", "press")
        print "  action=" + G.last_action + ", hidden=" + string(not ui.read(win, "ov_editor", "visible"))
        return nothing
    end if

    if mode = "schema" then
        ' SCHEMA…, pressed for real: the GTK `ui_gui_schema` script against the
        ' same SQLite fixture -- two tables and a view, read through the
        ' catalog, picked, and inserted as a select naming every column.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "work.sql"))
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "opening the .sql file"
        print "Schema is visible on a .sql document=" + string(ui.read(win, "schema_btn", "visible"))
        print "clicking Schema…"
        z = ui.invoke(win, "schema_btn", "press")
        sw = G.schemawin
        print "the window is open=" + string(ui.is_open(sw))
        print "found " + string(count(G.schema_tables)) + " table(s)/view(s)"
        for each t in G.schema_tables
            print "  " + studio_schema.table_label(t)
        end for
        print "-- the first one, which opened with it --"
        print "asked: " + ui.read(sw, "sc_asked", "text")
        print qt_indent(ui.read(sw, "sc_cols", "text"))
        print "picking the third"
        z = ui.write(sw, "sc_pick", studio_schema.table_label(G.schema_tables[2]))
        print "now showing " + ui.read(sw, "sc_pick")
        print "asked: " + ui.read(sw, "sc_asked", "text")
        print qt_indent(ui.read(sw, "sc_cols", "text"))
        print "back to the first, and inserting a select"
        z = ui.write(sw, "sc_pick", studio_schema.table_label(G.schema_tables[0]))
        z = ui.invoke(sw, "sc_insert", "press")
        print "action=" + G.last_action + " status=" + ui.read(win, studio_shell_qt.part_status(), "text")
        print "the window closed=" + string(not ui.is_open(sw))
        print "-- the document now --"
        print ui.read(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id), "text")
        print "-- and the strip names what was written --"
        print ui.read(win, "run_section", "text")
        return nothing
    end if

    if mode = "snippet" then
        ' INSERT SQL…, pressed for real: the GTK `ui_gui_snippet` script, step
        ' for step, against the same fixture. Needs no database -- nothing is
        ' run, which is the design showing through the test.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "work.sql"))
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "opening the .sql file"
        print "Insert SQL is visible on a .sql document=" + string(ui.read(win, "snippet_btn", "visible"))
        print "Run All is too=" + string(ui.read(win, "run_all_btn", "visible"))
        print "clicking Insert SQL…"
        z = ui.invoke(win, "snippet_btn", "press")
        sw = G.snipwin
        print "the window is open=" + string(ui.is_open(sw))
        print "offered " + string(count(G.snip_rows)) + " snippet(s) for this connection"
        print "the first is " + ui.read(sw, "sn_pick")
        print "description: " + ui.read(sw, "sn_desc", "text")
        print "fields shown: " + join(qt_snip_shown(), ", ")
        print "pressing Insert with a required field empty"
        z = ui.invoke(sw, "sn_insert", "press")
        print "note: " + ui.read(sw, "sn_note", "text")
        print "the window stayed open=" + string(ui.is_open(sw))
        print "picking the third snippet instead"
        z = ui.write(sw, "sn_pick", G.snip_rows[2].name)
        print "now offering " + ui.read(sw, "sn_pick")
        print "fields shown: " + join(qt_snip_shown(), ", ")
        print "back to the first, and filling it in"
        z = ui.write(sw, "sn_pick", G.snip_rows[0].name)
        for each f in studio_shell_qt.snippet_fields(G.snip_rows)
            if f.row = 0 then
                if f.name = "role" then
                    z = ui.write(sw, f.part, "reporting")
                end if
                if f.name = "password" then
                    z = ui.write(sw, f.part, "hunter2")
                end if
            end if
        end for
        z = ui.invoke(sw, "sn_insert", "press")
        print "action=" + G.last_action + " status=" + ui.read(win, studio_shell_qt.part_status(), "text")
        print "the window closed=" + string(not ui.is_open(sw))
        print "-- the document now --"
        print ui.read(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id), "text")
        print "-- and the strip names the statement just written --"
        print ui.read(win, "run_section", "text")
        ' THE INSERT WAS ONE UNDOABLE EDIT (`ui.replace_text`), so the
        ' editor's own undo takes the statement back out.
        sed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        z = ui.invoke(win, sed, "undo")
        G.app = qt_sync_buffer(G.app)
        print "-- Ctrl+Z (the editor's undo) --"
        print ui.read(win, sed, "text")
        return nothing
    end if

    if mode = "assistant" then
        ' THE ASSISTANT AND ITS TEACHING, pressed for real (STU-6, STU-10).
        ' Run with no provider key in the environment and no secret-store key,
        ' so "not configured" is deterministic; then a scripted transport.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "main.bas"))
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        ' THE ASSISTANT IS A CENTRE TAB (2026-12-06), one conversation per
        ' workspace. The backend is the stub (GBASIC_STUDIO_ASSISTANT_CHILD),
        ' held until the tier releases it, so a reply is pending for exactly
        ' as long as the tier says.
        gate = env("GBASIC_STUDIO_STUB_GATE")
        persist.ensure_dir(gate)
        G.app.clock_fixed = 1000
        wf{file} = args[2] + "/WHERE.txt"
        write(wf, "alpha" + chr(10))
        print "-- Assistant > Open Assistant --"
        z = ui.invoke(win, qt_item("open-assistant"), "press")
        print "  tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs())) + ", in front: " + string(ui.read(win, studio_shell_qt.part_tabs(), "index"))
        print "  " + replace(ui.read(win, "asst_log", "text"), args[2], "<proj>")
        print "  " + ui.read(win, "asst_tray_head", "text")
        print "-- Where was I?, with no key anywhere: Studio's note goes into the conversation --"
        z = ui.invoke(win, "asst_where", "press")
        print qt_bar(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"))
        print "-- every read tool the assistant is offered has a callable --"
        print "  read tools " + string(qt_read_tool_count()) + ", wrapped " + string(count(qt_agent_tools()))
        print "-- Where was I?, against a scripted provider that calls git_status first --"
        G.agent_round = 0
        h = llm.with_transport(llm.anthropic("claude-sonnet-4-6", "sk-offline"), qt_scripted_reply)
        G.app["agent_handle"] = h
        z = ui.invoke(win, "asst_where", "press")
        print "  rounds: " + string(G.agent_round)
        print qt_bar(qt_tail(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), 3))
        print "-- Where was I?, against a provider that refuses the request (HTTP 400): Studio stays open --"
        G.app["agent_handle"] = llm.with_transport(llm.anthropic("claude-sonnet-4-6", "sk-offline"), qt_refusing_reply)
        z = ui.invoke(win, "asst_where", "press")
        print "  the window is still open: " + string(ui.is_open(win))
        print qt_bar(qt_tail(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), 1))
        print "-- Where was I?, with Claude Code chosen: a message to the CLI, not the provider --"
        z = ui.invoke(win, qt_item("backend-claude"), "press")
        z = ui.invoke(win, "asst_where", "press")
        print "  " + G.last_action + "; waiting: " + string(count(studio_assistant.pending(G.app, "")))
        z = ui.invoke(win, "asst_stop", "press")
        deadline = monotonic() + 20
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        print qt_bar(qt_tail(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), 3))
        ' SIGNED OUT: the reply says what to do, and Sign In… opens a
        ' terminal running it (a stand-in that records what it was asked).
        print "-- Claude Code says it is signed out: Sign In… --"
        print "  Sign In shown before: " + string(ui.read(win, "asst_signin", "visible"))
        z = ui.write(win, "asst_input", "pretend you are signed out")
        z = ui.invoke(win, "asst_send", "press")
        gate = default(env("GBASIC_STUDIO_STUB_GATE"), "")
        deadline = monotonic() + 30
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            for each pr in studio_assistant.pending(G.app, "")
                if default(pr["session"], "") != "" then
                    rf{file} = gate + "/release-" + pr.session
                    if not exists(rf) then
                        write(rf, "go")
                    end if
                end if
            end for
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        print "  Sign In shown after: " + string(ui.read(win, "asst_signin", "visible")) + ", [" + ui.read(win, "asst_signin", "text") + "]"
        z = ui.invoke(win, "asst_signin", "press")
        print "  " + studio_ui.action_notice(G.last_action, G.last_detail)
        tf{file} = gate + "/terminal-args"
        deadline = monotonic() + 10
        while not exists(tf) and monotonic() < deadline
            sleep(0.05)
        end while
        if exists(tf) then
            print "  the terminal ran: " + replace(replace(trim(read(tf)), env("GBASIC_STUDIO_CLAUDE"), "<claude>"), chr(10), " | ")
        end if
        z = ui.invoke(win, qt_item("backend-provider"), "press")

        ' SHIFT+ENTER IN THE COMPOSER is a line break, as in a chat, though
        ' it is Run Section and Go to the Next everywhere else in the window.
        print "-- Shift+Enter in the composer --"
        z = ui.write(win, "asst_input", "first line")
        z = ui.set(win, "asst_input", "caret", { line: 1, column: 11 })
        G.last_action = "(nothing)"
        took = ui.key(win, "asst_input", "Shift+Return")
        z = ui.key(win, "asst_input", "x")
        print "  took=" + string(took) + ", the composer [" + replace(ui.read(win, "asst_input", "text"), chr(10), "\\n") + "], nothing run: " + G.last_action
        print "-- Assistant > Time Limit for a Run…, the box answered --"
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        G.answer = "20"
        z = ui.invoke(win, qt_item("run-limit"), "press")
        x = timer.stop(answering)
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "-- a message from the composer, its reply held --"
        z = ui.write(win, "asst_input", "hello from the window")
        z = ui.invoke(win, "asst_send", "press")
        sent = G.last_detail
        print "  " + G.last_action + ", the composer is now [" + ui.read(win, "asst_input", "text") + "]"
        print "  " + ui.read(win, "asst_state", "text")
        print "  working: the busy bar shown " + string(ui.read(win, "asst_busy", "visible")) + ", the clock [" + replace(replace(ui.read(win, "asst_clock", "text"), "0:00 of", "m:ss of"), "0:01 of", "m:ss of") + "]"
        print "-- Assistant > Show What Was Sent… --"
        z = ui.invoke(win, qt_item("show-sent"), "press")
        print "  open: " + string(ui.is_open(G.sentwin)) + ", message: " + ui.read(G.sentwin, "sent_pick")
        hl = split(ui.read(G.sentwin, "sent_head", "text"), chr(10))
        ' The size counts the project's path, which is the machine's.
        szl = hl[1]
        sz = match(szl, "^Size: [0-9]+ bytes")
        if not is_unknown(sz) then
            szl = replace(szl, sz.text, "Size: N bytes")
        end if
        print "  " + replace(hl[0], args[2], "<proj>") + " | " + szl + " | " + hl[2]
        tl = split(trim(ui.read(G.sentwin, "sent_text", "text")), chr(10))
        print "  the text sent, its last line: " + tl[count(tl) - 1]
        z = ui.invoke(G.sentwin, "sent_close", "press")
        print "  closed: " + string(not ui.is_open(G.sentwin))
        print "-- New Workspace while it waits; its own composer --"
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        G.answer = "Second"
        z = ui.invoke(win, qt_item("new-workspace"), "press")
        x = timer.stop(answering)
        z = ui.invoke(win, qt_item("open-assistant"), "press")
        print "  in front: " + G.app.model.workspace.name + ", its conversation: " + replace(ui.read(win, "asst_log", "text"), args[2], "<proj>")
        z = ui.write(win, "asst_input", "typed in Second, not sent")
        z = ui.write(win, studio_shell_qt.part_ws_pick(), "workspace")
        print "  back in the first: the composer [" + ui.read(win, "asst_input", "text") + "], " + ui.read(win, "asst_state", "text")
        z = ui.write(win, studio_shell_qt.part_ws_pick(), "Second")
        print "  in Second again: the composer [" + ui.read(win, "asst_input", "text") + "]"
        print "-- the reply released, with Second in front --"
        g{file} = gate + "/release-" + sent
        write(g, "go")
        deadline = monotonic() + 30
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        print "  " + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  Second's conversation is untouched: " + replace(ui.read(win, "asst_log", "text"), args[2], "<proj>")
        z = ui.write(win, studio_shell_qt.part_ws_pick(), "workspace")
        print qt_bar(qt_tail(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), 4))

        print "-- Attach to Assistant: the active file, then the section's result --"
        z = ui.invoke(win, qt_item("attach-active"), "press")
        print "  " + G.last_action + ", in front: " + string(ui.read(win, studio_shell_qt.part_tabs(), "index"))
        print "  " + ui.read(win, "asst_tray_head", "text")
        print qt_bar(replace(ui.read(win, "asst_tray", "text"), args[2], "<proj>"))
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        z = ui.invoke(win, qt_item("attach-result"), "press")
        print "  " + G.last_action + " -- " + replace(studio_ui.action_notice(G.last_action, G.last_detail), args[2], "<proj>")
        print qt_bar(replace(qt_tail(ui.read(win, "asst_tray", "text"), 4), args[2], "<proj>"))
        print "-- Clear Attachments, then README.md from its row's menu --"
        z = ui.invoke(win, "asst_clear", "press")
        print "  " + G.last_action + ", the tray shown: " + string(ui.read(win, "asst_tray", "visible"))
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "README.md"))
        z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
        z = ui.invoke(win, qt_ctx("attach"), "press")
        print qt_bar(replace(ui.read(win, "asst_tray", "text"), args[2], "<proj>"))
        print "-- sent with it: the transcript names the attachment --"
        z = ui.write(win, "asst_input", "what is this file?")
        z = ui.invoke(win, "asst_send", "press")
        g{file} = gate + "/release-" + G.last_detail
        write(g, "go")
        deadline = monotonic() + 30
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        print qt_bar(replace(qt_tail(ui.read(win, "asst_log", "text"), 5), args[2], "<proj>"))
        print "  the tray is empty again: " + string(not ui.read(win, "asst_tray", "visible"))

        print "-- Stop: shown only while this workspace waits, and pressed --"
        print "  shown with nothing waiting: " + string(ui.read(win, "asst_stop", "visible"))
        z = ui.write(win, "asst_input", "a question to stop")
        z = ui.invoke(win, "asst_send", "press")
        print "  shown while it waits: " + string(ui.read(win, "asst_stop", "visible"))
        z = ui.invoke(win, "asst_stop", "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        deadline = monotonic() + 20
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        z = qt_redraw()
        print "  shown afterwards: " + string(ui.read(win, "asst_stop", "visible"))
        print qt_bar(qt_tail(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), 2))

        print "-- the transcript is Markdown, shown rendered, and keeps the reader's place --"
        shown = ui.read(win, "asst_log", "shown_text")
        print "  written with **: " + string(contains(replace(ui.read(win, "asst_log", "text"), args[2], "<proj>"), "**")) + "; shown with **: " + string(contains(shown, "**"))
        ws_id = G.app.model.workspace.id
        for i = 1 to 12
            G.app = studio_assistant.add_local(G.app, ws_id, "question " + string(i), "an answer with `code` and **bold**, number " + string(i), true)
        end for
        G.app = studio_view_qt.render_assistant(win, G.app)
        z = qt_log_settle(win)
        print "  a long conversation, the reader at the end: " + string(qt_log_at_end(win))
        z = ui.scroll_to(win, "asst_log", 0)
        G.app = studio_assistant.add_local(G.app, ws_id, "one more", "and its answer", true)
        G.app = studio_view_qt.render_assistant(win, G.app)
        z = qt_log_settle(win)
        print "  scrolled to the top, a message arrives: still at the top: " + string(ui.scrolled(win, "asst_log") = 0)
        z = ui.scroll_to(win, "asst_log", 1000000000)
        G.app = studio_assistant.add_local(G.app, ws_id, "and another", "with its answer", true)
        G.app = studio_view_qt.render_assistant(win, G.app)
        z = qt_log_settle(win)
        print "  at the end, a message arrives: follows it: " + string(qt_log_at_end(win))

        print "-- every name the agent may point at resolves in THIS window --"
        missing = []
        for each nm in studio_teaching.names()
            if studio_shell_qt.teach_target(G.app, nm).part = "" then
                missing = append(missing, nm)
            end if
        end for
        print "  unresolved: " + string(count(missing)) + " " + join(missing, ", ")
        print "  the registry and teachable() agree: " + string(join(studio_teaching.names(), ",") = join(studio_shell_qt.teachable(), ","))
        print "pointing at the Run button"
        z = qt_point("run_button", "highlight", "")
        print "  its emphasis: " + ui.read(win, "run_btn", "emphasis")
        print "pulsing the name field (the Run button's highlight comes off)"
        z = qt_point("name_field", "pulse", "")
        print "  run button emphasis: " + ui.read(win, "run_btn", "emphasis")
        print "  name field emphasis: " + ui.read(win, studio_shell_qt.part_name_field(), "emphasis")
        G.app = qt_expire_pulse(G.app, monotonic() + 60)
        print "  and the pulse took itself off: " + string(ui.read(win, studio_shell_qt.part_name_field(), "emphasis") = "none")
        print "revealing the Section pane raises its dock"
        z = qt_point("results", "reveal", "")
        print "  action=" + G.last_action + " — " + G.last_detail
        ed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        print "annotating line 1 of the editor"
        z = qt_point("editor", "annotate", "1")
        print "  note marks: " + string(ui.marks(win, ed, "note"))
        print "pointing somewhere else takes the notes away"
        z = qt_point("branches", "highlight", "")
        print "  note marks: " + string(ui.marks(win, ed, "note"))
        print "pointing at something that is not there"
        z = qt_point("run_panel", "highlight", "")
        print "  action=" + G.last_action + " — " + G.last_detail
        ' The Assistant's sends started the listener; a live socket would keep
        ' the process waiting after the mode returns.
        z = qt_ai_stop()
        return nothing
    end if

    ' BRIDGEDEMO: the open window the bridge tier's clients connect to.
    ' Workspace A holds alpha (a.bas open), B holds beta (b.bas open), A in
    ' front, Let AI Sessions Connect turned on by its menu item -- then the
    ' ORDINARY event loop, as a person's window runs. The test drives it
    ' through files in <home>/control (`qt_control_tick`): switch the visible
    ' workspace through the picker, turn the setting off, close the window.
    '   app/studio.bas bridgedemo <home> <alpha> <beta>
    if mode = "panes" then
        ' PANE SIZES PER WORKSPACE, run TWICE over one home by the tier: the
        ' first launch gives A and B visibly different sizes and switches
        ' between them; the second, a relaunch, finds each where it was.
        pick = studio_shell_qt.part_ws_pick()
        if count(studio.workspace_list(G.app)) < 2 then
            print "-- first launch"
            a = studio_ui.adopt_folder(G.app, args[2])
            G.app = a.app
            r = studio_ui.rename_workspace(G.app, "A")
            G.app = r.app
            r = studio_ui.new_workspace(G.app, "B")
            G.app = r.app
            a = studio_ui.adopt_folder(G.app, args[3])
            G.app = a.app
            G.app = studio.switch_workspace(G.app, "ws-1")
            z = qt_redraw()
            ' Sizes set as dragging a divider would leave them.
            z = qt_panes_apply({ files: 380, side: 300, console: 300 })
            print "  A, as set:  " + qt_panes_text()
            z = ui.write(win, pick, "B")
            print "  B, before:  " + qt_panes_text() + "  (a workspace never left takes what is on screen)"
            z = qt_panes_apply({ files: 200, side: 440, console: 180 })
            print "  B, as set:  " + qt_panes_text()
            for each name in ["A", "B", "A"]
                z = ui.write(win, pick, name)
                print "  " + name + ", shown:    " + qt_panes_text()
            end for
        else
            print "-- relaunched, " + G.app.model.workspace.name + " in front"
            print "  " + G.app.model.workspace.name + ", shown:    " + qt_panes_text()
            for each name in ["B", "A"]
                z = ui.write(win, pick, name)
                print "  " + name + ", shown:    " + qt_panes_text()
            end for
        end if
        z = ui.close(win)
        ' PERSISTED, as `reopen` is: the next launch is the claim.
        saved = studio.persist(G.app)
        return nothing
    end if

    if mode = "bridgedemo" then
        ' A relaunch over the same home finds A and B already there.
        if count(studio.workspace_list(G.app)) < 2 then
            a = studio_ui.adopt_folder(G.app, args[2])
            G.app = a.app
            o = studio.open_file(G.app, "", args[2] + "/a.bas")
            G.app = o.app
            r = studio_ui.rename_workspace(G.app, "A")
            G.app = r.app
            r = studio_ui.new_workspace(G.app, "B")
            G.app = r.app
            a = studio_ui.adopt_folder(G.app, args[3])
            G.app = a.app
            o = studio.open_file(G.app, "", args[3] + "/b.bas")
            G.app = o.app
        end if
        G.app = studio.switch_workspace(G.app, "ws-1")
        z = qt_redraw()
        if not studio_ui.ai_connect(G.app) then
            z = ui.invoke(win, qt_item("ai-connect"), "press")
        else
            z = qt_ai_start()
        end if
        ' `claude` as a fourth argument: the Assistant answers with Claude Code.
        if count(args) > 4 then
            if args[4] = "claude" then
                z = ui.invoke(win, qt_item("backend-claude"), "press")
            end if
            if args[4] = "codex" then
                z = ui.invoke(win, qt_item("backend-codex"), "press")
            end if
        end if
        G.control = G.app.paths.home + "/control"
        persist.ensure_dir(G.control)
        ' The window's key, so the tier can be the Assistant's own bridge.
        ky{file} = G.control + "/key"
        write(ky, G.app.bridge_key)
        rd{file} = G.control + "/ready"
        write(rd, G.last_action)
        G.polling = false
        print "bridgedemo: " + G.last_action + " " + G.last_detail
    end if

    ' SHOWCASE: a reproducible window to LOOK AT -- for a capture during
    ' development and for the book's screenshots. It opens the samples, opens
    ' one file, puts the caret on the first line starting with a given text,
    ' runs that section and waits for it, and can open the first table offer.
    ' Then it does NOT return: it falls through to the ordinary event loop, so
    ' the window is the real, interactive Studio in a known state.
    '   ./studio showcase <home> "" <file> [<line text>] [table|newproject|snippet|schema]
    if mode = "showcase" then
        ' A FIGURE IS DETERMINISTIC, so under GBASIC_STUDIO_SHOT the clock is
        ' pinned (2026-01-05 10:00 UTC) -- the Results pane prints a run's time,
        ' and a real one makes every retake a changed image. Only then: the
        ' interactive showcase shows the real time (a pinned one once put
        ' "1969-12-31" in a screenshot).
        shot = env("GBASIC_STUDIO_SHOT")
        if is_string(shot) then
            if shot != "" then
                G.app.clock_fixed = 1767607200
            end if
        end if
        z = ui.invoke(win, qt_item("open-samples"), "press")
        sfile = "01_sections.gbas"
        if count(args) > 3 then
            sfile = args[3]
        end if
        ed = qt_sample_open(sfile)
        if count(args) > 4 then
            if args[4] != "" then
                z = qt_sample_caret(ed, args[4])
                z = qt_sample_run()
            end if
        end if
        if count(args) > 5 then
            if args[5] = "table" then
                z = qt_open_table_block(win, "")
            end if
            if args[5] = "newproject" then
                z = ui.invoke(win, qt_item("new-project"), "press")
            end if
            if args[5] = "snippet" then
                z = ui.invoke(win, "snippet_btn", "press")
            end if
            if args[5] = "schema" then
                z = ui.invoke(win, "schema_btn", "press")
            end if
            ' The workspace picker with more workspaces than its list shows
            ' at once, opened -- the samples' workspace in front.
            if args[5] = "workspaces" then
                z = ui.write(win, studio_shell_qt.part_name_field(), "")
                i = 0
                while i < 40
                    z = ui.invoke(win, qt_item("new-workspace"), "press")
                    i = i + 1
                end while
                z = ui.write(win, studio_shell_qt.part_ws_pick(), studio_ui.workspace_names(G.app)[0])
                G.list_in = 16
            end if
        end if
        G.polling = false
        ' WITH GBASIC_STUDIO_SHOT=<dir>, the window is CAPTURED and closed
        ' rather than handed to a person (gBASIC cac666c, `qt.capture`): the
        ' whole window, and each pane on its own -- a book figure is a PANE,
        ' since a whole window shrunk to a 6-inch text block is unreadable.
        ' Works offscreen. A first rough cut of the book proposal's shot mode.
        if is_string(shot) then
            if shot != "" then
                z = qt_shoot(win, shot)
                ' Ended like every test mode, BEFORE the loop: a window closed
                ' and then handed to `ui.run()` left it waiting with nothing to
                ' wait for -- measured, a hang with the prints lost.
                z = ui.close(win)
                return nothing
            end if
        end if
    end if

    ' MCP: STANDARD INPUT IS AN EVENT SOURCE (gBASIC's `watch(stdin.lines)`),
    ' so each request is answered from inside `ui.run()` and the window keeps
    ' painting between them -- VISIBLE, if the platform is: a person can watch
    ' an assistant work. End of input, or a blank line, closes the windows, and
    ' `ui.run()` below returns. Falls through to the poller and the loop.
    if mode = "mcp" then
        G.polling = false
        G.mcp = qt_mcp_plan(qt_mcp_frame(G.app))
        watch requests(stdin.lines)
            while count(stdin.lines) > 0
                line = take_first(stdin.lines)
                if not qt_mcp_line(line) then
                    if ui.is_open(G.win) then
                        z = qt_shot_close()
                    end if
                end if
            end while
            if stdin.closed then
                if ui.is_open(G.win) then
                    z = qt_shot_close()
                end if
            end if
        end watch
    end if

    if mode = "shoot" then
        G.polling = false
        ok = qt_shot_run(shot_plan)
        z = qt_shot_close()
        if not ok then
            exit(1)
        end if
        return nothing
    end if

    if mode = "samples" then
        ' THE SAMPLES, WALKED: every sample's "Try this" steps, performed through
        ' the window. A sample whose steps do not do what it says teaches the
        ' wrong thing with Studio's authority, so the instructions are tested
        ' like code. Lines are found by their TEXT (`qt_line_of`), so rewording a
        ' sample's comments does not move what the tier checks.
        G.app.clock_fixed = 1000
        z = ui.invoke(win, qt_item("open-samples"), "press")
        print "Open Samples: " + G.last_action + ", on top: " + studio_docs.active_doc(G.app.dm).display_name
        print qt_indent(join(qt_nav_cells(win), chr(10)))

        print "== 01_sections.gbas"
        ed = qt_sample_open("01_sections.gbas")
        z = qt_sample_caret(ed, "greeting =")
        print "  " + ui.read(win, "run_section", "text")
        z = qt_sample_run()
        print "  target: <" + ui.read(win, "target_body", "text") + ">"
        z = qt_sample_caret(ed, "print shout")
        print "  " + ui.read(win, "run_section", "text")
        z = qt_sample_run()
        print "  prefix: <" + ui.read(win, "prefix_body", "text") + ">"
        print "  target: <" + ui.read(win, "target_body", "text") + ">"

        print "== 02_tables.gbas"
        ed = qt_sample_open("02_tables.gbas")
        z = qt_sample_caret(ed, "sales = []")
        z = qt_sample_run()
        print "  tables under the section: " + join(qt_table_blocks(win), " | ")
        z = qt_open_table_block(win, "sales")
        print "  " + ui.read(G.tablewin, "grid_caption", "text")
        print "  in the order the run made them: " + ui.cell(G.tablewin, studio_shell_qt.part_grid(), 0, "c3")
        z = ui.invoke(G.tablewin, studio_shell_qt.part_grid_fetch(), "press")
        went = qt_tables_wait()
        print "  Fetch all rows: " + went + " -- " + ui.read(G.tablewin, "grid_caption", "text")
        z = ui.close(G.tablewin)

        print "== 03_errors.gbas"
        ed = qt_sample_open("03_errors.gbas")
        z = qt_sample_caret(ed, "print describe")
        z = qt_sample_run()
        print "  " + ui.read(win, "err_head", "text") + ": " + studio_qt_first_line(ui.read(win, "err_body", "text"))
        print "  the failing line in the file: " + string(qt_line_of(ed, "print describe"))
        print "  step 3, the then deleted: a syntax error is marked before anything runs"
        z = ui.write(win, ed, replace(ui.read(win, ed, "text"), "count(list) > 2 then", "count(list) > 2"))
        G.app = qt_sync_buffer(G.app)
        z = qt_redraw()
        print "  marked: " + string(ui.marks(win, ed, "error")) + " (the if is line " + string(qt_line_of(ed, "    if count(list)")) + ")"
        z = qt_sample_caret(ed, "print describe")
        z = ui.invoke(win, "run_btn", "press")
        print "  Run Section: " + G.last_action + " -- " + ui.read(win, studio_shell_qt.part_status(), "text")

        print "== 04_records.gbas"
        ed = qt_sample_open("04_records.gbas")
        z = qt_sample_caret(ed, "book =")
        z = qt_sample_run()
        print qt_indent(ui.read(win, "results_body", "text"))

        print "== 05_branches.gbas"
        ed = qt_sample_open("05_branches.gbas")
        z = qt_sample_caret(ed, "print string(passing")
        z = qt_sample_run()
        print "  baseline: " + ui.read(win, "target_body", "text")
        z = ui.write(win, studio_shell_qt.part_name_field(), "Strict")
        z = ui.select(win, studio_shell_qt.part_branches(), count(qt_branch_cells(win)) - 1)
        print "  " + G.last_action + " -- " + ui.read(win, "run_branch", "text")
        z = ui.write(win, studio_shell_qt.part_name_field(), "threshold = 0.9")
        z = ui.invoke(win, "bind_btn", "press")
        print "  " + G.last_action + " " + G.last_detail
        z = qt_sample_caret(ed, "print string(passing")
        z = qt_sample_run()
        print "  on Strict: " + ui.read(win, "target_body", "text")
        z = ui.select(win, studio_shell_qt.part_branches(), 0)
        print "  " + G.last_action + ", and the file still says: " + string(contains(ui.read(win, ed, "text"), "threshold = 0.5"))

        print "== 06_overlays.gbas"
        ed = qt_sample_open("06_overlays.gbas")
        z = qt_sample_caret(ed, "multiplier = 2")
        z = ui.write(win, studio_shell_qt.part_name_field(), "Squared")
        z = ui.select(win, studio_shell_qt.part_branches(), count(qt_branch_cells(win)) - 1)
        print "  " + G.last_action
        z = qt_sample_caret(ed, "    return t * multiplier")
        z = ui.invoke(win, "ov_edit", "press")
        print "  " + G.last_action
        z = ui.write(win, "ov_editor", replace(ui.read(win, "ov_editor", "text"), "t * multiplier", "t * t"))
        z = ui.invoke(win, "ov_save", "press")
        print "  " + G.last_action
        z = qt_sample_caret(ed, "for each t")
        z = qt_sample_run()
        print "  on Squared: " + replace(ui.read(win, "target_body", "text"), chr(10), " / ")
        print "  the file still says t * multiplier: " + string(contains(ui.read(win, ed, "text"), "t * multiplier"))
        z = ui.invoke(win, "ov_compare", "press")
        print qt_indent(ui.read(win, "ov_diff", "text"))

        print "== 07_sql.sql"
        ed = qt_sample_open("07_sql.sql")
        z = ui.invoke(win, "run_all_btn", "press")
        G.polling = false
        went = qt_tables_wait()
        print "  Run All: " + went
        z = qt_sample_caret(ed, "select name")
        z = qt_sample_run()
        print "  tables under the select: " + join(qt_table_blocks(win), " | ")
        z = ui.invoke(win, "schema_btn", "press")
        names = []
        for each t in G.schema_tables
            names = append(names, studio_schema.table_label(t))
        end for
        print "  Schema… finds: " + join(names, ", ") + " -- asked: " + ui.read(G.schemawin, "sc_asked", "text")
        z = ui.close(G.schemawin)

        print "== 08_lesson.gbas"
        ed = qt_sample_open("08_lesson.gbas")
        z = ui.invoke(win, qt_item("check-lesson"), "press")
        print "  Check Lesson: " + studio_ui.action_notice(G.last_action, G.last_detail)
        z = qt_lesson_notes(ed)
        z = ui.invoke(win, qt_item("export-student"), "press")
        print "  Export Student Edition: " + studio_ui.action_notice(G.last_action, G.last_detail)
        sd = studio_docs.active_doc(G.app.dm)
        sed = studio_shell_qt.part_editor(sd.id)
        stext = ui.read(win, sed, "text")
        print "  the active tab: " + sd.display_name + "; a solution line in it: " + string(contains(stext, "total / count(xs)")) + "; a private check in it: " + string(contains(stext, "= mean(commute)"))
        z = ui.invoke(win, qt_item("check-lesson"), "press")
        print "  Check Lesson there: " + studio_ui.action_notice(G.last_action, G.last_detail)
        done = replace(stext, "function average(xs)" + chr(10) + "    return 0", "function average(xs)" + chr(10) + "    return sum(xs) / count(xs)")
        G.app = studio.edit_document(G.app, sd.id, done)
        z = qt_redraw()
        z = ui.invoke(win, qt_item("check-lesson"), "press")
        print "  average written, checked again: " + studio_ui.action_notice(G.last_action, G.last_detail)
        z = qt_lesson_notes(sed)
        return nothing
    end if

    if mode = "edit" then
        ' OPEN, SWITCH, TYPE, SAVE -- the retired `ui_gui` and the rest of
        ' `ui_gui_new`. Rows are opened through `studio_ui.activate_row`, the
        ' function the click handler calls, because nothing can synthesise a
        ' left-click on a tree row (CLAUDE.md, the `itemClicked` exception).
        ' Everything after that is the window: the TAB WIDGET's own
        ' currentChanged, the caption read back off the tab, the toolbar's Save.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "main.bas"))
        G.app = ro.app
        ro = studio_ui.activate_row(G.app, studio_ui.nav_rows(G.app), studio_qt_row_index(studio_ui.nav_rows(G.app), "dir", "src"))
        G.app = ro.app
        ro = studio_ui.activate_row(G.app, studio_ui.nav_rows(G.app), studio_qt_row_index(studio_ui.nav_rows(G.app), "file", "a.bas"))
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        bk = studio_shell_qt.part_tabs()
        print "-- two files open, the second on top --"
        print "  tabs: " + string(ui.tabs(win, bk)) + "  on top: " + string(ui.read(win, bk, "index"))
        print "switching to the first tab through the tab widget itself"
        z = ui.set(win, bk, "index", 0)
        print "  action=" + G.last_action + ", active: " + studio_docs.active_doc(G.app.dm).display_name
        print "typing into it"
        ed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        z = ui.write(win, ed, "print \"edited\"" + chr(10))
        G.app = qt_sync_buffer(G.app)
        print "  tabs: " + string(ui.tabs(win, bk))
        print "Save, from the toolbar"
        z = ui.invoke(win, studio_shell_qt.part_save(), "press")
        mf{file} = args[2] + "/main.bas"
        print "  action=" + G.last_action + ", tabs: " + string(ui.tabs(win, bk))
        print "  on disk: " + replace(read(mf), chr(10), "/")
        print "Reload"
        z = ui.invoke(win, qt_item("reload"), "press")
        print "  action=" + G.last_action + ", tabs: " + string(ui.tabs(win, bk))
        print "New Folder, with the field empty"
        z = ui.invoke(win, qt_item("new-folder"), "press")
        print "  action=" + G.last_action
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "each editor highlights as its OWN language"
        for each f in ["main.bas", "README.md"]
            rr = studio_ui.nav_rows(G.app)
            o = studio_ui.activate_row(G.app, rr, studio_qt_row_index(rr, "file", f))
            G.app = o.app
            z = qt_redraw()
            hl = ui.highlighting(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id))
            hname = "(plain)"
            if not is_unknown(hl) then
                hname = hl.language
            end if
            print "  " + f + ": " + hname
        end for
        ' A PLAIN FILE IN A DARK STUDIO: no highlighter, but the theme's own
        ' colours -- the same pair a highlighted editor gets, read back off Qt
        ' (`palette` is "text on background").
        z = ui.write(win, studio_shell_qt.part_name_field(), "notes.txt")
        z = ui.invoke(win, qt_item("new-file"), "press")
        plain = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        hl = ui.highlighting(win, plain)
        print "  notes.txt: " + string(is_unknown(hl)) + " (no highlighter)"
        z = qt_theme_to("dark")
        rr = studio_ui.nav_rows(G.app)
        o = studio_ui.activate_row(G.app, rr, studio_qt_row_index(rr, "file", "main.bas"))
        G.app = o.app
        z = qt_redraw()
        mc = ui.read(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id), "colors")
        mp = mc.fg + " on " + mc.base
        rr = studio_ui.nav_rows(G.app)
        o = studio_ui.activate_row(G.app, rr, studio_qt_row_index(rr, "file", "notes.txt"))
        G.app = o.app
        z = qt_redraw()
        tc = ui.read(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id), "colors")
        tp = tc.fg + " on " + tc.base
        print "  in Dark, main.bas is " + mp + "; notes.txt the same: " + string(mp = tp)
        return nothing
    end if

    if mode = "workflow" then
        ' THE WORKFLOW TAB in a real window (docs/workflow_engine.md): Workflow >
        ' New Workflow… with its name box answered, the agent's records and gate
        ' (through the same studio_ui calls the bridge makes), Needs You
        ' answered with the tab's own buttons -- sent back with a reason, then
        ' approved -- Continue handing the phase to the Assistant, a second
        ' workflow chosen in the picker, and the tab closed.
        a = studio_ui.adopt_folder(G.app, args[2])
        G.app = a.app
        z = qt_redraw()
        tabs = studio_shell_qt.part_tabs()
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        print "-- Workflow > New Workflow…, the name box answered --"
        G.answer = "Guess the Animal"
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("new-workflow"), "press")
        x = timer.stop(answering)
        print "  the box: " + default(G.dialog_seen["kind"], "?") + " -- " + default(G.dialog_seen["text"], "")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "  pages: " + string(ui.tabs(win, tabs)) + ", in front: " + string(ui.read(win, tabs, "index"))
        print qt_bar(qt_tail(ui.read(win, "wf_text", "text"), 4))
        print "  Needs You shown: " + string(ui.read(win, "wf_approve", "visible")) + ", Continue shown: " + string(ui.read(win, "wf_continue", "visible"))
        print qt_wf_next(win)
        print "-- the agent's records and gate request --"
        for each rec in [{ kind: "problem", text: "A game that learns animals" },
                         { kind: "objective", text: "A console game that guesses, learns and remembers" }]
            w = studio_ui.agent_workflow(G.app, "workflow_record", rec)
            G.app = w.app
        end for
        w = studio_ui.agent_workflow(G.app, "workflow_gate", { summary: "The problem and the scarecrow's objective." })
        G.app = w.app
        z = qt_redraw()
        print "  Needs You: " + ui.read(win, "wf_needs_head", "text") + " -- " + ui.read(win, "wf_summary", "text")
        print "  shown: approve " + string(ui.read(win, "wf_approve", "visible")) + ", send back " + string(ui.read(win, "wf_back", "visible")) + ", Continue " + string(ui.read(win, "wf_continue", "visible"))
        print qt_wf_next(win)
        print "-- Send Back with no reason, then with one --"
        z = ui.invoke(win, "wf_back", "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        z = ui.write(win, "wf_comment", "Name who it is for.")
        z = ui.invoke(win, "wf_back", "press")
        print "  " + G.last_action + ", the reason box: [" + ui.read(win, "wf_comment", "text") + "], Needs You shown: " + string(ui.read(win, "wf_approve", "visible"))
        print "  the tab says it: " + string(find(ui.read(win, "wf_text", "text"), "**Sent back:** Name who it is for.") != nothing)
        print "-- asked again, and Approved --"
        w = studio_ui.agent_workflow(G.app, "workflow_gate", { summary: "Named." })
        G.app = w.app
        z = qt_redraw()
        z = ui.invoke(win, "wf_approve", "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "  now: " + string(find(ui.read(win, "wf_text", "text"), "**Scarecrow -- now**") != nothing)
        print qt_wf_next(win)
        print "-- Continue with the Assistant --"
        z = ui.invoke(win, "wf_continue", "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "  in front: page " + string(ui.read(win, tabs, "index")) + " of " + string(ui.tabs(win, tabs))
        print "  the Assistant was given the phase: " + string(find(ui.read(win, "asst_log", "text"), "[Studio workflow wf-1: Guess the Animal") != nothing)
        print qt_wf_next(win)
        z = ui.invoke(win, "asst_stop", "press")
        deadline = monotonic() + 20
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        print "-- a second workflow, chosen in the picker --"
        pr = studio_ui.agent_act(G.app, "propose_workflow", { title: "Weather Logger" }, G.app.paths.home)
        G.app = pr.app
        z = ui.invoke(win, qt_item("open-workflow"), "press")
        print "  picker shown: " + string(ui.read(win, "wf_pick", "visible")) + ", on: " + ui.read(win, "wf_pick")
        z = ui.write(win, "wf_pick", "Weather Logger")
        print "  " + G.last_action + " -- the tab: " + qt_first_line(win, "wf_text")
        print "-- Continue with the Assistant tab CLOSED: it opens before the Workflow page --"
        z = ui.invoke(win, qt_item("close-assistant"), "press")
        z = ui.invoke(win, qt_item("open-workflow"), "press")
        z = ui.invoke(win, "wf_continue", "press")
        print "  " + G.last_action + ", redrawn: " + string(not G.redrawing) + ", pages: " + string(ui.tabs(win, tabs))
        z = ui.invoke(win, "asst_stop", "press")
        deadline = monotonic() + 20
        while count(studio_assistant.pending(G.app, "")) > 0 and monotonic() < deadline
            z = qt_assistant_tick()
            sleep(0.05)
        end while
        z = ui.invoke(win, qt_item("open-workflow"), "press")
        print "  the Workflow tab again: " + string(not G.redrawing) + ", picker on: " + ui.read(win, "wf_pick")
        print "-- a picker emptied under its signature (as a rebuilt page is): filled again --"
        z = ui.options(win, "wf_pick", [])
        r = studio_ui.workflow_pick(G.app, 0)
        G.app = r.app
        z = qt_redraw()
        print "  redrawn: " + string(not G.redrawing) + ", picker on: " + ui.read(win, "wf_pick") + ", status: " + ui.read(win, studio_shell_qt.part_status(), "text")
        print "-- closed and shown again before a redraw: the picker is a new one --"
        r = studio_ui.close_workflow(G.app)
        G.app = r.app
        r = studio_ui.open_workflow(G.app)
        G.app = r.app
        z = qt_redraw()
        print "  redrawn: " + string(not G.redrawing) + ", picker on: " + ui.read(win, "wf_pick")
        print "-- the last gate says it finishes; Finished offers the next round --"
        r = studio_ui.workflow_pick(G.app, 0)
        G.app = r.app
        for each rec in [{ kind: "artifact", text: "animals/main.bas" }, { kind: "check", text: "guesses a dog", status: "passed" },
                         { kind: "assumption", text: "yes/no questions" }]
            rec["workflow"] = "wf-1"
            w = studio_ui.agent_workflow(G.app, "workflow_record", rec)
            G.app = w.app
        end for
        w = studio_ui.agent_workflow(G.app, "workflow_gate", { workflow: "wf-1", summary: "Try it." })
        G.app = w.app
        z = qt_redraw()
        print "  Scarecrow's gate: the button reads " + ui.read(win, "wf_approve", "text")
        z = ui.invoke(win, "wf_approve", "press")
        for each rec in [{ kind: "requirement", text: "LIST shows what it knows" }, { kind: "backlog", text: "LIST command" }]
            rec["workflow"] = "wf-1"
            w = studio_ui.agent_workflow(G.app, "workflow_record", rec)
            G.app = w.app
        end for
        w = studio_ui.agent_workflow(G.app, "workflow_gate", { workflow: "wf-1", summary: "Drafted." })
        print "  Evaluation's gate with no feedback: " + w.text
        w = studio_ui.agent_workflow(G.app, "workflow_record", { workflow: "wf-1", kind: "feedback", text: "Matthew: wants a LIST command" })
        G.app = w.app
        w = studio_ui.agent_workflow(G.app, "workflow_gate", { workflow: "wf-1", summary: "Drafted, with his feedback." })
        G.app = w.app
        z = qt_redraw()
        print "  Evaluation's gate: the button reads " + ui.read(win, "wf_approve", "text")
        print qt_wf_next(win)
        z = ui.invoke(win, "wf_approve", "press")
        print "  " + G.last_action + " -- next round shown: " + string(ui.read(win, "wf_next_round", "visible")) + ", lit: " + ui.read(win, "wf_next_round", "emphasis") + ", Continue shown: " + string(ui.read(win, "wf_continue", "visible"))
        print qt_wf_next(win)
        z = ui.invoke(win, "wf_next_round", "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail) + "; picker on: " + ui.read(win, "wf_pick") + ", next round shown: " + string(ui.read(win, "wf_next_round", "visible"))
        print "-- Close Workflow Tab --"
        z = ui.invoke(win, qt_item("close-workflow"), "press")
        print "  " + G.last_action + ", pages: " + string(ui.tabs(win, tabs))
        z = qt_ai_stop()
        return nothing
    end if

    if mode = "wspick" then
        ' THE WORKSPACE PICKER, in a real window (docs/ROADMAP.md, "Workspaces").
        ' One file open in two workspaces: the same unsaved text in both, and
        ' each workspace's own caret pushed back into the ONE editor the two
        ' share -- read back off the widget, not the model. Then the picker
        ' driven by keys, with more workspaces than its list shows at once.
        a = studio_ui.adopt_folder(G.app, args[2])
        G.app = a.app
        z = qt_redraw()
        pick = studio_shell_qt.part_ws_pick()
        z = ui.click(win, studio_shell_qt.part_browser(), qt_row_of("file", "main.bas"))
        doc = studio_docs.active_doc(G.app.dm)
        ed = studio_shell_qt.part_editor(doc.id)
        z = ui.set(win, ed, "caret", { line: 1, column: 5 })
        G.app = qt_sync_caret(G.app)
        print "-- the first workspace --"
        print "  picker: " + ui.read(win, pick) + " (" + string(ui.read(win, pick, "index")) + ")"
        print "  caret: " + qt_caret_text(win, ed)
        z = ui.replace_text(win, ed, { line: 1, column: 1, line2: 1, column2: 6, text: "PRINT" })
        G.app = qt_sync_buffer(G.app)
        print "  typed here, unsaved: " + qt_first_line(win, ed)
        ' THE NAME BOX is answered by a timer, as the folder chooser is.
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        print "New Workspace…, the name box answered Second, holding the same folder"
        G.answer = "Second"
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("new-workspace"), "press")
        print "  the box: " + default(G.dialog_seen["kind"], "?") + " -- " + default(G.dialog_seen["text"], "")
        print "  action=" + G.last_action + ", picker: " + ui.read(win, pick) + " (" + string(ui.read(win, pick, "index")) + "), tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        a = studio_ui.adopt_folder(G.app, args[2])
        G.app = a.app
        z = qt_redraw()
        z = ui.click(win, studio_shell_qt.part_browser(), qt_row_of("file", "main.bas"))
        print "  main.bas opened here too, the same editor: " + string(studio_docs.active_doc(G.app.dm).id = doc.id)
        z = ui.replace_text(win, ed, { line: 1, column: 1, line2: 1, column2: 6, text: "show" })
        z = ui.set(win, ed, "caret", { line: 1, column: 2 })
        G.app = qt_sync_buffer(G.app)
        G.app = qt_sync_caret(G.app)
        ' The editor was DELETED when Second (no tabs) came in front and built
        ' again under the same name when main.bas opened there. Its edit log
        ' starts again with it; a mirror kept from the old widget had the new
        ' log applied to the old text, and the model got a doubled line.
        print "  the model holds exactly the editor's text=" + string(studio_docs.doc_by_id(G.app.dm, doc.id).content = ui.read(win, ed, "text"))
        print "  edited here: " + qt_first_line(win, ed) + ", caret " + qt_caret_text(win, ed)
        print "the picker, set to the first workspace"
        z = ui.write(win, pick, "workspace")
        print "  action=" + G.last_action + ", in front: " + G.app.model.workspace.name
        print "  the editor: " + qt_first_line(win, ed) + ", caret " + qt_caret_text(win, ed) + ", unsaved=" + string(studio_docs.is_dirty(studio_docs.doc_by_id(G.app.dm, doc.id)))
        print "the Down arrow on the picker"
        took = ui.key(win, pick, "Down")
        print "  took=" + string(took) + ", in front: " + G.app.model.workspace.name
        print "  the editor: " + qt_first_line(win, ed) + ", caret " + qt_caret_text(win, ed)
        print "forty more workspaces, by the + beside the list"
        i = 0
        while i < 40
            G.answer = "Workspace " + string(i + 3)
            z = ui.invoke(win, studio_shell_qt.part_ws_new(), "press")
            i = i + 1
        end while
        print "  in front: " + G.app.model.workspace.name + ", the picker at " + string(ui.read(win, pick, "index")) + " of " + string(count(studio_ui.workspace_names(G.app)))
        print "Switch Workspace… by its key, then Home, End and Up on the picker"
        took = ui.key(win, studio_shell_qt.part_browser(), "Ctrl+Alt+W")
        print "  the key took=" + string(took) + ", the list opened=" + string(G.ws_list_opened)
        took = ui.key(win, pick, "Escape")
        for each k in ["Home", "End", "Up"]
            took = ui.key(win, pick, k)
            print "  " + padto_qt(k, 5) + "took=" + string(took) + ", in front: " + G.app.model.workspace.name
        end for
        print "Remove Workspace, twice"
        z = ui.invoke(win, qt_item("remove-workspace"), "press")
        print "  " + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        z = ui.invoke(win, qt_item("remove-workspace"), "press")
        print "  " + G.last_action + ", in front: " + G.app.model.workspace.name + ", the picker: " + ui.read(win, pick) + " of " + string(count(studio_ui.workspace_names(G.app)))
        print "the + with the name box cancelled: nothing made"
        G.answer = ""
        n0 = count(studio_ui.workspace_names(G.app))
        z = ui.invoke(win, studio_shell_qt.part_ws_new(), "press")
        print "  " + G.last_action + ", workspaces still " + string(count(studio_ui.workspace_names(G.app)) = n0)
        print "Rename Workspace…, the box starting at the current name"
        G.answer = "Renamed"
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("rename-workspace"), "press")
        print "  " + G.last_action + ", the picker: " + ui.read(win, pick)
        print "the Files pane closed by its x, and brought back by View > Files"
        dk = studio_shell_qt.part_browser_dock()
        z = ui.set(win, dk, "visible", false)
        print "  closed: shown=" + string(ui.read(win, dk, "visible"))
        z = ui.invoke(win, qt_item("show-files"), "press")
        print "  View > Files: shown=" + string(ui.read(win, dk, "visible"))
        x = timer.stop(answering)
        z = ui.close(win)
        return nothing
    end if

    if mode = "ctx" then
        ' THE BROWSER'S MENU ON ITS PROJECT AND FILE ROWS, and the header acts
        ' it shares -- the retired `ui_gui_ctx` and the rest of `ui_gui_name`
        ' and `ui_gui_settings`. Two projects, because the claim worth the
        ' most is that a right-click acts on the row it was RAISED on and does
        ' not change which project you are in.
        a = studio_ui.adopt_folder(G.app, args[3])
        G.app = a.app
        a = studio_ui.adopt_folder(G.app, args[2])
        G.app = a.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "-- two projects, alpha active --"
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        expanded_before = join(G.app.model.workspace.nav.expanded, "|") + "/" + join(G.app.model.workspace.nav.open_roots, "|")
        print "Add project file, from the menu on BETA's row"
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("project", "beta"))
        z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
        z = ui.invoke(win, qt_ctx("project-file"), "press")
        print "  action=" + G.last_action
        bf{file} = args[3] + "/.gstudio.json"
        print "  beta got the file=" + string(exists(bf))
        print "  no root was opened or closed by it=" + string(join(G.app.model.workspace.nav.expanded, "|") + "/" + join(G.app.model.workspace.nav.open_roots, "|") = expanded_before)
        print "Delete, from the menu on main.bas -- it ARMS, as the header's does"
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "main.bas"))
        z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
        z = ui.invoke(win, qt_ctx("delete"), "press")
        mf{file} = args[2] + "/main.bas"
        print "  action=" + G.last_action + ", main.bas is still there=" + string(exists(mf))
        print "Rename from the header: select main.bas, type a name, Rename"
        z = ui.select(win, studio_shell_qt.part_browser(), qt_row_of("file", "main.bas"))
        z = ui.write(win, studio_shell_qt.part_name_field(), "start.bas")
        z = ui.invoke(win, qt_item("rename"), "press")
        sf{file} = args[2] + "/start.bas"
        print "  action=" + G.last_action + ", start.bas exists=" + string(exists(sf)) + ", main.bas gone=" + string(not exists(mf))
        print "Close project, from the menu on ALPHA's row"
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("project", "alpha"))
        z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
        z = ui.invoke(win, qt_ctx("close-project"), "press")
        print "  action=" + G.last_action
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "  alpha's folder is untouched=" + string(exists(sf))
        print "the session toggle in Settings"
        z = ui.invoke(win, qt_item("restore-session"), "press")
        print "  action=" + G.last_action + ", checked=" + string(ui.read(win, qt_item("restore-session"), "checked"))
        return nothing
    end if

    if mode = "steps" then
        ' STEP BREAKS, pressed for real: `ui.gutter_press` clicks the margin,
        ' and the handler puts `'' ---` above the statement as ONE UNDOABLE
        ' EDIT (`ui.replace_text`). Undo takes it back out -- the editor's own
        ' undo, which a whole-text write would have cleared.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "flow.bas"))
        G.app = ro.app
        z = qt_redraw()
        doc = studio_docs.active_doc(G.app.dm)
        ed = studio_shell_qt.part_editor(doc.id)
        z = ui.set(win, ed, "caret", { line: 2, column: 3 })
        print "sections before: " + qt_section_list()
        z = ui.gutter_press(win, ed, 3)
        print "margin pressed at line 3: " + G.last_action
        print "  the editor: " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        print "  sections: " + qt_section_list()
        print "  break marks: " + string(ui.marks(win, ed, "break")) + ", section marks: " + string(ui.marks(win, ed, "section"))
        c = ui.read(win, ed, "caret")
        print "  the caret stayed on its text: line " + string(c.line) + " column " + string(c.column)
        z = ui.invoke(win, ed, "undo")
        G.app = qt_sync_buffer(G.app)
        print "Ctrl+Z (the editor's undo): " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        print "  sections: " + qt_section_list()
        z = ui.gutter_press(win, ed, 5)
        print "margin pressed inside the loop: " + G.last_action + " -- " + ui.read(win, studio_shell_qt.part_status(), "text")
        z = ui.close(win)
        return nothing
    end if

    if mode = "find" then
        ' FIND AND REPLACE, pressed for real (Matthew's redesign): the keys
        ' from inside the editor, Up and Down running whichever operation Do
        ' names over Apply to's scope, Replace ticked, the editor's own undo,
        ' and the Search results pane. What each press MEANS is `ui_find`'s.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "calc.bas"))
        G.app = ro.app
        z = qt_redraw()
        doc = studio_docs.active_doc(G.app.dm)
        ed = studio_shell_qt.part_editor(doc.id)
        ' WHICH of two tabbed docks is in front is `ui.dock(...).front`
        ' (gBASIC 2b826a49; `visible` is true for both). The raises are
        ' asserted below: Find All brings Search results forward, a run the
        ' console.
        z = qt_console_forward()
        print "Search results share the console's dock area: " + ui.dock(win, studio_shell_qt.part_find_dock()).area + ", tabbed with " + ui.dock(win, studio_shell_qt.part_find_dock()).tabbed_with
        z = ui.set(win, ed, "selection", { line: 1, column: 1, line2: 1, column2: 6 })
        took = ui.key(win, ed, "Ctrl+F")
        print "Ctrl+F in the editor: took=" + string(took) + ", Find what holds the selection: [" + ui.read(G.findwin, "what", "text") + "], Replace ticked: " + string(ui.read(G.findwin, "replace", "checked"))
        print "  Search mode " + ui.read(G.findwin, "mode", "text") + ", Do " + ui.read(G.findwin, "op", "text") + ", Apply to " + ui.read(G.findwin, "apply_to", "text") + ", the folder fields shown: " + string(ui.read(G.findwin, "fw_files_box", "visible"))
        print "  radios: Search mode " + ui.read(G.findwin, "mode", "direction") + " [" + replace(ui.read(G.findwin, "mode", "checked"), chr(10), "|") + "], Do " + ui.read(G.findwin, "op", "direction") + " [" + replace(ui.read(G.findwin, "op", "checked"), chr(10), "|") + "]"
        print "  the captions end where their parts begin: " + string(qt_right_edges_agree(G.findwin, ["fw_what_cap", "fw_mode_cap", "fw_op_cap", "fw_apply_cap", "replace"])) + "; Up and Down centred under the column: " + string(qt_centred_under(G.findwin, "fw_up", "fw_down", "what"))
        print "  the two text boxes line up: " + json_encode(ui.at(G.findwin, "what")) + " " + json_encode(ui.at(G.findwin, "with"))
        z = ui.set(G.findwin, "whole_word", "checked", true)
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Down: " + ui.read(G.findwin, "fw_note", "text") + ", selected " + json_encode(ui.read(win, ed, "selection"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Down: " + ui.read(G.findwin, "fw_note", "text")
        z = ui.invoke(G.findwin, "fw_up", "press")
        print "Up: " + ui.read(G.findwin, "fw_note", "text")
        took = ui.key(win, ed, "F3")
        print "F3: " + G.last_detail + ", Shift+F3: " + string(ui.key(win, ed, "Shift+F3")) + " " + G.last_detail
        z = ui.write(G.findwin, "op", studio_find.op_label("count"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do Count: " + ui.read(G.findwin, "fw_note", "text")
        z = ui.write(G.findwin, "op", studio_find.op_label("mark"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do Mark: " + ui.read(G.findwin, "fw_note", "text") + ", " + count(ui.highlights(win, ed)) + " highlighted"
        ' A range shown on top of the marks keeps both (one list per editor):
        ' the marks must live in the model, not only in the widget.
        sh = studio_ui.show_code(G.app, studio_docs.active_doc(G.app.dm).path, 2, 3)
        G.app = sh.app
        z = qt_redraw()
        print "  lines 2-3 shown on top of the marks: " + count(ui.highlights(win, ed)) + " highlighted"
        z = ui.invoke(G.findwin, "fw_unmark", "press")
        print "Clear Marks: " + count(ui.highlights(win, ed)) + " highlighted"
        z = ui.set(G.findwin, "replace", "checked", true)
        z = ui.write(G.findwin, "with", "sum")
        z = ui.write(G.findwin, "op", studio_find.op_label("next"))
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        z = ui.invoke(G.findwin, "fw_down", "press")
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Replace ticked, Down twice (find, then replace and move on): " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        z = ui.invoke(win, ed, "undo")
        G.app = qt_sync_buffer(G.app)
        z = ui.write(G.findwin, "op", studio_find.op_label("all"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do All, Replace ticked: " + ui.read(G.findwin, "fw_note", "text")
        print "  the editor: " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        z = ui.invoke(win, ed, "undo")
        G.app = qt_sync_buffer(G.app)
        print "Ctrl+Z (the editor's undo): " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        z = ui.write(G.findwin, "mode", studio_find.mode_label("regex"))
        z = ui.write(G.findwin, "what", "(\\w+) = (\\w+) \\+ (\\w+)")
        z = ui.write(G.findwin, "with", "$1 = $3 + $2")
        z = ui.set(G.findwin, "whole_word", "checked", false)
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Regular expression, $1 = $3 + $2: " + replace(ui.read(win, ed, "text"), chr(10), " / ")
        z = ui.invoke(win, ed, "undo")
        G.app = qt_sync_buffer(G.app)
        z = ui.set(G.findwin, "replace", "checked", false)
        z = ui.write(G.findwin, "mode", studio_find.mode_label("normal"))
        z = ui.write(G.findwin, "what", "total")
        z = ui.write(G.findwin, "apply_to", studio_find.scope_label("folder"))
        print "Apply to Files in a folder: the folder fields shown: " + string(ui.read(G.findwin, "fw_files_box", "visible"))
        z = ui.write(G.findwin, "folder", args[2])
        z = ui.write(G.findwin, "filters", "*.bas")
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do All in a folder: " + ui.read(G.findwin, "fw_note", "text") + " -- " + ui.read(win, "find_title", "text")
        n = count(studio_shell_qt.find_subject(G.app))
        i = 0
        while i < n
            print "    " + ui.cell(win, studio_shell_qt.part_finds(), i, "label")
            i = i + 1
        end while
        print "  in front: Search results " + string(ui.dock(win, studio_shell_qt.part_find_dock()).front) + ", the console " + string(ui.dock(win, studio_shell_qt.part_console_dock()).front)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        print "Run Section: " + went + "; in front: the console " + string(ui.dock(win, studio_shell_qt.part_console_dock()).front) + ", Search results " + string(ui.dock(win, studio_shell_qt.part_find_dock()).front)
        z = ui.write(G.findwin, "op", studio_find.op_label("count"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do Count in a folder: " + ui.read(G.findwin, "fw_note", "text") + ", the pane kept: " + string(count(studio_shell_qt.find_subject(G.app)) = n)
        z = ui.write(G.findwin, "op", studio_find.op_label("mark"))
        z = ui.invoke(G.findwin, "fw_down", "press")
        print "Do Mark in a folder: " + ui.read(G.findwin, "fw_note", "text")
        z = ui.select(win, studio_shell_qt.part_finds(), n - 1)
        doc = studio_docs.active_doc(G.app.dm)
        ed2 = studio_shell_qt.part_editor(doc.id)
        print "a row clicked: " + studio_ui._leaf(doc.path) + " is active, selected [" + ui.read(win, ed2, "selection").text + "] at line " + ui.read(win, ed2, "selection").line
        z = ui.close(G.findwin)
        took = ui.key(win, ed2, "Ctrl+H")
        print "Ctrl+H: open " + string(qt_find_open()) + ", Replace ticked " + string(ui.read(G.findwin, "replace", "checked")) + ", Find what kept: [" + ui.read(G.findwin, "what", "text") + "]"
        took = ui.key(win, ed2, "Ctrl+F")
        print "Ctrl+F: Replace ticked " + string(ui.read(G.findwin, "replace", "checked"))
        z = ui.close(G.findwin)
        z = ui.set(win, ed2, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        print "Run Section from that tab: " + went
        z = ui.close(win)
        return nothing
    end if

    if mode = "data" then
        ' THE DATA VIEW, pressed for real over a generated file whose breakage
        ' is at known rows (datagen.bas). What each piece MEANS is
        ' `data_engine`'s; this is the window and its wiring.
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "orders.tsv"))
        z = ui.invoke(win, qt_ctx("open-data"), "press")
        print "Open as Data: " + G.last_action + ", the window open: " + string(qt_data_open())
        deadline = monotonic() + 60
        steps = 0
        while not G.data_src.done and monotonic() < deadline
            z = qt_data_tick()
            steps = steps + 1
        end while
        print "  indexed in " + steps + " tick(s): " + ui.read(G.datawin, "dw_title", "text")
        print "  grid rows: " + ui.rows(G.datawin, "dw_grid") + ", " + ui.read(G.datawin, "dw_problems_head", "text")
        print "  row 1: [" + ui.cell(G.datawin, "dw_grid", 0, "flag") + "] " + ui.cell(G.datawin, "dw_grid", 0, "c0") + " " + ui.cell(G.datawin, "dw_grid", 0, "c5") + " (more: [" + ui.cell(G.datawin, "dw_grid", 0, "more") + "])"
        print "  row 1000: [" + ui.cell(G.datawin, "dw_grid", 999, "flag") + "] (more: [" + ui.cell(G.datawin, "dw_grid", 999, "more") + "])"
        print "  row 2000: [" + ui.cell(G.datawin, "dw_grid", 1999, "flag") + "] note [" + ui.cell(G.datawin, "dw_grid", 1999, "c7") + "]"
        n = count(G.data_src.problems)
        i = 0
        while i < n
            print "    " + ui.cell(G.datawin, "dw_problems", i, "label")
            i = i + 1
        end while
        z = ui.select(G.datawin, "dw_problems", 1)
        print "a problem clicked: the grid on row " + ui.selected(G.datawin, "dw_grid") + ", scrolled to " + ui.scrolled(G.datawin, "dw_grid")
        print "  the raw line: " + replace(ui.read(G.datawin, "dw_line", "text"), chr(9), "\\t")
        print "  " + ui.read(G.datawin, "dw_status", "text")
        z = ui.set(G.datawin, "dw_line", "caret", { line: 1, column: 40 })
        z = qt_data_tick()
        print "the caret at column 40 of the line: " + ui.read(G.datawin, "dw_status", "text")
        ' THE CURRENT CELL: a cell chosen in the grid names its column, and
        ' the arrow along the row moves it.
        z = ui.select(G.datawin, "dw_grid", 2009, 6)
        print "the cell at row 2010, column 6: " + ui.read(G.datawin, "dw_status", "text") + "; the raw line's caret at " + string(ui.read(G.datawin, "dw_line", "caret").column)
        z = ui.key(G.datawin, "dw_grid", "Right")
        print "  Right: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_grid", 1999, 9)
        print "  the (more) column of row 2000: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_grid", 1999, 0)
        fixed = ui.read(G.datawin, "dw_line", "text") + chr(9) + "ok"
        z = ui.write(G.datawin, "dw_line", fixed)
        z = ui.invoke(G.datawin, "dw_apply", "press")
        print "Apply line: " + ui.read(G.datawin, "dw_note", "text") + "; flag [" + ui.cell(G.datawin, "dw_grid", 1999, "flag") + "] note [" + ui.cell(G.datawin, "dw_grid", 1999, "c7") + "], " + ui.read(G.datawin, "dw_edits", "text")
        z = ui.invoke(G.datawin, "dw_save", "press")
        saved_note = ui.read(G.datawin, "dw_note", "text")
        z = qt_data_tick()
        deadline = monotonic() + 60
        while not G.data_src.done and monotonic() < deadline
            z = qt_data_tick()
        end while
        print "Save: " + saved_note + " -- " + ui.read(G.datawin, "dw_problems_head", "text") + ", still on line " + G.data_line
        f{file} = args[2] + "/orders.tsv"
        print "  on disk, line 2001: " + replace(split(read(f), chr(10))[2000], chr(9), "\\t")
        z = ui.write(G.datawin, "dw_find", "unclosed")
        z = ui.invoke(G.datawin, "dw_find_down", "press")
        print "Find unclosed: " + ui.read(G.datawin, "dw_note", "text") + ", grid row " + ui.selected(G.datawin, "dw_grid")
        z = ui.write(G.datawin, "dw_find", "^9000\\t")
        z = ui.set(G.datawin, "dw_find_regex", "checked", true)
        z = ui.invoke(G.datawin, "dw_find_down", "press")
        print "Find ^9000\\t as a regular expression: " + ui.read(G.datawin, "dw_note", "text")
        z = ui.write(G.datawin, "dw_delim", "Comma")
        z = qt_data_tick()
        print "Delimiter Comma: " + ui.read(G.datawin, "dw_title", "text")
        z = ui.set(G.datawin, "dw_header", "checked", false)
        z = qt_data_tick()
        print "Header off: the first column is " + ui.heading(G.datawin, "dw_grid", 1)
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        G.answer = args[2] + "/small.csv"
        z = ui.invoke(win, qt_item("open-data"), "press")
        z = qt_data_tick()
        print "File ▸ Open Data File…: " + ui.read(G.datawin, "dw_title", "text")
        ' A FIXED-WIDTH FILE (fwgen.bas): no delimiter splits it, so its
        ' layout is guessed, shown over the selected line, and corrected at
        ' the caret -- split, rename, merge -- then saved by name and used.
        z = ui.close(G.datawin)
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "records.txt"))
        z = ui.invoke(win, qt_ctx("open-data"), "press")
        z = qt_data_index_all()
        print "Fixed width: " + ui.read(G.datawin, "dw_title", "text")
        print "  shown: delimiter " + ui.read(G.datawin, "dw_delim", "text") + ", " + ui.read(G.datawin, "dw_code", "text") + ", positions in " + ui.read(G.datawin, "dw_units", "text") + "; header box " + string(ui.read(G.datawin, "dw_header", "visible")) + ", layout row " + string(ui.read(G.datawin, "dw_layout_row", "visible"))
        print "  columns: " + qt_data_headings()
        print "  row 1: " + qt_data_row_cells(0)
        n = count(G.data_src.problems)
        i = 0
        while i < n
            print "    " + ui.cell(G.datawin, "dw_problems", i, "label")
            i = i + 1
        end while
        z = ui.select(G.datawin, "dw_problems", 0)
        print "  the shifted line, row " + ui.selected(G.datawin, "dw_grid") + ": " + qt_data_row_cells(ui.selected(G.datawin, "dw_grid"))
        z = qt_data_select(2)
        print "  the ruler over line 2:"
        for each rl in split(ui.read(G.datawin, "dw_ruler", "text"), chr(10))
            print "    " + rl
        end for
        print "    " + ui.read(G.datawin, "dw_line", "text")
        z = qt_data_caret_at(61)
        print "  caret at 61: " + ui.read(G.datawin, "dw_status", "text")
        z = qt_data_caret_at(63)
        z = ui.invoke(G.datawin, "dw_split", "press")
        z = qt_data_index_all()
        print "Split at 63: " + ui.read(G.datawin, "dw_note", "text") + "; columns " + qt_data_headings()
        z = qt_data_caret_at(61)
        z = ui.write(G.datawin, "dw_fname", "status")
        z = ui.invoke(G.datawin, "dw_rename", "press")
        z = qt_data_index_all()
        z = qt_data_caret_at(20)
        z = ui.write(G.datawin, "dw_fname", "name")
        z = ui.key(G.datawin, "dw_fname", "Return")
        z = qt_data_index_all()
        print "Renamed at 61 and (Enter) at 20: " + ui.read(G.datawin, "dw_note", "text") + "; columns " + qt_data_headings()
        print "  " + split(ui.read(G.datawin, "dw_ruler", "text"), chr(10))[0]
        z = qt_data_caret_at(70)
        z = ui.invoke(G.datawin, "dw_merge", "press")
        z = qt_data_tick()
        print "Merge at 70, the last field: " + ui.read(G.datawin, "dw_note", "text")
        z = qt_data_caret_at(61)
        z = ui.invoke(G.datawin, "dw_merge", "press")
        z = qt_data_index_all()
        print "Merge at 61: " + ui.read(G.datawin, "dw_note", "text") + "; columns " + qt_data_headings()
        z = ui.write(G.datawin, "dw_lname", "acme batch")
        z = ui.invoke(G.datawin, "dw_lsave", "press")
        print "Save Layout: " + ui.read(G.datawin, "dw_note", "text") + "; saved: " + json_encode(studio_ui.layout_names(G.app))
        z = ui.write(G.datawin, "dw_units", "Bytes")
        z = qt_data_index_all()
        print "Positions in Bytes: " + ui.read(G.datawin, "dw_note", "text") + " -- " + ui.read(G.datawin, "dw_title", "text")
        z = ui.write(G.datawin, "dw_lchoice", "acme batch")
        z = ui.invoke(G.datawin, "dw_luse", "press")
        z = qt_data_index_all()
        print "Use acme batch: " + ui.read(G.datawin, "dw_note", "text") + " -- " + ui.read(G.datawin, "dw_title", "text") + "; columns " + qt_data_headings()
        z = ui.write(G.datawin, "dw_code", "No record code")
        z = qt_data_index_all()
        print "No record code: " + ui.read(G.datawin, "dw_title", "text")
        z = ui.write(G.datawin, "dw_delim", "Tab")
        z = qt_data_index_all()
        print "Delimiter Tab: " + ui.read(G.datawin, "dw_title", "text") + "; header box " + string(ui.read(G.datawin, "dw_header", "visible")) + ", layout row " + string(ui.read(G.datawin, "dw_layout_row", "visible"))
        z = ui.write(G.datawin, "dw_delim", "Fixed width")
        z = qt_data_index_all()
        print "Fixed width again: " + ui.read(G.datawin, "dw_title", "text")
        z = ui.select(G.datawin, "dw_grid", 4, 3)
        print "  the cell at row 5, column 3: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_grid", 4499, 4)
        print "  an E row, column 4: " + ui.read(G.datawin, "dw_status", "text")
        ' ONE RECORD TYPE SHOWN: the choice lists every type, the window is
        ' rebuilt on the next tick with that type's own columns, and its
        ' rows are only its lines. A jump to a line of another type (line 2
        ' is a D) shows every type again.
        print "  Show offers: " + json_encode(studio_shell_qt.data_show_labels(G.data_src))
        z = ui.write(G.datawin, "dw_show", studio_shell_qt.data_show_label("E"))
        z = qt_data_index_all()
        print "Only type E: " + ui.read(G.datawin, "dw_note", "text") + " -- " + ui.read(G.datawin, "dw_title", "text")
        print "  columns: " + qt_data_headings() + "; rows " + string(studio_data.data_rows(G.data_src))
        print "  row 1: " + qt_data_row_cells(0)
        z = ui.select(G.datawin, "dw_grid", 1999, 2)
        print "  the last row, column 2: " + ui.read(G.datawin, "dw_status", "text")
        z = qt_data_select(2)
        z = qt_data_index_all()
        print "A jump to line 2: " + ui.read(G.datawin, "dw_note", "text") + " -- show " + ui.read(G.datawin, "dw_show", "text") + ", rows " + string(studio_data.data_rows(G.data_src))
        ' IMPORT SPEC…: a vendor's table, answered through the chooser.
        sp{file} = args[2] + "/records-spec.csv"
        write(sp, "Record,Field Name,Start,Length,Type\nH,header,2,79,A\nD,account,2,10,N\nD,name,13,25,A\nD,amount,38,12,N\nD,date,51,8,DATE\nD,status,60,3,A\nE,sku,2,14,A\nE,qty,16,6,N\nE,price,22,10,N\nE,description,34,47,A\nT,trailer,2,79,A\n")
        G.answer = args[2] + "/records-spec.csv"
        z = ui.invoke(G.datawin, "dw_spec", "press")
        z = qt_data_index_all()
        print "Import Spec…: " + ui.read(G.datawin, "dw_note", "text") + " -- " + ui.read(G.datawin, "dw_title", "text") + "; columns " + qt_data_headings()
        bad{file} = args[2] + "/notes.txt"
        write(bad, "just some words\n")
        G.answer = args[2] + "/notes.txt"
        z = ui.invoke(G.datawin, "dw_spec", "press")
        print "Import Spec… of a note: " + ui.read(G.datawin, "dw_note", "text")
        ' AN XML FILE (xmlgen.bas): one column of raw lines, what is not
        ' well-formed in Problems, and the element at the raw line's caret.
        z = ui.close(G.datawin)
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "orders.xml"))
        z = ui.invoke(win, qt_ctx("open-data"), "press")
        z = qt_data_index_all()
        print "An XML file: " + ui.read(G.datawin, "dw_title", "text") + "; delimiter " + ui.read(G.datawin, "dw_delim", "text") + ", header shown " + string(ui.read(G.datawin, "dw_header", "visible")) + ", layout shown " + string(ui.read(G.datawin, "dw_layout_row", "visible"))
        print "  columns: " + qt_data_headings() + "; " + ui.read(G.datawin, "dw_problems_head", "text")
        z = ui.select(G.datawin, "dw_problems", 2)
        print "  a problem clicked: " + ui.cell(G.datawin, "dw_problems", 2, "label")
        print "    row " + ui.selected(G.datawin, "dw_grid") + " [" + ui.cell(G.datawin, "dw_grid", ui.selected(G.datawin, "dw_grid"), "flag") + "]: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_grid", 59, 1)
        print "  the cell at row 60: " + ui.read(G.datawin, "dw_status", "text") + "; the caret at " + string(ui.read(G.datawin, "dw_line", "caret").column)
        z = ui.set(G.datawin, "dw_line", "caret", { line: 1, column: 1 })
        z = qt_data_tick()
        print "  the caret at column 1: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.write(G.datawin, "dw_delim", "Tab")
        z = qt_data_tick()
        z = ui.write(G.datawin, "dw_delim", "XML")
        z = qt_data_tick()
        z = qt_data_index_all()
        print "  Tab, then XML again: " + ui.read(G.datawin, "dw_title", "text")
        print "  Show offers: " + json_encode(studio_shell_qt.data_show_labels(G.data_src)) + ", shown " + string(ui.read(G.datawin, "dw_show_box", "visible"))
        z = ui.write(G.datawin, "dw_show", studio_shell_qt.data_record_label("order"))
        z = qt_data_index_all()
        print "Each <order> a row: " + ui.read(G.datawin, "dw_note", "text") + " -- " + ui.read(G.datawin, "dw_title", "text")
        print "  columns: " + qt_data_headings()
        print "  row 1: " + qt_data_row_cells(0)
        print "  row 300: " + qt_data_row_cells(299)
        z = ui.select(G.datawin, "dw_grid", 4, 3)
        print "  the cell at row 5, column 3: " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_grid", 4, 1)
        print "  the cell at row 5, column 1: " + ui.read(G.datawin, "dw_status", "text") + "; the caret at " + string(ui.read(G.datawin, "dw_line", "caret").column)
        z = ui.select(G.datawin, "dw_problems", 0)
        print "  a problem in a record: grid row " + ui.selected(G.datawin, "dw_grid") + ", " + ui.read(G.datawin, "dw_status", "text")
        z = ui.select(G.datawin, "dw_problems", 8)
        z = qt_data_index_all()
        print "  a problem outside every record: " + ui.read(G.datawin, "dw_note", "text") + " -- show " + ui.read(G.datawin, "dw_show", "text")
        ' A LARGE FILE CLICKED IN THE BROWSER is asked about: No (the default)
        ' opens the data view, Yes the editor. 21 MB, just past the line.
        z = ui.close(G.datawin)
        bf{file} = args[2] + "/big.log"
        write(bf, repeat("2026-12-01 10:00:00 INFO a line of a large log, padded to sixty\n", 340000))
        rows = studio_ui.nav_rows(G.app)
        G.answer = false
        G.dialog_seen = nothing
        z = ui.click(win, studio_shell_qt.part_browser(), studio_qt_row_index(rows, "file", "big.log"))
        z = qt_data_tick()
        print "a 21 MB file clicked, answered No: " + json_encode(G.dialog_seen.kind) + ", " + studio_ui.action_notice(G.last_action, G.last_detail) + ", data view open: " + string(qt_data_open()) + ", tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        z = ui.close(G.datawin)
        G.answer = true
        z = ui.click(win, studio_shell_qt.part_browser(), studio_qt_row_index(studio_ui.nav_rows(G.app), "file", "big.log"))
        print "clicked again, answered Yes: " + G.last_action + ", in a tab: " + string(studio_docs.find_open(G.app.dm, args[2] + "/big.log") != "")
        x = timer.stop(answering)
        if qt_data_open() then
            z = ui.close(G.datawin)
        end if
        z = ui.close(win)
        return nothing
    end if

    if mode = "live" then
        ' LIVE MODE, pressed for real: the Live box, Run Section twice (the
        ' second does NOT replay the first), Restart Session, and the box
        ' unticked again. What a live run says is decided in `studio_ui`
        ' and asserted by `ui_live`; this is the strip and its wiring.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "flow.bas"))
        G.app = ro.app
        z = qt_redraw()
        doc = studio_docs.active_doc(G.app.dm)
        ed = studio_shell_qt.part_editor(doc.id)
        print "a gBASIC file offers Live: " + string(ui.read(win, "live_chk", "visible")) + ", ticked: " + string(ui.read(win, "live_chk", "checked")) + ", Restart shown: " + string(ui.read(win, "restart_btn", "visible"))
        ' THE KEYS, pressed INSIDE the editor, which must not keep them:
        ' Ctrl+Enter runs the section, Shift+Enter runs it and moves to the
        ' next -- and neither may put a line into the text.
        before_text = ui.read(win, ed, "text")
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        G.last_action = "(nothing)"
        took = ui.key(win, ed, "Ctrl+Return")
        same = ui.read(win, ed, "text") = before_text
        went = qt_tables_wait()
        z = qt_redraw()
        print "Ctrl+Enter in the editor: took=" + string(took) + ", " + went + " -> <" + trim(ui.read(win, "target_body", "text")) + ">, the text unchanged: " + string(same)
        ' The text is read RIGHT AFTER the key: a redraw writes the model's
        ' text back over the editor, which would hide a line the key put in.
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        G.last_action = "(nothing)"
        took = ui.key(win, ed, "Ctrl+Shift+Return")
        same = ui.read(win, ed, "text") = before_text
        c = ui.read(win, ed, "caret")
        went = qt_tables_wait()
        print "Ctrl+Shift+Enter: took=" + string(took) + ", " + went + ", the caret moved to line " + string(c.line) + ", the text unchanged: " + string(same)
        ' SHIFT+ENTER, the notebook key, since gBASIC 28d47cdb: the window's
        ' shortcut wins over the editor's line break. Red before it: the text
        ' gained a line and nothing ran.
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        G.last_action = "(nothing)"
        took = ui.key(win, ed, "Shift+Return")
        same = ui.read(win, ed, "text") = before_text
        c = ui.read(win, ed, "caret")
        went = qt_tables_wait()
        print "Shift+Enter: took=" + string(took) + ", " + went + ", the caret moved to line " + string(c.line) + ", the text unchanged: " + string(same)
        z = ui.write(win, ed, before_text)
        G.app = qt_sync_buffer(G.app)
        took = ui.key(win, ed, "Ctrl+Enter")
        went = qt_tables_wait()
        print "Ctrl+Enter on the keypad: took=" + string(took) + ", " + went
        ' ESC STOPS A RUN, pressed in the editor, and a second Esc forces it;
        ' with nothing running it does nothing.
        lp{file} = args[2] + "/spin.bas"
        write(lp, "n = 0\nwhile n >= 0\n  n = n + 1\nend while\n")
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "spin.bas"))
        G.app = ro.app
        z = qt_redraw()
        sed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        G.last_action = "(nothing)"
        took = ui.key(win, sed, "Esc")
        print "Esc with nothing running: took=" + string(took) + ", action " + G.last_action
        z = ui.set(win, sed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        t0 = monotonic()
        while monotonic() - t0 < 0.3
            tk = studio_ui.tick_run(G.app)
            G.app = tk.app
            sleep(0.02)
        end while
        took = ui.key(win, sed, "Esc")
        print "Esc in the editor while it runs: took=" + string(took) + ", " + G.last_action + ", state " + studio_ui.exec_session(G.app).state
        took = ui.key(win, sed, "Esc")
        print "Esc again: " + G.last_action + ", still running: " + string(studio_session.is_active(studio_ui.exec_session(G.app)))
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "flow.bas"))
        G.app = ro.app
        z = qt_redraw()
        z = ui.invoke(win, qt_item("live"), "press")
        print "Run ▸ Live: " + G.last_action + ", the item checked: " + string(ui.read(win, qt_item("live"), "checked")) + ", the box ticked: " + string(ui.read(win, "live_chk", "checked"))
        z = ui.invoke(win, qt_item("live"), "press")
        print "Run ▸ Live again: " + G.last_action + ", the item checked: " + string(ui.read(win, qt_item("live"), "checked"))
        z = ui.invoke(win, "live_chk", "press")
        print "Live ticked: " + G.last_action + ", Restart shown: " + string(ui.read(win, "restart_btn", "visible"))
        print "  the strip: " + ui.read(win, "run_live", "text")
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        z = qt_redraw()
        print "Run Section on the setup: " + went + " -> <" + trim(ui.read(win, "target_body", "text")) + ">"
        z = ui.set(win, ed, "caret", { line: 4, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        z = qt_redraw()
        print "Run Section on the work: " + went + " -> <" + trim(ui.read(win, "target_body", "text")) + ">, replayed first: <" + trim(ui.read(win, "prefix_body", "text")) + ">"
        print "  the strip: " + ui.read(win, "run_live", "text")
        z = ui.invoke(win, "restart_btn", "press")
        print "Restart Session: " + G.last_action + " -- " + ui.read(win, "run_live", "text")
        z = ui.invoke(win, "live_chk", "press")
        print "Live unticked: " + G.last_action + ", Restart shown: " + string(ui.read(win, "restart_btn", "visible")) + ", the live line shown: " + string(ui.read(win, "run_live", "visible"))
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "README.md"))
        G.app = ro.app
        z = qt_redraw()
        print "README.md offers Live: " + string(ui.read(win, "live_chk", "visible"))
        G.app = studio_ui.end_kernels(G.app)
        z = ui.close(win)
        return nothing
    end if

    if mode = "lean" then
        ' STUDIO ON A SMALLER BACKEND, measured on Qt with groups withheld
        ' (GBASIC_UI_WITHHOLD="highlighting notebook icons figures"): what a
        ' second backend without them would meet. Each of those groups, withheld
        ' before the guards, stopped Studio before its window was built
        ' (docs/whisker_readiness.md). Now it starts, opens a file, runs a
        ' section and changes theme -- and says what it decided. Nothing here
        ' asks Qt for a group's state: that would be refused, correctly.
        print "this backend can: highlighting=" + string(studio_ui.ui_can(G.app, "highlighting")) + " notebook=" + string(studio_ui.ui_can(G.app, "notebook")) + " icons=" + string(studio_ui.ui_can(G.app, "icons")) + " figures=" + string(studio_ui.ui_can(G.app, "figures"))
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "main.bas"))
        G.app = ro.app
        z = qt_redraw()
        doc = studio_docs.active_doc(G.app.dm)
        eo = studio_shell_qt._editor_options(G.app, doc.id)
        print "main.bas is a plain editor: " + string(not has(eo, "language") and not has(eo, "theme")) + ", its text: " + replace(ui.read(win, studio_shell_qt.part_editor(doc.id), "text"), chr(10), " / ")
        icons = []
        for each ti in studio_style.toolbar_icons()
            want = studio_style.toolbar_icon(ti.part, studio_ui.theme_of(G.app), studio_ui.ui_can(G.app, "icons"))
            icons = append(icons, ti.part + "=" + studio_ui._leaf(want))
        end for
        print "toolbar icons are Studio's files: " + join(icons, " ")
        print "blocks drawn: " + string(G.app.qt_blocks_ok)
        z = ui.set(win, studio_shell_qt.part_editor(doc.id), "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        print "Run Section: " + went + ", the result is in the pane: " + trim(ui.read(win, "target_body", "text"))
        z = qt_theme_to("dark")
        print "Dark: " + G.last_action + ", the theme is ours: " + string(qt_theme_is_ours())
        doc = studio_docs.active_doc(G.app.dm)
        print "the rebuilt editor still holds its text: " + replace(ui.read(win, studio_shell_qt.part_editor(doc.id), "text"), chr(10), " / ")
        r = qt_step({}, "capture", { part: "editor" })
        print "an MCP or shot capture: " + r.why
        z = ui.close(win)
        return nothing
    end if

    if mode = "open" then
        ' OPEN FOLDER AND PROJECT FILE, pressed for real -- the retired
        ' `ui_gui_open`. Open Folder reads the name field as a PATH; opening
        ' the same folder twice ACTIVATES it rather than adding it again; it
        ' writes nothing into the folder; Project File writes the one file
        ' Studio ever puts there, only when asked, and refuses to overwrite it.
        ' THE CHOOSER IS ANSWERED BY A TIMER, the way gBASIC's own chooser
        ' test does it: a dialog raised outside a watcher body keeps gBASIC's
        ' sources running, so a tick can see it (`ui.dialog`) and answer it
        ' (`ui.answer`) -- with a path, or `false` to cancel. A press that
        ' stopped reaching the chooser would hang here rather than pass.
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        print "-- a cold home --"
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "Add Folder… with the folder's path typed: the chooser starts there, and is answered with it"
        z = ui.write(win, studio_shell_qt.part_name_field(), args[3])
        G.answer = args[3]
        z = ui.invoke(win, qt_item("open-folder"), "press")
        print "  the chooser: " + qt_dialog_said(args[3])
        print "  action=" + G.last_action + ", the field is now [" + ui.read(win, studio_shell_qt.part_name_field(), "text") + "]"
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "Add Folder… again, answered with the same folder"
        z = ui.write(win, studio_shell_qt.part_name_field(), "")
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("open-folder"), "press")
        print "  the chooser, with nothing typed, starts at the active document's root: " + qt_dialog_said(args[3])
        print "  action=" + G.last_action + " -- activated, not duplicated: " + string(count(qt_nav_cells(win))) + " rows"
        pf{file} = args[3] + "/.gstudio.json"
        print "  the folder holds a project file: " + string(exists(pf))
        print "Project File"
        z = ui.invoke(win, qt_item("project-file"), "press")
        print "  action=" + G.last_action + ", written: " + string(exists(pf))
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "Project File again"
        z = ui.invoke(win, qt_item("project-file"), "press")
        print "  action=" + G.last_action
        print "Add Folder… cancelled"
        z = ui.write(win, studio_shell_qt.part_name_field(), args[3] + "/nowhere")
        G.answer = ""
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("open-folder"), "press")
        print "  a typed path that is not a folder is no start; the chooser: " + qt_dialog_said(args[3])
        print "  action=" + G.last_action + " -- " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "Add File…, answered with a file outside every folder"
        loose = args[3] + "/../qtview_open_loose.txt"
        lf{file} = loose
        write(lf, "a loose note" + chr(10))
        z = ui.write(win, studio_shell_qt.part_name_field(), "")
        G.answer = loose
        G.dialog_seen = nothing
        z = ui.invoke(win, qt_item("add-file"), "press")
        print "  the chooser: " + qt_dialog_said(args[3])
        print "  action=" + G.last_action + ", tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "Remove from workspace, from the loose file's own menu"
        z = ui.right_click(win, studio_shell_qt.part_browser(), qt_row_of("file", "qtview_open_loose.txt"))
        z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
        z = ui.invoke(win, qt_ctx("remove-file"), "press")
        print "  action=" + G.last_action + ", the file is still there: " + string(exists(lf)) + ", tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        x = timer.stop(answering)

        ' A LEFT CLICK ON A ROW, for real (`ui.click`, a press and a release
        ' where a mouse would land). Until it existed, single-click-opens was
        ' the one handler no tier could reach (CLAUDE.md, "`itemClicked` has
        ' no tier"): every tier opened rows through `activate_row` directly.
        ' And the half that makes two events necessary: an ARROW KEY moves the
        ' selection (`chosen`) and must open nothing (`activated` does not
        ' fire), or arrowing down the tree would open every file on the way.
        print "a left click on the src folder row"
        z = ui.click(win, studio_shell_qt.part_browser(), qt_row_of("dir", "src"))
        print "  action=" + G.last_action
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "a left click on inner.bas"
        z = ui.click(win, studio_shell_qt.part_browser(), qt_row_of("file", "inner.bas"))
        print "  action=" + G.last_action + ", tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print "the Down arrow on the tree: the selection moves, nothing opens"
        before = string(ui.tabs(win, studio_shell_qt.part_tabs()))
        z = qt_pick("file", ".gstudio.json")
        took = ui.key(win, studio_shell_qt.part_browser(), "Down")
        now = ui.selected(win, studio_shell_qt.part_browser())
        print "  took=" + string(took) + ", now on: " + trim(studio_ui.nav_rows(G.app)[now].label) + ", action=" + G.last_action + ", tabs unchanged: " + string(string(ui.tabs(win, studio_shell_qt.part_tabs())) = before)
        return nothing
    end if

    if mode = "run" then
        ' A RUN, READ BACK OFF THE WINDOW -- the retired `ui_gui_run`,
        ' `ui_gui_cursor` and `results_gui`, in one script. What only a window
        ' shows: the strip naming the section the CARET is in, the four output
        ' panes and the results pane after a real run, the results pane
        ' FOLLOWING the caret to a section that has not run, and the stale mark
        ' after the section that ran is edited.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "run.bas"))
        G.app = ro.app
        G.app.clock_fixed = 1000
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        ed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        for each at in [1, 3, 7]
            z = ui.set(win, ed, "caret", { line: at, column: 1 })
            G.app = qt_sync_caret(G.app)
            print "caret on line " + string(at) + "  " + ui.read(win, "run_section", "text")
        end for
        print "clicking Run Section"
        z = ui.invoke(win, "run_btn", "press")
        went = qt_tables_wait()
        print "  strip:   " + ui.read(win, "run_state", "text")
        print "  status:  " + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  prefix:  <" + ui.read(win, "prefix_body", "text") + ">"
        print "  target:  <" + ui.read(win, "target_body", "text") + ">"
        print "  errors:  " + ui.read(win, "err_head", "text") + " <" + ui.read(win, "err_body", "text") + ">"
        print "the results pane, caret on the section that ran:"
        print qt_indent(ui.read(win, "results_body", "text"))
        print "moving the caret to the first section -- the pane follows it"
        z = ui.set(win, ed, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        print qt_indent(ui.read(win, "results_body", "text"))
        print "editing the section that ran, then putting the caret back on it"
        did = studio_docs.active_doc(G.app.dm).id
        G.app = studio.edit_document(G.app, did, "print \"first\"" + chr(10) + chr(10) + "function add(a, b)" + chr(10) + "  return a + b" + chr(10) + "end function" + chr(10) + chr(10) + "print add(2, 4)" + chr(10))
        z = qt_redraw()
        z = ui.set(win, ed, "caret", { line: 7, column: 1 })
        G.app = qt_sync_caret(G.app)
        z = qt_redraw()
        print qt_indent(ui.read(win, "results_body", "text"))
        return nothing
    end if

    if mode = "inline" then
        ' RESULTS UNDER THEIR SECTIONS, read back off the editor (gBASIC
        ' §0.38). `ui.blocks(win, part)` answers what Qt holds -- the line
        ' each block is on NOW, as laid out -- never what was sent. And the
        ' editor's text is read back after every step, because the whole
        ' promise is that a result is display and never source.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "nb.bas"))
        G.app = ro.app
        G.app.clock_fixed = 1000
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        did = studio_docs.active_doc(G.app.dm).id
        ed = studio_shell_qt.part_editor(did)
        text0 = ui.read(win, ed, "text")
        print "this gBASIC draws blocks: " + string(G.app.qt_blocks_ok)
        print "before any run: " + qt_inline_report(win, ed)
        for each at in [1, 5, 11, 15]
            z = ui.set(win, ed, "caret", { line: at, column: 1 })
            G.app = qt_sync_caret(G.app)
            z = ui.invoke(win, "run_btn", "press")
            if at = 5 then
                print "while sec-2 runs: " + qt_inline_report(win, ed)
            end if
            went = qt_tables_wait()
        end for
        print "after running all four: " + qt_inline_report(win, ed)
        print "  the text is untouched: " + string(ui.read(win, ed, "text") = text0) + ", unsaved: " + string(studio_docs.is_dirty(studio_docs.active_doc(G.app.dm)))
        ' HOVERING (gBASIC 8b618550): the pointer rested on a word, and the
        ' tip shown -- a variable's value from its section's last run, none
        ' for a function's name, none where the run failed before any capture.
        print "hovering"
        for each h in [{ line: 8, column: 2, what: "rows" }, { line: 5, column: 25, what: "twice" }, { line: 15, column: 1, what: "y" }]
            tip = ui.hover(win, ed, h.line, h.column)
            if tip = "" then
                tip = "(no tip)"
            end if
            print "  on " + h.what + " at " + string(h.line) + ":" + string(h.column) + ":"
            print qt_indent(qt_indent(tip))
        end for
        print "the collapse control"
        z = ui.block_press(win, ed, "res-sec-2", "collapse")
        print "  pressed once: " + G.last_action + " -> " + qt_inline_report(win, ed)
        z = ui.block_press(win, ed, "res-sec-2", "click")
        print "  a click on the body changes nothing: " + qt_inline_report(win, ed)
        z = ui.block_press(win, ed, "res-sec-2", "collapse")
        print "  pressed again: " + G.last_action + " -> " + qt_inline_report(win, ed)
        print "a line added at the top: every block is one line lower"
        G.app = studio.edit_document(G.app, did, "' a heading" + chr(10) + text0)
        z = qt_redraw()
        print "  " + qt_inline_report(win, ed)
        print "Settings > Show results under sections"
        z = ui.invoke(win, qt_item("show-inline"), "press")
        print "  " + G.last_action + ": " + qt_inline_report(win, ed) + ", checked=" + string(ui.read(win, qt_item("show-inline"), "checked"))
        z = ui.invoke(win, qt_item("show-inline"), "press")
        print "  " + G.last_action + ": " + qt_inline_report(win, ed) + ", checked=" + string(ui.read(win, qt_item("show-inline"), "checked"))
        print "a theme change rebuilds the editor, and the blocks are sent to the new one"
        th = "theme-dark"
        if studio_ui.theme_of(G.app) = "dark" then
            th = "theme-system"
        end if
        z = ui.invoke(win, qt_item(th), "press")
        ed = studio_shell_qt.part_editor(did)
        print "  " + G.last_action + ": " + qt_inline_report(win, ed)

        ' THE TABLE UNDER A SECTION, pressed for real (the user's design): the
        ' corner turns it TALL and back, the grip keeps a dragged height, and
        ' the title pops the table out into the grid window.
        tb = "res-sec-2-rows"
        print "the table: " + qt_table_block(win, ed, tb)
        z = ui.block_press(win, ed, tb, "corner")
        print "  the corner: " + G.last_action + " -> " + qt_table_block(win, ed, tb)
        z = ui.block_press(win, ed, tb, "corner")
        print "  and again: " + G.last_action + " -> " + qt_table_block(win, ed, tb)
        z = ui.block_press(win, ed, tb, "resize", "120")
        print "  the grip dragged 120 down: " + G.last_action + ", kept: " + json_encode(studio_ui.inline_plan(G.app).heights)
        z = ui.block_press(win, ed, tb, "title")
        print "  the title: " + G.last_action + ", the grid window open: " + string(qt_np_open(G.tablewin))
        if qt_np_open(G.tablewin) then
            print "    " + ui.read(G.tablewin, "grid_caption", "text")
            z = ui.close(G.tablewin)
        end if
        return nothing
    end if

    if mode = "opentable" then
        ' OPEN TABLE opens THAT block's result, wherever the caret is. Two
        ' sections each make a table; the caret goes to a third section, and
        ' each table's Open Table button is pressed in turn -- the grid window must show
        ' the table under the block pressed (its caption and its first and
        ' last rows, read back off the grid), never the caret's section's.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "two.bas"))
        G.app = ro.app
        G.app.clock_fixed = 1000
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        did = studio_docs.active_doc(G.app.dm).id
        ed = studio_shell_qt.part_editor(did)
        for each at in [qt_line_of(ed, "people = []"), qt_line_of(ed, "cities = []"), qt_line_of(ed, "print \"done\"")]
            z = ui.set(win, ed, "caret", { line: at, column: 1 })
            G.app = qt_sync_caret(G.app)
            z = ui.invoke(win, "run_btn", "press")
            went = qt_tables_wait()
        end for
        print "after the three runs: " + qt_inline_report(win, ed)
        ' Each table opened with the caret in the OTHER table's section -- the
        ' case where "the caret's table" and "the block pressed" disagree --
        ' and once more with the caret in a section with no table at all.
        for each p in [{ name: "people", caret: "cities = []" }, { name: "cities", caret: "people = []" }, { name: "people", caret: "print \"done\"" }]
            name = p.name
            z = ui.set(win, ed, "caret", { line: qt_line_of(ed, p.caret), column: 1 })
            G.app = qt_sync_caret(G.app)
            print "the caret is in: " + ui.read(win, "run_section", "text")
            tb = ""
            for each b in ui.blocks(win, ed)
                if ends_with(b.id, "-" + name) then
                    tb = b.id
                end if
            end for
            print "Open Table on the " + name + " block"
            z = ui.block_press(win, ed, tb, "act", "open-table")
            print "  " + G.last_action + ", the grid window open: " + string(qt_np_open(G.tablewin))
            if qt_np_open(G.tablewin) then
                g = studio_shell_qt.part_grid()
                n = ui.rows(G.tablewin, g)
                print "    " + ui.read(G.tablewin, "grid_caption", "text")
                print "    first: " + ui.cell(G.tablewin, g, 0, "c0") + " | last: " + ui.cell(G.tablewin, g, n - 1, "c0")
                z = ui.close(G.tablewin)
            end if
            print "  the caret has not moved: " + ui.read(win, "run_section", "text")
        end for
        return nothing
    end if

    if mode = "prose" then
        ' DOCUMENTATION COMMENTS AS PROSE, read back off the editor: the
        ' blocks Qt holds and the folds it holds, after every step, and the
        ' text, which must never move -- the comments are the file.
        rows = studio_ui.nav_rows(G.app)
        ro = studio_ui.activate_row(G.app, rows, studio_qt_row_index(rows, "file", "prose.bas"))
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        did = studio_docs.active_doc(G.app.dm).id
        ed = studio_shell_qt.part_editor(did)
        text0 = ui.read(win, ed, "text")
        G.app = qt_sync_caret(G.app)
        c = ui.read(win, ed, "caret")
        print "opened, the caret on line " + string(c.line) + ", in the first run: " + qt_prose_report(win, ed)
        z = ui.set(win, ed, "caret", { line: 8, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "the caret on code, line 8: " + qt_prose_report(win, ed)
        print "  the text is untouched: " + string(ui.read(win, ed, "text") = text0) + ", unsaved: " + string(studio_docs.is_dirty(studio_docs.active_doc(G.app.dm)))
        z = ui.set(win, ed, "caret", { line: 6, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "the caret into the second run: " + qt_prose_report(win, ed)
        z = ui.set(win, ed, "caret", { line: 8, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "a click on the first run's prose"
        z = ui.block_press(win, ed, "doc-1", "click")
        c = ui.read(win, ed, "caret")
        print "  the caret is on line " + string(c.line) + ": " + qt_prose_report(win, ed)
        z = ui.set(win, ed, "caret", { line: 8, column: 1 })
        G.app = qt_sync_caret(G.app)
        ' PROSE HAS NO HEADER (gBASIC ace47a0d, 2026-12-08), so nothing on it
        ' collapses: the collapse control this tier pressed here is gone.
        print "a paragraph typed at the top, as the editor would: the prose moves with its lines"
        G.app = studio.edit_document(G.app, did, "'' A new paragraph." + chr(10) + chr(10) + text0)
        z = qt_redraw()
        z = ui.set(win, ed, "caret", { line: 10, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "  " + qt_prose_report(win, ed)
        G.app = studio.edit_document(G.app, did, text0)
        z = qt_redraw()
        z = ui.set(win, ed, "caret", { line: 8, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "Settings > Show documentation comments as prose"
        z = ui.invoke(win, qt_item("show-prose"), "press")
        print "  " + G.last_action + ": " + qt_prose_report(win, ed) + ", checked=" + string(ui.read(win, qt_item("show-prose"), "checked"))
        z = ui.invoke(win, qt_item("show-prose"), "press")
        print "  " + G.last_action + ": " + qt_prose_report(win, ed) + ", checked=" + string(ui.read(win, qt_item("show-prose"), "checked"))
        print "a theme change rebuilds the editor, and the prose is sent to the new one"
        th = "theme-dark"
        if studio_ui.theme_of(G.app) = "dark" then
            th = "theme-system"
        end if
        z = ui.invoke(win, qt_item(th), "press")
        ed = studio_shell_qt.part_editor(did)
        print "  " + G.last_action + ": " + qt_prose_report(win, ed)
        print "  the text is untouched: " + string(ui.read(win, ed, "text") = text0)
        print "File > Export as Markdown"
        z = ui.invoke(win, qt_item("export-md"), "press")
        print "  " + G.last_action + ": " + studio_ui.action_notice(G.last_action, G.last_detail)
        mdf{file} = studio_ui.export_path(studio_docs.active_doc(G.app.dm).path)
        md = read(mdf)
        print "  the status line says so: " + string(ui.read(win, studio_shell_qt.part_status(), "text") = studio_ui.action_notice(G.last_action, G.last_detail))
        print "  its first paragraph: " + split(md, chr(10))[2]
        print "  the text is untouched: " + string(ui.read(win, ed, "text") = text0)
        mdoc = studio_docs.active_doc(G.app.dm)
        print "  it opened as the active tab: " + mdoc.display_name + ", the tab shows it: " + string(ui.read(win, studio_shell_qt.part_editor(mdoc.id), "text") = md)
        G.app = studio.set_active_document(G.app, did)
        z = qt_redraw()
        print "File > Export as Measured Program"
        msf{file} = studio_ui.measured_path(studio_docs.active_doc(G.app.dm).path)
        z = ui.invoke(win, qt_item("export-measured"), "press")
        print "  " + G.last_action + ": " + studio_ui.action_notice(G.last_action, G.last_detail)
        print "  its block opens: " + split(read(msf), chr(10))[2]
        print "  and is the active tab: " + studio_docs.active_doc(G.app.dm).display_name
        print "  the status line says so: " + string(ui.read(win, studio_shell_qt.part_status(), "text") = studio_ui.action_notice(G.last_action, G.last_detail))
        return nothing
    end if

    if mode = "cold" then
        ' New Project's default folder is this test's own home, never the
        ' person's ~/projects: these tiers press Create with the defaults.
        G.app = studio_ui.set_projects_dir(G.app, G.app.paths.home + "/projects").app
        ' A COLD HOME TO A FILE IN THE BROWSER -- the retired `ui_gui_cold`. The
        ' one path in this application that cannot be allowed to break: nothing
        ' at all, New Project as the way in, and a project with a file to click.
        print "-- a cold home --"
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        print "  tabs: " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        ' BYTE BEAVER (2026-12-08): the header's mark and the welcome page's
        ' portrait, read back off the pictures -- the leaf, since the path is
        ' this checkout's.
        print "  header picture: " + studio_ui._leaf(ui.read(win, studio_shell_qt.part_brand_pic(), "file"))
        print "  welcome picture: " + studio_ui._leaf(ui.read(win, studio_shell_qt.part_welcome_pic(), "file"))
        print "pressing Help > About, then its Close"
        z = ui.invoke(win, qt_item("about"), "press")
        print "  open=" + string(ui.is_open(G.aboutwin)) + "  picture: " + studio_ui._leaf(ui.read(G.aboutwin, "about_pic", "file"))
        print "  " + ui.read(G.aboutwin, "about_name", "text")
        z = ui.invoke(G.aboutwin, "about_close", "press")
        print "  closed=" + string(not ui.is_open(G.aboutwin))
        ' The welcome page's own button, which presses what the menu item does.
        print "pressing New Project, on the welcome page"
        z = ui.invoke(win, "welcome_new", "press")
        print "  its window is open=" + string(qt_np_is_open())
        print "pressing Create, with the window's defaults"
        z = ui.invoke(G.npwin, "np_create", "press")
        print "  action=" + G.last_action + ", window closed=" + string(not qt_np_is_open())
        print "-- after New Project --"
        print qt_indent(join(qt_nav_cells(win), chr(10)))
        return nothing
    end if

    if mode = "git" then
        ' GIT, QUIET AND ENGAGED (STU-11), the retired `ui_gui_git` script: a
        ' project that is not a repository, then one that is, adopted the way
        ' the name field does it. The claim is about ABSENCE -- someone who does
        ' not use git never sees it -- and that is only checkable in a window.
        gd = studio_shell_qt.part_side_dock("git")
        print "a project that is NOT a repository:"
        print "  pane visible: " + string(ui.read(win, gd, "visible"))
        print "opening a repository as a second project, with Open Folder…'s chooser"
        answering = timer.every(0.05)
        watch(timer.ticks)
            while count(timer.ticks) > 0
                ev = take_first(timer.ticks)
                z = qt_answer_dialog()
            end while
        end watch
        G.answer = args[3]
        z = ui.invoke(win, qt_item("open-folder"), "press")
        x = timer.stop(answering)
        print "  action=" + G.last_action
        print "  pane visible: " + string(ui.read(win, gd, "visible"))
        print "what the pane says:"
        print qt_indent(replace(ui.read(win, "git_body", "text"), args[3], "<the repository>"))
        print "and the status bar: " + replace(studio_ui.git_label(G.app), studio_ui._leaf(args[3]), "<its folder>")
        return nothing
    end if

    if mode = "tables" then
        ' THE TABLES PANE AND THE GRID WINDOW, driven end to end (STU-8). The
        ' fixture's `tabular.bas` builds 1,200 records; the run keeps a SAMPLE
        ' of them, so the first open is a sample that says so, and Fetch
        ' re-runs the section to put the whole table on disk.
        '
        ' What it asserts is what the GTK tier asserted plus what that one
        ' could not see: the CELLS. A grid whose column mapping or row offset
        ' was wrong would show plausible text under the wrong heading, and the
        ' row numbers in the fixture's own data are what make that visible.
        rows = studio_ui.nav_rows(G.app)
        at = studio_qt_row_index(rows, "file", "tabular.bas")
        ro = studio_ui.activate_row(G.app, rows, at)
        G.app = ro.app
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "-- before any run --"
        print "  tables under the section: " + string(count(qt_table_blocks(win)))
        r = studio_ui.run_section(G.app, 0, 0)
        G.app = r.app
        print "-- Run: " + r.action
        went = qt_tables_wait()
        print "  finished: " + went
        print "  tables under the section: " + join(qt_table_blocks(win), " | ")

        print "-- Open Table, on the table's bar, opens the grid window --"
        z = qt_open_table_block(win, "rows")
        print "  action:  " + G.last_action
        z = qt_tables_report()

        print "-- Fetch all rows, in that window, which RUNS THE SECTION AGAIN --"
        z = ui.invoke(G.tablewin, studio_shell_qt.part_grid_fetch(), "press")
        print "  action:  " + G.last_action + " (" + G.last_detail + ")"
        went = qt_tables_wait()
        print "  finished: " + went + ", and the window opened again on the whole table"
        z = qt_tables_report()
        print "  a whole table offers no Fetch: " + string(not qt_has_part(G.tablewin, studio_shell_qt.part_grid_fetch()))
        ' AND THE TABLE UNDER THE SECTION is the whole table now, asking for
        ' its cells (gBASIC 26d0ee26): Qt asked for some, and the cell
        ' function answers the export's last row.
        G.block_asks = 0
        z = qt_redraw()
        z = ui.capture(win, args[1] + "/asked.png", {})
        tb = qt_table_blocks(win)[0]
        src = G.app.inline_srcs[tb]
        print "  under the section: " + tb + " holds " + string(src.known) + " rows; Qt asked for cells: " + string(G.block_asks > 0)
        print "    its last row: " + qt_block_cell(src.known - 1, 0, tb) + " | " + qt_block_cell(src.known - 1, 1, tb)
        doc = studio_docs.active_doc(G.app.dm)
        z = ui.block_press(win, studio_shell_qt.part_editor(doc.id), tb, "corner")
        G.block_asks = 0
        z = ui.capture(win, args[1] + "/asked.png", {})
        print "  the corner: " + G.last_action + "; Qt asked the tall view for cells: " + string(G.block_asks > 0) + ", its first field: " + qt_block_row_name(0, tb) + " (" + qt_block_row_align(0, tb) + ")"
        z = ui.block_press(win, studio_shell_qt.part_editor(doc.id), tb, "corner")

        print "-- a section with nothing tabular has no table under it --"
        z = ui.close(G.tablewin)
        G.app.dm = studio_docs.edit(G.app.dm, studio_docs.active_doc(G.app.dm).id, "x = 1" + chr(10))
        G.app = studio_view_qt.render(win, G.app, "")
        r = studio_ui.run_section(G.app, 0, 0)
        G.app = r.app
        went = qt_tables_wait()
        print "  tables under the section: " + string(count(qt_table_blocks(win)))
        return nothing
    end if

    if mode = "probe" then
        ' A headless tier's mode: everything above has happened for real,
        ' offscreen, so print what the window is holding and stop. No loop,
        ' because a loop needs somebody to close the window and offscreen has
        ' no window manager.
        print "-- the Qt shell, opened and rendered --"
        print "  title:    " + ui.read(win, studio_shell_qt.window_name(), "title")
        print "  status:   " + ui.read(win, studio_shell_qt.part_status(), "text")
        ' A TREE, not a table, so there is no `rowCount` to read -- and asking
        ' it for the DEPTH of a row is the better assertion anyway: a populate
        ' that ignored the depth builds a flat tree whose every name, index,
        ' selection and heading reads back correctly, so the depth is the one
        ' thing nothing else in this probe can see.
        print "  rows:     " + string(count(studio_ui.nav_rows(G.app)))
        print "  heading:  " + ui.heading(win, studio_shell_qt.part_browser(), 0)
        i = 0
        for each nr in studio_ui.nav_rows(G.app)
            cell = ui.cell(win, studio_shell_qt.part_browser(), i, "text")
            print "    " + string(ui.depth(win, studio_shell_qt.part_browser(), i)) + " [" + studio_qt_scrub(cell, G.app) + "]"
            i = i + 1
        end for
        print "  tabs:     " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print "  section:  " + ui.read(win, "run_section", "text")
        print "  state:    [" + ui.read(win, "run_state", "text") + "]"
        print "  standing: [" + ui.read(win, "run_standing", "text") + "]"
        print "  run all:  " + string(ui.read(win, "run_all_btn", "visible"))
        print "  snippets: " + string(ui.read(win, "snippet_btn", "visible"))
        print "  prefix:   [" + ui.read(win, "prefix_body", "text") + "]"
        print "  target:   [" + ui.read(win, "target_body", "text") + "]"
        print "  errors:   " + ui.read(win, "err_head", "text") + " [" + ui.read(win, "err_body", "text") + "]"
        print "  results:  [" + studio_qt_first_line(ui.read(win, "results_body", "text")) + "]"
        ' THE BRANCH PANE IS A TABLE now, so there is no body to read: its
        ' rows are what it holds, and a row is `studio_ui.branch_line`.
        print "  branches: " + string(qt_branch_cells(win))
        print "  git:      [" + ui.read(win, "git_body", "text") + "]"
        print "  dark is checked: " + string(ui.read(win, studio_shell_qt.part_item("theme-dark"), "checked"))

        print "-- the furniture: which EDGE did each dock land on? --"
        ' ASKED OF THE WINDOW (`dockWidgetArea`) rather than of anything we
        ' remembered when the pane was built -- which is the rule `qt.at` and
        ' `qt.pane` already follow, and it is load-bearing here: a pane in the
        ' wrong area is INVISIBLE from the language otherwise, since every part
        ' inside it reads back by name whichever edge it ended up on and
        ' `visible` is true either way.
        print "  " + padto_qt("files", 10) + ui.dock(win, studio_shell_qt.part_browser_dock()).area
        print "  " + padto_qt("console", 10) + ui.dock(win, studio_shell_qt.part_console_dock()).area
        for each sp in studio_shell_qt.side_panes()
            d = ui.dock(win, studio_shell_qt.part_side_dock(sp.id))
            print "  " + padto_qt(sp.id, 10) + d.area + ", tabbed with " + string(d.tabbed_with)
        end for
        print "  (Qt TABS the docks sharing an edge, which is what stops the"
        print "   last of five panes sitting below the fold)"
        print "-- and the toolbar's items are QActions with real icons --"
        for each ti in [studio_shell_qt.part_save(), "tb_reload", "tb_open_folder", "tb_new_file", "tb_new_folder"]
            print "  " + padto_qt(ti, 16) + "icon=" + string(ui.has_icon(win, ti))
        end for
        print "-- the layout round-trips, which is what a dragged dock needs --"
        blob = ui.layout(win)
        print "  saved:    " + string(count(blob) > 0) + " (base64, because the blob is not UTF-8)"
        print "  restored: " + string(ui.restore_layout(win, blob))
        print "  a blob it does not know is REPORTED, not raised: " + string(ui.restore_layout(win, "bm90aGluZw=="))

        ' AND THEN A DOCUMENT OPENS, through the same `studio_ui.activate_row`
        ' a browser click calls -- so this half asserts the row model reaching
        ' the window as well as the render. One tier rather than two, because
        ' the cold state and the one-document state are the same code path with
        ' different data, and a tier that only ever sees an empty window is the
        ' STU-2B dead end wearing a golden.
        print "-- a browser row activated, exactly as a click would --"
        rows = studio_ui.nav_rows(G.app)
        at = studio_qt_row_index(rows, "file", "main.bas")
        r = studio_ui.activate_row(G.app, rows, at)
        G.app = r.app
        print "  action:   " + r.action
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "  title:    " + ui.read(win, studio_shell_qt.window_name(), "title")
        print "  status:   " + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  tabs:     " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print "  on top:   " + string(ui.read(win, studio_shell_qt.part_tabs(), "index"))
        print "  section:  " + ui.read(win, "run_section", "text")
        doc = studio_docs.active_doc(G.app.dm)
        ed = studio_shell_qt.part_editor(doc.id)
        print "  " + ed + ": [" + replace(ui.read(win, ed, "text"), chr(10), " / ") + "]"
        print "  highlighted as: " + ui.highlighting(win, ed).language
        ' `line_numbers` is a CONSTRUCTION option and not a Q_PROPERTY, so it
        ' has its own reader -- which also answers the margin's width, and
        ' `unknown` for a part that has no margin at all.
        print "  margin:         " + string(ui.gutter(win, ed).line_numbers) + " numbers, " + string(ui.gutter(win, ed).marks) + " marks"
        ' THE GUTTER, which is the second thing gBASIC built for this consumer
        ' by name. `section` is the whole notebook affordance -- a cell
        ' boundary is otherwise invisible -- and the lines are 1-based here
        ' where `studio_ui` keeps them 0-based for a Gtk.TextBuffer.
        print "  section marks:  " + string(ui.marks(win, ed, "section"))
        print "  error marks:    " + string(ui.marks(win, ed, "error"))
        ' THE BRANCH PANE POPULATES once there is a section to branch at --
        ' cold it is empty, because a branch point is a section and there was
        ' no document. `*` is the selected one and `+` is the row that makes a
        ' new one, which is why this pane had to be a table and not a memo.
        print "  branches:       " + string(qt_branch_cells(win))
        z = ui.select(win, studio_shell_qt.part_branches(), 0)
        print "  chose Baseline: " + G.last_action

        ' AND EDITED IN THE MODEL, which is where the marker comes from. The
        ' caption moves and the editor is NOT rebuilt -- the one claim the
        ' reconcile exists to support, asserted here against the real shell
        ' rather than against a fixture.
        print "-- edited in the model --"
        G.app.dm = studio_docs.edit(G.app.dm, doc.id, "print \"typed\"" + chr(10))
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "saved nothing; this is a probe")
        print "  tabs:     " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print "  title:    " + ui.read(win, studio_shell_qt.window_name(), "title")
        print "  status:   " + ui.read(win, studio_shell_qt.part_status(), "text")
        print "  " + ed + ": [" + replace(ui.read(win, ed, "text"), chr(10), " / ") + "]"

        ' AND A FILE THAT DOES NOT PARSE, which is the half of the gutter that
        ' matters: the run strip says only that a file is broken, and the
        ' margin says WHICH LINE. Edited in the model so the parse fails and
        ' the sections survive -- `studio_sections._apply` keeps the
        ' last-known-good set, which is why a document can fail to parse and
        ' still have a full list of sections.
        print "-- and with a syntax error in it --"
        G.app.dm = studio_docs.edit(G.app.dm, doc.id, "program main(args)" + chr(10) + "  print (((" + chr(10) + "end program" + chr(10))
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        print "  parses:        " + string(studio_ui.parses(studio_ui.view_for(G.app).st))
        print "  error marks:   " + string(ui.marks(win, ed, "error"))
        print "  section marks: " + string(ui.marks(win, ed, "section"))
        print "  errors pane:   " + studio_qt_first_line(ui.read(win, "err_body", "text"))

        z = ui.close(win)
        return nothing
    end if

    ' A SECOND LAUNCH OVER A HOME THAT HAS BEEN USED, which is the one state
    ' every other tier here skips -- and the state in which this entry point
    ' did not work at all.
    '
    ' All thirteen Qt tiers `rm -rf` their home first, so all thirteen were
    ' testing a FIRST launch. `app.dm` was reaching this program only as a side
    ' effect of `create_registered_workspace`, which `studio.startup` calls
    ' only when there is no workspace yet, so an empty home got a document
    ' manager by accident and a real one got none: `unknown record field: dm`
    ' out of `studio_ui.tab_rows`, before the window was even built. Reported
    ' by the user, who was the first person ever to open Studio twice.
    '
    ' SO THIS MODE PERSISTS ON ITS WAY OUT, and the tier runs it TWICE against
    ' one home. The second run is the assertion; the first exists to leave
    ' something behind for it to find.
    if mode = "reopen" then
        print "-- the home as it arrived --"
        print "  workspace present:  " + string(G.app.model.workspace != nothing)
        print "  documents restored: " + string(count(G.app.dm.docs))
        print "-- the window, built from that model --"
        print "  opened:   " + string(ui.is_open(win))
        print "  tabs:     " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
        print "  title:    " + studio_qt_scrub(ui.read(win, studio_shell_qt.window_name(), "title"), G.app)
        print "  rows:     " + string(count(studio_ui.nav_rows(G.app)))
        ' THE ARRANGEMENT the last launch left: launch 1 floats the Files dock
        ' before it closes, so launch 2 answering `true` is a CHANGED layout
        ' surviving a relaunch -- not only the default being rebuilt (the
        ' retired `ui_gui_layout`'s claim, for dividers it dragged).
        print "  files dock floating: " + string(ui.dock(win, studio_shell_qt.part_browser_dock()).floating)
        ' A RESTORED editor is built by `qt.open`, not by a refresh, so its
        ' handlers come from the window record (`with_editor_handlers`) -- the
        ' one path the press tier, which starts from nothing open, cannot reach.
        if count(G.app.dm.docs) > 0 then
            rdoc0 = studio_docs.active_doc(G.app.dm)
            took = ui.scroll(win, studio_shell_qt.part_editor(rdoc0.id), 1, "ctrl")
            print "  Ctrl+wheel on the editor ui.open built: claimed=" + string(took) + ", " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
            print "  ... and a change raises its changed: " + string(qt_changed_reaches(studio_shell_qt.part_editor(rdoc0.id)))
            z = ui.invoke(win, qt_item("text-reset"), "press")
        end if

        ' OPEN ONE FILE, so the next launch has a document to restore and the
        ' `_reload_docs` half is exercised rather than assumed.
        rows = studio_ui.nav_rows(G.app)
        at = studio_qt_row_index(rows, "file", "main.bas")
        if at >= 0 then
            r = studio_ui.activate_row(G.app, rows, at)
            G.app = r.app
            nav = studio_ui.nav_rows(G.app)
            G.app = studio_view_qt.render(win, G.app, "")
            print "-- with main.bas open --"
            print "  action:   " + r.action
            print "  tabs:     " + string(ui.tabs(win, studio_shell_qt.part_tabs()))
            doc = studio_docs.active_doc(G.app.dm)
            ed = studio_shell_qt.part_editor(doc.id)
            print "  gutter:   " + string(ui.gutter(win, ed).line_numbers)
            print "  language: " + ui.highlighting(win, ed).language
        end if

        ' THE THEME, which is the other half of what the user reported. The
        ' sheet is the application's and needs no part to ask about.
        print "-- the application's own sheet --"
        print "  setting:      " + studio_ui.theme_of(G.app)
        print "  dark applied: " + string(qt_theme_is_set())
        ' THE WINDOW'S TEXT SIZE across a launch: the first run sets it, the
        ' second starts with it, applied right after the window opens.
        print "  window text at launch: " + studio_ui.zoom_label(studio_ui.window_zoom(G.app)) + ", the status line at " + string(round(ui.read(win, studio_shell_qt.part_status(), "font_size") / G.app["qt_ui_base"] * 20) * 5) + "%"
        ' AND THE WHOLE LOOP, pressed rather than reasoned about: the menu item
        ' goes through the same `qt_theme_to` a click calls, the sheet lands on
        ' the QApplication, the setting is written, and the SECOND run of this
        ' mode starts dark -- which is what makes "the theme does nothing" a
        ' thing a tier can catch next time.
        '
        ' What is NOT asserted is how it looks. A wrong Qt selector is ignored
        ' in silence exactly as a wrong GTK node name is, so this says the
        ' sheet is set and is the one we meant, and no more than that.
        pressed = qt_theme_to("dark")
        print "  after Dark:   " + G.last_action + " — " + G.last_detail
        if studio_ui.window_zoom(G.app) = studio_ui.default_zoom() then
            z = on_qt_ui_bigger()
            print "  window text:  " + studio_ui.action_notice(G.last_action, G.last_detail)
        end if
        print "  theme set:    " + string(qt_theme_is_set())
        print "  it is OURS:   " + string(qt_theme_is_ours())
        print "  the editor is drawn in it: " + string(ui.read(win, studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id), "colors").base = studio_style.dark_base())
        print "  editor would be built: " + studio_style.qt_source_theme(studio_ui.theme_of(G.app))
        print "  toolbar style:        " + string(ui.read(win, studio_shell_qt.part_toolbar(), "toolbar_shows"))
        print "  every toolbar icon arrived: " + string(qt_all_icons(win))
        ' AND THE REBUILT EDITOR, which is the load-bearing half. Pressing Dark
        ' renames every page, so `qt.refresh` builds a new `source` -- and the
        ' three things that must survive that are the text (written back from
        ' the model), the margin (a construction option, so it has to be in the
        ' rebuilt record) and the highlighter. An editor that came back empty
        ' or without its gutter would be the reconcile defect this conversion
        ' already met once, arriving through the theme.
        if at >= 0 then
            doc2 = studio_docs.active_doc(G.app.dm)
            ed2 = studio_shell_qt.part_editor(doc2.id)
            print "  after the rebuild, the editor still holds its text: " + string(len(ui.read(win, ed2, "text")) > 0)
            ' A rebuilt editor is a NEW widget, so its wheel handler has to
            ' arrive with it -- the refresh connects what it builds.
            took = ui.scroll(win, ed2, 1, "ctrl")
            print "  ... Ctrl+wheel reaches it: claimed=" + string(took) + ", " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
            print "  ... a change raises its changed: " + string(qt_changed_reaches(ed2))
            z = ui.invoke(win, qt_item("text-reset"), "press")
            print "  ... its margin:    " + string(ui.gutter(win, ed2).line_numbers)
            print "  ... its language:  " + ui.highlighting(win, ed2).language
        end if

        ' AND BOTH WAYS. A theme that only goes dark is half a control, and the
        ' toolbar's icons have to come BACK under "Follow the desktop" -- there
        ' is no sheet then, the palette is the platform's, and an icon is the
        ' better affordance when it can be seen.
        print "-- and Follow the desktop puts it all back --"
        back = qt_theme_to("system")
        print "  action:        " + G.last_action
        print "  theme cleared: " + string(not qt_theme_is_set())
        print "  toolbar style: " + string(ui.read(win, studio_shell_qt.part_toolbar(), "toolbar_shows"))
        print "  every icon arrived: " + string(qt_all_icons(win))
        print "  editor built:  " + studio_style.qt_source_theme(studio_ui.theme_of(G.app))
        ' Back to dark, so the NEXT launch of this mode starts themed -- which
        ' is what the second block of this tier's golden asserts.
        again = qt_theme_to("dark")
        print "  and back to dark for the next launch: " + G.last_action

        z = ui.set(win, studio_shell_qt.part_browser_dock(), "floating", true)
        z = ui.close(win)
        ' PERSISTED, unlike `probe` and `press`, because the whole point of
        ' this mode is what the NEXT launch finds -- and `persist`, not
        ' `shutdown`, for the reason the exit path below now states.
        saved = studio.persist(G.app)
        print "  persisted:    " + string(count(saved) > 0)
        return nothing
    end if

    if mode = "press" then
        ' New Project's default folder is this test's own home, never the
        ' person's ~/projects: these tiers press Create with the defaults.
        G.app = studio_ui.set_projects_dir(G.app, G.app.paths.home + "/projects").app
        ' PRESSING EVERY CONTROL, FOR REAL, WITH NO DISPLAY.
        '
        ' This is what replaces `ui_gui_menus` and `ui_gui_name`, and it is
        ' better than what it replaces in one specific way: `ui.invoke(win,
        ' item, "press")` fires a QAction the way a person does, where a
        ' `Gtk.Button` inside a popover that has never been shown silently
        ' ignores `activate()` -- which cost STU-16 two rounds and is why the
        ' GTK tier has to pop each menu up first.
        print "-- the name field is where every naming action reads from --"
        z = ui.write(win, studio_shell_qt.part_name_field(), "from_the_menu.bas")
        print "  typed: " + ui.read(win, studio_shell_qt.part_name_field(), "text")

        print "-- a browser row SELECTED, which does not activate --"
        picked = qt_pick("dir", "src")
        print "  action: " + G.last_action + " | " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)

        print "-- New File, from the menu --"
        z = ui.invoke(win, qt_item("new-file"), "press")
        print "  action: " + G.last_action + " | " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)
        print "  the field was consumed: [" + ui.read(win, studio_shell_qt.part_name_field(), "text") + "]"

        print "-- Delete Selected still arms, and the arm is keyed to the file --"
        picked = qt_pick("file", "from_the_menu.bas")
        z = ui.invoke(win, qt_item("delete"), "press")
        print "  first:  " + G.last_action + " | " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)
        z = ui.invoke(win, qt_item("delete"), "press")
        print "  second: " + G.last_action + " | " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)

        print "-- the theme, which is a CHECKABLE action and not a glyph --"
        z = ui.invoke(win, qt_item("theme-dark"), "press")
        print "  action: " + G.last_action
        print "  dark checked:   " + string(ui.read(win, qt_item("theme-dark"), "checked"))
        print "  system checked: " + string(ui.read(win, qt_item("theme-system"), "checked"))
        print "  pressing it again is not a change:"
        z = ui.invoke(win, qt_item("theme-dark"), "press")
        print "    " + G.last_action

        print "-- the editor's text size, on the ladder --"
        for each a in ["text-bigger", "text-bigger", "text-smaller", "text-reset"]
            z = ui.invoke(win, qt_item(a), "press")
            print "  " + padto_qt(a, 14) + G.last_action + " " + G.last_detail
        end for

        print "-- Reload, which is about the FILES and not the window --"
        z = ui.invoke(win, qt_item("reload"), "press")
        print "  action: " + G.last_action

        print "-- Save with nothing open refuses by name --"
        z = ui.invoke(win, studio_shell_qt.part_save(), "press")
        print "  action: " + G.last_action + " | " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)

        ' RUN, PRESSED FOR REAL, WITH THE CARET DECIDING WHICH SECTION.
        '
        ' This replaces four phases of a refusal. The claim worth asserting is
        ' not "a run happened" -- it is that the caret is what CHOSE, so the
        ' caret goes somewhere specific first and the strip is read back to see
        ' that it names the section the caret is in. `run_section(app, 0, 0)`
        ' would have answered the FIRST section whatever the caret said, which
        ' is exactly the plausible wrong answer the refusal existed to avoid.
        print "-- Run, and the CARET is what picks the section --"
        z = ui.invoke(win, studio_shell_qt.part_item("new-file"), "press")
        rows = studio_ui.nav_rows(G.app)
        atf = studio_qt_row_index(rows, "file", "main.bas")
        if atf >= 0 then
            ro = studio_ui.activate_row(G.app, rows, atf)
            G.app = ro.app
            nav = studio_ui.nav_rows(G.app)
            G.app = studio_view_qt.render(win, G.app, "")
        end if
        rdoc = studio_docs.active_doc(G.app.dm)
        red = studio_shell_qt.part_editor(rdoc.id)
        ' THE FIRST KEYSTROKE IN A CLEAN FILE MUST STAY TYPED. It is the one
        ' keystroke that moves the dirty state and so takes the full redraw,
        ' and that redraw once rendered the PRE-keystroke model -- writing the
        ' old text back over the editor, every other tick, forever. Several
        ' ticks, because one would pass on an oscillation.
        print "-- typing into a clean file, and the poller leaves it typed --"
        z = ui.write(win, red, "x")
        k = 0
        seen = []
        while k < 4
            G.app = qt_sync_buffer(G.app)
            G.app = qt_sync_caret(G.app)
            seen = append(seen, "[" + ui.read(win, red, "text") + "]")
            k = k + 1
        end while
        print "  editor over four ticks: " + join(seen, " ")
        ' THE SYNC IS EVENT-DRIVEN: idle ticks read nothing; a typed change
        ' raises the editor's `changed`, and the next tick reads it once.
        z = qt_sync_when_changed(G.app)
        G.buffer_dirty = false
        G.sync_tick = 0
        before_reads = G.buffer_reads
        k = 0
        while k < 20
            G.app = qt_sync_when_changed(G.app)
            k = k + 1
        end while
        print "  twenty idle ticks read the editor " + string(G.buffer_reads - before_reads) + " times"
        z = ui.write(win, red, "xy")
        print "  a change raised the editor's changed: " + string(G.buffer_dirty)
        before_applies = G.edit_applies
        G.app = qt_sync_when_changed(G.app)
        print "  the next tick took it from the edit log: " + string(G.buffer_reads - before_reads) + " whole reads, " + string(G.edit_applies - before_applies) + " applied, the model holds [" + studio_docs.active_doc(G.app.dm).content + "]"
        k = 0
        while k < qt_sync_net_ticks()
            G.app = qt_sync_when_changed(G.app)
            k = k + 1
        end while
        print "  and the safety net, " + qt_sync_net_ticks() + " idle ticks later: " + string(G.buffer_reads - before_reads) + " reads"
        ' THE EDIT LOG'S ORACLE: real edits -- typing, a replace across lines,
        ' accented text, the editor's own undo -- each synced from the log, and
        ' the model compared with the editor's whole text, read here only to
        ' check. A mirror that drifted would disagree, or fall back to reads.
        z = ui.write(win, red, "alpha" + chr(10) + "béta" + chr(10) + "gamma")
        G.app = qt_sync_buffer(G.app)
        before_reads = G.buffer_reads
        before_applies = G.edit_applies
        G.edit_misses = []
        agree = true
        z = ui.set(win, red, "caret", { line: 2, column: 3 })
        z = ui.key(win, red, "x")
        agree = agree and qt_model_is_editor(red)
        z = ui.replace_text(win, red, { line: 1, column: 3, line2: 3, column2: 2, text: "PH" + chr(10) + "é" + chr(10) + "G" })
        agree = agree and qt_model_is_editor(red)
        z = ui.set(win, red, "caret", { line: 3, column: 1 })
        z = ui.key(win, red, "Return")
        agree = agree and qt_model_is_editor(red)
        z = ui.key(win, red, "Ctrl+Z")
        agree = agree and qt_model_is_editor(red)
        z = ui.key(win, red, "Ctrl+Z")
        agree = agree and qt_model_is_editor(red)
        z = ui.replace_text(win, red, { line: 1, column: 1, line2: 1, column2: 1, text: repeat("ü", 40) + chr(10) })
        agree = agree and qt_model_is_editor(red)
        print "  six edits through the log: the model is the editor every time: " + string(agree) + "; whole reads " + string(G.buffer_reads - before_reads) + ", applied " + string(G.edit_applies - before_applies) + ", misses " + json_encode(G.edit_misses)
        print "  title: " + studio_qt_scrub(ui.read(win, studio_shell_qt.window_name(), "title"), G.app)
        ' Two sections, so "which one" is a question with a wrong answer.
        G.app.dm = studio_docs.edit(G.app.dm, rdoc.id,
            "function one()" + chr(10) + "  return 1" + chr(10) + "end function" + chr(10) +
            chr(10) +
            "function two()" + chr(10) + "  return 2" + chr(10) + "end function" + chr(10))
        nav = studio_ui.nav_rows(G.app)
        G.app = studio_view_qt.render(win, G.app, "")
        z = ui.set(win, red, "caret", { line: 1, column: 1 })
        G.app = qt_sync_caret(G.app)
        print "  caret at line 1 — strip says: " + ui.read(win, "run_section", "text")
        z = ui.set(win, red, "caret", { line: 6, column: 3 })
        G.app = qt_sync_caret(G.app)
        print "  caret at line 6 — strip says: " + ui.read(win, "run_section", "text")
        c = ui.read(win, red, "caret")
        print "  and the caret reads back 1-based: line=" + string(c.line) + " column=" + string(c.column) + " selecting=" + string(c.selecting)
        z = ui.invoke(win, "run_btn", "press")
        print "  Run answered: " + G.last_action + " (" + G.last_detail + ")"
        print "  status: " + studio_qt_scrub(ui.read(win, studio_shell_qt.part_status(), "text"), G.app)
        ' A LINE PAST THE END IS REFUSED, naming the real length -- which is
        ' what makes `qt.caret_to` safe to drive from a diagnostic, and why
        ' `qt_go_to_stopped` checks the length rather than catching.
        on error goto next
        z = ui.set(win, red, "caret", { line: 999, column: 1 })
        if error then
            print "  a line past the end is refused, as it should be"
            error.clear()
        else
            print "  a line past the end was ACCEPTED, which it should not be"
        end if
        on error stop
        ' STOPPED, so the tier leaves no child behind it. A run launched and
        ' abandoned is a process outliving the test that made it, and this mode
        ' has no poller to finish it.
        z = ui.invoke(win, "stop_btn", "press")
        print "  stopped: " + G.last_action
        ' AND FORCE STOP, on a second run: the escalation a child that ignores
        ' the polite stop needs, pressed for real.
        z = ui.invoke(win, "run_btn", "press")
        z = ui.invoke(win, "force_btn", "press")
        print "  force-stopped: " + G.last_action

        print "-- a tab's own right-click menu acts on the tab CLICKED --"
        ' THE CLAIM IS "NOT THE ACTIVE ONE", so the tier makes sure there is a
        ' background tab to aim at and asserts the active document did not
        ' move. A menu reading `currentIndex` would pass every other line here.
        trows = studio_ui.tab_rows(G.app)
        active_id = studio_docs.active_doc(G.app.dm).id
        bg = 0 - 1
        i = 0
        for each tr in trows
            if bg < 0 then
                if tr.doc_id != active_id then
                    bg = i
                end if
            end if
            i = i + 1
        end for
        print "  the menu holds: " + join(ui.menus(win, studio_shell_qt.part_tab_menu()), ", ")
        if bg < 0 then
            print "  (no background tab -- the fixture changed under this tier)"
        else
            bgdoc = studio_docs.doc_by_id(G.app.dm, trows[bg].doc_id)
            z = ui.right_click(win, studio_shell_qt.part_tabs(), bg)
            print "  right-clicked " + bgdoc.display_name + ": shown=" + string(G.tab_ctx_shown) + ", about the clicked one=" + string(G.tab_ctx_doc = bgdoc.id)
            z = ui.invoke(win, studio_shell_qt.part_tab_menu(), "hide")
            z = ui.invoke(win, studio_shell_qt.part_tab_item("tab-copy-path"), "press")
            print "  Copy file path: " + G.last_action + " | clipboard holds that file=" + string(ui.clipboard() = bgdoc.path)
            print "  status names the whole path: " + string(ui.read(win, studio_shell_qt.part_status(), "text") = "copied " + bgdoc.path)
            print "  the active tab did not move: " + string(studio_docs.active_doc(G.app.dm).id = active_id)
            ' The ACTIVE tab holds unsaved text, so Close from its menu ARMS --
            ' through the same slot the header's Close Tab uses.
            atab = 0 - 1
            i = 0
            for each tr in studio_ui.tab_rows(G.app)
                if tr.doc_id = active_id then
                    atab = i
                end if
                i = i + 1
            end for
            z = ui.right_click(win, studio_shell_qt.part_tabs(), atab)
            z = ui.invoke(win, studio_shell_qt.part_tab_menu(), "hide")
            z = ui.invoke(win, studio_shell_qt.part_tab_item("tab-close"), "press")
            print "  Close on the unsaved tab: " + G.last_action + ", still open=" + string(studio_docs.doc_by_id(G.app.dm, active_id) != nothing)
            ' And the background one, which closes without becoming active.
            n_before = count(studio_ui.tab_rows(G.app))
            z = ui.right_click(win, studio_shell_qt.part_tabs(), bg)
            z = ui.invoke(win, studio_shell_qt.part_tab_menu(), "hide")
            z = ui.invoke(win, studio_shell_qt.part_tab_item("tab-close"), "press")
            print "  Close on " + bgdoc.display_name + ": " + G.last_action + ", tabs " + string(n_before) + " -> " + string(count(ui.tabs(win, studio_shell_qt.part_tabs()))) + ", active still the same=" + string(studio_docs.active_doc(G.app.dm).id = active_id)
        end if

        print "-- the text size reaches the EDITOR, not just the setting --"
        ' THE LADDER ABOVE ASSERTS THE SETTING, and that passed for a whole
        ' phase while no editor ever changed size -- the renderer never applied
        ' it. So this reads the FONT back off a real editor, as a ratio to the
        ' size it was built at (the desktop's, which a golden cannot hold) and to
        ' the nearest 5% (a 9pt base at 115% is 10.4pt, which reads 116), and
        ' then opens a NEW tab while zoomed, because a freshly built editor
        ' arrives at the desktop size and has to be caught by the next render.
        zdoc = studio_docs.active_doc(G.app.dm)
        zed = studio_shell_qt.part_editor(zdoc.id)
        zbase = G.app["qt_font_base"]
        for each a in ["text-bigger", "text-bigger", "text-smaller", "text-reset"]
            z = ui.invoke(win, qt_item(a), "press")
            zsize = ui.read(win, zed, "font_size")
            print "  " + padto_qt(a, 14) + G.last_detail + " -> the editor is at " + string(round(zsize / zbase * 20) * 5) + "%"
        end for
        z = ui.invoke(win, qt_item("text-bigger"), "press")
        zlabel = G.last_detail
        z = ui.write(win, studio_shell_qt.part_name_field(), "zoomed.bas")
        z = ui.invoke(win, qt_item("new-file"), "press")
        ndoc = studio_docs.active_doc(G.app.dm)
        nsize = ui.read(win, studio_shell_qt.part_editor(ndoc.id), "font_size")
        print "  a tab opened at " + zlabel + ": " + ndoc.display_name + " is at " + string(round(nsize / zbase * 20) * 5) + "%"
        z = ui.invoke(win, qt_item("text-reset"), "press")
        print "  shortcuts: " + join(ui.shortcuts(win, qt_item("text-bigger")), " or ") + " / " + join(ui.shortcuts(win, qt_item("text-smaller")), " or ") + " / " + join(ui.shortcuts(win, qt_item("text-reset")), " or ")
        ' AND PRESSED, with the editor focused, which is where a person's hands
        ' are. `qt.key` delivers the key Qt would deliver, not a physical one:
        ' a real Ctrl+Shift+= arrives as "Ctrl++" through the layout, and a
        ' plain Ctrl+= as "Ctrl+=", so those are the two pressed. Before the
        ' list, the second of them reached nothing -- the user's report.
        for each k in ["Ctrl++", "Ctrl+=", "Ctrl+-", "Ctrl+-", "Ctrl+0"]
            took = ui.key(win, zed, k)
            print "  key " + padto_qt(k, 7) + "took=" + string(took) + ", " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
        end for

        print "-- the WINDOW's text size: everything but the code --"
        ' gBASIC 7810578b: the theme record's `font_size` is the application's
        ' font. Read back off the parts as a ratio to the desktop's size (the
        ' cached base): the status line, the file tree, a BOLD part (bold
        ' sets a font of its own, which must not pin the size), About opened
        ' while larger and already open when it changes -- and the editor,
        ' which keeps its own. Under Follow the desktop there is no theme to
        ' carry it, and the press says so.
        ubase = G.app["qt_ui_base"]
        was = studio_ui.theme_of(G.app)
        z = ui.invoke(win, qt_item("theme-system"), "press")
        z = ui.invoke(win, qt_item("ui-bigger"), "press")
        print "  " + studio_ui.theme_of(G.app) + ": " + studio_ui.action_notice(G.last_action, G.last_detail) + "; the status line at " + string(round(ui.read(win, studio_shell_qt.part_status(), "font_size") / ubase * 20) * 5) + "%"
        z = ui.invoke(win, qt_item("ui-reset"), "press")
        z = ui.invoke(win, qt_item("theme-dark"), "press")
        zed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)
        uparts = [studio_shell_qt.part_status(), studio_shell_qt.part_browser(), studio_shell_qt.part_brand_name(), zed]
        for each a in ["ui-bigger", "ui-bigger", "ui-smaller"]
            z = ui.invoke(win, qt_item(a), "press")
            sizes = []
            for each p in uparts
                sizes = append(sizes, string(round(ui.read(win, p, "font_size") / ubase * 20) * 5) + "%")
            end for
            print "  dark: " + padto_qt(a, 11) + G.last_detail + " -> status, tree, bold name, editor: " + join(sizes, " ")
        end for
        print "  the theme carries it: " + string(ui.theme().font_size = studio_style.qt_zoomed_size(ubase, studio_ui.window_zoom(G.app)))
        z = on_qt_about()
        print "  About opened at 115%: its text at " + string(round(ui.read(G.aboutwin, "about_0", "font_size") / ubase * 20) * 5) + "%"
        z = ui.invoke(win, qt_item("ui-reset"), "press")
        print "  reset with About open: " + G.last_detail + ", About at " + string(round(ui.read(G.aboutwin, "about_0", "font_size") / ubase * 20) * 5) + "%, the status line at " + string(round(ui.read(win, studio_shell_qt.part_status(), "font_size") / ubase * 20) * 5) + "%, in the theme: " + string(has(ui.theme(), "font_size"))
        z = on_qt_about_close()
        z = ui.invoke(win, qt_item("theme-" + was), "press")
        zed = studio_shell_qt.part_editor(studio_docs.active_doc(G.app.dm).id)

        print "-- Ctrl+wheel, on editors a REFRESH built --"
        ' Both editors here were built by `qt.refresh` and not by `qt.open`,
        ' which is the whole point: until gBASIC 3d3f7d9 a refreshed child's
        ' handlers were never connected, so the wheel would reach no handler
        ' and every line below would read 100%. `claimed` is whether anything
        ' took the event -- a plain wheel is declined, so the editor scrolls.
        wed = studio_shell_qt.part_editor(ndoc.id)
        took = ui.scroll(win, wed, 1)
        print "  plain wheel on " + ndoc.display_name + ": claimed=" + string(took) + ", " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
        took = ui.scroll(win, wed, 1, "ctrl")
        print "  Ctrl+wheel away:   claimed=" + string(took) + ", " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
        took = ui.scroll(win, zed, 0 - 1, "ctrl")
        print "  Ctrl+wheel toward, on " + zdoc.display_name + ": " + studio_ui.zoom_label(studio_ui.editor_zoom(G.app))
        ' A TRACKPAD: quarter-notches add up, and four make one step. Before
        ' gBASIC 1963388 each one arrived as a whole notch and this read 160%.
        quarters = []
        for each q in [1, 2, 3, 4]
            took = ui.scroll(win, wed, 0.25, "ctrl")
            quarters = append(quarters, studio_ui.zoom_label(studio_ui.editor_zoom(G.app)))
        end for
        print "  four quarter-notches (a trackpad): " + join(quarters, " ")
        wsize = ui.read(win, wed, "font_size")
        print "  and the editor followed: " + string(round(wsize / zbase * 20) * 5) + "%"
        z = ui.invoke(win, qt_item("text-reset"), "press")

        print "-- invisible characters, read back off the editors --"
        ' The SETTING is not the claim (the zoom's lesson): each line reads
        ' `whitespace` off a real editor, which gBASIC answers from Qt's own
        ' text option. Two editors -- one open before the toggle and one opened
        ' while it is on, which only the next render can catch.
        print "  at launch: " + string(ui.read(win, zed, "whitespace")) + ", the toolbar's ¶ checked=" + string(ui.read(win, studio_shell_qt.part_tb_whitespace(), "checked"))
        z = ui.invoke(win, qt_item("show-whitespace"), "press")
        print "  the menu item: " + G.last_action + " -> " + zdoc.display_name + " " + string(ui.read(win, zed, "whitespace")) + ", " + ndoc.display_name + " " + string(ui.read(win, wed, "whitespace")) + ", ¶ checked=" + string(ui.read(win, studio_shell_qt.part_tb_whitespace(), "checked"))
        z = ui.write(win, studio_shell_qt.part_name_field(), "spaces.bas")
        z = ui.invoke(win, qt_item("new-file"), "press")
        sdoc = studio_docs.active_doc(G.app.dm)
        print "  a tab opened while shown: " + sdoc.display_name + " " + string(ui.read(win, studio_shell_qt.part_editor(sdoc.id), "whitespace"))
        z = ui.invoke(win, studio_shell_qt.part_tb_whitespace(), "press")
        print "  the toolbar's ¶: " + G.last_action + " -> " + zdoc.display_name + " " + string(ui.read(win, zed, "whitespace")) + ", menu checked=" + string(ui.read(win, qt_item("show-whitespace"), "checked"))
        print "  shortcuts: " + join(ui.shortcuts(win, qt_item("show-whitespace")), " or ")
        for each k in ["Ctrl+Shift+8", "Ctrl+*"]
            took = ui.key(win, zed, k)
            print "  key " + padto_qt(k, 13) + "took=" + string(took) + ", " + G.last_action + " -> " + string(ui.read(win, zed, "whitespace"))
        end for

        print "-- the browser's own right-click menu, per row --"
        ' An INERT row to aim at: an expanded empty folder says "(empty)". The
        ' workspace heading used to be one; the drop-down replaced it.
        hollow = G.app.model.workspace.projects[0].path + "/hollow"
        persist.ensure_dir(hollow)
        hrows = studio_ui.nav_rows(G.app)
        hi = 0
        while hi < count(hrows)
            if hrows[hi].kind = "dir" and hrows[hi].name = "hollow" then
                hr = studio_ui.activate_row(G.app, hrows, hi)
                G.app = hr.app
            end if
            hi = hi + 1
        end while
        z = qt_redraw()
        ' Each click is AIMED at its row (gBASIC §0.33), and the tier checks the
        ' menu was raised on that row -- see the note inside the loop for what
        ' the blind click before it was recording.
        for each want in ["file", "dir", "project", "info"]
            at = qt_row_of_kind(want)
            if at < 0 then
                print "  " + padto_qt(want, 8) + "(no such row)"
            else
                ' AIMED AT THE ROW (gBASIC §0.33). Until then the click landed at a
                ' point in the widget and every case here hit the SAME row -- the
                ' golden recorded four identical menus, file/dir/project/info all
                ' offering open, rename, delete, and nobody noticed for a phase.
                G.ctx_shown = false
                G.ctx_index = 0 - 1
                z = ui.right_click(win, studio_shell_qt.part_browser(), at)
                offers = "(none)"
                if G.ctx_index >= 0 then
                    got = studio_ui.context_actions(studio_ui.nav_rows(G.app), G.ctx_index)
                    if count(got) > 0 then
                        offers = join(got, ", ")
                    end if
                end if
                print "  " + padto_qt(want, 8) + "raised on row " + string(at) + "=" + string(G.ctx_index = at) + " shown=" + string(G.ctx_shown) + " offers: " + offers
                z = ui.invoke(win, studio_shell_qt.part_nav_menu(), "hide")
            end if
        end for
        print "  (an all-hidden menu is not shown, which is Qt refusing rather"
        print "   than us: an empty one reads as a control that failed)"

        print "-- Rename from that menu FILLS the field and does not rename --"
        ' THE ASSERTION IS A RELATIONSHIP, NOT A FILENAME, and the first
        ' version of it was neither. Before §0.33 `qt.right_click` could not aim
        ' at a tree row, so the click landed at a point in the widget and
        ' whatever row was under it became the one the menu was raised on --
        ' which made the row depend on ROW HEIGHT. This golden held `README.md` for one
        ' reason only: that was the row the point hit with Qt's default item
        ' metrics. Adding `QTreeView::item { padding: 2px; }` to Studio's dark
        ' sheet moved it to `b.bas`, and a tier whose expected value moves when
        ' a stylesheet changes padding is asserting the wrong thing.
        '
        ' So it reports the row the menu WAS raised on, and the field beside
        ' it. The invariant is that they are the same row -- which is the whole
        ' claim ("Rename fills the field with the row you right-clicked") and
        ' is true at any row height.
        at = qt_row_of_kind("file")
        z = ui.right_click(win, studio_shell_qt.part_browser(), at)
        raised = qt_ctx_row()
        z = ui.invoke(win, qt_ctx("rename"), "press")
        filled = ui.read(win, studio_shell_qt.part_name_field(), "text")
        print "  action: " + G.last_action
        print "  raised on a " + raised.kind + ", and the field holds that row: " + string(filled = raised.name)
        print "  field is a file in the project: " + string(contains(filled, ".") and filled != "")

        print "-- New Project opens its own window, filled and pressed for real --"
        z = ui.invoke(win, qt_item("new-project"), "press")
        print "  open:     " + string(qt_np_is_open())
        print "  name:     [" + ui.read(G.npwin, "name", "text") + "]"
        print "  main.bas ticked by default: " + string(ui.read(G.npwin, "main", "checked"))
        print "  .gstudio.json is NOT:       " + string(ui.read(G.npwin, "projfile", "checked"))
        print "  (a box you had to untick is not consent)"
        print "  a second press presents the one that is open, not a second:"
        z = ui.invoke(win, qt_item("new-project"), "press")
        print "    still one window: " + string(qt_np_is_open())

        print "-- a refusal keeps the window open, with what was typed in it --"
        z = ui.write(G.npwin, "name", "")
        z = ui.invoke(G.npwin, "np_create", "press")
        print "  note:     " + ui.read(G.npwin, "np_note", "text")
        print "  open:     " + string(qt_np_is_open())

        print "-- and a licence with no author refuses by its own name --"
        ' MIT, not Apache: those two are the only ids whose LICENSE text names
        ' a copyright holder in the file itself, so they are the two that can
        ' refuse for want of one. And the id is written as a VALUE rather than
        ' an index -- `qt.write` refuses one that is not in the choice's list
        ' by name, so a licence Studio does not ship cannot be chosen at all,
        ' where the GTK window maps a drop-down index back through `_index_of`.
        z = ui.write(G.npwin, "name", "A Fine Project")
        z = ui.write(G.npwin, "author", "")
        z = ui.write(G.npwin, "license", "MIT")
        z = ui.invoke(G.npwin, "np_create", "press")
        print "  note:     " + ui.read(G.npwin, "np_note", "text")

        print "-- filled in properly, Create makes the project --"
        z = ui.write(G.npwin, "author", "A Person")
        z = ui.write(G.npwin, "license", "none")
        z = ui.invoke(G.npwin, "np_create", "press")
        print "  action:   " + G.last_action
        print "  window:   " + string(qt_np_is_open()) + " (closed on success)"
        print "  projects: " + string(count(G.app.model.workspace.projects))

        print "-- Close Project, which had no toolbar button at all --"
        z = ui.invoke(win, qt_item("close-project"), "press")
        ' The project is CLOSED by now, so its name is out of the workspace and
        ' `studio_qt_scrub` can no longer find it -- the notice is taken while
        ' the name is still known instead.
        print "  action: " + G.last_action + " | " + replace(ui.read(win, studio_shell_qt.part_status(), "text"), G.last_detail, "(project)")
        print "  projects: " + string(count(G.app.model.workspace.projects))

        z = ui.close(win)
        return nothing
    end if

    if studio_ui.ai_connect(G.app) then
        z = qt_ai_start()
    end if

    ' THE RUN POLLER. gBASIC's own timer, which fires while `ui.run()` holds
    ' the thread -- measured, eight ticks of a 50ms timer delivered inside the
    ' loop, each one writing into the window. The GTK shell uses `gi.timeout`
    ' at the same rate and for the same reason, and only the FINAL tick of a
    ' run does a full redraw: a full redraw rebuilds the browser, and doing
    ' that sixteen times a second would fight the user for their own file tree.
    beat = timer.every(0.0625)
    watch(timer.ticks)
        while count(timer.ticks) > 0
            ev = take_first(timer.ticks)
            ' A WINDOW CAN CLOSE WITHOUT THE PROGRAM ASKING, so every verb
            ' starts refusing for a reason that is nobody's mistake. `is_open`
            ' is the question that answers where the others raise.
            if ui.is_open(G.win) then
                ' A FLAG AND NOT A QUERY. There is no `studio_ui.is_running` --
                ' I wrote one into this loop before checking, and it would have
                ' raised the first time a run started. The GTK shell has no such
                ' function either: its timer returns `active` and removes
                ' itself. A `timer.every` keeps ticking, so the flag is what
                ' stops the poller doing work between runs.
                ' The console's height cap is lifted on the first tick, once Qt
                ' has laid the window out with it -- see `qt_first_layout`.
                ' A list asked to open once the window is on screen (the
                ' showcase's `workspaces`): opened before the loop runs, Qt
                ' closes it again before it is ever drawn (measured).
                if G.list_in > 0 then
                    G.list_in = G.list_in - 1
                    if G.list_in = 0 then
                        z = on_qt_switch_workspace()
                    end if
                end if
                if G.panes_at_launch != nothing and G.console_capped = 0 then
                    z = qt_panes_apply(G.panes_at_launch)
                    G.panes_at_launch = nothing
                end if
                if G.console_capped > 0 then
                    G.console_capped = G.console_capped - 1
                    if G.console_capped = 0 then
                        ' Lifting the cap alone SNAPS the dock back to its
                        ' preferred size (measured: 259 -> 606). Its layout
                        ' saved while capped records 259, so restoring that
                        ' after the lift keeps it -- and it drags freely.
                        capped = ui.layout(G.win)
                        z = ui.set(G.win, studio_shell_qt.part_console_dock(), "max_height", 16777215)
                        z = ui.restore_layout(G.win, capped)
                    end if
                end if
                if G.polling then
                    t = studio_ui.tick_run(G.app)
                    G.app = t.app
                    G.polling = t.active
                    if t.active then
                        ' Only the run widgets. A full redraw rebuilds the
                        ' browser, and doing that sixteen times a second would
                        ' fight the user for their own file tree.
                        G.app = studio_view_qt.render_run(G.win, G.app)
                    else
                        ' The FINAL tick does a full redraw, because that is
                        ' when the status line and the results pane change.
                        G.last_action = t.action
                        G.last_detail = t.detail
                        ' A Run All that stopped part way: put the caret on the
                        ' line it stopped at, so the panes -- which follow the
                        ' caret -- are showing the failure by the time the
                        ' status line names it.
                        if t.action = "ran-stopped" then
                            went = qt_go_to_stopped(t.detail)
                        end if
                        z = qt_redraw()
                        ' A Fetch all rows that ended: the grid window again,
                        ' now on the whole table.
                        z = qt_fetch_done()
                    end if
                end if
                ' THE ASSISTANT'S REPLIES, filed where they were asked for.
                z = qt_assistant_tick()
                z = qt_ai_ask_tick()
                if G.control != "" then
                    z = qt_control_tick()
                end if
                ' THE BUFFER SYNC, on the editor's `changed` and not every
                ' tick: reading the whole text sixteen times a second cost
                ' 2.3 s a second at 50 MB (measured), a frozen window.
                G.app = qt_sync_when_changed(G.app)
                ' THE DATA VIEW indexes a step a tick, and names the column
                ' under its raw line's caret.
                z = qt_data_tick()
                ' AND THE CARET, which the panes are keyed to. Polled for the
                ' same reason the buffer is, and cheap: a read and two integer
                ' comparisons when it has not moved.
                G.app = qt_sync_caret(G.app)
                ' A TEACHING PULSE ENDS BY ITSELF: the renderer left its
                ' deadline on the app, and a renderer only runs when something
                ' changes, so the tick is what notices the time has passed.
                G.app = qt_expire_pulse(G.app, monotonic())
            end if
        end while
    end watch

    rc = ui.run()
    ' CANCEL THE BEAT, OR THE PROCESS NEVER EXITS. A `timer.every` is a live
    ' source in gBASIC's own event loop, and that loop outlives `program`: with
    ' the timer still registered the interpreter sat at 2% CPU forever after
    ' this block returned -- the window gone, the session already saved, and
    ' every `print` below lost in an unflushed stdout buffer, so a terminal
    ' showed NOTHING. Measured both ways: uncancelled, exit 124 with no output;
    ' cancelled, exit 0 with all of it. Found by the user leaving the window
    ' open and closing it, which no tier does -- gBASIC's own two Qt lifecycle
    ' fixtures both cancel, and I copied the timer without the cancel.
    beat_off = timer.stop(beat)
    ' The session is written on the way out, exactly as the GTK path writes it
    ' from `close-request`. Here the window has already gone by the time
    ' `ui.run()` returns, so anything that has to be read off it is read in the
    ' `closed` handler -- which is what §0.17 built that handler for.
    ' `persist`, NOT `shutdown`, and this was the same mistake as `startup`
    ' versus `launch` one line of this program apart. `shutdown` is the STU-0
    ' writer: it copies the workspace into the session and writes two files.
    ' `persist` is what closing a window MEANS -- it folds the live document
    ' manager back into the workspace (`_sync_docs`), captures the unsaved
    ' buffers as drafts, and writes the active project's anchors, branches and
    ' overlays out of `app.pstate` -- and then calls `shutdown` itself.
    '
    ' So under Qt, closing the window was dropping the open tab set, every
    ' unsaved buffer, and every section anchor. The last of those is the worst:
    ' anchors are what keep a result attached to the section it came from
    ' across an edit, and a state rebuilt from scratch numbers sections in FILE
    ' order -- which is the STU-3 misattribution, re-entering through the exit
    ' path. `app/studio.bas` has called `persist` here since STU-2.
    ' MCP's ending. STDOUT IS THE PROTOCOL, so nothing is printed; a home
    ' somebody named is kept as the window keeps it, a fresh one is about to be
    ' removed. And it EXITS: when the person closes the window the client may
    ' still hold standard input open, and a live stdin source would keep the
    ' process waiting for it (measured: as long as the client's pipe lasted).
    ' Every live session ends with the window: a kernel left running would
    ' outlive the only thing that could talk to it.
    G.app = studio_ui.end_kernels(G.app)
    if mode = "mcp" then
        if default(env("GBASIC_STUDIO_MCP_FRESH"), "") != "1" then
            saved = studio.persist(G.app)
        end if
        exit(0)
    end if
    saved = studio.persist(G.app)
    logged = studio_history.save(home, G.log)
    print "saved: " + join(saved, ", ")
    return nothing
end program

' ---------------------------------------------------------------------------
' Helpers. Top level and before `program`, because a function defined inside a
' program block AFTER the call to it is not hoisted.
' ---------------------------------------------------------------------------

function studio_qt_default_home()
    h = env("HOME")
    if is_string(h) then
        return h + "/.gbasic-studio"
    end if
    return ".gbasic-studio"
end function

' A project's own NAME out of a line, because this probe reaches its project
' through the real `studio.startup` + `adopt_folder` path -- which is what a
' user does -- and that names a project after the DIRECTORY it is in. The
' runner's fixture is a temp directory, so the name is a different string on
' every machine and in every tier.
'
' The tier reduces it rather than the probe printing less than it should, which
' is the rule `ui.bas`'s `safe_detail` and `app/studio.bas`'s `path_free`
' already follow: a golden's need to be path-free is not a reason to assert
' something weaker than what the window holds.
function studio_qt_scrub(line, app)
    ws = app.model.workspace
    if ws = nothing then
        return line
    end if
    out = line
    for each p in ws.projects
        if p.name != "" then
            out = replace(out, p.name, "(project)")
        end if
    end for
    return out
end function

' THE BUFFER SYNC. Read the active editor and fold what is there back into the
' model, through `studio_ui.sync_buffers` -- the same function the GTK buffer
' handler calls, so what an edit MEANS is one implementation.
'
' A POLL AND NOT A SIGNAL, because a per-editor `textChanged` cannot be
' connected: gBASIC's reconcile builds a new child's widget through the same
' door `qt.open` uses and does NOT connect its handler records -- measured, and
' reported upstream with the check that catches it. The cost is a sync lag of
' one tick.
'
' ONLY THE ACTIVE EDITOR, because that is the only one anybody can be typing
' into, and reading every open document's text sixteen times a second is a
' string copy per document per tick for nothing.
' A WHOLE-FILE RUN THAT STOPPED: GO THERE, rather than ask.
'
' `ran-stopped` carries the DOCUMENT LINE, and its notice has read "stopped at
' line 7 — put the caret there to see why" since STU-14. That sentence exists
' because the panes are caret-keyed and a failed Run All moves the result out
' from under the caret, so the Errors pane says "(none)" about a run that
' plainly failed. Telling the user to go there was the best Studio could do
' with no way to move the caret; `qt.caret_to` (gBASIC §0.32) means it can
' simply go.
'
' CHECKED, NOT CAUGHT. `qt.caret_to` REFUSES a line past the end -- naming the
' document's real length, deliberately, because a program placing the caret
' where a diagnostic said is working from a model and clamping would put it on
' the wrong line and look like it worked. That refusal is right and Studio
' should never provoke it: the line comes from the child's diagnostics mapped
' back through `text_map`, and a document edited since the run started could be
' shorter. So the length is checked here against the model, and a line past the
' end leaves the caret alone and lets the status line say what it always said.
function qt_go_to_stopped(detail)
    doc = studio_docs.active_doc(G.app.dm)
    if doc = nothing then
        return false
    end if
    ln = number(detail)
    if ln < 1 then
        return false
    end if
    if ln > count(split(doc.content, chr(10))) then
        return false
    end if
    z = ui.set(G.win, studio_shell_qt.part_editor(doc.id), "caret", { line: ln, column: 1 })
    ' The model follows the widget, or the next poll would read the new caret,
    ' decide it moved, and redraw a second time for nothing.
    r = studio_ui.sync_cursor(G.app, doc.id, ln - 1, 0)
    G.app = r.app
    return true
end function

' THE PANES FOLLOW THE CARET, which is STU-5A' and is what makes Run's answer
' predictable: the strip says which section Run will run BEFORE it is pressed.
'
' A POLL, like the buffer sync beside it and for the same reason -- a per-editor
' signal cannot be connected, because gBASIC's reconcile builds a new child's
' widget without connecting its handler records. The GTK shell gets
' `notify::cursor-position` and calls `sync_cursor`; here the caret is read on
' the tick and handed to the same function.
'
' CHEAP PATH ONLY. `sync_cursor` answers `changed` when the caret crossed INTO a
' different section, and only then is there anything to redraw -- `render_run`
' and not a full redraw, because rebuilding the browser at arrow-key rate would
' fight the user for their own file tree. That is the rule `pane_redraw`
' already follows on the GTK side.
'
' The history gets the crossing and not the keystroke, for the reason
' `on_cursor_moved` states: one event per arrow key would drown the log.
function qt_sync_caret(app)
    doc = studio_docs.active_doc(app.dm)
    if doc = nothing then
        return app
    end if
    ' A tick may come while a document's page is not built (a redraw that
    ' failed): skip it, rather than end the program from its loop.
    on error goto next
    c = ui.read(G.win, studio_shell_qt.part_editor(doc.id), "caret")
    if error then
        error.clear()
        return app
    end if
    on error stop
    if is_unknown(c) then
        return app
    end if
    ' Nothing to do when it has not moved. `doc.cursor` is what `set_cursor`
    ' last stored, in Studio's 1-based document coordinates.
    if doc.cursor.line = c.line then
        if doc.cursor.column = c.column then
            return app
        end if
    end if
    r = studio_ui.sync_cursor(app, doc.id, c.line - 1, c.column - 1)
    app = r.app
    if r.changed then
        qt_note("section_selected", r.detail, "")
    end if
    ' A caret crossing into or out of a documentation run changes what the
    ' editor shows (prose or comment) as much as a section crossing changes
    ' the panes.
    if r.changed or r.reveal then
        app = studio_view_qt.render_run(G.win, app)
    end if
    return app
end function

' The tier's check of the edit-log sync: one tick's sync, then the model's
' text against the editor's own, read whole only to compare.
function qt_model_is_editor(part)
    G.app = qt_sync_when_changed(G.app)
    return studio_docs.active_doc(G.app.dm).content = ui.read(G.win, part, "text")
end function

' Whether an editor's `changed` reaches Studio: a character typed and taken
' back, with no tick between, so the model never sees it. An editor built by
' a path that did not connect its handlers would answer false, and its edits
' would wait for the safety net.
function qt_changed_reaches(part)
    t = ui.read(G.win, part, "text")
    G.buffer_dirty = false
    z = ui.write(G.win, part, t + "x")
    got = G.buffer_dirty
    z = ui.write(G.win, part, t)
    G.buffer_dirty = false
    return got
end function

' The poller's sync: read the editor only when its `changed` said it moved --
' or, as a SAFETY NET, every `qt_sync_net_ticks()` ticks whatever the flag
' says. A missed event would otherwise leave the model behind the editor until
' the next keystroke, and Save writes the model; the net bounds that at a few
' seconds for a cost of one read in eighty ticks (about 3% at 50 MB, where
' the old poll was 230%).
function qt_sync_when_changed(app)
    G.sync_tick = G.sync_tick + 1
    if not G.buffer_dirty and G.sync_tick < qt_sync_net_ticks() then
        return app
    end if
    net = not G.buffer_dirty
    G.buffer_dirty = false
    G.sync_tick = 0
    return qt_sync_editor(app, net)
end function

function qt_sync_net_ticks()
    return 80
end function

function qt_sync_buffer(app)
    return qt_sync_editor(app, false)
end function

' THE EDITOR'S TEXT FROM ITS EDIT LOG (gBASIC cbf06535). Each editor keeps a
' log of what changed; the window keeps a MIRROR of each editor's text and
' applies the log to it (`studio_ui.apply_edits`), so a keystroke costs the
' edit, not a whole-text read (0.14 s at 50 MB). The mirror and not the
' model, because Studio's own writes into an editor are in the log too.
'
' Keyed by the editor's PAGE name, which carries the theme: a theme change
' rebuilds the editors (a new widget, a new log), and a new key means one
' whole read to start from. The whole text is also read when the log says
' edits were lost, when an edit does not fit the mirror (`removed` is not
' what it holds there, or its line is too far to walk to), and by the
' safety net (`force`). `G.edit_applies` counts the reads avoided.
'' THE MIRRORS OF EDITORS STILL IN THE NOTEBOOK, after a redraw. A page the
' reconcile deleted takes its editor and its edit log with it; if the same
' document's page is built again later -- switching to a workspace without
' it and back does exactly that -- it has the SAME name and a NEW log, and a
' mirror kept from the old widget would have the new log applied to the old
' text (measured: the model gained a doubled line, which Save would write).
' Dropped, the new editor starts from one whole read.
function qt_live_mirrors()
    keep = {}
    theme = studio_style.qt_source_theme(G.app.model.settings.theme)
    for each t in studio_ui.tab_rows(G.app)
        key = studio_shell_qt.part_page_for(t.doc_id, theme)
        if has(G.mirrors, key) then
            keep[key] = G.mirrors[key]
        end if
    end for
    return keep
end function

function qt_editor_now(app, doc, force)
    part = studio_shell_qt.part_editor(doc.id)
    key = studio_shell_qt.part_page_for(doc.id, studio_style.qt_source_theme(app.model.settings.theme))
    log = ui.edits(G.win, part)
    if not force and has(G.mirrors, key) and not log.lost then
        m = G.mirrors[key]
        if count(log.edits) = 0 then
            return m.text
        end if
        r = studio_ui.apply_edits(m.text, log.edits, m.hint)
        if r.ok then
            G.mirrors[key] = { text: r.text, hint: r.hint }
            G.edit_applies = G.edit_applies + 1
            return r.text
        end if
        G.edit_misses = append(G.edit_misses, r.why)
    end if
    G.buffer_reads = G.buffer_reads + 1
    t = ui.read(G.win, part, "text")
    G.mirrors[key] = { text: t, hint: nothing }
    return t
end function

function qt_sync_editor(app, force)
    doc = studio_docs.active_doc(app.dm)
    if doc = nothing then
        return app
    end if
    have = qt_editor_now(app, doc, force)
    if have = doc.content then
        return app
    end if
    r = studio_ui.sync_buffers(app, [ { doc_id: doc.id, text: have } ])
    app = r.app
    ' A FULL REDRAW ONLY WHEN THE DIRTY STATE MOVED, which is the one thing
    ' typing changes that the tab caption shows. `moved` is true only then --
    ' redrawing on every keystroke would rebuild the browser at typing rate.
    '
    ' G.app FIRST, because `qt_redraw` renders G.app and not this local. Handed
    ' the pre-keystroke model, the renderer saw the editor differ from it and
    ' wrote the OLD text back -- and the caller then stored the new model, so
    ' the next tick disagreed the other way. The first keystroke in any clean
    ' file flipped the editor between "" and "x" sixteen times a second
    ' (reported by the user as flickering; measured offscreen, eight ticks
    ' alternating). And the redraw's app is the one returned, or the view cache
    ' it rebuilt is dropped.
    if r.moved then
        G.app = app
        G.last_action = ""
        G.last_detail = ""
        z = qt_redraw()
        return G.app
    end if
    return app
end function

' Every row the branch table is holding, read back off the widget.
function qt_branch_cells(win)
    out = []
    i = 0
    for each r in studio_ui.branch_rows(G.app).rows
        out = append(out, ui.cell(win, studio_shell_qt.part_branches(), i, "line"))
        i = i + 1
    end for
    return out
end function

' An editor's caret as line:column, read off the widget.
function qt_caret_text(win, ed)
    c = ui.read(win, ed, "caret")
    return string(c.line) + ":" + string(c.column)
end function

' An editor's first line, read off the widget.
function qt_first_line(win, ed)
    return split(ui.read(win, ed, "text"), chr(10))[0]
end function

function padto_qt(text, width)
    out = text
    while count(out) < width
        out = out + " "
    end while
    return out
end function

' The browser row index of a kind and a name, read off the model's own rows --
' which is the array the dispatcher indexes, so a tier addressing a row this
' way addresses the same thing a click does.
' The first row of a given KIND, whatever it is called -- so a tier can ask for
' "a directory" without knowing the fixture's names.
' The active document's sections, as "id kind lines a-b" joined by "; ".
function qt_section_list()
    v = studio_ui.view_for(G.app)
    G.app = v.app
    out = []
    for each s in v.st.sections
        out = append(out, s.id + " " + s.kind + " " + string(s.start_line) + "-" + string(s.end_line))
    end for
    return join(out, "; ")
end function

function qt_row_of_kind(kind)
    i = 0
    for each r in studio_ui.nav_rows(G.app)
        if r.kind = kind then
            return i
        end if
        i = i + 1
    end for
    return 0 - 1
end function

function qt_row_of(kind, name)
    return studio_qt_row_index(studio_ui.nav_rows(G.app), kind, name)
end function

' Select a row by kind and name, and SAY SO when there is none.
'
' `qt.select` raises on an index of -1, correctly -- but a tier that dies there
' says nothing about the twelve presses after it, and "no such row" is itself a
' fact worth printing: it is what a fixture left dirty by an earlier run looks
' like. The GTK menu tier prints the same thing for the same reason.
function qt_pick(kind, name)
    at = qt_row_of(kind, name)
    if at < 0 then
        print "  (no browser row for " + kind + " " + name + ")"
        return false
    end if
    z = ui.select(G.win, studio_shell_qt.part_browser(), at)
    return true
end function

' Where a row of a given kind and name sits in the browser's row array.
'
' The array is the one `nav_rows` produced and nothing re-derives it, which is
' the invariant CLAUDE.md states: the renderer and the click dispatcher consume
' THE SAME array, because deriving rows twice desynchronises the moment the
' filesystem changes between a render and a click.
' Whether every toolbar item has an icon on it.
'
' `qt.has_icon` is the ONLY way to ask -- `ui.read(win, part, "icon")` refuses
' by name ("an icon has no text form"), which is right: a QIcon is an object
' and there is nothing truthful to render as a string. That refusal is also
' why this is the assertion a tier can make and "is it the RIGHT icon" is not.
' What it does catch is the failure that actually happened: a dark theme whose
' icons are drawn from a palette, present and invisible.
function qt_all_icons(win)
    for each ti in studio_style.toolbar_icons()
        if not ui.has_icon(win, ti.part) then
            return false
        end if
    end for
    return true
end function

function studio_qt_row_index(rows, kind, name)
    i = 0
    for each r in rows
        if r.kind = kind then
            if r.name = name then
                return i
            end if
        end if
        i = i + 1
    end for
    return 0 - 1
end function

' The first line of a pane's text, for a golden that must not hold a path or a
' timestamp the body happens to carry further down.
function studio_qt_first_line(text)
    parts = split(text, chr(10))
    if count(parts) = 0 then
        return ""
    end if
    return parts[0]
end function
