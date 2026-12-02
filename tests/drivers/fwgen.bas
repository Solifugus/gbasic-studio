' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' A FIXED-WIDTH data file with the structure real ones have, and KNOWN
' breakage, for the data view's fixed-width half.
'
'   fwgen.bas ROWS PATH
'
' Deterministic -- no randomness -- so one row count gives one file. The
' layout, 1-based columns:
'   HDR  one header record, padded to 80
'   D    detail, padded to 80: type 1, account 2-11 (digits), name 13-37
'        (left, accented letters), amount 38-49 (right, two decimals,
'        sometimes negative), date 51-58 (YYYYMMDD), status 60-62
'   E    item, the middle 40-60% of the file, TRAILING SPACES STRIPPED: type
'        1, sku 2-15 (left), qty 16-21 (right), price 22-31 (right),
'        description 34- (left, to the line's end)
'   TRL  one trailer record, padded to 80
' Planted (1-based data record numbers, the file line is one more):
'   record  1000  a name one character too long: the rest of the line shifts
'   record  2000  a tab where the space before the date belongs
'   record  3000  an unknown record type, X
'   record  4000  a byte that is not UTF-8 in the name (0xE9)
'   record  7000  blank
' Records past the file's size are simply not planted.

function pad(s, w)
  if len(s) >= w then
    return left(s, w)
  end if
  return s + repeat(" ", w - len(s))
end function

' Spaces to width `w`, never cut: a line too long stays too long.
function fill(s, w)
  if len(s) >= w then
    return s
  end if
  return s + repeat(" ", w - len(s))
end function

function lpad(s, w, ch)
  if len(s) >= w then
    return right(s, w)
  end if
  return repeat(ch, w - len(s)) + s
end function

function pick(a, i)
  return a[i - floor(i / count(a)) * count(a)]
end function

function name_of(i)
  firsts = ["JOHN", "MARY", "JOSÉ", "ANA", "LEE", "OLGA", "SAM", "BJÖRN", "ZOË", "PRIYA", "WEI", "FATIMA", "KWAME", "ELEANOR"]
  lasts = ["SMITH", "JONES", "MÜLLER", "GARCÍA", "WONG", "PETROVÁ", "TAYLOR", "O'BRIEN", "VAN DER BERG", "NGUYEN", "OKAFOR", "LINDQVIST", "DUBOIS", "KIM"]
  nm = pick(firsts, i * 5) + " "
  if i - floor(i / 3) * 3 = 0 then
    nm = nm + pick(["A", "B", "J", "M"], i) + ". "
  end if
  return nm + pick(lasts, i * 3 + floor(i / 14))
end function

function amount_of(i)
  cents = 1 + (i * 7919) - floor((i * 7919) / 9000000) * 9000000
  s = string(floor(cents / 100)) + "." + lpad(string(cents - floor(cents / 100) * 100), 2, "0")
  if i - floor(i / 17) * 17 = 0 then
    s = "-" + s
  end if
  return s
end function

function detail(i)
  day = 1 + i - floor(i / 28) * 28
  st = pick(["OK ", "OK ", "OK ", "HLD", "REV"], i)
  nm = pad(name_of(i), 25)
  if i = 1000 then
    nm = nm + "X"
  end if
  if i = 4000 then
    nm = pad("CAF" + from_bytes([233]) + " OWNER", 25)
  end if
  sep = " "
  if i = 2000 then
    sep = "\t"
  end if
  return fill("D" + lpad(string(100000 + i), 10, "0") + " " + nm + lpad(amount_of(i), 12, " ") + sep + "202611" + lpad(string(day), 2, "0") + " " + st, 80)
end function

function item(i)
  qty = 1 + (i * 31) - floor((i * 31) / 9999) * 9999
  price = string(1 + (i * 13) - floor((i * 13) / 4000) * 4000) + ".95"
  sizes = ["", "", "SMALL ", "LARGE ", "3MM ", "PACK OF 100 "]
  colours = ["", "BLUE ", "", "RED ", "GALVANISED ", ""]
  nouns = ["WIDGET", "BRACKET", "GASKET", "CABLE TIE", "HINGE", "WASHER", "SPRING CLIP"]
  desc = trim(pick(sizes, i) + pick(colours, floor(i / 6)) + pick(nouns, floor(i / 3)))
  return "E" + pad("SKU-" + lpad(string(i), 8, "0"), 14) + lpad(string(qty), 6, " ") + lpad(price, 10, " ") + "  " + desc
end function

program main(args)
  total = number(args[0])
  out{file} = args[1]
  write(out, pad("HDR20261130ACME SUPPLY CO                 BATCH000123", 80) + "\n")
  chunk = []
  i = 1
  lo = floor(total * 0.4)
  hi = floor(total * 0.6)
  while i <= total
    if i = 7000 then
      ln = ""
    else if i = 3000 then
      ln = "X" + right(detail(i), 79)
    else if i > lo and i <= hi then
      ln = item(i)
    else
      ln = detail(i)
    end if
    chunk = append(chunk, ln + "\n")
    if count(chunk) >= 20000 then
      append(out, join(chunk, ""))
      chunk = []
    end if
    i = i + 1
  end while
  if count(chunk) > 0 then
    append(out, join(chunk, ""))
  end if
  append(out, pad("TRL" + lpad(string(total), 10, "0"), 80) + "\n")
end program
