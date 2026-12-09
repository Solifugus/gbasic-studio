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
' FIXED-WIDTH files (2026-12-01) go through the same index, read, edit,
' save and find; what differs is how a line is cut into fields and what is
' wrong with one. The layout is `studio_fixed`'s: guessed from the file when
' no delimiter splits it, corrected by a person at a column (`edit_layout`),
' and checked on every line by the index pass -- an unknown record type, a
' line of the wrong length, a tab, something written in a gap.
'
' XML (2026-12-08) is read the same way, one column of raw lines; the
' index pass also runs `studio_xml`'s scanner a block at a time, which
' finds what is not well-formed and keeps the open elements before each
' block, so the status line can name the element at the caret
' (`xml_path`).
'
' Toolkit-free; the window is `app/studio.bas`'s. Line numbers are FILE lines,
' 1-based; a header, when there is one, is line 1.

library studio_data

    load studio_fixed
    load studio_xml
    load xml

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
                kind: "delimited", layout: nothing, fx: nothing,
                delim: d, quote: "\"", header: false, cols: [], expected: 0,
                offsets: [], lines: 0, pos: 0, carry: "", done: false,
                ends_with_newline: true,
                problems: [], more_problems: 0, plines: {}, edits: {}, cache: [],
                show: nothing, xml: nothing }
        if studio_data.looks_xml(path, head) then
            return studio_data.set_xml(src)
        end if
        ' NO DELIMITER SPLITS IT: perhaps fixed-width. Profiled from samples
        ' across the whole file, and taken when the profile finds columns.
        if d = "" and count(sample) >= studio_fixed.min_lines() then
            lay = studio_fixed.profile(studio_fixed.sample(path), {})
            if studio_data.looks_fixed(lay) then
                return studio_data.set_layout(src, lay)
            end if
        end if
        src = studio_data.set_shape(src, d, studio_data.sniff_header(sample, d))
        return src
    end function

    ' XML by its declaration, or by its name and a first `<`. A BOM and
    ' white space before either are allowed.
    function looks_xml(path, head)
        h = head
        if starts_with(h, from_bytes([239, 187, 191])) then
            h = byte_slice(h, 3, byte_count(h) - 3)
        end if
        h = trim(left(h, 4096))
        if starts_with(h, "<?xml") then
            return true
        end if
        if not starts_with(h, "<") then
            return false
        end if
        low = lower(path)
        for each ext in [".xml", ".xsd", ".xsl", ".xslt", ".svg", ".rss", ".atom"]
            if ends_with(low, ext) then
                return true
            end if
        end for
        return false
    end function

    ' Read the file as XML: one column, the raw line, and the scanner's
    ' state carried through the index. Re-indexes.
    function set_xml(src)
        src.kind = "xml"
        src.layout = nothing
        src.fx = nothing
        src.delim = ""
        src.header = false
        src.cols = ["Line"]
        src.expected = 1
        src.show = nothing
        src.xml = { rx: studio_xml.regexes(), state: studio_xml.fresh(), marks: [], names: [] }
        return studio_data._restart(src)
    end function

    ' A layout that found columns: its commonest type has two fields or more
    ' besides a record code. A file of prose profiles to one.
    function looks_fixed(lay)
        t = studio_data.main_type(lay)
        if t = nothing then
            return false
        end if
        n = 0
        for each f in t.fields
            if not studio_data._is_code(lay, f) then
                n = n + 1
            end if
        end for
        return n >= 2
    end function

    ' The type most sampled lines are: the grid's columns are named by it.
    function main_type(lay)
        best = nothing
        for each t in lay.types
            if best = nothing then
                best = t
            else if t.lines > best.lines then
                best = t
            end if
        end for
        return best
    end function

    function _is_code(lay, f)
        return lay.key_width > 0 and f.start = 1 and f.name = "type"
    end function

    ' The grid's columns for a fixed-width file: the record code (when there
    ' is one) and the fields of `shown` -- one record type, when the window
    ' shows only that type -- or else of the main type, a type with more
    ' fields than that showing the rest as `field N`.
    function _fixed_cols(src, shown)
        lay = src.layout
        cols = []
        if lay.key_width > 0 then
            cols = append(cols, "type")
        end if
        most = 0
        for each t in lay.types
            k = 0
            for each f in t.fields
                if not studio_data._is_code(lay, f) then
                    k = k + 1
                end if
            end for
            if k > most then
                most = k
            end if
        end for
        mt = shown
        if mt = nothing then
            mt = studio_data.main_type(lay)
        end if
        if mt != nothing then
            for each f in mt.fields
                if not studio_data._is_code(lay, f) then
                    cols = append(cols, f.name)
                end if
            end for
        end if
        if shown = nothing then
            i = count(cols)
            want = most
            if lay.key_width > 0 then
                want = most + 1
            end if
            while i < want
                cols = append(cols, "field " + string(i + 1))
                i = i + 1
            end while
        end if
        src.cols = cols
        src.expected = count(cols)
        return src
    end function

    ' Read the file by a fixed-width layout: the grid's columns are the
    ' record code (when there is one) and the main type's fields; a type
    ' with more fields than that shows the rest as `field N`. Re-indexes,
    ' since every problem depends on the layout.
    function set_layout(src, lay)
        src.kind = "fixed"
        src.layout = lay
        src.delim = ""
        src.header = false
        src.show = nothing
        src.xml = nothing
        src = studio_data._fixed_cols(src, nothing)
        src.fx = studio_data._fx(lay)
        return studio_data._restart(src)
    end function

    ' What the index pass's inline check needs, by record code: a type's
    ' width, whether it is padded, and its gaps as 0-based (start, width).
    function _fx(lay)
        types = {}
        for each t in lay.types
            gs = []
            for each g in studio_fixed.gaps(t)
                gs = append(gs, { s0: g.start - 1, w: g.finish - g.start + 1 })
            end for
            types[t.key] = { width: t.width, padded: t.padded, gaps: gs }
        end for
        re = nothing
        if lay.units = "chars" and count(lay.types) > 0 then
            alts = []
            for each t in lay.types
                alts = append(alts, studio_data._line_re(t, lay.key_width))
            end for
            re = regex("^(?:" + join(alts, "|") + ")\\r?$", "m")
        end if
        return { kw: lay.key_width, bytes: lay.units = "bytes", types: types, re: re }
    end function

    ' A GOOD LINE OF ONE TYPE AS A REGULAR EXPRESSION: its code, then each
    ' field as any `w` characters and each gap as `w` spaces. A padded type
    ' is exactly its width; a stripped one may end anywhere, so each piece
    ' is the whole piece and the rest, or a part of it and the line's end.
    ' One such expression over a whole block is how the index pass checks a
    ' megabyte in one call (`_fixed_lines`).
    function _line_re(t, kw)
        segs = []
        at = kw + 1
        for each f in t.fields
            if not (kw > 0 and f.start = 1 and f.name = "type") then
                if f.start > at then
                    segs = append(segs, { w: f.start - at, gap: true })
                end if
                segs = append(segs, { w: f.finish - f.start + 1, gap: false })
                at = f.finish + 1
            end if
        end for
        if t.padded and at <= t.width then
            segs = append(segs, { w: t.width - at + 1, gap: true })
        end if
        if not t.padded and count(segs) > 0 then
            ' The last field runs to the widest line seen.
            z = segs[count(segs) - 1]
            z.w = z.w + t.width - (at - 1)
            segs[count(segs) - 1] = z
        end if
        body = ""
        if t.padded then
            for each g in segs
                if g.gap then
                    body = body + " {" + string(g.w) + "}"
                else
                    body = body + ".{" + string(g.w) + "}"
                end if
            end for
        else
            i = count(segs) - 1
            while i >= 0
                g = segs[i]
                ch = "."
                if g.gap then
                    ch = " "
                end if
                if i = count(segs) - 1 then
                    body = ch + "{0," + string(g.w) + "}"
                else
                    part = ""
                    if g.w > 1 then
                        part = ch + "{0," + string(g.w - 1) + "}"
                    end if
                    body = "(?:" + ch + "{" + string(g.w) + "}" + body + "|" + part + ")"
                end if
                i = i - 1
            end while
        end if
        code = ""
        if kw > 0 then
            code = "\\Q" + t.key + "\\E"
        end if
        return code + body
    end function

    ' The fixed-width index of one step's complete lines. ONE REGULAR
    ' EXPRESSION A LINE (the record code, the length and every gap at once),
    ' in C: 12,000 lines in 9 ms, measured. Tested over the whole block
    ' instead -- `replace` every good line away and see whether only line
    ' breaks are left -- this expression took 1.2-2.8 s a megabyte, and
    ' `match_all` 13 s: PCRE2's interpreter on this pattern costs more per
    ' match the longer the subject (gbasic-71, measured in PCRE2 alone).
    ' gBASIC 9e297999 compiles every regex with the JIT, and installed
    ' (2026-12-08) a whole-block check -- `replace` the good lines away,
    ' skip this loop's regex when only line breaks are left -- was measured
    ' against this on a 240 MB file, alternated three times: 6.1-6.4 s
    ' against 6.2 s, the same 5 problems. No gain, so not taken: with no
    ' regex at all it is 5.0 s, the rest being the split and the offsets.
    ' Only a
    ' line the expression does not take, or one in a block with a tab, a CR
    ' or a bad byte in it, goes to `_check`. The offsets of every
    ' `block_lines()`-th line come from the lengths of the lines between,
    ' joined.
    function _fixed_lines(src, lines, upto, start, cr, u8)
        if upto = 0 then
            return src
        end if
        nl = src.lines
        bl = studio_data.block_lines()
        fx = src.fx
        body = lines
        if upto < count(lines) then
            body = slice(lines, 0, upto)
        end if
        plain = not cr and u8 and not contains(join(body, "\n"), "\t")
        re = fx.re
        i = 0
        for each raw in body
            ok = raw != "" and raw != "\r"
            if ok and not plain then
                ok = not contains(raw, "\t")
                if ok and not u8 then
                    ok = valid_utf8(raw)
                end if
                if ok and cr then
                    ok = not contains(left(raw, len(raw) - 1), "\r")
                end if
            end if
            if ok then
                ok = contains(raw, re)
            end if
            if not ok then
                ln = raw
                if src.crlf and right(ln, 1) = "\r" then
                    ln = left(ln, len(ln) - 1)
                end if
                src = studio_data._check(src, nl + i + 1, ln, false, cr, u8)
            end if
            i = i + 1
        end for
        need = bl - (nl - floor(nl / bl) * bl)
        if need = bl then
            need = 0
        end if
        at = start
        i = 0
        while need < upto
            if need > i then
                at = at + byte_count(join(slice(body, i, need - i), "\n")) + 1
                i = need
            end if
            src.offsets = append(src.offsets, at)
            need = need + bl
        end while
        src.lines = nl + upto
        return src
    end function

    ' XML's share of `index_step`: the chunk's lines a BLOCK at a time, each
    ' block's scanner state kept before it (`marks`, beside `offsets`), and
    ' the block scanned (`studio_xml.scan`). Only a chunk with a bad byte or
    ' a carriage return inside a line has its lines looked at one by one.
    function _xml_lines(src, lines, upto, start, cr, u8, last)
        nl = src.lines
        bl = studio_data.block_lines()
        x = src.xml
        st = x.state
        at = start
        i = 0
        while i < upto
            need = bl - (nl - floor(nl / bl) * bl)
            k = need
            if i + k > upto then
                k = upto - i
            end if
            if need = bl then
                src.offsets = append(src.offsets, at)
                x.marks = append(x.marks, st)
            end if
            seg = join(slice(lines, i, k), "\n") + "\n"
            if cr or not u8 then
                j = 0
                while j < k
                    ln = lines[i + j]
                    if src.crlf and right(ln, 1) = "\r" then
                        ln = left(ln, len(ln) - 1)
                    end if
                    src = studio_data._check(src, nl + j + 1, ln, false, cr, u8)
                    j = j + 1
                end while
            end if
            got = studio_xml.scan(x.rx, st, seg, nl + 1, last and i + k >= upto)
            st = got.state
            for each p in got.problems
                src = studio_data._problem(src, p.line, p.kind, p.detail)
            end for
            at = at + byte_count(seg)
            nl = nl + k
            i = i + k
        end while
        x.state = st
        src.xml = x
        src.lines = nl
        return src
    end function

    ' The element at a caret: `line` and its `text`, `caret_col` 1-based,
    ' 0 for the line's first mark. The element is the one holding the
    ' character AT the caret, so a caret on the `<` of `<sku>` is in `sku`
    ' (and on the `<` of `</sku>` still is). "" before the index has reached
    ' the line.
    function xml_path(src, line, text, caret_col)
        if src.xml = nothing or text = nothing then
            return { src: src, text: "" }
        end if
        bl = studio_data.block_lines()
        b = floor((line - 1) / bl)
        if b >= count(src.xml.marks) then
            return { src: src, text: "" }
        end if
        before = ""
        n = b * bl + 1
        while n < line
            r = studio_data.line_text(src, n)
            src = r.src
            before = before + default(r.text, "") + "\n"
            n = n + 1
        end while
        c = caret_col - 1
        if caret_col <= 0 then
            c = studio_data._xml_first(text) - 1
        end if
        if c < len(text) and mid(text, c, 1) != ">" then
            c = c + 1
        end if
        before = before + left(text, c)
        p = studio_xml.path_at(src.xml.rx, src.xml.marks[b], before, mid(text, c, len(text)), b * bl + 1)
        return { src: src, text: p }
    end function

    ' The 1-based column of a line's first character that is not white
    ' space -- where a chosen XML row puts the caret.
    function _xml_first(text)
        m = match(default(text, ""), "^[ \t]*")
        return m.length + 1
    end function

    ' ---- XML records: one repeating element a row ---------------------------
    '
    ' The root's children named `key`, each a row; its attributes (`@id`)
    ' and its children's names the columns. Nothing is listed: the count of
    ' records before each block is in that block's MARK (the root's
    ' children, counted by the scanner), so a row is a binary search of the
    ' marks and one block's scan (`studio_xml.starts`); the record is then
    ' read to its end tag and parsed alone with `xml.parse`. Parsed records
    ' are cached, `record_cache()` of them.

    function record_cache()
        return 64
    end function

    ' The root's children that repeat, commonest first: what a row can be.
    function xml_record_names(src)
        c = studio_xml.root_counts(src.xml.state)
        out = []
        for each k in keys(c)
            if c[k] >= 2 then
                out = append(out, k)
            end if
        end for
        ' Insertion by count, largest first; there are few names.
        sorted = []
        for each k in out
            placed = false
            next_ = []
            for each j in sorted
                if not placed and c[k] > c[j] then
                    next_ = append(next_, k)
                    placed = true
                end if
                next_ = append(next_, j)
            end for
            if not placed then
                next_ = append(next_, k)
            end if
            sorted = next_
        end for
        return sorted
    end function

    function _xml_count(state, key)
        c = studio_xml.root_counts(state)
        if has(c, key) then
            return c[key]
        end if
        return 0
    end function

    function _xml_show(src, key)
        if key = "" then
            src.show = nothing
            src.cols = ["Line"]
            src.expected = 1
            return { ok: true, why: "", src: src }
        end if
        if studio_data._xml_count(src.xml.state, key) = 0 then
            return { ok: false, why: "show-no-records", src: src }
        end if
        src.show = { key: key, rows: 0, blocks: {}, order: [], recs: {}, rorder: [] }
        src = studio_data.show_step(src)
        ' The columns, from the first records: attributes, then children,
        ' in the order first seen.
        attrs = []
        kids = []
        n = 0
        while n < 20 and n < src.show.rows
            r = studio_data._xml_record(src, n)
            src = r.src
            if r.rec.node != nothing then
                for each a in keys(r.rec.node.attrs)
                    if not studio_data._in("@" + a, attrs) then
                        attrs = append(attrs, "@" + a)
                    end if
                end for
                for each c in r.rec.node.children
                    if type(c) = "record" then
                        if not studio_data._in(c.name, kids) then
                            kids = append(kids, c.name)
                        end if
                    end if
                end for
            end if
            n = n + 1
        end while
        cols = attrs
        for each k in kids
            cols = append(cols, k)
        end for
        if count(cols) = 0 then
            cols = ["text"]
        end if
        src.cols = cols
        src.expected = count(cols)
        return { ok: true, why: "", src: src }
    end function

    function _in(x, a)
        for each y in a
            if y = x then
                return true
            end if
        end for
        return false
    end function

    ' The records starting in block `b`: [{ line, column }], cached.
    function _xml_block(src, b)
        sh = src.show
        k = string(b)
        if has(sh.blocks, k) then
            return { src: src, starts: sh.blocks[k] }
        end if
        bl = studio_data.block_lines()
        text = ""
        n = b * bl + 1
        last = n + bl - 1
        if last > src.lines then
            last = src.lines
        end if
        while n <= last
            r = studio_data.line_text(src, n)
            src = r.src
            text = text + default(r.text, "") + "\n"
            n = n + 1
        end while
        out = studio_xml.starts(src.xml.rx, src.xml.marks[b], text, b * bl + 1, sh.key)
        sh = src.show
        sh.blocks[k] = out
        sh.order = append(sh.order, k)
        if count(sh.order) > studio_data.block_cache() then
            old = sh.order[0]
            sh.order = slice(sh.order, 1, count(sh.order) - 1)
            sh.blocks = studio_data._without(sh.blocks, old)
        end if
        src.show = sh
        return { src: src, starts: out }
    end function

    ' Records before block `b`, from its mark.
    function _xml_before(src, b)
        return studio_data._xml_count(src.xml.marks[b], src.show.key)
    end function

    ' Where record `row` (from 0) starts: { src, at: { line, column } },
    ' line 0 when there is no such record (yet).
    function _xml_start(src, row)
        none = { line: 0, column: 0 }
        if row < 0 or row >= src.show.rows then
            return { src: src, at: none }
        end if
        nb = count(src.xml.marks)
        lo = 0
        hi = nb - 1
        while lo < hi
            m = floor((lo + hi + 1) / 2)
            if studio_data._xml_before(src, m) <= row then
                lo = m
            else
                hi = m - 1
            end if
        end while
        k = row - studio_data._xml_before(src, lo)
        r = studio_data._xml_block(src, lo)
        if k >= count(r.starts) then
            return { src: r.src, at: none }
        end if
        return { src: r.src, at: r.starts[k] }
    end function

    ' The record holding file line `line`: { src, row }, -1 for none.
    function _xml_row_of(src, line)
        bl = studio_data.block_lines()
        b = floor((line - 1) / bl)
        if b >= count(src.xml.marks) then
            return { src: src, row: -1 }
        end if
        ' The last record starting at or before the line, this block or
        ' the nearest earlier one with a start.
        while b >= 0
            r = studio_data._xml_block(src, b)
            src = r.src
            i = count(r.starts) - 1
            while i >= 0
                if r.starts[i].line <= line then
                    row = studio_data._xml_before(src, b) + i
                    rec = studio_data._xml_record(src, row)
                    src = rec.src
                    if line <= rec.rec.last then
                        return { src: src, row: row }
                    end if
                    return { src: src, row: -1 }
                end if
                i = i - 1
            end while
            b = b - 1
        end while
        return { src: src, row: -1 }
    end function

    ' Record `row` read and parsed: { src, rec: { line, last, node, why } }
    ' -- `node` nothing when it is not well-formed on its own.
    function _xml_record(src, row)
        k = string(row)
        if has(src.show.recs, k) then
            return { src: src, rec: src.show.recs[k] }
        end if
        s = studio_data._xml_start(src, row)
        src = s.src
        rec = { line: s.at.line, last: s.at.line, node: nothing, why: "" }
        if s.at.line > 0 then
            text = ""
            n = s.at.line
            got = -1
            while got < 0 and n <= src.lines and n < s.at.line + 5000
                r = studio_data.line_text(src, n)
                src = r.src
                t = default(r.text, "")
                if n = s.at.line then
                    t = mid(t, s.at.column, len(t))
                end if
                text = text + t + "\n"
                got = studio_xml.element_end(src.xml.rx, text)
                rec.last = n
                n = n + 1
            end while
            if got < 0 then
                rec.why = "no end tag"
            else
                text = left(text, got)
                ' An entity the DOCTYPE declared is not declared to a record
                ' parsed alone: shown as written.
                text = replace(text, regex("&(?!(?:amp|lt|gt|quot|apos|#[0-9]+|#x[0-9A-Fa-f]+);)([^;\\s<&]+);"), "&amp;$1;")
                on error goto next
                node = xml.parse(text)
                if error then
                    rec.why = error.message
                    error.clear()
                else
                    rec.node = node
                end if
                on error stop
            end if
        end if
        sh = src.show
        sh.recs[k] = rec
        sh.rorder = append(sh.rorder, k)
        if count(sh.rorder) > studio_data.record_cache() then
            old = sh.rorder[0]
            sh.rorder = slice(sh.rorder, 1, count(sh.rorder) - 1)
            sh.recs = studio_data._without(sh.recs, old)
        end if
        src.show = sh
        return { src: src, rec: rec }
    end function

    ' A record's cell: 0 the flag (an edit or problem on any of its lines,
    ' else "record" when it will not parse alone), then each column -- an
    ' attribute's value, a child's text (repeated children joined " | "),
    ' or "(2 item)" for children holding elements of their own.
    function _xml_cell(src, row, column)
        r = studio_data._xml_record(src, row)
        src = r.src
        rec = r.rec
        if rec.line = 0 then
            return { src: src, text: "" }
        end if
        if column = 0 then
            n = rec.line
            while n <= rec.last
                f = studio_data.flag_of(src, n)
                if f != "" then
                    return { src: src, text: f }
                end if
                n = n + 1
            end while
            if rec.node = nothing then
                return { src: src, text: "record" }
            end if
            return { src: src, text: "" }
        end if
        if rec.node = nothing or column > count(src.cols) then
            return { src: src, text: "" }
        end if
        name = src.cols[column - 1]
        if starts_with(name, "@") then
            a = mid(name, 1, len(name))
            if has(rec.node.attrs, a) then
                return { src: src, text: rec.node.attrs[a] }
            end if
            return { src: src, text: "" }
        end if
        vals = []
        deep = 0
        for each c in rec.node.children
            if type(c) = "record" then
                if c.name = name then
                    leaf = true
                    for each g in c.children
                        if type(g) = "record" then
                            leaf = false
                        end if
                    end for
                    if leaf then
                        vals = append(vals, xml.text(c))
                    else
                        deep = deep + 1
                    end if
                end if
            end if
        end for
        if deep > 0 then
            vals = append(vals, "(" + string(deep) + " " + name + ")")
        end if
        return { src: src, text: join(vals, " | ") }
    end function

    ' A grid cell as a place in the file: { src, line, caret } -- the line
    ' to show and the 1-based caret column in it (0 for none). A cell of an
    ' XML record is the line holding that child (or attribute), the caret on
    ' it; every other cell is its row's line, the caret on its field.
    function cell_place(src, row, column)
        if src.kind = "xml" and src.show != nothing then
            r = studio_data._xml_record(src, row)
            src = r.src
            rec = r.rec
            if rec.line = 0 then
                return { src: src, line: 0, caret: 0 }
            end if
            if column >= 1 and column <= count(src.cols) then
                name = src.cols[column - 1]
                pat = "<\\Q" + name + "\\E[\\s/>]"
                if starts_with(name, "@") then
                    pat = "\\s\\Q" + mid(name, 1, len(name)) + "\\E\\s*=\\s*[\"']"
                end if
                n = rec.line
                while n <= rec.last
                    t = studio_data.line_text(src, n)
                    src = t.src
                    m = match(default(t.text, ""), pat)
                    if not is_unknown(m) then
                        ' On the `<` of a child; on an attribute's value.
                        c = m.start + 1
                        if starts_with(name, "@") then
                            c = m.start + m.length + 1
                        end if
                        return { src: src, line: n, caret: c }
                    end if
                    n = n + 1
                end while
            end if
            t = studio_data.line_text(src, rec.line)
            return { src: t.src, line: rec.line, caret: studio_data._xml_first(t.text) }
        end if
        rl = studio_data.row_line_of(src, row)
        src = rl.src
        if rl.line < 1 then
            return { src: src, line: 0, caret: 0 }
        end if
        t = studio_data.line_text(src, rl.line)
        return { src: t.src, line: rl.line, caret: studio_data.caret_of_cell(t.src, t.text, column) }
    end function

    ' A VENDOR'S SPECIFICATION as the layout: `text` is its table as CSV,
    ' tabs, pipes or semicolons (the delimiter sniffed as for a data file),
    ' read by `studio_fixed.from_spec` against a fresh sample of this file.
    ' Answers { ok, why, detail, src }, re-indexed by the new layout.
    function import_spec(src, text)
        lines = []
        for each ln in split(replace(default(text, ""), "\r\n", "\n"), "\n")
            if trim(ln) != "" then
                lines = append(lines, ln)
            end if
        end for
        d = studio_data.sniff_delimiter(lines)
        if d = "" then
            return { ok: false, why: "spec-no-table", detail: "", src: src }
        end if
        rows = []
        for each ln in lines
            rows = append(rows, studio_data.split_fields(ln, d, "\""))
        end for
        smp = studio_fixed.sample(src.path)
        units = "chars"
        if not smp.utf8 then
            units = "bytes"
        end if
        if src.kind = "fixed" then
            units = src.layout.units
        end if
        r = studio_fixed.from_spec(rows, smp, units)
        if not r.ok then
            return { ok: false, why: r.why, detail: r.detail, src: src }
        end if
        return { ok: true, why: "spec-used", detail: r.detail, src: studio_data.set_layout(src, r.layout) }
    end function

    ' A person's correction to the layout, at a column of a line: "split"
    ' starts a field there, "merge" joins the field there with the next,
    ' "rename" names it. The line says which record type is meant. Answers
    ' { ok, why, src } -- re-indexed when the layout changed.
    function edit_layout(src, op, text, column, name)
        if src.kind != "fixed" then
            return { ok: false, why: "layout-not-fixed", src: src }
        end if
        if text = nothing or column < 1 then
            return { ok: false, why: "layout-no-caret", src: src }
        end if
        t = studio_fixed.type_of(src.layout, text)
        if t = nothing then
            return { ok: false, why: "layout-no-type", src: src }
        end if
        r = nothing
        if op = "split" then
            r = studio_fixed.split_at(src.layout, t.key, column)
        else if op = "merge" then
            r = studio_fixed.merge_next(src.layout, t.key, column)
        else
            r = studio_fixed.rename(src.layout, t.key, column, name)
        end if
        if not r.ok then
            return { ok: false, why: r.why, src: src }
        end if
        return { ok: true, why: r.why, src: studio_data.set_layout(src, r.layout) }
    end function

    ' Positions counted in characters or bytes: the layout is guessed again
    ' in the units asked for, keeping the record code's width.
    function set_units(src, units)
        if src.kind != "fixed" then
            return src
        end if
        lay = studio_fixed.profile(studio_fixed.sample(src.path),
                                   { units: units, key_width: src.layout.key_width })
        return studio_data.set_layout(src, lay)
    end function

    ' The record code's width (0, none): guessed again with it.
    function set_code_width(src, kw)
        units = ""
        if src.layout != nothing then
            units = src.layout.units
        end if
        lay = studio_fixed.profile(studio_fixed.sample(src.path), { units: units, key_width: kw })
        return studio_data.set_layout(src, lay)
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
        src.kind = "delimited"
        src.layout = nothing
        src.fx = nothing
        src.xml = nothing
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
        if src.xml != nothing then
            x = src.xml
            x.state = studio_xml.fresh()
            x.marks = []
            src.xml = x
        end if
        if src.show != nothing then
            sh = src.show
            sh.counts = []
            sh.cum = []
            sh.rows = 0
            sh.blocks = {}
            sh.order = []
            sh.recs = {}
            sh.rorder = []
            src.show = sh
        end if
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
        fixed = src.kind = "fixed"
        if fixed then
            ' A quote means nothing in a fixed-width file; a tab does.
            simple = not cr and u8 and not contains(chunk, "\t")
            fx = src.fx
            crl = 0
            if src.crlf then
                crl = 1
            end if
        end if
        d = src.delim
        want = src.expected - 1
        bl = studio_data.block_lines()
        nl = src.lines
        next_off = bl - (nl - floor(nl / bl) * bl)
        if next_off = bl then
            next_off = 0
        end if
        if fixed then
            if fx.re != nothing then
                src = studio_data._fixed_lines(src, lines, upto, start, cr, u8)
                nl = src.lines
                upto = 0
            end if
        end if
        if src.kind = "xml" then
            src = studio_data._xml_lines(src, lines, upto, start, cr, u8, last)
            x = src.xml
            x.names = studio_data.xml_record_names(src)
            src.xml = x
            nl = src.lines
            upto = 0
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
            ' FIXED-WIDTH, INLINE for the same reason: the record code, the
            ' length, and every gap blank. Anything else goes to `_check`,
            ' which says what it is.
            if ok and fixed then
                if fx.bytes then
                    k = byte_slice(raw, 0, fx.kw)
                    l = byte_count(raw) - crl
                else
                    k = left(raw, fx.kw)
                    l = len(raw) - crl
                end if
                ok = has(fx.types, k)
                if ok then
                    ft = fx.types[k]
                    if ft.padded then
                        ok = l = ft.width
                    else
                        ok = l <= ft.width
                    end if
                    if ok then
                        for each g in ft.gaps
                            if ok and g.s0 < l then
                                if fx.bytes then
                                    ok = trim(byte_slice(raw, g.s0, g.w)) = ""
                                else
                                    ok = trim(mid(raw, g.s0, g.w)) = ""
                                end if
                            end if
                        end for
                    end if
                end if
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
            if src.kind = "xml" and src.lines = 0 then
                src = studio_data._problem(src, 1, "root", "no root element")
            end if
            if not src.ends_with_newline and src.kind != "xml" then
                src = studio_data._problem(src, src.lines, "no-line-end", "the file's last line has no line end")
            end if
        end if
        return src
    end function

    function _check(src, n, ln, q, cr, u8)
        if src.kind = "xml" then
            ' A blank line is nothing in XML; markup is `studio_xml`'s.
            if cr and contains(ln, "\r") then
                src = studio_data._problem(src, n, "cr", "a carriage return inside the line")
            end if
            if not u8 and not valid_utf8(ln) then
                src = studio_data._problem(src, n, "encoding", "bytes that are not UTF-8, from byte " + string(first_invalid_utf8(ln) + 1))
            end if
            return src
        end if
        if ln = "" then
            return studio_data._problem(src, n, "blank", "a blank line")
        end if
        if src.kind = "fixed" then
            if cr and contains(ln, "\r") then
                src = studio_data._problem(src, n, "cr", "a carriage return inside the line")
            end if
            if not u8 and not valid_utf8(ln) then
                src = studio_data._problem(src, n, "encoding", "bytes that are not UTF-8, from byte " + string(first_invalid_utf8(ln) + 1))
            end if
            p = studio_fixed.check(src.layout, ln)
            if p != nothing then
                src = studio_data._problem(src, n, p.kind, p.detail)
            end if
            return src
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
        if src.kind = "fixed" then
            again = studio_data.set_layout(again, src.layout)
        else
            again = studio_data.set_shape(again, src.delim, src.header)
        end if
        return { ok: true, src: again, why: "data-saved", written: n_edits }
    end function

    ' ---- one record type shown (2026-12-08) -----------------------------------
    '
    ' Matthew's fixed-width files mix record types, each laid out its own
    ' way, and the grid names its columns after the commonest. Showing ONE
    ' type gives the grid that type's lines only, under its own field names.
    '
    ' NO LIST OF LINES IS HELD: a file can have millions. The index already
    ' notes the byte offset of every `block_lines()`-th line, so each block's
    ' lines of the type are COUNTED from its raw bytes with one regular
    ' expression (`^code`, multi-line), a step at a time from the window's
    ' timer like the index itself: measured, 640,000 of 3.2 million lines in
    ' a 240 MB file in 0.45 s, at most 0.2 ms a block. A grid row is found by
    ' the cumulative counts, then the type's lines of that one block, cached
    ' for a few blocks. Counting inside the index pass instead cost every
    ' file 53% more (5.3 s -> 8.1 s), shown or not. An EDIT that changes a
    ' line's record code is not recounted until the file is opened again.

    ' Show only the record type `key`, or every line with "". Answers
    ' { ok, why, src }; the columns change, so the window is rebuilt.
    function show_type(src, key)
        if src.kind = "xml" then
            return studio_data._xml_show(src, key)
        end if
        if src.kind != "fixed" then
            return { ok: false, why: "show-not-fixed", src: src }
        end if
        if key = "" then
            src.show = nothing
            return { ok: true, why: "", src: studio_data._fixed_cols(src, nothing) }
        end if
        t = nothing
        if src.layout.key_width > 0 then
            for each x in src.layout.types
                if x.key = key then
                    t = x
                end if
            end for
        end if
        if t = nothing then
            return { ok: false, why: "show-no-type", src: src }
        end if
        src.show = { key: key, re: regex("^\\Q" + key + "\\E", "m"), counts: [], cum: [],
                     rows: 0, blocks: {}, order: [] }
        src = studio_data._fixed_cols(src, t)
        return { ok: true, why: "", src: studio_data.show_step(src) }
    end function

    ' The record type shown, or "" for all.
    function shown_type(src)
        if src.show = nothing then
            return ""
        end if
        return src.show.key
    end function

    ' Whether the shown type's count has reached the end of the file.
    function show_done(src)
        if src.show = nothing then
            return true
        end if
        if src.kind = "xml" then
            return src.done
        end if
        return src.done and count(src.show.counts) = count(src.offsets)
    end function

    ' Count the shown type in the next blocks whose extent the index knows:
    ' up to `show_blocks()` a call, about 70 ms at the measured rate.
    function show_step(src)
        if src.show = nothing then
            return src
        end if
        if src.kind = "xml" then
            sh = src.show
            sh.rows = studio_data._xml_count(src.xml.state, sh.key)
            src.show = sh
            return src
        end if
        sh = src.show
        nb = count(src.offsets)
        f{file} = src.path
        n = 0
        while count(sh.counts) < nb and n < studio_data.show_blocks()
            b = count(sh.counts)
            hi = 0
            if b + 1 < nb then
                hi = src.offsets[b + 1]
            else if src.done then
                hi = src.size
            else
                break
            end if
            raw = read_at(f, src.offsets[b], hi - src.offsets[b])
            c = count(match_all(raw, sh.re))
            sh.cum = append(sh.cum, sh.rows)
            sh.counts = append(sh.counts, c)
            sh.rows = sh.rows + c
            n = n + 1
        end while
        src.show = sh
        return src
    end function

    function show_blocks()
        return 300
    end function

    ' The shown type's lines in block `b`, as file line numbers, cached for
    ' the last `block_cache()` blocks asked about. Answers { src, lines }.
    function _show_block(src, b)
        sh = src.show
        k = string(b)
        if has(sh.blocks, k) then
            return { src: src, lines: sh.blocks[k] }
        end if
        f{file} = src.path
        nb = count(src.offsets)
        hi = src.size
        if b + 1 < nb then
            hi = src.offsets[b + 1]
        end if
        raw = read_at(f, src.offsets[b], hi - src.offsets[b])
        out = []
        first = b * studio_data.block_lines() + 1
        i = 0
        for each ln in split(raw, "\n")
            if starts_with(ln, sh.key) then
                out = append(out, first + i)
            end if
            i = i + 1
        end for
        sh.blocks[k] = out
        sh.order = append(sh.order, k)
        if count(sh.order) > studio_data.block_cache() then
            old = sh.order[0]
            sh.order = slice(sh.order, 1, count(sh.order) - 1)
            sh.blocks = studio_data._without(sh.blocks, old)
        end if
        src.show = sh
        return { src: src, lines: out }
    end function

    function _without(r, k)
        out = {}
        for each x in keys(r)
            if x != k then
                out[x] = r[x]
            end if
        end for
        return out
    end function

    ' A grid row as a file line, the shown type considered. Answers
    ' { src, line }, line 0 for a row past what is counted.
    function row_line_of(src, row)
        if src.show = nothing then
            return { src: src, line: studio_data.row_line(src, row) }
        end if
        if src.kind = "xml" then
            r = studio_data._xml_start(src, row)
            return { src: r.src, line: r.at.line }
        end if
        sh = src.show
        if row < 0 or row >= sh.rows then
            return { src: src, line: 0 }
        end if
        lo = 0
        hi = count(sh.counts) - 1
        while lo < hi
            m = floor((lo + hi + 1) / 2)
            if sh.cum[m] <= row then
                lo = m
            else
                hi = m - 1
            end if
        end while
        r = studio_data._show_block(src, lo)
        k = row - sh.cum[lo]
        if k >= count(r.lines) then
            return { src: r.src, line: 0 }
        end if
        return { src: r.src, line: r.lines[k] }
    end function

    ' A file line as a grid row: -1 when it is not shown (another type, or
    ' not counted yet). Answers { src, row }.
    function row_of(src, line)
        if src.show = nothing then
            row = line - 1
            if src.header then
                row = line - 2
            end if
            return { src: src, row: row }
        end if
        if src.kind = "xml" then
            return studio_data._xml_row_of(src, line)
        end if
        b = floor((line - 1) / studio_data.block_lines())
        if b >= count(src.show.counts) then
            return { src: src, row: -1 }
        end if
        r = studio_data._show_block(src, b)
        i = 0
        for each x in r.lines
            if x = line then
                return { src: r.src, row: r.src.show.cum[b] + i }
            end if
            i = i + 1
        end for
        return { src: r.src, row: -1 }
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
        if src.show != nothing then
            return src.show.rows
        end if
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
        if src.kind = "xml" and src.show != nothing then
            return studio_data._xml_cell(src, row, column)
        end if
        rl = studio_data.row_line_of(src, row)
        src = rl.src
        line = rl.line
        if line = 0 then
            return { src: src, text: "" }
        end if
        if column = 0 then
            return { src: src, text: studio_data.flag_of(src, line) }
        end if
        r = studio_data.line_text(src, line)
        src = r.src
        if r.text = nothing then
            return { src: src, text: "" }
        end if
        if src.kind = "fixed" then
            return { src: src, text: studio_data._fixed_cell(src, r.text, column) }
        end if
        if src.kind = "xml" then
            if column = 1 then
                return { src: src, text: r.text }
            end if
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

    ' A fixed-width cell: the record code, then the line's OWN type's fields
    ' in order (the headings are the main type's), then what stands outside
    ' every field.
    function _fixed_cell(src, text, column)
        v = studio_fixed.values(src.layout, text)
        kw = src.layout.key_width
        if column > src.expected then
            return v.extra
        end if
        if kw > 0 and column = 1 then
            if v.type = nothing then
                u = studio_fixed._units_for(text, src.layout.units)
                return "? " + studio_fixed._cut(text, 0, kw, u)
            end if
            return v.type.key
        end if
        if v.type = nothing then
            return ""
        end if
        vals = []
        i = 0
        for each f in v.type.fields
            if not studio_data._is_code(src.layout, f) then
                vals = append(vals, v.values[i])
            end if
            i = i + 1
        end for
        j = column - 1
        if kw > 0 then
            j = column - 2
        end if
        if j < count(vals) then
            return vals[j]
        end if
        return ""
    end function

    ' The fixed-width status words for a caret column: the record type, and
    ' the field there with its columns, or that it is a gap.
    function _fixed_where(src, text, column)
        lay = src.layout
        a = studio_fixed.at_column(lay, text, column)
        if a.index = -3 then
            return "column " + string(column) + ", an unknown record type"
        end if
        t = a.type
        typ = ""
        if t.key != "" then
            typ = "type \"" + t.key + "\" · "
        end if
        if a.index = -2 then
            return typ + "column " + string(column) + ", past the layout's end (" + string(t.fields[count(t.fields) - 1].finish) + ")"
        end if
        if a.index = -1 then
            return typ + "column " + string(column) + ", in a gap -- it should be blank"
        end if
        f = a.field
        v = studio_fixed.values(lay, text).values[a.index]
        span = string(f.start) + "-" + string(f.finish)
        if a.index = count(t.fields) - 1 and not t.padded then
            span = string(f.start) + "-end"
        end if
        guess = ""
        if f.guessed then
            guess = ", guessed"
        end if
        return typ + "column " + string(column) + " \"" + f.name + "\" (" + span + ", " + f.kind + guess + ") = " + v
    end function

    ' THE CURRENT CELL AS A CARET: where in the raw line (1-based columns)
    ' the field shown in grid column `column` starts -- so a cell chosen in
    ' the grid puts the raw line's caret on its field, and the status line
    ' names it by the one rule the caret already uses. 0 for the flag column
    ' or a field the line does not have; past the end for "(more)".
    function caret_of_cell(src, text, column)
        if text = nothing or column < 1 then
            return 0
        end if
        if src.kind = "fixed" then
            t = studio_fixed.type_of(src.layout, text)
            if t = nothing then
                return 0
            end if
            kw = src.layout.key_width
            if column > src.expected then
                return t.fields[count(t.fields) - 1].finish + 1
            end if
            if kw > 0 and column = 1 then
                return 1
            end if
            j = column - 1
            if kw > 0 then
                j = column - 2
            end if
            i = 0
            for each f in t.fields
                if not studio_data._is_code(src.layout, f) then
                    if i = j then
                        return f.start
                    end if
                    i = i + 1
                end if
            end for
            return 0
        end if
        if src.kind = "xml" then
            return studio_data._xml_first(text)
        end if
        if src.delim = "" then
            return 1
        end if
        want = column - 1
        if column > src.expected then
            want = src.expected
        end if
        if want = 0 then
            return 1
        end if
        k = 0
        inq = false
        n = len(text)
        i = 0
        while i < n
            ch = mid(text, i, 1)
            if ch = src.quote then
                inq = not inq
            else if ch = src.delim and not inq then
                k = k + 1
                if k = want then
                    return i + 2
                end if
            end if
            i = i + 1
        end while
        return 0
    end function

    ' The ruler over the selected line, for its record type.
    function ruler_of(src, text)
        if src.kind != "fixed" or text = nothing then
            return ""
        end if
        t = studio_fixed.type_of(src.layout, text)
        if t = nothing then
            return "(an unknown record type -- no layout for it)"
        end if
        l = studio_fixed._len(text, studio_fixed._units_for(text, src.layout.units))
        return studio_fixed.ruler(t, l)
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
        if text != nothing and caret_col > 0 and src.kind = "fixed" then
            parts = append(parts, studio_data._fixed_where(src, text, caret_col))
        end if
        if text != nothing and src.kind = "xml" then
            x = studio_data.xml_path(src, line, text, caret_col)
            src = x.src
            if x.text != "" then
                parts = append(parts, x.text)
            end if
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
        if src.kind = "fixed" then
            shape = "fixed width"
            n = count(src.layout.types)
            if src.layout.key_width > 0 then
                shape = shape + ", " + string(n) + " record types"
            end if
            if src.layout.units = "bytes" then
                shape = shape + ", in bytes"
            end if
        end if
        if src.kind = "xml" then
            shape = "XML"
        end if
        if src.header then
            shape = shape + ", header"
        end if
        p = studio_data.progress(src)
        state = string(src.lines) + " lines"
        if not p.done then
            state = state + " so far, indexing " + string(p.percent) + "%"
        end if
        probs = string(count(src.problems) + src.more_problems) + " problems"
        if src.show != nothing and src.kind = "xml" then
            seen = string(src.show.rows) + " <" + src.show.key + "> records"
            if not src.done then
                seen = seen + " so far"
            end if
            state = seen + " in " + state
        else if src.show != nothing then
            seen = string(src.show.rows) + " of type " + src.show.key
            if not studio_data.show_done(src) then
                seen = seen + " so far"
            end if
            state = seen + " in " + state
        end if
        return leaf + " -- " + shape + " -- " + state + " -- " + probs
    end function

    ' The delimiter choice's words and the character each means.
    function delimiter_of_label(label)
        if label = "Fixed width" then
            return "fixed"
        end if
        if label = "XML" then
            return "xml"
        end if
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
        if d = "fixed" then
            return "Fixed width"
        end if
        if d = "xml" then
            return "XML"
        end if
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
