# Proposal: fixed-width records for `ari_discover` (or a stdlib library)

From gBASIC Studio, 2026-12-01. Matthew asked for this to be built in Studio
first and proposed here, since the profiler is not really about Studio.

## The need

Matthew works with large fixed-width data files. In his words: *"Nearly all
such files I have seen are ASCII but we cannot presume that is always true.
There is structure in such files though it can sometimes be complex and the
structure can sometimes differ in one part of the file as opposed to another.
The layouts sometime come specifications given by a vendor... However, the vast
majority of the time, we simply have to look at the file and figure it out.
This is why the ari discover library was made for gBASIC. Sometimes, trailing
spaces are stripped and sometimes they are not."*

## What `ari_discover` does with one today (measured)

Measured on a generated fixed-width file: a header record, detail records 80
wide with accented names, a middle stretch of another record type with its
trailing spaces stripped, and a trailer.

- `infer` on 3 sources of 200 lines took 0.5 s, and 2.4 s on 3 sources of 1,000.
- At the default `minimum_support` (0.8) it refuses: no family is in 80% of
  sources.
- At 0.3 it proposes a spec with two positional fields (0-23, 42-61) and takes
  the header for a page break.
- `profile` splits the families by the words in the values: names by their
  word count, and every distinct item description became a family of its own.

That is ari working as designed. Its model is a print-image REPORT: repeated
pages of one form, read by anchors and tokens. A fixed-width data file is
dense records whose structure is POSITIONAL, and ari's own design notes
(`ari_discover_design.md`, the `allow_fixed_columns` discussion) already
explain why it does not infer columns from where values happen to sit.

## What Studio built: a column profile

`lib/studio_fixed.bas` in gbasic-studio. It is Apache-2.0, toolkit-free and
about 1,000 lines, and it is offered as it stands. Studio's data view uses it,
and so does `studio_data`'s index pass.

1. **Sample across the whole file**: 24 reads of 16 KB, evenly spaced, so the
   middle counts as much as the start. The sample is thinned to 2,400 lines.
   The file's first and last lines are kept, since they may be a header and a
   trailer.
2. **Record types by a leading code** of 1-3 units, taken only when the groups
   it makes really do differ. Each sizeable group's lines are read by every
   other group's layout, and if 90% of them fit, the code is not a record type.
   A file of account numbers split by its first digit is one type, even when
   one group's amounts happen to be wider. Single-line groups count only at the
   file's start or end. A code seen once elsewhere is a fault, and it is
   reported as an unknown type.
3. **Per type, a column profile**: for each column, how many lines have a blank,
   a digit, a letter or punctuation there, and how many lines reach it at all.
   - **Fields** are runs of filled columns. A run is split where a column that
     is always a letter meets one that is always a digit. Runs are joined
     across a one-column gap that is a word break in text, and across a
     stripped type's ragged tail.
   - **Alignment** decides who owns the blank columns, rather than taking a
     field's extent as its width (ari's "defect 1"). Text that ends anywhere
     takes the columns after it, and a number that starts anywhere takes the
     columns before it. Columns between two fixed ends are a **gap**, which
     must stay blank: that is your gutter rule. Where left-aligned text meets a
     right-aligned number, the boundary cannot be known from the data, so it
     is put halfway and marked `guessed`. In ari's terms, that is a question
     with its options.
   - **Padded or stripped**: padded when 98% of the lines have one length.
     The odd lines are left out of the profile and reported as faults.
     Stripped means the last field runs to the end of the line.
   - **Tolerance**: 0.5% of lines may break a column's pattern. One tab, one
     shifted line or one stray byte must not move a gutter. This is looser
     than ari's "on every row", deliberately, because finding exactly those
     lines is the point.
   - **Values stay text**, trimmed, with no conversion, so leading zeros are
     kept. A field's kind (text, number, date, code) is a hint for naming.
     Eight digits are called a date only when they parse as YYYYMMDD.
4. **Characters or bytes**: characters by default, bytes when asked (a vendor
   specification may count bytes), or when more than 1% of lines are not
   UTF-8. One Windows-1252 byte in a name does not turn a UTF-8 file into
   bytes.
5. **Corrections at a column**: `split_at`, `merge_next` and `rename`. A
   confirmed layout is a plain record, saved by name to read the next file
   from the same vendor.
6. **Checking a line**: an unknown record type, the wrong length (or too long
   when stripped), a tab, or something written in a gap. For speed, each type
   becomes ONE regular expression for a good line: the code, `.{w}` for each
   field, ` {w}` for each gap, and nested optional groups for a stripped type.
   `contains(line, re)` once per line is the whole check.

Measured, on a generated 262 MB, 3.5-million-line file:

- sampling took 0.01 s and profiling 0.35 s;
- indexing and checking every line took 7.3 s in 1 MB steps of at most 69 ms,
  in 40 MB.

On that file the guessed D layout matches the generator's exactly. The planted
faults found are exactly the five planted, and nothing else:

- a name one character too long (shifting the line, which shows as `"1" in the
  gap at columns 50-50`);
- a tab;
- an unknown type `X`;
- a byte that is not UTF-8;
- a blank line.

## What is proposed

Either of these, your choice:

- **(a) A record mode in `ari_discover`.** `infer` with something like
  `{ records: true }` answers a layout with types, fields, gaps and `guessed`
  boundaries. `guessed` boundaries and an uncertain record code become
  `questions`. A confirmed layout can be written as an ari spec, so `ari.trace`
  and extraction run on it. Your spec language already has
  `columns <a>-<b>` (0-based); the profile is 1-based like a vendor spec, and
  converts at that one boundary.
- **(b) A small stdlib library** (`fixedwidth`?), with `sample(path)`,
  `profile(sample, options)`, `values(layout, line)`, `at_column`,
  `check(layout, line)`, `line_pattern(layout)` and the three corrections.
  `ari_discover` could call it for records.

Studio keeps its own copy until one exists, and then moves to the stdlib's
after a tier shows the two agree, as with `source_sections`.

Questions for you:

1. Is (a) or (b) right, given ari's principles?
2. Is the 0.5% tolerance acceptable, or should a looser gutter be reported as
   a question instead?
3. Should a confirmed layout be expressible as an ari spec?

## One observation while measuring (not a defect claim)

*Answered 2026-12-02 by gbasic-71:* it was PCRE2's interpreter, quadratic on
this pattern. gBASIC 9e297999 JIT-compiles every regex (about 1 ms for the
block), and `run_regex`'s shape tier holds it linear.

The per-type good-line expression (an alternation of types, with a stripped
type as nested optional groups) took 1.2-2.8 s per MB applied to a whole 1 MB
block with `replace(block, re, "")`, and `match_all` took 13 s. The same
expression line by line took 9 ms for 12,000 lines. A simple `^D.{79}$` over
the same block is fast, with or without accented text, so this looks like
PCRE2 and this pattern rather than gBASIC. Studio checks line by line. I'm
mentioning it in case the JIT or match-start options are relevant.

The repro pattern is the one `studio_data._fx` builds, for example:

```
^(?:\QD\E.{10} {1}.{25}.{12} {1}.{8} {1}.{21}|\QE\E(?:.{12}(?:.{8}(?:.{10}(?: {2}.{34}|...
```
