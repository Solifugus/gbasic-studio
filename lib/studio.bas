' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio.bas — the gBASIC Studio application object and lifecycle (headless).
'
' This is the backbone STU-0 delivers: a deterministic STARTUP pipeline that
' assembles the authoritative Studio model from disk, and a SHUTDOWN pipeline that
' persists it atomically. It is intentionally free of GTK — the shell (studio_shell
' / examples/studio/studio.bas) is a VIEW bound to the model this layer owns, never
' a second copy of the state.
'
' Layering:   studio (lifecycle)  ->  studio_model (rules)  ->  persist (I/O)
'                                                          ->  try_decode (safe parse)
' Every store is versioned and read defensively: missing / corrupt / future-version
' inputs recover to defaults with a recorded diagnostic, never a crash.
'
' Requires persist and studio_model to be loaded by the program
' (loads live inside the `program` block).
library studio


    ' Dependencies, declared rather than assumed. A library that calls into
    ' another must load it: relying on the caller to have done so turns a
    ' missing load into a runtime failure deep inside a call, and it stops
    ' working entirely once these libraries live in separate projects.
    load studio_docs
    load studio_paths
    load studio_drafts
    load studio_projects
    load studio_viewers
    load studio_model
    load persist
    ' ---- paths -------------------------------------------------------------

    ' Resolve every store path under a single config `home` directory. Tests point
    ' `home` at a throwaway directory; a real launch would use a per-user location.
    function paths(home)
        return {
            home: home,
            settings_file: home + "/settings.json",
            session_file: home + "/session.json",
            ' The session as it was before workspaces, copied ONCE when it is
            ' first converted and never written again: until the new session
            ' has been saved and read back it is the only copy of that state.
            session_v1_file: home + "/session-v1.json",
            ' READ-ONLY, and only on a home written before the workspace was
            ' demoted. Nothing writes here any more; `_migrate_workspace` reads
            ' the old file in and leaves it exactly where it is, so an older
            ' Studio can still open the same home.
            legacy_workspaces_dir: home + "/workspaces"
        }
    end function

    ' ---- future hooks (empty placeholders for later phases) ----------------

    ' Later Studio phases attach real behavior to these managers (editor: STU-2;
    ' section engine: STU-3; replay: STU-4; agent: STU-6). STU-0 only reserves the
    ' extension points so the app object has a stable place to grow, and marks them
    ' not-ready. They are LIVE hooks, never persisted with the model.
    function managers()
        return {
            editor: { kind: "editor", ready: false },
            section: { kind: "section", ready: false },
            replay: { kind: "replay", ready: false },
            agent: { kind: "agent", ready: false }
        }
    end function

    ' ---- load policy -------------------------------------------------------

    ' Turn a persist.read_status result into a value + a policy code:
    '   missing -> default (code "default")
    '   corrupt -> default (code "corrupt-recovered")
    '   loaded but future schema_version -> default (code "future-version-rejected")
    '   loaded and understood -> the value (code "loaded"; caller normalizes)
    function _policy(st, default_value)
        if st.status = "missing" then
            return { value: default_value, code: "default" }
        end if
        if st.status = "corrupt" then
            return { value: default_value, code: "corrupt-recovered" }
        end if
        future = studio_model.is_future(st.value)
        if future then
            return { value: default_value, code: "future-version-rejected" }
        end if
        return { value: st.value, code: "loaded" }
    end function

    ' A home written before the workspace was demoted keeps its projects in
    ' `workspaces/<id>.json`, named by the session's `active_workspace`. Read it
    ' in ONCE; from then on it rides in the session and this finds nothing more
    ' to do. The old file is LEFT ON DISK deliberately — it costs a few hundred
    ' bytes, it is the only copy of that state until the first clean save, and
    ' deleting a user's only copy to tidy up is the kind of confident cleanup
    ' this project does not do.
    function _migrate_workspace(p, session)
        want = session.active_workspace
        if want = "" then
            return { workspace: nothing, code: "none" }
        end if
        wpath = p.legacy_workspaces_dir + "/" + want + ".json"
        st = persist.read_status(wpath)
        pol = studio._policy(st, nothing)
        if pol.code != "loaded" then
            ' missing/corrupt/future: degrade to no projects open rather than
            ' failing the launch. Files and layout still restore.
            return { workspace: nothing, code: pol.code }
        end if
        return { workspace: studio_model.normalize_workspace(pol.value),
                 code: "migrated" }
    end function

    ' ---- startup pipeline --------------------------------------------------

    ' main -> load global settings -> load previous session -> load its workspace
    '      -> construct the Studio model -> return the application object.
    ' Never raises on bad stored state: each store recovers to a default and
    ' appends a diagnostic. The result is the authoritative app object; the UI is
    ' built from it afterwards (studio_shell), keeping persistence and widgets apart.
    function startup(home)
        ' The home is the one path every other Studio path is built under, so
        ' it is taken to `/` here, once (`studio_paths`).
        p = studio.paths(studio_paths.from_os(home))
        persist.ensure_dir(p.home)

        diagnostics = []

        ' settings
        ss = persist.read_status(p.settings_file)
        sp = studio._policy(ss, studio_model.default_settings())
        settings = sp.value
        if sp.code = "loaded" then
            settings = studio_model.normalize_settings(settings)
        end if
        diagnostics = append(diagnostics, "settings:" + sp.code)

        ' session
        es = persist.read_status(p.session_file)
        ep = studio._policy(es, studio_model.default_session())
        session = ep.value
        if ep.code = "loaded" then
            session = studio_model.normalize_session(session)
        end if
        diagnostics = append(diagnostics, "session:" + ep.code)

        ' The workspaces ride INSIDE the session. `restore_last_session`
        ' still gates them: that setting is about reopening what you had.
        '
        ' Three shapes can be on disk. Current: `workspaces`, plus the shared
        ' `documents`. Before workspaces: ONE `workspace` in the session whose
        ' `docs` was the buffer set (converted, and the old session copied
        ' aside). Older still: a pointer to `workspaces/<id>.json` (read and
        ' left on disk, then converted the same way).
        workspaces = []
        documents = { open: [], active: "", next_doc: 1 }
        diagnostics_code = "none"
        if settings.restore_last_session then
            held = session["workspaces"]
            if not is_unknown(held) then
                if count(held) > 0 then
                    for each w in held
                        workspaces = append(workspaces, studio_model.normalize_workspace(w))
                    end for
                    documents = studio._documents_of(session)
                    diagnostics_code = "loaded"
                end if
            end if
            if count(workspaces) = 0 then
                old = session["workspace"]
                v1 = nothing
                if not is_unknown(old) then
                    if old != nothing then
                        v1 = old
                        diagnostics_code = "converted"
                        kept_v1 = studio._keep_v1_session(p)
                    end if
                end if
                if v1 = nothing then
                    mig = studio._migrate_workspace(p, session)
                    v1 = mig.workspace
                    diagnostics_code = mig.code
                end if
                if v1 != nothing then
                    conv = studio_model.workspace_from_v1(v1)
                    workspaces = [conv.workspace]
                    documents = conv.documents
                    session.active_workspace = conv.workspace.id
                end if
            end if
        else
            diagnostics_code = "restore-disabled"
        end if
        diagnostics = append(diagnostics, "workspace:" + diagnostics_code)

        workspace = studio._find_workspace(workspaces, session.active_workspace)
        if workspace = nothing then
            if count(workspaces) > 0 then
                workspace = workspaces[0]
            end if
        end if

        model = {
            schema_version: studio_model.schema_version(),
            settings: settings,
            session: session,
            ' The one in front, live. Its copy in `workspaces` is brought up to
            ' date by `set_workspace` and `_fold`; every other entry is current.
            workspace: workspace,
            workspaces: workspaces,
            documents: documents
        }

        return {
            home: home,
            paths: p,
            model: model,
            managers: studio.managers(),
            diagnostics: diagnostics
        }
    end function

    ' The buffer set a session carries, or an empty one.
    function _documents_of(session)
        d = session["documents"]
        if is_unknown(d) then
            return { open: [], active: "", next_doc: 1 }
        end if
        if d = nothing then
            return { open: [], active: "", next_doc: 1 }
        end if
        return d
    end function

    function _find_workspace(workspaces, id)
        for each w in workspaces
            if w.id = id then
                return w
            end if
        end for
        return nothing
    end function

    ' Copy the pre-workspaces session aside, once. Never overwritten: a second
    ' conversion (the new session failed to save, say) must not replace the
    ' original with something already half-new.
    function _keep_v1_session(p)
        kept{file} = p.session_v1_file
        if exists(kept) then
            return false
        end if
        src{file} = p.session_file
        if not exists(src) then
            return false
        end if
        persist.write_text_atomic(p.session_v1_file, read(src))
        return true
    end function

    ' ---- workspace lifecycle on the app object -----------------------------

    ' Create a new, empty workspace and put it in front. The one that was in
    ' front is kept, with its tabs and its place in each file. Returns the app.
    '
    ' The FIRST workspace of a home adopts whatever was open with none (a file
    ' opened before any project existed), so creating it hides nothing.
    function create_workspace(app, name)
        app = studio._fold(app)
        model = app.model
        first = false
        if model.workspace = nothing then
            first = true
        end if
        session = model.session
        minted = studio_model.mint_workspace_id(session)
        session = minted.session
        ws = studio_model.new_workspace(minted.id, name)
        dm = app["dm"]
        if not is_unknown(dm) then
            if first then
                for each d in dm.docs
                    ws = studio_model.add_tab(ws, d)
                end for
                tabs = ws.tabs
                tabs.active = dm.active
                ws.tabs = tabs
            else
                dm.active = ""
                app.dm = dm
            end if
        end if
        session = studio_model.set_active_workspace(session, minted.id)
        model.session = session
        model.workspace = ws
        model.workspaces = append(studio._workspaces_of(model), ws)
        app.model = model
        return app
    end function

    function _workspaces_of(model)
        l = model["workspaces"]
        if is_unknown(l) then
            return []
        end if
        return l
    end function

    ' Replace the app's open workspace with an updated one (after model
    ' mutations), and its entry in the list with it.
    function set_workspace(app, ws)
        model = app.model
        model.workspace = ws
        if ws != nothing then
            out = []
            found = false
            for each w in studio._workspaces_of(model)
                if w.id = ws.id then
                    out = append(out, ws)
                    found = true
                else
                    out = append(out, w)
                end if
            end for
            if not found then
                out = append(out, ws)
            end if
            model.workspaces = out
        end if
        app.model = model
        return app
    end function

    ' Every workspace, in order: { id, name, active }.
    function workspace_list(app)
        cur = ""
        if app.model.workspace != nothing then
            cur = app.model.workspace.id
        end if
        out = []
        for each w in studio._workspaces_of(app.model)
            out = append(out, { id: w.id, name: w.name, active: w.id = cur })
        end for
        return out
    end function

    ' Put another workspace in front. The one leaving keeps its tabs, its
    ' active tab and its place in each file; the one arriving gets back its
    ' own. Buffers are shared and untouched -- unsaved text in a file open in
    ' both is the same text either way. An unknown id changes nothing.
    function switch_workspace(app, id)
        target = studio._find_workspace(studio._workspaces_of(app.model), id)
        if target = nothing then
            return app
        end if
        app = studio._fold(app)
        target = studio._find_workspace(app.model.workspaces, id)
        model = app.model
        model.workspace = target
        model.session = studio_model.set_active_workspace(model.session, id)
        app.model = model
        return studio._enter(app)
    end function

    ' The active workspace's own caret and scroll go onto the shared
    ' documents, and its active tab becomes the active document.
    function _enter(app)
        ws = app.model.workspace
        dm = app["dm"]
        if ws = nothing or is_unknown(dm) then
            return app
        end if
        docs = []
        for each d in dm.docs
            i = studio_model._tab_index(ws, d.id)
            if i >= 0 then
                t = ws.tabs.open[i]
                d.cursor = t.cursor
                d.scroll = t.scroll
            end if
            docs = append(docs, d)
        end for
        dm.docs = docs
        dm.active = studio._pick_active(ws, dm, ws.tabs.active)
        app.dm = dm
        return app
    end function

    ' Which document a workspace shows: `want` if it is one of its tabs and
    ' still open, else its first such tab, else none.
    function _pick_active(ws, dm, want)
        if want != "" then
            if studio_model.has_tab(ws, want) then
                if studio_docs.doc_by_id(dm, want) != nothing then
                    return want
                end if
            end if
        end if
        for each t in ws.tabs.open
            if studio_docs.doc_by_id(dm, t.doc) != nothing then
                return t.doc
            end if
        end for
        return ""
    end function

    ' The live documents back into the active workspace and the session's
    ' buffer set: each tab takes the document's caret and scroll (the active
    ' workspace's place), a tab whose document has gone is dropped, and the
    ' active tab is remembered.
    function _fold(app)
        dm = app["dm"]
        if is_unknown(dm) then
            return app
        end if
        ws = app.model.workspace
        if ws != nothing then
            tabs = ws.tabs
            open = []
            for each t in tabs.open
                d = studio_docs.doc_by_id(dm, t.doc)
                if d != nothing then
                    open = append(open, { doc: d.id, path: d.path,
                                          cursor: d.cursor, scroll: d.scroll })
                end if
            end for
            tabs.open = open
            if dm.active = "" or studio_model.has_tab(ws, dm.active) then
                tabs.active = dm.active
            end if
            ws.tabs = tabs
            app = studio.set_workspace(app, ws)
        end if
        model = app.model
        model.documents = studio_docs.to_meta(dm)
        app.model = model
        return app
    end function

    ' Whether a workspace OTHER than the active one has this document open.
    function _open_elsewhere(app, doc_id)
        cur = ""
        if app.model.workspace != nothing then
            cur = app.model.workspace.id
        end if
        for each w in studio._workspaces_of(app.model)
            if w.id != cur then
                if studio_model.has_tab(w, doc_id) then
                    return true
                end if
            end if
        end for
        return false
    end function

    ' ---- shutdown pipeline -------------------------------------------------

    ' collect current state -> serialize settings/session/workspace -> atomic
    ' replace each -> clean. Writes are atomic (persist), so a crash mid-save
    ' never leaves a truncated store. Returns a diagnostics array of what was saved.
    function shutdown(app)
        p = app.paths
        model = app.model
        persist.ensure_dir(p.home)

        ' The workspace goes INTO the session rather than beside it, so the two
        ' cannot disagree about which projects were open — which they could
        ' while one was a pointer and the other a separate file that a crash
        ' between two writes could leave stale.
        session = model.session
        if has(session, "workspace") then
            session = remove_key(session, "workspace")
        end if
        session.workspaces = studio._workspaces_of(model)
        if model.workspace != nothing then
            session.active_workspace = model.workspace.id
        else
            session.active_workspace = ""
        end if
        docs = model["documents"]
        if not is_unknown(docs) then
            session.documents = docs
        end if
        model.session = session

        saved = []
        persist.write_atomic(p.settings_file, model.settings)
        saved = append(saved, "settings")
        persist.write_atomic(p.session_file, session)
        saved = append(saved, "session")
        return saved
    end function

    ' ---- deterministic summary (for headless tests / diagnostics) ----------

    ' A stable, path-free textual snapshot of the model — used by the headless test
    ' modes so save/restore can be asserted byte-exact without leaking temp paths.
    function summary(app)
        model = app.model
        s = model.settings
        se = model.session
        lines = []
        lines = append(lines, "settings.theme=" + s.theme)
        lines = append(lines, "settings.restore_last_session=" + s.restore_last_session)
        lines = append(lines, "settings.recent_limit=" + s.recent_limit)
        win = se.window
        lines = append(lines, "session.window=" + win.width + "x" + win.height + " max=" + win.maximized)
        lines = append(lines, "session.recent=" + join(se.recent_files, ","))
        ws = model.workspace
        if ws = nothing then
            lines = append(lines, "projects=none")
        else
            lines = append(lines, "active_project=" + ws.active_project)
            lines = append(lines, "projects=" + count(ws.projects))
            for each pr in ws.projects
                lines = append(lines, "  " + pr.id + " " + pr.name)
            end for
        end if
        lines = append(lines, "diagnostics=" + join(app.diagnostics, ";"))
        return join(lines, "\n")
    end function

    ' ======================================================================
    ' STU-1 — navigation lifecycle and the operations over the open projects.
    '
    ' The workspace REGISTRY that used to live here is gone. It listed the
    ' workspaces a home knew about, for a home that never had more than one:
    ' `create_registered_workspace` has two production call sites and both are
    ' guarded by `if ws = nothing`. A separate file, an id scheme and a
    ' most-recent list, all serving a set of size one.
    ' ======================================================================

    ' STU-1/STU-2 launch = STU-0 startup + the live document manager
    ' reconstructed from the persisted open-document metadata (studio_docs
    ' re-reads each file from disk; buffers are not persisted).
    function launch(home)
        app = studio.startup(home)
        app.dm = studio_docs.from_meta(app.model.documents)
        ' Put back any unsaved buffers the last session was holding. They come
        ' back UNSAVED — a draft is the user's typing, not a decision to write it
        ' to their file.
        r = studio_drafts.restore(app.paths.home, app.dm)
        app.dm = r.dm
        app.diagnostics = append(app.diagnostics, "drafts:" + count(r.restored) + " conflicts:" + count(r.conflicts))
        app = studio._enter(app)
        ' STU-8: the library-registered viewers, read once per process. A sidecar
        ' is a library's declaration about its own types, so it changes when the
        ' library is installed, not while Studio runs.
        app.viewers = studio_viewers.load_path(studio_viewers.default_path())
        app.diagnostics = append(app.diagnostics, "viewers:" + count(app.viewers.viewers) + " problems:" + count(app.viewers.problems))
        return app
    end function

    ' Fold the live documents into the workspaces and the session's buffer
    ' set, so they are persisted (content is stripped: drafts carry it).
    function _sync_docs(app)
        return studio._fold(app)
    end function

    ' STU-1/STU-2 persist = sync open documents into the workspace, then STU-0
    ' shutdown (settings + session, which now carries the projects).
    function persist(app)
        app = studio._sync_docs(app)
        ' Drafts BEFORE the workspace: a crash between the two leaves a draft the
        ' next launch has no document to attach to, which is harmless. The other
        ' order would leave a workspace naming documents whose unsaved text was
        ' never written.
        ' The effect is on disk; the returned index is informational here.
        drafts_index = studio_drafts.capture(app.paths.home, app.dm)
        ' The active project's anchors, branches and overlays. Held in memory
        ' while you work (the section fold runs at cursor-move rate) and written
        ' here, which is the same in-memory-until-exit behaviour they had inside
        ' the workspace record — only the file changed.
        held = app["pstate"]
        if not is_unknown(held) then
            if held != nothing then
                if held.key != "" then
                    wrote = studio_projects.save(app.paths.home, held.key, held.state)
                    if wrote then
                        saved_state = true
                    end if
                end if
            end if
        end if
        saved = studio.shutdown(app)
        saved = append(saved, "drafts")
        return saved
    end function

    ' ---- recent list helper (most-recent-first, de-duplicated) -------------

    function _push_recent(recent, id)
        kept = [id]
        for each r in recent
            if r != id then
                if count(kept) < 20 then
                    kept = append(kept, r)
                end if
            end if
        end for
        return kept
    end function

    ' Create the set of open projects and install it. The name is kept for its
    ' hundred call sites; there is no registry to register with any more.
    function create_registered_workspace(app, name)
        if is_unknown(app["dm"]) then
            app.dm = studio_docs.create()
        end if
        return studio.create_workspace(app, name)
    end function

    ' Close the open set of projects: clear it from the model and the session
    ' (the caller persists).
    function close_workspace(app)
        app = studio._sync_docs(app)
        model = app.model
        model.workspace = nothing
        model.session = studio_model.set_active_workspace(model.session, "")
        app.model = model
        app.dm = studio_docs.create()
        return app
    end function

    ' ---- STU-1 navigation summary (deterministic, path-free) ---------------

    function nav_summary(app)
        model = app.model
        ws = model.workspace
        lines = []
        if ws = nothing then
            lines = append(lines, "projects=none")
        else
            lines = append(lines, "active_project=" + ws.active_project)
            lines = append(lines, "projects=" + count(ws.projects))
            for each pr in ws.projects
                lines = append(lines, "  " + pr.id + " " + pr.name)
            end for
            sel = ws.nav.selected_path
            selname = ""
            if sel != "" then
                selname = studio_model._basename(sel)
            end if
            lines = append(lines, "selected=" + selname)
            lines = append(lines, "expanded=" + count(ws.nav.expanded))
        end if
        return join(lines, "\n")
    end function

    ' ======================================================================
    ' STU-2 — document/editor lifecycle on the app object. Thin wrappers over the
    ' headless studio_docs manager (app.dm); the shell binds editor views to it.
    ' ======================================================================

    ' Open a file into a document tab (reusing an already-open document by canonical
    ' path). `project_id` may be "" for a loose file. Returns { app, id, status }.
    ' The document becomes a tab of the active workspace -- whichever
    ' workspace opened it first, the buffer is the same one.
    function open_file(app, project_id, path)
        r = studio_docs.open(app.dm, project_id, path)
        app.dm = r.dm
        ws = app.model.workspace
        if ws != nothing and r.id != "" then
            d = studio_docs.doc_by_id(app.dm, r.id)
            ws = studio_model.add_tab(ws, d)
            ws = studio_model.set_focus(ws, d.path)
            app = studio.set_workspace(app, ws)
        end if
        return { app: app, id: r.id, status: r.status }
    end function

    ' Open the file a browser row points at, under a given project, and activate it.
    function open_from_browser(app, project_id, path)
        return studio.open_file(app, project_id, path)
    end function

    ' Activating a document is also what Git's focus follows.
    function set_active_document(app, id)
        app.dm = studio_docs.set_active(app.dm, id)
        ws = app.model.workspace
        if ws != nothing and id != "" then
            d = studio_docs.doc_by_id(app.dm, id)
            if d != nothing then
                app = studio.set_workspace(app, studio_model.set_focus(ws, d.path))
            end if
        end if
        return app
    end function

    ' Apply an edit (the editor view calls this with the buffer text). Returns app.
    function edit_document(app, id, content)
        app.dm = studio_docs.edit(app.dm, id, content)
        return app
    end function

    function set_document_cursor(app, id, line, column)
        app.dm = studio_docs.set_cursor(app.dm, id, line, column)
        return app
    end function

    function set_document_scroll(app, id, line)
        app.dm = studio_docs.set_scroll(app.dm, id, line)
        return app
    end function

    ' Save one document. Returns { app, status }.
    function save_document(app, id)
        sv = studio_docs.save(app.dm, id)
        app.dm = sv.dm
        return { app: app, status: sv.status }
    end function

    ' Save every dirty document. Returns { app, saved, failed }.
    function save_all_documents(app)
        r = studio_docs.save_all(app.dm)
        app.dm = r.dm
        return { app: app, saved: r.saved, failed: r.failed }
    end function

    ' Close a document under an explicit decision ("save"|"discard"|"cancel").
    ' Returns { app, status }.
    '
    ' A document another workspace still has open is NOT closed: only this
    ' workspace's tab goes ("closed-here"), and its buffer -- unsaved text
    ' included -- stays for the other. The decision does not apply, since
    ' nothing is saved or discarded.
    function close_document(app, id, decision)
        ws = app.model.workspace
        if ws != nothing then
            if studio_model.has_tab(ws, id) and studio._open_elsewhere(app, id) then
                ws = studio_model.remove_tab(ws, id)
                app = studio.set_workspace(app, ws)
                dm = app.dm
                dm.active = studio._pick_active(ws, dm, dm.active)
                app.dm = dm
                return { app: app, status: "closed-here" }
            end if
        end if
        was = app.dm.active
        c = studio_docs.close(app.dm, id, decision)
        app.dm = c.dm
        if c.status = "closed" and ws != nothing then
            ws = studio_model.remove_tab(ws, id)
            app = studio.set_workspace(app, ws)
            dm = app.dm
            dm.active = studio._pick_active(ws, dm, was)
            app.dm = dm
        end if
        return { app: app, status: c.status }
    end function

    ' Detect external filesystem changes across all open documents and apply the safe
    ' policy (clean->reload, dirty->conflict, deleted->missing). Returns
    ' { app, conflicts, reloaded, deleted }.
    function checkpoint_documents(app)
        cp = studio_docs.checkpoint(app.dm)
        app.dm = cp.dm
        return { app: app, conflicts: cp.conflicts, reloaded: cp.reloaded, deleted: cp.deleted }
    end function

    ' Deterministic path-free document summary (delegates to studio_docs).
    function docs_summary(app)
        return studio_docs.summary(app.dm)
    end function

end library
