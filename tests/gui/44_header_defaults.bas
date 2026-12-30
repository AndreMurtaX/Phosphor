' A window's event calls a handler that takes more than the event gives, when the rest
' has default values. docs/language-reference.md, "The header of a routine".
clicks = 0
f@ = form@()
b@ = button@(f@)
button_onclick@(b@, "on_click")
button_click@(b@)
button_click@(b@)

test_case("events/a handler with a default value")
assert_eq(clicks, 10, "each click added the 5 that the event does not give")
on_click(b@, 100)
assert_eq(clicks, 110, "and the program calls the same handler with a number of its own")
end

sub on_click(sender@, many = STEP5)
local before = clicks
const STEP5 = 5
  clicks = before + many
end sub
