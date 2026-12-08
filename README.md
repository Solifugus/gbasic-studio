# gBASIC Studio

An IDE for [gBASIC](https://gbasic.tedderland.com), written in gBASIC.

Studio treats a program as a notebook without turning it into one. A `.bas`
file stays an ordinary program you can run with `gbasic`, but Studio splits
it into **sections** -- each function, and each run of statements between
them -- and runs the section your cursor is in. Its output, its errors and the
tables it built appear under it, in the editor. Edit the section and the result
says it is out of date.

## What you need

- **gBASIC built with Qt 6** -- the window is gBASIC's own GUI module. Studio
  0.1.0 needs the gBASIC release after 0.12.0 (until that is published, a
  gBASIC built from source after 2026-11-28). `gbasic-studio --version`
  says which gBASIC it found, and Studio refuses one that is too old, by name.
- **Linux.** Windows is a preview: it starts from `studio.cmd`, and parts of
  it are still being measured there.

## Install

```sh
./install.sh                      # into /usr/local
PREFIX=~/.local ./install.sh      # for you only
./install.sh --uninstall          # take it out again
gbasic-studio                     # open the window
```

Or run it from this checkout without installing: `./studio`. With gBASIC
checked out beside it (`../gbasic`), Studio uses that one; otherwise the
`gbasic` on your PATH. `GBASIC=/path/to/gbasic` chooses another.

Studio keeps its own settings and session in `~/.gbasic-studio`. It never
writes into a project of yours unless you ask it to.

## First steps

1. **Project ▸ Open Samples.** Eight short programs, each starting with a
   *Try this* list: sections, tables, errors, records, branches, overlays, a
   `.sql` notebook, and a teaching lesson. They are your own copy -- break them.
2. **Put the cursor in a section and press Run Section** (Ctrl+Enter;
   Ctrl+Shift+Enter runs it and moves to the next). Studio replays what
   is above it, then runs it: the console shows what each part printed, the
   Errors pane points at your own line, and the result appears under the
   section.
3. **Project ▸ New Project** for your own work, or **Project ▸ Open Folder…**
   to choose a folder you already have.

## What it does

- **Sections and replay.** Run any section; Studio runs what it depends on
  first, so a result always comes from the code as written. Each section keeps
  the history of its runs, and knows when one is stale.
- **Live, when you want speed.** Tick **Live** on the run strip and each
  section runs alone, in a session that keeps its variables between runs --
  for slow setup, or a database a replay would build twice. The strip says
  which sections changed since the session ran them, and **Restart Session**
  starts clean.
- **Steps where you want them.** Click in the margin beside a statement to
  split a section there (Studio writes `'' ---`, a comment plain gBASIC
  ignores); click it again, or Ctrl+Z, to take it out. Run each step on its
  own and see its output under it.
- **Results where the code is.** Printed output and tables show under the
  section that made them; documentation comments (`''`) read as formatted
  prose (Settings ▸ Show documentation comments as prose).
- **Tables.** A run that leaves a list of records offers it as a table: a
  sample at once, or every row on request, read from disk a window at a time
  so a million rows do not fill memory. Under a section, a table's corner
  turns it tall (each field a row, the records across) and its title opens
  the full grid.
- **Large data files.** File ▸ Open Data File… shows a delimited or
  fixed-width file of hundreds of megabytes as a grid read a window at a
  time, lists the rows that will not parse, names the column under your
  cursor, finds across the whole file, and saves a fixed line without
  loading the rest. A fixed-width file's layout is guessed from the file --
  record types, fields, padded or stripped -- shown as a ruler over the
  line, corrected at the cursor (split, merge, rename) and saved by name
  for the next file like it.
- **SQL.** A `.sql` file is a notebook of statements against SQLite,
  PostgreSQL, G-SQL or any ODBC database named in the project, with a schema browser
  and statement builders that write the SQL into your file. gBASIC's own
  G-SQL (`database` and `sql` blocks) runs in ordinary `.bas` sections.
- **Trying things.** A *branch* tries different values for a section without
  touching the file; an *overlay* tries different code for one section.
- **Teaching.** A lesson is a gBASIC file with exercises, solutions, starter
  code and checks marked in comments: **Lesson ▸ Check Lesson** reports on
  each exercise, and **Export Student Edition** writes the student's copy with
  the solutions removed, not hidden.
- **Publishing.** **File ▸ Export as Markdown** writes the prose, code and
  results as one document; **Export as Measured Program** writes a block the
  gBASIC books' checker re-runs.
- **Workspaces.** A workspace is the work you come back to: any folders and
  single files, its own tabs and its own place in each file, picked from the
  list at the top of the Files pane.
- **An Assistant** tab with one continuing conversation per workspace; Attach
  to Assistant brings in a file or a section's result, shown before you send.
  It answers with an API provider, or with the Claude Code or Codex CLI on
  your own sign-in (**Assistant ▸ Answer with Claude Code / Codex**): one CLI
  conversation per workspace and per CLI, resumed after a relaunch, with
  Studio's read-only tools when AI sessions may connect.
- **Claude Code, connected to the Studio you have open.** Turn on **Settings ▸
  Let AI Sessions Connect**, then register the bridge once:

  ```sh
  claude mcp add --scope user gbasic-studio -- gbasic-studio bridge
  ```

  Each Claude Code session is bound to the workspace in front when it
  connects (or `bridge --workspace "NAME"`) and keeps it while you switch.
  Its tools are read-only for now. With Studio closed or the setting off, the
  session says so; it never opens a window. (`gbasic-studio mcp` still runs
  a Studio of its own, for book figures.)
- **Figures.** `gbasic-studio shoot <script> <dir>` draws book figures from a
  script, the same every time.
- **Find and Replace** as in Notepad++: Normal, Extended (`\n`, `\t`, `\x41`)
  and Regular expression, whole word, in selection, Mark All, Find All, and
  Find / Replace in Files. Every replace comes back out with Ctrl+Z.
- **Your look.** Follow the desktop, or Studio's dark theme; editor text size
  with Ctrl+wheel; invisible characters with one press (¶).
- **Git, quietly.** Inside a repository Studio shows its status and can
  commit; outside one it says nothing about git at all.

## More

- `CHANGELOG.md` -- what is in each release.
- `share/samples/README.md` -- the samples, one line each.
- `docs/DEVELOPMENT.md` -- how Studio is built and tested, and why it works
  the way it does.

## License

Apache-2.0. See `LICENSE` and `NOTICE`. The names and the Byte Beaver
mascot are not covered by that licence: see `TRADEMARKS.md`.
