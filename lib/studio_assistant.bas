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
    load studio_bridge
    load studio_docs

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
        ' Claude Code's conversation for this workspace: its session and the
        ' folder it lives in (dropping this lost a follow-up's memory after a
        ' relaunch -- `ui_astcli` caught it).
        ' One session per CLI backend, kept APART, so switching backends and
        ' back resumes the right one. A conversation from the first prototype
        ' kept Claude Code's alone, as `cli`.
        sessions = {}
        legacy = raw["cli"]
        if is_record(legacy) then
            if is_string(legacy["session"]) and is_string(legacy["cwd"]) then
                sessions["claude-code"] = { session: legacy.session, cwd: legacy.cwd }
            end if
        end if
        held = raw["sessions"]
        if is_record(held) then
            for each b in studio_assistant.cli_backends()
                x = held[b]
                if is_record(x) then
                    if is_string(x["session"]) and is_string(x["cwd"]) then
                        sessions[b] = { session: x.session, cwd: x.cwd, mode: default(x["mode"], ""),
                                        model: studio_assistant._string_or(x["model"], "") }
                    end if
                end if
            end for
        end if
        c.sessions = sessions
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
    '
    ' `o`: { backend, provider, ws_name, tools_ok, roots } -- which backend
    ' answers, and for a CLI the workspace's name, whether Studio's tools may
    ' reach it, and the workspace's folders it may change (`access_args`).
    function send(app, ws_id, text, cwd, context, o)
        tray = studio_assistant.tray(app, ws_id)
        if trim(text) = "" and count(tray) = 0 then
            return { app: app, action: "assistant-empty", detail: "" }
        end if
        c = studio_assistant.conversation(app, ws_id)
        app = c.app
        conv = c.conv
        if contains(studio_assistant.cli_backends(), default(o["backend"], "provider")) then
            return studio_assistant._send_cli(app, conv, ws_id, text, cwd, context, tray, o)
        end if
        provider = default(o["provider"], "")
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
        t0 = monotonic()
        s.requests = append(s.requests, { id: rid, ws_id: ws_id, cwd: cwd, handle: h,
                                          out: "", err: "", file: rpath, began: t0, heard: t0,
                                          limit: default(o["limit_s"], 0) })
        app = studio_assistant._put(app, s)
        return { app: app, action: "assistant-sent", detail: rid }
    end function

    ' ---- the Claude Code backend --------------------------------------------
    '
    ' The CLI, on the person's own sign-in (an API key in the environment
    ' would take precedence, so the child's ANTHROPIC_API_KEY is emptied --
    ' measured: with it set the CLI answered from that key's account). One
    ' CONVERSATION PER WORKSPACE, kept by the CLI: `conv.cli` holds its
    ' session id and the directory it was started in, the first request
    ' passes `--session-id`, every later one `--resume` FROM THAT DIRECTORY
    ' (the CLI keeps sessions per directory) -- so a follow-up after a
    ' relaunch is the same conversation in the same place. One request at a
    ' time per workspace: two runs resuming one session would collide.
    '
    ' Studio's tools come through the bridge (`--mcp-config`, `./studio bridge
    ' --workspace <id>`), only while Let AI Sessions Connect is on, and only
    ' they are pre-allowed. The CLI's own file and shell permissions are left
    ' as the person's settings make them; with nobody at a prompt,
    ' `--permission-prompts none` denies what would have asked, and the reply
    ' says what was denied.

    ' The CLI backends, and each one's word for itself.
    function cli_backends()
        return ["claude-code", "codex"]
    end function

    function backend_label(b)
        if b = "claude-code" then
            return "Claude Code"
        end if
        if b = "codex" then
            return "Codex"
        end if
        return "an API provider"
    end function

    ' A workspace's session with one backend: { session, cwd }, empty when
    ' that backend has not been asked here yet.
    function session_of(conv, b)
        return default(default(conv["sessions"], {})[b], { session: "", cwd: "" })
    end function

    function _string_or(v, d)
        if is_string(v) then
            return v
        end if
        return d
    end function

    ' The MODEL a workspace's Claude Code session runs on, chosen with
    ' `/model <name>`, "" for Claude Code's own default. Studio keeps it and
    ' passes `--model` on every later message, because each message is a new
    ' `claude -p` process and the CLI keeps `/model` "for this session only"
    ' -- measured 2026-12-08: the next message ran on the old model.
    function model_of(conv, b)
        return studio_assistant._string_or(studio_assistant.session_of(conv, b)["model"], "")
    end function

    ' What a `/model <name>` message asks for: the name, "-" for `default`
    ' (back to Claude Code's own), or "" when it is not one that sets one.
    function _model_wanted(text)
        m = match(trim(text), "^/model\\s+(\\S+)\\s*$")
        if not is_record(m) then
            return ""
        end if
        if m.groups[0] = "default" then
            return "-"
        end if
        return m.groups[0]
    end function

    ' SIGNED OUT, said as what to do -- `/login` works only in the CLI's own
    ' terminal. Measured shapes: Claude Code's result "Not logged in · Please
    ' run /login"; Codex's 401 Unauthorized after its retries.
    function signin_note(kind, text)
        if kind = "claude-code" and find(text, "Not logged in") != nothing then
            return "Claude Code is signed out. Run `claude` in a terminal and sign in there with /login (it cannot be done from here); Studio uses that same sign-in. Then send your message again."
        end if
        if kind = "codex" and find(text, "401 Unauthorized") != nothing then
            return "Codex is not signed in. Run `codex login` in a terminal; Studio uses that same sign-in. Then send your message again."
        end if
        return text
    end function

    ' What the conversation's LAST reply was refused: the tools its CLI's
    ' permissions denied, and its steps that ended REFUSED. [] when none.
    function last_refusals(conv)
        ms = default(conv["messages"], [])
        if count(ms) = 0 then
            return []
        end if
        m = ms[count(ms) - 1]
        out = []
        for each d in default(m["denied"], [])
            if not contains(out, d) then
                out = append(out, d)
            end if
        end for
        for each st in default(m["steps"], [])
            if starts_with(default(st["status"], ""), "REFUSED") then
                t = default(st["tool"], "?")
                if not contains(out, t) then
                    out = append(out, t)
                end if
            end if
        end for
        return out
    end function

    ' ---- signing in, in a terminal (2026-12-08) -------------------------------
    '
    ' A CLI's sign-in is interactive -- Claude Code's /login, `codex login`
    ' -- and cannot be done through `claude -p`. So after a reply saying the
    ' CLI is signed out, the tab offers Sign In…, which opens a terminal
    ' running it, with the API key variables emptied as for a request (the
    ' sign-in is the person's account, not a key's).

    ' Which CLI the conversation's LAST message says is signed out, or "".
    function signin_kind(conv)
        ms = default(conv["messages"], [])
        if count(ms) = 0 then
            return ""
        end if
        return default(ms[count(ms) - 1]["signin"], "")
    end function

    ' The terminals tried, in order, and how each is told what to run.
    function terminals()
        return ["konsole", "gnome-terminal", "xfce4-terminal", "kitty", "alacritty", "foot", "x-terminal-emulator", "xterm"]
    end function

    ' The arguments that make terminal `name` run `argv`.
    function terminal_args(name, argv)
        if name = "gnome-terminal" then
            out = ["--"]
        else if name = "xfce4-terminal" then
            out = ["-x"]
        else if name = "kitty" or name = "foot" then
            out = []
        else
            out = ["-e"]
        end if
        for each a in argv
            out = append(out, a)
        end for
        return out
    end function

    ' What signs `kind` in: [] when that CLI is not found.
    function signin_argv(kind)
        if kind = "claude-code" then
            c = studio_assistant.claude_command()
            if c = "" then
                return []
            end if
            return [c]
        end if
        if kind = "codex" then
            c = studio_assistant.codex_command()
            if c = "" then
                return []
            end if
            return [c, "login"]
        end if
        return []
    end function

    ' The terminal: GBASIC_STUDIO_TERMINAL (told `-e`), else the first of
    ' `terminals()` on the PATH. { name, path }, path "" for none.
    function terminal()
        t = default(env("GBASIC_STUDIO_TERMINAL"), "")
        if t != "" then
            return { name: "xterm", path: t }
        end if
        for each n in studio_assistant.terminals()
            p = default(process.which(n), "")
            if p != "" then
                return { name: n, path: p }
            end if
        end for
        return { name: "", path: "" }
    end function

    ' Open the terminal. Answers { ok, why, detail }: why "signin-no-cli"
    ' or "signin-no-terminal" when it cannot.
    function open_signin(kind, cwd)
        argv = studio_assistant.signin_argv(kind)
        if count(argv) = 0 then
            return { ok: false, why: "signin-no-cli", detail: studio_assistant.backend_label(kind) }
        end if
        t = studio_assistant.terminal()
        if t.path = "" then
            return { ok: false, why: "signin-no-terminal", detail: join(studio_assistant.terminals(), ", ") }
        end if
        opts = { command: t.path, args: studio_assistant.terminal_args(t.name, argv),
                 env: { ANTHROPIC_API_KEY: "", OPENAI_API_KEY: "" } }
        if cwd != "" then
            opts["cwd"] = cwd
        end if
        on error goto next
        h = process.start(opts)
        if error then
            why = error.message
            error.clear()
            return { ok: false, why: "signin-failed", detail: why }
        end if
        on error stop
        return { ok: true, why: "", detail: studio_assistant.backend_label(kind) }
    end function

    function _set_session(conv, b, x)
        ss = default(conv["sessions"], {})
        ss[b] = x
        conv.sessions = ss
        return conv
    end function

    function claude_command()
        c = default(env("GBASIC_STUDIO_CLAUDE"), "")
        if c = "" then
            c = default(process.which("claude"), "")
        end if
        return c
    end function

    function codex_command()
        c = default(env("GBASIC_STUDIO_CODEX"), "")
        if c = "" then
            c = default(process.which("codex"), "")
        end if
        return c
    end function

    ' A TOML string, for Codex's `-c key=value` (the value is parsed as TOML).
    function _toml(s)
        return "\"" + replace(replace(s, "\\", "\\\\"), "\"", "\\\"") + "\""
    end function

    ' The bridge as Codex's per-run config: the same server Claude Code is
    ' given, and its tools -- read-only -- approved in advance (Codex's own
    ' `exec` would otherwise refuse them: measured, "MCP tool call requires
    ' approval, but approval policy is never").
    ' `tool_timeout_sec`: Codex gives an MCP call 60 s by default, and
    ' new_project / add_folder may wait for the person to answer Studio's
    ' question (`qt_ai_ask`).
    ' AI ACCESS (the guide's PRN-15 and PRN-21; Matthew, 2026-12-11): what
    ' a CLI run may do, as four levels, each holding the ones before it --
    ' read, edit (files in the workspace's folders), run (programs and
    ' commands there), network. A workspace has one (`studio_ui.
    ' ai_access`); a workflow phase can hold it lower. Studio SETS each
    ' CLI's flags from it (Matthew's choice), overriding the person's own
    ' CLI settings for the runs Studio starts. MEASURED on Claude Code
    ' 2.1.307 and Codex 0.172.0 before building:
    ' - Claude Code: `acceptEdits` with a tool in `--disallowedTools` takes
    '   the tool away (it says it has none); `--allowedTools Bash` runs a
    '   command with nobody asked. `plan` was tried for read and dropped:
    '   it wrote a plan file into ~/.claude/plans. Below network,
    '   `--strict-mcp-config` keeps every MCP server but Studio's away --
    '   the person's claude.ai connectors (Docs, Gmail) included, measured.
    '   NOT enforced: a command's own network at the run level (curl
    '   fetched a page); Claude Code's sandbox could, and failed to start
    '   here.
    ' - Codex: `read-only` refuses a write and a command's write;
    '   `workspace-write` keeps a command off the network (DNS fails) until
    '   `network_access=true`. With its shell off (`features.shell_tool`,
    '   `unified_exec`) it cannot READ a file to change it -- its patch
    '   failed on every guess -- so its edit level keeps the shell, in the
    '   sandbox, and says so.
    ' MCP servers are Studio's tools, read and add-a-folder only, at every
    ' level. Codex and Claude Code: the workspace's folders are the
    ' writable ones (`--add-dir`, `writable_roots`: `exec resume` takes no
    ' `--sandbox` or `--add-dir`, so `-c`).
    function access_levels()
        return ["read", "edit", "run", "network"]
    end function

    function access_rank(level)
        i = 0
        for each l in studio_assistant.access_levels()
            if l = level then
                return i
            end if
            i = i + 1
        end for
        return -1
    end function

    function access_label(level)
        if level = "read" then
            return "Read only"
        else if level = "edit" then
            return "Edit files"
        else if level = "network" then
            return "Also the network"
        end if
        return "Edit and run"
    end function

    ' The lower of two levels.
    function access_min(a, b)
        if studio_assistant.access_rank(b) < studio_assistant.access_rank(a) then
            return b
        end if
        return a
    end function

    ' What the level lets this backend do, in words, with what Studio
    ' cannot hold it to.
    function access_says(backend, level)
        t = ""
        if level = "read" then
            t = "it may read the workspace's folders and answer; it may not change files or run commands"
        else if level = "edit" then
            t = "it may change files in the workspace's folders; it may not run commands or reach the network"
            if backend = "codex" then
                t = "it may change files in the workspace's folders; Codex reads files with commands, so it may run them, kept by its sandbox inside those folders and off the network"
            end if
        else if level = "network" then
            t = "it may change files in the workspace's folders, run programs and commands, and reach the network"
        else
            t = "it may change files in the workspace's folders and run programs and commands there; not the network"
            if backend = "claude-code" then
                t = "it may change files in the workspace's folders and run programs and commands there; its web tools are off, but Studio cannot keep a command itself off the network"
            end if
        end if
        return t
    end function

    function access_args(backend, roots, level, tools_ok)
        r = studio_assistant.access_rank(level)
        if r < 0 then
            r = studio_assistant.access_rank("run")
        end if
        out = []
        if backend = "codex" then
            if r = 0 then
                return ["-c", "sandbox_mode=\"read-only\"", "-c", "web_search=\"disabled\""]
            end if
            out = ["-c", "sandbox_mode=\"workspace-write\""]
            if count(roots) > 0 then
                quoted = []
                for each x in roots
                    quoted = append(quoted, studio_assistant._toml(x))
                end for
                out = append(append(out, "-c"), "sandbox_workspace_write.writable_roots=[" + join(quoted, ",") + "]")
            end if
            if r = 3 then
                out = append(append(out, "-c"), "sandbox_workspace_write.network_access=true")
            else
                out = append(append(out, "-c"), "web_search=\"disabled\"")
            end if
            return out
        end if
        out = ["--permission-mode", "acceptEdits"]
        for each x in roots
            out = append(append(out, "--add-dir"), x)
        end for
        allow = []
        deny = []
        groups = [["Edit", "Write", "NotebookEdit"], ["Bash"], ["WebFetch", "WebSearch"]]
        g = 0
        for each grp in groups
            for each t in grp
                if g < r then
                    allow = append(allow, t)
                else
                    deny = append(deny, t)
                end if
            end for
            g = g + 1
        end for
        if tools_ok then
            allow = append(allow, "mcp__studio")
        end if
        if count(allow) > 0 then
            out = append(append(out, "--allowedTools"), join(allow, ","))
        end if
        if count(deny) > 0 then
            out = append(append(out, "--disallowedTools"), join(deny, ","))
        end if
        if r < 3 then
            out = append(out, "--strict-mcp-config")
        end if
        return out
    end function

    function codex_mcp_args(home, ws_id, key)
        args = ["bridge", home, "--workspace", ws_id, "--socket", studio_bridge.socket_path(home)]
        quoted = []
        for each a in args
            quoted = append(quoted, studio_assistant._toml(a))
        end for
        e = []
        for each k in ["GBASIC", "GBASIC_STDLIB"]
            v = default(env(k), "")
            if v != "" then
                e = append(e, k + "=" + studio_assistant._toml(v))
            end if
        end for
        if key != "" then
            e = append(e, studio_bridge.bridge_key_var() + "=" + studio_assistant._toml(key))
        end if
        return ["-c", "mcp_servers.studio.command=" + studio_assistant._toml(studio_assistant._launcher()),
                "-c", "mcp_servers.studio.args=[" + join(quoted, ",") + "]",
                "-c", "mcp_servers.studio.env={" + join(e, ",") + "}",
                "-c", "mcp_servers.studio.default_tools_approval_mode=\"approve\"",
                "-c", "mcp_servers.studio.tool_timeout_sec=900"]
    end function

    function uuid4()
        hex = "0123456789abcdef"
        out = ""
        i = 0
        while i < 32
            d = floor(random() * 16)
            if i = 12 then
                d = 4
            end if
            if i = 16 then
                d = 8 + floor(random() * 4)
            end if
            out = out + mid(hex, d, 1)
            if i = 7 or i = 11 or i = 15 or i = 19 then
                out = out + "-"
            end if
            i = i + 1
        end while
        return out
    end function

    function _launcher()
        root = studio_assistant._root()
        if root = "" then
            return ""
        end if
        return root + "/studio"
    end function

    ' The bridge, bound to this workspace by its ID (a name can be changed).
    function mcp_config(home, ws_id, key)
        e = {}
        for each k in ["GBASIC", "GBASIC_STDLIB"]
            v = default(env(k), "")
            if v != "" then
                e[k] = v
            end if
        end for
        if key != "" then
            e[studio_bridge.bridge_key_var()] = key
        end if
        srv = { command: studio_assistant._launcher(),
                args: ["bridge", home, "--workspace", ws_id, "--socket", studio_bridge.socket_path(home)], env: e }
        servers = {}
        servers["studio"] = srv
        c = {}
        c["mcpServers"] = servers
        return json_encode(c)
    end function

    function claude_system(ws_name)
        return "You are the Assistant inside gBASIC Studio, an IDE for the gBASIC language, working for the Studio workspace '" + ws_name + "'. The tools of the MCP server named 'studio' read that workspace -- its folders, files, sections and runs -- and some add to it: new_project and add_folder (Studio may ask the person first). Use new_project to start a project, never a folder of your own, so it shows in Studio. A Studio workflow keeps longer work in phases with records and gates the person decides: work on one with the workflow, workflow_record and workflow_gate tools, and propose one with propose_workflow when the person wants an application built. Each message starts with what Studio knows about the workspace."
    end function

    ' A message to a CLI backend (Claude Code or Codex): the workspace's own
    ' session WITH THAT BACKEND, resumed from the folder it started in, or a
    ' new one in `cwd`. Everything after the launch -- streaming, filing the
    ' reply where it was asked -- is the same for both.
    ' A message that IS one of the CLI's own commands -- `/compact`,
    ' `/context`, `/usage`, `/clear`, `/model sonnet`, a custom command --
    ' answers its name, else "". Only a name followed by a space or the end:
    ' `/home/me/x.bas, what is this?` is a path, not a command.
    function slash_command(text)
        m = match(trim(text), "^/([A-Za-z][A-Za-z0-9_:-]*)(\\s|$)")
        if not is_record(m) then
            return ""
        end if
        return m.groups[0]
    end function

    function _send_cli(app, conv, ws_id, text, cwd, context, tray, o)
        b = o.backend
        if count(studio_assistant.pending(app, ws_id)) > 0 then
            return { app: app, action: "assistant-busy", detail: "" }
        end if
        ' A SLASH COMMAND goes to Claude Code exactly as typed -- it is one
        ' only when the prompt STARTS with it, so Studio's context and the
        ' attachments are left off, and the tray waits for the next message
        ' (Matthew, 2026-12-08). Codex's commands are its terminal's only.
        command = studio_assistant.slash_command(text)
        if command != "" and b = "codex" then
            return { app: app, action: "assistant-codex-command", detail: "/" + command }
        end if
        cli = studio_assistant.session_of(conv, b)
        resume = cli.session != ""
        if resume then
            cwd = cli.cwd
        else
            cli = { session: "", cwd: cwd }
            if b = "claude-code" then
                ' Claude Code takes the id it is given; Codex says its own.
                cli.session = studio_assistant.uuid4()
            end if
        end if
        ws_name = default(o["ws_name"], ws_id)
        sent = studio_assistant.sent_text(context, tray, text)
        if command != "" then
            sent = trim(text)
            tray = []
        end if
        level = default(o["access"], "run")
        msg = { role: "user", text: text, attachments: tray, cwd: cwd, backend: b, sent: sent, access: level }
        conv = studio_assistant._append(conv, msg)
        rid = ws_id + "-" + conv.messages[count(conv.messages) - 1].id
        if command = "" then
            app = studio_assistant.clear_tray(app, ws_id)
        end if
        tools_ok = default(o["tools_ok"], false)
        if b = "codex" then
            cmd = studio_assistant.codex_command()
            a = ["exec"]
            if resume then
                a = append(a, "resume")
            end if
            a = append(append(a, "--json"), "--skip-git-repo-check")
            for each x in studio_assistant.access_args("codex", default(o["roots"], []), level, tools_ok)
                a = append(a, x)
            end for
            if tools_ok then
                for each x in studio_assistant.codex_mcp_args(app.paths.home, ws_id, default(app["bridge_key"], ""))
                    a = append(a, x)
                end for
            end if
            if resume then
                a = append(a, cli.session)
            end if
            a = append(a, "-")
            ' Codex has no system-prompt flag: the first message says it.
            if not resume then
                sent = studio_assistant.claude_system(ws_name) + "\n\n" + sent
            end if
            envs = { OPENAI_API_KEY: "" }
        else
            cmd = studio_assistant.claude_command()
            a = ["-p", "--output-format", "stream-json", "--verbose", "--permission-prompts", "none"]
            if resume then
                a = append(append(a, "--resume"), cli.session)
            else
                a = append(append(a, "--session-id"), cli.session)
            end if
            a = append(append(a, "--append-system-prompt"), studio_assistant.claude_system(ws_name))
            if default(cli["model"], "") != "" then
                a = append(append(a, "--model"), cli.model)
            end if
            for each x in studio_assistant.access_args("claude-code", default(o["roots"], []), level, tools_ok)
                a = append(a, x)
            end for
            if tools_ok then
                a = append(append(a, "--mcp-config"), studio_assistant.mcp_config(app.paths.home, ws_id, default(app["bridge_key"], "")))
            end if
            envs = { ANTHROPIC_API_KEY: "" }
        end if
        if cmd = "" then
            why = "no " + studio_assistant.backend_label(b) + " command was found (install it, or set GBASIC_STUDIO_CLAUDE / GBASIC_STUDIO_CODEX)"
            conv = studio_assistant._append(conv, { role: "error", text: why, request: rid })
            app = studio_assistant._store(app, conv)
            return { app: app, action: "assistant-failed", detail: why }
        end if
        on error goto next
        h = process.start({ command: cmd, args: a, cwd: cwd, stdin: "pipe", env: envs })
        if error then
            conv = studio_assistant._append(conv, { role: "error", text: error.message, request: rid })
            app = studio_assistant._store(app, conv)
            return { app: app, action: "assistant-failed", detail: error.message }
        end if
        on error stop
        n = h.write(sent + "\n")
        x = h.close_stdin()
        conv = studio_assistant._set_session(conv, b, cli)
        app = studio_assistant._store(app, conv)
        s = studio_assistant.state(app)
        s.requests = append(s.requests, { id: rid, ws_id: ws_id, cwd: cwd, handle: h, out: "", err: "",
                                          kind: b, buf: "", live: "", tools: [], result: nothing,
                                          init: false, fresh: not resume, session: cli.session, access: level,
                                          tools_ok: tools_ok, studio_tools: "", last_text: "",
                                          steps: {}, log: [], now: "starting", mode: "",
                                          began: monotonic(), heard: monotonic(), limit: default(o["limit_s"], 0),
                                          model_to: studio_assistant._model_wanted(text) })
        app = studio_assistant._put(app, s)
        return { app: app, action: "assistant-sent", detail: rid }
    end function

    ' Complete stream-json lines out of a Claude Code request's output, into
    ' what it has said so far (`live`), the tools it used, and its result.
    ' ---- what the agent is doing: its STEPS ---------------------------------
    '
    ' Matthew (2026-12-07): "many lines that show *(Bash)* -- does that mean
    ' it's running bash commands but is hiding them?" It was Studio showing
    ' only the tool's name. A step is now { id, tool, detail, status }: the
    ' command, file or pattern it was given, and whether it is running, ran,
    ' failed, or was REFUSED by the CLI's own permissions -- matched to its
    ' result by id as the stream arrives, so a refusal shows when it happens.

    ' The part of a tool's input a person wants to see.
    function _detail_of(input)
        if not is_record(input) then
            return ""
        end if
        for each k in ["command", "file_path", "notebook_path", "path", "pattern", "url", "query", "prompt"]
            v = input[k]
            if is_string(v) then
                return studio_assistant._one_line(v)
            end if
        end for
        if count(keys(input)) = 0 then
            return ""
        end if
        return studio_assistant._one_line(json_encode(input))
    end function

    ' The FILE a tool's input names, or "": what makes the step a link that
    ' opens it. A relative path is the request's directory's.
    function _file_of(input, cwd)
        if not is_record(input) then
            return ""
        end if
        for each k in ["file_path", "notebook_path", "path"]
            v = input[k]
            if is_string(v) then
                return studio_assistant._absolute(trim(v), cwd)
            end if
        end for
        return ""
    end function

    function _absolute(p, cwd)
        if p = "" or mid(p, 0, 1) = "/" or cwd = "" then
            return p
        end if
        return cwd + "/" + p
    end function

    function _with_file(r, id, file)
        steps = r.steps
        st = steps[id]
        if is_unknown(st) then
            return r
        end if
        st["file"] = file
        steps[id] = st
        r.steps = steps
        return r
    end function

    function _one_line(t)
        t = replace(replace(trim(t), "\r", ""), "\n", " / ")
        if len(t) > 160 then
            t = mid(t, 0, 157) + "..."
        end if
        return t
    end function

    ' A step as the transcript shows it: a list item, the tool and what it
    ' was given as code (a command's `*` or `_` is not emphasis), then how it
    ' went. Steps taken one after another are ONE list (`_steps_md`).
    function _step_line(st)
        line = "- " + studio_assistant._code(st.tool)
        if st.detail != "" then
            d = studio_assistant._code(st.detail)
            if default(st["file"], "") != "" then
                d = studio_assistant.link(d, st.file)
            end if
            line = line + " " + d
        end if
        return line + " -- " + st.status
    end function

    ' A Markdown link to a file or folder on this machine. The transcript is
    ' a `markdown` part, whose links do not navigate: pressing one is the
    ' part's `link` event, and the window opens the target in Studio
    ' (`studio_ui.open_link`). The destination is in <>, so a space is
    ' allowed; a path holding < or > is left unlinked.
    function link(text, path)
        if find(path, "<") != nothing or find(path, ">") != nothing then
            return text
        end if
        return "[" + text + "](<" + path + ">)"
    end function

    ' FILE:LINE REFERENCES AS LINKS (Matthew, 2026-12-08: "show and
    ' highlight a line or section of code for me to see"). In an assistant's
    ' text, `parser.bas:40` or `parser.bas:40-52` -- bare, or in a code span
    ' -- becomes a link whose target is the file's absolute path and the
    ' lines; pressing it opens the file there with the lines highlighted
    ' (`studio_ui.open_link`). Only where the file EXISTS, relative to `cwd`
    ' (the folder the request ran in), so a version number or a time is left
    ' alone. Not inside fenced code, nor inside a link already there.
    function line_links(text, cwd)
        re = regex("(?<![<(\\w/])(`?)((?:~/|/|\\.\\.?/)?[A-Za-z0-9_./-]+[.][A-Za-z0-9]+):([0-9]+)(?:-([0-9]+))?\\1(?![\\w])")
        out = []
        fenced = false
        for each ln in split(default(text, ""), "\n")
            if starts_with(trim(ln), "```") then
                fenced = not fenced
                out = append(out, ln)
            else if fenced then
                out = append(out, ln)
            else
                out = append(out, studio_assistant._link_line(ln, re, cwd))
            end if
        end for
        return join(out, "\n")
    end function

    function _link_line(ln, re, cwd)
        ms = match_all(ln, re)
        if count(ms) = 0 then
            return ln
        end if
        res = ""
        at = 0
        for each m in ms
            res = res + mid(ln, at, m.start - at)
            p = m.groups[1]
            if starts_with(p, "~/") then
                p = default(env("HOME"), "") + mid(p, 1, len(p) - 1)
            end if
            full = studio_assistant._absolute(p, cwd)
            f{file} = full
            ok = false
            if full != "" and exists(f) then
                ok = not studio_docs._is_dir(full)
            end if
            if ok then
                target = full + ":" + m.groups[2]
                if not is_unknown(m.groups[3]) then
                    target = target + "-" + m.groups[3]
                end if
                res = res + studio_assistant.link(m.text, target)
            else
                res = res + m.text
            end if
            at = m.start + m.length
        end for
        return res + mid(ln, at, len(ln) - at)
    end function

    function _steps_md(steps)
        out = []
        for each st in steps
            out = append(out, studio_assistant._step_line(st))
        end for
        return join(out, "\n")
    end function

    ' A Markdown code span holding `t` as written: delimited by one backtick,
    ' or by two (with a space either side) when `t` holds one.
    function _code(t)
        if find(t, "`") = nothing then
            return "`" + t + "`"
        end if
        if find(t, "``") = nothing then
            return "`` " + t + " ``"
        end if
        return "`" + replace(t, "`", "'") + "`"
    end function

    ' What a tool result's text says about why it failed: a refusal by the
    ' CLI's permissions reads differently from a command that failed.
    function _refusal(text)
        low = lower(text)
        for each w in ["permission", "approv", "haven't granted", "not allowed", "denied"]
            if find(low, w) != nothing then
                return true
            end if
        end for
        return false
    end function

    function _text_of(c)
        if is_string(c) then
            return c
        end if
        out = ""
        if is_array(c) then
            for each x in c
                if is_record(x) then
                    out = out + default(x["text"], "")
                end if
            end for
        end if
        return out
    end function

    function _add_step(r, id, tool, detail)
        steps = r.steps
        steps[id] = { id: id, tool: tool, detail: detail, status: "running..." }
        r.steps = steps
        r.log = append(r.log, { k: "step", id: id })
        r.now = "running [" + tool + "]"
        if detail != "" then
            r.now = r.now + " " + detail
        end if
        return r
    end function

    function _end_step(r, id, status)
        steps = r.steps
        st = steps[id]
        if is_unknown(st) then
            return r
        end if
        st.status = status
        steps[id] = st
        r.steps = steps
        r.now = "thinking"
        return r
    end function

    function _add_text(r, t)
        r.log = append(r.log, { k: "text", t: t })
        r.now = "writing"
        return r
    end function

    ' What has been said and done so far, as the tab shows it.
    function _live_of(r)
        out = []
        run = []
        for each e in r.log
            if e.k = "text" then
                if count(run) > 0 then
                    out = append(out, studio_assistant._steps_md(run))
                    run = []
                end if
                out = append(out, trim(e.t))
            else
                run = append(run, r.steps[e.id])
            end if
        end for
        if count(run) > 0 then
            out = append(out, studio_assistant._steps_md(run))
        end if
        return join(out, "\n\n")
    end function

    ' The steps in the order they were taken.
    function _steps_list(r)
        out = []
        for each e in r.log
            if e.k = "step" then
                out = append(out, r.steps[e.id])
            end if
        end for
        return out
    end function

    function _claude_absorb(r, more)
        r.buf = r.buf + more
        changed = false
        while find(r.buf, "\n") != nothing
            at = find(r.buf, "\n")
            line = mid(r.buf, 0, at)
            r.buf = mid(r.buf, at + 1, len(r.buf) - at - 1)
            d = try_decode(line)
            if d.ok then
                if is_record(d.value) then
                    v = d.value
                    t = default(v["type"], "")
                    if t = "system" and default(v["subtype"], "") = "init" then
                        r.init = true
                        r.session = default(v["session_id"], r.session)
                        r.mode = default(v["permissionMode"], "")
                        r.now = "thinking"
                        changed = true
                        for each m in default(v["mcp_servers"], [])
                            if default(m["name"], "") = "studio" then
                                r.studio_tools = default(m["status"], "")
                            end if
                        end for
                    end if
                    ' What a command printed comes back as an assistant message
                    ' marked `local_command_run` -- and a /compact REPLAYS the
                    ' last one, measured: the /usage report before it. The
                    ' result carries the command's own output, so these are
                    ' skipped.
                    if t = "assistant" and not has(v, "local_command_run") then
                        for each c in default(default(v["message"], {})["content"], [])
                            if default(c["type"], "") = "text" then
                                r = studio_assistant._add_text(r, c.text)
                                changed = true
                            end if
                            if default(c["type"], "") = "tool_use" then
                                r.tools = append(r.tools, default(c["name"], "?"))
                                sid = default(c["id"], "t" + string(count(r.tools)))
                                r = studio_assistant._add_step(r, sid, default(c["name"], "?"), studio_assistant._detail_of(c["input"]))
                                r = studio_assistant._with_file(r, sid, studio_assistant._file_of(c["input"], r.cwd))
                                changed = true
                            end if
                        end for
                    end if
                    ' A tool's RESULT comes back in a "user" message, by id.
                    if t = "user" then
                        for each c in default(default(v["message"], {})["content"], [])
                            if is_record(c) then
                                if default(c["type"], "") = "tool_result" then
                                    status = "ran"
                                    if default(c["is_error"], false) then
                                        status = "failed: " + studio_assistant._one_line(studio_assistant._text_of(c["content"]))
                                        if studio_assistant._refusal(studio_assistant._text_of(c["content"])) then
                                            status = "REFUSED by " + studio_assistant.backend_label(r.kind) + "'s permissions"
                                        end if
                                    end if
                                    r = studio_assistant._end_step(r, default(c["tool_use_id"], ""), status)
                                    changed = true
                                end if
                            end if
                        end for
                    end if
                    ' /compact says what it did here, and its result is "".
                    if t = "system" and default(v["subtype"], "") = "compact_boundary" then
                        cm = default(v["compact_metadata"], {})
                        r["compacted"] = { before: default(cm["pre_tokens"], 0), after: default(cm["post_tokens"], 0) }
                    end if
                    ' /clear: a new conversation, whose id the result carries.
                    if t = "conversation_reset" then
                        r["cleared"] = true
                    end if
                    if t = "result" then
                        r.result = v
                        for each dn in default(v["permission_denials"], [])
                            r = studio_assistant._end_step(r, default(dn["tool_use_id"], ""), "REFUSED by " + studio_assistant.backend_label(r.kind) + "'s permissions")
                        end for
                    end if
                    ' Codex's events (`codex exec --json`).
                    if t = "thread.started" then
                        r.init = true
                        r.session = default(v["thread_id"], r.session)
                        r.now = "thinking"
                        changed = true
                    end if
                    if t = "item.started" or t = "item.completed" then
                        it = default(v["item"], {})
                        k = default(it["type"], "")
                        id = default(it["id"], "")
                        if k = "agent_message" and t = "item.completed" then
                            r = studio_assistant._add_text(r, default(it["text"], ""))
                            r.last_text = default(it["text"], "")
                            changed = true
                        end if
                        if k = "mcp_tool_call" then
                            if t = "item.started" then
                                nm = default(it["server"], "?") + "." + default(it["tool"], "?")
                                r.tools = append(r.tools, nm)
                                r = studio_assistant._add_step(r, id, nm, studio_assistant._detail_of(it["arguments"]))
                            else
                                status = "ran"
                                if default(it["status"], "") = "failed" then
                                    why = studio_assistant._one_line(default(default(it["error"], {})["message"], ""))
                                    status = "failed: " + why
                                    if studio_assistant._refusal(why) then
                                        status = "REFUSED by Codex's approvals: " + why
                                    end if
                                end if
                                r = studio_assistant._end_step(r, id, status)
                            end if
                            changed = true
                        end if
                        ' A file Codex wrote: one step per file, a link to it.
                        if k = "file_change" then
                            i = 0
                            for each ch in default(it["changes"], [])
                                i = i + 1
                                fid = id + "-" + string(i)
                                f = studio_assistant._absolute(default(ch["path"], ""), r.cwd)
                                if is_unknown(r.steps[fid]) then
                                    r = studio_assistant._add_step(r, fid, default(ch["kind"], "edit"), studio_assistant._one_line(f))
                                    r = studio_assistant._with_file(r, fid, f)
                                end if
                                if t = "item.completed" then
                                    status = "ran"
                                    if default(it["status"], "") = "failed" then
                                        status = "failed"
                                    end if
                                    r = studio_assistant._end_step(r, fid, status)
                                end if
                            end for
                            changed = true
                        end if
                        if k = "command_execution" then
                            if t = "item.started" then
                                r.tools = append(r.tools, "shell")
                                r = studio_assistant._add_step(r, id, "shell", studio_assistant._one_line(default(it["command"], "?")))
                            else
                                st = default(it["status"], "")
                                code = it["exit_code"]
                                status = "ran"
                                if not is_unknown(code) and code != nothing then
                                    status = "ran, exit " + string(code)
                                end if
                                if st = "declined" then
                                    status = "REFUSED by Codex's approvals"
                                end if
                                if st = "failed" and is_unknown(code) then
                                    status = "failed"
                                end if
                                r = studio_assistant._end_step(r, id, status)
                            end if
                            changed = true
                        end if
                    end if
                    if t = "turn.completed" then
                        r.result = { result: r.last_text, is_error: false, session_id: r.session }
                    end if
                    if t = "turn.failed" or t = "error" then
                        why = default(default(v["error"], {})["message"], default(v["message"], "Codex failed"))
                        r.result = { result: why, is_error: true, session_id: r.session }
                    end if
                end if
            end if
        end while
        if changed then
            r.live = studio_assistant._live_of(r)
        end if
        return { r: r, changed: changed }
    end function

    ' A finished CLI request, as the message filed for it: the reply, and the
    ' steps it took with how each ended.
    function _claude_reply(r)
        msg = { role: "assistant", text: "", request: r.id, cwd: r.cwd, backend: r.kind,
                session: r.session, tools: r.tools, steps: studio_assistant._steps_list(r), denied: [] }
        if r.result = nothing then
            why = trim(r.err)
            if why = "" then
                why = studio_assistant.backend_label(r.kind) + " ended without an answer"
            end if
            msg.role = "error"
            msg.text = why
            return msg
        end if
        msg.text = default(r.result["result"], "")
        if msg.text = "" and has(r, "compacted") then
            msg.text = "*Compacted: " + string(r.compacted.before) + " tokens of conversation summarised to " + string(r.compacted.after) + ".*"
        end if
        if msg.text = "" and has(r, "cleared") then
            msg.text = "*Cleared: Claude Code starts a new conversation from here. The earlier one is kept by Claude Code, and above in this tab.*"
        end if
        if default(r.result["is_error"], false) then
            msg.role = "error"
            said = msg.text
            msg.text = studio_assistant.signin_note(r.kind, msg.text)
            if msg.text != said then
                msg["signin"] = r.kind
            end if
        end if
        msg.session = default(r.result["session_id"], r.session)
        for each dn in default(r.result["permission_denials"], [])
            msg.denied = append(msg.denied, default(dn["tool_name"], "?"))
        end for
        return msg
    end function

    ' STOP: this workspace's requests, and no other's -- each child is asked
    ' to end (SIGTERM, then SIGKILL after a second), and its conversation
    ' says it was stopped when `tick` files it. Answers { app, stopped }.
    function stop_requests(app, ws_id)
        s = studio_assistant.state(app)
        out = []
        n = 0
        for each r in s.requests
            if r.ws_id = ws_id and not default(r["stopped"], false) then
                st = process.stop(r.handle, { force_after: 1 })
                r["stopped"] = true
                n = n + 1
            end if
            out = append(out, r)
        end for
        s.requests = out
        app = studio_assistant._put(app, s)
        return { app: app, stopped: n }
    end function

    ' THE ACCESS WAS LOWERED (PRN-21: narrowing takes effect before the next
    ' covered action): a CLI run cannot be narrowed once started, so one
    ' given more than `level` is stopped, and says why when it is filed.
    function stop_above(app, ws_id, level)
        s = studio_assistant.state(app)
        out = []
        n = 0
        for each r in s.requests
            if r.ws_id = ws_id and not default(r["stopped"], false) then
                if studio_assistant.access_rank(default(r["access"], "run")) > studio_assistant.access_rank(level) then
                    st = process.stop(r.handle, { force_after: 1 })
                    r["stopped"] = true
                    r["narrowed"] = level
                    n = n + 1
                end if
            end if
            out = append(out, r)
        end for
        s.requests = out
        app = studio_assistant._put(app, s)
        return { app: app, stopped: n }
    end function

    ' A limit in seconds, in words: "30 minutes", "90 seconds".
    function _mins(secs)
        if secs >= 60 and secs - floor(secs / 60) * 60 = 0 then
            if secs = 60 then
                return "1 minute"
            end if
            return string(secs / 60) + " minutes"
        end if
        if secs = 1 then
            return "1 second"
        end if
        return string(secs) + " seconds"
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
            return { app: app, done: [], streamed: false }
        end if
        still = []
        finished = []
        streamed = false
        for each r in s.requests
            ' THE HOST'S OWN TIME LIMIT (the guide's PRN-23): one run of an
            ' agent with a loop of its own takes as many steps as it likes,
            ' so Studio bounds it by the clock, stopping it as Stop does.
            lim = default(r["limit"], 0)
            if lim > 0 and not default(r["stopped"], false) then
                if monotonic() - default(r["began"], monotonic()) >= lim then
                    st = process.stop(r.handle, { force_after: 1 })
                    r["stopped"] = true
                    r["limited"] = true
                end if
            end if
            c = process.read(r.handle)
            r.out = r.out + c.stdout
            r.err = r.err + c.stderr
            ' When it last SAID anything: the clock line's "nothing new for".
            if c.stdout != "" or c.stderr != "" then
                r.heard = monotonic()
            end if
            if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                ab = studio_assistant._claude_absorb(r, c.stdout)
                r = ab.r
                if ab.changed then
                    streamed = true
                end if
            end if
            p = process.poll(r.handle)
            if p.running then
                still = append(still, r)
            else
                c = process.read(r.handle)
                r.out = r.out + c.stdout
                r.err = r.err + c.stderr
                if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                    r = studio_assistant._claude_absorb(r, c.stdout + "\n").r
                end if
                process.release(r.handle)
                finished = append(finished, r)
            end if
        end for
        s.requests = still
        app = studio_assistant._put(app, s)
        done = []
        for each r in finished
            cv = studio_assistant.conversation(app, r.ws_id)
            app = cv.app
            conv = cv.conv
            if default(r["stopped"], false) then
                sm = { role: "stopped", text: "stopped", request: r.id, cwd: r.cwd }
                if default(r["limited"], false) or default(r["narrowed"], "") != "" then
                    ' What happened to the work in flight: the steps it took,
                    ' those still running marked interrupted, and what it had
                    ' said so far.
                    steps = []
                    if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                        for each st in studio_assistant._steps_list(r)
                            if starts_with(default(st["status"], ""), "running") then
                                st.status = "interrupted"
                            end if
                            steps = append(steps, st)
                        end for
                    end if
                    if default(r["limited"], false) then
                        sm["limited"] = true
                        sm["limit"] = r.limit
                    else
                        sm["narrowed"] = r.narrowed
                    end if
                    sm["steps"] = steps
                    said = []
                    for each e in default(r["log"], [])
                        if e.k = "text" then
                            said = append(said, trim(e.t))
                        end if
                    end for
                    sm["said"] = join(said, "\n\n")
                    sm["backend"] = default(r["kind"], "")
                end if
                conv = studio_assistant._append(conv, sm)
                if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                    cli = studio_assistant.session_of(conv, r.kind)
                    if r.fresh and not r.init then
                        cli.session = ""
                    else
                        cli.session = default(r["session"], cli.session)
                    end if
                    conv = studio_assistant._set_session(conv, r.kind, cli)
                end if
            else
            if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                msg = studio_assistant._claude_reply(r)
                conv = studio_assistant._append(conv, msg)
                cli = studio_assistant.session_of(conv, r.kind)
                if r.fresh and not r.init then
                    ' The session was never made (the CLI stopped first): the
                    ' next request starts one rather than resuming nothing.
                    cli.session = ""
                else
                    cli.session = msg.session
                end if
                if default(r["mode"], "") != "" then
                    cli["mode"] = r.mode
                end if
                ' `/model <name>` that Claude Code accepted: kept, and passed
                ' from now on.
                want = default(r["model_to"], "")
                if want != "" and msg.role = "assistant" and find(msg.text, "Set model to") != nothing then
                    if want = "-" then
                        cli["model"] = ""
                    else
                        cli["model"] = want
                    end if
                end if
                conv = studio_assistant._set_session(conv, r.kind, cli)
            else
                reply = studio_assistant._reply_of(r)
                conv = studio_assistant._append(conv, { role: reply.role, text: reply.text,
                                                        request: r.id, cwd: r.cwd })
            end if
            end if
            app = studio_assistant._store(app, conv)
            done = append(done, { id: r.id, ws_id: r.ws_id })
        end for
        return { app: app, done: done, streamed: streamed }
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
        ' The folder the last message was sent from: where a reply's
        ' `file:line` references are looked for.
        here = ""
        for each m in conv.messages
            i = i + 1
            if m.role = "user" and default(m["cwd"], "") != "" then
                here = m.cwd
            end if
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
                if default(m["cwd"], "") != "" then
                    head = "**You** -- in " + studio_assistant.link(studio_assistant._leaf(m.cwd), m.cwd)
                end if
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
                head = "**Assistant**"
                if contains(studio_assistant.cli_backends(), default(m["backend"], "")) then
                    head = "**" + studio_assistant.backend_label(m.backend) + "**"
                end if
                out = append(out, head)
                if is_array(m["steps"]) then
                    if count(m.steps) > 0 then
                        out = append(out, studio_assistant._steps_md(m.steps))
                    end if
                else
                    if count(default(m["tools"], [])) > 0 then
                        out = append(out, "*used: " + join(m.tools, ", ") + "*")
                    end if
                end if
                out = append(out, studio_assistant.line_links(m.text, here))
                if count(default(m["denied"], [])) > 0 then
                    out = append(out, "*not allowed by Claude Code's own permissions (nobody was there to approve): " + join(m.denied, ", ") + "*")
                end if
            end if
            if m.role = "error" then
                out = append(out, "**Studio** -- no reply: " + m.text)
            end if
            if m.role = "stopped" then
                if default(m["limited"], false) or default(m["narrowed"], "") != "" then
                    if default(m["limited"], false) then
                        out = append(out, "**Studio** -- stopped at this workspace's time limit for a run (" + studio_assistant._mins(m.limit) + "). Files it changed before then are not undone; Assistant > Time Limit for a Run… sets the limit.")
                    else
                        out = append(out, "**Studio** -- stopped: this workspace's AI access was lowered to " + studio_assistant.access_label(m.narrowed) + " while it ran, and a run cannot be narrowed once started. Files it changed before then are not undone.")
                    end if
                    if count(default(m["steps"], [])) > 0 then
                        out = append(out, studio_assistant._steps_md(m.steps))
                    end if
                    if default(m["said"], "") != "" then
                        out = append(out, "*what it had said so far:*")
                        out = append(out, studio_assistant.line_links(m.said, here))
                    end if
                else
                    out = append(out, "*stopped -- no reply*")
                end if
            end if
        end for
        for each r in waiting
            if default(r["stopped"], false) then
                out = append(out, "*stopping...*")
                continue
            end if
            if contains(studio_assistant.cli_backends(), default(r["kind"], "")) then
                out = append(out, "**" + studio_assistant.backend_label(r.kind) + "** *-- answering...*")
                if trim(default(r["live"], "")) != "" then
                    out = append(out, studio_assistant.line_links(trim(r.live), default(r["cwd"], "")))
                end if
            else
                out = append(out, "*waiting for the reply to " + r.id + "...*")
            end if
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
