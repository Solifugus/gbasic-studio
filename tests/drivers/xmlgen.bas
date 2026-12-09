' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' An XML data file with the shape batch files have -- a root holding many
' records, each with leaves and repeated children -- and KNOWN breakage, for
' the data view's XML half.
'
'   xmlgen.bas ORDERS PATH
'
' Deterministic. Every order is 12 lines (`<order>` to `</order>`), after a
' declaration, a DOCTYPE with an entity and the root's start tag. Each order
' holds a customer, a date, two items (sku, qty, price) and an empty note.
' Well-formed but awkward, so a scanner must not report them:
'   order    5  a comment over 300 lines, holding markup (crosses blocks)
'   order   20  a customer of entity references: &amp; &co; &#169; &#x263A;
'   order   30  CDATA holding < and &
'   order   40  a start tag across two lines, the attribute on the second
'   order   45  a processing instruction
' Planted (each in that order):
'   order  100  a bare & in the customer
'   order  200  a < that starts no tag
'   order  300  </custmer> for </customer>
'   order  400  an attribute without quotes
'   order  500  a stray </sku> after the first item
'   order  600  a byte that is not UTF-8 (0xE9) in the customer
' And at the end: the LAST order is never closed, a second root follows the
' root, and a comment the file ends inside.

function customer(i)
  firsts = ["Ana", "José", "Björn", "Zoë", "Priya", "Wei", "Kwame", "Olga"]
  lasts = ["Smith", "García", "Müller", "Okafor", "Lindqvist", "Nguyen", "Dubois"]
  k = i - floor(i / count(firsts)) * count(firsts)
  j = (i * 3) - floor((i * 3) / count(lasts)) * count(lasts)
  return firsts[k] + " " + lasts[j]
end function

function order(i, last)
  out = []
  out = append(out, "  <order id=\"A" + string(i) + "\">")
  cu = "    <customer>" + customer(i) + "</customer>"
  if i = 20 then
    cu = "    <customer>Smith &amp; Sons for &co; &#169; &#x263A;</customer>"
  end if
  if i = 30 then
    cu = "    <customer><![CDATA[ a < b & c ]]></customer>"
  end if
  if i = 40 then
    cu = "    <customer\n      kind=\"company\">Acme</customer>"
  end if
  if i = 100 then
    cu = "    <customer>Smith & Sons</customer>"
  end if
  if i = 200 then
    cu = "    <customer>a < b</customer>"
  end if
  if i = 300 then
    cu = "    <customer>Bob</custmer>"
  end if
  if i = 400 then
    cu = "    <customer kind=company>Bob</customer>"
  end if
  if i = 600 then
    cu = "    <customer>CAF" + from_bytes([233]) + "</customer>"
  end if
  out = append(out, cu)
  if i = 45 then
    out = append(out, "    <?audit checked=\"yes\"?>")
  end if
  out = append(out, "    <date>2026-12-" + string(10 + i - floor(i / 18) * 18) + "</date>")
  if i = 5 then
    c = ["    <!-- a long note, holding <markup> and </markup>:"]
    k = 0
    while k < 300
      c = append(c, "         <item><sku>not a sku</sku></item>")
      k = k + 1
    end while
    out = append(out, join(c, "\n") + "\n    -->")
  end if
  n = 1
  while n <= 2
    out = append(out, "    <item n=\"" + string(n) + "\">")
    out = append(out, "      <sku>SKU-" + string(i * 10 + n) + "</sku>")
    out = append(out, "      <qty>" + string(n) + "</qty>")
    if i = 500 and n = 1 then
      out = append(out, "      </sku>")
    end if
    out = append(out, "    </item>")
    n = n + 1
  end while
  out = append(out, "    <note/>")
  if not last then
    out = append(out, "  </order>")
  end if
  return join(out, "\n") + "\n"
end function

program main(args)
  total = number(args[0])
  out{file} = args[1]
  write(out, "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE orders [\n  <!ENTITY co \"Acme &#38; Co\">\n]>\n<orders batch=\"B-1\">\n")
  chunk = []
  i = 1
  while i <= total
    chunk = append(chunk, order(i, i = total))
    if count(chunk) >= 500 then
      append(out, join(chunk, ""))
      chunk = []
    end if
    i = i + 1
  end while
  if count(chunk) > 0 then
    append(out, join(chunk, ""))
  end if
  append(out, "</orders>\n<extra/>\n<!-- the end, never closed\n")
end program
