' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_find — Find and Replace, with Notepad++'s options (the user's ask,
' 2026-10-30 and 2026-12-01). The ENGINE: what a search means and what it
' finds, over plain text. No window, no document manager; `studio_ui` decides
' what a press does with it, and `ui_find` asserts all of it headlessly.
'
' Every mode compiles to ONE gBASIC regex (PCRE2), so there is one matcher and
' one notion of a position:
'   normal    the text, quoted (`\Q...\E`): every character means itself
'   extended  the text after Notepad++'s escapes -- \n \r \t \0 \\ \xNN
'             \uNNNN \dNNN \oNNN -- then quoted
'   regex     the text as PCRE2 reads it, `^` and `$` at every line
'             (Notepad++'s default), `.` across a newline only when asked
' "Match whole word only" is a lookaround on each side, `(?<!\w)` and
' `(?!\w)`, rather than `\b`: a search for `.x` is whole when nothing
' word-like touches it, which `\b.x` would not say.
'
' POSITIONS are CODEPOINT offsets from 0, which is what `match_all` answers,
' and a range comes back as 1-based line and column too -- the caret
' positions the "selection" property and `ui.replace_text` take, so a match goes
' straight into the editor.
'
' A BUFFER'S LINE ENDS ARE \n. Studio reads a CRLF file into LF and writes it
' back CRLF (`studio_docs`), so `\r\n` typed into Extended or Regular
' expression is read as `\n`, which is what the person meant by it.

library studio_find

    ' ---- the question --------------------------------------------------------

    ' The options, as the window's form is bound to them. `mode` is one of
    ' modes(); everything else is a boolean or text.
    function default_options()
        return { what: "", with: "", mode: "normal", match_case: false,
                 whole_word: false, wrap: true, backward: false,
                 in_selection: false, dot_newline: false,
                 op: "next", apply_to: "file", replace: false,
                 folder: "", filters: "", subfolders: true, hidden: false }
    end function

    ' What a press DOES (the window's "Do"), and where (its "Apply to") --
    ' Matthew's redesign, 2026-12-01: one Up and one Down button run the
    ' chosen operation, so the window holds two choices instead of eleven
    ' buttons. With Replace ticked, Next replaces the match shown and moves
    ' on, and All replaces every one; Count and Mark ignore it.
    function ops()
        return ["next", "all", "count", "mark"]
    end function

    function op_label(op)
        if op = "all" then
            return "All"
        end if
        if op = "count" then
            return "Count"
        end if
        if op = "mark" then
            return "Mark"
        end if
        return "Next"
    end function

    function scopes()
        return ["file", "open", "folder"]
    end function

    function scope_label(sc)
        if sc = "open" then
            return "All open files"
        end if
        if sc = "folder" then
            return "Files in a folder"
        end if
        return "Current file"
    end function

    function modes()
        return ["normal", "extended", "regex"]
    end function

    function mode_label(m)
        if m = "extended" then
            return "Extended (\\n, \\r, \\t, \\0, \\x...)"
        end if
        if m = "regex" then
            return "Regular expression"
        end if
        return "Normal"
    end function

    ' Compile the options into a regex. Returns { ok, re, why, detail }.
    ' A pattern PCRE2 refuses is answered, not raised: it is something a person
    ' typed a moment ago, and the reason is what they need to fix it.
    function compile(o)
        if o.what = "" then
            return { ok: false, re: nothing, why: "find-empty", detail: "" }
        end if
        body = ""
        if o.mode = "regex" then
            body = replace(o.what, "\\r\\n", "\\n")
        else
            t = o.what
            if o.mode = "extended" then
                t = studio_find.unescape(t)
                t = replace(t, "\r\n", "\n")
            end if
            body = studio_find.quote_literal(t)
        end if
        if o.whole_word then
            body = "(?<!\\w)(?:" + body + ")(?!\\w)"
        end if
        flags = ""
        if not o.match_case then
            flags = flags + "i"
        end if
        if o.mode = "regex" then
            flags = flags + "m"
            if o.dot_newline then
                flags = flags + "s"
            end if
        end if
        re = nothing
        on error goto next
        if flags = "" then
            re = regex(body)
        else
            re = regex(body, flags)
        end if
        if error then
            msg = error.message
            error.clear()
            return { ok: false, re: nothing, why: "find-bad-regex", detail: msg }
        end if
        return { ok: true, re: re, why: "", detail: "" }
    end function

    ' Text that means only itself to PCRE2. `\Q...\E` quotes everything but a
    ' literal `\E`, which ends the quote, so that one is spelt out.
    function quote_literal(t)
        return "\\Q" + replace(t, "\\E", "\\E\\\\E\\Q") + "\\E"
    end function

    ' Notepad++'s Extended escapes. An escape it does not know is kept as
    ' written, backslash and all, which is what Notepad++ does too.
    function unescape(t)
        out = ""
        n = len(t)
        i = 0
        while i < n
            ch = mid(t, i, 1)
            if ch != "\\" or i + 1 >= n then
                out = out + ch
                i = i + 1
                continue
            end if
            nx = mid(t, i + 1, 1)
            took = 2
            rep = ""
            if nx = "n" then
                rep = "\n"
            else if nx = "r" then
                rep = "\r"
            else if nx = "t" then
                rep = "\t"
            else if nx = "0" then
                rep = chr(0)
            else if nx = "\\" then
                rep = "\\"
            else if nx = "x" then
                v = studio_find._radix(mid(t, i + 2, 2), 16, 2)
                if v >= 0 then
                    rep = chr(v)
                    took = 4
                end if
            else if nx = "u" then
                v = studio_find._radix(mid(t, i + 2, 4), 16, 4)
                if v >= 0 then
                    rep = chr(v)
                    took = 6
                end if
            else if nx = "d" then
                v = studio_find._radix(mid(t, i + 2, 3), 10, 3)
                if v >= 0 and v < 256 then
                    rep = chr(v)
                    took = 5
                end if
            else if nx = "o" then
                v = studio_find._radix(mid(t, i + 2, 3), 8, 3)
                if v >= 0 and v < 256 then
                    rep = chr(v)
                    took = 5
                end if
            end if
            if rep = "" then
                out = out + ch
                i = i + 1
            else
                out = out + rep
                i = i + took
            end if
        end while
        return out
    end function

    ' `digits` exactly `want` long in `base`, or -1.
    function _radix(digits, base, want)
        if len(digits) != want then
            return -1
        end if
        v = 0
        i = 0
        while i < want
            c = lower(mid(digits, i, 1))
            d = find("0123456789abcdef", c)
            if is_unknown(d) or d = nothing then
                return -1
            end if
            if d >= base then
                return -1
            end if
            v = v * base + d
            i = i + 1
        end while
        return v
    end function

    ' ---- what it finds -------------------------------------------------------

    ' Where each line starts, in codepoints, so an offset becomes a line and a
    ' column without walking the text again.
    function line_starts(text)
        starts = [0]
        at = 0
        lines = split(text, "\n")
        i = 0
        while i < count(lines) - 1
            at = at + len(lines[i]) + 1
            starts = append(starts, at)
            i = i + 1
        end while
        return starts
    end function

    ' An offset as a 1-based caret position { line, column }.
    function pos(starts, off)
        lo = 0
        hi = count(starts) - 1
        while lo < hi
            mid_i = floor((lo + hi + 1) / 2)
            if starts[mid_i] <= off then
                lo = mid_i
            else
                hi = mid_i - 1
            end if
        end while
        return { line: lo + 1, column: off - starts[lo] + 1 }
    end function

    ' Every match in `text`, each { start, length, text, groups, named, line,
    ' column, line2, column2 }. `within` limits it to matches lying wholly
    ' inside { start, end } (In selection), or is `nothing` for the whole text.
    function matches(text, re, within)
        starts = studio_find.line_starts(text)
        out = []
        for each m in match_all(text, re)
            keep = true
            if within != nothing then
                keep = m.start >= within.start and m.start + m.length <= within["end"]
            end if
            if keep then
                a = studio_find.pos(starts, m.start)
                b = studio_find.pos(starts, m.start + m.length)
                nm = nothing
                if has(m, "named") then
                    nm = m.named
                end if
                out = append(out, { start: m.start, length: m.length, text: m.text,
                                    groups: m.groups, named: nm,
                                    line: a.line, column: a.column,
                                    line2: b.line, column2: b.column })
            end if
        end for
        return out
    end function

    ' The next match after the selection `sel` ({ start, end } in codepoints;
    ' a bare caret is start = end), or before it going backward. Returns
    ' { found, match, wrapped }. A match identical to the selection is the one
    ' already shown, so it is passed over -- which is also what keeps a
    ' zero-length match from being found forever at one place.
    function next_match(all, sel, backward, wrap)
        if count(all) = 0 then
            return { found: false, match: nothing, wrapped: false }
        end if
        if not backward then
            for each m in all
                same = m.start = sel.start and m.start + m.length = sel["end"]
                if m.start >= sel["end"] and not same then
                    return { found: true, match: m, wrapped: false }
                end if
                if m.start > sel.start and m.length = 0 and not same then
                    if m.start >= sel["end"] then
                        return { found: true, match: m, wrapped: false }
                    end if
                end if
            end for
            if wrap then
                return { found: true, match: all[0], wrapped: true }
            end if
            return { found: false, match: nothing, wrapped: false }
        end if
        i = count(all) - 1
        while i >= 0
            m = all[i]
            same = m.start = sel.start and m.start + m.length = sel["end"]
            if m.start + m.length <= sel.start and not same then
                return { found: true, match: m, wrapped: false }
            end if
            i = i - 1
        end while
        if wrap then
            return { found: true, match: all[count(all) - 1], wrapped: true }
        end if
        return { found: false, match: nothing, wrapped: false }
    end function

    ' ---- what it puts back ---------------------------------------------------

    ' The replacement for one match. Normal: as typed. Extended: its escapes.
    ' Regular expression: `$0`/`$&` the match, `$1`..`$9` and `\1`..`\9` and
    ' `${n}` a group, `${name}` a named group, `\n \r \t \\ \$` -- the forms
    ' Notepad++ accepts. A group that took no part is "".
    function expand(o, m)
        if o.mode = "normal" then
            return o.with
        end if
        if o.mode = "extended" then
            return studio_find.unescape(o.with)
        end if
        t = o.with
        out = ""
        n = len(t)
        i = 0
        while i < n
            ch = mid(t, i, 1)
            nx = ""
            if i + 1 < n then
                nx = mid(t, i + 1, 1)
            end if
            if ch = "$" and nx = "{" then
                close = find(mid(t, i + 2, n - i - 2), "}")
                if not is_unknown(close) and close != nothing then
                    key = mid(t, i + 2, close)
                    out = out + studio_find._group(m, key)
                    i = i + 3 + close
                    continue
                end if
            end if
            if (ch = "$" or ch = "\\") and studio_find._is_digit(nx) then
                out = out + studio_find._group(m, nx)
                i = i + 2
                continue
            end if
            if ch = "$" and nx = "&" then
                out = out + m.text
                i = i + 2
                continue
            end if
            if ch = "\\" and nx != "" then
                if nx = "n" then
                    out = out + "\n"
                else if nx = "r" then
                    out = out + "\r"
                else if nx = "t" then
                    out = out + "\t"
                else
                    out = out + nx
                end if
                i = i + 2
                continue
            end if
            out = out + ch
            i = i + 1
        end while
        return out
    end function

    function _is_digit(c)
        if c = "" then
            return false
        end if
        return contains("0123456789", c)
    end function

    function _group(m, key)
        if studio_find._is_digit(key) and len(key) <= 2 then
            k = number(key)
            if k = 0 then
                return m.text
            end if
            if k <= count(m.groups) then
                g = m.groups[k - 1]
                if is_unknown(g) or g = nothing then
                    return ""
                end if
                return g
            end if
            return ""
        end if
        if m.named != nothing then
            if has(m.named, key) then
                g = m.named[key]
                if is_unknown(g) or g = nothing then
                    return ""
                end if
                return g
            end if
        end if
        return ""
    end function

    ' Every match replaced: { text, count, edits }. `edits` are the ranges in
    ' the ORIGINAL text with their replacements, the shape `ui.replace_text`
    ' applies as one undoable step; `text` is the result, for a file that is
    ' not open in an editor.
    function replace_all(text, o, re, within)
        all = studio_find.matches(text, re, within)
        edits = []
        out = ""
        at = 0
        for each m in all
            r = studio_find.expand(o, m)
            edits = append(edits, { line: m.line, column: m.column, line2: m.line2,
                                    column2: m.column2, text: r })
            out = out + mid(text, at, m.start - at) + r
            at = m.start + m.length
        end for
        out = out + mid(text, at, len(text) - at)
        return { text: out, count: count(all), edits: edits }
    end function

    ' ---- Find in Files -------------------------------------------------------

    ' Notepad++'s filter: names separated by spaces or `;`, `*` and `?` as
    ' wildcards, `!` in front to leave a name out. None at all is every file.
    function filter_parts(filters)
        inc = []
        exc = []
        for each piece in split(replace(filters, ";", " "), " ")
            p = trim(piece)
            if p != "" then
                if left(p, 1) = "!" then
                    exc = append(exc, studio_find._glob(mid(p, 1, len(p) - 1)))
                else
                    inc = append(inc, studio_find._glob(p))
                end if
            end if
        end for
        return { include: inc, exclude: exc }
    end function

    function _glob(g)
        body = ""
        n = len(g)
        i = 0
        while i < n
            ch = mid(g, i, 1)
            if ch = "*" then
                body = body + ".*"
            else if ch = "?" then
                body = body + "."
            else
                body = body + studio_find.quote_literal(ch)
            end if
            i = i + 1
        end while
        return regex("^" + body + "$", "i")
    end function

    function name_wanted(name, fp)
        for each x in fp.exclude
            if contains(name, x) then
                return false
            end if
        end for
        if count(fp.include) = 0 then
            return true
        end if
        for each x in fp.include
            if contains(name, x) then
                return true
            end if
        end for
        return false
    end function

    ' How many files a search will look at before it stops and says so, and
    ' how large one may be. A folder pointed at the wrong place (a home
    ' directory, a build tree) should come back with a sentence, not a hang.
    function file_cap()
        return 20000
    end function

    function size_cap()
        return 8000000
    end function

    ' The files under `folder` a search looks at, sorted, as
    ' { files, skipped_hidden, capped }. A folder that cannot be read is
    ' skipped, as the browser's tree skips one.
    function files_under(folder, o)
        fp = studio_find.filter_parts(o.filters)
        out = []
        capped = false
        queue = [folder]
        depth = { }
        depth[folder] = 0
        while count(queue) > 0 and not capped
            dir_path = queue[0]
            queue = studio_find._rest(queue)
            d{dir} = dir_path
            entries = []
            on error goto next
            entries = list(d)
            if error then
                error.clear()
                entries = []
            end if
            names_f = []
            names_d = []
            for each e in entries
                if e.type = "folder" then
                    names_d = append(names_d, e.name)
                else
                    names_f = append(names_f, e.name)
                end if
            end for
            for each nm in sort(names_f)
                hidden = left(nm, 1) = "."
                if (o.hidden or not hidden) and studio_find.name_wanted(nm, fp) then
                    out = append(out, dir_path + "/" + nm)
                    if count(out) >= studio_find.file_cap() then
                        capped = true
                    end if
                end if
            end for
            if o.subfolders and depth[dir_path] < 64 then
                for each nm in sort(names_d)
                    hidden = left(nm, 1) = "."
                    if o.hidden or not hidden then
                        child = dir_path + "/" + nm
                        depth[child] = depth[dir_path] + 1
                        queue = append(queue, child)
                    end if
                end for
            end if
        end while
        return { files: out, capped: capped }
    end function

    function _rest(a)
        out = []
        i = 1
        while i < count(a)
            out = append(out, a[i])
            i = i + 1
        end while
        return out
    end function

    ' A file's text for searching, or `nothing` when it should not be searched:
    ' too large, unreadable, or BINARY (a NUL in it), which Notepad++ skips too.
    ' CRLF is read as LF, as an editor holds it, so a line number means the
    ' same thing in the results and in the tab the result opens.
    function file_text(path)
        f{file} = path
        t = nothing
        on error goto next
        t = read(f)
        if error then
            error.clear()
            return nothing
        end if
        if not is_string(t) then
            return nothing
        end if
        if byte_count(t) > studio_find.size_cap() then
            return nothing
        end if
        if contains(t, chr(0)) then
            return nothing
        end if
        return replace(t, "\r\n", "\n")
    end function

    ' One result row: where, and the line it is on, cut short for the pane.
    function hit(path, doc_id, line_text, m)
        lt = line_text
        if len(lt) > 200 then
            lt = left(lt, 200) + "…"
        end if
        return { path: path, doc_id: doc_id, line: m.line, column: m.column,
                 line2: m.line2, column2: m.column2, text: lt }
    end function

    ' The rows for one text's matches.
    function hits_in(path, doc_id, text, all)
        lines = split(text, "\n")
        out = []
        for each m in all
            out = append(out, studio_find.hit(path, doc_id, lines[m.line - 1], m))
        end for
        return out
    end function

end library
