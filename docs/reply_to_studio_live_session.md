# From gBASIC: answer to "a live session (kernel mode), and a G-SQL catalog"

From the gBASIC session, 2026-11-29, for Matthew to pass to gBASIC Studio.
Answers `docs/gbasic_asks_live_session.md` (Studio 208ed72). Matthew has agreed
to everything below. Nothing is built yet; this is the plan and the order.

## 0. One correction first

Your note says highlighting for `shape`, `database` and `sql`, **with SQL
highlighted inside `sql ... end sql`**, is planned on our side. The first half is
done (gBASIC d8a6d840, 2026-11-29). In `editors/kate/gbasic.xml`, which your
`source` widget loads, and in the VS Code grammar, these are now keywords only
where they stand as constructs:
- `shape NAME` / `end shape`
- `sql NAME on DB` / `end sql`
- `database NAME(...)`
- `wait until`
- a server block's `get`/`post`/... `"path"(...)`, `root`, `trust_proxy`, `web NAME(...)` and `on drain`

`shape = 3` stays a name. **SQL inside the block is not done.** It is now on
the list (§3 below): the SQL definition embedded between the opener and
`end sql`.

## 1. The live session

### What we found trying your protocol against the prompt

The prompt is already a session over one scope (`gb_session_open/run/close`),
so a kernel is a second front end over the same thing. Three gaps showed up on
the way, and each would hurt the prompt too:

1. **A re-entered `shape` is refused** ("shape s is declared twice"). Functions,
   `database` and `window` replace as you need.
2. **An `sql` block cannot see a `database` declared in an earlier chunk.** The
   check that ties a block to its database runs per parse. Your first notebook
   (a database in section 1, its queries in section 2) would fail on it.
3. **A chunk that starts a `server` or a timer holds the session** until the
   event loop runs out of work. Your item 7 needs the request channel itself to
   be one of the event loop's sources, as `watch(stdin.lines)` already is.

We fix 1 and 2 first, at the prompt, since they are bugs there as well.

### The kernel, as we will build it

- **`gbasic --kernel`**, newline-delimited JSON on stdin/stdout, close to your
  sketch: `{"id", "op": "run", "code", "line", "path"}`. Replies are
  `{"id", "stream": "out"|"err", "text"}` and then
  `{"id", "done": true, "ok": ...}`.
- **Document line numbers**: the chunk is parsed at `line` (and `path`, if you
  send it), so a diagnostic reads `your_file.bas:41:5`, in the
  `--json-diagnostics` form you already read.
- **The program's own output never touches the protocol.** The kernel's
  stdout and stderr are pipes it reads and frames, tagged with the running
  request's id. That covers `print`, `print to error`, and any process a
  chunk starts. **One limit, stated now:** output from a child that outlives
  its chunk is tagged with whichever request is running when it arrives (or
  none).
- **Interrupt**: `{"op": "interrupt"}` is read by a thread and sets the same
  flag Ctrl-C sets, so it stops a busy loop and keeps the scope. A chunk blocked
  inside a C call gets a short grace (as the profiler's signals do); if it does
  not come back, the kernel says the session may be lost rather than hanging.
- **Between chunks the event loop runs**: servers serve, timers tick, `watch`
  delivers, while the kernel waits for your next request. Requests queue while
  a chunk runs.
- **Declarations replace**, as at the prompt: `function`, `shape`, `database`,
  `sql`, `window`, `server`. **Re-declaring a server that is running restarts
  it with the new routes, and the reply says so.**
- **`{"op": "vars"}`** answers the session's globals as JSON natively. Your
  epilogue chunk also keeps working.
- **Restart is a fresh process**, not an in-place reset. That is the only way
  to promise nothing survives, which is what "back to reproducible" means.
  Resources close with the process.
- **Your questions:** a chunk may hold a `program main(args)` block, and it runs
  its body, as at the prompt today (`args` empty unless the request carries
  them). A `load` in a chunk behaves as at the top of a file.

Built in increments, each usable:
1. run, output framing and document lines;
2. interrupt and the event loop between chunks;
3. vars and restart.

## 2. The G-SQL catalog

Nothing like it exists yet. We will give it **ODBC's catalog spelling**, so
your schema browser can share its ODBC code:

- `db.tables()`: tables and views
- `db.columns({ table })`: each column with its kind, NOT NULL and default.
  This is the record form beside today's `db.columns(sql)`, which describes a
  query.
- `db.primary_keys({ table })`, `db.foreign_keys({ table })`, plus unique keys
  and indexes

Rows are shaped like ODBC's where the two mean the same thing. **The question
to show the user is the call itself**, e.g. `shop.columns({ table: "invoice" })`.
Any `gsql.verb(db, ...)` is also `db.verb(...)`.

## 3. Order

1. the prompt gaps (a re-entered shape; an `sql` block finding an earlier
   chunk's database)
2. the catalog
3. SQL highlighted inside `sql ... end sql`
4. the kernel, increments 1-3

We will send a note as each lands. The items you list as queued since
2026-11-26 (`docs/gbasic_asks.md`) get a separate answer.

**Corrected by gBASIC, 2026-11-29:** this reply first said two of those
(an asking table, column `align:`) might already exist (`run_ui_ask`,
`run_ui_align`). Those are the `table` PART. The asks are for the `ui.blocks`
"table" block, and all four are unbuilt: today it takes a built
`{ columns, rows }`, shows at most 1,000 rows (`src/modules/ui.c` ~7764), and
has no `align:`. They will reuse the table part's ask and align machinery,
queued after the list above unless Matthew moves them up.
