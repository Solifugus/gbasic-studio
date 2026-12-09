' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_fixed — a FIXED-WIDTH file's layout, guessed from the file and then
' corrected by a person (Matthew, 2026-12-01: "the vast majority of the time,
' we simply have to look at the file and figure it out").
'
' A COLUMN PROFILE, not a token model. `ari_discover` (gBASIC's) was measured
' first on a generated fixed-width file and is built for print-image
' REPORTS -- repeated pages of one form -- so it split the records by the
' words in their values. Here every column of every sampled line is counted:
' blank, digit, letter, punctuation, and how many lines reach it at all.
' Three seconds of reading become a guess in a third of a second:
'
'   - RECORD TYPES by a leading code (`H`/`D`/`E`/`T`, `01`/`02`), taken only
'     when the groups it makes really do differ in layout -- a file whose
'     lines begin with an account number is one type;
'   - per type, FIELDS: runs of columns some line fills, split where a
'     column that is always a letter meets one that is always a digit, and
'     joined across a one-column gap that is a word break in text;
'   - each field's ALIGNMENT, which decides who owns the blank columns:
'     a right-aligned number owns the padding on its left, left-aligned text
'     the padding on its right, and columns between two fields that both
'     start and end in fixed places are a GAP, which must stay blank;
'   - whether the type is PADDED to one width or has its trailing spaces
'     STRIPPED (its last field then runs to the end of the line).
'
' A boundary between left-aligned text and a right-aligned number cannot be
' known from the data -- either may be padded into the columns between --
' so it is put halfway and marked `guessed`. The person fixes what is wrong
' with three moves, all at a column: split, merge with the next, rename.
'
' Positions are CHARACTERS by default and BYTES when asked (a vendor's spec
' counts bytes; a file in Latin-1 has no characters to count). Columns are
' 1-based and inclusive, as a person and a spec write them.
'
' Toolkit-free, and not about Studio: a candidate for gBASIC's library
' (proposed upstream as a record mode for `ari_discover`).

library studio_fixed

    ' How much of the file a profile reads: `sample_windows()` reads of
    ' `sample_bytes()` each, spread evenly, so the middle of a file counts as
    ' much as its start -- structure "can differ in one part of the file as
    ' opposed to another".
    function sample_bytes()
        return 16384
    end function

    function sample_windows()
        return 24
    end function

    ' At most this many sampled lines are profiled (evenly thinned): 2,400
    ' lines profile in about a third of a second.
    function profile_lines()
        return 2400
    end function

    function _thin(a, n)
        if count(a) <= n then
            return a
        end if
        out = []
        i = 0
        while i < n
            ' The first and the last kept: they may be a header and a trailer.
            out = append(out, a[floor(i * (count(a) - 1) / (n - 1))])
            i = i + 1
        end while
        return out
    end function

    ' A file is called fixed-width only from at least this many lines.
    function min_lines()
        return 20
    end function

    ' At most this many record types; a leading code with more values is not
    ' a type code.
    function max_types()
        return 16
    end function

    ' ---- sampling ------------------------------------------------------------

    ' Lines from across the file. Answers { lines, first, last, utf8,
    ' non_ascii, crlf } -- `first`/`last` are the file's own first and last
    ' lines when the sample holds them, since a header and a trailer are
    ' types seen once that are not faults.
    function sample(path)
        f{file} = path
        size = file_size(f)
        n = studio_fixed.sample_windows()
        b = studio_fixed.sample_bytes()
        out = []
        first = ""
        last = ""
        crlf = false
        if size <= n * b then
            n = 1
            b = size
        end if
        k = 0
        while k < n
            at = 0
            if n > 1 then
                at = floor((size - b) * k / (n - 1))
            end if
            raw = read_at(f, at, b)
            crlf = crlf or contains(raw, "\r\n")
            ls = split(replace(raw, "\r\n", "\n"), "\n")
            lo = 1
            if at = 0 then
                lo = 0
                first = ls[0]
            end if
            hi = count(ls) - 2
            if at + b >= size then
                hi = count(ls) - 1
                if ls[hi] = "" then
                    hi = hi - 1
                end if
                if hi >= 0 then
                    last = ls[hi]
                end if
            end if
            i = lo
            while i <= hi
                if ls[i] != "" then
                    out = append(out, ls[i])
                end if
                i = i + 1
            end while
            k = k + 1
        end while
        ' Characters unless lines that are not UTF-8 are more than the odd
        ' fault: one Windows-1252 byte in a name must not turn a whole UTF-8
        ' file into bytes.
        bad = 0
        non_ascii = false
        for each ln in out
            if not valid_utf8(ln) then
                bad = bad + 1
                non_ascii = true
            else if not non_ascii then
                non_ascii = byte_count(ln) != len(ln)
            end if
        end for
        u8 = bad * 100 <= count(out)
        return { lines: studio_fixed._thin(out, studio_fixed.profile_lines()),
                 first: first, last: last, utf8: u8, bad_lines: bad,
                 non_ascii: non_ascii, crlf: crlf }
    end function

    ' ---- positions: characters or bytes ---------------------------------------

    function _len(s, units)
        if units = "bytes" then
            return byte_count(s)
        end if
        return len(s)
    end function

    ' `w` units of `s` from position `p` (0-based).
    function _cut(s, p, w, units)
        if units = "bytes" then
            return byte_slice(s, p, w)
        end if
        return mid(s, p, w)
    end function

    ' A line is read by bytes when it is not UTF-8, whatever was chosen: it
    ' has no characters to count.
    function _units_for(s, units)
        if units = "chars" and not valid_utf8(s) then
            return "bytes"
        end if
        return units
    end function

    ' ---- the profile -----------------------------------------------------------

    ' Guess a layout from sampled lines. `options`: { units: "chars" |
    ' "bytes" | "" (from the sample), key_width: -1 (guess) | 0 (no record
    ' types) | 1..4 }. `smp` is `sample`'s answer.
    function profile(smp, options)
        units = default(options["units"], "")
        if units = "" then
            units = "chars"
            if not smp.utf8 then
                units = "bytes"
            end if
        end if
        kw = default(options["key_width"], -1)
        lines = []
        for each ln in smp.lines
            lines = append(lines, ln)
        end for
        chosen = nothing
        if kw < 0 then
            w = 1
            while w <= 3 and chosen = nothing
                tried = studio_fixed._typed(lines, w, units, smp)
                if tried != nothing then
                    chosen = tried
                end if
                w = w + 1
            end while
            if chosen = nothing then
                kw = 0
            end if
        else if kw > 0 then
            chosen = studio_fixed._typed(lines, kw, units, smp)
            if chosen = nothing then
                chosen = studio_fixed._groups(lines, kw, units, smp, true)
            end if
        end if
        if chosen = nothing then
            chosen = studio_fixed._groups(lines, 0, units, smp, true)
        end if
        return { units: units, key_width: chosen.kw, types: chosen.types,
                 non_ascii: smp.non_ascii, utf8: smp.utf8 }
    end function

    ' Group by the first `kw` units and profile each group. `nothing` when
    ' the code does not look like a record type: too many values, a blank in
    ' it, or every group of any size laid out the same.
    function _typed(lines, kw, units, smp)
        seen = {}
        for each ln in lines
            k = studio_fixed._cut(ln, 0, kw, units)
            if trim(k) != k or studio_fixed._len(k, units) < kw then
                return nothing
            end if
            seen[k] = true
        end for
        if count(keys(seen)) < 2 or count(keys(seen)) > studio_fixed.max_types() then
            return nothing
        end if
        g = studio_fixed._groups(lines, kw, units, smp, false)
        ' THE GROUPS MUST REALLY DIFFER: read each sizeable group's lines by
        ' every other's layout. A file of account numbers split by its first
        ' digit reads fine either way -- and its groups' layouts can still
        ' LOOK different, the amounts in one happening to be wider.
        big = []
        for each t in g.types
            if t.lines >= 3 then
                big = append(big, t)
            end if
        end for
        if count(big) = 0 then
            return nothing
        end if
        if count(big) >= 2 then
            differ = false
            for each a in big
                for each b in big
                    if a.key != b.key and not differ then
                        differ = not studio_fixed._reads_as(a, studio_fixed._lines_of(lines, kw, b.key, units), units)
                    end if
                end for
            end for
            if not differ then
                return nothing
            end if
        end if
        return g
    end function

    function _lines_of(lines, kw, key, units)
        out = []
        for each ln in lines
            if studio_fixed._cut(ln, 0, kw, units) = key then
                out = append(out, ln)
            end if
        end for
        return out
    end function

    ' Whether nine lines in ten read cleanly by type `t`'s layout -- its
    ' length rule and its gaps -- whatever their code.
    function _reads_as(t, ls, units)
        ok = 0
        for each ln in ls
            u = studio_fixed._units_for(ln, units)
            l = studio_fixed._len(ln, u)
            fits = l <= t.width
            if t.padded then
                fits = l = t.width
            end if
            if fits then
                for each gp in studio_fixed.gaps(t)
                    if fits and gp.start <= l then
                        fits = trim(studio_fixed._cut(ln, gp.start - 1, gp.finish - gp.start + 1, u)) = ""
                    end if
                end for
            end if
            if fits then
                ok = ok + 1
            end if
        end for
        return ok * 10 >= count(ls) * 9
    end function

    ' The types: one per code (or one in all when `kw` is 0). A code seen on
    ' ONE sampled line that is neither the file's first line nor its last is
    ' left out -- it is likelier a fault than a type, and is then reported as
    ' an unknown type wherever it occurs.
    function _groups(lines, kw, units, smp, keep_all)
        groups = {}
        order = []
        for each ln in lines
            k = ""
            if kw > 0 then
                k = studio_fixed._cut(ln, 0, kw, units)
            end if
            if not has(groups, k) then
                groups[k] = []
                order = append(order, k)
            end if
            groups[k] = append(groups[k], ln)
        end for
        types = []
        for each k in order
            g = groups[k]
            keep = keep_all or count(g) > 1
            if not keep then
                keep = g[0] = smp.first or g[0] = smp.last
            end if
            if keep then
                types = append(types, studio_fixed._type_of(k, g, kw, units))
            end if
        end for
        return { kw: kw, types: types }
    end function

    ' One record type's layout from its lines.
    function _type_of(key, g, kw, units)
        n = count(g)
        width = 0
        lens = {}
        for each ln in g
            l = studio_fixed._len(ln, studio_fixed._units_for(ln, units))
            if l > width then
                width = l
            end if
            lens[string(l)] = default(lens[string(l)], 0) + 1
        end for
        ' PADDED when nearly every line has one length; the few that do not
        ' are left out of the profile, being likelier faults than layout (a
        ' shifted line, a field run long), and are reported as such.
        top_len = 0
        top_n = 0
        for each k in keys(lens)
            if lens[k] > top_n then
                top_n = lens[k]
                top_len = number(k)
            end if
        end for
        padded = top_n * 100 >= n * 98
        if padded then
            width = top_len
            kept = []
            for each ln in g
                if studio_fixed._len(ln, studio_fixed._units_for(ln, units)) = width and not contains(ln, "\t") then
                    kept = append(kept, ln)
                end if
            end for
            if count(kept) > 0 then
                g = kept
            end if
        end if
        n_all = n
        n = count(g)
        ' Per column: filled, digit, letter, and lines long enough to reach.
        nb = []
        dg = []
        al = []
        reach = []
        p = 0
        while p < width
            nb = append(nb, 0)
            dg = append(dg, 0)
            al = append(al, 0)
            reach = append(reach, 0)
            p = p + 1
        end while
        for each ln in g
            u = studio_fixed._units_for(ln, units)
            l = studio_fixed._len(ln, u)
            p = 0
            while p < l
                reach[p] = reach[p] + 1
                ch = studio_fixed._cut(ln, p, 1, u)
                if ch != " " then
                    nb[p] = nb[p] + 1
                    if contains("0123456789", ch) then
                        dg[p] = dg[p] + 1
                    else if not contains(".,-+/:", ch) then
                        al[p] = al[p] + 1
                    end if
                end if
                p = p + 1
            end while
        end for
        ' A fault on one line in two hundred does not make a column filled,
        ' nor stop one being always a digit: the planted shift and the stray
        ' tab are exactly what a real file has a few of.
        prof = { n: n, nb: nb, dg: dg, al: al, reach: reach, tol: floor(n / 200) }
        ' Runs of filled columns, after the code.
        segs = []
        start = -1
        p = kw
        while p <= width
            filled = false
            if p < width then
                filled = nb[p] > prof.tol
            end if
            if filled and start >= 0 and studio_fixed._kind_turns(prof, p) then
                segs = append(segs, { s: start, e: p - 1 })
                start = p
            else if filled and start < 0 then
                start = p
            else if not filled and start >= 0 then
                segs = append(segs, { s: start, e: p - 1 })
                start = -1
            end if
            p = p + 1
        end while
        ' A one-column gap that is a word break in text, or a ragged last
        ' field's word break, joins.
        joined = []
        for each s in segs
            if count(joined) > 0 then
                a = joined[count(joined) - 1]
                if studio_fixed._joins(prof, a, s, s.e = segs[count(segs) - 1].e) then
                    a.e = s.e
                    joined[count(joined) - 1] = a
                else
                    joined = append(joined, s)
                end if
            else
                joined = append(joined, s)
            end if
        end for
        fields = []
        if kw > 0 then
            fields = append(fields, { name: "type", start: 1, finish: kw, kind: "code",
                                      align: "fixed", guessed: false })
        end if
        for each s in joined
            fields = append(fields, studio_fixed._field(prof, s))
        end for
        fields = studio_fixed._dates(fields, g, units)
        fields = studio_fixed._own_gaps(fields, kw, width, padded)
        fields = studio_fixed._names(fields)
        return { key: key, lines: n_all, width: width, padded: padded, fields: fields }
    end function

    ' Where a column always a digit meets one always a letter (or the other
    ' way), within one run: `D0000100001` is a code and a number.
    function _kind_turns(prof, p)
        if p < 1 then
            return false
        end if
        a = studio_fixed._pure(prof, p - 1)
        b = studio_fixed._pure(prof, p)
        return a != "" and b != "" and a != b
    end function

    function _pure(prof, p)
        full = prof.n - prof.tol
        if prof.nb[p] < full then
            return ""
        end if
        if prof.dg[p] >= full then
            return "d"
        end if
        if prof.al[p] >= full then
            return "a"
        end if
        return ""
    end function

    function _joins(prof, a, b, b_is_last)
        if b.s - a.e != 2 then
            return false
        end if
        ' The ragged tail of a stripped record: past the gap, not every line
        ' goes on.
        if b_is_last and prof.reach[b.s] < prof.n - prof.tol and prof.reach[a.e + 1] < prof.n - prof.tol then
            return true
        end if
        few = prof.n < 3
        a_open = prof.nb[a.e] < prof.n - prof.tol or few
        b_open = prof.nb[b.s] < prof.n - prof.tol or few
        b_word = prof.al[b.s] >= prof.dg[b.s] and prof.al[b.s] > 0
        a_word = prof.al[a.e] > 0
        return a_open and b_open and a_word and b_word
    end function

    function _field(prof, s)
        sfix = prof.nb[s.s] >= prof.n - prof.tol
        efix = prof.nb[s.e] >= prof.n - prof.tol
        align = "ragged"
        if sfix and efix then
            align = "fixed"
        else if sfix then
            align = "left"
        else if efix then
            align = "right"
        end if
        d = 0
        a = 0
        p = s.s
        while p <= s.e
            d = d + prof.dg[p]
            a = a + prof.al[p]
            p = p + 1
        end while
        kind = "text"
        if a = 0 and d > 0 then
            kind = "number"
            if align = "fixed" and s.e - s.s = 7 then
                kind = "date"
            end if
        else if align = "fixed" and s.e - s.s < 4 and d = 0 then
            kind = "code"
        end if
        return { name: "", start: s.s + 1, finish: s.e + 1, kind: kind, align: align,
                 guessed: false, s_fixed: sfix, e_fixed: efix }
    end function

    ' Eight digits are a DATE only when they read as one (YYYYMMDD) on the
    ' lines looked at; an account number is eight digits too.
    function _dates(fields, g, units)
        out = []
        for each f in fields
            if f.kind = "date" then
                k = 0
                for each ln in g
                    if k < 50 then
                        v = studio_fixed._cut(ln, f.start - 1, 8, studio_fixed._units_for(ln, units))
                        if is_unknown(match(v, "^(19|20)[0-9][0-9](0[1-9]|1[0-2])(0[1-9]|[12][0-9]|3[01])$")) then
                            f.kind = "number"
                        end if
                        k = k + 1
                    end if
                end for
            end if
            out = append(out, f)
        end for
        return out
    end function

    ' Who owns the blank columns between two fields: the side that is padded
    ' into them. Text that ends anywhere takes the columns after it; a number
    ' that starts anywhere, the columns before it; both at once is unknowable
    ' and is split, marked `guessed`. Between two fixed ends it is a gap.
    function _own_gaps(fields, kw, width, padded)
        out = []
        i = 0
        while i < count(fields)
            f = fields[i]
            if i = 0 and f.name != "type" and not default(f["s_fixed"], true) then
                f.start = kw + 1
            end if
            out = append(out, f)
            i = i + 1
        end while
        i = 0
        while i + 1 < count(out)
            a = out[i]
            b = out[i + 1]
            gap = b.start - a.finish - 1
            if gap > 0 then
                a_open = not default(a["e_fixed"], true)
                b_open = not default(b["s_fixed"], true)
                if a_open and b_open then
                    a.finish = a.finish + floor((gap + 1) / 2)
                    b.start = a.finish + 1
                    a.guessed = true
                    b.guessed = true
                else if a_open then
                    a.finish = b.start - 1
                else if b_open then
                    b.start = a.finish + 1
                end if
            end if
            out[i] = a
            out[i + 1] = b
            i = i + 1
        end while
        if count(out) > 0 then
            z = out[count(out) - 1]
            if not default(z["e_fixed"], true) or not padded then
                z.finish = width
            end if
            out[count(out) - 1] = z
        end if
        clean = []
        for each f in out
            clean = append(clean, { name: f.name, start: f.start, finish: f.finish,
                                    kind: f.kind, align: f.align, guessed: f.guessed })
        end for
        return clean
    end function

    ' Names a person will replace: the kind, numbered when it repeats.
    function _names(fields)
        seen = {}
        out = []
        for each f in fields
            if f.name = "" then
                k = f.kind
                seen[k] = default(seen[k], 0) + 1
                f.name = k
                if seen[k] > 1 then
                    f.name = k + " " + string(seen[k])
                end if
            end if
            out = append(out, f)
        end for
        return out
    end function

    ' ---- reading a line by a layout --------------------------------------------

    ' The type a line belongs to, or `nothing`.
    function type_of(layout, ln)
        k = ""
        if layout.key_width > 0 then
            k = studio_fixed._cut(ln, 0, layout.key_width, studio_fixed._units_for(ln, layout.units))
        end if
        for each t in layout.types
            if t.key = k then
                return t
            end if
        end for
        return nothing
    end function

    ' The last field of a STRIPPED type runs to the line's end.
    function _field_end(t, i, l)
        f = t.fields[i]
        if i = count(t.fields) - 1 and not t.padded then
            if l > f.finish then
                return l
            end if
        end if
        return f.finish
    end function

    ' A line's field values, trimmed, by its type; `extra` is what stands
    ' outside every field (a gap's or past the layout's end), trimmed.
    ' Answers { type, values, extra } -- `type` nothing for an unknown one.
    function values(layout, ln)
        t = studio_fixed.type_of(layout, ln)
        if t = nothing then
            return { type: nothing, values: [], extra: "" }
        end if
        u = studio_fixed._units_for(ln, layout.units)
        l = studio_fixed._len(ln, u)
        vals = []
        extra = []
        at = 1
        i = 0
        while i < count(t.fields)
            f = t.fields[i]
            if f.start > at then
                g = trim(studio_fixed._cut(ln, at - 1, f.start - at, u))
                if g != "" then
                    extra = append(extra, g)
                end if
            end if
            e = studio_fixed._field_end(t, i, l)
            vals = append(vals, trim(studio_fixed._cut(ln, f.start - 1, e - f.start + 1, u)))
            at = e + 1
            i = i + 1
        end while
        if l >= at then
            g = trim(studio_fixed._cut(ln, at - 1, l - at + 1, u))
            if g != "" then
                extra = append(extra, g)
            end if
        end if
        return { type: t, values: vals, extra: join(extra, " | ") }
    end function

    ' What is at a column (1-based) of a line: { type, index, field } --
    ' index -1 in a gap, -2 past the layout's end, -3 for an unknown type.
    function at_column(layout, ln, column)
        t = studio_fixed.type_of(layout, ln)
        if t = nothing then
            return { type: nothing, index: -3, field: nothing }
        end if
        l = studio_fixed._len(ln, studio_fixed._units_for(ln, layout.units))
        i = 0
        while i < count(t.fields)
            f = t.fields[i]
            if column >= f.start and column <= studio_fixed._field_end(t, i, l) then
                return { type: t, index: i, field: f }
            end if
            i = i + 1
        end while
        last = t.fields[count(t.fields) - 1]
        if column > last.finish then
            return { type: t, index: -2, field: nothing }
        end if
        return { type: t, index: -1, field: nothing }
    end function

    ' The first thing wrong with a line under the layout, or `nothing`:
    ' { kind, detail }. An unknown type; a padded type's line of another
    ' length, or a stripped one's longer than its widest; a tab; something
    ' written in a gap.
    function check(layout, ln)
        t = studio_fixed.type_of(layout, ln)
        if t = nothing then
            code = studio_fixed._cut(ln, 0, layout.key_width, studio_fixed._units_for(ln, layout.units))
            return { kind: "type", detail: "an unknown record type \"" + code + "\"" }
        end if
        if contains(ln, "\t") then
            return { kind: "tab", detail: "a tab, in a fixed-width line" }
        end if
        u = studio_fixed._units_for(ln, layout.units)
        l = studio_fixed._len(ln, u)
        unit = studio_fixed.unit_word(layout.units)
        if t.padded and l != t.width then
            return { kind: "length", detail: string(l) + " " + unit + " long, a \"" + t.key + "\" line is " + string(t.width) }
        end if
        if not t.padded and l > t.width then
            return { kind: "length", detail: string(l) + " " + unit + " long, a \"" + t.key + "\" line is at most " + string(t.width) }
        end if
        for each g in studio_fixed.gaps(t)
            if g.start <= l then
                s = studio_fixed._cut(ln, g.start - 1, g.finish - g.start + 1, u)
                if trim(s) != "" then
                    return { kind: "gap", detail: "\"" + trim(s) + "\" in the gap at columns " + string(g.start) + "-" + string(g.finish) }
                end if
            end if
        end for
        return nothing
    end function

    ' The columns between fields, and after the last one of a padded type.
    function gaps(t)
        out = []
        at = 1
        for each f in t.fields
            if f.start > at then
                out = append(out, { start: at, finish: f.start - 1 })
            end if
            at = f.finish + 1
        end for
        if t.padded and at <= t.width then
            out = append(out, { start: at, finish: t.width })
        end if
        return out
    end function

    function unit_word(units)
        if units = "bytes" then
            return "bytes"
        end if
        return "characters"
    end function

    ' ---- a person's corrections: at a column -------------------------------------

    function _type_index(layout, key)
        i = 0
        while i < count(layout.types)
            if layout.types[i].key = key then
                return i
            end if
            i = i + 1
        end while
        return -1
    end function

    ' Start a new field at `column` of type `key`: the field holding it is cut
    ' there, or, in a gap, a field is made of the rest of the gap. Answers
    ' { ok, why, layout }.
    function split_at(layout, key, column)
        ti = studio_fixed._type_index(layout, key)
        if ti < 0 then
            return { ok: false, why: "layout-no-type", layout: layout }
        end if
        t = layout.types[ti]
        out = []
        done = false
        at = 1
        for each f in t.fields
            if not done and column > at and column < f.start then
                out = append(out, { name: "", start: column, finish: f.start - 1, kind: "text",
                                    align: "left", guessed: false })
                done = true
            end if
            if not done and column > f.start and column <= f.finish then
                if f.name = "type" and layout.key_width > 0 and f.start = 1 then
                    return { ok: false, why: "layout-split-code", layout: layout }
                end if
                a = f
                a.finish = column - 1
                b = { name: "", start: column, finish: f.finish, kind: f.kind,
                      align: f.align, guessed: false }
                out = append(out, a)
                out = append(out, b)
                done = true
            else
                if not done and column = f.start then
                    return { ok: false, why: "layout-split-start", layout: layout }
                end if
                out = append(out, f)
            end if
            at = f.finish + 1
        end for
        if not done then
            if column >= at and column <= t.width then
                out = append(out, { name: "", start: column, finish: t.width, kind: "text",
                                    align: "left", guessed: false })
                done = true
            end if
        end if
        if not done then
            return { ok: false, why: "layout-split-outside", layout: layout }
        end if
        t.fields = studio_fixed._names(out)
        layout.types[ti] = t
        return { ok: true, why: "layout-split", layout: layout }
    end function

    ' Join the field at `column` with the next one, the gap between them
    ' included.
    function merge_next(layout, key, column)
        ti = studio_fixed._type_index(layout, key)
        if ti < 0 then
            return { ok: false, why: "layout-no-type", layout: layout }
        end if
        t = layout.types[ti]
        i = 0
        hit = -1
        while i < count(t.fields)
            if column >= t.fields[i].start and column <= t.fields[i].finish then
                hit = i
            end if
            i = i + 1
        end while
        if hit < 0 then
            return { ok: false, why: "layout-merge-gap", layout: layout }
        end if
        if hit + 1 >= count(t.fields) then
            return { ok: false, why: "layout-merge-last", layout: layout }
        end if
        if t.fields[hit].name = "type" and layout.key_width > 0 then
            return { ok: false, why: "layout-merge-code", layout: layout }
        end if
        out = []
        i = 0
        while i < count(t.fields)
            f = t.fields[i]
            if i = hit then
                nx = t.fields[i + 1]
                f.finish = nx.finish
                if f.kind != nx.kind then
                    f.kind = "text"
                end if
                f.guessed = false
                out = append(out, f)
                i = i + 1
            else
                out = append(out, f)
            end if
            i = i + 1
        end while
        t.fields = out
        layout.types[ti] = t
        return { ok: true, why: "layout-merged", layout: layout }
    end function

    function rename(layout, key, column, name)
        ti = studio_fixed._type_index(layout, key)
        if ti < 0 then
            return { ok: false, why: "layout-no-type", layout: layout }
        end if
        name = trim(name)
        if name = "" then
            return { ok: false, why: "layout-no-name", layout: layout }
        end if
        t = layout.types[ti]
        i = 0
        while i < count(t.fields)
            f = t.fields[i]
            if column >= f.start and column <= f.finish then
                f.name = name
                t.fields[i] = f
                layout.types[ti] = t
                return { ok: true, why: "layout-renamed", layout: layout }
            end if
            i = i + 1
        end while
        return { ok: false, why: "layout-rename-gap", layout: layout }
    end function

    ' ---- what a person reads ----------------------------------------------------

    ' Two lines to lay over a raw line: the fields as [name...] spans, and a
    ' column scale (`----+----1----+----2`), both in the layout's units.
    function ruler(t, upto)
        line = ""
        at = 1
        for each f in t.fields
            if f.start > at then
                line = line + repeat(" ", f.start - at)
            end if
            w = f.finish - f.start + 1
            if w = 1 then
                line = line + left(f.name, 1)
            else if w = 2 then
                line = line + "[]"
            else
                nm = f.name
                if len(nm) > w - 2 then
                    nm = left(nm, w - 2)
                end if
                line = line + "[" + nm + repeat(" ", w - 2 - len(nm)) + "]"
            end if
            at = f.finish + 1
        end for
        scale = ""
        p = 1
        if upto < at - 1 then
            upto = at - 1
        end if
        while p <= upto
            if p - floor(p / 10) * 10 = 0 then
                d = string(floor(p / 10))
                scale = scale + right(d, 1)
            else if p - floor(p / 5) * 5 = 0 then
                scale = scale + "+"
            else
                scale = scale + "-"
            end if
            p = p + 1
        end while
        return line + "\n" + scale
    end function

    ' One line per field: `name  start-end  kind align [guessed]`.
    function describe(t)
        out = []
        for each f in t.fields
            s = f.name + "  " + string(f.start) + "-" + string(f.finish) + "  " + f.kind + " " + f.align
            if f.guessed then
                s = s + "  (guessed)"
            end if
            out = append(out, s)
        end for
        return out
    end function

    ' One line per type: its code, how it is padded, how many fields.
    function summary(layout)
        out = []
        for each t in layout.types
            k = t.key
            if k = "" then
                k = "(one type)"
            else
                k = "\"" + k + "\""
            end if
            pad = "padded to " + string(t.width)
            if not t.padded then
                pad = "trailing spaces stripped, at most " + string(t.width)
            end if
            out = append(out, k + ": " + string(t.lines) + " sampled, " + pad + ", " + string(count(t.fields)) + " fields")
        end for
        return out
    end function

    ' ---- a vendor's layout specification (2026-12-08) -------------------------
    '
    ' Matthew: vendors send a specification "sometimes". It is a TABLE -- per
    ' field a name, a start, an end or a length, often a record type and a
    ' data type -- copied out of a PDF or a spreadsheet as CSV or tabs.
    ' `rows` is that table already split into cells; the columns are found
    ' by the HEADER's words, so their order and spelling may vary. Positions
    ' are 1-based, as every specification writes them. Whether a type is
    ' padded is not in a specification: it is read off `smp`, the file's own
    ' sample (padded when every sampled line of the type is full width), as
    ' is a width past the last field (blank filler a spec leaves out), and
    ' `lines` is how many sampled lines are of it, so the commonest names the
    ' grid's columns as for a guessed layout. Answers { ok, why, detail,
    ' layout }.
    function from_spec(rows, smp, units)
        hi = -1
        roles = {}
        i = 0
        for each r in rows
            if hi < 0 and i < 20 then
                got = studio_fixed._spec_roles(r)
                if has(got, "start") and (has(got, "end") or has(got, "length")) then
                    hi = i
                    roles = got
                end if
            end if
            i = i + 1
        end for
        if hi < 0 then
            return { ok: false, why: "spec-no-columns", detail: "", layout: nothing }
        end if
        by = {}
        order = []
        rec = ""
        i = hi + 1
        while i < count(rows)
            r = rows[i]
            st = studio_fixed._spec_num(studio_fixed._spec_cell(r, roles, "start"))
            if st > 0 then
                if has(roles, "record") then
                    v = trim(studio_fixed._spec_cell(r, roles, "record"))
                    if v != "" then
                        rec = v
                    end if
                end if
                fin = studio_fixed._spec_num(studio_fixed._spec_cell(r, roles, "end"))
                if fin <= 0 then
                    ln = studio_fixed._spec_num(studio_fixed._spec_cell(r, roles, "length"))
                    if ln > 0 then
                        fin = st + ln - 1
                    end if
                end if
                if fin >= st then
                    nm = trim(studio_fixed._spec_cell(r, roles, "name"))
                    f = { name: nm, start: st, finish: fin,
                          kind: studio_fixed._spec_kind(studio_fixed._spec_cell(r, roles, "kind")),
                          align: "left", guessed: false }
                    if f.kind = "number" then
                        f.align = "right"
                    end if
                    if not has(by, rec) then
                        by[rec] = []
                        order = append(order, rec)
                    end if
                    by[rec] = append(by[rec], f)
                end if
            end if
            i = i + 1
        end while
        if count(order) = 0 then
            return { ok: false, why: "spec-no-fields", detail: "", layout: nothing }
        end if
        kw = 0
        if has(roles, "record") then
            kw = len(order[0])
            for each k in order
                if len(k) != kw or k = "" then
                    return { ok: false, why: "spec-codes", detail: json_encode(order), layout: nothing }
                end if
            end for
        end if
        types = []
        for each k in order
            fs = studio_fixed._spec_sorted(by[k])
            if kw > 0 then
                kept = [{ name: "type", start: 1, finish: kw, kind: "code", align: "fixed", guessed: false }]
                for each f in fs
                    if not (f.start = 1 and f.finish = kw) then
                        kept = append(kept, f)
                    end if
                end for
                fs = kept
            end if
            prev = nothing
            n = 0
            named = []
            for each f in fs
                n = n + 1
                if f.name = "" then
                    f.name = "field " + string(n)
                end if
                named = append(named, f)
                if prev != nothing and f.start <= prev.finish then
                    return { ok: false, why: "spec-overlap", layout: nothing,
                             detail: studio_fixed._spec_where(k) + f.name + " (" + string(f.start) + "-" + string(f.finish) + ") overlaps " + prev.name + " (" + string(prev.start) + "-" + string(prev.finish) + ")" }
                end if
                prev = f
            end for
            fs = studio_fixed._spec_names(named)
            ' The record's width is the spec's last end or the longest
            ' sampled line, whichever is more: a specification often stops
            ' at its last real field, and the file pads past it with blanks
            ' (a trailing gap, which must stay blank).
            width = fs[count(fs) - 1].finish
            seen = studio_fixed._lines_of(smp.lines, kw, k, units)
            lens = []
            for each ln in seen
                l = studio_fixed._len(ln, studio_fixed._units_for(ln, units))
                lens = append(lens, l)
                if l > width then
                    width = l
                end if
            end for
            padded = true
            for each l in lens
                if l != width then
                    padded = false
                end if
            end for
            types = append(types, { key: k, lines: count(seen), width: width, padded: padded, fields: fs })
        end for
        return { ok: true, why: "", detail: string(count(types)), layout:
                 { units: units, key_width: kw, types: types,
                   non_ascii: smp.non_ascii, utf8: smp.utf8 } }
    end function

    ' Which column of a specification's header holds what, by its words.
    ' Order matters: "end position" is an end before it is a position,
    ' "record type" a record before it is a type.
    function _spec_roles(cells)
        out = {}
        i = 0
        for each c in cells
            w = " " + trim(lower(replace(string(c), "_", " "))) + " "
            role = ""
            if studio_fixed._has_word(w, ["length", "len", "width", "size", "bytes"]) then
                role = "length"
            else if studio_fixed._has_word(w, ["end", "to", "stop", "thru", "through", "last"]) then
                role = "end"
            else if studio_fixed._has_word(w, ["start", "from", "begin", "beg", "first", "position", "pos", "column", "col"]) then
                role = "start"
            else if studio_fixed._has_word(w, ["record", "rec", "segment"]) then
                role = "record"
            else if studio_fixed._has_word(w, ["type", "format", "datatype", "picture", "pic", "kind"]) then
                role = "kind"
            else if studio_fixed._has_word(w, ["name", "field", "element", "item", "description", "desc"]) then
                role = "name"
            end if
            ' The first column of each role wins -- but a column with
            ' "name" in it beats an earlier "description".
            if role != "" and not has(out, role) then
                out[role] = i
            else if role = "name" and contains(w, " name ") then
                out[role] = i
            end if
            i = i + 1
        end for
        return out
    end function

    function _has_word(w, words)
        for each x in words
            if contains(w, " " + x + " ") then
                return true
            end if
        end for
        return false
    end function

    function _spec_cell(r, roles, role)
        if not has(roles, role) then
            return ""
        end if
        k = roles[role]
        if k >= count(r) then
            return ""
        end if
        return string(r[k])
    end function

    ' A whole number, or 0.
    function _spec_num(v)
        t = trim(v)
        if t = "" or not is_record(match(t, regex("^[0-9]+$"))) then
            return 0
        end if
        return number(t)
    end function

    ' A specification's data type in Studio's words: number, date or text.
    function _spec_kind(v)
        t = lower(trim(v))
        if t = "" then
            return "text"
        end if
        if contains(t, "date") or t = "d" or contains(t, "yyyy") then
            return "date"
        end if
        if t = "n" or starts_with(t, "num") or contains(t, "dec") or contains(t, "int") or contains(t, "amount") or starts_with(t, "9") or contains(t, "s9") then
            return "number"
        end if
        return "text"
    end function

    function _spec_sorted(fs)
        out = []
        for each f in fs
            j = 0
            while j < count(out) and out[j].start <= f.start
                j = j + 1
            end while
            head = slice(out, 0, j)
            tail = slice(out, j, count(out) - j)
            out = head
            out = append(out, f)
            for each x in tail
                out = append(out, x)
            end for
        end for
        return out
    end function

    ' Names made unique within a type: a second "filler" is "filler 2".
    function _spec_names(fs)
        seen = {}
        out = []
        for each f in fs
            base = f.name
            n = 1
            while has(seen, f.name)
                n = n + 1
                f.name = base + " " + string(n)
            end while
            seen[f.name] = true
            out = append(out, f)
        end for
        return out
    end function

    function _spec_where(k)
        if k = "" then
            return ""
        end if
        return "type " + k + ": "
    end function

end library
