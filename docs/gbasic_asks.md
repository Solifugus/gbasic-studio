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
   question shown is the call itself. **Built and used** (installed build,
   2026-11-30): `gsql` is Studio's fourth driver; the schema browser asks
   `db.tables()`, `db.columns({ table })` and `db.primary_keys({ table })`.
   Defaults are shown; foreign keys and indexes are not yet (no driver shows
   them).
3. **SQL highlighted inside `sql ... end sql`.** (The block keywords landed in
   d8a6d840 and reach Studio's editor unchanged -- seen in a capture.)
4. **`gbasic --kernel`** -- **built and used** (installed build, 2026-11-30):
   Studio's live mode, `lib/studio_kernel.bas`. In three usable increments: run with output framing
   and document lines; interrupt and the event loop between chunks; `vars`
   and restart (a fresh process). Declarations replace; re-declaring a running
   server restarts it.

## Built in gBASIC 2026-11-30 (6328f0f6, installed) -- tables and blocks

All in use by Studio since the user installed that build: `tone:` (158f6a7),
and a table block's column `align:`, row labels (`row_names`, `row_align`),
the corner, the title-bar press and `resizable` (the table-block commit).
The ASKING table block is built and NOT used, for the reason below.

## Queued -- the one table ask left

- **The block id in an asking table block's `ask`.** The callback is told
  (row, column) and nothing else, and a function value cannot close over
  which block it serves, so with two tables open in the editor Studio cannot
  tell which one asks. *Meanwhile:* the editor's table holds the run's sample
  (about 50 rows), and its title pops it out to the grid window, which reads
  an export a window at a time. With the id, the editor's table can fetch as
  it scrolls, which is the last part of the user's table design.

## Queued -- the provider's reason in an llm failure (2026-12-07)

- **`llm` raises "request failed (HTTP 400)" and drops the body**, which
  held the provider's own reason ("Your credit balance is too low"). Asked:
  the status and the provider's message in the error (`error.details`).
  *Meanwhile:* Studio catches the raise in "Where was I?" and names the
  likeliest cause of a 400/401 itself (`studio_ui.provider_failure`).
  DOGFOOD 2026-12-07.

## Queued -- a markdown part that keeps its view when written (2026-12-07)

- **`ui.write` to a `markdown` part puts the view back at the top**, and a
  long document's scroll range moves by itself for a while after the write
  (Qt lays it out a piece at a time, estimating the rest), so "scroll to
  the end" straight after a write stops short. `ui.append` keeps the view,
  for a `memo` or `source` only. Asked: a write that keeps the view as
  `append` does (one at the end follows the end), or `append` for a
  markdown part. *Meanwhile:* Studio's Assistant transcript keeps a
  follow-the-end decision itself and re-applies it on every poller tick
  (`studio_view_qt.follow_assistant`). DOGFOOD 2026-12-07.
- **Landed as gBASIC 2eccd6c0, tried 2026-12-08 and NOT adopted.** In a
  standalone window it holds: an append from the top follows to the end at
  once (max 1129 read at once and 0.3 s later). In Studio's window it does
  not: with the follow decision replaced by "append when the text only
  grew, write otherwise, then put the view at the end if it was there",
  `qtview_assistant` read a view put at the end at 73 as 193 of a larger
  range on the next change, and its "a long conversation, the reader at
  the end" went false (349 of 1706). The range still grows after an append
  there; what differs from the standalone case (a tab not in front, the
  window's width, the earlier writes) was not narrowed down. Studio keeps
  `follow_assistant`. Passed to the gBASIC session, which reads it as the
  range set once at the append while the viewport is not yet its final
  size (a tab not shown, a width still changing), and plans "following
  the end" as a state the part keeps until someone scrolls away (markdown,
  memo and source). Adopt when that lands; `qtview_assistant`'s transcript
  section is the check.

## Proposed 2026-12-01 -- fixed-width records (Matthew: "build it in Studio and send gbasic the proposal")

- **Ruled (as reported by gbasic-71, 2026-12-01): option (b)**, a stdlib
  `fixedwidth` library, AFTER 1.0, and not a records mode in ari (ari reads
  print-image reports; here position is the meaning). Shaped like `csv`:
  `fixedwidth.records(f, layout)`, `fixedwidth.columns(...)`, values text
  until a shape converts them, a layout a plain value, inference answering a
  proposal plus questions where a boundary was guessed. Studio's rules kept.
  First a tier holding theirs to `studio_fixed` on shared fixtures, as for
  `source_sections`; Studio keeps its copy until then. They are measuring
  the PCRE2 block timing sooner.

- **A record mode for `ari_discover`, or a small stdlib library**, from
  Studio's `lib/studio_fixed.bas` (a column profile: record types by a
  leading code, fields by alignment, gaps that must stay blank, padded or
  stripped, characters or bytes, corrections at a column, one regular
  expression per good line). Measured and argued in
  `docs/gbasic_proposal_fixed_records.md`, sent to gbasic-71.
  *Meanwhile:* Studio uses its own copy, and moves to the stdlib's only
  after a tier shows the two agree.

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

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-01 -- which tabbed dock is in front

gBASIC 2b826a49: `ui.dock(...).front`. `qtview_find` asserts Find All puts
Search results in front of the console and a run the console in front of
it.

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-06 -- hovering in an editor

gBASIC 8b618550: `on <part>.hover`, `ui.tip`, `ui.hover`. Resting the
pointer on a variable shows its value from the last run of the section it
is in (`studio_ui.hover_text`: the Section pane's line and rows, and the
run's standing when not current). Attached with the block handler, only
under the `notebook` group. `qtview_inline` hovers a table variable, a
function's name and a failed run's variable. Whether the Section pane is
still needed is Matthew's to judge (docs/ROADMAP.md, "The right pane").

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-06 -- an action on a block's header

gBASIC 9ca13063: `actions: [{ id, label }]` on a `ui.blocks` item. A table
under its section carries an **Open Table** button; its title no longer
ends "-- Open Table" (the title bar still opens it). `qtview_opentable`
presses the button; `qtview_inline` still presses the title.

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-01 -- a window shortcut over an editor's own key

gBASIC 28d47cdb: a window's item shortcut wins over a focused editor's own
use of the key. Shift+Enter is Run Section and Go to the Next now
(Ctrl+Shift+Enter kept); in the boxes for writing -- the Assistant's
composer, a workflow's reason, the overlay editor -- Studio types the line
break itself (`studio_ui.line_break_parts`, `qt_line_break`). `qtview_live`
presses it in the editor, `qtview_assistant` in the composer.

### Seen 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-07 -- a radio's ring in a theme

gBASIC 205a7dd7 draws a radio's ring from every theme record. New Project's
"Open in" checked in a Dark capture: both rings visible, the chosen one
filled. Studio changed nothing.

### Adopted 2026-12-02 (installed 0.12.0+036fb19b), asked 2026-12-01 -- a table's current cell (queued)

- **`ui.current(win, table)` -> `{ row, column }`**, and an event when it
  moves, for the data view's "which column is my cursor on". `ui.selected`
  answers the row only, and an ASKING table takes no `chosen` at all
  (refused at open), so Studio reads the selection each tick. *Meanwhile:*
  the column is named from the caret in the selected row's raw line.
- **Built** in gBASIC 0ebbce30 (unpushed until its gated push):
  `ui.current(win, table)` -> `{ row, column }`, `ui.select(win, table, row,
  column)`, and `chosen` on a cell move -- on an ASKING table too, which had
  no `chosen` before. Studio adopts it once installed and Matthew says so:
  `chosen` replaces the per-tick read, the column named with `ui.heading`.

### Adopted 2026-12-02 (installed 0.12.0+036fb19b), asked 2026-12-01 -- editor change events that carry the edit

- **What changed, not just that it did**: on a `source`/`memo` `changed`, the
  edit's range and text (`{ line, column, line2, column2, removed, inserted }`,
  positions before the edit; a list of them between deliveries). Measured:
  one whole-text read is 0.14 s at 50 MB, and Studio does one per change.
  Matthew's working files reach 193 MB. *Meanwhile:* Studio reads the whole
  text once per `changed` (no longer every tick), with a safety-net read
  every ~5 s.
- **Built** in gBASIC cbf06535 (unpushed until its gated push): `edits:
  true` on a source/memo, `ui.edits(win, part)` -> `{ edits, lost }`, each
  `{ line, column, line2, column2, removed, inserted }` in codepoints, before
  that edit; `lost` past 10,000 edits or 16 MB. A lighter form without the
  copy was ruled out by gBASIC, rightly: Qt counts UTF-16 units, so without
  the removed text the positions are wrong for text outside the BMP.
  Measured by gBASIC: a key 0.41 ms at 193 MB (0.03 without); memory 2.0 GB
  against 1.25 GB there, 697 MB against 355 MB at 50 MB -- the copy doubles
  the buffer. **Matthew chose (2026-12-01): every editor**, since code files
  are small and a large file now goes to the data view by default. Studio
  adopts it once the push is installed: an editor's `changed` applies
  `ui.edits` to the model, and reads the whole text only on `lost`.

### Adopted 2026-12-02 (installed 0.12.0+036fb19b), asked 2026-12-01 -- a box inside a `cells` cell (a defect, then an ask)

- **A container in a `cells` row is accepted and silently not drawn**
  (measured on 6328f0f6 with `ui.capture`: labels, checks and buttons inside
  a `row` box, or a `column` holding one, vanish, and the field after them
  slides into column 0). Asked: draw it, so a `stretch` can right-justify a
  label against its box and centre Up / Down under the inputs -- Matthew's
  Find window polish -- or at least refuse it by name. *Meanwhile:* the Find
  window keeps its left-aligned grid, which `ui.capture` shows drawn.
- **Fixed** in gBASIC 02225d7d (unpushed until its daily push): a `row` or
  `column` in a cells row takes the next column, on Qt and the terminal. A
  part's x/y are now measured from the window corner on every backend (Studio
  reads none). `ui.at` answers for a NAMED box, not for a part inside it.
  Studio's change, once it is installed (Matthew: "go ahead when it lands"):
  right-justified captions, Up/Down centred, radios -- checked by a capture.

### Adopted 2026-12-02 (installed 0.12.0+036fb19b), asked 2026-12-01 -- a radio group (a `choice` drawn as radios)

- **Exclusive radio buttons**: a `choice` drawn as a row of radios, with the
  same list (`ui.options`), the same value (the item's text), the same
  `changed` event and the same form binding. For the Find window's Search
  mode and operation (Matthew's redesign). *Meanwhile:* both are ordinary
  drop-downs, switched to radios when the part lands -- one option in
  `studio_shell_qt.find_window`.
- **Built** in gBASIC db1a7e00 (2026-12-01, unpushed until its next gated
  push): `radios: true` / `"across"` / `"down"` on a `choice`. The value
  stays the item's text; readback `ui.read(win, part, "checked")` (the
  checked item; one line means exactly one) and `"direction"`. Studio
  switches when it is pushed, installed and Matthew says so: `radios: true`
  on `mode`, `"down"` or `true` on `op`, and `qtview_find` reads `checked`.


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
