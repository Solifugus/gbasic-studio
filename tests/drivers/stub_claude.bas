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

function studio_model_note(m)
  if m = "" then
    return ""
  end if
  return " (on model " + m + ")"
end function

program main(args)
  session = ""
  resume = false
  ws = "none"
  model = ""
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
    if a = "--model" then
      model = args[i + 1]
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
  ' The arguments it was started with, for a test to read: what Studio
  ' let it change is in them.
  la{file} = gate + "/last-args-claude"
  write(la, join(args, "\n"))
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
  ' CLAUDE CODE'S OWN COMMANDS, shaped as the real CLI's were measured
  ' (2026-12-08): output in an assistant message marked local_command_run
  ' and again as the result; /compact replays the last such message, then a
  ' compact_boundary and an empty result; /clear a conversation_reset and a
  ' NEW session id. They are held at the gate like any turn.
  p = trim(prompt)
  if mid(p, 0, 1) = "/" then
    g0{file} = gate + "/release-" + session
    deadline = monotonic() + 60
    while not exists(g0) and monotonic() < deadline
      sleep(0.05)
    end while
    if exists(g0) then
      delete(g0)
    end if
    lines = count(split(trim(prompt), "\n"))
    if p = "/context" then
      rep = "## Context Usage\n\n**Tokens:** 1.2k / 1m -- the prompt was " + string(lines) + " line(s): " + p
      emit({ type: "assistant", local_command_run: { command: "context", args: "" }, message: { content: [{ type: "text", text: "<local-command-stdout>" + rep + "</local-command-stdout>" }] }, session_id: session })
      emit({ type: "result", subtype: "success", is_error: false, local_command: "context", session_id: session, result: rep })
      return
    end if
    if p = "/compact" then
      emit({ type: "assistant", local_command_run: { command: "context", args: "" }, message: { content: [{ type: "text", text: "<local-command-stdout>a REPLAYED report</local-command-stdout>" }] }, session_id: session })
      emit({ type: "system", subtype: "compact_boundary", session_id: session, compact_metadata: { trigger: "manual", pre_tokens: 22818, post_tokens: 6611 } })
      emit({ type: "result", subtype: "success", is_error: false, local_command: "compact", session_id: session, result: "" })
      return
    end if
    if mid(p, 0, 7) = "/model " then
      emit({ type: "result", subtype: "success", is_error: false, local_command: "model", session_id: session, result: "Set model to `" + trim(mid(p, 7, len(p) - 7)) + "` for this session only" })
      return
    end if
    if p = "/clear" then
      fresh = session + "-cleared"
      nf{file} = gate + "/session-" + fresh + ".json"
      write(nf, "[]")
      emit({ type: "conversation_reset", new_conversation_id: fresh, trigger: "clear" })
      emit({ type: "system", subtype: "init", session_id: fresh, cwd: where, mcp_servers: servers, permissionMode: "auto" })
      emit({ type: "result", subtype: "success", is_error: false, local_command: "clear", session_id: fresh, result: "" })
      return
    end if
    emit({ type: "result", subtype: "success", is_error: false, session_id: session, result: "Unknown command: " + p })
    return
  end if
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
  if find(said, "pretend you are signed out") != nothing then
    emit({ type: "assistant", error: "authentication_failed", message: { content: [{ type: "text", text: "Not logged in · Please run /login" }] }, session_id: session })
    emit({ type: "result", subtype: "success", is_error: true, session_id: session, result: "Not logged in · Please run /login" })
    return
  end if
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
         result: "turn " + string(count(turns)) + " in " + where + "; Studio workspace " + ws + "; earlier: " + earlier + "; you said: " + said + studio_model_note(model) })
end program
