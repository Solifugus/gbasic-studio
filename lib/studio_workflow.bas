' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_workflow -- the workflow engine's first slice (docs/workflow_engine.md):
' a pack read as DATA, instances of it kept per workspace, their records,
' their gates, and what waits on the person. Toolkit-free.
'
' A PACK IS DECLARED, NEVER RUN: `share/packs/<id>/pack.json` names its record
' kinds and its phases, each with an objective, guidance for whoever does the
' work, and a gate whose requirements are DATA the engine checks itself
' (how many records of a kind, in which status). The rule Studio's templates
' and viewer files follow, for the same reason.
'
' THE ENGINE KEEPS THE STATE; the worker never does. An instance's phase,
' records, decisions and log are here, so the Assistant's CLI session -- or
' another backend, or a person -- can pick the work up from them.
'
' A GATE IS ASKED FOR, CHECKED, THEN DECIDED BY THE PERSON. Asking checks the
' pack's requirements and refuses, naming what is missing; met, the instance
' WAITS and the request is what "Needs You" shows. Approving moves to the next
' phase; sending back records why and the work goes on in the same phase.
'
' Stored at <home>/workflows/<key of the workspace id>.json, one file per
' workspace holding its instances, written on every change.
library studio_workflow

    load persist
    load studio_model

    function schema_version()
        return 1
    end function

    function engine_version()
        return 1
    end function

    ' ---- packs ----------------------------------------------------------

    function packs_dir()
        share = default(env("GBASIC_STUDIO_SHARE"), "")
        if share = "" then
            return ""
        end if
        return share + "/packs"
    end function

    ' The packs Studio ships, by id. A closed list for now, as the samples
    ' are: gBASIC lists no directory here, and a pack nobody named is not
    ' one Studio offers.
    function shipped()
        return ["appdev"]
    end function

    ' A pack by id: { ok, pack, why }. Checked whole before it is used --
    ' a hand-edited file must not raise inside a redraw.
    function load_pack(id)
        d = studio_workflow.packs_dir()
        if d = "" then
            return { ok: false, pack: nothing, why: "Studio's share directory is not known (GBASIC_STUDIO_SHARE)" }
        end if
        st = persist.read_status(d + "/" + id + "/pack.json")
        if st.status != "loaded" then
            return { ok: false, pack: nothing, why: "no pack " + id + " (" + st.status + ")" }
        end if
        return studio_workflow.check_pack(st.value)
    end function

    function check_pack(p)
        if not is_record(p) then
            return { ok: false, pack: nothing, why: "a pack is a record" }
        end if
        if default(p["engine"], 0) > studio_workflow.engine_version() then
            return { ok: false, pack: nothing, why: "the pack needs a newer workflow engine" }
        end if
        for each f in ["id", "name", "version"]
            if not is_string(p[f]) then
                return { ok: false, pack: nothing, why: "the pack has no " + f }
            end if
        end for
        kinds = p["record_kinds"]
        if not is_record(kinds) then
            return { ok: false, pack: nothing, why: "the pack declares no record kinds" }
        end if
        for each k in keys(kinds)
            if not is_array(default(kinds[k], {})["statuses"]) then
                return { ok: false, pack: nothing, why: "record kind " + k + " has no statuses" }
            end if
        end for
        phases = p["phases"]
        if not is_array(phases) then
            return { ok: false, pack: nothing, why: "the pack declares no phases" }
        end if
        if count(phases) = 0 then
            return { ok: false, pack: nothing, why: "the pack declares no phases" }
        end if
        for each ph in phases
            for each f in ["id", "name", "objective", "guidance"]
                if not is_string(ph[f]) then
                    return { ok: false, pack: nothing, why: "a phase has no " + f }
                end if
            end for
            ' `access`, optional: the most AI access the phase is given, and
            ' what its work needs (studio_assistant's levels).
            if not is_unknown(ph["access"]) then
                if not contains(["read", "edit", "run", "network"], ph["access"]) then
                    return { ok: false, pack: nothing, why: "phase " + ph.id + "'s access is not read, edit, run or network" }
                end if
            end if
            g = ph["gate"]
            if not is_record(g) then
                return { ok: false, pack: nothing, why: "phase " + ph.id + " has no gate" }
            end if
            for each rq in default(g["requires"], [])
                if is_unknown(kinds[default(rq["kind"], "")]) then
                    return { ok: false, pack: nothing, why: "phase " + ph.id + "'s gate names an undeclared kind: " + default(rq["kind"], "") }
                end if
            end for
        end for
        return { ok: true, pack: p, why: "" }
    end function

    function phase_of(pack, id)
        for each ph in pack.phases
            if ph.id = id then
                return ph
            end if
        end for
        return nothing
    end function

    function _phase_index(pack, id)
        i = 0
        for each ph in pack.phases
            if ph.id = id then
                return i
            end if
            i = i + 1
        end for
        return 0 - 1
    end function

    ' ---- the store -------------------------------------------------------

    function dir(home)
        return home + "/workflows"
    end function

    function store_path(home, ws_id)
        return studio_workflow.dir(home) + "/" + studio_model.path_key(ws_id) + ".json"
    end function

    function empty_store(ws_id)
        return { schema_version: studio_workflow.schema_version(), ws_id: ws_id, instances: [], next: 1 }
    end function

    function open_store(home, ws_id)
        st = persist.read_status(studio_workflow.store_path(home, ws_id))
        if st.status != "loaded" then
            return studio_workflow.empty_store(ws_id)
        end if
        raw = st.value
        if not is_record(raw) then
            return studio_workflow.empty_store(ws_id)
        end if
        ' A NEWER store is read as nothing at all, never half-honoured --
        ' the rule the project file and the state store follow.
        if default(raw["schema_version"], 0) > studio_workflow.schema_version() then
            return studio_workflow.empty_store(ws_id)
        end if
        s = studio_workflow.empty_store(ws_id)
        if is_array(raw["instances"]) then
            s.instances = raw.instances
        end if
        s.next = default(raw["next"], count(s.instances) + 1)
        return s
    end function

    ' The stores read so far, on the app.
    function cache(app)
        return default(app["workflows"], {})
    end function

    function store(app, ws_id)
        c = studio_workflow.cache(app)
        s = c[ws_id]
        if is_unknown(s) then
            s = studio_workflow.open_store(app.paths.home, ws_id)
            c[ws_id] = s
            app["workflows"] = c
        end if
        return { app: app, store: s }
    end function

    function _save(app, s)
        c = studio_workflow.cache(app)
        c[s.ws_id] = s
        app["workflows"] = c
        persist.ensure_dir(studio_workflow.dir(app.paths.home))
        persist.write_atomic(studio_workflow.store_path(app.paths.home, s.ws_id), s)
        return app
    end function

    function _put_instance(s, inst)
        out = []
        for each x in s.instances
            if x.id = inst.id then
                out = append(out, inst)
            else
                out = append(out, x)
            end if
        end for
        s.instances = out
        return s
    end function

    ' ---- instances -------------------------------------------------------

    ' A new instance of `pack_id` in workspace `ws_id`, at its first phase.
    ' Answers { app, ok, id, why }.
    function create(app, ws_id, pack_id, title, objective, by)
        title = trim(title)
        if title = "" then
            return { app: app, ok: false, id: "", why: "a workflow needs a name" }
        end if
        lp = studio_workflow.load_pack(pack_id)
        if not lp.ok then
            return { app: app, ok: false, id: "", why: lp.why }
        end if
        g = studio_workflow.store(app, ws_id)
        app = g.app
        s = g.store
        for each x in s.instances
            if x.title = title then
                return { app: app, ok: false, id: "", why: "this workspace already has a workflow called " + title }
            end if
        end for
        id = "wf-" + string(s.next)
        s.next = s.next + 1
        inst = { id: id, pack: pack_id, pack_version: lp.pack.version, engine: studio_workflow.engine_version(),
                 title: title, objective: trim(objective), phase: lp.pack.phases[0].id, state: "active",
                 records: [], next_record: 1, gate: nothing, sent_back: "", log: [], created: to_epoch(now()) }
        inst = studio_workflow._log(inst, by, "started, in " + lp.pack.phases[0].name)
        s.instances = append(s.instances, inst)
        app = studio_workflow._save(app, s)
        return { app: app, ok: true, id: id, why: "" }
    end function

    function instances(app, ws_id)
        g = studio_workflow.store(app, ws_id)
        return { app: g.app, list: g.store.instances }
    end function

    ' The instance a call means: by id, or -- with "" -- the workspace's one
    ' unfinished instance. Several unfinished and no id is refused, naming them.
    ' Answers { app, ok, inst, why }.
    function lookup(app, ws_id, id)
        g = studio_workflow.store(app, ws_id)
        app = g.app
        if id != "" then
            for each x in g.store.instances
                if x.id = id then
                    return { app: app, ok: true, inst: x, why: "" }
                end if
            end for
            return { app: app, ok: false, inst: nothing, why: "no workflow " + id + " in this workspace" }
        end if
        live = []
        for each x in g.store.instances
            if x.state != "done" then
                live = append(live, x)
            end if
        end for
        if count(live) = 1 then
            return { app: app, ok: true, inst: live[0], why: "" }
        end if
        if count(live) = 0 then
            return { app: app, ok: false, inst: nothing, why: "this workspace has no workflow in progress" }
        end if
        names = []
        for each x in live
            names = append(names, x.id + " (" + x.title + ")")
        end for
        return { app: app, ok: false, inst: nothing, why: "this workspace has several workflows in progress; name one: " + join(names, ", ") }
    end function

    function _save_inst(app, ws_id, inst)
        g = studio_workflow.store(app, ws_id)
        return studio_workflow._save(g.app, studio_workflow._put_instance(g.store, inst))
    end function

    function _log(inst, by, what)
        inst.log = append(inst.log, { by: by, phase: inst.phase, what: what })
        return inst
    end function

    ' ---- records ---------------------------------------------------------

    ' Add a record, or with `rid` change one (only the fields given: text,
    ' detail, status). Answers { app, ok, record, why }.
    function put_record(app, ws_id, wf_id, rid, kind, text, detail, status, by)
        f = studio_workflow.lookup(app, ws_id, wf_id)
        app = f.app
        if not f.ok then
            return { app: app, ok: false, record: nothing, why: f.why }
        end if
        inst = f.inst
        if inst.state = "done" then
            return { app: app, ok: false, record: nothing, why: inst.title + " is finished" }
        end if
        lp = studio_workflow.load_pack(inst.pack)
        if not lp.ok then
            return { app: app, ok: false, record: nothing, why: lp.why }
        end if
        if rid != "" then
            out = []
            found = nothing
            for each r in inst.records
                if r.id = rid then
                    if kind != "" and kind != r.kind then
                        return { app: app, ok: false, record: nothing, why: rid + " is a " + r.kind + ", not a " + kind }
                    end if
                    if text != "" then
                        r.text = text
                    end if
                    if detail != "" then
                        r.detail = detail
                    end if
                    if status != "" then
                        ok = studio_workflow._status_ok(lp.pack, r.kind, status)
                        if ok != "" then
                            return { app: app, ok: false, record: nothing, why: ok }
                        end if
                        r.status = status
                    end if
                    r.rev = r.rev + 1
                    found = r
                end if
                out = append(out, r)
            end for
            if found = nothing then
                return { app: app, ok: false, record: nothing, why: "no record " + rid + " in " + inst.title }
            end if
            inst.records = out
            inst = studio_workflow._log(inst, by, "changed " + rid)
            app = studio_workflow._save_inst(app, ws_id, inst)
            return { app: app, ok: true, record: found, why: "" }
        end if
        kd = lp.pack.record_kinds[kind]
        if is_unknown(kd) then
            return { app: app, ok: false, record: nothing, why: "no record kind " + kind + "; this pack's are " + join(keys(lp.pack.record_kinds), ", ") }
        end if
        if trim(text) = "" then
            return { app: app, ok: false, record: nothing, why: "a record needs its text" }
        end if
        if status = "" then
            status = kd.statuses[0]
        end if
        bad = studio_workflow._status_ok(lp.pack, kind, status)
        if bad != "" then
            return { app: app, ok: false, record: nothing, why: bad }
        end if
        r = { id: "r-" + string(inst.next_record), kind: kind, text: trim(text), detail: detail,
              status: status, phase: inst.phase, by: by, rev: 1 }
        inst.next_record = inst.next_record + 1
        inst.records = append(inst.records, r)
        inst = studio_workflow._log(inst, by, "added " + r.id + " (" + kind + ")")
        app = studio_workflow._save_inst(app, ws_id, inst)
        return { app: app, ok: true, record: r, why: "" }
    end function

    function _status_ok(pack, kind, status)
        sts = pack.record_kinds[kind].statuses
        if contains(sts, status) then
            return ""
        end if
        return "a status for " + kind + " records is one of " + join(sts, ", ") + ", not " + status
    end function

    ' ---- gates -----------------------------------------------------------

    ' What the current phase's gate still lacks: a list of sentences, empty
    ' when it is met. Every requirement is data: `kind`, `min` or `max`, and
    ' an optional `status` the counted records must have.
    function unmet(pack, inst)
        ph = studio_workflow.phase_of(pack, inst.phase)
        out = []
        for each rq in default(ph.gate["requires"], [])
            n = 0
            for each r in inst.records
                if r.kind = rq.kind then
                    if default(rq["status"], "") = "" or r.status = rq["status"] then
                        n = n + 1
                    end if
                end if
            end for
            if not is_unknown(rq["min"]) then
                if n < rq["min"] then
                    out = append(out, default(rq["why"], rq.kind))
                end if
            end if
            if not is_unknown(rq["max"]) then
                if n > rq["max"] then
                    out = append(out, default(rq["why"], rq.kind) + " (" + string(n) + " now)")
                end if
            end if
        end for
        return out
    end function

    ' The worker asks for the gate, with a summary for the person. Checked
    ' first; met, the instance WAITS for the person. { app, ok, why }.
    function ask_gate(app, ws_id, wf_id, summary, by)
        f = studio_workflow.lookup(app, ws_id, wf_id)
        app = f.app
        if not f.ok then
            return { app: app, ok: false, why: f.why }
        end if
        inst = f.inst
        if inst.state = "done" then
            return { app: app, ok: false, why: inst.title + " is finished" }
        end if
        if inst.state = "waiting" then
            return { app: app, ok: false, why: "the gate is already waiting for the person" }
        end if
        lp = studio_workflow.load_pack(inst.pack)
        if not lp.ok then
            return { app: app, ok: false, why: lp.why }
        end if
        missing = studio_workflow.unmet(lp.pack, inst)
        if count(missing) > 0 then
            return { app: app, ok: false, why: "the gate is not met yet; still missing: " + join(missing, "; ") }
        end if
        if trim(summary) = "" then
            return { app: app, ok: false, why: "a gate request needs a summary for the person" }
        end if
        inst.state = "waiting"
        inst.gate = { phase: inst.phase, summary: trim(summary), by: by }
        inst = studio_workflow._log(inst, by, "asked for the gate")
        app = studio_workflow._save_inst(app, ws_id, inst)
        return { app: app, ok: true, why: "" }
    end function

    ' The person's answer to a waiting gate: approve (next phase, or done
    ' after the last) or send back with a reason. Either way a decision
    ' record keeps it. { app, ok, why, phase, done }.
    function decide_gate(app, ws_id, wf_id, approve, comment, by)
        f = studio_workflow.lookup(app, ws_id, wf_id)
        app = f.app
        if not f.ok then
            return { app: app, ok: false, why: f.why, phase: "", done: false }
        end if
        inst = f.inst
        if inst.state != "waiting" then
            return { app: app, ok: false, why: "nothing is waiting for a decision", phase: inst.phase, done: false }
        end if
        lp = studio_workflow.load_pack(inst.pack)
        if not lp.ok then
            return { app: app, ok: false, why: lp.why, phase: inst.phase, done: false }
        end if
        ph = studio_workflow.phase_of(lp.pack, inst.phase)
        comment = trim(comment)
        if not approve and comment = "" then
            return { app: app, ok: false, why: "say why it goes back, so the work can follow it", phase: inst.phase, done: false }
        end if
        what = ph.name + " gate approved"
        if not approve then
            what = ph.name + " sent back"
        end if
        if comment != "" then
            what = what + ": " + comment
        end if
        d = { id: "r-" + string(inst.next_record), kind: "decision", text: what, detail: default(inst.gate, {})["summary"],
              status: "made", phase: inst.phase, by: by, rev: 1 }
        inst.next_record = inst.next_record + 1
        inst.records = append(inst.records, d)
        inst.gate = nothing
        inst["continued"] = ""
        done = false
        if approve then
            at = studio_workflow._phase_index(lp.pack, inst.phase)
            if at + 1 < count(lp.pack.phases) then
                inst.phase = lp.pack.phases[at + 1].id
                inst.state = "active"
                inst.sent_back = ""
                inst = studio_workflow._log(inst, by, what + "; now in " + lp.pack.phases[at + 1].name)
            else
                inst.state = "done"
                done = true
                inst = studio_workflow._log(inst, by, what + "; this pack's last phase is complete")
            end if
        else
            inst.state = "active"
            inst.sent_back = comment
            inst = studio_workflow._log(inst, by, what)
        end if
        app = studio_workflow._save_inst(app, ws_id, inst)
        return { app: app, ok: true, why: "", phase: inst.phase, done: done }
    end function

    ' Continue was pressed: the phase in force has been handed to a worker.
    ' Kept as `continued` (the phase's id) so the tab can tell "not started"
    ' from "the Assistant has stopped"; a decision clears it.
    function note_continued(app, ws_id, wf_id)
        f = studio_workflow.lookup(app, ws_id, wf_id)
        app = f.app
        if not f.ok then
            return app
        end if
        inst = f.inst
        inst["continued"] = inst.phase
        inst = studio_workflow._log(inst, "person", "sent to the Assistant")
        return studio_workflow._save_inst(app, ws_id, inst)
    end function

    ' Every gate waiting on the person in this workspace.
    function waiting(app, ws_id)
        g = studio_workflow.store(app, ws_id)
        out = []
        for each x in g.store.instances
            if x.state = "waiting" then
                out = append(out, x)
            end if
        end for
        return { app: g.app, list: out }
    end function

    ' ---- what people and workers are shown --------------------------------

    function _kinds_in_order(pack)
        ' The order the pack declares them in is the order a person reads.
        return keys(pack.record_kinds)
    end function

    ' The instance as Markdown: phases, the one in force, its gate, what is
    ' waiting, and its records by kind. The workflow tab shows this; the
    ' `workflow` tool answers with it.
    function describe(pack, inst)
        lines = ["# " + inst.title, "", "*" + pack.name + "*" + studio_workflow._state_word(inst)]
        if inst.objective != "" then
            lines = append(lines, "")
            lines = append(lines, inst.objective)
        end if
        ' THE PHASES, each with what it is for: done ones ticked, the one in
        ' force marked "now".
        lines = append(lines, "")
        here = studio_workflow._phase_index(pack, inst.phase)
        i = 0
        for each ph in pack.phases
            if i < here or inst.state = "done" then
                lines = append(lines, string(i + 1) + ". " + ph.name + " ✓ -- " + ph.objective)
            else
                if i = here then
                    lines = append(lines, string(i + 1) + ". **" + ph.name + " -- now** -- " + ph.objective)
                else
                    lines = append(lines, string(i + 1) + ". " + ph.name + " -- " + ph.objective)
                end if
            end if
            i = i + 1
        end for
        if inst.state != "done" then
            ph = studio_workflow.phase_of(pack, inst.phase)
            lines = append(lines, "")
            lines = append(lines, "## " + ph.name)
            lines = append(lines, "")
            lines = append(lines, "**Gate:** " + ph.gate.question)
            missing = studio_workflow.unmet(pack, inst)
            if count(missing) > 0 then
                lines = append(lines, "")
                lines = append(lines, "Still needed: " + join(missing, "; ") + ".")
            end if
            if default(inst["sent_back"], "") != "" then
                lines = append(lines, "")
                lines = append(lines, "**Sent back:** " + inst.sent_back)
            end if
        end if
        for each k in studio_workflow._kinds_in_order(pack)
            rs = []
            for each r in inst.records
                if r.kind = k then
                    rs = append(rs, r)
                end if
            end for
            if count(rs) > 0 then
                lines = append(lines, "")
                lines = append(lines, "### " + default(pack.record_kinds[k]["plural"], pack.record_kinds[k].label))
                lines = append(lines, "")
                for each r in rs
                    t = "- `" + r.id + "` " + r.text + " -- *" + r.status + "*"
                    if default(r["detail"], "") != "" then
                        t = t + "  \n  " + replace(r.detail, "\n", "  \n  ")
                    end if
                    lines = append(lines, t)
                end for
            end if
        end for
        return join(lines, "\n") + "\n"
    end function

    ' WHAT CAME OUT of an instance, for the Finished step: each kind's
    ' records that were not dropped (decisions are the gates themselves, so
    ' left out), named when there are few, counted otherwise.
    function outcome(pack, inst)
        ' A pack names the kinds worth saying (`outcome`); else every kind.
        kinds = pack["outcome"]
        if not is_array(kinds) then
            kinds = studio_workflow._kinds_in_order(pack)
        end if
        parts = []
        for each k in kinds
            if k = "decision" or is_unknown(pack.record_kinds[k]) then
                continue
            end if
            texts = []
            for each r in inst.records
                if r.kind = k and r.status != "dropped" then
                    t = trim(r.text)
                    if ends_with(t, ".") then
                        t = left(t, len(t) - 1)
                    end if
                    texts = append(texts, t)
                end if
            end for
            if count(texts) > 0 then
                name = default(pack.record_kinds[k]["plural"], pack.record_kinds[k].label)
                if count(texts) <= 2 then
                    parts = append(parts, name + ": " + join(texts, "; "))
                else
                    parts = append(parts, name + ": " + string(count(texts)))
                end if
            end if
        end for
        return parts
    end function

    ' The live records of one kind, their texts.
    function texts_of(inst, kind)
        out = []
        for each r in inst.records
            if r.kind = kind and r.status != "dropped" then
                out = append(out, r.text)
            end if
        end for
        return out
    end function

    function _state_word(inst)
        if inst.state = "waiting" then
            return " -- waiting for your decision"
        end if
        if inst.state = "done" then
            return " -- complete"
        end if
        return ""
    end function

    ' What a worker is sent to carry the phase on: the workflow, the phase's
    ' objective, guidance and gate, what was sent back, and the tools. The
    ' records themselves it reads with the `workflow` tool, so the message
    ' stays short and the state stays the engine's.
    function work_message(pack, inst)
        ph = studio_workflow.phase_of(pack, inst.phase)
        lines = ["[Studio workflow " + inst.id + ": " + inst.title + " -- " + pack.name + ", phase " + ph.name + "]"]
        if inst.objective != "" then
            lines = append(lines, "The idea: " + inst.objective)
        end if
        lines = append(lines, "This phase's objective: " + ph.objective)
        lines = append(lines, "How to work: " + ph.guidance)
        lines = append(lines, "Authority: " + default(ph["authority"], "as the workspace allows"))
        lines = append(lines, "The gate: " + ph.gate.question)
        missing = studio_workflow.unmet(pack, inst)
        if count(missing) > 0 then
            lines = append(lines, "The gate still needs: " + join(missing, "; ") + ".")
        end if
        if default(inst["sent_back"], "") != "" then
            lines = append(lines, "The person sent the last gate request back: " + inst.sent_back)
        end if
        lines = append(lines, "Use Studio's tools: `workflow` to read this workflow and its records, `workflow_record` to add or update a record as you go, and `workflow_gate` when the gate is met, with a short summary for the person. The records are what lasts -- keep them current rather than only saying things in this conversation.")
        return join(lines, "\n")
    end function
end library
