' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' A controllable Assistant backend for the tests (GBASIC_STUDIO_ASSISTANT_CHILD).
' It reads the request, then WAITS until a file named after the request
' appears in GBASIC_STUDIO_STUB_GATE -- so a test decides the order replies
' arrive in -- and answers with the last thing the user said and the
' WHERE.txt of its working directory, read by a RELATIVE path: that line is
' what proves the request ran where it was started.
program main(args)
  load persist
  st = persist.read_status(args[0])
  rq = st.value
  gate = env("GBASIC_STUDIO_STUB_GATE")
  key = replace(replace(rq.request, "/", "_"), " ", "_")
  g{file} = gate + "/release-" + key
  deadline = monotonic() + 60
  while not exists(g)
    if monotonic() > deadline then
      print json_encode({ ok: false, text: "", why: "the stub was never released" })
      return
    end if
    sleep(0.05)
  end while
  w{file} = "WHERE.txt"
  where = "(no WHERE.txt here)"
  if exists(w) then
    where = trim(read(w))
  end if
  last = rq.messages[count(rq.messages) - 1].content
  lines = split(last, "\n")
  said = lines[count(lines) - 1]
  print json_encode({ ok: true, text: "you said: " + said + " | ran in: " + where + " | history: " + string(count(rq.messages)), why: "" })
end program
