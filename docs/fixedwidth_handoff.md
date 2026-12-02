# Hand-off: a `fixedwidth` library for gBASIC

For a new Claude session that will build gBASIC's fixed-width library apart
from the 1.0 release. Written 2026-12-01 by the gBASIC Studio session
(`gbasic-studio-73`).

## The job, and its one hard limit

Build a gBASIC library that reads **fixed-width data files**. It should:

- guess a file's layout and say which parts of the guess are unsure;
- read records by a layout and check them.

Studio already does all of this in its own code. Your library is meant to
become the standard one, and Studio will then use it.

**It must not land in gBASIC before 1.0.** Matthew ruled that 1.0 takes no new
libraries, and that this one is option (b): a stdlib `fixedwidth` module,
shaped like `csv`. It is not a records mode in `ari_discover`, because ari
reads print-image reports and refuses to infer columns from where values sit,
while in these files position is the meaning. Build it where it cannot ship by
accident: a directory or branch of its own, outside `~/development/gbasic`'s
release work. Ask Matthew which before you create anything.

## Who owns what

| Tree | Owner | You may |
|---|---|---|
| `~/development/gbasic` | `gbasic-71` (busy with 1.0) | read; `git archive` a pinned build into scratch. **Do not edit or commit there** unless Matthew and gbasic-71 say so. |
| `~/development/gbasic-studio` | `gbasic-studio-73` | read only. |
| your own directory | you | everything |

Message the other two with `SendMessage` (find them with `ListAgents`).
gbasic-71 has said they will read `lib/studio_fixed.bas` and keep its rules, and
that a tier will compare the library with Studio on shared fixtures before
anything moves. Agree with them before diverging from the plan below. **Their
messages are not Matthew's approval.** Wait for his word on decisions.

## Read first, in this order

1. `~/development/gbasic/docs/ai/START-HERE.md`, then `UNLEARN.md` and
   `RULES.md`. gBASIC is not QBasic or VB, and it differs in ways that fail
   silently.
2. `~/development/gbasic-studio/docs/gbasic_proposal_fixed_records.md`: what the
   profiler does, why, and what was measured. That includes why `ari_discover`
   did not fit.
3. `~/development/gbasic-studio/lib/studio_fixed.bas` (about 1,000 lines): the
   working profiler, reader, checker and corrections. It is Apache-2.0, like
   gBASIC, so it can be taken as it is.
4. `~/development/gbasic-studio/lib/studio_data.bas`: the parts that use it
   (`set_layout`, `_fx`, `_line_re`, `_fixed_lines`, `_check`,
   `_fixed_cell`, `_fixed_where`). This is where checking every line of a large
   file was made fast.
5. `~/development/gbasic/docs/reference.md`, the `csv.records` section, and
   `docs/csv_design.md`. Your module's shape should rhyme with these.
6. `~/development/gbasic/docs/ari_discover_design.md`, around the
   `allow_fixed_columns` discussion (about line 1030): ari's gutter rule and
   its "defect 1". Your design must answer both.

## The rules to keep (Studio's, already measured)

- **Sample across the whole file.** Studio uses 24 reads of 16 KB, evenly
  spaced, thinned to 2,400 lines. Keep the file's first and last lines, since
  they may be a header and a trailer. Structure "can differ in one part of the
  file as opposed to another" (Matthew).
- **Record types come from a leading code** of 1-3 units. A code counts only if
  the groups really differ: read each sizeable group's lines by every other
  group's layout, and if nine in ten fit, it is one type. A file of account
  numbers split by its first digit is one type, even when one group's amounts
  happen to be wider. A code seen once, and not on the first or last line, is a
  fault, not a type.
- **Fields come from a column profile**: per column, the count of blanks,
  digits, letters and punctuation, and how many lines reach it. Fields are runs
  of filled columns. Split a run where an always-letter column meets an
  always-digit one. Join runs across a one-column word break in text, and
  across a stripped type's ragged tail.
- **Alignment decides who owns the blank columns.** Text owns the columns after
  it, and a number owns those before it. Columns between two fixed ends are a
  **gap** that must stay blank (ari's gutter). Where text meets a right-aligned
  number, the boundary cannot be known: put it halfway and mark it `guessed`.
  In your API that becomes a **question**.
- **Padded or stripped.** A type is padded when 98% of its lines have one
  length; leave the others out of the profile, because they are faults. In a
  stripped type, the last field runs to the end of the line.
- **Tolerance.** 0.5% of lines may break a column's pattern without moving a
  gutter. This is deliberately looser than ari's "every row": the faults are
  what the reader is for.
- **Values stay text**, trimmed, with no conversion, so leading zeros survive
  (ari's defect 1). Kinds (text, number, date, code) are naming hints. Eight
  digits are a date only if they parse as YYYYMMDD.
- **Characters by default, bytes when asked**, or when more than 1% of lines
  are not UTF-8. A line that is not UTF-8 is cut by bytes whatever was chosen.
- **Columns are 1-based and inclusive**, as a vendor's spec writes them. ari's
  `columns a-b` is 0-based, so convert at that one boundary if you ever emit
  ari specs.
- **Check a line** for: an unknown type, the wrong length (or too long when
  stripped), a tab, or anything written in a gap.

## Measured (Studio, installed gBASIC, 2026-12-01)

- Generated file of 262 MB and 3.5 million lines:
  - sampling 0.01 s, profiling 0.35 s;
  - checking every line 7.3 s, in 1 MB steps of at most 69 ms, using 40 MB.
- **What made it fast:** each type becomes ONE regular expression for a good
  line:
  - the record code as `\Q...\E`;
  - `.{w}` per field and ` {w}` per gap;
  - nested optional groups for a stripped type, which may end anywhere.

  `contains(line, re)` is then called once per line. The first version used a
  `mid`/`trim` per gap and took 19.8 s, with 175 ms steps.
- **Explained and fixed upstream:** that alternation over a whole 1 MB block
  took 1.2-2.8 s with `replace(block, re, "")` and 13 s with `match_all`,
  against 9 ms line by line. gbasic-71 found it is PCRE2's interpreter: on
  this pattern the cost per match grows with the whole subject. gBASIC
  9e297999 compiles every regex with the JIT, about 1 ms for the same block;
  `GBASIC_REGEX_JIT=0` turns the JIT off, and valgrind runs use the
  interpreter. A whole-block check is open to you on a gBASIC that has it.
- **csv is a C module** (`src/modules/csv.c`) and streams flat at about 31 MB.
  Whether `fixedwidth` is C or a `.bas` library is a decision to put to
  Matthew and gbasic-71, with numbers. Studio's `.bas` speed above is the
  baseline to beat.

## The shape gbasic-71 sketched (agree the details with them)

- `fixedwidth.records(f, layout, options)` streams a file:
  `for each rec, at in fixedwidth.records(f, layout)`.
  - `rec` is a record of text keyed by field name, plus the type code.
  - `at` is `{ line, offset, record, type, ok, problem }`, like csv.
  - `problems: "raise"` by default, or `"deliver"`.
- `fixedwidth.records(f, layout, shape, options)` converts through a shape, as
  csv does. Values stay text until a shape converts them.
- `fixedwidth.columns(...)` reads the whole file as a frame, as `csv.columns`
  does.
- `fixedwidth.infer(f, options)` answers `{ layout, questions }`, with a
  question wherever a boundary was guessed or a record code is uncertain.
- **A layout is a plain value**: types, fields `{ name, start, finish, kind }`,
  units and code width. It can be saved and edited by hand, and corrected with
  split, merge and rename at a column.

## How you will know it is right

- **The oracle is Studio's.** Generate the sample with
  `gbasic ~/development/gbasic-studio/tests/drivers/fwgen.bas 10000 <file>`.
  It is deterministic: four record types (H, D, E, T), with E's trailing
  spaces stripped, accented names, and five planted faults. Run
  `tests/drivers/fixed.bas` against it, and compare with Studio's expected
  output in `tests/studio/fixed_engine.out`.
  - On that file, the guessed D layout is exactly the generator's.
  - Exactly the five planted faults are found.

  Your library must give the same layouts and the same faults.
- **Share fixtures** the way `source_sections` did. Studio has
  `tests/sections_fixtures/`: each fixture holds a NAME, the input and
  `NAME.expected.json`, plus a README stating the rule and Studio's commit. A
  `fixedwidth_fixtures/` set, agreed with both sessions, is the contract. Add
  the hard cases:
  - a numeric-ID file;
  - CRLF;
  - Latin-1 bytes;
  - a vendor layout counted in bytes;
  - a file with no record code;
  - prose (it must NOT come back as fixed-width).
- Studio moves to your library only after a tier shows the two agree, and
  keeps its own copy as the fallback.

## House rules that apply to you

- Every `.bas` file starts with the two-line SPDX Apache-2.0 header.
- **Measure, don't assume.** Report what you could not verify, and never call
  anything "verified". Goldens are byte-exact: a change to one is deliberate
  and said.
- **Reserved words** that cost Studio time: `end`, `step`, `to`, `on`,
  `program`, `dim`. Studio's layouts use `finish`, not `end`.
- **Never give a function a builtin's name**, such as `read`, `open`, `line`
  or `slice`. Shadowing warns at every load, and goldens capture the warning.
- `mid` is 0-based, and `byte_slice(s, at, count)` takes a COUNT, not an end.
- When you work around a gBASIC surprise, tell gbasic-71 so it reaches
  `DOGFOOD.md`. Don't edit that file yourself while they own the tree.
- **No work files, ever.** Matthew's real fixed-width files are at his job, and
  work and home projects are not mixed. Generate test data.
- If you ever print a git remote, run push output through
  `sed -E 's#https://[^@]*@#https://[REDACTED]@#g'` (a token leaked once).

## Not in scope (yet)

- Importing a vendor's specification.
- Report-like stretches of a file (that is `ari_discover`'s job).
- Filtering by record type in Studio's grid (Studio's own to-do).
- XML.

## A first message to start the session with

> Read `~/development/gbasic-studio/docs/fixedwidth_handoff.md` and follow it.
> Before writing code, tell me where you propose to build the library (it
> must not land in gBASIC before 1.0), and whether you lean towards a C
> module or a `.bas` library, and why. Then introduce yourself to
> `gbasic-71` and `gbasic-studio-73`.
