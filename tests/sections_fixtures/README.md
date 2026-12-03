# Sections: the shared oracle

**Since 2026-12-02 Studio's sections ARE gBASIC's `source_sections`** (installed
gBASIC 0.12.0+036fb19b, which gave all 14 answers below byte for byte).
Studio's own derivation was removed then; these files are the contract the
builtin is held to on both sides, and `sections_fixtures.bas write` now
regenerates them FROM the builtin -- only for a rule change agreed with
gBASIC, naming both commits here.

Generated from **gBASIC Studio 9846586** (`lib/studio_sections.bas`'s
`derive` is unchanged since 5923275), by
`tests/drivers/sections_fixtures.bas write tests/sections_fixtures`. Added
2026-12-01, generated from the same code: `prose_after_the_error`, whose error
stops the parser before the paragraph below it, so only the scan past the
error finds that paragraph. It was missing from the first 13, which all still
passed with the scan switched off; gBASIC's generated tier caught that. This
fixture fails without the scan, measured in Studio's own derive.

Each `NAME.bas` is a document. `NAME.expected.json` holds the sections Studio
derives for it, in the fields agreed with gBASIC for `source_sections(text)`.
They are copied by hand into gBASIC's tree, which never reads this one. When
the rule changes here, the files are regenerated deliberately and this line
names the new commit.

## The rule

The scope nodes come from `source_outline`. When a file has exactly one
top-level `program`, its wrapper is dropped: its direct children are scope
nodes with ancestry `program:<name>`, and everything outside it is `top`.

- **A declaration is always a section of its own.** The kinds are `program`,
  `library`, `function`, `modifier`, `server`, `window`, `database`, `sql` and
  `shape`.
- **Every other run of scope nodes is one `statements` section.** A compound
  statement is a single node, so it is never split.
- **A statements run is split** by a declaration, or by a prose run that starts
  between two of its statements.
- **A prose run** is consecutive `''` lines within one non-trailing comment. A
  plain `'` line ends a run.
- **Nothing else splits a run:** not blank lines, not plain comments, not
  trailing comments.
- **Prose belongs to no section.**
- **A step break** is a prose run whose text is exactly `---`. A `'' ---`
  directly followed by more `''` lines is one paragraph, so it is not a break.
- **A text that does not parse** has no sections. Prose past the last comment
  the parser read is found by scanning the text.

## The fields

```
{ ok, diagnostics, sections, prose }
```

- `ok` and `diagnostics` are `source_outline`'s, in its own shape.
- Each `sections[]` entry has:
  - `kind`: `"statements"` or the outline's declaration kind;
  - `name`: the declaration's name, or `null`;
  - `ancestry`: `"top"` or `"program:<name>"`;
  - `start_line`, `start_column`, `end_line`, `end_column`: 1-based;
  - `start_offset`, `end_offset`: bytes, ending at the last statement, not
    after its newline;
  - `member_kinds`: the outline kinds of its nodes, in order;
  - `step_break`;
  - `header_fp` and `body_fp`: Studio's `_norm_hash` values. gBASIC includes
    them only if it matches these.
- Each `prose[]` entry is `{ start_line, end_line, text }`. `text` is the
  run's lines, each with its indentation, then `''` and one following space,
  removed. It is raw: a lesson's `@` markers are left as written.

Not here, because it is Studio's own: section ids, reattachment across edits,
persistence, and how a lesson's markers are shown.
