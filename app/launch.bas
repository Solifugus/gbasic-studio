' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' app/launch.bas — starts Studio, on any platform. `studio_launch` decides
' the plan; this carries it out and is the only part that touches the
' machine: whether the interpreter is there, making a figure's fresh home,
' asking fontconfig whether the font pin took.
'
'   gbasic app/launch.bas --exec <args>      BECOMES Studio (process.exec):
'                                            `./studio`
'   gbasic app/launch.bas --plan-sh <args>   prints the plan as POSIX shell
'                                            (the launch tiers read it)
'   gbasic app/launch.bas --run <args>       runs it, the terminal passed
'                                            through (`studio.cmd`)
'
' Both stubs run this from Studio's own directory with `GBASIC_PATH=lib`, and
' set `GBASIC_STUDIO_CWD` to where the user was before they moved there.

load persist
load studio_paths
load studio_launch
load studio_model

' The environment the plan reads, as a record of the variables that are set.
function launch_env()
    e = {}
    for each n in ["GBASIC", "GBASIC_STDLIB", "HOME", "LOCALAPPDATA", "USERPROFILE",
                   "XDG_DATA_DIRS", "QT_QPA_PLATFORM", "GBASIC_SYNTAX_PATH"]
        v = env(n)
        if is_string(v) then
            e[n] = v
        end if
    end for
    return e
end function

' A sibling gBASIC checkout's stdlib when there is one, else the stdlib of
' the interpreter running this -- which is the one Studio will run under, since
' the stub runs the launcher with it.
function stdlib_default()
    d{file} = "../gbasic/stdlib"
    if exists(d) then
        return "../gbasic/stdlib"
    end if
    return studio_paths.from_os(runtime().stdlib)
end function

' A checkout's syntax definition, or "" for an installed gBASIC's own.
function syntax_default()
    d{file} = "../gbasic/editors/kate"
    if exists(d) then
        return "../gbasic/editors/kate"
    end if
    return ""
end function

' Is this gBASIC new enough? Its version against `min_gbasic()`, and the one
' thing Studio relies on that a version number cannot show yet: process.run's
' `input:` (after the 0.12.0 release). "" when it is, else why not.
function too_old()
    have = runtime().version
    if not studio_model.version_at_least(have, studio_model.min_gbasic()) then
        return "this is gBASIC " + have + "; gBASIC Studio " + studio_model.studio_version() + " needs " + studio_model.min_gbasic() + " or later"
    end if
    on error goto next
    r = process.run({ command: env("GBASIC"), args: ["--version"], input: "", timeout: 10 })
    if error then
        return "this gBASIC (" + have + ") has no process.run input: option; gBASIC Studio " + studio_model.studio_version() + " needs a newer gBASIC"
    end if
    on error stop
    if not ui_new_enough() then
        return "this gBASIC (" + have + ") lacks what Studio's window uses (tone: on ui.blocks, radio choices, edit events); gBASIC Studio " + studio_model.studio_version() + " needs a newer gBASIC"
    end if
    return ""
end function

' Does this gBASIC's window have what Studio's uses: ui.blocks' `tone:`
' (2026-11-30), a choice drawn as radios (db1a7e00) and an editor's edit
' events (cbf06535)? A window is the only place that can be asked -- a
' window that is not open answers "not open" before it looks at a block --
' so a tiny program opens one OFFSCREEN, in a child, and says. Nothing
' reaches the screen. An older gBASIC refuses the window's options at open,
' and the child says nothing. A gBASIC with no GUI backend passes: it cannot
' draw a block at all, and Studio's headless modes still run.
function ui_new_enough()
    t = temp_file({ prefix: "gbasic-studio-probe-" })
    lines = ["program main(args)",
             "    if is_unknown(ui.backend()) then",
             "        print \"no-ui\"",
             "        exit(0)",
             "    end if",
             "    w = { kind: \"window\", name: \"p\", options: { title: \"p\" }, items: [{ kind: \"part\", word: \"source\", name: \"e\", options: { edits: true } }, { kind: \"part\", word: \"choice\", name: \"c\", options: { radios: true } }] }",
             "    z = ui.open(w)",
             "    on error goto next",
             "    z = ui.blocks(w, \"e\", [{ id: \"p\", line: 1, kind: \"text\", content: \"\", tone: \"output\" }])",
             "    if not error then",
             "        z = ui.edits(w, \"e\")",
             "    end if",
             "    if error then",
             "        print \"no-tone\"",
             "    else",
             "        print \"tone-ok\"",
             "    end if",
             "    z = ui.close(w)",
             "end program"]
    write(t, join(lines, "\n") + "\n")
    r = process.run({ command: env("GBASIC"), args: [string(t)], input: "", timeout: 30,
                      env: { QT_QPA_PLATFORM: "offscreen", GBASIC_PATH: nothing } })
    z = delete(t)
    return contains(r.stdout, "tone-ok") or contains(r.stdout, "no-ui")
end function

' The first font fontconfig can see that Studio does not ship, or "". A
' fonts.conf fontconfig cannot parse is DROPPED with one line on stderr and
' the host's own config used instead -- the host's fonts in a figure, with
' nothing said -- so the pin's own claim is asked: EVERY font fontconfig
' sees is one Studio ships. No fc-list, nothing to ask.
function stray_font(p)
    w = process.which("fc-list")
    if not is_string(w) then
        return ""
    end if
    r = process.run({ command: w, args: ["-f", "%{file}\n"], env: p.env })
    mine = p.env.GBASIC_STUDIO_SHARE + "/fonts/"
    for each l in split(r.stdout, "\n")
        if l != "" and not starts_with(l, mine) then
            return l
        end if
    end for
    return ""
end function

' The plan, with every check the machine has to answer made, and a figure's
' home made if it needs one.
function prepared(user)
    os = studio_paths.os_name()
    root = studio_paths.from_os(string(real_path(".")))
    cwd = env("GBASIC_STUDIO_CWD")
    if not is_string(cwd) then
        cwd = root
    end if
    inp = { os: os, args: user, env: launch_env(), root: root, cwd: cwd,
            stdlib_default: stdlib_default(), syntax_default: syntax_default() }
    p = studio_launch.plan(inp)
    if p.refuse != "" then
        return p
    end if
    for each c in p.checks
        ref{file} = c.path
        if not exists(ref) then
            p.refuse = c.message
            p.status = 1
            return p
        end if
    end for
    if p.figure then
        conf = p.env.GBASIC_STUDIO_SHARE + "/fonts/fonts.conf"
        cf{file} = conf
        if not exists(cf) then
            p.refuse = "shoot: no pinned fonts at " + p.env.GBASIC_STUDIO_SHARE + "/fonts -- a figure would use this machine's"
            p.status = 2
            return p
        end if
        t = temp_dir({ prefix: studio_launch.figure_prefix() })
        p = studio_launch.with_figure(p, studio_paths.from_os(string(t)), inp)
        s = stray_font(p)
        if s != "" then
            z = delete_tree(t)
            p.refuse = "shoot: the pinned fonts did not take (fontconfig also sees " + s + "); is " + conf + " valid XML?"
            p.status = 2
            return p
        end if
    end if
    for each d in p.dirs
        persist.ensure_dir(d)
    end for
    return p
end function

' Run the plan as a child and leave with its status. A child that died of a
' signal leaves as a shell would report it, 128 + the signal.
function run_plan(p)
    if p.refuse != "" then
        for each l in split(p.refuse, "\n")
            print to error l
        end for
        exit(p.status)
    end if
    envr = p.env
    for each n in p.unset
        envr[n] = nothing
    end for
    on error goto next
    h = process.start({ command: p.command, args: p.args, env: envr,
                        stdout: "inherit", stderr: "inherit" })
    if error then
        print to error "launch: this gBASIC cannot pass the terminal to Studio (process.start's stdout: \"inherit\", 2026-11-09): " + error.message
        exit(1)
    end if
    on error stop
    s = process.wait(h)
    if p.cleanup then
        fr{dir} = p.figure_root
        z = delete_tree(fr)
    end if
    if s.signal != 0 then
        exit(128 + s.signal)
    end if
    exit(s.exit_code)
end function

' BECOME Studio (gBASIC b25d5622, `process.exec`): the launcher's process
' turns into the plan's command, so a terminal's Ctrl+C and the exit status
' reach Studio as a shell's `exec` gives them -- what `./studio` used to get
' by evaluating `--plan-sh`'s text. A figure's FRESH home must be removed
' when Studio ends, which nothing can do after an exec, so that plan execs
' bash running the same shell text, whose EXIT trap removes it. A refusal
' is said and exits, as `run_plan` does. Not on Windows (`process.exec`
' is not there yet): `studio.cmd` keeps `--run`.
function exec_plan(p)
    if p.refuse != "" then
        for each l in split(p.refuse, "\n")
            print to error l
        end for
        exit(p.status)
    end if
    if p.cleanup then
        process.exec({ command: "bash", args: ["-c", studio_launch.sh_text(p)] })
    end if
    envr = p.env
    for each n in p.unset
        envr[n] = nothing
    end for
    process.exec({ command: p.command, args: p.args, env: envr })
end function

program main(args)
    how = ""
    user = []
    i = 0
    for each a in args
        if i = 0 then
            how = a
        else
            user = append(user, a)
        end if
        i = i + 1
    end for
    ' `--version`: Studio's, and the gBASIC it would run under.
    if count(user) > 0 then
        if user[0] = "--version" then
            line = "gBASIC Studio " + studio_model.studio_version() + " (gBASIC " + runtime().version + ")"
            if how = "--plan-sh" then
                print "printf '%s\\n' " + studio_launch.sh_quote(line)
            else
                print line
            end if
            return nothing
        end if
    end if
    p = prepared(user)
    if p.refuse = "" then
        old = too_old()
        if old != "" then
            p.refuse = old
            p.status = 1
        end if
    end if
    if how = "--plan-sh" then
        print studio_launch.sh_text(p)
    else
        if how = "--run" then
            z = run_plan(p)
        else
            if how = "--exec" then
                z = exec_plan(p)
            else
                print to error "usage: gbasic app/launch.bas --exec|--plan-sh|--run [mode] [home] [folder]"
                exit(2)
            end if
        end if
    end if
end program
