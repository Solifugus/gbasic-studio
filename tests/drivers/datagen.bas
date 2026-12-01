' SPDX-License-Identifier: Apache-2.0
' Copyright 2026 Matthew C. Tedder. See LICENSE.

' A tab-delimited data file with KNOWN breakage, for the data view.
'
'   datagen.bas ROWS PATH
'
' Deterministic -- no randomness -- so one row count gives one file, byte for
' byte, and a tier can name the rows that are broken. A header line, then
' ROWS data rows of eight fields, with these planted (1-based data rows,
' counted after the header; the file line is one more):
'   row  1000  a ninth field (an extra tab)
'   row  2000  seven fields (one missing)
'   row  3000  an unbalanced quote in the note
'   row  4000  a byte that is not UTF-8 (0xE9, Windows-1252's é)
'   row  5000  a carriage return inside a field
'   row  6000  blank
'   the last   truncated: three fields and no line end
' Rows past the file's size are simply not planted.

function data_row(i)
  region = ["north", "south", "east", "west"][i - floor(i / 4) * 4]
  qty = 1 + i - floor(i / 9) * 9
  cents = 100 + (i * 37) - floor((i * 37) / 9000) * 9000
  price = string(floor(cents / 100)) + "." + right("0" + string(cents - floor(cents / 100) * 100), 2)
  day = 1 + i - floor(i / 28) * 28
  date = "2026-11-" + right("0" + string(day), 2)
  return [string(i), date, "customer " + string(1000 + i - floor(i / 500) * 500),
          "SKU-" + string(10000 + i - floor(i / 3000) * 3000), string(qty), price,
          region, "ok"]
end function

function planted(i, total)
  f = data_row(i)
  if i = 1000 then
    f = append(f, "surplus")
  end if
  if i = 2000 then
    f = [f[0], f[1], f[2], f[3], f[4], f[5], f[6]]
  end if
  if i = 3000 then
    f[7] = "\"unclosed quote"
  end if
  if i = 4000 then
    f[2] = "caf" + from_bytes([233]) + " " + f[2]
  end if
  if i = 5000 then
    f[7] = "split" + chr(13) + "here"
  end if
  if i = 6000 then
    return ""
  end if
  if i = total then
    return join([f[0], f[1], f[2]], "\t")
  end if
  return join(f, "\t")
end function

program main(args)
  total = number(args[0])
  out{file} = args[1]
  write(out, "id\torder_date\tcustomer\tsku\tqty\tprice\tregion\tnote\n")
  chunk = []
  i = 1
  while i <= total
    line = planted(i, total)
    if i < total then
      line = line + "\n"
    end if
    chunk = append(chunk, line)
    if count(chunk) >= 20000 then
      append(out, join(chunk, ""))
      chunk = []
    end if
    i = i + 1
  end while
  if count(chunk) > 0 then
    append(out, join(chunk, ""))
  end if
end program
