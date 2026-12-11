' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' A stand-in for `codex exec [resume] --json ... [id] -` (via the `stub_codex`
' wrapper, GBASIC_STUDIO_CODEX). Codex names its own thread: a new one is
' numbered in GBASIC_STUDIO_STUB_GATE, a resumed one must exist there. It
' reads the bridge's workspace out of `-c mcp_servers.studio.args=[...]`,
' fails the Studio tool call as Codex does unless that server's tools are
' approved in advance, reports the WHERE.txt of its working directory, and
' WAITS for a release file named after the thread.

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
  resume = false
  ws = "none"
  approved = false
  positional = []
  i = 0
  while i < count(args)
    a = args[i]
    if a = "resume" then
      resume = true
    else
      if a = "-c" then
        v = args[i + 1]
        if starts_with(v, "mcp_servers.studio.args=") then
          arr = try_decode(mid(v, len("mcp_servers.studio.args="), len(v))).value
          j = 0
          while j < count(arr)
            if arr[j] = "--workspace" then
              ws = arr[j + 1]
            end if
            j = j + 1
          end while
        end if
        if v = "mcp_servers.studio.default_tools_approval_mode=\"approve\"" then
          approved = true
        end if
        i = i + 1
      else
        if not starts_with(a, "--") and a != "exec" and a != "-" then
          positional = append(positional, a)
        end if
      end if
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
  la{file} = gate + "/last-args-codex"
  write(la, join(args, "\n"))
  thread = ""
  if resume then
    thread = positional[count(positional) - 1]
  else
    cf{file} = gate + "/codex-counter"
    n = 1
    if exists(cf) then
      n = number(trim(read(cf))) + 1
    end if
    write(cf, string(n))
    thread = "codex-thread-" + string(n)
  end if
  st{file} = gate + "/thread-" + thread + ".json"
  if resume and not exists(st) then
    emit({ type: "turn.failed", error: { message: "no rollout found for thread id " + thread } })
    return
  end if
  turns = []
  if exists(st) then
    turns = try_decode(read(st)).value
  end if
  w{file} = "WHERE.txt"
  where = "(no WHERE.txt)"
  if exists(w) then
    where = trim(read(w))
  end if
  emit({ type: "thread.started", thread_id: thread })
  emit({ type: "turn.started" })
  emit({ type: "item.completed", item: { id: "item_0", type: "agent_message", text: "thinking about: " + said } })
  tool = "not called"
  if ws != "none" then
    emit({ type: "item.started", item: { id: "item_1", type: "mcp_tool_call", server: "studio", tool: "workspace", status: "in_progress" } })
    if approved then
      emit({ type: "item.completed", item: { id: "item_1", type: "mcp_tool_call", server: "studio", tool: "workspace", status: "completed" } })
      tool = ws
    else
      emit({ type: "item.completed", item: { id: "item_1", type: "mcp_tool_call", server: "studio", tool: "workspace", status: "failed", error: { message: "MCP tool call requires approval, but approval policy is never" } } })
      tool = "refused"
    end if
  end if
  if find(said, "list the files") != nothing or find(said, "forbidden command") != nothing then
    emit({ type: "item.started", item: { id: "item_3", type: "command_execution", command: "ls -la src", status: "in_progress" } })
  end if
  g{file} = gate + "/release-" + thread
  deadline = monotonic() + 60
  while not exists(g)
    if monotonic() > deadline then
      emit({ type: "turn.failed", error: { message: "the stub was never released" } })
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
  if find(said, "list the files") != nothing then
    emit({ type: "item.completed", item: { id: "item_3", type: "command_execution", command: "ls -la src", exit_code: 0, status: "completed" } })
  end if
  if find(said, "forbidden command") != nothing then
    emit({ type: "item.completed", item: { id: "item_3", type: "command_execution", command: "ls -la src", status: "declined" } })
  end if
  emit({ type: "item.completed", item: { id: "item_2", type: "agent_message",
         text: "turn " + string(count(turns)) + " in " + where + "; Studio workspace " + tool + "; earlier: " + earlier + "; you said: " + said } })
  emit({ type: "turn.completed", usage: { input_tokens: 1, output_tokens: 1 } })
end program
