' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_assistant -- one continuing conversation per workspace, and the
' requests that are still waiting for a reply. Toolkit-free.
'
' A REQUEST IS A CHILD PROCESS, started in the working directory the request
' was made from and polled like a section run. That is what lets a reply land
' in the conversation that asked for it while you work in another workspace:
' the request carries its workspace and its directory from the moment it is
' sent, and nothing about which workspace is in front later can move either.
'
' The child is a gBASIC program given one argument, the request file, and it
' prints ONE JSON line, `{ ok, text, why }`. `app/assistant_child.bas` asks a
' provider (the same `studio_providers` the old pane used); a test points
' GBASIC_STUDIO_ASSISTANT_CHILD at a stub it can hold and release, so the
' order replies arrive in is the test's to choose.
'
' WHAT IS SENT IS RECORDED. A user message keeps `sent`: its text, the
' context Studio supplied and every attachment, exactly as the model got it,
' so the transcript can always say what went into the conversation.
'
' Stored at <home>/assistant/<key of the workspace id>.json; never deleted
' by Studio, the workspace's or not.
library studio_assistant

    load persist
    load studio_model
    load studio_paths

    function schema_version()
        return 1
    end function

    function dir(home)
        return home + "/assistant"
    end function

    function conv_path(home, ws_id)
        return studio_assistant.dir(home) + "/" + studio_model.path_key(ws_id) + ".json"
    end function

    function requests_dir(home)
        return studio_assistant.dir(home) + "/requests"
    end function

    function empty_conv(ws_id)
        return { schema_version: studio_assistant.schema_version(), ws_id: ws_id,
                 messages: [], next: 1 }
    end function

    ' The live state on the app: conversations read so far, the requests in
    ' flight, and the attachments waiting for the next message.
    function state(app)
        s = app["assistant"]
        if is_unknown(s) then
            return { convs: {}, requests: [], trays: {} }
        end if
        return s
    end function

    function _put(app, s)
        app["assistant"] = s
        return app
    end function

    ' ---- conversations ---------------------------------------------------

    function open_conv(home, ws_id)
        st = persist.read_status(studio_assistant.conv_path(home, ws_id))
        if st.status != "loaded" then
            return studio_assistant.empty_conv(ws_id)
        end if
        raw = st.value
        if not is_record(raw) then
            return studio_assistant.empty_conv(ws_id)
        end if
        if default(raw["schema_version"], 0) > studio_assistant.schema_version() then
            return studio_assistant.empty_conv(ws_id)
        end if
        c = studio_assistant.empty_conv(ws_id)
        if is_array(raw["messages"]) then
            c.messages = raw.messages
        end if
        c.next = default(raw["next"], count(c.messages) + 1)
        return c
    end function

    function conversation(app, ws_id)
        s = studio_assistant.state(app)
        c = s.convs[ws_id]
        if is_unknown(c) then
            c = studio_assistant.open_conv(app.paths.home, ws_id)
            convs = s.convs
            convs[ws_id] = c
            s.convs = convs
            app = studio_assistant._put(app, s)
        end if
        return { app: app, conv: c }
    end function

    function _store(app, conv)
        s = studio_assistant.state(app)
        convs = s.convs
        convs[conv.ws_id] = conv
        s.convs = convs
        app = studio_assistant._put(app, s)
        persist.ensure_dir(studio_assistant.dir(app.paths.home))
        persist.write_atomic(studio_assistant.conv_path(app.paths.home, conv.ws_id), conv)
        return app
    end function

    function _append(conv, msg)
        msg.id = "m-" + string(conv.next)
        conv.next = conv.next + 1
        conv.messages = append(conv.messages, msg)
        return conv
    end function

    ' ---- the attachments tray --------------------------------------------
    '
    ' ONE TRAY PER WORKSPACE, like its unsent text (Matthew, 2026-12-06): an
    ' attachment waits in the composer of the workspace it was attached in,
    ' and goes with the next message sent THERE -- never with another
    ' workspace's (`ui_asttray`).

    function tray(app, ws_id)
        t = default(studio_assistant.state(app)["trays"], {})
        return default(t[ws_id], [])
    end function

    function _set_tray(app, ws_id, items)
        s = studio_assistant.state(app)
        t = default(s["trays"], {})
        t[ws_id] = items
        s["trays"] = t
        return studio_assistant._put(app, s)
    end function

    function attach(app, ws_id, a)
        return studio_assistant._set_tray(app, ws_id, append(studio_assistant.tray(app, ws_id), a))
    end function

    function clear_tray(app, ws_id)
        return studio_assistant._set_tray(app, ws_id, [])
    end function

    ' The most of a file or a result that is attached; past it, the
    ' attachment says how much was left out rather than ending mid-line.
    function attach_cap()
        return 65536
    end function

    ' An attachment as the model reads it, and as the composer SHOWS it: the
    ' same text, so what you see is what is sent.
    function attachment_text(a)
        return "--- attached " + a.kind + ": " + a.label + " ---\n" + a.text + "\n--- end of " + a.label + " ---"
    end function

    ' ---- sending ---------------------------------------------------------

    function system_prompt()
        lines = []
        lines = append(lines, "You are the assistant inside gBASIC Studio, an IDE for the gBASIC language.")
        lines = append(lines, "Each message from the user starts with what Studio knows about the workspace")
        lines = append(lines, "they are working in, and may carry files or results they attached on purpose.")
        lines = append(lines, "That is everything Studio has given you: you cannot see or change anything")
        lines = append(lines, "else from here. If you need something that is not there, ask for it.")
        lines = append(lines, "Be concrete and brief.")
        return join(lines, "\n")
    end function

    ' What a user message is, as sent: the context, the attachments, the text.
    function sent_text(context, attachments, text)
        parts = [context]
        for each a in attachments
            parts = append(parts, studio_assistant.attachment_text(a))
        end for
        if trim(text) != "" then
            parts = append(parts, text)
        end if
        return join(parts, "\n\n")
    end function

    ' The conversation as the model is given it: what each user message SENT,
    ' and each reply. Error notes are Studio's, not the conversation's.
    '
    ' A user message whose request got no reply leaves two user turns in a
    ' row, which a provider may refuse (the turns are meant to alternate), so
    ' consecutive user turns are joined into one.
    function _history(conv)
        out = []
        for each m in conv.messages
            if m.role = "user" then
                n = count(out)
                if n > 0 and out[n - 1].role = "user" then
                    last = out[n - 1]
                    last.content = last.content + "\n\n" + m.sent
                    out[n - 1] = last
                else
                    out = append(out, { role: "user", content: m.sent })
                end if
            end if
            if m.role = "assistant" then
                out = append(out, { role: "assistant", content: m.text })
            end if
        end for
        return out
    end function

    ' Studio's own root, from the share directory the launcher names.
    function _root()
        share = default(env("GBASIC_STUDIO_SHARE"), "")
        if share = "" then
            return ""
        end if
        parts = split(studio_paths.from_os(share), "/")
        return join(slice(parts, 0, count(parts) - 1), "/")
    end function

    ' How a request's child is run, or `why` when it cannot be. Absolute
    ' paths throughout: the child runs in the request's directory.
    function child_plan()
        root = studio_assistant._root()
        child = default(env("GBASIC_STUDIO_ASSISTANT_CHILD"), "")
        if child = "" then
            if root = "" then
                return { why: "Studio's share directory is not known (GBASIC_STUDIO_SHARE)" }
            end if
            child = root + "/app/assistant_child.bas"
        end if
        child = studio_paths.from_os(child)
        gb = studio_paths.from_os(default(env("GBASIC"), ""))
        if gb = "" then
            gb = default(process.which("gbasic"), "")
        end if
        if gb = "" then
            return { why: "no gbasic interpreter to run the assistant with (GBASIC)" }
        end if
        if not studio_paths.is_absolute(gb) and root != "" then
            gb = root + "/" + gb
        end if
        stdlib = studio_paths.from_os(default(env("GBASIC_STDLIB"), ""))
        libpath = root + "/lib"
        if stdlib != "" then
            libpath = libpath + ":" + stdlib
        end if
        return { why: "", interpreter: gb, child: child, gbasic_path: libpath }
    end function

    ' Send `text` (with the tray) from workspace `ws_id`, in `cwd`, with the
    ' context Studio supplies. The message is in the conversation at once; the
    ' reply comes later, through `tick`. Answers { app, action, detail }.
    function send(app, ws_id, text, cwd, context, provider)
        tray = studio_assistant.tray(app, ws_id)
        if trim(text) = "" and count(tray) = 0 then
            return { app: app, action: "assistant-empty", detail: "" }
        end if
        c = studio_assistant.conversation(app, ws_id)
        app = c.app
        conv = c.conv
        msg = { role: "user", text: text, attachments: tray, cwd: cwd,
                sent: studio_assistant.sent_text(context, tray, text) }
        conv = studio_assistant._append(conv, msg)
        rid = ws_id + "-" + conv.messages[count(conv.messages) - 1].id
        app = studio_assistant.clear_tray(app, ws_id)
        plan = studio_assistant.child_plan()
        if plan.why != "" then
            conv = studio_assistant._append(conv, { role: "error", text: plan.why, request: rid })
            app = studio_assistant._store(app, conv)
            return { app: app, action: "assistant-failed", detail: plan.why }
        end if
        persist.ensure_dir(studio_assistant.requests_dir(app.paths.home))
        rpath = studio_assistant.requests_dir(app.paths.home) + "/" + studio_model.path_key(rid) + ".json"
        persist.write_atomic(rpath, { request: rid, workspace: ws_id, cwd: cwd,
                                      home: app.paths.home, provider: provider,
                                      system: studio_assistant.system_prompt(),
                                      messages: studio_assistant._history(conv) })
        on error goto next
        h = process.start({ command: plan.interpreter,
                             args: ["--line-buffered", plan.child, rpath],
                             cwd: cwd, env: { GBASIC_PATH: plan.gbasic_path } })
        if error then
            conv = studio_assistant._append(conv, { role: "error", text: error.message, request: rid })
            app = studio_assistant._store(app, conv)
            return { app: app, action: "assistant-failed", detail: error.message }
        end if
        on error stop
        app = studio_assistant._store(app, conv)
        s = studio_assistant.state(app)
        s.requests = append(s.requests, { id: rid, ws_id: ws_id, cwd: cwd, handle: h,
                                          out: "", err: "", file: rpath })
        app = studio_assistant._put(app, s)
        return { app: app, action: "assistant-sent", detail: rid }
    end function

    ' The requests still waiting, for one workspace or ("") all.
    function pending(app, ws_id)
        out = []
        for each r in studio_assistant.state(app).requests
            if ws_id = "" or r.ws_id = ws_id then
                out = append(out, r)
            end if
        end for
        return out
    end function

    ' Poll every request in flight. A finished one's reply is filed in THE
    ' CONVERSATION THAT SENT IT -- its own workspace's, whichever is in front.
    ' Answers { app, done: [{ id, ws_id }] }.
    function tick(app)
        s = studio_assistant.state(app)
        if count(s.requests) = 0 then
            return { app: app, done: [] }
        end if
        still = []
        finished = []
        for each r in s.requests
            c = process.read(r.handle)
            r.out = r.out + c.stdout
            r.err = r.err + c.stderr
            p = process.poll(r.handle)
            if p.running then
                still = append(still, r)
            else
                c = process.read(r.handle)
                r.out = r.out + c.stdout
                r.err = r.err + c.stderr
                process.release(r.handle)
                finished = append(finished, r)
            end if
        end for
        s.requests = still
        app = studio_assistant._put(app, s)
        done = []
        for each r in finished
            reply = studio_assistant._reply_of(r)
            cv = studio_assistant.conversation(app, r.ws_id)
            app = cv.app
            conv = studio_assistant._append(cv.conv, { role: reply.role, text: reply.text,
                                                       request: r.id, cwd: r.cwd })
            app = studio_assistant._store(app, conv)
            done = append(done, { id: r.id, ws_id: r.ws_id })
        end for
        return { app: app, done: done }
    end function

    ' The child's one JSON line -- the last line that decodes -- or what went
    ' wrong, in words.
    function _reply_of(r)
        got = nothing
        for each l in split(r.out, "\n")
            if trim(l) != "" then
                d = try_decode(l)
                if d.ok then
                    got = d.value
                end if
            end if
        end for
        if got = nothing then
            why = trim(r.err)
            if why = "" then
                why = "the assistant gave no answer"
            end if
            return { role: "error", text: why }
        end if
        if default(got["ok"], false) then
            return { role: "assistant", text: default(got["text"], "") }
        end if
        return { role: "error", text: default(got["why"], "the assistant could not answer") }
    end function

    ' A question asked and answered INSIDE Studio (Where was I?, which uses
    ' read-only tools over the window's own state), filed in the conversation
    ' like any other exchange. `ok` false files the answer as Studio's note.
    function add_local(app, ws_id, question, answer, ok)
        c = studio_assistant.conversation(app, ws_id)
        app = c.app
        conv = studio_assistant._append(c.conv, { role: "user", text: question, sent: question,
                                                  attachments: [], cwd: "", local: true })
        role = "assistant"
        if not ok then
            role = "error"
        end if
        conv = studio_assistant._append(conv, { role: role, text: answer })
        return studio_assistant._store(app, conv)
    end function

    ' What was typed in a workspace's composer and not sent, kept across a
    ' switch (in memory: a draft message is not worth a file).
    function draft(app, ws_id)
        d = default(studio_assistant.state(app)["drafts"], {})
        return default(d[ws_id], "")
    end function

    function set_draft(app, ws_id, text)
        s = studio_assistant.state(app)
        d = default(s["drafts"], {})
        d[ws_id] = text
        s["drafts"] = d
        return studio_assistant._put(app, s)
    end function

    ' ---- what the Assistant tab shows -------------------------------------

    function _leaf(p)
        parts = split(p, "/")
        return parts[count(parts) - 1]
    end function

    ' The transcript as Markdown: each message under who said it, a user
    ' message with the folder it was sent from and what it attached, and the
    ' requests still waiting.
    '
    ' A message whose request is neither answered nor in flight -- Studio was
    ' closed while it waited, and the child went with it -- says so, rather
    ' than looking like a question nobody has got round to.
    function transcript(conv, waiting)
        out = []
        ids = []
        for each r in waiting
            ids = append(ids, r.id)
        end for
        n = count(conv.messages)
        i = 0
        for each m in conv.messages
            i = i + 1
            if m.role = "user" and not default(m["local"], false) then
                answered = false
                if i < n then
                    answered = conv.messages[i].role != "user"
                end if
                if not answered and not contains(ids, conv.ws_id + "-" + m.id) then
                    m["unanswered"] = true
                end if
            end if
            if m.role = "user" then
                head = "**You** -- in " + studio_assistant._leaf(default(m["cwd"], ""))
                if default(m["local"], false) then
                    head = "**You** -- asked in Studio, with read-only tools"
                end if
                out = append(out, head)
                for each a in default(m["attachments"], [])
                    out = append(out, "*attached " + a.kind + ": " + a.label + "*")
                end for
                if trim(m.text) != "" then
                    out = append(out, m.text)
                end if
                if default(m["unanswered"], false) then
                    out = append(out, "*no reply -- Studio was closed while it waited*")
                end if
            end if
            if m.role = "assistant" then
                out = append(out, "**Assistant**")
                out = append(out, m.text)
            end if
            if m.role = "error" then
                out = append(out, "**Studio** -- no reply: " + m.text)
            end if
        end for
        for each r in waiting
            out = append(out, "*waiting for the reply to " + r.id + "...*")
        end for
        if count(out) = 0 then
            return "*No conversation yet. Write below and press Send.*"
        end if
        return join(out, "\n\n")
    end function

    ' What the next message will carry besides its text, as it will be sent.
    function tray_text(app, ws_id)
        out = []
        for each a in studio_assistant.tray(app, ws_id)
            out = append(out, studio_assistant.attachment_text(a))
        end for
        return join(out, "\n\n")
    end function

end library
