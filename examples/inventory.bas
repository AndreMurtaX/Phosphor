' ===============================================================
'  An inventory: records, arrays that grow, FOR EACH and SUB.
'
'      phosphor examples/inventory.bas
'
'  Everything here is in docs/language-reference.md, under
'  "Records: TYPE", "Arrays", "Loops" and "SUB".
' ===============================================================

type item
  name$
  quantity
  price
  tags@ = sdim@()
end type

type store
  name$
  items@ = pdim@()                       ' an array of records, empty for now
end type

shop@ = store@("The corner shop")

sub add(name$, quantity, price, tag$) local it@
  it@ = item@(name$, quantity, price)
  arr_push@(it@.tags@, tag$)
  arr_push@(shop@.items@, it@)
end sub

' A line break inside ( ) or [ ] is a space.
add("Pencil", 120, 0.5, "school")
add("Notebook", 40, 3.25, "school")
add(
  "Coffee",
  6,
  12,
  "kitchen"
)

function running_low?(it@)
  return it@.quantity < 10
end function

println shop@.name$ + ": " + str$(ubound(shop@.items@, 1)) + " items"
total = 0
for each it@ in shop@.items@
  total += it@.quantity * it@.price
  note$ = ""
  if running_low?(it@) then note$ = "  <- buy more"     ' a boolean is a condition
  println "  " + it@.name$ + ", " + str$(it@.quantity) + note$
next
println "worth " + str$(total)

' A field works in place, and a record is a handle: this is the coffee in the shop.
coffee@ = shop@.items@[3]
coffee@.quantity += 24
arr_push@(coffee@.tags@, "offer")
for each tag$ in shop@.items@[3].tags@
  println "coffee is in: " + tag$
next

' Taken out while the array is walked, which FOR EACH allows.
for each it@ in shop@.items@
  if it@.quantity > 100 then arr_removeitem@(shop@.items@, it@)
next
println "without the pencils: " + str$(ubound(shop@.items@, 1)) + " items"
if coffee@ = shop@.items@[2] then println "and the coffee is now the second"
