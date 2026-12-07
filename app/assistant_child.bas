' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' One Assistant request, run as a child of Studio (studio_assistant.send):
' the request file names the conversation so far, and this asks the chosen
' provider once and prints ONE JSON line, { ok, text, why }. A child so that
' the window goes on while a reply is coming, and so the request runs in the
' working directory it was made from. Nothing it is not given is reachable
' from here: the provider sees what the request file holds.
program main(args)
  load llm
  load persist
  load studio_providers
  load studio_secrets

  if count(args) < 1 then
    print json_encode({ ok: false, text: "", why: "no request file" })
    return
  end if
  st = persist.read_status(args[0])
  if st.status != "loaded" then
    print json_encode({ ok: false, text: "", why: "the request file could not be read" })
    return
  end if
  rq = st.value
  pid = default(rq["provider"], "")
  if pid = "" then
    pid = studio_providers.default_id()
  end if
  r = studio_providers.resolve(rq.home, studio_secrets.key_from_env(), pid, "")
  if not r.ok then
    print json_encode({ ok: false, text: "", why: "not configured -- " + r.why })
    return
  end if
  on error goto next
  resp = llm.chat(r.handle, rq.system, rq.messages)
  if error then
    print json_encode({ ok: false, text: "", why: error.message })
    return
  end if
  print json_encode({ ok: true, text: resp.text, why: "" })
end program
