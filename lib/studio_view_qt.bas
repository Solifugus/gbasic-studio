' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_view_qt.bas — writing the model into an open Qt window.
'
' THE SPLIT FROM `studio_shell_qt` IS THE POINT, and it is enforced rather than
' intended. That library answers WHAT THE WINDOW IS, as a record, and makes no
' toolkit call at all -- which is what lets `qtshell_shape` assert the layout
' with no display and `qt_shell_pure` keep it that way. This library answers
' WHAT IS IN IT RIGHT NOW, and every line of it is a `qt.` call. Two files
' because the first has to stay reachable from a machine with no Qt.
'
' It is the Qt counterpart of `studio_shell.refresh` / `refresh_run`, and it
' holds NO DECISIONS -- every value written here comes from a `studio_ui`
' function that the headless suite already asserts. That is the interaction
' rule read from the other end: if a sentence is composed in here, it is a
' sentence no golden can see.
'
' TWO ENTRY POINTS, for the reason the GTK shell has two:
'
'   `render(win, app)`     the FULL redraw -- the browser, the tabs, git, the
'                          menu marks, the status line. Rebuilds things.
'   `render_run(win, app)` what the run poller calls, SIXTEEN TIMES A SECOND:
'                          the run strip, the output panes, the results. It
'                          must not touch the browser (that would fight the
'                          user for their own file tree) and must not touch
'                          git (detection FORKS).
'
' Both RETURN THE APP, and a caller that drops it re-parses the document on
' every render: `studio_ui.view_for` caches the section outline on `app.view`,
' and this runs at cursor-move rate. CLAUDE.md records what dropping it costs
' beyond the re-parse -- the next failed parse has no cached state to retain
' sections from, so a typed-in syntax error reaches `no-parse` instead of
' `refused`.

load studio_ui
load studio_docs
load studio_style
load studio_shell_qt
load studio_teaching
load studio_assistant

library studio_view_qt

' ---------------------------------------------------------------------------
' The window's LOOK, set once.
' ---------------------------------------------------------------------------

' Chrome that never changes, applied after the window opens.
'
' WHY IT IS NOT IN THE RECORD: a container carries a NAME OR OPTIONS AND NEVER
' BOTH (gBASIC §0.8 -- `tabs settings( movable: true )` costs four reduce/reduce
' conflicts), and the browser spends its one slot on being named `files` with a
' subject. So its ten chrome properties go through the by-name route instead,
' which is what upstream means by "the look was always one `qt.set` away".
'
' ONCE, not per render: none of it changes while Studio runs, and a property
' write that cannot change anything is work at redraw rate for nothing.
function dress(win, app)
    files = studio_shell_qt.part_browser()
    ' A file tree has no header row (`headings: false`). The heading is still
    ' declared, because a column needs a caption for `ui.heading` to be an
    ' oracle over the mapping.
    z = ui.set(win, files, "headings", false)
    ' NO ARROWS AND NO BRANCH LINES, because Studio owns expansion: the rows
    ' handed over ARE the visible set, so a widget that could collapse one by
    ' itself would desynchronise the index the click dispatcher uses (see
    ' `studio_shell_qt._browser`). Qt's own connector lines sat beside Studio's
    ' glyphs as a second, half-drawn answer to "where is this" -- seen in a
    ' capture. Three Qt settings and a stylesheet under `qt.`; one word now.
    z = ui.set(win, files, "expanders", false)
    ' The same eight pixels per level the GTK browser uses, and for the same
    ' measured reason: twelve was visibly wider than the two-spaces-in-a-
    ' proportional-font it replaced, wide enough that two names started
    ' ellipsizing which had fitted before. Qt's default is 20.
    z = ui.set(win, files, "indent", studio_style.indent())
    ' NOT `uniformRowHeights`, though every row is one line of text: with it set,
    ' NO ROW WAS DRAWN on a real display. Measured under X11, one property at a
    ' time: the same tree draws every row without it and none with it --
    ' presumably the row height is measured from the undrawn depth column, and
    ' comes out zero. The offscreen tiers never saw it, because they read a
    ' row's TEXT back, never its size. It is a speed hint and the browser does
    ' not need one.
    ' NOT striped. A file tree with alternating bands reads as a report; the
    ' property is there and this is a choice rather than an omission.
    z = ui.set(win, files, "striped", false)
    ' A browser row is not sortable: the order is the filesystem's, with
    ' directories first, and sorting the view while `nav_rows` keeps its own
    ' order would make one index mean two different rows.
    z = ui.set(win, files, "sortable", false)
    return nothing
end function

' ---------------------------------------------------------------------------
' The full redraw.
' ---------------------------------------------------------------------------

' Write everything the model says into the window. `notice` replaces the status
' line for one redraw, which is how an action reports what it did (or refused
' to do) -- the same signature `studio_shell.refresh` has, so a caller moving
' between the two shells changes nothing but the name.
'' THE WORKSPACE PICKER: the list only when it changed (`ui.options` resets
' the choice, and every write echoes back as `changed`), the one in front
' only when it is not already showing. Hidden with no workspace at all.
function _workspaces(win, app)
    names = studio_ui.workspace_names(app)
    pick = studio_shell_qt.part_ws_pick()
    if count(names) = 0 then
        z = ui.set(win, pick, "visible", false)
        return app
    end if
    z = ui.set(win, pick, "visible", true)
    sig = join(names, chr(10))
    if default(app["qt_ws_sig"], "") != sig then
        n = ui.options(win, pick, names)
        app["qt_ws_sig"] = sig
    end if
    at = studio_ui.workspace_index(app)
    if at >= 0 then
        if ui.read(win, pick, "index") != at then
            z = ui.write(win, pick, names[at])
        end if
    end if
    return app
end function

' The conversation of the workspace in front, what waits to be sent with
' the next message, and whether a reply is coming. Written only where it
' differs. The composer is the person's and is never written here.
'
' The transcript is MARKDOWN, shown rendered (a `markdown` part). What
' arrives is nearly always MORE at the end -- a reply streaming, a message
' filed -- and that is APPENDED: gBASIC keeps the view (ba005bc0), a view
' at the end following it through Qt's own later layout, one a person moved
' up staying there. Only when the text changed above its end (a step's
' "running" becoming "ran", another workspace's conversation) is it written
' whole: emptied and appended when the view was at the end, so it follows
' again, else written and put back where it was. Another workspace's
' conversation opens at its end.
function render_assistant(win, app)
    if not studio_ui.assistant_open(app) then
        return app
    end if
    v = studio_ui.assistant_view(app)
    app = v.app
    z = ui.set(win, "asst_agent", "text", v.agent)
    shown = ui.read(win, "asst_log", "text")
    if shown != v.transcript then
        ws_id = app.model.workspace.id
        same = default(app["asst_shown"], "") = ws_id
        app["asst_shown"] = ws_id
        if same and starts_with(v.transcript, shown) then
            z = ui.append(win, "asst_log", mid(v.transcript, len(shown), len(v.transcript) - len(shown)))
        else
            pos = ui.scrolled(win, "asst_log")
            z = ui.scroll_to(win, "asst_log", 1000000000)
            ended = ui.scrolled(win, "asst_log") - pos <= 8
            if ended or not same then
                ' Emptied and APPENDED, not written and scrolled: a write
                ' ends following, and a scroll to the end right after it
                ' lands on the range Qt has estimated so far (349 of a
                ' final 1706, measured) and stays there as it grows. An
                ' empty view is at its end, so the append follows.
                z = ui.write(win, "asst_log", "")
                z = ui.append(win, "asst_log", v.transcript)
            else
                z = ui.write(win, "asst_log", v.transcript)
                z = ui.scroll_to(win, "asst_log", pos)
            end if
        end if
    end if
    state = ""
    if v.waiting > 0 then
        state = v.now + "   (you can go on working, and switch workspaces)"
    end if
    z = ui.set(win, "asst_state", "text", state)
    z = ui.set(win, "asst_busy", "visible", v.waiting > 0)
    z = render_assistant_clock(win, app)
    z = ui.set(win, "asst_stop", "visible", v.waiting > 0)
    if v.signin != "" then
        z = ui.set(win, "asst_signin", "text", studio_ui.signin_label(v.signin))
    end if
    z = ui.set(win, "asst_signin", "visible", v.signin != "" and v.waiting = 0)
    head = "Nothing attached. Attach to Assistant (Assistant menu, or a file's menu in the browser) adds a file or a section's result here."
    if v.attached > 0 then
        head = "Sent with your next message, exactly as below:"
    end if
    z = ui.set(win, "asst_tray_head", "text", head)
    if ui.read(win, "asst_tray", "text") != v.tray then
        z = ui.write(win, "asst_tray", v.tray)
    end if
    z = ui.set(win, "asst_tray", "visible", v.attached > 0)
    z = ui.set(win, "asst_clear", "visible", v.attached > 0)
    return app
end function

' THE WORKFLOW TAB: the picker (its list only when the names change --
' `ui.options` resets a choice and every write echoes back as `changed`,
' which the handler ignores while redrawing), the workflow as Markdown, and
' NEEDS YOU only while its gate waits. Written only where it differs.
function render_workflow(win, app)
    if not studio_ui.workflow_open(app) then
        ' The page is rebuilt when it opens again, with an empty picker.
        app["qt_wf_sig"] = ""
        return app
    end if
    v = studio_ui.workflow_view(app)
    app = v.app
    sig = join(v.names, chr(10))
    if default(app["qt_wf_sig"], "") != sig then
        n = ui.options(win, "wf_pick", v.names)
        app["qt_wf_sig"] = sig
    end if
    z = ui.set(win, "wf_pick", "visible", count(v.names) > 1)
    if v.index >= 0 then
        if ui.read(win, "wf_pick", "index") != v.index then
            ' THE LIST IS FILLED AGAIN FIRST: a picker can be a new, empty
            ' one while the signature above says it was filled (Matthew,
            ' 2026-12-10: "has no choice `Terminal BBS`", the raise leaving
            ' every pane dead). Not reproduced; this cannot be wrong.
            n = ui.options(win, "wf_pick", v.names)
            app["qt_wf_sig"] = sig
            z = ui.write(win, "wf_pick", v.names[v.index])
        end if
    end if
    if ui.read(win, "wf_text", "text") != v.text then
        z = ui.write(win, "wf_text", v.text)
    end if
    head = ""
    if v.waiting then
        head = "Needs you: decide this gate"
    end if
    z = ui.set(win, "wf_needs_head", "text", head)
    z = ui.set(win, "wf_summary", "text", v.summary)
    for each p in ["wf_needs_head", "wf_summary", "wf_comment", "wf_back", "wf_approve"]
        z = ui.set(win, p, "visible", v.waiting)
    end for
    z = ui.set(win, "wf_continue", "visible", count(v.names) > 0 and not v.waiting and not v.done)
    z = ui.set(win, "wf_next_round", "visible", v.done)
    al = studio_ui.workflow_approve_label(app)
    app = al.app
    if ui.read(win, "wf_approve", "text") != al.label then
        z = ui.set(win, "wf_approve", "text", al.label)
    end if
    ' THE NEXT STEP, and the button it means lit as the teaching cues light
    ' theirs.
    nx = studio_ui.workflow_next(app)
    app = nx.app
    z = ui.set(win, "wf_next_head", "text", nx.head)
    z = ui.set(win, "wf_next", "text", nx.text)
    for each b in [{ part: "wf_continue", press: "continue" }, { part: "wf_approve", press: "approve" },
                   { part: "wf_next_round", press: "next-round" }]
        em = "none"
        if nx.press = b.press then
            em = "outline"
        end if
        if ui.read(win, b.part, "emphasis") != em then
            z = ui.set(win, b.part, "emphasis", em)
        end if
    end for
    return app
end function

' The clock beside the busy bar, written only when its text changes --
' the poller asks every tick while a request is out, and the text moves
' once a second.
function render_assistant_clock(win, app)
    ws = app.model.workspace
    if ws = nothing or not studio_ui.assistant_open(app) then
        return nothing
    end if
    t = studio_ui.assistant_clock(studio_assistant.pending(app, ws.id), monotonic())
    if ui.read(win, "asst_clock", "text") != t then
        z = ui.set(win, "asst_clock", "text", t)
    end if
    return nothing
end function

function render(win, app, notice)
    ' THE TOOLBAR'S BUTTON STYLE, on the full redraw rather than in `dress`,
    ' because it is the one piece of chrome that FOLLOWS THE THEME: text while
    ' dark, icons otherwise. `studio_style.qt_tool_button_style` is the
    ' decision and this is one `qt.set` -- see that function for why an icon
    ' cannot be made legible on a dark strip without a palette.
    ' THE BROWSER. `qt.refresh` re-reads the subject from THIS frame by the
    ' name the record declares, so the variable has to be called exactly that
    ' -- `studio_shell_qt.nav_subject()` is the one place that name is written,
    ' and gBASIC refuses a subject it cannot find, which makes a drift loud.
    '
    ' A table is the only widget in this vocabulary whose row COUNT can change
    ' without rebuilding the window, which is why the browser is one.
    nav = studio_ui.nav_rows(app)
    z = ui.refresh(win, studio_shell_qt.part_browser())
    app = studio_view_qt._workspaces(win, app)

    ' THE TABS. A reconcile, not a rebuild: a page whose name is unchanged
    ' keeps its editor, with its text, its caret and its undo stack. Studio's
    ' captions carry the unsaved marker and so are exactly what moves, which is
    ' why a page is named after its DOCUMENT and not after what it says.
    app = studio_view_qt._tabs(win, app)

    app = studio_view_qt.render_run(win, app)

    ' THE SEARCH RESULTS, on the full redraw only: they change when a search
    ' is pressed, never while a program runs.
    finds = studio_shell_qt.find_subject(app)
    z = ui.refresh(win, studio_shell_qt.part_finds())
    z = ui.set(win, "find_title", "text", studio_ui.find_results(app).title)

    ' GIT IS IN THE FULL REDRAW AND NEVER IN `render_run`. Reading status
    ' spawns a process, and the poller runs sixteen times a second -- forking
    ' `git status` at that rate is a worse version of the mistake the two-entry
    ' split exists to avoid.
    '
    ' QUIET OUTSIDE A REPOSITORY (§18): the pane is HIDDEN there, so someone
    ' who does not use git never sees it mentioned -- and inside one it holds
    ' the summary (branch, each change), which is what the GTK pane showed. The
    ' first Qt version wrote the one-line `git_label` into a pane that was
    ' always visible; found after the GTK window was gone, because the wiring
    ' diff that guarded the switch compares SIGNALS, and this is what a redraw
    ' writes.
    e = studio_ui.git_engaged(app)
    app = e.app
    z = ui.set(win, studio_shell_qt.part_side_dock("git"), "visible", e.engaged)
    if e.engaged then
        g = studio_ui.git_lines(app)
        app = g.app
        z = ui.set(win, "git_body", "text", join(g.lines, chr(10)))
    end if

    ' THE ASSISTANT TAB, when this workspace shows it.
    app = studio_view_qt.render_assistant(win, app)
    app = studio_view_qt.render_workflow(win, app)
    app = studio_view_qt._art(win, app)

    ' A TEACHING CUE the agent left, drawn and consumed.
    app = studio_view_qt._cue(win, app)

    ' OVERLAY CONFLICTS ARE SURFACED on every full redraw and never acted on
    ' (design §9.3): a conflict that only appeared when you pressed Promote
    ' would be one you found by trying to lose work. Written only when there IS
    ' one, so a Compare's output stays until something conflicts.
    c = studio_ui.overlay_conflicts(app)
    app = c.app
    if count(c.problems) > 0 then
        lines = []
        for each pr in c.problems
            lines = append(lines, pr.name + " / " + pr.section_id + ": " + pr.detail)
        end for
        z = ui.write(win, "ov_diff", join(lines, chr(10)))
    end if

    ' THE MENU MARKS, which are the toolkit's own now. Under GTK a popover of
    ' plain buttons cannot draw a radio mark, so the glyph went in the label;
    ' a QAction is checkable and this is one `qt.set` per state item. Not in
    ' `render_run` -- none of it changes while a program runs.
    for each action in studio_ui.menu_all()
        state = studio_ui.menu_checkable(action)
        if state then
            z = ui.set(win, studio_shell_qt.part_item(action), "checked",
                       studio_ui.menu_checked(app, action))
        end if
    end for
    ' The toolbar's ¶ is the same decision as the menu's checkmark.
    z = ui.set(win, studio_shell_qt.part_tb_whitespace(), "checked",
               studio_ui.shows_whitespace(app))

    ' The title, which carries the unsaved marker as well as the tab does --
    ' conventional, and it costs one property write.
    z = ui.set(win, studio_shell_qt.window_name(), "title",
               studio_shell_qt.title_for(app))

    line = studio_ui.status_text(app)
    if notice != "" then
        line = notice
    end if
    z = ui.set(win, studio_shell_qt.part_status(), "text", line)
    ' The AI sessions, as the entry point last recorded them on the app.
    z = ui.set(win, "ai_status", "text", studio_ui.ai_status_text(app))
    return app
end function

' ---------------------------------------------------------------------------
' The poll redraw.
' ---------------------------------------------------------------------------

function render_run(win, app)
    v = studio_ui.view_for(app)
    app = v.app
    sess = studio_ui.exec_session(app)

    z = ui.set(win, "run_state", "text", studio_ui.run_line(sess))
    z = ui.set(win, "run_section", "text", studio_ui.section_label(app))
    z = ui.set(win, "run_standing", "text", studio_ui.standing_line(app))
    z = ui.set(win, "run_branch", "text", studio_ui.branch_label(app))

    ' HIDDEN RATHER THAN ABSENT, the rule the GTK strip already follows: Run
    ' All is meaningless outside a `.sql` document, and a control that is added
    ' and removed is one whose parent can be destroyed under a live window.
    z = ui.set(win, "run_all_btn", "visible", studio_ui.shows_run_all(app))
    z = ui.set(win, "snippet_btn", "visible", studio_ui.shows_snippets(app))
    z = ui.set(win, "schema_btn", "visible", studio_ui.shows_schema(app))
    gb = studio_ui.shows_live(app)
    on_now = studio_ui.live_now(app)
    z = ui.set(win, "live_chk", "visible", gb)
    if ui.read(win, "live_chk", "checked") != on_now then
        z = ui.set(win, "live_chk", "checked", on_now)
    end if
    z = ui.set(win, "restart_btn", "visible", on_now)
    ll = studio_ui.live_line(app)
    z = ui.set(win, "run_live", "text", ll)
    z = ui.set(win, "run_live", "visible", ll != "")

    z = ui.set(win, "prefix_body", "text", studio_ui.prefix_body(app))
    z = ui.set(win, "target_body", "text", studio_ui.target_body(app))

    errs = studio_ui.error_body(app)
    z = ui.set(win, "err_body", "text", errs)
    ' SAID TWICE ON PURPOSE: in the heading, where the eye lands, and in the
    ' body, where the text is. This pane is the last of three in the console
    ' scroller, so on a short window it is the one below the fold -- and a
    ' heading reading "Errors" over a pane you cannot see is indistinguishable
    ' from one reading "Errors" over "(none)".
    z = ui.set(win, "err_head", "text", studio_ui.error_heading(errs))

    z = ui.set(win, "results_body", "text", studio_ui.results_body(app))

    app = studio_view_qt._gutter(win, app)
    app = studio_view_qt._inline(win, app)

    ' THE BRANCH PANE IS A TABLE, so it follows its subject the way the browser
    ' does -- read out of THIS frame by the name the record declares.
    br = studio_ui.branch_rows(app)
    app = br.app
    branches = []
    for each r in br.rows
        branches = append(branches, { line: studio_ui.branch_line(r) })
    end for
    z = ui.refresh(win, studio_shell_qt.part_branches())
    return app
end function


' THE GUTTER: a mark per line in the active editor's margin.
'
' Two categories, which are Studio's own and which gBASIC named after them:
' `section` at every runnable section's start -- the whole notebook affordance,
' since a cell boundary is otherwise invisible -- and `error` at the parse
' diagnostic's line, which is the only thing in the window that says WHERE a
' syntax error is.
'
' NO CACHE, AND THAT IS THE API SHAPE PAYING OFF. The GTK shell caches what it
' has drawn on `shell.marked` and `shell.errmarked`, gated on the outline's
' revision and on the error lines' signature, because GTK's marks are
' add/remove per line and redrawing them means widget churn at caret-move rate.
' `qt.mark` REPLACES a whole category -- which is what Studio asked for, because
' it recomputes the whole list on every redraw and a cache is a thing to get
' wrong -- so writing it unconditionally is idempotent and cheap, and there are
' two fewer caches here than there.
'
' LINES ARE 1-BASED HERE AND 0-BASED THERE. `studio_ui.section_marks` subtracts
' one because a `Gtk.TextBuffer` counts from zero; `qt.mark` refuses a 0 by
' name, line numbers starting at 1. So the +1 goes at this ONE call site rather
' than `studio_ui` growing a second answer -- the parser's own numbering is
' 1-based and this is putting it back.
function _gutter(win, app)
    doc = studio_docs.active_doc(app.dm)
    if doc = nothing then
        return app
    end if
    part = studio_shell_qt.part_editor(doc.id)
    m = studio_ui.section_marks(app)
    app = m.app
    z = ui.mark(win, part, "section", studio_view_qt._one_based(m.lines))
    e = studio_ui.error_marks(app)
    app = e.app
    z = ui.mark(win, part, "error", studio_view_qt._one_based(e.lines))
    ' A step break's `'' ---` line wears the margin's `break` glyph.
    z = ui.mark(win, part, "break", studio_view_qt._one_based(studio_ui.step_break_lines(app)))
    ' A range shown to the person (show_code, a line link) wears `note`.
    z = ui.mark(win, part, "note", studio_ui.shown_lines(app, doc))
    return studio_view_qt.send_highlights(win, app)
end function

' Find's marks and a shown range, as one list -- gBASIC replaces an
' editor's whole highlight list per call. Sent only when it differs from
' what was last sent to that editor, since this runs on every redraw.
function send_highlights(win, app)
    doc = studio_docs.active_doc(app.dm)
    if doc = nothing then
        return app
    end if
    want = studio_ui.highlights_for(app, doc)
    sig = json_encode(want)
    sent = default(app["hl_sent"], {})
    if default(sent[doc.id], "[]") != sig then
        z = ui.highlight_text(win, studio_shell_qt.part_editor(doc.id), want)
        sent[doc.id] = sig
        app["hl_sent"] = sent
    end if
    return app
end function

' RESULTS UNDER THEIR SECTIONS (gBASIC §0.38 `qt.blocks`), in the active
' editor. `studio_ui.inline_plan` decides which and where; this sends them.
'
' HERE AND NOT ONLY IN `render`, because a run's block appears when it starts
' and is filled when it finishes, and both are the poller's. But the poller is
' sixteen ticks a second and the items READ CAPTURES, so they are built only
' when the PLAN moved -- or when Qt holds a different number of blocks than
' were sent, which is how a rebuilt editor (a theme change) and a block Qt
' dropped with its deleted line are both noticed. `qt.blocks` reconciles by
' id, so an unchanged block keeps its widget either way.
'
' A gBASIC without the verb never gets here (`qt_blocks_ok`, the entry
' point's probe): the results stay in the panes, as they were.
function _inline(win, app)
    if not default(app["qt_blocks_ok"], false) then
        return app
    end if
    p = studio_ui.inline_plan(app)
    app = p.app
    if p.doc_id = "" then
        return app
    end if
    part = studio_shell_qt.part_editor(p.doc_id)
    ' The documentation prose is blocks too, so it goes in the SAME replace:
    ' `qt.blocks` replaces the whole set, and two senders would each erase
    ' the other's. Its folds go with it.
    pp = studio_ui.prose_plan(app)
    app = pp.app
    ' And so are a lesson's check notes, for the same reason.
    lp = studio_ui.lesson_plan(app)
    sig = studio_ui.inline_signature(p) + json_encode(pp.entries) + json_encode(lp.entries)
    sent = app["qt_inline_sent"]
    if is_unknown(sent) then
        sent = {}
    end if
    was = sent[p.doc_id]
    if not is_unknown(was) then
        if was.sig = sig then
            if count(ui.blocks(win, part)) = was.n then
                return app
            end if
        end if
    end if
    it = studio_ui.inline_items(app, p)
    app = it.app
    items = it.items
    for each b in studio_ui.prose_items(pp)
        items = append(items, b)
    end for
    for each b in studio_ui.lesson_items(lp)
        items = append(items, b)
    end for
    z = ui.blocks(win, part, items)
    z = ui.fold(win, part, studio_ui.prose_folds(pp))
    sent[p.doc_id] = { sig: sig, n: count(items) }
    app["qt_inline_sent"] = sent
    return app
end function

function _one_based(lines)
    out = []
    for each n in lines
        out = append(out, n + 1)
    end for
    return out
end function

' ---------------------------------------------------------------------------
' The notebook.
' ---------------------------------------------------------------------------

' Reconcile the tab set, then put each document's text in its editor.
'
' THE TEXT IS WRITTEN ONLY WHERE IT DIFFERS. A `qt.write` that set the same
' string again would still reset the caret and clear the undo stack, which is
' the whole thing the reconcile exists to protect -- so this reads first. That
' is also why a new page's editor is filled here rather than at build time: the
' record carries no text, because text is state and the record is shape.
function _tabs(win, app)
    items = studio_view_qt.editor_handlers(app, studio_view_qt._tab_items(studio_shell_qt.window_for(app)))
    z = ui.refresh(win, studio_shell_qt.part_tabs(), items)
    for each r in studio_ui.tab_rows(app)
        doc = studio_docs.doc_by_id(app.dm, r.doc_id)
        if doc != nothing then
            part = studio_shell_qt.part_editor(r.doc_id)
            have = ui.read(win, part, "text")
            if have != doc.content then
                z = ui.write(win, part, doc.content)
            end if
            app = studio_view_qt._zoom(win, app, part)
            z = studio_view_qt._whitespace(win, app, part)
        end if
    end for
    ' Which page is on top. A document is made active in the MODEL and the
    ' window follows, never the other way round.
    at = studio_view_qt._page_of(app)
    if at >= 0 then
        z = ui.set(win, studio_shell_qt.part_tabs(), "index", at)
    end if
    return app
end function

' The index of the active document among the VISIBLE ones, or -1.
'
' Among the visible ones, because `tab_rows` filters by project -- the notebook
' follows the browser, and a document hidden behind another project is absent
' from both. -1 when the active document is not on screen, which is a state
' `focus_visible_doc` is supposed to prevent and which must not become a wrong
' index if it ever happens.
' THE TEXT SIZE, which nothing on the Qt path applied: the menu items and
' their Ctrl++ / Ctrl+- shortcuts moved the SETTING and the status line said
' "text size 115%" about an editor that never changed -- the dead control the
' theme was before it, found the same way, by the user.
'
' THE BASE IS THE FIRST EDITOR'S OWN FONT, kept on the app like `gitstate`.
' A freshly built editor is always at the desktop's size, and nothing is
' zoomed before the base is taken, so the first one seen is the base -- and
' every editor built later (a new tab, or a theme change rebuilding them all)
' comes back at that size and is set again here. Written only where the size
' DIFFERS, the rule the text above follows: the reconcile keeps editors, and a
' font set per redraw would be work at redraw rate for nothing.
function _zoom(win, app, part)
    size = ui.read(win, part, "font_size")
    base = app["qt_font_base"]
    if is_unknown(base) then
        base = size
        app["qt_font_base"] = base
    end if
    want = studio_style.qt_zoomed_size(base, studio_ui.editor_zoom(app))
    if size != want then
        z = ui.set(win, part, "font_size", want)
    end if
    return app
end function

' INVISIBLE CHARACTERS, a setting on the editor (gBASIC §0.36) and read back
' from Qt's own text option. Written only where it differs, like the font, so
' a new tab or a theme-rebuilt editor is caught by the next render.
function _whitespace(win, app, part)
    want = studio_ui.shows_whitespace(app)
    if ui.read(win, part, "whitespace") != want then
        z = ui.set(win, part, "whitespace", want)
    end if
    return nothing
end function

function _page_of(app)
    return studio_ui.front_page(app).index
end function

' The `tabs` container's items, out of a freshly built record -- which is
' exactly what `ui.refresh(win, name, items)` takes. A redraw is therefore
' "build the record again and hand over the part that changed", with no second
' description of what a tab is.
' EACH EDITOR'S OWN HANDLERS, put inside its page.
'
' gBASIC connects a handler exactly when the widget it TARGETS is built --
' at `qt.open` or by the `qt.refresh` that builds it (fixed upstream at
' 3d3f7d9; before that a refreshed child's handlers were never connected, which
' is why Ctrl+wheel waited). So every page carries its editor's handlers from
' the start, and an editor KEPT by a reconcile is untouched and connected once.
'
' THE HANDLERS ARE DATA ON THE APP (`qt_editor_handlers`, a list of
' `{ signal, handler }`), set by the entry point. This file makes no decision
' about them and the shell never sees them, which is what keeps
' `studio_shell_qt` callable with no Qt -- the arrangement `qt_wire` has.
' Pages pair with `tab_rows` by position, which is how `_editors` built them;
' the welcome page has no row and no editor, and is passed through.
' BYTE BEAVER in the header row and on the welcome page: the file for the
' theme in front (gray under print), put on the picture only when it differs,
' so a redraw does not reload an image. Decided in `studio_style.art_file`.
function _art(win, app)
    if not studio_ui.ui_can(app, "figures") then
        return app
    end if
    th = studio_ui.theme_of(app)
    z = studio_view_qt._picture(win, studio_shell_qt.part_brand_pic(), studio_style.art_file(th, "head"))
    if studio_shell_qt.welcome_shown(app) then
        z = studio_view_qt._picture(win, studio_shell_qt.part_welcome_pic(), studio_style.art_file(th, "portrait"))
    end if
    return app
end function

function _picture(win, part, f)
    if f = "" then
        return nothing
    end if
    if ui.read(win, part, "file") != f then
        z = ui.set(win, part, "file", f)
    end if
    return nothing
end function

function editor_handlers(app, pages)
    hs = default(app["qt_editor_handlers"], [])
    ah = default(app["qt_assistant_handlers"], [])
    wh = default(app["qt_workflow_handlers"], [])
    welh = default(app["qt_welcome_handlers"], [])
    rows = studio_ui.tab_rows(app)
    out = []
    i = 0
    for each pg in pages
        name = default(pg["name"], "")
        if name = "page_welcome" then
            ' THE WELCOME PAGE's buttons, the same way: it exists only while
            ' no tab is open.
            its = pg.items
            for each h in welh
                its = append(its, { kind: "handler", target: h.target,
                                    event: h.event, handler: h.handler })
            end for
            pg.items = its
        end if
        if name = studio_shell_qt.part_workflow_page() then
            its = pg.items
            for each h in wh
                its = append(its, { kind: "handler", target: h.target,
                                    event: h.event, handler: h.handler })
            end for
            pg.items = its
        end if
        if name = studio_shell_qt.part_assistant_page() then
            ' THE ASSISTANT PAGE's buttons, for the same reason: the page
            ' exists only while its tab is open, and a handler is connected
            ' when the widget it targets is built.
            its = pg.items
            for each h in ah
                its = append(its, { kind: "handler", target: h.target,
                                    event: h.event, handler: h.handler })
            end for
            pg.items = its
        else
            if i < count(rows) and name != "page_welcome" then
                ed = studio_shell_qt.part_editor(rows[i].doc_id)
                its = pg.items
                for each h in hs
                    its = append(its, { kind: "handler", target: ed,
                                        event: h.event, handler: h.handler })
                end for
                pg.items = its
                i = i + 1
            end if
        end if
        out = append(out, pg)
    end for
    return out
end function

' The same, over a whole window record, for `qt.open` -- the editors open at
' launch are built there and not by a refresh.
function with_editor_handlers(app, node)
    if has(node, "word") then
        if node.word = "tabs" then
            node.items = studio_view_qt.editor_handlers(app, node.items)
            return node
        end if
    end if
    if has(node, "items") then
        out = []
        for each c in node.items
            out = append(out, studio_view_qt.with_editor_handlers(app, c))
        end for
        node.items = out
    end if
    return node
end function

' DRAW A TEACHING CUE (STU-10) and CONSUME it: a cue left on the app would be
' re-drawn by every later redraw, so the window would go on pointing at
' something the agent said once. The previous cue is taken off first -- two
' highlights at once would leave the first on a widget nothing will clear.
'
' A highlight or pulse is the part's `emphasis` (`studio_teaching.emphasis`):
' "outline" or "strong", and "none" takes it off; a PULSE also leaves its
' deadline on the app, and the entry point's poller takes it off when that
' passes, since a renderer runs only when something changes. `reveal` raises
' the dock the part is in; `focus` moves the keyboard; `annotate` puts `note`
' marks in the editor's margin over the line range.
function _cue(win, app)
    c = app["teach"]
    if is_unknown(c) then
        return app
    end if
    if c = nothing then
        return app
    end if
    app["teach"] = nothing
    if not c.ok then
        return app
    end if
    app = studio_view_qt.clear_cue(win, app)
    t = studio_shell_qt.teach_target(app, c.widget)
    if t.part = "" then
        return app
    end if
    if t.dock != "" then
        z = ui.invoke(win, t.dock, "raise")
    end if
    if c.gesture = "annotate" then
        r = studio_teaching.range_of(c.detail)
        if r.ok then
            lines = []
            n = r.first
            while n <= r.last
                lines = append(lines, n)
                n = n + 1
            end while
            z = ui.mark(win, t.part, "note", lines)
            app["qt_teach_notes"] = t.part
        end if
        return app
    end if
    if c.gesture = "focus" then
        z = ui.invoke(win, t.part, "focus")
        return app
    end if
    if c.gesture = "reveal" then
        if t.dock = "" then
            z = ui.invoke(win, t.part, "focus")
        end if
        return app
    end if
    em = studio_teaching.emphasis(c.gesture)
    if em = "" then
        return app
    end if
    z = ui.set(win, t.part, "emphasis", em)
    app["qt_teach_on"] = t.part
    if c.gesture = "pulse" then
        app["qt_pulse_until"] = monotonic() + studio_teaching.pulse_ms() / 1000
    end if
    return app
end function

' Take the last cue off: its emphasis, its pulse deadline, and any margin
' notes an annotation left.
function clear_cue(win, app)
    ' `lit`, not `on`: ON is a reserved word.
    lit = app["qt_teach_on"]
    if not is_unknown(lit) then
        if lit != nothing then
            z = ui.set(win, lit, "emphasis", "none")
        end if
    end if
    app["qt_teach_on"] = nothing
    app["qt_pulse_until"] = nothing
    notes = app["qt_teach_notes"]
    if not is_unknown(notes) then
        if notes != nothing then
            z = ui.mark(win, notes, "note", [])
        end if
    end if
    app["qt_teach_notes"] = nothing
    return app
end function

function _tab_items(node)
    if has(node, "word") then
        if node.word = "tabs" then
            return node.items
        end if
    end if
    if has(node, "items") then
        for each c in node.items
            found = studio_view_qt._tab_items(c)
            if count(found) > 0 then
                return found
            end if
        end for
    end if
    return []
end function

end library
