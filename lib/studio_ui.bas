' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_ui.bas — the INTENT layer between the GTK shell and the app model.
'
' STU-2B exists because the shell rendered but could not be driven: there were no
' signal handlers at all. Wiring them raises a testing problem, because a handler
' runs inside GTK's dispatch and the headless suite has no GTK. The answer this
' phase settles on is a split:
'
'   * A HANDLER is an ADAPTER. It extracts one plain value from the widget (a row
'     index, a page number, a buffer's text), calls exactly one function here, and
'     asks for a redraw. It contains no decisions and touches no model state.
'   * EVERY decision lives in this library, as an ordinary function over plain
'     data that a headless test calls directly.
'
' The point is not that handlers are tidy. It is that what a handler still does
' after the split is too small to hide a bug in, so the untestable surface shrinks
' to the widget-to-value extraction itself — which the display tier then covers by
' synthesising real GTK signals (see tests/run_studio.sh, ui_gui).
'
' Every function here takes the app record and plain values, returns a record
' whose `app` field is the updated app, and NEVER touches gi/GTK. This file must
' stay loadable with no display and no typelib.
'
' The row model is the load-bearing part. `nav_rows` produces the browser's rows
' ONCE, and both the renderer and `activate_row` consume that same array — the
' renderer to build one widget per row, the dispatcher to decide what row N means.
' A second, independently-derived row list would drift the moment the filesystem
' changed between a render and a click, and the user would activate a row they
' never saw. Rendering and dispatch read the same array or this is not safe.
library studio_ui


    ' Dependencies, declared rather than assumed. A library that calls into
    ' another must load it: relying on the caller to have done so turns a
    ' missing load into a runtime failure deep inside a call, and it stops
    ' working entirely once these libraries live in separate projects.
    load filetree
    load persist
    load studio_model
    load studio_docs
    load studio_drafts
    load studio_assistant
    load studio_workflow
    load studio
    load studio_sections
    load studio_session
    load studio_kernel
    load studio_find
    load studio_results
    load studio_projects
    load studio_projfile
    load studio_sql
    load studio_secrets
    load studio_templates
    load studio_schema
    load studio_branches
    load studio_overlays
    load studio_viewers
    load studio_table
    load studio_git
    load studio_lesson
    load studio_paths

    ' Entries the browser does not show.
    '
    ' `.git` is the one that matters and it is not merely noise: it is a
    ' directory of thousands of files that a user can EXPAND, and filetree scans
    ' an expanded directory eagerly. One curious click on a real repository would
    ' have walked every loose object in it.
    '
    ' Dotfiles generally are hidden for the ordinary reason — `.gbasic/` is
    ' Studio's own metadata (§2.2 says unobtrusive) and a project browser that
    ' leads with four dot-directories is showing plumbing before content.
    ' One deliberate exception: `.gstudio.json`. It is the only file in this
    ' directory Studio ever writes, it is written only because somebody asked
    ' for it, and hiding a file you consented to is how it becomes the
    ' uninvited metadata the whole design is avoiding. It is also hand-edited,
    ' which a browser that will not show it makes needlessly awkward.
    function hidden_entry(name)
        if name = studio_projfile.filename() then
            return false
        end if
        return left(name, 1) = "."
    end function

    ' ---- a project's own state file -----------------------------------------
    '
    ' Section anchors, the branch tree and the overlays live in
    ' `<home>/state/<key>.json`, one file per project, instead of all together
    ' in the session record. Cached on `app.pstate` and flushed by
    ' `studio.persist`, which is the same in-memory-until-exit behaviour they
    ' had inside the workspace — only the file they land in changed. It is NOT
    ' written on every mutation: the section fold runs at cursor-move rate.

    ' Which project a document belongs to: its IDENTITY, which must not depend
    ' on which workspace shows it, on which of its folders that workspace
    ' holds, or on folders being added and removed over time. In order:
    '
    '   1. The nearest folder holding a `.gstudio.json`, walking up from the
    '      file no higher than the outermost root (of any workspace) holding
    '      it. A declared project is its own identity.
    '   2. EXISTING WORK WINS: the nearest folder, at ANY height, whose saved
    '      state already holds this file's sections -- the state in memory
    '      first, then the files in <home>/state. So adding a parent root, or
    '      removing one, cannot move a file away from its anchors, branches
    '      and overlays (`ui_nestedgrow`: src/ first, its parent added and
    '      removed, the work found every time).
    '   3. A file with no work anywhere: the outermost root holding it.
    '
    ' "" when the document is under no root at all -- a file opened by path
    ' with nothing adopted -- and its state then lives in memory only.
    '
    ' Steps 2 and 3 read state files, so their answer is CACHED per document,
    ' for as long as the set of roots is unchanged. Step 1 is stats only and
    ' is asked every time, so a hand-written `.gstudio.json` still takes
    ' effect at once.
    function project_path_for(app, doc)
        if doc = nothing then
            return ""
        end if
        roots = studio_ui._all_roots(app)
        outer = ""
        for each pr in roots
            if studio_ui._under(doc.path, pr.path) then
                if outer = "" or len(pr.path) < len(outer) then
                    outer = pr.path
                end if
            end if
        end for
        if outer = "" then
            return ""
        end if
        dir = studio_docs._dirname(doc.path)
        while dir != ""
            pf{file} = dir + "/.gstudio.json"
            if exists(pf) then
                return dir
            end if
            if dir = outer or not studio_ui._under(dir, outer) then
                dir = ""
            else
                dir = studio_docs._dirname(dir)
            end if
        end while
        sig = studio_ui._roots_sig(roots)
        cache = app["projfor"]
        if not is_unknown(cache) then
            if cache.sig = sig then
                hit = cache.map[doc.path]
                if not is_unknown(hit) then
                    return hit
                end if
            end if
        end if
        found = studio_ui._where_work_is(app, doc)
        if found = "" then
            found = outer
        end if
        return found
    end function

    ' Remember a document's project (see `project_path_for`). Kept apart from
    ' the lookup so the lookup stays a function of the app, not a mutation.
    function remember_project(app, doc, path)
        if doc = nothing then
            return app
        end if
        sig = studio_ui._roots_sig(studio_ui._all_roots(app))
        cache = app["projfor"]
        if is_unknown(cache) then
            cache = { sig: sig, map: {} }
        end if
        if cache.sig != sig then
            cache = { sig: sig, map: {} }
        end if
        m = cache.map
        m[doc.path] = path
        cache.map = m
        app["projfor"] = cache
        return app
    end function

    function _roots_sig(roots)
        out = []
        for each pr in roots
            out = append(out, pr.path)
        end for
        return join(out, chr(10))
    end function

    ' The nearest folder above a document whose saved state holds its
    ' sections: the state held in memory, then each ancestor's state file.
    ' "" when there is none.
    function _where_work_is(app, doc)
        dk = studio_ui.doc_key(doc)
        held = app["pstate"]
        dir = studio_docs._dirname(doc.path)
        while dir != "" and dir != "/"
            if not is_unknown(held) then
                if held != nothing then
                    if held.path = dir and studio_ui._holds_doc(held.state, dk) then
                        return dir
                    end if
                end if
            end if
            key = studio_projects.key_for(dir, "")
            sf{file} = studio_projects.state_path(app.paths.home, key)
            if exists(sf) then
                if studio_ui._holds_doc(studio_projects.open(app.paths.home, key), dk) then
                    return dir
                end if
            end if
            dir = studio_docs._dirname(dir)
        end while
        return ""
    end function

    function _holds_doc(state, doc_key)
        for each e in studio_sections._bundle(state.sections)
            if e.doc_id = doc_key then
                return true
            end if
        end for
        return false
    end function

    ' The roots (projects) of every workspace the session holds, the one in
    ' front first.
    function _all_roots(app)
        out = []
        ws = app.model.workspace
        cur = ""
        if ws != nothing then
            cur = ws.id
            for each pr in ws.projects
                out = append(out, pr)
            end for
        end if
        others = app.model["workspaces"]
        if not is_unknown(others) then
            for each w in others
                if w.id != cur then
                    for each pr in w.projects
                        out = append(out, pr)
                    end for
                end if
            end for
        end if
        return out
    end function

    ' The active workspace's root holding `path` (the deepest), or nothing.
    function root_for(app, path)
        ws = app.model.workspace
        if ws = nothing or path = "" then
            return nothing
        end if
        best = nothing
        for each pr in ws.projects
            if pr.path = path or studio_ui._under(path, pr.path) then
                if best = nothing then
                    best = pr
                else
                    if len(pr.path) > len(best.path) then
                        best = pr
                    end if
                end if
            end if
        end for
        return best
    end function

    ' ---- what each consumer follows (docs/ROADMAP.md, "Replacing the active
    ' project"). Nothing here is stored except `nav.focus_path`; each answer is
    ' derived where it is asked.

    ' The directory Git follows: the most recent file activation or tree
    ' selection, whichever came last (a file's own folder, since one root may
    ' hold several repositories); else the active document's; else the first
    ' root.
    function focus_dir(app)
        ws = app.model.workspace
        if ws = nothing then
            return ""
        end if
        f = ws.nav.focus_path
        if f = "" then
            d = studio_docs.active_doc(app.dm)
            if d != nothing then
                f = d.path
            end if
        end if
        if f = "" then
            if count(ws.projects) > 0 then
                return ws.projects[0].path
            end if
            return ""
        end if
        if studio_docs._is_dir(f) then
            return f
        end if
        return studio_docs._dirname(f)
    end function

    ' Where a relative path means something -- an assistant's tool call, Find's
    ' default folder: the root holding the ACTIVE DOCUMENT, else the first
    ' root. Deliberately NOT the tree selection: browsing another checkout must
    ' not move where an agent resolves a path.
    function work_dir(app)
        ws = app.model.workspace
        if ws = nothing then
            return ""
        end if
        d = studio_docs.active_doc(app.dm)
        if d != nothing then
            r = studio_ui.root_for(app, d.path)
            if r != nothing then
                return r.path
            end if
        end if
        if count(ws.projects) > 0 then
            return ws.projects[0].path
        end if
        return ""
    end function

    ' The active document's project state, loading it on first use and swapping
    ' it when the caret moves to a document in another project. The outgoing
    ' state is WRITTEN on the way out: a project switch is exactly when its
    ' anchors would otherwise be dropped on the floor.
    function project_state(app)
        doc = studio_docs.active_doc(app.dm)
        want = studio_ui.project_path_for(app, doc)
        app = studio_ui.remember_project(app, doc, want)
        held = app["pstate"]
        if not is_unknown(held) then
            if held != nothing then
                if held.path = want then
                    return { app: app, state: held.state, path: want, key: held.key }
                end if
                if held.key != "" then
                    saved = studio_projects.save(app.paths.home, held.key, held.state)
                end if
            end if
        end if
        ' Identity is resolved HERE and nowhere else: this is the one place
        ' holding both the path and the project's own file. `studio_projects`
        ' takes a key from here on and never learns what a directory is.
        key = studio_projects.key_for(want, studio_ui.project_id(want))
        st = studio_projects.open(app.paths.home, key)
        app["pstate"] = { path: want, key: key, state: st }
        return { app: app, state: st, path: want, key: key }
    end function

    ' A project's stable id, or "" — read straight off `.gstudio.json`.
    '
    ' NOT cached. The read is one small file and it happens on a project switch,
    ' which is a click; `nav_rows` already stats a whole directory tree on every
    ' redraw, so a cache here would buy nothing measurable and cost the thing
    ' that matters — hand-editing `.gstudio.json` takes effect on the next
    ' redraw, with no invalidation rule to get wrong.
    function project_id(project_path)
        if project_path = "" then
            return ""
        end if
        return studio_projfile.read_spec(project_path).id
    end function

    ' Put a mutated state back on the app. In memory only; `studio.persist`
    ' writes it, and so does a project switch above.
    function set_project_state(app, state)
        held = app["pstate"]
        pth = ""
        key = ""
        if not is_unknown(held) then
            if held != nothing then
                pth = held.path
                key = held.key
            end if
        end if
        app["pstate"] = { path: pth, key: key, state: state }
        return app
    end function

    ' ---- how PERSISTED per-document state is keyed --------------------------
    '
    ' By PATH, not by the minted `doc-N` id.
    '
    ' A document id is a live-session handle: closing a tab throws it away, and
    ' reopening the same file mints the next one. Anything persisted under it is
    ' therefore unreachable after a close — and worse than unreachable. Section
    ' ids are deliberately NOT in file order (STU-3 re-matches them across edits,
    ' so an inserted function keeps the ids below it), while a state derived
    ' fresh numbers them in file order. Measured: a file whose sections were
    ' sec-4, sec-3, sec-1, sec-2 came back as sec-1, sec-2, sec-3, sec-4 — so
    ' every result filed against sec-4 now names a DIFFERENT function, and the
    ' results pane shows it confidently. Silent misattribution is worse than
    ' loss.
    '
    ' `studio_sections` and `studio_branches` never interpret this value; they
    ' only compare it. So the fix is entirely in what gets handed to them.
    function doc_key(doc)
        if doc = nothing then
            return ""
        end if
        return doc.path
    end function

    ' ---- what KIND of file is open ------------------------------------------
    '
    ' Studio opens anything — a README, a Makefile, a JSON fixture beside the
    ' code are all part of a project — but only gBASIC has sections, an outline,
    ' diagnostics or a Run button. Every document used to be handed to
    ' `source_outline` regardless, so opening README.md answered "this file does
    ' not parse — error 1:1 unexpected token" about a file that is not supposed
    ' to parse, and the gutter marked line 1. A pane asserting that a markdown
    ' document is broken gBASIC is worse than a pane saying nothing.
    '
    ' The suffixes are the `globs` of `gbasic.lang` (`*.bas;*.gb`), which is the
    ' file the EDITOR highlights from — so "is this gBASIC" has one answer here
    ' and not two that can drift apart.
    ' `.gbas` IS gBASIC's OWN since 2026-12-12 (Matthew's ruling, for 1.0):
    ' `.bas` is shared with VB, QB64 and FreeBASIC. `.bas` is still read for
    ' good, and `.gb` still runs; what Studio MAKES is `.gbas`
    ' (`gbasic_ext`), as gBASIC's loader prefers it (its source_ext.h).
    function gbasic_suffixes()
        return [".gbas", ".bas", ".gb"]
    end function

    function gbasic_ext()
        return ".gbas"
    end function

    ' The file New Project writes and opens.
    function main_file()
        return "main" + studio_ui.gbasic_ext()
    end function

    ' WHICH SYNTAX DEFINITION AN EDITOR HIGHLIGHTS WITH, by NAME -- a Qt
    ' `source` takes a definition name and never an extension, deliberately:
    ' by extension `*.bas` resolves to FreeBASIC. So gBASIC is Studio's own
    ' suffix rule (`is_gbasic`), and everything else is this table of
    ' KSyntaxHighlighting names, each measured to resolve on this machine.
    ' "" means NO definition: a plain editor -- themed like the rest since
    ' gBASIC db8c3ad -- which is right for a `.txt` and for anything this
    ' table does not know.
    '
    ' A REGRESSION FROM GTK, found while pruning CLAUDE.md: the Qt shell built
    ' every editor as `language: "gBASIC"`, so a README, a `.sql` file and a
    ' Python script were all highlighted as gBASIC. The GTK editor asked the
    ' toolkit to guess per file; Qt deliberately offers no guess, so the
    ' table is Studio's, and small on purpose.
    function highlight_language(path)
        if studio_ui.is_gbasic(path) then
            return "gBASIC"
        end if
        leaf = lower(studio_ui._leaf(path))
        if leaf = "makefile" then
            return "Makefile"
        end if
        for each e in studio_ui._highlight_table()
            if ends_with(leaf, e.suffix) then
                return e.name
            end if
        end for
        return ""
    end function

    function _highlight_table()
        return [ { suffix: ".md", name: "Markdown" }, { suffix: ".markdown", name: "Markdown" },
                 { suffix: ".sql", name: "SQL" }, { suffix: ".json", name: "JSON" },
                 { suffix: ".py", name: "Python" }, { suffix: ".sh", name: "Bash" },
                 { suffix: ".bash", name: "Bash" }, { suffix: ".c", name: "C" },
                 { suffix: ".h", name: "C" }, { suffix: ".cpp", name: "C++" },
                 { suffix: ".hpp", name: "C++" }, { suffix: ".cc", name: "C++" },
                 { suffix: ".js", name: "JavaScript" }, { suffix: ".ts", name: "TypeScript" },
                 { suffix: ".html", name: "HTML" }, { suffix: ".htm", name: "HTML" },
                 { suffix: ".css", name: "CSS" }, { suffix: ".xml", name: "XML" },
                 { suffix: ".yaml", name: "YAML" }, { suffix: ".yml", name: "YAML" },
                 { suffix: ".toml", name: "TOML" }, { suffix: ".ini", name: "INI Files" },
                 { suffix: ".cfg", name: "INI Files" }, { suffix: ".rs", name: "Rust" },
                 { suffix: ".go", name: "Go" } ]
    end function

    ' Case-insensitively, because a file named README.BAS is still gBASIC and
    ' the only thing a case-sensitive check would change is whether Studio can
    ' run it.
    function is_gbasic(path)
        low = lower(path)
        for each ext in studio_ui.gbasic_suffixes()
            if ends_with(low, ext) then
                return true
            end if
        end for
        return false
    end function

    ' ---- the browser row model ---------------------------------------------

    ' The visible browser rows, in display order. Each row:
    '   { kind, label, path, project_id }
    ' kind is "info" (not actionable), "project", "dir" or "file" — the last two
    ' carried straight through from filetree so the tree and the dispatcher agree
    ' on what a row is by construction rather than by a parallel convention.
    '
    ' `label` is the exact text the renderer draws, so the label and the action can
    ' never describe different things.
    function nav_rows(app)
        rows = []
        ws = app.model.workspace
        if ws = nothing then
            rows = append(rows, studio_ui._row("info", "(no workspace open)", 0, "", "", ""))
            ' The empty state is exactly where someone finds out what this window
            ' can do, and it said only what it could NOT do. Both routes in are
            ' named here, because neither is guessable from a row of buttons and
            ' a field labelled "name".
            rows = append(rows, studio_ui._row("info", "New Project starts a fresh one", 0, "", "", ""))
            rows = append(rows, studio_ui._row("info", "or Add Existing Project or Folder… (Workspace menu)", 0, "", "", ""))
            return rows
        end if
        ' No "Workspace: ..." heading: the window's workspace drop-down says
        ' which workspace this is.
        if count(ws.projects) = 0 and count(ws.files) = 0 then
            rows = append(rows, studio_ui._row("info", "Workspace menu: New Project… or Add Existing Project or Folder…", 0, "", "", ""))
            return rows
        end if
        ' EVERY root, each expandable on its own, so several folders can be
        ' browsed at once. A root's expansion is `nav.open_roots`, by id.
        for each pr in ws.projects
            open = studio_model.is_root_open(ws, pr.id)
            glyph = studio_ui.glyph_closed()
            if open then
                glyph = studio_ui.glyph_open()
            end if
            rows = append(rows, studio_ui._row("project", pr.name, 0, glyph, pr.path, pr.id))
            if open then
                rows = studio_ui._root_rows(rows, ws, pr)
            end if
        end for
        ' Loose files, beside the roots.
        for each f in ws.files
            rows = append(rows, studio_ui._row("file", studio_ui._leaf(f), 0, studio_ui.glyph_file(), f, ""))
        end for
        return rows
    end function

    ' An expanded root's tree, appended to `rows`.
    function _root_rows(rows, ws, proj)
        ' The project's own say about what is not worth showing. Read per
        ' redraw on purpose (see `project_id`): `filetree.scan` below walks the
        ' tree anyway, so one small file is inside the noise, and editing
        ' `.gstudio.json` then takes effect on the next redraw.
        spec = studio_projfile.read_spec(proj.path)
        nodes = filetree.scan(proj.path, ws.nav.expanded)
        flat = filetree.flatten(nodes)
        note = studio_ui._empty_note(flat, 0, 0 - 1, spec)
        if note != "" then
            here{dir} = proj.path
            if not exists(here) then
                note = "(folder not found)"
            end if
            rows = append(rows, studio_ui._row("info", note, 1, "", "", proj.id))
            return rows
        end if
        i = 0
        n = count(flat)
        while i < n
            r = flat[i]
            i = i + 1
            if studio_ui.hidden_entry(r.name) then
                continue
            end if
            if studio_projfile.ignored(spec, r.name) then
                continue
            end if
            glyph = studio_ui.glyph_file()
            if r.kind = "dir" then
                if r.expanded then
                    glyph = studio_ui.glyph_open()
                else
                    glyph = studio_ui.glyph_closed()
                end if
            end if
            ' One deeper than `filetree` counts, because everything in the tree
            ' sits under its root's row.
            rows = append(rows, studio_ui._row(r.kind, r.name, r.depth + 1, glyph, r.path, proj.id))
            ' An EXPANDED directory with nothing to show says so.
            '
            ' Without this, opening an empty folder changed the arrow and
            ' nothing else, and the rows below it -- its SIBLINGS, which sort
            ' after it because directories come first -- stayed exactly where
            ' they were. That reads as a control that does not work, and it was
            ' reported as one. The note is an `info` row: not clickable, no
            ' context menu, nothing to select.
            if r.kind = "dir" then
                if r.expanded then
                    note = studio_ui._empty_note(flat, i, r.depth, spec)
                    if note != "" then
                        rows = append(rows, studio_ui._row("info", note, r.depth + 2, "", "", proj.id))
                    end if
                end if
            end if
        end while
        return rows
    end function

    ' What to say under an expanded directory that shows nothing, or "" when it
    ' has something to show. `at` is the index just past the directory in the
    ' FLATTENED list, so its children are the run of entries deeper than it.
    '
    ' The two cases are told apart because they are different facts about the
    ' directory: one is empty, the other is full of things this browser does not
    ' display, and "(empty)" about a folder holding six dotfiles would be a
    ' statement Studio cannot support.
    function _empty_note(flat, at, depth, spec)
        any = false
        shown = false
        i = at
        n = count(flat)
        while i < n
            c = flat[i]
            if c.depth <= depth then
                ' Out of this directory and into the next sibling.
                i = n
            else
                any = true
                hidden = studio_ui.hidden_entry(c.name)
                if not hidden then
                    ignored = studio_projfile.ignored(spec, c.name)
                    if not ignored then
                        shown = true
                        i = n
                    end if
                end if
                i = i + 1
            end if
        end while
        if shown then
            return ""
        end if
        if any then
            return "(hidden files only)"
        end if
        return "(empty)"
    end function

    ' ---- the browser's glyphs -----------------------------------------------
    '
    ' Two characters each, so the names line up in a column whatever the glyph.
    ' They are geometric shapes from the Unicode block every mainstream UI font
    ' carries — not an icon theme, which is where `dialog-error` went wrong: a
    ' theme can be missing a name, but a font missing U+25B8 would be missing
    ' most of its own bullet characters too.
    '
    ' Filled and hollow for the ACTIVE project rather than an asterisk and two
    ' spaces: "which of these am I in" is answered by a shape being solid, and
    ' a blank is not a shape.
    function glyph_active()
        return "●"
    end function

    function glyph_inactive()
        return "○"
    end function

    function glyph_open()
        return "▾"
    end function

    function glyph_closed()
        return "▸"
    end function

    ' A file has no disclosure of its own, and a space holds the column open.
    ' ONE character, like the others: the gap between a glyph and a name is
    ' layout, not text, so the widget puts it there with box spacing and
    ' `row_label` puts it there with a space. Two characters of a proportional
    ' font is a column nobody measured.
    function glyph_file()
        return " "
    end function

    ' A browser row: what it IS, in parts, plus the flat `label` the goldens and
    ' the status line read.
    '
    ' The parts are the point. Indentation used to be spaces inside `label`, so
    ' depth was encoded in a presentation string and the renderer had no choice
    ' but to draw it that way — in a PROPORTIONAL font, where two spaces are
    ' whatever the font says they are. The shell indents with a margin now and
    ' the label carries only the glyph and the name, which is also what lets the
    ' name ellipsize without the indentation ellipsizing with it.
    '
    ' `label` is still produced, here, once. It is what `tests/drivers/ui.bas`
    ' addresses rows by and what the display tiers print, and deriving it in one
    ' place is what keeps the two renderings from drifting — the mistake
    ' `projects[].documents` made was two independent records of one thing.
    function _row(kind, name, depth, glyph, path, project_id)
        return { kind: kind, name: name, depth: depth, glyph: glyph,
                 label: studio_ui.row_label(kind, name, depth, glyph),
                 ' The same row without its indentation, for a widget that
                 ' indents by itself. Derived here beside `label` so the two
                 ' cannot disagree about the glyph or the separator.
                 text: studio_ui.row_text(kind, name, glyph),
                 path: path, project_id: project_id }
    end function

    ' The flat rendering: two spaces per level, the glyph, a separating space,
    ' then the name. A row with no glyph at all (the info rows) gets no
    ' separator either, or every one of them would start with a space.
    '
    ' BUILT FROM `row_text` rather than beside it, because a real TREE widget
    ' does the indentation itself and so wants the glyph and the name WITHOUT
    ' it. Two independent renderings of one row is the `projects[].documents`
    ' mistake; one of them derived from the other is not.
    function row_label(kind, name, depth, glyph)
        indent = ""
        i = 0
        while i < depth
            indent = indent + "  "
            i = i + 1
        end while
        return indent + studio_ui.row_text(kind, name, glyph)
    end function

    ' A row WITHOUT its indentation: the glyph, a separating space, the name.
    '
    ' What a tree widget wants, the indentation being the tree's own job. The
    ' glyphs stay Studio's -- `●` `○` for which project is active, `▾` `▸` for
    ' a directory -- because Studio owns expansion and the widget does not, so
    ' the widget has no arrows to draw. gBASIC measured why that matters: after
    ' a collapse Qt's own NotHidden iterator still counts every row, so there
    ' is no "visible index" and an index can only mean the rows the program
    ' handed over. Studio hands over the visible ones, which is the invariant
    ' `nav_rows` already rests on.
    function row_text(kind, name, glyph)
        if glyph = "" then
            return name
        end if
        return glyph + " " + name
    end function

    ' Activate the row at `index` of the row array the view actually rendered.
    ' Returns { app, action, detail }, where action is one of:
    '   "out-of-range" — no such row (a stale index; the model is untouched)
    '   "none"         — an informational row; nothing to do
    '   "project"      — the project became active
    '   "expand"       — a directory was opened
    '   "collapse"     — a directory was closed
    '   "open"         — a file was opened into a document tab; detail is
    '                    "<status> <doc-id>" from the document manager
    '
    ' `rows` is passed in rather than recomputed so the action is decided against
    ' what the user saw, not against a filesystem that may have moved underneath.
    function activate_row(app, rows, index)
        if index < 0 then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        n = count(rows)
        if index >= n then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        row = rows[index]
        kind = row.kind

        if kind = "info" then
            return { app: app, action: "none", detail: "" }
        end if

        ' A ROOT opens and closes like a directory. There is no active project
        ' to switch to: every root is on show at once.
        if kind = "project" then
            ws = app.model.workspace
            was_open = studio_model.is_root_open(ws, row.project_id)
            ws = studio_model.toggle_root(ws, row.project_id)
            ws = studio_model.set_selected_path(ws, row.path)
            app = studio.set_workspace(app, ws)
            act = "expand"
            if was_open then
                act = "collapse"
            end if
            return { app: app, action: act, detail: row.path }
        end if

        if kind = "dir" then
            ws = app.model.workspace
            was_open = studio_model.is_expanded(ws, row.path)
            ws = studio_model.toggle_expanded(ws, row.path)
            ws = studio_model.set_selected_path(ws, row.path)
            app = studio.set_workspace(app, ws)
            act = "expand"
            if was_open then
                act = "collapse"
            end if
            return { app: app, action: act, detail: row.path }
        end if

        ' A file: select it in the browser, then open it into a tab. Opening is
        ' the document manager's business — reuse of an already-open path, the
        ' missing-file case and the directory case are all decided there.
        ws = app.model.workspace
        ws = studio_model.set_selected_path(ws, row.path)
        app = studio.set_workspace(app, ws)
        ' A LARGE FILE IS ASKED ABOUT FIRST: the editor holds a file whole
        ' (measured: 1.25 GB for 193 MB, 2 GB with edit events), and the data
        ' view reads it a window at a time. `big-file` opens nothing; the
        ' window asks, then calls `open_anyway` or opens the data view. A
        ' file already in a tab is just shown.
        if studio_docs.find_open(app.dm, row.path) = "" then
            if studio_ui.is_big_file(row.path) then
                return { app: app, action: "big-file", detail: row.path, project_id: row.project_id }
            end if
        end if
        opened = studio.open_from_browser(app, row.project_id, row.path)
        return { app: opened.app, action: "open", detail: opened.status + " " + opened.id }
    end function

    ' Where the editor stops being the right place for a file. Twenty
    ' megabytes: a code file is kilobytes, and past this the editor's memory
    ' (about ten times the file, measured) and a whole-text read per change
    ' both start to show.
    function big_file_bytes()
        return 20000000
    end function

    function is_big_file(path)
        f{file} = path
        if not exists(f) then
            return false
        end if
        return file_size(f) > studio_ui.big_file_bytes()
    end function

    ' The question the window asks, worded so the DEFAULT answer (No, which a
    ' Return without reading gives) is the safe one: the data view.
    function big_file_question(path)
        f{file} = path
        mb = round(file_size(f) / 1000000)
        return studio_ui._leaf(path) + " is " + string(mb) + " MB. Load all of it into the editor? It holds the whole file, roughly ten times its size in memory.\n\nNo opens it in the data view instead: read a window at a time, its rows that will not parse listed, and editable line by line."
    end function

    ' Yes to the question: open it in the editor after all.
    function open_anyway(app, project_id, path)
        opened = studio.open_from_browser(app, project_id, path)
        return { app: opened.app, action: "open", detail: opened.status + " " + opened.id }
    end function

    ' ---- saved fixed-width layouts -------------------------------------------
    '
    ' A layout worked out for one file is kept by NAME, to read the next file
    ' from the same vendor: `<home>/layouts.json`, one record of name ->
    ' layout. In the home, not beside the data: a data file is often not
    ' Studio's to write next to, and the same layout reads files in many
    ' places. A file that will not decode is read as none, and Save writes a
    ' new one rather than raise.

    function layouts_path(app)
        return app.paths.home + "/layouts.json"
    end function

    function saved_layouts(app)
        f{file} = studio_ui.layouts_path(app)
        if not exists(f) then
            return {}
        end if
        d = try_decode(read(f))
        if not d.ok then
            return {}
        end if
        if not is_record(d.value) then
            return {}
        end if
        return d.value
    end function

    function layout_names(app)
        return sort(keys(studio_ui.saved_layouts(app)))
    end function

    ' Answers { why, detail }: "layout-saved", "layout-unnamed" or
    ' "layout-not-fixed".
    function save_layout(app, name, layout)
        name = trim(default(name, ""))
        if name = "" then
            return { why: "layout-unnamed", detail: "" }
        end if
        if layout = nothing then
            return { why: "layout-not-fixed", detail: "" }
        end if
        all = studio_ui.saved_layouts(app)
        all[name] = layout
        f{file} = studio_ui.layouts_path(app)
        write(f, json_encode(all))
        return { why: "layout-saved", detail: name }
    end function

    ' The layout saved under `name`, or `nothing`.
    function load_layout(app, name)
        all = studio_ui.saved_layouts(app)
        if name = nothing or not has(all, default(name, "")) then
            return nothing
        end if
        return all[name]
    end function

    ' ---- the tab row model --------------------------------------------------

    ' The notebook's pages, in tab order: { doc_id, label }. The welcome page that
    ' stands in for an empty document set is NOT a row here — it carries no
    ' document, so it can never be selected into one.
    function tab_rows(app)
        rows = []
        ws = app.model.workspace
        if ws = nothing then
            for each d in app.dm.docs
                rows = append(rows, { doc_id: d.id, label: studio_ui.tab_label(d) })
            end for
            return rows
        end if
        for each t in ws.tabs.open
            d = studio_docs.doc_by_id(app.dm, t.doc)
            if d != nothing then
                rows = append(rows, { doc_id: d.id, label: studio_ui.tab_label(d) })
            end if
        end for
        return rows
    end function

    ' Whether a document belongs in the notebook as it stands: it is one of the
    ' ACTIVE WORKSPACE's tabs. (It used to be "under the active project", which
    ' hid a project's tabs when another was clicked; a workspace holds its tabs
    ' itself now.) With no workspace open, everything open is shown.
    '
    ' Nothing is CLOSED by this. A document in another workspace keeps its
    ' edits and is shown again when that workspace is.
    function doc_in_view(app, doc)
        ws = app.model.workspace
        if ws = nothing then
            return true
        end if
        return studio_model.has_tab(ws, doc.id)
    end function

    ' How many open documents are NOT on screen, because only another
    ' workspace has them open. Reported in the status line: work
    ' that is open and invisible has to be counted somewhere, or a user closes
    ' the window and is surprised by the unsaved-changes warning.
    function hidden_docs(app)
        n = 0
        for each d in app.dm.docs
            shown = studio_ui.doc_in_view(app, d)
            if not shown then
                n = n + 1
            end if
        end for
        return n
    end function

    ' Put the active document back inside the notebook after the active project
    ' changed. Without it the panes -- the editor, the run strip, the results --
    ' go on showing a document whose tab is no longer there, which is the same
    ' mismatch between what is selected and what is displayed that the browser
    ' had.
    function focus_visible_doc(app)
        doc = studio_docs.active_doc(app.dm)
        if doc != nothing then
            shown = studio_ui.doc_in_view(app, doc)
            if shown then
                return app
            end if
        end if
        for each d in app.dm.docs
            ok = studio_ui.doc_in_view(app, d)
            if ok then
                return studio.set_active_document(app, d.id)
            end if
        end for
        ' Nothing to show. The notebook falls back to its welcome page, which is
        ' what an empty document set has always rendered as.
        return studio.set_active_document(app, "")
    end function

    ' A tab label with markers, most alarming first:
    '   "! "  the file is gone
    '   "~ "  the file CHANGED on disk while you had unsaved edits
    '   "* "  you have unsaved edits
    '
    ' The middle one used to render as "* " like any other unsaved buffer, which
    ' made a conflict indistinguishable from ordinary typing — and Save on a
    ' conflicted document overwrites whatever else wrote the file. A marker that
    ' cannot tell you that is worse than no marker.
    function tab_label(doc)
        marker = ""
        if doc.missing then
            marker = "! "
        else
            if doc.external = "changed" then
                marker = "~ "
            else
                dirty = studio_docs.is_dirty(doc)
                if dirty then
                    marker = "* "
                end if
            end if
        end if
        return marker + doc.display_name
    end function

    ' Make the document behind page `index` the active one. Returns
    ' { app, action, detail } with action "select" or "out-of-range".
    function select_tab(app, rows, index)
        if index < 0 then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        n = count(rows)
        if index >= n then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        row = rows[index]
        app = studio.set_active_document(app, row.doc_id)
        app = studio_ui._assistant_front(app, false)
        app = studio_ui._workflow_front(app, false)
        return { app: app, action: "select", detail: row.doc_id }
    end function

    ' A tab of the notebook by its INDEX: the documents' tabs, then the
    ' Assistant's when this workspace shows it, then the Workflow's.
    function select_page(app, index)
        rows = studio_ui.tab_rows(app)
        at = count(rows)
        if studio_ui.assistant_open(app) then
            if index = at then
                app = studio_ui._workflow_front(app, false)
                app = studio_ui._assistant_front(app, true)
                return { app: app, action: "assistant-front", detail: "" }
            end if
            at = at + 1
        end if
        if index = at and studio_ui.workflow_open(app) then
            app = studio_ui._assistant_front(app, false)
            app = studio_ui._workflow_front(app, true)
            return { app: app, action: "workflow-front", detail: "" }
        end if
        return studio_ui.select_tab(app, rows, index)
    end function

    ' Which page of the notebook is in front: { kind: "doc" | "assistant" |
    ' "workflow", index }. The documents' pages first, then the Assistant's,
    ' then the Workflow's, as the shell builds them.
    function front_page(app)
        rows = studio_ui.tab_rows(app)
        at = count(rows)
        if studio_ui.assistant_open(app) then
            if studio_ui.assistant_front(app) or (count(rows) = 0 and not studio_ui.workflow_front(app)) then
                return { kind: "assistant", index: at }
            end if
            at = at + 1
        end if
        if studio_ui.workflow_open(app) then
            if studio_ui.workflow_front(app) or count(rows) = 0 then
                return { kind: "workflow", index: at }
            end if
        end if
        i = 0
        for each r in rows
            if r.doc_id = app.dm.active then
                return { kind: "doc", index: i }
            end if
            i = i + 1
        end for
        return { kind: "doc", index: 0 - 1 }
    end function

    ' ---- the Assistant (a centre tab, one conversation per workspace) -------

    function assistant_open(app)
        ws = app.model.workspace
        if ws = nothing then
            return false
        end if
        return ws.assistant.open
    end function

    function assistant_front(app)
        ws = app.model.workspace
        if ws = nothing then
            return false
        end if
        return ws.assistant.open and ws.assistant.front
    end function

    function _assistant_front(app, front)
        ws = app.model.workspace
        if ws = nothing then
            return app
        end if
        a = ws.assistant
        if a.front = front then
            return app
        end if
        a.front = front
        ws.assistant = a
        return studio.set_workspace(app, ws)
    end function

    ' Open the Assistant's tab in this workspace and bring it to the front.
    function open_assistant(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        ws.assistant = { open: true, front: true }
        app = studio.set_workspace(app, ws)
        app = studio_ui._workflow_front(app, false)
        return { app: app, action: "assistant-opened", detail: ws.name }
    end function

    ' Close the tab. The conversation is kept, and a request still waiting
    ' still lands in it.
    function close_assistant(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        ws.assistant = { open: false, front: false }
        app = studio.set_workspace(app, ws)
        return { app: app, action: "assistant-closed", detail: "" }
    end function

    ' ---- the Workflow tab (docs/workflow_engine.md, the first slice) ------
    '
    ' One centre tab per workspace, after the Assistant's, showing ONE of the
    ' workspace's workflow instances (`shown`). Its state rides on the
    ' workspace record as `workflow { open, front, shown }`, absent until
    ' first used, so older workspaces need no migration.

    function _wf_tab(app)
        ws = app.model.workspace
        if ws = nothing then
            return { open: false, front: false, shown: "" }
        end if
        t = ws["workflow"]
        if not is_record(t) then
            return { open: false, front: false, shown: "" }
        end if
        return t
    end function

    function _set_wf_tab(app, t)
        ws = app.model.workspace
        ws["workflow"] = t
        return studio.set_workspace(app, ws)
    end function

    function workflow_open(app)
        return studio_ui._wf_tab(app).open
    end function

    function workflow_front(app)
        t = studio_ui._wf_tab(app)
        return t.open and t.front
    end function

    function _workflow_front(app, front)
        if app.model.workspace = nothing then
            return app
        end if
        t = studio_ui._wf_tab(app)
        if t.front = front then
            return app
        end if
        t.front = front
        return studio_ui._set_wf_tab(app, t)
    end function

    ' The pack every new workflow uses in this slice.
    function workflow_pack()
        return "appdev"
    end function

    ' NEW WORKFLOW: an Application Development instance in the workspace in
    ' front, its tab opened on it. The idea itself is worked out in
    ' Discovery, with the Assistant.
    function new_workflow(app, title)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        c = studio_workflow.create(app, ws.id, studio_ui.workflow_pack(), title, "", "person")
        if not c.ok then
            return { app: c.app, action: "workflow-refused", detail: c.why }
        end if
        app = c.app
        app = studio_ui._assistant_front(app, false)
        app = studio_ui._set_wf_tab(app, { open: true, front: true, shown: c.id })
        return { app: app, action: "workflow-created", detail: trim(title) }
    end function

    ' Show the Workflow tab, on the instance it showed last, else the first
    ' unfinished one, else the newest.
    function open_workflow(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        l = studio_workflow.instances(app, ws.id)
        app = l.app
        if count(l.list) = 0 then
            return { app: app, action: "no-workflow", detail: "" }
        end if
        t = studio_ui._wf_tab(app)
        shown = studio_ui._wf_choose(l.list, t.shown)
        app = studio_ui._assistant_front(app, false)
        app = studio_ui._set_wf_tab(app, { open: true, front: true, shown: shown })
        return { app: app, action: "workflow-opened", detail: ws.name }
    end function

    function _wf_choose(list, shown)
        for each x in list
            if x.id = shown then
                return shown
            end if
        end for
        for each x in list
            if x.state != "done" then
                return x.id
            end if
        end for
        return list[count(list) - 1].id
    end function

    function close_workflow(app)
        if app.model.workspace = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        t = studio_ui._wf_tab(app)
        t.open = false
        t.front = false
        app = studio_ui._set_wf_tab(app, t)
        return { app: app, action: "workflow-closed", detail: "" }
    end function

    ' The instance the tab shows, and its pack: { app, ok, inst, pack, why }.
    function _wf_shown(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, ok: false, inst: nothing, pack: nothing, why: "no workspace" }
        end if
        l = studio_workflow.instances(app, ws.id)
        app = l.app
        if count(l.list) = 0 then
            return { app: app, ok: false, inst: nothing, pack: nothing, why: "this workspace has no workflow" }
        end if
        id = studio_ui._wf_choose(l.list, studio_ui._wf_tab(app).shown)
        f = studio_workflow.lookup(app, ws.id, id)
        lp = studio_workflow.load_pack(f.inst.pack)
        if not lp.ok then
            return { app: f.app, ok: false, inst: f.inst, pack: nothing, why: lp.why }
        end if
        return { app: f.app, ok: true, inst: f.inst, pack: lp.pack, why: "" }
    end function

    ' What the tab shows: { app, text, names, index, waiting, summary,
    ' needs, done }. `needs` counts the gates waiting on the person across
    ' the workspace's instances.
    function workflow_view(app)
        ws = app.model.workspace
        out = { app: app, text: "", names: [], index: 0 - 1, waiting: false, summary: "", needs: 0, done: false }
        if ws = nothing then
            return out
        end if
        sh = studio_ui._wf_shown(app)
        app = sh.app
        out.app = app
        if sh.inst = nothing then
            out.text = "*No workflow in this workspace. Workspace > New Workflow… starts one.*"
            return out
        end if
        l = studio_workflow.instances(app, ws.id)
        i = 0
        for each x in l.list
            out.names = append(out.names, x.title)
            if x.id = sh.inst.id then
                out.index = i
            end if
            if x.state = "waiting" then
                out.needs = out.needs + 1
            end if
            i = i + 1
        end for
        if not sh.ok then
            out.text = "*" + sh.why + "*"
            return out
        end if
        out.text = studio_workflow.describe(sh.pack, sh.inst)
        out.waiting = sh.inst.state = "waiting"
        out.done = sh.inst.state = "done"
        if out.waiting then
            out.summary = sh.inst.gate.summary
        end if
        return out
    end function

    ' THE NEXT STEP (Matthew, 2026-12-10: "the user needs better
    ' hand-holding through the process"): one thing to do now, as a bold
    ' head and a sentence, and which button it means -- "continue",
    ' "approve" or "" -- so the window can light it. Continue stays a press.
    function workflow_next(app)
        none = { app: app, head: "", text: "", press: "" }
        ws = app.model.workspace
        if ws = nothing then
            return none
        end if
        sh = studio_ui._wf_shown(app)
        app = sh.app
        none.app = app
        if not sh.ok then
            return none
        end if
        inst = sh.inst
        pack = sh.pack
        n = count(pack.phases)
        at = studio_workflow._phase_index(pack, inst.phase)
        ph = pack.phases[at]
        where_at = "Step " + string(at + 1) + " of " + string(n) + " -- " + ph.name
        ' FINISHED: what came out of it, and the two ways on (Matthew,
        ' 2026-12-11: it "came to a stop but I am not sure why or what the
        ' status is" -- the last Approve had ended it, and nothing said so).
        if inst.state = "done" then
            t = "Every phase of " + inst.title + " is approved, so this workflow is complete and Continue has nothing left to do."
            got = studio_workflow.outcome(pack, inst)
            if count(got) > 0 then
                t = t + " What came out of it -- " + join(got, ". ") + "."
            end if
            t = t + " Start the Next Round to take what it left (its backlog, what it built) into a new workflow, or carry on with the Assistant in its tab as an ordinary conversation."
            return { app: app, head: "Finished -- " + inst.title, press: "next-round", text: t }
        end if
        if inst.state = "waiting" then
            if at + 1 < n then
                return { app: app, head: "Your decision -- " + where_at, press: "approve",
                         text: "The Assistant says this phase is done. Read its summary below, then Approve to move on to " + pack.phases[at + 1].name + ", or write what is missing and Send Back." }
            end if
            return { app: app, head: "Your decision -- " + where_at + ", the LAST phase", press: "approve",
                     text: "The Assistant says this phase is done. Read its summary below. Approve and Finish ends the workflow -- there is no phase after this one -- or write what is missing and Send Back to keep working on it." }
        end if
        acc = studio_ui.ai_access_now(app)
        if acc.short and contains(studio_assistant.cli_backends(), studio_ui.assistant_backend(app)) then
            return { app: app, head: where_at + ": needs more AI access", press: "",
                     text: "This phase needs " + studio_assistant.access_label(acc.phase_level) + " -- " + studio_assistant.access_says(studio_ui.assistant_backend(app), acc.phase_level) + ". This workspace allows " + studio_assistant.access_label(acc.own) + ", so the Assistant could not do the phase's work. Raise it in Assistant > AI Access, or do that part yourself and tell the Assistant in its tab." }
        end if
        if count(studio_assistant.pending(app, ws.id)) > 0 then
            return { app: app, head: where_at + ": the Assistant is working", press: "",
                     text: "Follow it in the Assistant tab. When it thinks this phase is done it asks for your approval, and this tab comes forward." }
        end if
        if default(inst["sent_back"], "") != "" then
            return { app: app, head: where_at + ": sent back", press: "continue",
                     text: "Press Continue with the Assistant so it takes up your reason." }
        end if
        if default(inst["continued"], "") = inst.phase then
            c = studio_assistant.conversation(app, ws.id)
            app = c.app
            refused = studio_assistant.last_refusals(c.conv)
            if count(refused) > 0 then
                return { app: app, head: where_at + ": the Assistant was refused", press: "",
                         text: "Its program's permissions refused " + join(refused, ", ") + ", so pressing Continue again will not get further. Read its last reply in the Assistant tab: do that part yourself, or allow it in that program's own settings, then press Continue." }
            end if
            return { app: app, head: where_at + ": the Assistant has stopped", press: "continue",
                     text: "It may be asking you something: read its last reply in the Assistant tab and answer there, or press Continue with the Assistant to have it carry on." }
        end if
        t = ph.objective + " Press Continue with the Assistant to start this phase."
        if at = 0 then
            t = t + " The Assistant does the work; you approve each phase before the next begins."
        end if
        return { app: app, head: where_at, press: "continue", text: t }
    end function

    ' AN AI SESSION ASKED FOR A GATE in the workspace in front: the Workflow
    ' tab comes forward showing the instance that waits.
    function workflow_gate_asked(app)
        ws = app.model.workspace
        if ws = nothing then
            return app
        end if
        w = studio_workflow.waiting(app, ws.id)
        app = w.app
        if count(w.list) = 0 then
            return app
        end if
        app = studio_ui._assistant_front(app, false)
        return studio_ui._set_wf_tab(app, { open: true, front: true, shown: w.list[0].id })
    end function

    ' The Workflow tab's Approve button's words: "Approve and Finish" at
    ' the last phase's gate, so the press that ends it says so.
    function workflow_approve_label(app)
        sh = studio_ui._wf_shown(app)
        if sh.ok then
            if studio_workflow._phase_index(sh.pack, sh.inst.phase) + 1 >= count(sh.pack.phases) then
                return { app: sh.app, label: "Approve and Finish" }
            end if
        end if
        return { app: sh.app, label: "Approve" }
    end function

    ' START THE NEXT ROUND: a new workflow of the same pack, carrying the
    ' finished one's idea, its backlog and what it built as the new one's
    ' starting point, named "<title> (round N)".
    function workflow_next_round(app)
        sh = studio_ui._wf_shown(app)
        app = sh.app
        if not sh.ok then
            return { app: app, action: "workflow-refused", detail: sh.why }
        end if
        if sh.inst.state != "done" then
            return { app: app, action: "workflow-refused", detail: sh.inst.title + " is not finished yet" }
        end if
        ws = app.model.workspace
        base = sh.inst.title
        n = 2
        m = match(base, "^(.*) \\(round ([0-9]+)\\)$")
        if is_record(m) then
            base = m.groups[0]
            n = number(m.groups[1]) + 1
        end if
        names = []
        for each x in studio_workflow.instances(app, ws.id).list
            names = append(names, x.title)
        end for
        title = base + " (round " + string(n) + ")"
        while contains(names, title)
            n = n + 1
            title = base + " (round " + string(n) + ")"
        end while
        obj = sh.inst.objective
        built = studio_workflow.texts_of(sh.inst, "artifact")
        if count(built) > 0 then
            obj = trim(obj + " The last round (" + sh.inst.title + ") built: " + join(built, "; ") + ".")
        end if
        backlog = studio_workflow.texts_of(sh.inst, "backlog")
        if count(backlog) > 0 then
            obj = trim(obj + " This round starts from its backlog: " + join(backlog, "; ") + ".")
        end if
        c = studio_workflow.create(app, ws.id, sh.inst.pack, title, obj, "person")
        if not c.ok then
            return { app: c.app, action: "workflow-refused", detail: c.why }
        end if
        app = studio_ui._assistant_front(c.app, false)
        app = studio_ui._set_wf_tab(app, { open: true, front: true, shown: c.id })
        return { app: app, action: "workflow-created", detail: title }
    end function

    ' The tab's picker chose instance `index`.
    function workflow_pick(app, index)
        ws = app.model.workspace
        l = studio_workflow.instances(app, ws.id)
        app = l.app
        if index < 0 or index >= count(l.list) then
            return { app: app, action: "none", detail: "" }
        end if
        t = studio_ui._wf_tab(app)
        t.shown = l.list[index].id
        app = studio_ui._set_wf_tab(app, t)
        return { app: app, action: "workflow-shown", detail: l.list[index].title }
    end function

    ' THE PERSON'S DECISION on the gate the tab's instance is waiting at.
    function workflow_decide(app, approve, comment)
        sh = studio_ui._wf_shown(app)
        app = sh.app
        if sh.inst = nothing then
            return { app: app, action: "no-workflow", detail: "" }
        end if
        d = studio_workflow.decide_gate(app, app.model.workspace.id, sh.inst.id, approve, comment, "person")
        if not d.ok then
            return { app: d.app, action: "workflow-refused", detail: d.why }
        end if
        if d.done then
            return { app: d.app, action: "workflow-done", detail: sh.inst.title }
        end if
        if approve then
            ph = studio_workflow.phase_of(sh.pack, d.phase)
            return { app: d.app, action: "workflow-approved", detail: sh.inst.title + " -- now " + ph.name }
        end if
        return { app: d.app, action: "workflow-sent-back", detail: sh.inst.title }
    end function

    ' CONTINUE: the phase's work handed to the Assistant, as an ordinary
    ' message in this workspace's conversation (so the person sees it and
    ' can join in). The message names the phase, its objective, guidance
    ' and gate, and the tools that keep the records.
    function workflow_continue(app)
        sh = studio_ui._wf_shown(app)
        app = sh.app
        if not sh.ok then
            return { app: app, action: "workflow-refused", detail: sh.why }
        end if
        if sh.inst.state = "waiting" then
            return { app: app, action: "workflow-refused", detail: "the gate is waiting for your decision first" }
        end if
        if sh.inst.state = "done" then
            return { app: app, action: "workflow-refused", detail: sh.inst.title + " is complete" }
        end if
        r = studio_ui.assistant_send(app, studio_workflow.work_message(sh.pack, sh.inst))
        if r.action != "assistant-sent" then
            return r
        end if
        app = r.app
        ws = app.model.workspace
        ws.assistant = { open: true, front: true }
        app = studio.set_workspace(app, ws)
        app = studio_ui._workflow_front(app, false)
        app = studio_workflow.note_continued(app, ws.id, sh.inst.id)
        return { app: app, action: "workflow-continued", detail: sh.inst.title }
    end function

    ' THE AGENT'S WORKFLOW TOOLS (`studio_mcp._workflow_tools`), on the
    ' session's own workspace (`app` has it in front). They change Studio's
    ' records of the work, never files, so they are allowed whenever a
    ' session may connect, as show_code is. Answers { app, ok, text }.
    function agent_workflow(app, name, a)
        ws = app.model.workspace
        wf = default(a["workflow"], "")
        if not is_string(wf) then
            wf = ""
        end if
        if name = "workflow" then
            l = studio_workflow.instances(app, ws.id)
            app = l.app
            if count(l.list) = 0 then
                return { app: app, ok: true, text: "This workspace has no workflow. The person can start one (Workspace > New Workflow…), or you can propose one with propose_workflow." }
            end if
            f = studio_workflow.lookup(app, ws.id, wf)
            app = f.app
            if not f.ok then
                names = []
                for each x in l.list
                    names = append(names, x.id + " (" + x.title + ", " + x.state + ")")
                end for
                return { app: app, ok: false, text: f.why + ". Workflows here: " + join(names, ", ") }
            end if
            lp = studio_workflow.load_pack(f.inst.pack)
            if not lp.ok then
                return { app: app, ok: false, text: lp.why }
            end if
            t = studio_workflow.describe(lp.pack, f.inst)
            if f.inst.state = "active" then
                t = t + "
---
" + studio_workflow.work_message(lp.pack, f.inst) + "
"
            end if
            return { app: app, ok: true, text: t }
        end if
        if name = "workflow_record" then
            r = studio_workflow.put_record(app, ws.id, wf, studio_ui._str(a["id"]), studio_ui._str(a["kind"]),
                                           studio_ui._str(a["text"]), studio_ui._str(a["detail"]), studio_ui._str(a["status"]), "agent")
            if not r.ok then
                return { app: r.app, ok: false, text: r.why }
            end if
            return { app: r.app, ok: true, text: json_encode(r.record) }
        end if
        if name = "workflow_gate" then
            g = studio_workflow.ask_gate(app, ws.id, wf, studio_ui._str(a["summary"]), "agent")
            if not g.ok then
                return { app: g.app, ok: false, text: g.why }
            end if
            return { app: g.app, ok: true, text: "The gate request is waiting for the person in Studio (Needs You). Stop here until they decide; if they send it back, the reason will be in the workflow." }
        end if
        return { app: app, ok: false, text: "no workflow tool " + name }
    end function

    function _str(v)
        if is_string(v) then
            return v
        end if
        return ""
    end function

    ' What Studio supplies with every message: the workspace it was sent
    ' from, its folders, the files open in it, and the folder the request
    ' runs in. Nothing else of Studio's reaches the model.
    function assistant_context(app, cwd)
        ws = app.model.workspace
        lines = ["[Studio context]", "Workspace: " + ws.name]
        if count(ws.projects) > 0 then
            lines = append(lines, "Folders:")
            for each pr in ws.projects
                lines = append(lines, "  " + pr.name + " -- " + pr.path)
            end for
        end if
        names = []
        for each t in studio_ui.tab_rows(app)
            d = studio_docs.doc_by_id(app.dm, t.doc_id)
            names = append(names, d.path)
        end for
        if count(names) > 0 then
            lines = append(lines, "Open files:")
            for each n in names
                lines = append(lines, "  " + n)
            end for
        end if
        lines = append(lines, "Working directory: " + cwd)
        if contains(studio_assistant.cli_backends(), studio_ui.assistant_backend(app)) then
            lines = append(lines, studio_ui.access_line(app))
        end if
        return join(lines, "\n")
    end function

    ' Send what is in the composer, from the workspace in front, in its
    ' working directory (`work_dir`: the root of the active document, never
    ' the tree selection).
    function assistant_send(app, text)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        cwd = studio_ui.work_dir(app)
        ' With no file open, the workspace's first folder: Studio's own home
        ' is no place for a CLI session to start (one did, 2026-12-10).
        if cwd = "" and count(ws.projects) > 0 then
            cwd = ws.projects[0].path
        end if
        if cwd = "" then
            cwd = app.paths.home
        end if
        roots = []
        for each pr in ws.projects
            roots = append(roots, pr.path)
        end for
        o = { backend: studio_ui.assistant_backend(app), provider: "", ws_name: ws.name,
              tools_ok: studio_ui.assistant_tools(app), roots: roots,
              limit_s: studio_ui.run_limit_s(app), access: studio_ui.ai_access_now(app).level }
        ' Claude Code keeps its conversation in the directory it started in.
        c = studio_assistant.conversation(app, ws.id)
        app = c.app
        if contains(studio_assistant.cli_backends(), o.backend) then
            cli = studio_assistant.session_of(c.conv, o.backend)
            if cli.session != "" then
                cwd = cli.cwd
            end if
        end if
        return studio_assistant.send(app, ws.id, text, cwd, studio_ui.assistant_context(app, cwd), o)
    end function

    function workspace_name_of(app, ws_id)
        for each w in studio.workspace_list(app)
            if w.id = ws_id then
                return w.name
            end if
        end for
        return ws_id
    end function

    ' "Where was I?" asked of a CLI backend: an ordinary message, so it goes to
    ' the CLI the person chose, on their sign-in, in the background -- it was
    ' asked of the API provider whatever was chosen, which with an API key
    ' that could not pay was an HTTP 400 that closed Studio (Matthew,
    ' 2026-12-07).
    function where_was_i_message(app)
        m = "Where was I? Tell me briefly what I was doing in this workspace and what is likely next."
        if studio_ui.assistant_tools(app) then
            m = m + " Look first with the studio tools (where_was_i, open_files, section_results, recent_actions)."
        end if
        return m
    end function

    ' What a failed provider request says to the person. The provider's own
    ' reason is in `why` since gBASIC fc379afd (llm says what the provider
    ' said); Studio adds only what it knows -- where the key came from, and
    ' the way around it -- and no longer guesses.
    function provider_failure(why)
        t = "the API provider did not answer: " + why
        if find(why, "HTTP 400") != nothing or find(why, "HTTP 401") != nothing then
            t = t + ". The key it refused came from Studio's secret store or ANTHROPIC_API_KEY / OPENAI_API_KEY in the environment. Assistant > Answer with Claude Code or Codex uses your own sign-in instead."
        end if
        return t
    end function

    ' Stop what the workspace in front is waiting for; another workspace's
    ' request goes on.
    function assistant_stop(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        r = studio_assistant.stop_requests(app, ws.id)
        if r.stopped = 0 then
            return { app: r.app, action: "assistant-idle", detail: ws.name }
        end if
        return { app: r.app, action: "assistant-stopped", detail: ws.name }
    end function

    function assistant_tick(app)
        return studio_assistant.tick(app)
    end function

    ' The Assistant tab's content for the workspace in front.
    function assistant_view(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, transcript: "", tray: "", waiting: 0, attached: 0, signin: "" }
        end if
        c = studio_assistant.conversation(app, ws.id)
        app = c.app
        w = studio_assistant.pending(app, ws.id)
        ' What the request in flight is doing NOW, in a line.
        now = ""
        for each r in w
            if default(r["stopped"], false) then
                now = "stopping..."
            else
                if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                    now = studio_assistant.backend_label(r.kind) + " is working -- now: " + default(r["now"], "starting")
                else
                    now = "waiting for the reply"
                end if
            end if
        end for
        return { app: app, now: now, requests: w, transcript: studio_assistant.transcript(c.conv, w),
                 signin: studio_assistant.signin_kind(c.conv),
                 tray: studio_assistant.tray_text(app, ws.id), waiting: count(w),
                 attached: count(studio_assistant.tray(app, ws.id)),
                 agent: studio_ui.assistant_agent_line(app, c.conv) }
    end function

    ' SIGN IN… pressed: a terminal running the signed-out CLI's sign-in, in
    ' the workspace's folder.
    function assistant_signin(app)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "signin-none", detail: "" }
        end if
        c = studio_assistant.conversation(app, ws.id)
        app = c.app
        kind = studio_assistant.signin_kind(c.conv)
        if kind = "" then
            return { app: app, action: "signin-none", detail: "" }
        end if
        r = studio_assistant.open_signin(kind, studio_ui.work_dir(app))
        if not r.ok then
            return { app: app, action: r.why, detail: r.detail }
        end if
        if kind = "claude-code" then
            return { app: app, action: "signin-opened-claude", detail: r.detail }
        end if
        return { app: app, action: "signin-opened", detail: r.detail }
    end function

    ' THE TIME LIMIT FOR A RUN (the guide's PRN-23), per workspace, in
    ' seconds: how long one request may run before Studio stops it. 30
    ' minutes unless the workspace says otherwise; guarded, being a file a
    ' person can edit. Never unlimited.
    function run_limit_default()
        return 1800
    end function

    function run_limit_s(app)
        ws = app.model.workspace
        if ws = nothing then
            return studio_ui.run_limit_default()
        end if
        v = ws["run_limit_s"]
        if is_number(v) then
            if v >= 1 and v <= 86400 then
                return floor(v)
            end if
        end if
        return studio_ui.run_limit_default()
    end function

    ' Set from the menu's box: a whole number of minutes, 1 to 1440.
    function set_run_limit(app, text)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        t = trim(default(text, ""))
        if is_unknown(match(t, "^[0-9]+$")) then
            return { app: app, action: "run-limit-bad", detail: t }
        end if
        m = number(t)
        if m < 1 or m > 1440 then
            return { app: app, action: "run-limit-bad", detail: t }
        end if
        return studio_ui.set_run_limit_s(app, m * 60)
    end function

    function set_run_limit_s(app, secs)
        ws = app.model.workspace
        ws["run_limit_s"] = secs
        app = studio.set_workspace(app, ws)
        return { app: app, action: "run-limit-set", detail: studio_assistant._mins(secs) }
    end function

    ' ---- AI access (the guide's PRN-15, PRN-21, PAT-22) ----------------------
    '
    ' What a CLI run in this workspace may do: read, edit, run or network
    ' (`studio_assistant.access_levels`), "run" unless the workspace says
    ' otherwise -- what Studio gave both CLIs before there was a choice.
    ' Guarded: a file a person can edit. Set only from the Assistant menu;
    ' no tool of the agent's can change it.
    function ai_access(app)
        ws = app.model.workspace
        if ws = nothing then
            return "run"
        end if
        v = ws["ai_access"]
        if is_string(v) then
            if studio_assistant.access_rank(v) >= 0 then
                return v
            end if
        end if
        return "run"
    end function

    ' What a request sent now is given: the workspace's level, held lower
    ' by the phase of the workflow the Workflow tab shows (its pack's
    ' `access`), unless that workflow is finished. `short` is true when the
    ' phase needs more than the workspace allows (PRN-15: say so rather
    ' than hand it work it cannot do).
    function ai_access_now(app)
        own = studio_ui.ai_access(app)
        out = { level: own, own: own, phase: "", phase_level: "", title: "", short: false }
        ws = app.model.workspace
        if ws = nothing then
            return out
        end if
        if count(studio_workflow.instances(app, ws.id).list) = 0 then
            return out
        end if
        sh = studio_ui._wf_shown(app)
        if not sh.ok then
            return out
        end if
        if sh.inst.state = "done" then
            return out
        end if
        ph = studio_workflow.phase_of(sh.pack, sh.inst.phase)
        pl = default(ph["access"], "")
        if pl = "" then
            return out
        end if
        out.phase = ph.name
        out.phase_level = pl
        out.title = sh.inst.title
        out.level = studio_assistant.access_min(own, pl)
        out.short = studio_assistant.access_rank(pl) > studio_assistant.access_rank(own)
        return out
    end function

    ' The access in words, for the agent line and the message's context.
    function access_line(app)
        a = studio_ui.ai_access_now(app)
        b = studio_ui.assistant_backend(app)
        t = "AI access: " + studio_assistant.access_label(a.level)
        if a.phase != "" and a.level != a.own then
            t = t + " (the " + a.phase + " phase of " + a.title + "; this workspace allows " + studio_assistant.access_label(a.own) + ")"
        end if
        return t + " -- " + studio_assistant.access_says(b, a.level)
    end function

    ' The menu's press. A LOWER level stops this workspace's run that was
    ' given more (PRN-21): a CLI run cannot be narrowed once started.
    function set_ai_access(app, level)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        if studio_assistant.access_rank(level) < 0 then
            return { app: app, action: "none", detail: "" }
        end if
        if studio_ui.ai_access(app) = level then
            return { app: app, action: "access-same", detail: studio_assistant.access_label(level) }
        end if
        ws["ai_access"] = level
        app = studio.set_workspace(app, ws)
        r = studio_assistant.stop_above(app, ws.id, studio_ui.ai_access_now(app).level)
        if r.stopped > 0 then
            return { app: r.app, action: "access-stopped", detail: studio_assistant.access_label(level) }
        end if
        return { app: r.app, action: "access-set", detail: studio_assistant.access_label(level) }
    end function

    ' ---- what was sent (the guide's PAT-25) ----------------------------------
    '
    ' This workspace's messages, newest first, as the window lists them:
    ' { index (in the conversation), label }.
    function sent_list(app)
        ws = app.model.workspace
        if ws = nothing then
            return []
        end if
        c = studio_assistant.conversation(app, ws.id)
        out = []
        i = count(c.conv.messages) - 1
        while i >= 0
            m = c.conv.messages[i]
            if m.role = "user" then
                first = trim(split(default(m["text"], ""), "\n")[0])
                if len(first) > 60 then
                    first = left(first, 57) + "..."
                end if
                if first = "" then
                    first = "(attachments only)"
                end if
                out = append(out, { index: i, label: m.id + "  " + first })
            end if
            i = i - 1
        end while
        return out
    end function

    ' One message as it was sent: { head (lines), text }. What Studio knows:
    ' the program it went to, the folder, the size, what was cut to fit,
    ' Studio's own instructions with it, compactions before it -- and what
    ' it cannot see.
    function sent_view(app, index)
        ws = app.model.workspace
        if ws = nothing then
            return { head: [], text: "" }
        end if
        c = studio_assistant.conversation(app, ws.id)
        ms = c.conv.messages
        if index < 0 or index >= count(ms) then
            return { head: ["(no such message)"], text: "" }
        end if
        m = ms[index]
        b = default(m["backend"], "provider")
        sent = default(m["sent"], default(m["text"], ""))
        head = []
        whom = "Sent to " + studio_assistant.backend_label(b)
        sess = ""
        j = index + 1
        while j < count(ms) and sess = ""
            if ms[j].role = "user" then
                break
            end if
            sess = default(ms[j]["session"], "")
            j = j + 1
        end while
        if sess != "" then
            whom = whom + ", session " + left(sess, 8)
        end if
        if default(m["cwd"], "") != "" then
            whom = whom + ", working in " + m.cwd
        end if
        head = append(head, whom)
        nl = count(split(sent, "\n"))
        head = append(head, "Size: " + string(byte_count(sent)) + " bytes, " + string(nl) + " lines, " + string(count(default(m["attachments"], []))) + " attachment(s).")
        cut = []
        for each a in default(m["attachments"], [])
            mm = match(default(a["text"], ""), "\\(attachment cut at ([0-9]+) bytes of ([0-9]+)\\)$")
            if not is_unknown(mm) then
                cut = append(cut, a.label + " (cut at " + mm.groups[0] + " of " + mm.groups[1] + " bytes)")
            end if
        end for
        if count(cut) > 0 then
            head = append(head, "Cut to fit: " + join(cut, "; ") + ".")
        else
            head = append(head, "Cut to fit: nothing.")
        end if
        if contains(studio_assistant.cli_backends(), b) then
            lv = default(m["access"], "")
            if lv = "" then
                head = append(head, "AI access: not recorded (sent before Studio set it).")
            else
                head = append(head, "AI access: " + studio_assistant.access_label(lv) + " -- " + studio_assistant.access_says(b, lv) + ".")
            end if
        end if
        if studio_assistant.slash_command(default(m["text"], "")) != "" then
            head = append(head, "A command, sent exactly as typed: no context and no attachments went with it.")
        end if
        if b = "claude-code" then
            head = append(head, "Studio's own instructions went with it, as Claude Code's appended system prompt: " + studio_assistant.claude_system(ws.name))
            head = append(head, "Not visible to Studio: Claude Code's own system prompt, its tool definitions, and the earlier conversation it keeps for this session.")
        else if b = "codex" then
            head = append(head, "Studio's own instructions went with the session's first message: " + studio_assistant.claude_system(ws.name))
            head = append(head, "Not visible to Studio: Codex's own instructions, its tool definitions, and the earlier conversation it keeps for this thread.")
        else
            head = append(head, "Sent with the conversation before it, and Studio's system prompt: " + studio_assistant.system_prompt())
        end if
        k = 0
        while k < index
            t = default(ms[k]["text"], "")
            if starts_with(t, "*Compacted: ") then
                head = append(head, "Before it, " + studio_assistant.backend_label(b) + " compacted its conversation: " + replace(t, "*", ""))
            end if
            k = k + 1
        end while
        return { head: head, text: sent }
    end function

    ' The button's words for a CLI.
    function signin_label(kind)
        return "Sign In to " + studio_assistant.backend_label(kind) + "…"
    end function

    ' IS IT STILL WORKING? (Matthew, 2026-12-08: "It's hard to know ... except
    ' when I see next text appear.") The clock beside the busy bar: how long
    ' this workspace's request has been out, and -- after five quiet seconds
    ' -- how long since it last said anything, so a long think and a stall
    ' read differently. `t` is the monotonic time now; "" with nothing out.
    function assistant_clock(requests, t)
        if count(requests) = 0 then
            return ""
        end if
        r = requests[0]
        began = default(r["began"], t)
        heard = default(r["heard"], began)
        line = "working for " + studio_ui.clock_text(t - began)
        if default(r["limit"], 0) > 0 then
            line = line + " of " + studio_ui.clock_text(r.limit)
        end if
        quiet = floor(t - heard)
        if quiet >= 5 then
            line = line + " -- nothing new for " + studio_ui.clock_text(quiet)
        end if
        return line
    end function

    ' Seconds as m:ss, or h:mm:ss past the hour.
    function clock_text(secs)
        n = floor(max([secs, 0]))
        h = floor(n / 3600)
        m = floor((n - h * 3600) / 60)
        sx = n - h * 3600 - m * 60
        ss = right("0" + string(sx), 2)
        if h > 0 then
            return string(h) + ":" + right("0" + string(m), 2) + ":" + ss
        end if
        return string(m) + ":" + ss
    end function

    ' Who is answering, and where: for Claude Code the workspace it is bound
    ' to, the directory it runs in, its session, and whether Studio's tools
    ' reach it.
    function assistant_agent_line(app, conv)
        ws = app.model.workspace
        b = studio_ui.assistant_backend(app)
        if not contains(studio_assistant.cli_backends(), b) then
            return "Answering: an API provider, for workspace " + ws.name
        end if
        cli = studio_assistant.session_of(conv, b)
        mode = default(cli["mode"], "")
        for each r in studio_assistant.pending(app, ws.id)
            if default(r["mode"], "") != "" then
                mode = r.mode
            end if
        end for
        where = "starts in " + studio_ui.work_dir(app)
        if cli.session != "" then
            where = "in " + cli.cwd + " -- session " + mid(cli.session, 0, 8)
        end if
        model = studio_assistant.model_of(conv, b)
        if model != "" then
            where = where + ", model " + model + " (from /model)"
        end if
        tools = "Studio's tools: off (Settings > Let AI Sessions Connect)"
        if studio_ui.assistant_tools(app) then
            tools = "Studio's tools: on -- they read, and add a project or folder to this workspace once you allow it"
            if studio_ui.ai_change(app) then
                tools = "Studio's tools: on -- they read, and add a project or folder to this workspace without asking"
            end if
        end if
        name = studio_assistant.backend_label(b)
        return "Answering: " + name + ", for workspace " + ws.name + ", " + where + ". " + tools + ". " + studio_ui.access_line(app) + " (Assistant > AI Access)."
    end function

    ' ---- Attach to Assistant ------------------------------------------------
    '
    ' A SNAPSHOT, taken when you attach: what the composer shows is exactly
    ' what will be sent, even if the file or the result changes meanwhile.

    function _capped(text)
        cap = studio_assistant.attach_cap()
        if byte_count(text) <= cap then
            return text
        end if
        return byte_slice(text, 0, cap) + "\n(attachment cut at " + string(cap) + " bytes of " + string(byte_count(text)) + ")"
    end function

    ' A file: its buffer if it is open (unsaved text included, which is what
    ' you are looking at), else the file on disk.
    function attach_file(app, path)
        if path = "" then
            return { app: app, action: "none", detail: "" }
        end if
        if app.model.workspace = nothing then
            return { app: app, action: "no-workspace", detail: "" }
        end if
        if studio_docs._is_dir(path) then
            return { app: app, action: "is-folder", detail: path }
        end if
        text = ""
        id = studio_docs.find_open(app.dm, path)
        if id != "" then
            text = studio_docs.doc_by_id(app.dm, id).content
        else
            f{file} = path
            if not exists(f) then
                return { app: app, action: "no-file", detail: path }
            end if
            text = read(f)
        end if
        app = studio_assistant.attach(app, app.model.workspace.id, { kind: "file", label: path, text: studio_ui._capped(text) })
        return { app: app, action: "attached", detail: path }
    end function

    ' The active document, as a file.
    function attach_active_file(app)
        d = studio_docs.active_doc(app.dm)
        if d = nothing then
            return { app: app, action: "no-doc", detail: "" }
        end if
        return studio_ui.attach_file(app, d.path)
    end function

    ' The RESULT under the section the caret is in -- exactly what its blocks
    ' show: the output, then each table as tab-separated rows.
    function attach_result(app)
        d = studio_docs.active_doc(app.dm)
        if d = nothing then
            return { app: app, action: "no-doc", detail: "" }
        end if
        v = studio_ui.view_for(app)
        app = v.app
        sid = { id: v.sid }
        if sid.id = "" then
            return { app: app, action: "no-result", detail: "" }
        end if
        p = studio_ui.inline_plan(app)
        it = studio_ui.inline_items(app, p)
        app = it.app
        parts = []
        stem = "res-" + sid.id
        for each b in it.items
            if b.id = stem or starts_with(b.id, stem + "-") then
                if b.kind = "text" then
                    parts = append(parts, b.title + "\n" + b.content)
                end if
                if b.kind = "table" then
                    parts = append(parts, b.title + "\n" + studio_ui._table_as_text(b.content))
                end if
            end if
        end for
        if count(parts) = 0 then
            return { app: app, action: "no-result", detail: sid.id }
        end if
        label = d.path + " " + sid.id
        app = studio_assistant.attach(app, app.model.workspace.id, { kind: "result", label: label,
                                             text: studio_ui._capped(join(parts, "\n\n")) })
        return { app: app, action: "attached", detail: label }
    end function

    ' A table block's content as text: the header, then a row a line.
    function _table_as_text(c)
        cols = []
        for each col in c.columns
            if is_record(col) then
                cols = append(cols, string(col.name))
            else
                cols = append(cols, string(col))
            end if
        end for
        lines = [join(cols, "\t")]
        for each r in default(c["rows"], [])
            cells = []
            for each v in r
                cells = append(cells, string(v))
            end for
            lines = append(lines, join(cells, "\t"))
        end for
        return join(lines, "\n")
    end function

    function clear_attachments(app)
        if app.model.workspace = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        id = app.model.workspace.id
        n = count(studio_assistant.tray(app, id))
        app = studio_assistant.clear_tray(app, id)
        return { app: app, action: "attachments-cleared", detail: string(n) }
    end function

    ' ---- editing ------------------------------------------------------------

    ' Push an editor buffer's text into its document. Dirty is DERIVED by the
    ' document manager from content-vs-saved, so re-applying identical text is a
    ' no-op and typing back to the saved text un-dirties the tab on its own.
    '
    ' An unknown id is ignored rather than raised: a buffer can outlive its
    ' document (a tab closed while its "changed" signal was in flight), and a
    ' crash is a worse answer than a dropped keystroke on a document that is gone.
    function apply_edit(app, doc_id, text)
        doc = studio_docs.doc_by_id(app.dm, doc_id)
        if doc = nothing then
            return { app: app, action: "unknown", detail: doc_id }
        end if
        app = studio.edit_document(app, doc_id, text)
        after = studio_docs.doc_by_id(app.dm, doc_id)
        dirty = studio_docs.is_dirty(after)
        act = "clean"
        if dirty then
            act = "dirty"
        end if
        return { app: app, action: act, detail: doc_id }
    end function

    ' Push every visible editor buffer into its document.
    '
    ' GtkTextBuffer's "changed" carries no indication of WHICH document is being
    ' typed into, and comparing GObject references for identity from gBASIC is not
    ' something this codebase relies on anywhere else. So the adapter hands over
    ' every open page's (doc_id, text) pair and this decides — which is correct no
    ' matter which buffer fired, and costs one string comparison per open tab
    ' because an unchanged document is a no-op inside the document manager.
    '
    ' `buffers` is [ { doc_id, text } ]. Returns { app, action, detail } where
    ' detail names the documents whose dirty state actually moved.
    ' `moved` tells the caller whether anything a full redraw would show actually
    ' changed. Typing fires this on every keystroke, and a full redraw rebuilds
    ' the browser pane — so the common case (text changed, dirty state did not)
    ' must not cost one.
    function sync_buffers(app, buffers)
        moved = []
        for each b in buffers
            doc = studio_docs.doc_by_id(app.dm, b.doc_id)
            if doc != nothing then
                before = studio_docs.is_dirty(doc)
                if doc.content != b.text then
                    app = studio.edit_document(app, b.doc_id, b.text)
                    after_doc = studio_docs.doc_by_id(app.dm, b.doc_id)
                    after = studio_docs.is_dirty(after_doc)
                    if before != after then
                        state = "clean"
                        if after then
                            state = "dirty"
                        end if
                        moved = append(moved, b.doc_id + "->" + state)
                    end if
                end if
            end if
        end for
        return { app: app, action: "synced", detail: join(moved, ","), moved: count(moved) > 0 }
    end function

    ' ---- an editor's edit log, applied to a copy of its text -----------------
    '
    ' gBASIC's `ui.edits` (cbf06535) answers what changed in an editor since it
    ' was last asked: { line, column, removed, inserted }, 1-based codepoints
    ' in the text as it was just before that edit. The window keeps a MIRROR
    ' of each editor's text and applies the log to it, rather than reading the
    ' whole text per keystroke (0.14 s at 50 MB). The mirror, not the model:
    ' Studio's own writes into an editor are in the log too.
    '
    ' FINDING A LINE is the cost: a walk from a HINT (the line where the last
    ' edit was, and the byte it starts at), forward, one `byte_find` a line.
    ' Typing stays near the hint; a walk past `edit_walk_limit()` lines gives
    ' up, and the window reads the whole text once instead -- cheaper than
    ' walking a million lines in gBASIC.

    function edit_walk_limit()
        return 50000
    end function

    ' Apply `edits` to `text` from `hint` ({ line, at }, or nothing). Answers
    ' { ok, text, hint, why }: `ok` false, with the text untouched, when an
    ' edit's `removed` is not what the text holds there (the copy has drifted
    ' from the editor), or its line is too far to find. The caller then reads
    ' the editor whole.
    function apply_edits(text, edits, hint)
        h = hint
        for each e in edits
            r = studio_ui._line_start(text, e.line, h)
            if r.at < 0 then
                return { ok: false, text: text, hint: hint, why: r.why }
            end if
            le = byte_find(text, "\n", r.at)
            if is_unknown(le) or le = nothing then
                le = byte_count(text)
            end if
            ln = byte_slice(text, r.at, le - r.at)
            if e.column - 1 > len(ln) then
                return { ok: false, text: text, hint: hint, why: "edit-past-line" }
            end if
            a = r.at + byte_count(left(ln, e.column - 1))
            rb = byte_count(e.removed)
            if byte_slice(text, a, rb) != e.removed then
                return { ok: false, text: text, hint: hint, why: "edit-drift" }
            end if
            total = byte_count(text)
            text = byte_slice(text, 0, a) + e.inserted + byte_slice(text, a + rb, total - a - rb)
            h = { line: e.line, at: r.at }
        end for
        return { ok: true, text: text, hint: h, why: "" }
    end function

    ' The byte where 1-based `line` starts: { at, why }, `at` -1 when the
    ' text has fewer lines or the walk would be too long.
    function _line_start(text, line, hint)
        cur = 1
        at = 0
        if hint != nothing then
            if hint.line <= line then
                cur = hint.line
                at = hint.at
            end if
        end if
        if line - cur > studio_ui.edit_walk_limit() then
            return { at: -1, why: "edit-far" }
        end if
        while cur < line
            nl = byte_find(text, "\n", at)
            if is_unknown(nl) or nl = nothing then
                return { at: -1, why: "edit-no-line" }
            end if
            at = nl + 1
            cur = cur + 1
        end while
        return { at: at, why: "" }
    end function

    ' Save the active document. Returns { app, action, detail } with action
    ' "saved" | "error" | "unknown" | "none" (nothing open).
    ' Save the active document. `armed` is the document id a previous Save
    ' armed — the same two-click shape Delete and Close use, and here for the
    ' same reason: saving a document whose file changed underneath OVERWRITES
    ' whatever made that change, and doing it on one unremarkable click is how
    ' someone else's work disappears.
    '
    ' Only a conflict arms. An ordinary save is one click, because there is
    ' nothing at stake in it.
    '
    ' Returns { app, action, detail, armed } with action
    ' "saved" | "armed-save" | "error" | "unknown" | "none".
    function save_active(app, armed)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        if doc.external = "changed" then
            if armed != doc.id then
                return { app: app, action: "armed-save", detail: doc.id, armed: doc.id }
            end if
        end if
        sv = studio.save_document(app, doc.id)
        return { app: sv.app, action: sv.status, detail: doc.id, armed: "" }
    end function

    ' ---- workspace / project creation --------------------------------------

    ' The next project name and directory for a "New Project" with no dialog
    ' behind it: "Project N" under <home>/projects/, N being one past the count
    ' already in the workspace. Deterministic, so a test can assert it.
    function next_project_name(app)
        ws = app.model.workspace
        n = 1
        if ws != nothing then
            n = count(ws.projects) + 1
        end if
        return "Project " + n
    end function

    function project_dir(home, name)
        return home + "/projects/" + studio_ui._slug(name)
    end function

    ' Lower-case, spaces to hyphens, and drop anything that is not alphanumeric or
    ' a hyphen — so a display name becomes a directory name that cannot escape its
    ' parent or need quoting.
    function _slug(name)
        out = []
        lowered = lower(name)
        i = 0
        while i < len(lowered)
            ch = mid(lowered, i, 1)
            keep = ""
            if ch >= "a" then
                if ch <= "z" then
                    keep = ch
                end if
            end if
            if ch >= "0" then
                if ch <= "9" then
                    keep = ch
                end if
            end if
            if ch = "-" then
                keep = ch
            end if
            if ch = " " then
                keep = "-"
            end if
            if keep != "" then
                out = append(out, keep)
            end if
            i = i + 1
        end while
        joined = join(out, "")
        if joined = "" then
            return "project"
        end if
        return joined
    end function

    ' "New Project". This is the one action that has to work on a COLD home: with
    ' no workspace open the shell renders "(no workspace open)" and every other
    ' action is a no-op, so if this needed a workspace to already exist there
    ' would still be no way in. It therefore creates one when none is open.
    '
    ' The project directory is created on disk, because a project whose path does
    ' not exist scans to an empty browser and looks identical to a broken one.
    ' Returns { app, action, detail } with action "created" and detail
    ' "<project-id> <name>".
    function new_project(app, home)
        ws = app.model.workspace
        if ws = nothing then
            app = studio.create_registered_workspace(app, "workspace")
            ws = app.model.workspace
        end if
        name = studio_ui.next_project_name(app)
        dir = studio_ui.project_dir(home, name)
        persist.ensure_dir(dir)
        ws = studio_model.add_project(ws, name, dir)
        proj = studio_model.last_project(ws)
        ws = studio_model.set_selected_path(ws, dir)
        app = studio.set_workspace(app, ws)
        return { app: app, action: "created", detail: proj.id + " " + name }
    end function

    ' ---- New Project, with options (STU-12) --------------------------------
    '
    ' `new_project` above is the one-click version and stays: it mints a name,
    ' makes a directory and opens it. What follows is the same act with the
    ' questions asked — a NAME you chose, somewhere you chose, and the four
    ' things a new project usually wants and sometimes does not.
    '
    ' Every default here is the minimal one. `main.bas` is ON because a project
    ' with no file in it dead-ends: an empty directory scans to zero browser
    ' rows and there is nothing to click. Everything else is OFF, including the
    ' project file — Studio putting `.gstudio.json` in a directory by default
    ' would be exactly the behaviour the file exists to avoid, and a box you
    ' had to untick is not consent.

    ' The options record the window starts from, and the shape `project_plan`
    ' consumes. Plain data, so the headless driver builds one directly.
    function default_options(app, home)
        place = studio_ui.place_new()
        ws = app.model.workspace
        if ws != nothing then
            if studio_ui._ws_empty(ws) then
                place = studio_ui.place_this()
            end if
        end if
        return {
            name: studio_ui.next_project_name(app),
            ' The Default Project Folder setting, shown as `~/...` when it is
            ' under your home, the way a person writes it -- and the way a
            ' book figure must show it, since the full path names the
            ' machine. `project_plan` expands it back.
            location: studio_ui.tilde_path(studio_ui.expand_path(studio_ui.projects_dir(app), studio_ui.home_dir(), studio_ui.launch_dir()), studio_ui.home_dir()),
            author: studio_ui.default_author(),
            main: true,
            projfile: false,
            readme: false,
            git: false,
            license: "none",
            ' Where the project goes in Studio. A NEW WORKSPACE by default
            ' (Matthew: "not always but usually"); this one when it is still
            ' empty, which a new workspace would only leave behind.
            place: place
        }
    end function

    ' New Project's "Open in" choice, in the words the window shows.
    function place_new()
        return "a new workspace"
    end function

    function place_this()
        return "this workspace"
    end function

    function places()
        return [studio_ui.place_new(), studio_ui.place_this()]
    end function

    function _ws_empty(ws)
        return count(ws.projects) = 0 and count(default(ws["files"], [])) = 0
    end function

    ' The Default Project Folder setting: where New Project starts. Guarded:
    ' anything but a non-empty string is "~/projects".
    function projects_dir(app)
        v = app.model.settings["projects_dir"]
        if is_string(v) then
            if trim(v) != "" then
                return trim(v)
            end if
        end if
        return "~/projects"
    end function

    ' Settings > Default Project Folder…, given the folder chosen. Kept as
    ' `~/...` under your home, so a home that moves keeps meaning it.
    function set_projects_dir(app, raw)
        p = trim(default(raw, ""))
        if p = "" then
            return { app: app, action: "no-path", detail: "" }
        end if
        full = studio_ui.expand_path(p, studio_ui.home_dir(), studio_ui.launch_dir())
        shown = studio_ui.tilde_path(full, studio_ui.home_dir())
        st = app.model.settings
        st.projects_dir = shown
        app.model.settings = st
        return { app: app, action: "projects-dir-set", detail: shown }
    end function

    ' Who a licence would name. `git config user.name` is the one place on a
    ' developer's machine that holds a REAL name rather than a login, so it is
    ' asked first — through `studio_git`, which finds git with `process.which`
    ' and never by running it. `USER` is the fallback and is usually a login,
    ' which is why the field is editable and why a blank one refuses rather
    ' than being filled in with a guess.
    function default_author()
        avail = studio_git.available()
        if avail then
            ' `run` needs a directory that exists to work in, and refuses ""
            ' — this is a GLOBAL config read, so any real directory does. It
            ' is one process spawn when the window OPENS, not on a redraw.
            r = studio_git.run(studio_ui.home_dir(), ["config", "--get", "user.name"])
            if r.ok then
                nm = trim(r.out)
                if nm != "" then
                    return nm
                end if
            end if
        end if
        u = env("USER")
        if is_string(u) then
            return u
        end if
        return ""
    end function

    ' ---- licences -----------------------------------------------------------
    '
    ' Studio does not author a licence; it copies a file out of
    ' `share/licenses/` and substitutes the two SPDX placeholders in the two
    ' templates that carry them. See that directory's README for where each
    ' text came from.

    function license_ids()
        return ["none", "MIT", "Apache-2.0", "BSD-3-Clause", "GPL-3.0", "MPL-2.0"]
    end function

    ' The only two that name a copyright holder in the LICENSE file itself.
    ' The other three are copied verbatim and carry their notice elsewhere.
    function license_needs_holder(id)
        if id = "MIT" then
            return true
        end if
        return id = "BSD-3-Clause"
    end function

    ' Where the texts live. Exported by `./studio` the same way the viewer
    ' registry is, because an installed copy keeps `share/` somewhere else and
    ' Studio's own working directory is never the answer.
    function license_dir()
        v = studio_paths.from_os(env("GBASIC_STUDIO_SHARE"))
        if is_string(v) then
            if v != "" then
                return v + "/licenses"
            end if
        end if
        return ""
    end function

    ' The text, with the placeholders filled, or "" when there is none to be
    ' had — no id, an id with no file, or a file that will not read. The caller
    ' REFUSES on "", rather than writing an empty LICENSE: a LICENSE file that
    ' is not the licence is worse than no LICENSE file at all.
    function license_text(id, year, holder)
        if id = "" then
            return ""
        end if
        if id = "none" then
            return ""
        end if
        dir = studio_ui.license_dir()
        if dir = "" then
            return ""
        end if
        path = dir + "/" + id + ".txt"
        probe{file} = path
        if not exists(probe) then
            return ""
        end if
        f{file} = path
        text = read(f)
        text = replace(text, "[year]", year)
        text = replace(text, "[fullname]", holder)
        return text
    end function

    ' The year a licence is granted in, from the same clock everything else
    ' reads, on this machine's calendar (`studio_model.local_time`). A
    ' datetime renders "YYYY-MM-DD HH:MM:SS", so the year is its first four
    ' characters — and a pinned test clock gives a fixed one.
    function license_year(stamp)
        return left(string(studio_model.local_time(stamp)), 4)
    end function

    ' ---- the plan -----------------------------------------------------------

    ' What a set of options MEANS, as the exact list of files to write.
    '
    ' Pure over plain data apart from reading the licence text, so the whole of
    ' "what does ticking that box do" is one function a test calls with a
    ' record and reads an answer from. Nothing is created here; a plan that
    ' refuses has touched nothing.
    '
    ' Returns { ok, reason, detail, path, name, files, git }, where `files` is
    ' [{ name, text }] in the order they will be written and `reason` is one of
    ' "planned" | "no-name" | "invalid" | "no-path" | "exists" | "no-author" |
    ' "no-license".
    ' `tpl` is the template registry the boilerplate text comes out of. Passed
    ' IN rather than loaded here, so this stays a pure function over plain data
    ' that a test calls with a record and reads an answer from -- which is the
    ' whole reason every New Project refusal is asserted headlessly.
    function project_plan(opts, stamp, tpl)
        name = trim(opts.name)
        if name = "" then
            return studio_ui._plan_no("no-name", "")
        end if
        problem = studio_ui.name_problem(name)
        if problem != "" then
            return studio_ui._plan_no("invalid", problem)
        end if
        loc = trim(opts.location)
        if loc = "" then
            return studio_ui._plan_no("no-path", "")
        end if
        loc = studio_ui.expand_path(loc, studio_ui.home_dir(), studio_ui.launch_dir())
        ' The DIRECTORY is the slug, the project keeps the name. "My Thing"
        ' should not make a directory called `My Thing` that everything after
        ' this has to quote.
        path = loc + "/" + studio_ui._slug(name)
        probe{file} = path
        if exists(probe) then
            return studio_ui._plan_no("exists", path)
        end if

        holder = trim(opts.author)
        lic = opts.license
        text = ""
        if lic != "none" then
            needs = studio_ui.license_needs_holder(lic)
            if needs then
                if holder = "" then
                    ' Refused BEFORE anything is written. A licence naming
                    ' nobody grants nothing, and the field to fill is on screen.
                    return studio_ui._plan_no("no-author", lic)
                end if
            end if
            text = studio_ui.license_text(lic, studio_ui.license_year(stamp), holder)
            if text = "" then
                return studio_ui._plan_no("no-license", lic)
            end if
        end if

        ' The boilerplate is DECLARED now, in `share/templates/`, and rendered
        ' rather than written out in gBASIC. Which template is a decision and
        ' stays here, where it is tested: a template cannot say "include this
        ' line only if a licence was chosen", because it is never evaluated --
        ' so the README with a licence note is its own template and this picks
        ' between them. That is the cost of "declarative" and it is worth
        ' paying; a template language with conditionals is a language, and a
        ' file somebody can drop in your templates directory should not be one.
        files = []
        vals = { project: name, license: lic }
        if opts.main then
            one = studio_ui._render(tpl, "project.main", vals)
            if not one.ok then
                return studio_ui._plan_no("no-template", one.why)
            end if
            files = append(files, { name: studio_ui.main_file(), text: one.text })
        end if
        if opts.readme then
            rid = "project.readme"
            if lic != "none" then
                rid = "project.readme_licensed"
            end if
            one = studio_ui._render(tpl, rid, vals)
            if not one.ok then
                return studio_ui._plan_no("no-template", one.why)
            end if
            files = append(files, { name: "README.md", text: one.text })
        end if
        if lic != "none" then
            files = append(files, { name: "LICENSE", text: text })
        end if
        if opts.git then
            ' Written whether or not `git init` succeeds: it is an ordinary
            ' file and it is what keeps Studio's own scratch out of a
            ' repository somebody makes later by hand.
            one = studio_ui._render(tpl, "project.gitignore", vals)
            if not one.ok then
                return studio_ui._plan_no("no-template", one.why)
            end if
            files = append(files, { name: ".gitignore", text: one.text })
        end if
        return {
            ok: true, reason: "planned", detail: "", path: path, name: name,
            files: files, git: opts.git, projfile: opts.projfile
        }
    end function

    function _plan_no(reason, detail)
        return { ok: false, reason: reason, detail: detail, path: "", name: "",
                 files: [], git: false, projfile: false }
    end function

    ' Render one of the boilerplate templates, refusing by NAME rather than
    ' falling back to a built-in copy.
    '
    ' A fallback would be two sources of truth for the same file, which is what
    ' moving the boilerplate out of gBASIC was for -- and the one it reached
    ' for would be the one nobody edited. An install whose `share/templates/`
    ' is missing is broken, and saying so beats writing a `main.bas` that is
    ' not the boilerplate. Same line `no-license` already takes: a LICENSE file
    ' that is not the licence is worse than no LICENSE file.
    function _render(tpl, id, vals)
        return studio_templates.render_id(tpl, id, vals)
    end function

    ' The template registry a project action reads.
    '
    ' NOT cached, for the reason `.gstudio.json` is not: these are small files,
    ' New Project is pressed rarely rather than at cursor-move rate, and no
    ' cache means editing a template takes effect on the next press with no
    ' invalidation rule to get wrong.
    function templates_for(app, project_dir)
        own = ""
        if project_dir != "" then
            ' DECLARED, never conventional: `"templates": "tools/templates"` in
            ' `.gstudio.json`. A relative path is relative to the project, like
            ' a SQLite `path` and for the same reason -- it has to mean the
            ' same thing in everybody's clone.
            spec = studio_projfile.read_spec(project_dir)
            if spec.templates != "" then
                own = studio_ui._project_relative(project_dir, spec.templates)
            end if
        end if
        return studio_templates.load_path(
            studio_templates.default_path(app.paths.home, own))
    end function

    ' ---- doing it -----------------------------------------------------------

    ' Carry out a plan: make the directory, write the files, optionally make it
    ' a repository, then adopt it as a project and make it active.
    '
    ' Returns { app, action, detail }. `action` is the plan's reason when the
    ' plan refused — so every refusal above reaches the status line by name and
    ' NOTHING has been created — and "created" otherwise, with a detail listing
    ' what was written so the window can say it.
    function create_project(app, opts)
        stamp = app["clock_fixed"]
        if is_unknown(stamp) then
            stamp = to_epoch(now())
        end if
        if stamp = 0 then
            stamp = to_epoch(now())
        end if
        ' The project does not exist yet, so there is no project layer on the
        ' search path -- a new project's boilerplate can only come from the
        ' user's templates or Studio's.
        tpl = studio_ui.templates_for(app, "")
        plan = studio_ui.project_plan(opts, stamp, tpl)
        if not plan.ok then
            return { app: app, action: plan.reason, detail: plan.detail }
        end if
        persist.ensure_dir(plan.path)
        made = []
        for each f in plan.files
            out{file} = plan.path + "/" + f.name
            write(out, f.text)
            made = append(made, f.name)
        end for
        ' Through the ONE writer, so "Studio never creates .gstudio.json except
        ' when asked" stays true of a checkbox as well as of a button.
        if plan.projfile then
            id = studio_projfile.mint_id(plan.path, stamp)
            pr = studio_projfile.create(plan.path, { id: id, name: plan.name })
            if pr.ok then
                made = append(made, studio_projfile.filename())
            end if
        end if
        ' git is OPTIONAL and its absence is not this project's problem. The
        ' directory and its files are already there; reporting "no git" beats
        ' refusing to make a project over it.
        if plan.git then
            avail = studio_git.available()
            if avail then
                g = studio_git.init(plan.path)
                if g.ok then
                    made = append(made, "git")
                end if
            end if
        end if
        ws = app.model.workspace
        if ws = nothing then
            app = studio.create_registered_workspace(app, "workspace")
            ws = app.model.workspace
        end if
        ' WHERE IT GOES IN STUDIO. A new workspace named after the project,
        ' unless "this workspace" was chosen -- or this one is still EMPTY,
        ' which a new one would only leave behind. An empty workspace that
        ' still has its made-up name ("Workspace 1") takes the project's.
        place = default(opts["place"], studio_ui.place_this())
        own = false
        if studio_ui._ws_empty(ws) then
            if not is_unknown(match(ws.name, "^Workspace [0-9]+$")) then
                if studio_ui._workspace_named(app, plan.name) = nothing then
                    ws.name = plan.name
                    app = studio.set_workspace(app, ws)
                end if
            end if
        else if place = studio_ui.place_new() then
            app = studio.create_workspace(app, studio_ui._free_workspace_name(app, plan.name))
            ws = app.model.workspace
            own = true
        end if
        ws = studio_model.add_project(ws, plan.name, plan.path)
        proj = studio_model.last_project(ws)
        ws = studio_model.set_selected_path(ws, plan.path)
        app = studio.set_workspace(app, ws)
        ' The file to start in, open in a tab.
        if contains(made, studio_ui.main_file()) then
            o = studio.open_file(app, proj.id, plan.path + "/" + studio_ui.main_file())
            app = o.app
        end if
        if own then
            made = append(made, "in its own workspace")
        end if
        ' Its OWN action, not the "created" that New File answers with. That
        ' one reduces its detail to a single token, which for a project is the
        ' minted id — "created proj-1", about a thing the user named. Here the
        ' detail is the name and what was actually written, and it is reported
        ' whole.
        return { app: app, action: "project-created",
                 detail: plan.name + " — " + join(made, ", ") }
    end function

    ' ---- file and folder creation (STU-2C) ---------------------------------
    '
    ' STU-2B left New Project creating an EMPTY directory and no way to put
    ' anything into it, so a cold start dead-ended after one click: an empty
    ' project scans to zero browser rows, and opening, expanding, editing and
    ' saving are all reachable only through a file row. These two functions are
    ' the way out.
    '
    ' Neither asks for a name, for the same reason New Project does not: a modal
    ' text dialog is an async GTK surface with no synthesisable signal behind it,
    ' and the phase that adds one should be the phase that designs how such a
    ' dialog is covered. A deterministic minted name is renameable later and is
    ' assertable now.

    ' Where a creation lands: the selected directory, the directory holding the
    ' selected file, or the active project's root when nothing is selected. This
    ' is the whole of "where does it go", so a test can pin it without creating
    ' anything. Returns "" when no project is open.
    function target_dir(app)
        ws = app.model.workspace
        if ws = nothing then
            return ""
        end if
        ' The SELECTED folder (a selected file's own folder), else the active
        ' document's folder, else the first root. Not the focus: a tab you
        ' clicked is not where you pointed in the tree.
        sel = ws.nav.selected_path
        if sel != "" then
            ' `studio_docs._is_dir` rather than a second copy of the rule:
            ' the answer has to come from the PARENT's entry type, and that
            ' subtlety should exist in exactly one place.
            if studio_docs._is_dir(sel) then
                return sel
            end if
            parent = studio_docs._dirname(sel)
            if parent != "" then
                return parent
            end if
        end if
        d = studio_docs.active_doc(app.dm)
        if d != nothing then
            return studio_docs._dirname(d.path)
        end if
        if count(ws.projects) > 0 then
            return ws.projects[0].path
        end if
        return ""
    end function

    ' Why a name is unusable, or "" when it is fine. Names arrive from the
    ' header's name field, so this is the only guard between a user's typing and
    ' `move`/`write` — "a/b" would relocate rather than rename, and ".."/"."
    ' would target the parent or the directory itself.
    function name_problem(name)
        if trim(name) = "" then
            return "empty"
        end if
        hit = find(name, "/")
        if hit != nothing then
            return "separator"
        end if
        if name = "." then
            return "dots"
        end if
        if name = ".." then
            return "dots"
        end if
        return ""
    end function

    ' The first "untitled-N.bas" that does not already exist in `dir`. Minting a
    ' name that is free rather than one that is next means a New File can never
    ' silently truncate a file the user made outside Studio.
    function next_untitled(dir)
        return studio_ui._free_name(dir, "untitled-", studio_ui.gbasic_ext())
    end function

    function next_folder_name(dir)
        return studio_ui._free_name(dir, "new-folder-", "")
    end function

    ' Resolve "what should this be called" once for both creators: a typed name
    ' is validated and must not already exist; an empty one is minted, and a
    ' minted name is free by construction. Returns { name, action, detail } where
    ' a non-empty `action` means refuse and report it.
    function _chosen_name(dir, name, kind)
        if trim(name) = "" then
            if kind = "folder" then
                return { name: studio_ui.next_folder_name(dir), action: "", detail: "" }
            end if
            return { name: studio_ui.next_untitled(dir), action: "", detail: "" }
        end if
        wanted = trim(name)
        problem = studio_ui.name_problem(wanted)
        if problem != "" then
            return { name: "", action: "invalid", detail: problem }
        end if
        probe{file} = dir + "/" + wanted
        taken = exists(probe)
        if taken then
            return { name: "", action: "exists", detail: dir + "/" + wanted }
        end if
        return { name: wanted, action: "", detail: "" }
    end function

    function _free_name(dir, prefix, suffix)
        n = 1
        while n < 1000
            cand = prefix + n + suffix
            probe{file} = dir + "/" + cand
            taken = exists(probe)
            if taken then
                n = n + 1
            else
                return cand
            end if
        end while
        return prefix + "x" + suffix
    end function

    ' "New File": create an empty file in the target directory, make it visible,
    ' select it, and open it into a tab so the user can type immediately.
    '
    ' `name` is whatever the header's name field held. Empty means "mint one", so
    ' the button still works with the field untouched — which is how STU-2C left
    ' it and what a first-time click does. Returns { app, action, detail } with
    ' action "created" | "none" (nothing open) | "invalid" | "exists".
    function new_file(app, name)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        dir = studio_ui.target_dir(app)
        if dir = "" then
            return { app: app, action: "none", detail: "" }
        end if
        chosen = studio_ui._chosen_name(dir, name, "file")
        if chosen.action != "" then
            return { app: app, action: chosen.action, detail: chosen.detail }
        end if
        path = dir + "/" + chosen.name
        persist.write_text_atomic(path, "")
        ' A file created inside a collapsed directory would exist and not be on
        ' screen, which reads as the button having done nothing.
        ws = studio_ui._reveal(ws, dir)
        ws = studio_model.set_selected_path(ws, path)
        app = studio.set_workspace(app, ws)
        opened = studio.open_from_browser(app, studio_ui._root_id(app, path), path)
        return { app: opened.app, action: "created", detail: path + " " + opened.id }
    end function

    ' Open whatever has to be open for something just created in `dir` to be
    ' on screen: the folder itself, and the root, if `dir` is one.
    function _reveal(ws, dir)
        for each pr in ws.projects
            if pr.path = dir then
                ws = studio_model.open_root(ws, pr.id)
            end if
        end for
        return studio_model.expand_path(ws, dir)
    end function

    function _root_id(app, path)
        r = studio_ui.root_for(app, path)
        if r = nothing then
            return ""
        end if
        return r.id
    end function

    ' "New Folder": create a directory in the target directory and expand the
    ' target so the new row is visible.
    '
    ' The selection deliberately does NOT move into it. If it did, a second click
    ' would create a folder inside the first and a third inside the second, which
    ' is not what "New Folder" twice means anywhere else. Clicking the folder is
    ' how you go into it — the same gesture as every other file browser.
    function new_folder(app, name)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        dir = studio_ui.target_dir(app)
        if dir = "" then
            return { app: app, action: "none", detail: "" }
        end if
        chosen = studio_ui._chosen_name(dir, name, "folder")
        if chosen.action != "" then
            return { app: app, action: chosen.action, detail: chosen.detail }
        end if
        path = dir + "/" + chosen.name
        persist.ensure_dir(path)
        ws = studio_ui._reveal(ws, dir)
        app = studio.set_workspace(app, ws)
        return { app: app, action: "created", detail: path }
    end function

    ' ---- rename (STU-2D) -----------------------------------------------------

    ' Rename whatever the browser has selected to `name` (a bare name, not a
    ' path). Returns { app, action, detail }, action one of:
    '   "renamed"   — moved; the selection, the expansion set and any open tab
    '                 followed it
    '   "none"      — nothing selected
    '   "invalid"   — the name is empty, has a separator, or is "."/".."
    '   "missing"   — the selected path is no longer there
    '   "exists"    — something already has that name here
    '   "unchanged" — it is already called that
    '   "dirty"     — the file is open with unsaved text (see below)
    '   "in-use"    — a directory with an open document somewhere inside it
    '
    ' The two refusals are about documents, not files. A document is bound to its
    ' path, so renaming one means closing and reopening it, and doing that to a
    ' buffer with unsaved text would throw the text away — a rename must not be a
    ' way to lose work. The directory case is the same hazard one level up.
    function rename_selected(app, name)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        sel = ws.nav.selected_path
        if sel = "" then
            return { app: app, action: "none", detail: "" }
        end if
        problem = studio_ui.name_problem(name)
        if problem != "" then
            return { app: app, action: "invalid", detail: problem }
        end if
        wanted = trim(name)
        src{file} = sel
        there = exists(src)
        if there = false then
            return { app: app, action: "missing", detail: sel }
        end if
        parent = studio_docs._dirname(sel)
        dest = parent + "/" + wanted
        if dest = sel then
            return { app: app, action: "unchanged", detail: sel }
        end if
        dst{file} = dest
        taken = exists(dst)
        if taken then
            return { app: app, action: "exists", detail: dest }
        end if

        isdir = studio_docs._is_dir(sel)
        if isdir then
            for each d in app.dm.docs
                inside = studio_ui._under(d.path, sel)
                if inside then
                    return { app: app, action: "in-use", detail: d.id }
                end if
            end for
        end if
        doc = studio_ui._doc_by_path(app.dm, sel)
        if doc != nothing then
            dirty = studio_docs.is_dirty(doc)
            if dirty then
                return { app: app, action: "dirty", detail: doc.id }
            end if
        end if

        move(src, dest)

        ' The expansion set holds absolute paths, so a renamed directory takes
        ' its whole subtree's expansion state with it or the tree silently
        ' collapses under the new name.
        ws = studio_ui._remap_expanded(ws, sel, dest)
        ws = studio_model.set_selected_path(ws, dest)
        app = studio.set_workspace(app, ws)

        if doc != nothing then
            was_active = doc.id = app.dm.active
            c = studio.close_document(app, doc.id, "discard")
            app = c.app
            opened = studio.open_from_browser(app, studio_ui._root_id(app, dest), dest)
            app = opened.app
            if was_active then
                app = studio.set_active_document(app, opened.id)
            end if
        end if
        return { app: app, action: "renamed", detail: sel + " " + dest }
    end function

    ' Every expanded path at or under `old_path`, rewritten to sit under
    ' `new_path` — or dropped entirely when `new_path` is "" (a deletion).
    ' (`to` and `from` are reserved words in gBASIC, hence the longer names.)
    function _remap_expanded(ws, old_path, new_path)
        nav = ws.nav
        moved = []
        for each p in nav.expanded
            keep = p
            if p = old_path then
                keep = new_path
            else
                under = studio_ui._under(p, old_path)
                if under then
                    if new_path = "" then
                        keep = ""
                    else
                        keep = new_path + mid(p, len(old_path), len(p) - len(old_path))
                    end if
                end if
            end if
            if keep != "" then
                moved = append(moved, keep)
            end if
        end for
        nav.expanded = moved
        ws.nav = nav
        return ws
    end function

    ' Is `path` inside directory `dir`? A prefix match alone would call
    ' "/a/srcery" a child of "/a/src", so the separator has to be part of it.
    function _under(path, dir)
        pre = dir + "/"
        if len(path) <= len(pre) then
            return false
        end if
        return mid(path, 0, len(pre)) = pre
    end function

    function _doc_by_path(dm, path)
        for each d in dm.docs
            if d.path = path then
                return d
            end if
        end for
        return nothing
    end function

    ' ---- delete (STU-2D) -----------------------------------------------------

    ' Delete the selected file or empty directory — but only on the SECOND click.
    ' `armed` is the path a previous click armed; the caller stores whatever comes
    ' back in `armed` and hands it in next time.
    '
    ' Arming is keyed to the path rather than to a flag, so clicking a different
    ' row between the two presses re-arms on the new row instead of deleting it.
    ' There is no confirmation dialog for the same reason there is no name dialog:
    ' it would be an async surface no test can drive. Two clicks is a
    ' confirmation the whole suite can press.
    '
    ' Returns { app, action, detail, armed }, action one of "armed" | "deleted" |
    ' "none" | "missing" | "not-empty".
    function delete_selected(app, armed)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        sel = ws.nav.selected_path
        if sel = "" then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        if armed != sel then
            return { app: app, action: "armed", detail: sel, armed: sel }
        end if

        ref{file} = sel
        there = exists(ref)
        if there = false then
            ws = studio_model.set_selected_path(ws, "")
            app = studio.set_workspace(app, ws)
            return { app: app, action: "missing", detail: sel, armed: "" }
        end if

        isdir = studio_docs._is_dir(sel)
        if isdir then
            d{dir} = sel
            if count(list(d)) > 0 then
                ' Recursive deletion is a different promise from "delete this",
                ' and it deserves a confirmation that names what goes with it.
                return { app: app, action: "not-empty", detail: sel, armed: "" }
            end if
            delete(sel)
        else
            doc = studio_ui._doc_by_path(app.dm, sel)
            if doc != nothing then
                ' The user confirmed the file; the buffer goes with it.
                c = studio.close_document(app, doc.id, "discard")
                app = c.app
            end if
            delete(ref)
        end if

        ws = app.model.workspace
        ws = studio_ui._remap_expanded(ws, sel, "")
        ws = studio_model.set_selected_path(ws, "")
        app = studio.set_workspace(app, ws)
        return { app: app, action: "deleted", detail: sel, armed: "" }
    end function

    ' ---- closing a tab (STU-2D) ---------------------------------------------

    ' Close the active document. A clean one closes on the first click; an unsaved
    ' one arms exactly like Delete, so discarding work always takes two presses.
    ' Returns { app, action, detail, armed }, action "closed" | "armed-close" |
    ' "none".
    function close_active(app, armed)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        return studio_ui.close_doc(app, doc.id, armed)
    end function

    ' Close a NAMED document (STU-21), which is what a tab's own right-click
    ' menu needs: closing a background tab must not first switch you to it.
    '
    ' `close_active` delegates here rather than the other way round, so the
    ' arming rule has ONE implementation. A second copy is how a menu quietly
    ' loses a two-click confirmation that the button obeys -- which is exactly
    ' what the browser's context menu is written to avoid.
    function close_doc(app, doc_id, armed)
        doc = studio_docs.doc_by_id(app.dm, doc_id)
        if doc = nothing then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        dirty = studio_docs.is_dirty(doc)
        if dirty then
            if armed != doc.id then
                return { app: app, action: "armed-close", detail: doc.id, armed: doc.id }
            end if
        end if
        c = studio.close_document(app, doc.id, "discard")
        app = c.app
        ' A live document's session goes with its tab: the tab was the only
        ' way to reach it, and reopening the file mints a new document id, so
        ' the session could never be found again -- only kept running.
        app = studio_ui._end_kernel(app, doc.id)
        m = app["live_docs"]
        if not is_unknown(m) then
            if has(m, doc.id) then
                nm = {}
                for each key in keys(m)
                    if key != doc.id then
                        nm[key] = m[key]
                    end if
                end for
                app.live_docs = nm
            end if
        end if
        return { app: app, action: "closed", detail: doc.id, armed: "" }
    end function

    ' Select a row WITHOUT activating it.
    '
    ' A right-click has to put the selection where the menu is about, because
    ' Rename, Delete and `target_dir` all read it -- but it must not do what a
    ' left-click does. `activate_row` on a file OPENS it and on a directory
    ' toggles it, and a menu that opened the file before you had chosen anything
    ' from it would be a menu that acted first and asked afterwards.
    '
    ' Project rows are the exception and go through `activate_row` at the call
    ' site: "Add project file" and "Close project" are about a project, and the
    ' one a user just pointed at is the one they mean.
    function select_row(app, rows, index)
        if index < 0 then
            return { app: app, action: "none", detail: "" }
        end if
        if index >= count(rows) then
            return { app: app, action: "none", detail: "" }
        end if
        row = rows[index]
        if row.path = "" then
            return { app: app, action: "none", detail: "" }
        end if
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        ws = studio_model.set_selected_path(ws, row.path)
        app = studio.set_workspace(app, ws)
        return { app: app, action: "selected", detail: row.path }
    end function

    ' ---- a tab's own menu (STU-21) ------------------------------------------

    ' Every item a tab's right-click menu holds, in the order it is built.
    ' A closed vocabulary, like `context_all` and `menu_all`.
    function tab_menu_all()
        return ["tab-close", "tab-copy-path"]
    end function

    function tab_menu_label(action)
        if action = "tab-close" then
            return "Close"
        end if
        if action = "tab-copy-path" then
            return "Copy file path"
        end if
        return action
    end function

    ' WHICH DOCUMENT a tab index is, over the same `tab_rows` the notebook was
    ' built from -- or "" for an index that is not a tab (the welcome page, or
    ' a right-click that landed on no tab at all). The Qt shell is handed an
    ' INDEX by `qt.which_tab`, where the GTK one read an id off the label.
    function tab_doc_at(rows, index)
        if index < 0 then
            return ""
        end if
        if index >= count(rows) then
            return ""
        end if
        return rows[index].doc_id
    end function

    ' The text a Copy file path puts on the clipboard: the WHOLE path, which is
    ' what makes it useful in a terminal or another editor. `doc.path` is
    ' already canonical -- `studio_docs.open` canonicalises what it stores --
    ' so this cannot hand out a path with a `..` in it.
    function tab_path(app, doc_id)
        doc = studio_docs.doc_by_id(app.dm, doc_id)
        if doc = nothing then
            return { ok: false, action: "none", detail: "", text: "" }
        end if
        if doc.path = "" then
            ' A document with no file behind it. Named rather than copying an
            ' empty string, which would look like the clipboard silently
            ' failing -- and the clipboard is a place you cannot see.
            return { ok: false, action: "no-path-yet", detail: doc.display_name, text: "" }
        end if
        return { ok: true, action: "copied-path", detail: doc.path, text: doc.path }
    end function

    ' ---- SQL: which database a cell runs against (STU-14) -------------------

    ' Is this a document whose cells are SQL statements?
    ' Suffix and case-insensitive, like `is_gbasic` and for the same two
    ' reasons: `notes.sql.txt` is not SQL, and `SCHEMA.SQL` is.
    function is_sql(path)
        return ends_with(lower(path), ".sql")
    end function

    ' Whether the window offers Run All at all.
    '
    ' A gBASIC document does not get it: Run Section already replays everything
    ' above the caret, so a second button meaning nearly the same thing would be
    ' one more control to tell apart -- and §18 asks Studio to stay quiet about
    ' what a user is not using, which is the same rule that keeps `git_label`
    ' empty outside a repository.
    function shows_run_all(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return false
        end if
        return studio_ui.is_sql(doc.path)
    end function

    ' Resolve the connection a `.sql` document names.
    '
    ' Returns { ok, name, conn, why, secret } where `why` is a refusal reason,
    ' all of them NAMED so the status line can say which of the five things is
    ' wrong rather than "cannot run":
    '   "file-no-project" the document is under no project, so there is no
    '                    `.gstudio.json` to read connections from. NOT the
    '                    `no-project` the project-file action answers with:
    '                    that one means nothing is open, and "open a project
    '                    first" about a window with three of them open is a
    '                    sentence that sends the user nowhere
    '   "no-databases"   the project declares none
    '   "no-database"    the file names none and the project has no single
    '                    obvious answer
    '   "unknown-database" the file names one the project does not declare
    '   "bad-database"   the entry is there but unusable (no driver, or a
    '                    driver Studio does not have)
    '
    ' **The record this returns carries NO credential.** A `password` written
    ' into `.gstudio.json` is dropped from it here, and the resolved value is
    ' never put in. That is what makes the guarantee checkable rather than
    ' hoped-for: the panes print this record, the test drivers print this
    ' record, and `_target` is handed an expression rather than a value -- so
    ' there is no path by which a password reaches a golden. The one function
    ' that holds the value is `sql_credential`, and `_launch_sql` is its only
    ' caller.
    '
    ' `secret` is { name, source, env_var } -- where the password WOULD come
    ' from, never what it is. Reported because the connection is named three
    ' lines up in a comment and the credential is in none of the places a user
    ' can see, so "which database, on whose authority" is a question the window
    ' otherwise cannot answer.
    function sql_connection(app, doc)
        r = studio_ui._raw_conn(app, doc)
        if not r.ok then
            return r
        end if
        sec = studio_ui._db_secret(app, r.name, r.conn)
        clean = {}
        for each k in keys(r.conn)
            if k != "password" then
                clean[k] = r.conn[k]
            end if
        end for
        return { ok: true, name: r.name, conn: clean, why: "",
                 secret: { name: sec.secret_name, source: sec.source, env_var: sec.env_var } }
    end function

    ' The password for the connection a document names, and where it came from.
    '
    ' Separate from `sql_connection` so the VALUE has exactly one caller. The
    ' resolution is done twice per run, which costs one more read of a small
    ' file and one more decrypt of a small store -- against a database round
    ' trip, nothing, and it buys a record that cannot leak because there is
    ' nothing in it to leak.
    function sql_credential(app, doc)
        r = studio_ui._raw_conn(app, doc)
        if not r.ok then
            return { ok: false, value: "", source: "none", secret_name: "", env_var: "", why: r.why }
        end if
        sec = studio_ui._db_secret(app, r.name, r.conn)
        return { ok: true, value: sec.value, source: sec.source,
                 secret_name: sec.secret_name, env_var: sec.env_var, why: "" }
    end function

    ' Which entry of `databases` this document runs against, as written.
    function _raw_conn(app, doc)
        if doc = nothing then
            return studio_ui._noconn("file-no-project", "")
        end if
        proj_path = studio_ui.project_path_for(app, doc)
        if proj_path = "" then
            return studio_ui._noconn("file-no-project", "")
        end if
        spec = studio_projfile.read_spec(proj_path)
        names = keys(spec.databases)
        if count(names) = 0 then
            return studio_ui._noconn("no-databases", "")
        end if
        want = studio_sql.directive(doc.content, "database")
        if want = "" then
            ' No `-- @database` line. One declared connection is an obvious
            ' answer; two is a question, and guessing at it is how a statement
            ' lands on the wrong database.
            if count(names) = 1 then
                want = names[0]
            else
                return studio_ui._noconn("no-database", "")
            end if
        end if
        if not has(spec.databases, want) then
            return studio_ui._noconn("unknown-database", want)
        end if
        raw = spec.databases[want]
        if not is_record(raw) then
            return studio_ui._noconn("bad-database", want)
        end if
        if not has(raw, "driver") then
            return studio_ui._noconn("bad-database", want)
        end if
        if not studio_ui._known_driver(raw.driver) then
            return studio_ui._noconn("bad-database", want)
        end if
        conn = raw
        ' A SQLite path is relative to the PROJECT, not to wherever Studio was
        ' launched from -- `data/app.db` in a committed file has to mean the
        ' same thing in everybody's clone.
        if conn.driver = "sqlite" or conn.driver = "gsql" then
            if has(conn, "path") then
                conn.path = studio_ui._project_relative(proj_path, conn.path)
            else
                return studio_ui._noconn("bad-database", want)
            end if
        end if
        return { ok: true, name: want, conn: conn, why: "",
                 secret: { name: "", source: "none", env_var: "" } }
    end function

    function _noconn(why, name)
        return { ok: false, name: name, conn: nothing, why: why,
                 secret: { name: "", source: "none", env_var: "" } }
    end function

    ' ---- where a database password comes from -------------------------------

    ' Three sources, tried in the order of how PRIVATE they are, because the
    ' least private of them is a file that gets committed:
    '
    '   "store"  the encrypted secret store, under `conn.secret` or, by
    '            default, "db:<name>". The one Studio wants you to use.
    '   "env"    an environment variable the project file NAMES, in
    '            `password_env`. Named and never guessed: Studio does not reach
    '            for `PGPASSWORD` on its own, both because a variable nobody
    '            wrote down is the hidden magic this project keeps refusing,
    '            and because libpq reads `PGPASSWORD` and `~/.pgpass` by itself
    '            -- a password Studio never touches is a password Studio cannot
    '            spill.
    '   "file"   a literal `password` in `.gstudio.json`. Honoured, because a
    '            throwaway local database is a real thing and refusing it sends
    '            people to worse workarounds; reported every time, because that
    '            file is committed; and LAST, so anything set up privately
    '            beats a leftover in a file the whole team can read.
    '
    ' **"none" is not a refusal.** A unix-socket PostgreSQL with peer auth, a
    ' DSN whose credentials live in odbc.ini, and a `~/.pgpass` all connect with
    ' no password at all -- measured: a local `pg.connect` with no `password`
    ' field returns rows. Refusing here would break the case that already works
    ' on the machine this was written on, and when a password really is needed
    ' the engine's own error names the role and the auth method, which is a
    ' better sentence than any Studio could compose.
    function _db_secret(app, name, conn)
        sname = studio_ui.db_secret_name(name, conn)
        ev = studio_sql._sfield(conn, "password_env")
        if not studio_sql.wants_password(conn.driver) then
            return { value: "", source: "not-needed", secret_name: sname, env_var: "" }
        end if
        g = studio_secrets.get(app.paths.home, studio_ui._secret_key(app), sname)
        if g.ok then
            if g.value != "" then
                return { value: g.value, source: "store", secret_name: sname, env_var: "" }
            end if
        end if
        if ev != "" then
            v = env(ev)
            ' `env` answers `unknown` for an unset variable, and comparing one
            ' to a string raises, so the guard is `is_string` and not `!= ""`.
            if is_string(v) then
                if v != "" then
                    return { value: v, source: "env", secret_name: sname, env_var: ev }
                end if
            end if
        end if
        lit = studio_sql._sfield(conn, "password")
        if lit != "" then
            return { value: lit, source: "file", secret_name: sname, env_var: ev }
        end if
        return { value: "", source: "none", secret_name: sname, env_var: ev }
    end function

    ' The name a connection's password is stored under.
    '
    ' `db:<connection name>` by default, so the store LISTS as what it is:
    ' `studio_secrets.names()` is what a settings pane and the agent may see,
    ' and a bare "app" beside "anthropic_api_key" says nothing about which of
    ' them is a database.
    '
    ' The store is per HOME and connection names are per PROJECT, so two
    ' projects that each call a connection "app" share one entry. That is a
    ' real collision and `"secret": "acme-prod"` in `.gstudio.json` is the
    ' answer to it. NOT keyed by the project automatically: the project key is
    ' a hash, and a secret whose name nobody can type is a secret nobody can
    ' store.
    function db_secret_name(name, conn)
        s = studio_sql._sfield(conn, "secret")
        if s != "" then
            return s
        end if
        return "db:" + name
    end function

    ' The key the secret store is opened with. From the ENVIRONMENT, like every
    ' other reader of it; `app.secret_key` is a test seam of the same shape as
    ' `clock_fixed`, because a golden cannot put a variable into the environment
    ' of the process it is already running in.
    function _secret_key(app)
        k = app["secret_key"]
        if not is_unknown(k) then
            return k
        end if
        return studio_secrets.key_from_env()
    end function

    ' ---- saying it out loud -------------------------------------------------

    ' One line naming the database a run will use and where its password came
    ' from. Both halves are invisible otherwise: the connection is named in a
    ' COMMENT three lines up, and the credential is in none of the places the
    ' window shows.
    function connection_line(c)
        if not c.ok then
            return ""
        end if
        line = c.name + " — " + studio_ui.connection_where(c.conn)
        return line + " — password: " + studio_ui.credential_where(c.secret)
    end function

    ' What the run connects TO, credential-free, in the driver's own terms.
    function connection_where(conn)
        if conn.driver = "sqlite" or conn.driver = "gsql" then
            return conn.driver + " " + conn.path
        end if
        if conn.driver = "odbc" then
            return "odbc " + studio_sql.odbc_string(conn)
        end if
        where = studio_sql._sfield(conn, "host")
        if where = "" then
            where = "(local)"
        end if
        port = studio_sql._vfield(conn, "port")
        if port != "" then
            where = where + ":" + port
        end if
        line = "pg " + where + "/" + studio_sql._sfield(conn, "database")
        u = studio_sql._sfield(conn, "user")
        if u != "" then
            line = line + " as " + u
        end if
        return line
    end function

    ' Where the password came from -- never what it is.
    function credential_where(secret)
        if secret.source = "store" then
            return "secret store, " + quote(secret.name)
        end if
        if secret.source = "env" then
            return "$" + secret.env_var
        end if
        if secret.source = "file" then
            ' Said plainly every time. Somebody who put it there deliberately
            ' loses nothing by being told; somebody who did not needs to know.
            return ".gstudio.json — which is committed"
        end if
        if secret.source = "not-needed" then
            return "none needed"
        end if
        return "none — the engine decides"
    end function

    ' The three gBASIC has a module for. A name outside this list is refused
    ' rather than generated against: the program would `load` something that is
    ' not there and the error would be about gBASIC rather than about the
    ' project file that named it.
    function _known_driver(d)
        if d = "sqlite" then
            return true
        end if
        if d = "pg" then
            return true
        end if
        if d = "gsql" then
            return true
        end if
        return d = "odbc"
    end function

    function _project_relative(proj_path, p)
        if p = "" then
            return ""
        end if
        if left(p, 1) = "/" then
            return p
        end if
        if left(p, 1) = "~" then
            return studio_ui.expand_path(p, studio_ui.home_dir(), studio_ui.launch_dir())
        end if
        return studio_docs._canonical(proj_path + "/" + p)
    end function

    ' ---- SQL snippets: a builder that writes the code instead of running it --
    '
    ' The whole shape of this is one decision: **a builder does not run
    ' anything.** It renders a template and INSERTS it into the document, and
    ' then the Run that was already there runs it.
    '
    ' That is what "I do not believe in hiding magic" asks for, taken seriously.
    ' A dialog that created a role would leave the user with a role and no idea
    ' what statement made it; this leaves them with the statement, in their own
    ' file, where they can read it, edit it before running it, keep it in the
    ' repository as the record of what was done, and learn the engine's own
    ' syntax from it. A template being read and never run is what makes that
    ' true all the way down -- there is no second thing happening somewhere
    ' else.
    '
    ' It also costs Studio almost nothing: no new execution path, no new result
    ' path. The inserted text becomes an ordinary cell with a stable id, and
    ' everything STU-14 built applies to it unchanged.

    ' Which ENGINE a connection speaks, which is a different question from which
    ' gBASIC module reaches it.
    '
    ' `odbc` is a transport, not an engine: the same driver name reaches SQL
    ' Server, MariaDB, Oracle and SQLite, and `create user` is spelled
    ' differently on all of them. So the project file DECLARES it
    ' (`"engine": "mssql"`), and an odbc connection that does not is answered
    ' with `no-engine` rather than guessed at -- offering a T-SQL login
    ' statement to somebody connected to MariaDB is the class of wrong answer
    ' that looks right until it runs. `pg` and `sqlite` reach exactly one engine
    ' each, so those two are derived.
    function sql_engine(conn)
        e = studio_sql._sfield(conn, "engine")
        if e != "" then
            return lower(e)
        end if
        if conn.driver = "pg" then
            return "postgres"
        end if
        if conn.driver = "sqlite" then
            return "sqlite"
        end if
        if conn.driver = "gsql" then
            return "gsql"
        end if
        return ""
    end function

    ' Whether the window offers snippets at all -- `.sql` only, like Run All,
    ' and for the same §18 reason.
    function shows_snippets(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return false
        end if
        return studio_ui.is_sql(doc.path)
    end function

    ' The snippets this document could use, which is a question about its
    ' CONNECTION and not about the file. Returns { ok, engine, name, rows, why }
    ' and every refusal is the connection's own, by name, plus one of its own:
    '   "no-engine"  an odbc connection that has not said which engine it
    '                reaches. Actionable, and the fix is one line in the file.
    function snippet_rows(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return studio_ui._nosnip("none", "")
        end if
        if not studio_ui.is_sql(doc.path) then
            return studio_ui._nosnip("not-sql", doc.path)
        end if
        c = studio_ui.sql_connection(app, doc)
        if not c.ok then
            return studio_ui._nosnip(c.why, c.name)
        end if
        eng = studio_ui.sql_engine(c.conn)
        if eng = "" then
            return studio_ui._nosnip("no-engine", c.name)
        end if
        reg = studio_ui.templates_for(app, studio_ui.project_path_for(app, doc))
        rows = []
        for each t in studio_templates.tagged(reg, ["sql", eng])
            rows = append(rows, { id: t.id, name: t.name,
                                  description: t.description, fields: t.fields })
        end for
        return { ok: true, engine: eng, name: c.name, rows: rows, why: "" }
    end function

    function _nosnip(why, detail)
        return { ok: false, engine: "", name: detail, rows: [], why: why }
    end function

    ' Render a snippet and put it in the document. Nothing is run.
    '
    ' It lands at the start of the caret's LINE, with the blank line after it
    ' that makes it a cell of its own, and the caret moves to its first line --
    ' so the run strip immediately names the new cell and Run runs what was
    ' just inserted. Mid-line would splice the text into the middle of whatever
    ' statement the caret was in the middle of.
    function insert_snippet(app, id, values)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        reg = studio_ui.templates_for(app, studio_ui.project_path_for(app, doc))
        t = studio_templates.by_id(reg, id)
        if t = nothing then
            return { app: app, action: "no-template", detail: id }
        end if
        if contains(t.tags, "sql") then
            bad = studio_ui._sql_value_problem(t, values)
            if bad != "" then
                return { app: app, action: "bad-value", detail: bad }
            end if
        end if
        r = studio_templates.render(t, values)
        if not r.ok then
            return { app: app, action: "need-value", detail: r.why }
        end if
        line1 = doc.cursor.line
        ed = studio_ui._insert_edit(doc.content, line1, r.text)
        app = studio.edit_document(app, doc.id,
                                   studio_ui._insert_at_line(doc.content, line1, r.text))
        app = studio.set_document_cursor(app, doc.id, line1, 1)
        return { app: app, action: "inserted", detail: t.name, edit: ed }
    end function

    ' A value that would not survive being pasted into SQL.
    '
    ' Substitution is literal -- it has to be, because a template is never
    ' evaluated -- so a value carrying a quote, a semicolon or a comment marker
    ' changes the SHAPE of the statement rather than filling a hole in it:
    ' `password 'O'Brien'` ends the literal at the apostrophe, and a `;` splits
    ' one cell into two.
    '
    ' REFUSED by name, not escaped. The correct escape depends on where the
    ' hole IS -- `''` inside a string literal, `""` inside a Postgres
    ' identifier, `]]` inside a T-SQL one -- and a template cannot say which,
    ' so any single rule would be silently wrong somewhere. Naming the field
    ' and the character leaves the user able to fix it in one keystroke;
    ' escaping it three ways out of four does not.
    function _sql_value_problem(t, values)
        for each f in t.fields
            v = studio_templates._value(values, f.name, "")
            ' Every character that can end one of SQL's quoting forms early:
            ' `'` a string literal, `"` a standard identifier, `]` a T-SQL
            ' one, `;` the statement itself, `--` the rest of the line, and a
            ' backslash, which MySQL treats as an escape inside a literal.
            for each ch in ["'", "\"", "]", ";", "--", "\\"]
                if find(v, ch) != nothing then
                    return studio_templates.field_label(f) + " contains " + quote(ch)
                end if
            end for
        end for
        return ""
    end function

    ' Splice text in at the start of a 1-based line. `text` ends in a newline,
    ' so splitting it leaves an empty last element -- which becomes the blank
    ' line separating the new statement from the one it was inserted above.
    ' The same insertion as an EDIT for `ui.replace_text`: the window applies it
    ' as one undoable step, so Ctrl+Z takes a builder's text back out, and the
    ' redraw then finds the editor already holding the model's text (the step
    ' break's route, 2026-11-30). Positions are 1-based, columns in characters;
    ' `ui_builders` checks applying it gives exactly `_insert_at_line`'s text.
    function _insert_edit(content, line1, text)
        lines = split(content, "\n")
        n = count(lines)
        at = line1 - 1
        if at < 0 then
            at = 0
        end if
        if at < n then
            return { line: at + 1, column: 1, line2: at + 1, column2: 1, text: text + "\n" }
        end if
        last = lines[n - 1]
        return { line: n, column: len(last) + 1, line2: n, column2: len(last) + 1, text: "\n" + text }
    end function

    function _insert_at_line(content, line1, text)
        lines = split(content, "\n")
        add = split(text, "\n")
        n = count(lines)
        at = line1 - 1
        if at < 0 then
            at = 0
        end if
        if at > n then
            at = n
        end if
        out = []
        i = 0
        while i < n
            if i = at then
                for each tl in add
                    out = append(out, tl)
                end for
            end if
            out = append(out, lines[i])
            i = i + 1
        end while
        if at >= n then
            for each tl in add
                out = append(out, tl)
            end for
        end if
        return join(out, "\n")
    end function

    ' ---- the browser's context menu (STU-13) --------------------------------
    '
    ' What a right-click OFFERS is decided here, over the row model, so the menu
    ' can be asserted without a popover. The shell builds one popover holding
    ' every item there is and shows the ones this list names.
    '
    ' Nothing here is a new capability. Every action maps onto a function the
    ' toolbar already calls, so the menu is an adapter and not a second
    ' implementation -- which matters most for the two that ARM: a menu Delete
    ' that deleted outright would quietly undo the two-click rule the button
    ' obeys, on the same file.

    ' Every item the menu can hold, in the order it is built. The shell walks
    ' this to make the widgets; `context_actions` decides which of them a
    ' particular row shows.
    function context_all()
        return ["open", "open-data", "attach", "new-file-here", "new-folder-here", "rename", "delete",
                "project-file", "close-project", "remove-file"]
    end function

    ' What this row offers, or [] for a row that offers nothing. An empty list
    ' means NO MENU -- a popover with nothing in it is worse than no popover,
    ' because it reads as a control that failed.
    function context_actions(rows, index)
        if index < 0 then
            return []
        end if
        if index >= count(rows) then
            return []
        end if
        r = rows[index]
        if r.kind = "file" then
            ' A LOOSE file (one of the workspace's own, beside the roots) can
            ' be taken out of the workspace; a file inside a root cannot.
            if r.depth = 0 and r.project_id = "" then
                return ["open", "open-data", "attach", "remove-file"]
            end if
            return ["open", "open-data", "attach", "rename", "delete"]
        end if
        if r.kind = "dir" then
            ' Creating lands INSIDE the directory that was clicked, through the
            ' same `target_dir` rule the toolbar uses -- which is why the
            ' labels say "here" rather than leaving it to be guessed.
            return ["new-file-here", "new-folder-here", "rename", "delete"]
        end if
        if r.kind = "project" then
            return ["project-file", "close-project"]
        end if
        return []
    end function

    ' The wording on the item.
    function context_label(action)
        if action = "open" then
            return "Open"
        end if
        if action = "open-data" then
            return "Open as Data"
        end if
        if action = "new-file-here" then
            return "New File here"
        end if
        if action = "new-folder-here" then
            return "New Folder here"
        end if
        if action = "rename" then
            return "Rename…"
        end if
        if action = "delete" then
            return "Delete"
        end if
        if action = "project-file" then
            return "Add .gstudio.json"
        end if
        if action = "close-project" then
            return "Remove from workspace"
        end if
        if action = "remove-file" then
            return "Remove from workspace"
        end if
        if action = "attach" then
            return "Attach to Assistant"
        end if
        return action
    end function



    ' ---- the schema browser (STU-17) ---------------------------------------
    '
    ' What the database says about itself, for the connection THIS document
    ' names -- so the browser needs no picker and cannot point at somebody
    ' else's database. The connection, the credential and every refusal are the
    ' same ones a run uses, by the same names, resolved by the same functions.
    '
    ' A schema read is a BLOCKING child with a timeout (`studio_schema`'s header
    ' says why), so these are ordinary functions that return data and the whole
    ' path is testable with no window and no timer.

    ' Whether the window offers a schema at all -- `.sql` only, like Run All and
    ' the snippets, and for the same §18 reason.
    function shows_schema(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return false
        end if
        return studio_ui.is_sql(doc.path)
    end function

    ' The tables and views. Returns
    '   { ok, why, detail, source, tables }
    ' where `source` is the exact question Studio asked -- shown in the window,
    ' because a tool that tells you about your database without saying what it
    ' asked is the magic this project keeps refusing.
    function schema_tables(app)
        d = studio_ui._schema_doc(app)
        if not d.ok then
            return studio_ui._noschema(d.why, d.detail)
        end if
        ask = studio_schema.tables_ask(d.conn)
        if not ask.ok then
            return studio_ui._noschema("schema-driver", ask.why)
        end if
        r = studio_ui._schema_run(app, d, ask, [])
        if not r.ok then
            return studio_ui._noschema(r.why, r.detail)
        end if
        return { ok: true, why: "", detail: "", source: ask.text,
                 tables: studio_schema.normalise_tables(r.rows, d.conn.driver) }
    end function

    ' The columns of one table, which is the question somebody writing SQL
    ' actually has. `t` is a record `schema_tables` returned, so its qualifier
    ' came from the database rather than from a text field.
    function schema_columns(app, t)
        d = studio_ui._schema_doc(app)
        if not d.ok then
            return studio_ui._nocols(d.why, d.detail)
        end if
        ask = studio_schema.columns_ask(d.conn, t)
        if not ask.ok then
            return studio_ui._nocols("schema-driver", ask.why)
        end if
        params = studio_schema.columns_params(d.conn, t)
        r = studio_ui._schema_run(app, d, ask, params)
        if not r.ok then
            return studio_ui._nocols(r.why, r.detail)
        end if
        eng = studio_ui.sql_engine(d.conn)
        cols = studio_schema.normalise_columns(r.rows, d.conn.driver, eng)
        source = ask.text

        ' The SECOND read, for the two drivers whose column list does not say
        ' which columns are the key. Without it a PostgreSQL table showed no
        ' PK at all beside a SQLite one that did, which does not read as
        ' "Studio did not ask" -- it reads as "this table has no primary key".
        '
        ' A failure here is NOT a failure of the whole answer: the columns are
        ' already in hand and are worth having, so the key is simply left
        ' unmarked rather than throwing them away. Both questions are reported
        ' in `source`, because the window's promise is that it shows what it
        ' asked and there are two of them.
        pk = studio_schema.pk_ask(d.conn, t)
        if pk.ok then
            source = source + "\n" + pk.text
            pr = studio_ui._schema_run(app, d, pk, studio_schema.pk_params(d.conn, t))
            if pr.ok then
                cols = studio_schema.mark_pk(cols, studio_schema.pk_names(pr.rows, d.conn.driver))
            end if
        end if
        return { ok: true, why: "", detail: "", source: source, columns: cols }
    end function

    ' The document, its connection and its credential, resolved once. Every
    ' refusal here is one `sql_connection` already names, so a schema read that
    ' will not go through says exactly what a run would have said.
    function _schema_doc(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { ok: false, why: "none", detail: "" }
        end if
        if not studio_ui.is_sql(doc.path) then
            return { ok: false, why: "not-sql", detail: doc.path }
        end if
        c = studio_ui.sql_connection(app, doc)
        if not c.ok then
            return { ok: false, why: c.why, detail: c.name }
        end if
        cred = studio_ui.sql_credential(app, doc)
        if c.conn.driver = "odbc" then
            if not studio_sql.odbc_password_ok(cred.value) then
                return { ok: false, why: "bad-password", detail: c.name }
            end if
        end if
        return { ok: true, why: "", detail: "", doc: doc, name: c.name,
                 conn: c.conn, cred: cred }
    end function

    ' Ask the database, and wait for it.
    '
    ' `process.run` and not `process.start`: there is no cell to file a result
    ' against and the caller wants the answer now, so the poll loop, the
    ' durable result and Stop would all be machinery with nothing to do. The
    ' TIMEOUT is what makes that acceptable -- a database that does not answer
    ' comes back as a named refusal rather than as a window with nothing on it.
    '
    ' `process.run` RAISES on a missing executable and gBASIC cannot catch a
    ' raise, so the interpreter is LOOKED FOR first, exactly as `studio_git`
    ' looks for git. A pinned interpreter that is not there would otherwise
    ' take the window down.
    function _schema_run(app, d, ask, params)
        interp = studio_session.default_interpreter()
        pin = studio_projfile.read_spec(studio_ui.project_path_for(app, d.doc))
        if pin.interpreter != "" then
            interp = pin.interpreter
        end if
        found = studio_ui._interpreter_path(interp)
        if found = "" then
            return { ok: false, why: "no-interpreter", detail: interp, rows: [] }
        end if

        pw = studio_sql.password_expr(d.conn.driver, d.cred.value)
        text = studio_schema.ask_program(d.conn, ask, params, pw)
        dir = app.paths.home + "/scratch"
        persist.ensure_dir(dir)
        ' One path per document, overwritten: a schema read leaves nothing to
        ' keep, and `studio_session.sweep_scratch` already clears this
        ' directory at startup if Studio dies holding one.
        path = dir + "/schema-" + d.doc.id + ".bas"
        persist.write_text_atomic(path, text)

        ' The SAME env record a run builds, for the same reason: the password
        ' travels in the child's environment and appears in no file. The
        ' program on disk says `env("GBSTUDIO_DB_PASSWORD")` and not the value,
        ' which is checkable by reading it -- and `ui_schema` does.
        envr = {}
        if pin.gbasic_path != "" then
            envr.GBASIC_PATH = pin.gbasic_path
        end if
        if d.cred.value != "" then
            envr[studio_sql.password_var()] = d.cred.value
        end if
        opts = { command: found, args: [path], timeout: studio_schema.timeout_s() }
        if count(keys(envr)) > 0 then
            opts.env = envr
        end if
        r = process.run(opts)
        if r.timed_out then
            return { ok: false, why: "schema-timeout", detail: d.name, rows: [] }
        end if
        if not r.ok then
            return { ok: false, why: "schema-failed",
                     detail: studio_ui._first_line(r.stderr), rows: [] }
        end if
        dec = try_decode(trim(r.stdout))
        if not dec.ok then
            return { ok: false, why: "schema-unreadable", detail: d.name, rows: [] }
        end if
        return { ok: true, why: "", detail: "", rows: dec.value }
    end function

    ' Where the interpreter is, or "" -- without running it.
    function _interpreter_path(interp)
        if find(interp, "/") != nothing then
            ' `exists` takes a file REFERENCE, not a path string.
            ip{file} = interp
            if exists(ip) then
                return interp
            end if
            return ""
        end if
        w = process.which(interp)
        if is_string(w) then
            return w
        end if
        return ""
    end function

    function _first_line(text)
        if text = "" then
            return ""
        end if
        parts = split(text, "\n")
        return trim(parts[0])
    end function

    ' Write `select <every column> from <this table>;` into the document, at
    ' the caret -- the same placement, the same edit and the same `inserted`
    ' action a snippet uses, because it is the same act.
    '
    ' The columns are NAMED rather than `select *`, and that is the whole
    ' reason this button is worth having over typing the table name yourself:
    ' `select *` is the statement that breaks silently when somebody adds a
    ' column, and a browser that has just read the column list has no excuse
    ' for emitting it. It is also the habit worth teaching, which is the same
    ' argument the SQL builders make.
    '
    ' Identifiers go through `studio_schema._ident` and not raw: a column
    ' called `order` is a reserved word in every engine, and one with a space
    ' in it is legal and unquotable by accident.
    function insert_schema_select(app, t, columns)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        if t = nothing then
            ' `no-table-picked` and deliberately NOT the `no-table` STU-8's
            ' table offers already answer with. That one means "this run left
            ' nothing tabular behind"; this one means "the drop-down has no
            ' selection", and one word answering both would send the user to
            ' the wrong half of the window.
            return { app: app, action: "no-table-picked", detail: "" }
        end if
        if count(columns) = 0 then
            ' Rather than falling back to `select *`: the fallback is the thing
            ' this function exists not to write, and an empty column list means
            ' the read did not answer, which the user should know about.
            return { app: app, action: "no-columns", detail: studio_schema.qualified(t) }
        end if
        names = []
        for each c in columns
            names = append(names, studio_schema._ident(c.name))
        end for
        text = "select " + join(names, ", ") + "\nfrom " + studio_ui._qualified_sql(t) + ";\n"
        line1 = doc.cursor.line
        ed = studio_ui._insert_edit(doc.content, line1, text)
        app = studio.edit_document(app, doc.id,
                                   studio_ui._insert_at_line(doc.content, line1, text))
        app = studio.set_document_cursor(app, doc.id, line1, 1)
        return { app: app, action: "inserted", detail: studio_schema.qualified(t), edit: ed }
    end function

    ' The table name as it goes into the statement: each part quoted on its
    ' own, because `"public.orders"` is one identifier with a dot in it and not
    ' a qualified name.
    function _qualified_sql(t)
        if has(t, "schema") then
            if t.schema != "" then
                return studio_schema._ident(t.schema) + "." + studio_schema._ident(t.name)
            end if
        end if
        return studio_schema._ident(t.name)
    end function

    function _noschema(why, detail)
        return { ok: false, why: why, detail: detail, source: "", tables: [] }
    end function

    function _nocols(why, detail)
        return { ok: false, why: why, detail: detail, source: "", columns: [] }
    end function

    ' ---- settings (STU-18) --------------------------------------------------
    '
    ' `settings.theme` has been in the model since STU-0 and read since the
    ' style work, and until now there was no way for a user to SET it -- you
    ' had to hand-edit the settings file. Same for `restore_last_session`.
    ' These are the two the application actually reads; see `menus()` for why
    ' `recent_limit` is not offered.

    ' The three values `theme` may take. A closed set, checked rather than
    ' trusted: this is a field a user can hand-edit, and an unrecognised value
    ' must READ as "system" rather than making the editor's scheme undefined.
    ' TWO, not three, and the absence of "light" is deliberate (STU-19).
    '
    ' Studio owns exactly ONE look -- the dark sheet it ships -- and otherwise
    ' defers completely to the desktop. So "light" would have had no meaning of
    ' its own: on a light desktop it is what "follow the desktop" already does,
    ' and on a DARK desktop it would mean a light editor inside a dark window,
    ' which is the "two applications sharing a frame" complaint this whole
    ' phase exists to remove. A setting whose only distinct behaviour is a
    ' known defect is not a setting.
    '
    ' A stored `theme: "light"` therefore reads as "system", by the same guard
    ' that catches a hand-edited `"nonsense"`.
    function themes()
        return ["system", "dark"]
    end function

    ' The themes a FIGURE may be drawn in: the two above, and `print` -- light
    ' and gray only, for a book printed in black ink (`studio_style
    ' .print_palette`). Not on the Settings menu: it is Studio's look for a
    ' page, chosen by a `./studio shoot` script's `frame`. A settings file that
    ' names it is still honoured rather than read as "system", because the
    ' shot runner writes it there and a figure in the wrong theme is the
    ' plausible wrong answer.
    function figure_themes()
        return ["system", "dark", "print"]
    end function

    ' The theme in force, as the rest of Studio should see it.
    function theme_of(app)
        t = app.model.settings["theme"]
        if not is_string(t) then
            return "system"
        end if
        if not contains(studio_ui.figure_themes(), t) then
            return "system"
        end if
        return t
    end function

    ' ---- the editor's text size (STU-20) -----------------------------------
    '
    ' A MULTIPLIER, applied as `font-size: <n>em` on the editor. That keeps the
    ' property the rest of the window already has -- every size in `css()` is
    ' relative, so Studio follows whatever interface font the desktop is set to
    ' -- while letting the CODE be bigger than the chrome, which is what every
    ' editor does and what was actually asked for.
    '
    ' A closed LADDER rather than a free number: the steps are ones somebody
    ' chose, a stored value is snapped onto it, and "one step bigger" has an
    ' obvious meaning. A free number would need a range check, a rounding rule
    ' and a decision about 1.0001.
    function zoom_steps()
        return [0.8, 0.9, 1, 1.15, 1.3, 1.5, 1.75, 2]
    end function

    function default_zoom()
        return 1
    end function

    ' The zoom in force, snapped to the ladder. Guarded like `theme_of`: this
    ' is a hand-editable file, and a `"big"` or a 47 must read as something
    ' sane rather than making the editor unusable.
    function editor_zoom(app)
        return studio_ui._snap_zoom(app.model.settings["editor_zoom"])
    end function

    ' THE REST OF THE WINDOW'S TEXT (2026-12-08, Matthew: "the other fonts
    ' in the application seem a bit small"). The same ladder and the same
    ' guard as the editor's, and a multiplier on the desktop's own size for
    ' the same reason: someone who enlarged their system font keeps it.
    ' STU-20 left this to the desktop; one change there is still the way to
    ' resize every application, and this is for Studio alone.
    function window_zoom(app)
        return studio_ui._snap_zoom(app.model.settings["window_zoom"])
    end function

    function _snap_zoom(v)
        if not is_number(v) then
            return studio_ui.default_zoom()
        end if
        best = studio_ui.default_zoom()
        gap = 1000
        for each st in studio_ui.zoom_steps()
            d = st - v
            if d < 0 then
                d = 0 - d
            end if
            if d < gap then
                gap = d
                best = st
            end if
        end for
        return best
    end function

    ' As a percentage, for anything a person reads.
    function zoom_label(z)
        return string(round(z * 100)) + "%"
    end function

    function _set_zoom(app, value)
        st = app.model.settings
        st.editor_zoom = value
        app.model.settings = st
        return app
    end function

    ' One step along the ladder. `delta` is +1 or -1. At either end it says so
    ' rather than reporting a change that did not happen -- the same reason
    ' pressing the theme already in force answers `theme-same`.
    '
    ' `delta` and not `step`: `step` is a RESERVED WORD (it belongs to `for`),
    ' and a parameter named one is a parse error in a library, so nothing that
    ' loads it can run. Third this phase after `program` and `on`.
    function zoom_by(app, delta)
        now = studio_ui.editor_zoom(app)
        steps = studio_ui.zoom_steps()
        at = 0 - 1
        i = 0
        for each s in steps
            if s = now then
                at = i
            end if
            i = i + 1
        end for
        want = at + delta
        if want < 0 then
            return { app: app, action: "zoom-end", detail: studio_ui.zoom_label(now) }
        end if
        if want >= count(steps) then
            return { app: app, action: "zoom-end", detail: studio_ui.zoom_label(now) }
        end if
        app = studio_ui._set_zoom(app, steps[want])
        return { app: app, action: "zoom-set", detail: studio_ui.zoom_label(steps[want]) }
    end function

    ' The window's text: the same steps, its own setting and its own words.
    function window_zoom_by(app, delta)
        now = studio_ui.window_zoom(app)
        steps = studio_ui.zoom_steps()
        at = 0 - 1
        i = 0
        for each s in steps
            if s = now then
                at = i
            end if
            i = i + 1
        end for
        want = at + delta
        if want < 0 or want >= count(steps) then
            return { app: app, action: "wzoom-end", detail: studio_ui.zoom_label(now) }
        end if
        app = studio_ui._set_window_zoom(app, steps[want])
        return { app: app, action: studio_ui._wzoom_action(app), detail: studio_ui.zoom_label(steps[want]) }
    end function

    function window_zoom_reset(app)
        if studio_ui.window_zoom(app) = studio_ui.default_zoom() then
            return { app: app, action: "wzoom-same",
                     detail: studio_ui.zoom_label(studio_ui.default_zoom()) }
        end if
        app = studio_ui._set_window_zoom(app, studio_ui.default_zoom())
        return { app: app, action: studio_ui._wzoom_action(app),
                 detail: studio_ui.zoom_label(studio_ui.default_zoom()) }
    end function

    ' Under Follow the desktop Studio sets no theme, and the window's text
    ' size travels in the theme (gBASIC's `font_size`), so the setting is
    ' kept and the desktop decides until Dark is chosen -- and the notice
    ' says so rather than reporting a change nobody can see.
    function _wzoom_action(app)
        if studio_ui.theme_of(app) = "system" then
            return "wzoom-desktop"
        end if
        return "wzoom-set"
    end function

    function _set_window_zoom(app, value)
        st = app.model.settings
        st.window_zoom = value
        app.model.settings = st
        return app
    end function

    function zoom_reset(app)
        if studio_ui.editor_zoom(app) = studio_ui.default_zoom() then
            return { app: app, action: "zoom-same",
                     detail: studio_ui.zoom_label(studio_ui.default_zoom()) }
        end if
        app = studio_ui._set_zoom(app, studio_ui.default_zoom())
        return { app: app, action: "zoom-set",
                 detail: studio_ui.zoom_label(studio_ui.default_zoom()) }
    end function

    function restores_session(app)
        v = app.model.settings["restore_last_session"]
        if is_unknown(v) then
            return true
        end if
        if not is_boolean(v) then
            return true
        end if
        return v
    end function

    ' Choose a theme. Takes effect IMMEDIATELY -- the shell re-applies the
    ' editor scheme to every open page on the next redraw -- and is written
    ' with the rest of the settings when Studio exits.
    function set_theme(app, value)
        if not contains(studio_ui.themes(), value) then
            return { app: app, action: "bad-theme", detail: value }
        end if
        if studio_ui.theme_of(app) = value then
            ' Said rather than done silently. Pressing the item that is already
            ' filled in is not a failure and not a change, and a status line
            ' that goes on saying "theme: dark" after every press would be
            ' reporting work that did not happen.
            return { app: app, action: "theme-same", detail: value }
        end if
        st = app.model.settings
        st.theme = value
        app.model.settings = st
        return { app: app, action: "theme-set", detail: value }
    end function

    ' Whether the editors draw spaces, tabs and line ends. Guarded like
    ' `restores_session`: a hand-edited file may hold anything here.
    function shows_whitespace(app)
        v = app.model.settings["show_whitespace"]
        if is_unknown(v) then
            return false
        end if
        if not is_boolean(v) then
            return false
        end if
        return v
    end function

    ' Show or hide them. Takes effect at once, in every open editor.
    function toggle_whitespace(app)
        st = app.model.settings
        now = not studio_ui.shows_whitespace(app)
        st.show_whitespace = now
        app.model.settings = st
        if now then
            return { app: app, action: "whitespace-on", detail: "" }
        end if
        return { app: app, action: "whitespace-off", detail: "" }
    end function

    ' Whether AI sessions may connect to this window (`./studio bridge`).
    ' Guarded like the others; anything but `true` is off.
    function ai_connect(app)
        v = app.model.settings["ai_connect"]
        if is_unknown(v) then
            return false
        end if
        if not is_boolean(v) then
            return false
        end if
        return v
    end function

    ' The status bar's word on connected AI sessions: each one's workspace,
    ' from `app.ai_sessions` (names, kept there by the window).
    ' One connected AI session as a row of Connected AI Sessions…: the
    ' workspace it works in, the program (from its MCP hello), and whether
    ' it is this window's own Assistant. `s` is plain data: { ws_name,
    ' client, own }.
    function ai_session_label(s)
        who = default(s["client"], "")
        if who = "" then
            who = "an AI session"
        end if
        t = s.ws_name + " -- " + who
        if s.own then
            t = t + " (this window's Assistant)"
        end if
        return t
    end function

    function ai_status_text(app)
        names = default(app["ai_sessions"], [])
        if count(names) = 0 then
            return ""
        end if
        return "AI: " + join(names, ", ")
    end function

    ' Which backend answers in the Assistant tab. Guarded: anything but the
    ' two known names is the provider.
    function assistant_backend(app)
        v = app.model.settings["assistant_backend"]
        if is_string(v) then
            if v = "claude-code" or v = "codex" then
                return v
            end if
        end if
        return "provider"
    end function

    function set_assistant_backend(app, b)
        if studio_ui.assistant_backend(app) = b then
            return { app: app, action: "backend-same", detail: b }
        end if
        st = app.model.settings
        st.assistant_backend = b
        app.model.settings = st
        return { app: app, action: "backend-set", detail: b }
    end function

    ' Whether the Assistant tab's own CLI agent gets Studio's tools. Always,
    ' in the window: it is Studio's own, and comes in with the window's key
    ' (`app.bridge_key`), so Let AI Sessions Connect -- which is about OTHER
    ' AI sessions -- does not gate it (Matthew, 2026-12-08: his agent had no
    ' tools at all with that off). With no window (no key), that setting.
    function assistant_tools(app)
        if default(app["bridge_key"], "") != "" then
            return true
        end if
        return studio_ui.ai_connect(app)
    end function

    ' Whether a connected AI session may add to its own workspace. Guarded:
    ' anything but `true` is off.
    function ai_change(app)
        v = app.model.settings["ai_change_workspace"]
        if is_unknown(v) then
            return false
        end if
        if not is_boolean(v) then
            return false
        end if
        return v
    end function

    function toggle_ai_change(app)
        st = app.model.settings
        now = not studio_ui.ai_change(app)
        st.ai_change_workspace = now
        app.model.settings = st
        if now then
            return { app: app, action: "ai-change-on", detail: "" }
        end if
        return { app: app, action: "ai-change-off", detail: "" }
    end function

    ' WHAT AN AI SESSION MAY DO TO ITS WORKSPACE (Matthew, 2026-12-07: "an
    ' agent lives within a given workspace. That is the arena for one agent
    ' session"). `app` has the session's workspace in front; the answer's
    ' app is that, changed. `new_project` is New Project's own plan, always
    ' into THIS workspace -- an agent never makes another; `add_folder`
    ' is Add Folder…. Refusals are the window's own, by name. Answers
    ' { app, ok, action, detail, text } -- `text` the reply to the session.
    function agent_act(app, name, a, home)
        ws_name = app.model.workspace.name
        if name = "new_project" then
            o = studio_ui.default_options(app, home)
            o.name = trim(default(a["name"], ""))
            loc = default(a["location"], "")
            if is_string(loc) and trim(loc) != "" then
                o.location = trim(loc)
            end if
            o.readme = default(a["readme"], false) = true
            o.git = default(a["git"], false) = true
            o.place = studio_ui.place_this()
            r = studio_ui.create_project(app, o)
            if r.action != "project-created" then
                return { app: app, ok: false, action: r.action, detail: r.detail,
                         text: studio_ui.action_notice(r.action, r.detail) }
            end if
            p = studio_model.last_project(r.app.model.workspace)
            return { app: r.app, ok: true, action: "ai-project-created",
                     detail: r.detail + " in " + ws_name,
                     text: json_encode({ created: p.name, path: p.path, workspace: ws_name, files: r.detail }) }
        end if
        if name = "propose_workflow" then
            c = studio_workflow.create(app, app.model.workspace.id, studio_ui.workflow_pack(),
                                       studio_ui._str(a["title"]), studio_ui._str(a["objective"]), "agent")
            if not c.ok then
                return { app: app, ok: false, action: "workflow-refused", detail: c.why, text: c.why }
            end if
            app = c.app
            t = studio_ui._wf_tab(app)
            if not t.open then
                app = studio_ui._set_wf_tab(app, { open: true, front: false, shown: c.id })
            end if
            return { app: app, ok: true, action: "ai-workflow-created",
                     detail: trim(studio_ui._str(a["title"])) + " in " + ws_name,
                     text: json_encode({ created: c.id, title: trim(studio_ui._str(a["title"])), workspace: ws_name,
                                         next: "call workflow to read its first phase, and begin" }) }
        end if
        if name = "add_folder" then
            path = default(a["path"], "")
            if not is_string(path) then
                path = ""
            end if
            r = studio_ui.adopt_folder(app, path)
            if r.action = "adopted" then
                full = studio_docs._canonical(studio_ui.expand_path(trim(path), studio_ui.home_dir(), studio_ui.launch_dir()))
                return { app: r.app, ok: true, action: "ai-folder-added",
                         detail: studio_ui._leaf(full) + " to " + ws_name,
                         text: json_encode({ added: full, workspace: ws_name }) }
            end if
            if r.action = "activated" then
                return { app: app, ok: true, action: "none", detail: "",
                         text: json_encode({ already_in: ws_name, folder: path }) }
            end if
            return { app: app, ok: false, action: r.action, detail: r.detail,
                     text: studio_ui.action_notice(r.action, r.detail) }
        end if
        return { app: app, ok: false, action: "none", detail: "", text: "no such tool: " + name }
    end function

    ' WHAT THE PERSON IS ASKED when an AI session wants to change its
    ' workspace and Let AI Change the Workspace is off: the act in their
    ' words, from the call's own arguments. `app` has the session's
    ' workspace in front.
    function agent_ask_text(app, name, a, home)
        ws_name = app.model.workspace.name
        if name = "new_project" then
            loc = default(a["location"], "")
            if not is_string(loc) or trim(loc) = "" then
                loc = studio_ui.projects_dir(app)
            end if
            return "An AI session in workspace \"" + ws_name + "\" wants to make a new project, \"" + trim(string(default(a["name"], ""))) + "\", in " + studio_ui.tilde_path(trim(loc), home) + ", and add it to that workspace."
        end if
        if name = "propose_workflow" then
            t = "An AI session in workspace \"" + ws_name + "\" proposes an Application Development workflow, \"" + trim(studio_ui._str(a["title"])) + "\""
            o = trim(studio_ui._str(a["objective"]))
            if o != "" then
                t = t + ": " + o
            end if
            return t + ". It would start in Discovery, and every gate waits for you."
        end if
        path = default(a["path"], "")
        if not is_string(path) then
            path = ""
        end if
        return "An AI session in workspace \"" + ws_name + "\" wants to add the folder " + studio_ui.tilde_path(trim(path), home) + " to that workspace."
    end function

    ' The person's answer: "once", "always" (Let AI Change the Workspace
    ' turned on, and this one allowed) or "no". Answers { app, allow }.
    function agent_answer(app, answer)
        if answer = "always" then
            if not studio_ui.ai_change(app) then
                app = studio_ui.toggle_ai_change(app).app
            end if
            return { app: app, allow: true }
        end if
        return { app: app, allow: answer = "once" }
    end function

    function toggle_ai_connect(app)
        st = app.model.settings
        now = not studio_ui.ai_connect(app)
        st.ai_connect = now
        app.model.settings = st
        if now then
            return { app: app, action: "ai-connect-on", detail: "" }
        end if
        return { app: app, action: "ai-connect-off", detail: "" }
    end function

    ' Toggle whether the last session reopens. Read by `studio.startup`, so it
    ' takes effect on the NEXT launch and the notice says so -- a setting whose
    ' effect is invisible until tomorrow is one a user will otherwise press
    ' twice wondering whether it worked.
    function toggle_restore(app)
        st = app.model.settings
        now = not studio_ui.restores_session(app)
        st.restore_last_session = now
        app.model.settings = st
        if now then
            return { app: app, action: "restore-on", detail: "" }
        end if
        return { app: app, action: "restore-off", detail: "" }
    end function

    ' ---- the header menus (STU-16) ------------------------------------------
    '
    ' The toolbar was TEN buttons in one row, and the complaint about it was that
    ' they were "not intuitive or well placed". Both halves were true, and they
    ' were the same fault: the row mixed three different SCOPES with nothing
    ' saying so. `New Project` and `Open Folder` act on the workspace; `New File`,
    ' `New Folder`, `Rename`, `Delete` and `Project File` act on whatever is
    ' selected in the browser; `Save`, `Refresh` and `Close` act on the active
    ' document. Ten identical grey rectangles cannot say which -- so `Delete`
    ' read as "delete what?", `Close` read as though it closed the project, and
    ' `Refresh` read as though it redrew the window.
    '
    ' A menu ITEM can say it, because it is a row of text and not a rectangle
    ' with a width budget. That is the whole redesign: the same functions, the
    ' same refusals, the same arming -- moved into two menus whose names give
    ' them a scope, and worded to name what they act on.
    '
    ' `Refresh` is the proof that this was worth doing. Writing the sentence
    ' under it, I wrote "re-read the active document, discarding unsaved
    ' changes" -- and then read `studio.checkpoint_documents`, which does
    ' something else entirely: it checks EVERY open document against disk,
    ' re-reads the ones that are clean, flags the ones you have edited as
    ' CONFLICTS, and discards nothing. A one-word button had been on that
    ' toolbar since STU-2B and was misread, in the dangerous direction, by
    ' somebody who had the source open. So it is `Reload Changed Files` now, and
    ' the sentence says which files and what happens to yours.
    '
    ' NOTHING IS DISABLED. The obvious move is to grey out `Delete Selected`
    ' when nothing is selected, and this codebase has already decided against it
    ' twice: a greyed control says no more than a dead one does, and every
    ' action here already refuses BY NAME into the status line. `Delete` with no
    ' selection says "select a file first", which is the sentence a grey button
    ' would have left the user to guess.
    '
    ' Save is the one verb that stays a BUTTON, and it is not in a menu as well.
    ' It is pressed constantly, it is the only header control with a state of its
    ' own (the conflict arm), and a second route to it would be a second widget
    ' for teaching and the smoke modes to tell apart.

    ' The menus, in the order they are built: an id (for the shell's records), a
    ' label, and the items. A "-" is a separator, which is how the File menu says
    ' that making a file, renaming the selected one and closing the open one are
    ' three different subjects.
    '
    ' A CLOSED VOCABULARY, like `context_all` and `studio_history.kinds`. The
    ' shell builds exactly what this names; an item nothing connects is a menu
    ' entry that reads as broken, and an action with no item is a verb with no
    ' way in.
    ' THE PARTS WHERE SHIFT+ENTER IS A LINE BREAK, of those the window holds
    ' now: boxes for writing, where a chat's or an editor's habit is a new
    ' line. Everywhere else in the window it is Run Section and Go to the
    ' Next. The key is the window's shortcut (it wins over an editor's own
    ' use), so the handler asks which of these has the keyboard and types
    ' the line break itself. A press of the menu item while one has focus
    ' reads the same way -- the cost of one shortcut for two meanings.
    function line_break_parts(app)
        out = ["ov_editor"]
        if studio_ui.assistant_open(app) then
            out = append(out, "asst_input")
        end if
        if studio_ui.workflow_open(app) then
            out = append(out, "wf_comment")
        end if
        return out
    end function

    function menus()
        out = []
        ' ONE UNIT IN THE WINDOW: the workspace (Matthew, 2026-12-07: a
        ' project and a workspace "should be clear and intuitive"). New
        ' Project makes a folder AND, usually, a workspace for it. What goes
        ' INTO the workspace is here too (2026-12-08: Matthew looked for "add
        ' project" under Workspace, and it was File's Add Folder…).
        out = append(out, { id: "workspace", label: "Workspace",
                            items: ["new-project", "open-folder", "close-project", "-",
                                    "new-workspace", "rename-workspace", "switch-workspace", "remove-workspace", "-",
                                    "open-samples", "kept-drafts"] })
        ' VIEW: every pane's × only HIDES it, and this is how it comes back
        ' (Matthew, 2026-12-07: "it just disappears the pane").
        out = append(out, { id: "view", label: "View",
                            items: ["show-files", "show-console", "show-search", "-",
                                    "show-section", "show-branches", "show-git"] })
        ' FILE opens: Open File… is where a person looks for it (Matthew,
        ' 2026-12-07).
        out = append(out, { id: "file", label: "File",
                            items: ["add-file", "-",
                                    "new-file", "new-folder", "open-data", "-",
                                    "rename", "delete", "-",
                                    "project-file", "-",
                                    "reload", "close-tab", "-",
                                    "export-md", "export-measured"] })
        ' Notepad++'s Search menu: Find and Replace open the one window (Ctrl+H
        ' with the caret in "Replace with"), F3 and Shift+F3 search again with
        ' the last options and no window at all.
        out = append(out, { id: "search", label: "Search",
                            items: ["find", "replace", "find-in-files", "-",
                                    "find-next", "find-prev", "-", "clear-marks"] })
        ' RUN, which the strip's buttons do too -- a menu is where their KEYS
        ' live (a QAction carries a shortcut; a button does not), and where
        ' Live and Restart Session have words beside them.
        out = append(out, { id: "run", label: "Run",
                            items: ["run-section", "run-advance", "run-all", "-",
                                    "stop", "force-stop", "-",
                                    "live", "restart-live"] })
        ' THE ASSISTANT, a centre tab with one conversation per workspace.
        out = append(out, { id: "assistant", label: "Assistant",
                            items: ["open-assistant", "close-assistant", "-",
                                    "backend-provider", "backend-claude", "backend-codex", "-",
                                    "attach-active", "attach-result", "attach-pick", "-",
                                    "clear-attachments", "-",
                                    "show-sent", "run-limit", "-",
                                    "access-read", "access-edit", "access-run", "access-network"] })
        ' WORKFLOWS (docs/workflow_engine.md): longer work in phases, with
        ' records and gates you decide, carried on by the Assistant.
        out = append(out, { id: "workflow", label: "Workflow",
                            items: ["new-workflow", "open-workflow", "close-workflow"] })
        out = append(out, { id: "lesson", label: "Lesson",
                            items: ["check-lesson", "export-student"] })
        ' STU-18. Only what the application actually READS is here.
        ' `settings.recent_limit` is deliberately absent: `touch_recent` has one
        ' call site, in the canned-workspace demo, with a literal 10 -- so
        ' `session.recent` is never maintained by the running app and that
        ' setting gates nothing. A control for it would be a dead button with a
        ' number in it, which is worse than no control.
        out = append(out, { id: "settings", label: "Settings",
                            items: ["theme-system", "theme-dark", "-",
                                    "text-bigger", "text-smaller", "text-reset", "-",
                                    "ui-bigger", "ui-smaller", "ui-reset", "-",
                                    "show-whitespace", "show-inline", "show-prose", "-",
                                    "ai-connect", "ai-change", "ai-sessions", "-",
                                    "projects-dir", "restore-session"] })
        ' HELP: for now only who this is (2026-12-08).
        out = append(out, { id: "help", label: "Help", items: ["about"] })
        return out
    end function

    ' Every action any menu holds, separators dropped. The shell walks this to
    ' connect them and the tests walk it to assert that each one has a label and
    ' a home.
    function menu_all()
        out = []
        for each m in studio_ui.menus()
            for each a in m.items
                if a != "-" then
                    out = append(out, a)
                end if
            end for
        end for
        return out
    end function

    ' The wording. Every item that acts on the browser SELECTION says
    ' "Selected", and every item that acts on the open document says which --
    ' because that is the whole of what the buttons could not say.
    '
    ' ONE item ends in `…`, and it is the only one that asks for anything: New
    ' Project opens a window. Open Folder and Rename Selected read the header
    ' field and act, so an ellipsis on them would promise a prompt that never
    ' comes. The browser's context menu spells its own Rename `Rename…` and is
    ' right to -- that one FILLS the field and focuses it instead of renaming,
    ' which is a different verb wearing the same word.
    function menu_label(action)
        if action = "new-project" then
            return "New Project…"
        end if
        if action = "open-folder" then
            return "Add Existing Project or Folder…"
        end if
        if action = "add-file" then
            return "Open File…"
        end if
        if action = "new-workspace" then
            return "New Workspace…"
        end if
        if action = "show-files" then
            return "Files"
        end if
        if action = "show-console" then
            return "Console"
        end if
        if action = "show-search" then
            return "Search Results"
        end if
        if action = "show-section" then
            return "Section"
        end if
        if action = "show-branches" then
            return "Branches"
        end if
        if action = "show-git" then
            return "Git"
        end if
        if action = "open-assistant" then
            return "Open Assistant"
        end if
        if action = "new-workflow" then
            return "New Workflow…"
        end if
        if action = "open-workflow" then
            return "Show Workflow"
        end if
        if action = "close-workflow" then
            return "Close Workflow Tab"
        end if
        if action = "backend-provider" then
            return "Answer with an API Provider"
        end if
        if action = "backend-claude" then
            return "Answer with Claude Code"
        end if
        if action = "backend-codex" then
            return "Answer with Codex"
        end if
        if action = "access-read" then
            return "AI Access: Read Only"
        end if
        if action = "access-edit" then
            return "AI Access: Edit Files"
        end if
        if action = "access-run" then
            return "AI Access: Edit and Run"
        end if
        if action = "access-network" then
            return "AI Access: Also the Network"
        end if
        if action = "close-assistant" then
            return "Close Assistant Tab"
        end if
        if action = "attach-active" then
            return "Attach Active File"
        end if
        if action = "attach-result" then
            return "Attach This Section's Result"
        end if
        if action = "attach-pick" then
            return "Attach File…"
        end if
        if action = "clear-attachments" then
            return "Clear Attachments"
        end if
        if action = "show-sent" then
            return "Show What Was Sent…"
        end if
        if action = "run-limit" then
            return "Time Limit for a Run…"
        end if
        if action = "rename-workspace" then
            return "Rename Workspace…"
        end if
        if action = "switch-workspace" then
            return "Switch Workspace…"
        end if
        if action = "remove-workspace" then
            return "Remove Workspace"
        end if
        if action = "kept-drafts" then
            return "Show Kept Drafts"
        end if
        if action = "open-samples" then
            return "Open Samples"
        end if
        if action = "about" then
            return "About gBASIC Studio"
        end if
        if action = "project-file" then
            return "Add .gstudio.json to Folder"
        end if
        if action = "close-project" then
            return "Remove Folder from Workspace"
        end if
        if action = "projects-dir" then
            return "Default Project Folder…"
        end if
        if action = "new-file" then
            return "New File"
        end if
        if action = "new-folder" then
            return "New Folder"
        end if
        if action = "rename" then
            return "Rename Selected"
        end if
        if action = "delete" then
            return "Delete Selected"
        end if
        if action = "reload" then
            return "Reload Changed Files"
        end if
        if action = "close-tab" then
            return "Close Tab"
        end if
        if action = "open-data" then
            return "Open Data File…"
        end if
        if action = "find" then
            return "Find…"
        end if
        if action = "run-section" then
            return "Run Section"
        end if
        if action = "run-advance" then
            return "Run Section and Go to the Next"
        end if
        if action = "run-all" then
            return "Run All"
        end if
        if action = "stop" then
            return "Stop"
        end if
        if action = "force-stop" then
            return "Force Stop"
        end if
        if action = "live" then
            return "Live"
        end if
        if action = "restart-live" then
            return "Restart Session"
        end if
        if action = "replace" then
            return "Replace…"
        end if
        if action = "find-in-files" then
            return "Find in Files…"
        end if
        if action = "find-next" then
            return "Find Next"
        end if
        if action = "find-prev" then
            return "Find Previous"
        end if
        if action = "clear-marks" then
            return "Clear Marks"
        end if
        if action = "theme-system" then
            return "Follow the desktop"
        end if
        if action = "theme-dark" then
            return "Dark"
        end if
        if action = "restore-session" then
            return "Reopen last session on start"
        end if
        if action = "show-whitespace" then
            return "Show invisible characters"
        end if
        if action = "show-inline" then
            return "Show results under sections"
        end if
        if action = "show-prose" then
            return "Show documentation comments as prose"
        end if
        if action = "ai-connect" then
            return "Let AI Sessions Connect"
        end if
        if action = "ai-sessions" then
            return "Connected AI Sessions…"
        end if
        if action = "ai-change" then
            return "Let AI Change the Workspace"
        end if
        if action = "export-md" then
            return "Export as Markdown"
        end if
        if action = "export-measured" then
            return "Export as Measured Program"
        end if
        if action = "check-lesson" then
            return "Check Lesson"
        end if
        if action = "export-student" then
            return "Export Student Edition"
        end if
        if action = "text-bigger" then
            return "Bigger editor text"
        end if
        if action = "text-smaller" then
            return "Smaller editor text"
        end if
        if action = "text-reset" then
            return "Reset editor text size"
        end if
        if action = "ui-bigger" then
            return "Bigger window text"
        end if
        if action = "ui-smaller" then
            return "Smaller window text"
        end if
        if action = "ui-reset" then
            return "Reset window text size"
        end if
        return action
    end function

    ' ---- which of a set of items is the one in force (STU-18) ---------------

    ' The glyph in front of a settings item: filled for the one in force,
    ' hollow for the alternatives, and EMPTY for an item that has no state.
    '
    ' The same two shapes the browser uses for the active project, on purpose.
    ' A menu of plain buttons cannot draw a radio button -- a Gtk.PopoverMenu
    ' could, and is built from a GMenuModel the bridge cannot reach -- so the
    ' state goes in the label, and a vocabulary the window already uses for
    ' "this is the one" beats inventing a second.
    function menu_mark(app, action)
        ok = studio_ui.menu_checkable(action)
        if not ok then
            return ""
        end if
        return studio_ui._mark(studio_ui.menu_checked(app, action))
    end function

    ' WHICH ITEMS HAVE A STATE, and WHAT that state is -- two questions, two
    ' functions, one decision each. `menu_mark` is now derived from them rather
    ' than deciding both itself, because the Qt shell needs the BOOLEAN: a
    ' QAction is `checkable:` and the toolkit draws its own radio mark, so the
    ' ●/○ glyphs are a GTK rendering of this answer and not the answer. Keeping
    ' one source is the `row_label` rule -- two renderings of one fact is how
    ' they drift.
    function menu_checkable(action)
        if action = "theme-system" then
            return true
        end if
        if action = "theme-dark" then
            return true
        end if
        if action = "restore-session" then
            return true
        end if
        if action = "show-whitespace" then
            return true
        end if
        if action = "show-inline" then
            return true
        end if
        if action = "show-prose" then
            return true
        end if
        if action = "live" then
            return true
        end if
        if action = "ai-connect" or action = "ai-change" then
            return true
        end if
        if action = "backend-provider" or action = "backend-claude" or action = "backend-codex" then
            return true
        end if
        if starts_with(action, "access-") then
            return true
        end if
        return false
    end function

    function menu_checked(app, action)
        th = studio_ui.theme_of(app)
        if action = "theme-system" then
            return th = "system"
        end if
        if action = "theme-dark" then
            return th = "dark"
        end if
        if action = "restore-session" then
            return studio_ui.restores_session(app)
        end if
        if action = "show-whitespace" then
            return studio_ui.shows_whitespace(app)
        end if
        if action = "show-inline" then
            return studio_ui.shows_inline(app)
        end if
        if action = "show-prose" then
            return studio_ui.shows_prose(app)
        end if
        if action = "live" then
            return studio_ui.live_now(app)
        end if
        if action = "ai-connect" then
            return studio_ui.ai_connect(app)
        end if
        if action = "ai-change" then
            return studio_ui.ai_change(app)
        end if
        if action = "backend-provider" then
            return studio_ui.assistant_backend(app) = "provider"
        end if
        if action = "backend-claude" then
            return studio_ui.assistant_backend(app) = "claude-code"
        end if
        if action = "backend-codex" then
            return studio_ui.assistant_backend(app) = "codex"
        end if
        if starts_with(action, "access-") then
            return ("access-" + studio_ui.ai_access(app)) = action
        end if
        return false
    end function

    ' `chosen`, not `on`: `on` is a RESERVED WORD and a parameter named one is
    ' a parse error in a library, so nothing that loads it can run. CLAUDE.md
    ' records it (it is why the New Project checkbox helper takes `ticked`) and
    ' I walked into it anyway -- second reserved word this phase, after
    ' `program`.
    function _mark(chosen)
        if chosen then
            return studio_ui.glyph_active()
        end if
        return studio_ui.glyph_inactive()
    end function

    ' The label as the menu shows it: the mark, a space, then the wording. One
    ' function, because the goldens address these items by the whole string and
    ' two renderings of one thing is the mistake `row_label` exists to prevent.
    function menu_text(app, action)
        m = studio_ui.menu_mark(app, action)
        if m = "" then
            return studio_ui.menu_label(action)
        end if
        return m + " " + studio_ui.menu_label(action)
    end function

    ' The sentence under the label. A menu item has room for one and a toolbar
    ' button did not, which is where the three that read as something else get
    ' corrected: Reload is about the FILE and not the window, Close Tab is about
    ' the tab and not the project, and the two that take a name say where it
    ' comes from.
    function menu_hint(action)
        if action = "new-project" then
            return "Make a new project folder -- name it, choose where it goes on disk, pick what to create -- and open it in a workspace of its own, or in this one."
        end if
        if action = "open-folder" then
            return "Choose a folder to add to this workspace: a project you already have, or any folder you want beside your work. The chooser starts at a path typed in the name field, if there is one."
        end if
        if action = "add-file" then
            return "Choose a file and open it in a tab. A file outside this workspace's folders is added beside them in the Files pane, so it is there to come back to."
        end if
        if action = "backend-provider" then
            return "The Assistant asks an API provider (a key in Studio's secret store or the environment), one request at a time."
        end if
        if action = "backend-codex" then
            return "The Assistant is the Codex CLI, on your own sign-in: one conversation per workspace, kept by Codex apart from Claude Code's, resumed after a relaunch, in the folder it started in. Studio's tools always reach it; what it may do in the workspace's folders is set by Assistant > AI Access."
        end if
        if action = "backend-claude" then
            return "The Assistant is the Claude Code CLI, on your own sign-in: one conversation per workspace, kept by the CLI and resumed after a relaunch, in the folder it started in. Studio's tools always reach it; what it may do in the workspace's folders is set by Assistant > AI Access."
        end if
        if action = "new-workflow" then
            return "Start an Application Development workflow in this workspace: Discovery, then a Scarecrow (a rough working prototype), then Evaluation. You are asked for its name; the Assistant does the work of each phase, keeps its records, and every gate waits for your decision."
        end if
        if action = "open-workflow" then
            return "Show this workspace's Workflow tab: the phase, its gate, the records so far, and what waits for your decision."
        end if
        if action = "close-workflow" then
            return "Close the Workflow tab. The workflow is kept, and Show Workflow brings it back."
        end if
        if action = "open-assistant" then
            return "Open this workspace's Assistant: one conversation that continues across sessions. A reply may take a while; you can go on working, and switch workspaces."
        end if
        if action = "close-assistant" then
            return "Close the Assistant tab. The conversation is kept, and a reply still coming lands in it."
        end if
        if action = "attach-active" then
            return "Add the active file to your next Assistant message -- its text as it is in the editor, unsaved changes included -- and show it in the composer."
        end if
        if action = "attach-result" then
            return "Add the result shown under the section at the caret -- its output and its tables -- to your next Assistant message."
        end if
        if action = "attach-pick" then
            return "Choose any file, from this workspace or not, to add to your next Assistant message."
        end if
        if action = "clear-attachments" then
            return "Take every attachment off the next message."
        end if
        if action = "show-sent" then
            return "See exactly what Studio sent with each of this workspace's messages -- to which program, how large, what was cut to fit, and what Studio cannot see."
        end if
        if action = "access-read" then
            return "Claude Code or Codex may read this workspace's folders and answer, but not change a file or run a command. Studio's own tools still work. A workflow phase can hold the access lower than this, never higher."
        end if
        if action = "access-edit" then
            return "Claude Code or Codex may also change files in this workspace's folders, and run no commands (Codex reads files with commands, so it still runs them, kept by its sandbox in those folders and off the network)."
        end if
        if action = "access-run" then
            return "Claude Code or Codex may also run programs and commands in this workspace's folders, but not use the network (Codex's sandbox keeps a command off it; for Claude Code only its web tools are off). The default."
        end if
        if action = "access-network" then
            return "Claude Code or Codex may also reach the network: web fetches, installs, git push, and your own MCP servers and connectors. Lowering the access while it works stops the run."
        end if
        if action = "run-limit" then
            return "How long one Assistant request in this workspace may run before Studio stops it. An agent like Claude Code or Codex takes as many steps as it likes within one request; this is the bound."
        end if
        if action = "new-workspace" then
            return "Start an empty workspace -- you are asked for its name -- and switch to it. The one you leave keeps its folders, its tabs and your place in each file. The + beside the workspace list does the same."
        end if
        if action = "rename-workspace" then
            return "Give this workspace another name; you are asked for it."
        end if
        if contains(["show-files", "show-console", "show-search", "show-section", "show-branches", "show-git"], action) then
            return "Show this pane and bring it to the front -- how a pane closed with its × comes back."
        end if
        if action = "switch-workspace" then
            return "Open the workspace list at the top of the Files pane: the arrow keys move through it and Return switches."
        end if
        if action = "remove-workspace" then
            return "Take this workspace out of Studio. Its folders and files are untouched, and unsaved edits only it had open are kept as drafts. Press it twice: the first press arms it."
        end if
        if action = "kept-drafts" then
            return "Add the folder holding unsaved edits kept from removed workspaces to this workspace, so you can open them."
        end if
        if action = "about" then
            return "Which Studio this is, the gBASIC it runs on, and its licence."
        end if
        if action = "open-samples" then
            return "Open a project of small sample programs, each saying what to try. Your own copy, made the first time, so edit them freely."
        end if
        if action = "project-file" then
            return "Write a .gstudio.json in the folder holding the current selection: a stable id so its saved state survives the folder moving, plus a place to list what the browser should hide, its databases, and which gBASIC it runs under. Studio never creates this on its own."
        end if
        if action = "projects-dir" then
            return "Choose the folder New Project starts in. ~/projects until you choose another."
        end if
        if action = "close-project" then
            return "Take the folder holding the current selection out of this workspace, and close its tabs here. The folder is untouched and Add Existing Project or Folder puts it back."
        end if
        if action = "new-file" then
            return "Create a file named by the header field — in the selected folder, the folder holding the selected file, or the project root."
        end if
        if action = "new-folder" then
            return "Create a folder named by the header field — in the selected folder, the folder holding the selected file, or the project root."
        end if
        if action = "rename" then
            return "Rename the selected file or folder to what the header field says."
        end if
        if action = "delete" then
            return "Delete the selected file or folder from disk. Press it twice: the first press arms it."
        end if
        if action = "reload" then
            return "Check every open document against the file on disk: re-read the ones you have not edited, and flag the ones you have as conflicts. Nothing you typed is discarded."
        end if
        if action = "close-tab" then
            return "Close the active document's tab. Unsaved text is discarded, so press it twice — the first press arms it."
        end if
        if action = "open-data" then
            return "Open a large delimited data file in the data view: read a window at a time, its rows that will not parse listed, and editable line by line."
        end if
        if action = "run-section" then
            return "Run the section the caret is in -- by replay, everything above it first, or alone when the file is Live."
        end if
        if action = "run-advance" then
            return "Run the section the caret is in, and put the caret at the start of the next one, as a notebook's Shift+Enter does."
        end if
        if action = "run-all" then
            return "Run every statement of a .sql file, in order, on one connection."
        end if
        if action = "stop" then
            return "Ask the running section to stop (Esc); Esc again while it is stopping forces it. A live session keeps its variables until it is forced."
        end if
        if action = "force-stop" then
            return "Stop it without asking. A live session ends, and its variables with it."
        end if
        if action = "live" then
            return "Run this file's sections alone, in a session kept between runs, instead of replaying everything above each one."
        end if
        if action = "restart-live" then
            return "Throw the live session away and start clean: nothing has run in it."
        end if
        if action = "find" then
            return "Open Find and Replace, with the selected text to find. Normal, Extended (\\n, \\t, \\x41) or Regular expression."
        end if
        if action = "replace" then
            return "Open Find and Replace with the caret in Replace with. Every replace is one step Ctrl+Z takes back."
        end if
        if action = "find-in-files" then
            return "Open Find and Replace at the folder: search every file under it (the project when it is empty), with filters like *.gbas !test_*."
        end if
        if action = "find-next" then
            return "Find the next match of the last search, without the window."
        end if
        if action = "find-prev" then
            return "Find the previous match of the last search, without the window."
        end if
        if action = "clear-marks" then
            return "Take away the highlights Mark All put on the editor."
        end if
        ' All three say what the setting REACHES, because it is less than the
        ' word "theme" suggests: Studio's own chrome is drawn in GTK's named
        ' colours and follows your desktop, and asking GTK for its dark variant
        ' does not work on every theme (measured — see studio_shell).
        if action = "theme-system" then
            return "Follow your desktop: Studio adds nothing and looks like the rest of your system."
        end if
        if action = "theme-dark" then
            return "Studio's own dark look — the whole window, not just the editor — whatever your desktop is set to. Takes effect at once."
        end if
        if action = "restore-session" then
            return "Whether Studio reopens the projects and files you had open. Read when Studio starts, so it takes effect on the next launch."
        end if
        if action = "show-whitespace" then
            return "Draw spaces, tabs and line ends in the editor, so trailing blanks and a tab among spaces can be seen. Ctrl+Shift+8, or the ¶ on the toolbar."
        end if
        if action = "show-inline" then
            return "Show each section's last result in the editor, under the section that made it. Display only: nothing is written into the file."
        end if
        if action = "show-prose" then
            return "Show comment lines that begin with '' as formatted Markdown, in place of the comment. Put the caret on one to edit it as text. The file keeps the comments."
        end if
        if action = "ai-sessions" then
            return "List the AI sessions connected to this window -- which workspace each works in, and which program it is -- and disconnect one."
        end if
        if action = "ai-connect" then
            return "Let AI sessions on this computer (Claude Code, through ./studio bridge) connect to this window and read the workspace each one is bound to. Off by default; turning it off closes every connection."
        end if
        if action = "ai-change" then
            return "Let a connected AI session add to the workspace it is bound to: a new project, or an existing folder. Nothing else, and never another workspace. Off by default."
        end if
        if action = "export-md" then
            return "Write the open file as one Markdown document beside it: the documentation comments as prose, the code as listings, and each section's last result under it. A result whose code changed since it ran is left out. The document opens in a tab."
        end if
        if action = "export-measured" then
            return "Run the whole file twice, alone in an empty folder, and write it beside itself as one measured-program block with its output and exit status, which the book's check-measured.py re-runs against its pinned gBASIC. The block opens in a tab."
        end if
        if action = "check-lesson" then
            return "Run each exercise's checks. In the instructor's file: does every solution pass, and does the student edition still fail them? In a student's copy: which exercises are done. The result is shown under each exercise."
        end if
        if action = "export-student" then
            return "Write the student edition beside this lesson: each solution replaced by its starter code, and the private checks removed from the file, not hidden. It opens in a tab."
        end if
        ' The editor's three and the window's three each say which text they
        ' change, because the two are set apart on purpose.
        if action = "text-bigger" then
            return "Enlarge the code, and only the code. Ctrl and the mouse wheel do the same. Bigger window text enlarges the rest."
        end if
        if action = "text-smaller" then
            return "Shrink the code, and only the code. Ctrl and the mouse wheel do the same."
        end if
        if action = "text-reset" then
            return "Back to the size your desktop's font setting gives."
        end if
        if action = "ui-bigger" then
            return "Enlarge the text of the menus, panes, buttons and Studio's other windows -- everything but the code, which has its own size. Starts from your desktop's font setting."
        end if
        if action = "ui-smaller" then
            return "Shrink the text of everything but the code."
        end if
        if action = "ui-reset" then
            return "The window's text back to the size your desktop's font setting gives."
        end if
        return ""
    end function

    ' ---- closing a project --------------------------------------------------

    ' Take a project out of the workspace.
    '
    ' NOT armed, unlike Delete and Close, because nothing is lost: the directory
    ' is untouched, the project's state file stays on disk under its own key,
    ' and Open Folder puts it back with its anchors intact. Arming a reversible
    ' act would spend the user's attention on the wrong one.
    '
    ' It REFUSES while a document under it has unsaved text, naming the file.
    ' Closing the project closes those tabs, and Studio keeps no drafts, so
    ' going ahead would be the silent loss that `armed-close` exists to prevent
    ' -- one level up, where it is easier to do by accident.
    '
    ' Returns { app, action, detail }, action one of "project-closed",
    ' "project-dirty", "no-project".
    function close_project(app, project_id)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-project", detail: "" }
        end if
        proj = studio_model.project_by_id(ws, project_id)
        if proj = nothing then
            return { app: app, action: "no-project", detail: "" }
        end if
        under = []
        for each d in app.dm.docs
            ' Only THIS workspace's tabs, and a document another workspace
            ' still has open loses nothing here: its tab goes, its buffer stays.
            mine = studio_model.has_tab(ws, d.id)
            if mine and studio_ui._under(d.path, proj.path) then
                dirty = studio_docs.is_dirty(d) and not studio.open_elsewhere(app, d.id)
                if dirty then
                    ' Its OWN action, not the `dirty` that Delete answers with.
                    ' That one says "save main.bas first", which is true and
                    ' reads as a remark about the file rather than as the
                    ' reason a project would not close.
                    return { app: app, action: "project-dirty",
                             detail: proj.name + " " + d.path }
                end if
                under = append(under, d.id)
            end if
        end for
        ' Its anchors, written before the project stops being findable. After
        ' the removal below `project_path_for` answers "" for these documents,
        ' so the cache would be flushed to nowhere.
        held = app["pstate"]
        if not is_unknown(held) then
            if held != nothing then
                if held.path = proj.path then
                    wrote = studio_projects.save(app.paths.home, held.key, held.state)
                    app["pstate"] = nothing
                end if
            end if
        end if
        for each id in under
            c = studio.close_document(app, id, "discard")
            app = c.app
        end for
        ws = app.model.workspace
        ' A selection pointing into a project that is gone is a path nothing can
        ' render and `target_dir` would still be asked about. Cleared only when
        ' it was inside THIS project, so closing one does not disturb the
        ' selection in another.
        inside = studio_ui._under(ws.nav.selected_path, proj.path)
        if inside then
            ws = studio_model.set_selected_path(ws, "")
        end if
        if studio_ui._under(ws.nav.focus_path, proj.path) then
            ws = studio_model.set_focus(ws, "")
        end if
        ws = studio_model.remove_project(ws, project_id)
        app = studio.set_workspace(app, ws)
        return { app: app, action: "project-closed", detail: proj.name }
    end function

    ' The root a HEADER item acts on (Remove Folder, Add Project File): the one
    ' holding the most recent selection or activation, else the one holding the
    ' active document, else the first. "" when the workspace has none.
    function _root_in_focus_id(app)
        ws = app.model.workspace
        if ws = nothing then
            return ""
        end if
        r = studio_ui.root_for(app, ws.nav.focus_path)
        if r = nothing then
            d = studio_docs.active_doc(app.dm)
            if d != nothing then
                r = studio_ui.root_for(app, d.path)
            end if
        end if
        if r = nothing then
            if count(ws.projects) > 0 then
                return ws.projects[0].id
            end if
            return ""
        end if
        return r.id
    end function

    function root_in_focus(app)
        return studio_ui._root_in_focus_id(app)
    end function

    ' ---- workspaces: the drop-down and the Workspace menu ------------------
    '
    ' What the picker lists, in order, and which one is in front. Names are
    ' kept UNIQUE (New and Rename refuse a taken one), so the list says
    ' something; the picker still switches by INDEX.
    function workspace_names(app)
        out = []
        for each w in studio.workspace_list(app)
            out = append(out, w.name)
        end for
        return out
    end function

    function workspace_index(app)
        i = 0
        for each w in studio.workspace_list(app)
            if w.active then
                return i
            end if
            i = i + 1
        end for
        return 0 - 1
    end function

    function switch_workspace_at(app, index)
        l = studio.workspace_list(app)
        if index < 0 or index >= count(l) then
            return { app: app, action: "none", detail: "" }
        end if
        w = l[index]
        if w.active then
            return { app: app, action: "none", detail: "" }
        end if
        app = studio.switch_workspace(app, w.id)
        return { app: app, action: "workspace-switched", detail: w.name }
    end function

    function _workspace_named(app, name)
        for each w in studio.workspace_list(app)
            if w.name = name then
                return w
            end if
        end for
        return nothing
    end function

    ' New Workspace: named by the header field, else "Workspace N". It starts
    ' EMPTY (the first workspace of a home is the one that adopts what was
    ' open) and goes in front; the one left keeps everything.
    ' The name a new workspace is offered: "Workspace N", not yet taken.
    ' `name`, or `name 2`, `name 3`... -- the first no workspace has.
    function _free_workspace_name(app, name)
        n = 1
        try_name = name
        while studio_ui._workspace_named(app, try_name) != nothing
            n = n + 1
            try_name = name + " " + string(n)
        end while
        return try_name
    end function

    function next_workspace_name(app)
        n = count(studio.workspace_list(app)) + 1
        name = "Workspace " + string(n)
        while studio_ui._workspace_named(app, name) != nothing
            n = n + 1
            name = "Workspace " + string(n)
        end while
        return name
    end function

    function new_workspace(app, typed)
        name = trim(typed)
        if name = "" then
            name = studio_ui.next_workspace_name(app)
        end if
        if studio_ui._workspace_named(app, name) != nothing then
            return { app: app, action: "workspace-exists", detail: name }
        end if
        app = studio.create_workspace(app, name)
        return { app: app, action: "workspace-created", detail: name }
    end function

    function rename_workspace(app, typed)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        name = trim(typed)
        if name = "" then
            return { app: app, action: "no-workspace-name", detail: "" }
        end if
        if name = ws.name then
            return { app: app, action: "unchanged", detail: name }
        end if
        if studio_ui._workspace_named(app, name) != nothing then
            return { app: app, action: "workspace-exists", detail: name }
        end if
        ws.name = name
        app = studio.set_workspace(app, ws)
        return { app: app, action: "workspace-renamed", detail: name }
    end function

    ' Remove Workspace, which ARMS first (the Delete rule): `armed` is the id
    ' the last press armed. Its folders and files are untouched. A document
    ' only it had open is closed -- and if it held unsaved text, that text is
    ' KEPT first (`studio_drafts.keep`), and a failure to keep it stops the
    ' removal. The only workspace is not removed: Studio would have nowhere
    ' to put the next file you open.
    ' Answers { app, action, detail, armed }.
    function remove_workspace(app, armed)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "", armed: "" }
        end if
        if count(studio.workspace_list(app)) < 2 then
            return { app: app, action: "only-workspace", detail: ws.name, armed: "" }
        end if
        if armed != ws.id then
            return { app: app, action: "armed-workspace", detail: ws.name, armed: ws.id }
        end if
        app = studio._fold(app)
        ws = app.model.workspace
        only_here = []
        dirty = []
        for each t in ws.tabs.open
            d = studio_docs.doc_by_id(app.dm, t.doc)
            if d != nothing then
                if not studio.open_elsewhere(app, d.id) then
                    only_here = append(only_here, d.id)
                    if studio_docs.is_dirty(d) then
                        dirty = append(dirty, d)
                    end if
                end if
            end if
        end for
        kept = nothing
        if count(dirty) > 0 then
            stamp = app["clock_fixed"]
            if is_unknown(stamp) then
                stamp = to_epoch(now())
            end if
            kept = studio_drafts.keep(app.paths.home, dirty, studio_ui._slug(ws.name), stamp)
            if not kept.ok then
                return { app: app, action: "remove-draft-failed", detail: kept.why, armed: "" }
            end if
        end if
        for each id in only_here
            app.dm = studio_docs.close(app.dm, id, "discard").dm
        end for
        gone = ws
        out = []
        for each w in studio._workspaces_of(app.model)
            if w.id != gone.id then
                out = append(out, w)
            end if
        end for
        model = app.model
        model.workspaces = out
        model.workspace = nothing
        app.model = model
        app = studio.switch_workspace(app, out[0].id)
        detail = gone.name
        if kept != nothing then
            detail = gone.name + chr(9) + string(count(kept.files)) + chr(9) + kept.dir
        end if
        return { app: app, action: "workspace-removed", detail: detail, armed: "" }
    end function

    ' Show Kept Drafts: the folder they are in, added to THIS workspace as a
    ' root like any other folder, so a kept draft opens like any other file.
    function show_kept_drafts(app)
        dir = studio_drafts.kept_dir(app.paths.home)
        d{dir} = dir
        if not exists(d) then
            return { app: app, action: "no-kept-drafts", detail: "" }
        end if
        return studio_ui.adopt_folder(app, dir)
    end function

    ' ---- Add File: a single file beside the roots --------------------------
    '
    ' The file is added to the workspace's browser and opened. A directory is
    ' refused (Add Folder is for that), and so is a path that is not there.
    function add_loose_file(app, raw)
        p = trim(raw)
        if p = "" then
            return { app: app, action: "no-path", detail: "" }
        end if
        path = studio_ui.expand_path(p, studio_ui.home_dir(), studio_ui.launch_dir())
        path = studio_docs._canonical(path)
        if studio_docs._is_dir(path) then
            return { app: app, action: "is-folder", detail: path }
        end if
        f{file} = path
        if not exists(f) then
            return { app: app, action: "no-file", detail: path }
        end if
        ws = app.model.workspace
        if ws = nothing then
            app = studio.create_registered_workspace(app, "workspace")
            ws = app.model.workspace
        end if
        ws = studio_model.add_file(ws, path)
        ws = studio_model.set_selected_path(ws, path)
        app = studio.set_workspace(app, ws)
        o = studio.open_file(app, studio_ui._root_id(app, path), path)
        return { app: o.app, action: "file-added", detail: path }
    end function

    ' FILE > OPEN FILE… (Matthew, 2026-12-07: "The File menu has new file and
    ' folder options but none to open one"). A file under one of this
    ' workspace's folders opens in a tab and is selected where it is; one
    ' outside them all is added beside them as a loose file (Add File's old
    ' meaning), so it is in the Files pane to come back to. A large file not
    ' yet open is asked about first, as from the browser (`big-file`).
    function open_file_at(app, raw)
        p = trim(raw)
        if p = "" then
            return { app: app, action: "no-path", detail: "" }
        end if
        path = studio_docs._canonical(studio_ui.expand_path(p, studio_ui.home_dir(), studio_ui.launch_dir()))
        if studio_docs._is_dir(path) then
            return { app: app, action: "is-folder", detail: path }
        end if
        f{file} = path
        if not exists(f) then
            return { app: app, action: "no-file", detail: path }
        end if
        root = studio_ui.root_for(app, path)
        if root = nothing then
            if studio_docs.find_open(app.dm, path) = "" and studio_ui.is_big_file(path) then
                return { app: app, action: "big-file", detail: path, project_id: "" }
            end if
            ' Already beside the folders: opened, not added a second time.
            known = false
            if app.model.workspace != nothing then
                known = contains(app.model.workspace.files, path)
            end if
            a = studio_ui.add_loose_file(app, path)
            if known and a.action = "file-added" then
                a.action = "file-opened"
            end if
            return a
        end if
        if studio_docs.find_open(app.dm, path) = "" and studio_ui.is_big_file(path) then
            return { app: app, action: "big-file", detail: path, project_id: root.id }
        end if
        ws = app.model.workspace
        ws = studio_model.set_selected_path(ws, path)
        app = studio.set_workspace(app, ws)
        o = studio.open_file(app, root.id, path)
        return { app: o.app, action: "file-opened", detail: path }
    end function

    ' A link pressed in the Assistant's transcript: a file the assistant
    ' read or wrote, or the folder a message was sent from. A file opens as
    ' Open File… opens one; a folder is added to the workspace (or shown, if
    ' it is there), as Add Folder… does; what is no longer there says so.
    function open_link(app, target)
        path = trim(default(target, ""))
        if path = "" then
            return { app: app, action: "none", detail: "" }
        end if
        ' A LINE LINK: the file shown there, its lines highlighted.
        lt = studio_ui._line_target(path)
        if lt != nothing then
            pf{file} = lt.path
            if exists(pf) then
                return studio_ui.show_code(app, lt.path, lt.line, lt.line2)
            end if
        end if
        if studio_docs._is_dir(path) then
            return studio_ui.adopt_folder(app, path)
        end if
        return studio_ui.open_file_at(app, path)
    end function

    ' Take a loose file out of the workspace. The file on disk is untouched
    ' and its tab, if open, stays open.
    function remove_loose_file(app, path)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        if not contains(ws.files, path) then
            return { app: app, action: "none", detail: "" }
        end if
        ws = studio_model.remove_file(ws, path)
        if ws.nav.selected_path = path then
            ws = studio_model.set_selected_path(ws, "")
        end if
        app = studio.set_workspace(app, ws)
        return { app: app, action: "file-removed", detail: path }
    end function

    ' ---- what the window says back (STU-2D) ---------------------------------

    ' The status-bar line for an outcome. Every action gets one: a refusal that
    ' says nothing is indistinguishable from a button that is not wired, which is
    ' precisely how STU-2B's window felt before it had any handlers at all.
    ' Returns "" for the outcomes that are their own feedback — a row opening, a
    ' tab switching, a keystroke landing — where a status line would just be
    ' noise over something the user can already see.
    function action_notice(action, detail)
        if action = "samples-opened" then
            return "opened the samples — start with 01_sections.gbas"
        end if
        if action = "no-samples" then
            return "the samples are not where Studio looks for them (" + detail + ")"
        end if
        leaf = studio_ui._leaf(detail)
        if action = "created" then
            ' "<path> <doc-id>" — the status line wants the file, not the id.
            return "created " + studio_ui._token_leaf(detail, 0)
        end if
        if action = "renamed" then
            ' "<from> <to>" — and what the user wants confirmed is the `to`.
            return "renamed to " + studio_ui._token_leaf(detail, 1)
        end if
        if action = "deleted" then
            return "deleted " + leaf
        end if
        if action = "closed" then
            return "closed " + leaf
        end if
        if action = "saved" then
            return "saved " + leaf
        end if
        if action = "error" then
            return "could not save " + leaf
        end if
        if action = "armed" then
            return "delete " + leaf + "? — click Delete again to confirm"
        end if
        if action = "armed-close" then
            return leaf + " has unsaved changes — click Close again to discard them"
        end if
        if action = "armed-save" then
            return "the file changed on disk since you opened it — click Save again to overwrite it"
        end if
        if action = "invalid" then
            return "that name will not do (" + detail + ")"
        end if
        if action = "exists" then
            return leaf + " already exists"
        end if
        if action = "unchanged" then
            return "already called " + leaf
        end if
        if action = "missing" then
            return leaf + " is not there"
        end if
        ' The WHOLE path, not its last segment. `missing` above is about a
        ' browser row, where the leaf is the thing the user clicked; this is
        ' about a path they typed, and the part that is wrong is usually the
        ' part the leaf hides.
        if action = "no-folder" then
            return "no folder at " + detail
        end if
        if action = "no-path" then
            return "type a folder path into the name field, then press Add Existing Project or Folder"
        end if
        ' Named, so it reads as a statement about THIS file rather than about
        ' the button. Studio opens supporting files on purpose; it just cannot
        ' run them.
        if action = "not-gbasic" then
            return leaf + " is not a gBASIC or SQL file — Run Section needs .gbas, .bas, .gb or .sql"
        end if
        if action = "not-empty" then
            return leaf + " is not empty — empty it first"
        end if
        if action = "dirty" then
            return "save " + leaf + " first"
        end if
        if action = "in-use" then
            return "something inside it is open (" + leaf + ")"
        end if
        ' "<project-id> <name>" — a user knows the folder by its name, not by an
        ' id Studio minted.
        if action = "adopted" then
            return "added " + studio_ui._token_leaf(detail, 1) + " to the workspace"
        end if
        if action = "activated" then
            return studio_ui._token_leaf(detail, 1) + " is already in the workspace"
        end if
        if action = "workspace-switched" then
            return ""
        end if
        if action = "workflow-cancelled" then
            return "no workflow started"
        end if
        if action = "workspace-cancelled" then
            return ""
        end if
        if action = "pane-shown" then
            return ""
        end if
        if action = "ai-connect-on" then
            return "AI sessions may connect -- ./studio bridge, registered with Claude Code"
        end if
        if action = "ai-connect-off" then
            return "AI sessions may not connect; any that were are closed"
        end if
        if action = "ai-change-on" then
            return "AI sessions may add a project or a folder to their own workspace"
        end if
        if action = "ai-change-off" then
            return "AI sessions may not change any workspace"
        end if
        if action = "ai-project-created" then
            return "an AI session made " + detail
        end if
        if action = "ai-folder-added" then
            return "an AI session added " + detail
        end if
        if action = "assistant-codex-command" then
            return "Codex takes slash commands only in its own terminal, so " + detail + " was not sent (Claude Code takes them here)"
        end if
        if action = "workflow-created" then
            return "workflow started: " + detail + " -- in Discovery; Continue hands the phase to the Assistant"
        end if
        if action = "workflow-refused" then
            return "workflow: " + detail
        end if
        if action = "no-workflow" then
            return "this workspace has no workflow yet -- Workspace > New Workflow… starts one"
        end if
        if action = "workflow-approved" then
            return "gate approved: " + detail
        end if
        if action = "workflow-sent-back" then
            return "sent back: " + detail + " -- Continue gives the Assistant your reason"
        end if
        if action = "workflow-done" then
            return detail + ": the last phase of this pack is complete"
        end if
        if action = "workflow-continued" then
            return detail + ": the phase is with the Assistant"
        end if
        if action = "ai-workflow-created" then
            return "an AI session started a workflow: " + detail
        end if
        if action = "ai-workflow-gate" then
            return "Needs You: " + detail + " asks for your decision at its gate (the Workflow tab)"
        end if
        if action = "ai-workflow-gate-behind" then
            return "Needs You: a workflow in " + detail + " is waiting for your decision -- switch to that workspace"
        end if
        if action = "ai-asks" then
            return "an AI session in " + detail + " asks to change its workspace -- answer in the window it opened"
        end if
        if action = "ai-ask-declined" then
            return "not allowed: the AI session in " + detail + " was told no"
        end if
        if action = "code-shown" then
            return "showing " + detail + " -- Clear Marks (Search menu) takes the highlight off"
        end if
        if action = "ai-code-shown" then
            return "an AI session is showing you " + detail
        end if
        if action = "ai-code-waiting" then
            return "an AI session wants to show you " + detail + " -- switch to that workspace to see it"
        end if
        if action = "line-past-end" then
            return "that line is past the end: " + detail
        end if
        if action = "show-too-big" then
            return studio_ui._leaf(detail) + " is too large to open in the editor -- open it in the data view"
        end if
        if action = "ai-listen-failed" then
            return "AI sessions cannot connect: " + detail
        end if
        if action = "ai-session-connected" then
            return "an AI session connected, bound to " + detail
        end if
        if action = "ai-session-closed" then
            return "an AI session disconnected (" + detail + ")"
        end if
        if action = "signin-opened-claude" then
            return "a terminal is open running Claude Code: type /login there and sign in, then send your message again"
        end if
        if action = "signin-opened" then
            return "a terminal is open signing in to " + detail + ": finish there, then send your message again"
        end if
        if action = "signin-no-cli" then
            return detail + " is not installed, or not on the PATH"
        end if
        if action = "signin-no-terminal" then
            return "no terminal found to sign in with (looked for " + detail + "); sign in from a terminal of your own"
        end if
        if action = "signin-failed" then
            return "the terminal did not start: " + detail
        end if
        if action = "signin-none" then
            return "nothing here needs signing in"
        end if
        if action = "access-set" then
            return "the AI in this workspace now has " + detail + " access, from its next message"
        end if
        if action = "access-same" then
            return "the AI in this workspace already has " + detail + " access"
        end if
        if action = "access-stopped" then
            return "the AI in this workspace now has " + detail + " access; its run had more, so Studio stopped it"
        end if
        if action = "run-limit-set" then
            return "a request in this workspace may now run for " + detail + " before Studio stops it"
        end if
        if action = "run-limit-bad" then
            return "a time limit is a whole number of minutes from 1 to 1440, not \"" + detail + "\""
        end if
        if action = "no-sent" then
            return "nothing has been sent from this workspace yet"
        end if
        if action = "ai-dropped" then
            return "disconnected the AI session working in " + detail
        end if
        if action = "ai-none" then
            return "no AI session is connected"
        end if
        if action = "ai-none-chosen" then
            return "choose a session in the list first"
        end if
        if action = "assistant-opened" or action = "assistant-closed" or action = "assistant-front" then
            return ""
        end if
        if action = "backend-set" then
            return "the Assistant answers with " + studio_assistant.backend_label(detail)
        end if
        if action = "backend-same" then
            return ""
        end if
        if action = "assistant-stopped" then
            return "stopped the Assistant in " + detail + " -- other workspaces' requests go on"
        end if
        if action = "assistant-idle" then
            return detail + "'s Assistant is not answering anything"
        end if
        if action = "assistant-busy" then
            return "this workspace's Assistant is still answering -- wait for it, or ask in another workspace"
        end if
        if action = "assistant-sent" then
            return "sent -- the reply will appear in this workspace's Assistant"
        end if
        if action = "assistant-empty" then
            return "write a message, or attach something, first"
        end if
        if action = "assistant-failed" then
            return "the Assistant could not be asked: " + detail
        end if
        if action = "assistant-replied" then
            return "the Assistant replied in " + detail
        end if
        if action = "attached" then
            return "attached " + leaf + " -- it goes with your next message"
        end if
        if action = "no-result" then
            return "the section at the caret has no result to attach -- run it first"
        end if
        if action = "attachments-cleared" then
            return "attachments cleared"
        end if
        if action = "workspace-created" then
            return "new workspace: " + detail
        end if
        if action = "workspace-renamed" then
            return "this workspace is now called " + detail
        end if
        if action = "workspace-exists" then
            return "a workspace called " + detail + " already exists"
        end if
        if action = "no-workspace-name" then
            return "type the workspace's new name in the field, then press Rename Workspace"
        end if
        if action = "only-workspace" then
            return detail + " is the only workspace -- make another before removing this one"
        end if
        if action = "armed-workspace" then
            return "press Remove Workspace again to remove " + detail + " (its folders and files are untouched)"
        end if
        if action = "workspace-removed" then
            ' "<name>", or name, kept count and kept folder separated by TABS:
            ' a name may have spaces in it.
            parts = split(detail, chr(9))
            if count(parts) = 3 then
                return "removed workspace " + parts[0] + " -- unsaved edits to " + parts[1] + " file(s) kept in " + parts[2] + " (Workspace > Show Kept Drafts)"
            end if
            return "removed workspace " + detail + " -- its folders and files are untouched"
        end if
        if action = "remove-draft-failed" then
            return "not removed: its unsaved edits could not be kept (" + detail + ")"
        end if
        if action = "no-kept-drafts" then
            return "no drafts have been kept"
        end if
        if action = "file-added" then
            return "added " + leaf + " to the workspace, beside its folders"
        end if
        if action = "file-opened" then
            return "opened " + leaf
        end if
        if action = "file-removed" then
            return "removed " + leaf + " from the workspace — the file is untouched"
        end if
        if action = "is-folder" then
            return detail + " is a folder — Add Existing Project or Folder adds one"
        end if
        if action = "no-file" then
            return "no file at " + detail
        end if
        ' The WHOLE path, like no-folder: the leaf is `.gstudio.json` for every
        ' project there has ever been, so it is the directory that says which
        ' one just acquired a file.
        if action = "project-file" then
            return "wrote " + detail
        end if
        if action = "rename-ready" then
            return "type the new name in the field, then press Rename"
        end if
        if action = "project-closed" then
            ' The directory is still there and Open Folder puts it back, so the
            ' line says what happened rather than warning about it.
            return "removed " + detail + " from the workspace — the folder is untouched"
        end if
        if action = "no-project" then
            return "open a project first"
        end if
        if action = "project-no-folder" then
            return "that project has no folder on disk"
        end if
        ' ---- a .sql cell's connection. Four ways it can be unanswerable, and
        ' each says which one, because "cannot run" sends a user looking in the
        ' wrong file.
        if action = "file-no-project" then
            return "this file is not in any open project, so it has no databases"
        end if
        if action = "no-databases" then
            return "this project declares no databases — add one to .gstudio.json"
        end if
        if action = "no-database" then
            return "which database? add a `-- @database <name>` line at the top"
        end if
        if action = "unknown-database" then
            return "this project declares no database called " + detail
        end if
        if action = "bad-database" then
            return detail + " needs a driver of sqlite, pg or odbc"
        end if
        ' ---- SQL snippets. A builder writes the statement into your file; it
        ' never runs it, so every outcome here is about the DOCUMENT.
        if action = "inserted" then
            return "inserted " + detail + " — read it, edit it, then Run it"
        end if
        if action = "no-engine" then
            return detail + " does not say which engine it reaches — add \"engine\": \"mssql\" (or postgres, mariadb, sqlite) to it in .gstudio.json"
        end if
        if action = "bad-value" then
            return detail + ", which would change the shape of the statement rather than fill a hole in it"
        end if
        if action = "need-value" then
            return detail
        end if
        if action = "no-template" then
            return detail
        end if
        ' ---- STU-17, the schema browser. Its own refusals; every other one it
        ' can produce is a connection refusal already worded above, because it
        ' resolves the connection through the same function a run does.
        if action = "schema-timeout" then
            return detail + " did not answer within " + studio_schema.timeout_s() + " seconds"
        end if
        if action = "schema-failed" then
            return "reading the schema failed — " + detail
        end if
        if action = "schema-unreadable" then
            return "the schema read from " + detail + " came back in a form Studio could not read"
        end if
        if action = "schema-driver" then
            return detail
        end if
        if action = "no-interpreter" then
            return "no interpreter at " + detail + " — check `interpreter` in .gstudio.json"
        end if
        ' ---- STU-18, the settings menu.
        if action = "theme-set" then
            return "theme: " + detail
        end if
        if action = "theme-same" then
            return "the theme is already " + detail
        end if
        if action = "bad-theme" then
            return "no such theme: " + detail
        end if
        if action = "restore-on" then
            return "the last session will reopen on start"
        end if
        if action = "restore-off" then
            return "Studio will start with nothing open — this takes effect on the next launch"
        end if
        if action = "whitespace-on" then
            return "showing spaces, tabs and line ends"
        end if
        if action = "whitespace-off" then
            return "invisible characters hidden"
        end if
        if action = "inline-on" then
            return "results shown under their sections"
        end if
        if action = "inline-off" then
            return "results shown in the panes only"
        end if
        if action = "prose-on" then
            return "documentation comments shown as prose"
        end if
        if action = "prose-off" then
            return "documentation comments shown as comments"
        end if
        ' ---- Export as Markdown. "<file> <results> <left out>".
        if action = "exported" then
            parts = split(detail, " ")
            t = "exported " + parts[0] + " with " + parts[1] + " result(s)"
            if parts[2] != "0" then
                t = t + "; " + parts[2] + " out of date, left out — run them again to include them"
            end if
            return t
        end if
        ' ---- A lesson. "lesson-checked": "<instructor|student> <n> <passing> <given away>".
        if action = "lesson-checked" then
            parts = split(detail, " ")
            if parts[0] = "student" then
                return parts[2] + " of " + parts[1] + " exercise(s) done — the notes are under each exercise"
            end if
            t = "checked " + parts[1] + " exercise(s): the solutions pass " + parts[2] + " of " + parts[1]
            if parts[3] = "0" then
                t = t + ", and none is already done in the student edition"
            else
                t = t + ", but " + parts[3] + " already pass(es) in the student edition"
            end if
            if parts[2] != parts[1] or parts[3] != "0" then
                t = t + " — see the notes under each exercise"
            end if
            return t
        end if
        if action = "student-exported" then
            parts = split(detail, " ")
            return "wrote " + parts[0] + " with " + parts[1] + " exercise(s); no solution or private check is in it"
        end if
        if action = "lesson-no-doc" then
            return "open a lesson to check it"
        end if
        if action = "lesson-not-gbasic" then
            return "only a gBASIC file can be a lesson"
        end if
        if action = "lesson-none" then
            return "this file has no lesson markers — a lesson starts with a line like '' @exercise mean \"The mean\""
        end if
        if action = "lesson-problems" then
            parts = split(detail, " ")
            t = "line " + parts[0] + ": " + join(studio_ui._from(parts, 2), " ")
            if parts[1] != "1" then
                t = t + " (and " + string(number(parts[1]) - 1) + " more)"
            end if
            return t
        end if
        if action = "lesson-no-solutions" then
            return "this file has no solutions or private checks to remove — it is already a student's copy"
        end if
        if action = "lesson-leak" then
            return "the student edition would still hold line " + detail + " of a solution — nothing was written"
        end if
        if action = "lesson-edition-no-parse" then
            return "the student edition would not parse (its line " + detail + ") — check the @starter code; nothing was written"
        end if
        ' ---- Export as Measured Program. "<file> <exit> <lines> <output|contains>".
        if action = "measured-exported" then
            parts = split(detail, " ")
            t = "exported " + parts[0] + ": exit " + parts[1] + ", " + parts[2] + " line(s), the same on two runs"
            if parts[3] = "contains" then
                t = t + "; it wrote to stderr, so the block lists the lines and not their order"
            end if
            return t
        end if
        if action = "measured-empty" then
            return "there is no code in this file to measure"
        end if
        if action = "measured-clash" then
            return "line " + detail + " would end the measured block (a ``` fence or a --- section line) — reword it to export"
        end if
        if action = "measured-output-clash" then
            return "the program prints a line that would end the measured block (a ``` fence or a --- section line)"
        end if
        if action = "measured-control" then
            return "the program prints a tab, carriage return or escape, which the book's checker cannot read back — it was not exported"
        end if
        if action = "measured-reads-input" then
            return "the program reads input, and the book's checker gives it a terminal, not input -- it was not exported (give it its input in the book, as a --- input section)"
        end if
        if action = "measured-timeout" then
            return "the program did not finish within " + string(studio_ui.measured_timeout()) + " seconds — it was not exported"
        end if
        if action = "measured-signal" then
            return "the program was killed by signal " + detail + " — it was not exported"
        end if
        if action = "measured-unstable" then
            return "two runs printed different things, so the book could never check it — it was not exported"
        end if
        if action = "export-exists" then
            return leaf + " is already there and Studio did not write it — rename it to export"
        end if
        if action = "big-file" then
            return studio_ui._leaf(detail) + " is large -- opened in the data view"
        end if
        if action = "data-opened" then
            return "data view: " + detail
        end if
        if action = "data-missing" then
            return detail + " is not there"
        end if
        if action = "data-saved" then
            return "saved " + detail + " edited line(s), streamed through a temporary file"
        end if
        if action = "data-nothing-to-save" then
            return "no edits to save"
        end if
        if action = "data-applied" then
            return "line " + detail + " edited -- Save writes it"
        end if
        if action = "data-reverted" then
            return "line " + detail + " back as it is in the file"
        end if
        if action = "data-found" then
            return "found at line " + detail
        end if
        if action = "data-found-wrapped" then
            return "found at line " + detail + " -- went round the end of the file"
        end if
        if action = "data-not-found" then
            return "not found in the lines indexed so far"
        end if
        ' ---- a fixed-width layout, corrected at a column
        if action = "layout-split" then
            return "a new field starts at the caret -- re-indexing by the new layout"
        end if
        if action = "layout-merged" then
            return "joined with the next field -- re-indexing by the new layout"
        end if
        if action = "layout-renamed" then
            return "field renamed"
        end if
        if action = "layout-split-start" then
            return "a field already starts at the caret -- put the caret where the new one should start"
        end if
        if action = "layout-split-code" then
            return "that is the record code -- change its width with the record-code choice"
        end if
        if action = "layout-split-outside" then
            return "the caret is past this record type's last column"
        end if
        if action = "layout-merge-gap" then
            return "the caret is in a gap -- put it in the field to join with the next"
        end if
        if action = "layout-merge-last" then
            return "that is the last field -- there is no next one to join"
        end if
        if action = "layout-merge-code" then
            return "the record code is not joined to a field -- change its width with the record-code choice"
        end if
        if action = "layout-rename-gap" then
            return "the caret is in a gap -- put it in the field to name"
        end if
        if action = "layout-no-name" then
            return "type the field's name first"
        end if
        if action = "layout-no-type" then
            return "this line's record type is not in the layout"
        end if
        if action = "layout-no-caret" then
            return "select a line and put the caret in it first"
        end if
        if action = "layout-not-fixed" then
            return "this file is not being read as fixed-width"
        end if
        if action = "layout-unnamed" then
            return "type a name for the layout first"
        end if
        if action = "layout-saved" then
            return "layout saved as " + detail
        end if
        if action = "layout-used" then
            return "reading the file by the saved layout " + detail
        end if
        if action = "spec-used" then
            return "reading the file by the specification: " + detail + " record type(s)"
        end if
        if action = "spec-no-table" then
            return "that does not read as a table -- a specification is copied as CSV or tab-separated lines"
        end if
        if action = "spec-no-columns" then
            return "no header naming a start and an end or a length was found in the specification's first 20 lines"
        end if
        if action = "spec-no-fields" then
            return "the specification has a header but no field with a start position under it"
        end if
        if action = "spec-codes" then
            return "the record codes are not all one length (" + detail + ")"
        end if
        if action = "spec-overlap" then
            return "the specification's fields overlap: " + detail
        end if
        if action = "show-type" then
            return "showing only record type " + detail + ", under its own field names"
        end if
        if action = "show-all" then
            return "showing every record type"
        end if
        if action = "show-other" then
            return "showing every record type again: " + detail
        end if
        if action = "show-records" then
            return "each <" + detail + "> a row: its attributes and children are the columns"
        end if
        if action = "show-lines" then
            return "showing the file's lines"
        end if
        if action = "show-not-record" then
            return "showing the file's lines again: " + detail
        end if
        if action = "show-no-records" then
            return "no <" + detail + "> under the root"
        end if
        if action = "layout-none" then
            return "no saved layout chosen"
        end if
        if action = "data-units" then
            return "positions now counted in " + detail + " -- the layout was guessed again"
        end if
        if action = "data-code" then
            return "record code: " + detail + " -- the layout was guessed again"
        end if
        if action = "folder-cancelled" then
            return "no folder chosen -- nothing opened"
        end if
        if action = "file-cancelled" then
            return "no file chosen -- nothing added"
        end if
        ' ---- Find and Replace
        if action = "find-empty" then
            return "type something to find"
        end if
        if action = "find-bad-regex" then
            return "that regular expression does not compile -- " + detail
        end if
        if action = "find-none" then
            return "can't find \"" + detail + "\""
        end if
        if action = "found" then
            return "found at " + detail
        end if
        if action = "find-wrapped" then
            return "found at " + detail + " -- went round the end of the document"
        end if
        if action = "find-count" then
            return "count: " + detail + " match" + studio_ui._plural_es(detail)
        end if
        if action = "find-marked" then
            return "marked " + detail + " match" + studio_ui._plural_es(detail)
        end if
        if action = "find-mark-file" then
            return "Mark marks the current file -- choose Current file in Apply to"
        end if
        if action = "find-unmarked" then
            return "marks cleared"
        end if
        if action = "find-replaced" then
            return "replaced " + detail + " -- Ctrl+Z takes it back"
        end if
        if action = "find-replaced-open" then
            return "replaced " + detail + " open documents -- each one's Ctrl+Z takes it back; save to keep it"
        end if
        if action = "find-all" then
            return detail + " in Search results"
        end if
        if action = "find-all-capped" then
            return detail + " in Search results -- the search stopped at " + studio_find.file_cap() + " files; narrow the folder or the filters"
        end if
        if action = "find-no-folder" then
            return "say which folder to search, or open a project"
        end if
        if action = "find-folder-missing" then
            return detail + " is not there"
        end if
        if action = "find-armed-files" then
            return "Replace in Files would replace " + detail + " files -- press it again to do it"
        end if
        if action = "find-replaced-files" then
            return "replaced " + detail + " files; open files were changed in their tabs, unsaved"
        end if
        if action = "find-opened" then
            return detail
        end if
        ' ---- live mode
        if action = "live-on" then
            return "live: " + detail + " runs each section alone, in a session kept between runs -- Restart clears it"
        end if
        if action = "live-off" then
            return "replay: " + detail + " runs each section after everything above it; the live session was ended"
        end if
        if action = "live-restarted" then
            return "live session restarted: nothing has run in it yet"
        end if
        if action = "live-not-on" then
            return detail + " is not live -- there is no session to restart"
        end if
        if action = "live-not-gbasic" then
            return "only a gBASIC file can run live"
        end if
        if action = "live-branch" then
            return "branch " + detail + " runs by replay, as every branch and overlay does -- choose the baseline, or switch Live off"
        end if
        if action = "live-fetch" then
            return "fetching every row re-runs by replay -- switch Live off to fetch " + detail
        end if
        ' ---- a table under a section
        if action = "table-tall" then
            return "shown tall: each field is a row, the records run across -- the corner turns it back"
        end if
        if action = "table-wide" then
            return "shown wide again: the fields across the top"
        end if
        if action = "table-resized" then
            return "the table keeps that height"
        end if
        ' ---- step breaks
        if action = "break-added" then
            return "a step break above line " + detail + ": the statements above and below now run as separate sections"
        end if
        if action = "break-removed" then
            return "the step break at line " + detail + " is gone; the statements around it are one section again"
        end if
        if action = "break-not-here" then
            return "a step break goes between two top-level statements -- line " + detail + " is not the start of one (inside a loop, a comment, or a blank line)"
        end if
        if action = "break-already" then
            return "line " + detail + " already starts a section"
        end if
        if action = "break-no-parse" then
            return "this file does not parse -- fix it before adding a step break"
        end if
        if action = "break-not-gbasic" then
            return "step breaks are for gBASIC files"
        end if
        if action = "export-open-dirty" then
            return leaf + " is open with unsaved changes — save or close it before exporting over it"
        end if
        if action = "export-no-doc" then
            return "open a gBASIC file to export it"
        end if
        if action = "export-not-gbasic" then
            return "only a gBASIC file can be exported as Markdown"
        end if
        if action = "export-no-parse" then
            return "this file does not parse — fix it before exporting, so its results can be placed"
        end if
        ' ---- STU-20, the editor's text size.
        if action = "zoom-set" then
            return "editor text: " + detail
        end if
        if action = "zoom-same" then
            return "the editor text is already " + detail
        end if
        if action = "zoom-end" then
            return "the editor text is as far as it goes — " + detail
        end if
        if action = "wzoom-set" then
            return "window text: " + detail
        end if
        if action = "wzoom-desktop" then
            return "window text: " + detail + ", used with Dark -- under Follow the desktop your desktop's font setting decides"
        end if
        if action = "wzoom-same" then
            return "the window text is already " + detail
        end if
        if action = "wzoom-end" then
            return "the window text is as far as it goes — " + detail
        end if
        ' ---- STU-21, a tab's own menu.
        if action = "copied-path" then
            return "copied " + detail
        end if
        if action = "no-path-yet" then
            return detail + " has not been saved anywhere yet, so there is no path to copy"
        end if
        if action = "no-table-picked" then
            return "pick a table first"
        end if
        if action = "no-columns" then
            return "Studio has no column list for " + detail + " to name, and will not write `select *` instead"
        end if
        if action = "bad-password" then
            ' The one character an ODBC connection string cannot carry. Said
            ' outright rather than mangled into a connection that fails with
            ' something about syntax: a password nobody can see is hard enough
            ' to debug without the error pointing somewhere else.
            return "the password for " + detail + " contains a } , which an ODBC connection string cannot carry"
        end if
        ' ---- Run All. Its two refusals are about the DOCUMENT rather than the
        ' connection, so they are worded about the document.
        if action = "not-sql" then
            return leaf + " is not a SQL file — Run All and the snippets are for .sql documents"
        end if
        if action = "no-cells" then
            return "there are no statements in this file to run"
        end if
        ' "<project> <path>" — both, because the question being answered is
        ' "why will this project not close", and naming only the file leaves
        ' the user to connect it themselves.
        if action = "project-dirty" then
            return studio_ui._token_leaf(detail, 0) + " has unsaved work in " + studio_ui._token_leaf(detail, 1) + " — save it first"
        end if
        ' ---- New Project, with options
        if action = "project-created" then
            ' Whole, not tokenised: a project name has spaces in it, and the
            ' list after it is the answer to "what did that button just do to
            ' my directory".
            return "created " + detail
        end if
        if action = "projects-dir-set" then
            return "new projects start in " + detail
        end if
        if action = "projects-dir-cancelled" then
            return "no folder chosen -- new projects still start where they did"
        end if
        if action = "no-name" then
            return "give the project a name"
        end if
        if action = "no-author" then
            return detail + " names a copyright holder — fill in Author"
        end if
        if action = "no-license" then
            return "no text shipped for " + detail + " — check share/licenses"
        end if
        if action = "refreshed" then
            return "refreshed"
        end if
        if action = "branched" then
            return "branched: " + studio_ui._token_leaf(detail, 1)
        end if
        if action = "on-branch" then
            return "on branch " + leaf
        end if
        if action = "baseline" then
            return "back to the baseline"
        end if
        if action = "bound" then
            return "bound " + detail
        end if
        if action = "no-branch" then
            return "select a branch first — the baseline takes no bindings"
        end if
        if action = "running" then
            return "running " + detail
        end if
        if action = "materializing" then
            return "preparing " + detail
        end if
        if action = "ran" then
            ' "<section-id> <final-state>" — the strip already shows the state.
            return "finished " + studio_ui._token_leaf(detail, 0)
        end if
        ' A whole-file run that stopped part way. The line, because that is what
        ' the user can act on, and the instruction to move the caret, because
        ' the pane holding the engine's message follows it.
        if action = "ran-stopped" then
            return "stopped at line " + detail + " — put the caret there to see why"
        end if
        if action = "refused" then
            return "will not run it — " + detail
        end if
        if action = "failed" then
            return "the run failed — " + detail
        end if
        if action = "busy" then
            return "a run is already going (" + detail + ") — stop it first"
        end if
        if action = "no-section" then
            return "the cursor is not inside a runnable section"
        end if
        ' The detail is already "severity line:column  message". A parse that
        ' fails with no diagnostic at all should still not produce a blank
        ' sentence ending in a dash.
        if action = "no-parse" then
            if detail = "" then
                return "this file does not parse — fix the syntax error first"
            end if
            return "this file does not parse — " + detail
        end if
        if action = "stopping" then
            return "stopping " + detail
        end if
        if action = "forced" then
            return "forced " + detail + " to stop"
        end if
        if action = "idle" then
            return "nothing is running"
        end if
        if action = "none" then
            return "nothing selected"
        end if
        if action = "unknown" then
            return ""
        end if
        return ""
    end function

    ' The last path segment of whitespace-token `i` of a detail, for the details
    ' that carry two things.
    function _token_leaf(detail, i)
        parts = split(detail, " ")
        if i >= count(parts) then
            return studio_ui._leaf(detail)
        end if
        return studio_ui._leaf(parts[i])
    end function

    ' Which arm, if any, an outcome keeps alive. Anything else clears BOTH, so an
    ' arm cannot survive an unrelated click and fire much later against a
    ' selection the user has long since moved.
    function arm_kind(action)
        if action = "armed" then
            return "path"
        end if
        if action = "armed-close" then
            return "doc"
        end if
        if action = "armed-save" then
            return "save"
        end if
        if action = "armed-workspace" then
            return "workspace"
        end if
        return ""
    end function

    ' After these, the header's name field has been consumed and should empty —
    ' otherwise the next click reuses the same name and is refused as "exists",
    ' which reads as the button having broken.
    function clears_name(action)
        if action = "created" then
            return true
        end if
        if action = "renamed" then
            return true
        end if
        if action = "adopted" then
            return true
        end if
        if action = "branched" then
            return true
        end if
        if action = "bound" then
            return true
        end if
        if action = "activated" then
            return true
        end if
        return false
    end function

    ' ---- opening an existing directory --------------------------------------

    ' ---- a path as a PERSON types it ----------------------------------------
    '
    ' A GtkEntry is not a shell, so nothing expanded what everybody types first.
    ' Measured before this existed: `~/development/gdash` came back "gdash is not
    ' there", about a directory that was plainly there, and `development/gdash`
    ' was resolved against Studio's own source tree because `./studio` cds into
    ' the install directory before exec.
    '
    ' Pure over three strings, so all of it is testable; the caller reads `home`
    ' and `cwd` out of the environment. `~user` is NOT expanded — that needs a
    ' passwd lookup, and a wrong guess at someone else's home is worse than
    ' leaving the path alone to fail honestly.
    function expand_path(raw, home, cwd)
        if raw = "" then
            return ""
        end if
        p = studio_ui._expand_home(studio_paths.from_os(raw), studio_paths.from_os(home))
        if studio_paths.is_absolute(p) then
            return p
        end if
        if cwd = "" then
            return p
        end if
        ' Relative to where Studio was LAUNCHED, which is the same referent the
        ' third command-line argument already uses. Relative to Studio's own
        ' working directory — the install tree — is the one answer that is never
        ' what anyone meant.
        return studio_paths.from_os(cwd) + "/" + p
    end function

    function _expand_home(raw, home)
        if home = "" then
            return raw
        end if
        if not is_string(home) then
            return raw
        end if
        if raw = "~" then
            return home
        end if
        if left(raw, 2) = "~/" then
            return home + "/" + mid(raw, 2, len(raw) - 2)
        end if
        return raw
    end function

    ' HOME, and the directory `./studio` was invoked from. Both may be absent —
    ' an unset variable is `unknown`, not "", and string operations raise on it.
    function home_dir()
        return studio_paths.from_os(studio_ui._env_string("HOME"))
    end function

    ' A path under `home`, written from `~`: the inverse of `expand_path`'s
    ' first step, and nothing more. A path elsewhere, or no home, is unchanged.
    function tilde_path(p, home)
        if not is_string(home) then
            return p
        end if
        if home = "" then
            return p
        end if
        if home = "/" then
            return p
        end if
        if p = home then
            return "~"
        end if
        if starts_with(p, home + "/") then
            return "~" + right(p, len(p) - len(home))
        end if
        return p
    end function

    function launch_dir()
        return studio_paths.from_os(studio_ui._env_string("GBASIC_STUDIO_CWD"))
    end function

    function _env_string(name)
        v = env(name)
        if not is_string(v) then
            return ""
        end if
        return v
    end function

    ' Adopt `path` as a project, creating a workspace if none is open — so this,
    ' like New Project, works from a cold start. Studio is otherwise only usable
    ' on directories it made itself, which is the wrong way round for an IDE.
    '
    ' Returns { app, action, detail }, action one of:
    '   "adopted"   — a new project over that directory, named after its last
    '                 segment, and active
    '   "activated" — the directory was already a project here; it was made
    '                 active rather than added twice
    '   "no-folder" — no such directory (a plain file counts too: a project root
    '                 has to be somewhere files can live). The detail is the
    '                 EXPANDED path, because "gdash is not there" about
    '                 `~/development/gdash` blames the folder for a `~` nobody
    '                 expanded
    '   "no-path"   — an empty field, which is a question rather than a failure
    ' ---- the samples ----------------------------------------------------------
    '
    ' A project of small programs that each teach one thing, SHIPPED in
    ' `share/samples/` and OPENED AS A COPY in the home: the shipped set may be
    ' an installed, read-only tree, and a sample is meant to be edited and
    ' broken. The copy is made ONCE and never overwritten -- what someone did
    ' to their samples is theirs.
    '
    ' The files are a CLOSED LIST, as the licences are: gBASIC has no
    ' directory listing to walk, and a list makes the shipped set a visible
    ' edit. `samples_listed` in the runner checks it against the directory.
    function sample_files()
        return [".gstudio.json", "README.md", "01_sections.gbas", "02_tables.gbas",
                "03_errors.gbas", "04_records.gbas", "05_branches.gbas",
                "06_overlays.gbas", "07_sql.sql", "08_lesson.gbas"]
    end function

    function samples_dir()
        v = studio_paths.from_os(env("GBASIC_STUDIO_SHARE"))
        if is_string(v) then
            if v != "" then
                return v + "/samples"
            end if
        end if
        return ""
    end function

    ' Copy the samples into the home if they are not there yet, then open that
    ' copy as a project (or switch to it). A shipped set with a file missing
    ' is REFUSED, named, before anything is written -- half a samples project
    ' would be a set of lessons with pieces missing and no word of it.
    function open_samples(app)
        src = studio_ui.samples_dir()
        if src = "" then
            return { app: app, action: "no-samples", detail: "GBASIC_STUDIO_SHARE is not set" }
        end if
        dst = app.paths.home + "/samples"
        df{file} = dst
        if not exists(df) then
            texts = []
            for each f in studio_ui.sample_files()
                sf{file} = src + "/" + f
                if not exists(sf) then
                    return { app: app, action: "no-samples", detail: src + "/" + f }
                end if
                texts = append(texts, read(sf))
            end for
            persist.ensure_dir(dst)
            i = 0
            for each f in studio_ui.sample_files()
                of{file} = dst + "/" + f
                write(of, texts[i])
                i += 1
            end for
        end if
        a = studio_ui.adopt_folder(app, dst)
        if a.action = "adopted" then
            return { app: a.app, action: "samples-opened", detail: dst }
        end if
        if a.action = "activated" then
            return { app: a.app, action: "samples-opened", detail: dst }
        end if
        return a
    end function

    ' Where Open Folder's chooser starts: the folder typed in the name field
    ' when it is one, else the active project, else home. A typed path that is
    ' not a folder is not an error here -- it only fails to be a start.
    function folder_start(app, typed)
        if trim(typed) != "" then
            p = studio_ui.expand_path(trim(typed), studio_ui.home_dir(), studio_ui.launch_dir())
            d{dir} = p
            if exists(d) then
                return p
            end if
        end if
        ap = studio_ui.work_dir(app)
        if ap != "" then
            return ap
        end if
        return studio_ui.home_dir()
    end function

    function adopt_folder(app, raw)
        if raw = "" then
            return { app: app, action: "no-path", detail: "" }
        end if
        ' Typed by a person, so `~` and a relative path have to mean what they
        ' mean everywhere else. Then canonicalise: the path also arrives from a
        ' command line, with a trailing slash from tab-completion, a "." or a
        ' "..", and the same directory must not adopt twice under two spellings.
        path = studio_docs._canonical(studio_ui.expand_path(raw,
                                                            studio_ui.home_dir(),
                                                            studio_ui.launch_dir()))
        if path = "" then
            return { app: app, action: "no-path", detail: "" }
        end if
        probe{file} = path
        there = exists(probe)
        isdir = false
        if there then
            isdir = studio_docs._is_dir(path)
        end if
        if isdir = false then
            return { app: app, action: "no-folder", detail: path }
        end if
        ws = app.model.workspace
        if ws = nothing then
            app = studio.create_registered_workspace(app, "workspace")
            ws = app.model.workspace
        end if
        ' READ, never written — Open Folder puts nothing in a directory it was
        ' merely pointed at. A project that carries its own name gets to say it,
        ' which is the answer to two checkouts both called `src`; the name lands
        ' when the folder is opened, so editing it in the file shows up the next
        ' time you open the project rather than mid-session.
        spec = studio_projfile.read_spec(path)
        for each pr in ws.projects
            if pr.path = path then
                ' Adding a folder already there is pointing at it: it is
                ' expanded and becomes the tree selection, which is what Git
                ' and New File follow.
                ws = studio_model.open_root(ws, pr.id)
                ws = studio_model.set_selected_path(ws, path)
                if spec.name != "" then
                    ws = studio_model.rename_project(ws, pr.id, spec.name)
                end if
                app = studio.set_workspace(app, ws)
                pr2 = studio_model.project_by_id(ws, pr.id)
                return { app: app, action: "activated", detail: pr.id + " " + pr2.name }
            end if
        end for
        name = studio_ui._leaf(path)
        if spec.name != "" then
            name = spec.name
        end if
        ws = studio_model.add_project(ws, name, path)
        proj = studio_model.last_project(ws)
        ws = studio_model.set_selected_path(ws, path)
        app = studio.set_workspace(app, ws)
        return { app: app, action: "adopted", detail: proj.id + " " + name }
    end function

    ' ---- the project's own file ---------------------------------------------

    ' Write `.gstudio.json` into the active project — the ONLY thing in Studio
    ' that creates it, reached only from the button of the same name. Open
    ' Folder does not write it. New Project writes it only when the box is
    ' ticked. Nothing writes it on save, on exit, or on first run.
    '
    ' Returns { app, action, detail }, action one of:
    '   "project-file" — written; detail is its path
    '   "exists"       — there is one already, and this does not rewrite it
    '   "no-project"   — nothing is open to add it to
    function add_project_file(app, project_id)
        ws = app.model.workspace
        if ws = nothing then
            return { app: app, action: "no-project", detail: "" }
        end if
        ' "" means the active project, which is what the toolbar button has.
        ' The MENU names the project whose row was clicked, so right-clicking
        ' one does not have to make it active first -- a right-click that
        ' silently switched projects changed the browser out from under the
        ' user the moment anything redrew, and the only way to see it had
        ' happened was that the tree jumped.
        want = project_id
        if want = "" then
            want = studio_ui._root_in_focus_id(app)
        end if
        proj = studio_model.project_by_id(ws, want)
        if proj = nothing then
            return { app: app, action: "no-project", detail: "" }
        end if
        ' Pinned by the same seam the run clock uses, so a golden can hold the
        ' shape of a minted id without holding the second it was minted in.
        stamp = app["clock_fixed"]
        if is_unknown(stamp) then
            stamp = to_epoch(now())
        end if
        if stamp = 0 then
            stamp = to_epoch(now())
        end if
        id = studio_projfile.mint_id(proj.path, stamp)
        r = studio_projfile.create(proj.path, { id: id, name: proj.name })
        if not r.ok then
            return { app: app, action: r.reason, detail: r.path }
        end if
        ' This project was filed under its PATH a moment ago and is filed under
        ' its ID from here on, so the anchors have to come with it. Without
        ' this, adding a project file would silently renumber every section in
        ' the project — the STU-3 misattribution, re-entered through a button
        ' whose whole promise is that it changes nothing about your code.
        app = studio_ui._refile_state(app, proj.path, id)
        return { app: app, action: "project-file", detail: r.path }
    end function

    ' Carry a project's state from its path key to its id key.
    '
    ' The old file is LEFT IN PLACE, like the workspace migration: until the
    ' next clean save it is the only copy, and there is no undo for the button
    ' that caused this.
    function _refile_state(app, project_path, id)
        oldk = studio_projects.key_for(project_path, "")
        newk = studio_projects.key_for(project_path, id)
        if oldk = newk then
            return app
        end if
        held = app["pstate"]
        if not is_unknown(held) then
            if held != nothing then
                if held.path = project_path then
                    ' Loaded, and newer than anything on disk. Re-file what is
                    ' in memory and re-point the cache; a read of the old file
                    ' here would lose this session's edits.
                    wrote = studio_projects.save(app.paths.home, newk, held.state)
                    app["pstate"] = { path: project_path, key: newk, state: held.state }
                    return app
                end if
            end if
        end if
        st = studio_projects.open(app.paths.home, oldk)
        if st.key = "" then
            return app
        end if
        empty = false
        if count(st.sections) = 0 then
            if st.branches = nothing then
                if st.overlays = nothing then
                    empty = true
                end if
            end if
        end if
        ' Nothing to carry. Writing an empty state file here would leave a
        ' record about a project Studio has learned nothing about yet.
        if empty then
            return app
        end if
        wrote = studio_projects.save(app.paths.home, newk, st)
        return app
    end function

    ' ---- closing ------------------------------------------------------------

    ' How many open documents hold unsaved text. Closing the window persists the
    ' workspace (which documents were open) but NOT their buffers, so the caller
    ' can say so instead of letting the edits disappear quietly.
    function dirty_count(app)
        n = 0
        for each d in app.dm.docs
            dirty = studio_docs.is_dirty(d)
            if dirty then
                n = n + 1
            end if
        end for
        return n
    end function

    ' ---- refresh ------------------------------------------------------------

    ' "Refresh" = re-read the world. The browser rescans on every render already
    ' (nav_rows calls filetree.scan), so what this adds is the document side:
    ' every open buffer is re-checked against disk under the safe policy — clean
    ' documents reload, dirty ones are flagged as conflicts rather than
    ' overwritten, deleted ones are marked missing.
    '
    ' Returns { app, action, detail }; detail summarises what moved, in a fixed
    ' order so it is assertable.
    function refresh(app)
        cp = studio.checkpoint_documents(app)
        detail = "reloaded=" + join(cp.reloaded, ",") + " conflicts=" + join(cp.conflicts, ",") + " deleted=" + join(cp.deleted, ",")
        return { app: cp.app, action: "refreshed", detail: detail }
    end function

    ' ---- running a section (STU-2E) -----------------------------------------
    '
    ' STU-4 built the execution engine and STU-5A the durable results, and both
    ' have been driven only by smoke modes since: the Run strip existed as a
    ' builder nothing mounted. This is the wiring, and it is the first interaction
    ' that is not instantaneous — a run starts, then continues across GTK timer
    ' ticks — so it needs one thing the others did not: somewhere to keep the
    ' in-flight run.
    '
    ' That is `app.exec`, alongside `app.dm`: live state the app carries and the
    ' shutdown pipeline does not write, because a half-finished child process is
    ' not something to restore into.
    '
    '   app.exec = { doc_id, doc_path, sid, secs, src, session, store }
    '
    ' The section is decided ONCE, when Run is pressed, from the cursor as it was
    ' at that moment — together with the source as it was at that moment. Both are
    ' kept for the rest of the run, because a result is a statement about the text
    ' that ran, not about whatever the user has typed since.

    ' How long a Force Stop gives the child between SIGTERM and giving up on a
    ' polite exit.
    function force_grace()
        return 2
    end function

    ' Which section a 1-based position means, with the gaps filled in.
    '
    ' Section ranges cover the statements, not the whitespace between and after
    ' them, so `section_at` returns nothing for a caret on a file's trailing blank
    ' line — which is exactly where a caret sits after opening a file, and a very
    ' common place for a user to leave it. Refusing there would make Run look
    ' broken for the most ordinary click there is.
    '
    ' So a position outside every section resolves to the section it is at or
    ' after — the blank line between two sections belongs to the one above it,
    ' and a file's trailing blank line to the last section. Above them all, it is
    ' the first. Only a document with no sections at all has no answer.
    '
    ' "The last section" as a blanket fallback was wrong and looked right: an
    ' interior gap is far more common than a trailing one, and it would have sent
    ' every blank line in the file to the bottom of it.
    function section_for(st, source, line1, column1)
        if st = nothing then
            return ""
        end if
        off = studio_sections.offset_of(source, line1, column1)
        hit = studio_sections.section_at(st, off)
        if hit != nothing then
            if hit != "" then
                return hit
            end if
        end if
        best = ""
        best_start = -1
        for each s in st.sections
            if s.status != "stale" then
                if s.start_offset <= off then
                    if s.start_offset >= best_start then
                        best = s.id
                        best_start = s.start_offset
                    end if
                end if
            end if
        end for
        if best != "" then
            return best
        end if
        for each s in st.sections
            if s.status != "stale" then
                return s.id
            end if
        end for
        return ""
    end function

    ' ---- branches (STU-7) ---------------------------------------------------

    ' The branch tree for the workspace. Lives in the workspace record beside the
    ' section anchors, because a branch means nothing without the sections it
    ' points at and the two must be restored together or not at all.
    function branch_tree(app)
        ps = studio_ui.project_state(app)
        return studio_branches.from_persist(ps.state.branches)
    end function

    function set_branch_tree(app, tree)
        ps = studio_ui.project_state(app)
        st = ps.state
        st.branches = studio_branches.to_persist(tree)
        return studio_ui.set_project_state(ps.app, st)
    end function

    ' ---- overlays (STU-9) ---------------------------------------------------

    ' A branch's code overlay, stored in the workspace beside the branch tree for
    ' the same reason the tree sits beside the section anchors: an overlay is
    ' addressed by section id, so it is meaningless without the anchors that give
    ' those ids meaning, and the three must be restored together or not at all.
    function overlays(app)
        ps = studio_ui.project_state(app)
        return studio_overlays.from_persist(ps.state.overlays)
    end function

    function set_overlays(app, ov)
        ps = studio_ui.project_state(app)
        st = ps.state
        st.overlays = studio_overlays.to_persist(ov)
        return studio_ui.set_project_state(ps.app, st)
    end function

    ' Which KIND of branch this is (§9.2) — DERIVED, never stored. A stored kind
    ' is a second source of truth that can disagree with the edits themselves, and
    ' the disagreement would show up as a branch that says "code" and runs the
    ' canonical text.
    function branch_kind(app, branch)
        if branch = "" then
            return "baseline"
        end if
        if studio_overlays.has_any(studio_ui.overlays(app), branch) then
            return "code"
        end if
        return "state"
    end function

    ' The source THIS BRANCH sees: canonical text with the selected chain's
    ' overlay edits projected over it.
    '
    ' Every edit in the chain is projected, not just the selected branch's own —
    ' a branch nested under an overlay branch inherits its parent's code, which is
    ' what "everything below the branch point may diverge" means once the
    ' divergence is code.
    '
    ' The canonical file is not read, written, or touched: the projection is a
    ' value, and the only thing that ever reaches a disk is the temp materialization
    ' the run pipeline already writes.
    function projected_source(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, text: "", applied: [], overlaid: false }
        end if
        ov = studio_ui.overlays(app)
        tree = studio_ui.branch_tree(app)
        edits = []
        for each b in studio_branches.selected_chain(tree, studio_ui.doc_key(doc), v.st)
            for each e in studio_overlays.for_branch(ov, b.id)
                edits = append(edits, e)
            end for
        end for
        if count(edits) = 0 then
            return { app: app, text: doc.content, applied: [], overlaid: false }
        end if
        ok = studio_overlays.applicable(v.st, edits, -1)
        p = studio_overlays.project(doc.content, v.st, ok)
        return { app: app, text: p.text, applied: p.applied, overlaid: true }
    end function

    ' The sections OF THE SOURCE THIS BRANCH SEES.
    '
    ' For a baseline or a state-only branch this is just the canonical outline.
    ' For an overlay branch it is the outline of the projection — and everything
    ' about that branch is then judged against it: which section the caret is in,
    ' which section a run targets, and whether a stored result still describes the
    ' text it ran. Judging an overlay branch's results against CANONICAL sections
    ' would mark every one of them changed the moment the overlay existed, which
    ' is noise dressed as honesty.
    '
    ' Section ids survive the projection because STU-3 re-matches on structural
    ' evidence — kind, name, ancestry, ordinal — and an overlay replaces a
    ' section's body, not its identity. An overlay that renames the function it
    ' replaces is the case where that stops being true, and it shows up honestly:
    ' the id does not re-match, and the run refuses rather than running a
    ' different section under the old id.
    '
    ' CACHED on the app beside the canonical view, and for the same reason: this
    ' runs on every render, and re-parsing a document at cursor-move rate is what
    ' the STU-5A cache exists to prevent. The key is the projected TEXT, which
    ' moves whenever the document, the overlay or the selection does — splicing to
    ' compare is cheap; parsing is not.
    function branch_sections(app)
        v = studio_ui.view_for(app)
        app = v.app
        ps = studio_ui.projected_source(app)
        app = ps.app
        if not ps.overlaid then
            return { app: app, st: v.st, src: ps.text, overlaid: false }
        end if
        cached = app["bview"]
        if not is_unknown(cached) then
            if cached != nothing then
                if cached.src = ps.text then
                    return { app: app, st: cached.st, src: ps.text, overlaid: true }
                end if
            end if
        end if
        bst = studio_sections.refresh(v.st, ps.text)
        app["bview"] = { src: ps.text, st: bst }
        return { app: app, st: bst, src: ps.text, overlaid: true }
    end function

    ' Every conflict in the selected chain's overlay, against the sections as they
    ' are now. Surfaced, never acted on (§9.3).
    function overlay_conflicts(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        out = []
        if doc = nothing then
            return { app: app, problems: out }
        end if
        ov = studio_ui.overlays(app)
        tree = studio_ui.branch_tree(app)
        for each b in studio_branches.selected_chain(tree, studio_ui.doc_key(doc), v.st)
            for each p in studio_overlays.conflicts(v.st, studio_overlays.for_branch(ov, b.id), -1)
                out = append(out, { branch: b.id, name: b.name, section_id: p.section_id,
                                    why: p.why, detail: p.detail })
            end for
        end for
        return { app: app, problems: out }
    end function

    ' The selected chain's bindings, as splice insertions for materialize_text:
    ' each at the LINE START of its branch point's section, so the assignments run
    ' immediately before the code that is allowed to diverge.
    '
    ' Everything above a branch point is shared ancestry — so a binding placed at
    ' the point cannot affect it, which is the model holding rather than a
    ' convention being observed.
    function branch_inserts(app)
        v = studio_ui.view_for(app)
        app = v.app
        if v.st = nothing then
            return { app: app, inserts: [], chain: [] }
        end if
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, inserts: [], chain: [] }
        end if
        tree = studio_ui.branch_tree(app)
        chain = studio_branches.selected_chain(tree, studio_ui.doc_key(doc), v.st)
        inserts = []
        for each b in chain
            text = studio_branches.bindings_text(b)
            if text != "" then
                sec = studio_sections.section_by_id(v.st, b.point)
                if sec != nothing then
                    off = studio_session._line_start(doc.content, sec.start_offset)
                    inserts = append(inserts, { offset: off, text: text })
                end if
            end if
        end for
        return { app: app, inserts: inserts, chain: chain }
    end function

    ' Which branch a run belongs to — the innermost selected one, or "" for the
    ' baseline. A result records it so siblings do not share one history.
    function active_branch(app)
        bi = studio_ui.branch_inserts(app)
        n = count(bi.chain)
        if n = 0 then
            return { app: bi.app, id: "", name: "" }
        end if
        b = bi.chain[n - 1]
        return { app: bi.app, id: b.id, name: b.name }
    end function

    ' ---- the inline selector's row model (§9.1) -----------------------------
    '
    ' Mutually-exclusive inline buttons at the branch point, exactly one selected,
    ' plus a "+" to make another. Derived ONCE like the browser's rows, and both
    ' the renderer and the click dispatcher consume the same array — a second,
    ' independently-derived list would drift the moment a branch was added
    ' between a render and a click.
    '
    ' The BASELINE is always first and always present: it is the document as
    ' written, with no bindings, and it is what a point falls back to. Without a
    ' row for it there would be no way back from a branch.
    function branch_rows(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, rows: [], point: "" }
        end if
        if v.sid = "" then
            return { app: app, rows: [], point: "" }
        end if
        tree = studio_ui.branch_tree(app)
        sel = studio_branches.selected_at(tree, v.sid)
        rows = []
        ov = studio_ui.overlays(app)
        rows = append(rows, { kind: "baseline", id: "", label: "Baseline",
                              selected: sel = "", stale: false,
                              overlay: 0, conflicts: 0 })
        for each b in studio_branches.at_point(tree, studio_ui.doc_key(doc), v.sid)
            ' STU-9: a code-overlay branch is VISIBLY MARKED experimental (§9.2),
            ' and its unresolved conflicts are marked beside it (§9.3). Both are
            ' counted from the edits themselves rather than stored, so a branch
            ' cannot claim a kind its contents do not have.
            edits = studio_overlays.for_branch(ov, b.id)
            rows = append(rows, { kind: "branch", id: b.id, label: b.name,
                                  selected: sel = b.id,
                                  stale: studio_branches.is_stale(tree, b, v.st),
                                  overlay: count(edits),
                                  conflicts: count(studio_overlays.conflicts(v.st, edits, -1)) })
        end for
        rows = append(rows, { kind: "add", id: "", label: "+", selected: false, stale: false,
                              overlay: 0, conflicts: 0 })
        return { app: app, rows: rows, point: v.sid }
    end function

    ' A branch row AS ONE STRING: the selection mark, the name, the overlay
    ' mark, and the staleness note.
    '
    ' MOVED OUT OF THE SHELL, where it was composed inline -- which made it a
    ' rendering decision in a view, and the interaction rule puts decisions
    ' here. It is also the `row_label` rule: two shells render this now, and
    ' two independent compositions of one row is how they drift. The string is
    ' unchanged, which is why no golden moved.
    function branch_line(r)
        mark = "   "
        if r.selected then
            mark = " * "
        end if
        text = mark + r.label + studio_ui.overlay_mark(r)
        if r.stale then
            text = text + "   [ancestry changed]"
        end if
        return text
    end function

    ' Click row `index` of what was rendered. `name` is the header field, which
    ' names a new branch the way it names a new file.
    function activate_branch_row(app, rows, index, name)
        if index < 0 then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        if index >= count(rows) then
            return { app: app, action: "out-of-range", detail: "" }
        end if
        br = studio_ui.branch_rows(app)
        app = br.app
        point = br.point
        if point = "" then
            return { app: app, action: "no-section", detail: "" }
        end if
        row = rows[index]
        tree = studio_ui.branch_tree(app)
        if row.kind = "baseline" then
            tree = studio_branches.clear_point(tree, point)
            return { app: studio_ui.set_branch_tree(app, tree), action: "baseline", detail: point }
        end if
        if row.kind = "add" then
            doc = studio_docs.active_doc(app.dm)
            v = studio_ui.view_for(app)
            app = v.app
            nm = trim(name)
            if nm = "" then
                nm = "Branch " + (count(studio_branches.at_point(tree, studio_ui.doc_key(doc), point)) + 1)
            end if
            ' A new branch nests under whatever is selected ABOVE this point, so
            ' making one inside a branch keeps it inside that branch.
            parent = ""
            chain = studio_branches.selected_chain(tree, studio_ui.doc_key(doc), v.st)
            for each c in chain
                if c.point != point then
                    parent = c.id
                end if
            end for
            a = studio_branches.add(tree, studio_ui.doc_key(doc), point, nm, parent, v.st)
            tree = studio_branches.select(a.tree, a.id).tree
            return { app: studio_ui.set_branch_tree(app, tree), action: "branched", detail: a.id + " " + nm }
        end if
        tree = studio_branches.select(tree, row.id).tree
        return { app: studio_ui.set_branch_tree(app, tree), action: "on-branch", detail: row.id }
    end function

    ' Bind the header field's `name = value` onto the selected branch. The field
    ' carries both because a binding IS a name and a value, and a second field
    ' would be a second thing to explain.
    function bind_selected(app, text)
        br = studio_ui.branch_rows(app)
        app = br.app
        if br.point = "" then
            return { app: app, action: "no-section", detail: "" }
        end if
        tree = studio_ui.branch_tree(app)
        id = studio_branches.selected_at(tree, br.point)
        if id = "" then
            return { app: app, action: "no-branch", detail: "" }
        end if
        eq = find(text, "=")
        if eq = nothing then
            return { app: app, action: "invalid", detail: "write it as name = value" }
        end if
        nm = trim(mid(text, 0, eq))
        val = trim(mid(text, eq + 1, len(text) - eq - 1))
        r = studio_branches.bind(tree, id, nm, val)
        if r.action != "bound" then
            return { app: app, action: r.action, detail: r.detail }
        end if
        return { app: studio_ui.set_branch_tree(app, r.tree), action: "bound", detail: nm + " = " + val }
    end function

    ' One line naming the selected branch, for the strip.
    ' The experimental marking, in one place so the selector, the run strip and
    ' the goldens cannot word it differently. A branch carrying code is not just
    ' another branch — it is running something that is not in your file, and the
    ' design requires that to be visible rather than inferable (§9.2).
    function overlay_mark(r)
        if r.overlay = 0 then
            return ""
        end if
        mark = " [experimental: " + r.overlay + " section(s)]"
        if r.conflicts > 0 then
            mark = mark + " [" + r.conflicts + " conflict(s)]"
        end if
        return mark
    end function

    function branch_label(app)
        br = studio_ui.branch_rows(app)
        app = br.app
        if br.point = "" then
            return "branch: (none)"
        end if
        for each r in br.rows
            if r.selected then
                if r.kind = "baseline" then
                    return "branch: baseline"
                end if
                line = "branch: " + r.label + studio_ui.overlay_mark(r)
                if r.stale then
                    line = line + " [ancestry changed]"
                end if
                return line
            end if
        end for
        return "branch: baseline"
    end function

    ' Start a run for the active document's section at (line0, column0).
    '
    ' The position arrives in the EDITOR's units — GtkSourceView counts lines and
    ' columns from 0, the section engine counts from 1 — and the conversion lives
    ' here rather than in the handler, so it is a tested line rather than a thing
    ' someone has to remember at the widget boundary.
    '
    ' Returns { app, action, detail, active }, action one of:
    '   "running"    — the child is up; the caller should start polling
    '   "refused"    — Studio declined (an ambiguous or unparseable section)
    '   "failed"     — materialize or launch failed
    '   "busy"       — a run is already in flight; stop it first
    '   "none"       — no document open
    '   "no-section" — the cursor is not inside anything runnable
    '   "no-parse"   — there are no sections because the file does not parse,
    '                  which is a different fact and a different fix
    '   "not-gbasic" — a supporting file (README, JSON, Makefile). Studio opens
    '                  these on purpose; it cannot run them
    function run_section(app, line0, column0)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "", active: false }
        end if
        ex = app["exec"]
        if not is_unknown(ex) then
            if ex != nothing then
                busy = studio_session.is_active(ex.session)
                if busy then
                    return { app: app, action: "busy", detail: ex.session.state, active: false }
                end if
            end if
        end if

        ' The SAME section state the panes are showing, not a fresh derivation.
        ' Two derivations of one document can disagree about which section is
        ' which after an edit, and a run recorded against an id the pane does not
        ' use is a result nobody can find.
        vw = studio_ui.view_for(app)
        app = vw.app
        st = vw.st
        ' Before anything is derived from it: a supporting file has no sections
        ' to run, and saying so by its NAME is the difference between a refusal
        ' and a puzzle.
        gb = studio_ui.is_gbasic(doc.path)
        sq = studio_ui.is_sql(doc.path)
        if not gb then
            if not sq then
                return { app: app, action: "not-gbasic", detail: doc.path, active: false }
            end if
        end if
        sid = studio_ui.section_for(st, doc.content, line0 + 1, column0 + 1)
        if sid = "" then
            ' A `.sql` document has no parser that can fail -- the scanner
            ' always answers -- so there is exactly one reason there is no cell
            ' at the caret: the file holds no statements. The gBASIC branch
            ' below has to tell that apart from a file that did not parse, and
            ' answering `no-parse` about SQL would name a diagnostic that
            ' cannot exist.
            if sq then
                return { app: app, action: "no-section", detail: "", active: false }
            end if
            ' "the cursor is not inside a runnable section" is TRUE and useless
            ' when the reason there are no sections is that the file does not
            ' parse: the cursor is plainly inside a function, and it is the
            ' PARSER that could not find one. Blaming the cursor sends the user
            ' to move it, which cannot help.
            parsed = studio_ui.parses(st)
            if not parsed then
                return { app: app, action: "no-parse",
                         detail: studio_ui.first_diagnostic(st), active: false }
            end if
            return { app: app, action: "no-section", detail: "", active: false }
        end if

        ' From here the two document types part company: a SQL cell runs ALONE,
        ' so almost nothing below applies to it.
        if sq then
            return studio_ui._run_sql(app, doc, st, sid)
        end if

        sess = studio_session.create(doc.id, app.paths.home + "/scratch")
        ' A project may say which gBASIC it is meant to run under. That is the
        ' one thing `.gstudio.json` carries that CHANGES what a run does, and it
        ' is why the file travels: a project pinned to 0.1.0-rc3 runs under
        ' rc3 on whoever's machine, rather than under whatever their shell
        ' happened to export. Read here rather than at launch because the answer
        ' is per PROJECT and a window holds several.
        pin = studio_projfile.read_spec(studio_ui.project_path_for(app, doc))
        if pin.interpreter != "" then
            sess.interpreter = pin.interpreter
        end if
        if pin.gbasic_path != "" then
            ' REPLACES GBASIC_PATH rather than prepending to it. A pin that the
            ' ambient environment could still reach around is not a pin, and
            ' the child would otherwise inherit Studio's own `lib:` — this
            ' repository's libraries, on the search path of the user's program.
            sess.env = { GBASIC_PATH: pin.gbasic_path }
        end if
        ' The same test seam the headless session cases use: with the clock pinned,
        ' a result's timestamps are reproducible and a golden can hold them.
        fixed = app["clock_fixed"]
        if not is_unknown(fixed) then
            sess.clock_fixed = fixed
        end if
        ' STU-7: the selected chain's bindings go into the materialized prefix.
        bi = studio_ui.branch_inserts(app)
        app = bi.app
        sess.binds = bi.inserts
        ab0 = studio_ui.active_branch(app)
        app = ab0.app
        sess.branch = ab0.id
        ' STU-8: the recognition table the variable epilogue is compiled against.
        ' It is derived from the registry, so a run only pays for the deeper
        ' capture when some library actually registered a viewer.
        sess.detail_rules = studio_viewers.capture_rules(studio_ui.viewers_of(app))
        ' STU-8: if this run was asked for by a table fetch, it also writes that
        ' variable's rows out. Set on the app rather than passed in, because the
        ' run is started through the SAME function the Run button uses — one run
        ' path, so an export can never be taken by a run that differs from the
        ' one the user sees results from.
        tf = app["table_fetch"]
        if not is_unknown(tf) then
            if tf != nothing then
                sess.table = { name: tf.name, path: tf.path, cap: studio_table.export_cap(), chunk: studio_table.export_chunk(), stamp: tf.stamp }
            end if
        end if
        ' STU-9: an overlay branch runs its PROJECTION, not the file. The canonical
        ' document is never written and never re-read here — the projection is a
        ' value, and the only thing that reaches a disk is the temp materialization
        ' the run pipeline already writes for every run.
        bs = studio_ui.branch_sections(app)
        app = bs.app
        run_st = bs.st
        run_src = bs.src
        if bs.overlaid then
            if studio_sections.section_by_id(run_st, sid) = nothing then
                ' The section the caret is in does not survive this branch's
                ' overlay. Running "the nearest thing" would run different code
                ' under the id the results are filed against.
                return { app: app, action: "refused", detail: "this branch's overlay replaces the section at the cursor with something that is not a section any more", active: false }
            end if
        end if
        live = studio_ui.is_live(app, doc.id)
        if live then
            ' Branches and overlays are built on replay: a binding is spliced
            ' into a replayed prefix and an overlay is a projection of the
            ' whole file, and a live run has neither. Refused by name rather
            ' than run as something else.
            if count(sess.binds) > 0 or bs.overlaid then
                return { app: app, action: "live-branch", detail: ab0.name, active: false }
            end if
            if sess.table.name != "" then
                return { app: app, action: "live-fetch", detail: sess.table.name, active: false }
            end if
            rl = studio_session.run_live(sess, studio_ui.kernel_of(app, doc.id), run_st, run_src, sid, doc.path)
            sess = rl.session
            app = studio_ui._set_kernel(app, doc.id, rl.k)
        else
            sess = studio_session.run(sess, run_st, run_src, sid)
        end if

        ab = studio_ui.active_branch(app)
        app = ab.app
        app.exec = { doc_id: doc.id, doc_path: doc.path, sid: sid, secs: run_st,
                     branch: ab.id, branch_name: ab.name,
                     src: run_src, session: sess, live: live,
                     store: studio_results.open(app.paths.home, doc.path) }
        act = sess.state
        detail = sid
        if sess.state = "refused" then
            detail = sess.message
        end if
        if sess.state = "failed" then
            detail = sess.message
        end if
        active = studio_session.is_active(sess)
        return { app: app, action: act, detail: detail, active: active }
    end function

    ' Run, then move on: the caret goes to the first line of the next section
    ' in the file, as a notebook's Shift+Enter moves to the next cell. Only
    ' when the run started; a refusal leaves the caret where the reason is.
    ' Answers run_section's record plus `caret`, 1-based, or nothing at the
    ' last section.
    function run_and_advance(app, line0, column0)
        r = studio_ui.run_section(app, line0, column0)
        r.caret = nothing
        if not r.active then
            return r
        end if
        app = r.app
        ex = app.exec
        here = studio_sections.section_by_id(ex.secs, ex.sid)
        if here = nothing then
            return r
        end if
        best = nothing
        for each sec in ex.secs.sections
            if sec.start_line > here.end_line then
                if best = nothing then
                    best = sec
                else
                    if sec.start_line < best.start_line then
                        best = sec
                    end if
                end if
            end if
        end for
        if best != nothing then
            r.caret = { line: best.start_line, column: best.start_column }
        end if
        return r
    end function

    ' Run one SQL cell.
    function _run_sql(app, doc, st, sid)
        sec = studio_sections.section_by_id(st, sid)
        if sec = nothing then
            return { app: app, action: "no-section", detail: "", active: false }
        end if
        return studio_ui._launch_sql(app, doc, st, [sec])
    end function

    ' Run every cell in the document, in order, against ONE connection.
    '
    ' This is the case the single-cell path deliberately is not. A cell on its
    ' own runs alone because the DATABASE holds the state a replay would have
    ' rebuilt; a whole-file run is the user saying they want that state built
    ' from the top -- a schema rebuilt from nothing, or a transaction whose
    ' `begin` and `commit` are different cells and only mean anything to one
    ' session. So it is one child and one connection, not N children: connecting
    ' per cell would roll a transaction back before its second statement
    ' arrived.
    '
    ' It STOPS where a statement fails, because gBASIC cannot catch a raise and
    ' a database error is one. That is the right behaviour to have fallen into
    ' rather than a limitation worked around: a rebuild whose third statement
    ' fails has no business running the fourth, and the diagnostic names the
    ' line it stopped at.
    '
    ' Offered only for `.sql`. A gBASIC document has Run Section, which already
    ' replays everything above the caret -- a second button meaning almost the
    ' same thing would be one more control to tell apart, and §18 asks Studio to
    ' stay quiet about what a user is not using.
    function run_all(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "", active: false }
        end if
        if not studio_ui.is_sql(doc.path) then
            return { app: app, action: "not-sql", detail: doc.path, active: false }
        end if
        ex = app["exec"]
        if not is_unknown(ex) then
            if ex != nothing then
                busy = studio_session.is_active(ex.session)
                if busy then
                    return { app: app, action: "busy", detail: ex.session.state, active: false }
                end if
            end if
        end if
        vw = studio_ui.view_for(app)
        app = vw.app
        st = vw.st
        secs = []
        for each sec in st.sections
            if sec.status != "stale" then
                secs = append(secs, sec)
            end if
        end for
        if count(secs) = 0 then
            return { app: app, action: "no-cells", detail: "", active: false }
        end if
        ' Filed against the LAST cell: that is where a run which got all the way
        ' through ended, and what its capture describes. A run that stopped
        ' early says so through the attribution, which names the cell it stopped
        ' at -- two different facts, kept apart.
        return studio_ui._launch_sql(app, doc, st, secs)
    end function

    ' Launch a SQL run of `secs`. Each of them gets a result of its own.
    '
    ' The shape of this is deliberately the same as the tail of `run_section`,
    ' and the differences are the whole of what "SQL" means to Studio:
    '
    '   * no branch BINDINGS. A branch injects assignments into a replayed
    '     prefix, and there is no materialized prefix here -- the connection is
    '     the continuity. The branch ID is still carried, because a result has
    '     to say which branch it belongs to however it was produced.
    '   * no overlay projection. An overlay replaces a SECTION of gBASIC source
    '     with alternate text; cells are run from the document as it stands.
    '   * no table fetch. `fetch_table` re-runs a section to export a variable,
    '     and for SQL "run it again with a bigger limit" is a sentence about the
    '     user's own statement, not about the machinery. Left out rather than
    '     half-wired.
    '
    ' Everything that IS the same goes through the same code: the child, the
    ' poll loop, Stop, the variable capture, the durable result, and the
    ' project's interpreter pin -- a generated program is still one of this
    ' project's programs, and a project pinned to a particular gBASIC meant
    ' that one.
    function _launch_sql(app, doc, st, secs)
        ' Which database, before anything is generated. Every refusal is
        ' returned under its OWN name so the status line says which of the five
        ' things is wrong rather than "cannot run".
        c = studio_ui.sql_connection(app, doc)
        if not c.ok then
            return { app: app, action: c.why, detail: c.name, active: false }
        end if
        ' The one place the VALUE is held. It goes into the child's environment
        ' and nowhere else -- not into the program text, not into `app.exec`,
        ' not into the record the panes print.
        cred = studio_ui.sql_credential(app, doc)
        if c.conn.driver = "odbc" then
            if not studio_sql.odbc_password_ok(cred.value) then
                return { app: app, action: "bad-password", detail: c.name, active: false }
            end if
        end if
        cells = []
        for each sec in secs
            ' COUNT, not an end offset. `byte_slice(s, at, count)` is documented
            ' and every offset in this codebase is half-open, so passing
            ' `end_offset` straight through reads as correct and silently
            ' returns the rest of the file.
            sql = byte_slice(doc.content, sec.start_offset, sec.end_offset - sec.start_offset)
            tier = "write"
            if has(sec, "sql_tier") then
                tier = sec.sql_tier
            end if
            cells = append(cells, { sql: sql, tier: tier,
                                    line: sec.start_line, column: sec.start_column })
        end for
        sess = studio_session.create(doc.id, app.paths.home + "/scratch")
        pin = studio_projfile.read_spec(studio_ui.project_path_for(app, doc))
        if pin.interpreter != "" then
            sess.interpreter = pin.interpreter
        end if
        ' ONE record, because `process.start`'s env merges over the inherited
        ' environment as a whole -- two assignments to `session.env` would mean
        ' the second silently dropping the first, and a pinned `gbasic_path`
        ' quietly lost on every run that has a password is exactly the kind of
        ' failure this codebase keeps meeting.
        envr = {}
        if pin.gbasic_path != "" then
            envr.GBASIC_PATH = pin.gbasic_path
        end if
        if cred.value != "" then
            envr[studio_sql.password_var()] = cred.value
        end if
        if count(keys(envr)) > 0 then
            ' Left as `nothing` when there is none: `process.start` validates
            ' the `env` option whenever the KEY is present, and `nothing` is not
            ' a record, so passing it always would raise on every run that pins
            ' nothing -- which is nearly all of them.
            sess.env = envr
        end if
        fixed = app["clock_fixed"]
        if not is_unknown(fixed) then
            sess.clock_fixed = fixed
        end if
        sess.detail_rules = studio_viewers.capture_rules(studio_ui.viewers_of(app))
        ab = studio_ui.active_branch(app)
        app = ab.app
        sess.branch = ab.id
        ' The marker has to exist BEFORE the program is generated, because the
        ' program contains it: every statement calls the reporter, and the
        ' reporter prints the marker. `run_program` mints one only when the
        ' session has none, so the gBASIC path is untouched.
        sess.vars_marker = studio_session.vars_marker_for(sess)
        prelude = studio_session.cell_epilogue(sess.vars_marker, sess.detail_rules)
        pw = studio_sql.password_expr(c.conn.driver, cred.value)
        fp = studio_sql.file_program(c.conn, cells, studio_session.vars_prefix(), prelude, pw)
        ids = []
        for each sec in secs
            ids = append(ids, sec.id)
        end for
        sess = studio_session.run_program(sess, st, ids, fp.text, fp.marks)

        ' The SAME record the gBASIC path builds, field for field. Everything
        ' downstream -- tick_run, the run strip, the results pane, Stop --
        ' reads it, and a second shape here would be a second thing for each of
        ' them to know about.
        app.exec = { doc_id: doc.id, doc_path: doc.path, sid: sess.section_id, secs: st,
                     branch: ab.id, branch_name: ab.name,
                     src: doc.content, session: sess,
                     store: studio_results.open(app.paths.home, doc.path) }
        act = sess.state
        detail = sess.section_id
        if sess.state = "refused" then
            detail = sess.message
        end if
        if sess.state = "failed" then
            detail = sess.message
        end if
        return { app: app, action: act, detail: detail,
                 active: studio_session.is_active(sess) }
    end function

    ' Advance an in-flight run one step. The caller polls this on a timer and stops
    ' when `active` comes back false.
    '
    ' The run becoming a durable RESULT happens here, on the one tick that sees it
    ' end — not in the handler, and not on a later redraw, because "the run
    ' finished" happens exactly once and recording it twice would be two rows in
    ' the history for one execution.
    function tick_run(app)
        ex = app["exec"]
        if is_unknown(ex) then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if ex = nothing then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if studio_ui._ex_live(ex) then
            tl = studio_session.tick_live(ex.session, studio_ui.kernel_of(app, ex.doc_id))
            ex.session = tl.session
            app = studio_ui._set_kernel(app, ex.doc_id, tl.k)
        else
            ex.session = studio_session.tick(ex.session)
        end if
        still = studio_session.is_active(ex.session)
        if still then
            app.exec = ex
            return { app: app, action: "running", detail: ex.sid, active: true }
        end if
        ex.session = studio_session.finalize(ex.session, ex.secs, ex.src)
        ' `finalize` may have MOVED which cell this run belongs to -- a
        ' whole-file run that stopped at the third of five is filed there and
        ' not at the fifth it was aimed at. `ex.sid` follows, so the strip and
        ' the session agree about which cell they are talking about.
        ex.sid = ex.session.section_id
        home = app.paths.home
        ' A SQL run files ONE RESULT PER CELL: every statement reported itself
        ' as it completed, so the run that rebuilt a schema leaves a result
        ' under each of the statements that did it, rather than one under the
        ' last. That is the notebook picture, and it is why the panes -- which
        ' follow the caret -- have something to show wherever the caret lands.
        if count(ex.session.cell_ids) > 0 then
            for each one in studio_session.to_results(ex.session, ex.secs)
                ex.store = studio_results.add_result(home, ex.store, one)
            end for
        else
            ex.store = studio_results.add_result(home, ex.store, studio_session.to_result(ex.session, ex.secs))
        end if
        save_result = studio_results.save(home, ex.store)
        app.exec = ex
        ' The panes read through app.view's cached store, and that store has just
        ' gained a result. Handing over the one we already have in memory beats
        ' re-reading the file we only just wrote.
        v = app["view"]
        if not is_unknown(v) then
            if v != nothing then
                if v.doc_path = ex.doc_path then
                    v.store = ex.store
                    app.view = v
                end if
            end if
        end if
        ' A whole-file run that stopped early says WHERE, in the user's own line
        ' numbers. "finished sec-3" is a true sentence about an id that appears
        ' nowhere on screen, and the message itself is in the Errors pane --
        ' which is keyed to the CARET (STU-5A'), so until the caret is in that
        ' statement the pane says nothing. The status line is therefore the one
        ' place that can say where to go.
        if ex.session.multi then
            if not ex.session.success then
                ln = studio_ui._stopped_line(ex)
                if ln > 0 then
                    return { app: app, action: "ran-stopped", detail: string(ln), active: false }
                end if
            end if
        end if
        return { app: app, action: "ran", detail: ex.sid + " " + ex.session.state, active: false }
    end function

    ' The DOCUMENT line of the cell a run ended at, or 0 when there is no
    ' saying. Read off the sections the run was launched against, not off the
    ' document as it is now: the user may have typed since.
    function _stopped_line(ex)
        sec = studio_sections.section_by_id(ex.secs, ex.session.section_id)
        if sec = nothing then
            return 0
        end if
        return sec.start_line
    end function

    ' Ask the child to stop (SIGTERM). It may not go; polling continues either way
    ' and `unresponsive` is a state the strip shows rather than hides.
    function stop_run(app)
        ex = app["exec"]
        if is_unknown(ex) then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if ex = nothing then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        running = studio_session.is_active(ex.session)
        if running = false then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if studio_ui._ex_live(ex) then
            sl = studio_session.stop_live(ex.session, studio_ui.kernel_of(app, ex.doc_id))
            ex.session = sl.session
            app = studio_ui._set_kernel(app, ex.doc_id, sl.k)
        else
            ex.session = studio_session.request_stop(ex.session)
        end if
        app.exec = ex
        return { app: app, action: "stopping", detail: ex.sid, active: studio_session.is_active(ex.session) }
    end function

    ' Esc (the Run menu's Stop): a stop, and a SECOND press, while the run is
    ' still stopping, a force stop -- the order the terminal notebook gives
    ' Esc too (Matthew, 2026-12-01). With nothing running it is "idle" and the
    ' adapter does nothing, so Esc keeps whatever else it does.
    function stop_key(app)
        ex = app["exec"]
        if is_unknown(ex) then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if ex = nothing then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if not studio_session.is_active(ex.session) then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if ex.session.state = "stopping" or ex.session.state = "unresponsive" then
            return studio_ui.force_stop_run(app)
        end if
        return studio_ui.stop_run(app)
    end function

    ' Stop it and do not take no for an answer.
    function force_stop_run(app)
        ex = app["exec"]
        if is_unknown(ex) then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if ex = nothing then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        running = studio_session.is_active(ex.session)
        if running = false then
            return { app: app, action: "idle", detail: "", active: false }
        end if
        if studio_ui._ex_live(ex) then
            fl = studio_session.force_live(ex.session, studio_ui.kernel_of(app, ex.doc_id), studio_ui.force_grace())
            ex.session = fl.session
            app = studio_ui._set_kernel(app, ex.doc_id, fl.k)
        else
            ex.session = studio_session.force_stop(ex.session, studio_ui.force_grace())
        end if
        app.exec = ex
        return { app: app, action: "forced", detail: ex.sid, active: studio_session.is_active(ex.session) }
    end function

    ' ---- Find and Replace ---------------------------------------------------
    '
    ' What each press in the Find window MEANS (the engine is `studio_find`).
    ' The editor's selection comes in as 1-based caret positions -- what
    ' `ui.selection` and `ui.caret` answer -- and goes out the same way, so the
    ' adapter selects (`ui.select_text`), replaces as ONE undoable step
    ' (`ui.replace_text`) and highlights (`ui.highlight_text`) with no
    ' arithmetic of its own. The model is edited in step, as a step break's
    ' insert is: the redraw then finds the editor already holding the model's
    ' text and writes nothing, which is what keeps Ctrl+Z working.

    ' The options last used, or Notepad++'s defaults. Kept on the app, in
    ' memory: a search is about this sitting.
    function find_options(app)
        o = app["find_opts"]
        if is_unknown(o) then
            return studio_find.default_options()
        end if
        return o
    end function

    function set_find_options(app, o)
        app.find_opts = o
        return app
    end function

    ' The options as the window's form holds them: the same record, with the
    ' mode as the words the drop-down SHOWS rather than its id, since a
    ' `choice` holds the text it displays.
    function find_form(o)
        f = o
        f.mode = studio_find.mode_label(o.mode)
        f.op = studio_find.op_label(o.op)
        f.apply_to = studio_find.scope_label(o.apply_to)
        return f
    end function

    function find_from_form(f)
        o = studio_find.default_options()
        for each k in keys(o)
            if has(f, k) then
                o[k] = f[k]
            end if
        end for
        for each m in studio_find.modes()
            if studio_find.mode_label(m) = f.mode then
                o.mode = m
            end if
        end for
        for each x in studio_find.ops()
            if studio_find.op_label(x) = f.op then
                o.op = x
            end if
        end for
        for each x in studio_find.scopes()
            if studio_find.scope_label(x) = f.apply_to then
                o.apply_to = x
            end if
        end for
        return o
    end function

    ' A selection { line, column, line2, column2 } (or a caret, line2/column2
    ' absent) as codepoint offsets { start, end } in `text`.
    function _sel_offsets(text, sel)
        starts = studio_find.line_starts(text)
        if sel = nothing then
            return { start: 0, end: 0 }
        end if
        a = studio_ui._off(starts, sel.line, sel.column)
        b = a
        if has(sel, "line2") then
            b = studio_ui._off(starts, sel.line2, sel.column2)
        end if
        if b < a then
            t = a
            a = b
            b = t
        end if
        return { start: a, end: b }
    end function

    function _off(starts, line, column)
        li = line - 1
        if li < 0 then
            li = 0
        end if
        if li >= count(starts) then
            li = count(starts) - 1
        end if
        return starts[li] + column - 1
    end function

    function _plural_es(n)
        if n = "1" then
            return ""
        end if
        return "es"
    end function

    function _range(m)
        return { line: m.line, column: m.column, line2: m.line2, column2: m.column2 }
    end function

    ' The active document and the compiled search, or a refusal by name.
    function _find_setup(app, o)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { ok: false, why: "none", detail: "" }
        end if
        c = studio_find.compile(o)
        if not c.ok then
            return { ok: false, why: c.why, detail: c.detail }
        end if
        return { ok: true, doc: doc, re: c.re, why: "", detail: "" }
    end function

    function _find_refused(app, f)
        return { app: app, action: f.why, detail: f.detail, select: nothing,
                 edits: [], highlight: nothing }
    end function

    ' `within` for In selection: the selection itself, or the whole text when
    ' the box is off or nothing is selected (Notepad++ greys the box out then;
    ' here it simply means the whole document).
    function _within(o, text, sel)
        if not o.in_selection then
            return nothing
        end if
        w = studio_ui._sel_offsets(text, sel)
        if w.start = w["end"] then
            return nothing
        end if
        return w
    end function

    ' Find Next (or previous, with `backward`). Answers `select`, the range to
    ' show, or a refusal: `find-none` when there is no match, `find-wrapped`
    ' when it went round the end to find one.
    function find_next(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return studio_ui._find_refused(app, f)
        end if
        all = studio_find.matches(f.doc.content, f.re, nothing)
        here = studio_ui._sel_offsets(f.doc.content, sel)
        n = studio_find.next_match(all, here, o.backward, o.wrap)
        if not n.found then
            return { app: app, action: "find-none", detail: o.what, select: nothing,
                     edits: [], highlight: nothing }
        end if
        act = "found"
        if n.wrapped then
            act = "find-wrapped"
        end if
        return { app: app, action: act, detail: n.match.line + ":" + n.match.column,
                 select: studio_ui._range(n.match), edits: [], highlight: nothing }
    end function

    ' Count, in the document or the selection.
    function find_count(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return studio_ui._find_refused(app, f)
        end if
        all = studio_find.matches(f.doc.content, f.re, studio_ui._within(o, f.doc.content, sel))
        return { app: app, action: "find-count", detail: string(count(all)), select: nothing,
                 edits: [], highlight: nothing }
    end function

    ' Mark All: every match highlighted, nothing selected or changed.
    function mark_all(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return studio_ui._find_refused(app, f)
        end if
        all = studio_find.matches(f.doc.content, f.re, studio_ui._within(o, f.doc.content, sel))
        ranges = []
        for each m in all
            ranges = append(ranges, studio_ui._range(m))
        end for
        return { app: app, action: "find-marked", detail: string(count(all)), select: nothing,
                 edits: [], highlight: ranges }
    end function

    ' Clear Marks: Find's marks AND a range shown to you, in the active file.
    function clear_marks(app)
        d = studio_docs.active_doc(app.dm)
        if d != nothing then
            app = studio_ui.set_marks(app, d.id, [])
            app = studio_ui._unshow(app, d.id)
        end if
        return { app: app, action: "find-unmarked", detail: "", select: nothing,
                 edits: [], highlight: [] }
    end function

    ' ---- what an editor highlights: Find's marks and a range shown ---------
    '
    ' gBASIC keeps ONE highlight list per editor and replaces it whole, so the
    ' two sources are kept here, per document, and sent together
    ' (`highlights_for`); a shown range also wears the margin's `note` mark,
    ' which is how it looks different from a search mark.

    function set_marks(app, doc_id, ranges)
        mk = default(app["marked"], {})
        mk[doc_id] = ranges
        app["marked"] = mk
        return app
    end function

    function _unshow(app, doc_id)
        sh = default(app["shown"], {})
        out = {}
        for each k in keys(sh)
            if k != doc_id then
                out[k] = sh[k]
            end if
        end for
        app["shown"] = out
        return app
    end function

    ' The range shown in a document, { line, line2 } 1-based, or nothing --
    ' and nothing once those lines were edited: a highlight on text that has
    ' changed under it would point at something else.
    function shown_range(app, doc)
        if doc = nothing then
            return nothing
        end if
        s = default(app["shown"], {})[doc.id]
        if is_unknown(s) then
            return nothing
        end if
        lines = split(doc.content, "\n")
        if s.line2 > count(lines) then
            return nothing
        end if
        if join(slice(lines, s.line - 1, s.line2 - s.line + 1), "\n") != s.text then
            return nothing
        end if
        return s
    end function

    ' Everything an editor should highlight, as `ui.highlight_text` ranges.
    function highlights_for(app, doc)
        if doc = nothing then
            return []
        end if
        out = []
        for each r in default(default(app["marked"], {})[doc.id], [])
            out = append(out, r)
        end for
        s = studio_ui.shown_range(app, doc)
        if s != nothing then
            last = split(doc.content, "\n")[s.line2 - 1]
            out = append(out, { line: s.line, column: 1, line2: s.line2, column2: len(last) + 1 })
        end if
        return out
    end function

    ' The margin's `note` lines for a shown range (1-based), or [].
    function shown_lines(app, doc)
        s = studio_ui.shown_range(app, doc)
        if s = nothing then
            return []
        end if
        out = []
        i = s.line
        while i <= s.line2
            out = append(out, i)
            i = i + 1
        end while
        return out
    end function

    ' SHOW CODE (Matthew, 2026-12-08: "bring up a code file in a tab, show
    ' and highlight a line or section of code for me to see"): the file
    ' opened in a tab of the workspace in front, the caret at `line`, lines
    ' `line`..`line2` highlighted until the next show, an edit there, or
    ' Clear Marks. A relative path is the working folder's. Refused: no
    ' file, a folder, a line past the end, a file too large for the editor.
    ' Answers { app, action, detail, doc_id }.
    function show_code(app, raw, line, line2)
        p = trim(default(raw, ""))
        if p = "" then
            return { app: app, action: "no-path", detail: "", doc_id: "" }
        end if
        path = studio_docs._canonical(studio_ui.expand_path(p, studio_ui.home_dir(), studio_ui.work_dir(app)))
        if studio_docs._is_dir(path) then
            return { app: app, action: "is-folder", detail: path, doc_id: "" }
        end if
        f{file} = path
        if not exists(f) then
            return { app: app, action: "no-file", detail: path, doc_id: "" }
        end if
        id = studio_docs.find_open(app.dm, path)
        if id = "" then
            o = studio_ui.open_file_at(app, path)
            if o.action = "big-file" then
                return { app: app, action: "show-too-big", detail: path, doc_id: "" }
            end if
            app = o.app
            id = studio_docs.find_open(app.dm, path)
            if id = "" then
                return { app: app, action: o.action, detail: o.detail, doc_id: "" }
            end if
        else
            app = studio.set_active_document(app, id)
        end if
        doc = studio_docs.doc_by_id(app.dm, id)
        lines = split(doc.content, "\n")
        ' A file ending in a line break has no line after it.
        n = count(lines)
        if n > 1 and lines[n - 1] = "" then
            n = n - 1
        end if
        a = floor(default(line, 1))
        b = floor(default(line2, a))
        if b < a then
            t = a
            a = b
            b = t
        end if
        if a < 1 or a > n then
            word = " lines"
            if n = 1 then
                word = " line"
            end if
            return { app: app, action: "line-past-end", detail: studio_ui._leaf(path) + " has " + string(n) + word, doc_id: id }
        end if
        if b > n then
            b = n
        end if
        app.dm = studio_docs.set_cursor(app.dm, id, a, 1)
        sh = default(app["shown"], {})
        sh[id] = { line: a, line2: b, text: join(slice(lines, a - 1, b - a + 1), "\n") }
        app["shown"] = sh
        where = string(a)
        if b > a then
            where = where + "-" + string(b)
        end if
        return { app: app, action: "code-shown", detail: studio_ui._leaf(path) + ":" + where, doc_id: id }
    end function

    ' `path:40` or `path:40-52` (a transcript's line link) split, or nothing.
    function _line_target(target)
        m = match(target, "^(.+):([0-9]+)(?:-([0-9]+))?$")
        if is_unknown(m) then
            return nothing
        end if
        g = m.groups
        a = number(g[1])
        b = a
        if not is_unknown(g[2]) then
            b = number(g[2])
        end if
        return { path: g[0], line: a, line2: b }
    end function

    ' Replace: when the selection IS a match, replace it and go on to the next;
    ' otherwise find the next one first, as Notepad++ does -- a Replace that
    ' changed text nobody had been shown would be a guess.
    function replace_one(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return studio_ui._find_refused(app, f)
        end if
        text = f.doc.content
        here = studio_ui._sel_offsets(text, sel)
        all = studio_find.matches(text, f.re, nothing)
        hit = nothing
        for each m in all
            if m.start = here.start and m.start + m.length = here["end"] then
                hit = m
            end if
        end for
        if hit = nothing then
            return studio_ui.find_next(app, o, sel)
        end if
        r = studio_find.expand(o, hit)
        ed = { line: hit.line, column: hit.column, line2: hit.line2, column2: hit.column2, text: r }
        after = mid(text, 0, hit.start) + r + mid(text, hit.start + hit.length, len(text) - hit.start - hit.length)
        app = studio.edit_document(app, f.doc.id, after)
        ' The next match, in the text as it is now, from just after what was
        ' put in.
        at = hit.start + len(r)
        all2 = studio_find.matches(after, f.re, nothing)
        n = studio_find.next_match(all2, { start: at, end: at }, o.backward, o.wrap)
        nx = nothing
        if n.found then
            nx = studio_ui._range(n.match)
        end if
        return { app: app, action: "find-replaced", detail: "1", select: nx,
                 edits: [ed], highlight: nothing }
    end function

    ' Replace All, in the document or the selection: ONE undoable edit.
    function replace_all_doc(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return studio_ui._find_refused(app, f)
        end if
        r = studio_find.replace_all(f.doc.content, o, f.re, studio_ui._within(o, f.doc.content, sel))
        if r.count > 0 then
            app = studio.edit_document(app, f.doc.id, r.text)
        end if
        return { app: app, action: "find-replaced", detail: string(r.count), select: nothing,
                 edits: r.edits, highlight: nothing }
    end function

    ' Replace All in All Opened Documents. `docs` answers, per document, the
    ' edits its editor applies as one undoable step each.
    function replace_all_open(app, o)
        app = studio_ui.set_find_options(app, o)
        c = studio_find.compile(o)
        if not c.ok then
            return { app: app, action: c.why, detail: c.detail, docs: [] }
        end if
        total = 0
        files = 0
        per = []
        for each d in app.dm.docs
            r = studio_find.replace_all(d.content, o, c.re, nothing)
            if r.count > 0 then
                app = studio.edit_document(app, d.id, r.text)
                total = total + r.count
                files = files + 1
                per = append(per, { doc_id: d.id, edits: r.edits })
            end if
        end for
        return { app: app, action: "find-replaced-open", detail: total + " in " + files, docs: per }
    end function

    ' ---- the window's one press: Up or Down -------------------------------
    '
    ' Matthew's redesign (2026-12-01): an operation (`o.op`), a scope
    ' (`o.apply_to`) and a Replace box decide what Up and Down do, so every
    ' press arrives here and is sent to the function that already does that
    ' one thing. The answer is always ONE shape, whatever ran:
    '   { app, action, detail, select, edits, highlight, docs, armed, results }
    ' `results` true means the Search results pane has something new to show.
    function find_do(app, o, sel, backward, armed)
        o.backward = backward
        r = nothing
        if o.op = "next" then
            ' Next is about what is on screen: the current file, whatever
            ' Apply to says, as Notepad++'s Find Next is.
            if o.replace then
                r = studio_ui.replace_one(app, o, sel)
            else
                r = studio_ui.find_next(app, o, sel)
            end if
            return studio_ui._find_shape(r, false)
        end if
        if o.op = "mark" then
            if o.apply_to != "file" then
                app = studio_ui.set_find_options(app, o)
                return studio_ui._find_shape({ app: app, action: "find-mark-file", detail: "" }, false)
            end if
            return studio_ui._find_shape(studio_ui.mark_all(app, o, sel), false)
        end if
        if o.op = "count" then
            if o.apply_to = "file" then
                return studio_ui._find_shape(studio_ui.find_count(app, o, sel), false)
            end if
            ' Counted by the search that would list them, with the pane left
            ' as it was: a count is not a new list of results.
            before = studio_ui.find_results(app)
            if o.apply_to = "open" then
                r = studio_ui.find_all_open(app, o)
            else
                r = studio_ui.find_in_files(app, o)
            end if
            if r.action = "find-all" or r.action = "find-all-capped" then
                n = count(studio_ui.find_results(r.app).rows)
                a = r.app
                a.find_results = before
                return studio_ui._find_shape({ app: a, action: "find-count", detail: string(n) }, false)
            end if
            return studio_ui._find_shape(r, false)
        end if
        ' op = "all"
        if o.replace then
            if o.apply_to = "file" then
                return studio_ui._find_shape(studio_ui.replace_all_doc(app, o, sel), false)
            end if
            if o.apply_to = "open" then
                return studio_ui._find_shape(studio_ui.replace_all_open(app, o), false)
            end if
            return studio_ui._find_shape(studio_ui.replace_in_files(app, o, armed), false)
        end if
        if o.apply_to = "file" then
            r = studio_ui.find_all_doc(app, o, sel)
        else
            if o.apply_to = "open" then
                r = studio_ui.find_all_open(app, o)
            else
                r = studio_ui.find_in_files(app, o)
            end if
        end if
        return studio_ui._find_shape(r, r.action = "find-all" or r.action = "find-all-capped")
    end function

    function _find_shape(r, results)
        out = { app: r.app, action: r.action, detail: r.detail, select: nothing,
                edits: [], highlight: nothing, docs: [], armed: "", results: results }
        for each k in ["select", "edits", "highlight", "docs", "armed"]
            if has(r, k) then
                out[k] = r[k]
            end if
        end for
        return out
    end function

    ' ---- Find All: the Search results pane ----

    ' The pane's rows: a heading per search, then a row a match. Kept on the
    ' app; a new search replaces the last (Notepad++ stacks them; one is what
    ' a pane this size can show).
    function find_results(app)
        r = app["find_results"]
        if is_unknown(r) then
            return { title: "", rows: [], base: "" }
        end if
        return r
    end function

    function _set_results(app, title, rows, base)
        app.find_results = { title: title, rows: rows, base: base }
        return app
    end function

    ' One row as the pane shows it: where, relative to the folder searched or
    ' the active project, and the line.
    function find_row_label(res, row)
        p = row.path
        if res.base != "" and left(p, len(res.base) + 1) = res.base + "/" then
            p = mid(p, len(res.base) + 1, len(p) - len(res.base) - 1)
        end if
        return p + ":" + row.line + ":" + row.column + "  " + trim(row.text)
    end function

    function _summary(o, n, files)
        f = "files"
        if files = 1 then
            f = "file"
        end if
        h = "hits"
        if n = 1 then
            h = "hit"
        end if
        return "Search \"" + o.what + "\" (" + n + " " + h + " in " + files + " " + f + ")"
    end function

    ' Find All in Current Document.
    function find_all_doc(app, o, sel)
        app = studio_ui.set_find_options(app, o)
        f = studio_ui._find_setup(app, o)
        if not f.ok then
            return { app: app, action: f.why, detail: f.detail }
        end if
        all = studio_find.matches(f.doc.content, f.re, studio_ui._within(o, f.doc.content, sel))
        rows = studio_find.hits_in(f.doc.path, f.doc.id, f.doc.content, all)
        files = 0
        if count(rows) > 0 then
            files = 1
        end if
        app = studio_ui._set_results(app, studio_ui._summary(o, count(rows), files), rows,
                                     studio_ui.work_dir(app))
        return { app: app, action: "find-all", detail: string(count(rows)) }
    end function

    ' Find All in All Opened Documents -- the buffers, unsaved text included.
    function find_all_open(app, o)
        app = studio_ui.set_find_options(app, o)
        c = studio_find.compile(o)
        if not c.ok then
            return { app: app, action: c.why, detail: c.detail }
        end if
        rows = []
        files = 0
        for each d in app.dm.docs
            all = studio_find.matches(d.content, c.re, nothing)
            if count(all) > 0 then
                files = files + 1
                for each h in studio_find.hits_in(d.path, d.id, d.content, all)
                    rows = append(rows, h)
                end for
            end if
        end for
        app = studio_ui._set_results(app, studio_ui._summary(o, count(rows), files), rows,
                                     studio_ui.work_dir(app))
        return { app: app, action: "find-all", detail: string(count(rows)) }
    end function

    ' The folder Find in Files searches: as typed (~ and relative work, as in
    ' Open Folder), else the active project.
    function _find_folder(app, o)
        if trim(o.folder) = "" then
            return studio_ui.work_dir(app)
        end if
        return studio_ui.expand_path(trim(o.folder), studio_ui.home_dir(), studio_ui.launch_dir())
    end function

    ' A file's text as Find in Files sees it: the OPEN buffer when the file is
    ' open (that is what the person is looking at, saved or not), else disk.
    function _search_text(app, path)
        id = studio_docs.find_open(app.dm, path)
        if id != "" then
            d = studio_docs.doc_by_id(app.dm, id)
            if d != nothing then
                return { text: d.content, doc_id: id }
            end if
        end if
        return { text: studio_find.file_text(path), doc_id: "" }
    end function

    ' Find in Files.
    function find_in_files(app, o)
        app = studio_ui.set_find_options(app, o)
        c = studio_find.compile(o)
        if not c.ok then
            return { app: app, action: c.why, detail: c.detail }
        end if
        folder = studio_ui._find_folder(app, o)
        if folder = "" then
            return { app: app, action: "find-no-folder", detail: "" }
        end if
        fd{dir} = folder
        if not exists(fd) then
            return { app: app, action: "find-folder-missing", detail: folder }
        end if
        walk = studio_find.files_under(folder, o)
        rows = []
        files = 0
        for each path in walk.files
            st = studio_ui._search_text(app, path)
            if st.text != nothing then
                all = studio_find.matches(st.text, c.re, nothing)
                if count(all) > 0 then
                    files = files + 1
                    for each h in studio_find.hits_in(path, st.doc_id, st.text, all)
                        rows = append(rows, h)
                    end for
                end if
            end if
        end for
        title = studio_ui._summary(o, count(rows), files)
        if walk.capped then
            title = title + " -- stopped after " + studio_find.file_cap() + " files"
        end if
        app = studio_ui._set_results(app, title, rows, folder)
        act = "find-all"
        if walk.capped then
            act = "find-all-capped"
        end if
        return { app: app, action: act, detail: string(count(rows)) }
    end function

    ' Replace in Files. It writes files that may not be open, so it ARMS first
    ' -- the first press counts and says what it would change, the second,
    ' with nothing about the search changed, does it -- the rule Delete and
    ' Close already follow. An open file is replaced in its BUFFER (undoable,
    ' and saved by the person, like any edit); a file open with unsaved edits
    ' is changed there too, never written under them. Line ends are kept.
    function replace_in_files(app, o, armed)
        app = studio_ui.set_find_options(app, o)
        c = studio_find.compile(o)
        if not c.ok then
            return { app: app, action: c.why, detail: c.detail, armed: "", docs: [] }
        end if
        folder = studio_ui._find_folder(app, o)
        if folder = "" then
            return { app: app, action: "find-no-folder", detail: "", armed: "", docs: [] }
        end if
        fd{dir} = folder
        if not exists(fd) then
            return { app: app, action: "find-folder-missing", detail: folder, armed: "", docs: [] }
        end if
        walk = studio_find.files_under(folder, o)
        plan = []
        total = 0
        for each path in walk.files
            st = studio_ui._search_text(app, path)
            if st.text != nothing then
                r = studio_find.replace_all(st.text, o, c.re, nothing)
                if r.count > 0 then
                    total = total + r.count
                    plan = append(plan, { path: path, doc_id: st.doc_id, r: r })
                end if
            end if
        end for
        if count(plan) = 0 then
            return { app: app, action: "find-none", detail: o.what, armed: "", docs: [] }
        end if
        key = string(studio_model.text_hash(json_encode(o) + folder + ":" + total + ":" + count(plan)))
        if armed != key then
            return { app: app, action: "find-armed-files", detail: total + " in " + count(plan),
                     armed: key, docs: [] }
        end if
        per = []
        written = 0
        for each p in plan
            if p.doc_id != "" then
                app = studio.edit_document(app, p.doc_id, p.r.text)
                per = append(per, { doc_id: p.doc_id, edits: p.r.edits })
            else
                f{file} = p.path
                raw = read(f)
                out = p.r.text
                if contains(raw, "\r\n") then
                    out = replace(out, "\n", "\r\n")
                end if
                persist.write_text_atomic(p.path, out)
                written = written + 1
            end if
        end for
        return { app: app, action: "find-replaced-files",
                 detail: total + " in " + count(plan), armed: "", docs: per }
    end function

    ' A row of the pane, opened: the file (as a tab, if it is not one) and the
    ' match selected. Answers `select` and the document it is in.
    function open_find_row(app, index)
        res = studio_ui.find_results(app)
        if index < 0 or index >= count(res.rows) then
            return { app: app, action: "none", detail: "", select: nothing, doc_id: "" }
        end if
        row = res.rows[index]
        id = studio_docs.find_open(app.dm, row.path)
        if id = "" then
            o = studio.open_file(app, studio_ui._root_id(app, row.path), row.path)
            app = o.app
            id = o.id
        end if
        app.dm = studio_docs.set_active(app.dm, id)
        return { app: app, action: "find-opened", detail: studio_ui._leaf(row.path) + ":" + row.line,
                 select: studio_ui._range(row), doc_id: id }
    end function

    ' ---- live mode ----------------------------------------------------------
    '
    ' A gBASIC document runs by REPLAY (everything above the section, in a
    ' fresh child: exact, reproducible) or LIVE (only the section, in a kept
    ' `gbasic --kernel` session: fast, stateful). The choice is per document
    ' and in memory: a live session does not survive closing Studio, so
    ' neither does the choice -- a document opens in replay, which is the mode
    ' whose results can be reproduced. See `studio_kernel`.

    ' Whether the strip offers Live at all: a gBASIC document. A `.sql` one
    ' already runs each cell alone, the database being its session.
    function shows_live(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return false
        end if
        return studio_ui.is_gbasic(doc.path)
    end function

    ' Whether the ACTIVE document is live.
    function live_now(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return false
        end if
        return studio_ui.is_live(app, doc.id)
    end function

    function is_live(app, doc_id)
        m = app["live_docs"]
        if is_unknown(m) then
            return false
        end if
        return has(m, doc_id)
    end function

    function kernel_of(app, doc_id)
        ks = app["kernels"]
        if is_unknown(ks) then
            return nothing
        end if
        if has(ks, doc_id) then
            return ks[doc_id]
        end if
        return nothing
    end function

    function _set_kernel(app, doc_id, k)
        ks = app["kernels"]
        if is_unknown(ks) then
            ks = {}
        end if
        ks[doc_id] = k
        app.kernels = ks
        return app
    end function

    function _ex_live(ex)
        v = ex["live"]
        if is_unknown(v) then
            return false
        end if
        return v = true
    end function

    ' Live on or off for the active gBASIC document. Turning it OFF ends the
    ' session -- its variables go -- and says so; turning it on starts nothing
    ' until the first run.
    function toggle_live(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, action: "live-not-gbasic", detail: doc.path }
        end if
        if studio_ui._doc_running(app, doc.id) then
            return { app: app, action: "busy", detail: "running" }
        end if
        m = app["live_docs"]
        if is_unknown(m) then
            m = {}
        end if
        if has(m, doc.id) then
            nm = {}
            for each key in keys(m)
                if key != doc.id then
                    nm[key] = m[key]
                end if
            end for
            app.live_docs = nm
            app = studio_ui._end_kernel(app, doc.id)
            return { app: app, action: "live-off", detail: studio_ui._leaf(doc.path) }
        end if
        m[doc.id] = true
        app.live_docs = m
        return { app: app, action: "live-on", detail: studio_ui._leaf(doc.path) }
    end function

    ' A fresh session: the scope is thrown away, and the next run starts a new
    ' kernel. Back to "nothing has run", which is how a live document gets back
    ' in line with its code.
    function restart_live(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "none", detail: "" }
        end if
        if not studio_ui.is_live(app, doc.id) then
            return { app: app, action: "live-not-on", detail: studio_ui._leaf(doc.path) }
        end if
        if studio_ui._doc_running(app, doc.id) then
            return { app: app, action: "busy", detail: "running" }
        end if
        app = studio_ui._end_kernel(app, doc.id)
        return { app: app, action: "live-restarted", detail: studio_ui._leaf(doc.path) }
    end function

    ' Every session ended: the window is closing. A kernel is a child of
    ' Studio's, and one left running would outlive the window holding its
    ' only way in.
    function end_kernels(app)
        ks = app["kernels"]
        if is_unknown(ks) then
            return app
        end if
        for each key in keys(ks)
            app = studio_ui._end_kernel(app, key)
        end for
        return app
    end function

    function _end_kernel(app, doc_id)
        k = studio_ui.kernel_of(app, doc_id)
        if k != nothing then
            k = studio_kernel.shutdown(k, studio_ui.force_grace())
            app = studio_ui._set_kernel(app, doc_id, k)
        end if
        return app
    end function

    function _doc_running(app, doc_id)
        ex = app["exec"]
        if is_unknown(ex) then
            return false
        end if
        if ex = nothing then
            return false
        end if
        if ex.doc_id != doc_id then
            return false
        end if
        return studio_session.is_active(ex.session)
    end function

    ' One line about the live session, for the strip, or "" in replay. It is
    ' the answer to hidden state: which sections CHANGED since this session
    ' ran them, and which runnable sections ABOVE the caret it never ran.
    ' Functions and shapes are kept current by every run, so they are never
    ' named here.
    function live_line(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return ""
        end if
        if not studio_ui.is_live(app, doc.id) then
            return ""
        end if
        k = studio_ui.kernel_of(app, doc.id)
        if not studio_kernel.alive(k) then
            if k != nothing then
                if k.why != "" then
                    return "live: " + k.why + " -- a run starts a fresh session"
                end if
            end if
            return "live: no session yet -- a run starts one"
        end if
        vw = studio_ui.view_for(app)
        app = vw.app
        st = vw.st
        here = studio_ui.section_for(st, doc.content, doc.cursor.line, doc.cursor.column)
        changed = []
        unrun = []
        above = true
        for each sec in st.sections
            if sec.id = here then
                above = false
            end if
            if not studio_session.live_synced_kind(sec.kind) then
                had = studio_kernel.ran_as(k, sec.id)
                if had = nothing then
                    if above then
                        unrun = append(unrun, sec.id)
                    end if
                else
                    if had.fp != studio_results.fingerprint_of(sec) then
                        changed = append(changed, sec.id)
                    end if
                end if
            end if
        end for
        line = "live session: " + k.runs + " run"
        if k.runs != 1 then
            line = line + "s"
        end if
        if count(changed) > 0 then
            line = line + "; changed since it ran them: " + join(changed, ", ")
        end if
        if count(unrun) > 0 then
            line = line + "; not run above here: " + join(unrun, ", ")
        end if
        if count(changed) + count(unrun) > 0 then
            line = line + " -- Restart to bring it back in line"
        end if
        return line
    end function

    ' ---- what the run strip and its panes show ------------------------------
    '
    ' These moved out of studio_shell, where they were pure functions the headless
    ' suite could not reach because the file loads GTK. They are the only feedback
    ' a run gives, so they belong where they can be asserted; studio_shell keeps
    ' the old names as one-line delegates, and the STU-4/5A display goldens do not
    ' move.

    ' One line of session state for the strip: what is happening, to which section,
    ' and — when Studio refused or the child is gone — why.
    function run_line(session)
        if session = nothing then
            return "run: (no session)"
        end if
        line = "run: " + session.state
        if session.section_id != "" then
            line = line + " [" + session.section_id + "]"
        end if
        if session.state = "refused" then
            return line + " — " + session.message
        end if
        if session.state = "failed" then
            return line + " — " + session.message
        end if
        if session.state = "finished" then
            if session.signal != 0 then
                return line + " — killed by signal " + session.signal
            end if
            return line + " — exit " + session.exit_code
        end if
        return line
    end function

    ' Prefix output is ALWAYS shown, never folded away: it is the only way a user
    ' can see that the replay re-issued the prefix's side effects.
    '
    ' While a run is in flight the split is not yet decided, so BOTH panes show the
    ' raw stream under the prefix heading rather than guessing at a boundary that
    ' may not have been printed yet.
    function prefix_text(session)
        if session = nothing then
            return "(none)"
        end if
        if session.split_out = "pending" then
            if session.out_raw = "" then
                return "(running — no output yet)"
            end if
            return session.out_raw
        end if
        if session.split_out = "combined" then
            if session.out_prefix = "" then
                return "(none — sections 1..N combined)"
            end if
            return session.out_prefix
        end if
        if session.out_prefix = "" then
            return "(none)"
        end if
        return session.out_prefix
    end function

    function target_text(session)
        if session = nothing then
            return "(none)"
        end if
        if session.split_out = "pending" then
            return "(running — not separated yet)"
        end if
        if session.split_out = "combined" then
            return "(not separable from the prefix in this run)"
        end if
        if session.out_target = "" then
            return "(none)"
        end if
        return session.out_target
    end function

    ' The session behind the strip, or nothing when nothing has run.
    function exec_session(app)
        ex = app["exec"]
        if is_unknown(ex) then
            return nothing
        end if
        if ex = nothing then
            return nothing
        end if
        return ex.session
    end function

    ' ---- what the panes are looking at (STU-5A′) ----------------------------
    '
    ' Until now the results pane followed the section that last RAN, which is
    ' wrong in the ordinary case: you run something, read the result, move the
    ' caret to the next section — and the pane still describes the previous one.
    ' Section ids are stable across edits precisely so a pane can be keyed to
    ' where you ARE, so that is what it is keyed to now.
    '
    ' The cost is that the panes need a section model for the active document
    ' continuously, not just at Run. `app.view` is that, cached: re-deriving the
    ' outline is not free, and the cursor moves on every keystroke.
    '
    '   app.view = { doc_id, src, st, doc_path, store }
    '
    ' Invalidated by content (a new outline) and by path (a different results
    ' file) independently, because typing changes one and switching tabs the
    ' other.
    function view_for(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, st: nothing, sid: "", store: nothing }
        end if
        v = app["view"]
        if is_unknown(v) then
            v = { doc_id: "", src: "", st: nothing, doc_path: "", store: nothing }
        end if
        if v = nothing then
            v = { doc_id: "", src: "", st: nothing, doc_path: "", store: nothing }
        end if
        ' Both conditions, explicitly. Marking the cache stale by blanking `src`
        ' silently fails for an EMPTY document, whose content is already "" — and
        ' the pane then describes the file you were looking at before.
        stale = false
        if v.doc_id != doc.id then
            stale = true
        end if
        if v.src != doc.content then
            stale = true
        end if
        if v.st = nothing then
            stale = true
        end if
        if stale then
            ' REFRESH the existing state; do not build a new one. Section ids are
            ' stable across edits because `refresh` re-matches the old sections
            ' against the new outline — that is the whole of STU-3. Deriving from
            ' scratch each time would re-mint ids in file order, so inserting a
            ' section at the top would silently renumber every result recorded
            ' against the ones below it.
            '
            ' It also makes `revision` mean something: a state created fresh every
            ' call is forever at revision 1, and anything using it as a change
            ' signal (the editor's gutter marks) would never see a change.
            ws = app.model.workspace
            fresh = false
            if v.st = nothing then
                fresh = true
            end if
            if v.doc_id != doc.id then
                fresh = true
            end if
            if fresh then
                ' RESTORE rather than create. Ids are minted from a per-document
                ' counter that advances as sections are re-matched across edits,
                ' so a document edited in one session ends up with ids like sec-5
                ' — and a state built from scratch next time numbers its sections
                ' sec-1..N again. Every result recorded under the old ids would
                ' then belong to no section that exists, and a document's whole
                ' history would quietly disappear on restart.
                '
                ' STU-3 built the anchors to survive exactly this; nothing had
                ' been calling them.
                psr = studio_ui.project_state(app)
                app = psr.app
                v.st = studio_sections.restore_from(psr.state.sections, studio_ui.doc_key(doc))
            end if
            ' ONLY gBASIC is parsed. A supporting file has no outline to
            ' derive, and handing one to `source_outline` does not produce
            ' "nothing" — it produces a failed parse, which the strip, the
            ' errors pane and the gutter all then report as a broken program.
            ' Skipping the refresh leaves the state valid and empty, which is
            ' the truth: no sections, and no complaint about that.
            gb = studio_ui.is_gbasic(doc.path)
            sq = studio_ui.is_sql(doc.path)
            if gb then
                v.st = studio_sections.refresh(v.st, doc.content)
            end if
            ' A `.sql` document's cells come from the SCANNER instead, and
            ' everything below the candidates is the same machinery -- the id
            ' matching, the stale set, the revision. That is what lets a result
            ' stay attached to `create table customers` after its columns are
            ' rewritten, with nothing in `studio_sections` knowing which
            ' language it is looking at.
            if sq then
                v.st = studio_sections.refresh_sql(v.st, doc.content)
            end if
            v.src = doc.content
            v.doc_id = doc.id
            ' Fold the state back into the workspace as it changes, so whatever
            ' the shutdown pipeline writes already has it. Waiting until exit
            ' would mean only the last document looked at kept its ids.
            psw = studio_ui.project_state(app)
            app = psw.app
            pst = psw.state
            pst.sections = studio_sections.persist_into(pst.sections, v.st)
            app = studio_ui.set_project_state(app, pst)
        end if
        if v.doc_path != doc.path then
            v.store = studio_results.open(app.paths.home, doc.path)
            v.doc_path = doc.path
        end if
        cur = doc.cursor
        sid = studio_ui.section_for(v.st, doc.content, cur.line, cur.column)
        app.view = v
        return { app: app, st: v.st, sid: sid, store: v.store }
    end function

    ' Record where the caret is. The position arrives in the EDITOR's 0-based
    ' units and is stored 1-based, which is what the section engine and the
    ' persisted document both use — so this conversion happens once, here.
    '
    ' Storing it in the document is not incidental: the cursor is already part of
    ' what a workspace saves, so following the caret also means a reopened file
    ' comes back to the section you left it in.
    function sync_cursor(app, doc_id, line0, column0)
        doc = studio_docs.doc_by_id(app.dm, doc_id)
        if doc = nothing then
            return { app: app, action: "unknown", detail: doc_id, changed: false }
        end if
        ' What section the caret was in before, so the caller can tell a move
        ' WITHIN a section from a move between them. The history records the
        ' second and would drown in the first — this fires on every arrow key.
        was = studio_ui.view_for(app)
        app = was.app
        pw = studio_ui.prose_open_at(app)
        app = pw.app
        prose_was = pw.at
        app.dm = studio_docs.set_cursor(app.dm, doc_id, line0 + 1, column0 + 1)
        v = studio_ui.view_for(app)
        app = v.app
        ' And whether the caret crossed into or out of a prose run, which
        ' changes what the editor shows as much as a section crossing does.
        pw = studio_ui.prose_open_at(app)
        app = pw.app
        return { app: app, action: "cursor", detail: v.sid, changed: v.sid != was.sid,
                 reveal: pw.at != prose_was }
    end function

    ' The section the caret is in, for the strip — so it is visible WHICH section
    ' Run would run before you press it, rather than after.
    function section_label(app)
        v = studio_ui.view_for(app)
        if v.sid = "" then
            ' Three different facts, which the strip used to report as one.
            ' "(none)" over a screen full of functions reads as Studio having
            ' lost them; over a README it reads as a README being an empty
            ' program.
            doc = studio_docs.active_doc(app.dm)
            if doc != nothing then
                gb = studio_ui.is_gbasic(doc.path)
                if not gb then
                    return "section: (not a gBASIC file)"
                end if
            end if
            parsed = studio_ui.parses(v.st)
            if not parsed then
                return "section: (this file does not parse)"
            end if
            return "section: (none)"
        end if
        sec = studio_sections.section_by_id(v.st, v.sid)
        if sec = nothing then
            return "section: " + v.sid
        end if
        line = "section: " + v.sid + " " + sec.kind
        ' A statements section has no name at all, and `nothing` renders as the
        ' word "nothing" if it is concatenated.
        if sec.name != nothing then
            if sec.name != "" then
                line = line + " " + sec.name
            end if
        end if
        return line
    end function

    ' ---- what the editor should draw (STU-5) --------------------------------
    '
    ' Sections have been invisible in the source since STU-3 derived them: the
    ' strip names the one at the caret, and nothing in the code shows where it
    ' starts or ends. Both of these are decisions about WHICH lines, in editor
    ' units; the shell does the drawing.
    '
    ' `revision` comes back so the caller can tell whether the marks it drew are
    ' still the right ones. The outline changes on edits, not on caret moves, and
    ' re-marking a document sixteen times a second while someone types would be
    ' the same mistake as rebuilding the browser pane on every keystroke.
    function section_marks(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        id = ""
        if doc != nothing then
            id = doc.id
        end if
        lines = []
        rev = -1
        if v.st != nothing then
            rev = v.st.revision
            for each s in v.st.sections
                ' A section NO PARSE HAS PLACED has no line to mark. Restored
                ' anchors carry `start_line` 0 ("not known yet") until a good
                ' parse reattaches them, and a file reopened broken never gets
                ' one -- marked anyway it was line -1 here, and line 0 under
                ' Qt, where `qt.mark` refuses it and the first render raised.
                if s.status != "stale" then
                    if s.start_line > 0 then
                        lines = append(lines, s.start_line - 1)
                    end if
                end if
            end for
        end if
        return { app: app, lines: lines, revision: rev, doc_id: id }
    end function

    ' The same idea, for the PARSER: where the syntax error is, in editor units.
    '
    ' Keyed by a SIGNATURE rather than by the outline's revision, which is what
    ' `section_marks` hands back. `studio_sections._apply` advances `revision`
    ' only on a SUCCESSFUL parse, so a revision-keyed cache would never redraw a
    ' mark that exists precisely BECAUSE the parse failed — the marks would
    ' appear once, at whatever revision was current, and then never move again
    ' however the error moved.
    function error_marks(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        id = ""
        if doc != nothing then
            id = doc.id
        end if
        lines = []
        parsed = studio_ui.parses(v.st)
        if not parsed then
            for each d in v.st.diagnostics
                ' The parser counts lines from 1; a text buffer counts from 0.
                ln = d.start_line - 1
                if ln >= 0 then
                    lines = append(lines, ln)
                end if
            end for
        end if
        return { app: app, lines: lines, doc_id: id,
                 signature: studio_ui.mark_signature(lines) }
    end function

    ' What has to change before the marks are redrawn. The LINES, not their
    ' count: two different one-line errors share a count, and the mark would sit
    ' on the line the user had just fixed while the real one went unmarked.
    function mark_signature(lines)
        out = []
        for each ln in lines
            out = append(out, string(ln))
        end for
        return join(out, ",")
    end function

    ' The 0-based line range of the section at the caret — what Run would run,
    ' shown as an extent in the code rather than only as an id in the strip.
    function current_range(app)
        v = studio_ui.view_for(app)
        app = v.app
        if v.sid = "" then
            return { app: app, ok: false, start0: 0, end0: 0 }
        end if
        sec = studio_sections.section_by_id(v.st, v.sid)
        if sec = nothing then
            return { app: app, ok: false, start0: 0, end0: 0 }
        end if
        return { app: app, ok: true, start0: sec.start_line - 1, end0: sec.end_line - 1 }
    end function

    ' ---- the output panes, per section (STU-5) ------------------------------
    '
    ' The output panes used to show the live session and only the live session,
    ' so they described whatever last ran no matter where the caret was — the
    ' same inconsistency the results pane had before STU-5A′. Output is per
    ' SECTION: move the caret and the panes swap with it.
    '
    ' A run in flight is the exception, and only for its own section: while the
    ' child is producing output there is no stored result yet, and the live stream
    ' is the only thing there is to show. Put the caret somewhere else during a
    ' run and you see that section's last result, which is correct — the run
    ' happening elsewhere is not what you are looking at.
    function output_source(app)
        v = studio_ui.view_for(app)
        sess = studio_ui.exec_session(app)
        if sess != nothing then
            if sess.section_id = v.sid then
                live = studio_session.is_active(sess)
                if live then
                    return { app: v.app, kind: "live", session: sess, result: nothing, store: v.store }
                end if
                ' A run that ENDED BEFORE IT BEGAN. `refused` and `failed` both
                ' return from `run_section` with `active` false, so `tick_run` is
                ' never polled and `add_result` is never reached — there is no
                ' stored result for these, and there should not be: nothing
                ' executed, so there is nothing to file under this section's
                ' history.
                '
                ' But that left their message with exactly ONE home, the run
                ' strip, which is a single row that ellipsizes. The pane whose
                ' whole job is to say what went wrong answered "(none)" about a
                ' run Studio had just declined — the same "a pane asserting there
                ' was no error" failure this pane's own comment was written
                ' against, arrived at from the other direction.
                if studio_ui.fault_text(sess) != "" then
                    return { app: v.app, kind: "fault", session: sess, result: nothing, store: v.store }
                end if
            end if
        end if
        if v.store = nothing then
            return { app: v.app, kind: "none", session: nothing, result: nothing, store: nothing }
        end if
        if v.sid = "" then
            return { app: v.app, kind: "none", session: nothing, result: nothing, store: nothing }
        end if
        ab = studio_ui.active_branch(v.app)
        latest = studio_results.latest_in(v.store, v.sid, ab.id)
        if latest = nothing then
            return { app: ab.app, kind: "none", session: nothing, result: nothing, store: v.store }
        end if
        return { app: ab.app, kind: "stored", session: nothing, result: latest, store: v.store }
    end function

    ' What a refused or failed run says, or "" for anything else. A closed set:
    ' these are the only two states that carry a message no result will ever
    ' hold, and `state` is named in the text because the strip that used to be
    ' the only place this appeared said it too.
    function fault_text(session)
        if session = nothing then
            return ""
        end if
        if session.message = "" then
            return ""
        end if
        if session.state = "refused" then
            return "refused: " + session.message
        end if
        if session.state = "failed" then
            return "failed: " + session.message
        end if
        return ""
    end function

    ' What the prefix pane shows for the section at the caret.
    function prefix_body(app)
        o = studio_ui.output_source(app)
        if o.kind = "live" then
            return studio_ui.prefix_text(o.session)
        end if
        if o.kind = "fault" then
            return "(the run did not start)"
        end if
        if o.kind = "none" then
            return "(this section has not run)"
        end if
        return studio_ui._capture_or(app, o, "out_prefix", "(none)")
    end function

    function target_body(app)
        o = studio_ui.output_source(app)
        if o.kind = "live" then
            return studio_ui.target_text(o.session)
        end if
        ' NOT the last stored run's output. A refusal produced none, and output
        ' from an earlier run displayed beside "refused:" reads as output of the
        ' run that was refused — which is the one thing these panes must never
        ' say. The result itself is still in the results pane, where it is dated.
        if o.kind = "fault" then
            return "(the run did not start)"
        end if
        if o.kind = "none" then
            return "(this section has not run)"
        end if
        return studio_ui._capture_or(app, o, "out_target", "(none)")
    end function

    ' Errors were never shown at all before STU-5: a section that failed printed
    ' its diagnosis to stderr and the window put it nowhere.
    ' What went wrong, for the section at the caret.
    '
    ' The ATTRIBUTED DIAGNOSTICS come first and are the reason this is not just
    ' the stderr capture. A gBASIC child reports an error as a structured JSON
    ' line, which studio_session parses OUT of stderr into `attribution` — so for
    ' the most common failure there is, the raw capture is empty and a pane that
    ' showed only stderr said "(none)" about a run that had just failed. That is
    ' worse than having no pane: it is a pane asserting there was no error.
    function error_body(app)
        o = studio_ui.output_source(app)
        if o.kind = "live" then
            return "(running)"
        end if
        lines = []
        ' The refusal first, because it is the answer to the click that was just
        ' made. The whole sentence, in a pane that wraps and that a user can
        ' select and copy out of — the strip says the same thing in one line, and
        ' this is where the line goes when it does not fit in one.
        if o.kind = "fault" then
            lines = append(lines, studio_ui.fault_text(o.session))
        end if
        ' Then the PARSER, whatever any run said. While the document does not
        ' parse, nothing in it can run and the position of the syntax error is
        ' the only actionable thing in the window — and until now it was the one
        ' thing Studio knew and never said. "the document does not parse; fix
        ' the errors first" is a refusal without an address.
        for each pl in studio_ui.parse_lines(app)
            lines = append(lines, pl)
        end for
        if o.kind = "stored" then
            for each a in o.result.attribution
                where = a.where
                sid = ""
                if a.section_id != nothing then
                    sid = " [" + a.section_id + "]"
                end if
                lines = append(lines, where + sid + " " + a.line + ":" + a.column + "  " + a.message)
            end for
            pre = studio_ui._capture_or(app, o, "err_prefix", "")
            tgt = studio_ui._capture_or(app, o, "err_target", "")
            raw = pre + tgt
            if raw != "" then
                lines = append(lines, raw)
            end if
        end if
        if count(lines) = 0 then
            return "(none)"
        end if
        return join(lines, "\n")
    end function

    ' ---- what the PARSER said -----------------------------------------------
    '
    ' `studio_sections.refresh` has recorded these since STU-3 and nothing ever
    ' displayed them. The cost was not cosmetic: a file that does not parse
    ' yields no sections, so the strip says "section: (none)", Run answers "the
    ' cursor is not inside a runnable section" — which is true, and useless,
    ' because the cursor is plainly inside a function — and the one fact the
    ' window actually held, the LINE AND COLUMN of the syntax error, was thrown
    ' away on every keystroke.

    ' Whether the section state describes the text on screen.
    '
    ' Asked rather than inferred from the section list being empty: on a failed
    ' parse `_apply` KEEPS the last-known-good sections (it must — deleting a
    ' user's sections because they are mid-keystroke would renumber every result
    ' filed against them), so a document can fail to parse and still have a full
    ' list of sections. `valid` is the only thing that says so.
    function parses(st)
        if st = nothing then
            return true
        end if
        return st.valid
    end function

    ' What the parser said about the document at the caret, formatted for the
    ' errors pane. Empty when it parses, which is the normal case.
    function parse_lines(app)
        v = studio_ui.view_for(app)
        return studio_ui.diagnostic_lines(v.st)
    end function

    function diagnostic_lines(st)
        out = []
        ok = studio_ui.parses(st)
        if ok then
            return out
        end if
        for each d in st.diagnostics
            out = append(out, studio_ui.diagnostic_line(d))
        end for
        return out
    end function

    ' One diagnostic, in the shape the run attributions already use in this pane:
    ' where it is, then what is wrong. The severity leads because `source_outline`
    ' reports warnings through the same channel and a warning that reads like an
    ' error is how a pane loses its authority.
    function diagnostic_line(d)
        return d.severity + " " + d.start_line + ":" + d.start_column + "  " + d.message
    end function

    ' The first thing the parser complained about, for a one-line status. "" when
    ' the document parses.
    function first_diagnostic(st)
        for each l in studio_ui.diagnostic_lines(st)
            return l
        end for
        return ""
    end function

    ' The heading over the errors pane, given what the pane is about to show.
    '
    ' The pane is the THIRD of three stacked in the console scroller, so on a
    ' short window it is the one below the fold — and a heading that reads the
    ' same whether a run failed or not gives the eye no reason to go looking for
    ' it. The count is in the text (a golden can hold it); `error_fault` is what
    ' the colour is keyed to.
    '
    ' Counted in NON-EMPTY lines, because a raw stderr capture ends in a newline
    ' and a blank trailing line is not an error.
    function error_heading(body)
        n = studio_ui.error_count(body)
        if n = 0 then
            return "Errors"
        end if
        return "Errors (" + n + ")"
    end function

    ' How many things the errors pane is reporting. Zero for the two placeholders
    ' that mean "nothing to report" — they are sentences the pane writes about
    ' itself, not errors.
    function error_count(body)
        if body = "(none)" then
            return 0
        end if
        if body = "(running)" then
            return 0
        end if
        n = 0
        for each ln in split(body, "\n")
            if ln != "" then
                n = n + 1
            end if
        end for
        return n
    end function

    function _capture_or(app, o, name, empty)
        if studio_results.capture_bytes(o.result, name) = 0 then
            return empty
        end if
        return studio_results.capture(app.paths.home, o.store, o.result.result_id, name)
    end function

    ' The library-registered viewers this app carries. An app record built before
    ' STU-8 — every headless fixture that predates it — has no `viewers` slot, and
    ' answers an empty registry rather than raising: a missing viewer must degrade
    ' to the structural preview, which is what Studio showed before viewers
    ' existed.
    function viewers_of(app)
        if not has(app, "viewers") then
            return studio_viewers.create()
        end if
        if app.viewers = nothing then
            return studio_viewers.create()
        end if
        return app.viewers
    end function

    ' The results pane's body: the history for the section AT THE CURSOR, judged
    ' against the sections as they are now — so a result recorded before an edit
    ' is marked as describing text that has since changed.
    ' HOVER (gBASIC 8b618550, Matthew 2026-12-06: rest the pointer on a
    ' variable and see its value from the last run). The tip for `word` at
    ' (line, column), 1-based as the caret: the variable of that name in the
    ' last result of the SECTION the pointer is in, on the branch in front,
    ' written as the Section pane writes it (its line and up to
    ' `view_rows` rows), with the run's standing when it is not current. ""
    ' when there is nothing to say -- not a word, no section, no run, or no
    ' such variable in that run's capture -- and then no tip is shown.
    function hover_text(app, line, column, word)
        if not is_string(word) then
            return ""
        end if
        if not is_record(match(word, "^[A-Za-z_][A-Za-z0-9_]*$")) then
            return ""
        end if
        v = studio_ui.view_for(app)
        if v.store = nothing then
            return ""
        end if
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        sid = studio_ui.section_for(v.st, doc.content, line, column)
        if sid = "" then
            return ""
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        r = studio_results.latest_in(v.store, sid, ab.id)
        if r = nothing then
            return ""
        end if
        for each x in studio_results.vars_of(app.paths.home, v.store, r)
            if x.name = word then
                vl = studio_results.var_line(x)
                lines = [ mid(vl, 2, len(vl) - 2) ]
                for each pl in studio_results.preview_lines(x)
                    lines = append(lines, trim(pl))
                end for
                bs = studio_ui.branch_sections(app)
                note = studio_results._standing_note(studio_results.standing_of(r, bs.st))
                lines = append(lines, "from the last run of " + sid + note)
                return join(lines, chr(10))
            end if
        end for
        return ""
    end function

    function results_body(app)
        v = studio_ui.view_for(app)
        if v.store = nothing then
            return "(no document open)"
        end if
        if v.sid = "" then
            return "(no section at the cursor)"
        end if
        ab = studio_ui.active_branch(v.app)
        app = ab.app
        ' STU-9: judged against the sections THIS BRANCH sees, so an overlay
        ' branch's results are not all marked stale by the overlay itself.
        bs = studio_ui.branch_sections(app)
        app = bs.app
        return studio_results.view_with(app.paths.home, v.store, bs.st, v.sid, ab.id, studio_ui.viewers_of(app))
    end function

    ' ---- results under their sections (the notebook view) -------------------
    '
    ' docs/gbasic-studio-research-teaching-publishing-ideas.md §4: a section's
    ' last result is shown UNDER THE SECTION, in the editor, rather than only in
    ' a pane that follows the caret. gBASIC §0.38 draws a block in a gap between
    ' two lines without touching the document, so the file on disk, the undo
    ' stack and the caret are untouched: the result is display, never source.
    '
    ' Every decision is here; the renderer hands `inline_items` to `qt.blocks`.
    ' Two halves, because the renderer asks sixteen times a second: the PLAN is
    ' cheap (which result, where, how it stands, collapsed or not) and is what
    ' the renderer compares, and the ITEMS read the captures, which happens only
    ' when the plan moved.

    ' Whether results are drawn under their sections. ON unless the settings
    ' file says otherwise, and guarded like `shows_whitespace`.
    function shows_inline(app)
        v = app.model.settings["show_results_inline"]
        if is_unknown(v) then
            return true
        end if
        if not is_boolean(v) then
            return true
        end if
        return v
    end function

    function toggle_inline(app)
        st = app.model.settings
        now = not studio_ui.shows_inline(app)
        st.show_results_inline = now
        app.model.settings = st
        if now then
            return { app: app, action: "inline-on", detail: "" }
        end if
        return { app: app, action: "inline-off", detail: "" }
    end function

    ' How many lines of printed output a block carries. The block scrolls
    ' inside past its height; this bounds what is handed to it, because a
    ' section that printed a million lines must not become a million-line
    ' widget. The console and the results pane still have the whole capture.
    function inline_line_cap()
        return 200
    end function

    ' Collapsed blocks, per document, by block id. In memory only: which result
    ' you folded away is not something worth a file.
    function _inline_folded(app)
        f = app["inline_folded"]
        if is_unknown(f) then
            return []
        end if
        return f
    end function

    function _fold_key(doc_id, id)
        return doc_id + ":" + id
    end function

    ' The block's collapse control. Studio owns `collapsed:` and re-sends it,
    ' which is how §0.38 is shaped: the control itself changes nothing.
    function toggle_block(app, id)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "block-none", detail: id }
        end if
        k = studio_ui._fold_key(doc.id, id)
        was = studio_ui._inline_folded(app)
        out = []
        found = false
        for each x in was
            if x = k then
                found = true
            else
                out = append(out, x)
            end if
        end for
        if not found then
            out = append(out, k)
        end if
        app["inline_folded"] = out
        if found then
            return { app: app, action: "block-expanded", detail: id }
        end if
        return { app: app, action: "block-collapsed", detail: id }
    end function

    ' A block event, decided: `collapse` toggles, anything else is not an act.
    ' A click on a block's body is reading it, and selecting text in it is the
    ' block's own business.
    function block_event(app, ev)
        if is_unknown(ev) then
            return { app: app, action: "block-none", detail: "" }
        end if
        if ev.action = "collapse" then
            return studio_ui.toggle_block(app, ev.id)
        end if
        if ev.action = "corner" then
            return studio_ui.toggle_tall(app, ev.id)
        end if
        ' The title pops the table out, and the grip's release asks the
        ' adapter to read the height Qt now has -- both are the WINDOW's acts,
        ' so this only names them.
        if ev.action = "title" then
            return { app: app, action: "block-open-table", detail: ev.id }
        end if
        ' A header button: Open Table on a table block.
        if ev.action = "act" then
            if default(ev["target"], "") = "open-table" then
                return { app: app, action: "block-open-table", detail: ev.id }
            end if
        end if
        if ev.action = "resize" then
            return { app: app, action: "block-resized", detail: ev.id }
        end if
        ' A click on PROSE is a request to edit it: the caret goes to the
        ' comment's first line, and the caret being in the run is what shows
        ' it as text. A click on a result is reading it.
        if ev.action = "click" then
            if starts_with(ev.id, "doc-") then
                return { app: app, action: "prose-edit", detail: ev.id,
                         line: number(mid(ev.id, 4, len(ev.id) - 4)) }
            end if
        end if
        return { app: app, action: "block-none", detail: ev.id }
    end function

    ' A table block's content (the user's design, 2026-11-26/30). WIDE: the
    ' field names across the top, numbers right-aligned by the grid's own rule
    ' (`numeric_columns`), the rows numbered down the left by gBASIC. TALL --
    ' the corner toggles it -- is the transpose: the field names down the left,
    ' each value beside its name, the records across the top by number; so
    ' alignment goes by ROW, a field being one row. Studio transposes; gBASIC
    ' only draws. The rows are the sample the run kept, at most a capture's
    ' worth; the title pops the whole table out into the grid window.
    function table_block_content(src, tall)
        nums = studio_table.numeric_columns(src)
        if not tall then
            cols = []
            i = 0
            for each c in src.cols
                a = "left"
                if nums[i] then
                    a = "right"
                end if
                cols = append(cols, { name: string(c), align: a })
                i = i + 1
            end for
            ' Every row as wide as the heading, a missing field a blank.
            rows = []
            for each r in src.rows
                row = r
                while count(row) < count(cols)
                    row = append(row, "")
                end while
                rows = append(rows, row)
            end for
            return { columns: cols, rows: rows }
        end if
        heads = []
        i = 0
        while i < count(src.rows)
            heads = append(heads, string(i + 1))
            i = i + 1
        end while
        rows = []
        aligns = []
        names = []
        c = 0
        for each name in src.cols
            row = []
            for each r in src.rows
                if c < count(r) then
                    row = append(row, r[c])
                else
                    row = append(row, "")
                end if
            end for
            rows = append(rows, row)
            names = append(names, string(name))
            if nums[c] then
                aligns = append(aligns, "right")
            else
                aligns = append(aligns, "left")
            end if
            c = c + 1
        end for
        return { columns: heads, rows: rows, row_names: names, row_align: aligns }
    end function

    ' An ASKING table block over a whole source (an export): `asks` is the
    ' window's cell functions, each told which block asks last (gBASIC
    ' 26d0ee26): `wide (row, column, block)`, and for the tall view `tall`
    ' (the same, transposed), `tall_name (row, block)` and `tall_align (row,
    ' block)` -- an asking table takes its row names and alignments as
    ' functions, never lists. Wide: the fields across the top, a row a
    ' record; tall: the field names down the left, a column a record,
    ' numbered from 1 -- the two views `table_block_content` makes of a
    ' sample.
    function table_block_asking(src, tall, asks)
        if not tall then
            nums = studio_table.numeric_columns(src)
            cols = []
            i = 0
            for each c in src.cols
                a = "left"
                if nums[i] then
                    a = "right"
                end if
                cols = append(cols, { name: string(c), align: a })
                i = i + 1
            end for
            return { columns: cols, count: src.known, ask: asks.wide }
        end if
        return { column_count: src.known, count: count(src.cols), ask: asks.tall,
                 ask_row_name: asks.tall_name, ask_row_align: asks.tall_align }
    end function

    ' One field's name and alignment in a tall asking table, for the window's
    ' functions: the source's column `i`.
    function asking_row_name(src, i)
        if i < 0 or i >= count(src.cols) then
            return ""
        end if
        return string(src.cols[i])
    end function

    function asking_row_align(src, i)
        nums = studio_table.numeric_columns(src)
        if i < 0 or i >= count(nums) then
            return "left"
        end if
        if nums[i] then
            return "right"
        end if
        return "left"
    end function

    function _inline_list(app, key)
        v = app[key]
        if is_unknown(v) then
            return []
        end if
        return v
    end function

    ' The corner: wide <-> tall, per table, in memory like a fold.
    function toggle_tall(app, id)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "block-none", detail: id }
        end if
        k = studio_ui._fold_key(doc.id, id)
        out = []
        found = false
        for each x in studio_ui._inline_list(app, "inline_tall")
            if x = k then
                found = true
            else
                out = append(out, x)
            end if
        end for
        if not found then
            out = append(out, k)
        end if
        app["inline_tall"] = out
        if found then
            return { app: app, action: "table-wide", detail: id }
        end if
        return { app: app, action: "table-tall", detail: id }
    end function

    ' The grip: the height the person dragged a table to, kept per table.
    function set_block_height(app, id, height)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "block-none", detail: id }
        end if
        hs = app["inline_heights"]
        if is_unknown(hs) then
            hs = {}
        end if
        hs[studio_ui._fold_key(doc.id, id)] = height
        app["inline_heights"] = hs
        return { app: app, action: "table-resized", detail: id + " " + string(height) }
    end function

    ' The title: the block's whole table in the grid window -- the export when
    ' one matches this run's code, else the sample -- captioned as the Tables
    ' pane's grid is.
    function open_block_table(app, id)
        none = { app: app, action: "no-table", detail: id, src: studio_table._empty_source(), caption: "" }
        origin = app["inline_tables"]
        if is_unknown(origin) then
            return none
        end if
        o = origin[id]
        if is_unknown(o) then
            return none
        end if
        doc = studio_docs.active_doc(app.dm)
        v = studio_ui.view_for(app)
        app = v.app
        if doc = nothing or v.store = nothing then
            return none
        end if
        r = nothing
        for each x in v.store.results
            if x.result_id = o.result_id then
                r = x
            end if
        end for
        if r = nothing then
            return none
        end if
        src = studio_table._empty_source()
        ts = studio_ui.table_stamp(app, { result: r, store: v.store })
        app = ts.app
        src = studio_table.matching_export(app.paths.home, doc.path, o.name, ts.stamp)
        if src.kind = "none" then
            for each tv in studio_results.vars_of(app.paths.home, v.store, r)
                if tv.name = o.name then
                    src = studio_table.from_preview(tv)
                end if
            end for
        end if
        if src.kind = "none" then
            return none
        end if
        cap = studio_table.caption(o.name, src)
        return { app: app, action: "table", detail: cap, src: src, caption: cap }
    end function

    ' The cheap half: one entry per section that has something to show.
    '
    ' THE LINE IS THE SECTION'S LAST, from the CANONICAL outline, because that
    ' is the text on screen; the STANDING is judged against what this branch
    ' sees (`branch_sections`), as the results pane judges it, so an overlay
    ' does not mark its own results stale. A section no parse has placed, or
    ' one that is gone, has no line to hang a block on and gets none.
    '
    ' A run in flight shows as such under its own section. A refused run
    ' recorded nothing and shows nothing here: the strip and the Errors pane
    ' carry that sentence.
    function inline_plan(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, doc_id: "", entries: [], folded: [] }
        end if
        shown = studio_ui.shows_inline(app)
        v = studio_ui.view_for(app)
        app = v.app
        if not shown then
            return { app: app, doc_id: doc.id, entries: [], folded: [] }
        end if
        if v.st = nothing then
            return { app: app, doc_id: doc.id, entries: [], folded: [] }
        end if
        if v.store = nothing then
            return { app: app, doc_id: doc.id, entries: [], folded: [] }
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        bs = studio_ui.branch_sections(app)
        app = bs.app
        nlines = count(split(doc.content, "\n"))
        live_sid = ""
        sess = studio_ui.exec_session(app)
        if sess != nothing then
            ex = app.exec
            if ex.doc_id = doc.id then
                if studio_session.is_active(sess) then
                    live_sid = sess.section_id
                end if
            end if
        end if
        ' The blocks folded in THIS document, by block id: a section's text and
        ' each of its tables fold one at a time.
        folded = []
        for each k in studio_ui._inline_folded(app)
            if starts_with(k, doc.id + ":") then
                folded = append(folded, mid(k, len(doc.id) + 1, len(k) - len(doc.id) - 1))
            end if
        end for
        entries = []
        for each s in v.st.sections
            usable = s.status != "stale"
            if s.end_line < 1 then
                usable = false
            end if
            if s.end_line > nlines then
                usable = false
            end if
            if usable then
                r = studio_results.latest_in(v.store, s.id, ab.id)
                running = s.id = live_sid
                if running or r != nothing then
                    standing = ""
                    rid = ""
                    if r != nothing then
                        standing = studio_results.standing_of(r, bs.st)
                        rid = r.result_id
                    end if
                    entries = append(entries, { id: "res-" + s.id, sid: s.id, line: s.end_line,
                                                running: running, result_id: rid,
                                                standing: standing })
                end if
            end if
        end for
        ' Each table's own state, in this document: which are TALL, and the
        ' heights the person dragged them to. In memory, like the folds.
        tall = []
        for each k in studio_ui._inline_list(app, "inline_tall")
            if starts_with(k, doc.id + ":") then
                tall = append(tall, mid(k, len(doc.id) + 1, len(k) - len(doc.id) - 1))
            end if
        end for
        heights = {}
        hs = app["inline_heights"]
        if not is_unknown(hs) then
            for each k in keys(hs)
                if starts_with(k, doc.id + ":") then
                    heights[mid(k, len(doc.id) + 1, len(k) - len(doc.id) - 1)] = hs[k]
                end if
            end for
        end if
        return { app: app, doc_id: doc.id, entries: entries, folded: folded, tall: tall, heights: heights }
    end function

    ' What a plan is compared by. The result id stands for its content, which
    ' never changes under one id.
    function inline_signature(plan)
        t = plan.doc_id + json_encode(plan.entries) + json_encode(plan.folded)
        return t + json_encode(default(plan["tall"], [])) + json_encode(default(plan["heights"], {}))
    end function

    ' A run's one-line heading: which section, how it ended, when, and how it
    ' stands now -- the same note the results pane prints.
    ' The block's title says WHAT it is first -- "Output", or "Error" for a
    ' run that failed -- so a result reads as a result and not as more code
    ' (the user, 2026-11-30). Words, not glyphs: the figure fonts are pinned
    ' and lack the arrows. A tinted block and a coloured left bar are asked of
    ' gBASIC (`tone:` on ui.blocks); this is the part Studio can do alone.
    function inline_title(sid, r, standing)
        what = "Output"
        if r.outcome = "failed" or r.outcome = "refused" then
            what = "Error"
        else
            if r.outcome = "finished" and string(r.exit_code) != "0" then
                what = "Error"
            end if
        end if
        t = what + " -- " + sid + "  " + r.outcome
        if r.outcome != "refused" then
            t = t + " exit " + r.exit_code
        end if
        t = t + "  at " + studio_results._when(r.started_epoch)
        return t + studio_results._standing_note(standing)
    end function

    function _cap_lines(text)
        if text = "" then
            return ""
        end if
        lines = split(text, "\n")
        n = count(lines)
        ' A capture ends in a newline, which is not a line of output.
        if lines[n - 1] = "" then
            n = n - 1
        end if
        cap = studio_ui.inline_line_cap()
        keep = n
        if keep > cap then
            keep = cap
        end if
        out = []
        i = 0
        while i < keep
            out = append(out, lines[i])
            i = i + 1
        end while
        if n > cap then
            out = append(out, "... " + string(n - cap) + " more lines in the console")
        end if
        return join(out, "\n")
    end function

    ' The expensive half: the blocks themselves, as `qt.blocks` takes them.
    '
    ' A section's PRINTED output and its errors are one `text` block; each
    ' tabular variable it left is a `table` block of the rows the run kept,
    ' captioned as the grid is, so a sample never passes for the table. A run
    ' that printed nothing, failed at nothing and left no table gets NO block:
    ' a gap under every function definition saying "(no output)" is noise, and
    ' the results pane still has the record.
    function inline_items(app, plan)
        items = []
        v = studio_ui.view_for(app)
        app = v.app
        for each e in plan.entries
            if e.running then
                items = append(items, { id: e.id, line: e.line, kind: "text",
                                        title: e.sid + "  running", tone: "output",
                                        content: "(running)", collapsed: contains(plan.folded, e.id) })
            else
                r = nothing
                for each x in v.store.results
                    if x.result_id = e.result_id then
                        r = x
                    end if
                end for
                if r != nothing then
                    o = { result: r, store: v.store }
                    body = []
                    out = studio_ui._capture_or(app, o, "out_target", "")
                    if out != "" then
                        body = append(body, studio_ui._cap_lines(out))
                    end if
                    ' ERRORS SET APART: under their own heading, after what
                    ' the run printed, so a failure is not read as output.
                    errs = []
                    for each a in r.attribution
                        errs = append(errs, "  line " + a.line + ":" + a.column + "  " + a.message)
                    end for
                    err = studio_ui._capture_or(app, o, "err_target", "")
                    if err != "" then
                        errs = append(errs, studio_ui._cap_lines(err))
                    end if
                    if count(errs) > 0 then
                        if count(body) > 0 then
                            body = append(body, "")
                        end if
                        body = append(body, "-- errors --")
                        for each x in errs
                            body = append(body, x)
                        end for
                    end if
                    title = studio_ui.inline_title(e.sid, r, e.standing)
                    if count(body) > 0 then
                        ' TONE (gBASIC, 2026-11-30): a bar down the block's
                        ' left edge and a tint, so a result reads as a result
                        ' -- the accent for output, the theme's error colour
                        ' for a run that failed (the title says which in words).
                        tone = "output"
                        if starts_with(title, "Error") then
                            tone = "error"
                        end if
                        items = append(items, { id: e.id, line: e.line, kind: "text",
                                                title: title, tone: tone, content: join(body, "\n"),
                                                collapsed: contains(plan.folded, e.id) })
                    end if
                    ' Only a table this section MADE OR CHANGED. The capture
                    ' is the whole scope after the run, and the replay put
                    ' every earlier section's variables in it -- without this,
                    ' a table built at the top would be drawn again under
                    ' every section below it. `mark_changes` judges on the
                    ' shallow descriptor (kind, type, count), so a section
                    ' that rewrote rows without changing how many is not
                    ' seen here; the Tables pane still offers it.
                    for each tv in studio_results.vars_of(app.paths.home, v.store, r)
                        src = studio_table.from_preview(tv)
                        made = default(tv["change"], "") != "same"
                        if src.kind = "none" then
                            made = false
                        end if
                        if made then
                            tid = e.id + "-" + tv.name
                            ' Where this block's table came from, so its title can
                            ' pop it out into the grid window (`open_block_table`).
                            origin = app["inline_tables"]
                            if is_unknown(origin) then
                                origin = {}
                            end if
                            origin[tid] = { name: tv.name, result_id: r.result_id, sid: e.sid }
                            app["inline_tables"] = origin
                            ' THE WHOLE TABLE once its rows were fetched (Fetch
                            ' all rows, in the grid window): the block ASKS for
                            ' each cell it shows, read from the export a window
                            ' at a time (`app.inline_srcs`), so a million rows
                            ' cost the viewport. gBASIC 26d0ee26 tells the one
                            ' function which block asks. Only where the window
                            ' gave Studio the functions; else the sample.
                            content = nothing
                            asks = app["qt_block_ask"]
                            if not is_unknown(asks) then
                                ex = studio_table.matching_export(app.paths.home, studio_docs.active_doc(app.dm).path, tv.name, studio_ui.table_stamp(app, o).stamp)
                                if ex.kind != "none" then
                                    src = ex
                                    srcs = app["inline_srcs"]
                                    if is_unknown(srcs) then
                                        srcs = {}
                                    end if
                                    srcs[tid] = ex
                                    app["inline_srcs"] = srcs
                                    content = studio_ui.table_block_asking(ex, contains(default(plan["tall"], []), tid), asks)
                                end if
                            end if
                            if content = nothing then
                                content = studio_ui.table_block_content(src, contains(default(plan["tall"], []), tid))
                            end if
                            item = { id: tid, line: e.line, kind: "table", tone: "output",
                                     ' Open Table is a BUTTON on the header (gBASIC
                                     ' 9ca13063, Studio's ask); the title bar still
                                     ' opens it too, as it did when it was the only
                                     ' place to press.
                                     title: "Table -- " + studio_table.caption(tv.name, src) + studio_results._standing_note(e.standing),
                                     actions: [ { id: "open-table", label: "Open Table" } ],
                                     content: content,
                                     resizable: true,
                                     collapsed: contains(plan.folded, tid) }
                            h = default(plan["heights"], {})[tid]
                            if not is_unknown(h) then
                                item.max_height = h
                            end if
                            items = append(items, item)
                        end if
                    end for
                end if
            end if
        end for
        return { app: app, items: items }
    end function

    ' ---- documentation comments shown as prose -------------------------------
    '
    ' The second half of the notebook view (proposal §4, stage 2): a run of
    ' comment lines that begin with `''` is Markdown, and the editor shows it
    ' formatted IN PLACE OF the comment -- gBASIC §0.38's fold over the run
    ' with a `markdown` block covering its first line. The file keeps the
    ' comments, and the program runs exactly as before: `''` is an ordinary
    ' comment to the language, whose text happens to start with a quote.
    '
    ' The run the CARET is in is shown as text, so it can be edited: put the
    ' caret on the prose (a click on it, or an arrow key onto it) and the
    ' comment comes back; move away and it is prose again. That is the whole
    ' editing model, and it needs no mode.
    '
    ' WHICH LINES ARE COMMENTS is the parser's answer (`source_comments`), not
    ' a text scan, so a `''` inside a string or an `sql` body is not prose.

    function shows_prose(app)
        v = app.model.settings["show_doc_prose"]
        if is_unknown(v) then
            return true
        end if
        if not is_boolean(v) then
            return true
        end if
        return v
    end function

    function toggle_prose(app)
        st = app.model.settings
        now = not studio_ui.shows_prose(app)
        st.show_doc_prose = now
        app.model.settings = st
        if now then
            return { app: app, action: "prose-on", detail: "" }
        end if
        return { app: app, action: "prose-off", detail: "" }
    end function

    ' What makes a comment documentation, and the runs of it in a text. Both
    ' live in `studio_sections`, because a prose run also ENDS a section of
    ' statements there -- one answer for the editor, the export and the cells.
    function doc_marker()
        return studio_sections.doc_marker()
    end function

    function prose_runs_of(text)
        return studio_sections.prose_runs(text)
    end function

    ' The runs of the ACTIVE document, cached on its content: the caret poll
    ' asks at sixteen ticks a second and a parse per tick is work for nothing.
    function _prose_runs(app, doc)
        cache = app["prose_cache"]
        if not is_unknown(cache) then
            if cache.doc_id = doc.id then
                if cache.content = doc.content then
                    return { app: app, runs: cache.runs }
                end if
            end if
        end if
        runs = studio_ui.prose_runs_of(doc.content).runs
        app["prose_cache"] = { doc_id: doc.id, content: doc.content, runs: runs }
        return { app: app, runs: runs }
    end function

    ' The run holding 1-based `line`, as its start line; 0 for none.
    function _prose_run_at(runs, line)
        for each x in runs
            if line >= x.start_line then
                if line <= x.end_line then
                    return x.start_line
                end if
            end if
        end for
        return 0
    end function

    ' Which run the caret has opened as text in the active document, 0 for
    ' none. `sync_cursor` compares it before and after a move, so the window
    ' redraws when the caret crosses into or out of a run and not on every
    ' key.
    function prose_open_at(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, at: 0 }
        end if
        if not studio_ui.shows_prose(app) then
            return { app: app, at: 0 }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, at: 0 }
        end if
        pr = studio_ui._prose_runs(app, doc)
        return { app: pr.app, at: studio_ui._prose_run_at(pr.runs, doc.cursor.line) }
    end function

    ' The plan: every run shown as prose, which is every run but the one the
    ' caret is in. Cheap, and compared by the renderer like `inline_plan`.
    function prose_plan(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, doc_id: "", entries: [], open: 0 }
        end if
        if not studio_ui.shows_prose(app) then
            return { app: app, doc_id: doc.id, entries: [], open: 0 }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, doc_id: doc.id, entries: [], open: 0 }
        end if
        pr = studio_ui._prose_runs(app, doc)
        app = pr.app
        open = studio_ui._prose_run_at(pr.runs, doc.cursor.line)
        entries = []
        for each x in pr.runs
            if x.start_line != open then
                bid = "doc-" + x.start_line
                entries = append(entries, { id: bid, from: x.start_line,
                                            to: x.end_line, markdown: x.markdown })
            end if
        end for
        return { app: app, doc_id: doc.id, entries: entries, open: open }
    end function

    ' A `markdown` block over each run's first line, at the largest height
    ' there is, because prose that scrolls inside a box is not reading, and
    ' with NO HEADER (gBASIC ace47a0d; Matthew, 2026-12-08: the cleaner look
    ' over folding): the prose reads as part of the page. A header-less block
    ' cannot be collapsed, so a paragraph no longer folds; putting the caret
    ' in it (a click) still shows it as text to edit.
    function prose_items(plan)
        items = []
        for each e in plan.entries
            items = append(items, { id: e.id, line: e.from, kind: "markdown", content: e.markdown,
                                    covers: true, max_height: 2000, header: false })
        end for
        return items
    end function

    ' And the fold that hides the rest of each run. A one-line run needs none:
    ' its block covers the one line there is.
    function prose_folds(plan)
        folds = []
        for each e in plan.entries
            if e.to > e.from then
                folds = append(folds, { from: e.from, to: e.to })
            end if
        end for
        return folds
    end function

    ' ---- step breaks: a margin click splits a section (2026-11-30) ----------
    '
    ' For statistical work or a data flow, a person wants to run in STEPS, with
    ' output between them, at places only they know. A click in the margin
    ' beside a top-level statement puts `'' ---` above it (at its indentation),
    ' and the statements above and below become two sections. IN THE FILE, by
    ' the user's choice: visible, carried by git and every editor, ignored by
    ' plain gBASIC, never drifting onto the wrong line. Clicking the marker --
    ' or the line under it -- again takes it out. UNDOABLE: the answer carries
    ' the change as an `edit`, which the window applies with gBASIC's
    ' `ui.replace_text` -- one undoable step, the caret staying on its text and
    ' the rest of the undo history kept -- so the editor already holds the
    ' model's text and the redraw writes nothing. (Writing the text whole, as
    ' Studio otherwise does, clears an editor's undo history.)

    function _is_step_line(raw)
        return trim(raw) = studio_sections.step_break_marker()
    end function

    ' The step breaks in the active document, as 0-based lines (the margin's
    ' `break` mark, beside each).
    function step_break_lines(app)
        doc = studio_docs.active_doc(app.dm)
        out = []
        if doc = nothing then
            return out
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return out
        end if
        i = 0
        for each l in split(doc.content, "\n")
            if studio_ui._is_step_line(l) then
                out = append(out, i)
            end if
            i = i + 1
        end for
        return out
    end function

    function _without_line(lines, k)
        out = []
        i = 0
        for each l in lines
            if i != k then
                out = append(out, l)
            end if
            i = i + 1
        end for
        return out
    end function

    ' A margin click on 1-based `line1`. Answers `{ app, action, detail, line }`,
    ' `line` the 1-based line the clicked statement is on afterwards (0 when
    ' nothing moved).
    function toggle_step_break(app, line1)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "break-none", detail: "", line: 0 }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, action: "break-not-gbasic", detail: "", line: 0 }
        end if
        lines = split(doc.content, "\n")
        if line1 < 1 or line1 > count(lines) then
            return { app: app, action: "break-none", detail: "", line: 0 }
        end if
        ' A click ON a marker, or on the line under one, takes it out.
        k = 0 - 1
        if studio_ui._is_step_line(lines[line1 - 1]) then
            k = line1 - 1
        else
            if line1 > 1 then
                if studio_ui._is_step_line(lines[line1 - 2]) then
                    k = line1 - 2
                end if
            end if
        end if
        if k >= 0 then
            app = studio.edit_document(app, doc.id, join(studio_ui._without_line(lines, k), "\n"))
            ' The marker line and its line end; the last line of a file takes
            ' the line end BEFORE it instead.
            ed = { line: k + 1, column: 1, line2: k + 2, column2: 1, text: "" }
            if k + 1 >= count(lines) then
                ed = { line: k, column: len(lines[k - 1]) + 1, line2: k + 1,
                       column2: len(lines[k]) + 1, text: "" }
            end if
            return { app: app, action: "break-removed", detail: string(k + 1), line: k + 1, edit: ed }
        end if
        starts = studio_sections.scope_starts(doc.content)
        if starts = nothing then
            return { app: app, action: "break-no-parse", detail: "", line: 0 }
        end if
        at = 0 - 1
        i = 0
        for each st in starts
            if st.line = line1 then
                at = i
            end if
            i = i + 1
        end for
        if at < 0 then
            return { app: app, action: "break-not-here", detail: string(line1), line: 0 }
        end if
        ' A section already starting here -- a declaration, the first
        ' statement, one after a declaration or a paragraph -- is gBASIC's
        ' answer (`source_sections`), not a second copy of its rule.
        if studio_sections.starts_section(doc.content, line1) then
            return { app: app, action: "break-already", detail: string(line1), line: 0 }
        end if
        raw = lines[line1 - 1]
        indent = left(raw, len(raw) - len(studio_ui._ltrim(raw)))
        out = []
        i = 0
        for each l in lines
            if i = line1 - 1 then
                out = append(out, indent + studio_sections.step_break_marker())
            end if
            out = append(out, l)
            i = i + 1
        end for
        app = studio.edit_document(app, doc.id, join(out, "\n"))
        return { app: app, action: "break-added", detail: string(line1), line: line1 + 1,
                 edit: { line: line1, column: 1, line2: line1, column2: 1,
                         text: indent + studio_sections.step_break_marker() + "\n" } }
    end function

    function _ltrim(s)
        i = 0
        while i < len(s)
            c = mid(s, i, 1)
            if c != " " and c != "\t" then
                break
            end if
            i = i + 1
        end while
        return mid(s, i, len(s) - i)
    end function

    ' ---- the combined view as Markdown (proposal §4, stage 3) ---------------
    '
    ' What the editor shows, written out as ONE Markdown document: the prose
    ' runs as the Markdown they are, the code between them in `basic` fences
    ' (the fence the book's manuscript uses), and each section's last result
    ' under the section that made it -- printed output in a `text` fence, a
    ' table as a pipe table captioned as the grid is. Studio does not paginate;
    ' the publisher does, from this.
    '
    ' ONLY A CURRENT RESULT IS WRITTEN. A publication has to be one deliberate
    ' run whose code and output correspond, so a result whose section changed
    ' since it ran is LEFT OUT and counted, never printed under code it did not
    ' come from. The notice says how many, so a short export is not a mystery.

    ' Where a document's export goes: beside it, `.md` for its suffix.
    function export_path(path)
        leaf = studio_ui._leaf(path)
        dir = left(path, len(path) - len(leaf))
        stem = leaf
        dot = 0
        i = 0
        while i < len(leaf)
            if mid(leaf, i, 1) = "." then
                dot = i
            end if
            i = i + 1
        end while
        if dot > 0 then
            stem = left(leaf, dot)
        end if
        return dir + stem + ".md"
    end function

    ' The export's first line. It says where the text comes from, and it is
    ' how Studio knows a file of that name is its own to overwrite: a README.md
    ' somebody wrote by hand does not start with it, and is refused.
    function export_marker(leaf)
        return "<!-- gBASIC Studio export of " + leaf + ". Edit " + leaf + ", not this file. -->"
    end function

    ' A fenced block. A body that itself holds a fence gets a longer one, which
    ' is CommonMark's own rule for nesting them.
    function _md_fence(lang, body)
        f = "```"
        while contains(body, f)
            f = f + "`"
        end while
        return f + lang + "\n" + body + "\n" + f
    end function

    function _md_cell(text)
        t = replace(string(text), "\\", "\\\\")
        t = replace(t, "|", "\\|")
        return replace(t, "\n", " ")
    end function

    ' A table as a pipe table, numbers right-aligned by the grid's own rule,
    ' with the grid's caption under it -- so a SAMPLE says so on the page too.
    function _md_table(name, src)
        head = []
        rule = []
        nums = studio_table.numeric_columns(src)
        i = 0
        for each c in src.cols
            head = append(head, studio_ui._md_cell(c))
            if nums[i] then
                rule = append(rule, "---:")
            else
                rule = append(rule, "---")
            end if
            i = i + 1
        end for
        out = ["| " + join(head, " | ") + " |", "| " + join(rule, " | ") + " |"]
        for each row in src.rows
            cells = []
            for each x in row
                cells = append(cells, studio_ui._md_cell(x))
            end for
            out = append(out, "| " + join(cells, " | ") + " |")
        end for
        return join(out, "\n") + "\n\n*" + studio_table.caption(name, src) + "*"
    end function

    ' A code chunk as a fence, its blank lines at either end dropped; "" when
    ' nothing is left, so two paragraphs in a row do not get an empty listing
    ' between them.
    function _md_code(lines)
        a = 0
        b = count(lines)
        while a < b
            if trim(lines[a]) != "" then
                break
            end if
            a = a + 1
        end while
        while b > a
            if trim(lines[b - 1]) != "" then
                break
            end if
            b = b - 1
        end while
        if a = b then
            return ""
        end if
        keep = []
        i = a
        while i < b
            keep = append(keep, lines[i])
            i = i + 1
        end while
        return studio_ui._md_fence("basic", join(keep, "\n"))
    end function

    ' One result as Markdown chunks: what it printed and its errors, then each
    ' table it made or changed (`inline_items`' rule, for the same reason).
    function _md_result(app, store, r)
        o = { result: r, store: store }
        chunks = []
        body = []
        out = studio_ui._capture_or(app, o, "out_target", "")
        if ends_with(out, "\n") then
            out = left(out, len(out) - 1)
        end if
        if out != "" then
            body = append(body, out)
        end if
        for each a in r.attribution
            body = append(body, a.line + ":" + a.column + "  " + a.message)
        end for
        err = studio_ui._capture_or(app, o, "err_target", "")
        if ends_with(err, "\n") then
            err = left(err, len(err) - 1)
        end if
        if err != "" then
            body = append(body, err)
        end if
        if count(body) > 0 then
            chunks = append(chunks, studio_ui._md_fence("text", join(body, "\n")))
        end if
        for each tv in studio_results.vars_of(app.paths.home, store, r)
            src = studio_table.from_preview(tv)
            made = default(tv["change"], "") != "same"
            if src.kind = "none" then
                made = false
            end if
            if made then
                chunks = append(chunks, studio_ui._md_table(tv.name, src))
            end if
        end for
        return chunks
    end function

    ' The whole export, decided and not written: `{ app, ok, why, text,
    ' results, left_out }`. Refuses (`ok` false, `why` an action) for no
    ' document, a document that is not gBASIC, a gBASIC that cannot say which
    ' lines are comments, and a file that does not parse -- whose results
    ' cannot be placed, and which is not something to publish.
    function export_markdown_text(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, ok: false, why: "export-no-doc", text: "", results: 0, left_out: 0 }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, ok: false, why: "export-not-gbasic", text: "", results: 0, left_out: 0 }
        end if
        v = studio_ui.view_for(app)
        app = v.app
        if v.st = nothing then
            return { app: app, ok: false, why: "export-no-parse", text: "", results: 0, left_out: 0 }
        end if
        if not studio_ui.parses(v.st) then
            return { app: app, ok: false, why: "export-no-parse", text: "", results: 0, left_out: 0 }
        end if
        pr = studio_ui.prose_runs_of(doc.content)
        lines = split(doc.content, "\n")
        n = count(lines)
        if n > 0 then
            if lines[n - 1] = "" then
                n = n - 1
            end if
        end if
        ' What goes under each line: the results of the sections ending there.
        after = {}
        shown = 0
        left_out = 0
        if v.store != nothing then
            ab = studio_ui.active_branch(app)
            app = ab.app
            bs = studio_ui.branch_sections(app)
            app = bs.app
            for each s in v.st.sections
                usable = s.status != "stale"
                if s.end_line < 1 then
                    usable = false
                end if
                if s.end_line > n then
                    usable = false
                end if
                if usable then
                    r = studio_results.latest_in(v.store, s.id, ab.id)
                    if r != nothing then
                        if studio_results.standing_of(r, bs.st) = "current" then
                            chunks = studio_ui._md_result(app, v.store, r)
                            if count(chunks) > 0 then
                                k = string(s.end_line)
                                was = after[k]
                                if is_unknown(was) then
                                    was = []
                                end if
                                for each c in chunks
                                    was = append(was, c)
                                end for
                                after[k] = was
                                shown = shown + 1
                            end if
                        else
                            left_out = left_out + 1
                        end if
                    end if
                end if
            end for
        end if
        starts = {}
        for each x in pr.runs
            starts[string(x.start_line)] = x
        end for
        out = [studio_ui.export_marker(studio_ui._leaf(doc.path))]
        code = []
        i = 1
        while i <= n
            run = starts[string(i)]
            if not is_unknown(run) then
                c = studio_ui._md_code(code)
                if c != "" then
                    out = append(out, c)
                end if
                code = []
                out = append(out, run.markdown)
                i = run.end_line + 1
            else
                code = append(code, lines[i - 1])
                more = after[string(i)]
                if not is_unknown(more) then
                    c = studio_ui._md_code(code)
                    if c != "" then
                        out = append(out, c)
                    end if
                    code = []
                    for each m in more
                        out = append(out, m)
                    end for
                end if
                i = i + 1
            end if
        end while
        c = studio_ui._md_code(code)
        if c != "" then
            out = append(out, c)
        end if
        return { app: app, ok: true, why: "", text: join(out, "\n\n") + "\n",
                 results: shown, left_out: left_out }
    end function

    ' File > Export as Markdown: the export, written beside the document. A
    ' file of that name that Studio did not write is REFUSED rather than
    ' overwritten -- the name is the obvious one for a hand-written page.
    function export_markdown(app)
        e = studio_ui.export_markdown_text(app)
        app = e.app
        if not e.ok then
            return { app: app, action: e.why, detail: "" }
        end if
        doc = studio_docs.active_doc(app.dm)
        path = studio_ui.export_path(doc.path)
        probe{file} = path
        if exists(probe) then
            had = read(probe)
            first = split(had, "\n")[0]
            if first != studio_ui.export_marker(studio_ui._leaf(doc.path)) then
                return { app: app, action: "export-exists", detail: path }
            end if
        end if
        if studio_ui._export_open_dirty(app, path) then
            return { app: app, action: "export-open-dirty", detail: path }
        end if
        f{file} = path
        write(f, e.text)
        app = studio_ui._show_export(app, doc.project_id, path)
        return { app: app, action: "exported",
                 detail: studio_ui._leaf(path) + " " + string(e.results) + " " + string(e.left_out) }
    end function

    ' An export nobody can see is a status line about a file somewhere. So the
    ' written file is OPENED and made the active tab -- reloaded first when it
    ' was already open, which is safe only because an export over an open copy
    ' with unsaved edits is refused before anything is written (below).
    function _show_export(app, project_id, path)
        id = studio_docs.find_open(app.dm, path)
        if id != "" then
            r = studio_docs.reload(app.dm, id)
            app.dm = studio_docs.set_active(r.dm, id)
            return app
        end if
        o = studio.open_file(app, project_id, path)
        return o.app
    end function

    ' Writing over a file open with unsaved edits would leave that buffer in
    ' conflict with what the export just wrote, and reloading it would discard
    ' the edits. Neither is Studio's call to make.
    function _export_open_dirty(app, path)
        id = studio_docs.find_open(app.dm, path)
        if id = "" then
            return false
        end if
        for each d in app.dm.docs
            if d.id = id then
                return studio_docs.is_dirty(d)
            end if
        end for
        return false
    end function

    ' ---- the whole file as a measured program (the book's own gate) ---------
    '
    ' gbasic-books' `tools/check-measured.py` re-runs a block marked
    ' `<!--measured: program NAME.bas-->` against the book's pinned gBASIC and
    ' fails the build when the output or the exit status moved. Export as
    ' Markdown cannot write one: a section's output depends on the replay
    ' prefix in front of it. A WHOLE-FILE run is what the checker does, so this
    ' runs the file the way it will -- alone in an empty directory, under its
    ' own name, with no GBASIC_PATH -- TWICE, and writes the block only when
    ' both runs agree. A program that prints the time is a block that fails
    ' the book's build, and the author should hear that now.

    function measured_path(path)
        p = studio_ui.export_path(path)
        return left(p, len(p) - 3) + ".measured.md"
    end function

    function measured_timeout()
        return 10
    end function

    ' The text the checker will run: it writes the block's lines with leading
    ' and trailing blank lines stripped, so that is what is run here too, or a
    ' diagnostic's line number would differ between the two.
    function _measured_code(content)
        lines = split(content, "\n")
        a = 0
        b = count(lines)
        while a < b
            if trim(lines[a]) != "" then
                break
            end if
            a = a + 1
        end while
        while b > a
            if trim(lines[b - 1]) != "" then
                break
            end if
            b = b - 1
        end while
        out = []
        i = a
        while i < b
            out = append(out, lines[i])
            i = i + 1
        end while
        return join(out, "\n")
    end function

    ' A line the checker would read as something else: a fence ends the block
    ' wherever one starts a line, and `--- output` and its siblings start a
    ' section. The 1-based line, or 0. A word merely BEGINNING with a section
    ' name (`--- outputs`) is refused too; over-refusing costs a rewording.
    function _measured_clash(lines)
        i = 0
        for each l in lines
            i = i + 1
            if left(l, 3) = "```" then
                return i
            end if
            t = trim(l)
            if len(t) > 3 and left(t, 3) = "---" then
                if mid(t, 3, 1) = " " or mid(t, 3, 1) = "\t" then
                    rest = trim(mid(t, 3, len(t) - 3))
                    for each w in ["file", "input", "output", "contains", "exit", "argv"]
                        if left(rest, len(w)) = w then
                            return i
                        end if
                    end for
                end if
            end if
        end for
        return 0
    end function

    ' The checker reads the program through a terminal emulator that drops
    ' every control character but the newline, so output carrying a tab, a
    ' carriage return or an escape can never match what was captured here.
    function _has_control(text)
        for each c in ["\t", "\r", chr(27), chr(0)]
            if contains(text, c) then
                return true
            end if
        end for
        return false
    end function

    function _rstrip(s)
        n = len(s)
        while n > 0
            if mid(s, n - 1, 1) != " " then
                break
            end if
            n = n - 1
        end while
        return left(s, n)
    end function

    function _measured_lines(text)
        all = []
        last = 0
        for each l in split(text, "\n")
            all = append(all, studio_ui._rstrip(l))
            if all[count(all) - 1] != "" then
                last = count(all)
            end if
        end for
        out = []
        i = 0
        while i < last
            out = append(out, all[i])
            i = i + 1
        end while
        return out
    end function

    ' The block, from the code and ONE run ({stdout, stderr, exit_code}).
    ' Nothing on stderr: `--- output`, exact. Something on stderr: the
    ' checker sees both streams interleaved on one terminal and Studio has
    ' them on two pipes, so the order between them is not known here -- the
    ' block says `--- contains` instead, every line, which is order-free.
    function measured_text(leaf, code, run)
        if code = "" then
            return { ok: false, why: "measured-empty", detail: "", text: "", mode: "", lines: 0 }
        end if
        at = studio_ui._measured_clash(split(code, "\n"))
        if at > 0 then
            return { ok: false, why: "measured-clash", detail: string(at), text: "", mode: "", lines: 0 }
        end if
        if studio_ui._has_control(run.stdout + run.stderr) then
            return { ok: false, why: "measured-control", detail: "", text: "", mode: "", lines: 0 }
        end if
        mode = "output"
        body = studio_ui._measured_lines(run.stdout)
        if run.stderr != "" then
            mode = "contains"
            body = []
            for each l in studio_ui._measured_lines(run.stdout + "\n" + run.stderr)
                if trim(l) != "" then
                    body = append(body, trim(l))
                end if
            end for
        end if
        if studio_ui._measured_clash(body) > 0 then
            return { ok: false, why: "measured-output-clash", detail: "", text: "", mode: "", lines: 0 }
        end if
        t = studio_ui.export_marker(leaf) + "\n\n"
        t = t + "<!--measured: program " + leaf + "-->\n```\n" + code + "\n"
        if count(body) > 0 then
            t = t + "--- " + mode + "\n" + join(body, "\n") + "\n"
        end if
        t = t + "--- exit " + string(run.exit_code) + "\n```\n"
        return { ok: true, why: "", detail: "", text: t, mode: mode, lines: count(body) }
    end function

    ' Run the code once, as the checker will.
    function _measured_run(app, doc, found, code)
        return studio_ui._measured_run_with(app, doc, found, code, "")
    end function

    ' The same, with `given` as the program's standard input (and its end).
    function _measured_run_with(app, doc, found, code, given)
        dir = app.paths.home + "/scratch/measured-" + doc.id
        persist.ensure_dir(dir)
        leaf = studio_ui._leaf(doc.path)
        f{file} = dir + "/" + leaf
        write(f, code + "\n")
        opts = { command: found, args: [leaf], cwd: dir,
                 env: { GBASIC_PATH: nothing },
                 timeout: studio_ui.measured_timeout() }
        opts = studio_ui._no_input(opts)
        if given != "" and has(opts, "input") then
            opts.input = given
        end if
        r = process.run(opts)
        if exists(f) then
            delete(f)
        end if
        return r
    end function

    ' A program run to be MEASURED or CHECKED reads nothing: `input: ""`
    ' (gBASIC 2026-11-28) gives it end of input at once, where it used to
    ' inherit Studio's own standard input and wait on it until the timeout.
    ' Not on Windows yet -- gBASIC refuses the option there, saying so -- so
    ' there a program that reads input still waits out the timeout.
    function _no_input(opts)
        if studio_paths.os_name() != "windows" then
            opts.input = ""
        end if
        return opts
    end function

    function export_measured(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "export-no-doc", detail: "" }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { app: app, action: "export-not-gbasic", detail: "" }
        end if
        leaf = studio_ui._leaf(doc.path)
        code = studio_ui._measured_code(doc.content)
        ' Checked before running anything: a refusal about the TEXT should not
        ' cost two runs of it.
        pre = studio_ui.measured_text(leaf, code, { stdout: "", stderr: "", exit_code: 0 })
        if not pre.ok then
            return { app: app, action: pre.why, detail: pre.detail }
        end if
        interp = studio_session.default_interpreter()
        pin = studio_projfile.read_spec(studio_ui.project_path_for(app, doc))
        if pin.interpreter != "" then
            interp = pin.interpreter
        end if
        found = studio_ui._interpreter_path(interp)
        if found = "" then
            return { app: app, action: "no-interpreter", detail: interp }
        end if
        runs = []
        for each n in [1, 2]
            r = studio_ui._measured_run(app, doc, found, code)
            if r.timed_out then
                return { app: app, action: "measured-timeout", detail: "" }
            end if
            if r.signal != 0 then
                return { app: app, action: "measured-signal", detail: string(r.signal) }
            end if
            runs = append(runs, r)
        end for
        if runs[0].stdout != runs[1].stdout or runs[0].stderr != runs[1].stderr or runs[0].exit_code != runs[1].exit_code then
            return { app: app, action: "measured-unstable", detail: "" }
        end if
        ' DOES IT READ INPUT? Both runs above had end of input at once (`input:
        ' ""`), which is not what the book's checker gives: it runs the program
        ' on a TERMINAL, so a program that reads input waits there and is hung
        ' up (status 129) -- measured with check-measured.py. A third run with
        ' a line of input tells: output that changes means the program reads
        ' it, and the block could never pass. Refused now, by name, where it
        ' used to wait out the timeout first. (A program that reads input and
        ' prints nothing different is not caught; the book's build will say.)
        if studio_paths.os_name() != "windows" then
            probe = studio_ui._measured_run_with(app, doc, found, code, "studio-input-probe\n")
            if probe.stdout != runs[0].stdout or probe.stderr != runs[0].stderr or probe.exit_code != runs[0].exit_code then
                return { app: app, action: "measured-reads-input", detail: "" }
            end if
        end if
        m = studio_ui.measured_text(leaf, code, runs[0])
        if not m.ok then
            return { app: app, action: m.why, detail: m.detail }
        end if
        path = studio_ui.measured_path(doc.path)
        probe{file} = path
        if exists(probe) then
            had = read(probe)
            if split(had, "\n")[0] != studio_ui.export_marker(leaf) then
                return { app: app, action: "export-exists", detail: path }
            end if
        end if
        if studio_ui._export_open_dirty(app, path) then
            return { app: app, action: "export-open-dirty", detail: path }
        end if
        out{file} = path
        write(out, m.text)
        app = studio_ui._show_export(app, doc.project_id, path)
        return { app: app, action: "measured-exported",
                 detail: studio_ui._leaf(path) + " " + string(runs[0].exit_code) + " " + string(m.lines) + " " + m.mode }
    end function

    ' ---- what this window's backend can do (gBASIC 0.12.0's capability groups)
    '
    ' `ui.can(group)` is asked ONCE, at launch, by the entry point, and the
    ' answers ride on the app as `ui_can`, so the shell -- which must not call
    ' `ui.` (the `qt_shell_pure` tripwire) -- can decide by them. A caller that
    ' never probed (every headless tier) gets Qt's answer, every group, which is
    ' why no golden moved. Measured with `GBASIC_UI_WITHHOLD` first
    ' (docs/whisker_readiness.md): each group Studio leans on, withheld,
    ' stopped it before its window was built.
    function ui_can(app, group)
        c = app["ui_can"]
        if is_unknown(c) then
            return true
        end if
        v = c[group]
        if is_unknown(v) then
            return true
        end if
        return v
    end function

    ' ---- a lesson: its checks and its student edition (proposal §9, stage 4) -
    '
    ' The markers and the edition are `studio_lesson`'s; what a press MEANS is
    ' here. Check Lesson asks two different questions depending on whose file
    ' it is. The INSTRUCTOR'S (it has solutions or private checks): does every
    ' solution pass every check, and does the student edition built from it
    ' FAIL them -- an exercise whose starter already passes gives itself away.
    ' A STUDENT'S (no solutions): which exercises pass their public checks.
    '
    ' Each exercise is its own run of the whole file with only that
    ' exercise's checks live, so one unfinished exercise cannot hide another's
    ' result. Blocking, with a timeout, like the measured export: there is no
    ' section to file a result against, and the answer is wanted now.

    function lesson_timeout()
        return 10
    end function

    ' Beside the lesson, in the lesson's own extension: `stats.gbas` gives
    ' `stats.student.gbas`, a `.bas` one `.student.bas`.
    function student_path(path)
        p = studio_ui.export_path(path)
        leaf = studio_ui._leaf(path)
        ext = studio_ui.gbasic_ext()
        for each e in studio_ui.gbasic_suffixes()
            if ends_with(lower(leaf), e) then
                ext = right(leaf, len(e))
                break
            end if
        end for
        return left(p, len(p) - 3) + ".student" + ext
    end function

    ' The interpreter a run of this document uses: the project's pin, else
    ' Studio's own. "" when it is not there.
    function _doc_interpreter(app, doc)
        interp = studio_session.default_interpreter()
        pin = studio_projfile.read_spec(studio_ui.project_path_for(app, doc))
        if pin.interpreter != "" then
            interp = pin.interpreter
        end if
        return { found: studio_ui._interpreter_path(interp), interp: interp,
                 gbasic_path: pin.gbasic_path }
    end function

    ' The active document as a lesson, or a refusal.
    function _lesson_doc(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { ok: false, why: "lesson-no-doc", detail: "" }
        end if
        if not studio_ui.is_gbasic(doc.path) then
            return { ok: false, why: "lesson-not-gbasic", detail: "" }
        end if
        l = studio_lesson.parse(doc.content)
        if not l.is_lesson then
            return { ok: false, why: "lesson-none", detail: "" }
        end if
        if count(l.problems) > 0 then
            p = l.problems[0]
            return { ok: false, why: "lesson-problems",
                     detail: string(p.line) + " " + string(count(l.problems)) + " " + p.message }
        end if
        return { ok: true, why: "", detail: "", doc: doc, lesson: l }
    end function

    ' One exercise's checks, run against `text`. From the document's own
    ' folder, so a lesson that reads a data file beside it finds it.
    function _lesson_run(app, doc, found, envr, text, lesson, ex_id, private)
        dir = app.paths.home + "/scratch"
        persist.ensure_dir(dir)
        path = dir + "/lesson-" + doc.id + ".bas"
        persist.write_text_atomic(path, studio_lesson.check_program(text, lesson, ex_id, private))
        leaf = studio_ui._leaf(doc.path)
        opts = { command: found, args: [path], cwd: left(doc.path, len(doc.path) - len(leaf)),
                 timeout: studio_ui.lesson_timeout() }
        if count(keys(envr)) > 0 then
            opts.env = envr
        end if
        r = process.run(studio_ui._no_input(opts))
        f{file} = path
        if exists(f) then
            delete(f)
        end if
        if r.timed_out then
            return { outcome: "error", passed: [], failed: [], missing: [],
                     message: "did not finish within " + string(studio_ui.lesson_timeout()) + " seconds" }
        end if
        return studio_lesson.read_run(r, studio_lesson.expected(lesson, ex_id, private))
    end function

    function check_lesson(app)
        d = studio_ui._lesson_doc(app)
        if not d.ok then
            return { app: app, action: d.why, detail: d.detail }
        end if
        doc = d.doc
        l = d.lesson
        ip = studio_ui._doc_interpreter(app, doc)
        if ip.found = "" then
            return { app: app, action: "no-interpreter", detail: ip.interp }
        end if
        envr = {}
        if ip.gbasic_path != "" then
            envr.GBASIC_PATH = ip.gbasic_path
        end if
        rows = []
        good = 0
        ' How many exercises the student edition ALREADY passes: an exercise
        ' that gives itself away is the one thing about an edition worth
        ' counting. One that fails, or does not run because the student has
        ' a function to write, is what an exercise is.
        gaps = 0
        ed = nothing
        if l.has_solutions then
            et = studio_lesson.student_text(doc.content, l, studio_ui._leaf(doc.path))
            ed = { text: et, lesson: studio_lesson.parse(et) }
        end if
        for each x in l.exercises
            row = { id: x.id, title: x.title, line: x.end_line, own: nothing, edition: nothing }
            row.own = studio_ui._lesson_run(app, doc, ip.found, envr, doc.content, l, x.id, true)
            if row.own.outcome = "pass" then
                good = good + 1
            end if
            if ed != nothing then
                row.edition = studio_ui._lesson_run(app, doc, ip.found, envr, ed.text, ed.lesson, x.id, false)
                if row.edition.outcome = "pass" then
                    gaps = gaps + 1
                end if
            end if
            rows = append(rows, row)
        end for
        app["lesson_checks"] = { doc_id: doc.id, content: doc.content,
                                 instructor: l.has_solutions, rows: rows }
        kind = "student"
        if l.has_solutions then
            kind = "instructor"
        end if
        return { app: app, action: "lesson-checked",
                 detail: kind + " " + string(count(rows)) + " " + string(good) + " " + string(gaps) }
    end function

    ' The note under one exercise. Words, not glyphs: the figure fonts are
    ' pinned, and a tick a font lacks is a box.
    function lesson_note(row, instructor)
        o = row.own
        if not instructor then
            n = count(o.passed) + count(o.failed) + count(o.missing)
            if o.outcome = "pass" then
                return "**Done.** " + row.title + ": all " + string(n) + " check(s) pass."
            end if
            if o.outcome = "fail" then
                return "**Not yet.** " + row.title + ": " + studio_ui._lesson_failing(o.failed) + "."
            end if
            return "**Does not run.** " + row.title + ": " + o.message
        end if
        t = ""
        if o.outcome = "pass" then
            t = "**Solution passes** its " + string(count(o.passed)) + " check(s)."
        else
            if o.outcome = "fail" then
                t = "**Solution fails:** " + studio_ui._lesson_failing(o.failed) + "."
            else
                t = "**Solution does not run:** " + o.message
            end if
        end if
        ' The edition's line numbers are not this file's, so its result is
        ' told in counts -- and a crash says whose line it was.
        e = row.edition
        if e != nothing then
            m = count(e.passed) + count(e.failed) + count(e.missing)
            if e.outcome = "pass" then
                t = t + " **The starter already passes** every public check, so the exercise gives itself away."
            else
                if e.outcome = "fail" then
                    t = t + " The student edition fails " + string(count(e.failed)) + " of its " + string(m) + " public check(s), as it should until the student does the exercise."
                else
                    t = t + " **The student edition does not run**, at its " + e.message
                end if
            end if
        end if
        return t
    end function

    ' "the check on line 9 fails" / "the checks on lines 37, 38 fail".
    function _lesson_failing(lines)
        parts = []
        for each k in lines
            parts = append(parts, string(k))
        end for
        if count(parts) = 1 then
            return "the check on line " + parts[0] + " fails"
        end if
        return "the checks on lines " + join(parts, ", ") + " fail"
    end function

    function _from(a, k)
        out = []
        i = k
        while i < count(a)
            out = append(out, a[i])
            i = i + 1
        end while
        return out
    end function

    ' The blocks: one note under each exercise's last marker, while the text
    ' is still the text that was checked. An edit makes every note stale, and
    ' a stale note is dropped rather than shown about code that changed.
    function lesson_plan(app)
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { doc_id: "", entries: [] }
        end if
        lc = app["lesson_checks"]
        if is_unknown(lc) then
            return { doc_id: doc.id, entries: [] }
        end if
        if lc.doc_id != doc.id or lc.content != doc.content then
            return { doc_id: doc.id, entries: [] }
        end if
        folded = studio_ui._inline_folded(app)
        entries = []
        for each r in lc.rows
            bid = "lesson-" + r.id
            entries = append(entries, { id: bid, line: r.line,
                                        note: studio_ui.lesson_note(r, lc.instructor),
                                        title: "Exercise: " + r.title,
                                        collapsed: contains(folded, studio_ui._fold_key(doc.id, bid)) })
        end for
        return { doc_id: doc.id, entries: entries }
    end function

    function lesson_items(plan)
        items = []
        for each e in plan.entries
            ' A lesson's note is commentary on the exercise, not its output:
            ' the quiet "note" tone.
            items = append(items, { id: e.id, line: e.line, kind: "markdown",
                                    title: e.title, content: e.note, tone: "note",
                                    collapsed: e.collapsed })
        end for
        return items
    end function

    ' The student edition, written beside the lesson -- but only once it has
    ' been checked to hold no solution, and to parse.
    function export_student(app)
        d = studio_ui._lesson_doc(app)
        if not d.ok then
            return { app: app, action: d.why, detail: d.detail }
        end if
        doc = d.doc
        l = d.lesson
        if not l.has_solutions then
            return { app: app, action: "lesson-no-solutions", detail: "" }
        end if
        leaf = studio_ui._leaf(doc.path)
        ed = studio_lesson.student_text(doc.content, l, leaf)
        lk = studio_lesson.leaks(doc.content, l, ed)
        if count(lk) > 0 then
            return { app: app, action: "lesson-leak", detail: string(lk[0]) }
        end if
        o = source_outline(ed)
        if not o.ok then
            at = 0
            if count(o.diagnostics) > 0 then
                at = o.diagnostics[0].start_line
            end if
            return { app: app, action: "lesson-edition-no-parse", detail: string(at) }
        end if
        path = studio_ui.student_path(doc.path)
        probe{file} = path
        if exists(probe) then
            had = read(probe)
            if split(had, "\n")[0] != studio_lesson.edition_marker(leaf) then
                return { app: app, action: "export-exists", detail: path }
            end if
        end if
        if studio_ui._export_open_dirty(app, path) then
            return { app: app, action: "export-open-dirty", detail: path }
        end if
        f{file} = path
        write(f, ed)
        app = studio_ui._show_export(app, doc.project_id, path)
        return { app: app, action: "student-exported",
                 detail: studio_ui._leaf(path) + " " + string(count(l.exercises)) }
    end function

    ' ---- STU-11: git, and staying quiet about it ----------------------------
    '
    ' §18: git is optional and VISUALLY QUIET when not needed. So the whole
    ' surface is one function that answers "is there anything to say", and the
    ' shell shows a pane only when there is.
    '
    ' The repository is detected from the ACTIVE PROJECT's root, not from
    ' Studio's home or the process's working directory: a workspace can hold
    ' projects in different repositories, or in none, and asking about the wrong
    ' one would report someone else's changes as this project's.
    function git_root(app)
        return studio_ui.focus_dir(app)
    end function

    ' Cached on the app, because detection SPAWNS A PROCESS and the panes are
    ' redrawn on every caret move. Without this, moving the cursor would fork
    ' `git rev-parse` at typing rate.
    '
    ' The cache is keyed on the project path alone and is NOT invalidated by
    ' edits: whether a directory is a repository does not change while someone
    ' types. The status inside it does, which is why `git_lines` re-reads that and
    ' only that.
    function git_state(app)
        root = studio_ui.git_root(app)
        if root = "" then
            return { app: app, state: "none", root: "", branch: "" }
        end if
        cached = app["gitstate"]
        if not is_unknown(cached) then
            if cached != nothing then
                if cached.path = root then
                    return { app: app, state: cached.state, root: cached.root, branch: cached.branch }
                end if
            end if
        end if
        d = studio_git.detect(root)
        app["gitstate"] = { path: root, state: d.state, root: d.root, branch: d.branch }
        return { app: app, state: d.state, root: d.root, branch: d.branch }
    end function

    ' Whether the window should show a git pane at all. False when git is not
    ' installed AND false when this project is not a repository — two different
    ' reasons for the same quiet, which is the point of §18.
    function git_engaged(app)
        g = studio_ui.git_state(app)
        return { app: g.app, engaged: g.state = "repo" }
    end function

    ' What the pane says. Read fresh every redraw: the status is exactly the
    ' thing that changes while someone works.
    function git_lines(app)
        g = studio_ui.git_state(app)
        app = g.app
        if g.state != "repo" then
            return { app: app, lines: [] }
        end if
        ' WHICH repository, first: a workspace can hold several, all on
        ' `main`, and the branch alone would not say which one this is.
        lines = ["repository: " + g.root]
        for each l in studio_git.summary(g.root)
            lines = append(lines, l)
        end for
        return { app: app, lines: lines }
    end function

    ' One line for the status bar. Quiet means QUIET: outside a repository this
    ' is the empty string, and the status bar shows nothing rather than "git:
    ' none", which would be Studio mentioning git to someone who does not use it
    ' every time they clicked anything.
    function git_label(app)
        g = studio_ui.git_state(app)
        app = g.app
        if g.state != "repo" then
            return ""
        end if
        ' The repository's folder name, then the branch: Git follows the last
        ' selection or activated file, so the label must say where it is.
        repo = studio_ui._leaf(g.root)
        if g.branch = "" then
            return "git: " + repo + " · no commits yet"
        end if
        return "git: " + repo + " · " + g.branch
    end function

    ' ---- STU-9: the overlay interactions ------------------------------------
    '
    ' Five acts, each explicit (§9.2/§9.3): begin an overlay on the section at the
    ' caret, save what was typed into it, discard it, promote it into the file, or
    ' rebase it onto changed canonical text.

    ' Begin editing this branch's copy of the section at the caret. The overlay
    ' starts as the canonical text — an experiment starts from what is there, not
    ' from an empty buffer — and `base_fp` is stamped NOW, which is the whole
    ' basis of every conflict answer later.
    '
    ' The baseline cannot carry an overlay: the baseline IS the file, and an
    ' overlay on it would be an edit pretending not to be one.
    function begin_overlay(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "no-doc", detail: "", text: "" }
        end if
        if v.sid = "" then
            return { app: app, action: "no-section", detail: "", text: "" }
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            return { app: app, action: "refused", detail: "the baseline is the file itself — make a branch to experiment on", text: "" }
        end if
        pt = studio_branches.by_id(studio_ui.branch_tree(app), ab.id)
        if pt != nothing then
            sec = studio_sections.section_by_id(v.st, v.sid)
            if sec != nothing then
                point = studio_sections.section_by_id(v.st, pt.point)
                if point != nothing then
                    if sec.start_offset < point.end_offset then
                        return { app: app, action: "refused", detail: "an overlay changes only what is BELOW the branch point", text: "" }
                    end if
                end if
            end if
        end if
        text = studio_overlays.canonical_text(doc.content, v.st, v.sid)
        ov = studio_ui.overlays(app)
        existing = studio_overlays.edit_for(ov, ab.id, v.sid)
        if existing != nothing then
            return { app: app, action: "overlay-open", detail: v.sid, text: existing.text }
        end if
        ov = studio_overlays.put(ov, ab.id, v.sid, studio_overlays.base_fp(v.st, v.sid), text)
        app = studio_ui.set_overlays(app, ov)
        return { app: app, action: "overlay-began", detail: v.sid, text: text }
    end function

    ' Save typed text into this branch's overlay for the section at the caret.
    ' `base_fp` is NOT re-stamped: it records what the overlay was written
    ' against, and moving it here would quietly resolve a conflict the user has
    ' not been told about.
    function save_overlay(app, text)
        v = studio_ui.view_for(app)
        app = v.app
        if v.sid = "" then
            return { app: app, action: "no-section", detail: "" }
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            return { app: app, action: "refused", detail: "the baseline is the file itself" }
        end if
        ov = studio_ui.overlays(app)
        existing = studio_overlays.edit_for(ov, ab.id, v.sid)
        ' SAVE ONLY WHAT OVERLAY BEGAN. `begin_overlay` stores the overlay, and it
        ' is the one place that checks the section sits BELOW the branch point --
        ' so a save with nothing begun is refused rather than creating an overlay
        ' that check would have refused. Found by the samples tier: Save with the
        ' overlay editor empty and nothing begun replaced a whole function, on a
        ' branch, with nothing.
        if existing = nothing then
            return { app: app, action: "refused", detail: "there is no overlay on this section — press Overlay first" }
        end if
        ' An EMPTY overlay would delete the section on this branch. That is what
        ' Discard is for, said in its own word, so it is refused here.
        if trim(text) = "" then
            return { app: app, action: "refused", detail: "an empty overlay would delete this section on the branch — Discard removes the overlay instead" }
        end if
        fp = existing.base_fp
        ov = studio_overlays.put(ov, ab.id, v.sid, fp, text)
        app = studio_ui.set_overlays(app, ov)
        return { app: app, action: "overlay-saved", detail: v.sid }
    end function

    function discard_overlay(app)
        v = studio_ui.view_for(app)
        app = v.app
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            return { app: app, action: "refused", detail: "the baseline has no overlay" }
        end if
        ov = studio_ui.overlays(app)
        if v.sid = "" then
            return { app: app, action: "no-section", detail: "" }
        end if
        if studio_overlays.edit_for(ov, ab.id, v.sid) = nothing then
            return { app: app, action: "refused", detail: "no overlay on this section" }
        end if
        ov = studio_overlays.drop(ov, ab.id, v.sid)
        app = studio_ui.set_overlays(app, ov)
        return { app: app, action: "overlay-discarded", detail: v.sid }
    end function

    ' Promote: write the overlay into the canonical document. From here on it is an
    ' ordinary working-tree edit — the thing Git can see (§18) — and the overlay is
    ' gone from metadata, because leaving it would leave a second copy of text that
    ' is now simply the file.
    '
    ' The document is marked DIRTY rather than written to disk. Promote is an edit,
    ' and Studio's rule for edits is that the user saves them; a promote that wrote
    ' through to the file would be the one action in the window that bypasses Save.
    function promote_overlay(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "no-doc", detail: "" }
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            return { app: app, action: "refused", detail: "the baseline has no overlay to promote" }
        end if
        ov = studio_ui.overlays(app)
        edits = studio_overlays.for_branch(ov, ab.id)
        r = studio_overlays.promote(doc.content, v.st, edits, -1)
        if not r.ok then
            if r.why = "empty" then
                return { app: app, action: "refused", detail: "this branch has no overlay" }
            end if
            return { app: app, action: "refused", detail: count(r.problems) + " conflict(s) — rebase or discard first" }
        end if
        app.dm = studio_docs.edit(app.dm, doc.id, r.text)
        ov = studio_overlays.drop_branch(ov, ab.id)
        app = studio_ui.set_overlays(app, ov)
        app["bview"] = nothing
        return { app: app, action: "overlay-promoted", detail: count(edits) + " section(s) — unsaved, as any edit is" }
    end function

    ' Rebase: re-stamp this branch's overlay onto the canonical text as it is now.
    ' Not a merge, and it does not claim to be — an overlay is a whole section, so
    ' accepting it SHADOWS the canonical change. The detail says how many, and
    ' `overlay_diff` shows what.
    function rebase_overlay(app)
        v = studio_ui.view_for(app)
        app = v.app
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            return { app: app, action: "refused", detail: "the baseline has no overlay" }
        end if
        r = studio_overlays.rebase(studio_ui.overlays(app), ab.id, v.st)
        app = studio_ui.set_overlays(app, r.ov)
        app["bview"] = nothing
        if count(r.unresolved) > 0 then
            return { app: app, action: "overlay-rebased", detail: count(r.rebased) + " re-anchored, " + count(r.unresolved) + " cannot be — discard those" }
        end if
        if count(r.rebased) = 0 then
            return { app: app, action: "refused", detail: "nothing to rebase — the overlay already sits on the current text" }
        end if
        return { app: app, action: "overlay-rebased", detail: count(r.rebased) + " section(s) now shadow the current text" }
    end function

    ' Canonical against overlay, for the whole selected branch. This is the
    ' "compare" of §9.2, and it is what makes rebase honest: after re-stamping,
    ' this is where the canonical change that got shadowed is still visible.
    function overlay_diff(app)
        v = studio_ui.view_for(app)
        app = v.app
        doc = studio_docs.active_doc(app.dm)
        out = []
        if doc = nothing then
            return { app: app, lines: out }
        end if
        ab = studio_ui.active_branch(app)
        app = ab.app
        if ab.id = "" then
            out = append(out, "(the baseline is the file itself)")
            return { app: app, lines: out }
        end if
        edits = studio_overlays.for_branch(studio_ui.overlays(app), ab.id)
        if count(edits) = 0 then
            out = append(out, "(no overlay on " + ab.name + ")")
            return { app: app, lines: out }
        end if
        out = append(out, ab.name + " against the file:")
        for each e in edits
            for each l in studio_overlays.diff_lines(doc.content, v.st, e)
                out = append(out, l)
            end for
        end for
        return { app: app, lines: out }
    end function

    ' ---- STU-8: the tabular tier -------------------------------------------
    '
    ' Design §7 has Studio OFFER a view rather than assume one. These are the
    ' offers, the opening, and the fetch — all over plain data, so the window's
    ' part stays "read a row index, call one of these, ask for a redraw".

    ' Open one. An EXPORT is preferred over the capture sample whenever one
    ' exists, and the two are not interchangeable: the sample is fifty rows the
    ' run happened to keep, the export is the table. `caption` says which is on
    ' screen, always — the failure this guards against is a grid captioned with a
    ' number it cannot actually show.
    ' The stamp the CURRENT view expects an export to carry: the fingerprint of
    ' the section the result describes, and the branch it ran on.
    function table_stamp(app, o)
        v = studio_ui.view_for(app)
        app = v.app
        sec = studio_sections.section_by_id(v.st, o.result.section_id)
        fp = o.result.section_fingerprint
        if sec != nothing then
            fp = studio_results.fingerprint_of(sec)
        end if
        ab = studio_ui.active_branch(app)
        return { app: ab.app, stamp: studio_table.stamp_for(fp, ab.id) }
    end function

    ' Fetch the whole of THE TABLE UNDER A BLOCK. This RUNS ITS SECTION AGAIN,
    ' and the grid window's button says so: under the replay model there is no
    ' other way to get data out of a run that has ended, and a button that
    ' silently re-executed someone's code would be a worse surprise than a
    ' slow one.
    '
    ' The section is the BLOCK's, never the caret's -- the grid window may be
    ' showing a table from anywhere in the file. It is an ordinary run in every
    ' other respect -- same source, same branch bindings -- with one extra
    ' epilogue that writes the variable out. That matters for correctness: an
    ' export taken from a differently-configured run would be a table of
    ' numbers that never coexisted. The stamp is the section's fingerprint as
    ' it is NOW, which the result this run records will carry too.
    function fetch_block_table(app, id)
        none = { app: app, action: "no-table", detail: id, active: false }
        origin = app["inline_tables"]
        if is_unknown(origin) then
            return none
        end if
        o = origin[id]
        if is_unknown(o) then
            return none
        end if
        doc = studio_docs.active_doc(app.dm)
        if doc = nothing then
            return { app: app, action: "no-doc", detail: "", active: false }
        end if
        v = studio_ui.view_for(app)
        app = v.app
        sec = studio_sections.section_by_id(v.st, o.sid)
        if sec = nothing then
            return { app: app, action: "no-section", detail: o.sid, active: false }
        end if
        r = nothing
        for each x in v.store.results
            if x.result_id = o.result_id then
                r = x
            end if
        end for
        stamp = ""
        if r != nothing then
            ts = studio_ui.table_stamp(app, { result: r, store: v.store })
            app = ts.app
            stamp = ts.stamp
        end if
        persist.ensure_dir(studio_table.tables_dir(app.paths.home))
        path = studio_table.export_path(app.paths.home, doc.path, o.name)
        app["table_fetch"] = { name: o.name, path: path, stamp: stamp }
        run = studio_ui.run_section(app, sec.start_line - 1, 0)
        app = run.app
        app["table_fetch"] = nothing
        ' Any outcome in which the run actually STARTED reports as a fetch:
        ' whether the child is still alive when this returns is a race with
        ' how fast the section is.
        for each refusal in ["refused", "no-doc", "no-section", "no-parse", "live-fetch"]
            if run.action = refusal then
                return { app: app, action: run.action, detail: run.detail, active: run.active }
            end if
        end for
        return { app: app, action: "fetching", detail: o.name, active: run.active }
    end function

    ' ---- cold state (STU-5 §10.3) -------------------------------------------
    '
    ' Reopening a project restores the CHEAP layer instantly — which files were
    ' open, where the caret was, what has run before. It does not restore
    ' computed state, and it deliberately does not try: replaying a section's
    ' chain on open would run the user's code, with its side effects, before they
    ' had asked for anything.
    '
    ' So a section whose results were recorded in an earlier session is COLD: the
    ' result is real and readable, but nothing is loaded in any interpreter, and
    ' the way to get the state back is to run it again. Saying so is the whole
    ' feature — a result presented without that distinction implies a live state
    ' behind it that does not exist.
    function run_standing(app)
        v = studio_ui.view_for(app)
        app = v.app
        if v.sid = "" then
            return { app: app, standing: "none", detail: "" }
        end if
        sess = studio_ui.exec_session(app)
        if sess != nothing then
            if sess.section_id = v.sid then
                if studio_session.is_active(sess) then
                    return { app: app, standing: "running", detail: v.sid }
                end if
                ' Run in THIS session: the state it produced is as live as the
                ' replay model ever gets.
                return { app: app, standing: "warm", detail: v.sid }
            end if
        end if
        if v.store = nothing then
            return { app: app, standing: "none", detail: "" }
        end if
        latest = studio_results.latest_for(v.store, v.sid)
        if latest = nothing then
            return { app: app, standing: "never", detail: v.sid }
        end if
        return { app: app, standing: "cold", detail: latest.result_id }
    end function

    ' The one line the strip shows about it. `warm` says nothing: a section that
    ' just ran in front of you needs no explanation.
    function standing_line(app)
        r = studio_ui.run_standing(app)
        if r.standing = "cold" then
            return "cold — recorded in an earlier session; Run to rebuild the state"
        end if
        if r.standing = "never" then
            return "not run yet"
        end if
        if r.standing = "running" then
            return "running now"
        end if
        return ""
    end function

    ' A path-free, clock-free line for the headless goldens.
    function exec_summary(app)
        sess = studio_ui.exec_session(app)
        if sess = nothing then
            return "exec: (none)"
        end if
        return "exec: " + studio_ui.run_line(sess)
    end function

    ' ---- deterministic summary (headless tests / diagnostics) --------------

    ' A path-free snapshot of everything an interaction can move: the browser rows
    ' (by kind and label, never by path), the tabs, and which of each is current.
    function summary(app)
        lines = []
        rows = studio_ui.nav_rows(app)
        lines = append(lines, "nav rows=" + count(rows))
        for each r in rows
            lines = append(lines, "  [" + r.kind + "] " + r.label)
        end for
        ws = app.model.workspace
        sel = ""
        if ws != nothing then
            sel = studio_ui._leaf(ws.nav.selected_path)
        end if
        lines = append(lines, "selected=" + sel)
        tabs = studio_ui.tab_rows(app)
        lines = append(lines, "tabs=" + count(tabs))
        for each t in tabs
            active = " "
            if t.doc_id = app.dm.active then
                active = "*"
            end if
            lines = append(lines, "  " + active + " " + t.doc_id + " " + t.label)
        end for
        return join(lines, "\n")
    end function

    ' Last path segment only — the goldens must not carry a temp directory.
    function _leaf(path)
        if path = "" then
            return ""
        end if
        parts = split(path, "/")
        return parts[count(parts) - 1]
    end function

    ' The status line.
    '
    ' MOVED HERE FROM `studio_shell`, which is where it was written and where it
    ' never belonged: it holds no widget and makes no toolkit call, and the Qt
    ' shell cannot reach it there without loading GTK. `studio_shell.status_text`
    ' is a delegate now, the same arrangement `run_line` / `prefix_text` /
    ' `target_text` already have -- the display goldens print through the old
    ' name, so it stays. The string is unchanged, which is why no golden moved.
    function status_text(app)
        ws = app.model.workspace
        base = "ready"
        if ws != nothing then
            base = "ready — " + ws.name + " — " + count(ws.projects) + " project(s)"
        end if
        n = count(studio_ui.tab_rows(app))
        line = base + " — " + n + " open"
        ' Work that is open and NOT on screen has to be counted somewhere, or
        ' the unsaved-changes warning on exit is about documents the user has
        ' no memory of leaving open.
        hidden = studio_ui.hidden_docs(app)
        if hidden > 0 then
            line = line + " (" + hidden + " in other projects)"
        end if
        return line
    end function

end library
