' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' studio_xml — a LARGE XML file checked and located without holding it
' (Matthew's data view, 2026-12-08: "the raw text, windowed", with the
' element path at the caret and what is not well-formed in a Problems list).
'
' Not a parser and not libxml2: `xml.parse` holds the tree and `xml.reader`
' stops at the FIRST fault, where a data file wants every fault it has. So
' this is a SCANNER over markup with a stack of open elements, which
' recovers after a fault and goes on: an end tag closing an element further
' down the stack closes the ones above it (each named), one closing
' nothing is reported and skipped.
'
' FAST BECAUSE C DOES THE COMMON CASE. Tokenizing every tag in gBASIC was
' 16.5 s for a generated 170 MB file of orders (12.4 million tags). Instead
' a segment's complete leaf elements -- `<sku>A-1</sku>`, `<note/>` -- are
' replaced by a bare `<sku/>` in C, again and again until nothing changes,
' so a whole well-formed record becomes `<order/>` and only what is still
' open at a segment's edge is left for gBASIC's loop: 1.8 s, 538 tags
' (measured). The marker keeps the element's NAME, so a parent still counts
' its children and the path can say `order[1834201]`.
'
' A segment is one 256-line block of the data index, and the state BEFORE
' each block is kept (`marks`): the open elements, each with its position
' among its siblings and how many children of each name it has had so far,
' and any comment or tag the block starts inside. The path at a caret is
' then one block's scan from its mark.
'
' When the fast pass meets anything that is not plainly well-formed (a stray
' `<` or `&`, malformed attributes, a mismatched end tag), the block is
' scanned again token by token from its mark, with LINE numbers, and that
' exact pass is what is reported. A well-formed block never pays for it.
'
' Not checked: duplicate attributes, names against XML's full Name
' production (non-ASCII names are accepted), entity declarations, DTD
' validity, namespaces, `--` inside a comment. Toolkit-free; `studio_data` calls it.

library studio_xml

    ' A name, loosely: anything up to white space or markup. A name XML
    ' would refuse (starting with a digit) is not this scanner's business.
    function _name()
        return "[^\\s<>/=!?\"'&;]+"
    end function

    function _attrs()
        n = studio_xml._name()
        return "(?:\\s+" + n + "\\s*=\\s*(?:\"[^\"<]*+\"|'[^'<]*+'))*+"
    end function

    ' What is passed over whole: a comment, CDATA, an instruction, a
    ' DOCTYPE. NO REPEATED GROUP THAT BACKTRACKS: `(?:(?!-->)[\s\S])*` over a
    ' 300-line comment raised "JIT stack limit reached" (measured), so each
    ' body is a possessive run (`++`, `*+`) that keeps no stack.
    function _junk()
        return "<!--(?:[^-]++|-(?!->))*+-->|<!\\[CDATA\\[(?:[^\\]]++|\\](?!\\]>))*+\\]\\]>|<\\?(?:[^?]++|\\?(?!>))*+\\?>|<!DOCTYPE(?:[^<>\\[]++|\\[[^\\]]*+\\])*+>"
    end function

    ' The compiled expressions, made once per file (a JIT compile is about a
    ' millisecond, which a call per block would pay 26,000 times).
    function regexes()
        n = studio_xml._name()
        a = studio_xml._attrs()
        ref = "(?:" + n + "|#[0-9]+|#x[0-9A-Fa-f]+);"
        return {
            leaf: regex("<(" + n + ")" + a + "\\s*(?:/>|>(?:[^<]++|<" + n + "/>)*+</\\1\\s*>)"),
            junk: regex(studio_xml._junk()),
            tail: regex("(?:<!--(?:[^-]++|-(?!->))*+|<!\\[CDATA\\[(?:[^\\]]++|\\](?!\\]>))*+|<[^<>]*+)$"),
            amp: regex("&(?!" + ref + ")"),
            tok: regex(studio_xml._junk() + "|<(/?)(" + n + ")([^<>]*?)(/?)>|<|&(?!" + ref + ")"),
            attrs: regex("^" + a + "\\s*$"),
            open_attr: regex("\\s(" + n + ")\\s*=\\s*(?:\"[^\"]*|'[^']*)$")
        }
    end function

    ' The state before the first line of a file.
    function fresh()
        return { stack: [], root: "none", kids: {}, rkids: {}, pend: "", pend_line: 0 }
    end function

    ' ---- one segment ----------------------------------------------------------

    ' Scan `text` (whole lines, each ending "\n", the file's last perhaps
    ' not), whose first line is file line `first`, from `state`. Answers
    ' { state, problems } -- problems { line, kind, detail }, in order.
    ' `last` says the file ends here: what is still open is then reported.
    function scan(rx, state, text, first, last)
        got = studio_xml._fast(rx, state, text, first)
        if got.ok then
            got = { state: got.state, problems: [] }
        else
            got = studio_xml._exact(rx, state, text, first, false)
        end if
        if last then
            ' The segment's lines each end "\n", so its last is one less.
            got = studio_xml._finish(got, first + studio_xml._newlines(text) - 1)
        end if
        return got
    end function

    ' The common case: collapse what is complete, walk what is left. Answers
    ' { ok, state }; not ok means something here wants the exact pass.
    function _fast(rx, state, text, first)
        body = state.pend + text
        if contains(body, rx.amp) then
            return { ok: false, state: state }
        end if
        base = state.pend_line
        if state.pend = "" then
            base = first
        end if
        pend = ""
        pend_line = base
        t = match(body, rx.tail)
        if not is_unknown(t) then
            pend = mid(body, t.start, t.length)
            body = left(body, t.start)
            pend_line = base + studio_xml._newlines(body)
        end if
        body = replace(body, rx.junk, "")
        size = -1
        while byte_count(body) != size
            size = byte_count(body)
            body = replace(body, rx.leaf, "<$1/>")
        end while
        st = state
        for each m in match_all(body, rx.tok)
            g = m.groups
            if is_unknown(g[1]) then
                ' A stray `<` or `&` -- or a comment the junk pass would have
                ' taken, which cannot be left after it.
                return { ok: false, state: state }
            end if
            if g[0] = "" and g[2] != "" then
                if not contains(g[2], rx.attrs) then
                    return { ok: false, state: state }
                end if
            end if
            r = studio_xml._tag(st, g[0] = "/", g[1], g[3] = "/")
            if r.problem != "" then
                return { ok: false, state: state }
            end if
            st = r.state
        end for
        st.pend = pend
        st.pend_line = pend_line
        return { ok: true, state: st }
    end function

    ' Token by token, with lines. `path` stops short of reporting and
    ' answers the state with the unfinished tag at the end of `text` (a
    ' caret inside a start tag is in that element).
    function _exact(rx, state, text, first, path)
        body = state.pend + text
        base = state.pend_line
        if state.pend = "" then
            base = first
        end if
        pend = ""
        t = match(body, rx.tail)
        if not is_unknown(t) then
            pend = mid(body, t.start, t.length)
            body = left(body, t.start)
        end if
        probs = []
        st = state
        for each m in match_all(body, rx.tok)
            g = m.groups
            if is_unknown(g[1]) then
                ' A comment, CDATA, an instruction or a DOCTYPE is passed
                ' over; what is left is a stray `<` or `&`.
                if not path and (m.text = "<" or m.text = "&") then
                    ln = base + studio_xml._newlines(left(body, m.start))
                    if m.text = "<" then
                        probs = append(probs, { line: ln, kind: "tag", detail: "a < that starts no well-formed tag" })
                    else
                        probs = append(probs, { line: ln, kind: "ampersand", detail: "an & that is not an entity reference (write &amp;)" })
                    end if
                end if
            else
                if not path and g[0] = "" and g[2] != "" then
                    if not contains(g[2], rx.attrs) then
                        ln = base + studio_xml._newlines(left(body, m.start))
                        probs = append(probs, { line: ln, kind: "attributes", detail: "<" + g[1] + "> has malformed attributes" })
                    end if
                end if
                r = studio_xml._tag(st, g[0] = "/", g[1], g[3] = "/")
                st = r.state
                if r.problem != "" and not path then
                    ln = base + studio_xml._newlines(left(body, m.start))
                    probs = append(probs, { line: ln, kind: r.problem, detail: r.detail })
                end if
            end if
        end for
        st.pend = pend
        st.pend_line = base + studio_xml._newlines(body)
        return { state: st, problems: probs }
    end function

    ' One tag through the stack. Answers { state, problem, detail }.
    function _tag(st, closing, name, empty)
        if closing then
            k = count(st.stack) - 1
            while k >= 0
                if st.stack[k].name = name then
                    break
                end if
                k = k - 1
            end while
            if k < 0 then
                return { state: st, problem: "stray-close", detail: "</" + name + "> closes nothing that is open" }
            end if
            problem = ""
            detail = ""
            if k < count(st.stack) - 1 then
                problem = "mismatch"
                detail = "</" + name + "> while " + studio_xml._path(st) + " is still open"
            end if
            if k = 0 then
                st.root = "closed"
                st.rkids = st.stack[0].kids
            end if
            st.stack = slice(st.stack, 0, k)
            return { state: st, problem: problem, detail: detail }
        end if
        problem = ""
        detail = ""
        depth = count(st.stack)
        if depth = 0 then
            if st.root = "closed" then
                problem = "root"
                detail = "<" + name + "> after the root element closed (a second root)"
            end if
            if empty then
                st.root = "closed"
            else
                st.root = "open"
            end if
            n = 1
            if has(st.kids, name) then
                n = st.kids[name] + 1
            end if
            st.kids[name] = n
        else
            top = st.stack[depth - 1]
            n = 1
            if has(top.kids, name) then
                n = top.kids[name] + 1
            end if
            top.kids[name] = n
            st.stack[depth - 1] = top
        end if
        if not empty then
            st.stack = append(st.stack, { name: name, at: n, kids: {} })
        end if
        return { state: st, problem: problem, detail: detail }
    end function

    function _finish(got, last_line)
        st = got.state
        probs = got.problems
        if st.pend != "" then
            what = "a tag"
            if starts_with(st.pend, "<!--") then
                what = "a comment"
            end if
            if starts_with(st.pend, "<![CDATA[") then
                what = "a CDATA section"
            end if
            probs = append(probs, { line: st.pend_line, kind: "unfinished", detail: "the file ends inside " + what })
        end if
        if count(st.stack) > 0 then
            probs = append(probs, { line: last_line, kind: "unclosed", detail: "the file ends with " + studio_xml._path(st) + " still open" })
        end if
        if st.root = "none" and st.pend = "" then
            probs = append(probs, { line: last_line, kind: "root", detail: "no root element" })
        end if
        return { state: st, problems: probs }
    end function

    ' ---- records: the root's repeating children ------------------------------

    ' How many children of each name the root has had, up to `state`.
    function root_counts(state)
        if count(state.stack) > 0 then
            return state.stack[0].kids
        end if
        return state.rkids
    end function

    ' Where each `name` child of the root STARTS in `text` (a block, scanned
    ' from its mark `state`): [{ line, column }], column 0-based codepoints.
    function starts(rx, state, text, first, name)
        body = state.pend + text
        base = state.pend_line
        if state.pend = "" then
            base = first
        end if
        t = match(body, rx.tail)
        if not is_unknown(t) then
            body = left(body, t.start)
        end if
        out = []
        st = state
        line = base
        at = 0
        for each m in match_all(body, rx.tok)
            g = m.groups
            if not is_unknown(g[1]) then
                if g[0] = "" and g[1] = name and count(st.stack) = 1 then
                    seg = mid(body, at, m.start - at)
                    line = line + studio_xml._newlines(seg)
                    at = m.start
                    lead = mid(body, 0, m.start)
                    nl = studio_xml._last_newline(lead)
                    out = append(out, { line: line, column: m.start - nl - 1 })
                end if
                st = studio_xml._tag(st, g[0] = "/", g[1], g[3] = "/").state
            end if
        end for
        return out
    end function

    ' The codepoint index of the last "\n" in `s`, -1 for none.
    function _last_newline(s)
        m = match(s, "\n[^\n]*$")
        if is_unknown(m) then
            return -1
        end if
        return m.start
    end function

    ' How far an element runs: `text` starts at its start tag. Answers the
    ' codepoint just past its end tag, or -1 when `text` ends first.
    function element_end(rx, text)
        depth = 0
        for each m in match_all(text, rx.tok)
            g = m.groups
            if not is_unknown(g[1]) then
                if g[0] = "/" then
                    depth = depth - 1
                else if g[3] != "/" then
                    depth = depth + 1
                end if
                if depth <= 0 then
                    return m.start + m.length
                end if
            end if
        end for
        return -1
    end function

    ' ---- the path at a caret --------------------------------------------------

    ' `text` is everything from the block's first line up to the caret,
    ' `rest` the caret's line after it (a caret inside a tag's name is in
    ' that element); `state` the block's mark. Answers the path, XPath's way:
    ' `/orders/order[3]/item[2]/sku[1]`, `/orders/order[3]/@id` inside an
    ' attribute's value, "(in a comment)" inside one, "" before the root.
    function path_at(rx, state, text, rest, first)
        got = studio_xml._exact(rx, state, text, first, true)
        st = got.state
        tail = st.pend
        if starts_with(tail, "<!--") then
            return studio_xml._path(st) + " (in a comment)"
        end if
        if starts_with(tail, "<![CDATA[") then
            return studio_xml._path(st) + " (in CDATA)"
        end if
        if starts_with(tail, "<") and not starts_with(tail, "</") and not starts_with(tail, "<?") and not starts_with(tail, "<!") then
            m = match(tail + default(rest, ""), "^<(" + studio_xml._name() + ")")
            if not is_unknown(m) then
                r = studio_xml._tag(st, false, m.groups[0], false)
                st = r.state
                a = match(tail, rx.open_attr)
                if not is_unknown(a) then
                    return studio_xml._path(st) + "/@" + a.groups[0]
                end if
            end if
        end if
        return studio_xml._path(st)
    end function

    function _path(st)
        p = ""
        k = 0
        for each e in st.stack
            if k = 0 then
                p = "/" + e.name
            else
                p = p + "/" + e.name + "[" + string(e.at) + "]"
            end if
            k = k + 1
        end for
        return p
    end function

    function _newlines(s)
        return byte_count(s) - byte_count(replace(s, "\n", ""))
    end function

end library
