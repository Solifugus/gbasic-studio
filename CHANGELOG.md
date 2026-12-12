# Changelog

gBASIC Studio is versioned on its own; each release says which gBASIC it
needs. Studio refuses an older gBASIC at launch, by name.

## 0.1.0 -- unreleased

The first release. Needs **the gBASIC release after 0.12.0** (Studio uses
`process.run`'s `input:` option, which 0.12.0 does not have), built with Qt 6.
The release is cut when that gBASIC is published.

### The editor and the window

- `.gbas` is gBASIC's own extension (gBASIC 1.0). Studio recognises
  `.gbas`, `.bas` and `.gb`, and what it makes is `.gbas`: New File, New
  Project's `main.gbas`, and the samples.

- Settings > Bigger window text, Smaller window text and Reset window text
  size: the rest of the window (panes, menus, buttons, Studio's other
  windows) gets larger or smaller, apart from the code, which keeps its own
  size (Ctrl++ / Ctrl+-). Both start from your desktop's font setting; the
  window's needs the Dark theme (under Follow the desktop, the desktop's
  font setting decides).
- Byte Beaver and the name in the row above the tabs; a welcome page,
  when no tab is open, with the beaver and buttons for New Project…, Add
  Existing Project or Folder… and Open File…; and Help > About gBASIC
  Studio, saying which Studio and which gBASIC.
- Dark has Byte Beaver's colours: the navy, teal and amber of the gBASIC
  mascot art on the site and the books' covers, with cream text, and an
  editor theme of its own to match (keywords amber, built-ins teal,
  strings cream-gold, numbers copper), so the code no longer sits in a
  grey box inside the window.
- Workspaces are the one unit you work in. New Project… (in the Workspace
  menu) makes the project folder and, usually, a workspace of its own named
  after it -- or adds it to the workspace you are in. It starts in
  `~/projects`, or wherever Settings > Default Project Folder… says.
- The Assistant can show you code: a file opened at the lines it is talking
  about, highlighted (Clear Marks takes it off), and `file:line` in its
  replies is a link that does the same.
- While the Assistant works, its tab shows a moving busy bar and a clock:
  how long it has been working, and how long since it last said anything.
- Settings > Connected AI Sessions… lists the AI sessions connected to the
  window -- the workspace each works in and the program it is -- and
  disconnects the one you choose.
- An AI session connected through the bridge can start a project in its own
  workspace, or add a folder to it. Studio asks you first, in a small
  window: Allow, Don't Allow, or Always Allow (which turns on Settings >
  Let AI Change the Workspace, so you are not asked again). It can change
  nothing else. The Assistant tab's own Claude Code or Codex always has
  Studio's tools; Settings > Let AI Sessions Connect is about other AI
  sessions, such as Claude Code in a terminal.
- Workflows, a first slice: Workflow > New Workflow… starts an
  Application Development workflow -- Discovery, a Scarecrow (a rough
  working prototype), Evaluation. Continue hands each phase to the
  Assistant, which keeps the workflow's records through Studio's tools and
  asks for each gate; you approve or send it back, with a reason, in the
  Workflow tab. The tab's top line always says what to do next, and lights
  the button it means; the phases are listed with what each is for; and
  when the Assistant asks for your decision, the tab comes forward.
- A workflow's last gate says Approve and Finish; a finished workflow
  says what came out of it and offers Start the Next Round, which starts
  a new one from what it built and its backlog. Evaluation needs
  feedback from someone who tried the scarecrow before it can be
  approved.
- Claude Code's own commands work from the Assistant tab: `/compact`,
  `/clear`, `/context`, `/usage`, `/model sonnet`, and your own commands
  are sent exactly as typed. A model chosen with `/model` stays chosen for
  that workspace's conversation. Signed out of Claude Code or Codex, the
  Assistant says how to sign in again, and a Sign In… button opens a
  terminal running that program's sign-in.
- A time limit for each Assistant request (Assistant > Time Limit for a
  Run…, 30 minutes unless you change it, per workspace): a request still
  running at the limit is stopped, and the conversation shows the steps it
  took, which were interrupted, and what it had said. The clock shows the
  limit beside the time worked.
- Assistant > Show What Was Sent… shows exactly what Studio sent with each
  message: to which program, how large, what was cut to fit, Studio's own
  instructions that went with it, and what Studio cannot see.
- AI access, per workspace (Assistant > AI Access): Read only, Edit
  files, Edit and run (the default), or Also the network. Studio sets
  Claude Code's and Codex's own permissions from it for every run it
  starts, in every folder of the workspace and nowhere else, and says what
  each level cannot hold a program to (Claude Code's commands can still
  reach the network below Also the network; Codex reads files with
  commands, so it runs them under Edit files, inside its sandbox). A
  workflow phase holds the access lower -- Discovery and Evaluation are
  read only -- and the Workflow tab says when a phase needs more than the
  workspace allows. Lowering the access while the Assistant works stops
  that run.
- Workspace > Add Existing Project or Folder… (Ctrl+Shift+O) and Remove
  Folder from Workspace; File > Open File… (Ctrl+O). A file or folder named
  in the Assistant's transcript opens when its link is pressed.
- A Qt window on gBASIC's own GUI module: a file tree, tabbed editors with
  gBASIC highlighting and line numbers, a console, and dockable panes for
  results, tables, branches, git and the assistant -- arranged as you leave
  them, and remembered.
- Projects: New Project (with a licence, a README, git, all optional), Open
  Folder… (a folder chooser), Open Samples. A project file (`.gstudio.json`) only when you ask.
- Unsaved work survives closing the window. A file changed on disk is
  reloaded, or flagged when you have edits of your own.
- Typing in a large file costs the edit, not a read of the whole text:
  Studio follows each editor's own record of what changed.
- Themes: follow the desktop, or Studio's dark; a print theme for book
  figures. Editor text size, and a one-press toggle for invisible characters.
- Line endings and paths are kept as they are on disk, on Linux and Windows.

- Find and Replace with Notepad++'s options: Normal, Extended and Regular
  expression modes, whole word, match case, wrap, backward, in selection;
  one Up and one Down button running Next, All, Count or Mark over the
  current file, every open file or a folder (with filters), Replace as one
  box (every replace one Ctrl+Z). Results in a Search results pane; Ctrl+F,
  Ctrl+H, Ctrl+Shift+F, F3, Shift+F3. Search mode and Do are radio buttons,
  the captions right-aligned against their boxes.

- A data view for large delimited files (File ▸ Open Data File…, or Open
  as Data): read a window at a time, its rows that will not parse listed
  (field counts, quotes, encoding, stray carriage returns), the column under
  the cursor named, Find over the whole file, and lines fixed in place and
  saved through a stream. A file over 20 MB opened the ordinary way asks
  first, and opens in the data view unless you say otherwise. A cell clicked
  or arrowed to in the grid names its column and puts the raw line's cursor
  on that field.
- Fixed-width files in the data view: the layout guessed from samples across
  the file (record types by a leading code, each type's fields and gaps,
  padded or with trailing spaces stripped, characters or bytes), a ruler
  over the selected line, the field under the cursor named, lines checked
  for an unknown type, the wrong length, a tab or anything in a gap, and the
  layout corrected at the cursor -- Split, Merge with next, Rename -- and
  saved by name to read the next file like it. Show one record type, and
  the grid holds only its lines under its own field names, however large
  the file. Import Spec… reads a vendor's field table, copied as CSV or
  tab-separated text, as the layout.
- XML files in the data view, however large: the raw lines a window at a
  time, the element under the cursor named in the status line
  (`/orders/order[1834201]/item[2]/sku[1]`, or `@id` in an attribute),
  and every place the file stops being well-formed listed, not only the
  first -- a mismatched or stray end tag, a stray `<` or `&`, malformed
  attributes, a second root, something left open at the end, bytes that
  are not UTF-8. Show "Each <order> a row" and every record of a
  repeating element is a grid row -- its attributes and children the
  columns, the flag column naming a record's first fault -- and a cell
  clicked shows the line holding that child.

### Running code

- A Run menu: Run Section (Ctrl+Enter), Run Section and Go to the Next
  (Ctrl+Shift+Enter), Run All, Stop (Esc; a second Esc forces it), Force
  Stop, Live, Restart Session.
- Sections: run the one the cursor is in; Studio replays what it depends on,
  and keeps each section's results and history, marked stale after an edit.
- Results, tables and documentation prose shown under their sections in the
  editor, each labelled Output, Error or Table, and barred and tinted to
  match (output in the theme's accent, errors in red).
- Step breaks: a click in the margin splits a section at that statement
  (`'' ---` in the file, undoable).
- Tables offered from what a run leaves behind: a sample at once, or every row
  on request, read from disk in windows so large tables stay small in memory.
  Rows are shown in the order the program made them.
- A table under its section: numbers right-aligned and rows numbered; its
  corner turns it tall (each field a row) and back, its title opens the full
  grid, and its height is yours to drag.
- Live mode, per document: each section runs alone in a session kept between
  runs (`gbasic --kernel`), with the strip saying which sections changed since
  the session ran them and which above it never ran; Stop keeps the session,
  Restart Session clears it.
- Branches (alternative values) and overlays (alternative code for a section),
  without editing the file.
- `.sql` documents against SQLite, PostgreSQL and ODBC, with Run All, a schema
  browser, statement builders (whose text Ctrl+Z takes back out), and
  credentials kept out of every file.
- gBASIC's G-SQL `database` and `sql` blocks, and shapes, in `.bas` sections.
- G-SQL as a database a project names (`"driver": "gsql"`): `.sql` notebooks
  run against it, and the schema browser reads its tables, columns and keys.
- The schema browser shows each column's default.

### Teaching and publishing

- Lessons in a gBASIC file: exercises, solutions, starters and checks marked in
  comments; Check Lesson; Export Student Edition.
- Export as Markdown, and Export as Measured Program for the gBASIC books.
- `shoot`: book figures from a script, deterministic to the byte.

### Assistant and automation

- A read-only assistant ("Where was I?") over a permission-gated tool surface.
- `mcp`: Studio as an MCP server, in a visible window when given a home.

### Installing

- A figure's fresh home in /tmp (`./studio shoot`, a fresh `./studio mcp`)
  is no longer left behind when an MCP client kills the server: the
  next figure launch removes it.
- `install.sh` (PREFIX, DESTDIR, `--uninstall`), a desktop entry and icons;
  `gbasic-studio --version`; the launcher written in gBASIC for Linux and
  Windows alike.
