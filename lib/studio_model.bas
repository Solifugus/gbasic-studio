' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_model.bas — the gBASIC Studio domain model (headless, pure gBASIC).
'
' This is the authoritative shape of Studio's persistent state. It has NO GTK and
' NO file I/O: it constructs, mutates, and normalizes plain records. persist
' persists them; studio.bas composes them into the startup/shutdown lifecycle and
' owns the single live instance. Keeping the model pure is what makes every Studio
' data rule testable without a display.
'
' Mutation follows the copy-on-write rule (docs: array/record COW): a function
' that "changes" a record or array RETURNS the updated value; the caller
' reassigns. Nested updates (a project inside a workspace's projects array) read
' the element, mutate the copy, and write it back into the array.
'
' Stable identifiers: workspaces, projects, and documents each carry a string id
' minted from a monotonic per-container counter (ws-N / proj-N / doc-N). Nothing
' downstream (tabs, active selections, sessions) refers to a thing by array
' position — only by id.
'
' Schema versioning: every persisted record carries schema_version. On load a
' FUTURE version is rejected (the caller recovers to a default) and older/missing
' fields are normalized in, so unknown newer fields survive a round trip.
library studio_model

    ' gBASIC Studio's own version (the user's choice, 2026-11-30: Studio is
    ' versioned on its own and states the gBASIC it needs). ONE place: the
    ' launcher's --version, the MCP server's serverInfo and the CHANGELOG
    ' heading all read it.
    function studio_version()
        return "0.1.0"
    end function

    ' The oldest gBASIC release Studio runs on. Raise it when Studio starts to
    ' rely on something a release brings.
    function min_gbasic()
        return "0.12.0"
    end function

    ' A gBASIC version as numbers, so "0.12.0" < "0.12.1" < "0.13.0" compare
    ' as versions and not as text. A build suffix ("+29272d32") is ignored.
    function version_parts(v)
        core = v
        plus = find(v, "+")
        if plus != nothing then
            core = left(v, plus)
        end if
        out = []
        for each p in split(core, ".")
            if p = "" then
                out = append(out, 0)
            else
                out = append(out, number(p))
            end if
        end for
        while count(out) < 3
            out = append(out, 0)
        end while
        return out
    end function

    ' Is version `have` at least `need`?
    function version_at_least(have, need)
        h = studio_model.version_parts(have)
        n = studio_model.version_parts(need)
        i = 0
        while i < 3
            if h[i] > n[i] then
                return true
            end if
            if h[i] < n[i] then
                return false
            end if
            i = i + 1
        end while
        return true
    end function

    ' The current on-disk schema version for all Studio stores.
    function schema_version()
        return 1
    end function

    ' ---- defaults ----------------------------------------------------------

    function default_window()
        return { width: 1200, height: 800, maximized: false }
    end function

    ' Where the three dividers sit: browser | editor, editor | console, and
    ' main | the right-hand column. Numbers the window had hardcoded, so the
    ' layout you set snapped back on every launch.
    function default_panes()
        return { browser: 260, console: 380, right: 620 }
    end function

    ' THE QT LAYOUT, which is a different thing from the three dividers above
    ' and supersedes them for that shell.
    '
    ' A `QMainWindow` saves its whole arrangement -- which dock is at which
    ' edge, which are tabbed together, which are closed or floating, and every
    ' size -- where a `Gtk.Paned` could offer one number per divider and nothing
    ' about arrangement. So this is ONE OPAQUE STRING rather than a record of
    ' numbers, and it is BASE64: measured upstream, the blob is not valid UTF-8
    ' (95 of 143 bytes NUL, 16 above 127), and `session.json` is JSON.
    '
    ' GUARDED LIKE EVERY OTHER STORED VALUE, because this is a file a user can
    ' edit and a crash can truncate. An unrecognised blob is not an error:
    ' `qt.restore_layout` answers false for one it does not know, which is
    ' exactly what a program meets after its own declaration changed, and losing
    ' a saved arrangement is not worth stopping a launch for.
    function qt_layout_of(session)
        if not has(session, "qt_layout") then
            return ""
        end if
        v = session.qt_layout
        if not is_string(v) then
            return ""
        end if
        return v
    end function

    ' One stored divider, or the default. Guarded because this is a JSON file a
    ' user can edit and a crash can truncate, and a divider read as `unknown`
    ' or as 0 is a pane collapsed to its floor on startup with no way to tell
    ' why. Below 40 is not a pane anybody meant.
    '
    ' KEPT FOR THE GTK SHELL, which still has three GtkPaneds. The Qt shell uses
    ' `qt_layout_of` instead; the two coexist until GTK goes, and a home written
    ' by one opens in the other -- each simply ignores what it cannot use.
    function pane_at(session, name, fallback)
        if not has(session, "panes") then
            return fallback
        end if
        p = session.panes
        if not is_record(p) then
            return fallback
        end if
        if not has(p, name) then
            return fallback
        end if
        v = p[name]
        if not is_number(v) then
            return fallback
        end if
        if v < 40 then
            return fallback
        end if
        return v
    end function

    ' Global, user-level preferences. Typed fields with sensible defaults.
    function default_settings()
        return {
            schema_version: 1,
            theme: "system",
            restore_last_session: true,
            ' STU-20: a MULTIPLIER on the editor's text, not a point size.
            ' Studio's whole stylesheet is relative so the window follows the
            ' desktop's interface font; an absolute size here would opt the
            ' editor out of that, which is the opposite of what someone who
            ' enlarged their system font wants.
            editor_zoom: 1,
            ' The same, for everything in the window that is not code.
            window_zoom: 1,
            ' Spaces, tabs and line ends drawn in the editor. OFF: a toggle
            ' a person reaches for, one press away rather than deep in a menu.
            show_whitespace: false,
            ' Whether an AI session (Claude Code, through `./studio bridge`) may
            ' connect to this window. OFF: an opt-in, made in Settings.
            ai_connect: false,
            ' Whether such a session may ADD to the workspace it is bound to
            ' -- a new project, an existing folder (`new_project`,
            ' `add_folder`). OFF: reading and changing are two permissions.
            ai_change_workspace: false,
            ' Who answers in the Assistant tab: "provider" (an API key, one
            ' request at a time) or "claude-code" (the Claude Code CLI on the
            ' person's own sign-in, a conversation it keeps per workspace).
            assistant_backend: "provider",
            ' Where New Project makes a project unless told otherwise
            ' (Matthew, 2026-12-07): "~/projects" by default, a setting
            ' because his live in ~/development. Never Studio's own home.
            projects_dir: "~/projects",
            recent_limit: 10
        }
    end function

    ' The last-session record: which workspace was open, window geometry, recent
    ' files, and the counter used to mint the next workspace id.
    function default_session()
        return {
            schema_version: 1,
            ' The workspace record lives HERE now, not in a file of its own.
            ' There was never more than one — `create_registered_workspace` has
            ' two production call sites and both are guarded by `if ws = nothing`
            ' — so a separate file, a registry listing it, and an id scheme for
            ' the collection were three mechanisms serving a set of size one.
            ' `active_workspace` is kept as a MIGRATION pointer: it names the
            ' old `workspaces/<id>.json` that a pre-existing home still has.
            ' EVERY workspace, and which one is in front. A workspace is the work
            ' you come back to (docs/ROADMAP.md): its roots, its tabs and where
            ' you were in each. `active_workspace` names the one in front; in a
            ' home from before workspaces it named an old `workspaces/<id>.json`,
            ' which `studio._migrate_workspace` still reads.
            workspaces: [],
            active_workspace: "",
            next_ws: 1,
            ' The open BUFFERS, shared by every workspace: a file open in two
            ' workspaces is one document with one text, so the buffer set
            ' cannot belong to either. A workspace's tabs name documents here.
            documents: { open: [], active: "", next_doc: 1 },
            window: studio_model.default_window(),
            panes: studio_model.default_panes(),
            recent_files: []
        }
    end function

    ' A fresh, empty workspace with the given stable id and display name.
    ' `nav` holds STU-1 navigation state (browser selection + expanded dirs); it is
    ' additive — STU-0 workspaces without it are normalized in, and it is not part of
    ' the STU-0 summary, so existing goldens are unaffected. Section anchors, the branch tree and
    ' the overlays are NOT here: they are per-PROJECT, and they live in
    ' `<home>/state/<key>.json` (studio_projects). One record holding every
    ' project's anchors at once grew with every project ever opened and never
    ' shrank, and put the state that is obviously about one project somewhere it
    ' could not be found, inspected or deleted on its own.
    ' `tabs` is GONE, and so is each project's `documents`. Both were STU-0
    ' schema that only `build_canned` ever filled: the running app records open
    ' documents in `docs` (studio_docs.to_meta) and derives the notebook from
    ' `app.dm.docs`. Two lists of the same thing, one of them never written, is
    ' how a reader ends up unable to say what a project is.
    function new_workspace(id, name)
        return {
            schema_version: 1,
            id: id,
            name: name,
            next_seq: 1,
            ' The ROOTS, each an independently expandable folder (still called
            ' projects: one with a `.gstudio.json` is a project with its own
            ' configuration; a plain reference folder is added as it is).
            projects: [],
            ' Single files added beside the roots (the browser shows them in
            ' a later step; the model carries them now).
            files: [],
            ' `focus_path` is the most recent file activation OR tree
            ' selection, whichever came last. It is what Git follows, and it
            ' is never where a running agent resolves paths.
            ' `open_roots` is which ROOTS are expanded, by id -- apart from
            ' `expanded`, which holds folders by path, because one folder can
            ' be a root here and a subfolder of another root too, and opening
            ' one must not open the other.
            nav: { selected_path: "", expanded: [], focus_path: "", open_roots: [] },
            ' This workspace's tabs, in order: each names a document in the
            ' session's shared buffer set, with THIS workspace's caret and
            ' scroll in it. Two workspaces share a buffer and not a place.
            tabs: { open: [], active: "" },
            ' The Assistant's centre tab: whether this workspace shows it, and
            ' whether it is the page in front (the active document stays the
            ' one the panes follow). Its conversation is a file of its own.
            assistant: { open: false, front: false },
            ' This workspace's pane sizes, in pixels: { files, side, console }
            ' (the Files dock's width, the side panes', the console's height),
            ' kept when it is left and put back when it is shown. Empty until
            ' it has been left once.
            panes: {}
        }
    end function

    ' ---- a workspace's tabs --------------------------------------------------

    function _tab_index(ws, doc_id)
        i = 0
        for each t in ws.tabs.open
            if t.doc = doc_id then
                return i
            end if
            i = i + 1
        end for
        return 0 - 1
    end function

    function has_tab(ws, doc_id)
        return studio_model._tab_index(ws, doc_id) >= 0
    end function

    ' Add a tab at the end (idempotent). The caret and scroll are taken from
    ' the document as it is now. Returns the updated workspace.
    function add_tab(ws, doc)
        if studio_model.has_tab(ws, doc.id) then
            return ws
        end if
        tabs = ws.tabs
        tabs.open = append(tabs.open, { doc: doc.id, path: doc.path,
                                        cursor: doc.cursor, scroll: doc.scroll })
        ws.tabs = tabs
        return ws
    end function

    function remove_tab(ws, doc_id)
        tabs = ws.tabs
        kept = []
        for each t in tabs.open
            if t.doc != doc_id then
                kept = append(kept, t)
            end if
        end for
        tabs.open = kept
        if tabs.active = doc_id then
            tabs.active = ""
        end if
        ws.tabs = tabs
        return ws
    end function

    ' A workspace record from before workspaces held tabs: its open documents
    ' were `docs`, the buffer set itself. Answers { workspace, documents }:
    ' EVERY document becomes a tab -- the ones the old active-project filter
    ' was hiding too, since the filter is gone -- with its caret and scroll,
    ' and the buffer set moves to the session.
    function workspace_from_v1(raw)
        docs = raw["docs"]
        ws = studio_model.normalize_workspace(raw)
        if has(ws, "docs") then
            ws = remove_key(ws, "docs")
        end if
        if is_unknown(docs) then
            return { workspace: ws, documents: { open: [], active: "", next_doc: 1 } }
        end if
        tabs = { open: [], active: docs.active }
        for each m in docs.open
            tabs.open = append(tabs.open, { doc: m.id, path: m.path,
                                            cursor: m.cursor, scroll: m.scroll })
        end for
        ws.tabs = tabs
        return { workspace: ws, documents: docs }
    end function

    ' ---- a filesystem-safe key for a path -----------------------------------
    '
    ' A readable tail (so a directory listing means something to a human) plus a
    ' rolling hash of the WHOLE path (so two files sharing a basename in
    ' different directories never collide). Pure gBASIC on purpose: `sha256` is
    ' behind HAVE_LIBCRYPTO, and neither the results store nor the per-project
    ' state may stop working where crypto is compiled out.
    '
    ' It lives HERE rather than in either caller because both `studio_results`
    ' (keyed by document path) and `studio_projects` (keyed by project path)
    ' need exactly this, and two copies of a hash are two things that can drift
    ' into producing different filenames for the same input.
    ' The rolling hash on its own. Split out of `path_key` rather than copied
    ' because a project's stable id (`studio_projfile.mint_id`) needs a number
    ' and not a filename, and a second hash written beside this one is the
    ' drift this whole section exists to prevent.
    function text_hash(text)
        m = 1000000007
        h = 0
        i = 0
        n = byte_count(text)
        while i < n
            h = h - floor(h / m) * m
            h = h * 131 + byte_at(text, i) + 1
            i = i + 1
        end while
        return h - floor(h / m) * m
    end function

    ' An instant as a PERSON here reads it: this machine's wall clock. Studio
    ' keeps epoch seconds; this is the one place one is shown.
    '
    ' gBASIC 461b1a94 made every instant UTC ("store UTC, convert at the
    ' edges"), so `from_epoch` answers UTC and `to_zone(dt, "local")` is the
    ' edge. Before it, `from_epoch` answered LOCAL time and `"local"` was not
    ' a zone, and the refusal is how that interpreter is recognised: its value
    ' is already the local one. A capability probe at the edge, not a hidden
    ' failure -- on either interpreter the answer is the local wall clock.
    function local_time(epoch_seconds)
        dt = from_epoch(epoch_seconds)
        on error goto next
        here = to_zone(dt, "local")
        if error then
            return dt
        end if
        return here
    end function

    function path_key(path)
        h = studio_model.text_hash(path)
        n = byte_count(path)
        safe = ""
        i = 0
        while i < n
            b = byte_at(path, i)
            ok = false
            if b >= 48 and b <= 57 then
                ok = true
            end if
            if b >= 65 and b <= 90 then
                ok = true
            end if
            if b >= 97 and b <= 122 then
                ok = true
            end if
            if ok then
                safe = safe + chr(b)
            else
                safe = safe + "-"
            end if
            i = i + 1
        end while
        ' Keep the tail: the distinguishing part of a path is its end, not its root.
        if len(safe) > 40 then
            safe = right(safe, 40)
        end if
        return safe + "-" + h
    end function

    ' ---- id minting --------------------------------------------------------

    ' Mint the next workspace id from the session counter. Returns the updated
    ' session and the new id together (COW: caller reassigns the session).
    function mint_workspace_id(session)
        seq = session.next_ws
        session.next_ws = seq + 1
        return { session: session, id: "ws-" + seq }
    end function

    ' ---- workspace mutation ------------------------------------------------

    ' Last path segment of a path (its display name), or the whole path if none.
    function _basename(path)
        name = path
        for each seg in split(path, "/")
            if seg != "" then
                name = seg
            end if
        end for
        return name
    end function

    ' Index of the project with `id` in the workspace, or -1.
    function _project_index(ws, id)
        i = 0
        for each p in ws.projects
            pid = p.id
            if pid = id then
                return i
            end if
            i = i + 1
        end for
        return 0 - 1
    end function

    ' Add a root (name + folder path) to a workspace. It receives an id
    ' (proj-N) and is added EXPANDED: a folder you just added is one you want
    ' to see into. Returns the updated workspace; last_project() reads it.
    function add_project(ws, name, path)
        seq = ws.next_seq
        pid = "proj-" + seq
        ws.next_seq = seq + 1
        ' A project is a NAME and a PATH. `documents` and `next_seq` went with
        ' `open_document`: documents are the document manager's business, and a
        ' project that also kept a list of them kept a second, staler one.
        proj = {
            id: pid,
            name: name,
            path: path
        }
        ws.projects = append(ws.projects, proj)
        return studio_model.open_root(ws, pid)
    end function

    function is_root_open(ws, project_id)
        return contains(ws.nav.open_roots, project_id)
    end function

    function open_root(ws, project_id)
        nav = ws.nav
        if not contains(nav.open_roots, project_id) then
            nav.open_roots = append(nav.open_roots, project_id)
        end if
        ws.nav = nav
        return ws
    end function

    function toggle_root(ws, project_id)
        nav = ws.nav
        if contains(nav.open_roots, project_id) then
            nav.open_roots = remove_value(nav.open_roots, project_id)
        else
            nav.open_roots = append(nav.open_roots, project_id)
        end if
        ws.nav = nav
        return ws
    end function

    ' The most recently added project (or nothing when there are none).
    function last_project(ws)
        n = count(ws.projects)
        if n = 0 then
            return nothing
        end if
        return ws.projects[n - 1]
    end function

    ' Take a root out of the workspace (does NOT touch its files on disk), and
    ' its expansion with it. Unknown id is a no-op. Returns the workspace.
    function remove_project(ws, project_id)
        kept = []
        for each p in ws.projects
            if p.id != project_id then
                kept = append(kept, p)
            end if
        end for
        ws.projects = kept
        nav = ws.nav
        nav.open_roots = remove_value(nav.open_roots, project_id)
        ws.nav = nav
        return ws
    end function

    ' ---- loose files ---------------------------------------------------------

    ' A single file in the workspace, shown beside the roots (idempotent).
    function add_file(ws, path)
        if not contains(ws.files, path) then
            ws.files = append(ws.files, path)
        end if
        return ws
    end function

    function remove_file(ws, path)
        ws.files = remove_value(ws.files, path)
        return ws
    end function

    ' Change a project's display name (id and path are unchanged). Returns the
    ' updated workspace (nested COW write-back).
    function rename_project(ws, project_id, name)
        idx = studio_model._project_index(ws, project_id)
        if idx < 0 then
            error "studio_model: unknown project: " + project_id
        end if
        proj = ws.projects[idx]
        proj.name = name
        ws.projects[idx] = proj
        return ws
    end function

    ' The project record with `id`, or nothing.
    function project_by_id(ws, project_id)
        idx = studio_model._project_index(ws, project_id)
        if idx < 0 then
            return nothing
        end if
        return ws.projects[idx]
    end function

    ' ---- navigation state (STU-1 browser: selection + expansion) ------------

    ' Record the browser's selected node path. Returns the updated workspace.
    function set_selected_path(ws, path)
        nav = ws.nav
        nav.selected_path = path
        nav.focus_path = path
        ws.nav = nav
        return ws
    end function

    ' Record what was last activated or selected (see `nav.focus_path`).
    function set_focus(ws, path)
        nav = ws.nav
        nav.focus_path = path
        ws.nav = nav
        return ws
    end function

    ' True when a directory path is currently expanded in the browser.
    function is_expanded(ws, path)
        return contains(ws.nav.expanded, path)
    end function

    ' Toggle a directory path's expanded state. Returns the updated workspace.
    function toggle_expanded(ws, path)
        nav = ws.nav
        present = contains(nav.expanded, path)
        if present then
            nav.expanded = remove_value(nav.expanded, path)
        else
            nav.expanded = append(nav.expanded, path)
        end if
        ws.nav = nav
        return ws
    end function

    ' Mark a directory path expanded (idempotent). Returns the updated workspace.
    function expand_path(ws, path)
        nav = ws.nav
        present = contains(nav.expanded, path)
        if not present then
            nav.expanded = append(nav.expanded, path)
        end if
        ws.nav = nav
        return ws
    end function

    ' ---- session mutation --------------------------------------------------

    ' Record window geometry in the session. Returns the updated session.
    function set_window(session, w, h, maximized)
        session.window = { width: w, height: h, maximized: maximized }
        return session
    end function

    ' Record where the dividers were left. Returns the updated session.
    function set_panes(session, browser, console, right)
        session.panes = { browser: browser, console: console, right: right }
        return session
    end function

    ' Point the session at a workspace id. Returns the updated session.
    function set_active_workspace(session, ws_id)
        session.active_workspace = ws_id
        return session
    end function

    ' Push a path onto the recent-files list (most-recent-first, de-duplicated,
    ' capped at `limit`). Returns the updated session.
    function touch_recent(session, path, limit)
        kept = [path]
        for each r in session.recent_files
            if r != path then
                if count(kept) < limit then
                    kept = append(kept, r)
                end if
            end if
        end for
        session.recent_files = kept
        return session
    end function

    ' ---- version / normalization (load-time compatibility) -----------------

    ' True when a decoded record declares a schema version newer than this build
    ' understands — the caller must refuse it and recover to a default.
    function is_future(raw)
        sv = raw["schema_version"]
        if is_unknown(sv) then
            return false
        end if
        cur = studio_model.schema_version()
        return sv > cur
    end function

    ' Fill any missing field of a decoded settings record from the defaults, while
    ' PRESERVING unknown (future) keys already present. This is the forward/back
    ' compatible merge: old files gain new defaults; unrecognized keys survive.
    function normalize_settings(raw)
        result = raw
        defs = studio_model.default_settings()
        for each k in keys(defs)
            v = result[k]
            if is_unknown(v) then
                result[k] = defs[k]
            end if
        end for
        result.schema_version = studio_model.schema_version()
        return result
    end function

    ' Same forward/back-compatible normalization for a session record.
    function normalize_session(raw)
        result = raw
        defs = studio_model.default_session()
        for each k in keys(defs)
            v = result[k]
            if is_unknown(v) then
                result[k] = defs[k]
            end if
        end for
        result.schema_version = studio_model.schema_version()
        return result
    end function

    ' Same for a workspace record, one level into `nav` and `tabs` too.
    function normalize_workspace(raw)
        result = raw
        defs = studio_model.new_workspace("", "")
        for each k in keys(defs)
            v = result[k]
            if is_unknown(v) then
                result[k] = defs[k]
            end if
        end for
        ' A workspace from before there were several roots on show had ONE
        ' active project whose tree was the one visible. Its root starts
        ' expanded and the others collapsed, which is what was on screen.
        old_active = result["active_project"]
        for each part in ["nav", "tabs"]
            sub = result[part]
            for each k in keys(defs[part])
                v = sub[k]
                if is_unknown(v) then
                    sub[k] = defs[part][k]
                end if
            end for
            result[part] = sub
        end for
        if not is_unknown(old_active) then
            if old_active != "" then
                result = studio_model.open_root(result, old_active)
            end if
            result = remove_key(result, "active_project")
        end if
        result.schema_version = studio_model.schema_version()
        return result
    end function

end library
