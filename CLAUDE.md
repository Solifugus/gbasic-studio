# CLAUDE.md

Guidance for Claude Code working in this repository.

## What this is

gBASIC Studio — an IDE for gBASIC, written in gBASIC. It is a separate project
from the language, which lives at `~/development/gbasic`. Studio depends on
gBASIC the way any application depends on its runtime; nothing in gBASIC depends
on Studio.

**Read `docs/DEVELOPMENT.md` first for status** (the development log that was the README until release 0.1.0; `README.md` is now for users, and `CHANGELOG.md` says what each release holds). Every phase the plan named is built:
STU-0..STU-6 the MVP, STU-7 and STU-9 the two kinds of exploratory branch,
STU-8 rich viewers and the tabular tier, STU-10 the assistant acting under a
permission model, STU-11 optional git, STU-13 the browser pane and its
right-click menu, STU-14 `.sql` as a document type, STU-15 declarative
templates and the SQL builders, STU-16 the header menus, STU-17 the schema
browser, STU-18 the settings menu, STU-19 Studio's own dark sheet, STU-20 the editor's text size, STU-21 a tab's own menu. The 2x series wired the shell onto the model (2B interactions, 2C a
cold start that reaches a file you can type in, 2D the name field and the
two-click Delete/Close, 2E the run strip and results), and STU-5A' pointed the
panes at the CARET rather than at the last run.

**THE WINDOW IS Qt, AND GTK IS GONE (2026-10-22).** Studio's window runs on
gBASIC's Qt GUI system (STU-22); the GTK shell, its entry point, its display
tiers and the GTK half of `studio_style` were deleted once every GTK feature
had a Qt counterpart with a tier — see "The switch" under the Qt section. The
older per-phase sections further down were written while Studio ran on GTK:
their decisions about `studio_ui`, the model and the SQL path STAND; their
notes on GtkListBox, popovers, CSS providers and `gi` are history, kept for
the measurements in them.

The gutter and the variable inspector DO exist — this paragraph said they did
not for several phases after they were built, which is why the sections below
are the authority and this one is a summary. The gutter marks the parse error
with an icon Studio ships; the inspector is fed by the variable epilogue
(STU-4C) and reads captures through `studio_results`.

## Build & run

There is nothing to compile — Studio is gBASIC source. It needs an interpreter
and gBASIC's standard library, both overridable and both defaulting to a sibling
checkout:

```sh
./studio                       # the window (Qt), home at ~/.gbasic-studio
./studio gui /tmp/demo-home    # explicit mode + home (`qt` means the same)
./studio gui /tmp/demo-home ~/src/proj   # + an existing folder as a project
./studio startup /tmp/probe    # a headless mode; prints the model summary
GBASIC=/usr/local/bin/gbasic GBASIC_STDLIB=/usr/local/share/gbasic/stdlib ./studio
```

An empty home renders `(no workspace open)`; **New Project** opens a window that
asks for a name, a location and which of `main.bas` / `README.md` /
`.gstudio.json` / a git repository to make (only `main.bas` is ticked), and
Create builds the project directory — under `<home>/projects/` unless the
Location says otherwise. **New File** adds more. Closing the window runs
`studio.persist`, which writes the home and captures unsaved buffers as
DRAFTS. `./studio build <home>` still writes a canned workspace headlessly if
you want content without clicking.

TWO ENTRY POINTS: `app/studio.bas` is the window (plus its own test modes —
`probe`, `press`, `reopen`, `tables`, `snippet`, `schema`, `branch`,
`overlay`, `assistant`), and `app/studio_cli.bas` holds the headless
lifecycle and navigation modes (`startup`, `build`, `roundtrip`, `stress`,
`cycles`, `stu1_*`, `stu2_*`), loading no toolkit at all. The launcher routes
by mode.

**THE LAUNCHER IS gBASIC (2026-11-14).** `lib/studio_launch.bas` decides
everything `./studio` used to decide in 198 lines of bash -- the interpreter
and stdlib, the entry point, the environment, a figure's sealed world -- as
ONE pure function from the inputs to a PLAN, for every platform;
`launch_plan` asserts the Linux and the Windows plan from fixed inputs.
`app/launch.bas` carries a plan out. `./studio` (POSIX) and `studio.cmd`
(Windows) only find an interpreter and run `app/launch.bas` from Studio's
directory with `GBASIC_PATH=lib`.

- **POSIX: the launcher BECOMES Studio; Windows runs a child.** `./studio`
  execs `app/launch.bas --exec`, which `process.exec`s the plan's command
  (gBASIC b25d5622; 2026-12-08), so Ctrl+C and the exit status reach Studio
  as a shell's exec gives them -- measured: SIGINT to the job's group ends
  Studio with 130 and leaves nothing behind. The difference from Windows is
  measured, not taste: `process.start` puts the child in a PROCESS GROUP OF
  ITS OWN, so a terminal's Ctrl+C (sent to the foreground group) ended the
  launcher and left the window running as an orphan. Before
  `process.exec`, `./studio` evaluated the `export`s and `exec` that
  `--plan-sh` prints; that text is still made (the launch tiers read it,
  and a figure's plan runs it: its fresh home is removed by an EXIT trap,
  which nothing can do after an exec, so `exec_plan` execs `bash -c` on it).
  **The trap is not enough (2026-12-08):** an MCP client that ends its
  program right after `mcp.close` has gBASIC SIGKILL everything it started
  (`proc_orphans_clear`), the plan's shell before its trap -- one home left
  in /tmp per `mcp_client` conversation, 70-odd found. So the shell writes
  its pid to `<home>/.owner` and every figure launch removes the sibling
  `gbasic-studio-figure-*` homes that are ours and whose owner is dead
  (none without an owner: that is a launch still starting). Signal traps
  in the shell were tried and changed nothing (bash already runs EXIT on a
  TERM); a KILL cannot be trapped. At most the last killed run's home waits.
  `studio.cmd` uses `--run` (`stdout: "inherit"`; `process.exec` is not on
  Windows yet).
- **The shell is generated by ONE quoting rule**, single quotes with `'` as
  `'\''`; `launch_quote` pipes hostile strings through bash and reads them
  back. A figure's fresh home is removed by an EXIT trap, so that plan does not
  exec, as before.
- **A relative HOME is now the user's**, like the folder: the bash launcher
  resolved it against the install tree.
- On Windows the home defaults to `%LOCALAPPDATA%\gbasic-studio`, beside
  gBASIC's own per-user state (PowerShell and cmd set no `HOME`);
  `GBASIC_PATH` is the relative `lib` only, because gBASIC splits that
  variable at `:`; `shoot` and a fresh `mcp` refuse, because a figure's fonts
  are pinned through fontconfig.
- Every path-valued environment variable (`GBASIC`, `GBASIC_STDLIB`,
  `GBASIC_STUDIO_SHARE`, `_VIEWERS`, `_CWD`, `HOME`) and a project's pinned
  `interpreter` goes through `studio_paths.from_os` where it is read. It
  matters most for the interpreter: gBASIC looks a command up on `PATH` when it
  holds no `/`, so `C:\gb\gbasic.exe` as written was not a path at all.

## Tests

```sh
tests/run_studio.sh            # 266 cases, headless; honours GBASIC / GBASIC_STDLIB
tests/run_studio_agent.sh      # 30 cases, headless AND offline (scripted transport)
```

**No tier needs a display.** The window is a RECORD, so `qtshell_shape` and
`qtshell_docs` assert its STRUCTURE with no toolkit at all, and `qtshell_check`
runs gBASIC's own validator over it. Every other Qt tier BUILDS the window for
real under `QT_QPA_PLATFORM=offscreen` and drives it through its own entry
point: `qtshell_open` and `qtshell_reconcile` (a kept editor still holds what
was typed into it), `qtview_probe` (startup, render, a row activated, an edit),
`qtview_press` (every menu item, Save, the run strip, Force Stop, the tab menu,
the zoom ladder AND its keys through `qt.key`, Ctrl+wheel through `qt.scroll`),
`qtview_reopen` (a second launch over a used home — the difference IS the
assertion), and one tier per feature window: `qtview_tables`,
`qtview_snippet`, `qtview_schema`, `qtview_branch`, `qtview_overlay`,
`qtview_assistant`. `qt_shell_pure` and `qt_no_gtk` are the tripwires.

`qt_mode_tier` in the runner is the shape every new one should take: STDERR
KEPT, a `runtime error` there fails the tier (a raise inside a handler exits
0), provider keys stripped from the environment, and a SKIP only on gBASIC's
own "Qt support is not available in this build".

Golden-file based: a driver plus a `.out` of expected stdout, compared
byte-for-byte, so update the `.out` when output changes *intentionally* and say
so. The suite builds the sibling gBASIC first when `GBASIC` points into a source
tree, so an interpreter change is what gets tested rather than a stale binary.
Valgrind tiers SKIP if valgrind is absent.

**PIN THE INTERPRETER WHEN THE LANGUAGE IS BEING WORKED ON IN PARALLEL.**
Studio's suite builds and runs the SIBLING checkout, so a session rebuilding
`~/development/gbasic/gbasic` replaces the binary *under a run in progress* —
and the failures that produces are unattributable. Measured on 2026-10-19:

- a GTK display tier failed once on a Wayland *"Tried to map a grabbing
  popup with a non-top most parent"* while my own Qt probes ran alongside;
- a run died outright with `no gbasic interpreter at ...`;
- `sessions_clean` failed with `timeout: failed to execute process: Permission
  denied`, which is the binary being swapped mid-exec;
- and `results_memory (evict, valgrind)` failed **twice** with valgrind
  reporting `0 errors` and `definitely lost: 0 bytes` — so its
  `--error-exitcode=99` never fired. Alone, the same invocation finishes in
  **7 seconds** against a 900-second budget, and all five valgrind modes pass
  in sequence.

I took the second failure as evidence it was real. **It was not** — the re-run
was exposed to the same rebuild, which is not a second measurement. Seven
compiler processes were live at the time.

The answer is not patience, it is a pinned interpreter, through the override
this file already documents:

```sh
git -C ~/development/gbasic archive HEAD | tar -x -C "$SC/gb"
make -C "$SC/gb" -j"$(nproc)" GBASIC_REVISION="+$(git -C ~/development/gbasic rev-parse --short HEAD)"
GBASIC="$SC/gb/gbasic" GBASIC_STDLIB="$SC/gb/stdlib" \
    GBASIC_SYNTAX_PATH="$SC/gb/editors/kate" tests/run_studio.sh
```

**The revision has to be PASSED.** gBASIC's `--version` names its build
(`0.10.0+9abf381`) by asking git, and an archive has no git — so without
`GBASIC_REVISION` a pinned build answers a bare `0.10.0`, the same as the
installed one, which is how a wrong-interpreter run went unnoticed once.

`git archive` rather than a worktree: no git metadata in a scratchpad, nothing
to go stale, and nothing that touches the other session's tree. It buys a
result nothing can move, no CPU contention with their build, and a KNOWN
interpreter revision behind every number reported. The cost is stated: results
are against their **HEAD**, not their working tree, so re-export when they land
something you need.

**`acts_task` drove a run with a TICK COUNT and not a clock, and that was a
defect rather than flakiness.** `while n < 400` around `tick_run` is not a wait:
400 ticks of a busy loop complete in microseconds, long before a child process
has been scheduled, so the loop fell out with the run still in flight and
`section_output` reported an EMPTY target as though that were the answer. It
flaked for as long as the machine happened to start children fast enough; a
2026-10-19 interpreter rebuild made it two failures in five clean runs. Fixed
with a `monotonic()` deadline, a `sleep(0.0625)` between ticks (the rate the
window's own timer polls at, which is what the comment already claimed) and a
loop condition of `active` — which is what `ui.bas`'s `drive` and `agent.bas`
have always done, neither having ever hung. The backstop SAYS it timed out
rather than printing an empty output: a tier that reports a silent wrong answer
is worse than one that fails. Six consecutive clean runs after.

**And the same defect was in `tests/drivers/sessions.bas`, four times.**
`stop`, `force`, `unresponsive` and `restart` waited five 10ms ticks before
stopping the slow child, under a comment saying output could not be waited for
because a child's stdout is block-buffered — true before `--line-buffered`,
false since. With the gBASIC suite running alongside (load 16) `force` failed
two runs in five: the stop beat the child's first `print`. `settle(sess,
first)` now waits for that line under a deadline and SAYS when it runs out.
`unresponsive` waits for its helper's `READY`, printed once its SIGTERM trap is
set — a stop before that would kill the helper and the case could never reach
`unresponsive`. Five of five for all four under the same load.

Before a release, also run against what users actually have:

```sh
GBASIC=/usr/local/bin/gbasic GBASIC_STDLIB=/usr/local/share/gbasic/stdlib tests/run_studio.sh
```

## Releasing (Studio 0.1.0 prepared 2026-11-30)

Studio is versioned ON ITS OWN (the user's choice): `studio_model.studio_version()`
is the one place, read by `--version`, the MCP server's `serverInfo` and the
CHANGELOG heading; `studio_model.min_gbasic()` is the oldest gBASIC it runs on,
and `app/launch.bas`'s `too_old()` refuses an older one at launch, by name.
`install.sh` installs (PREFIX, DESTDIR, `--uninstall`); the `install` tier
stages one and runs it through its link. `README.md` is for users,
`docs/DEVELOPMENT.md` is the development log, `CHANGELOG.md` the releases.

0.1.0 waits on the gBASIC release after 0.12.0, because Studio uses
`process.run`'s `input:` (2026-11-28), which 0.12.0 lacks -- `too_old()`
PROBES for it, since a development build reports the same `0.12.0` as the
release. To cut it:

1. Raise `min_gbasic()` to that release; the `input:` probe can then go.
2. Date the CHANGELOG heading; check its list against what changed since.
3. Run both suites against the RELEASED gBASIC as installed, not a checkout.
4. Tag `v0.1.0` (signed, as gBASIC tags) on master, and push the tag.

## Architecture

```
app/studio.bas   the window: wires handler records (`qt_wire`), owns the
                 callback-scope global `G`, runs the poller, and holds the
                 window's own test modes. The ONLY place a handler is attached
app/studio_cli.bas the headless lifecycle/navigation modes; loads no toolkit
lib/studio.bas          app lifecycle over the model (launch/create/open/shutdown)
lib/studio_model.bas    workspace / project / session / settings schema
lib/studio_docs.bas     document manager: open, dirty, save, close, external change
lib/studio_sections.bas execution sections with stable ids — over source_outline
                        for gBASIC, over studio_sql for a .sql document; the
                        id matching below the candidates is the same either way
lib/studio_sql.bas      STU-14 where one SQL statement ends and the next
                        begins: a SCANNER, not a parser, plus the two shallow
                        facts (verb, object name) that section identity and the
                        destructive-statement arm need — and the program one
                        cell becomes, handed OPEN to studio_session to close
lib/studio_session.bas  replay-first execution in a child interpreter, 8 states.
                        `run` materializes a gBASIC section with its prefix;
                        `run_program` takes a program Studio generated whole (a
                        SQL cell, which runs alone). Everything after the launch
                        is the same code for both
lib/studio_results.bas  durable per-run results, retention, truncation, standing
lib/studio_ui.bas       what an interaction MEANS — the browser/tab row models and
                        one function per interaction, over plain data, no toolkit
lib/studio_branches.bas STU-7 state-only branches: a tree of alternate
                        continuations, each a set of BINDINGS replayed over
                        identical source; anchored to its shared ancestry
lib/studio_viewers.bas  STU-8 library-registered rich viewers: declarative
                        `.viewers` sidecars, read and never evaluated
lib/studio_schema.bas   STU-17 what the database says about itself: the
                        question Studio asks each driver, and the answer in one
                        shape. Three implementations because the catalog is a
                        dialect matrix — and a BLOCKING child with a timeout,
                        not a run, because there is no cell to file it against
lib/studio_templates.bas STU-15 declared text with `{{holes}}` in it, off a
                        four-layer search path — the same shape as the viewer
                        registry, read and never evaluated, substituted in ONE
                        pass. New Project's boilerplate is its first consumer
lib/studio_table.bas    STU-8 the tabular tier: what is a table, and where its
                        rows come from (a capture sample, or a fetched export)
lib/studio_overlays.bas STU-9 code-overlay branches: per-section replacement
                        text, stamped with the canonical fingerprint it was
                        written against; projected, never written to the .bas
lib/studio_git.bas      STU-11 optional git over `process.run` — found by
                        `process.which` (never by running it). The old reason
                        given here — that a raise cannot be caught — is FALSE;
                        see "gBASIC CAN catch a raise" below. `which` is still
                        right, because "is git installed?" asked by running it
                        is the wrong question however it fails
lib/studio_projects.bas  ONE project's state in a file of its own —
                        `<home>/state/<key>.json`: section anchors, the branch
                        tree, the overlays. Keyed by the project's IDENTITY
                        through the shared `studio_model.path_key`
lib/studio_projfile.bas  the project's OWN file, `.gstudio.json` — DECLARED,
                        small, hand-edited, committed, and IN the project
                        directory: a stable id, an ignore list, and which
                        gBASIC this project runs under. The exact opposite of
                        studio_projects, which is why they are two libraries
lib/studio_drafts.bas   unsaved buffers across a close; conflict-aware, keyed by
                        a hash of the text the buffer was based on
lib/studio_history.bas  the semantic action log — a closed vocabulary, bounded
                        by compaction into per-kind rollups
lib/studio_tools.bas    the semantic tool surface: STU-6 reads plus STU-10 acts,
                        every one of them a call into studio_ui — one gate
                        (`invoke`), which decides permission before dispatching
lib/studio_permissions.bas STU-10 tiers (read/local/external), policies
                        (auto/confirm/deny), and scope composition. Scopes
                        NARROW; they never widen
lib/studio_teaching.bas STU-10 pointing at the window by stable widget name —
                        cues over plain data, drawn by the renderer
lib/studio_secrets.bas  STU-10 credential storage: AES-GCM, key from the
                        environment and NEVER written to disk. STU-14 made it
                        the first place a `.sql` run looks for a database
                        password, under `db:<connection name>`
lib/studio_providers.bas STU-10 selectable providers; credential from the secret
                        store first, environment second, and it says which
lib/studio_agent.bas    the agent over llm.bas — orientation (STU-6) and acting
                        (STU-10); transport injectable, so the whole path is
                        testable with no network
lib/studio_shell_qt.bas the window as DATA: `window_for(app)` is a pure
                        function from the model to the record `qt.open` reads,
                        plus the second windows (New Project, the grid,
                        snippets, schema) and the teaching map. No `qt.` call
                        — tripwired — so its shape is testable with no Qt
lib/studio_view_qt.bas  what is IN the window right now: `render` and
                        `render_run`, every line a `qt.` call and not one a
                        decision. Separate from the shell because the shell
                        has to stay reachable from a machine with no Qt
lib/studio_shots.bas    a book figure as a SCRIPT of Studio's own tool calls:
                        the whole script checked before anything runs, the
                        frame verbs, a capture's part by its caption name.
                        Toolkit-free; `app/studio.bas`'s `shoot` mode is the
                        adapter
lib/studio_mcp.bas      `./studio mcp`, the protocol half: a request line
                        decided, the tools offered under a policy, the reply,
                        and the session recorded as a shot script.
                        Toolkit-free; the `mcp` mode is the adapter
lib/studio_launch.bas   how Studio starts, as a plan for every platform;
                        app/launch.bas carries it out. Toolkit-free
lib/studio_kernel.bas   a LIVE session: one `gbasic --kernel` child per
                        document, kept between runs, and the ledger of what
                        each section was when the session ran it. Toolkit-free
lib/studio_find.bas     Find and Replace's engine: Notepad++'s three modes
                        compiled to one PCRE2 regex, matches as caret
                        ranges, replacements, Find in Files' walk. Toolkit-free
lib/studio_data.bas     a LARGE data file read a window at a time: its shape
                        guessed, an index built in timer-sized steps, what
                        will not parse found on the way, and edits as an
                        overlay saved through a stream. Toolkit-free
lib/studio_xml.bas      a LARGE XML file's markup checked and located: a
                        scanner with a stack of open elements, recovering
                        after a fault, the stack kept before every block.
                        Toolkit-free
lib/studio_fixed.bas    a FIXED-WIDTH file's layout: guessed by a column
                        profile of samples across the file, read and
                        checked by it, corrected at a column. Toolkit-free;
                        proposed to gBASIC for `ari_discover` or the stdlib
lib/studio_workflow.bas the workflow engine's first slice: a pack read as
                        DATA (share/packs/<id>/pack.json), instances per
                        workspace, records, gates checked by the pack and
                        decided by the person. Toolkit-free
lib/studio_paths.bas    a path from the OS in Studio's one inside form (`/`),
                        and "is this absolute" for drives and shares -- the
                        boundary on Windows. Toolkit-free
lib/studio_lesson.bas   a teaching lesson in a gBASIC file: the @ markers,
                        the student edition (built by removal, then checked
                        for leaks), and the program that runs one exercise's
                        checks. Toolkit-free
lib/studio_style.bas    the spacing unit, the dark and PRINT palettes and the
                        one Qt sheet both render through (`sheet(p)`), and the
                        decisions that follow the theme. Toolkit-free
share/                  the .desktop entry, the hicolor icons, the licence
                        texts New Project can write, and the fonts a figure is
                        drawn in (see share/README, share/licenses/README and
                        share/fonts/README)
```

**The interaction rule (STU-2B), which later phases must follow.** A signal
handler is an ADAPTER: read one plain value off the widget, call one
`studio_ui` function, ask for a redraw. Nothing else. Every decision lives in
`studio_ui` as an ordinary function over plain data that `tests/drivers/ui.bas`
calls directly, so the untestable surface is only the widget-to-value read —
which the Qt tiers cover by driving real signals offscreen. **Logic in a
handler is a design failure, not a testing inconvenience.**

Two consequences worth knowing before you touch the shell:

- `studio_ui.nav_rows` produces the browser rows ONCE, and the renderer and the
  click dispatcher consume that same array. Deriving rows twice desynchronises
  the moment the filesystem changes between a render and a click.
- **A project's state lives in its own file**, `<home>/state/<key>.json`, not in
  the session record. One record holding every project's anchors at once grew
  with every project ever opened and never shrank, and put the state that is
  obviously about ONE project somewhere it could not be found, inspected or
  deleted on its own. It is NOT in the project directory: this is derived,
  personal and sometimes large — anchors that only mean anything beside this
  home's results, a branch tree that is an experiment in progress.
- `studio_model.path_key` is shared by `studio_projects` (keyed on a project
  path) and `studio_results` (keyed on a document path). Two copies of a hash
  are two things that can drift into producing different filenames for one
  input; `studio_results._key` now delegates, and the implementation moved
  verbatim so existing stores keep their names.
- The state is cached on `app.pstate`, flushed by `studio.persist` AND on a
  project switch — `project_state` writes the outgoing one on its way out,
  because a switch is exactly when those anchors would otherwise be dropped on
  the floor. It is deliberately NOT written per mutation: the section fold runs
  at cursor-move rate. Same in-memory-until-exit behaviour it had inside the
  workspace; only the file changed.
- `studio_projects.key_for(path, stable_id)` takes the project's IDENTITY, and
  never `proj-N`. That id is minted from a per-workspace counter, so closing a
  project and reopening it mints a different one and orphans the state — the
  same defect keying anchors by `doc-N` produced. The stable id out of
  `.gstudio.json` survives the project MOVING; the path is the fallback when
  there is no project file, and survives everything but a move. The id still
  goes through `path_key` rather than being used raw as a filename: it is
  hand-editable text, and a `/` in it would otherwise choose where the state
  lands.
- **Everything below `key_for` takes the KEY, not the path.** `studio_projects`
  does not know what a directory is; `studio_ui.project_state` is the single
  place that resolves identity, because it is the one caller holding both the
  path and the project file. The store compares keys and never interprets them.
- **Adding a project file CHANGES the key, so the anchors have to be carried.**
  `studio_ui.add_project_file` re-files the state under the new key
  (`_refile_state`) — from memory when the project is the loaded one, from the
  old file otherwise, and not at all when there is nothing to carry. Without it
  a button whose whole promise is "this changes nothing about your code" would
  silently renumber every section in the project: `ui_projfile` was written to
  fail first and did, `sec-3,sec-1,sec-2` coming back as `sec-1,sec-2,sec-3` —
  the STU-3 misattribution re-entered through a new door. The old state file is
  LEFT behind, like the workspace migration, because until the next save it is
  the only copy and there is no undo for that button.
- A document under NO project (opened by path, nothing adopted) has no key. Its
  state lives in memory and is not persisted, rather than being invented a home.
- **`.gstudio.json` — Studio never creates it except when explicitly asked.**
  Not on Open Folder, not on New Project unless the box is ticked, not on save,
  not on exit, not on first run. One button (`Project File`), one function
  (`studio_ui.add_project_file`), one writer (`studio_projfile.create`). That
  is the whole answer to "other IDEs put their own metadata in my project": a
  file that exists only because somebody pressed a button cannot arrive
  uninvited, and one that arrives any other way has broken the promise however
  small it is.
- **Open Folder never writes anything, ever.** It READS the project file —
  `spec.name` is how two checkouts both called `src` get different names in the
  browser — and that is all. The name lands when the folder is OPENED, so
  editing it in the file shows up the next time you open the project rather
  than mid-session.
- **It is the one dotfile the browser shows** (`studio_ui.hidden_entry`). Hiding
  a file you were asked to consent to is how it becomes uninvited metadata
  again, and it is meant to be hand-edited, which a browser that will not show
  it makes needlessly awkward. `.hidden` is in the `mkproj_ui` fixture so the
  assertion is about `.gstudio.json` and not about dotfiles generally.
- `create` REFUSES over an existing file rather than merging into it. Studio
  does not know what else a hand-edited file holds, and a rewrite that dropped
  somebody's key would be the same complaint arriving by the back door.
- What it writes is MINIMAL: the id, the name, an empty `ignore`. `interpreter`
  and `stdlib` are OMITTED rather than written empty — an empty string in an
  interpreter field reads as a claim ("no interpreter"), not as an absence.
- The id is `gsp-<hash of where>-<when>`, minted once and never derived again.
  Opaque on purpose: an id you can read as a path invites the reading that it
  goes stale when the project moves, which is the one thing it exists not to do.
  `mint_id` takes the stamp as a PARAMETER (the `clock_fixed` seam) so a golden
  can hold an id's shape (`studio_projfile._shape` → `gsp-#-#`) without holding
  the second it was minted in.
- **A newer `schema_version` means read NOTHING out of it**, not "read the
  fields we still recognise". Half-honouring a file that means something else
  now is worse than not honouring it; the state store takes the same line.
  `present` (the file is there) and `status` (Studio can use it) are separate
  for exactly this: a corrupt or future file is present, so "add one" still
  refuses, and unusable, so nothing is read out of it.
- Every field is guarded by type (`_string`, `_strings`). It is hand-edited, so
  `"ignore": "build"` — a string where an array belongs — will happen, and it
  must not raise inside a redraw.
- The ignore list matches a NAME, at any depth, in two forms and no more: an
  exact name, and a `*` prefix matching a suffix (`*.o`). The browser filters
  `filetree.flatten` rows by name, so a path-anchored rule would be a second
  mechanism pretending to be the same one — and a pattern language nobody can
  predict the behaviour of is worse than one that plainly does two things.
- **The project file is NOT cached.** `nav_rows` and `project_state` read it
  where they need it. `nav_rows` already calls `filetree.scan` on every redraw,
  so one small file is inside the noise, and no cache means hand-editing
  `.gstudio.json` takes effect on the next redraw with no invalidation rule to
  get wrong. Contrast `gitstate`, which is cached because detection FORKS.
- The two pin fields are named after the two things `./studio` itself sets:
  `interpreter` is the binary, `gbasic_path` is GBASIC_PATH for the child.
  Calling the second `stdlib` would have been a small lie — a project with its
  own `lib/` needs both entries on that path, and that is the more useful thing
  to be able to say.
- A pinned `gbasic_path` REPLACES `GBASIC_PATH` in the child rather than
  prepending to it. A pin the ambient environment can reach around is not a pin — and the
  child otherwise inherits Studio's own `lib:`, putting THIS repository's
  libraries on the search path of the user's program. It goes through
  `process.start`'s `env`, which MERGES over the inherited environment, so
  nothing else about the child's world changes.
- `session.env` is `nothing` and not `{}` when nothing is pinned:
  `process.start` validates the `env` option whenever the key is PRESENT, and
  `nothing` is not a record, so passing it always would raise on every run that
  pins nothing — which is nearly all of them. `_launch` builds the options
  record and adds `env` only when there is one.
- `studio_projfile.read_spec`, not `read`: gBASIC has a `read` builtin, and a
  library function shadowing one earns a note on STDERR at every load. Several
  golden tiers capture stderr, so that is eleven failing tests and not a style
  question — which is exactly how `tool_call` was found.

### Several workspaces (2026-12-06, step 1 of docs/ROADMAP.md)

A WORKSPACE is the work you come back to: roots (still `projects` in the
record) and, later, loose files, with its OWN tabs and its own place in each
file. Step 1 is the model, the migration and the derived focus; the browser
over every root and the drop-down come next.

- **`session.workspaces` and `session.documents`.** The buffer set is the
  SESSION's, not a workspace's: a file open in two workspaces is one document
  (`studio_docs.open` reuses by path), so the same unsaved text shows in both.
  A workspace's `tabs.open` names documents by id with ITS caret and scroll;
  `studio._fold` copies the live caret into the active workspace's tabs (on a
  switch, `persist`, `create_workspace`) and `_enter` puts the arriving
  workspace's carets onto the documents. `app.model.workspace` is still the
  one in front, live; `model.workspaces` holds all, the active entry kept
  current by `set_workspace`.
- **Tabs are added in `studio.open_file` and removed in `close_document`**,
  the only two doors (every open and close goes through them). A document
  another workspace still has open is not closed: `closed-here` removes this
  workspace's tab and keeps the buffer.
- **The first workspace of a home adopts what was open with none**, so
  creating it hides nothing; a later one starts with no tabs.
- **Migration** (`studio_model.workspace_from_v1`): a session's single
  `workspace` (or, older, `workspaces/<id>.json`) becomes the first
  workspace; EVERY open document becomes a tab, including those the old
  project filter hid; drafts restore by path as before. The old
  `session.json` is copied ONCE to `session-v1.json` and never rewritten.
  `ui_wsmigrate` covers a shown tab, a hidden one and a draft across two
  launches; `ui_workspaces` is the shared-buffer acceptance test.
- **There is no active project (step 2).** Every root is on show at once,
  each opened and closed on its own (`nav.open_roots`, by root ID -- apart
  from `nav.expanded`, by path, because one folder can be a root here and a
  subfolder of another root, and opening one must not open the other;
  `ui_project` holds that). A root is added open. Loose files
  (`ws.files`, Add File… -> `studio_ui.add_loose_file`) sit after the roots
  and can be taken out ("Remove from workspace"). The "Workspace:" heading
  row is gone (the drop-down names the workspace). Header items that need a
  root -- Remove Folder (was Close Project), Add Project File -- act on
  `studio_ui.root_in_focus`: the root holding the last selection or
  activation. An old record's `active_project` opens that root on load and
  is dropped. `ui_roots` is the browser acceptance test. Git follows `nav.focus_path` -- set by a tree selection
  (`set_selected_path`) and by activating or opening a document -- through
  `studio_ui.focus_dir`, a file's own folder since one root may hold several
  repositories. New File / New Folder: the selected folder, else the active
  file's folder (`target_dir`), filed under the root holding the new path.
  `studio_ui.work_dir` (was `active_project_path`): the root holding the
  active document -- what an assistant's relative path and Find's default
  folder mean, and deliberately NOT the tree selection. Open Folder selects
  the folder it opened, which is what moves Git to it.
- **A file's PROJECT (its identity, `project_path_for`), in order:** (1)
  the nearest folder holding a `.gstudio.json`, no higher than the
  outermost root of any workspace holding the file; (2) EXISTING WORK WINS
  -- the nearest folder at ANY height whose saved state already holds this
  file's sections, the in-memory state first, then `<home>/state`; (3) for
  a file with no work anywhere, the outermost root. So changing a folder
  list cannot strand work: `ui_nested` (a project's `src/` as a root
  elsewhere), `ui_nestedgrow` (src/ first, its parent added and removed;
  and work filed under a parent that is then removed). Under a rule from
  the roots alone, adding the parent hid the branch and overlay and a
  relaunch renumbered the ids (measured). Steps 2-3 read state files, so
  their answer is cached per document (`app.projfor`) while the set of
  roots is unchanged; step 1 is stats and asked every time. The cost: two
  nested roots without a project file are one project for a new file.
- **The drop-down (step 3)** is a `choice` at the top of the Files pane
  (`ws_pick`), where the heading row was; the renderer fills it with
  `ui.options` only when the names change and writes the one in front only
  when it is not showing -- both echo back as `changed`, which the handler
  ignores under `G.redrawing`. It switches by INDEX; names are kept unique.
  The Workspace menu: New (the name field, else "Workspace N"; starts
  EMPTY), Rename, Switch Workspace… (Ctrl+Alt+W: focuses the picker and
  opens its list), Remove (ARMED, the Delete rule; the only workspace is
  kept), Show Kept Drafts. Headless: `ui_wsmenu`; window: `qtview_workspaces`.
- **Removing a workspace never loses typing.** A document only it had open
  is closed; one with unsaved text is first written by
  `studio_drafts.keep` to `<home>/drafts/kept/<time>-<name>/<file>` with a
  `FROM.txt` naming where each came from -- never swept -- and if that
  write fails the removal is REFUSED (`remove-draft-failed`). Show Kept
  Drafts adds that folder as a root. A document another workspace has open
  stays open there.
- **A SWITCH PUSHES CARETS INTO THE EDITORS.** A file open in both
  workspaces keeps ONE editor (its page is named after the document), still
  holding the caret of the workspace left; `qt_ws_arrive` puts each tab's
  remembered caret back, or the caret poll would read the old one into the
  model. `qt_ws_leave` syncs text and caret first.
- **A STALE EDIT-LOG MIRROR CORRUPTED THE MODEL, found by the window tier.**
  Switching to a workspace without a file DELETES its page; opening it again
  builds a new editor under the SAME name, with a new edit log -- and the
  mirror (`G.mirrors`, keyed by page name) from the old widget had the new
  log applied to the OLD text: the model gained a doubled line while the
  editor showed the right one, so Save would have written it. Single
  workspaces never met it (a reopened file mints a new document id).
  `qt_live_mirrors` drops every mirror whose page is gone after each full
  redraw. `qtview_workspaces` asserts the model equals the editor there, red
  without the fix -- but only with unsaved typing made before the switch,
  which is the realistic case.
- **`qt_wired` is a tripwire**: every menu and context item in studio_ui's
  vocabulary must have a handler in `app/studio.bas`. Add File… and the
  loose file's "Remove from workspace" shipped dead for one commit; nothing
  else could see it.
- **The open list could not be LOOKED AT on the desktop.** Launched from a
  background process, the window is not made active by KWin, and a Qt
  drop-down list that cannot grab the pointer closes before it is mapped
  (polled for 15 s: never viewable). So the list's scrolling on a real
  screen is a person's check; offscreen, the keys (F4 opens it; Home, End,
  arrows step through 42) are asserted. `./studio showcase <home> ""
  01_sections.gbas "" workspaces` sets up 41 workspaces and opens the list a
  second after the loop starts (`G.list_in`).
- **Not yet:** Find's "all open files" still means every buffer, not this
  workspace's tabs (Matthew: leave it; a "current workspace tabs" scope is
  a separate decision).

### One unit in the window: the workspace; New Project makes one (2026-12-07)

Matthew: projects and workspaces were confusing -- "it needs to be clear and
intuitive in the interface". The WORKSPACE is the one thing you work in,
switch between, and the agent's arena; "project" means only the folder New
Project sets up (main.bas, README, git, a licence).

- **There is no Project menu.** Workspace: New Project…, Add Existing
  Project or Folder… (Ctrl+Shift+O), Remove Folder from Workspace (the
  folder holding the selection), New Workspace…, Rename / Switch / Remove,
  Open Samples, Show Kept Drafts. File: Open File… (Ctrl+O), New File /
  Folder, Open Data File…, Rename / Delete, **Add .gstudio.json to Folder**,
  Reload, Close Tab, the exports. The teaching cue is `workspace_menu`.
- **New Project asks "Open in": a new workspace (the DEFAULT -- "not always
  but usually") or this workspace** (`place`, radios; `studio_ui.places`).
  A new workspace is named after the project (`_free_workspace_name`: "Alpha
  2" when "Alpha" is taken). When the current workspace is EMPTY the project
  goes into it whatever was chosen (a new one would only leave an empty one
  behind), and an empty workspace still called "Workspace N" takes the
  project's name. `main.bas`, when made, opens in a tab. The form field is
  `place`, not `where` (G-SQL's word).
- **The default location is the Default Project Folder setting**
  (`settings.projects_dir`, `~/projects`; Settings > Default Project
  Folder…, a chooser). Never Studio's own home any more. **The window tiers
  that press Create with the defaults (`press`, `cold`) set it to their own
  scratch home first** -- otherwise a test would write into the person's
  real ~/projects.
- **Open File…** (`studio_ui.open_file_at`): a file under a workspace folder
  opens where it is; one outside them all is added beside them as a loose
  file ("opened", not "added", the second time). **A link in the Assistant's
  transcript** (`open_link`) opens a file the same way, or adds a folder.
  The assistant tiers scrub the project path out of the transcript, which
  now carries it in its links.
- `ui_newprojws` decides it headlessly; `ui_openfile` covers Open File… and
  the links.
- **An agent adds to ITS workspace (2026-12-08)**: the bridge lists
  `new_project` and `add_folder` (`studio_mcp._change_tools`). With
  Settings > Let AI Change the Workspace (`settings.ai_change_workspace`)
  OFF, the PERSON IS ASKED (`qt_ai_ask`, the same day: Matthew's agent made
  a project and could only tell him to add it himself): a small ordinary
  window (`studio_shell_qt.ai_ask_window`, the act in words from
  `studio_ui.agent_ask_text`) with Allow, Don't Allow and Always Allow
  (which turns the setting on, `agent_answer`); closing it is Don't Allow
  (`qt_ai_ask_tick`). The session's reply is DEFERRED -- `qt_ai_call`
  answers "" and `qt_ai_answer` writes it -- one question at a time, a
  second refused while one waits, and a session that closes takes its
  question with it. Not a modal: the request arrives in a socket watcher.
  Codex gets `tool_timeout_sec=900` (its MCP default is 60 s). With the
  setting ON it just acts. `studio_ui.agent_act` decides: New Project's own
  plan, ALWAYS "this workspace" (an agent never makes another -- Matthew:
  "an agent lives within a given workspace"), or Add Folder…. The window
  (`qt_ai_do`) does the act with the session's workspace in front and puts
  the one on screen back, so the window does not jump; the status line says
  "an AI session made/added ...". The bridge's instructions tell the agent
  to use `new_project` rather than make a folder itself, and not to go
  around a no. `qtview_bridge`: Don't Allow, closed, Allow into A while B
  is on screen, Always Allow, B untouched, a nameless project refused.
- **Add Existing Project or Folder… and Remove Folder from Workspace are in
  the Workspace menu** (2026-12-08; Matthew looked for "add project"
  there), beside New Project….

### Workflows: the first slice (2026-12-08, docs/workflow_engine.md)

Matthew: "if the designs ... are ready then why not begin". The test the
plan named: an Application Development workflow with Discovery, Scarecrow
and Evaluation, worked by the Assistant, to compare with plain chat.

- **The pack is data**: `share/packs/appdev/pack.json` -- record kinds
  (each with its statuses and labels), phases (objective, guidance for the
  worker, authority, a gate whose `requires` are counts of records of a
  kind, optionally in a status, `min` or `max`). `studio_workflow.check_pack`
  refuses a malformed one by name; `shipped()` is a closed list.
- **The engine keeps the state**, `<home>/workflows/<key of ws id>.json`
  (persist, written on every change): instances with their phase, state
  (active / waiting / done), records `{ id r-N, kind, text, detail,
  status, phase, by, rev }`, the waiting gate and a log. A gate asked for
  is CHECKED against the pack (`unmet`, every missing thing named), then
  WAITS; the person approves (next phase, or done after the last) or sends
  it back -- a reason required, kept as `sent_back` and carried into the
  next message. Every decision is a `decision` record.
- **The Workflow tab**, after the Assistant's (`ws.workflow { open, front,
  shown }`, absent until used, so no migration): a picker, the workflow as
  Markdown (`studio_workflow.describe`), and Needs You -- the summary, a
  reason box, Send Back and Approve -- only while a gate waits. Continue
  sends `work_message` (phase, objective, guidance, authority, gate, what
  was sent back, the tools) to the Assistant as an ordinary message. The
  notebook's pages are documents, then Assistant, then Workflow:
  `studio_ui.front_page` / `select_page`. Menu: Workflow > New Workflow…
  (asks a name), Show Workflow, Close Workflow Tab.
- **The agent's tools** (`studio_mcp._workflow_tools`): `workflow` (read,
  with the work message while active), `workflow_record` (add, or change by
  id), `workflow_gate`; allowed whenever a session may connect, as
  show_code is -- they change Studio's records, never files. Answered on
  the session's own workspace; only the workflow store is copied back into
  the window (`qt_ai_workflow`). `propose_workflow` is a CHANGE tool: asked
  in the window, as new_project is, unless Let AI Change the Workspace is on.
  With several workflows in progress a call without an id is refused,
  naming them. `studio_workflow.lookup`, not `find`: gBASIC has a `find`.
- `ui_workflow` (headless: every gate, refusal, send-back, relaunch,
  proposal, page), `qtview_workflow` (the tab's buttons, Continue to the
  Assistant), `qtview_bridge` (the tools through a real client).
- **The next step, said (2026-12-10).** Matthew, running Terminal BBS
  through it: "the user needs better hand-holding through the process".
  The tab's top line is ONE thing to do now (`studio_ui.workflow_next`):
  the phase to start (Step N of M, its purpose, press Continue), the
  Assistant working, the Assistant STOPPED (it may be asking you
  something), sent back (Continue takes up your reason), your decision
  (Approve or Send Back), finished -- and the button it means is lit
  with the teaching cues' `emphasis`. "Stopped" is told from "not
  started" by `inst.continued`, the phase Continue was last pressed in
  (`studio_workflow.note_continued`; a decision clears it). The phases
  are a numbered list, each with its objective, the one in force marked
  "now". When an AI session asks for a gate in the workspace in front,
  the Workflow tab comes forward on that instance
  (`workflow_gate_asked`); behind, the status line says which workspace
  (`ai-workflow-gate-behind`). Continue stays a press (Matthew's choice).
- **The end said (2026-12-11).** Matthew, after Terminal BBS's
  Evaluation: it "came to a stop but I am not sure why or what the
  status is" -- his Approve at the last gate had finished the workflow,
  three seconds after Codex asked, and nothing said that. Now the last
  gate's button reads **Approve and Finish** (`workflow_approve_label`)
  and its step says there is no phase after it; Finished lists what came
  out (`studio_workflow.outcome`, the kinds a pack names in `outcome`)
  and lights **Start the Next Round** (`workflow_next_round`): a new
  instance of the pack, "<title> (round N)", its idea carrying what the
  last built and its backlog. And Codex had drafted Evaluation's backlog
  with "no hands-on feedback recorded yet": appdev's Evaluation gate now
  requires a `feedback` record, and its guidance says feedback is only
  what the person said or did. `ui_workflow`, `qtview_workflow`.
- **A REDRAW THAT RAISED FROZE THE WINDOW (2026-12-10).** Matthew's
  Studio stopped answering clicks, then died: the Workflow picker was an
  empty list while `app.qt_wf_sig` said it was filled, so `ui.write`
  raised ("has no choice `Terminal BBS`"), the raise left `qt_redraw`
  with `G.redrawing` still true -- every handler then returns at its
  guard -- and a half-done redraw left an editor unbuilt that the
  caret poll then read, killing the loop. The way the picker emptied was
  NOT reproduced. Now: the picker's list is filled again whenever it
  does not show the instance (`render_workflow`); `qt_redraw` catches a
  raise from `render`, says it on stderr and the status line, and lets
  the guard go; the caret poll skips an editor that is not there.
  `qtview_workflow` empties the picker under its signature and redraws,
  red without the refill (and then the status line names the raise).
- **Not yet:** the comparison with plain chat (Matthew's to run); a
  Workflows heading in the Files pane; Needs You across workspaces;
  translating a phase's authority into the CLI's allowed tools; pack logic
  in a child process; the later phases and the other packs.

### The Assistant: a centre tab, one conversation per workspace (2026-12-06)

`lib/studio_assistant.bas` (toolkit-free) holds the conversations and the
requests in flight; `studio_ui` the presses; the window a centre tab.

- **A REQUEST IS A CHILD PROCESS**, started with `cwd:` the request's own
  working directory (`studio_ui.work_dir` at send time) and polled on the
  window's tick like a run. Its record carries the workspace id and the
  directory from the moment it is sent, so a reply is filed in the
  conversation that ASKED, whichever workspace is in front when it arrives
  (`ui_asstwo`: A sends, B sends, B's reply released first, then A's; red
  when a reply is filed under the workspace in front). The child is
  `app/assistant_child.bas` (one `llm.chat` through `studio_providers`, ONE
  JSON line out); `GBASIC_STUDIO_ASSISTANT_CHILD` replaces it -- the tests
  use `tests/drivers/stub_assistant.bas`, which waits for a release file per
  request (`GBASIC_STUDIO_STUB_GATE`) and quotes the `WHERE.txt` of its
  working directory by a RELATIVE path, which is the cwd proof (gBASIC has no
  cwd builtin). The child gets absolute paths and `GBASIC_PATH=<root>/lib:<stdlib>`,
  `<root>` being `GBASIC_STUDIO_SHARE`'s parent: it runs elsewhere.
- **Stored per workspace** at `<home>/assistant/<key of the ws id>.json`,
  written on every message. A user message keeps `sent` -- Studio's context
  (workspace, folders, open files, working directory), each attachment and
  the text, exactly as the model got it; the history sent is those, with
  consecutive user turns joined (a request that got no reply would leave
  two in a row). A message whose child died with Studio says so on the next
  launch. No tools in the child: they come with the MCP bridge.
- **The tab**: `ws.assistant { open, front }`; the page comes AFTER the
  documents' (`tab_rows` is still documents only; `select_page` maps the
  last index to the Assistant), and the active document stays the one the
  panes follow. Its buttons' handlers are injected into the page when it is
  built (`app.qt_assistant_handlers`, by page NAME in `editor_handlers` --
  which matched pages to rows by position and gave up when the counts
  differed). The composer is one widget, so each workspace's unsent text is
  kept on a switch (`studio_assistant.draft`).
- **"Where was I?" moved into the tab** and the side Assistant pane went: it
  is the old in-process ask with read-only tools (blocking, as it always
  was), filed in the conversation as an exchange "asked in Studio".
- **Attach to Assistant**: the active file (its buffer, unsaved text
  included), a file from anywhere (a chooser), a file row's menu, or the
  RESULT under the caret's section (its output and tables, as the blocks
  show them). A SNAPSHOT, capped at 64 KB. ONE TRAY PER WORKSPACE, like its
  unsent text (Matthew, 2026-12-06; it was one tray for the window for one
  commit): an attachment waits in the workspace it was attached in and goes
  with the next message sent there, never another's (`ui_asttray`). A file
  from anywhere still comes in through Attach File…. The composer shows the
  tray exactly as it will be sent; attaching brings the tab to the front.
- `qtview_assistant` drives all of it in the window (held reply, two
  workspaces, drafts, attachments, Where was I? offline) and the teaching
  cues after it.

### The Assistant on Claude Code (2026-12-06, a prototype)

Assistant > Answer with Claude Code (`settings.assistant_backend`,
"provider" by default) makes a request `claude -p --output-format
stream-json --verbose --permission-prompts none` with the message on stdin
(`studio_assistant._send_claude`).

- **One CLI conversation per workspace**: `conv.cli { session, cwd }`,
  persisted with the conversation (`open_conv` dropped it once, and a
  follow-up after a relaunch forgot everything -- `ui_astcli` caught it).
  The first request `--session-id <uuid4>`, every later one `--resume`,
  ALWAYS from `cli.cwd`: the CLI keeps sessions per directory, so the
  directory is bound when the session starts, whatever the active file is
  later. One request at a time per workspace (`assistant-busy`). A first
  request that dies before the CLI's `init` clears the session, so the next
  starts one rather than resuming nothing.
- **Studio's tools**: ALWAYS, in the window (2026-12-08; they were gated
  on Let AI Sessions Connect, and Matthew's agent had none), as
  `--mcp-config` running `<root>/studio bridge <home> --workspace <ws ID>`
  (the window binds by name OR id -- the live run found it bound by name
  only) with `--allowedTools mcp__studio`. The bridge carries the WINDOW'S
  KEY (`app.bridge_key`, minted per launch, never written) in
  `GBASIC_STUDIO_BRIDGE_KEY` -- the environment, not the command line --
  and says it in its hello; a keyed session is the Assistant's own
  (`s.own`) and is accepted whatever the setting, any other only while it
  is on. Sending starts the listener (`qt_ai_own_listen`); turning the
  setting off closes the OTHER sessions (`qt_ai_stop_others`) and the
  listener only when none of the Assistant's own is connected. A test mode
  that sends must `qt_ai_stop()` before it returns: a live listener keeps
  the process waiting (found as a 90 s hang in `qtview_assistant`).
  Headless (no key), the setting still decides (`studio_ui.assistant_tools`).
  `qtview_bridge`: a keyed client survives the setting going off, an
  unkeyed and a wrongly keyed one are refused while it is off.
- **Claude Code's own commands** (2026-12-08, measured live first):
  a message that STARTS with `/name` (`studio_assistant.slash_command`; a
  path like `/home/me/x.bas, ...` is not one) is sent exactly as typed --
  no context, no attachments, the tray kept for the next message -- since
  `claude -p` runs a command only when the prompt starts with it.
  `/context` and `/usage` answer in `result` (their assistant message is
  marked `local_command_run` and skipped); `/compact` emits a
  `compact_boundary` (`pre_tokens`/`post_tokens`), an empty result, and
  REPLAYS the previous command's message, which the skip keeps out;
  `/clear` emits `conversation_reset` and a result under a NEW session id,
  which the reply's `session_id` already carries into `conv.sessions`.
  Codex refuses by name (`assistant-codex-command`): `codex exec` has no
  commands. The stand-in reproduces the measured shapes; `ui_astcli`.
- **`/model <name>` is KEPT BY STUDIO** (`conv.sessions[b].model`,
  `studio_assistant.model_of`) and passed as `--model` on every later
  message: measured, Claude Code answers "Set model to Sonnet 5.5 for this
  session only" and the next `claude -p` ran on the old model, each message
  being a new process. Kept only when the CLI said "Set model to";
  `/model default` clears it. The agent line names it.
- **Signed out** (`studio_assistant.signin_note`): measured with an empty
  config dir -- Claude Code's result "Not logged in · Please run /login",
  Codex's 401 after five retries. Said as what to do: sign in in a
  terminal (`claude` then /login, or `codex login`), which only works there.
  **Sign In… (2026-12-08)**: such a reply is filed with `signin: <kind>`,
  and while it is the conversation's LAST message the tab shows "Sign In
  to Claude Code…" (`studio_assistant.signin_kind`), which opens a
  terminal running `claude` (the person types /login; `claude -p` cannot
  take it) or `codex login`, in the workspace's folder, the API key
  variables emptied as for a request. The terminal is
  `GBASIC_STUDIO_TERMINAL` (told `-e`) or the first of konsole,
  gnome-terminal (`--`), xfce4-terminal (`-x`), kitty, alacritty, foot,
  x-terminal-emulator, xterm on the PATH (`terminal_args`); none is
  refused by name. `ui_astcli` and `qtview_assistant` press it against
  `tests/drivers/stub_terminal`, which records what it was asked to run.
  NOT YET TRIED with a real terminal on a desktop.
- **(History) The CLI's own permissions were left alone** until AI access
  (2026-12-11, below): now `--permission-mode acceptEdits` and the tools
  by level. With nobody at a prompt, `--permission-prompts none` still
  denies what would have asked, and `permission_denials` is shown under
  the reply.
- **But the workspace's folders are given (2026-12-10)**, every one, by
  `studio_assistant.access_args`: Claude Code an `--add-dir` each (what it
  may do there is still its permission mode's), Codex its
  `workspace-write` sandbox with them as writable roots -- see the Codex
  section. A session starting with no file open starts in the
  workspace's FIRST folder, not Studio's home (Matthew's Claude Code
  session for a three-folder workspace had started in `~/.gbasic-studio`).
  The stand-ins record their arguments (`last-args-claude`/`-codex` in
  the gate folder) and `ui_astcli`/`ui_astcodex` check them. When the
  Assistant's last reply was REFUSED something, the Workflow tab says so
  instead of offering Continue (`studio_assistant.last_refusals`).
- **ANTHROPIC_API_KEY is emptied in the child**, so the CLI uses the
  person's own sign-in: measured, with it set the CLI answered from that
  key's account ("Credit balance is too low").
- **Streaming**: `_claude_absorb` parses complete stream-json lines into the
  request's `live` text (assistant text, tool uses); the poller redraws only
  the Assistant page while it streams, and the reply is filed in ITS
  workspace's conversation at `result`. The tab's `asst_agent` line names
  the backend, workspace, directory, session and whether Studio's tools reach it.
- `ui_astcli` drives it with `tests/drivers/stub_claude` (stream-json,
  sessions kept and refused as the CLI does, a release gate per session).
  `tests/drivers/live_assistant.bas` is the LIVE test, not in the suite (a
  real sign-in; a model's words are no golden). Run 2026-12-06: A and B
  each answered "bound to workspace A/B, folder alpha/beta" through
  `mcp__studio__workspace`, B sent while A ran; after a relaunch A's
  follow-up resumed the same session (9d81b97d…) and said what was asked
  before, still bound to A in alpha.

### Showing code to the person (2026-12-08)

Matthew: can the assistant "bring up a code file in a tab, show and
highlight a line or section of code for me to see?" Two ways now:

- **`show_code`** on the bridge (`studio_mcp._show_tool`; allowed whenever a
  session may connect at all -- it changes nothing on disk): the file opens
  in a tab of the SESSION's workspace, the caret on the first line, the
  lines highlighted. In front, at once (`qt_ai_show` pushes the caret); behind,
  the window does not jump -- the tab and highlight wait there and the
  status line says "an AI session wants to show you ...".
- **`file:line` and `file:line-line` in an assistant's reply are LINKS**
  (`studio_assistant.line_links`, bare or in a code span, only where the
  file exists relative to the request's folder, never inside fenced code or
  an existing link); pressing one is `show_code` (`studio_ui.open_link` ->
  `_line_target`).
- **The highlight lives in the MODEL with Find's marks**
  (`app.marked`, `app.shown`, per document), because gBASIC keeps ONE
  highlight list per editor and replaces it whole: `highlights_for` is the
  union, `send_highlights` sends it when it differs from what that editor
  last got, and the shown lines wear the margin's `note` mark (the
  highlight has no colour of its own). A shown range ends at the next show,
  at an edit inside it (its text is kept and compared), or at Clear Marks.
- **Found doing it:** Find's marks were stored into the app BEFORE
  `qt_took` replaced the app with the press's answer, so they lived only in
  the widget, and the first range shown erased them. They go into the
  press's answer now; `qtview_find` asserts a shown range on top of four
  marks leaves five (it read 1 before the fix).
- `ui_showcode` decides it headlessly; `qtview_bridge` shows into a
  workspace behind and one in front.

### A time limit for a run, and what was sent (2026-12-11)

From the Collaborative AI Integration Guide v0.4 (Matthew's,
`~/development/Collaborative-AI-Integration-Guide-v0.4.md`), PRN-23 and
PAT-25, built the same day.

- **Studio bounds each request by the clock.** It never retried or
  continued by itself, but one Claude Code or Codex run took as many
  internal steps, for as long, as it liked until Stop. Each request now
  carries the workspace's limit (`ws.run_limit_s`, default 30 minutes,
  `studio_ui.run_limit_s`, guarded; Assistant > Time Limit for a Run…
  asks minutes, 1-1440, `set_run_limit`), and `studio_assistant.tick`
  stops one past it exactly as Stop does. It is filed as `stopped` with
  `limited`: the steps it took (those still running marked
  `interrupted`), what it had said so far, and that files it changed are
  not undone. The clock reads "working for 1:23 of 30:00". No
  executor-native limit is set: neither CLI has a turn limit; Claude
  Code's `--max-budget-usd` bounds API spending only and is not used.
- **Assistant > Show What Was Sent…** (`studio_ui.sent_list` /
  `sent_view`, `studio_shell_qt.sent_window`): this workspace's messages,
  newest first; for the one chosen, the program it went to, the session
  and folder, its size, what was cut to fit (an attachment's own "cut at
  N bytes of M" note), Studio's own instructions that went with it, any
  compaction the CLI reported before it, a command sent exactly as typed
  -- and what Studio cannot see (the CLI's own prompt, tools and kept
  conversation). The text is each message's `sent`, which was always
  stored. Codex's first-message instructions are shown from
  `claude_system`, as they are prepended at send.
- `ui_astcli` stops a stand-in run at a 1-second limit while its Bash
  step runs, and reads a sent view with a capped attachment;
  `qtview_assistant` answers the limit's box and opens the window.

### AI access: what a CLI run may do (2026-12-11)

Matthew chose candidate 2 of the guide's next items (PRN-15, PRN-21,
PAT-22): four levels and Studio SETTING each CLI's permissions from them,
overriding his own `~/.claude/settings.json` mode for runs Studio starts.

- **The levels** (`studio_assistant.access_levels`): read, edit (files
  in the workspace's folders), run (programs and commands there; the
  default, which is what both CLIs had before), network. Per workspace,
  `ws.ai_access`, guarded by `studio_ui.ai_access`; Assistant > AI
  Access: … (four checkable items, `set_ai_access`). No tool of the
  agent's changes it.
- **Measured before building** (Claude Code 2.1.307, Codex 0.172.0, in a
  scratch folder): Claude Code under `acceptEdits` with a tool in
  `--disallowedTools` has no such tool and says so; `--allowedTools Bash`
  runs a command with nobody asked; `plan` mode was tried for read and
  REJECTED -- it wrote a plan file into `~/.claude/plans`;
  `--strict-mcp-config` keeps every MCP server but Studio's away,
  claude.ai connectors included. Codex `read-only` refuses writes;
  `workspace-write` keeps a command off the network (DNS fails) until
  `sandbox_workspace_write.network_access=true`; with its shell off
  (`features.shell_tool`/`unified_exec`) it cannot READ a file, so its
  patches failed -- its edit level keeps the shell, in the sandbox.
- **What is not enforced is SAID** (`access_says`, in the agent line, the
  message's context and the menu's hints): Claude Code's own commands can
  reach the network below "network" (curl fetched a page; its sandbox
  would hold it and failed to start in the session's environment);
  Codex's edit level runs commands. Below network both lose web tools
  (Codex `web_search="disabled"`).
- **A workflow phase holds it lower**: `access` in a pack's phase
  (`check_pack` refuses anything but the four); appdev's Discovery and
  Evaluation are `read`, Scarecrow `run`. `studio_ui.ai_access_now` is
  the workspace's level held to the phase of the workflow the Workflow tab
  shows, unless it is finished. When the phase needs MORE than the
  workspace allows (`short`), the tab's next step says so instead of
  offering Continue (PRN-15: E-09's read-only Codex, in advance).
- **Each request records its level** (`msg.access`, the request's
  `access`): Show What Was Sent… says it. **Lowering** the level stops
  this workspace's run that was given more (`studio_assistant.
  stop_above`, PRN-21: a CLI run cannot be narrowed once started); it is
  filed like the time limit's stop -- steps, interrupted ones marked,
  what it had said -- with its own words.
- The agent line no longer shows the CLI's own permission mode: Studio
  sets it now (`acceptEdits`, the tools by level).
- `ui_astcli` (every level's arguments for both CLIs, the menu marks, a
  network run stopped by lowering to read, a read-only send's arguments
  and context), `ui_workflow` (a bad `access`, Discovery held to read,
  Scarecrow's shortfall at Read only, the cap under Also the network).

### Is it still working? (2026-12-08)

Matthew: "It's hard to know ... if the assistant is still working except
when I see next text appear." While a workspace has a request out, its tab
shows a BUSY BAR (gBASIC's `progress` with no maximum, which Qt animates by
itself) and a clock, `studio_ui.assistant_clock`: "working for 1:23", and
after five quiet seconds "-- nothing new for 0:12", so a long think reads
differently from a stall. A request records `began` and `heard` (its last
output) on `monotonic()`; the poller rewrites only the clock's label, once
its text changes. `ui_astclock` holds the line's thresholds headlessly;
`qtview_assistant` asserts the bar is shown while a reply is held. Whether
the bar visibly MOVES is Qt's, and was seen only in a still capture.

### "Where was I?" closed Studio (2026-12-07)

It asked the API provider WHATEVER backend was chosen; with Matthew's
`ANTHROPIC_API_KEY` (an account that cannot pay) `llm` raised "request
failed (HTTP 400)", and the raise, uncaught in the handler, ended the
program (it saved first). Now: with Claude Code or Codex chosen it is an
ordinary message to that CLI (`studio_ui.where_was_i_message`, in the
background, on the sign-in); with the provider the raise is caught and filed
as Studio's note with the likely cause (`studio_ui.provider_failure`).
`qtview_assistant` presses both (a transport answering 400). `llm` drops the
provider's message from its error: asked (docs/gbasic_asks.md), DOGFOOD.

### What the agent is doing: its steps, and now (2026-12-07)

Matthew: lines reading `*(Bash)*` -- "is it running bash commands but
hiding them?" Studio was printing only the tool's NAME. Now each step is
`{ id, tool, detail, status }` (`studio_assistant._add_step`/`_end_step`):
the input that matters (`command`, `file_path`, `pattern`, `url`...), and
running / ran (Codex: `ran, exit N`) / failed / REFUSED by the CLI's
permissions -- Claude Code's result is matched to its `tool_use` by
`tool_use_id` in the stream's "user" messages, a refusal recognised by its
words and by `permission_denials`; Codex's `command_execution` and
`mcp_tool_call` items by `id`, `declined` as refused. The live view and the
filed message are drawn from the same steps; the tab's state line says what
the agent is doing NOW. The agent line shows the CLI's permission mode from
its `init` (Matthew's is `auto`, from `~/.claude/settings.json`; Studio sets
no mode). `ui_aststeps` (both stand-ins); real output from both CLIs
measured through `_claude_absorb`: `[Bash] ls -la -- ran`, `[shell]
/bin/bash -lc 'ls -la' -- ran, exit 0`.

### The transcript rendered as Markdown (2026-12-07)

Matthew, on a reply full of `**bold**` and lists shown as written: "it
wants to be styled". The transcript was always Markdown (`studio_assistant.
transcript`); `asst_log` is now a `markdown` part (rendered, read-only, a
link does not navigate). A step is a list item with the tool and its input
as code (`- \`Bash\` \`ls -la\` -- ran`; `_code` takes a span's backticks),
and steps taken in a row are ONE list (`_steps_md`), in the live view too.

- **The reader's place is kept** (gBASIC ba005bc0, adopted 2026-12-08).
  A write puts the view at the top, and Qt lays a long document out a
  piece at a time, ESTIMATING the rest, so the range moves by itself after
  a write (measured: 332 of 391 on the tick after one). So the transcript
  is APPENDED when it only grew (nearly always: a reply streaming, a
  message filed), and gBASIC keeps the view -- one at the end FOLLOWS it
  through Qt's later layout, one moved up stays. When text above the end
  changed (a step's status, another workspace's conversation) it is
  written whole: when the view was at the end, EMPTIED AND APPENDED, else
  written and put back where it was. A write followed by a scroll to the
  end does NOT follow: a write ends following, and the scroll lands on
  the range estimated so far (349 of a final 1706, measured) -- the
  failure that kept the first attempt out. Studio's own follow decision
  (`follow_assistant`, `asst_follow`/`asst_pos`/`asst_max`, re-applied
  every poller tick) is gone. Another workspace's conversation opens at
  its end.
- `qtview_assistant` asserts it rendered (`shown_text` has no `**`), a
  long conversation at its end, a view scrolled to the top staying there
  when a message arrives, and one at the end following it. Reading the
  view off the scroll bar alone was red on the first (measured).
- The suite run that found this also lost `../gbasic/gbasic` mid-run to a
  rebuild in the other session; pinned per "Tests", it is green.

### Making a workspace, and getting a pane back (2026-12-07)

Matthew: "I am not sure how to create a workspace", and the × on the Files
pane "just disappears the pane". So:

- **A + beside the workspace list**, and Workspace > New Workspace… /
  Rename Workspace…, ASK for the name (`ui.ask`, the next free "Workspace N"
  offered; Cancel makes nothing). They used to read the header name field,
  which nothing in the window said. Tiers answer the box from a timer
  (`qt_answer_dialog`, as for the folder chooser).
- **A View menu**: Files, Console, Search Results, Section, Branches, Git --
  each shows its pane and raises it. A dock's × only hides it (gBASIC docks
  have no `closable`), and nothing used to bring it back.

### Pane sizes per workspace, the Git repository named, Stop (2026-12-07)

- **Each workspace keeps its pane sizes** (`ws.panes { files, side,
  console }`: the Files dock's width, the side panes', the console's
  height), read when it is left (`qt_panes_keep`, also on close) and put
  back when it is shown (`qt_panes_apply`), and at launch for the one in
  front -- then once more on the poller's first tick. Its OWN record, not
  Qt's layout blob: offscreen, `ui.restore_layout` moved nothing's size,
  while a size forced through `min_*`/`max_*` and released takes at once
  and stays (measured). The blob still keeps the ARRANGEMENT. A workspace
  never left takes what is on screen. `qtview_panes` / `qtview_panes2`: two
  sets of sizes, switched, and a relaunch (red with no apply on a switch).
- **The Git label names the repository**: `git: <its folder> · <branch>`,
  and the pane's first line is `repository: <path>` -- two repositories on
  `main` in one workspace were otherwise indistinguishable. `ui_gitfocus`
  follows it across a folder selection, a file activated, a folder in no
  repository, and a tab.
- **Stop in the Assistant tab** (`studio_assistant.stop_requests`): THIS
  workspace's requests only, SIGTERM then SIGKILL after a second; the
  conversation files "stopped" (never sent back as history) and a CLI
  session that had started is kept for the next message. The button shows
  only while the workspace waits. `ui_aststop`: A stopped, B unaffected and
  answering, A's next message resuming its session. `stop` is a RESERVED
  WORD (the function is `stop_requests`), another for the series.
- `append(list, list)` adds the second list as ONE element: the Git pane's
  `join` raised on it. Concatenate with a loop.

### Codex as a second CLI backend (2026-12-07)

Assistant > Answer with Codex (`assistant_backend: "codex"`). One CLI path
for both (`studio_assistant._send_cli`); what differs is how each is
started and what its stream says.

- **Sessions are kept PER BACKEND**: `conv.sessions["claude-code"|"codex"]
  { session, cwd }` (the prototype's single `cli` reads as Claude Code's),
  so switching backends and back resumes the right one -- `ui_astcodex`
  would go red otherwise (the Claude stand-in refuses to resume an id it
  never made).
- **Codex names its own thread**: `codex exec --json --skip-git-repo-check -`
  (the message on stdin), the id from `thread.started`; a follow-up is
  `codex exec resume --json ... <id> -`, from the folder the thread started
  in. Its first message carries the system text (Codex has no flag for it).
  The reply is the LAST `agent_message`; `mcp_tool_call` and
  `command_execution` items show as it works; `turn.failed`/`error` file an
  error. `OPENAI_API_KEY` is emptied in the child (sign-in by default, as
  for Claude Code; measured: Codex still runs on the ChatGPT sign-in).
- **The bridge for Codex is `-c` overrides**
  (`studio_assistant.codex_mcp_args`): command, args, env, and
  `default_tools_approval_mode="approve"` for that server only -- Codex's
  `exec` refuses an MCP call otherwise (measured: "MCP tool call requires
  approval, but approval policy is never"). Values are TOML (`_toml`).
- **`./studio bridge ... --socket PATH`**: Codex starts MCP servers with a
  REDUCED environment (measured: no XDG_RUNTIME_DIR), so a long home's
  bridge looked for its socket in /tmp and found nothing. Studio now passes
  the path it listens on, to both CLIs.
- **Codex writes in the workspace (2026-12-10, Matthew's choice; it was
  left as Codex's config made it).** `codex exec` is READ-ONLY unless told
  otherwise, and in Terminal BBS's Scarecrow Codex wrote the whole
  prototype into a workflow record and asked Matthew to paste it -- each
  Continue got the same answer, which looked like nothing happening. So
  every run passes `-c sandbox_mode="workspace-write"` and
  `-c sandbox_workspace_write.writable_roots=[<the workspace's folders>]`:
  `-c` because `exec resume` takes no `--sandbox` or `--add-dir`.
  Measured live on Codex 0.172.0: a new thread and a resumed one each
  wrote into a folder given only that way. Its approvals are still its
  config's.
- `ui_astcodex` (stand-ins for both CLIs, `tests/drivers/stub_codex`);
  `tests/drivers/live_assistant.bas ... codex` is the live smoke test, run
  2026-12-07 on both sign-ins: Codex in A and B each answered its own
  workspace through `studio.workspace`; after a relaunch Codex in A resumed
  its thread and called the tool again; back on Claude Code, A resumed its
  session and remembered a word from before Codex was used.

### The MCP bridge: AI sessions connected to the OPEN window (2026-12-06)

`./studio bridge [home] [--workspace NAME]` is what Claude Code runs as its
MCP server (`claude mcp add --scope user gbasic-studio -- <studio> bridge`).
It is headless (`app/studio_cli.bas`, mode `bridge`; the launcher gives it
`--line-buffered`) and only PASSES LINES between its stdin/stdout and a Unix
socket the window listens on; the window speaks the protocol
(`studio_mcp.bridge_request`). `lib/studio_bridge.bas` is what both ends
share, and loads nothing.

- **Opt-in**: `settings.ai_connect`, Settings > Let AI Sessions Connect, off
  by default. On, the window listens on `studio_bridge.socket_path(home)`,
  mode 0600: `<home>/studio.sock`, or -- a Unix socket path is at most 107
  bytes, which `net.listen` refuses by name -- `$XDG_RUNTIME_DIR/gbasic-studio-<hash of home>.sock`
  for a long home. A socket file already there is replaced (a crash's, or a
  second Studio on one home, unsupported anyway). Off, or the window closing,
  closes every session and removes the socket.
- **`watch(net.events)` is registered as soon as `G` exists**, before any
  mode can listen: a listener made with no watcher is a WAITED one, and its
  connections never arrive as events (measured: a bridge waited forever).
- **A session is BOUND by its first line**: the bridge's hello names a
  workspace ("" = the one in front then); a name Studio does not have
  refuses every request with `studio_bridge.no_workspace`. Every tool call
  is answered on a COPY of the app with the bound workspace in front
  (`studio.switch_workspace` is a function of its argument), so switching the
  visible workspace moves no session (`qtview_bridge`, red when calls are
  answered about the workspace in front).
- **Read-only**: `studio_mcp.bridge_tools` -- the registry's read tools plus
  `workspace` (name, on screen, folders, files, active file) -- under a policy
  denying local and external. An act is refused by name.
- **With nothing listening** the bridge answers every request itself with
  `studio_bridge.not_running` and never starts a window; a connection Studio
  closes answers what was in flight with `closed_by_studio`. At end of input
  it waits for replies already in flight before closing (a pipe that closed
  at once lost them).
- The status bar's `ai_status` names the workspace of each connected session.
- `qtview_bridge` runs a REAL window (`bridgedemo`, the ordinary event loop,
  steered through files in `<home>/control` and saying `ready` when it is)
  and real clients through the launcher. It waits for `ready`, not for the
  socket: a long home's socket outlives a killed run, outside the home.
- **Settings > Connected AI Sessions… (2026-12-08)** lists every session
  that was let in -- its workspace, the program from its MCP
  `initialize` (`studio_bridge.client_of`: "claude-code 2.1.0"), and
  "(this window's Assistant)" for a keyed one (`studio_ui.
  ai_session_label`) -- and Disconnect closes the one chosen: its
  in-flight requests are answered `closed_by_studio`, whose words now
  name this too. The list is an ordinary window, redrawn whenever a
  session comes or goes; with none connected the item only says so.
  `ui_aisessions` holds the words; `qtview_bridge` drops client 3 and
  client 2 still answers. A dropped Claude Code reconnects with /mcp; the
  Assistant's own, with its next message.
- **Not yet**: tools that act (the Assistant tab's own tool loop is a
  separate decision: Studio's own loop, or a CLI agent's).

### Open Table, and no Tables pane (2026-12-06)

- **The Tables dock is GONE.** A table a section made is shown under it
  (the inline block), with an **Open Table** button on its header (gBASIC
  9ca13063, `actions:`; 2026-12-08) -- until then the title bar was the
  action and said "... -- Open Table". The title still opens it. It
  opens the grid window on THAT block's result (`open_block_table`: block
  id -> result id), never the caret's -- `qtview_opentable` presses each
  table's bar with the caret in the OTHER table's section, red when the
  choice is made by the caret.
- **Fetch all rows is the grid window's button**, shown only for a sample
  opened from a block (`table_window`'s `fetchable`). `fetch_block_table`
  runs THAT block's section (from its start line), stamped from the
  block's result; when the run ends the poller (or `qt_run_wait`) opens the
  grid again on the export (`qt_fetch_done`) -- never from the button's
  own handler. `table_rows`, `open_table` and `fetch_table` went with the
  pane; `ui_table` and `ui_sqlrun` reach tables through their blocks.
- "For the section at the cursor" is called **Section**.
- The samples' "Try this" (02, 07) now say the table under the section,
  and `qtview_samples` presses Fetch all rows in the grid window. Shots and
  MCP lost `tables` as a pane; the MCP session captures Branches, which no
  run changes (the Section pane's capture can differ from a replay that
  waited a run out).

### `qt.` IS `ui.` NOW (gBASIC push A, 2026-11-16)

gBASIC renamed its GUI module `ui` and gave it ONE VOCABULARY of its own
(gBASIC `docs/ui_design.md` §3, §7; the words are its reference's "Words"
section). Studio moved the same day, in one commit, against gBASIC
`eb783aa8`. **The floor is gBASIC 0.12.0** (signed tag `v0.12.0`, published
2026-11-18, on which the whole suite passes): no earlier gBASIC can run
Studio's window. Everything below this section that says `qt.` is the history it was
written in; the verbs are the same with `ui.` in front.

- **Every Qt name is refused now, naming the word to write** --
  `plainText` → `text`, `click`/`trigger` → `press`, `clicked`/`triggered` →
  `pressed`, `toolTip` → `tip`, a handler record's `signal:` → `event:`. The
  table was checked against Studio's actual names BEFORE it was fixed, and
  Studio's asks went into it: `chosen` (selection) and `activated` (a click
  that opens) stay TWO events, which is the browser's arrow-keys-do-not-open
  rule; `tip`, `select_all`, `fit_columns`, `max_height`, fractional
  `font_size`, a readable `emphasis`, and a `colors` readback all exist
  because Studio used them.
- **The theme is the record**: `ui.theme(studio_style.dark_palette())`, the
  record gBASIC adopted from Studio, icons included. gBASIC renders the rules
  `studio_style.sheet` used to (ported verbatim) AND sets Qt's palette, which
  a sheet never could. `sheet`, `dark_qss` and `print_qss` are gone; Studio
  writes no QSS. `ui.theme()` answers the record last set, or the text, so a
  tier asks `qt_theme_is_set()` / `qt_theme_is_ours()`, and checks what an
  editor is DRAWN in with `colors`. Looked at, not just asserted: a dark
  capture after the move shows the tree, all six toolbar icons, the check
  box, the combo arrow and the bold heading.
- **Per-part stylesheets are words**: the tree's arrows and branch lines are
  `expanders: false` (with `headings: false` for the header), a heading is
  `bold: true`, and the teaching cue is `emphasis` -- "outline" for a
  highlight, "strong" for a pulse, "none" to clear -- readable back, so the
  tier asserts the cue rather than a stylesheet's text. `objectName` is gone.
- The zoom is `font_size` in points, not field 1 of a `QFont::toString`.
- **THE MIGRATION'S OWN LESSON, the golden guard again.** The first suite
  iteration applied 17 window-tier diffs that each REMOVED the whole golden:
  the window refused to build (a handler record built from a VARIABLE still
  said `signal:` -- the rewrite script only caught literals), every tier
  printed nothing, and an apply-every-diff loop took the empty output as the
  new truth. Caught on review, restored from git, fixed; the loop now stops
  on any diff that removes more than it adds. With the fix, `qtview_probe`
  matched its pre-migration golden byte for byte, and every other window
  tier moved only by the renamed words.

### gBASIC's PRE-1.0 RENAMES (2026-12-06, installed 0.12.0+df7ff237)

gBASIC swept its names before the 1.0 freeze (its docs/compatibility_1_0.md
§5.2); each old name is REFUSED naming the new, and `gbasic --check FILE`
reports the builtin ones without running anything -- run it over `lib/`,
`app/` and `tests/drivers/` after a gBASIC update. Studio moved in one
commit, no golden changed: `epoch()` -> `to_epoch(now())`; `file_mtime` ->
`file_modified` (a datetime; `number()` of it is the old seconds);
`remove_dir` -> `delete`, `remove_tree` -> `delete_tree`; `timer.cancel` ->
`timer.stop`; `mcp.disconnect` -> `mcp.close`; `process.run`/`poll`/`stop`
answer `ok` (was `success`) and `message` (was `why`) -- Studio's OWN
`session.success` is unchanged; and the `ui` verbs `caret`, `caret_to`,
`selection`, `select_text` are PROPERTIES now (`ui.read(win, part,
"caret")`, `ui.set(win, part, "caret", { line, column })`, the same for
`"selection"` with `line2`/`column2`), and `wheel`, `which_tab`,
`gutter_click`, `block_event` are one `ui.event()` whose `kind` says which
(`.tab`, `.line`, the wheel's and the block's fields as before). `--check`
does NOT see a renamed module or library verb (`ui.*`, `mcp.*`) or a result
field; those are found by running, which is the suite. Sections below that
spell the old verbs are history.

### A SMALLER BACKEND: `ui.can` (gBASIC 0.12.0, 2026-11-18)

gBASIC 0.12.0 names what one backend can do and another may not as eight
capability groups, asked with `ui.can(group)`; Qt has all eight, and Whisker
(0.13.0) may not. `GBASIC_UI_WITHHOLD` takes groups away from Qt, so every
guard below was MEASURED first: each group Studio leans on, withheld, stopped
it before its window was built (`docs/whisker_readiness.md`).

- **Asked once, at launch, carried on the app** (`app.ui_can`, read through
  `studio_ui.ui_can`): the shell must not call `ui.` (the `qt_shell_pure`
  tripwire), so it decides by the record. A caller that never probed -- every
  headless tier -- gets Qt's answer, every group, which is why no golden moved.
- `highlighting`: editors declare `language:`/`theme:` only with it. `notebook`:
  `qt_blocks_probe` IS `ui.can("notebook")` now -- it used to match an error's
  WORDING and answered yes for a backend with the verb but not the group.
  `icons`: no icon NAME is declared without it, and the light theme wears the
  dark-stroked `*-light.svg` files the print theme already had. `figures`:
  `shoot` refuses before reading its script (exit 2, nothing written) and the
  `capture` step refuses by name.
- `qtview_lean` runs Studio with all four withheld: it starts, opens a file,
  runs a section into the console, takes the dark theme record and rebuilds the
  editor -- and asks Qt for no group's state, which would be refused correctly.
  The `probe` tier still asks (`ui.highlighting`, `ui.has_icon`), so it is a
  Qt tier, not a contract tier.
- Not done, because it is design: `docking` (the whole main window) and
  `windows` (New Project, the grid, Insert SQL, Schema). `stylesheet` needed
  nothing: gBASIC made `ui.theme("")` every backend's before the tag, at
  Studio's ask.

### The Qt window (STU-22)

**gBASIC grew a Qt GUI system and Studio moved to it; GTK was removed on
2026-10-22.** The decision was the user's (2026-10-19), and the whole of why it
was affordable is **the interaction rule**: a signal handler is an adapter,
every decision lives in `studio_ui` over plain data, and handlers were attached
in one file. So the toolkit-touching code was **three files and 333 of 26,300
lines — 1.3%** when the port began. Twenty-five of twenty-seven libraries were
toolkit-free. A rule written for testability bought a port. The entries below
were written as the port went; "under GTK" in them is history.

- **THE SURFACE IS A RECORD, which is the whole difference.** `qt.open` reads
  `{ kind, word, name, options, items }` and asks only that `kind` is
  `"window"` (gBASIC §0.9), so `studio_shell_qt.window_for(app)` is an
  ordinary pure function and the window's shape is DATA. Under GTK the layout
  could only be asserted by opening a window — the display tiers skipped
  without one, asserted text and never structure, and every layout defect was
  found by taking a SCREENSHOT.
- A container carries a **name or options, never both** (§0.8: `tabs
  settings( movable: true )` costs four reduce/reduce conflicts), and a
  `split`'s or a `docks`' one slot is its direction or edge — so neither can be
  named.
- **No pixel is asserted.** Measured upstream: 260/540 of an 800-wide splitter
  comes back 252/522, and a resize re-proportions.
- **A CONTAINER'S SET OF CHILDREN WAS FIXED AT OPEN, AND THAT WAS THE ONE
  BLOCKING GAP.** `qt.refresh` covered a `table`'s rows and a form's subject
  and nothing else, and `qt.invoke` passes **no arguments**, so
  `removeTab(int)` and `setTabText(int, QString)` are unreachable by
  construction. Studio's notebook is one tab per open document, so a document
  opening meant a NEW WINDOW — measured to work (three generations in one
  process, carrying the buffers, the active tab, the geometry and the pane
  sizes) and to cost per-document undo history and **the window's position on
  screen** (`x`/`y` are read-only and the record takes `width`/`height` only).
  **gBASIC then built the verb** (its §0.27, from
  `docs/qt_dynamic_children_proposal.md`, which Studio wrote). The generation
  loop is history; keep the measurement, because it is what priced the ask.
- **`qt.refresh(win, name, items)` reconciles by NAME AND WORD**, and `items`
  is exactly what `items:` holds in the record. A child whose name is unchanged
  is KEPT with its widget, its text, its caret and its undo stack; a new one is
  built through the door `qt.open` uses; an absent one is deleted and its name
  purged. It admits `tabs`, `column`, `row` and `group` only — a `split` cannot
  be named and a `cells` grid has declared positions — and **it does not
  recurse into a kept child**, which is what makes it cheap.
- **A BUILT `tab` MUST CARRY A NAME, and getting this wrong is silent.**
  §0.8's one-slot rule means a DECLARED `tab` spends its slot on the caption,
  but that is a fact about the grammar and not about the record, so gBASIC
  admits `name` on a built one. Measured without it: the reconcile fell back to
  the caption, every page was rebuilt, and **the editor came back empty** — the
  exact defect the verb exists to prevent, and it reports success. So a page is
  `page_<doc id>` and an editor is `ed_<doc id>`.
- **Which is why the unsaved marker stays in the CAPTION**, where the GTK
  notebook has always put it. A reconcile re-reads a caption because it is data
  in the record, so `studio_ui.tab_label` is reached here exactly as it is
  there and nothing about what `* ` / `~ ` / `! ` MEANS moved toolkits. The
  window title carries it too, which is conventional and costs nothing.
- **THE BROWSER IS A `tree`** (gBASIC §0.28, built for it by name after the
  user asked for *"a better looking tree view on the left"*). It was a `table`
  for one increment, and only because a table was the only widget whose row
  COUNT could change without rebuilding — expanding a directory being exactly
  that. It worked and looked like a spreadsheet pretending to be a file tree:
  a header row, grid lines, flat rows, no indentation of its own. The ask went
  upstream with those measurements and came back built.
- **TWO COLUMNS, ONE OF THEM INVISIBLE.** `text` is the row without its
  indentation (the tree does that) and `depth` is declared `depth: true`,
  which makes it the SHAPE rather than a cell. At most one such column,
  because two would be a declaration with two answers.
- **`studio_ui.row_text` is new and `row_label` is DERIVED FROM IT.** The flat
  string stays the one every golden addresses a row by; the tree wants the
  glyph and the name without the indent. Two independent renderings of one row
  is the `projects[].documents` mistake — one derived from the other is not.
  `_row` carries both.
- **Studio owns expansion and the widget does not, and that is load-bearing.**
  `nav_rows` answers the VISIBLE rows and the click dispatcher indexes that
  same array. gBASIC measured the half that makes it necessary: after a
  collapse Qt's own `NotHidden` iterator still counts every row, so there is no
  free "visible index" and an index can only mean the rows the program handed
  over. So `itemsExpandable` is OFF and the `▾`/`▸` glyphs stay Studio's, as
  they are under GTK where clicking the ROW toggles.
- **`qt.depth` is the oracle.** A populate that ignored the depth builds a flat
  tree whose every name, index, selection and heading reads back correctly, so
  nothing else can see it — and it answers the depth the WIDGET has, walked up
  the item's parents, not the number the record carried.
- **The chrome is `qt.set` and not the record**, because a container carries a
  name OR options and never both and the browser spends its slot on being
  named with a subject. Ten properties are reachable — `headerHidden` IS one
  where `headerVisible` is not, which corrected Studio's own ask — and
  `studio_view_qt.dress` sets seven of them ONCE, none of them changing while
  Studio runs. `showGrid` does not exist on a tree at all.
- **No `scroll` around it.** A tree scrolls itself, like a table and a memo; a
  scroller around it would be a second region for nothing.
- **A tree's or table's `items` are its COLUMNS and a column is not a part.**
  Its `name` is the row FIELD each cell reads.
- **The menus come out BETTER than the GTK original, not equal to it.** Real
  `QAction`s: `shortcut:` replaced a key controller that had no test at all
  (and `qt.key` now presses one for real — see the zoom section), and
  `checkable:` retires the `●`/`○` glyphs — which were always
  a trade for a pressable menu rather than a limitation. `studio_ui` gained
  `menu_checkable` and `menu_checked`, and `menu_mark` is DERIVED from them,
  so the glyph is a GTK rendering of one decision rather than a second copy of
  it. And `qt.invoke(win, item, "trigger")` is a real press, where an unmapped
  `Gtk.Button` in a popover silently ignores `activate()`.
- **A separator answers `unknown`, not `""`** (§0.7), which the open tier's
  golden records — the absent/empty distinction this language makes
  everywhere, load-bearing in a menu.
- **A gBASIC TIMER FIRES WHILE `qt.run()` HOLDS THE THREAD.** Measured: eight
  ticks of `timer.every(0.05)` delivered inside the loop, each writing into
  the window — the exact shape of the run poller. That was the other thing the
  conversion had to establish, and it works because gBASIC's event-loop body
  has two callers sharing it (§0.4). **But `qt.run()` must be called from the
  TOP LEVEL of the `program` block**: from inside a function every
  loop-delivered source is silently starved and the program hangs with no
  output (gBASIC's DOGFOOD, 2026-10-19).
- **A library needs `library <name>` at the top or `load` cannot find it.**
  Costs one puzzled minute; the error is `library not found`, which reads as a
  path problem.
- `qt.check` **RAISES** rather than answering false — a test gate, and, caught,
  a runtime guard (see "gBASIC CAN catch a raise"). `qt.open` runs it too, for the reason upstream states:
  a validator nobody is obliged to call is necessary and not sufficient.
- **The shadowing was real and it was on this machine.** `qt.highlighting`
  reports the definition FILE, and it was
  `~/.local/share/org.kde.syntax-highlighting/syntax/gbasic.xml` — a June
  hand-install with **137** keywords against the repository's **261**, missing
  `do`, `until`, `exit`, `exists`, `mod`, `floor` and the whole crypto/bytes/
  stats surface, and highlighting `resume`, which the language REMOVED in
  0.1.0-rc5. It shadowed the repository's copy and reported the identical
  language name. Fixed by installing the repository's file over it (2026-10-19),
  which Kate needs anyway since Kate knows nothing of `GBASIC_SYNTAX_PATH`.
  **The golden still holds the language and never the file**, because the
  shadowing is structural and the next hand-install will do it again.
- **A RENDERER IS NOT A SHELL, and they are two files on purpose.**
  `studio_shell_qt` answers what the window IS and makes no toolkit call;
  `studio_view_qt` answers what is in it right now and every line of it is a
  `qt.` call. The split is what lets the shape be asserted with no Qt at all.
  `render` is the full redraw and `render_run` is what the poller calls sixteen
  times a second — the browser is NOT in the second (it would fight the user
  for their own file tree) and neither is git (detection FORKS).
- **Both RETURN THE APP**, and a caller that drops it re-parses the document at
  cursor-move rate — plus the thing CLAUDE.md already records: the next failed
  parse then has no cached state to retain sections from, so a typed-in syntax
  error reaches `no-parse` instead of `refused`.
- **`qt.open` BINDS A TABLE'S SUBJECT FROM THE FRAME THAT CALLS IT**, so `nav`
  has to exist in that frame *before* the open and not after. The refusal says
  so in as many words, which is the difference between a minute and an
  afternoon. `studio_shell_qt.nav_subject()` is the one place that name is
  written.
- **The text is written only where it DIFFERS.** A `qt.write` that set the same
  string again would still reset the caret and clear the undo stack — the whole
  thing the reconcile exists to protect — so `_tabs` reads first. It is also
  why a new page's editor is filled by the renderer rather than at build time:
  the record carries shape, and text is state.
- The branch and Tables panes are `table`s, because their rows are CLICKABLE
  (a branch is selected by clicking one, a table opened by clicking one) — see
  the branch-pane entry below and the Tables-pane section.
- **`timer.every` is the run poller**, at 0.0625s,
  and only the FINAL tick of a run does a full redraw. It is guarded by
  `qt.is_open`, because a window can close without the program asking and every
  other verb then refuses for a reason that is nobody's mistake.
- **A HANDLER IS A RECORD, NOT A CALL.** `{ kind: "handler", target, signal,
  handler }` in the window's own `items`, carrying a FUNCTION VALUE — so
  `app/studio.bas` wires and `studio_shell_qt` does not, which is what keeps
  the shell callable from a machine with no Qt. The wiring is one readable list
  (`qt_wire`).
- **THE RE-ENTRANCY GUARD IS NOT OPTIONAL, and leaving it out SEGFAULTED.** Our
  own writes echo back as signals: a redraw rewrites the tree, which changes its
  selection, which fires `itemSelectionChanged`, whose handler redraws —
  unbounded, inside Qt's dispatch, exit 139 with **no output at all** because
  stdout is block buffered. Fourth time that signature has appeared here, and
  the rule was already written down for `G.redrawing`. Located with `print to
  error`, which is unbuffered and survives the crash.
- **A SELECTION DOES NOT REFRESH THE BROWSER** (`qt_redraw_selection`). It
  cannot change the row set, so rebuilding the tree is work for nothing — and
  it is also a live gBASIC crash: refreshing a tree from inside its own
  selection handler frees every item while the provoking `qt.select` is still
  finishing, and `gb_qt_table_select` then calls `setSelected` on freed memory.
  Three runs in five segfault; the rest answer `unknown` for a row just
  selected. Valgrind named both ends; reported upstream with a 30-line
  reproduction and the four narrower shapes that are clean.
- **Selection and activation are SEPARATE.** `itemSelectionChanged` fires for a
  click and an arrow key alike, so activating on it would open every file you
  passed on the way down the tree — it goes to `select_row`. `itemClicked` is
  single-click activation, matching GTK, and goes to `activate_row`.
- **A LEFT CLICK ON A ROW IS TESTED NOW (`ui.click`, 2026-11-16).** For a
  phase it had no tier: only the selection signal was drivable, so every tier
  opened rows through `activate_row` directly and the click's WIRING was the
  stated exception. `qtview_open` now clicks for real -- a folder row expands,
  a file row opens a tab -- and presses Down on the tree: the selection moves
  (`chosen`), nothing opens. Measured red both ways: wiring `chosen` to the
  open handler dies at the arrow key, and with no `activated` handler a click
  only selects. Those are the two events gBASIC kept apart at Studio's ask.
- **THE BUFFER SYNC IS EVENT-DRIVEN NOW (2026-12-01).** Measured first:
  reading an editor's whole text costs 0.002 s at 1 MB, 0.027 s at 10 MB
  and 0.14 s at 50 MB, so the sixteen-a-second poll below spent 2.3 s of
  every second at 50 MB -- a frozen window -- for a user whose working files
  reach 193 MB. Each editor now carries a `changed` handler (injected like
  the wheel's) that only raises `G.buffer_dirty`; the poller reads on the
  flag (`qt_sync_when_changed`), plus a SAFETY-NET read every 80 ticks (~5
  s, ~3% at 50 MB), because a missed event would leave the model -- which
  Save writes -- behind the editor. `qtview_press` asserts twenty idle ticks
  read nothing; `qtview_reopen` that `changed` arrives from editors built
  all three ways. Still a whole-text read per CHANGE: gBASIC is asked for
  edit events carrying the range (docs/gbasic_asks.md).
- **AND FROM THE EDIT LOG (gBASIC cbf06535, 2026-12-02).** Every editor
  declares `edits: true` (Matthew's choice); `qt_editor_now` takes
  `ui.edits` and applies it to a MIRROR of the editor's text
  (`studio_ui.apply_edits`), which is then synced to the model as a read was.
  The mirror and not the model, because Studio's own writes into an editor
  (`ui.write`, `ui.replace_text`) are in the log too; keyed by the PAGE name,
  which carries the theme, so a rebuilt editor starts from one whole read.
  A whole read also on `lost`, on an edit that does not fit (its `removed`
  is not there: `edit-drift`; a line past the end; a walk from the last
  edit's line over `edit_walk_limit()` lines: `edit-far`) and on the safety
  net. An INSERTION removes nothing, so drift there is not caught by the
  check -- the oracle in `qtview_press` (six real edits, typing, a replace
  across lines, accented text, undo; the model compared with the editor
  after each) went red on a planted off-by-one, and the net bounds it in a
  real window. **Measured at 49 MB: 57 ms a keystroke, against 140 ms for a
  whole read** -- the rest is rebuilding one 49 MB string per edit, which
  the model's one-string text makes inherent. `ui_edits` asserts
  `apply_edits` headlessly. The launcher refuses a gBASIC whose window lacks
  `edits:` or `radios:` (`ui_new_enough`, which also asks for `tone:`).

- **(History) THE BUFFER SYNC WAS A POLL.** It was built when a per-editor `textChanged`
  could NOT be connected — the reconcile built a new child's widget without
  connecting its handler records. gBASIC fixed that (3d3f7d9; Ctrl+wheel uses
  it), so the poll is now a choice that could be revisited. The ACTIVE editor's
  text is read on the tick and folded back through `studio_ui.sync_buffers`. Only the active one: reading every open document sixteen times a
  second is a string copy per document per tick for nothing. A full redraw
  follows only when `moved` is true — the dirty state is the one thing typing
  changes that the tab caption shows.
- **There is no `studio_ui.is_running`, and I wrote one into the poller before
  checking.** It would have raised the first time a run started. The GTK shell
  has no such function either — its timer returns `active` and removes itself —
  so the Qt poller carries a `G.polling` flag, a `timer.every` having nothing
  to remove.
- **NEW PROJECT IS A SECOND ORDINARY WINDOW, NOT A MODAL ONE**, and that is
  deliberate twice over. gBASIC's §0.18 shows a modal CAN be driven — a timer
  keeps running while `qt.open_modal` blocks, so a program answers its own
  window — but §0.15's stated limit is a dialog raised from a HANDLER, and this
  one is raised from a menu item. §0.17 measured two ordinary windows open at
  once with parts scoped per window, so the shape that matches today's
  behaviour is also the shape with no limit in it. The standing rule holds
  unchanged: an async surface is one no test can press.
- **`form to edit` DOES THE WHOLE JOB, which the GTK version could not.**
  Measured: it binds fields AND checks AND a choice from one record, and
  `qt.subject` reads the lot back — so `studio_shell.new_project_options`,
  which walks eight widgets and maps a drop-down index back to a licence id
  through `_index_of`, becomes ONE VERB. The options record was always the
  thing being edited; now it is also the thing the window is bound to.
- **A licence Studio does not ship cannot be chosen.** The id goes in as a
  VALUE and `qt.write` refuses one absent from the choice's list BY NAME, where
  the GTK window maps an index and can refuse nothing. `license_ids` is
  case-sensitive (`Apache-2.0`, not `apache-2.0`) and only `MIT` and
  `BSD-3-Clause` name a holder in the text, so only those two can refuse for
  want of an author.
- **A `choice`'s list is DATA, set with `qt.options` after the window opens** —
  not part of the declaration, because the licences Studio ships are a
  directory listing and not a vocabulary.
- **`qt.is_open` takes a window RECORD and refuses `nothing`**, correctly,
  there being no window to ask about — so "has it ever been opened" is a
  different question from "is it open", and conflating them raised on the FIRST
  press. `qt_np_is_open` is the guard.
- **THE QT WINDOW IS A `QMainWindow`, and the three splits are three DOCK
  AREAS** (gBASIC §0.30, which found that dock panes, a status bar and a
  toolbar were never three pieces of work — all three hang off `QMainWindow`,
  so it was §0.18's question asked of a different root). A window asks for one
  by HOLDING a `docks`, a `toolbar` or a `status`; one holding none is
  untouched.
- **Files dock LEFT, the console BOTTOM, and the five side panes RIGHT where Qt
  TABS them** — measured, `tabbed_with: 4`. That closes a complaint this file
  has carried for two phases: the five side panes were headings in a scrolled
  column ("an undifferentiated list of sentences"), and the last of them sat
  below the fold, where a heading reading "Errors" over a pane you cannot see
  is indistinguishable from one reading "Errors" over "(none)". Each is now a
  titled pane that can be closed, floated or dragged to another edge.
- **The EDITOR is the central widget**, which is what a main window is for, and
  `qt.dock` correctly answers `unknown` for it — docked to nothing.
- **A `dock` is the only shape carrying a NAME AND a CAPTION both**, which
  §0.8's one-slot rule appears to forbid and does not: that wall stands between
  two heads both ending in NEWLINE, and this one has a STRING where the choice
  would be. It needs both — the caption is what a person reads on the title
  bar, and **the name is what Qt keys a saved layout by**: a dock with no
  `objectName` makes `saveState` warn and omit it, so a restored layout would
  come back silently partial.
- **`qt.layout` REPLACES the three divider numbers, and is a larger thing.**
  One opaque base64 blob holding which dock is at which edge, which are tabbed,
  which are closed or floating, and every size — where `studio_model.panes`
  could offer one number per divider and nothing about arrangement, so a
  dragged pane was never something Studio could remember. Base64 because the
  blob is NOT valid UTF-8 (95 of 143 bytes NUL) and `session.json` is JSON.
  `studio_model.qt_layout_of` guards it like every other stored value. (The
  GTK divider numbers, `studio_model.pane_at`, are still read by `ui_panes` and
  nothing else.)
- **An unrecognised layout is REPORTED, not raised.** `qt.restore_layout`
  answers false, which is exactly what a launch meets after the window's own
  declaration changed; losing a saved arrangement is not worth stopping a
  program for. Studio says so on stderr and carries on.
- **It is read in `on <win>.closed`**, because that is the only moment it can
  be: the handler fires before gBASIC forgets the window, and afterwards every
  verb refuses — correctly, since a dismissed window must not go on answering
  with what it was showing. Same shape as the GTK shell reading its geometry in
  `close-request`.
- **THE TOOLBAR IS SCOPED, which is STU-16's lesson applied rather than a
  slip.** Save, Reload, Open Folder, New File, New Folder — document and
  workspace verbs, with `SP_` standard-pixmap icons (all five measured
  resolving on this machine, which has NO ICON THEME AT ALL, where a
  freedesktop name would warn and draw nothing). **Run is NOT there**: that is
  SECTION scope and belongs beside the thing that names the section, so it
  stays on the run strip — a Run button next to "section: sec-1 statements"
  says what it will run and one on a global toolbar does not. STU-16 exists
  because ten toolbar buttons mixed three scopes with nothing saying which.
- **A toolbar's entries are `QAction`s**, the same objects a menu's items are,
  so Save's signal is `triggered` and not `clicked` now. Its part NAME is
  unchanged, which is what kept every other reference to it working.
- **A `status` holds named `text` parts and carries no message itself**: a
  `QStatusBar` has no property for its text (`message` and `currentMessage`
  both absent, `showMessage` takes an argument `qt.invoke` cannot pass), while
  a `QLabel` inside one carries `text` as an ordinary `Q_PROPERTY`.
- **A `docks`' slot is its EDGE, like a `split`'s is its direction**, so
  neither is a part name — found the second time by a dock area turning up in
  the shape golden's name list as though it were addressable.
- **AND THE GOLDEN GUARD PAID FOR ITSELF WITHIN THE HOUR.** `qtshell_shape`
  exited nonzero (it still called the deleted `pane_sizes`) and the guard
  REFUSED TO OVERWRITE the golden — where the same class of mistake had
  silently dropped 61 lines two hours earlier.
- **THE BROWSER'S RIGHT-CLICK MENU IS A `popup`, and it belongs to the WINDOW**
  — a `QMenu` is placed by nothing, so one written inside a `row` is a
  declaration the layout silently ignores, and gBASIC refuses it there. Built
  ONCE holding every item `studio_ui.context_all` names, shown or hidden per row
  by `context_actions`, exactly as the GTK popover is.
- **THREE THINGS LAND BETTER HERE THAN UNDER GTK, and all three are the
  toolkit's doing rather than ours.** (1) Measured, a right-click fires ONLY
  `customContextMenuRequested` — not `itemClicked`, not
  `itemSelectionChanged` — so Studio's rule that a right-click SELECTS and does
  not activate arrives from Qt instead of being enforced in a handler. (2) An
  all-hidden `QMenu` is `isEmpty()` and `popup()` leaves it invisible, so
  `qt.popup` answers FALSE and this file's own "a popover with nothing in it
  reads as a control that failed" is the toolkit's refusal now; the info row
  reports `shown=false`. (3) Naming the handler is what asks for the policy —
  every widget starts at `DefaultContextMenu`, under which that signal is never
  emitted, so a one-line version would have been a handler connected to
  nothing.
- **`G.ctx_index` is the row the menu was raised on**, and every item acts on
  THAT row rather than on whatever is selected when the item is pressed — the
  same reason the GTK shell keeps one. `project-file` and `close-project` name
  that row's project, where the header's items act on the ACTIVE one, because a
  right-click must not change which project you are in.
- **`qt.select` is a TABLE's verb and raises on a field.** "Select what is in
  the name field" is `qt.invoke(… "selectAll")`, a zero-argument method — the
  GTK `select_region(0, -1)` equivalent. The raise aborted the rename handler
  after it had already written the field, so the action came back `selected`
  rather than `rename-ready`: a handler that half-ran.
- **THE BRANCH PANE IS A `table`, because its rows are CLICKABLE** — a branch
  is chosen by clicking one and `+` makes a new one, which a memo of joined
  lines cannot do. `studio_ui.branch_line` is new and composes the row (the
  selection mark, the name, the overlay mark, the staleness note); the GTK
  shell was composing that INLINE, which made it a rendering decision in a
  view. Both shells go through the one function now and the string is
  unchanged, which is why no GTK golden moved.
- **The TABLES pane is a table too** — see "The Tables pane and the grid
  window under Qt" below. `results`, `git` and `agent` are prose and were never
  lists.
- **EVERY SUBJECT THE RECORD DECLARES must exist in the frame that calls
  `qt.open`**, and there are two now. Adding the second broke both `qtshell`
  modes that open a window — `qt.open` refused the whole window — so the
  driver has a function for it rather than a line to forget.
- **AND THAT MISTAKE GOT PAST MY OWN GOLDEN CHECK, which is worth more than the
  feature.** Those two runs exited nonzero and produced TRUNCATED output, and I
  copied it over the goldens, dropping 41 and 20 lines. The
  fixture-independence check passed because it compared **two identically
  broken runs** — agreement-is-not-correctness arriving in the very thing built
  to stop golden drift. Regeneration now refuses on a nonzero exit, on empty
  output, and on a fixture difference, and PRINTS THE LINE DELTA (`151 -> 153`)
  so a shrink cannot pass unnoticed. Restore from git rather than patching
  forward from a damaged golden.
- **`qt.right_click` aims at a tree row** since gBASIC §0.33. Before that it
  could not, the tier clicked a point, every case hit the same row, and the
  golden recorded four identical menus — see "One of our own Qt goldens had been
  asserting nothing" in the switch section.
- **THE GUTTER IS BACK, and it is better than the GTK one** (gBASIC §0.29,
  the second ask built for Studio by name — and the user widened it on reading
  the note: *"I was only thinking line numbers and forgot about break points."*
  The categories are `note`, `section`, `warning`, `error`, `break`). Studio
  writes `section` at every runnable section's start line, which is the whole
  notebook affordance — a cell boundary is otherwise invisible — and `error` at
  the parse diagnostic's line, which is the only thing in the window that says
  WHERE a syntax error is.
- **It also has LINE NUMBERS now, which it should have had all along.** The GTK
  editor never called `set_show_line_numbers`, and gBASIC's own diagnostics are
  `line:column`, so a reader had nothing to count against.
- **NO MARK CACHE, and that is the API shape paying off.** The GTK shell kept
  `shell.marked` and `shell.errmarked`, gated on the outline's revision and on
  the error lines' signature, because GTK's marks are add/remove per line and
  redrawing them is widget churn at caret-move rate. `qt.mark` REPLACES a whole
  category — which is exactly what Studio asked for, because it recomputes the
  list on every redraw and a cache is a thing to get wrong — so writing it
  unconditionally is idempotent and cheap. Two fewer caches than the GTK path.
- **LINES ARE 1-BASED THERE AND 0-BASED HERE.** `studio_ui.section_marks`
  answers 0-based lines (a GTK-era convention); `qt.mark` refuses a 0 by name. The +1
  goes at the ONE call site in `studio_view_qt._gutter` rather than `studio_ui`
  growing a second answer — the parser's own numbering is 1-based and this is
  putting it back.
- **`line_numbers` is a CONSTRUCTION option, not a `Q_PROPERTY`**, so it has
  its own reader: `qt.gutter(win, part)` answers `{line_numbers, marks, width}`,
  or `unknown` for a part with no margin.
- **Section marks survive a failed parse**, which the tier pins: a broken file
  reads back `section marks: [1]` and `error marks: [3]`, because
  `studio_sections._apply` keeps the last-known-good sections. The error mark
  and the Errors pane agree on the line, which is the check worth having —
  either alone passes on a gutter marking the wrong row.
- **`qt.gutter_click(win, part)` exists and nothing uses it yet.** It answers
  which line a click landed on, which is how a breakpoint would be set. Studio
  has no breakpoints; recorded so the next person does not go looking.

#### THE WINDOW HAD NEVER BEEN OPENED ON A REAL DESKTOP, AND THAT IS THE LESSON

**Thirteen green Qt tiers and `./studio qt` did not work.** The user said *"I
keep seeing the old GTK version and I don't think I have actually seen the QT
version, yet"* — true, and the reason was that I had run the Qt path **only**
under `QT_QPA_PLATFORM=offscreen` for an entire phase, while `DISPLAY=:0` was
available the whole time. Offscreen is the right default for the suite. It is
not the same thing as having looked.

Launching it took four minutes and found **three defects, none of which any
tier could see**, plus one more the user found by closing the window:

- **`studio.launch`, NOT `studio.startup`.** `startup` is the STU-0 model load;
  `launch` is that plus the live document manager, the restored drafts and the
  viewer registry. `app.dm` was reaching the Qt entry only as a SIDE EFFECT of
  `create_registered_workspace`, which `startup` calls only `if ws = nothing` —
  so a home with no workspace got a document manager by accident and a home
  with one got none. `./studio qt` died with `unknown record field: dm` out of
  `studio_ui.tab_rows` **before the window was built**, on every home that had
  ever been opened before. The GTK entry has called `launch` since STU-2.
- **EVERY QT TIER `rm -rf`s ITS HOME, so every Qt tier tested a FIRST launch.**
  That is the whole reason a hundred percent pass rate described a path no user
  would ever take: the second launch — which is every launch after the first —
  was covered by nothing. `qtview_reopen` is the answer: it runs one mode
  TWICE against one home and holds both outputs, because the DIFFERENCE is the
  assertion (`documents restored: 0` becomes `1`, the title gains the document,
  `dark applied` goes false to true). A golden holding one launch cannot say any
  of that. **When a fixture is built fresh for every case, "it works twice" is
  an untested claim.**
- **`studio.persist`, NOT `studio.shutdown`, on the way out** — the same
  mistake as `startup` versus `launch`, one line of the same program apart.
  `shutdown` copies the workspace into the session and writes two files.
  `persist` folds the live document manager back into the workspace
  (`_sync_docs`), captures the unsaved buffers as DRAFTS, and writes the active
  project's anchors, branches and overlays out of `app.pstate` — then calls
  `shutdown` itself. So closing the Qt window was dropping the open tab set,
  every unsaved buffer, and every section anchor. **The last is the worst:**
  anchors are what keep a result attached to its section across an edit, and a
  state rebuilt from scratch numbers sections in FILE order — the STU-3
  misattribution, re-entering through the exit path.
- **CANCEL THE `timer.every`, OR THE PROCESS NEVER EXITS.** A repeating timer
  is a live source in gBASIC's own event loop and that loop OUTLIVES `program`.
  The user closed the window; the session was written correctly; the
  interpreter then sat at ~2% CPU indefinitely with no window — and every
  `print` after `qt.run()` was lost in an unflushed stdout buffer, so a
  terminal showed NOTHING. Measured both ways on a 20-line reduction:
  uncancelled, exit 124 with zero output; `timer.cancel(beat)`, exit 0 with all
  of it. The two halves compound — the symptom is "produced nothing and hung",
  which points at the code before the first print rather than after the last.
  gBASIC's own `qt_lifecycle_loop_fixture` and `qt_lifecycle_stop_fixture` both
  cancel; I copied the timer and not the cancel. Fourth appearance of the
  block-buffered-death signature in this file, first as a hang rather than a
  crash.

#### SEEING THE WINDOW: an X11 capture of Studio's own window

Studio can be LOOKED AT from a session now, without the user. Under the
user's Wayland desktop no program may read another's window, but XWayland is
already running: launch with `QT_QPA_PLATFORM=xcb ./studio gui <scratch-home>
<project>`, find the window with `xwininfo -root -tree | grep '"gBASIC Studio'`,
grab it with `xwd -id <id> -silent -out f.xwd`, and convert (PIL cannot read
XWD; a 30-line header-plus-raw-pixels reader does). Ask before opening a
window on the user's desktop; use a scratch home, never theirs.

- **CAPTURE ONE WINDOW AT A TIME, AND LET IT PAINT.** `xwd` copies what is on
  screen in that window's area: a second window on top, or an area the new
  window has not painted yet, shows up as somebody else's pixels. Several of
  the first captures were nonsense for exactly this reason.
- **IT FOUND A BUG IN MINUTES THAT EVERY TIER HAD PASSED.** The browser drew NO
  ROWS on a real display — the empty Files pane the user had reported weeks
  earlier, then blamed on the old dark sheet. Bisected one property at a time
  in a standalone tree: `uniformRowHeights` set on a tree with a depth column
  hides every row, presumably by measuring the row height off the undrawn
  column. Removed from `dress`. The offscreen tiers read a row's TEXT back
  and never its size, so all 202 passed throughout. **A green suite says the
  window holds the right data; only looking says anyone can see it.**
- **`./studio showcase <home> "" <file> [<line text>] [table|newproject|snippet|schema]`**
  puts the real window into a known state (samples open, caret placed, section
  run, a second window raised) and then runs the ordinary event loop — the
  reproducible starting point for a capture, and for the book's screenshots.
  It does NOT pin the clock: a screenshot showing a run "at 1969-12-31" is
  what a pinned one produced.
- **`GBASIC_STUDIO_SHOT=<dir>` turns showcase into a FIGURE** (gBASIC
  cac666c, `qt.capture`): offscreen, at 2x, it writes the window and four
  panes (files, editor, results, console) as PNGs and exits — 1.5 seconds,
  no display. The clock is pinned under it, and two runs over two different
  homes gave byte-identical files, so neither the time nor a host path is in
  the picture. The first rough cut of `docs/gbasic_studio_book_snapshots.md`
  §4.2. Closing the window and then entering `qt.run()` HUNG with every print
  lost; it returns before the loop, as every test mode does.
- **`./studio shoot <script> <out>` is the scripted form, and the book's
  route** (`lib/studio_shots.bas`; docs/DEVELOPMENT.md, "Figures of Studio, from a
  script"). See "Book figures from a script" below.
- **Every SECOND window is a plain `QWidget`**, which neither `QMainWindow` nor
  `QDialog` reaches, so in Dark they were light windows with light text. The
  sheet's `.QWidget` rule matches that exact class and no subclass — not the
  bare-`QWidget` trap — and hands an item view's viewport back to the view.
  The same captures found the grid's white corner button, a text caret after
  each window's title (a keyboard-selectable label takes first focus, so each
  window now focuses its content), and white combo boxes, dark now with
  Studio's own arrow (`share/icons/controls/down.svg`).
- **A `form` drops the label of anything but a `field`** — New Project's
  licence choice has `label: "Licence"` and shows none. gBASIC's, asked upstream.

#### Book figures from a script (`./studio shoot`)

`docs/gbasic_studio_book_snapshots.md` §4.2–4.3, step 2 of its order. A shot
script is JSON lines of `{tool, args}`; most tools are `studio_tools`' own,
run through `invoke` (the gate `./studio mcp` uses too), and seven frame
verbs are the window's: `frame`, `open_samples`, `open_folder`, `caret_to`,
`raise`, `open_window`, `capture`. Every decision is in `studio_shots`
(`shots_check`, headless); the entry point's `qt_shot_*` are adapters, and
`shoot_run` replays `tests/shots/*.shot` through the LAUNCHER, twice.

- **THE WHOLE SCRIPT IS CHECKED FIRST**, every fault reported with its line,
  and nothing opened. A run that stops at step ten has done nine steps nobody
  wanted, and one that skipped a step it did not understand prints a plausible
  wrong picture. Option sets are closed (a misspelt `scale` is refused), and
  `frame` must be the first step: the window is BUILT from it, and an
  editor's theme is construction-only.
- **A figure does not change the project**: an `external` tool is refused at
  the check, and the policy denies it again. A capture's file is a plain
  `.png` NAME in the output directory -- a script is a thing you can be sent.
- **The one `on error` on the path is around `qt.capture`**, whose refusal of
  an unknown or hidden part is a raise listing the parts; the runner prints it
  with the line number and STOPS. That is reporting, not hiding.
- **NO HOST DETAIL IN A PICTURE, and three were found by looking at one.** The
  run time read `05:00:00` -- the pinned clock rendered in this machine's
  zone, so the launcher runs a shot under `TZ=UTC`. New Project's Location
  showed the temp home and its Author my git `user.name`: the fresh directory
  is now `HOME` too, with Studio's home at its default `~/.gbasic-studio`,
  `GIT_CONFIG_GLOBAL=/dev/null`, `USER` unset -- and `default_options` writes
  a location under home as `~/...` (`studio_ui.tilde_path`; `project_plan`
  already expanded it), which is how a person writes it anyway.
- **The same capture showed the grid's Descending check box had NO BOX in
  Dark**: an indicator is palette-painted. `controls/check.svg` and a
  `QCheckBox::indicator` rule, only when the file is there (the `down.svg`
  pattern).
- **`open_document`, an agent act tool, RAISED ON ITS FIRST CALL** -- it read
  `.app` and `.rows` off `nav_rows`, which answers an array -- and had for
  phases, because no tier called it. The first shot script did. Fixed, and
  `acts_open` covers it; a relative path is now relative to the active project
  (through `studio_ui.active_project_path`: `agent_parity` refused the first
  fix, which reached into `studio_model` from an act tool).
- **`move_cursor` moves the MODEL's caret and not the editor's**, so in the
  window the next caret poll would put it back. The window's assistant is
  read-only, so this was not live; the shot runner pushes the caret into the
  editor after it, and reports the caret READ BACK OFF THE WIDGET -- measured
  red (`:15` for `:1`) with the push removed. An MCP server must do the same.
- **Under `set -e -o pipefail` a pipeline that ends in an intended nonzero exit
  ends the whole suite SILENTLY** -- the log just stopped after
  `qtview_samples`. The refusal cases are captured with `|| rc=$?`.
- Skips, with its reason, on a gBASIC that predates `qt.capture` (cac666c),
  which the scratch-pinned 9abf381 archive does.

**PINNED FONTS AND THE PRINT THEME** (`docs/gbasic_studio_book_snapshots.md`
§4.2 and §5, with the user's choice of DejaVu Sans Mono + Noto Sans, and a light grayscale
theme for the paperback).

- **The pin is fontconfig, not a font name.** `share/fonts/fonts.conf` lists
  `share/fonts/` (`<dir prefix="relative">`) and nothing else, and the launcher
  sets `FONTCONFIG_FILE` to it for every shot. Asking Qt for a family does not
  pin anything: a missing family is substituted in silence. Measured: one
  window under three configs gave three different PNGs, and twice under the
  pinned one gave the same bytes.
- **Qt asks for `Sans Serif` by that NAME**, so `fonts.conf` aliases it as well
  as `sans-serif`. Without it the window text fell back to the first font on
  the list, the monospace one, seen in a capture.
- Noto Sans has no `●○▾▸`. The tree's glyphs come from DejaVu Sans Mono, the
  only other font listed, which is deterministic. No italic face is shipped
  because nothing in a figure is italic yet.
- The per-user XDG places (`XDG_CONFIG_HOME`, `XDG_DATA_HOME`,
  `XDG_CACHE_HOME`) go under the shot's fresh home too. `HOME` alone left a
  user who sets them exposed, and `~/.local/share/org.kde.syntax-highlighting`
  is where the June hand-install that shadowed gBASIC's definition lived.
- `shoot_run`'s rerun is OFFERED THE HOST'S FONTS (`FONTCONFIG_FILE` pointing
  at `/usr/share/fonts`) and must still match byte for byte. Measured red with
  the launcher's pin removed: all three PNGs differ.
- **`print` is a FIGURE theme** (`studio_ui.figure_themes`). The menu still
  offers only `themes()`, so `set_theme(app, "print")` answers `bad-theme`. But
  `theme_of` honours `print` from the settings file, because the shot runner
  writes it there, and a figure in the wrong theme would be a plausible wrong
  answer.
- **ONE SHEET, TWO PALETTES.** `dark_qss` became `sheet(dark_palette())`, and
  its output is byte-identical to before (81 lines, compared against HEAD's
  library). `print_qss` is the same rules over `print_palette()`. Two sheets
  would drift apart in which widgets they style.
- The print palette is PURE GRAYS (`ui_settings` checks every entry), and the
  selection is light gray with black text: blue is about 45% gray on paper,
  and white text on it is the least legible thing on the page.
- **`shoot_run` READS THE PIXELS.** `tests/drivers/png_gray.bas` is a PNG
  reader just big enough for `qt.capture`'s output, in gBASIC (`uncompress`,
  `to_bytes`, the five row filters), so the suite gains no Python. It agrees
  with PIL's count exactly (762 and 1,198 on two test images). It reads about
  150 KB of pixels a second, so the tier checks three scale-1 parts and not a
  2x window.
- **IT FOUND A COLOUR NO STUDIO COLOUR NAMED.** The docks' float and close
  buttons are Fusion pixmaps tinted warm (`#d7d6d6`). The print sheet replaces
  them with `controls/close-light.svg` and `float-light.svg` through
  `titlebar-close-icon` / `titlebar-normal-icon`. With that rule removed,
  `part-files.png` reads `181 coloured pixel(s)`. The dark sheet leaves them
  alone, as before.
- **THE PRINT EDITOR IS GRAY NOW** (gBASIC ad1cb9dc, D1 of §0.38: `theme:`
  takes a theme NAME). KDE's own "Printing" was tried first and is NOT gray:
  its strings are red. So Studio ships "gBASIC Studio Print"
  (`share/org.kde.syntax-highlighting/themes/studio-print.theme`), found
  through `XDG_DATA_DIRS`, which the launcher already sets to include `share/`,
  because `GBASIC_SYNTAX_PATH` takes ONE directory. `shoot_print_editor` reads
  every pixel. Red with the light editor: 7,558 coloured.
- **The editor's theme is decided in `studio_style.editor_theme(app)`**, from
  `qt_source_theme`'s dark/light plus `app.qt_print_theme_ok`, which the entry
  point sets by BUILDING a one-editor window (`qt_print_theme_probe`), only
  under `print`. `qt.check` does not look at a theme (measured on both
  builds); `qt.open` refuses a name it cannot have, on an older gBASIC and on
  one where the file is not on the path. Refused, the editor is Breeze Light as
  before and stderr says so. Page names still key on `qt_source_theme`, so a
  name with spaces never reaches a part name.
- **A fonts.conf fontconfig cannot parse is DROPPED, SILENTLY, and the HOST's
  config is used.** One `--` inside an XML comment did it: a print editor came
  back with 14,840 coloured pixels, from the host's subpixel antialiasing, and
  `shoot_run`'s host-fonts rerun could not see it, because both runs fell back
  the same way. `fc-match` cannot see it either: the host's default config
  scans `$XDG_DATA_DIRS/fonts` too, finds `share/fonts`, and picks Studio's
  fonts. The question that works is the pin's own claim, asked with `fc-list`:
  every font fontconfig sees is one Studio ships. `figure_env` refuses a shot
  otherwise, naming the stray font, and `fonts_pinned` checks the shipped file.
- **Grayscale antialiasing is STATED** in fonts.conf (`antialias` true, `rgba`
  none). gBASIC measured 472 subpixel-fringed pixels in a capture under a host
  config with `rgba` RGB. Under Studio's pin, with or without the rule, the
  figures are byte-identical: the rule is there so a changed fontconfig
  default cannot bring the fringes back.
- **`mid` IS 0-BASED.** I wrote two 1-based checks in this change. One reported
  every gray as coloured, and the other printed `#73716` for a colour.

#### Studio over MCP (`./studio mcp`)

`docs/gbasic_studio_book_snapshots.md` §4.4, step 3 of its order. The protocol
is `lib/studio_mcp.bas` (headless, `mcp_protocol`); the server is the `mcp`
mode in `app/studio.bas` (`qt_mcp_*`), and `mcp_session` drives it through the
launcher.

- **ONE PERFORMER FOR `shoot` AND `mcp`.** `qt_step(plan, tool, args)` answers
  `{ why, text, file }` and prints nothing. `qt_shot_run` prints the `line N`
  lines, `qt_mcp_call` builds a reply. The plan carries what differs: the
  policy, the run wait, whether a long read answer is clipped, and whether a
  run still going after the wait is a failure (`shoot`) or an answer (`mcp`,
  `run_on`). `shoot_run` did not move.
- **The tools are the shot vocabulary**: `studio_tools.registry()` plus the
  frame verbs less `frame`, plus `shot_script`. Because they are the same,
  the session comes back as a script (`studio_mcp.record`, `script_text`).
  Measured: in a fresh home, the captures the client received and the ones
  `./studio shoot` draws from the recorded script are BYTE-IDENTICAL.
  `mcp_session` checks both.
- **NOT gBASIC's `mcp.handle`.** Its tool result is text only, and `capture`
  answers with an image block. `tools.dispatch` also wants one function value
  per tool, which cannot close over the app. The protocol is the same:
  newline JSON-RPC, notifications unanswered, a failed tool a result with
  `isError`. An upstream ask worth making: content blocks in `mcp.handle`'s
  results.
- **STDOUT IS THE PROTOCOL.** Nothing on the serving path may `print` except
  the reply. `mcp_lines.bas` decodes every line and counts the ones that are
  not JSON-RPC.
- **`--line-buffered` IS LOAD-BEARING, and only a conversation can show it.**
  A piped batch of requests reads fine block-buffered, because everything
  comes out at exit. `mcp_client.bas` talks one request at a time through
  `mcp.connect`. Measured red with the flag removed from the launcher: *"the
  server did not answer within 10 seconds"*.
- **REQUESTS ARE AN EVENT SOURCE (2026-11-16).** It was a loop blocked on
  `input()` with no `ui.run()`, Qt driven call by call, so offscreen only: a
  visible window would not repaint between requests. gBASIC's
  `watch(stdin.lines)` delivers each line inside `ui.run()`, so the `mcp`
  branch registers that watch and falls through to the SAME poller and loop
  the window uses (`qt_mcp_line` answers one line). A named home's window is
  therefore VISIBLE (the launcher no longer forces offscreen there; a fresh
  home still is), and a run a call stopped waiting for is handed to the
  poller (`G.polling`), so it finishes on screen with no request to move it
  -- measured with a probe in the poller's final tick, then removed. End of
  input or a blank line closes the windows; after `ui.run()` the mode saves a
  named home, prints NOTHING (stdout is the protocol) and EXITS -- a person
  can close the window while the client still holds stdin, and a live stdin
  source would keep the process waiting for it (measured). `mcp_session`
  passed unchanged through the new path, captures byte-identical included.
- **The external tier is DENIED and NOT LISTED** unless
  `GBASIC_STUDIO_MCP_EXTERNAL=auto`. Then it is `auto`, not `confirm`: a token
  the model hands back to itself confirms nothing, and the client's own
  per-tool approval is the human's say. An external act that ran is recorded
  as a COMMENT in the script, because `shoot` refuses the whole script over
  one.
- **A fresh home (no home, or `-`) is a figure's world.** The launcher's
  `figure_env` (shared with `shoot`) sets up the pinned fonts, `HOME`, XDG and
  UTC, and the mode applies the default frame and the pinned clock. That is
  what makes the client's picture the replay's picture. A named home is the
  user's own: no frame, a real clock, and `studio.persist` at the end.
- **`move_cursor` pushes the caret into the editor**, through the same
  `qt_shot_push_caret` `shoot` uses, and the act answers with the caret read
  back off the widget (`slow.bas:6` for line 5).
- **`env()` of an unset variable is `unknown`, and `unknown = "1"` makes an
  `if` refuse.** Written `default(env(...), "") = "1"`.

#### Results under their sections (gBASIC §0.38, `qt.blocks`)

`docs/gbasic-studio-research-teaching-publishing-ideas.md` §4, stage 2's first
half: a section's last result shown UNDER THE SECTION, in the editor. gBASIC
draws a block in a gap between two lines without touching the document.

- **Every decision is in `studio_ui`** (`inline_plan`, `inline_items`,
  `block_event`, `toggle_inline`); `ui_inline` asserts it headlessly and
  `studio_view_qt._inline` sends it. `qtview_inline` reads the blocks back off
  a real editor -- the line Qt has each on NOW -- and the editor's text after
  every step: a result is display, never source.
- **TWO HALVES, because the poller asks sixteen times a second.** The PLAN is
  cheap (which result, which line, its standing, what is folded) and is what
  the renderer compares; the ITEMS read captures, and are built only when the
  plan moved. A result id stands for its content, which never changes under
  one id.
- **OR WHEN QT HOLDS A DIFFERENT NUMBER OF BLOCKS THAN WERE SENT.** A theme
  change rebuilds the editor (the theme is in the page's name), and the new
  one has no blocks while the plan is unchanged. Measured red with the count
  check removed: `theme-set: (no blocks)`. A block Qt drops with its deleted
  line is caught the same way.
- **The line is the section's LAST, from the CANONICAL outline** (the text on
  screen); the standing is judged against `branch_sections`, as the results
  pane judges it, so an overlay does not mark its own results stale.
- **Only a table the section MADE OR CHANGED.** The vars capture is the whole
  scope after the run, replay included, so without `mark_changes`' "same"
  filter a table built at the top was drawn under every section below it --
  seen in the first `ui_inline` output. The comparison is shallow (kind,
  type, count); a section that rewrote rows without changing how many is not
  seen there, and the Tables pane still offers it.
- **No block for a run with nothing to show.** A gap under every function
  definition saying "(no output)" is noise; the results pane has the record.
  A refused run filed no result and shows none: the strip and Errors say it.
- **Collapse is PER BLOCK, keyed `doc_id:block id`, in memory only.** The
  first version keyed it by section, so the collapse control on a section's
  TABLE did nothing -- found by `qtview_inline`, not by reasoning.
- **Older gBASIC: probed, not caught per call.** `qt_blocks_probe` asks
  `qt.blocks` of a window never opened: "is not open" means the verb exists,
  "does not define" means it does not. No window is built, so nothing flashes.
  Without it no `block` handler is attached (an older `qt.check` would refuse
  the signal) and the results stay in the panes; the tier SKIPs.
- `qt.block_event()` does not say which editor; only the active one is sent
  blocks, so the event is about the active document.

**Hovering shows a variable's value (2026-12-08, gBASIC 8b618550).** An
editor's `hover` handler (injected with `block`, only under `notebook`)
asks `studio_ui.hover_text(app, line, column, word)`: the variable named
`word` in the last result of the section the pointer is in, on the branch
in front, written as the Section pane writes it, plus "from the last run of
sec-N" and its standing; "" (no tip) for anything else. `qtview_inline`
hovers three words.

#### Documentation comments as prose (gBASIC §0.38 B)

Stage 2's second half. A run of `''` comment lines is Markdown, shown as a
`markdown` block that COVERS the run's first line, with the rest of the run
folded (`qt.fold`). The block goes in the same `qt.blocks` replace as the
results -- the verb replaces the whole set, so two senders would erase each
other -- and the folds are sent with it.

- **`''` is the marker**, the one gBASIC's `source_comments` documentation
  names. A run is the CONSECUTIVE `''` lines within one parser comment, so a
  plain `'` line splits two paragraphs and stays a comment; a trailing comment
  is never prose. Which lines are comments is the PARSER's answer, so `''`
  inside a string or an `sql` body is not prose.
- **The caret's run is shown as text, and that is the whole editing model.**
  `sync_cursor` answers `reveal` when the caret crosses into or out of a run,
  and the caret poll redraws on it as on a section crossing. A click on prose
  (`block_event` → `prose-edit`) puts the caret on its first line and focuses
  the editor. Measured red with the poll's `reveal` removed.
- **A file that does not parse keeps its prose.** `source_comments` answers only
  the comments before the error, so past the last comment it read the lines are
  scanned as text -- wrong only for `''` in a string below a syntax error, and
  only until it parses. The first version kept the cached runs at their old
  LINES, and lost every paragraph below a line typed above them.
- The runs are cached on the document's content (`app.prose_cache`), because
  the caret poll asks sixteen times a second.
- **Prose has NO header (2026-12-08, gBASIC ace47a0d, Matthew's choice):**
  no collapse bar over a paragraph, so it reads as part of the page, and a
  paragraph no longer folds (a header-less block cannot be collapsed). Until
  then the collapse control worked on prose, titled by its first line.
- `prose_possible()` is `has_builtin("source_comments")`; on an older gBASIC
  there is no prose and `ui_prose` SKIPs. `sync_cursor` calls into it on every
  caret move, so the guard is not optional.
- **A prose run between two top-level statements ENDS a statements section**
  (`studio_sections._prose_breaks`), the way a Markdown cell does. Without it
  every statement in a file was one section, and its output landed after the
  last listing, under paragraphs about other code -- found by the first
  export. The run finder moved into `studio_sections` for this
  (`prose_runs`, `doc_marker`); `studio_ui` delegates. Only files with `''`
  between statements are affected, and no golden moved.

#### Step breaks: a margin click splits a section (2026-11-30)

The user's design, for statistical work and data flows run in steps with
output between them, at places only the author knows. A click in the margin
beside a TOP-LEVEL statement puts `'' ---` above it, at its indentation
(`studio_ui.toggle_step_break`); clicking the marker, or the line under it,
takes it out. It is in the FILE, by the user's choice -- visible, carried by
git and every editor, ignored by plain gBASIC, never drifting -- and it is a
`''` line, so it splits a statements section by the prose rule that already
existed: no new section logic. The margin's `break` glyph sits on it.

- **Undoable.** The answer carries the change as an `edit`, which the handler
  applies with gBASIC's `ui.replace_text` -- one undoable step, the caret
  staying on its text -- BEFORE the redraw, so the redraw finds the editor
  already holding the model's text and writes nothing. Measured red with a
  whole-text write instead: the caret went to 1:1 and Ctrl+Z could not take
  the marker out. **Insert SQL… and the schema's Insert take the same route**
  (`studio_ui._insert_edit`, applied by `qt_insert_edit`), so a builder's
  statement comes back out with Ctrl+Z too -- `qtview_snippet` undoes one,
  red with the edit switched off; `ui_builders` checks the edit gives exactly
  `_insert_at_line`'s text at the top, middle and end of a file.
- **Refused by name** inside a loop, on a comment or a blank line
  (`break-not-here`), and where a section already starts (`break-already`):
  a declaration, the first statement, a statement after a `''` paragraph.
- **Known:** a split and its undo give the reunited section a NEW id (the
  matcher compares with the previous state, not the one before), so results
  filed under the original no longer show as that section's.
- `ui_steps` decides it headlessly; `qtview_steps` presses the margin
  (`ui.gutter_press`) and the editor's own undo.

**Inline blocks are labelled** (the same day): a block's title says what it is
first -- `Output -- sec-2 ...`, `Error -- ...` for a failed run, `Table -- ...`
-- in words, the figure fonts lacking the arrows; a failed run's errors sit
under `-- errors --`.

**And toned** (gBASIC's `tone:` on `ui.blocks`, 2026-11-30, asked by Studio):
results and tables are `output` (a bar and tint in the theme's `accent`), a
failed run `error` (the theme's `error`), a lesson's notes `note`; prose stays
plain. Studio's dark palette carries `accent` and `error`; the PRINT palette
carries GRAY ones, or gBASIC's defaults would put orange and red into a
black-and-white figure. `qtview_inline` reads each tone back from Qt.
**The suite now needs a gBASIC whose blocks take `tone:`** -- `too_old()` in
the launcher probes for it in an offscreen child (a window that is not open
answers before it looks at a block, so nothing cheaper can tell) and refuses
an older one by name; pin the installed or a newer build.

**Tables under a section** (the user's design, 2026-11-26; gBASIC 6328f0f6):
a table block is `resizable`, numbers right-aligned (`numeric_columns`), rows
numbered. `studio_ui.table_block_content(src, tall)` is the whole shape: WIDE
is the fields across the top; TALL (the user's mcli view) transposes it, row
numbers across and the field NAMES down the left as row labels
(`row_names`, `row_align` per field). The block's events mean:
**corner** toggles wide/tall (`toggle_tall`, kept per block in
`app.inline_tall`), **title** pops the table out to the grid window
(`open_block_table`: the fetched export if there is one, else the sample),
**resize** keeps the height the grip left (`set_block_height`,
`app.inline_heights`) -- all in memory, keyed `doc_id:block id`, and all in
`inline_signature` so a change is sent. `ui_tableblock` decides it headlessly;
`qtview_inline` presses corner, corner, grip and title on a real editor and
reads the table back. **Not done: rows fetched as you scroll.** An asking
table block's callback is told (row, column) and not WHICH block asks, so the
editor sends the held sample (about 50 rows) and the title is the way to the
whole table. **Since gBASIC 26d0ee26 (2026-12-08) a FETCHED table's block
asks for its cells** from the export (`studio_ui.table_block_asking`,
`app.inline_srcs`, the window's `qt_block_cell` & co.), wide or tall, so
it shows every row as you scroll; the sample is still held.

#### The data view: large data files (2026-12-01, engine first)

Matthew's design: a view for large DATA files -- delimited first, then
fixed-width and XML -- for finding what will not parse, in files his work
has at 193 MB. Read-write: "sometimes we do need to make edits in place".
`lib/studio_data.bas` is the engine; the window comes next.

- **Never held whole.** One pass notes the byte offset of every 256th line
  and a line is read with `read_at` from its block (8 blocks cached), the
  `from_export_file` shape. Measured on a generated 207 MB, 3.5-million-line
  file: 8.2 s in 1 MB steps of at most ~57 ms, 37 MB, so the pass runs on
  the window's timer and rows near the top show at once.
- **The pass finds the problems**: a field count other than the expected
  one (quoted delimiters counted properly), an unbalanced quote, bytes that
  are not UTF-8 (with the offset), a CR INSIDE a line (a CRLF file's line
  ends are not problems), a blank line, no line end at the end. A 1 MB block
  with no quote, no interior CR and valid UTF-8 needs only the delimiter
  count per line, done inline: a function call per line had doubled the pass
  (8.7 s -> 15.9 s, measured), so only a failing line pays for `_check`.
  Kept to 10,000, then counted.
- **The shape is guessed, then said**: the delimiter (tab, comma, pipe,
  semicolon) that splits the first 64 KB most consistently, and a header
  when line 1 has no number and a column below does. `set_shape` overrides
  both and re-indexes.
- **Edits are an overlay** (`set_line`, `with_field`, `revert_line`), and
  `save` streams the original through to `<file>.gbstudio-save` with them
  swapped in, then `atomic_replace`s it: three fixed rows of a 193 MB file
  cost three rows of memory, a crash leaves the original whole, and CRLF and
  a missing last line end are kept.
- **The sample is generated** (`tests/drivers/datagen.bas ROWS PATH`):
  deterministic, with a surplus field, a missing one, an unbalanced quote, a
  Windows-1252 byte, an interior CR, a blank line and a truncated last line
  at known rows. Matthew's work files stay at work. `data_engine` runs it at
  10,000 rows, including the same answer in 4 KB steps as in one.
- **Find over the file** (`find_line`): a block's raw bytes are tested
  first with one regex pass in C, and only a block that matches (or holds an
  edit) is split and walked. A whole 207 MB scan: 0.18 s; splitting every
  block first took 9.8 s (measured). The regex must be multi-line ("m", as
  `studio_find.compile` makes it): the block test may never be stricter than
  the line test, and without "m" a `^` matched only at a block's start.
- **The window** (File ▸ Open Data File…, or a file row's Open as Data):
  an asking grid with a flag column ("edited" or the line's first problem)
  and a "(more)" column for fields past the expected ones; the selected
  row's raw line in a one-line editor showing tabs and spaces, whose CARET
  names the column in the status line (`row 2000 · column 4 "sku" =
  SKU-12000 · byte 111673`) -- a table answers only its selected ROW, so
  the current cell is asked of gBASIC; Apply line / Revert line / Save; Find
  (Normal or regex) over the file; a Problems list whose rows jump there
  (`scroll_to` takes a row on a table). Indexing runs a step per tick of
  the window's timer. The grid takes `grow: 3` and the Problems list
  `max_height`, found by looking at a capture.
- **THE CURRENT CELL (gBASIC 0ebbce30, 2026-12-02).** The grid's `chosen`
  (an asking table has one now) reads `ui.current` -> `{ row, column }`,
  shows that row's line and puts the raw line's caret on that field's start
  (`studio_data.caret_of_cell`), so the status line names the column by the
  caret's one rule; the arrows along a row move it. Until then an asking
  table had no `chosen` and the selection was READ each tick. `qtview_data`
  selects cells in a delimited and a fixed-width file and presses Right.
- **NEVER REBUILD A WINDOW FROM ITS OWN HANDLER.** The delimiter choice's
  `changed` closed and rebuilt the data window, deleting the widget whose
  signal Qt was still delivering: a segmentation fault in 9 runs of 10
  (measured), stdout lost with it -- `--line-buffered` showed where. The
  handler now asks (`qt_data_rebuild_later`) and the next tick rebuilds;
  Save too. 10 runs of 10 clean and identical after.
- **A LARGE FILE OPENED THE ORDINARY WAY IS ASKED ABOUT** (Matthew, same
  day): `activate_row` answers `big-file` and opens nothing for a file over
  `big_file_bytes()` (20 MB) that is not already in a tab, and the window
  asks with `ui.confirm` -- worded "Load all of it into the editor?", so the
  DEFAULT, No (a Return without reading), opens the data view. Yes calls
  `open_anyway`. The assistant's open_document lists `big-file` as a refusal,
  so it is told the file did not open. `ui_bigfile` and `qtview_data`
  answer the real dialog both ways.
- `open_data` and `line_text`, not `open` and `line`: names a builtin could
  take, which would shadow at every load.

#### Fixed-width files in the data view (2026-12-01)

Matthew's ask: fixed-width files are "chaos" -- record types, sections laid
out differently, trailing spaces stripped in some, vendor specs sometimes but
mostly "look at the file and figure it out". `lib/studio_fixed.bas` guesses;
`studio_data` reads, checks, edits and saves by the guess; the window shows a
ruler and takes corrections at the raw line's caret. `fixed_engine` asserts
the engine headlessly over `tests/drivers/fwgen.bas`'s file (four types, one
stripped, accented names, five planted faults); `qtview_data` presses it.

- **`ari_discover` was measured first and does not fit**: it models
  print-image REPORTS (anchors, tokens, families across sources); on a
  fixed-width file it refused at default support and split families by the
  words in the values. Its own design notes say columns inferred from where
  values sit was a defect; the profile answers that with ALIGNMENT (text
  owns the blanks after it, a number those before it, a column blank between
  two fixed ends is a GAP that must stay blank) and keeps values as text.
- **A boundary between ragged text and a right-aligned number is unknowable**
  from data: put halfway and marked `guessed`, shown in the status line.
- **Record types only when the groups really differ**: each sizeable group's
  lines are read by every other's layout; if nine in ten fit, the code is not
  a type (a file of account numbers split by its first digit -- whose groups'
  layouts still LOOKED different, one's amounts all four digits wide).
- **0.5% of lines may break a column's pattern** (one tab, one shifted line),
  and a padded type's off-length lines are left out of the profile: they are
  the faults the view exists to find.
- **One regular expression per good line** (code, `.{w}` fields, ` {w}` gaps,
  nested optional groups for a stripped type), `contains` once a line: a
  generated 262 MB file indexes in 7.3 s, steps of at most 69 ms, 40 MB. The
  per-field `mid`/`trim` first version took 19.8 s with 175 ms steps. The
  same expression over a whole block with `replace` was 1.2-2.8 s a MB:
  PCRE2's interpreter, quadratic in the subject on this pattern (gbasic-71
  reproduced it in PCRE2 alone). gBASIC 9e297999 (unpushed at the time)
  JIT-compiles every regex, about 1 ms for the block; `GBASIC_REGEX_JIT=0`
  turns it off. **Installed and measured (2026-12-08): no gain.** A
  whole-block check skipping the per-line regex ran 6.1-6.4 s on a
  generated 240 MB file against 6.2 s line by line, alternated three times
  (a first 6.0 vs 6.6-7.1 was the machine's load moving); with no regex at
  all it is 5.0 s. Studio stays line by line.
- **The ruler and the raw line are `source` parts in one `cells` grid**: a
  memo's font is proportional, and the first capture's ruler lined up with
  nothing.
- A layout change re-indexes (every problem depends on it) and rebuilds the
  window on the next tick (the rebuild rule); the notice rides across the
  rebuild (`qt_data_rebuild_saying`). Saved layouts are `<home>/layouts.json`,
  name -> layout, in the home because a data file's folder is often not
  Studio's to write in.
- `finish`, not `end`, is a field's last column: `end` is reserved.
- **Show one record type (2026-12-08).** A Show choice (All record types,
  Only type X) puts one type's lines in the grid, under that type's OWN
  field names (`studio_data.show_type`; the window is rebuilt, the
  columns being data). No list of line numbers is held -- a file can have
  millions: each 256-line block's lines of the type are COUNTED from its
  raw bytes with one `^code` regex, from the offsets the index already
  notes, a step at a time on the timer (`show_step`; 640,000 of 3.2
  million lines of a 240 MB file in 0.45 s, 0.2 ms a block). A row is a
  binary search of the cumulative counts, then that block's lines of the
  type, cached (`row_line_of`, `row_of`). Counting inside the index pass
  instead cost EVERY file 53% (5.3 -> 8.1 s), shown or not. A jump to a
  line of another type (a problem, Find) shows every type again and says
  so; a rebuild lands on the type's first line. An edit that changes a
  line's code is not recounted until the file is reopened. `fixed_engine`
  maps rows across a block boundary and back; `qtview_data` presses it.
- **A vendor's specification imported (2026-12-08).** Import Spec… in the
  layout row reads a field table copied out of a PDF or a spreadsheet as
  CSV or tabs (`studio_data.import_spec`, `studio_fixed.from_spec`). The
  columns are found by the HEADER's words (record, name, start, end,
  length, data type; "end position" is an end before a position, "record
  type" a record before a type), so order and spelling vary; positions are
  1-based; a record column's blank cells carry the code above; the code
  field is Studio's own (1-kw). What a spec does NOT say is read off the
  file's sample: padding, and the width past the last field -- found on the
  first run, a spec ending at 62 over lines padded to 80 made every line a
  problem (8001); the width is now the larger of the two, the filler a gap
  that must stay blank. Refused by name: not a table, no start column, no
  fields, codes of mixed length, overlapping fields (both named).
  `fixed_engine` imports the generator's own layout as a spec and finds the
  same 5 faults on the same lines as the guess; `qtview_data` presses it.
- **Not done:** "Discover with ARI" for report-like stretches.

#### XML in the data view (2026-12-08)

Matthew chose the raw view first (the records-as-a-grid second): the file
as lines, the element at the raw line's caret in the status line, and
what is not well-formed in Problems. `lib/studio_xml.bas` is the scanner;
`studio_data` runs it from the index pass (`_xml_lines`) and answers the
path (`xml_path`). `xml_engine` asserts it headlessly over
`tests/drivers/xmlgen.bas`'s file (2,000 orders, six planted faults and
the end left open, plus a 300-line comment, CDATA, entities, a tag over
two lines, an instruction -- none of which may be reported);
`qtview_data` presses it.

- **Not `xml.parse` or `xml.reader`**: the first holds the tree, the
  second stops at the first fault, and a data file wants every fault. The
  scanner keeps a stack and RECOVERS: an end tag found deeper in the
  stack closes what is above it (one problem, naming the path left open),
  one found nowhere is reported and skipped.
- **C does the common case.** A complete leaf element is replaced by a
  bare `<name/>` with one `replace`, repeated until nothing changes, so a
  well-formed record becomes `<order/>` and gBASIC's loop sees only what
  is open at a block's edge: 1.8 s for a generated 170 MB file against
  16.5 s tokenizing every tag (12.4 million). The marker keeps the NAME,
  so each open element still counts its children by name, and the path
  says `order[1834201]`. The whole index, lines and scanner, is 7.2 s for
  that file (8 million lines). A block with anything not plainly
  well-formed is scanned again token by token from its mark, with lines.
- **The state before every 256-line block is kept** (`src.xml.marks`,
  beside `offsets`): the open elements, each with its position and its
  children's counts, and any comment or tag the block starts inside. The
  path at a caret is one block's exact scan from its mark.
- **The element at the caret holds the character AT the caret**, so a
  caret on the `<` of `<sku>` is in `sku`; a chosen row or cell puts the
  caret on the line's first mark. Inside an attribute value it ends
  `/@name`; inside a comment, "(in a comment)".
- **No repeated group that backtracks**: `(?:(?!-->)[\s\S])*` over a
  300-line comment raised "JIT stack limit reached" (gbasic_asks.md); the
  patterns are possessive.
- Found by: `.xml` (and `.xsd`, `.xsl`, `.svg`, `.rss`, `.atom`) starting
  with `<`, or any file starting with `<?xml`, after a BOM and white
  space. The Delimiter choice offers XML to say so by hand.
- **A hidden part's caption stays on screen** (seen in a capture: the
  fixed-width choices' "Positions in" and "Show" beside a delimited
  file, since the data view began). Each now sits in a named row that is
  hidden instead; and Show's own visibility is set AFTER the loop that
  showed every fixed-width part, which had been undoing it.
- Not checked: duplicate attributes, XML's full Name rules, `--` in a
  comment, DTD validity, namespaces. An edit is not re-checked until the
  file is read again.
- **Records as a grid (the second half, the same night).** Show offers
  "Each <order> a row" for every child name of the root that repeats
  (`xml_record_names`, kept on `src.xml.names` by the index); the columns
  are the attributes (`@id`) and child names of the first 20 records. NO
  LIST of records is held: each block's MARK already counts the root's
  children by name, so a row is a binary search of the marks and one
  block's exact scan (`studio_xml.starts`, cached like a type's block);
  the record is read to its end tag (`element_end`) and parsed ALONE with
  `xml.parse` (an entity the DOCTYPE declared is escaped first: a record
  parsed alone has no DOCTYPE). 15 rows of every column anywhere in the
  170 MB file: ~20 ms. A leaf child's text is the cell, repeated ones
  joined " | ", one holding elements "(2 item)". The flag is the first
  problem on any of the record's lines, else "record" when it will not
  parse alone, and then its cells are empty. A cell clicked shows the
  line holding that child, the caret on it (on an attribute's value);
  `studio_data.cell_place` answers that for every kind of file. A jump
  to a line in no record shows the lines again and says so. Records are
  the ROOT's children only; one file line holding many records (a
  minified file) is one line to the index and not handled.

#### The Run menu and its keys (2026-12-01)

Run Section (**Ctrl+Enter**, main or keypad), Run Section and Go to the Next
(**Ctrl+Shift+Enter**: `studio_ui.run_and_advance` puts the caret on the
first line of the next section in the file, only when the run started), Run
All, Stop, Force Stop, Live (checkable, set from the model on the redraw like
the Settings marks) and Restart Session -- the strip's buttons, given keys
and words. A QAction carries a shortcut; a button does not.

- **SHIFT+ENTER IS RUN AND GO TO THE NEXT (2026-12-08, gBASIC 28d47cdb:
  a window's shortcut wins over an editor's key).** In the boxes for
  writing -- the Assistant's composer, a workflow's reason, the overlay
  editor -- it stays a line break: the handler asks which of
  `studio_ui.line_break_parts` has the keyboard and types it
  (`qt_line_break`, one undoable edit). Ctrl+Shift+Enter is kept. The
  history: the user asked for the notebook pair,
  Ctrl+Enter and Shift+Enter; Qt's text editor took Shift+Return as a line
  break before any shortcut saw it. Measured with `ui.key` inside the
  editor: the text gains a line and no handler runs. The first tier missed it
  -- it compared the text AFTER a redraw, which writes the model's text back
  over the editor and hid the inserted line; `qtview_live` now reads right
  after the key. Run-and-advance is Ctrl+Shift+Enter until gBASIC lets an
  item's shortcut win over an editor's key (docs/gbasic_asks.md); the tier
  asserts Shift+Enter is still the editor's, so the day it is not, it says.
- **Esc is the Run menu's Stop** (Matthew, 2026-12-01, so stopping is one
  key in Studio and gBASIC's terminal notebook): Esc stops, a second Esc
  while the run is still stopping forces it (`studio_ui.stop_key`), and with
  nothing running the handler does NOTHING -- no redraw, no status -- so Esc
  keeps whatever else it does. Measured in the editor, unlike Shift+Enter:
  Qt's editor lets Escape through to the shortcut. In a live session the
  second Esc kills the kernel, as Force Stop does. The Stop BUTTON stays a
  plain stop. `qtview_live` presses it during a running loop (5 of 5 stable).
- Run Section and Run All bring the console forward (`qt_console_forward`),
  since Search results may be in front of it.

#### Find and Replace (2026-12-01)

The user's ask: Notepad++'s options. Search ▸ Find… (Ctrl+F), Replace…
(Ctrl+H), Find in Files… (Ctrl+Shift+F) open ONE ordinary window, a `form to
edit` over the options record; F3 / Shift+F3 search again without it.
Normal, Extended (`\n \r \t \0 \xNN \uNNNN \dNNN \oNNN`) and Regular
expression (PCRE2, `^`/`$` per line, `. matches newline` a box), match case,
whole word, wrap, backward, In selection; Find Next, Count, Mark All, Clear
Marks, Find All in the document or every open one, Replace, Replace All,
Replace All in every open document, Find in Files and Replace in Files, with
a folder, filters (`*.bas *.md !test_*`), sub-folders and hidden.

- **THE WINDOW IS ONE PRESS (Matthew's redesign, same day).** Eleven
  buttons became: "Do" (Next / All / Count / Mark), "Apply to" (Current file
  / All open files / Files in a folder), a Replace check beside "Replace
  with", and ▲ Up / ▼ Down to run it (Enter in Find what is Down).
  `studio_ui.find_do` maps the three onto the functions that already did
  each thing and answers one shape; Next and Mark are always the current
  file (Notepad++'s rule), Count ignores Replace, All with Replace is
  Replace All / in open files / Replace in Files (still armed). Ctrl+F
  unticks Replace, Ctrl+H ticks it, Ctrl+Shift+F chooses Files in a folder,
  whose fields show only then. F3/Shift+F3 are always a plain Next. The two
  text boxes line up because they are one `cells` grid (`ui.at` reads both in
  column 1). **Polished 2026-12-02 (gBASIC db1a7e00, 02225d7d):** Search mode
  and Do are RADIOS (`radios: true`); every caption is right-justified
  against its part by a stretch in a box in the cell (`_caption`); Up and Down
  are centred under the column by a stretch either side. `qtview_find` reads
  the radios back and asserts the layout from parts' `x`/`width` (measured
  from the window's corner): the captions' right edges agree, the pair's
  middle is the column's -- both red with the stretches taken out. `ui.at`
  answers only for a cells grid's DIRECT parts, not one inside a box. A
  `form` needs a subject to bind, so the parts are read one by one
  (`qt_find_opts`).
- **One engine, one matcher**: `studio_find` compiles every mode to a PCRE2
  regex (Normal is `\Q...\E`, whole word is a lookaround pair rather than
  `\b`), so positions are always `match_all`'s codepoints, and come back as
  1-based caret ranges `ui.select_text`/`ui.replace_text`/`ui.highlight_text`
  take as they are. `find_engine` asserts it; `ui_find` the presses;
  `qtview_find` the window, including the keys pressed INSIDE the editor
  (it does not eat Ctrl+F or F3).
- **Every replace is ONE undoable step** (`ui.replace_text`), with the model
  edited in step, as a step break's is; `qtview_find` undoes a Replace All
  with the editor's own Ctrl+Z. Replace All in open documents gives each
  editor in a tab its own step.
- **Replace in Files ARMS** (the Delete rule): the first press says how many
  in how many files, the second does it only if nothing about the search
  changed (a hash of the options, folder and counts). An OPEN file is changed
  in its tab, unsaved, never written under it; a closed one is written with
  its line ends kept (`ui_find` checks a CRLF file).
- **A buffer is LF**, so `\r\n` typed into Extended or Regular expression is
  read as `\n`. A file with a NUL is binary and skipped; a walk stops at
  20,000 files and says so; a file over 8 MB is skipped.
- **Search results is a BOTTOM dock, tabbed with the console.** As a sixth
  tab on the right it widened that dock by 102 px (the MCP capture measured
  385 -> 487), taken from the editor. A Find All raises it, Run Section and
  Run All raise the console. **Which tab is in front cannot be read back**:
  `ui.dock` answers `visible: true` for both (measured), so the raises are
  made and not asserted -- asked upstream.
- A bad regular expression is answered with PCRE2's reason, never raised
  (`on error` around `regex()` in `compile`, at the boundary where a person's
  typing meets the engine).
- **Not done:** Notepad++'s Mark tab options (bookmark lines, purge),
  `\u`/`\U` case conversion in a replacement, several searches stacked in
  the pane (one at a time), a Find window per document.

#### Live mode: a section run alone in a kept session (2026-11-30)

The user's design (docs/gbasic_asks_live_session.md), on gBASIC's
`gbasic --kernel`: **replay** for applications (exact, reproducible), **live**
for analysis (fast, stateful). The Live box on the run strip is per document,
gBASIC only, and in MEMORY -- a session does not survive closing Studio, so
neither does the choice, and a document opens in replay, the mode whose
results reproduce. `studio_kernel` is the child: one per document in
`app.kernels`, started by the first live run, ended by Restart Session,
unticking Live, Force Stop, or the window closing (`end_kernels`).

- **A live result is an ordinary session record.** `studio_session.run_live`
  sends up to four chunks at once (the kernel queues them): changed
  functions and shapes, a variable dump BEFORE, the section, a dump AFTER
  (Studio's own epilogue, unchanged -- measured working as a chunk).
  `tick_live` lays the replies into `out_raw`/`stderr_raw` as a replayed
  first section's are, so `finalize`, the result store, the panes, inline
  blocks and tables are the replay path's. The kernel reports DOCUMENT
  lines, so there is no map; a diagnostic is re-encoded as the
  `--json-diagnostics` line `parse_diagnostics` reads.
- **Functions and shapes are kept current** by every live run (sent when
  changed or never sent), as replay hoists them -- but ONLY where replay
  could see them (`_live_visible`: above the target, or a top-level
  declaration below it when a `program` block is above, `materialize_text`'s
  own test). The first version sent every function, and a call to one
  defined below, in a file with no program block, WORKED live and failed by
  replay and in `gbasic` itself -- measured by switching Live off, the test's
  last step. Live must not run what the file cannot. A `database`, `server`,
  `window` or `sql` block runs only when its section is run: they open or
  serve.
- **The ledger answers Jupyter's hidden state**: `live_line` names sections
  CHANGED since the session ran them and runnable sections ABOVE the caret it
  never ran, and says Restart brings it back in line. Functions and shapes
  are never named (they are kept current). The run count is the person's
  runs, not chunks.
- **Stop interrupts and KEEPS the scope** (`{op: "interrupt"}`; the
  section's `done` and the after-dump still arrive). **Force Stop kills the
  kernel** and the message says the variables are gone. A stopped live run
  reads as signal 2, a forced one 9.
- **Refused by name**: a branch or overlay (`live-branch`; both are built on
  replay) and Fetch all rows (`live-fetch`, an export run).
- `ui_live` (headless) and `qtview_live` (the box, two runs, Restart,
  unticked). The interrupt's LINE is timing (which loop line it was on), so
  `ui_live` prints that diagnostic without it.
- **Closing a live tab ends its session** (`close_doc`): reopening the file
  mints a new document id, so a kept session could never be reached again.
- **Not done:** output a
  server prints between runs (`id: null`) is read and dropped; `vars` is
  not used (the epilogue chunk answers more); the session's working
  directory is Studio's, as replay's child's is.

#### Export as Markdown (proposal §4, stage 3)

File ▸ Export as Markdown writes the editor's combined view as one Markdown
document beside the file. `studio_ui.export_markdown_text` decides it whole
and writes nothing (`ui_export`); `export_markdown` writes it; `qtview_prose`
presses the item in a real window.

- **The conventions are the book's** (`~/development/gbasic-books`, Pandoc ->
  WeasyPrint): code in ` ```basic ` fences, which its assembler renames for
  the highlighter, output in ` ```text `, pipe tables. A fence that would
  appear inside a body gets a longer one (CommonMark's rule).
- **Only a CURRENT result is written.** A publication is one deliberate run
  whose code and output correspond; a stale result is left out and the notice
  counts it. Which tables: `inline_items`' rule (made or changed by that
  section), captioned by `studio_table.caption`, so a sample says so on paper.
- **The first line is a marker comment** naming the source, and it is how a
  later export knows the file is its own: a `.md` of that name without it is
  refused (`export-exists`), never overwritten.
- Refuses a non-gBASIC file, a file that does not parse (results cannot be
  placed), and a gBASIC without `source_comments`.
- Printing is the publisher's.
- **What was written is OPENED as the active tab** (`_show_export`), by both
  exports: a status line about a file somewhere is an export nobody sees. An
  already-open copy is RELOADED, which is safe only because an export over
  an open copy with unsaved edits is refused first (`export-open-dirty`):
  reloading would discard the edits, and not reloading would leave the
  buffer in conflict with the file. The cost: pressing Export again from the
  `.md` answers `export-not-gbasic`; you go back to the `.bas` tab.

#### Export as Measured Program (the book's own gate)

File ▸ Export as Measured Program writes `<stem>.measured.md`: the marker
line, then ONE `<!--measured: program x.bas-->` block of the whole file with
`--- output` (or `--- contains`) and `--- exit`, the form
`~/development/gbasic-books/tools/check-measured.py` re-runs. A section's
output depends on its replay prefix, so only a WHOLE-FILE run can be this.
`studio_ui.measured_text` decides the block from one run, headless;
`export_measured` runs and writes; `ui_measured` covers both on every build,
and `qtview_prose` presses the item.

- **Run the way the checker runs**: the code with leading and trailing blank
  lines stripped (the checker strips them, and a diagnostic's line number
  must agree), written as `<leaf>` alone in `<home>/scratch/measured-<doc>/`,
  run from there with `GBASIC_PATH` unset — so a library beside the file, or
  one on Studio's own path, is not found, and the block records that. The
  checker would see the same.
- **TWICE**, and refused (`measured-unstable`) when the runs differ: a block
  the book's build can never pass is worse than none.
- **stderr means `--- contains`.** The checker reads one terminal, where the
  streams interleave; Studio has two pipes and does not know the order.
  Every non-blank line is listed; containment is order-free.
- **What the checker's terminal emulator cannot read back is refused**: it
  drops every control character but the newline, so a tab, CR or escape in
  the output could never match (`measured-control`). A line starting a fence
  or a `--- file|input|output|contains|exit|argv` section, in the code or the
  output, would end or split the block (`measured-clash`,
  `measured-output-clash`). Trailing spaces are stripped, as the checker does.
- **Verified against the real checker, not reasoned about**: the three blocks
  `ui_measured` writes (plain output, stderr, a library not found) pass
  `check-measured.py` under a pin naming the scratch gBASIC (`GBPIN=<file>`
  with `version` and `path`), and a block with one output digit changed fails
  it. Not wired into the suite: that tool is the book's.
- **A program that reads input (2026-11-29, gBASIC's `process.run` `input:`).**
  Measured and lesson runs pass `input: ""` (`studio_ui._no_input`): end of
  input at once, where the child used to inherit Studio's stdin and wait out
  the 10 s timeout. But the BOOK'S CHECKER runs a program on a terminal, so one
  that reads input waits there and is hung up (status 129) -- measured with
  check-measured.py on an exported block. So the export runs a third time WITH
  a line of input, and output that changes is refused at once
  (`measured-reads-input`) rather than exported to fail at book-build time. A
  program that reads input and prints nothing different is not caught; the
  book's build says so. Not on Windows yet: gBASIC refuses `input:` there, and
  the timeout stands.

#### On Windows: paths and line endings (the first Windows run)

The Windows session's first run (`docs/windows_findings.md`, from the handoff
in `docs/windows_readiness.md`) passed the model load and two driver modes
byte for byte, and found two things, both Studio's:

- **A Windows path was RELATIVE to Studio**, because the only absolute test
  was a leading `/`: Open Samples looked for `C:\gbt\sc\h5/samples` under the
  launch directory. `lib/studio_paths.bas` is gBASIC's own rule (its
  `windows_port_status.md` §29): speak `/`, normalise at the boundary.
  `from_os` turns `\` into `/` ON WINDOWS ONLY (on POSIX a backslash is part
  of a name); `is_absolute` knows drives and shares. The boundary is
  `studio.startup`'s home, `home_dir`, `launch_cwd` and `expand_path`; inside,
  `/` may be assumed. `studio_docs._canonical_on` keeps a drive or share as
  the root, only on Windows (a Linux folder may be called `C:`), and
  `_same_key_on` compares case-blind there, so two spellings of one file are
  one document. Every `_on` function takes the platform, so `ui_portable`
  asserts Windows answers from Linux.
- **CRLF.** Git for Windows checked out 343 files CRLF and gBASIC's `read`
  keeps the `\r` (on every platform), so driver edits searching for `\n`
  matched nothing. `.gitattributes` makes every checkout LF. And a file a
  PERSON saved with CRLF is LF in the buffer and CRLF again on disk:
  `studio_docs._from_disk` / `_to_disk`, remembered as `doc.eol`. Opening and
  saving never changes a file's endings, except that a file with BOTH kinds
  is saved uniformly CRLF.
- **Still open:** `GBASIC_PATH` is split at `:` in gBASIC (an ask), so the
  Windows environment passes a relative `lib`; the per-platform data
  directory for Studio's home; the launcher; KSyntaxHighlighting and fonts on
  Windows; the bash test runners.

#### A lesson: checks and a student edition (proposal §9, stage 4)

The user's decisions (2026-11-11): `@` tags in comments, starters written by
the author, an intro-statistics lesson, and editions + checks first (hints
and tutor notes parsed and kept, not yet given to the assistant).
`lib/studio_lesson.bas` is the markers, the edition and the check program,
toolkit-free; `studio_ui.check_lesson` / `export_student` / `lesson_plan` are
what the presses mean; `ui_lesson` asserts all of it headlessly against the
SHIPPED lesson, `share/samples/08_lesson.gbas`, and `qtview_samples` performs
its "Try this" through the window.

- **Markers are found by LINE TEXT** (`' @` or `'' @` first on the line). A
  line starting with `'` is a whole-line comment, so it is not a guess, and
  it needs no `source_comments` -- the lesson tier runs on every build.
- **A check line is `print <expression>`**, so an author writes the claim
  once and it reads both ways: plain gBASIC prints `true`, Check Lesson
  rewrites the line into `__gbstudio_check(<line>, <expression>)`, which
  prints `@@gbstudio-check pass|fail <line>`. gBASIC HAS a raise (the
  `error` statement), and Matthew DECLINED an `assert` (2026-11-28): stopping
  at the first false claim works against "robust by default", and these
  checks -- every one reports, a false one does not stop the rest, the
  result is data -- are the pattern he cited. (This file said for a while
  that gBASIC had no raise statement; it does.) Measured on all three builds: `=` is a comparison inside a
  call's arguments, and a function defined at the top of the file (the
  prelude) is visible to top-level statements below it. A check line cannot
  end in a comment (the comment would swallow the closing parenthesis), and
  the parse says so by line.
- **ONE RUN PER EXERCISE**, the whole file with only that exercise's checks
  live and every other check region BLANKED LINE FOR LINE, so a line number
  still means the same line. The prelude's lines are taken off a diagnostic's
  line, and the path is dropped. Blocking with a timeout, like the measured
  export, from the document's own folder so a data file beside it is found.
- **The cost of whole-file runs is real and shown:** a starter that crashes
  stops every exercise's run of the edition if anything below calls it (the
  lesson's summary calls all three). The notes say so, at the edition's line.
- **The instructor's file is asked two things**: does each solution pass all
  its checks, private included, and does the STUDENT EDITION already pass
  its public ones -- an exercise that gives itself away is the one thing
  counted. An edition that fails, or does not run because the student has a
  function to write, is what an exercise is. The edition's line numbers are
  not this file's, so its result is told in COUNTS, and a crash says "at its
  line N". First version cited the edition's lines under the instructor's
  file, found by reading the output.
- **A student's copy** (no solutions, no private checks) is asked which
  exercises pass. Same press, decided by `has_solutions`.
- **THE EDITION IS BUILT BY REMOVAL**: solutions replaced by their starter,
  uncommented; starters removed from where they were written; private check
  regions removed whole. Public checks stay with their markers, so Check
  Lesson works on the student's copy. Then `leaks` re-reads the edition for
  any line ONLY a solution or a private check held (`end function` is in the
  starter too and is no secret) -- the claim is checked, not trusted -- and
  the edition must parse (`source_outline`). Either refusal writes nothing.
- **The notes are blocks**, a third source in `_inline`'s one `qt.blocks`
  replace (after results and prose), at each exercise's last marker. Keyed
  by the document's CONTENT: an edit drops them rather than leave a note
  about code that changed. No glyphs in them: the figure fonts are pinned.
- **In the prose view** `@exercise` reads as a heading and `@hint`/`@tutor` as
  quoted notes (`studio_lesson.prose_line`, called from
  `studio_sections._prose_line`), so they also show that way in a Markdown
  export.
- **The edition's first line** is `' Student edition of <leaf>, made by gBASIC
  Studio.`, and an existing `.student.bas` without it is refused; an open copy
  with unsaved edits is refused (`export-open-dirty`), as for the exports.
- **Not done:** `@hint` / `@tutor` reaching the assistant; hints shown one at
  a time (in the edition they are all visible comments); an assignment
  package (§11).

#### Theming under Qt, which was a dead control

**The user's report was exact: *"changing the theme to dark and the other
option makes no difference."*** It did nothing, because nothing on the Qt path
applied a theme at all — the menu item wrote the setting, moved its own
checkmark, and reached no renderer. A control that records a preference nobody
reads is the dead button this repository keeps refusing to ship, and this one
shipped.

- **`qt.theme(sheet)` is one sheet for the whole QApplication**, which makes it
  the counterpart of the display-wide GTK provider and not of a per-widget one.
  It needs NO display and is remembered until there is a QApplication to put it
  on, which is upstream's stated reason for that design — so Studio themes
  BEFORE it opens, and the first window never appears unthemed and then changes.
- **None of `dark_css`'s 72 lines carry over, and every colour does.** A QSS
  selects on Qt class names (`QMenuBar::item`) where the GTK sheet selects on
  node names (`menubar > item`). `studio_style.dark_qss()` is therefore a new
  sheet built from the SAME `dark_bg`/`dark_base`/`dark_fg`/`dark_dim`/
  `dark_line`/`dark_sel`/`dark_ctl` functions — one palette, two renderings,
  the arrangement `row_label` and `row_text` already have. Two independent sets
  of hex literals would drift, and the palette is the half that was already
  looked at by eye under GTK.
- **A STYLESHEET DOES NOT MOVE QT'S PALETTE, so the editor needs its own.**
  Measured: `theme` on a `source` is CONSTRUCTION-ONLY — `qt.read` and `qt.set`
  both refuse it by name (*"a QPlainTextEdit has no `theme` property"*). So the
  part is DECLARED from the setting
  (`studio_style.qt_source_theme(app.model.settings.theme)`), or a dark Studio
  would wrap a light editor: **the exact fault STU-19 removed from the GTK
  window, re-entering through a new door.**
- **Which means the chrome re-themes on the press and an editor already built
  does not**, and the notice SAYS so — *"open editors keep their colours until
  the next launch"* — which is the same courtesy the restore-session toggle
  already pays. A user looking at half a change otherwise has to guess which
  half is broken.
- **"Follow the desktop" sets NO SHEET, because Qt gives Studio nothing to
  ask.** `dark_for` puts three questions to GTK; gBASIC exposes no
  colour-scheme reader at all, so under Qt the honest reading of those words is
  to let the platform style stand. `studio_style.qt_dark_for` is that one
  decision. **The cost is named rather than hidden:** somebody on a dark desktop
  choosing "Follow the desktop" gets dark chrome from their platform and LIGHT
  highlighting, and the answer is STU-19's — Studio owns one look, dark, and
  choosing Dark is how you get it.
- **NO GOLDEN CAN SEE WHETHER IT LOOKS RIGHT, and that is stated rather than
  left to be found.** A wrong Qt selector is ignored in silence exactly as a
  wrong GTK node name is — the risk `studio_style`'s own header already names.
  What `qtview_reopen` asserts is that the sheet is set, that it is the sheet
  asked for (`contains(qt.theme(), dark_bg())`), that Qt parsed it without
  complaint, and that the setting survives a launch. Whether it is a good dark
  needs eyes on the window.
- **`dim` is a reserved word.** Sixth in this file's series after `read`, `on`,
  `to`, `program` and `step`, and the failure is identical every time: a parse
  error in a library, so nothing that loads it can run.

#### A STYLESHEET CANNOT REACH WHAT THE PALETTE PAINTS, AND THAT IS THE LIMIT

**The first dark sheet made the file tree's rows and all five toolbar icons
disappear**, and the user found it in the first minute of looking. The cause is
one sentence that was already written down and that I applied to only half of
what it covers — gBASIC's own reference, on the `source` part: *"`qt.theme` sets
a stylesheet, and a stylesheet does not move Qt's palette."* I read that as a
fact about syntax highlighting. It is a fact about **everything Qt paints from
the palette**.

- **MEASURED FIRST, and it ruled out every structural explanation.** With the
  sheet applied, `qt.read(win, "files", "visible")` was true, the tree was
  256x216, row 2 read `▸ docs` at depth 1, the dock was on the `left` at
  274x259, the toolbar was visible at height 39, and `qt.has_icon` was true for
  all five buttons. **Nothing had gone.** It was being drawn dark-on-dark. A
  window can be structurally perfect and visually empty, and the whole Qt tier
  suite reads the structure.
- **The two surfaces that cannot be reached, and why.** An item view's row text
  is drawn by the DELEGATE, so a `color` on `QTreeView` is not what paints a
  row — `QTreeView::item { color: … }` is, and an unstated item colour on a
  darkened background is the thing that vanished. The toolbar is worse: its
  buttons carry `SP_` STANDARD PIXMAPS, which Qt's own style generates from the
  palette, and **this machine has no icon theme at all** — so there is no
  themed file to recolour and no sheet rule that reaches them.
- **A BARE `QWidget { background: … }` RULE IS THE TRAP.** It is the obvious way
  to make an application dark and it darkens the two surfaces above along with
  everything else, so their palette-painted content disappears. There is no
  such rule now; every container is named.
- **The toolbar is deliberately NOT darkened, and that is a stated cost.** A
  lighter band under the menus in a dark window is visibly imperfect and is a
  thing you can still use; five invisible icons is not. Same for a
  `QComboBox`'s drop-down arrow and a dock's close/float buttons — style
  pixmaps, left alone.
- **The real fix is a palette and gBASIC has no verb for one.** Asked upstream.
  Until then Studio's dark is a sheet over a light palette, which is why it can
  only go as far as the containers whose text it owns.
- **AND THIS IS THE CASE FOR NOT WRITING A STYLESHEET BLIND.** Every tier
  passed. `qtview_reopen` asserted the sheet was set, was the sheet asked for,
  parsed without complaint, and survived a launch — all four true, with the
  window unusable. The GTK half of this file already says it (*"a wrong node
  name fails silently, and that is the whole risk"* / *"LOOK AT THE WINDOW"*);
  this is the same rule, in a second toolkit, costing a second round.

#### A GOLDEN THAT HELD WHERE A BLIND CLICK LANDED

**Adding `QTreeView::item { padding: 2px; }` moved `qtview_press`**, and the
failure was worth more than the stylesheet. The tier right-clicks the browser,
and `qt.right_click` CANNOT aim at a tree row (its third argument is a
table's) — so the click lands at a POINT in the widget and whatever row sits
under that point becomes the row the menu was raised on. Which row that is
depends on ROW HEIGHT. The golden said `README.md` for exactly one reason:
that was the row the point hit under Qt's default item metrics. Two pixels of
padding made it `b.bas`.

- **Diagnosed by elimination, and my first guess was wrong.** The failure
  appeared in the same commit as `studio.launch`, so that is what I suspected;
  measured, `launch` and `startup` give the identical row list and the
  identical `ctx_index`. Five runs each, deterministic both ways — so not a
  flake either. The differentiator was a file I had not thought to suspect.
- **The fix is to assert the RELATIONSHIP, not the filename.** The tier now
  reports the row the menu was raised on and whether the name field holds that
  row — which is the actual claim ("Rename fills the field with the row you
  right-clicked") and is true at any row height. **An expected value that moves
  when a stylesheet changes padding was asserting the wrong thing**, and it
  would have gone on being wrong every time anyone touched the sheet.
- The deliberate rebaseline is two lines, 57 → 58, and the line delta was
  printed before it was taken — the guard this file already describes.

#### RUN WORKS (gBASIC §0.32, `qt.caret`)

**The one sentence in the Qt shell `studio_ui` could not compose is gone.** Run
refused by name for four phases because the panes are caret-keyed (STU-5A') and
`run_section(app, 0, 0)` resolves through `section_for`'s fall-through to the
FIRST section — a plausible wrong answer, which is worse than a refusal.

- **`qt.caret(win, part)` answers `{ line, column, selecting }` and is
  ONE-BASED** — the numbering `source_outline`, a parse diagnostic and
  `qt.mark` all share. Studio's `run_section` and `sync_cursor` take
  ZERO-BASED coordinates (they add one internally, the GTK editor's `cursor()`
  being a GtkTextBuffer position). **The minus one lives at the one place the
  two numberings meet**, `qt_caret_now`, exactly as the plus one for the gutter
  lives at the single call site in `studio_view_qt._gutter`. Two conversions in
  one direction each, both nameable.
- **`selecting` is carried because a caret inside a selection is one end of a
  range**, and a bare line and column would be an ambiguous reading. Studio
  does not act on it yet; the tier prints it.
- **THE PANES FOLLOW THE CARET, and that is the half that makes Run's answer
  predictable** — the strip names the section Run will run BEFORE it is
  pressed. It is a POLL (`qt_sync_caret`), like the buffer sync beside it and
  for the same reason: a per-editor signal cannot be connected, because the
  reconcile builds a new child's widget without connecting its handler records.
  Only `render_run` on a change, never a full redraw, and only when the caret
  crossed INTO a different section — which is also what keeps the history from
  getting one event per arrow key, the rule `on_cursor_moved` already states.
- **A STOPPED RUN NOW GOES THERE INSTEAD OF ASKING.** `ran-stopped`'s notice has
  read *"stopped at line 7 — put the caret there to see why"* since STU-14,
  because a failed Run All moves the result out from under the caret and the
  Errors pane then says "(none)" about a run that plainly failed. `qt.caret_to`
  means Studio can simply go, and the model is synced after so the next poll
  does not redraw again for a caret it just moved.
- **CHECKED, NOT CAUGHT.** `qt.caret_to` REFUSES a line past the end, naming the
  document's real length — deliberately, because a program placing the caret
  where a diagnostic said is working from a model, and clamping would put it on
  the wrong line and look like it worked. A column past its own line clamps,
  which is ordinary. So `qt_go_to_stopped` checks the length against the model
  rather than catching the refusal, and the tier asserts the refusal happens.
- **The tier asserts the CHOOSING, not that a run occurred.** Two functions in
  one document, caret on line 1 → `sec-2 function one`, caret on line 6 →
  `sec-3 function two`, and Run answers `running (sec-3)`. A tier that only
  checked "a run started" would pass on the fall-through bug this refusal
  existed to prevent.
- **It stops the child before finishing**, because `press` has no poller and a
  run launched and abandoned is a process outliving the test that made it.

#### A tab's own menu under Qt (STU-21, gBASIC §0.33)

- **`qt.which_tab()`, never `currentIndex`.** A right-press moves a tree's
  current row but correctly does NOT move a tab bar's current index, so the
  index answers the tab that was ALREADY active. Measured with the handler
  perturbed to read it: the second Close in `qtview_press` closed the ACTIVE
  `main.bas` with its unsaved text, because an arm from the line before was
  still pending on it. Silent data loss, and the tier now goes red on it.
- **The DOCUMENT is remembered (`G.tab_ctx_doc`), not the index** —
  `studio_ui.tab_doc_at` maps it over the same `tab_rows` the notebook was
  built from. A redraw between the click and the press can move the tab set.
- Close goes through `studio_ui.close_doc` and the SAME `G.armed_doc` the
  header's Close Tab uses, exactly as under GTK.
- **`qt.copy` copies EAGERLY**, so there is no buffer to keep alive the way
  the GTK route keeps one on the shell. And unlike GTK's, the clipboard IS
  asserted here — `qt.clipboard()` reads it back under offscreen. That says
  Qt's clipboard holds it; whether a desktop paste sees it is still a
  person's check.
- **A RAISE INSIDE A HANDLER DOES NOT FAIL THE PROCESS.** The first Copy went
  through `qt_took`, which reads `r.app`, and `tab_path` returns none —
  `unknown record field: app` on stderr, the handler abandoned, exit 0. The
  Qt tiers discard stderr, so only the golden's missing line would have shown
  it. Worth remembering when a press "did nothing".
- **The first keystroke in a clean file used to flip the editor's text**
  between old and new sixteen times a second: `qt_sync_buffer` called
  `qt_redraw` (which renders `G.app`) while still holding the new model in a
  local. Any handler that redraws must put its app in `G.app` FIRST.

#### The text size under Qt was a dead control

**Reported by the user: Ctrl++ / Ctrl+- did nothing.** The shortcuts and the
menu items moved the SETTING — the ladder in `qtview_press` asserted exactly
that and passed — and nothing on the Qt path ever applied it to an editor. The
theme's failure, one row down the Settings menu.

- `studio_view_qt._zoom` sets each editor's `font` property (a
  `QFont::toString` list, size in field 1 — gBASIC's cookbook zooms this way)
  to `base × zoom`, only where the size differs. `base` is the FIRST editor's
  own font, cached on `app.qt_font_base` like `gitstate`: a freshly built
  editor is always at the desktop's fixed-width size, so the zoom stays a
  multiplier on what the user chose system-wide (STU-20's argument), and every
  later editor — a new tab, or the theme change rebuilding them all — is
  caught by the next render.
- `studio_style.qt_zoomed_size` rounds to a TENTH: `10 * 1.15` is
  `11.499999999999998`, and a size compared with its own readback must not
  differ in the last bit or the font is rewritten on every redraw.
- **The tier reads the FONT back off a real editor now**, as a ratio to the
  base to the nearest 5% (the base is the machine's, which a golden cannot
  hold), and opens a new tab while zoomed.
- **Ctrl+WHEEL works (gBASIC 3d3f7d9).** Until then a child built by
  `qt.refresh` never had its handler records connected, and every editor but
  those open at launch is built that way. gBASIC's rule now: a handler is
  connected exactly when the widget it TARGETS is built, wherever its record
  sits, and a KEPT widget is never reconnected — so a handler added to a kept
  child's record does nothing until that child is rebuilt.
- **So every page carries its editor's handlers from the start.** The handlers
  are DATA on the app (`app.qt_editor_handlers`, `{ signal, handler }` pairs
  set by the entry point); `studio_view_qt.editor_handlers` puts one record per
  pair into each page it hands `qt.refresh`, and `with_editor_handlers` does the
  same to the window record before `qt.open`, which builds the editors restored
  at launch. The shell never sees a function value and stays Qt-free.
- **Three build paths, each with its own tier line, each proven red**:
  refresh-built (`qtview_press`, a tab opened later), theme-rebuilt and
  open-built (`qtview_reopen`, both launches). Dropping either injection turns
  its lines to `claimed=false, 100%`.
- **The wheel is ACCUMULATED over `dy_exact`** (gBASIC 1963388, asked for by
  Studio). `dy` is whole notches with a sub-notch turn rounded away from zero —
  measured, a half-notch arrived as `dy=1`, so a first accumulator over `dy` was
  dead code and one trackpad swipe climbed several rungs. `dy_exact` is the
  unrounded turn; four quarter-notches now make exactly one step, and the tier
  holds the sequence (`100% 100% 100% 115%`). A reversal resets the count.
- (History) Older interpreters fell back to `dy`; gone with the other
  older-gBASIC guards (2026-12-08), Studio targeting gBASIC 1.0.
- **The buffer and caret POLLS could now be `textChanged` handlers** by the
  same route. Not done here; the polls work and that is a separate change.
- **Zoom-in is TWO shortcuts, `Ctrl++` and `Ctrl+=`** (gBASIC §0.34,
  `shortcut:` takes a list). Measured by the user on a US layout: with `Ctrl++`
  alone, Ctrl+Shift+= zoomed and plain Ctrl+= did nothing, because it delivers
  `Key_Equal`. **And keys ARE testable now**: `qt.key(win, part, combo)` sends a
  real press through the shortcut map, and `qtview_press` presses both — with
  the single shortcut put back, `Ctrl+=` reads `took=false`, the user's report.
  `qt.key` presses the key Qt DELIVERS, not a physical one, so the layout is
  not reproduced: Ctrl+Shift+= is pressed as `Ctrl++`.

#### Invisible characters (gBASIC §0.36)

- **ONE PRESS, which was the request** — the user's complaint about Notepad++
  is that the toggle is deep in a menu. A checkable ¶ on the toolbar, Settings
  ▸ Show invisible characters, and Ctrl+Shift+8 (Word's key, and shifted, so
  `Ctrl+*` too — zoom-in's lesson). OFF by default, remembered as
  `settings.show_whitespace`, guarded like `restore_last_session`.
- `whitespace` is a SETTING on a `source`, not a property, read back with
  `qt.read` from Qt's own text option (the §0.36 text says `qt.get`, which does
  not exist). `studio_view_qt._whitespace` writes it only where it differs, so
  a tab opened while it is on is caught by the next render — and
  `qtview_press` checks exactly that, red with the call removed.
- **The ¶ icon is Studio's in BOTH themes** (no `SP_` pixmap is a pilcrow), so
  the light theme gets `whitespace-light.svg`. It is NOT in the record: an icon
  file is a path on this machine, and the shape golden would hold it. The
  entry point's `qt_apply_toolbar` sets it after the open, as it sets the dark
  set.
- **A checkable tool button needs a `:checked` rule in the dark sheet**, or
  the toggle shows nothing about its state. Seen in a capture.

#### The Tables pane and the grid window under Qt (STU-8)

- **The pane is a `table` of offers and a Fetch button**; a row opens a SECOND
  ordinary window (`studio_shell_qt.table_window`), New Project's shape. The
  grid in it is a `table to ask` (gBASIC §0.25): the record carries
  `direction: "ask"` and `subject:` the NAME of a function, resolved per cell
  — `qt_table_cell(row, column)` in the entry point, which reads `G.table_src`
  and writes it back so an export row is decoded once.
- **ONE TIER, where GTK had two.** GTK drew a small table as labels and a large
  one through `datagrid`, because a GtkColumnView cost something to stand up; a
  Qt asking table costs the VIEWPORT (upstream measured ~27 cells for a hundred
  rows or a million), so there is nothing to fork on. `studio_table`'s
  `offer_line` still says "(DataGrid)" for the large tier, because the GTK
  window still uses it; that wording goes when GTK does.
- The columns are DATA, so the window is a function of the source. A field is
  `c0`, `c1`… because a column is somebody's key and a part name cannot be any
  string.
- **ONE GRID WINDOW AT A TIME**, the GTK constraint kept for the GTK reason: the
  cell function is handed (row, column) and cannot tell which grid asks.
- **SELECTION OPENS, and the selection is then LET GO.** Measured: closing the
  grid and selecting the same offer again did nothing, because a selection that
  does not change fires nothing — a dead pane to a person clicking twice. The
  handler clears it with `qt.select(..., unknown)` inside the re-entrancy guard,
  since clearing is a selection change too. Fetch acts on the row last opened
  (`G.table_index`), the GTK "selected row, or the first".
- `table_subject` is in `studio_shell_qt`, not the renderer, because the entry
  point, the renderer AND the Qt-free `qtshell` driver all bind the subject
  before `qt.open` — and that driver must not load a Qt-calling library.
- **`qtview_tables` reads CELLS back**, first and last row of every column, at
  the sample (50 of 1,200) and after Fetch (1,200). A column shifted by one was
  tried and goes red: plausible text under the wrong heading is exactly what a
  grid gets wrong silently.

- **AN EXPORT IS READ IN WINDOWS, NOT LOADED (2026-11-26).** "Fetch all rows"
  writes up to `export_cap()` rows to a file, and Studio used to `read` it
  whole and split it -- rows decoded lazily, but every byte in memory.
  `studio_table.from_export_file` streams the file ONCE (`for each line in
  f`), noting the BYTE offset (`byte_count`, never `len`) of every
  `export_block()`-th row (256); a row is then read with gBASIC's `read_at`
  in its block, and at most `block_cache()` (8) blocks are held. Measured on a
  1,000,000-row, 37 MB export opened and read at row 900,000: 197 MB peak
  before, 33 MB after (most of it the interpreter), for 0.6 s more of
  indexing. A grid scrolling three screens and back read ONE block for 200
  row views (`table_model`). Rows far apart cost a read each when revisited:
  the price of memory that does not grow with the table. The user's design
  for the rest -- an editor grid that asks for rows, wide/tall, sizing,
  alignment -- waits on gBASIC (asked 2026-11-26).
- **NO SORTING IN STUDIO (removed 2026-11-26, the user's design).** The
  grid had a Sort by choice and a Descending check over a permutation of
  every row (`sort_rows`, capped at 100,000). The user's rule: sorting belongs
  to the code that BUILDS the dataset, and a display that sorts must hold
  every row -- the opposite of windowing over data too large to load. Rows
  are shown in the order the program made them. (A business application may
  well want sort, but done with the application, paged, never by holding the
  whole set.) `_is_number_text` stayed: it is how `numeric_columns` decides
  which columns to right-align -- cells are TEXT, so numbers had to be
  recovered (the sort once put 999 above 1798.5).
- **Columns are sized to their contents** (`qt.invoke(... "resizeColumnsToContents")`,
  which Qt measures over the rows in view, so it costs a screenful), and a
  table wider than the window scrolls sideways -- the asking table's scrollbar
  policy is "as needed".
- **Numbers are RIGHT-ALIGNED** (gBASIC §0.35, cbbaae0: `align:` on a column,
  read back with `qt.alignment`, which asks Qt rather than the declaration).
  Which columns: `studio_table.numeric_columns`, the sort's rule (every
  non-empty cell reads as a number) over the first `align_probe()` rows --
  an export can be a million rows, and a wrong guess costs where text sits,
  never what it says. A column's options are a CLOSED set upstream now
  (label, type, depth, align), refused by name otherwise.
- The caption is bold and a NOTE under it says what a sample means and where
  the rest is (`studio_table.caption_note`).

#### The samples (Project ▸ Open Samples)

- **Shipped in `share/samples/`, opened as a COPY in `<home>/samples`**, made
  once and never overwritten: the shipped tree may be installed read-only, and
  a sample is meant to be edited and broken. `studio_ui.open_samples` copies
  then adopts; a shipped set with a file missing is refused by name BEFORE
  anything is written.
- **The files are a closed list** (`studio_ui.sample_files`), because gBASIC
  has no directory listing; `samples_listed` in the runner checks the list is
  exactly the directory.
- **THE INSTRUCTIONS ARE TESTED LIKE CODE.** `qtview_samples` performs every
  sample's "Try this" steps through the window. Writing it found four samples
  that said something false: `03` claimed the margin marks a RUNTIME error (it
  marks only syntax errors), and that the strip says a broken file does not
  parse (when broken by typing, the old sections survive and the strip still
  names one; Run Section is what refuses); `06`'s overlay was refused because
  its function was the FIRST section and an overlay may only change what is
  below the branch point; `07`'s database path pointed into a folder that did
  not exist. **And one Studio bug:** Save overlay with nothing begun saved the
  empty overlay editor over a whole function, skipping the branch-point check
  `begin_overlay` makes. `save_overlay` now refuses without an overlay begun,
  and refuses empty text (Discard is how an overlay is removed).
- Lines are found by their TEXT (`qt_line_of`), so rewording a sample's
  comments does not move what the tier checks.

#### A Qt tier that SKIPPED was hiding a failure

Three Qt tiers reported `SKIP (this gBASIC has no Qt backend)` on a build whose
other three Qt tiers PASSED. The rule skipped whenever `qt.` was absent from
STDOUT, and a mode that raises does so on STDERR — here a stale read of the
`tables_body` memo the Tables pane used to be. **Every Qt tier now keeps its
stderr and skips only on gBASIC's own words for a Qt-less build** ("Qt support
is not available in this build"), failing with stderr shown on anything else.
The skip path itself is not exercised: there is no Qt-less build here to run it
against. `qtview_tables` additionally fails on any `runtime error` in stderr,
because a raise inside a handler exits 0.

**gBASIC NO LONGER HAS GTK** (19a830f, at the user's direction): the `gui` and
`gi` modules, `rowmodel`, and the `gtk`, `sourceeditor` and `datagrid`
libraries are gone. Studio needed none of them. `table_model` had driven
`rowmodel` alongside Studio's own lazy decoding; it keeps the half that is
Studio's and no longer probes for the rest.

**`unknown` IS THREE-VALUED since gBASIC 4f3eb1e** (SQL's NULL): `x = unknown`,
`unknown = 1` and `unknown != 1` are all `unknown`, and an `if` REFUSES an
unknown — `./studio` died at startup on `if sv = unknown` in
`studio_model.is_future`. Every such test is `is_unknown(x)` now (55 of them,
rewritten mechanically; `is_unknown` exists on 0.10.0 too, so the installed
gBASIC still runs Studio). The IMPLICIT case is the one to watch: a value that
MAY be unknown compared to a real one — `stated(raw)[tier] = v` — raises too,
and only running finds it; write `default(x, "") = v`. The goldens did not move.

**EVERY INSTANT IS UTC since gBASIC 461b1a94** ("store UTC, convert at the
edges"): `from_epoch` answers UTC, so the Results pane showed run times hours
off with nothing saying so. `studio_model.local_time` is the one edge
(`to_zone(dt, "local")`, falling back to the value itself on an interpreter
that refuses `"local"`, whose `from_epoch` was already local). The licence year
goes through it too. **The suite now pins `TZ=America/New_York`**: the goldens
hold the pinned clock in local time, and under UTC a missing conversion would
pass. Measured: `results_view` reads `00:18:20` for `19:18:20` without the fix.
And a lesson about measuring: the first suite run against 461b1a94 PASSED with
the old code, because I edited `lib/` while it ran, so later tiers read the
fix. Do not edit what a running suite reads.

**THE PINNED INTERPRETER MOVED to gBASIC `557e0f7`**, then. Before that `db8c3ad` (a themed plain `source`,
and `palette` readable). Before that `cbbaae0` (§0.35: `align:` on a
column, and `qt.alignment`), and before that `931bea2` (§0.34: several shortcuts on
an item, and `qt.key`), and before that `1963388`, which is what Ctrl+wheel
needed (3d3f7d9: `qt.refresh` connects the handlers of what it builds;
1963388: `qt.wheel()` carries the unrounded `dy_exact`). Before
that, `a9f1187` for `qt.caret` (§0.32) and the clipboard (§0.33), and `c4df516`
before that. Re-pin with the `git archive` recipe this file already gives —
and note the archive build here came out `HAVE_GTK=0`; Studio's GTK path goes
through `gi`, so its tiers still ran.

**And §0.33 records something worth keeping in mind in both directions.**
Studio's request document reached them saying *"still request 1: the caret —
unchanged and still the only thing blocking Run"*; it was written at 20:37 and
§0.32 had landed at 23:02 the evening before. **A request document is a
snapshot, and in a two-session estate it can be stale before it is read.** Check
the other tree's HEAD before repeating an ask — `git -C ~/development/gbasic log
--oneline -3` is the whole of it.

#### What the user saw, and the two decisions it forced

**Reported from a real window, after the sheet landed:** the toolbar buttons
invisible, no file tree until a click brought it into view, and — after
switching to Follow the desktop — a light window around a still-dark editor.

The first two were the PRE-FIX sheet: their session saved at 07:25 and the fix
landed at 07:32. The detail that confirms it is the click: the old sheet set
`QTreeView::item:selected { color: #ffffff }` and nothing for an unselected
item, so clicking a row made the one row they had selected the only visible
thing in the tree. **A user's description of a symptom located the exact rule
that was missing.** The saved layout was checked and exonerated — restored, the
dock comes back visible at 268x448 on the left.

The third was real, by design, and the user chose to change the design:

- **THE TOOLBAR SHOWS TEXT WHILE DARK.** Its icons are `SP_` standard pixmaps
  Qt's style draws from the palette, so no sheet reaches them; the two options
  were a pale strip under the menus (icons visible, a seam in a dark window) or
  labels. Labels: a label's colour is the sheet's. `studio_style`
  `qt_tool_button_style` is the decision, `studio_view_qt.render` applies it on
  the full redraw rather than in `dress`, because it is the one piece of chrome
  that FOLLOWS the theme. Under Follow the desktop the icons come back, which
  the tier asserts in both directions.
- **AND I HAD THE ENUM WRONG.** `Qt::ToolButtonStyle` is IconOnly 0, **TextOnly
  1**, TextBesideIcon 2, TextUnderIcon 3. I wrote 3 and got
  `ToolButtonTextUnderIcon` — each label under the blank where its invisible
  icon sits, and a taller strip for nothing. **Caught only because the tier
  reads the property back**, and an earlier probe had already shown 2 →
  `TextBesideIcon`, which is the same fact I failed to carry across. A window
  that looks merely odd is the hardest kind of wrong to notice.
- **A THEME CHANGE NOW REBUILDS THE OPEN EDITORS.** `theme:` is
  construction-only, and `qt.refresh` rebuilds a child only when its NAME
  moves and does not recurse into one it keeps — so the theme goes in the
  PAGE's name (`studio_shell_qt.part_page_for`). Measured before building on
  it: renaming a page while its child keeps its name does **not** clash (the
  old names are purged first), and the rebuilt editor comes back with its
  language resolving and `line_numbers=true marks=true`. It comes back EMPTY,
  which is correct — the widget is new and `_tabs` writes the text back from
  the model on the same redraw, the same path that fills a newly opened tab.
- **The cost is the caret and the undo stack**, for open tabs, on a deliberate
  theme change only, and the notice says so. **Unsaved text is not at risk**,
  and that is what made this affordable: Studio's model owns the buffer. The
  user was offered the alternative (chrome now, editors next launch, nothing
  lost) and chose this, because a light window around a dark editor is the
  STU-19 defect wearing the other shoe.

#### Studio ships its own toolbar icons for the dark theme

The text toolbar was the user's choice between two imperfect options, and they
said so: *"it would be better if we could get some different icons for the
toolbar in dark mode but this will do."* It was worth doing, and two
measurements made it cheap:

- **`icon:` takes a FILE PATH** as readily as an `SP_` name — upstream states
  it: *"A string that names an existing file is that file."*
- **And an icon is SETTABLE AT RUN TIME.** `qt.set(win, part, "icon", path)`
  answers true and `qt.has_icon` stays true. That is what lets the toolbar
  follow a theme change rather than wait for a relaunch, which mattered here
  because a `toolbar` is **not** a container `qt.refresh` will rebuild (it
  admits `tabs`, `column`, `row`, `group`).

So `share/icons/toolbar/` holds five light-stroke SVGs,
`studio_style.toolbar_icon(part, theme)` is the one decision, and
`app/studio.bas`'s `qt_apply_toolbar` applies them. Dark is back to
`IconOnly`.

**SVG, and measured rather than assumed.** A valid one sets and reads back as
an icon; a MALFORMED one is refused by name with Qt's own parser error on
stderr (*"Start tag expected. (line 1)"*), so the file is really parsed and not
trusted by its extension. The gain over the PNGs it replaced is HiDPI —
`libqsvgicon.so` re-renders at any size where one 24px bitmap is resampled and
soft at 200% — and the gain over the generator script is that **an SVG is its
own provenance**: text, diffable, readable without running anything, which is
the argument that already keeps this project's templates declarative.

**THE TOOLBAR'S CHROME IS NOT IN THE RENDERER, and that is the layering rule
rather than a preference.** It is not in `dress` either: `dress` runs once and
this changes when the theme does. It is in the entry point because it is the
one thing on the Qt path that has to CATCH — a build of Qt with no SVG support
refuses all five, `dark_icons_available` can only answer whether the FILE is
there, and the refusal is the only signal. A renderer that caught would be how
a window draws half of itself and says nothing, which this file states as a
rule two sections up. Both fallbacks are exercised: a corrupt `save.svg` and a
missing `share/` each give a toolbar of labels and a line on stderr.

- **A MISSING FILE IS REFUSED BY `qt.set`, not warned about** — unlike a
  freedesktop theme name, which is warning 2116. So `dark_icons_available`
  checks first, and an installed copy that did not ship the directory gets a
  toolbar of labels rather than a window that will not open. Checked on the one
  icon that stands for the set: they are written by one script in one commit,
  and five `exists` calls per redraw to answer one question is work for nothing.
- **Light gets the `SP_` names back**, not Studio's own, so switching away from
  dark restores the platform's icons rather than leaving a light strip wearing
  a dark theme's art.
- **`qt.read(win, part, "icon")` REFUSES** — *"an icon has no text form"* —
  which is right: a QIcon is an object, and there is nothing truthful to render
  as a string. So the assertion a tier can make is `qt.has_icon` for all five
  in both themes, and *"is it the right picture"* is not assertable at all.
- **AND THE ICONS WERE LOOKED AT, which is the first thing in this phase that
  was.** The first (bitmap) draft was wrong in two of five: the reload
  arrowhead did not render at all — a circle with a notch, which reads as a
  spinner — and the "open" folder was a closed folder with a line across it.
  **An image file can be read back and judged where a window cannot**, which is
  the one visual check available here; see the rest of this section for how
  much the absence of it cost.
- **HOW TO LOOK AT AN SVG HERE.** There is no `rsvg-convert`, no Inkscape, no
  `cairosvg` and no Rsvg typelib on this machine, and PIL does not read SVG.
  What there is, is `google-chrome`, which renders one properly:
  `google-chrome --headless=new --no-sandbox --disable-gpu --hide-scrollbars
  --force-device-scale-factor=2 --window-size=W,H --screenshot=out.png
  file:///abs/path.html`. A small HTML sheet showing the icons at 3x on
  `dark_bg` and again at their shipped 24px is what these were reviewed
  against. Local file, no network.

#### The switch: GTK deleted (2026-10-22)

**The first attempt was stopped by an inventory, and that is the lesson.** I
told the user nothing the GTK window did was missing from the Qt one, on the
strength of the README's list of gaps; they said go ahead; and diffing every
`gi.connect` in the GTK entry against `qt_wire` found SIX features with no Qt
counterpart — Insert SQL… and Schema… (whose buttons were on the Qt run strip,
wired to nothing), Force Stop, the assistant's Where was I?, branch Bind, and
the overlay strip — plus the teaching cues. Nothing had been changed; the
README was corrected; the six were ported with a tier each; and the diff was
run again over EVERY connection, timeout and controller before anything was
deleted. **Diff the wiring, never a list of what is missing.**

What went: `app/studio.bas` (GTK; the Qt entry took its name),
`lib/studio_shell.bas`, the GTK half of `studio_style` (and its `load gi`),
`tests/drivers/style.bas`, and 25 tiers — `sections_gui`, `sessions_gui`,
`results_gui`, every `ui_gui*` and `style_scheme`. 218 → 193, accounted for
exactly. The headless modes moved to `app/studio_cli.bas` verbatim, which is
why none of their goldens moved; `ui_settings` moved by three deliberate lines
(the theme and zoom decisions printed as Qt's).

**SUCCESSORS WRITTEN AFTERWARDS**, one per retired claim, because the git pane
showed a retired tier can hide a render-side gap: `qtview_git` (ui_gui_git),
`qtview_run` (ui_gui_run, ui_gui_cursor, results_gui — the strip, the four
panes, the results pane following the caret, the stale mark), `qtview_cold`
(ui_gui_cold), `qtview_open` (ui_gui_open), and a floated dock surviving a
relaunch in `qtview_reopen` (ui_gui_layout's claim), and `qtview_ctx`
(ui_gui_ctx and the rest of ui_gui_name / ui_gui_settings), and `qtview_edit`
(ui_gui and the rest of ui_gui_new: the tab widget's own switch, the unsaved
caption, the toolbar's Save clearing it with the file changed on disk). Every
retired claim now has a Qt successor except the ones listed next.

**AND ONE OF OUR OWN QT GOLDENS HAD BEEN ASSERTING NOTHING.** `qtview_press`'s
per-row right-click section printed the SAME menu for a file, a directory, a
project and the info row -- `open, rename, delete` four times -- because
`qt.right_click` could not aim at a tree row and every click landed on the
same point. The golden was rebaselined that way and read past for a phase.
gBASIC §0.33 added tree-row aiming; the tier now aims, asserts the menu was
raised on the row it aimed at, and shows four different menus (the info row
none). **A golden whose cases all print the same line is a test that is not
varying what it claims to vary.**

**Retired WITHOUT a Qt counterpart, stated:** `ui_gui_solo` (two instances at
once — a GTK single-instance concern); `ui_gui_new`'s second PROCESS (`qtview_cold` reaches a file from an empty home
and `qtview_reopen` relaunches a used one, but no tier does both in a row); `sessions_gui`'s
"no scratch files left behind" (the headless session tiers own scratch
handling).

**AND THE WIRING DIFF HAD A BLIND SPOT, found the same day.** It compares
SIGNALS, so it cannot see what a redraw WRITES: the Qt git pane put the
one-line `git_label` into a pane that was always visible, where the GTK pane
was hidden outside a repository and held the full summary. `ui_gui_git` had
been retired "without a Qt counterpart"; writing that counterpart
(`qtview_git`, same script) is what found it. So the rule is both halves:
**diff the wiring, AND give every retired tier a successor before calling a
feature ported** — the successors are what read the window back.

**What the ports found that GTK had wrong:** the GTK Where was I? offered the
whole tool registry, acts included, through a wrapper table covering eleven
read tools, so it raised on the first tool it lacked (read from the code; the
Qt port reproduced the shape before it was fixed). And after Promote the GTK
overlay editor stayed on screen showing an overlay that no longer existed.

#### A tripwire that did not check what it claimed (FIXED by the switch)

**`qt_no_gtk` grepped `lib/studio_view_qt.bas` and `app/studio_qt.bas` for a
direct `gi.`/`gtk.` and nothing else — so it passes while the Qt process loads
`gi` TRANSITIVELY.** `lib/studio_shell_qt.bas` loads `studio_style` (for
`indent()`, and now for the QSS), and `studio_style` has `load gi` at library
level for `new_provider`. Measured: it works — loading the module is harmless,
and it is `gi.new("Gtk.<Widget>")` before `gtk_init` that segfaults — so this
is a latent risk and not a live crash. The honest fix is to split the
GTK-touching half of `studio_style` (`new_provider`, `apply`, `attach`) into
its own library so the pure half (colours, the spacing unit, the decisions) is
reachable from either toolkit. **Not done, deliberately:** it is pre-existing,
it demonstrably works, and a dependency refactor stacked on four other changes
is how something that was fine gets broken. **Resolved by the switch:** the GTK
half of `studio_style` is gone, and `qt_no_gtk` now scans EVERY library and
entry file for a GTK call or `load` — stronger than walking the load graph,
since a file that cannot mention GTK cannot load it for anyone.

### The New Project window

- **New Project OPENS A WINDOW now; it no longer creates a project outright.**
  `studio_ui.new_project` (mint a name, make a directory) is still there and
  still tested, because the cold-start path is the one thing in this
  application that cannot be allowed to break. But the menu item opens
  `studio_shell_qt.new_project_window`, a second ordinary window Studio BUILDS
  rather than a system dialog — chosen so a test can fill it and press Create
  for real, which `qtview_press` does.
- The window holds NO decisions. A `form to edit` is bound to the options
  record (`studio_ui.default_options`) and `qt.subject` hands it back — one verb
  is the whole widget-to-value read. What those options MEAN is
  `studio_ui.project_plan`, headless, and `ui_newproj2` asserts every box with
  no widget in sight.
- **`project_plan` decides, `create_project` acts, and a refused plan has
  touched nothing.** The refusals are named — `no-name`, `invalid`, `no-path`,
  `exists`, `no-author`, `no-license` — and each reaches the status line by
  name, so a New Project that will not go through says which field to change.
  A refusal also keeps the WINDOW open with what was typed still in it: the
  field to fix is in that window, and closing it to put the reason in a status
  line behind it would hide both.
- **Only `main.bas` is ticked by default.** A project with nothing in it scans
  to zero browser rows and there is nowhere to click — the STU-2B dead end,
  now closed from the other end. Everything else is OFF, and `.gstudio.json`
  most deliberately: Studio ticking that box by default would be Studio putting
  its own file in your directory because you did not look, which is the exact
  behaviour that file exists to avoid. **A box you had to untick is not
  consent.**
- The checkbox goes through `studio_projfile.create`, the same single writer
  the button uses, so "Studio never creates `.gstudio.json` except when asked"
  stays true of a checkbox as well as of a button.
- `create_project` answers `project-created`, NOT the `created` that New File
  answers with. That notice reduces its detail to one token, which for a
  project is the minted id — "created proj-1", about a thing the user just
  named. This detail is the name and the list of what was actually written, and
  it is reported whole, because a project name has spaces in it.
- **git being absent is not this project's problem.** The directory and its
  files are already written when `git init` is tried; a missing git is reported
  and the project stands. Refusing to make a project over an optional tool
  would be the §18 complaint again.
- **Studio does not AUTHOR a licence.** `share/licenses/<id>.txt` holds the
  text; `studio_ui.license_text` copies it and fills the two SPDX placeholders.
  `share/licenses/README.md` records where every one of them came from, because
  "I wrote out the GPL from memory" is not a provenance. An id whose file is
  missing is REFUSED (`no-license`) rather than written empty — a LICENSE file
  that is not the licence is worse than no LICENSE file.
- A template whose holder would come out blank is refused too (`no-author`).
  A licence naming nobody grants nothing, and the window has the field right
  there. `studio_ui.default_author` fills it from `git config user.name` — the
  one place on a developer's machine holding a real name rather than a login —
  through `studio_git`, which finds git with `process.which` and never by
  running it. One spawn when the window OPENS, not on a redraw.
- `share/` is found through `GBASIC_STUDIO_SHARE`, exported by `./studio` and
  by the test runner, like `GBASIC_STUDIO_VIEWERS`. An installed copy keeps
  `share/` somewhere else and Studio's own working directory is never the
  answer. Without it the licence cases would exercise the "no text shipped"
  refusal instead of the licence.
- **`on` is a reserved word.** `function _check(label, on)` is a parse error,
  and a parse error in a library the window loads is a window that will not
  open at all.
- A second press of New Project while its window is open does nothing rather
  than opening another (`qt_np_is_open`): two windows over one set of handlers
  is a doubling nobody asked for.

### The browser pane (STU-13)

- **A row's text is derived in ONE place.** `studio_ui._row` carries `name`,
  `depth` and `glyph`; `row_label` derives the flat string the goldens address
  rows by, and `row_text` the tree's cell (the tree draws the indentation from
  `depth`). Two independent renderings of one row is the
  `projects[].documents` mistake.
- **The layout you set is remembered.** `session.window` had been READ at
  startup since STU-0 and never written back, so a resized window was
  forgotten on every launch. It is captured as the window closes (in its
  `closed` handler, the last moment it can still be asked), along with the
  whole dock arrangement (`qt.layout`, guarded by `studio_model.qt_layout_of`
  like every value read from a file a user can edit).

### The browser's right-click menu (STU-13)

- Built ONCE holding every item there is; `studio_ui.context_actions` decides
  which a row shows and the rest are hidden. An empty list means NO menu: a
  menu with nothing in it reads as a control that failed.
- **Every item dispatches to the same `studio_ui` function the header item
  calls.** That is what keeps Delete ARMED from the menu — a second
  implementation would quietly undo the two-click rule on the same file, from a
  different control.
- **Rename does not rename.** It fills the header name field and focuses it,
  because that field is where a name comes from and a second route to one is
  two places to get naming rules wrong. The item says "Rename…" for that reason.
- Right-click SELECTS and does not activate: on a file `activate_row` would
  OPEN it, which is a menu acting before it was asked.
- `close_project` is NOT armed, unlike Delete and Close: nothing is lost. The
  directory is untouched, the state file stays on disk under its own key, and
  Open Folder puts it back with its anchors. It REFUSES while a document under
  it is dirty, naming the file — closing the project closes those tabs. It
  writes the project's anchors before the project stops being findable, or
  `project_path_for` would answer "" and the cache would flush to nowhere.
  Nothing is logged: `studio_history.kinds()` is a closed vocabulary and this
  is not in it.

### What the browser LOOKS like, and which project you are in

- The glyphs are `●` active project, `○` inactive, `▾` expanded, `▸`
  collapsed, and a space for a file — `studio_ui.glyph_*`, one answer each.
  Filled and hollow for the active project rather than an asterisk and two
  blanks: "which of these am I in" is answered by a shape being solid, and a
  blank is not a shape. They are geometric shapes every mainstream UI font
  carries, not icon-theme names that a theme can lack.
- **(History) The notebook followed the browser**: clicking a project hid
  the other project's tabs. Gone with several workspaces (2026-12-06): tabs
  belong to the WORKSPACE (see "Several workspaces" below), clicking a root
  changes nothing about them, and `ui_projtabs` now asserts exactly that.
  `focus_visible_doc` still runs at a project switch and now finds the active
  document already visible.
- `studio_docs.set_active(dm, "")` CLEARS the active document. It has to be
  explicit: an unknown id is ignored on purpose (a stale id from a closed tab
  must not blank the editor), and "no document" is not an unknown id.
- The status line counts what is hidden (`studio_ui.hidden_docs`): documents
  only ANOTHER workspace has open. Work that is open and invisible has to be
  counted somewhere, or the unsaved-changes warning on exit is about documents
  the user has no memory of leaving open.
- **A right-click does NOT change the active project.** Both project items name
  the row they came from — `add_project_file(app, project_id)` with "" meaning
  the active one, for the header item. The first version activated the row
  first, which switched projects silently and only became visible when something
  else redrew and the tree jumped. `qtview_ctx` asserts it with two projects.
- `studio_projfile.create` answers `project-no-folder`, not `no-project`, for a
  project with no directory. `no-project` made the status line say "open a
  project first" about a project that was plainly open — a refusal whose
  wording contradicts what the user can see is indistinguishable from the button
  doing nothing.
- `close_project` answers `project-dirty`, not the `dirty` Delete uses. That one
  says "save main.bas first", which is true and reads as a remark about the file
  rather than as the reason a project would not close; this one names both.
- **An expanded directory with nothing to show SAYS SO.** Opening an empty
  folder changed the arrow and nothing else, and the rows below it — its
  SIBLINGS, which sort after it because directories come first — stayed
  exactly where they were. Reported as a control that does not work, and it is
  indistinguishable from one. `studio_ui._empty_note` looks ahead in the
  FLATTENED list at the run of entries deeper than the directory and answers
  "(empty)", "(hidden files only)", or "" when something survives the filter.
- The two notes are different FACTS about the directory and are told apart on
  purpose: "(empty)" about a folder holding six dotfiles would be a statement
  Studio cannot support. `hidden_entry` and the project's ignore list are the
  two ways a child can exist and not show.
- The note is an `info` row — not clickable (`activate_row` answers "none") and
  no context menu (`context_actions` answers []).

### Templates (STU-15)

- **A template is DECLARED text with `{{holes}}` in it, and is never
  evaluated.** `studio_templates` reads JSON and runs nothing: no expressions,
  no conditionals, no loops. It is the same line `studio_viewers` holds and for
  the same reason — a file somebody can drop into a templates directory must
  not be arbitrary code with Studio's privileges — and
  `templates_declarative` greps for it.
- What that costs is real and is accepted: a template cannot say "include this
  line only if a licence was chosen". Choosing WHICH template to render is the
  caller's job, in gBASIC, where it is testable — which is why there are two
  READMEs (`project.readme`, `project.readme_licensed`) and `project_plan`
  picks between them. A template language with conditionals is a language.
- **"Read and never run" is also what makes a template TEACH.** A file that is
  only ever substituted into is a file a user can open and learn the thing from
  — the SQL, the gBASIC, the shape of a project — because there is nothing in
  it that happens somewhere else. The moment a template could branch or call
  out, reading it would stop telling you what you are going to get, and the
  same argument that keeps the SQL builders emitting the code they run would
  have been given up one layer down.
- **Substitution is ONE PASS**, over `_parts`. A value that itself contains
  `{{other}}` is output verbatim and never looked at again. Repeated
  `replace()` calls would NOT have that property — the second call reaches into
  the first call's output — so a project named `{{holder}}` would start picking
  up somebody's name. `templates_render` pins it with `a: "{{b}}"`.
- `_parts` carries `hole` as a BOOLEAN beside `name`, because an empty `{{}}`
  and a part that is only literal both have no name — the first is a template
  bug, the second is every other part of every template. Inferring it from
  `name != ""` is what let `{{}}` into the registry the first time this ran.
- **Every hole must be DECLARED in `fields`**, checked at load. A `{{athor}}`
  nobody declared would otherwise survive substitution and land verbatim in the
  file the user asked for — the silent plausible wrong answer this codebase
  keeps meeting. A required field with no value REFUSES rather than
  substituting empty, for the reason `no-license` already gives.
- A `{{` with no `}}` after it is LITERAL: far likelier to be somebody's actual
  braces than an unclosed placeholder, and refusing to load over a brace in a
  comment would be worse than useless. But a `{{` and a `}}` anywhere after it
  ARE a hole, however much prose is between them — and that is refused at LOAD,
  naming exactly what it read as the name. Loud and early beats a file
  delivered with a sentence missing out of it.
- **The search path is four layers, ordered by how specific the CONTEXT is**:
  the project's declared directory, then `<home>/templates`, then
  `$GBASIC_STDLIB` (a library is the authority on its own snippets, the same
  argument the viewer registry makes), then `$GBASIC_STUDIO_SHARE/templates`.
  First one holding an id wins; the ones after it are recorded as SHADOWED
  rather than dropped in silence, because somebody who overrode a template
  without meaning to has no other way to find out.
- **The project's layer is DECLARED (`"templates": "tools/templates"`), never
  conventional.** Studio reading a directory of your project because of its
  name is the uninvited-metadata complaint arriving from the other side, and a
  declared path also lets a team keep templates where their repository already
  keeps such things. Relative to the project, like a SQLite `path`.
- A directory that is not there is NOT a problem. Three of the four layers are
  normally absent, and a registry reporting that would bury the faults that
  matter. A malformed FILE is a problem, named, and never a raise.
- **`from` is a plain relative path beside the declaring file.** Not absolute,
  no `~`, no `..`. A template file is a thing you can be SENT, and
  `"from": "/etc/shadow"` would make sending one a way to read somebody's disk
  into a new project's README.
- **`project_plan` takes the registry as a PARAMETER** so it stays a pure
  function over plain data — the whole reason every New Project refusal is
  asserted headlessly. `templates_for` is NOT cached, for the reason
  `.gstudio.json` is not: small files, pressed rarely rather than at
  cursor-move rate, and no invalidation rule to get wrong.
- A missing template REFUSES by name (`no-template`) rather than falling back
  to a built-in copy. A fallback would be two sources of truth for the same
  file — which is what moving the boilerplate out of gBASIC was for — and the
  one it reached for would be the one nobody edited.
- **The refactor moved NO golden.** `ui_newproj2` and the three display tiers
  pass byte-for-byte against templates rendering what `_main_text`,
  `_readme_text` and `_gitignore_text` used to return. That is the evidence the
  templates reproduce what they replaced, the same way `row_label` was
  established.
- **The licence texts keep `[year]` / `[fullname]` and were NOT converted.**
  Those markers are upstream's convention — how choosealicense.com ships them —
  and `share/licenses/README.md` exists to say each text is verbatim.
  Reformatting them to `{{...}}` would be editing the provenance to suit our
  placeholder syntax. `license_text` keeps its own two-line substitution.
- There is deliberately NO post-action vocabulary yet (`git`, and whatever
  else). The git checkbox already exists in the New Project window and nothing
  else wants one, and a closed vocabulary with one member and no consumer is
  the speculative mechanism this repository keeps not building.

### The header menus (STU-16)

- **The toolbar was ten buttons in one row, and the complaint about it was
  that they were "not intuitive or well placed".** Both halves were true and
  they were the same fault: the row mixed three SCOPES with nothing saying so.
  `New Project` and `Open Folder` act on the workspace, `New File`,
  `New Folder`, `Rename`, `Delete` and `Project File` act on the browser
  SELECTION, and `Save`, `Refresh` and `Close` act on the active document. Ten
  identical grey rectangles cannot say which — so `Delete` read as "delete
  what?", `Close` read as though it closed the project, and `Refresh` read as
  though it redrew the window.
- **A menu ITEM can say it, because it is a row of text and not a rectangle
  with a width budget.** That is the whole redesign: `Project ▾` and `File ▾`,
  the same functions behind them, the same refusals, the same arming — moved
  into menus whose names give them a scope and worded to name what they act on
  (`Rename Selected`, `Delete Selected`, `Close Tab`,
  `Reload Changed Files`). An item ends in `…` when it ASKS for something --
  `New Project…`, `Open Folder…` (a chooser, since 2026-12-01), and Search's
  `Find…`, `Replace…`, `Find in Files…`. `Rename Selected` reads the header
  field and acts, so an ellipsis would promise
  a prompt that never comes; the browser's context menu spells its own
  `Rename…` with one and is right to, because that item FILLS the field and
  focuses it rather than renaming. `studio_ui.menus` is the closed vocabulary,
  `menu_label` the wording, `menu_hint` the sentence a button had no room for.
- **`Refresh` is the evidence this was worth doing.** Writing the hint under
  it I wrote "re-read the active document, discarding unsaved changes" — and
  then read `studio.checkpoint_documents`, which does something else entirely:
  it checks EVERY open document against disk, re-reads the ones that are clean,
  flags the ones you have edited as CONFLICTS, and discards nothing. A one-word
  button had been on that toolbar since STU-2B and was misread, in the
  dangerous direction, by somebody with the source open.
- **NOTHING IS DISABLED.** The obvious move is to grey out `Delete Selected`
  with nothing selected, and this codebase has decided against it twice
  already: a greyed control says no more than a dead one does, and every action
  here already refuses BY NAME into the status line. `Delete` with no selection
  says "select a file first", which is the sentence a grey button would have
  left the user to guess. It also keeps every item pressable, which is what
  lets a test press one.
- **Save is the one verb that stays a button, and it is NOT also in a menu.**
  It is pressed constantly, it is the only header control with a state of its
  own (the conflict arm), and a second route would be a second control for the
  teaching registry and the tests to tell apart. Under Qt it is the toolbar's
  first entry.
- `Close Project` is in the Project menu and had no toolbar button at all —
  it was reachable only by right-clicking a project row. The menu item acts on
  the ACTIVE project, read from `ws.active_project` in the handler;
  `studio_ui.close_project` takes a real id and answers `no-project` for "",
  so the empty string was NOT given a second meaning inside studio_ui. The
  context menu's item still names the row it came from, because a right-click
  must not change which project you are in.
- **Delete Selected is NOT coloured as a warning under Qt.** The GTK menu
  painted it red (a `danger` class colouring the TEXT, because the stock
  destructive style was a background that vanished on hover — the instant
  before the click). That class went with GTK; the two-click arm still guards
  it, but the colour is a loss, stated here so it is not mistaken for a choice.
- `ui_menus` asserts the vocabulary headlessly — every item has a label and a
  hint, no two items share a label, an undeclared action falls through to its
  own id and an empty hint. `qtview_press` presses the items for real; see
  the Qt section for why a QAction made that better than the GTK popovers.

### The SQL builders (STU-15)

- **A builder does not run anything. It writes the statement into your file.**
  That is the whole design, and it is what "I do not believe in hiding magic"
  asks for taken seriously. A dialog that created a role would leave the user
  with a role and no idea what statement made it; this leaves them with the
  statement, in their own document, where they can read it, edit it before
  running it, keep it in the repository as the record of what was done, and
  learn the engine's syntax from it.
- It also costs Studio almost nothing. There is no new execution path and no
  new result path: the inserted text becomes an ordinary cell with a stable id,
  and everything STU-14 built applies unchanged. `qtview_snippet` needs no
  database and no probe, which is the design showing through the test — there
  is nothing to connect to.
- **The form is built from the template's own `fields`**, so adding a builder
  is adding a template file and no code at all. That is what `label`,
  `required`, `default` and `secret` are for.
- `secret: true` does NOT mask the entry. The value is about to be written into
  the user's document in plain text — `CREATE ROLE` takes the password in the
  statement and there is nowhere else for it to go — and a masked field would
  say the opposite of what is true about where it is going. It gets a tooltip
  saying so instead, and the template's description says it again.
- **`engine` is DECLARED in `.gstudio.json`, and `odbc` is a transport rather
  than an engine.** The same driver name reaches SQL Server, MariaDB, Oracle
  and SQLite, and `create user` is spelled differently on all of them — so an
  odbc connection that has not said which engine it reaches is answered
  `no-engine` rather than guessed at. `pg` and `sqlite` reach exactly one each,
  so those two are derived.
- A template LISTS the engines it works on; `tagged` matches on ALL the tags
  asked for. All and not any, because a query describes a situation ("a SQL
  snippet, for PostgreSQL") and matching on one word of it would offer a T-SQL
  statement to somebody connected to SQLite. Listing four engines is more
  typing and is the point: a template claiming to work everywhere has usually
  been tried on one.
- **A value carrying `'`, `"`, `]`, `;`, `--` or a backslash is REFUSED by
  name, not escaped.** Substitution is literal — it has to be, because a
  template is never evaluated — so such a value changes the SHAPE of the
  statement rather than filling a hole in it. The correct escape depends on
  where the hole IS (`''` in a string literal, `""` in a Postgres identifier,
  `]]` in a T-SQL one) and a template cannot say which, so any single rule
  would be silently wrong somewhere. Naming the field and the character leaves
  the user able to fix it in one keystroke; escaping it three ways out of four
  does not. Per-hole context declarations are deliberately NOT built.
- The snippet lands at the start of the CARET'S line, with the blank line after
  it that makes it a cell of its own, and the caret moves to its first line —
  so the strip immediately names the new cell and Run runs what was just
  written. Mid-line would splice text into the middle of whatever statement the
  caret was inside.
- **Every field of every snippet is built once and shown or hidden**, exactly
  like the browser's context menu: a window whose parts are rebuilt under a
  selection handler destroys the parent of whatever had focus.
  `studio_shell_qt.snippet_fields` is the ONE mapping from template fields to
  part names, read by the record and the handlers alike.
- The button is on the RUN STRIP and not the toolbar, and hidden for anything
  that is not `.sql` (`shows_snippets`, the same rule as Run All): it is about
  the document, so it sits beside the document's run controls.
### A tab's own right-click menu (STU-21)

- Two items, `Close` and `Copy file path`, and both act on the tab that was
  CLICKED rather than the active one — right-clicking a background tab to close
  it must not first switch you to it, which is the rule the browser's context
  menu already follows. Under Qt, which tab is `qt.which_tab()` (see the Qt
  section for why `currentIndex` is the wrong question).
- `close_active` DELEGATES to `close_doc(app, doc_id, armed)`, rather than the
  other way round, so the two-click arming has one implementation. Both routes
  share `G.armed_doc`: two arming slots would let a document be armed from the
  menu and closed from the header with no second click anywhere.
- **The clipboard.** Under GTK it could not be asserted from a tier at all —
  taking clipboard ownership needed a genuine input-event serial, which a tier
  driving the window from timers never had — and was confirmed by the user by
  hand (2026-09-27). Under Qt `qt.copy` copies eagerly and `qt.clipboard()`
  reads it back, so `qtview_press` asserts it; the user confirmed a real paste
  into Kate (2026-10-22). Whether a desktop paste sees it is still a person's
  check.

### The editor's text size (STU-20)

- **A MULTIPLIER, not a point size.** The editor's font is the desktop's own
  fixed-width size times the zoom (`studio_view_qt._zoom`, from the first
  editor's font), so somebody who enlarged their system font still gets a
  larger editor, and the zoom says how much FURTHER the code goes.
- **(History) Studio did not offer a UI font size, deliberately**: the
  desktop's font setting scales every application from one place. Reversed
  at Matthew's ask (2026-12-08, "the other fonts in the application seem a
  bit small"): Settings > Bigger / Smaller window text and Reset window
  text size (`settings.window_zoom`, the same ladder and snap as the
  editor's, `studio_ui.window_zoom`) multiply the DESKTOP's size, so the
  desktop setting still counts.
- **It travels in the THEME (gBASIC 7810578b, asked by Studio).** A
  window's own `font_size` was tried first and does nothing under a
  stylesheet -- every gBASIC theme is one -- (measured in Qt 6: a window's
  `setFont` stops at the window; menus never follow it). gBASIC's theme
  record now takes `font_size`, the APPLICATION's font set and the sheet
  set again, which reaches every window, menu bar, menu and part, and a
  part with a size of its own (an editor's zoom) keeps it.
  `qt_apply_theme` adds it as base x window zoom, absent at 100%; the base
  (`qt_ui_base`) is read off the main window right after it opens, before
  any size, and the theme is applied again then when the setting is not
  100%. Under Follow the desktop Studio sets no theme, so the desktop
  decides and the press says so (`wzoom-desktop`). `qtview_press` reads
  the status line, tree, a BOLD part, the editor (unchanged at 100%) and
  About opened while larger; `qtview_reopen` a second launch starting at
  115%. Menus are not readable from gBASIC; Qt's own test of the theme
  route measured them. The system's dialogs (file choosers, `ui.ask`) are
  the platform's.
- A closed LADDER (`zoom_steps`), not a free number: "one step bigger" then has
  an obvious meaning, and a stored value is SNAPPED onto it. `editor_zoom`
  guards like `theme_of` does — a hand-edited `47`, `-3` or `"big"` reads as
  the nearest step or the default rather than making the editor unusable.
- **The keys and the wheel ARE tested now** — `qt.key` and `qt.scroll` drive
  them in `qtview_press` (see the Qt section). Under GTK they were the one
  sanctioned exception: nothing could synthesise a key press or a scroll.
- **`step` is a reserved word** (it belongs to `for`), so `zoom_by` takes
  `delta`.
- **Generating a golden needs a PRISTINE fixture.** The runner does
  `rm -rf` + `mkproj_ui` for every tier; a fixture reused across two
  generations carries the first tier's saved file into the second, and the
  diff that follows looks like a real behavioural change. Cost two rebaseline
  rounds.

### Studio's own dark sheet (STU-19)

- **Dark is Byte Beaver's colours (2026-12-08, Matthew).** The palette was
  sampled from gBASIC's mascot art (README banner, book covers): navy-slate
  grounds, teal selection, amber accent, cream text -- `dark_palette()`'s
  values changed and nothing else about it. The editor gets a theme of its
  own, `share/org.kde.syntax-highlighting/themes/studio-dark.theme` ("gBASIC
  Studio Dark"), chosen by `studio_style.editor_theme` when the file is ON
  XDG_DATA_DIRS (`dark_editor_theme_on`), where KSyntaxHighlighting looks
  and the launcher puts share/ -- a file check, not the print theme's probe
  window, which on a desktop would flash at every launch. The file merely
  being in share/ was the first version, and the suite refused it: run
  without the launcher, share/ is on no path and `ui.open` REFUSES the name,
  so six window tiers would not build. The runner now puts share/ on
  XDG_DATA_DIRS as the launcher does; without it (or on Windows, where Qt
  does not read that variable) the editor is gBASIC's own dark. Drafted in a scratch
  copy and compared by capture before it went in; a third theme was not
  added, because Studio owns ONE dark look. Book figures keep the grey
  print theme. A result block's BODY is still gBASIC's neutral grey.
- **Byte Beaver in the window (2026-12-08, Matthew: "an empty area above
  the tabs").** The header row's right end is a `picture` (`brand_pic`, the
  head) and the name, bold; the welcome page (no tab open) is the portrait,
  the name, and buttons for New Project… / Add Existing Project or Folder… /
  Open File… (handlers injected like the Assistant page's,
  `app.qt_welcome_handlers`); Help > About gBASIC Studio is a small ordinary
  window (`studio_shell_qt.about_window`, `on_qt_about`), closed with the
  main one. The pictures carry NO file in the record -- a path on this
  machine would land in the shape golden, the toolbar icons' rule -- and
  the renderer's `_art` sets it (`studio_style.art_file`: gray under print,
  "" when share/ lacks it), only where it differs; without `figures` no
  picture is declared. A picture is drawn at its pixel size, so the art is
  made at its drawn size (share/art, share/README). `qtview_cold` reads the
  files back, opens and closes About, and starts from the welcome page's
  button; `./studio shoot` can open and capture `about`. A text part in a
  centred row WRAPS unless `wrap: false` -- the welcome sentence did.

- **Studio owns ONE look — dark — and otherwise defers entirely.** Following
  the desktop left Studio no way to BE dark: Dark once produced a black editor
  inside a light window, "two applications sharing a frame". Under Qt the
  answer is one style sheet for the application plus each editor DECLARED dark
  (see "Theming under Qt" above).
- **There is no "light" any more, and its absence is the design.** On a light
  desktop it was what "follow the desktop" already does; on a dark desktop it
  meant a light editor inside a dark window, which is the defect this phase
  removes. A setting whose only distinct behaviour is a known defect is not a
  setting. A stored `theme: "light"` reads as `system` through the same guard
  that catches a hand-edited `"nonsense"`.
- **A wrong selector fails silently, in either toolkit, and that is the whole
  risk.** Nothing errors and no golden can see it; the only check is to LOOK.

### The settings menu (STU-18)

- **`settings.theme` had been in the model since STU-0, readable since the
  style work, and settable only by hand-editing the file.** Same for
  `restore_last_session`. A third header menu, `Settings ▾`, is where they
  finally become reachable.
- **Only what the application actually READS is offered.**
  `settings.recent_limit` is deliberately absent: `touch_recent` has exactly
  one call site, in the canned-workspace demo, with a literal `10` — so
  `session.recent` is never maintained by the running app and that setting
  gates nothing. A control for it would be a dead button with a number in it,
  which is worse than no control. That `recent` is unmaintained is a separate
  gap and is not fixed here.
- **A THEME CHANGE HAS TO REACH THE PAGES THAT ALREADY EXIST.** The editor's
  colours were applied only to pages being CREATED — invisible while nothing
  could change the setting. With a menu, picking Dark would have left every
  open editor light until its tab was closed and reopened. Under Qt the theme
  is construction-only, so it goes in the PAGE's name and a change rebuilds
  the open editors (see "What the user saw" above).
- **The state is a CHECKMARK on the item** — a checkable QAction, whose state
  `studio_ui.menu_checkable` / `menu_checked` decide. (Under GTK it was a `●`/`○`
  in the label, the price of a menu a test could press; `menu_mark` still
  derives that glyph from the same decision.)
- The marks are refreshed on the FULL redraw, never in `render_run`. That is
  the run poller at sixteen ticks a second and none of this changes while a
  program runs.
- `theme_of` and `restores_session` GUARD the stored value: this is a file a
  user can hand-edit, and `"DARK"` or `"nonsense"` must read as `system`
  rather than leaving the editor's theme undefined. The closed set is
  `studio_ui.themes()`.
- **Pressing the theme already in force answers `theme-same`, not `theme-set`.**
  It is not a failure and not a change, and a status line that said
  "theme: dark" after a press that did nothing would be reporting work that did
  not happen.
- The restore toggle's notice SAYS it takes effect next launch. `studio.startup`
  reads it, so a setting whose effect is invisible until tomorrow is one a user
  presses twice wondering whether it worked.
- **`on` is a reserved word**, so the mark helper takes `chosen`.

### The schema browser (STU-17)

- **A schema read is a BLOCKING CHILD, not a run.** Everything else that
  touches a database goes through `studio_session` — a child, a poll loop, a
  durable result filed against a cell. A schema read has no cell to file
  against and nothing to keep, so it is `process.run` with a TIMEOUT, the shape
  `studio_git` already uses for the same reason: a bounded, user-initiated
  question whose answer is wanted now. That makes the whole path synchronous
  and testable headlessly against a real SQLite file, with no window and no
  timer. The cost is stated rather than hidden: a database that does not answer
  blocks the window until `studio_schema.timeout_s()`, which is why there is a
  timeout and why `schema-timeout` names the connection.
- `process.run` RAISES on a missing executable, so the interpreter is LOOKED
  FOR first (`studio_ui._interpreter_path`) — `process.which` for a bare name,
  `exists` for a path. A pinned interpreter that is not there would otherwise
  take the window down, which is the same argument that makes git optional.
  `exists` takes a file REFERENCE (`ip{file} = interp`), not a path string.
- **Nothing here runs a statement the user cannot see.** `tables_ask`,
  `columns_ask` and `pk_ask` return the exact text about to be executed — the
  SQL for sqlite and pg, the catalog CALL for odbc — and the window shows it
  under "Studio asked". Same rule the SQL builders follow, and the questions
  are worth reading anyway: `pragma table_info` and
  `information_schema.columns` are both things worth learning from the tool
  that used them.
- **Three implementations, and that is not an accident of scheduling.**
  `information_schema` is a dialect matrix that PostgreSQL and SQL Server spell
  differently and SQLite does not have at all. ODBC's four catalog calls
  normalise across every database with a driver, and gBASIC's module says
  outright that "friendly names belong to the library above this" — so
  `studio_schema` is that library, and `odbc` is ONE entry in `drivers()`
  however many engines sit behind it.
- **The columns are read ON DEMAND, one table at a time.** A browser that
  pre-fetches every column of every table does work nobody asked for and
  returns a payload nobody bounded — but the deciding reason is that the window
  can only show the exact question it asked ABOUT THE TABLE ON SCREEN if it
  asks one per table. A bulk fetch would have to display a query that is not
  about what you are looking at.
- **The primary key is a SECOND read for two of the three, and that is the
  point.** SQLite's `pragma table_info` reports `pk` for free; without asking,
  a PostgreSQL or ODBC table showed no key beside a SQLite one that did — which
  does not read as "Studio did not ask", it reads as "this table has no primary
  key". A failure of the second read leaves the columns unmarked rather than
  throwing them away, and `source` carries BOTH questions because the window's
  promise is that it shows what it asked.
- **An undeclared odbc `engine` gets no nullability claim, and that was found
  by running it.** SQLite reports a primary key as `NULLABLE = 1` through ODBC,
  which is wrong, so the guard was written against `engine = "sqlite"` — and
  `ui_sqlodbc` reaches SQLite through the SQLite3 driver and declares no
  `engine`, so it never fired and a primary key came back "nullable" from the
  exact connection the guard was written for. `odbc_driver` says "SQLite3"
  right there, but guessing the engine from the driver NAME is what
  `sql_engine` already refuses to do for the SQL builders. So an odbc
  connection that has not said which engine it reaches gets no claim Studio
  cannot vouch for — the rule already in force, applied here.
- `column_label` prints **`null?`** for an unreported nullability. Rendering it
  as nothing is indistinguishable from "nullable", which is the claim Studio
  has just declined to make.
- **A qualifier that is ABSENT is not a qualifier that is EMPTY.** ODBC reads a
  NULL pattern as "match anything" and `""` as "match only objects that HAVE no
  catalog or schema", and gBASIC passes an absent field as NULL and an empty
  string through as written — so `_odbc_opts` leaves a missing qualifier OUT
  rather than sending `""`, which would ask the opposite question and return
  nothing at all on any database that qualifies its objects. Which of
  `TABLE_CAT` and `TABLE_SCHEM` carries it differs by database (SQLite neither,
  MariaDB the catalog, PostgreSQL and SQL Server both), so whatever came back
  from `odbc.tables` is what goes back in. Note `TABLE_SCHEM`, no A — ODBC's
  spelling.
- `qualified()` leaves the qualifier off when there is none: `schema.table`
  built unconditionally produces `.orders` against SQLite and `nothing.orders`
  against MariaDB, which is the failure upstream measured and named.
- **Insert writes `select <every column>`, never `select *`.** That is the
  whole reason the button is worth having over typing the table name: `select *`
  is the statement that breaks silently when somebody adds a column, and a
  browser that has just read the column list has no excuse for emitting it. An
  empty column list REFUSES (`no-columns`) rather than falling back to the thing
  this function exists not to write. Identifiers go through `_ident`, because a
  column called `order` is a reserved word everywhere and one with a space in
  it is legal.
- `_ident` is ONE `replace` and not a character walk: `split(text, "")` is
  refused by gBASIC ("split separator cannot be empty"), and one pass is also
  the correct semantics — a second would reach into the first pass's output and
  double the quotes it had just written.
- `no-table-picked` is deliberately NOT the `no-table` STU-8's table offers
  already answer with. That one means "this run left nothing tabular behind";
  this one means "the drop-down has no selection", and one word for both would
  send the user to the wrong half of the window.
- **`program` is a reserved word**, so the generator is `ask_program`. CLAUDE.md
  already recorded that (it is why `studio_sql`'s is `cell_program`) and I
  walked into it anyway; the failure is a parse error in a library, so nothing
  that loads it can run.
- `app/studio.bas` LOADS `studio_schema` itself. A namespace another library
  happens to load is not one this file may reach.
- The columns are a read-only memo of aligned lines in the Qt schema window.
  Under GTK the same list was a label that, given the wrong width rules,
  rendered ONE CHARACTER WIDE (`id / IN- / TE- / GER`) while its golden passed
  — the identical string either way. Look at it.
- **G-SQL is the FOURTH driver (2026-11-30)**: `"driver": "gsql"` with a
  project-relative `path`, like SQLite, and no credential. gBASIC built its
  catalog in ODBC's spelling at Studio's ask, so the schema browser reads it
  through the ODBC normalisers; the question shown is the method call
  (`db.columns({ table: "invoice" })`), as a gBASIC program writes it. Three
  measured differences: a table is matched as a NAME, so `{ table: "%" }`
  answers NO tables and the list is asked with no option; there is no catalog
  or schema; and its `NULLABLE` is true (a key column is 0), so it is shown,
  where SQLite-through-ODBC's is not. A `.sql` notebook runs against it with
  nothing new: the generator's module calls (`gsql.connect/query/exec/close`)
  were already the right ones. A connection never CREATES the database -- a
  missing one is refused, so a typo in `path` cannot make an empty database.
  `ui_schemagsql` builds the tables by Run All, reads them back, and inserts a
  `select`; probed for the catalog, which is newer than G-SQL.
- **A column's DEFAULT is shown** (`default 'Rome'`), from each driver's own
  field: `dflt_value`, `column_default`, ODBC's and G-SQL's `COLUMN_DEF`. A
  default of `NULL` is shown as none -- the SQLite ODBC driver reports
  `NULL` for a column with no default, which the first version printed on
  every column (`ui_sqlodbc`, caught on review and restored from git).
- **The PostgreSQL introspection is the one part with no test against a live
  server.** `ui_schema` covers sqlite natively and `ui_sqlodbc` covers the whole
  catalog path against a real driver — including `odbc.primary_keys` — but the
  three pg queries are asserted only as TEXT, by `sql_catalog`, because
  `ui_sqlpg` is opt-in and Studio does not connect to somebody's server because
  it found a socket open. They are short and standard; they are not measured.

### SQL as a document type (STU-14)

- **`byte_slice(s, at, count)` takes a COUNT, not an end offset.** Documented,
  and `source_outline_design.md` shows the idiom
  (`byte_slice(text, a, b - a)`), but every offset in this codebase is
  half-open `[start, end)` and passing `end` straight through reads as correct
  and returns too much. It cost an hour: the statement boundaries were right
  and the extracted TEXT ran to the end of the file. A first test that sliced
  `(s, 6, 11)` from an 11-byte string could not tell the two readings apart,
  which is its own lesson about what a probe proves.
- **The SQL splitter is a scanner, not a parser**, and that is the whole
  design. It knows the places a `;` is not a terminator — inside a string, a
  line comment, a NESTED block comment (PostgreSQL nests them), a quoted
  identifier in any of the three spellings, or a dollar-quoted body — and it
  knows nothing else. A parser here would have to be three parsers, one per
  engine, and would go wrong on the first dialect feature it had not met;
  a scanner is wrong only where the QUOTING rules differ, and they barely do.
- `$1` must NOT open a dollar quote, or a single parameter placeholder swallows
  the rest of the file into one statement. The tag has to match.
- **A `.sql` document reuses the SAME id matcher a gBASIC one does.**
  `studio_sections.attach` was split out of `_apply` so candidates do not have
  to come from `source_outline`; everything downstream of them is about section
  IDENTITY and knows nothing about gBASIC. Two identical statements come back
  `ambiguous` rather than guessed at, inherited for free.
- A SQL statement has no name the way a function does, so `name_of` reads one
  off the `<verb> <noun> <name>` DDL shapes (skipping `if not exists`,
  `or replace`) purely to give tier-2 matching something to hold. That is what
  keeps a result attached to `create table customers` after its columns are
  rewritten — measured: it keeps `sec-1` while an inserted statement above it
  takes `sec-3`, so the ids are out of file order, which is the point.
- `tier_of` assigns read / write / **destructive** by REVERSIBILITY, the same
  rule the permission tiers use. `delete` and `update` with no `where` are
  destructive: those are the ones that read as ordinary and empty a table.
  `with` is reported as a write rather than guessed at — over-stating what a
  statement does costs a reader a moment, under-stating it costs them a table.
- **`studio_docs.open` CANONICALISES the path it stores.** `find_open` always
  compared canonically, so a document's identity was canonical while
  `doc.path` kept whatever the caller typed — and everything downstream reads
  `doc.path`: `studio_ui.doc_key` files section anchors under it, and
  `project_path_for` decides which project a document belongs to by matching it
  as a PREFIX. A path arriving with a `..` in it (`<project>/../loose.sql`) was
  therefore attributed to the project it had just climbed out of, because the
  string still began with that project's path. Found by a `.sql` file outside
  every project resolving to a project's database.
- **A `.sql` file NAMES its connection, in the file**: `-- @database app`, read
  through the same scanner, so a directive inside a string or a block comment
  is not one. In the file and not in a picker because opening somebody else's
  `.sql` must not silently point it at your database — a picker remembers what
  YOU chose last; a line in the file travels with it and shows in the diff.
  With no directive, ONE declared connection is an obvious answer and two is a
  question (`no-database`), because guessing is how a statement lands on the
  wrong database.
- `.gstudio.json` gains `databases`, by NAME. No passwords: that file is
  committed, and a credential that travels with the project is a credential in
  everybody's clone. Those go in `studio_secrets`, keyed by the same name.
- A SQLite `path` is resolved against the PROJECT, not the launch directory —
  `data/app.db` in a committed file has to mean the same thing in every clone.
- **Every refusal is named**: `file-no-project`, `no-databases`, `no-database`,
  `unknown-database`, `bad-database`. `file-no-project` is deliberately NOT the
  `no-project` the project-file action uses — that one means nothing is open,
  and "open a project first" about a window with three projects open sends the
  user nowhere.
- The generated program puts the statement in through `quote` and never
  hand-written quotation marks: it is the user's text going into a gBASIC
  string literal, and an apostrophe would end that literal early and leave the
  rest to be read as code. Same rule the viewer registry follows for field
  names.
- `query` for a read and `exec` otherwise, because `exec` reports
  `rows_affected` and that is the only thing an `update` has to say. A
  PostgreSQL `insert ... returning` therefore reports a count rather than its
  rows — a known gap, not a silent one.
- A pg `port` is emitted as a NUMBER. Quoting it hands `pg.connect` a string
  where it wants an integer, and the failure would be about types rather than
  about the project file that set it.
- **The generated program comes back OPEN, and `studio_session.run_program`
  closes it — after appending the SAME variable epilogue every gBASIC run
  gets.** That one decision is why a query's rows reach the existing grid with
  no second mechanism: `rows` is an ordinary captured variable, so
  `studio_results.vars_of`, `studio_table.tier`, the table offer, the caption
  and the grid have never heard of SQL and did not change. The epilogue
  must go INSIDE the program block for the reason it always must — code after
  `end program` does not execute, so an epilogue past it would report nothing,
  silently — which is why `cell_program` does not write the closing line.
- There is therefore **no out-file and nothing to read back**. The first
  version wrote `encode(r)` to a path in the scratch directory and re-read it;
  the capture path already does that, better, with a bound on how much of a
  large value it carries.
- **`program` is a RESERVED WORD**, so the function is `cell_program`. Fourth
  in the series after `read`, `on` and `to`, and the failure is the same each
  time: a parse error in a library, and nothing that loads it can run.
- `cell_program` takes the epilogue's hidden-name prefix and gives it to the
  CONNECTION HANDLE (`__gbstudio_db`). Otherwise a user who wrote one statement
  gets three variables back, two of them Studio's own plumbing, and a
  `sqlite_connection` rendered as "(live)" is a thing they can neither use nor
  dismiss. The prefix is PASSED from `studio_session.vars_prefix()`, not
  written out in `studio_sql`: a second copy is a copy that can drift into
  hiding nothing.
- Two result names and not one — `rows` for a query, `result` for an exec.
  A DELETE returns no rows, and a variables pane calling its
  `{command, rows_affected}` record "rows" would be saying it did. Measured:
  an insert reports `result record[2] / command INSERT / rows_affected 1` in
  the pane that already existed.
- **`stmt_line` is derived WHILE the program is built** (`count(lines) + 1`),
  never a literal beside the shape. A literal drifts the first time a line is
  added, and it would then point every engine diagnostic at the wrong row of
  the user's file — silently, which is this codebase's recurring failure.
- **`studio_session.text_map` maps a program Studio generated whole**: one
  `document` line and `generated` either side of it. The tail segment runs to
  a line number no program reaches, because an unbounded tail falls through to
  `unmapped`, and `unmapped` passes a CHILD line through as though it were a
  document line — the plausible wrong answer the map exists to avoid.
- A map segment now carries a **`column`**, and 0 means "no opinion" — the
  child's own column is used, which is every segment a materialized gBASIC run
  produces and is why no golden moved. A generated program is the case where
  the column does NOT survive: the statement is one line there and several in
  the document, so the engine's column is a position inside
  `sqlite.query(db, "…` and carrying it across would be an address the user
  cannot follow. The statement's own start is what is known, so that is what
  is reported.
- **The scratch path never reaches the user.** It never did through this route:
  with `--json-diagnostics` the child emits `{severity, path, start, message}`
  and Studio reads the position and the message, never the path. Measured
  end to end — a `select * from nosuch` comes back as
  `target [sec-4] 9:1  SQLite prepare failed: no such table: nosuch`, at the
  line of the user's own file.
- **`run_program` is a separate entry point, not a flag on `materialize_text`.**
  Almost none of materialization applies to a cell — no prefix, no boundary
  marker, no before-scope, no hoisting, no overlay projection, no branch
  bindings — and a flag threaded through all of it would be a second meaning
  for every branch in there. What IS shared is shared by being called: the
  child, the poll loop, Stop and Force Stop, the capture, the diagnostics, the
  durable result, `can_run`, and `_reset`.
- `studio_session._reset` was split out when the second entry point arrived.
  There are two ways into a run now, and a field cleared in one and not the
  other is last run's output reported as this run's.
- **The caret gap needed no fix — `studio_ui.section_for` already resolved it
  backwards.** Measured before writing anything: with the caret just past the
  `;` of `create table customers (…);`, on the blank line after it, and past
  the end of the file, the strip answers `sec-1`, `sec-1` and the last cell.
  The concern was about `studio_sections.section_at`, which is half-open and
  does answer `nothing` there; `section_for` falls back to the nearest section
  starting at or before the caret, and has since STU-4. Single-line cells make
  that path far commoner than gBASIC's multi-line blocks do, so `ui_sqlrun`
  pins it.
- The caret in a file's HEADER — above every statement — runs the FIRST cell,
  through the same fall-through. Inherited rather than chosen, and the strip
  says which cell Run would run before it is pressed, which is the mitigation
  the design already relies on.
- **`ui_sqlrun` PROBES for the sqlite module and skips without it.** It is
  compiled in as a build option, not a given, and a missing module would fail
  as "the cell did not run" and send someone looking in Studio. The other
  `ui_*` tiers need no such probe because nothing they run loads a driver.
- **`view_for` derives `.sql` sections through `refresh_sql`**, beside the
  `is_gbasic` branch that derives gBASIC ones. Without it a `.sql` document
  had no sections at all: the strip said `(none)`, Run refused, and the
  scanner that STU-14 had already built and tested was reached by nothing.
- **Run All is ONE child and ONE connection, and that is the whole point.**
  A cell on its own runs alone because the database holds the state a replay
  would have rebuilt; a whole-file run is the user asking for that state to be
  built from the top. A schema rebuild and a transaction whose `begin` and
  `commit` are different cells both only mean anything to the session that ran
  the statements between them — a child per cell would connect N times and
  roll the transaction back before its second statement arrived.
- **`studio_sql.file_program` is the only generator; one cell is the
  one-element case.** Two generators would be two places for the quoting rule
  and the `query`/`exec` choice to drift apart, and the difference between them
  would be an argument count. `cell_program` existed for one commit and is gone.
- The result names are REUSED across a run rather than numbered: the capture
  reports the last query's `rows` and the last exec's `result`. A file of forty
  statements would otherwise hand the inspector forty variables, thirty-nine of
  which nobody asked about. Measured: a four-cell rebuild comes back with
  `result` (the insert's `rows_affected: 2`) and `rows` (the select's two rows),
  which is exactly the two facts worth having.
- **Nothing catches, and that is the right behaviour rather than a limitation
  worked around.** A database error is a raise, and a raise CAN be caught
  (`on error goto next` — see below; the claim this sentence used to make is
  false), so this is now a CHOICE rather than a limitation — and the argument
  for it never needed the limitation: a failing statement ends the run where it
  failed and the ones after it do not execute. A rebuild whose third statement fails has no business running the
  fourth.
- **A whole-file run is filed against the cell it ENDED at** — the last one on
  success, the failing one on failure (`studio_session._refile`, called from
  `finalize`). Launching against the last cell and leaving it there would file
  a result reading "this cell finished, exit 1" against a statement that never
  executed. Attribution is redone after the move, so the failing cell reads as
  `target` rather than as `prefix` of itself, and `ex.sid` follows so the strip
  and the session name the same cell.
- `session.multi` is what distinguishes the two, set by `run_program` from
  `count(marks) > 1` and cleared in `_reset`. `_refile` also requires the run
  to have FAILED and the failure to HAVE a cell: a diagnostic Studio generated,
  or one outside every statement, names nothing to move to, and inventing a
  cell for it would be worse than leaving the run where it was launched.
- **Moving the result also moved it out from under the caret**, which is the
  cost of the panes being caret-keyed (STU-5A′): after a failed Run All the
  Errors pane said "(none)" because the caret was still in the last cell.
  Found by looking at the test output, not by reasoning about it. The fix is
  `ran-stopped`, a distinct action whose detail is the DOCUMENT LINE —
  "stopped at line 7 — put the caret there to see why". `finished sec-3` was a
  true sentence about an id that appears nowhere on screen.
- **Run All is HIDDEN for anything that is not `.sql`**
  (`studio_ui.shows_run_all`, applied by the renderer). A gBASIC document
  already replays everything above the caret when you press Run Section, so the
  button would mean nearly the same thing there and be one more control to tell
  apart — the same §18 rule that keeps `git_label` empty outside a repository.
  Built once and shown or hidden, like the branch pane, rather than added and
  removed.
- `run_all` refuses by name too: `not-sql` and `no-cells`, both worded about
  the DOCUMENT rather than about the connection, because that is what is wrong.
- **ONE RESULT PER CELL.** Every statement reports itself the moment it
  completes, so a Run All that rebuilt a schema leaves a result under each of
  the statements that did it — and the panes, which follow the caret, have
  something to show wherever it lands. That is the notebook picture, and it is
  what `.sql` was framed as from the start.
- **Printed as the run goes, never accumulated.** A statement that fails
  takes the whole generated program down — not because a raise is uncatchable
  (it is not; see below) but because nothing in the generated program catches
  one — and a capture held to the end would lose every cell that had
  already succeeded, which is exactly the half a failed rebuild most needs to
  show. Measured: a five-cell run that fails at the third leaves two finished
  results, one failure carrying the engine's message, and nothing at all for
  the two that never started.
- **A cell that never started gets NO result.** Not a row reading "not run":
  that would be a history entry about an execution that did not happen. The
  absence is already legible — the cell simply keeps whatever result it had,
  which is the truth about it (it has not been re-run).
- **A cell that completed is recorded as `finished, exit 0`, whatever the run
  exited with.** Claiming the first cell exited 1 because the fourth did would
  be the STU-3 misattribution arrived at through the outcome instead of
  through the id. The exit code, the signal, the message and the attribution
  all go to the cell the run stopped in.
- `studio_session._cell_fn` reports ONE variable, by name, rather than walking
  the scope. Studio wrote the line that bound it, so there is nothing to
  discover — and the walk would report `args` and every earlier cell's
  leftovers alongside it, once per statement. That is also what finally got
  `args` out of the inspector for a single cell.
- It prints the SAME SHAPE the scope walk prints — a bare array of descriptors
  — so what is stored is the raw line the child wrote and `studio_results`
  needs no second reader. A wrapper carrying the cell index was the first
  version and cost a debugging round (`variables: unreadable`, and an empty
  grid); the index is the capture's POSITION in the stream, which the
  statements printed in order, so the wrapper only added a shape to translate
  out of.
- **`_vars_epilogue_opt` split into `_vars_helpers` + `_vars_walk`.** Two
  callers now define the same preview functions — the gBASIC path, which walks
  the scope once at the end, and the SQL path, which calls them after every
  cell. One copy of the definitions; the goldens did not move.
- **A function defined INSIDE a program block after the call to it is NOT
  hoisted** — measured, `invalid function call: emit`. Top level before
  `program` works, and so does inside the block before the call. So the SQL
  prelude goes between the `load` line and `program main(args)`, and
  `studio_sql.file_program` takes it as a parameter. The gBASIC epilogue never
  met this because it is appended after the code that uses it.
- The marker therefore has to exist BEFORE the program is generated, because
  the program contains it. `studio_session.vars_marker_for` is the seam and
  `run_program` mints one only when the session has none, so the gBASIC path
  is untouched and nothing ends up with two.
- **`_ended_at` COUNTS rather than reading a diagnostic.** Five cells and three
  captures means the run stopped in the fourth. Exact, needs no message to
  parse, and right for the cases a diagnostic cannot answer — a run the user
  stopped, or one killed before it printed. It replaced a first version that
  scanned the attribution for a section id.
- `can_run` gates EVERY cell of a Run All, not only the one the result lands
  on. An ambiguous third statement is as much a reason to refuse as an
  ambiguous one under the caret.
- **`to` is a reserved word** (`print to error`), so a parameter named one is a
  parse error in a library nothing can then load. `from` is fine; `lo`/`hi` is
  what `_raw_after` uses.
- **PostgreSQL and ODBC are wired end to end now, and a password appears in no
  generated program.** It travels in the CHILD'S ENVIRONMENT
  (`GBSTUDIO_DB_PASSWORD`, `studio_sql.password_var`) and the program reads it
  back with `env`. Not a preference about tidiness: the generated program is
  written to a scratch FILE, handed to a child, quoted by diagnostics, and
  printed into `tests/studio/*.out` — four ways for a credential to reach
  somewhere it cannot be taken back from, one of them a git repository.
  `process.start`'s `env` merges over the inherited environment, so carrying one
  more variable changes nothing else about the child's world.
- The program still SAYS where the password comes from — `env("...")` is right
  there in the text. Studio does not hide what it runs; it declines to write the
  secret down. `studio_sql.password_expr` is handed the VALUE (to decide the
  shape) and never keeps it.
- **The record `sql_connection` returns carries no credential**, and that is
  what makes the guarantee checkable rather than hoped-for. A `password` written
  into `.gstudio.json` is DROPPED from it, the resolved one is never put in, and
  `_target` is handed an expression rather than a value — so the panes, the test
  drivers and the goldens can all print that record freely. The one function
  holding the value is `studio_ui.sql_credential`, and `_launch_sql` is its only
  caller. It re-resolves rather than being handed the value, which costs one
  more small file read and one more decrypt per run and buys a record with
  nothing in it to leak.
- Three sources, tried in order of how PRIVATE they are, because the least
  private of them is a file that gets committed: the encrypted store under
  `conn.secret` or `db:<name>`; then an environment variable the project file
  NAMES in `password_env`; then a literal `password` in `.gstudio.json`, which
  is honoured (a throwaway local database is a real thing, and refusing it sends
  people to worse workarounds) and REPORTED every time, because that file is
  committed.
- **Studio never guesses at `PGPASSWORD`.** A variable nobody wrote down is the
  hidden magic this project keeps refusing — and libpq reads `PGPASSWORD` and
  `~/.pgpass` by itself, so a password Studio never touches is a password Studio
  cannot spill.
- **"no password" is NOT a refusal.** Measured: a local `pg.connect` with no
  `password` field returns rows, because peer auth over a unix socket needs
  none; a DSN whose credentials live in `odbc.ini` and a `~/.pgpass` are the
  same case. Refusing here would break what already works, and when a password
  really is needed the engine's own error names the role and the auth method
  better than any sentence Studio could compose. The field is omitted entirely
  rather than sent empty.
- The default secret name is `db:<connection name>`, so the store LISTS as what
  it is — `studio_secrets.names()` is what a settings pane and the agent may
  see, and a bare "app" beside "anthropic_api_key" says nothing. The store is
  per HOME and connection names are per PROJECT, so two projects that each call
  one "app" share an entry; `"secret": "acme-prod"` is the answer to that. NOT
  keyed by the project automatically: the project key is a hash, and a secret
  whose name nobody can type is a secret nobody can store.
- **An ODBC connection is declared by its PARTS and joined by Studio**
  (`studio_sql.odbc_string`), never typed out as a string. `odbc.connect` takes
  one semicolon-delimited string, and a string is exactly where the password
  would have to go — there is no way to keep one field of it out of a committed
  file. gBASIC's module says outright that it "deliberately knows nothing about
  DSN profiles or credential storage: where connection details come from is an
  application's policy, not the language's". This is that policy.
- `odbc_driver` and not `driver`: `driver` already names which gBASIC MODULE
  runs the statement, and one key meaning both "odbc" and "FreeTDS" is a key
  nobody can read.
- `options` is passed through VERBATIM, key by key, and Studio adds NONE of
  them on your behalf — including the two that produce a plausible wrong answer
  rather than an error (FreeTDS without `ClientCharset=UTF-8` stores non-ASCII
  one byte per character; psqlODBC without `BoolsAsChar=0` misreports booleans).
  gBASIC's odbc module already warns about both AT CONNECT TIME, on stderr,
  which is where the Errors pane reads from — so the warning reaches the user
  from the code that owns the knowledge, and a connection string carrying
  options nobody wrote stays the kind of magic this project refuses to build.
  Same reason ODBC fields are not project-relativised: `Database=sales` is a
  database NAME on SQL Server and a PATH on the SQLite3 driver, and Studio
  cannot tell which.
- **`PWD=` goes LAST**, so the generated line reads as a string with one
  expression concatenated onto it rather than a value spliced into the middle.
  A password containing `;` or `=` is BRACED, which is ODBC's own convention —
  and only when it is needed, because a driver that took the braces literally
  would turn every correct password into a wrong one. A password containing `}`
  is refused by name (`bad-password`): the grammar has no escape for it, and a
  connection string silently cut in half is worse than a refusal.
- **ONE env record, not two assignments.** `session.env` is merged wholesale by
  `process.start`, so assigning it for the `gbasic_path` pin and again for the
  password would silently drop the first — a pinned interpreter path quietly
  lost on every run that has a credential. `_launch_sql` builds one record and
  assigns it once, and leaves `session.env` as `nothing` when it is empty.
- **`ui_sqlodbc` is the tier that proves the credential path WHOLE**, against a
  live driver: the password is in the encrypted store, the child's environment
  carries it, and the program on disk carries `env("...")` and not the value.
  Through the SQLite3 ODBC driver, because that one runs anywhere — gBASIC's own
  odbc cookbook does the same, and nothing about the shape is SQLite-specific.
  It asserts before driving the run, because the scratch file has to still be
  there to read.
- **`ui_sqlpg` is OPT-IN, by `GBASIC_STUDIO_TEST_PG`.** Every other tier builds
  what it needs in a temp directory and takes it away again; this one connects
  to a database SERVER that belongs to somebody, and a suite that did that
  because it found a socket open is not one to trust. It uses TEMP tables, which
  is not tiptoeing but the strongest form the test can take: a temp table exists
  only inside the session that made it, so a `select` in the third cell finding
  the second cell's rows PROVES the run shared one connection — the whole claim
  Run All makes and the one a child-per-cell would break. It also needs no
  privilege beyond connecting and leaves nothing behind. Measured: `create temp`
  works where `create table` in `postgres` answered *permission denied for
  schema public*.
- What `ui_sqlpg` prints is only what the SQL determines. The host, the database
  and the role are whoever ran it, so the connection LINE is not printed there —
  `ui_sqlcred` asserts that in full against a fixture instead.
- `ui_sqlcred` is its own tier because two of its cases read the ENCRYPTED
  store, and `crypto` is behind HAVE_LIBCRYPTO: a build without it answers
  "unusable" where the golden says "ready", and a byte-exact golden cannot hold
  both. Probed and skipped, the same shape as the sqlite probe guarding
  `ui_sqlrun`.
- `GBSTUDIO_TEST_DBPASS` is exported by `run_studio.sh` because a program cannot
  put a variable into the environment of the process it is already running in,
  and one case's `.gstudio.json` names it.
- **`app/studio.bas`'s probe helper is `probe_state`, not `state`.**
  `studio_secrets` exports one, and a local function shadowing a loaded
  library's earns a note on STDERR at every load — which several golden tiers
  capture, so this is eleven failing tests and not a style question. Third time
  the same way, after `read` and `tool_call`, and it arrived the moment
  `studio_ui` gained `load studio_secrets`.
- `studio_ui.connection_line` is where a window can say which database a run
  will use and where its password came from. Both halves are invisible
  otherwise: the connection is named in a COMMENT three lines up, and the
  credential is in none of the places the window shows.
- **`odbc.exec` REFUSES a statement that returns rows** (use `query`), so
  `tier_of`'s read/write split decides more on ODBC than on sqlite or pg. An
  `insert ... output` called a write and handed rows back is the driver's error,
  not a silent one — a known gap, like `insert ... returning` reporting a count.
- gBASIC's `pg` reports `rows_affected: nothing` for DDL where sqlite once
  reported 0; as of gBASIC f6840d3 sqlite agrees. That moved `ui_sqlrun.out`,
  and so did 954dc53, which made the sqlite prepare error quote its statement.
  Both are language-side changes, not Studio ones.
### Decisions across the model, runs, viewers, overlays, the agent and git

These accumulated under the SQL heading above while it was the newest phase;
none of them is about SQL.

- **`persist.read_status` answers "loaded", not "ok".** Testing for the wrong
  one silently yields an empty store on every read — the round trip appears to
  write and then return nothing.
- **PERSISTED PER-DOCUMENT STATE IS KEYED BY PATH, NEVER BY `doc-N`.**
  `studio_ui.doc_key(doc)` is the one answer, used for section anchors AND
  branches. A document id is a live-session handle: closing a tab throws it
  away and reopening the same file mints the next one, so anything filed under
  it was unreachable afterwards — and worse than unreachable. Section ids are
  deliberately NOT in file order (STU-3 re-matches them across edits so an
  inserted function keeps the ids below it), while a state derived fresh
  numbers them in file order. **Measured**: a file whose sections were
  `sec-4, sec-3, sec-1, sec-2` came back from a close as
  `sec-1, sec-2, sec-3, sec-4`, so every result filed against sec-4 named a
  DIFFERENT function and the results pane showed it confidently. Silent
  misattribution is worse than loss. `ui_anchors` is the regression test and
  was written to fail first.
- `studio_sections` and `studio_branches` never interpret that key — they only
  compare it — so the whole fix is in what `studio_ui` hands them. That is also
  why it moved no goldens.
- **Anything that builds section or branch state outside `studio_ui` must use
  `studio_ui.doc_key` too.** Two places did — `tests/drivers/ui.bas`'s branch
  fixture and a GTK-era smoke mode — and both broke the moment the key changed: the
  first built a tree the window could not find, the second persisted a SECOND
  record for a document already filed under its path. The layering rule earning
  its keep: the only two places that skipped `studio_ui` are the only two that
  broke.
- **(History; see "Several workspaces") THE WORKSPACE IS NOT A FILE ANY
  MORE.** It rode inside `session.json` as `session.workspace`. There was never more than one:
  `create_registered_workspace` has two production call sites and both are
  guarded by `if ws = nothing`, so a separate `workspaces/<id>.json`, a
  `workspaces.json` registry listing it, a most-recent order and an id-minting
  counter were four mechanisms serving a set of size one. The in-memory name
  (`app.model.workspace`, `studio.set_workspace`) is KEPT — 109 call sites, and
  renaming them buys nothing a user can see. What the user had was a file, a
  registry and a concept in the summary; those are what went.
- Writing the two together also removes a way for them to disagree. A crash
  between "write session.json" and "write workspaces/ws-1.json" could leave a
  pointer to a stale set of projects; one file cannot be half-consistent with
  itself.
- **The migration reads the old file and NEVER deletes it.** `startup` takes
  `session.workspace` when it is there and otherwise calls `_migrate_workspace`,
  which follows the old `session.active_workspace` pointer into
  `paths.legacy_workspaces_dir` — the only remaining use of that directory, and
  it is read-only. Until the first clean save the old file is the ONLY copy of
  that state, and an upgrade that tidies away a user's only copy is not an
  upgrade. `stu1_migrate` builds an old-layout home and asserts both halves:
  the projects come back, and the file is still there afterwards. Verified
  against a copy of a real home — 5 projects, 10 section records.
- `projects[].documents` and `workspace.tabs` are GONE, along with
  `studio_model.open_document` that filled them. They were STU-0 schema that
  only `build_canned` ever wrote: the running app records open documents in
  `workspace.docs` (`studio_docs.to_meta`) and derives the notebook from
  `app.dm.docs`. Two lists of the same thing, one never written, is how a reader
  ends up unable to say what a project is — which is exactly what happened.
  **A project is now a name and a path.**
- **Open Folder reads the name field as a PATH, and a text field is not a shell.**
  `studio_ui.expand_path` does the two expansions everybody assumes: a leading
  `~`, and a relative path against `GBASIC_STUDIO_CWD` — the directory
  `./studio` was invoked from, which it exports for exactly this, because the
  script cds into the install tree and Studio's own working directory is the
  one referent that is never what anyone meant. Measured before it existed:
  `~/development/gdash` came back "gdash is not there", about a directory that
  was plainly there. `~user` is deliberately NOT expanded — that needs a passwd
  lookup, and a confident wrong home is worse than a path that fails visibly.
- `adopt_folder` answers `no-folder` and `no-path`, not `missing` and `none`.
  `missing` is about a browser row, where the leaf is the thing the user
  clicked; a typed path needs the WHOLE expanded string, because the part that
  is wrong is usually the part the leaf hides. `no-path` (an empty field) is a
  question rather than a failure and says what to type. A tier reduces the
  path itself rather than the window saying less than it should — a golden's
  need to be path-free is not a reason to give a user a worse sentence.
- The empty-workspace browser names BOTH ways in, because neither is guessable
  from a row of buttons and a field whose placeholder said "name". That field is
  the only route to an existing project, and nothing in the window said so —
  which is how someone with a dozen projects concluded Studio could not open
  them. The placeholder is "name or path" and both it and Open Folder carry
  tooltips. **Open Folder… ASKS now (2026-12-01)**, with Qt's folder chooser
  (`ui.choose_folder`), starting at a folder typed in the name field, else
  the active project, else home (`studio_ui.folder_start`); a cancel opens
  nothing (`folder-cancelled`). The dialog was refused for phases because no
  test could press one; re-tested, `ui.answer` can: a chooser raised outside
  a watcher body keeps gBASIC's timers running, so `qtview_open` and
  `qtview_git` answer it from a tick (`qt_answer_dialog`, gBASIC's own
  chooser-test pattern). Raised from a real menu press it is modal to the
  whole program (the run poller pauses), which is what a chooser is. A
  backend without `file_dialogs` keeps the typed-path route.
- Anything that creates in the browser goes through `studio_ui.target_dir`, which
  is the *whole* of "where does it land" — selected directory, the directory
  holding the selected file, or the project root. Creating in a collapsed
  directory also expands it: a file that exists and is not on screen reads as the
  button having done nothing. `new_folder` deliberately does not move the
  selection, or a second New Folder would nest inside the first.
- Three things arm before they fire: Delete, Close, and Save over a CONFLICT —
  saving a document whose file changed underneath overwrites whoever made that
  change, which is the same class of loss as deleting. An ordinary save is one
  click; nothing is at stake in it. Each arm is keyed to the *thing* (a path for
  Delete, a document id for the other two) rather than to a flag, so moving the
  selection between the two clicks re-arms on the new row instead of deleting
  it.
  The redraw expires an arm the last action did not renew (`studio_ui.arm_kind`),
  which stops one outliving an unrelated click. Do not reintroduce a confirmation
  dialog: it would be an async surface no test can press, which is the same
  reason names come from a header field.
- `doc.external` has exactly three values: none | changed | deleted. Do not add a
  fourth for a case that is one of those; the tab markers and the checkpoint
  policy both read it.
- Every outcome gets a status line via `studio_ui.action_notice`. A refusal that
  says nothing is indistinguishable from a dead button, which is how the whole
  window felt before STU-2B.
- A run's materialized prefix ends with a VARIABLE EPILOGUE (STU-4C) that reports
  what the target section left behind, via `reflect`. It must be injected before
  any appended `end program`: code after `end program` does not execute, so an
  epilogue at the end of the file would report nothing, silently, and only for
  program-body sections. `reflect.inspect` is shallow, so a section that built a
  huge array reports its count and a BOUNDED sample of it — the row loop stops at
  the limit rather than walking the container, which is what keeps a preview from
  becoming a copy. The capture is persisted as a
  fifth `studio_results` capture (schema 2); a version-1 store still loads, and
  `capture_bytes` answers 0 for a capture a stored result does not have, because
  a caller comparing `unknown > 0` raises.
  A capture is `encode`d by the child and read back with `try_decode`, so it
  carries whatever the user's program computed — including a non-finite number,
  which `number("1e308") * 10` produces with no diagnostic. **Below gBASIC
  0.1.0-rc7 `decode` refused the `inf`/`nan` that its own `encode` wrote**, so
  such a capture came back `ok: false` and the inspector blamed the file rather
  than the value. Fixed in the language (gBASIC DOGFOOD item 2), not here;
  nothing in Studio changed, and the floor is still rc3 — a capture holding an
  overflowed number is simply unreadable on rc3 through rc6.
- A run lives in `app.exec` — beside `app.dm`, live state the shutdown pipeline
  does not write, because a half-finished child process is not something to
  restore into. The section and the SOURCE are fixed when Run is pressed and kept
  for the whole run: a result is a statement about the text that ran, not about
  what has been typed since.
- The poller redraws the RUN only (`studio_view_qt.render_run`), never the
  whole window: a full redraw rebuilds the browser, and doing that sixteen times
  a second would fight the user for their own file tree. Only the FINAL tick
  does a full redraw, because that is when the status line and the results
  pane change.
- `view_for` RESTORES a document's section state from the workspace
  (`studio_sections.restore_from`) rather than creating one, and folds it back on
  every change. Section ids are minted from a per-document counter that advances
  as sections are re-matched across edits, so a state built from scratch on the
  next launch renumbers everything — and every result recorded under the old ids
  belongs to no section that exists. STU-3 built the anchors for exactly this and
  nothing was calling them.
- The panes read through `studio_ui.view_for`, which CACHES the section outline on
  `app.view` — so `render_run` and `render` return the app, and a caller that
  drops it re-parses the document on every render, at cursor-move rate. Cache
  invalidation is on document id AND content, checked separately: blanking the
  cached source to mark it stale silently fails for an empty document.
- `studio_ui.run_line` / `prefix_text` / `target_text` live in studio_ui, not the
  shell, so the headless suite can assert what a run reports.
- `materialize_text` splices a LIST of insertions in offset order — the boundary
  marker, the before-scope dump, and any branch bindings — and the line map falls
  out of the same pass. A section's `end_offset` stops at its last statement, not
  after the newline, so the final chunk must be newline-closed BEFORE it is
  measured or the target's own last line gets no map segment and its diagnostics
  come back unmapped.
- A viewer sidecar is DECLARATIVE. `studio_viewers` reads JSON and never runs
  anything; `viewers_declarative` greps for that. If the registry ever grew a way
  to execute what a library ships, a viewer file would be arbitrary code with
  Studio's privileges and the core language would have acquired display semantics
  by the back door (§6.2).
- Viewer matching is over the DESCRIPTOR, never a value — Studio holds no values,
  because the child exited. Extraction happens in the child instead:
  `studio_viewers.capture_rules` is compiled into the variable epilogue by
  `studio_session._detail_fn`, which writes gBASIC that calls `has` and
  `reflect.field`. Field names go in through `quote`, not hand-written quotation
  marks, or a name carrying a quote would end the literal early and turn
  declarative metadata into generated code.
- A registered viewer that matches on shape but finds no `detail` renders NOTHING
  and falls back to the structural preview. Every result recorded before the
  viewer existed is in that state; it is normal, not a fault.
- A table opened without a fetch is a SAMPLE, and `studio_table.caption` is where
  it admits that. Do not caption a grid with a total it cannot show.
- Fetch goes through `studio_ui.run_section`, the same function the Run button
  uses, with one extra insertion. Do not add a second run path: an export taken
  by a differently-bound run would be a table of numbers that never coexisted.
- An overlay is a SECTION-SCOPED FULL-TEXT REPLACEMENT (design Q5, decided in
  STU-9), not a textual diff and not an AST patch. That choice is what makes
  conflict a hash comparison (`base_fp` vs the section's fingerprint now) instead
  of a context-matching heuristic — and a heuristic that guesses wrong silently
  misapplies an edit, which §9.3 exists to forbid. The cost: an overlay replaces
  WHOLE sections, so section granularity is conflict granularity.
- `base_fp` is stamped when the overlay is BEGUN and never re-stamped on save.
  Moving it on save would silently resolve a conflict the user was never told
  about. Only `rebase` moves it, deliberately, and reports how many it moved.
- Rebase is NOT a merge and must not be described as one. An overlay is a whole
  section, so accepting it SHADOWS the canonical change; `overlay_diff` is where
  the shadowed text stays visible.
- Promote is refused while ANY edit conflicts. A partial promote writes half an
  experiment into the file and leaves the other half in metadata — a state
  nothing later can describe. Promote marks the document dirty rather than
  writing to disk: it is an edit, and the user saves edits.
- An overlay branch's results are judged against `studio_ui.branch_sections` —
  the projection's outline — not the canonical one. Judging them against
  canonical marks every result stale the moment an overlay exists, which is noise
  dressed as honesty.
- The overlay has its OWN editor in the branch pane. It cannot share the source
  editor: that buffer shows the canonical document, and a window displaying
  non-canonical text as the file is the one thing §2.1 forbids.
- If an overlay changes a section so its id no longer re-matches (renaming the
  function it replaces), the run REFUSES. Running the nearest thing would run
  different code under the id the results are filed against.
- STU-6's `agent_readonly` is GONE, replaced deliberately by three properties
  (`agent_tiered`, `agent_parity`, `agent_one_gate`). Do not re-add a write tool
  outside `act_registry`, and do not let `_perform` reach past `studio_ui`: parity
  with the window is what makes "the agent can do what the user can do"
  structural rather than aspirational.
- Tiers are assigned by REVERSIBILITY, not by how dangerous a name sounds.
  Editing code is `local` (unsaved until Save); deleting is `external` (the §8.3
  non-rewindable set).
- Permission scopes NARROW and never widen. If the innermost scope simply won, a
  project config could grant the agent more authority than the user set globally
  — and that file is one somebody else may have written. An unset scope has NO
  opinion; it does not vote the default.
- A confirmation token hashes the tool name AND its arguments. Confirming
  "delete a.bas" must never authorize "delete b.bas".
- REFUSED acts are audited too. A log of successes is a record of what worked,
  not of what was attempted, and it would make an agent probing at a denied tier
  invisible. Reads are not logged, or they would bury the acts.
- There is NO in-loop confirmation dialog, deliberately: confirmation is granted
  by policy. A dialog is an async surface no test can press — the same reason
  names come from a header field.
- The secret store's key comes from the environment and is NEVER written to disk;
  `secrets_no_key_file` greps for that. Without libcrypto the store REFUSES
  rather than falling back to plaintext.
- `agent_widgets` keeps `studio_teaching.registry()` and `studio_shell_qt.teachable()`
  the same set. A registry entry the shell cannot resolve is a teaching request
  that reports success and draws nothing.
- Git is found by `process.which`, NEVER by running it. **The reason this file
  gave for five phases is FALSE** — `process.run` does raise on a missing
  executable, and that raise is perfectly catchable (measured; see below). What
  stands is the question: "is git installed?" asked by RUNNING it spawns a
  process to learn something a PATH walk answers, and that is wrong however it
  fails. This is why git can be optional at all — and why **Studio requires gBASIC
  0.1.0-rc3**: `which` cannot be probed around on older builds (they lack
  `has_builtin` too; you cannot probe for the prober), so the floor is stated
  rather than worked around.
- Git reads happen on the FULL redraw, never in `render_run`. That is the run
  poller at sixteen ticks a second, and forking `git status` at that rate is a
  worse version of the mistake `render_run` exists to avoid. Detection is cached
  on the app (`gitstate`), keyed on the project path: whether a directory is a
  repository does not change while someone types.
- Outside a repository the git pane is HIDDEN and `git_label` is the EMPTY
  STRING, not "git: none". Mentioning git to someone who does not use it, on
  every click, is what §18 asks Studio not to do.
- `git_not_branches` asserts that `studio_branches` and `studio_overlays` never
  spawn a process. Stated that way on purpose: the first version grepped for the
  word "branch" beside a comma and fired on the overlay's own list of record
  keys. A tripwire that trips on its own vocabulary is one someone deletes.
- The agent has NO tool that reaches a remote. Not a gated one — none. That is a
  stronger statement than gating it, and `git_commit` is `local` because a commit
  stays in this repository and someone who knows git can undo it.
- A Studio branch is NOT a Git branch — not stored, surfaced or created as one
  (design §2.3), and `branches_not_git` greps the source to keep it that way.
  A state-only branch differs from its siblings ONLY by the bindings it injects;
  the source is identical in every branch, which is what makes it cheap enough to
  be served by the replay model with no overlay and no temp file.
- Staleness is SURFACED, never acted on: a branch whose shared ancestry changed
  is flagged and stays selected, and re-anchoring is a separate explicit act.
  Studio never silently attaches stale execution state to changed source (§9.3).
- The agent surface WAS read-only structurally (STU-6). STU-10 ended that on
  purpose, so the claim is now narrower and still enforced: `studio_tools.invoke`
  is the sole dispatch authority — it refuses a name that is not in the registry,
  decides permission BEFORE dispatching, and nothing evaluates model text. The
  read path (`call`) refuses an act outright. `run_studio_agent.sh` greps for all
  of it.
- A tool's callable cannot close over the app (gBASIC functions do not close over
  state), so `app/studio.bas` carries one two-line wrapper per READ tool that reads
  the global and calls the dispatcher — the same adapter rule as a signal
  handler, for the same reason.
- **The gutter marks the parse error** (`studio_ui.error_marks`, the LINES of
  the parse diagnostics), and only a PARSE error: a runtime error is reported
  in the Errors pane at its line, with no margin mark — `qtview_samples`
  checks both, because a sample said otherwise. Qt's `qt.mark` replaces a whole
  category per call, so there is no mark cache to keep in step.
- **ONLY gBASIC is parsed.** A project is not only its `.bas` files — a README,
  a Makefile, a JSON fixture are part of it — but `view_for` used to hand every
  document to `source_outline`, and a markdown file does not parse to nothing,
  it parses to a FAILURE. So opening README.md answered "this file does not
  parse — error 1:1 unexpected token", counted `Errors (1)` and marked line 1 in
  the gutter. `studio_ui.is_gbasic` gates the refresh; an unrefreshed state is
  valid and empty, which is the truth. `run_section` refuses first, by NAME
  (`not-gbasic`), before deriving anything.
- `studio_ui.gbasic_suffixes` is `.gbas` / `.bas` / `.gb` — the extensions
  gBASIC's own syntax definition claims, so "is this gBASIC" has one answer
  and not two that drift. **`.gbas` is gBASIC's own since 2026-12-12**
  (Matthew, for 1.0; gBASIC's `include/source_ext.h`): `.bas` is shared
  with VB, QB64 and FreeBASIC, and is still read for good. What Studio
  MAKES is `.gbas` (`gbasic_ext`, `main_file`): New File's `untitled-N`,
  New Project's `main.gbas`, and the samples (renamed; a home that already
  has its copies keeps them, being copied once). A student edition keeps
  its lesson's extension. Studio's OWN source stays `.bas` until a gBASIC
  whose loader finds `.gbas` libraries is the floor (measured: 0.12.0 runs
  a `.gbas` program and does not find `load util` in `util.gbas`), and so
  do its internal scratch programs. Suffix and case-insensitive: `notes.bas.txt`
  and `dialect.basic` are the two ways a looser check goes wrong, and
  `README.BAS` is still gBASIC.
- **Studio decides every editor's language** (`studio_ui.highlight_language`):
  gBASIC by its own suffix rule, then a small table of KSyntaxHighlighting
  definition NAMES, and a plain editor for anything else. A table because
  gBASIC's Qt takes a definition name and never an extension — by extension
  `*.bas` resolves to FreeBASIC. The GTK editor asked its toolkit to guess;
  the Qt shell first declared EVERY editor gBASIC, highlighting a README as
  code, found while pruning this file. A plain editor takes the theme like any
  other (gBASIC db8c3ad, asked for by Studio); `qtview_edit` reads `palette`
  back and checks a `.txt` and a `.bas` agree in Dark.
- `studio_tools._is_refusal` must list every way `run_section` declines —
  `execute_section` is an agent act over the same function, and an action
  missing from that list is reported to the model as a SUCCESS. The agent would
  be told it ran a README.
- **A file that does not parse SAYS SO, and says where.**
  `studio_sections.refresh` has recorded the parser's diagnostics since STU-3
  (`state.diagnostics`, `{severity, message, start_line, start_column, ...}`)
  and nothing displayed them. A file that does not parse yields no sections, so
  the strip said `section: (none)`, Run answered "the cursor is not inside a
  runnable section" — true, and useless, because the cursor is plainly inside a
  function — and the LINE AND COLUMN of the syntax error, the one actionable
  fact the window held, was thrown away on every keystroke. `studio_ui.parses`
  / `parse_lines` / `diagnostic_line` surface it; `error_body` puts it in the
  Errors pane, and `run_section` returns the distinct action `no-parse` so the
  status line can name the file rather than the cursor.
- `studio_ui.parses(st)` asks `st.valid`; it does NOT infer from the section
  list being empty. On a failed parse `studio_sections._apply` KEEPS the
  last-known-good sections — it must, or a user mid-keystroke would have every
  result renumbered out from under them — so a document can fail to parse and
  still have a full list of sections. That is also why the same broken file
  reaches the user two ways: `no-parse` when it was broken on open (no sections
  ever existed) and `refused` when it was broken by TYPING (the old sections
  survive, so the caret resolves and `can_run` declines). Both now carry the
  same address.
- **Dropping the app `view_for` returns costs more than a re-parse.** The
  documented cost is re-parsing at cursor-move rate; the undocumented one is
  that the NEXT failed parse has no cached state to retain sections from, so
  `view_for` rebuilds from the workspace and comes back with none. That is the
  difference between a typed-in syntax error reaching `refused` (what the window
  does, because the renderer threads the app back) and reaching `no-parse`.
  `tests/drivers/ui.bas`'s `badsyntax` case threads it deliberately for this
  reason.
- **The run state gets a row of its own, under the buttons.** A refusal or a
  materialization failure carries a whole SENTENCE ("that section is ambiguous
  after the last edit; disambiguate it first"), and a row of buttons has a
  width budget — sharing it, the sentence arrived cut off after its first few
  words.
- **A refused or failed run records NO result, so the Errors pane has to be told
  by the session.** Both states return from `studio_ui.run_section` with
  `active` false, so `tick_run` is never polled and `add_result` is never
  reached — correctly, because nothing executed and there is nothing to file
  under the section's history. But that left the message one home, the strip,
  and the pane whose whole job is to say what went wrong answered "(none)" about
  a run Studio had just declined. `output_source` therefore has a fourth kind,
  `fault`, and `studio_ui.fault_text` is the closed set (refused | failed) that
  produces it. The output panes say `(the run did not start)` rather than
  showing an EARLIER run's output beside "refused:", which would read as output
  of the run that was refused.
- The Errors heading is REFRESHED, not fixed: `studio_ui.error_heading` counts
  non-empty lines, so it reads `Errors (1)` rather than `Errors`. The pane is
  the third of three stacked in the console, so on a short window it is the one
  below the fold — and a heading reading
  "Errors" over a pane you cannot see is indistinguishable from one reading
  "Errors" over "(none)". Counted in NON-EMPTY lines because a raw stderr
  capture ends in a newline and a blank trailing line is not an error.
- A horizontal row of buttons has a hard width budget in a side pane. Six
  buttons do not fit; the overlay strip is two rows of three. And a
  button label must not collide with an existing one — shortening "Save overlay"
  to "Save" gave the window two Saves doing different things to the same
  document.
- The browser hides dotfiles (`studio_ui.hidden_entry`). `.git` is not merely
  noise: it is expandable, and `filetree` scans an expanded directory eagerly, so
  one click would walk every loose object in a real repository.
- **LOOK AT THE WINDOW.** Under GTK a whole run of layout defects — labels
  clipped mid-word, panes clipped from the left, invisible text — was found by
  taking a screenshot and reading it, in about a minute, with 163 tests
  passing. Goldens assert TEXT and structure; they cannot see alignment,
  wrapping, clipping, colour, or a control that is off-screen. The Qt dark
  sheet that hid the file tree is the same lesson in the other toolkit.
- The redraw REBUILDS the browser's rows but RECONCILES the notebook by
  document id (`qt.refresh` keeps a page whose name is unchanged). A notebook
  page holds a live editor with unsaved text; rebuilding it would destroy what
  the user is typing. `G.redrawing` exists because our own writes echo back as
  signals.

Libraries resolve through `GBASIC_PATH="lib:$GBASIC_STDLIB"`. **The entry point
lives in `app/` on purpose**: gBASIC searches the importing file's directory
*recursively* as well as `GBASIC_PATH`, so an entry beside `lib/` finds every
library twice and warns about each one.

Dependencies are declared, not assumed — a library that calls into another loads
it. Keep it that way.

## What Studio uses from gBASIC

Studio drove much of the platform work and consumes it rather than
reimplementing it: `source_outline`, `try_decode`, `process.start`/`poll`/`read`/
`stop`, `--line-buffered`, `print to error`, `atomic_replace`, the `persist`,
`filetree` and `llm` libraries, and the `qt` module — the window, built on
requests Studio made by name (§0.27 onward in gBASIC's `qt_gui_design.md`). If something here wants a
capability that is not about Studio, it belongs in gBASIC's stdlib, not here.

**Asks for gBASIC are held in `docs/gbasic_asks.md`** while it is busy
porting to other platforms (2026-11-11): add an ask there rather than sending
it, with what Studio does meanwhile, and check gBASIC's HEAD before sending
any of them.

One coupling to know: gBASIC's `tests/run_pre_registration.sh` is a tripwire on
the set of declarations its interpreter pre-registers, and it names
`lib/studio_session.bas`'s `_hoistable_kind()` as what must change with it. If
that test fails over there, the fix is probably here.

**THE SECTION RULE IS gBASIC'S (2026-12-02).** `studio_sections.refresh`
calls `source_sections(text)` -- one parse -- and adds what is Studio's: ids,
status, the anchor that re-finds a section across edits (`derive(b)` maps
the builtin's sections; `kinds_sig` is its `member_kinds` joined).
`prose_runs` is the builtin's `prose`, with a lesson's `@` markers read by
`studio_lesson.prose_line` on top. Studio's own derivation (`_ancestry`,
`_decl_section`, `_statements_section`, `_prose_breaks`) was REMOVED, not
kept as a fallback -- Matthew, the same day: "We are not worrying about
backward compatibility. gBASIC 1.0 is forthcoming and that's where the
language will hold." So were the `source_comments` probes (`prose_possible`,
`export-old-gbasic`, the suite's skip of `ui_prose`/`ui_export`).
`tests/sections_fixtures/` (Studio's derivation wrote them; the builtin gave
all 14 byte for byte) is the contract the `sections_fixtures` tier holds the
builtin to. `scope_starts` -- where a step break may go -- still walks
`source_outline` with `_scope_nodes`: it asks where top-level NODES start,
which `source_sections` does not answer. Whether a SECTION already starts
there is the builtin's (`starts_section`), so the declaration list
(`_is_decl`) went with the derivation.

**It is TWO lists here, not one.** `_hoistable_kind` says what may be hoisted,
but only a node `studio_sections._is_decl` admits becomes a section of its own
kind; anything else is folded into a `statements` section, which is never
hoisted. So `server` sat in `_hoistable_kind` from PLAT-WEB-5 on and was never
once hoisted, and `window` (gBASIC, 2026-10-17) was missed from both. Both
lists now carry `server`, `window`, `database` and `sql` (G-SQL, 2026-10-30) —
the kind strings `source_outline` reports, measured — and `shape`
(2026-11-26, gBASIC's shapes increment 1). **The lists are keyed on the
OUTLINE'S kind, not the AST's**, which the `shape` request showed: gBASIC's
pre-registration set gained `AST_STMT_SHAPE`, but on 694b9a32 `source_outline`
reported a shape as an unnamed `statement`, so a file with a shape outside
`program` was folded into one statements section and did not run in Studio at
all. Asked upstream; gBASIC 7019f28e names it (`shape`, with its name), and
`sessions_hoist_shape` runs a shape below `end program` WITH A METHOD -- which
the outline reports as a nested `function` and which must stay inside its
shape rather than become a section of its own. Measured red with `shape`
taken out of `_hoistable_kind`: `undefined variable: account`. A new
declaration kind needs BOTH halves: gBASIC's outline naming it, and these two
lists. `sessions_hoist_gsql`
runs a body naming a `database` and three `sql` blocks declared below `end
program`, probed for a G-SQL build and skipped without one. Red without the
change, measured on ONE pinned binary: `undefined variable: mk` with the old
`_hoistable_kind`, a syntax error in the generated program with both lists old.

**THE CHILD RUNS `$GBASIC`, AND FROM `PATH` WITHOUT IT.** Driving a session
driver by hand with only the parent pinned runs the child on the INSTALLED
gBASIC — it made a wrong golden here and a false "red" (`library not found:
gsql`, which was 0.10.0 having no G-SQL) that was nearly reported upstream as
a language defect. And the version string cannot tell them apart: the pinned
`588e888` build ALSO says `gBASIC 0.10.0`. Set `GBASIC` to the same binary for
both, every time, and name the binary by its PATH.

## Licensing

Studio's CODE is **Apache-2.0 throughout** — one licence, no dual-licensed
parts, no CLA. The names (gBASIC, Good BASIC, gBASIC Studio, Byte Beaver)
and the Byte Beaver artwork in `share/art/` are NOT (Matthew, 2026-12-08):
the art is all rights reserved, and `TRADEMARKS.md` says what others may do
with the names and the mascot; NOTICE says both. Every `.bas` file starts with the two-line SPDX header, which is gBASIC's
own convention (all 65 of its stdlib files carry one; its shell scripts do
not, and neither do ours).

- **A new `.bas` file gets the header.** Not a style point: the claim in
  README and NOTICE is that every source file declares its licence, and one
  that does not makes that sentence false.
- It matches the half of gBASIC you build on, and the match is deliberate.
  The house rule below — anything not about Studio belongs in the language's
  stdlib — has already been exercised (`process.which` exists because
  `studio_git`'s hand-rolled PATH walk was its prototype), and a copyleft
  licence here would make that migration a ONE-WAY DOOR: Apache-2.0 code
  cannot be taken into a GPL work and back out again.
- **`share/licenses/` is DATA, not this project's licensing.** Those texts are
  what New Project writes into a project the user creates, each verbatim from
  upstream with its provenance in `share/licenses/README.md`. Nothing Studio
  emits into a user's file — boilerplate, snippets, the schema browser's
  `select`, a generated run program — is covered by Studio's own licence.
- `LICENSE` is byte-identical to gBASIC's copy, deliberately: two spellings of
  the same licence in one estate is a difference somebody eventually has to
  investigate.

## House rules

- **Before writing gBASIC code**, read `~/development/gbasic/docs/ai/START-HERE.md`
  and follow it (`UNLEARN.md` first). gBASIC diverges from QBasic/VB intuition in
  ways that fail silently.
- **When you work around a gBASIC limitation or surprise**, append an entry to
  `~/development/gbasic/DOGFOOD.md` using its template *before continuing*.
  Studio is the main dogfooder; that log is how language defects get found.
- **Evidence standards:** tests-first where feasible; keep goldens byte-exact (a
  behavioural change that moves a golden is a deliberate, listed rebaseline);
  measure, don't assume; report what you could not verify. Never mark anything
  "verified".

- **A local function must not take the name of a function in a library it
  loads.** The local wins and nothing misbehaves, but the interpreter warns at
  load — and several golden tiers capture that output — so one shadowed name
  fails the suite at once. It happened with `tool_call` (when gBASIC's `llm`
  grew one), `read` and `state`; a stdlib that gains a name is a normal event,
  so keep Studio's globals distinct enough to survive it.

### gBASIC CAN catch a raise, and this file said otherwise five times

**`on error goto next` exists, is frame-scoped, and works.** Measured
2026-10-19 against gBASIC 0.10.0, on the two cases the five sentences actually
named:

```
-- process.run on an executable that is not there --
  caught: true  [process.run: could not execute '/definitely/not/here/...':
                 No such file or directory]
-- a library refusal, caught in the calling frame --
  caught: true  [split separator cannot be empty]
-- and the program is still here, which is the whole point --
  alive
```

A raise abandons the statement, records the error, and execution continues at
the next statement in the same list; `if error then` claims it; the setting dies
with the frame, so a function can catch and return a clean fallback without its
caller knowing. `on error stop` restores propagation mid-frame. One pending
error at a time, and an unacknowledged one re-raises at the call site — so
nothing vanishes.

**This is the THIRD inherited "the platform cannot do X" claim in this file
found false by measuring it**, after `GMenuModel` menus and
`Gtk.StyleContext.add_provider_for_display`. The pattern is identical every
time: a limitation recorded once, repeated by later phases as the reason for a
design, and never re-tested. **If a sentence here gives a platform limitation as
its reason, test the limitation before building on it.**

**What changes and what does not.** Every decision that named this stands, and
each for a reason that was always sufficient on its own:

- `process.which` over running git, and `_interpreter_path` over running the
  interpreter — because *"is it installed?"* asked by running it spawns a
  process to learn what a PATH walk answers.
- A SQL run that stops at its failing statement — because a rebuild whose third
  statement fails has no business running the fourth. It is now a CHOICE,
  which is a better thing for it to be.

**What it opens.** `qt.check` RAISES rather than answering, which made it a test
gate; caught, it is a runtime guard too, and `app/studio.bas` uses it as one
— a window that will not validate says why and exits cleanly instead of dumping
a runtime error at a user. Anything that relies on `on error` moves the stated
floor from **0.1.0-rc3 to 0.1.0-rc5**, which is where `on error resume next` was
replaced by it; nothing relies on it yet except that one guard.

**Where it must NOT go: a renderer.** A `qt.read` on a part that is not there
is a bug in the record, and catching it is how a window renders half of itself
and says nothing. The rule this file already states for a wrong node name in
CSS — *fails silently, and that is the whole risk* — is the same rule.

## A former live issue: unqualified library calls in a comparison

`if lib_fn(x) = "..."`, where `lib_fn` is an unqualified call to a `load`ed
library's function with an identifier argument, used to parse and then fail at
run time with `compare modifier not found: x`. Since gBASIC 0.1.0 it is an
error that names the library and spells the qualified form (`lib.fn(x)`), per
gBASIC's `docs/ai/UNLEARN.md` — which is the spelling Studio uses anyway. See
`docs/gbasic_clause_recognition.md` §9 in the gBASIC project.
