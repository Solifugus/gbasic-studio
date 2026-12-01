' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_kernel — a LIVE session: one `gbasic --kernel` child per document,
' kept running between runs (the user's design, 2026-11-29; gBASIC built the
' kernel to Studio's ask, docs/reply_to_studio_live_session.md).
'
' Replay runs a section by running everything above it in a fresh child:
' exact and reproducible, and slow when the setup is slow, and wrong when the
' setup changes something that outlives a run (a G-SQL table made twice).
' Live runs ONLY the section, against the scope earlier runs left -- the
' Jupyter model. Studio's answer to Jupyter's weakness, hidden state that no
' longer matches the page, is the LEDGER: what each section's fingerprint was
' when this session ran it, so the window can say which sections changed
' since, and which above the caret never ran.
'
' The protocol (gBASIC `docs/kernel_design.md`): one JSON request a line on
' the child's stdin, `{ id, op: "run", code, line, path }`; replies a line
' each on its stdout -- a banner first, then `{ id, stream, text }`,
' `{ id, diagnostic }`, `{ id, done, ok }`. A diagnostic is already at the
' DOCUMENT's line, because the request says where the chunk starts.
' `{ op: "interrupt" }` ends the running chunk and keeps the scope.
'
' This library is the CHILD and its bookkeeping, nothing else: what a run
' sends and how its replies become a result is `studio_session.run_live` /
' `tick_live`, so a live result is an ordinary session record and everything
' downstream of a run is unchanged. Toolkit-free; a kernel is a record held
' on the app (`app.kernels[doc_id]`) and every function returns it.
'
' STATES:
'   starting  launched; the banner has not arrived
'   ready     the banner arrived; requests are answered
'   lost      the child exited (a Force Stop, a crash, a Restart); its scope
'             is gone, and the next live run starts a fresh one
'
' Requests QUEUE in the kernel, so a run can be sent while `starting`.

library studio_kernel

    function create(interpreter, envr)
        return { state: "starting", handle: nothing, interpreter: interpreter,
                 env: envr, buf: "", inbox: [], banner: nothing, why: "",
                 seq: 0, ran: {}, runs: 0 }
    end function

    ' Launch the child. `stdin: "pipe"` is what makes it a conversation; the
    ' replies arrive a line at a time while stdin stays open (measured: the
    ' banner and a chunk's output are readable at once, before any close).
    function start(k)
        opts = { command: k.interpreter, args: ["--kernel"], stdin: "pipe" }
        if k.env != nothing then
            opts.env = k.env
        end if
        k.handle = process.start(opts)
        k.state = "starting"
        return k
    end function

    ' Send one request. A child that has gone is a SHORT WRITE, not a raise
    ' (gBASIC's rule for `write`), so the count is how it is noticed.
    function send(k, req)
        if k.handle = nothing then
            k.state = "lost"
            return k
        end if
        line = json_encode(req) + "\n"
        n = k.handle.write(line)
        if n < byte_count(line) then
            k = studio_kernel._lost(k, "the live session is not answering")
        end if
        return k
    end function

    function run_request(id, code, line, path)
        return { id: id, op: "run", code: code, line: line, path: path }
    end function

    ' Read what has arrived, decode every COMPLETE line into `inbox`, and keep
    ' a partial last line for the next pump: a read hands back whatever bytes
    ' are there, which need not end at a newline.
    function pump(k)
        if k.handle = nothing then
            return k
        end if
        c = k.handle.read()
        k.buf = k.buf + c.stdout
        k = studio_kernel._lines(k)
        s = process.poll(k.handle)
        if not s.running then
            c = k.handle.read()
            k.buf = k.buf + c.stdout
            k = studio_kernel._lines(k)
            k = studio_kernel._lost(k, "the live session ended (exit " + s.exit_code + ", signal " + s.signal + ")")
        end if
        return k
    end function

    function _lines(k)
        while true
            nl = find(k.buf, "\n")
            if nl = nothing then
                return k
            end if
            line = mid(k.buf, 0, nl)
            k.buf = mid(k.buf, nl + 1, len(k.buf) - nl - 1)
            if line != "" then
                r = try_decode(line)
                if r.ok then
                    if is_record(r.value) then
                        if has(r.value, "kernel") then
                            k.banner = r.value
                            k.state = "ready"
                        else
                            k.inbox = append(k.inbox, r.value)
                        end if
                    end if
                end if
            end if
        end while
        return k
    end function

    ' Take the replies addressed to `ids` out of the inbox, in arrival order,
    ' and leave the rest (a server's output between runs carries `id: null`).
    function take(k, ids)
        mine = []
        rest = []
        for each r in k.inbox
            rid = r["id"]
            if is_string(rid) and contains(ids, rid) then
                mine = append(mine, r)
            else
                if has(r, "interrupted") then
                    ' The interrupt's own reply. It names the chunk it stopped,
                    ' which the run already knows from that chunk's `done`.
                    mine = append(mine, r)
                end if
                if not has(r, "interrupted") then
                    rest = append(rest, r)
                end if
            end if
        end for
        k.inbox = rest
        return { k: k, replies: mine }
    end function

    ' End the running chunk and keep the scope.
    function interrupt(k)
        k.seq = k.seq + 1
        return studio_kernel.send(k, { id: "int-" + k.seq, op: "interrupt" })
    end function

    ' End the child, and with it the session's scope. Closing stdin is the
    ' polite ending (the kernel exits at end of input); the stop after it is
    ' bounded, so a chunk that never returns cannot hold the window.
    function shutdown(k, grace_seconds)
        if k.handle != nothing then
            x = k.handle.close_stdin()
            s = process.wait(k.handle, 0.5)
            if s.running then
                s = process.stop(k.handle, { force_after: grace_seconds })
            end if
            process.release(k.handle)
            k.handle = nothing
        end if
        ' No reason: an ending someone asked for is not news, and the strip
        ' then reads as a session not yet started, which is what it is.
        k.state = "lost"
        k.why = ""
        k.ran = {}
        return k
    end function

    ' Kill it now: a Force Stop of a chunk that will not be interrupted.
    function kill(k, grace_seconds)
        if k.handle != nothing then
            s = process.stop(k.handle, { force_after: grace_seconds })
            process.release(k.handle)
            k.handle = nothing
        end if
        return studio_kernel._lost(k, "the live session was stopped by force; its variables are gone")
    end function

    function _lost(k, why)
        if k.handle != nothing then
            process.release(k.handle)
            k.handle = nothing
        end if
        k.state = "lost"
        k.why = why
        k.ran = {}
        return k
    end function

    function alive(k)
        if k = nothing then
            return false
        end if
        return k.state != "lost"
    end function

    ' ---- the ledger --------------------------------------------------------

    ' This session ran `sid` as `fp`. Kept per section, the LAST time it ran.
    ' `counted` is false for a function or shape a run sent on its own: the
    ' person ran one section, and that is the count they are told.
    function note_ran(k, sid, fp, ok, counted)
        if counted then
            k.runs = k.runs + 1
        end if
        k.ran[sid] = { fp: fp, run: k.runs, ok: ok }
        return k
    end function

    function ran_as(k, sid)
        if not studio_kernel.alive(k) then
            return nothing
        end if
        if has(k.ran, sid) then
            return k.ran[sid]
        end if
        return nothing
    end function

end library
