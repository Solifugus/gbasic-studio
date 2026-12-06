' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_session — STU-4 execution sessions (headless).
'
' Runs an execution section by REPLAY: running section N means executing sections
' 1..N in a fresh child interpreter. R2 (docs/gbasic_studio_r2.md) established that
' this is the only model the runtime supports -- there is no reusable evaluation
' context, and Studio (being gBASIC) could not reach one if there were.
'
' Studio owns the session; the platform owns the child. The child is driven with
' PLAT-PROC's non-blocking primitives (process.start/poll/read/stop/release)
' directly from a GTK timeout callback -- no actor, no mailbox (R2 amendment
' 2026-07-27).
'
' A session belongs to ONE document and permits at most one active run. Sessions
' hold no shared mutable state, so different documents run concurrently for free.
'
' STATE MACHINE (every state explicit; no boolean soup):
'   idle          nothing has run yet, or the last run was cleared
'   materializing writing the prefix file
'   running       child launched, being polled
'   stopping      SIGTERM sent, waiting for the child to go
'   unresponsive  SIGTERM sent, the grace window elapsed, child still alive
'   finished      the child exited (of its own accord or after a stop)
'   failed        the run could not proceed (materialize or launch error)
'   refused       Studio declined to start (see can_run)
'
' TRANSITIONS (all named, all tested):
'   idle|finished|failed|refused -> materializing   run requested and permitted
'   idle|finished|failed|refused -> refused         run requested and refused
'   materializing -> running                        child launched
'   materializing -> failed                         write or launch error
'   running -> running                              tick with the child alive
'   running -> finished                             child exited
'   running -> stopping                             stop requested
'   stopping -> finished                            child died
'   stopping -> unresponsive                        grace elapsed, still alive
'   unresponsive -> finished                        force stop killed it
'   running|stopping|unresponsive -> ... -> materializing   restart, after the stop
'
' See docs/gbasic_studio_stu4.md.

library studio_session


    ' Dependencies, declared rather than assumed. A library that calls into
    ' another must load it: relying on the caller to have done so turns a
    ' missing load into a runtime failure deep inside a call, and it stops
    ' working entirely once these libraries live in separate projects.
    load studio_results
    load studio_sections
    load persist
    load studio_paths
    load studio_kernel
    function schema_version()
        return 1
    end function

    ' ---- state helpers -----------------------------------------------------

    ' Record a transition and move. Every state change goes through here, so the
    ' transition log in the goldens is the machine's actual history, not a
    ' reconstruction.
    function _to(session, next_state)
        if session.state != next_state then
            session.transitions = append(session.transitions, session.state + ">" + next_state)
        end if
        session.state = next_state
        return session
    end function

    function is_active(session)
        if session.state = "materializing" then
            return true
        end if
        if session.state = "running" then
            return true
        end if
        if session.state = "stopping" then
            return true
        end if
        if session.state = "unresponsive" then
            return true
        end if
        return false
    end function

    ' ---- construction ------------------------------------------------------

    ' Which gBASIC to run a section with. Studio is a gBASIC program but is not
    ' the gBASIC project, so there is no interpreter beside it to assume: the
    ' path comes from the GBASIC environment variable, falling back to whatever
    ' `gbasic` resolves to on PATH (an installed one). A caller that needs a
    ' specific build sets session.interpreter directly, as the tests do.
    ' In `/` form: gBASIC looks a command up on PATH when it holds no `/`, so
    ' `C:\gb\gbasic.exe` as written would be searched for and not found.
    function default_interpreter()
        v = studio_paths.from_os(env("GBASIC"))
        if is_string(v) then
            if v != "" then
                return v
            end if
        end if
        return "gbasic"
    end function

    function create(doc_id, scratch_dir)
        return {
            schema_version: 1,
            doc_id: doc_id,
            scratch_dir: scratch_dir,
            interpreter: studio_session.default_interpreter(),
            ' Environment overrides for the child, MERGED over the inherited
            ' one by process.start, or `nothing` to inherit it unchanged.
            ' `nothing` and not `{}` because process.start validates the option
            ' when the key is present at all, so an empty record would have to
            ' be a special case at the call site anyway.
            env: nothing,
            state: "idle",
            transitions: [],
            run_seq: 0,
            section_id: "",
            section_index: -1,
            prefix_path: "",
            prefix_bytes: 0,
            appended: "",
            handle: nothing,
            reason: "",
            message: "",
            out_raw: "",
            out_prefix: "",
            out_target: "",
            err_prefix: "",
            err_target: "",
            ' Separation is PER STREAM (STU-4B). stdout can carry the boundary
            ' marker; stderr cannot, so the two are never reported as one verdict.
            '   split_out: none | exact | pending | marked | combined
            '   split_err: none | exact | unavailable
            split_out: "none",
            split_err: "none",
            split_reason: "",
            marker: "",
            ' Test seam: a fixed nonce, so a fixture can print the marker itself.
            nonce_fixed: "",
            ' STU-4C: the variables the target section left behind.
            '   vars_status: none | captured | absent | ambiguous | unreadable
            ' `absent` is the ORDINARY outcome for a run that raised or was
            ' stopped — the epilogue never got to run — and is not an error.
            vars_marker: "",
            vars_fixed: "",
            vars_raw: "",
            vars_status: "none",
            vars: [],
            ' STU-5: the same, captured BEFORE the target section ran, so the two
            ' can be diffed into "what this section changed".
            ' STU-7: branch bindings to splice in, [ { offset, text } ]. Empty
            ' unless a caller has a branch selected.
            binds: [],
            ' STU-14: this run covers MORE THAN ONE cell, so where it ended is
            ' not necessarily where it was aimed. Only `run_program` sets it;
            ' see `_ended_at`.
            multi: false,
            ' STU-14: the cells this run covers, in order, by SECTION ID --
            ' empty for a materialized gBASIC run, which has one target and a
            ' prefix rather than a list. `cells` is what came BACK: one entry
            ' per statement that completed, in the order they did. Comparing
            ' the two is how Studio knows where the run stopped, exactly,
            ' without reading a diagnostic.
            cell_ids: [],
            cells: [],
            ' STU-8: the recognition table the variable epilogue is compiled
            ' against, supplied by the caller as plain data. Empty means no
            ' registered viewer exists, which is every run until a library ships
            ' a sidecar — and the epilogue then generates nothing at all.
            detail_rules: [],
            ' STU-8: when non-empty, this run also writes one variable's rows out
            ' to `path`. An ordinary run has no name here and generates nothing.
            table: { name: "", path: "", cap: 1000000, chunk: 500, stamp: "" },
            branch: "",
            vars_before_marker: "",
            vars_before_fixed: "",
            vars_before_raw: "",
            vars_before_status: "none",
            vars_before: [],
            ' STU-5A timing. The runtime's clock is whole seconds (`to_epoch(now())`), so a
            ' run shorter than a second records a duration of 0 -- reported as it is
            ' rather than dressed up with a millisecond figure the platform cannot
            ' actually measure. `clock_fixed` is the test seam that keeps goldens
            ' byte-stable while a real run still happens.
            clock_fixed: 0,
            started_epoch: 0,
            finished_epoch: 0,
            map: nothing,
            hoisted: [],
            stderr_raw: "",
            diagnostics: [],
            attribution: [],
            exit_code: -1,
            signal: 0,
            success: false,
            pending: nothing,
            ' How many ticks a bare stop waits before the session reports the child
            ' as `unresponsive`. At the shell's 50ms cadence, 20 ticks is ~1s: long
            ' enough for a well-behaved child to run its SIGTERM handler and exit,
            ' short enough that the user learns quickly that force is needed.
            stop_ticks: 0,
            stop_grace_ticks: 20,
            ' A LIVE run's bookkeeping (`run_live`); `nothing` for replay.
            live: nothing
        }
    end function

    ' Wall-clock seconds, or the pinned value when a test has fixed the clock.
    function _now(session)
        if session.clock_fixed != 0 then
            return session.clock_fixed
        end if
        return to_epoch(now())
    end function

    ' ---- refusal -----------------------------------------------------------

    ' Whether `section_id` may be run against this section state. Refusal reasons
    ' are CODES the UI can map to its own wording; `message` is the fallback text.
    '
    ' Last-known-good sections exist so the UI stays coherent while the user is
    ' mid-edit -- NOT so stale code can be executed. Running against source that no
    ' longer parses would execute a file whose bytes do not match the sections
    ' Studio is reasoning about, so it is refused outright.
    function can_run(sections, section_id)
        if not sections.valid then
            return { ok: false, reason: "source-invalid",
                     message: "the document does not parse; fix the errors first" }
        end if
        for each sid in sections.stale_ids
            if sid = section_id then
                return { ok: false, reason: "section-stale",
                         message: "that section no longer exists in the current source" }
            end if
        end for
        found = nothing
        for each s in sections.sections
            if s.id = section_id then
                found = s
            end if
        end for
        if found = nothing then
            return { ok: false, reason: "section-missing",
                     message: "no such section in the current source" }
        end if
        if found.status = "ambiguous" then
            return { ok: false, reason: "section-ambiguous",
                     message: "that section is ambiguous after the last edit; disambiguate it first" }
        end if
        if found.status = "stale" then
            return { ok: false, reason: "section-stale",
                     message: "that section no longer exists in the current source" }
        end if
        return { ok: true, reason: "", message: "" }
    end function

    ' ---- prefix materialization -------------------------------------------

    ' The largest whole-codepoint prefix of `text` that is at most `nbytes` long.
    ' Binary search over `mid` (which counts CODEPOINTS) using byte_count as the
    ' oracle: O(log n) C-level slices rather than an interpreted per-byte loop, which
    ' would be O(n^2) because `append` copies the array every call. Section offsets
    ' always land on codepoint boundaries, so the result is exact.
    function _byte_prefix(text, nbytes)
        lo = 0
        hi = len(text)
        while lo < hi
            probe = floor((lo + hi + 1) / 2)
            if byte_count(mid(text, 0, probe)) <= nbytes then
                lo = probe
            else
                hi = probe - 1
            end if
        end while
        return mid(text, 0, lo)
    end function

    ' source[start_off, end_off) as text. Two binary searches; see _byte_prefix.
    function _byte_slice(source, start_off, end_off)
        full = studio_session._byte_prefix(source, end_off)
        head = studio_session._byte_prefix(full, start_off)
        return mid(full, len(head), len(full) - len(head))
    end function

    ' Complete lines in `text` -- i.e. its newline count. `split` is a C builtin, so
    ' this is one pass rather than an interpreted per-byte loop.
    function _line_count(text)
        nl = "\n"
        return count(split(text, nl)) - 1
    end function

    ' Byte offset of the start of the line containing `off`. Nothing but whitespace
    ' can precede a section's first token on its line -- gBASIC has no statement
    ' separator (STU-4B Step 0), so no earlier statement can share it, and a comment
    ' runs to end of line -- which is what makes inserting a whole line here
    ' column-preserving.
    function _line_start(source, off)
        i = off
        while i > 0
            if byte_at(source, i - 1) = 10 then
                return i
            end if
            i = i - 1
        end while
        return 0
    end function

    ' A per-run boundary marker. NOT a fixed sentinel: a user program can print
    ' anything, and a fixed string would be forgeable by accident. Digits and
    ' hyphens only, so it is safe inside the generated string literal.
    function _nonce(session)
        if session.nonce_fixed != "" then
            return session.nonce_fixed
        end if
        a = floor(random() * 1000000000)
        b = floor(random() * 1000000000)
        return "@@gbstudio-" + to_epoch(now()) + "-" + session.run_seq + "-" + a + "-" + b + "@@"
    end function

    ' The marker that separates the variable dump from the program's own output.
    ' Deliberately NOT derived from `marker` by appending to it: the prefix/target
    ' split searches for `marker`, and a vars marker containing it would be found
    ' by that search and cut the stream in the wrong place.
    function _vars_marker(session)
        if session.vars_fixed != "" then
            return session.vars_fixed
        end if
        a = floor(random() * 1000000000)
        b = floor(random() * 1000000000)
        return "@@gbstudiovars-" + to_epoch(now()) + "-" + session.run_seq + "-" + a + "-" + b + "@@"
    end function

    ' The before-scope's marker. Distinct from the after-scope's for the same
    ' reason that one is distinct from the boundary marker: two dumps sharing a
    ' marker would peel as one ambiguous occurrence and neither would be read.
    function _vars_before_marker(session)
        if session.vars_before_fixed != "" then
            return session.vars_before_fixed
        end if
        a = floor(random() * 1000000000)
        b = floor(random() * 1000000000)
        return "@@gbstudiopre-" + to_epoch(now()) + "-" + session.run_seq + "-" + a + "-" + b + "@@"
    end function

    ' The name prefix the epilogue's own working variables carry, so it can leave
    ' itself out of what it reports. A user variable that happens to start with
    ' this is hidden from its own inspector, which is a better failure than an
    ' inspector that always lists three variables the user never wrote.
    function vars_prefix()
        return "__gbstudio"
    end function

    ' The code appended after the target section to report what it left behind.
    '
    ' `reflect.inspect` is SHALLOW by design — kind, type, category, serializable
    ' and a count — so this never walks into a value. A section that built a
    ' million-row array reports the count and nothing else; anything deeper is a
    ' later, deliberate request, not a side effect of having run.
    '
    ' It must be injected INSIDE an open program block. Code after `end program`
    ' does not execute at all, so an epilogue appended at the end of the file for a
    ' program-body section would report nothing, silently, and only for those
    ' documents.
    ' How much of a value a preview may carry. The 64 KB per-capture cap is the
    ' hard stop, but these are the honest limits: a preview is a SAMPLE, and one
    ' that silently became a full copy of a large structure would defeat the whole
    ' point of inspecting shallowly.
    function preview_rows()
        return 50
    end function

    function preview_cell()
        return 200
    end function

    ' Add one name to the `appended` tag list without repeating it.
    function _tag(appended, name)
        if appended = "" then
            return name
        end if
        if find(appended, name) != nothing then
            return appended
        end if
        return appended + "+" + name
    end function

    function _vars_epilogue(marker)
        return studio_session._vars_epilogue_opt(marker, false, [])
    end function

    ' How many elements of a STU-8 detail array the capture may carry. The same
    ' reasoning as `preview_rows`, at a different bound: a registered viewer reads
    ' a coefficient table, not a dataset, and the DataGrid tier is what a dataset
    ' is for.
    function detail_rows()
        return 200
    end function

    ' A gBASIC array literal of strings, for the generated recognition table.
    ' Built with `quote`, not with hand-written quotation marks: these names come
    ' out of a JSON file a library shipped, and a name carrying a quote character
    ' would otherwise end the literal early and turn declarative metadata into
    ' generated code — which is exactly the property STU-8 promises it is not.
    function _str_array(names)
        parts = []
        for each n in names
            parts = append(parts, quote(n))
        end for
        return "[" + join(parts, ", ") + "]"
    end function

    ' STU-8: the code that recognizes a registered type and brings back the fields
    ' its viewer reads AS VALUES.
    '
    ' It has to run HERE, in the child, because here is the only place the value
    ' exists. Studio can recognize a shape from the preview after the fact, but it
    ' cannot extract from it: the preview stringifies, so `coefficients` arrives as
    ' the text "[1.2, 0.48]" and a table built from that would be a table built by
    ' parsing display text.
    '
    ' `rules` is compiled, never executed: Studio passes plain data
    ' (`studio_viewers.capture_rules`) and this writes gBASIC that tests `has` and
    ' reads `reflect.field`. Nothing from the sidecar reaches an evaluator.
    function _detail_fn(rules)
        p = studio_session.vars_prefix()
        lim = studio_session.detail_rows()
        cell = studio_session.preview_cell()
        lines = []
        lines = append(lines, "function " + p + "_dv(v)")
        lines = append(lines, "  if reflect.category(v) = \"foreign\" then")
        lines = append(lines, "    return \"(live)\"")
        lines = append(lines, "  end if")
        lines = append(lines, "  if reflect.category(v) != \"container\" then")
        lines = append(lines, "    return v")
        lines = append(lines, "  end if")
        lines = append(lines, "  if reflect.kind(v) = \"record\" then")
        lines = append(lines, "    return " + p + "_txt(v)")
        lines = append(lines, "  end if")
        lines = append(lines, "  " + p + "_n = reflect.count(v)")
        lines = append(lines, "  if " + p + "_n > " + lim + " then")
        lines = append(lines, "    " + p + "_n = " + lim)
        lines = append(lines, "  end if")
        lines = append(lines, "  " + p + "_o = []")
        lines = append(lines, "  " + p + "_i = 0")
        lines = append(lines, "  while " + p + "_i < " + p + "_n")
        lines = append(lines, "    " + p + "_e = reflect.element(v, " + p + "_i)")
        lines = append(lines, "    if reflect.category(" + p + "_e) = \"scalar\" then")
        lines = append(lines, "      " + p + "_o = append(" + p + "_o, " + p + "_e)")
        lines = append(lines, "    else")
        lines = append(lines, "      " + p + "_o = append(" + p + "_o, " + p + "_txt(" + p + "_e))")
        lines = append(lines, "    end if")
        lines = append(lines, "    " + p + "_i = " + p + "_i + 1")
        lines = append(lines, "  end while")
        lines = append(lines, "  return " + p + "_o")
        lines = append(lines, "end function")
        lines = append(lines, "function " + p + "_dtl(v)")
        lines = append(lines, "  if not is_record(v) then")
        lines = append(lines, "    return {}")
        lines = append(lines, "  end if")
        ' Rules arrive most-specific first, and the first match wins -- which is
        ' the same winner `studio_viewers.best_for` picks, without sorting inside
        ' generated code.
        for each r in rules
            lines = append(lines, "  " + p + "_ok = true")
            lines = append(lines, "  for each " + p + "_f in " + studio_session._str_array(r.fields))
            lines = append(lines, "    if not has(v, " + p + "_f) then")
            lines = append(lines, "      " + p + "_ok = false")
            lines = append(lines, "    end if")
            lines = append(lines, "  end for")
            lines = append(lines, "  if " + p + "_ok then")
            lines = append(lines, "    " + p + "_d = {}")
            lines = append(lines, "    for each " + p + "_f in " + studio_session._str_array(r.detail))
            lines = append(lines, "      if has(v, " + p + "_f) then")
            lines = append(lines, "        " + p + "_d[" + p + "_f] = " + p + "_dv(reflect.field(v, " + p + "_f))")
            lines = append(lines, "      end if")
            lines = append(lines, "    end for")
            lines = append(lines, "    return " + p + "_d")
            lines = append(lines, "  end if")
        end for
        lines = append(lines, "  return {}")
        lines = append(lines, "end function")
        return join(lines, "\n") + "\n"
    end function

    ' `with_preview` adds a BOUNDED sample of each value: scalars whole (to a cell
    ' limit), containers as up to `preview_rows()` rows. Only the after-scope asks
    ' for it — the before-scope exists to be diffed by name and shape, and
    ' sampling it too would double the cost for nothing.
    '
    ' The row loop is bounded at the LIMIT, not at the container's length: walking
    ' a million-element array to keep fifty of them would be exactly the
    ' auto-materialization `reflect.inspect` is shallow to avoid.
    function _vars_epilogue_opt(marker, with_preview, rules)
        return studio_session._vars_helpers(with_preview, rules) + studio_session._vars_walk(marker, with_preview, rules)
    end function

    ' The FUNCTIONS the capture is written in terms of, split out from the walk
    ' that calls them. Two callers now: the gBASIC path, which defines them and
    ' walks the scope once at the end; and the SQL path, which defines them and
    ' calls them after every cell. The definitions are identical and there is
    ' one copy of them.
    function _vars_helpers(with_preview, rules)
        p = studio_session.vars_prefix()
        cell = studio_session.preview_cell()
        rows = studio_session.preview_rows()
        lines = []
        if with_preview then
            lines = append(lines, "function " + p + "_txt(v)")
            lines = append(lines, "  if reflect.category(v) = \"foreign\" then")
            lines = append(lines, "    return \"(live)\"")
            lines = append(lines, "  end if")
            lines = append(lines, "  s = string(v)")
            lines = append(lines, "  if len(s) > " + cell + " then")
            lines = append(lines, "    return mid(s, 0, " + cell + ") + \"...\"")
            lines = append(lines, "  end if")
            lines = append(lines, "  return s")
            lines = append(lines, "end function")
            lines = append(lines, "function " + p + "_prev(v)")
            lines = append(lines, "  if reflect.category(v) != \"container\" then")
            lines = append(lines, "    return { cols: [], rows: [], text: " + p + "_txt(v), more: 0 }")
            lines = append(lines, "  end if")
            lines = append(lines, "  if reflect.kind(v) = \"record\" then")
            lines = append(lines, "    fs = reflect.fields(v)")
            lines = append(lines, "    rr = []")
            lines = append(lines, "    i = 0")
            lines = append(lines, "    while i < count(fs)")
            lines = append(lines, "      if i >= " + rows + " then")
            lines = append(lines, "        break")
            lines = append(lines, "      end if")
            lines = append(lines, "      rr = append(rr, [fs[i], " + p + "_txt(reflect.field(v, fs[i]))])")
            lines = append(lines, "      i = i + 1")
            lines = append(lines, "    end while")
            lines = append(lines, "    return { cols: [\"field\", \"value\"], rows: rr, text: \"\", more: count(fs) - count(rr) }")
            lines = append(lines, "  end if")
            lines = append(lines, "  n = reflect.count(v)")
            lines = append(lines, "  if n = 0 then")
            lines = append(lines, "    return { cols: [], rows: [], text: \"(empty)\", more: 0 }")
            lines = append(lines, "  end if")
            lines = append(lines, "  lim = n")
            lines = append(lines, "  if lim > " + rows + " then")
            lines = append(lines, "    lim = " + rows)
            lines = append(lines, "  end if")
            lines = append(lines, "  e0 = reflect.element(v, 0)")
            lines = append(lines, "  cs = [\"value\"]")
            lines = append(lines, "  tabular = false")
            lines = append(lines, "  if reflect.kind(e0) = \"record\" then")
            lines = append(lines, "    cs = reflect.fields(e0)")
            lines = append(lines, "    tabular = true")
            lines = append(lines, "  end if")
            lines = append(lines, "  rr = []")
            lines = append(lines, "  i = 0")
            lines = append(lines, "  while i < lim")
            lines = append(lines, "    e = reflect.element(v, i)")
            lines = append(lines, "    if tabular then")
            lines = append(lines, "      row = []")
            lines = append(lines, "      for each c in cs")
            lines = append(lines, "        cv = \"\"")
            ' A heterogeneous array of records is not an error: a row simply has
            ' no cell under a column it does not carry.
            lines = append(lines, "        if is_record(e) then")
            lines = append(lines, "          if has(e, c) then")
            lines = append(lines, "            cv = " + p + "_txt(reflect.field(e, c))")
            lines = append(lines, "          end if")
            lines = append(lines, "        end if")
            lines = append(lines, "        row = append(row, cv)")
            lines = append(lines, "      end for")
            lines = append(lines, "      rr = append(rr, row)")
            lines = append(lines, "    else")
            lines = append(lines, "      rr = append(rr, [" + p + "_txt(e)])")
            lines = append(lines, "    end if")
            lines = append(lines, "    i = i + 1")
            lines = append(lines, "  end while")
            lines = append(lines, "  return { cols: cs, rows: rr, text: \"\", more: n - lim }")
            lines = append(lines, "end function")
            if count(rules) > 0 then
                lines = append(lines, studio_session._detail_fn(rules))
            end if
        end if
        if count(lines) = 0 then
            return ""
        end if
        return join(lines, "\n") + "\n"
    end function

    ' The walk: everything in scope, once, at the end of the run. This is the
    ' gBASIC answer to "what did that section leave behind" and it is a
    ' question only a gBASIC section has -- a SQL cell left exactly one thing
    ' behind and knows which, so it reports that instead (`_cell_fn`).
    function _vars_walk(marker, with_preview, rules)
        p = studio_session.vars_prefix()
        lines = []
        lines = append(lines, "print \"" + marker + "\"")
        lines = append(lines, p + "_o = []")
        lines = append(lines, "for each " + p + "_n in reflect.variables()")
        lines = append(lines, "  if left(" + p + "_n, " + len(p) + ") != \"" + p + "\" then")
        lines = append(lines, "    " + p + "_v = reflect.get(" + p + "_n)")
        lines = append(lines, "    " + p + "_d = reflect.inspect(" + p + "_v)")
        entry = "{ name: " + p + "_n, kind: " + p + "_d.kind, type: " + p + "_d.type, category: " + p + "_d.category, serializable: " + p + "_d.serializable, count: " + p + "_d.count"
        if with_preview then
            entry = entry + ", preview: " + p + "_prev(" + p + "_v)"
            if count(rules) > 0 then
                entry = entry + ", detail: " + p + "_dtl(" + p + "_v)"
            end if
        end if
        lines = append(lines, "    " + p + "_o = append(" + p + "_o, " + entry + " })")
        lines = append(lines, "  end if")
        lines = append(lines, "end for")
        lines = append(lines, "print json_encode(" + p + "_o)")
        return join(lines, "\n") + "\n"
    end function

    ' The code a SQL cell reports itself with, called once per statement.
    '
    ' PRINTED AS THE RUN GOES, not accumulated and printed at the end. gBASIC
    ' cannot catch a raise and a database error is one, so a statement that
    ' fails takes the whole program down -- and a capture held to the end would
    ' lose every cell that had already succeeded, which is exactly the half a
    ' failed rebuild most needs to show.
    '
    ' It reports ONE variable, by name, rather than walking the scope. A cell
    ' left exactly one thing behind and Studio wrote the line that bound it, so
    ' there is nothing to discover -- and the walk would report `args` and every
    ' earlier cell's leftovers alongside it, once per statement.
    function _cell_fn(marker, rules)
        p = studio_session.vars_prefix()
        lines = []
        lines = append(lines, "function " + p + "_cell(" + p + "_i, " + p + "_nm, " + p + "_v)")
        lines = append(lines, "  " + p + "_d = reflect.inspect(" + p + "_v)")
        entry = "{ name: " + p + "_nm, kind: " + p + "_d.kind, type: " + p + "_d.type, category: " + p + "_d.category, serializable: " + p + "_d.serializable, count: " + p + "_d.count, preview: " + p + "_prev(" + p + "_v)"
        if count(rules) > 0 then
            entry = entry + ", detail: " + p + "_dtl(" + p + "_v)"
        end if
        entry = entry + " }"
        lines = append(lines, "  print \"" + marker + "\"")
        ' The same shape the scope walk prints -- an ARRAY of descriptors --
        ' so what is stored is the RAW line the child wrote, byte for byte,
        ' and `studio_results` needs no second reader. A wrapper carrying the
        ' cell index was the first version; the index is the capture\'s
        ' POSITION in the stream, which the statements printed in order, so
        ' the wrapper only added a shape to translate out of.
        lines = append(lines, "  print json_encode([" + entry + "])")
        lines = append(lines, "end function")
        return join(lines, "\n") + "\n"
    end function

    ' Everything a generated SQL program needs defined before its statements:
    ' the shared preview helpers and the per-cell reporter.
    '
    ' It goes at the TOP of the file, between the `load` and the `program`
    ' line, because a function defined INSIDE a program block after the call
    ' is not hoisted -- measured, `invalid function call: emit`. The gBASIC
    ' epilogue never met this because it is appended after the code that uses
    ' it and is called from further down still.
    '
    ' Always with previews: a preview is how a query's rows reach the grid, and
    ' a SQL run with none would capture a row count and nothing to look at.
    function cell_epilogue(marker, rules)
        return studio_session._vars_helpers(true, rules) + studio_session._cell_fn(marker, rules)
    end function

    ' The marker, mintable by a CALLER -- the SQL path needs it before the
    ' program is generated, because the program contains it. `run_program`
    ' mints one only when the session has none, so the gBASIC path is
    ' unchanged and nothing has two markers.
    function vars_marker_for(session)
        return studio_session._vars_marker(session)
    end function

    ' STU-8: the code that writes ONE named variable's rows out to a file.
    '
    ' It runs beside the variable epilogue, at the same point and for the same
    ' reason: this is the only moment the value exists. A finished run cannot be
    ' asked for its data afterwards, so "show me the whole table" is necessarily a
    ' request to run the section again — and this is what the second run does
    ' differently.
    '
    ' Whole-file text I/O is all gBASIC has, so rows are buffered into chunks and
    ' appended a chunk at a time. A per-row append would be one syscall per row,
    ' which for the row counts this exists to serve is not a slow export but a
    ' hung window.
    '
    ' The first line is a HEADER — columns, the logical row count, and how many
    ' rows were actually written. Studio needs all three: without the logical
    ' count it cannot tell a complete export from a capped one, and a grid that
    ' cannot tell those apart presents a truncation as a dataset.
    function _table_fn(name, path, cap, chunk, stamp)
        p = studio_session.vars_prefix()
        cell = studio_session.preview_cell()
        lines = []
        lines = append(lines, "function " + p + "_tc(v)")
        lines = append(lines, "  if reflect.category(v) = \"foreign\" then")
        lines = append(lines, "    return \"(live)\"")
        lines = append(lines, "  end if")
        lines = append(lines, "  " + p + "_s = string(v)")
        lines = append(lines, "  if len(" + p + "_s) > " + cell + " then")
        lines = append(lines, "    return mid(" + p + "_s, 0, " + cell + ") + \"...\"")
        lines = append(lines, "  end if")
        lines = append(lines, "  return " + p + "_s")
        lines = append(lines, "end function")
        lines = append(lines, "function " + p + "_tbl(v, path, stamp)")
        lines = append(lines, "  " + p + "_f{file} = path")
        lines = append(lines, "  if reflect.category(v) != \"container\" then")
        lines = append(lines, "    write(" + p + "_f, encode({ cols: [], n: 0, rows: 0, stamp: stamp }) + \"\\n\")")
        lines = append(lines, "    return 0")
        lines = append(lines, "  end if")
        lines = append(lines, "  " + p + "_n = reflect.count(v)")
        lines = append(lines, "  " + p + "_lim = " + p + "_n")
        lines = append(lines, "  if " + p + "_lim > " + cap + " then")
        lines = append(lines, "    " + p + "_lim = " + cap)
        lines = append(lines, "  end if")
        lines = append(lines, "  " + p + "_cs = [\"value\"]")
        lines = append(lines, "  " + p + "_tab = false")
        lines = append(lines, "  if " + p + "_n > 0 then")
        lines = append(lines, "    " + p + "_e0 = reflect.element(v, 0)")
        lines = append(lines, "    if reflect.kind(" + p + "_e0) = \"record\" then")
        lines = append(lines, "      " + p + "_cs = reflect.fields(" + p + "_e0)")
        lines = append(lines, "      " + p + "_tab = true")
        lines = append(lines, "    end if")
        lines = append(lines, "  end if")
        lines = append(lines, "  write(" + p + "_f, encode({ cols: " + p + "_cs, n: " + p + "_n, rows: " + p + "_lim, stamp: stamp }) + \"\\n\")")
        lines = append(lines, "  " + p + "_buf = []")
        lines = append(lines, "  " + p + "_i = 0")
        lines = append(lines, "  while " + p + "_i < " + p + "_lim")
        lines = append(lines, "    " + p + "_e = reflect.element(v, " + p + "_i)")
        lines = append(lines, "    " + p + "_row = []")
        lines = append(lines, "    if " + p + "_tab then")
        lines = append(lines, "      for each " + p + "_c in " + p + "_cs")
        lines = append(lines, "        " + p + "_cv = \"\"")
        lines = append(lines, "        if is_record(" + p + "_e) then")
        lines = append(lines, "          if has(" + p + "_e, " + p + "_c) then")
        lines = append(lines, "            " + p + "_cv = " + p + "_tc(reflect.field(" + p + "_e, " + p + "_c))")
        lines = append(lines, "          end if")
        lines = append(lines, "        end if")
        lines = append(lines, "        " + p + "_row = append(" + p + "_row, " + p + "_cv)")
        lines = append(lines, "      end for")
        lines = append(lines, "    else")
        lines = append(lines, "      " + p + "_row = [" + p + "_tc(" + p + "_e)]")
        lines = append(lines, "    end if")
        lines = append(lines, "    " + p + "_buf = append(" + p + "_buf, encode(" + p + "_row))")
        lines = append(lines, "    if count(" + p + "_buf) >= " + chunk + " then")
        lines = append(lines, "      append(" + p + "_f, join(" + p + "_buf, \"\\n\") + \"\\n\")")
        lines = append(lines, "      " + p + "_buf = []")
        lines = append(lines, "    end if")
        lines = append(lines, "    " + p + "_i = " + p + "_i + 1")
        lines = append(lines, "  end while")
        lines = append(lines, "  if count(" + p + "_buf) > 0 then")
        lines = append(lines, "    append(" + p + "_f, join(" + p + "_buf, \"\\n\") + \"\\n\")")
        lines = append(lines, "  end if")
        lines = append(lines, "  return " + p + "_lim")
        lines = append(lines, "end function")
        ' A variable that is not there is not an error worth killing the run over:
        ' the section may have been edited since the offer was drawn, and an empty
        ' export reads correctly as "nothing to show".
        lines = append(lines, p + "_tok = false")
        lines = append(lines, "for each " + p + "_tn in reflect.variables()")
        lines = append(lines, "  if " + p + "_tn = " + quote(name) + " then")
        lines = append(lines, "    " + p + "_tok = true")
        lines = append(lines, "  end if")
        lines = append(lines, "end for")
        lines = append(lines, "if " + p + "_tok then")
        lines = append(lines, "  " + p + "_tw = " + p + "_tbl(reflect.get(" + quote(name) + "), " + quote(path) + ", " + quote(stamp) + ")")
        lines = append(lines, "end if")
        return join(lines, "\n") + "\n"
    end function

    ' Declarations whose meaning does not depend on where in the file they sit --
    ' see the hoisting rule in materialize_text.
    function _hoistable_kind(kind)
        if kind = "function" then
            return true
        end if
        if kind = "modifier" then
            return true
        end if
        if kind = "library" then
            return true
        end if
        ' PLAT-WEB-5: a `server` declarative block is pre-registered exactly
        ' like a function (its handlers are hidden function registrations and
        ' the name binds to inert data before the program body runs), so the
        ' interpreter is position-blind to it and STU-4B's set moves with the
        ' platform's -- tests/run_pre_registration.sh over there is the
        ' tripwire that keeps the two in step.
        if kind = "server" then
            return true
        end if
        ' `window` joined gBASIC's set on 2026-10-17 and was missed here; G-SQL's
        ' `database` and `sql` joined it on 2026-10-30. All three bind a name to
        ' inert data and run no user code when registered -- a database
        ' connects on FIRST USE -- so a program body may name one declared
        ' below `end program`.
        if kind = "window" then
            return true
        end if
        if kind = "database" then
            return true
        end if
        if kind = "sql" then
            return true
        end if
        ' A `shape` joined gBASIC's set on 2026-11-26 (shapes increment 1): a
        ' shape sits beside `program main` and is made inside it, and its
        ' defaults are literals, so registering one runs no user code. It
        ' needs `source_outline` to report the kind -- on 694b9a32 a shape is
        ' an unnamed `statement` (asked upstream; `sessions_hoist_shape`
        ' SKIPs until it is named).
        if kind = "shape" then
            return true
        end if
        return false
    end function

    ' The source text to execute for a run of `section`, plus the position map that
    ' translates a line of it back to a line of the document.
    '
    ' The body is the literal BYTE PREFIX of the document, source[0,
    ' section.end_offset) -- never a stitched-together subset -- so a line of the
    ' prefix keeps its document line number and --json-diagnostics positions map
    ' straight back through STU-3's ranges. Exactly three things are added, each
    ' recorded in the map:
    '
    '   1. END APPENDS (STU-4). A trailing newline, because section ranges are
    '      newline-exclusive; and `end program` when the target lives inside a
    '      `program` block, because a byte prefix cuts the block open. Neither
    '      shifts a line before it.
    '
    '   2. HOISTED DECLARATIONS (STU-4B). Top-level `function`/`modifier`/`library`
    '      declarations that sit wholly AFTER the prefix, appended at the end in
    '      source order. Appending shifts nothing before it.
    '
    '      Hoisting happens only when the prefix contains a program block that will
    '      execute, because that is the exact condition under which the interpreter
    '      itself registers top-level functions and modifiers up front regardless of
    '      file position (src/eval.c, eval_program) and resolves `library` from the
    '      whole root. Under that condition hoisting REPRODUCES the document's
    '      semantics rather than changing them -- and nothing else can be reordered,
    '      because when a program block is present it is the only thing that runs
    '      (top-level statements outside it never execute at all). Without a program
    '      block in the prefix, top-level statements run in order and a declaration
    '      below the target is invisible to it in the real document too, so hoisting
    '      it would MANUFACTURE behaviour the document does not have. Nothing is
    '      hoisted in that case.
    '
    '   3. A BOUNDARY MARKER (STU-4B), when `nonce` is non-empty: one whole line
    '      `print "<nonce>"` inserted at the start of the line beginning section N,
    '      so replayed output can be told from the target's. gBASIC has no statement
    '      separator (Step 0), so a zero-line-shift marker is impossible; this is the
    '      single-injection fallback, and the map carries its single -1 offset.
    ' Splice a set of INSERTIONS into the document prefix and build the line map
    ' in one pass.
    '
    ' There used to be exactly one insertion point — the boundary marker at the
    ' target section's first line — and the map was written by hand around it.
    ' STU-7 adds another: a branch's bindings go in at its BRANCH POINT, which is
    ' generally somewhere above the target. Rather than special-case two, this
    ' takes any number, in offset order, and the marker becomes one of them.
    '
    ' Each insertion is { offset, text, kind }, `offset` a LINE START in source.
    ' `kind` is the map segment kind its lines get: "generated" for anything with
    ' no document counterpart, "marker" for the boundary line itself.
    '
    ' The invariant that makes the arithmetic work: every chunk emitted ends on a
    ' line boundary, so `_line_count(body)` is always "lines emitted so far".
    function _splice(source, prefix_end, inserts)
        ordered = studio_session._by_offset(inserts)
        body = ""
        segs = []
        cursor = 0
        shift = 0
        marker_line = 0
        for each ins in ordered
            if ins.offset > cursor then
                chunk = studio_session._byte_slice(source, cursor, ins.offset)
                if byte_count(chunk) > 0 then
                    c_start = studio_session._line_count(body) + 1
                    body = body + chunk
                    c_end = studio_session._line_count(body)
                    if c_end >= c_start then
                        segs = append(segs, { kind: "document", c_start: c_start, c_end: c_end, delta: 0 - shift })
                    end if
                end if
                cursor = ins.offset
            end if
            c_start = studio_session._line_count(body) + 1
            body = body + ins.text
            c_end = studio_session._line_count(body)
            n = c_end - c_start + 1
            if n > 0 then
                segs = append(segs, { kind: ins.kind, c_start: c_start, c_end: c_end, delta: 0 })
                if ins.kind = "marker" then
                    marker_line = c_end
                end if
                shift = shift + n
            end if
        end for
        newline_added = false
        if prefix_end > cursor then
            chunk = studio_session._byte_slice(source, cursor, prefix_end)
            if byte_count(chunk) > 0 then
                c_start = studio_session._line_count(body) + 1
                body = body + chunk
                ' A section's end_offset stops at its last statement, NOT after
                ' the newline that follows it, so this final chunk is normally an
                ' unterminated line. Close it HERE, before measuring: a line the
                ' count does not see gets no map segment, and a diagnostic on it
                ' comes back unmapped — which is exactly what happened, on the
                ' target section's own last line, the likeliest line to fail on.
                nn = byte_count(body)
                if nn > 0 then
                    if byte_at(body, nn - 1) != 10 then
                        body = body + "\n"
                        newline_added = true
                    end if
                end if
                c_end = studio_session._line_count(body)
                if c_end >= c_start then
                    segs = append(segs, { kind: "document", c_start: c_start, c_end: c_end, delta: 0 - shift })
                end if
            end if
        end if
        return { text: body, segs: segs, marker_line: marker_line, shift: shift, newline_added: newline_added }
    end function

    ' Insertion sort by offset; equal offsets keep the order they were given, so
    ' a branch's bindings at the target's own line still precede the marker.
    function _by_offset(inserts)
        out = []
        for each ins in inserts
            placed = false
            nxt = []
            for each o in out
                if not placed then
                    if ins.offset < o.offset then
                        nxt = append(nxt, ins)
                        placed = true
                    end if
                end if
                nxt = append(nxt, o)
            end for
            if not placed then
                nxt = append(nxt, ins)
            end if
            out = nxt
        end for
        return out
    end function

    ' `binds` is STU-7's branch bindings: [ { offset, text } ], each at the line
    ' start of a branch point. Empty for a document with no branch selected,
    ' which is every document until someone makes one.
    function materialize_text(source, section, sections, nonce, vars_marker, before_marker, binds, rules, table)
        prefix_end = section.end_offset

        ' Will the prefix execute a program block? Any section with `program:`
        ' ancestry starting before the prefix end means the block opens inside it.
        prog_in_prefix = false
        for each s in sections.sections
            if left(s.anchor.ancestry, 8) = "program:" then
                if s.start_offset < prefix_end then
                    prog_in_prefix = true
                end if
            end if
        end for

        inserts = []
        for each b in binds
            if b.offset <= prefix_end then
                inserts = append(inserts, { offset: b.offset, text: b.text, kind: "generated" })
            end if
        end for
        ' The boundary marker, and — when a before-scope is wanted (STU-5) — a
        ' variable dump ahead of it. Two insertions at one offset rather than one
        ' concatenated block, so the map calls the dump `generated` and the marker
        ' line `marker`, which is what map_line reports them as.
        if nonce != "" then
            ls = studio_session._line_start(source, section.start_offset)
            if before_marker != "" then
                inserts = append(inserts, { offset: ls, text: studio_session._vars_epilogue(before_marker), kind: "generated" })
            end if
            inserts = append(inserts, { offset: ls, text: "print \"" + nonce + "\"\n", kind: "marker" })
        end if

        sp = studio_session._splice(source, prefix_end, inserts)
        body = sp.text
        marker_line = sp.marker_line
        segs = sp.segs

        appended = ""
        if sp.newline_added then
            appended = "newline"
        end if
        n = byte_count(body)
        if n > 0 then
            if byte_at(body, n - 1) != 10 then
                body = body + "\n"
                appended = studio_session._tag(appended, "newline")
            end if
        end if
        if count(binds) > 0 then
            appended = studio_session._tag(appended, "branch")
        end if

        ' Every line of the prefix is accounted for before anything generated is
        ' appended, so the map's document segments are fixed at this point.
        prefix_lines = studio_session._line_count(body)

        ' STU-4C: the variable epilogue goes here — after every line of the
        ' document is accounted for (so the map's document segments are already
        ' fixed) and BEFORE any `end program`, because nothing after that runs.
        if vars_marker != "" then
            body = body + studio_session._vars_epilogue_opt(vars_marker, true, rules)
            appended = studio_session._tag(appended, "vars")
        end if

        ' STU-8: the table export, for the run someone asked to fetch a whole
        ' variable with. Same position and same constraint as the epilogue above —
        ' before any `end program`, because nothing after that runs.
        if table.name != "" then
            body = body + studio_session._table_fn(table.name, table.path, table.cap, table.chunk, table.stamp)
            appended = studio_session._tag(appended, "table")
        end if

        anc = section.anchor.ancestry
        if left(anc, 8) = "program:" then
            body = body + "end program\n"
            appended = studio_session._tag(appended, "end-program")
        end if
        gen_lines = studio_session._line_count(body)
        if gen_lines > prefix_lines then
            segs = append(segs, { kind: "generated", c_start: prefix_lines + 1, c_end: gen_lines, delta: 0 })
        end if

        hoisted = []
        if prog_in_prefix then
            for each s in sections.sections
                keep = false
                if s.anchor.ancestry = "top" then
                    if s.start_offset >= prefix_end then
                        if studio_session._hoistable_kind(s.kind) then
                            keep = true
                        end if
                    end if
                end if
                if keep then
                    child_start = studio_session._line_count(body) + 1
                    body = body + studio_session._byte_slice(source, s.start_offset, s.end_offset)
                    if byte_at(body, byte_count(body) - 1) != 10 then
                        body = body + "\n"
                    end if
                    child_end = studio_session._line_count(body)
                    nm = ""
                    if s.name != nothing then
                        nm = s.name
                    end if
                    hoisted = append(hoisted, {
                        kind: s.kind,
                        name: nm,
                        doc_start_line: s.start_line,
                        child_start_line: child_start,
                        lines: child_end - child_start + 1
                    })
                    segs = append(segs, {
                        kind: "hoisted",
                        c_start: child_start,
                        c_end: child_end,
                        delta: s.start_line - child_start
                    })
                    if appended = "" then
                        appended = "hoist"
                    else
                        if find(appended, "hoist") = nothing then
                            appended = appended + "+hoist"
                        end if
                    end if
                end if
            end for
        end if

        return {
            text: body,
            appended: appended,
            hoisted: hoisted,
            map: { schema_version: 1, marker_line: marker_line, segments: segs }
        }
    end function

    ' Translate a 1-based line of the MATERIALIZED file to a 1-based line of the
    ' DOCUMENT. Exact, not inferential: every segment was recorded while Studio
    ' generated the very content it describes.
    '
    '   kind = "document"   a prefix line; `line` is its document line
    '   kind = "hoisted"    a hoisted declaration's line; `line` is where that
    '                       declaration really lives in the document
    '   kind = "marker"     the injected boundary line; no document counterpart
    '   kind = "generated"  an appended `end program`; no document counterpart
    '   kind = "unmapped"   past the end of what Studio generated (a diagnostic can
    '                       name a line that does not exist). No shift is known to
    '                       apply, so the line is passed through unchanged.
    '
    ' `column` is 0 for every segment a materialized gBASIC run produces, and 0
    ' means "no opinion" -- the child's own column is carried across unchanged,
    ' because both injections there are whole-line operations and a column
    ' means the same thing on both sides. A generated program is the case where
    ' it does not (see `text_map`), and that is the only place a segment names
    ' one.
    function map_line(map, child_line)
        if map = nothing then
            return { kind: "unmapped", line: child_line, column: 0 }
        end if
        for each s in map.segments
            if child_line >= s.c_start then
                if child_line <= s.c_end then
                    if s.kind = "marker" then
                        return { kind: "marker", line: 0, column: 0 }
                    end if
                    if s.kind = "generated" then
                        return { kind: "generated", line: 0, column: 0 }
                    end if
                    col = 0
                    if has(s, "column") then
                        col = s.column
                    end if
                    return { kind: s.kind, line: child_line + s.delta, column: col }
                end if
            end if
        end for
        return { kind: "unmapped", line: child_line, column: 0 }
    end function

    function _prefix_path(session)
        return session.scratch_dir + "/run-" + session.doc_id + "-" + session.run_seq + ".bas"
    end function

    ' Everything a new run must forget about the last one. One place, because
    ' there are two ways into a run now -- a materialized gBASIC section and a
    ' program Studio generated whole -- and a field cleared in one of them and
    ' not the other is last run's output reported as this run's.
    function _reset(session, section_id)
        session.reason = ""
        session.message = ""
        session.out_raw = ""
        session.out_prefix = ""
        session.out_target = ""
        session.err_prefix = ""
        session.err_target = ""
        session.split_reason = ""
        session.marker = ""
        session.map = nothing
        session.hoisted = []
        session.appended = ""
        ' `run` never sets these; `run_program` sets them right after. Cleared
        ' here so a session cannot inherit a previous run's answers.
        session.multi = false
        session.cell_ids = []
        session.cells = []
        session.stderr_raw = ""
        session.diagnostics = []
        session.attribution = []
        session.exit_code = -1
        session.signal = 0
        session.success = false
        session.section_id = section_id
        session.run_seq = session.run_seq + 1
        return session
    end function

    ' ---- running -----------------------------------------------------------

    ' Start a run of `section_id`. Refusal is checked FIRST, so a refused run never
    ' touches the filesystem. Returns the updated session; inspect `.state`.
    function run(session, sections, source, section_id)
        if studio_session.is_active(session) then
            session.reason = "already-running"
            session.message = "a run is already in progress for this document"
            return session
        end if

        ' Stamp the clock before the gate: a refusal is a thing that happened at a
        ' time, and STU-5A records it as one.
        now = studio_session._now(session)
        session.started_epoch = now
        session.finished_epoch = now

        gate = studio_session.can_run(sections, section_id)
        if not gate.ok then
            session = studio_session._to(session, "refused")
            session.section_id = section_id
            session.reason = gate.reason
            session.message = gate.message
            return session
        end if

        session = studio_session._reset(session, section_id)

        idx = -1
        i = 0
        target = nothing
        for each s in sections.sections
            if s.id = section_id then
                idx = i
                target = s
            end if
            i = i + 1
        end for
        session.section_index = idx
        ' Section 1 has no prefix, so its output is unambiguously its own and needs
        ' no marker. Any later section shares one stdout stream with the sections
        ' replayed before it, and a boundary marker is injected to tell them apart;
        ' whether that succeeded is not known until the stream has been seen, so the
        ' verdict stays `pending` until the run ends. stderr carries no marker at
        ' all, so it is `unavailable` from the start rather than optimistically
        ' claimed and later withdrawn.
        if idx = 0 then
            session.split_out = "exact"
            session.split_err = "exact"
        else
            session.split_out = "pending"
            session.split_err = "unavailable"
            session.marker = studio_session._nonce(session)
        end if

        ' STU-4C: every run reports what the target section left behind. Unlike the
        ' boundary marker this is minted for section 1 too — a first section has no
        ' prefix to be told apart from, but it still has variables.
        session.vars_marker = studio_session._vars_marker(session)
        session.vars_raw = ""
        session.vars = []
        session.vars_status = "none"
        ' A before-scope only exists where there is a prefix to have built one.
        ' Section 1 runs against nothing, so "before" is empty by construction and
        ' injecting a dump would only add output to peel.
        session.vars_before_marker = ""
        if idx > 0 then
            session.vars_before_marker = studio_session._vars_before_marker(session)
        end if
        session.vars_before_raw = ""
        session.vars_before = []
        session.vars_before_status = "none"

        session = studio_session._to(session, "materializing")

        m = studio_session.materialize_text(source, target, sections, session.marker, session.vars_marker, session.vars_before_marker, session.binds, session.detail_rules, session.table)
        session.appended = m.appended
        session.map = m.map
        session.hoisted = m.hoisted
        session.prefix_bytes = byte_count(m.text)
        persist.ensure_dir(session.scratch_dir)
        path = studio_session._prefix_path(session)
        persist.write_text_atomic(path, m.text)
        session.prefix_path = path

        pf{file} = path
        if not exists(pf) then
            session = studio_session._to(session, "failed")
            session.reason = "materialize-failed"
            session.message = "could not write the execution prefix"
            session.finished_epoch = studio_session._now(session)
            return session
        end if

        ' --line-buffered (PLAT-STREAM) so a completed `print` reaches us while the
        ' child is still running: stdout is a pipe here, and stdio would otherwise
        ' block-buffer it and hand us nothing until exit -- leaving the tick loop
        ' below polling an empty pipe and losing everything still buffered if the
        ' user stops the run.
        opts = {
            command: session.interpreter,
            args: ["--line-buffered", "--json-diagnostics", path]
        }
        ' Only when there is one: process.start validates `env` whenever the
        ' key exists, and `nothing` is not a record, so passing it always would
        ' raise on every run that pins nothing — which is nearly all of them.
        if session.env != nothing then
            opts.env = session.env
        end if
        session.handle = process.start(opts)
        session = studio_session._to(session, "running")
        return session
    end function

    ' A position map for a program Studio generated WHOLE, in which a known set
    ' of lines are the user's and everything else is Studio's own.
    '
    ' Studio's lines are `generated`, so they report no document position at
    ' all rather than a plausible wrong one -- the whole point of a map built
    ' while the content was written is that it never has to guess. Each of the
    ' user's lines carries a COLUMN too, which the gBASIC path never needs:
    ' there, both injections are whole-line operations and a column means the
    ' same thing on both sides. Here a statement occupies one line of the
    ' generated program and several of the document, so the engine's column is
    ' a position inside `sqlite.query(db, "...` and carrying it across would be
    ' an address the user cannot follow. The statement's own start is what is
    ' known, so that is what is reported.
    '
    '   marks   [{ child, line, column }], in ascending `child` order
    function text_map(marks)
        segs = []
        prev = 0
        for each m in marks
            if m.child > prev + 1 then
                segs = append(segs, { kind: "generated", c_start: prev + 1, c_end: m.child - 1, delta: 0, column: 0 })
            end if
            segs = append(segs, { kind: "document", c_start: m.child, c_end: m.child,
                                  delta: m.line - m.child, column: m.column })
            prev = m.child
        end for
        ' Everything after the last of them, to a line number no generated
        ' program reaches. Left unbounded the tail would fall through to
        ' `unmapped`, which passes a CHILD line through as though it were a
        ' document line -- exactly the plausible wrong answer the rest of this
        ' is written to avoid.
        segs = append(segs, { kind: "generated", c_start: prev + 1, c_end: 100000000, delta: 0, column: 0 })
        return { schema_version: 1, marker_line: 0, segments: segs }
    end function

    ' Start a run of a program Studio generated WHOLE, for a document whose
    ' cells are not gBASIC.
    '
    ' The replay model does not apply to SQL: the DATABASE holds the state a
    ' replay would have rebuilt, and re-running the inserts above the cursor
    ' would duplicate rows. So a cell runs ALONE -- no prefix, nothing on stdout
    ' to tell apart, no boundary marker, no before-scope. That is why this is a
    ' separate entry point rather than `materialize_text` with a flag: almost
    ' none of materialization applies, and a flag threaded through all of it
    ' would be a second meaning for every branch in there.
    '
    ' Everything else about a run is the same and is reached the same way: the
    ' child, the tick loop, Stop and Force Stop, the variable capture, the
    ' diagnostics, the durable result. The epilogue is appended HERE, inside the
    ' program block, for the reason it always is -- code after `end program`
    ' does not execute, so an epilogue past it would report nothing, silently.
    '
    ' `section_id` is the cell the RESULT is filed against. For a one-cell run
    ' that is the cell; for a whole-file run it is the LAST one, because that is
    ' where a run that got all the way through ended and what its capture
    ' describes. Which cell a run STOPPED at, when one failed, is a different
    ' fact and is carried by the attribution rather than by the id.
    '
    '   body        the program, still open: `load`, `program main(args)`, the
    '               statements. No `end program`; this adds it.
    '   marks       where the user's own lines are in it (see `text_map`)
    function run_program(session, sections, cell_ids, body, marks)
        if studio_session.is_active(session) then
            session.reason = "already-running"
            session.message = "a run is already in progress for this document"
            return session
        end if

        now = studio_session._now(session)
        session.started_epoch = now
        session.finished_epoch = now

        ' The same gate, for the same reason, and for EVERY cell rather than
        ' only the one the result lands on. Two identical statements in one
        ' file come back `ambiguous` from the id matcher, and a run that
        ' executed one of them anyway would file its result against a cell the
        ' user did not point at -- which is as true of the third statement of a
        ' Run All as it is of the one under the caret.
        last = cell_ids[count(cell_ids) - 1]
        for each cid in cell_ids
            gate = studio_session.can_run(sections, cid)
            if not gate.ok then
                session = studio_session._to(session, "refused")
                session.section_id = cid
                session.reason = gate.reason
                session.message = gate.message
                return session
            end if
        end for

        ' Launched against the LAST cell, which is where a run that gets all
        ' the way through ends. `finalize` moves it to the cell the run
        ' actually stopped at, which for a whole-file run is a different fact.
        session = studio_session._reset(session, last)
        session.cell_ids = cell_ids
        session.cells = []

        ' A cell runs alone, so both streams are unambiguously its own. This is
        ' the `exact` that section 1 of a gBASIC document gets, for the same
        ' reason and not by analogy: there is no prefix.
        session.split_out = "exact"
        session.split_err = "exact"
        session.section_index = 0
        session.multi = count(cell_ids) > 1

        ' Only when the caller has not already minted one. The SQL path needs
        ' the marker BEFORE the program is generated, because the program
        ' contains it; the gBASIC path has no such need and is unchanged.
        if session.vars_marker = "" then
            session.vars_marker = studio_session._vars_marker(session)
        end if
        session.vars_raw = ""
        session.vars = []
        session.vars_status = "none"
        session.vars_before_marker = ""
        session.vars_before_raw = ""
        session.vars_before = []
        session.vars_before_status = "none"

        session = studio_session._to(session, "materializing")

        ' The capture code is already IN the body, at the top, where the
        ' statements below can call it -- a function defined inside a program
        ' block after its call is not hoisted. So all that is appended here is
        ' the closing line.
        text = body + "end program\n"
        session.appended = studio_session._tag("vars", "end-program")
        session.map = studio_session.text_map(marks)
        session.prefix_bytes = byte_count(text)

        persist.ensure_dir(session.scratch_dir)
        path = studio_session._prefix_path(session)
        persist.write_text_atomic(path, text)
        session.prefix_path = path

        pf{file} = path
        if not exists(pf) then
            session = studio_session._to(session, "failed")
            session.reason = "materialize-failed"
            session.message = "could not write the generated program"
            session.finished_epoch = studio_session._now(session)
            return session
        end if

        opts = {
            command: session.interpreter,
            args: ["--line-buffered", "--json-diagnostics", path]
        }
        if session.env != nothing then
            opts.env = session.env
        end if
        session.handle = process.start(opts)
        session = studio_session._to(session, "running")
        return session
    end function

    ' ---- ticking -----------------------------------------------------------

    ' One non-blocking service of the child: drain whatever it has produced, learn
    ' whether it is still alive, and advance the state machine. Safe to call in any
    ' state; a no-op when no child is live. This is what the GTK timeout drives.
    function tick(session)
        if session.handle = nothing then
            return session
        end if
        if not studio_session.is_active(session) then
            return session
        end if

        c = process.read(session.handle)
        session = studio_session._absorb(session, c.stdout, c.stderr)

        s = process.poll(session.handle)
        if s.running then
            if session.state = "stopping" then
                session.stop_ticks = session.stop_ticks + 1
                if session.stop_ticks >= session.stop_grace_ticks then
                    session = studio_session._to(session, "unresponsive")
                end if
            end if
            return session
        end if

        ' The child is gone: take a final read so no tail output is lost, record the
        ' outcome, attribute the diagnostics, and release the handle.
        c = process.read(session.handle)
        session = studio_session._absorb(session, c.stdout, c.stderr)
        session.exit_code = s.exit_code
        session.signal = s.signal
        session.success = s.ok
        session.finished_epoch = studio_session._now(session)
        process.release(session.handle)
        session.handle = nothing
        session = studio_session._resolve_split(session)
        session = studio_session._to(session, "finished")
        session = studio_session.cleanup_prefix(session)
        return session
    end function

    ' ---- live: a section run in a kept session --------------------------

    ' Which declarations a live session keeps CURRENT on its own: a function
    ' or a shape is a definition, so sending it again changes nothing but the
    ' definition, and a section calling one defined further down the file then
    ' works as it does under replay (which hoists them). Not a `database`, a
    ' `server`, a `window` or an `sql` block: those open, serve or need a
    ' database, so they run when the user runs them, like statements.
    function live_synced_kind(kind)
        return kind = "function" or kind = "shape"
    end function

    ' Whether replay would have `s` defined when `target` runs: it is above the
    ' target (in the replayed prefix), or it is a top-level declaration below
    ' it that replay HOISTS, which it does only when a `program` block is in
    ' the prefix -- the same test `materialize_text` makes. A live session
    ' sends no function the file itself could not reach, or a section would
    ' work live and fail by replay, and in `gbasic` itself.
    function _live_visible(sections, target, s)
        if s.start_offset < target.start_offset then
            return true
        end if
        if s.anchor.ancestry != "top" then
            return false
        end if
        if s.start_offset < target.end_offset then
            return false
        end if
        for each p in sections.sections
            if left(p.anchor.ancestry, 8) = "program:" then
                if p.start_offset < target.end_offset then
                    return true
                end if
            end if
        end for
        return false
    end function

    ' The text a section is sent as: from the start of its first LINE, so a
    ' column in a diagnostic means the same column as in the editor.
    function _live_text(source, sec)
        ls = studio_session._line_start(source, sec.start_offset)
        return studio_session._byte_slice(source, ls, sec.end_offset) + "\n"
    end function

    ' Start a LIVE run of `section_id` in kernel `k`. Returns { session, k }.
    '
    ' Up to four chunks, sent at once (the kernel queues them):
    '   d<run>-<n>  each function or shape that changed since the session last
    '               had it, or that it never had (not the target itself)
    '   b<run>      the variable dump BEFORE, so "what this section made or
    '               changed" is answered as under replay
    '   r<run>      the section
    '   v<run>      the variable dump after, with previews
    ' Their replies are laid into the session's fields in the shape a replayed
    ' first section leaves -- `out_raw` holds the before-dump, the section's
    ' output, then the after-dump, each behind its marker -- so `finalize`,
    ' the result, the panes, the inline blocks and the tables are the ones
    ' every run goes through. The kernel reports DOCUMENT lines, so there is
    ' no map.
    function run_live(session, k, sections, source, section_id, path)
        if studio_session.is_active(session) then
            session.reason = "already-running"
            session.message = "a run is already in progress for this document"
            return { session: session, k: k }
        end if
        now = studio_session._now(session)
        session.started_epoch = now
        session.finished_epoch = now
        gate = studio_session.can_run(sections, section_id)
        if not gate.ok then
            session = studio_session._to(session, "refused")
            session.section_id = section_id
            session.reason = gate.reason
            session.message = gate.message
            return { session: session, k: k }
        end if
        session = studio_session._reset(session, section_id)
        target = studio_sections.section_by_id(sections, section_id)
        session.split_out = "exact"
        session.split_err = "exact"
        session.vars_marker = studio_session._vars_marker(session)
        session.vars_before_marker = studio_session._vars_before_marker(session)
        session.vars_raw = ""
        session.vars = []
        session.vars_status = "none"
        session.vars_before_raw = ""
        session.vars_before = []
        session.vars_before_status = "none"

        if not studio_kernel.alive(k) then
            k = studio_kernel.create(session.interpreter, session.env)
            k = studio_kernel.start(k)
        end if
        k.seq = k.seq + 1
        tag = "" + k.seq
        synced = []
        ids = []
        n = 0
        for each sec in sections.sections
            if sec.id != section_id and studio_session.live_synced_kind(sec.kind) and studio_session._live_visible(sections, target, sec) then
                fp = studio_results.fingerprint_of(sec)
                had = studio_kernel.ran_as(k, sec.id)
                want = had = nothing
                if not want then
                    want = had.fp != fp
                end if
                if want then
                    n = n + 1
                    id = "d" + tag + "-" + n
                    k = studio_kernel.send(k, studio_kernel.run_request(id,
                            studio_session._live_text(source, sec), sec.start_line, path))
                    ids = append(ids, id)
                    synced = append(synced, { id: id, sid: sec.id, fp: fp })
                end if
            end if
        end for
        before = studio_session._vars_helpers(true, session.detail_rules) +
                 studio_session._vars_walk(session.vars_before_marker, false, [])
        k = studio_kernel.send(k, studio_kernel.run_request("b" + tag, before, 1, ""))
        k = studio_kernel.send(k, studio_kernel.run_request("r" + tag,
                studio_session._live_text(source, target), target.start_line, path))
        after = studio_session._vars_walk(session.vars_marker, true, session.detail_rules)
        k = studio_kernel.send(k, studio_kernel.run_request("v" + tag, after, 1, ""))
        ids = append(ids, "b" + tag)
        ids = append(ids, "r" + tag)
        ids = append(ids, "v" + tag)
        session.live = { tag: tag, ids: ids, synced: synced, ok: false, done_run: false,
                         interrupted: false, fp: studio_results.fingerprint_of(target),
                         before_out: "", target_out: "", after_out: "" }
        session = studio_session._to(session, "materializing")
        session = studio_session._to(session, "running")
        if k.state = "lost" then
            session = studio_session._live_end(session, false)
            session.reason = "kernel-lost"
            session.message = k.why
        end if
        return { session: session, k: k }
    end function

    ' One poll of a live run. Returns { session, k }.
    function tick_live(session, k)
        if not studio_session.is_active(session) then
            return { session: session, k: k }
        end if
        k = studio_kernel.pump(k)
        t = studio_kernel.take(k, session.live.ids)
        k = t.k
        lv = session.live
        tag = lv.tag
        finished = false
        for each r in t.replies
            rid = r["id"]
            if has(r, "interrupted") then
                lv.interrupted = true
            else
                if has(r, "stream") then
                    if rid = "b" + tag then
                        lv.before_out = lv.before_out + r.text
                    else
                        if rid = "v" + tag then
                            lv.after_out = lv.after_out + r.text
                        else
                            if r.stream = "err" then
                                session.stderr_raw = session.stderr_raw + r.text
                            else
                                ' A declaration prints nothing, but if it did
                                ' it is the section's run's output all the same.
                                lv.target_out = lv.target_out + r.text
                            end if
                        end if
                    end if
                end if
                if has(r, "diagnostic") then
                    ' One `--json-diagnostics` line, the form
                    ' `parse_diagnostics` already reads; at the document's line.
                    session.stderr_raw = session.stderr_raw + json_encode(r.diagnostic) + "\n"
                end if
                if has(r, "done") then
                    if rid = "r" + tag then
                        lv.ok = r.ok
                        lv.done_run = true
                        k = studio_kernel.note_ran(k, session.section_id, lv.fp, r.ok, true)
                    end if
                    for each sy in lv.synced
                        if sy.id = rid and r.ok then
                            k = studio_kernel.note_ran(k, sy.sid, sy.fp, true, false)
                        end if
                    end for
                    if rid = "v" + tag then
                        finished = true
                    end if
                end if
            end if
        end for
        session.live = lv
        if finished then
            session = studio_session._live_end(session, lv.ok)
            return { session: session, k: k }
        end if
        if k.state = "lost" then
            session = studio_session._live_end(session, false)
            session.reason = "kernel-lost"
            session.message = k.why
        end if
        return { session: session, k: k }
    end function

    ' Stop a live run: interrupt the chunk and KEEP the session. The section's
    ' `done` (not ok) and the after-dump still arrive, so the run ends through
    ' `tick_live` like any other, with what the scope holds now.
    function stop_live(session, k)
        if not studio_session.is_active(session) then
            return { session: session, k: k }
        end if
        session.stop_ticks = 0
        session = studio_session._to(session, "stopping")
        k = studio_kernel.interrupt(k)
        return studio_session.tick_live(session, k)
    end function

    ' Force Stop of a live run: the chunk would not be interrupted, so the
    ' kernel is killed and the session's scope goes with it -- said in the
    ' message, because a person is about to find their variables gone.
    function force_live(session, k, grace_seconds)
        if not studio_session.is_active(session) then
            return { session: session, k: k }
        end if
        if session.state = "running" then
            session = studio_session._to(session, "stopping")
        end if
        k = studio_kernel.kill(k, grace_seconds)
        session = studio_session._live_end(session, false)
        session.signal = 9
        session.reason = "kernel-lost"
        session.message = k.why
        return { session: session, k: k }
    end function

    ' The run is over: lay its streams out as a replayed first section's are
    ' and resolve them through the same peelers.
    function _live_end(session, ok)
        lv = session.live
        session.out_raw = lv.before_out + lv.target_out + lv.after_out
        session.exit_code = 0
        session.success = ok
        if not ok then
            session.exit_code = 1
        end if
        if lv.interrupted then
            ' What Ctrl+C would have sent. `success` false with signal 2 is how
            ' the window tells "stopped" from "failed".
            session.exit_code = -1
            session.signal = 2
        end if
        session.finished_epoch = studio_session._now(session)
        session = studio_session._resolve_split(session)
        session = studio_session._to(session, "finished")
        return session
    end function

    ' Accumulate freshly-read bytes verbatim. Splitting happens once, when the run
    ' ends -- a marker that has not arrived yet is not the same as one that never
    ' will, and only a complete stream can tell those apart. `out_raw` is what the UI
    ' shows live.
    function _absorb(session, out_chunk, err_chunk)
        session.out_raw = session.out_raw + out_chunk
        session.stderr_raw = session.stderr_raw + err_chunk
        return session
    end function

    ' Decide the stdout split from the finished stream.
    '
    '   exact     the target is section 1: no prefix exists, so all output is its own
    '   marked    the boundary marker appeared EXACTLY once; the stream splits there
    '   combined  it appeared zero times or more than once
    '
    ' Zero occurrences is the correct answer, not an error, when the child died
    ' inside the prefix or the marker sat where it could never execute. Two or more
    ' means a user program printed the nonce itself: there is then no way to tell
    ' which occurrence is the boundary, so the run does NOT guess -- it reports
    ' combined and says why (the STU-3 ambiguity principle). Nothing is discarded in
    ' any case, and nothing that might be the prefix's is shown as the target's.
    ' Take the variable dump off the tail of stdout before anything else looks at
    ' the stream, so the prefix/target split sees only the program's own output.
    '
    ' Same discipline as the boundary marker: exactly one occurrence or nothing is
    ' claimed. Zero is the ORDINARY outcome for a run that raised or was stopped —
    ' the epilogue never executed — and more than one means the program printed
    ' the marker itself, where guessing would be worse than declining.
    function _peel_vars(session)
        if session.vars_marker = "" then
            session.vars_status = "none"
            return session
        end if
        parts = split(session.out_raw, session.vars_marker)
        occurrences = count(parts) - 1
        if occurrences = 0 then
            session.vars_status = "absent"
            return session
        end if
        if occurrences > 1 then
            session.vars_status = "ambiguous"
            return session
        end if
        session.out_raw = parts[0]
        tail = parts[1]
        ' The marker statement printed marker + newline.
        if byte_count(tail) > 0 then
            if byte_at(tail, 0) = 10 then
                tail = mid(tail, 1, len(tail) - 1)
            end if
        end if
        session.vars_raw = tail
        r = try_decode(tail)
        if r.ok then
            if is_array(r.value) then
                session.vars = r.value
                session.vars_status = "captured"
                return session
            end if
        end if
        session.vars_status = "unreadable"
        return session
    end function

    ' Take the PER-CELL captures off stdout.
    '
    ' One occurrence of the marker per statement that completed, each followed
    ' by one JSON line. Everything else on the stream is the program's own
    ' output and goes back on it -- which for SQL is nothing at all today, and
    ' is still handled rather than assumed away.
    '
    ' A capture that will not decode is DROPPED, and dropping one SHIFTS every
    ' cell after it, because a capture\'s position in the stream is which
    ' statement it came from. That is the cost of not wrapping each one in a
    ' record carrying its index -- and it is the right trade: the wrapper made
    ' the stored capture a different shape from the one `studio_results`
    ' already reads, which is a translation layer to keep in step forever
    ' against a failure mode that needs `json_encode` itself to have gone
    ' wrong.
    function _peel_cells(session)
        if session.vars_marker = "" then
            session.vars_status = "none"
            return session
        end if
        parts = split(session.out_raw, session.vars_marker)
        out = parts[0]
        cells = []
        i = 1
        while i < count(parts)
            rest = parts[i]
            ' The marker statement printed marker + newline, so the capture
            ' starts on the NEXT line.
            if byte_count(rest) > 0 then
                if byte_at(rest, 0) = 10 then
                    rest = mid(rest, 1, len(rest) - 1)
                end if
            end if
            nl = find(rest, "\n")
            head = rest
            tail = ""
            if nl != nothing then
                head = mid(rest, 0, nl)
                tail = mid(rest, nl + 1, len(rest) - nl - 1)
            end if
            out = out + tail
            r = try_decode(head)
            if r.ok then
                if is_array(r.value) then
                    cells = append(cells, { raw: head, vars: r.value })
                end if
            end if
            i = i + 1
        end while
        session.out_raw = out
        session.cells = cells
        ' The session-level capture reports the LAST cell, so anything reading
        ' a session rather than a result -- the run strip, a summary -- still
        ' describes something true. Per-cell results carry their own.
        if count(cells) > 0 then
            last = cells[count(cells) - 1]
            session.vars = last.vars
            session.vars_raw = last.raw
            session.vars_status = "captured"
        else
            ' The ordinary outcome for a run that failed on its first
            ' statement, or was stopped before one finished. Not an error.
            session.vars_status = "absent"
        end if
        return session
    end function

    ' The before-scope, peeled with the same discipline as the after-scope. It
    ' sits in the PREFIX portion of the stream (it runs before the boundary
    ' marker), so this must happen before the prefix/target split.
    function _peel_before(session)
        if session.vars_before_marker = "" then
            session.vars_before_status = "none"
            return session
        end if
        parts = split(session.out_raw, session.vars_before_marker)
        occurrences = count(parts) - 1
        if occurrences = 0 then
            session.vars_before_status = "absent"
            return session
        end if
        if occurrences > 1 then
            session.vars_before_status = "ambiguous"
            return session
        end if
        rest = parts[1]
        ' The marker statement printed marker + newline, so the dump starts on the
        ' NEXT line. Skipping that newline first is what makes "the first line" the
        ' JSON rather than the empty string before it.
        if byte_count(rest) > 0 then
            if byte_at(rest, 0) = 10 then
                rest = mid(rest, 1, len(rest) - 1)
            end if
        end if
        nl = find(rest, "\n")
        tail = ""
        head = rest
        if nl != nothing then
            head = mid(rest, 0, nl)
            tail = mid(rest, nl + 1, len(rest) - nl - 1)
        end if
        ' The dump is ONE line; everything after it is the program's own output
        ' and goes back on the stream.
        session.out_raw = parts[0] + tail
        session.vars_before_raw = head
        r = try_decode(head)
        if r.ok then
            if is_array(r.value) then
                session.vars_before = r.value
                session.vars_before_status = "captured"
                return session
            end if
        end if
        session.vars_before_status = "unreadable"
        return session
    end function

    function _resolve_split(session)
        ' Two shapes of capture, and which one this run wrote is a fact about
        ' how it was launched rather than a guess: a run with cells reported
        ' per cell, and a run without walked the scope once at the end.
        if count(session.cell_ids) > 0 then
            session = studio_session._peel_cells(session)
        else
            session = studio_session._peel_vars(session)
        end if
        session = studio_session._peel_before(session)
        if session.split_out = "exact" then
            session.out_target = session.out_raw
            session.out_prefix = ""
            return session
        end if
        if session.marker = "" then
            session.split_out = "combined"
            session.split_reason = "no-marker"
            session.out_prefix = session.out_raw
            session.out_target = ""
            return session
        end if
        parts = split(session.out_raw, session.marker)
        occurrences = count(parts) - 1
        if occurrences = 1 then
            session.split_out = "marked"
            session.split_reason = ""
            session.out_prefix = parts[0]
            rest = parts[1]
            ' The marker statement printed nonce + newline; drop that newline so the
            ' target's output does not start with a blank line.
            if byte_count(rest) > 0 then
                if byte_at(rest, 0) = 10 then
                    rest = mid(rest, 1, len(rest) - 1)
                end if
            end if
            session.out_target = rest
            return session
        end if
        session.split_out = "combined"
        session.out_prefix = session.out_raw
        session.out_target = ""
        if occurrences = 0 then
            session.split_reason = "marker-absent"
        else
            ' Both occurrences stay in the displayed text: exactly one of them is
            ' ours, and stripping the wrong one would delete the user's output.
            session.split_reason = "marker-ambiguous"
        end if
        return session
    end function

    ' ---- stopping ----------------------------------------------------------

    ' Bare stop: SIGTERM and nothing else. A child that ignores it stays alive and
    ' the session moves to `unresponsive` after the grace window -- surfaced as a
    ' distinct state rather than as a hang. Escalation is a separate user action.
    '
    ' Named `request_stop` rather than `stop` because `stop` is a gBASIC keyword
    ' (the STOP statement) and cannot be a function name.
    function request_stop(session)
        if not studio_session.is_active(session) then
            return session
        end if
        if session.handle = nothing then
            return session
        end if
        session.stop_ticks = 0
        session = studio_session._to(session, "stopping")
        process.stop(session.handle)
        return studio_session.tick(session)
    end function

    ' Force stop: the explicit escalation. SIGTERM, a bounded grace, then SIGKILL.
    function force_stop(session, grace_seconds)
        if not studio_session.is_active(session) then
            return session
        end if
        if session.handle = nothing then
            return session
        end if
        ' Escalating from `unresponsive` goes straight to `finished`; re-announcing
        ' `stopping` would only add a transition the machine does not really make.
        if session.state = "running" then
            session = studio_session._to(session, "stopping")
        end if
        s = process.stop(session.handle, { force_after: grace_seconds })
        c = process.read(session.handle)
        session = studio_session._absorb(session, c.stdout, c.stderr)
        session.exit_code = s.exit_code
        session.signal = s.signal
        session.success = s.ok
        session.finished_epoch = studio_session._now(session)
        process.release(session.handle)
        session.handle = nothing
        session = studio_session._resolve_split(session)
        session = studio_session._to(session, "finished")
        return studio_session.cleanup_prefix(session)
    end function

    ' ---- restart -----------------------------------------------------------

    ' Stop-then-run, with the stop completed FIRST so two runs of one session can
    ' never overlap. A restart requested mid-run records the intent, force-stops the
    ' current child (bounded, so a SIGTERM-ignoring child cannot wedge the restart),
    ' and only then starts the new run.
    function restart(session, sections, source, section_id, grace_seconds)
        if studio_session.is_active(session) then
            session.pending = { kind: "restart", section_id: section_id }
            session = studio_session.force_stop(session, grace_seconds)
        end if
        session.pending = nothing
        return studio_session.run(session, sections, source, section_id)
    end function

    ' ---- diagnostics & attribution ----------------------------------------

    ' Split the child's stderr into structured diagnostics and plain text. With
    ' --json-diagnostics each diagnostic is one JSON object per line, but the child's
    ' OWN stderr writes are interleaved there too, so every line is validated before
    ' decoding (`decode` raises, and a raise cannot be caught from a library).
    function parse_diagnostics(session)
        diags = []
        plain = []
        for each line in split(session.stderr_raw, "\n")
            if line = "" then
                continue
            end if
            ' One pass through the platform parser. This used to pre-validate
            ' with a pure-gBASIC scanner and then `decode`, because `decode`
            ' raises and gBASIC cannot catch a raise; `try_decode` reports
            ' failure as a value, so the pre-pass has no reason to exist. A
            ' child's stderr line that is not JSON at all is the normal case
            ' here, not an error, and lands in `plain` exactly as before.
            r = try_decode(line)
            handled = false
            if r.ok then
                d = r.value
                if is_record(d) then
                    if has(d, "severity") then
                        if has(d, "start") then
                            diags = append(diags, d)
                            handled = true
                        end if
                    end if
                end if
            end if
            if not handled then
                plain = append(plain, line)
            end if
        end for
        session.diagnostics = diags
        ' stderr carries no boundary marker -- the marker is a `print`, so it lands
        ' on stdout only. stderr is therefore separable ONLY when the target is
        ' section 1 and there is no prefix to separate from. Everything else goes to
        ' the prefix bucket, and split_err says "unavailable" rather than letting the
        ' UI infer that stderr was separated because stdout was.
        if session.split_err = "exact" then
            session.err_target = join(plain, "\n")
        else
            session.err_prefix = join(plain, "\n")
        end if
        return session
    end function

    ' Map each diagnostic's position back to the DOCUMENT and classify where it
    ' landed. The child reports positions in the materialized file, which is no
    ' longer line-for-line identical to the document once a marker is injected or a
    ' declaration is hoisted -- so every position goes through the position map
    ' first, and only then through STU-3's byte ranges. Columns never move: both
    ' injections are whole-line operations.
    '
    '   where = "target"     the error is in the section the user asked to run
    '   where = "prefix"     the error is in replayed context -- an earlier section,
    '                        or a hoisted declaration, which is context too
    '   where = "outside"    a real document position in no section (a gap between
    '                        sections, or past the end of the document)
    '   where = "generated"  a line Studio itself generated: the appended
    '                        `end program` or the boundary marker. It has no
    '                        document position, so none is invented -- line and
    '                        column are reported as 0.
    function attribute(session, sections, source)
        out = []
        for each d in session.diagnostics
            child_line = d.start.line
            col = d.start.column
            m = studio_session.map_line(session.map, child_line)
            if m.column > 0 then
                col = m.column
            end if
            if m.kind = "marker" or m.kind = "generated" then
                out = append(out, {
                    section_id: nothing,
                    where: "generated",
                    line: 0,
                    column: 0,
                    severity: d.severity,
                    message: d.message
                })
            else
                line = m.line
                off = studio_sections.offset_of(source, line, col)
                sid = studio_sections.section_at(sections, off)
                where = "outside"
                if sid != nothing then
                    if sid = session.section_id then
                        where = "target"
                    else
                        where = "prefix"
                    end if
                end if
                out = append(out, {
                    section_id: sid,
                    where: where,
                    line: line,
                    column: col,
                    severity: d.severity,
                    message: d.message
                })
            end if
        end for
        session.attribution = out
        return session
    end function

    ' Convenience: everything that must happen once a run has finished.
    function finalize(session, sections, source)
        session = studio_session.parse_diagnostics(session)
        session = studio_session.attribute(session, sections, source)
        ' A multi-cell run that stopped early belongs to the cell it stopped at.
        ' It is launched against the LAST cell, because that is where a run
        ' which gets all the way through ends -- but a run that failed at the
        ' third of five never reached the fifth, and filing it there would be a
        ' result saying "this cell finished, exit 1" about a statement that did
        ' not execute. Attribution is redone afterwards so the failing cell
        ' reads as `target` rather than as `prefix` of itself.
        moved = studio_session._ended_at(session)
        if moved != session.section_id then
            session.section_id = moved
            session = studio_session.attribute(session, sections, source)
        end if
        return session
    end function

    ' Which cell a run ended at. COUNTED, not inferred from a diagnostic.
    '
    ' Every statement reports itself the moment it completes, so the number of
    ' captures that came back IS the number that ran: with five cells and three
    ' captures, the run stopped in the fourth. That is exact, it needs no
    ' message to parse, and it is right for the cases a diagnostic cannot
    ' answer -- a run stopped by the user, or one killed before it printed.
    '
    ' A run that got all the way through ended at its last cell, which is where
    ' it was already filed.
    function _ended_at(session)
        n = count(session.cell_ids)
        if n = 0 then
            return session.section_id
        end if
        k = count(session.cells)
        if k >= n then
            k = n - 1
        end if
        return session.cell_ids[k]
    end function

    ' ---- STU-14: one result per cell ---------------------------------------

    ' The records a SQL run persists: one per cell that RAN.
    '
    ' A cell that completed has a capture and is recorded as finished, with its
    ' own variable and nothing else -- the run's exit code belongs to the
    ' statement that produced it, not to the four before it that worked. The
    ' cell the run STOPPED in gets that: the exit code, the signal, the
    ' engine's message and the attribution.
    '
    ' A cell that never started gets NOTHING. A result saying "not run" would
    ' be a row in a history about an execution that did not happen, and the
    ' absence is already legible: the cell simply has no result from this run.
    function to_results(session, sections)
        out = []
        base = studio_session.to_result(session, sections)
        ran = count(session.cells)
        n = count(session.cell_ids)
        k = 0
        while k < ran
            if k < n then
                r = studio_session._stamp(base, sections, session.cell_ids[k])
                r.outcome = "finished"
                ' It completed: whatever the run exited with belongs further
                ' down. Claiming this cell exited 1 because a later one did
                ' would be the misattribution STU-3 exists to prevent, arrived
                ' at through the outcome instead of through the id.
                r.exit_code = 0
                r.signal = 0
                r.success = true
                r.reason = ""
                r.message = ""
                r.attribution = []
                r.err_target = ""
                r.err_prefix = ""
                r.vars = session.cells[k].raw
                r.vars_status = "captured"
                out = append(out, r)
            end if
            k = k + 1
        end while
        ' Where it stopped, when it did. `ran` is the index of the first cell
        ' with no capture, which is the one that was executing.
        if not session.success then
            if ran < n then
                r = studio_session._stamp(base, sections, session.cell_ids[ran])
                r.vars = ""
                r.vars_status = "absent"
                out = append(out, r)
            end if
        end if
        return out
    end function

    ' Re-point a result record at a different section, fingerprint and all.
    ' The fingerprint is what lets `studio_results` say "this result predates
    ' the cell's current text", so a record carrying another cell's would
    ' claim staleness about the wrong statement.
    function _stamp(r, sections, sid)
        r.section_id = sid
        r.section_fingerprint = ""
        r.section_kind = ""
        r.section_name = nothing
        for each sec in sections.sections
            if sec.id = sid then
                r.section_fingerprint = studio_results.fingerprint_of(sec)
                r.section_kind = sec.kind
                r.section_name = sec.name
            end if
        end for
        return r
    end function

    ' ---- STU-5A: emitting a durable result ---------------------------------

    ' Build the record STU-5A persists. This EMITS what the run already produced;
    ' it changes nothing about how a run happens.
    '
    ' The section FINGERPRINT is captured here, from the sections state the run was
    ' launched against -- not looked up later. Section ids are deliberately stable
    ' across edits (that is STU-3's purpose), so a result keyed by id alone would
    ' silently appear to describe code that has since changed. Recording the
    ' content hash as run is what lets studio_results say "this result predates the
    ' section's current text" instead of showing a stale result as current.
    '
    ' A refusal produces a record too: Studio declining to run is an event, and a
    ' history that quietly omitted it would misrepresent the session.
    function to_result(session, sections)
        found = nothing
        for each s in sections.sections
            if s.id = session.section_id then
                found = s
            end if
        end for
        fp = ""
        kind = ""
        nm = nothing
        if found != nothing then
            fp = studio_results.fingerprint_of(found)
            kind = found.kind
            nm = found.name
        end if

        ' The three terminal states map straight through; anything else means the
        ' caller asked before the run ended, and the state is reported as-is rather
        ' than being coerced into one of the three.
        outcome = session.state

        dur = session.finished_epoch - session.started_epoch
        if dur < 0 then
            dur = 0
        end if

        return {
            result_id: "",
            section_id: session.section_id,
            section_fingerprint: fp,
            section_kind: kind,
            section_name: nm,
            started_epoch: session.started_epoch,
            finished_epoch: session.finished_epoch,
            duration_seconds: dur,
            outcome: outcome,
            exit_code: session.exit_code,
            signal: session.signal,
            success: session.success,
            reason: session.reason,
            message: session.message,
            split_out: session.split_out,
            split_err: session.split_err,
            split_reason: session.split_reason,
            out_prefix: session.out_prefix,
            out_target: session.out_target,
            err_prefix: session.err_prefix,
            err_target: session.err_target,
            ' STU-4C. The RAW json the child printed is what is stored: it is the
            ' capture's text, and re-encoding a parsed copy would be a second
            ' representation of the same thing to keep in step. `vars_status` goes
            ' in the index so a reader knows WHY an empty capture is empty —
            ' `absent` (the section raised) reads very differently from a section
            ' that genuinely left nothing behind.
            vars: session.vars_raw,
            vars_status: session.vars_status,
            vars_before: session.vars_before_raw,
            vars_before_status: session.vars_before_status,
            ' STU-7: which branch produced this. "" is the baseline. Without it
            ' two branches running the same section would interleave into one
            ' history and neither would describe what it claims to.
            branch: session.branch,
            truncated: [],
            attribution: session.attribution,
            run_seq: session.run_seq
        }
    end function

    ' ---- scratch lifecycle -------------------------------------------------

    ' Delete this run's materialized prefix. Called when a run finishes; the child
    ' has long since parsed the file, so removing it cannot disturb a live run.
    function cleanup_prefix(session)
        if session.prefix_path = "" then
            return session
        end if
        f{file} = session.prefix_path
        if exists(f) then
            delete(f)
        end if
        session.prefix_path = ""
        return session
    end function

    ' Remove every materialized prefix left in the scratch directory. A Studio that
    ' crashed mid-run leaves its file behind, so this runs at startup: the scratch
    ' directory is Studio-owned and holds nothing worth keeping between launches.
    ' Returns how many files were removed.
    function sweep_scratch(scratch_dir)
        ' `exists` wants a FILE reference even when the path is a directory (same
        ' quirk persist.ensure_dir documents).
        probe{file} = scratch_dir
        if not exists(probe) then
            return 0
        end if
        d{dir} = scratch_dir
        removed = 0
        for each e in list(d)
            if e.type != "folder" then
                f{file} = scratch_dir + "/" + e.name
                if exists(f) then
                    delete(f)
                    removed = removed + 1
                end if
            end if
        end for
        return removed
    end function

    ' ---- summary (tests / minimal UI) --------------------------------------

    function summary(session)
        lines = []
        head = "state=" + session.state + " section=" + session.section_id + " run=" + session.run_seq + " split=out:" + session.split_out + " err:" + session.split_err
        lines = append(lines, head)
        if session.split_reason != "" then
            lines = append(lines, "split_reason=" + session.split_reason)
        end if
        if count(session.hoisted) > 0 then
            lines = append(lines, "hoisted=" + count(session.hoisted))
        end if
        if session.reason != "" then
            lines = append(lines, "reason=" + session.reason + " message=" + session.message)
        end if
        if session.state = "finished" then
            lines = append(lines, "exit_code=" + session.exit_code + " signal=" + session.signal + " success=" + session.success)
        end if
        lines = append(lines, "out_prefix=<" + session.out_prefix + ">")
        lines = append(lines, "out_target=<" + session.out_target + ">")
        for each a in session.attribution
            sid = "-"
            if a.section_id != nothing then
                sid = a.section_id
            end if
            lines = append(lines, "! " + a.where + " section=" + sid + " " + a.line + ":" + a.column + " " + a.message)
        end for
        return join(lines, "\n")
    end function

    function transitions(session)
        return join(session.transitions, " ")
    end function

end library
