database shop(file: "shop.gsql", create: true)

sql items on shop
  select 1 as x
end sql

shape point
  x: number = 0
  y: number = 0
end shape

rows = items()
print count(rows)
