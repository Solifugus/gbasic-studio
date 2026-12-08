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

- **A neutral window-chrome theme**: background, text, button and accent
  colours in one record each backend applies its own way (Qt through its
  palette). *Workaround to revisit:* Studio's toolbar SVGs and the light
  palette under a dark rendering, for what a stylesheet could not reach.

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

## Landed upstream 2026-11-28/29 -- in the installed build (0.12.0+638f4fcc)

Matthew installed it on 2026-12-08 as near 1.0. Adopted that day:
`process.exec` and line continuation (see Done). Still open:
- `normal_path` / `is_absolute_path` / `same_path` / `user_data_dir`
  (b7dd246e) and `GBASIC_PATH` split at `;` on Windows (ddd6e346): for the
  Windows work, where `lib/studio_paths.bas` and the relative `lib` stand in.
  Not moved without a Windows run to check them.
- The chrome theme was not seen yet.

## Proposed -- not yet confirmed by Matthew

- **Path builtins**: `path_is_absolute`, `normal_path`, `same_path`
  (case-blind on Windows), and the per-user data directory. *Meanwhile:*
  `lib/studio_paths.bas` and `studio_launch.default_home` answer these for
  Studio alone (docs/windows_readiness.md).
- **`GBASIC_PATH` split at `;` on Windows.** It is split at `:`, so an absolute
  Windows entry (`C:\...`) comes apart at its drive letter. *Meanwhile:* the
  Windows launcher passes only the relative `lib`.

- **An application text size (2026-12-08, Matthew: "the other fonts in the
  application seem a bit small").** Studio wants Settings > Bigger window
  text: everything but the code larger, as a multiple of the desktop's size.
  Measured in a small Qt 6 program (a main window, menu bar, menu, submenu,
  a popup menu, a label, and a part with its own font like an editor):
  - a WINDOW's `font_size` (`setFont`) reaches its parts only with NO
    application stylesheet; under one -- which every gBASIC theme is -- it
    stops at the window, and Studio's tier read 100% on the status line,
    tree and labels after "130%". Menus never follow it (popups are windows).
  - `QApplication::setFont` alone, under a sheet: windows and menus follow,
    the parts inside a window do not.
  - `QApplication::setFont` and then the sheet SET AGAIN: everything follows
    (bar, menus, submenus, popups, labels: 9 -> 14), and a part with a font
    of its own (an editor) keeps it (11).
  *Asked:* a `font_size` in the theme record (points; absent = the
  platform's), applied that way and read back with `ui.theme()`; or a
  `ui.font_size(n)` that does the same. *Meanwhile:* nothing -- the Studio
  half is on the local branch `window-text-size` (model, menu items, the
  renderer, a tier), parked rather than shipped as a control that does
  nothing.
- **A markdown block is drawn taller than its text (2026-12-08).** Seen in
  Studio's prose: a header-less paragraph block leaves space below its last
  line. To measure and send with the menu ask.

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

### Adopted 2026-12-08 -- a header-less markdown block for prose

gBASIC ace47a0d, `header: false`. Matthew chose the cleaner look over
folding: documentation prose has no bar, and a paragraph no longer
collapses (a header-less block cannot). Seen in a capture: a markdown
block is drawn taller than its text (the same before the change); told to
the gBASIC session.

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc) -- `process.exec`, and line continuation

`process.exec` (b25d5622): `./studio` execs `app/launch.bas --exec`, which
becomes Studio; the shell no longer evaluates the printed plan (a figure's
plan still runs through `bash -c`, for its cleanup trap). SIGINT to the
job's group measured: Studio ends with 130, nothing orphaned. Line
continuation: landed; `studio_lesson.prelude` keeps its array of lines and
`join`, which reads as well as a nine-line expression would.

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-12-07 -- the provider's reason in an llm failure

gBASIC fc379afd: the raise carries what the provider said ("Your credit
balance is too low"). `studio_ui.provider_failure` no longer guesses a
cause; it says where the key came from and the way around it.

### Adopted 2026-12-08 (installed 0.12.0+638f4fcc), asked 2026-11-26 -- the block id in an asking table block's `ask`

gBASIC 26d0ee26. A table under its section whose rows were fetched (Fetch
all rows, in the grid window) is an ASKING table over the export, wide and
tall (`studio_ui.table_block_asking`; the window's `qt_block_cell`,
`_tall`, `qt_block_row_name`, `qt_block_row_align`, each told the block).
The sample stays a held table. `qtview_tables` checks Qt asked, in both
views, and the last row read back. The last piece of the table design.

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
