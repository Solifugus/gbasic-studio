# Asks for gBASIC

Studio's requests of the language, with what Studio does meanwhile, so none of
them blocks anything. **Before acting on one, check gBASIC's HEAD:** a request
list is a snapshot and can be stale before it is read (CLAUDE.md, §0.33's
lesson). When one lands, Matthew passes on its commit and final spelling;
until then Studio keeps its workaround. Remove an entry when Studio has moved
onto it, and say what changed.

Last reconciled with the gBASIC session's reply of 2026-11-28 (gBASIC HEAD
`94340ec8`).

## Coming -- approved, not ready yet

Keep the workaround until Matthew says the piece is ready.

- **Line continuation after a binary operator.** A line ending in `+`, `and`
  and the like will continue onto the next. *Workaround to remove:*
  `studio_lesson.prelude` builds its text as an array and a `join`.
- **`process.exec`** (POSIX `execve`; on Windows run, wait, and leave with the
  child's status) and/or `group: "same"` on `process.start`. Measured: a child
  `process.start` makes sits in a process group of its own, so a terminal's
  Ctrl+C ended the launcher and orphaned the window. *Workaround to remove:*
  `./studio` evals the plan `app/launch.bas --plan-sh` prints and lets the
  shell exec it; the launcher can then be gBASIC alone.
- **A neutral window-chrome theme**: background, text, button and accent
  colours in one record each backend applies its own way (Qt through its
  palette). *Workaround to revisit:* Studio's toolbar SVGs and the light
  palette under a dark rendering, for what a stylesheet could not reach.
- **A header-less `markdown` block** (an option on `ui.blocks`; spelling to
  come). The collapse bar shows over open documentation prose too. *Meanwhile:*
  nothing; it is cosmetic (CLAUDE.md, "Documentation comments as prose").

## Agreed 2026-11-29 -- a live session and a G-SQL catalog

Asked in `docs/gbasic_asks_live_session.md`; gBASIC's answer, agreed by
Matthew, is `docs/reply_to_studio_live_session.md`. Nothing built yet. Their
order:

1. Two gaps at the prompt that a kernel would meet: a re-entered `shape` is
   refused, and an `sql` block cannot see a `database` declared in an earlier
   chunk.
2. **The G-SQL catalog**, in ODBC's spelling (`db.tables()`,
   `db.columns({ table })`, `db.primary_keys`, `db.foreign_keys`, unique keys
   and indexes), so Studio's schema browser can share its ODBC code; the
   question shown is the call itself.
3. **SQL highlighted inside `sql ... end sql`.** (The block keywords landed in
   d8a6d840 and reach Studio's editor unchanged -- seen in a capture.)
4. **`gbasic --kernel`**, in three usable increments: run with output framing
   and document lines; interrupt and the event loop between chunks; `vars`
   and restart (a fresh process). Declarations replace; re-declaring a running
   server restarts it.

## Built in gBASIC 2026-11-30, unpushed -- tables and blocks

Waiting on gBASIC's next push and Matthew's word before Studio moves.

- `tone:` on a block: "output" | "error" | "note" | "plain"; a 3 px bar in the
  theme's accent (output), a new optional theme field `error`, or the text
  half-way to the base (note), over a tinted background; read back. Re-send
  the blocks after a theme change.
- A table block's column `align:` ("left" | "right" | "center").
- A block's TITLE-bar press (action "title"); `resizable: true` (a grip;
  action "resize"; the current max_height read back).
- An ASKING table block: content `{ columns, count, ask }`, cells asked
  (row, column) from 0, only what is shown.
- The CORNER: Matthew chose (a), 2026-11-30 -- row numbers shown with Qt's own
  corner button (action "corner"), plus Studio's ask that the row header take
  LABELS, so the tall view puts the field names down the left.

## Asked 2026-11-26, queued -- tables under a section

From the user's table design (memory `table-display-design`). These are for
the `ui.blocks` item of kind `table` (the result table UNDER A SECTION), not
the `table` part, which has `table to ask` and `align:` already and which the
grid window uses (clarified to gBASIC 2026-11-29). Studio did its
own half: the export is read in windows (`studio_table.from_export_file`,
`read_at`), and the grid has no sort.

- **An asking table block**: content as a row count and a cell source, so the
  editor's table never needs all its rows (the grid window's `table to ask`
  does this already).
- **`align:` per column in a table block**, so numbers sit right as they do in
  the grid window.
- **Two events on a table block**: the top-left CORNER, for the wide/tall
  toggle Studio does by transposing; and the TITLE bar, to pop the table out
  into the grid window.
- **A user-resizable block**: six rows by default, dragged taller, the height
  reported so Studio can keep it per table.

## Landed upstream 2026-11-28/29 -- waiting for Matthew's word before Studio moves

Seen on gBASIC HEAD 29272d32, NOT yet adopted (the rule: Matthew says a piece
is ready first): `process.exec` (b25d5622 and before), `normal_path` /
`is_absolute_path` / `same_path` / `user_data_dir` (b7dd246e), `GBASIC_PATH`
split at `;` on Windows (ddd6e346), and `ui.blocks`' `header: false`
(ace47a0d), and line continuation after a binary operator (its new
diagnostic -- "line 5 ends in '+', which continues the statement, but the
file ended" -- moved Studio's `sections_invalid` golden). The chrome theme was
not seen yet.

## Proposed -- not yet confirmed by Matthew

- **Path builtins**: `path_is_absolute`, `normal_path`, `same_path`
  (case-blind on Windows), and the per-user data directory. *Meanwhile:*
  `lib/studio_paths.bas` and `studio_launch.default_home` answer these for
  Studio alone (docs/windows_readiness.md).
- **`GBASIC_PATH` split at `;` on Windows.** It is split at `:`, so an absolute
  Windows entry (`C:\...`) comes apart at its drive letter. *Meanwhile:* the
  Windows launcher passes only the relative `lib`.

## Built upstream, not yet used by Studio

Not asks -- Studio's own follow-ups.

- **Content blocks in MCP results** (`mcp.content` / `mcp.text` /
  `mcp.image`, gBASIC 15dcdba5). `lib/studio_mcp.bas` could move onto
  `mcp.handle`; it records sessions and enforces the permission policy, so it
  is a refactor with nothing new to see.
- **A raise: the `error` statement** (`error "text"` or `error { message, ... }`,
  catchable by `on error goto next`, extra fields in `error.details`; gBASIC
  docs/ai/ERRORS.md §3). Nothing in Studio needs one today.

## Done -- removed from the asks

- **Standard input for `process.run`**, spelled `input:` (gBASIC f2d1d92b;
  `stdin:` in `process.start` is a mode). Studio's measured and lesson runs
  pass `input: ""`; the measured export refuses an input-reading program at
  once instead of after a 10 s timeout. Not on Windows yet (refused there).

- **A `choice` in a form shows its label** (gBASIC fixed the parent's
  placement for `choice` as for `field`). Seen on 94340ec8: New Project's
  Licence drop-down is labelled.
- **`assert` -- declined by Matthew.** `error` already raises, and stopping at
  the first false claim works against "robust by default". Studio's lesson
  checks, which report every check and keep going, are the pattern he cited.
