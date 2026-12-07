' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' THE LIVE TEST of the Assistant on Claude Code -- NOT in the suite: it uses
' the person's own Claude Code sign-in, and a model's words are not a golden.
' A real Studio window (mode `bridgedemo ... claude`) with workspaces A and
' B in different folders, Let AI Sessions Connect on; each is asked to
' report its workspace through a Studio tool, the window switching to B
' while A's request runs; then Studio is closed and launched again, and A is
' asked a follow-up that needs the earlier exchange.
'
'   GBASIC=... tests/drivers/live_assistant.bas <home> <alpha> <beta>

function wait_file(p, secs)
  f{file} = p
  deadline = monotonic() + secs
  while not exists(f)
    if monotonic() > deadline then
      return false
    end if
    sleep(0.1)
  end while
  return true
end function

function take(p)
  f{file} = p
  t = read(f)
  delete(f)
  return t
end function

function window(home, alpha, beta, backend)
  o{file} = home + "/control/ready"
  if exists(o) then
    delete(o)
  end if
  h = process.start({ command: env("GBASIC"), args: ["--line-buffered", "app/studio.bas", "bridgedemo", home, alpha, beta, backend],
                      env: { QT_QPA_PLATFORM: "offscreen" } })
  print "  the window is ready: " + string(wait_file(home + "/control/ready", 60))
  return h
end function

function send_msg(home, ws, msg)
  f{file} = home + "/control/send"
  write(f, ws + chr(9) + msg)
  ok = wait_file(home + "/control/sent-" + ws, 30)
  print "  sent in " + ws + ": " + take(home + "/control/sent-" + ws)
  return ok
end function

function conv_of(home, ws_id)
  f{file} = home + "/assistant/" + studio_model.path_key(ws_id) + ".json"
  if not exists(f) then
    return nothing
  end if
  return try_decode(read(f)).value
end function

function replies(home, ws_id)
  c = conv_of(home, ws_id)
  if c = nothing then
    return 0
  end if
  n = 0
  for each m in c.messages
    if m.role != "user" then
      n = n + 1
    end if
  end for
  return n
end function

function wait_replies(home, ws_id, n, secs)
  deadline = monotonic() + secs
  while replies(home, ws_id) < n
    if monotonic() > deadline then
      return false
    end if
    sleep(0.5)
  end while
  return true
end function

function show(home, ws_id)
  c = conv_of(home, ws_id)
  ss = default(c["sessions"], {})
  for each b in ["claude-code", "codex"]
    x = default(ss[b], { session: "(none)", cwd: "" })
    print "  " + ws_id + " -- " + b + " session " + x.session + " in " + x.cwd
  end for
  for each m in c.messages
    line = "    [" + m.role + " " + default(m["backend"], "") + "] " + replace(m.text, chr(10), " / ")
    if count(default(m["tools"], [])) > 0 then
      line = line + "   {tools: " + join(m.tools, ", ") + "}"
    end if
    if count(default(m["denied"], [])) > 0 then
      line = line + "   {denied: " + join(m.denied, ", ") + "}"
    end if
    print line
  end for
end function

function switch_backend(home, b)
  f{file} = home + "/control/backend"
  write(f, b)
  ok = wait_file(home + "/control/backend-done", 20)
  print "  backend: " + take(home + "/control/backend-done")
  return ok
end function

' THE CODEX FLOW (args[3] = "codex"): Claude Code in A first, then Codex in
' A and B with the window switching, a relaunch and a Codex follow-up that
' must resume its thread and call the Studio tool, then Claude Code again in
' A, which must resume ITS session.
function codex_flow(home, alpha, beta)
  ask = "Call the studio server's workspace tool, then answer in one short line: the name of the Studio workspace you are bound to, and its folder."
  print "-- Studio, first launch, Claude Code"
  w = window(home, alpha, beta, "claude")
  ok = send_msg(home, "A", "Remember the word heron. Reply with only: noted.")
  print "  A answered: " + string(wait_replies(home, "ws-1", 1, 240))
  print "-- Codex, in A and then B (the window switches to B while A runs)"
  ok = switch_backend(home, "codex")
  ok = send_msg(home, "A", ask)
  ok = send_msg(home, "B", ask)
  print "  A answered: " + string(wait_replies(home, "ws-1", 2, 300)) + ", B answered: " + string(wait_replies(home, "ws-2", 1, 300))
  show(home, "ws-1")
  show(home, "ws-2")
  q{file} = home + "/control/quit"
  write(q, "")
  st = process.wait(w, 30)
  print "  closed: " + string(not st.running)
  print "-- Studio, launched again on Codex; a follow-up in A"
  w = window(home, alpha, beta, "codex")
  ok = send_msg(home, "A", "What exactly did I ask you in my previous message, in a few words? Then call the workspace tool again and say which workspace you are bound to.")
  print "  A answered: " + string(wait_replies(home, "ws-1", 3, 300))
  print "-- back to Claude Code in A"
  ok = switch_backend(home, "claude")
  ok = send_msg(home, "A", "What word did I ask you to remember? Reply with only the word.")
  print "  A answered: " + string(wait_replies(home, "ws-1", 4, 240))
  show(home, "ws-1")
  write(q, "")
  st = process.wait(w, 30)
  print "  closed: " + string(not st.running)
  return nothing
end function

program main(args)
  load studio_model
  home = args[0]
  alpha = args[1]
  beta = args[2]
  if count(args) > 3 then
    if args[3] = "codex" then
      z = codex_flow(home, alpha, beta)
      return
    end if
  end if
  ask = "Call the studio server's workspace tool, then answer in one short line: the name of the Studio workspace you are bound to, and its folder."

  print "-- Studio, first launch"
  w = window(home, alpha, beta, "claude")
  print "-- A asks; the window switches to B while A's request runs, and B asks"
  ok = send_msg(home, "A", ask)
  ok = send_msg(home, "B", ask)
  print "  A answered: " + string(wait_replies(home, "ws-1", 1, 240)) + ", B answered: " + string(wait_replies(home, "ws-2", 1, 240))
  show(home, "ws-1")
  show(home, "ws-2")
  q{file} = home + "/control/quit"
  write(q, "")
  st = process.wait(w, 30)
  print "  closed: " + string(not st.running)

  print "-- Studio, launched again; a follow-up in A"
  w = window(home, alpha, beta, "claude")
  ok = send_msg(home, "A", "What exactly did I ask you in my previous message, in a few words? Then call the workspace tool again and say which workspace you are bound to.")
  print "  A answered: " + string(wait_replies(home, "ws-1", 2, 240))
  show(home, "ws-1")
  write(q, "")
  st = process.wait(w, 30)
  print "  closed: " + string(not st.running)
end program
