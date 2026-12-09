' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' The MCP bridge, end to end: a real Studio window (offscreen, mode
' `bridgedemo`, in its ordinary event loop) and real `./studio bridge`
' clients, started through the launcher and spoken to in raw JSON-RPC.
'
' Two clients bound to two workspaces while the visible workspace is
' switched under them; a client naming its workspace; one naming none that
' exists; a tool that is not read-only; the setting turned off under a
' client; and a client started with Studio closed, answered at once and
' without a window.
'
' args: home alpha beta. Output is path-free.

function wait_file(p, secs)
  f{file} = p
  deadline = monotonic() + secs
  while not exists(f)
    if monotonic() > deadline then
      return false
    end if
    sleep(0.05)
  end while
  return true
end function

' Do something to the window through its control folder, and wait for it.
function control(home, req, body, ack)
  f{file} = home + "/control/" + req
  write(f, body)
  ok = wait_file(home + "/control/" + ack, 20)
  if ok then
    a{file} = home + "/control/" + ack
    delete(a)
  end if
  return ok
end function

' The same, answering what the window wrote in its acknowledgement ("" if
' it never came).
function control_read(home, req, body, ack)
  f{file} = home + "/control/" + req
  write(f, body)
  if not wait_file(home + "/control/" + ack, 20) then
    return ""
  end if
  a{file} = home + "/control/" + ack
  t = read(a)
  delete(a)
  return t
end function

' A client started the way the Assistant starts its own: the window's key
' in its environment.
function keyed_client(home, ws, key)
  e = {}
  e[studio_bridge.bridge_key_var()] = key
  h = process.start({ command: "./studio", args: ["bridge", home, "--workspace", ws], stdin: "pipe", env: e })
  return { h: h, buf: "" }
end function

function client(home, ws)
  a = ["bridge", home]
  if ws != "" then
    a = append(a, "--workspace")
    a = append(a, ws)
  end if
  h = process.start({ command: "./studio", args: a, stdin: "pipe" })
  return { h: h, buf: "" }
end function

' One request sent, its reply not waited for (`rpc` with no method waits).
function send_only(c, id, method, params)
  req = { jsonrpc: "2.0", id: id, method: method }
  if params != nothing then
    req["params"] = params
  end if
  n = c.h.write(json_encode(req) + "\n")
  return c
end function

' The window's question answered (once | always | no | close), and what it
' asked, paths reduced.
function asked(home, answer, beta)
  f{file} = home + "/control/ai-ask"
  write(f, answer)
  if not wait_file(home + "/control/ai-ask-done", 20) then
    return ""
  end if
  a{file} = home + "/control/ai-ask-done"
  t = read(a)
  delete(a)
  return replace(replace(t, beta, "<beta>"), home, "<home>")
end function

' One request, and its reply: { c, reply } -- the reply decoded, or a
' record saying it never came.
function rpc(c, id, method, params)
  if method != "" then
    c = send_only(c, id, method, params)
  end if
  deadline = monotonic() + 20
  while monotonic() < deadline
    r = process.read(c.h)
    c.buf = c.buf + r.stdout
    while find(c.buf, "\n") != nothing
      at = find(c.buf, "\n")
      line = mid(c.buf, 0, at)
      c.buf = mid(c.buf, at + 1, len(c.buf) - at - 1)
      d = try_decode(line)
      if d.ok then
        if default(d.value["id"], nothing) = id then
          return { c: c, reply: d.value }
        end if
      end if
    end while
    sleep(0.02)
  end while
  return { c: c, reply: { timeout: true } }
end function

function init(c, id)
  r = rpc(c, id, "initialize", { protocolVersion: "2025-06-18", capabilities: {}, clientInfo: { name: "bridge-tier", version: "1" } })
  n = r.c.h.write(json_encode({ jsonrpc: "2.0", method: "notifications/initialized" }) + "\n")
  return r
end function

function said(r, home)
  rep = r.reply
  if has(rep, "error") then
    return "error: " + replace(replace(rep.error.message, studio_bridge.socket_path(home), "<socket>"), home, "<home>")
  end if
  if has(rep, "timeout") then
    return "NO REPLY"
  end if
  res = rep.result
  if has(res, "instructions") then
    return "initialized: " + res.instructions
  end if
  if has(res, "tools") then
    names = []
    for each t in res.tools
      names = append(names, t.name)
    end for
    return string(count(names)) + " tools: " + join(names, ", ")
  end if
  if has(res, "content") then
    t = res.content[0].text
    if res.isError then
      return "refused: " + t
    end if
    return t
  end if
  return json_encode(res)
end function

' Which workspace a client's calls are about, and its active file -- asked
' through the tools, as a client asks.
function where(c, id, home)
  r = rpc(c, id, "tools/call", { name: "workspace", arguments: {} })
  c = r.c
  if has(r.reply, "error") or has(r.reply, "timeout") then
    return { c: c, text: said(r, home) }
  end if
  w = try_decode(r.reply.result.content[0].text).value
  r2 = rpc(c, id + 1, "tools/call", { name: "active_file", arguments: {} })
  c = r2.c
  af = try_decode(r2.reply.result.content[0].text).value
  return { c: c, text: w.workspace + " (on screen: " + string(w.on_screen) + "), active file " + af.name }
end function

function leaf_of(p)
  parts = split(p, "/")
  return parts[count(parts) - 1]
end function

program main(args)
  load studio_bridge
  home = args[0]
  alpha = args[1]
  beta = args[2]
  gb = env("GBASIC")

  sock = studio_bridge.socket_path(home)
  ' A socket left by an earlier run that was killed (a long home's lives
  ' outside the home): the window replaces one, but a test must not take it
  ' for the window being ready -- the window says when it is.
  old{file} = sock
  if exists(old) then
    delete(old)
  end if
  studio = process.start({ command: gb, args: ["--line-buffered", "app/studio.bas", "bridgedemo", home, alpha, beta],
                           env: { QT_QPA_PLATFORM: "offscreen" } })
  print "-- the window is open, A in front, and taking connections: " + string(wait_file(home + "/control/ready", 60) and wait_file(sock, 5))

  print "-- client 1 connects while A is in front"
  c1 = client(home, "")
  r = init(c1, 1)
  c1 = r.c
  print "  " + said(r, home)
  r = rpc(c1, 2, "tools/list", nothing)
  c1 = r.c
  print "  " + said(r, home)

  print "-- the window switches to B, and client 2 connects"
  print "  switched: " + string(control(home, "switch", "B", "switched-B"))
  c2 = client(home, "")
  r = init(c2, 1)
  c2 = r.c
  print "  " + said(r, home)

  print "-- each answers about its own workspace, while the window switches under them"
  i = 10
  for each front in ["B", "A", "B"]
    if front != "B" or i > 10 then
      ok = control(home, "switch", front, "switched-" + front)
    end if
    w = where(c1, i, home)
    c1 = w.c
    print "  " + front + " in front -- client 1: " + w.text
    w = where(c2, i, home)
    c2 = w.c
    print "  " + front + " in front -- client 2: " + w.text
    i = i + 10
  end for

  print "-- a client naming its workspace: A, with B in front"
  c3 = client(home, "A")
  r = init(c3, 1)
  c3 = r.c
  print "  " + said(r, home)
  w = where(c3, 2, home)
  c3 = w.c
  print "  " + w.text

  print "-- a client naming a workspace there is not"
  c4 = client(home, "Nope")
  r = init(c4, 1)
  c4 = r.c
  print "  " + said(r, home)

  print "-- a tool that is not read-only"
  r = rpc(c1, 90, "tools/call", { name: "execute_section", arguments: {} })
  c1 = r.c
  print "  " + said(r, home)

  print "-- a client adds to ITS workspace: the person is ASKED, unless they turned it on"
  c3 = send_only(c3, 58, "tools/call", { name: "add_folder", arguments: { path: beta } })
  print "  asked: " + asked(home, "no", beta)
  r = rpc(c3, 58, "", nothing)
  c3 = r.c
  print "  Don't Allow: " + said(r, home)
  c3 = send_only(c3, 59, "tools/call", { name: "add_folder", arguments: { path: beta } })
  print "  asked again, and the window closed: " + string(asked(home, "close", beta) != "")
  r = rpc(c3, 59, "", nothing)
  c3 = r.c
  print "  closed: " + said(r, home)
  c3 = send_only(c3, 61, "tools/call", { name: "add_folder", arguments: { path: beta } })
  print "  asked: " + string(asked(home, "once", beta) != "")
  r = rpc(c3, 61, "", nothing)
  c3 = r.c
  print "  Allow -- add_folder beta into A, with B in front: " + replace(said(r, home), beta, "<beta>")
  c3 = send_only(c3, 62, "tools/call", { name: "new_project", arguments: { name: "Gamma", location: home + "/made" } })
  print "  asked: " + asked(home, "always", beta)
  r = rpc(c3, 62, "", nothing)
  c3 = r.c
  made = try_decode(r.reply.result.content[0].text)
  print "  Always Allow -- new_project Gamma: " + string(made.ok) + ", into " + made.value.workspace + ", " + made.value.files
  r = rpc(c3, 63, "tools/call", { name: "new_project", arguments: { name: "" } })
  c3 = r.c
  print "  new_project with no name: " + said(r, home)
  print "-- a workflow, through the bridge (its change already allowed) --"
  r = rpc(c3, 65, "tools/call", { name: "propose_workflow", arguments: { title: "Guess the Animal", objective: "A game that learns." } })
  c3 = r.c
  print "  propose_workflow: " + said(r, home)
  r = rpc(c3, 66, "tools/call", { name: "workflow_gate", arguments: { summary: "too soon" } })
  c3 = r.c
  print "  workflow_gate too soon: " + said(r, home)
  for each rec in [{ kind: "problem", text: "people want a game that learns" }, { kind: "objective", text: "a console game" }]
    r = rpc(c3, 67, "tools/call", { name: "workflow_record", arguments: rec })
    c3 = r.c
  end for
  r = rpc(c3, 68, "tools/call", { name: "workflow_gate", arguments: { summary: "ready" } })
  c3 = r.c
  print "  workflow_gate: " + said(r, home)
  r = rpc(c3, 69, "tools/call", { name: "workflow", arguments: {} })
  c3 = r.c
  print "  workflow says it waits: " + string(find(r.reply.result.content[0].text, "waiting for your decision") != nothing)
  r = rpc(c3, 64, "tools/call", { name: "workspace", arguments: {} })
  c3 = r.c
  w = try_decode(r.reply.result.content[0].text).value
  names = []
  for each f in w.folders
    names = append(names, f.name)
  end for
  print "  A now holds: " + join(names, ", ") + " (on screen: " + string(w.on_screen) + ")"
  w = where(c2, 65, home)
  c2 = w.c
  print "  and B, still in front, is untouched -- client 2: " + w.text

  print "-- show_code: a place in a file shown to the person"
  r = rpc(c3, 70, "tools/call", { name: "show_code", arguments: { path: alpha + "/a.bas", line: 1 } })
  c3 = r.c
  print "  client 3 (A, behind B): " + said(r, home)
  r = rpc(c2, 71, "tools/call", { name: "show_code", arguments: { path: beta + "/b.bas", line: 1 } })
  c2 = r.c
  print "  client 2 (B, in front): " + said(r, home)
  r = rpc(c2, 72, "tools/call", { name: "show_code", arguments: { path: beta + "/b.bas", line: 30 } })
  c2 = r.c
  print "  a line past the end: " + said(r, home)
  w = where(c2, 73, home)
  c2 = w.c
  print "  client 2's workspace: " + w.text

  print "-- Settings > Connected AI Sessions…: every session let in, and one dropped"
  for each l in split(control_read(home, "ai-sessions", "", "ai-sessions-done"), "\n")
    print "  " + l
  end for
  for each l in split(control_read(home, "ai-drop", "2", "ai-drop-done"), "\n")
    print "  after: " + l
  end for
  r = rpc(c3, 80, "tools/call", { name: "workspace", arguments: {} })
  c3 = r.c
  print "  client 3, dropped: " + said(r, home)
  w = where(c2, 81, home)
  c2 = w.c
  print "  client 2, kept: " + w.text

  print "-- Let AI Sessions Connect turned off under client 1 and the Assistant's own bridge"
  kf{file} = home + "/control/key"
  c6 = keyed_client(home, "A", read(kf))
  r = init(c6, 1)
  c6 = r.c
  print "  the Assistant's own, before: " + said(r, home)
  print "  turned off: " + string(control(home, "ai-off", "", "ai-off-done"))
  r = rpc(c1, 91, "tools/call", { name: "workspace", arguments: {} })
  c1 = r.c
  print "  client 1: " + said(r, home)
  w = where(c6, 92, home)
  c6 = w.c
  print "  the Assistant's own, still answered: " + w.text
  sf{file} = sock
  print "  the socket stays while it is connected: " + string(exists(sf))
  c7 = client(home, "A")
  r = init(c7, 1)
  c7 = r.c
  print "  another client, while off: " + said(r, home)
  c7 = keyed_client(home, "A", "not-the-key")
  r = init(c7, 1)
  c7 = r.c
  print "  one with a wrong key: " + said(r, home)

  print "-- Studio closed, and a client started"
  q{file} = home + "/control/quit"
  write(q, "")
  st = process.wait(studio, 30)
  print "  the window's process ended: " + string(not st.running)
  started = monotonic()
  c5 = client(home, "")
  r = init(c5, 1)
  c5 = r.c
  print "  " + said(r, home)
  print "  answered at once (under 5 s): " + string(monotonic() - started < 5)
  x = c5.h.close_stdin()
  st = process.wait(c5.h, 10)
  print "  and the bridge ended with its input, having started nothing: " + string(not st.running)

  for each c in [c1, c2, c3, c4, c6, c7]
    x = c.h.close_stdin()
    st = process.wait(c.h, 10)
  end for
end program
