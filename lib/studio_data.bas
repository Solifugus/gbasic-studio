' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_data — a LARGE data file, inspected and fixed without holding it
' (Matthew's design, 2026-12-01: "a text view tailored for large data
' files", for the 193 MB tab-delimited files he finds parsing faults in).
'
' A data file is not code. It is read a WINDOW at a time, never whole: one
' pass notes the byte offset of every `block_lines()`-th line, and a line is
' then read with `read_at` from the block holding it -- the shape
' `studio_table.from_export_file` gave the table grid. Measured on a
' generated 207 MB, 3.5-million-line file: the pass is 8.7 s in 1 MB steps of
' at most 57 ms each, in 40 MB, so it runs on the window's timer
' (`index_step`) and the first rows are there before it ends.
'
' The SAME pass finds what will not parse (`problems`): a row whose field
' count is not the expected one, an unbalanced quote, bytes that are not
' UTF-8, a carriage return inside a line, a blank line, no line end at the
' end. Cheap where it can be: a 1 MB block with no quote, no CR and valid
' UTF-8 cannot hold a line failing those, so only the field count is asked
' of every line.
'
' EDITING IS AN OVERLAY: `set_line` records a line's new text; `line` answers
' it; `save` streams the original through to a temporary file beside it with
' the edited lines swapped in, and `atomic_replace`s it over the original. A
' 193 MB file with three fixed rows costs three rows of memory, and a crash
' mid-save leaves the original whole. Line ends are kept: a CRLF file is
' written CRLF.
'
' Toolkit-free; the window is `app/studio.bas`'s. Line numbers are FILE lines,
' 1-based; a header, when there is one, is line 1.

library studio_data

    function block_lines()
        return 256
    end function

    ' How much one `index_step` reads: one window tick's worth (measured).
    function step_bytes()
        return 1000000
    end function

    ' At most this many problems are kept; past it they are counted. A file
    ' whose every row is wrong (the wrong delimiter chosen) should come back
    ' as a number, not as a list of millions.
    function problem_cap()
        return 10000
    end function

    function block_cache()
        return 8
    end function

    ' ---- opening: what kind of file this is --------------------------------

    ' The candidates, in the order they are preferred on a tie.
    function delimiters()
        return ["\t", ",", "|", ";"]
    end function

    function delimiter_name(d)
        if d = "" then
            return "none (one column)"
        end if
        if d = "\t" then
            return "tab"
        end if
        if d = "," then
            return "comma"
        end if
        if d = "|" then
            return "pipe"
        end if
        if d = ";" then
            return "semicolon"
        end if
        return d
    end function

    ' Open a file for viewing: its size, line ends and a GUESS at its shape,
    ' from its first 64 KB. Nothing is indexed yet; `index_step` does that.
    ' Returns a source record, or one with `ok: false` and `why`.
    function open_data(path)
        f{file} = path
        if not exists(f) then
            return { ok: false, why: "data-missing", path: path }
        end if
        size = file_size(f)
        head = read_at(f, 0, 65536)
        crlf = contains(head, "\r\n")
        lines = split(replace(head, "\r\n", "\n"), "\n")
        if count(lines) > 1 and size > 65536 then
            ' The last line of the sample is probably cut short.
            lines = studio_data._except_last(lines)
        end if
        sample = []
        for each ln in lines
            if ln != "" and count(sample) < 50 then
                sample = append(sample, ln)
            end if
        end for
        d = studio_data.sniff_delimiter(sample)
        src = { ok: true, why: "", path: path, size: size, crlf: crlf,
                delim: d, quote: "\"", header: false, cols: [], expected: 0,
                offsets: [], lines: 0, pos: 0, carry: "", done: false,
                ends_with_newline: true,
                problems: [], more_problems: 0, plines: {}, edits: {}, cache: [] }
        src = studio_data.set_shape(src, d, studio_data.sniff_header(sample, d))
        return src
    end function

    ' The delimiter that splits the sample most CONSISTENTLY: the same count
    ' on most lines, and more fields beats fewer. Tab wins a tie, being the
    ' least likely inside a value. A sample no candidate splits answers "",
    ' one column.
    function sniff_delimiter(sample)
        best = ""
        best_score = 0
        for each d in studio_data.delimiters()
            counts = {}
            for each ln in sample
                k = string(studio_data._count_of(ln, d))
                counts[k] = default(counts[k], 0) + 1
            end for
            top = 0
            top_k = 0
            for each k in keys(counts)
                if counts[k] > top then
                    top = counts[k]
                    top_k = number(k)
                end if
            end for
            if top_k > 0 then
                score = top * 100 + top_k
                if score > best_score then
                    best_score = score
                    best = d
                end if
            end if
        end for
        return best
    end function

    ' A header when the first line's fields hold no number and some column
    ' below does: names over values. A file of words only says nothing either
    ' way, and is read without one; the window lets a person say otherwise.
    function sniff_header(sample, d)
        if count(sample) < 2 then
            return false
        end if
        first = studio_data.split_fields(sample[0], d, "\"")
        for each v in first
            if studio_data._numberish(v) then
                return false
            end if
        end for
        i = 1
        while i < count(sample) and i < 20
            for each v in studio_data.split_fields(sample[i], d, "\"")
                if studio_data._numberish(v) then
                    return true
                end if
            end for
            i = i + 1
        end while
        return false
    end function

    ' Say what the file is: the delimiter and whether line 1 is a header. The
    ' column names follow (the header's, or Column 1..N), and the expected
    ' field count. Changing either after indexing re-indexes, since every
    ' field-count problem depends on both.
    function set_shape(src, delim, header)
        src.delim = delim
        src.header = header
        f{file} = src.path
        head = read_at(f, 0, 65536)
        first = split(replace(head, "\r\n", "\n"), "\n")[0]
        names = studio_data.split_fields(first, delim, src.quote)
        src.expected = count(names)
        if not header then
            names = []
            i = 0
            while i < src.expected
                names = append(names, "Column " + string(i + 1))
                i = i + 1
            end while
        end if
        src.cols = names
        return studio_data._restart(src)
    end function

    function _restart(src)
        src.offsets = []
        src.lines = 0
        src.pos = 0
        src.carry = ""
        src.done = false
        src.problems = []
        src.more_problems = 0
        src.plines = {}
        src.cache = []
        return src
    end function

    ' ---- indexing, a step at a time -----------------------------------------

    ' Read the next `step_bytes()` and index the lines in them. Returns the
    ' source; `done` says the file is indexed. Safe to call when done.
    function index_step(src)
        if src.done then
            return src
        end if
        f{file} = src.path
        n_read = default(src["step"], studio_data.step_bytes())
        start = src.pos - byte_count(src.carry)
        chunk = src.carry + read_at(f, src.pos, n_read)
        src.pos = src.pos + n_read
        last = src.pos >= src.size
        lines = split(chunk, "\n")
        src.carry = ""
        upto = count(lines)
        if not last then
            src.carry = lines[upto - 1]
            upto = upto - 1
        else
            ' A file ending in "\n" splits into a last empty piece, which is
            ' not a line; one that does not end so has its last line there.
            if lines[upto - 1] = "" then
                upto = upto - 1
            else
                src.ends_with_newline = false
            end if
        end if
        q = contains(chunk, src.quote)
        ' A CR that ENDS a line is a CRLF file's line end, not a problem;
        ' only one inside a line is.
        cr = studio_data._count_of(chunk, "\r") > studio_data._count_of(chunk, "\r\n")
        u8 = valid_utf8(chunk)
        ' THE COMMON CASE INLINE: a line with the right number of
        ' delimiters, in a block where no quote, CR or bad byte can be, is
        ' fine, and costs a `replace` and two counts. Only a line that is not
        ' goes through `_check` -- a call per line doubled the pass (measured,
        ' 8.7 s to 15.9 s on 207 MB).
        simple = not q and not cr and u8
        d = src.delim
        want = src.expected - 1
        bl = studio_data.block_lines()
        nl = src.lines
        next_off = bl - (nl - floor(nl / bl) * bl)
        if next_off = bl then
            next_off = 0
        end if
        at = start
        i = 0
        while i < upto
            raw = lines[i]
            if next_off = 0 then
                src.offsets = append(src.offsets, at)
                next_off = bl
            end if
            next_off = next_off - 1
            nl = nl + 1
            ok = simple and raw != "" and raw != "\r"
            if ok and d != "" then
                ok = byte_count(raw) - byte_count(replace(raw, d, "")) = want * byte_count(d)
            end if
            if not ok then
                ln = raw
                if src.crlf and right(ln, 1) = "\r" then
                    ln = left(ln, len(ln) - 1)
                end if
                src = studio_data._check(src, nl, ln, q, cr, u8)
            end if
            at = at + byte_count(raw) + 1
            i = i + 1
        end while
        src.lines = nl
        if last then
            src.done = true
            if not src.ends_with_newline then
                src = studio_data._problem(src, src.lines, "no-line-end", "the file's last line has no line end")
            end if
        end if
        return src
    end function

    function _check(src, n, ln, q, cr, u8)
        if ln = "" then
            return studio_data._problem(src, n, "blank", "a blank line")
        end if
        if src.delim != "" then
            k = studio_data._count_of(ln, src.delim) + 1
            if q and contains(ln, src.quote) then
                ' Quoted values may hold the delimiter: count fields properly.
                k = count(studio_data.split_fields(ln, src.delim, src.quote))
            end if
            if k != src.expected then
                src = studio_data._problem(src, n, "fields", string(k) + " fields, expected " + string(src.expected))
            end if
        end if
        if q and contains(ln, src.quote) then
            if studio_data._count_of(ln, src.quote) - floor(studio_data._count_of(ln, src.quote) / 2) * 2 = 1 then
                src = studio_data._problem(src, n, "quote", "an unbalanced " + src.quote)
            end if
        end if
        if cr and contains(ln, "\r") then
            src = studio_data._problem(src, n, "cr", "a carriage return inside the line")
        end if
        if not u8 and not valid_utf8(ln) then
            src = studio_data._problem(src, n, "encoding", "bytes that are not UTF-8, from byte " + string(first_invalid_utf8(ln) + 1))
        end if
        return src
    end function

    function _problem(src, line, kind, detail)
        if count(src.problems) >= studio_data.problem_cap() then
            src.more_problems = src.more_problems + 1
            return src
        end if
        src.problems = append(src.problems, { line: line, kind: kind, detail: detail })
        if not has(src.plines, string(line)) then
            src.plines[string(line)] = kind
        end if
        return src
    end function

    ' How far: { lines, percent, done }.
    function progress(src)
        p = 100
        if src.size > 0 and not src.done then
            p = floor(src.pos * 100 / src.size)
        end if
        return { lines: src.lines, percent: p, done: src.done }
    end function

    ' ---- reading a line -------------------------------------------------------

    ' File line `n` (1-based) as text, the overlay's when it was edited, with
    ' no line end. Answers { src, text, edited } -- the source because the
    ' block cache lives on it. `nothing` text for a line not indexed yet.
    function line_text(src, n)
        key = string(n)
        if has(src.edits, key) then
            return { src: src, text: src.edits[key], edited: true }
        end if
        if n < 1 or n > src.lines then
            return { src: src, text: nothing, edited: false }
        end if
        b = floor((n - 1) / studio_data.block_lines())
        got = studio_data._block(src, b)
        src = got.src
        t = got.lines[(n - 1) - b * studio_data.block_lines()]
        return { src: src, text: t, edited: false }
    end function

    function _block(src, b)
        for each c in src.cache
            if c.b = b then
                return { src: src, lines: c.lines }
            end if
        end for
        f{file} = src.path
        start = src.offsets[b]
        upto = src.pos - byte_count(src.carry)
        if b + 1 < count(src.offsets) then
            upto = src.offsets[b + 1]
        end if
        if src.done then
            if b + 1 >= count(src.offsets) then
                upto = src.size
            end if
        end if
        raw = split(read_at(f, start, upto - start), "\n")
        out = []
        for each r in raw
            if count(out) < studio_data.block_lines() then
                if src.crlf and right(r, 1) = "\r" then
                    r = left(r, len(r) - 1)
                end if
                out = append(out, r)
            end if
        end for
        cache = [{ b: b, lines: out }]
        for each c in src.cache
            if count(cache) < studio_data.block_cache() then
                cache = append(cache, c)
            end if
        end for
        src.cache = cache
        return { src: src, lines: out }
    end function

    ' Where line `n` starts in the file, in bytes -- the status line's offset.
    ' Exact for a block's first line; for the rest, the block is read.
    function offset_of(src, n)
        b = floor((n - 1) / studio_data.block_lines())
        if b >= count(src.offsets) then
            return { src: src, offset: -1 }
        end if
        got = studio_data._block(src, b)
        src = got.src
        at = src.offsets[b]
        i = 0
        while i < (n - 1) - b * studio_data.block_lines()
            at = at + byte_count(got.lines[i]) + 1
            if src.crlf then
                at = at + 1
            end if
            i = i + 1
        end while
        return { src: src, offset: at }
    end function

    ' ---- find ---------------------------------------------------------------

    ' `re` MUST BE MULTI-LINE (the "m" flag, as `studio_find.compile` makes a
    ' regular expression): a block is first tested whole, and the block test
    ' must never be stricter than the line test -- without "m" a `^` matches
    ' only at a block's start, and lines below it would be passed over.
    '
    ' The next line after `from_line` (or the one before it, `backward`)
    ' whose text matches `re`, wrapping round the end when `wrap` -- a line
    ' number, or 0 for none. A block at a time: one regex pass over a block's
    ' joined text (in C) passes over the whole block when nothing in it
    ' matches, and only a block that matches is walked line by line. An
    ' edited line is searched as edited. Indexed lines only.
    ' Answers { src, line, wrapped }.
    function find_line(src, re, from_line, backward, wrap)
        r = studio_data._find_span(src, re, from_line, backward)
        src = r.src
        if r.line > 0 or not wrap then
            return { src: src, line: r.line, wrapped: false }
        end if
        edge = 0
        if backward then
            edge = src.lines + 1
        end if
        r = studio_data._find_span(src, re, edge, backward)
        return { src: r.src, line: r.line, wrapped: r.line > 0 }
    end function

    function _find_span(src, re, from_line, backward)
        bl = studio_data.block_lines()
        nb = count(src.offsets)
        if nb = 0 then
            return { src: src, line: 0 }
        end if
        b = floor((from_line - 1) / bl)
        if from_line < 1 then
            b = 0
        end if
        if b >= nb then
            b = nb - 1
        end if
        stepb = 1
        if backward then
            stepb = -1
        end if
        ' The blocks holding an edited line, which must be searched as
        ' edited whatever their bytes on disk say.
        edited = {}
        for each k in keys(src.edits)
            edited[string(floor((number(k) - 1) / bl))] = true
        end for
        f{file} = src.path
        while b >= 0 and b < nb
            ' THE BLOCK'S BYTES FIRST, unsplit: one regex pass in C, and a
            ' block nothing in it matches costs only its read. Splitting
            ' every block into lines first cost 9.8 s for a whole 207 MB
            ' scan (measured). CRLF read as LF so `$` means a line's end.
            look = has(edited, string(b))
            if not look then
                start = src.offsets[b]
                upto = src.size
                if b + 1 < nb then
                    upto = src.offsets[b + 1]
                end if
                raw = read_at(f, start, upto - start)
                if src.crlf then
                    raw = replace(raw, "\r\n", "\n")
                end if
                look = contains(raw, re)
            end if
            if look then
                got = studio_data._block(src, b)
                src = got.src
                ls = got.lines
                i = 0
                if backward then
                    i = count(ls) - 1
                end if
                while i >= 0 and i < count(ls)
                    n = b * bl + i + 1
                    t = ls[i]
                    key = string(n)
                    if has(src.edits, key) then
                        t = src.edits[key]
                    end if
                    ok = n <= src.lines
                    if backward then
                        ok = ok and n < from_line
                    else
                        ok = ok and n > from_line
                    end if
                    if ok and contains(t, re) then
                        return { src: src, line: n }
                    end if
                    if backward then
                        i = i - 1
                    else
                        i = i + 1
                    end if
                end while
            end if
            b = b + stepb
        end while
        return { src: src, line: 0 }
    end function

    ' ---- fields -------------------------------------------------------------

    ' A line's fields. A quoted field may hold the delimiter, and `""` inside
    ' one is a quote; an unbalanced quote runs to the end of the line, which
    ' is what a parser that failed on it saw. No delimiter: one field.
    function split_fields(ln, d, qc)
        if d = "" then
            return [ln]
        end if
        if not contains(ln, qc) then
            return split(ln, d)
        end if
        out = []
        cur = ""
        inq = false
        n = len(ln)
        i = 0
        while i < n
            ch = mid(ln, i, 1)
            if inq then
                if ch = qc then
                    if i + 1 < n and mid(ln, i + 1, 1) = qc then
                        cur = cur + qc
                        i = i + 1
                    else
                        inq = false
                    end if
                else
                    cur = cur + ch
                end if
            else
                if ch = qc and cur = "" then
                    inq = true
                else if ch = d then
                    out = append(out, cur)
                    cur = ""
                else
                    cur = cur + ch
                end if
            end if
            i = i + 1
        end while
        out = append(out, cur)
        return out
    end function

    ' Which field a column (1-based, in codepoints) of a RAW line is in, from
    ' 0 -- what the status line names as the cursor moves along a line.
    function field_at(ln, d, qc, column)
        if d = "" then
            return 0
        end if
        k = 0
        inq = false
        i = 0
        n = len(ln)
        while i < column - 1 and i < n
            ch = mid(ln, i, 1)
            if ch = qc then
                inq = not inq
            else if ch = d and not inq then
                k = k + 1
            end if
            i = i + 1
        end while
        return k
    end function

    ' A field written back into a line: quoted only when it has to be -- when
    ' it holds the delimiter, the quote or a line break -- with a quote
    ' doubled, as a delimited file spells it.
    function quote_field(v, d, qc)
        if contains(v, d) or contains(v, qc) or contains(v, "\n") or contains(v, "\r") then
            return qc + replace(v, qc, qc + qc) + qc
        end if
        return v
    end function

    ' A row's line with field `k` (from 0) replaced.
    function with_field(ln, d, qc, k, value)
        fs = studio_data.split_fields(ln, d, qc)
        while count(fs) <= k
            fs = append(fs, "")
        end while
        fs[k] = value
        out = []
        for each v in fs
            out = append(out, studio_data.quote_field(v, d, qc))
        end for
        return join(out, d)
    end function

    ' ---- editing, as an overlay -----------------------------------------------

    function set_line(src, n, text)
        src.edits[string(n)] = text
        return src
    end function

    function revert_line(src, n)
        e = {}
        for each k in keys(src.edits)
            if k != string(n) then
                e[k] = src.edits[k]
            end if
        end for
        src.edits = e
        return src
    end function

    function edited_count(src)
        return count(keys(src.edits))
    end function

    ' Write the edits: the original streamed through to a temporary file
    ' beside it, the edited lines swapped in, then renamed over the original
    ' in one step. Line ends as the file had them; a last line without one
    ' stays without one. Returns { ok, src, why, written } -- the source
    ' re-opened, since every offset after the first edit may have moved.
    function save(src)
        if studio_data.edited_count(src) = 0 then
            return { ok: true, src: src, why: "data-nothing-to-save", written: 0 }
        end if
        f{file} = src.path
        tmp = src.path + ".gbstudio-save"
        t{file} = tmp
        write(t, "")
        eol = "\n"
        if src.crlf then
            eol = "\r\n"
        end if
        chunk = []
        n = 0
        for each raw in f
            n = n + 1
            ln = raw
            if src.crlf and right(ln, 1) = "\r" then
                ln = left(ln, len(ln) - 1)
            end if
            key = string(n)
            if has(src.edits, key) then
                ln = src.edits[key]
            end if
            if n < src.lines or src.ends_with_newline then
                ln = ln + eol
            end if
            chunk = append(chunk, ln)
            if count(chunk) >= 20000 then
                append(t, join(chunk, ""))
                chunk = []
            end if
        end for
        if count(chunk) > 0 then
            append(t, join(chunk, ""))
        end if
        n_edits = studio_data.edited_count(src)
        atomic_replace(tmp, src.path)
        again = studio_data.open_data(src.path)
        again = studio_data.set_shape(again, src.delim, src.header)
        return { ok: true, src: again, why: "data-saved", written: n_edits }
    end function

    ' ---- what the window shows ------------------------------------------------

    ' The grid's row (from 0) as a file line: past the header when there is one.
    function row_line(src, row)
        if src.header then
            return row + 2
        end if
        return row + 1
    end function

    ' How many rows the grid has: the indexed lines, less the header.
    function data_rows(src)
        n = src.lines
        if src.header and n > 0 then
            n = n - 1
        end if
        return n
    end function

    ' The flag column: an edit first, then the line's first problem.
    function flag_of(src, line)
        if has(src.edits, string(line)) then
            return "edited"
        end if
        if has(src.plines, string(line)) then
            return src.plines[string(line)]
        end if
        return ""
    end function

    ' A grid cell: `column` 0 is the flag, 1..expected the fields, and the
    ' last, "(more)", whatever a row has beyond the expected fields -- shown
    ' joined by " | ", since a surplus field is often the very fault.
    function cell_of(src, row, column)
        line = studio_data.row_line(src, row)
        if column = 0 then
            return { src: src, text: studio_data.flag_of(src, line) }
        end if
        r = studio_data.line_text(src, line)
        src = r.src
        if r.text = nothing then
            return { src: src, text: "" }
        end if
        fs = studio_data.split_fields(r.text, src.delim, src.quote)
        k = column - 1
        if k < src.expected then
            if k < count(fs) then
                return { src: src, text: fs[k] }
            end if
            return { src: src, text: "" }
        end if
        extra = []
        i = src.expected
        while i < count(fs)
            extra = append(extra, fs[i])
            i = i + 1
        end while
        return { src: src, text: join(extra, " | ") }
    end function

    ' One Problems row.
    function problem_label(src, p)
        where = "line " + string(p.line)
        if src.header and p.line > 1 then
            where = where + " (row " + string(p.line - 1) + ")"
        end if
        return where + "  " + p.detail
    end function

    ' The status line, for the line selected and the caret in its raw text
    ' (`caret_col` 1-based codepoints, 0 when there is none): where it is,
    ' which column, and what that column holds.
    function status_of(src, line, text, caret_col)
        o = studio_data.offset_of(src, line)
        src = o.src
        parts = []
        parts = append(parts, "line " + string(line) + " of " + string(src.lines))
        if src.header and line > 1 then
            parts = append(parts, "row " + string(line - 1))
        end if
        if text != nothing and caret_col > 0 and src.delim != "" then
            k = studio_data.field_at(text, src.delim, src.quote, caret_col)
            fs = studio_data.split_fields(text, src.delim, src.quote)
            name = "beyond the last column"
            if k < count(src.cols) then
                name = "\"" + src.cols[k] + "\""
            end if
            v = ""
            if k < count(fs) then
                v = fs[k]
            end if
            parts = append(parts, "column " + string(k + 1) + " " + name + " = " + v)
        end if
        if o.offset >= 0 then
            parts = append(parts, "byte " + string(o.offset))
        end if
        return { src: src, text: join(parts, " · ") }
    end function

    ' The title: the file, its shape, and how far indexing has got.
    function title_of(src, leaf)
        shape = studio_data.delimiter_name(src.delim)
        if src.header then
            shape = shape + ", header"
        end if
        p = studio_data.progress(src)
        state = string(src.lines) + " lines"
        if not p.done then
            state = state + " so far, indexing " + string(p.percent) + "%"
        end if
        probs = string(count(src.problems) + src.more_problems) + " problems"
        return leaf + " -- " + shape + " -- " + state + " -- " + probs
    end function

    ' The delimiter choice's words and the character each means.
    function delimiter_of_label(label)
        if label = "Tab" then
            return "\t"
        end if
        if label = "Comma" then
            return ","
        end if
        if label = "Pipe" then
            return "|"
        end if
        if label = "Semicolon" then
            return ";"
        end if
        return ""
    end function

    function label_of_delimiter(d)
        if d = "\t" then
            return "Tab"
        end if
        if d = "," then
            return "Comma"
        end if
        if d = "|" then
            return "Pipe"
        end if
        if d = ";" then
            return "Semicolon"
        end if
        return "None (one column)"
    end function

    ' ---- small helpers --------------------------------------------------------

    ' How many times `d` occurs in `s`, counted in C rather than a loop.
    function _count_of(s, d)
        if d = "" then
            return 0
        end if
        return (byte_count(s) - byte_count(replace(s, d, ""))) / byte_count(d)
    end function

    function _numberish(v)
        t = trim(v)
        if t = "" then
            return false
        end if
        return not is_unknown(match(t, "^-?[0-9]+([.,][0-9]+)?$"))
    end function

    function _except_last(a)
        out = []
        i = 0
        while i < count(a) - 1
            out = append(out, a[i])
            i = i + 1
        end while
        return out
    end function

end library
