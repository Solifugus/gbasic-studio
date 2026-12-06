# gBASIC Studio — development notes

The development log and the detail behind every feature. It was the README
until release 0.1.0; `README.md` is now the user's introduction and
`CHANGELOG.md` says what each release holds.

An IDE for gBASIC, written in gBASIC.

Studio is a separate project from the language. It depends on gBASIC the way any
application depends on its runtime — through the interpreter and its standard
library — and nothing in gBASIC depends on Studio.

## Status

**Every phase the plan named is built, and the work since has been what using
it turned up.** STU-0..STU-6 are the design's MVP; STU-7 and STU-9 are the two
kinds of exploratory branch; STU-8 added rich viewers and the tabular tier;
STU-10 gave the assistant the ability to act under a permission model; STU-11
added optional git. STU-2B wired the first interactions onto the model, STU-2C
made a cold start go all the way through, STU-2D made the browser editable,
STU-2E made Run work, and STU-5A′ pointed the panes at the caret.

Since then, from actually using it: **STU-13** rebuilt the browser pane (names
that elide instead of clipping, a glyph column, a right-click menu, and a
layout that is remembered); **STU-14** made `.sql` a document type — a scanner
that knows where one statement ends, a cell per statement with its own result,
Run All through one connection, and SQLite, PostgreSQL and ODBC behind it with
the password in neither the file nor the generated program; **STU-15** made
boilerplate declarative text with holes in it and built the SQL builders on
that, which write the statement into your file and never run it; **STU-16**
replaced ten toolbar buttons with two menus that can say what they act on;
**STU-17** added the schema browser, which shows you the question it asked;
**STU-18** made the theme and the restore-on-start setting reachable;
**STU-19** gave Studio its own dark look, the whole window and not just the
editor; **STU-20** made the code's text size the editor's own; and **STU-21**
gave a tab its own right-click menu. Then, for the books: `./studio shoot`
makes figures from a script, in pinned fonts and a grayscale print theme, and
`./studio mcp` serves Studio to an AI client over MCP.

**STU-22 moved the window to gBASIC's Qt GUI system, and GTK is gone.**
`./studio` opens the Qt window. What made the move affordable is a rule written
for a different reason — a signal handler here is an adapter and every decision
lives in a toolkit-free library — so the window was three files to replace, not
an application to rewrite. The window is described as *data*
(`lib/studio_shell_qt.bas`), which puts its shape in the headless test suite,
and every control is pressed for real by tests that need **no display at all**.

It is a proper main window: the file tree docks on the left, the console along
the bottom, and the side panes — branches, results, tables, git, the assistant —
are tabs down the right edge, each closable, floatable and draggable to another
edge, with the whole arrangement remembered between launches. There is a real
toolbar and status bar. The editor has a margin with line numbers and marks: one
at the start of every runnable section, one on the line a syntax error is.

**A section's last result is shown under it, in the editor** (gBASIC's
`qt.blocks`): what it printed and any error as text, and each table it made or
changed as a table of the rows the run kept, with a heading saying when it ran
and whether the section has been edited since. The result is drawn in a gap
between two lines and is never written into the file: the text, the undo
history and the caret are untouched, and each block can be collapsed. A section
that printed nothing and made no table gets no block. Settings ▸ *Show results
under sections* turns it off, and the panes still follow the caret either way.

**Comment lines that begin with `''` are documentation, shown as Markdown**
(gBASIC's `source_comments` and `qt.fold`): headings, emphasis, lists and code
are drawn formatted in place of the comment, so a `.bas` file reads like a
notebook without being one. The file keeps the comments and runs exactly as
before — to gBASIC `''` is an ordinary comment. Put the caret on the prose (click
it, or arrow onto it) and that comment comes back as text to edit; move away and
it is prose again. A single `'` is an ordinary comment and stays one, and a
comment after code is never prose. Settings ▸ *Show documentation comments as
prose* turns it off. A paragraph between two top-level statements also starts a
new section, the way a Markdown cell does, so each block of statements runs and
shows its result on its own.

**File ▸ Export as Markdown** writes that combined view beside the file
(`rates.bas` → `rates.md`): the prose as Markdown, the code in ` ```basic `
listings, and each section's last result under it — printed output in a
` ```text ` block, a table as a pipe table captioned as the grid is. Only a
result whose section is unchanged since it ran is written; one that is out of
date is left out and the status line counts it. The export's first line names
the `.bas` it came from, and a `.md` of that name Studio did not write is
refused rather than overwritten. Pagination is the publisher's job, not
Studio's. Both exports open what they wrote as the active tab (reloading it if
it was open already); an open copy with unsaved edits is not written over.

**File ▸ Export as Measured Program** writes the whole file as one
`<!--measured: program rates.bas-->` block (`rates.measured.md`), the form
the gBASIC books' `check-measured.py` re-runs against its pinned gBASIC: the
code, then `--- output` and `--- exit`. Studio runs the file the way that
checker will — alone in an empty folder, under its own name, with no
`GBASIC_PATH` — and runs it twice: a program whose two runs differ (one that
prints the time) is refused, because the book's build could never pass it. A
program that writes to stderr gets `--- contains` instead, since the order
between the two streams is not known. Output with a tab or an escape in it,
and a line that would end the block, are refused by name; a program that
reads input times out after ten seconds.

**A lesson is an ordinary gBASIC file with its exercises marked in
comments** (`share/samples/08_lesson.bas` is a complete one, on describing a
set of numbers). `'' @exercise mean "The mean"` opens an exercise; `' @solution`,
`' @starter` (commented-out lines) and `' @check` / `' @check private`
regions close with `' @end`; `'' @hint` and `'' @tutor` are one line each. A
check line is `print <expression>`: run as plain gBASIC it prints `true`.
**Lesson ▸ Check Lesson** runs each exercise's checks as its own run of the
file and puts a note under the exercise. In the instructor's file, it reports
whether each solution passes and whether the student edition already does,
which would give the exercise away. In a student's copy, it says which
exercises are done. **Lesson ▸ Export Student Edition** writes
`<name>.student.bas` with every solution replaced by its starter and every
private check *removed* from the text, not hidden, then re-reads the edition
for any line only a solution held and refuses if it finds one, or if the
edition would not parse. Hints and tutor notes are kept in the edition; they
are not yet given to the assistant.

**Run** runs the section the caret is in, and the strip names it before you
press anything; a whole-file `.sql` run that stops part way moves the caret to
the line it stopped at. **Force Stop** is there for a program that ignores a
polite one. A tab has its own right-click menu (Close, Copy file path) acting on
the tab you clicked. The **Tables** pane offers any result that looks like a
table and opens it in a window of its own — the sample the run kept, labelled as
one — and *Fetch all rows* re-runs the section for the whole table. **Insert
SQL…** and **Schema…** open their own windows on a `.sql` file. The branch pane
has **Bind name = value** and the overlay strip (Overlay, Save overlay,
Compare, Rebase, Promote, Discard) with the overlay's own editor. The assistant's
**Where was I?** answers in its pane, using a key from Studio's secret store or
the environment and saying which. The editor's text size follows Ctrl+= or
Ctrl++, Ctrl+−, Ctrl+0 and Ctrl with the mouse wheel.
The **¶** on the toolbar shows spaces, tabs and line ends in the editor, and
hides them again: one press, off by default, remembered (also Settings ▸ Show
invisible characters, and Ctrl+Shift+8).

**Project ▸ Open Samples** opens a project of small sample programs — sections,
tables, errors, records, branches, overlays and a `.sql` notebook — each
starting with a short *Try this* list. It is your own copy, made in your Studio
home the first time, so edit and break them freely.

Studio's dark look is a Qt style sheet for the whole application, and the
editor's syntax colours follow the same setting, so a dark Studio never wraps a
light editor. Picking Dark re-themes everything at once, open editors included;
those tabs are rebuilt to do it, so their undo history starts again, and the
status line says so. The toolbar keeps its icons while dark because Studio
ships a light-stroke SVG set for it. One limit is worth naming: *Follow the
desktop* means Studio applies no sheet of its own, because Qt gives it no way
to ask whether your desktop is dark — so on a dark desktop, choose Dark.

What works when you click it: a browser row (a file opens into a tab, a
directory expands, a project becomes active), a notebook tab, typing in the
editor (the tab's dirty marker follows), and every item in the two header
menus. From an empty home
you can make a project, make a file in it, name it, type into it, save it, rename
it, delete it, and close the window — and what is left is still there next time,
because closing now writes the session. The status bar says what each click did,
including what it refused to do and why.

The header is **Project ▾**, **File ▾**, **Settings ▾**, the name field, and **Save**. It used
to be ten buttons in a row, which mixed three different subjects — the
workspace, whatever is selected in the browser, and the document you have open
— with nothing saying which was which. A menu item is a row of text rather than
a rectangle with a width budget, so it can say what it acts on: *Rename
Selected*, *Delete Selected*, *Close Tab*, *Reload Changed Files*. Nothing is
greyed out; every item is pressable and refuses by name into the status bar,
which is more than a grey button ever says. Save stays a button because it is
the one you press constantly.

New File, New Folder, Rename and **Open Folder** read the header's **name
field** — the last one as a path, with `~` and relative paths expanded the way
a shell would (relative to wherever you ran `./studio`). That is how you open a
project you already have: type `~/development/gdash`, press **Open Folder**, and
it becomes a project in the workspace and stays there. The empty browser says
so, and the field and the button both carry tooltips, because a field labelled
only "name" hid the one route to an existing project. Leave it empty
and creation mints `untitled-N.bas` / `new-folder-N`; type into it and that is
the name. It is a field rather than a dialog on purpose: a field's text can be
set programmatically, so the tests type into it and press Rename for real,
which no test could do to a modal dialog.

Creation lands in whatever the browser has selected: a directory, the directory
holding the selected file, or the project root.

**Delete takes two clicks** — the first arms it and says so in the status bar,
the second does it, and clicking anything else in between cancels. Closing a tab
with unsaved text works the same way. A directory is only deleted when it is
empty; recursive deletion is a different promise and does not belong behind a
button that can be pressed twice by accident.

**Run Section works** (STU-2E), which is the point of the whole thing: put the
caret in a section and press Run, and Studio replays the sections above it in a
fresh child interpreter and then runs yours. Prefix output and target output are
shown separately — the replay really does re-issue the earlier sections' side
effects, and hiding that would be a lie. Stop and Force Stop end a run that will
not; the strip shows all eight session states, including `unresponsive`. Every
finished run becomes a durable result under the section's stable id, with the
history behind it and a mark on any result whose section has been edited since.

A caret outside every section — the blank last line of a file, where it very
often sits — resolves to the nearest section rather than refusing.

**The panes follow the caret.** The run strip names the section you are in before
you press Run, and the results pane shows that section's history — move the caret
and both change. A caret in the whitespace between sections belongs to the section
above it; on a file's trailing blank line, to the last one.

**What went wrong is readable.** The run strip's state line gets a row of its
own under the buttons, so it wraps instead of being cut: a refusal
(`run: refused [sec-3] — that section is ambiguous after the last edit;
disambiguate it first`) used to share one horizontal row with three buttons and
two labels and arrive ellipsized after its first few words, with the rest of the
sentence nowhere on screen. The **Errors** pane carries the same sentence in
full, selectable, and its heading counts what is under it — `Errors (1)` — so
a pane below the fold of the console still says there is something to scroll to.
A run Studio *declines* records no result, correctly, since nothing executed;
the message reaches the pane from the session instead, and the output panes say
`(the run did not start)` rather than showing an earlier run's output beside it.

**The editor follows the theme.** The editor's syntax colours are fixed when it
is built, so `settings.theme` decides them at construction and a theme change
rebuilds the open editors — otherwise a dark Studio would wrap a light editor,
the "two applications sharing a frame" look this setting exists to stop. That
setting had been saved in every home since the first release with nothing
reading it.

**Each project keeps its own state file.** Section anchors, the branch tree and
the overlays live in `<home>/state/<key>.json`, one per project, instead of all
together in the session record — which grew with every project you had ever
opened and never shrank. Open two projects and you get two files; delete one and
you have forgotten exactly that project and nothing else. Still nothing in your
project directory: this is derived and personal, and it only means anything
beside this home's results.

**A long file name is no longer cut off mid-word.** A deep tree in a narrow
browser clipped `interpolated_string_expression_parser_regression_tests.bas`
at `interpolated_string_expression_pa` — no ellipsis to say it had been
truncated, and no horizontal scrollbar to reach the rest. Names ellipsize in
the MIDDLE now, so the extension survives (it is the part that says what the
file is), the full path is on the tooltip, and the tree indents with a margin
instead of spaces in the text, so a level is the same width at every depth.

**The tab row follows the project you are in.** The browser has always shown
one project at a time and the tabs did not, so switching projects changed the
tree and left you looking at the previous project's files. Nothing is closed by
this — a hidden document keeps its unsaved text and comes straight back when
its project does — and the status line counts what is open elsewhere, so work
you left behind is never invisible. A file opened by path with no project
adopted is always shown.

**An empty folder now says it is empty.** Expanding one used to change the
arrow and nothing else — and because directories sort before files, the rows
that stayed put underneath were its siblings, which read as its contents. It
gets a `(empty)` note now, or `(hidden files only)` when everything inside it
is a dotfile or on the project's ignore list, because those are two different
facts about the folder.

**Nicer marks in the browser.** A filled dot for the project you are in, a
hollow one for the others, and small triangles for open and closed folders. The
glyph sits in a column of its own, so names line up whatever is beside them.

**And the layout you set stays set.** The window size had been read from the
session since the first release and never once written back, and the three
dividers were fixed numbers, so a resized window and a dragged divider were
forgotten every launch. Both are saved when the window closes.

**Schema…** on the run strip, beside Snippet, for a `.sql` document. It asks
the database what it contains — the tables and views, and the columns of the
one you pick, with the primary key marked — and it shows you the exact question
it asked: `pragma table_info("customers")` for SQLite, `information_schema` for
PostgreSQL, ODBC's catalog calls for everything reached through a driver. Three
implementations, because the catalog is a dialect matrix and there is no one
way to ask. **Insert a select** writes `select` with every column named into
your document; never `select *`, which is the statement that breaks silently
when somebody adds a column.

Where a driver is known to answer wrongly, Studio says nothing rather than
repeating it — SQLite reports a primary key as nullable through ODBC, so a
connection that has not declared which engine it reaches gets `null?` instead
of a claim.

**Settings ▾** is the third header menu. Two things live there, because two
things are what Studio actually reads: the **theme** — Follow the desktop, or
Dark — and whether the **last session reopens** on start. The one in force is
marked `●`, the alternative `○`, the same shapes the browser uses for the
active project.

**Dark is Studio's own**, and it is the whole window — toolbar, browser, tabs,
panes, menus and editor — not just the editor. Studio ships a small stylesheet
for it, built from one palette. It takes effect at once, including in editors already open, and is
written when Studio exits.

**Bigger editor text / Smaller / Reset** are in the same menu, and so is
**Ctrl + mouse wheel** over the editor (plus Ctrl+= , Ctrl+− and Ctrl+0). They
size **the code and only the code** — a multiplier on whatever your desktop's
font setting already gives, so enlarging the system font still enlarges Studio
and this says how much further the code goes.

There is deliberately no setting for the rest of the window, because there is
nothing to build: every size in Studio's stylesheet is relative, so your
desktop's interface font already scales the toolbar, panes and status bar. That
is one setting, in one place, that every application on your machine obeys — a
better answer than a per-app control, particularly if small text is a problem
generally rather than in Studio specifically.

There is no "Light", deliberately. On a light desktop it would be what *Follow
the desktop* already does; on a dark desktop it would mean a light editor
inside a dark window, which is the one thing this is here to stop. Everything
that is not Dark follows your system's own style, which is what keeps Studio
looking like the rest of your desktop. (`recent_limit` is in the
settings file and is deliberately *not* offered — nothing in the running
application reads it, and a control that changes nothing is a dead button.)

**Right-click a tab** for two items: **Close**, and **Copy file path**. Both
act on the tab you pointed at, not on the one you are looking at — so you can
close a background tab without being switched to it first. Close still arms on
the first click, from the menu exactly as from the button.

**Right-click a row in the browser.** A file offers Open, Rename and Delete; a
directory offers New File here, New Folder here, Rename and Delete; a project
offers Add project file and Close project. Every item goes through the same
function the header menu does, so Delete still arms on the first click and
asks for a second — a menu that deleted outright would have undone that rule
from a different control. Rename fills the name field rather than renaming, and
Close project only takes the project out of the workspace: the folder is
untouched, and Open Folder puts it back with its run history intact.

**New Project asks.** It opens a window — a name, where it goes, and four
things a new project usually wants: `main.bas`, a `README.md`, a
`.gstudio.json`, and a git repository with a `.gitignore`. Only `main.bas` is
ticked. An empty project used to be a dead end (no files, no rows, nothing to
click), and that one default closes it; everything else is off, because a box
you had to untick is not consent. There is also a licence list, and Studio does
not write a licence of its own — it copies the text from `share/licenses/` and
fills in the year and the author, taken from `git config user.name` when there
is one. Pick one it has no text for, or leave the author blank on a licence that
names a copyright holder, and it refuses and says so rather than writing a
LICENSE file that is not the licence.

It is a window Studio builds rather than a system dialog, which is why there is
a test that fills the form in and presses Create.

**A project can carry its own file, if you ask for it.** `.gstudio.json` gives a
project a stable id, so its saved state survives the folder being moved or
renamed; a list of what the browser should not show; and a pin on which gBASIC
it runs under, so a project that needs a particular build gets it on anybody's
machine. **Studio never creates this file on its own** — not on Open Folder, not
on save, not on exit, not on first run. There is one button that writes it and
nothing else does, which is the whole point: the objection to an IDE's metadata
is that it appears uninvited and then has opinions about your directory. It is
also the one dotfile the browser shows, because hiding a file you agreed to is
how it becomes uninvited again. Adding one moves the project's saved state to
the new key rather than leaving the anchors behind.

**Closing a tab no longer scrambles a file's run history.** Section anchors and
branches were filed under the document's minted `doc-N` id, which a close throws
away — so reopening the same file derived a fresh state numbered in file order,
while the ids results were recorded against deliberately are not in file order.
A file whose sections were `sec-4, sec-3, sec-1, sec-2` came back as
`sec-1, sec-2, sec-3, sec-4`, and every result then named a *different*
function. They are keyed by path now, which a close does not change.

**One file, not four.** A home used to keep its projects in
`workspaces/<id>.json`, with `session.json` pointing at it and a
`workspaces.json` registry listing the set — a set that never had more than one
member. The projects now ride inside `session.json`, and the registry is gone.
An existing home migrates itself on the next launch and **the old file is left
exactly where it is**: until the first clean save it is the only copy of that
state. A project is a name and a path; the two document lists it used to carry
(one of which nothing ever wrote) are gone.

**A project is not only its `.bas` files.** Open a README, a Makefile, a JSON
fixture — they are part of the project, and Studio now treats them as what they
are. Each is highlighted as its own language (markdown, JSON, YAML, HTML, CSS,
Python, shell, C and the rest come from the KDE syntax-highlighting definitions
gBASIC's editor uses, so the list is not one Studio has to maintain), and none of them is parsed as gBASIC. That last part
was the bug: every document used to go through `source_outline`, so opening
README.md reported *"this file does not parse — error 1:1 unexpected token"* and
marked line 1 in the gutter. Now the strip says `section: (not a gBASIC file)`,
the errors pane says nothing, and Run answers `README.md is not a gBASIC file —
Run Section needs .bas or .gb`. Editing and saving work exactly as before.

**A file that does not parse says where.** It used to say nothing useful: no
sections means no section at the cursor, so the strip read `section: (none)` and
Run answered "the cursor is not inside a runnable section" — true, and useless,
with the caret sitting plainly inside a function. Studio had the parser's
diagnostic the whole time and threw it away on every keystroke. Now the strip
says `section: (this file does not parse)`, the Errors pane carries
`error 8:8  syntax error, unexpected THEN`, pressing Run puts the same line in
the status bar, and **the gutter marks the line** — the marker moves when the
error moves and goes when it is fixed, and the section arrows come back with it. Break a file that was parsing a moment ago and the run is
refused instead — the sections from before survive, so the caret still resolves
— and the pane shows both the refusal and the address it does not carry.

**A run now reports its variables.** The materialized prefix ends with an
epilogue that asks `reflect` what the target section left behind — name, kind,
type, category, whether it can be serialized, and a count — so the data an
inspector needs exists. It is shallow on purpose: a section that built a
million-row array reports the count and nothing else until something asks for
more. A section that raised never reaches the epilogue, and that is reported as
`absent` rather than as an error.

They are stored with the run and shown under its output, **changed first** —
`~` for a variable the section altered, `+` for one it created — because a second
dump is taken before the section runs and the two are diffed.

Each variable comes with a **bounded preview**: a scalar shows its value, a record
its fields, an array of records a table with the element's fields as columns. The
bound is the point — a 500-element array is sampled to 50 and says `... 450 more`,
so inspecting never copies a large structure. A results file written by an older
Studio still loads; its results simply have no variable capture.

**A result from an earlier session is cold.** Reopening a project restores the
cheap layer instantly — files, caret, run history — and deliberately does not
replay anything: running your code on open, side effects and all, before you
asked for it would be worse than the wait it saves. So the strip says
`cold — recorded in an earlier session; Run to rebuild the state`, and Run is how
you get the state back.

What is not there: expansion beyond the preview's bound. Looking deeper than the
sample means re-running the section, because the child that held the values is
gone — that is the replay model, not an oversight, and Studio says `... N more`
rather than pretending otherwise. There is also no interactive table widget; the
table is rendered as text in the results pane.

**Unsaved work survives closing the window.** A dirty buffer is written beside the
workspace on the way out and put back on the way in — still unsaved, so the
decision to write it to your file remains yours. If the file changed on disk
while Studio was closed, the draft still comes back and the document is flagged
as a conflict rather than either fact being hidden.

**A tab says which kind of trouble it is in.** `*` is your unsaved edits, `~` is
the file having changed on disk underneath them, and `!` is the file being gone.
Those first two used to look identical, which mattered: **Save on a `~` tab
overwrites whatever else wrote the file**, so it now takes two clicks and says
what it is about to do.

**Exploratory branching, state-only (STU-7).** At a section boundary you can keep
alternate continuations and switch between them. Everything *above* the branch
point is shared ancestry; everything below may diverge. A state-only branch runs
**identical source** — what differs is the bindings it injects at its point, so
the same file answers `score is 50` on the baseline, `25` on one branch and `90`
on another, and the file on disk never changes. Each branch keeps its own run
history rather than interleaving with its siblings.

A branch is **not a Git branch** — not stored, surfaced or created as one. If the
code above a branch point changes, the branch is flagged `[ancestry changed]` and
stays selected: Studio surfaces stale state rather than acting on it, and
re-anchoring is a separate deliberate click.

**Code-overlay branches (STU-9).** The other half of branching: experiment with
*downstream code* without touching the file. An overlay changes only what is
below the branch point, lives in Studio metadata, is visibly marked
experimental, and is never a second `.bas` and never a Git branch.

```
    Baseline
  * Robust [experimental: 1 section(s)]
    +

  the branch runs:   score is 500
  the baseline runs: score is 50
  the file on disk:  byte-identical, throughout
```

**How an overlay is represented was the open question** (design Q5), and the
answer decides everything downstream. Not a textual diff — that needs a patch
engine, and "does this hunk still apply?" is a fuzzy question whose wrong answers
are silent misapplications. Not an AST patch — the platform exposes structure,
not a rewritable tree. An overlay is a **per-section replacement text** stamped
with the fingerprint of the canonical section it was written against. So:
applying is the splice the run pipeline already does, and a **conflict is a hash
comparison** — no context matching, no fuzz, no judgement. The cost is that an
overlay replaces whole sections, which is also the unit Studio executes, anchors
and files results against.

**Rebase does not claim to be a merge.** There is nothing to merge — an overlay
*is* the whole section — so accepting it *shadows* the canonical change, and
Compare is where that stays visible. An overlay whose section was deleted cannot
be rebased onto anything: it is reported unresolved and left for you to discard,
never dropped silently. **Promote** is refused outright while anything conflicts,
and writes into the buffer as an ordinary unsaved edit — Studio's rule is that
you save your own edits.

**Rich viewers a library registers for its own types (STU-8).** Structural
dispatch sees a `stats.ols` result as a record holding six unrelated arrays, and
shows six unrelated arrays. A statistician reads it as R² and then a coefficient
table — coef, s.e., t and p *across* from each term. Only the library that
produced those four parallel arrays knows they are one table, so a library may
ship a declarative sidecar named after itself — `stats.bas` alongside
`stats.viewers` — holding JSON, never code. Studio reads it; Studio never
evaluates it. That is the whole registration protocol: no core-language change,
no import hook, nothing a library must do at run time. gBASIC still has no idea
what "display" means.

```
    m record[11]
      OLS regression
        observations  100
        R²            0.8421
        adj. R²       0.8405
        terms (3):
          term  coef       s.e.      t       p
          0     1.203104   0.114023  10.551  <0.0001
          1     0.48719    0.031089  15.671  0.0002
          2     -0.009312  0.004402  -2.115  0.0372
```

Matching is over the *descriptor*, never a value: under the replay model the
child that computed the regression exited before the pane was drawn. Extraction
therefore cannot happen in Studio either — the preview stringifies — so a
viewer's `detail` list is compiled into the run's variable epilogue and the
values are fetched in the child, where they still exist.

**Tables, and what a sample is (STU-8).** Studio does not assume every large
structure is a table: a record has fields, not rows. What is recognizably tabular
gets an offer, and opening it shows *the rows Studio has* — which after a
finished run is a bounded sample, because the child that held the array is gone.
The caption says so in the same breath as the total: `50 of 48,291 rows (sampled
— the run that made them has ended)`. A grid captioned with a number it cannot
show is a lie told by omission, and it is the exact lie this architecture makes
easy.

**Fetch all rows** re-runs the section with an export epilogue, through the same
function the Run button uses, so an export can never come from a run that differs
from the one you are reading results from. The grid asks for each cell as it
comes into view (gBASIC's `table to ask`), so its cost is the window rather than
the table, and an exported row is decoded only when a cell of it is shown.

**Git, when you use it and invisible when you don't (STU-11).** Status, diff,
history, branches and commit, all over `process.run` invoking `git` — no bespoke
binding. Outside a repository the pane is not collapsed, it is **not there**, and
the status bar says nothing at all: Studio mentioning git to someone who doesn't
use it, on every click, is precisely what the design asks it not to do.

Git is found by **looking for the executable** on `PATH`, never by running it —
`process.run` raises when a program is missing and gBASIC cannot catch a raise,
so asking the question by trying would crash the window of everyone without git.
That single constraint is why git can be optional at all.

A Studio exploratory branch is still **not** a Git branch. The one crossover is
that a promoted overlay becomes an ordinary working-tree edit — which Git sees
because it *is* one, not because Studio told it anything.

**An assistant that can act, under permissions you set (STU-10).** The agent
performs the *same semantic operations your buttons do* — it calls into the same
layer, so "the agent can do what you can do" is a property of the code rather
than a claim. Tools sit in three tiers, and the line between them is
**reversibility, not how dangerous the name sounds**:

| tier | examples | default |
|---|---|---|
| read | observe the project, files, state, history | automatic |
| local | navigate, edit a buffer, run a section, make a branch | ask first |
| external | save over a file, delete, rename | ask first |

Editing is *local* because a buffer edit is unsaved until you press Save.
Deleting is *external* because Studio cannot put it back.

**Scopes narrow; they never widen.** Global sets your defaults, a project may
only tighten them, and a session can clamp everything down — *"read-only this
investigation"*. If the innermost scope simply won, a project config could hand
the agent more authority than you granted, and that file is one somebody else
may have written.

**A confirmation is bound to the act.** The token hashes the tool name *and its
arguments*, so confirming `delete a.bas` can never be spent on `delete b.bas`.
Every act is recorded in the history — **including the refused ones**, because a
log of successes is a record of what worked, not of what was attempted.

There is no in-loop confirmation dialog, deliberately: confirmation is granted by
policy. A dialog is an async surface no test can press, which is the same reason
names come from a header field and Delete takes two clicks.

**Teaching, and secrets.** The agent can point at the window by name — highlight,
pulse, focus, reveal, or annotate a line range — and a bad name is refused *with
the list of real ones*, so a model can correct itself. API keys live in an
encrypted store whose key comes from your environment and is **never written to
disk**; without libcrypto the store refuses to save rather than quietly falling
back to plaintext.

**A read-only assistant (STU-6).** Studio keeps a semantic action history — files
opened, sections selected and run, errors raised, in its own vocabulary rather
than as keystrokes — and an assistant answers *"where was I?"* from it. The
assistant is read-only **structurally**, not by policy: there is no write tool in
the registry to permit or forbid, dispatch goes through a fixed table that
refuses any name it does not hold, and nothing a model says is ever evaluated as
source. It needs `ANTHROPIC_API_KEY` in the environment; without one the pane
says so and the rest of Studio is unaffected.

The history is bounded. The newest few hundred events keep their detail and
everything older is compacted into per-kind rollups — still a true statement
about what happened, just a coarser one — so the log cannot grow until Studio
gets slow.

**A `.sql` file is a notebook too (STU-14, in progress).** Open one and it
splits into *cells* — one per statement, found by a scanner that knows where a
`;` is not a terminator (inside a string, a line comment, a nested block
comment, a quoted identifier in any of the three spellings, a dollar-quoted
body). Each cell gets a stable id from the same matcher gBASIC sections use, so
a result stays attached to `create table customers` after its columns are
rewritten.

The file says which database it runs against, in the file:

```sql
-- @database app

select id, name from customers order by id;
```

and `.gstudio.json` says what `app` means — by name, with no password, because
that file is committed. Put the caret in a cell and press **Run Section**:
Studio generates a small gBASIC program around that one statement, runs it in a
child like every other execution, and what comes back is an ordinary result.
A query's rows are an ordinary captured variable called `rows`, which is why
they land in the results pane and the DataGrid with no SQL anywhere in them;
an `insert` reports its `rows_affected`; and an engine error arrives addressed
to the line of *your* file, carrying SQLite's own message.

A cell runs **alone**. There is no prefix replay — the database holds the state
a replay would have rebuilt, and re-running the inserts above your cursor would
duplicate rows.

**Run All** is the other half of that, and appears only for a `.sql` document:
every cell, in order, in one child against **one connection**. That is what a
schema rebuild needs, and what a transaction whose `begin` and `commit` are
different cells needs — both only mean anything to the session that ran the
statements between them.

**Each cell gets its own result.** Every statement reports itself the moment it
completes, so after a Run All you can click down the file and find, under each
statement, what that statement did — `DROP`, `CREATE`, `INSERT` with its
`rows_affected`, and the closing select's rows in the grid. Nothing catches, so
a failing statement ends the run where it failed: the cells above it keep their
fresh results, the one that failed carries the engine's message, and the ones
below it get no result at all — they did not run, and a row reading "not run"
would be a history entry about something that did not happen. The status line
says *stopped at line 7 — put the caret there to see why*.

**PostgreSQL, SQL Server and anything else with an ODBC driver.** The same
three drivers gBASIC ships — `sqlite`, `pg`, `odbc` — all run end to end now.
A connection is declared by its *parts*, never as a string you typed:

```json
"databases": {
  "app":  { "driver": "sqlite", "path": "data/app.db" },
  "prod": { "driver": "pg", "host": "db.example", "port": 5432,
            "database": "acme", "user": "matthew" },
  "erp":  { "driver": "odbc", "odbc_driver": "FreeTDS",
            "server": "sql.example", "port": 1433, "database": "sales",
            "user": "sa",
            "options": { "TDS_Version": "7.4", "ClientCharset": "UTF-8" } }
}
```

Studio joins the ODBC parts into the connection string the driver manager
wants; `options` goes through verbatim, because that matrix is per-driver and
per-version and a table of it here would be a table that goes stale. There is a
`connection_string` field for whatever the parts cannot say.

**The password is in none of that, and in none of the generated code either.**
`.gstudio.json` is committed, so it names a connection and never a credential.
The password comes from the encrypted secret store under `db:<name>` (or a
`secret` you name yourself), from an environment variable the file *names* in
`password_env`, or — last, and said out loud every time — from a literal in the
project file. Studio never guesses at `PGPASSWORD`: libpq reads that and
`~/.pgpass` by itself, and a password Studio never touches is one it cannot
spill.

No password at all is an ordinary answer rather than a refusal — a unix-socket
PostgreSQL with peer auth, a DSN whose credentials live in `odbc.ini` and a
`~/.pgpass` all connect without one, and when a password really is needed the
engine's own error names the role and the auth method better than Studio could.

Where it *does* travel is the child's **environment**. The generated program
reads `env("GBSTUDIO_DB_PASSWORD")` — you can see that it does — and the value
is never written into the program, which is a file on disk, the text a
diagnostic quotes, and what the test goldens print. `ui_sqlodbc` asserts exactly
that, against a live driver.

The SQL builder dialogs that *write the SQL they are about to run* are still
ahead.

Interaction is covered by tests rather than by hand. The rule STU-2B established
is that a signal handler is an *adapter* — read one value off the widget, call
one `studio_ui` function, redraw — so what a click MEANS lives in `lib/studio_ui.bas`
and is asserted headlessly. The Qt tiers then build the real window offscreen
and press its controls — menu items, buttons, keys, the wheel, right-clicks — to
prove the handlers are actually connected.

**The SQL builders write the code instead of running it (STU-15).** Press
**Snippet…** on a `.sql` document and you get a form built from a template's own
declared fields — *Create a login role*, *Grant read access to a schema*,
*Create a database*. Pressing Insert writes the statement **into your file**. It
does not run it, and the window has no way to: there is no connection there.
You read it, edit it, and press Run, and the statement stays in your repository
as the record of what was done.

Which snippets you are offered depends on the engine, and `.gstudio.json` says
which that is — `odbc` is a transport, not an engine, so a connection that has
not said whether it reaches SQL Server or MariaDB is asked rather than guessed
at. SQLite is offered no login templates at all, because it has no users.

A password typed into that form lands in your document in plain text, because
`CREATE ROLE` carries it in the statement and there is nowhere else for it to
go. Studio says so rather than masking the field, which would suggest the
opposite.

**Boilerplate is declared, not written out in code (STU-15).** The `main.bas`,
`README.md` and `.gitignore` New Project writes live in
`share/templates/project.templates` with `{{project}}` holes in them, and
`studio_templates` fills them. A template is *read and never run* — no
expressions, no conditionals, no loops — because a file anyone can drop into a
templates directory must not be able to execute anything. Four places are
searched, most specific first: the directory your project *declares* in
`.gstudio.json`, then `~/.gbasic-studio/templates/`, then a gBASIC library's
own, then Studio's. The first one holding an id wins and the rest say so.

See `docs/gbasic_studio_design.md` for what Studio is meant to be, and
`docs/gbasic_studio_plan.md` for the phase sequence (STU-0..STU-11).

## Running it

```sh
./studio                      # gui mode, home at ~/.gbasic-studio
./studio gui ~/my-studio-home # explicit
./studio gui ~/.gbasic-studio ~/development/myproject   # open an existing folder
./studio startup /tmp/probe   # a headless mode, prints the model summary
```

Studio needs gBASIC 0.12.0 or later. The launcher finds gBASIC through two overridable variables, both
defaulting to a sibling checkout:

```sh
GBASIC=/usr/local/bin/gbasic GBASIC_STDLIB=/usr/local/share/gbasic/stdlib ./studio
```

On Windows, `studio` (`studio.cmd`) takes the same arguments, and the home
defaults to `%LOCALAPPDATA%\gbasic-studio`. Both are thin stubs: every
decision about how Studio starts is gBASIC, in `lib/studio_launch.bas`, so the
two platforms cannot drift apart. Book figures (`shoot`, and `mcp` in a fresh
home) are drawn on Linux, where their fonts can be pinned. A relative home or
folder is relative to where you ran the launcher.

An empty home renders `(no workspace open)`; click **New Project** and a window
asks for a name, a location and which files to make — `main.bas` is ticked, so
Create lands you on a file you can run. The directory goes under
`<home>/projects/` unless you change the Location. **New File** adds more. To work on a directory you
already have, type its path into the header's name field and press **Open
Folder**, or pass it as the third argument (above). To start from a canned
workspace instead:

```sh
./studio build /tmp/demo-home
./studio gui   /tmp/demo-home
```

## Figures of Studio, from a script

```sh
./studio shoot ch01/shots/rejects.shot figures/
```

`shoot` replays a **shot script** and writes the PNGs it asks for — the way a
book's figures of Studio are made, so they can all be retaken in one pass
when Studio or gBASIC changes. A script is one JSON object per line:

```text
# The Tables sample, run, and its results pane
{"tool": "frame", "args": {"width": 1200, "height": 800, "theme": "dark"}}
{"tool": "open_samples"}
{"tool": "open_document", "args": {"path": "02_tables.bas"}}
{"tool": "caret_to", "args": {"text": "sales = []"}}
{"tool": "execute_section"}
{"tool": "capture", "args": {"part": "results", "file": "results.png"}}
{"tool": "open_window", "args": {"window": "table"}}
{"tool": "capture", "args": {"window": "table", "file": "grid.png", "scale": 1.5}}
```

Most steps are **Studio's own tools** — the same ones the assistant uses, run
through the same permission gate — so a figure is made by the actions a person
takes, not by a second automation path. A few verbs are about the window
itself: `frame` (size, theme, text size, invisible characters; first line
only), `open_samples`, `open_folder` (relative to the script), `caret_to` (a
line found by its text, so a reworded comment does not move the figure),
`raise` (a side pane), `open_window` (`table`, `newproject`, `snippet`,
`schema`) and `capture` (`part`: `window`, `files`, `editor`, `console`,
`toolbar`, `results`, `tables`, `branch`, `git`, `agent`, or any part name;
`scale` defaults to 2, which a book's 6-inch text block wants).

What keeps a figure the same every time:

- **Each shot runs in a fresh home**, offscreen, made and removed by
  `./studio`, so nothing you ran before is in the picture. That home is also
  `HOME` for the run, so New Project shows `~/.gbasic-studio/projects` and no
  path from your machine; git and your login are kept out, so no name appears.
- **The clock is pinned, in UTC**, because the Results pane prints when a run
  happened.
- **The whole script is checked before anything runs.** An unknown tool, a
  misspelt option, a file name that is not a plain `.png`, or a tool that would
  change the project (save, delete, rename) is refused with its line number
  and nothing is opened. A step that fails at run time stops the script there
  and says which line.

- **The fonts are pinned.** A shot sees only the two families Studio ships in
  `share/fonts/` — Noto Sans for the window, DejaVu Sans Mono for the code —
  so the host's fonts cannot reach the picture. The per-user Qt settings and
  syntax files are kept out the same way.

Two runs give byte-identical files, and so does a rerun that is offered this
machine's own fonts (the `shoot_run` tier checks both). Another machine with
the same Qt and FreeType should match; a different Qt can still move a pixel.
Needs a gBASIC with `qt.capture` (cac666c or later).

### The print theme

`"theme": "print"` in a `frame` draws the figure for a book printed in black
ink: light, and made of grays only, so turning it to grayscale changes nothing.
The selection is a light gray with black text rather than blue with white, and
the toolbar, drop-down, check-box and dock icons are Studio's own gray ones
rather than the platform's. `shoot_run` reads every pixel of a print figure's
chrome back and checks it is gray.

**The editor is gray too**, in a syntax theme of Studio's own
(`share/org.kde.syntax-highlighting/themes/studio-print.theme`): keywords bold
black, strings dark gray, comments italic and lighter. Every pixel of it is
checked as well. It needs a gBASIC whose editor takes a theme name (`ad1cb9dc`
or later). On an older one the print editor is KDE's Breeze Light, whose
comments, numbers and operators come out close to the same gray, and Studio
says so when the figure is made.

Text in a figure is antialiased in gray, never in colour: the pinned font
configuration says so, because a desktop set to subpixel antialiasing would
otherwise put coloured edges on every letter.

`print` is for figures only, and the Settings menu does not offer it.

## Studio as an MCP server

```sh
./studio mcp                      # a fresh home, offscreen, on stdin/stdout
./studio mcp - ~/src/myproject    # the same, with a folder open as a project
./studio mcp ~/.gbasic-studio     # in a home of your own, in a VISIBLE window
```

In a home of your own the window opens on your desktop and stays live while
the client works: you can watch it open files, move the caret and run
sections, and a run the client stopped waiting for finishes on screen by
itself. Closing the window ends the session. A fresh home is a figure's world
and stays offscreen; `QT_QPA_PLATFORM` overrides either.

`./studio mcp` serves Studio over the **Model Context Protocol** on stdio, so
an AI client can start Studio and use it: open files, put the caret in a
section, run it, read the results, and look at the window. To add it to Claude
Code:

```sh
claude mcp add gbasic-studio -- /path/to/gbasic-studio/studio mcp
```

Claude Desktop takes the same command in its `mcpServers` configuration
(`"command": "/path/to/gbasic-studio/studio", "args": ["mcp"]`).

- **The tools are the ones a shot script uses.** Studio's own tools (the reads
  the assistant has, and the acts behind the permission gate) plus the window
  verbs `open_samples`, `open_folder`, `caret_to`, `raise`, `open_window` and
  `capture`. `frame` is not one: the window is already open. `capture` returns
  the picture as a PNG **image**, at scale 1 unless asked, so the client sees
  what it did.
- **`shot_script` hands the session back as a script.** Every step that
  changed the window is recorded, and `./studio shoot` replays it into
  figures. In a fresh home the picture the client was shown and the figure the
  replay draws are the same bytes (the `mcp_session` tier checks it), because a
  fresh home is set up as a figure's is: the pinned fonts, the pinned clock and
  no host details.
- **Save, delete and rename are denied**, and not even listed. Start the
  server with `GBASIC_STUDIO_MCP_EXTERNAL=auto` to offer them. Your client's
  own per-tool approval is then the confirmation. Everything else (open, type,
  run) is Studio's to put back and runs without asking.
- **A run is waited for up to 30 seconds** (`GBASIC_STUDIO_MCP_WAIT` to
  change it). A longer one is answered as still running. It goes on, the
  window shows it finishing, and `run_state` and the output tools report it.
- **In a home of your own**, the session is saved when it ends, as the window
  saves it at close. Do not serve a home that an open Studio window is using:
  both write the same session at exit. A fresh home is removed afterwards;
  captures go to `<home>/captures/`.

It is **offscreen only** for now. The server waits on its input between
requests, so a visible window would not repaint while the AI works; watching
needs gBASIC to read stdin from inside the event loop. Tools only: no MCP
resources or prompts.

## Tests

```sh
tests/run_studio.sh           # 226 cases, headless; honours GBASIC / GBASIC_STDLIB
tests/run_studio_agent.sh     # 30 cases, headless AND offline — no network, no key
```

Golden-file based: a driver plus a `.out` holding expected stdout, compared
byte-for-byte. The suite builds the sibling gBASIC first if `GBASIC` points into
a source tree, so an interpreter change is what gets tested rather than a stale
binary. No tier needs a display: the window tiers run under
`QT_QPA_PLATFORM=offscreen`, and they SKIP cleanly on a gBASIC built without Qt.

## Layout

```
app/studio.bas     the window (Qt), and its own test modes
app/studio_cli.bas the headless lifecycle and navigation modes
lib/*.bas          the libraries — model, docs, sections, session, results, shell
tests/run_studio.sh
tests/drivers/     harness programs for the STU-2B/3/4/5A tiers
tests/studio/      goldens
tests/helpers/     a shell helper for the signal-escalation case
tests/shots/       the shot scripts the `shoot_run` tier replays
tests/mcp/         the request lines the `mcp_session` tier sends
share/             icons, licence texts, templates, samples, and the fonts a
                   book figure is drawn in (share/README.md)
docs/              design and phase records
```

Libraries resolve through `GBASIC_PATH="lib:$GBASIC_STDLIB"`. The entry point
lives in `app/` rather than at the root deliberately: gBASIC also searches the
*importing file's* directory recursively, so an entry beside `lib/` would find
every library twice and warn about it.

## What Studio uses from gBASIC

Studio drove a lot of the platform work, and consumes it rather than
reimplementing it: `source_outline` (structural sections), `try_decode` (reading
JSON that may be corrupt without raising), `process.start`/`poll`/`read`/`stop`
(running a section in a child), `--line-buffered` and `print to error` (getting
that child's output promptly and separably), `atomic_replace` (crash-safe
writes), `process.which` (finding an optional tool without risking the raise
that running a missing one causes), the `persist` and `filetree` libraries, and
the `qt` module for the window.

**Studio requires gBASIC 0.1.0-rc3 or later.** The floor is `process.which`,
and it cannot be probed around: an older interpreter also lacks `has_builtin`,
so there is no way to ask "do I have it?" without crashing — you cannot probe
for the prober. A build that is too old fails loudly at the first git
detection rather than degrading.

**Studio speaks gBASIC 1.0's names (2026-12-06).** The 1.0 sweep renamed
about ninety call sites here -- the caret and selection as `"caret"` and
`"selection"` properties, one `ui.event()` for every event verb, `timer.stop`,
`to_epoch(now())`, `file_modified`, `delete_tree`, `process.run`'s `ok`, and
pg's `username:` in the program a `.sql` cell becomes (the project file still
says `user`). Every old name is refused by gBASIC naming the new, so a gBASIC
from before the sweep cannot run Studio's window; the launcher asks for the
caret property at start and refuses one that lacks it. gBASIC's `--check`
found the builtin renames and none of the module verbs, so both were used.

## License

gBASIC Studio is **[Apache-2.0](LICENSE)**, throughout. One licence, no
dual-licensed parts, no contributor licence agreement — every source file
declares it with an SPDX identifier, and they all say the same thing.

    Copyright 2026 Matthew C. Tedder

That matches the half of gBASIC you build on. The language is
[dual-licensed](https://github.com/Solifugus/gbasic): Apache-2.0 for the
interpreter and most of the standard library, AGPL-3.0-or-later for the EDGAR
and spreadsheet-to-database libraries. Studio uses none of the AGPL ones.

Apache-2.0 here is a deliberate match rather than a default. Studio is meant to
be read and taken from — it is the largest gBASIC program there is, and the
house rule is that anything it grows which is *not* about Studio belongs in the
language's standard library instead. That has already happened more than once;
`process.which` exists because this repository's hand-rolled PATH walk was its
prototype. A copyleft licence here would have made that a one-way door.

**Nothing Studio writes into your files is covered by this.** The boilerplate
New Project creates, the statements the SQL builders insert, the `select` the
schema browser writes, the programs Studio generates to run a cell — those are
yours, under whatever licence you choose for your own project. The texts under
`share/licenses/` are data for that purpose and carry their own upstream
licensing; see [share/licenses/README.md](share/licenses/README.md).
The fonts in `share/fonts/`, used only to draw book figures, are Noto Sans (SIL
OFL 1.1) and DejaVu Sans Mono (the Bitstream Vera licence), shipped unmodified;
see [share/fonts/README.md](share/fonts/README.md).
