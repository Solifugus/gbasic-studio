' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_bridge -- what `./studio bridge` and the open window agree on.
' Toolkit-free, and light on purpose: the bridge is started by an AI client
' (Claude Code) for every session, so it loads nothing it does not use.
'
' THE SHAPE. The window, when Settings > Let AI Sessions Connect is on,
' listens on a Unix socket in Studio's home, private to the user (0600).
' `./studio bridge` connects to it and passes MCP's newline-delimited JSON-RPC
' through in both directions; the WINDOW speaks the protocol. Before the
' first request the bridge sends one HELLO line, naming the workspace the
' session asked for ("" for the one in front); the window binds the session
' to that workspace for as long as it lasts, so switching the visible
' workspace leaves a session's target alone.
'
' With nothing listening, the bridge answers every request itself with a
' sentence saying so -- it never starts a window.
library studio_bridge

    ' In the home when it fits; a Unix socket path is at most 107 bytes
    ' (measured: net.listen refuses a longer one by name). A longer home's
    ' socket is in the user's runtime directory (XDG_RUNTIME_DIR, private to
    ' them), named by a hash of the home, so the bridge and the window still
    ' find the same one from the same home.
    function socket_path(home)
        p = home + "/studio.sock"
        if byte_count(p) <= 100 then
            return p
        end if
        dir = default(env("XDG_RUNTIME_DIR"), "")
        if dir = "" then
            dir = "/tmp"
        end if
        return dir + "/gbasic-studio-" + string(studio_bridge._hash(home)) + ".sock"
    end function

    function _hash(text)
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

    ' `key`: the window's own key (`bridge_key_var()`), carried by a bridge
    ' Studio's Assistant started, so the window knows it is its own; "" for
    ' any other client.
    function hello_line(workspace, key)
        b = { workspace: workspace }
        if key != "" then
            b["key"] = key
        end if
        h = {}
        h["studio_bridge"] = b
        return json_encode(h)
    end function

    ' The environment variable the Assistant's bridge gets the key in: in
    ' the environment, not on a command line anybody's `ps` can read.
    function bridge_key_var()
        return "GBASIC_STUDIO_BRIDGE_KEY"
    end function

    ' { hello, workspace, key } -- `hello` false for a line that is not one.
    function hello_of(line)
        d = try_decode(line)
        if not d.ok then
            return { hello: false, workspace: "", key: "" }
        end if
        if not is_record(d.value) then
            return { hello: false, workspace: "", key: "" }
        end if
        h = d.value["studio_bridge"]
        if is_unknown(h) or not is_record(h) then
            return { hello: false, workspace: "", key: "" }
        end if
        k = default(h["key"], "")
        if not is_string(k) then
            k = ""
        end if
        return { hello: true, workspace: default(h["workspace"], ""), key: k }
    end function

    ' Who is talking, from the MCP `initialize` request: its clientInfo's
    ' name and version ("claude-code 2.1.0"), or "" for any other line.
    function client_of(line)
        d = try_decode(line)
        if not d.ok or not is_record(d.value) then
            return ""
        end if
        if default(d.value["method"], "") != "initialize" then
            return ""
        end if
        p = d.value["params"]
        if is_unknown(p) or not is_record(p) then
            return ""
        end if
        c = p["clientInfo"]
        if is_unknown(c) or not is_record(c) then
            return ""
        end if
        n = default(c["name"], "")
        v = default(c["version"], "")
        if not is_string(n) then
            return ""
        end if
        if is_string(v) and v != "" then
            return trim(n + " " + v)
        end if
        return n
    end function

    ' A request's id, or `unknown` for a notification (which gets no reply)
    ' and for a line that is not JSON-RPC.
    function request_id(line)
        d = try_decode(line)
        if not d.ok then
            return unknown
        end if
        if not is_record(d.value) then
            return unknown
        end if
        if not has(d.value, "id") then
            return unknown
        end if
        return d.value.id
    end function

    ' A JSON-RPC error carrying a sentence for the person reading it.
    function error_reply(id, message)
        e = {}
        e["code"] = -32000
        e["message"] = message
        r = {}
        r["jsonrpc"] = "2.0"
        r["id"] = id
        r["error"] = e
        return json_encode(r)
    end function

    function not_running(sock)
        return "gBASIC Studio is not taking AI connections: nothing is listening at " + sock + ". Open Studio and turn on Settings > Let AI Sessions Connect, then reconnect this server (in Claude Code: /mcp)."
    end function

    function closed_by_studio()
        return "gBASIC Studio closed this connection: Studio was closed, Let AI Sessions Connect was turned off, or the person disconnected this session (Settings > Connected AI Sessions…). Reconnect this server once Studio is taking connections again (in Claude Code: /mcp)."
    end function

    function no_workspace(name)
        return "gBASIC Studio has no workspace called " + name + ". Start the bridge with --workspace and the name shown in Studio's workspace list, or without it for the workspace in front."
    end function

end library
