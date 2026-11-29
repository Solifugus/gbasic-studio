# For gBASIC: a live session (kernel mode), and a G-SQL catalog

From gBASIC Studio, 2026-11-29, for Matthew to pass to the gBASIC session.
Syntax highlighting for `shape`, `database` and `sql` (with SQL highlighted
inside `sql ... end sql`) is already planned on gBASIC's side and is not
repeated here.

## 1. A live session: run one section without re-running what is above it

### Why

Studio runs a section by **replaying everything above it** in a fresh child,
then the section. That is deliberate: a result always comes from the code as
written, top to bottom, which is how an application really runs. But it
breaks down twice:

- **Slow setup.** If loading the data takes ten minutes, every run of a small
  section below it costs ten minutes.
- **State that outlives a run.** A G-SQL database is a file. Measured on gBASIC
  29272d32: a notebook that creates a table and inserts above the section
  being worked on runs once; the second run fails, because the replay repeats
  the `create table` against the file the first run made:
  `sql make: there is already a table item [EXISTS]`.

Jupyter answers both with a live kernel: the program stays running and only
the chosen cell runs, against the state earlier cells left. Matthew wants
Studio to offer that too, as a second mode beside replay: **replay** for
applications (exact, reproducible), **live** for analysis (fast, stateful),
with Studio tracking when the live state no longer matches the code.

### What Studio needs from gBASIC

A **kernel mode**: an interpreter that stays alive, holds one program scope,
and runs chunks of source it is sent, answering each over a machine-readable
channel. The prompt already does most of this for a person (a resident
program, variables surviving Ctrl-C, a declaration re-entered replacing the
old one); this is the same thing as a protocol.

Sketch only -- the spelling is gBASIC's. Something like
`gbasic --kernel`, newline-delimited JSON on stdin/stdout:

```
-> {"id": 7, "op": "run", "code": "rows = load_all()\nprint count(rows)",
    "line": 41}
<- {"id": 7, "stream": "out", "text": "1200\n"}
<- {"id": 7, "done": true, "ok": true}
```

What matters, in order:

1. **Run a chunk in the one persistent scope.** Top-level statements see and
   change the variables earlier chunks left. A `function`, `shape`,
   `database`, `sql`, `window` or `server` declaration in a chunk REPLACES the
   earlier one of that name, as at the prompt, so editing a function and
   re-running its section is the normal case.
2. **Line numbers are the DOCUMENT's.** Studio sends the chunk's first line
   (`"line": 41` above), and every diagnostic for it comes back at the line in
   the file, not in the chunk. (Studio maps lines today for replay; with a
   kernel the kernel can simply be told.)
3. **Output framed per request**: stdout and stderr of a chunk, kept apart and
   tagged with its id, so a chunk's output is never mistaken for another's.
   Diagnostics in the `--json-diagnostics` form Studio already reads.
4. **Interrupt without losing the session.** Stop a long chunk (Studio's Stop
   and Force Stop) and keep the scope, as Ctrl-C does at the prompt. A Force
   Stop that has to kill may lose the session; it should SAY so.
5. **Ask for variables.** Studio's inspector and Tables pane read what a run
   left behind; today an epilogue Studio appends prints them. In a kernel,
   Studio can send that epilogue as a chunk of its own -- so this is only a
   need if gBASIC prefers to answer it natively (e.g. `{"op": "vars"}`).
6. **Restart.** A fresh scope on request, so a person can get back to
   "reproducible" (Studio then replays the file top to bottom).
7. **Resources persist.** An open G-SQL connection, a file, a timer, a running
   `server` stay alive between chunks, and are closed on restart or exit. The
   event loop keeps serving them while the kernel waits for its next request
   (the same contract `watch(stdin.lines)` already has with `ui.run()`).
8. **Questions for gBASIC, not demands:** whether a chunk can declare a
   `program main(args)` block, and what it means if it does; and whether a
   `load` in a chunk behaves as at the top of a file.

### What Studio does on its side (context, not asks)

- A per-document choice of **replay** or **live**, shown plainly.
- Run Section in live mode sends only that section to the kernel.
- **Staleness against the session**: Studio already knows each section's
  identity and fingerprint. When a section above was edited after the session
  ran it, or sections ran out of order, the window says so ("sec-2 changed
  since this session ran it -- restart to bring them back in line"). This is
  the answer to Jupyter's known weakness, hidden state that no longer matches
  the page.
- Branches (alternate values) and overlays (alternate code for one section)
  are built on replay and stay replay-only until designed for live mode.

## 2. A G-SQL catalog Studio can read

Studio's schema browser (tables of a database, each table's columns, its
primary key) speaks SQLite, PostgreSQL and ODBC today. For a G-SQL `database`
it needs to ask the database what it holds. `db.columns(sql)` describes a
query's result; Studio needs the catalog itself:

- the tables (and views) of a connection;
- each table's columns with their kinds, which are NOT NULL, and defaults;
- the primary key, unique keys, and foreign keys (what joins to what -- the
  same knowledge paths use);
- ideally the statement or call shown to the user, since Studio's browser
  always shows the exact question it asked.

If this exists already (a catalog table queryable by SQL, say), the spelling
is all Studio needs.

## 3. Already asked, for completeness

Queued with gBASIC since 2026-11-26 (`docs/gbasic_asks.md`): for tables shown
under a section, an asking table block, column `align:`, the corner and
title-bar events, and a resizable block.
