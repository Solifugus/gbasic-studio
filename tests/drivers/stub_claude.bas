' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' A stand-in for `claude -p --output-format stream-json` (via the
' `stub_claude` wrapper, GBASIC_STUDIO_CLAUDE). It keeps each session's turns
' in GBASIC_STUDIO_STUB_GATE, refuses to resume a session it never made (as
' the CLI does) and to start one twice, reports the workspace its
' --mcp-config binds the bridge to and the WHERE.txt of the folder it runs in
' (read by a relative path: the working directory), streams a first line at
' once, and then WAITS for a release file named after the session, so a test
' decides when each answers.

function emit(r)
  print json_encode(r)
end function

function last_line(text)
  out = ""
  for each l in split(text, "\n")
    if trim(l) != "" then
      out = trim(l)
    end if
  end for
  return out
end function

program main(args)
  session = ""
  resume = false
  ws = "none"
  i = 0
  while i < count(args)
    a = args[i]
    if a = "--session-id" then
      session = args[i + 1]
    end if
    if a = "--resume" then
      session = args[i + 1]
      resume = true
    end if
    if a = "--mcp-config" then
      cfg = try_decode(args[i + 1]).value
      sa = cfg.mcpServers.studio.args
      j = 0
      while j < count(sa)
        if sa[j] = "--workspace" then
          ws = sa[j + 1]
        end if
        j = j + 1
      end while
    end if
    i = i + 1
  end while
  prompt = ""
  l = input()
  while not is_nothing(l)
    prompt = prompt + l + "\n"
    l = input()
  end while
  said = last_line(prompt)
  gate = env("GBASIC_STUDIO_STUB_GATE")
  st{file} = gate + "/session-" + session + ".json"
  turns = []
  if exists(st) then
    turns = try_decode(read(st)).value
  end if
  if resume and not exists(st) then
    emit({ type: "result", subtype: "error", is_error: true, result: "No conversation found with session ID: " + session, session_id: session })
    return
  end if
  if not resume and exists(st) then
    emit({ type: "result", subtype: "error", is_error: true, result: "Session ID " + session + " is already in use", session_id: session })
    return
  end if
  ' The CLI makes the session when it starts, not when a turn completes: a
  ' request stopped half way leaves one to resume.
  if not resume then
    write(st, json_encode(turns))
  end if
  w{file} = "WHERE.txt"
  where = "(no WHERE.txt)"
  if exists(w) then
    where = trim(read(w))
  end if
  servers = []
  if ws != "none" then
    servers = [{ name: "studio", status: "connected" }]
  end if
  emit({ type: "system", subtype: "init", session_id: session, cwd: where, mcp_servers: servers, permissionMode: "auto" })
  emit({ type: "assistant", message: { content: [{ type: "text", text: "thinking about: " + said }] }, session_id: session })
  if ws != "none" then
    emit({ type: "assistant", message: { content: [{ type: "tool_use", id: "tu-ws", name: "mcp__studio__workspace", input: {} }] }, session_id: session })
    emit({ type: "user", message: { content: [{ type: "tool_result", tool_use_id: "tu-ws", is_error: false, content: "{\"workspace\":\"" + ws + "\"}" }] }, session_id: session })
  end if
  ' A Bash step, started before the hold so a test sees it RUNNING.
  shell = find(said, "shell command") != nothing or find(said, "list the files") != nothing
  if shell then
    emit({ type: "assistant", message: { content: [{ type: "tool_use", id: "tu-sh", name: "Bash", input: { command: "ls -la src", description: "List the files" } }] }, session_id: session })
  end if
  g{file} = gate + "/release-" + session
  deadline = monotonic() + 60
  while not exists(g)
    if monotonic() > deadline then
      emit({ type: "result", subtype: "error", is_error: true, result: "the stub was never released", session_id: session })
      return
    end if
    sleep(0.05)
  end while
  delete(g)
  earlier = "nothing"
  if count(turns) > 0 then
    earlier = turns[count(turns) - 1]
  end if
  turns = append(turns, said)
  write(st, json_encode(turns))
  denied = []
  if find(said, "shell command") != nothing then
    emit({ type: "user", message: { content: [{ type: "tool_result", tool_use_id: "tu-sh", is_error: true, content: "Claude requested permissions to use Bash, but you haven't granted it yet." }] }, session_id: session })
    denied = [{ tool_name: "Bash", tool_use_id: "tu-sh", tool_input: { command: "ls -la src" } }]
  else
    if find(said, "list the files") != nothing then
      emit({ type: "user", message: { content: [{ type: "tool_result", tool_use_id: "tu-sh", is_error: false, content: "a.bas" }] }, session_id: session })
    end if
  end if
  emit({ type: "result", subtype: "success", is_error: false, session_id: session, permission_denials: denied,
         result: "turn " + string(count(turns)) + " in " + where + "; Studio workspace " + ws + "; earlier: " + earlier + "; you said: " + said })
end program
