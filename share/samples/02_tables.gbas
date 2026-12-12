' 02 — Tables: looking at data in a grid.
'
' When a run leaves behind something that looks like a table -- a list of
' records with the same fields -- it is shown as a table under the section
' that made it.
'
' Try this:
'   1. Put the cursor anywhere in this file and press Run Section.
'   2. Two tables appear under the section: `sales` and `summary`.
'   3. Click the bar on top of `sales` (it ends "Open Table"). A window opens
'      with the first 50 rows: the run kept a SAMPLE, and the caption says
'      so. The rows are in the order the program made them -- to see them in
'      another order, sort them in the code.
'   4. Press "Fetch all rows" in that window. That runs the section again and
'      keeps every row, and the window then shows all 1,200.

sales = []
for n = 0 to 1199
    region = "North"
    if mod(n, 4) = 1 then
        region = "South"
    end if
    if mod(n, 4) = 2 then
        region = "East"
    end if
    if mod(n, 4) = 3 then
        region = "West"
    end if
    product = "Widget"
    if mod(n, 3) = 1 then
        product = "Gadget"
    end if
    if mod(n, 3) = 2 then
        product = "Gizmo"
    end if
    sales = append(sales, { order: n + 1, region: region, product: product,
                            units: mod(n * 7, 50) + 1, price: 9.5 + mod(n, 5) })
end for

summary = []
for each r in ["North", "South", "East", "West"]
    total = 0
    for each s in sales
        if s.region = r then
            total += s.units
        end if
    end for
    summary = append(summary, { region: r, units: total })
end for

print "built " + count(sales) + " sales across " + count(summary) + " regions"
