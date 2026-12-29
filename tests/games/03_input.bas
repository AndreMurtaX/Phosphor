rem What game_step? reads: keys, the mouse, and pads that are not there.
g@ = game_open@("i", 100, 80)
assert_false(key_down?("left"), "nothing held yet")
test_key("Left", true)
assert_false(key_down?("left"), "nor before a step reads it")
ok? = game_step?(g@)
assert_true(key_down?("left"), "held")
assert_true(key_down?("LEFT"), "in any letter case")
assert_true(key_hit?("left"), "and pressed in this step")
assert_false(key_down?("right"), "another key is not")
ok? = game_step?(g@)
assert_true(key_down?("left"), "still held")
assert_false(key_hit?("left"), "but not pressed again")
test_key("Left", false)
ok? = game_step?(g@)
assert_false(key_down?("left"), "let go")

rem Pressed and let go between two steps: a tap is not lost.
test_key("Space", true)
test_key("Space", false)
ok? = game_step?(g@)
assert_true(key_hit?("space"), "a tap")
assert_false(key_down?("space"), "is not held")

rem Names a person types, and either side of a pair.
test_key("Return", true)
test_key("Escape", true)
test_key("Right Shift", true)
test_key("A", true)
test_key("F1", true)
ok? = game_step?(g@)
assert_true(key_down?("enter"), "enter")
assert_true(key_down?("esc") and key_down?("escape"), "esc and escape")
assert_true(key_down?("shift"), "either shift")
assert_false(key_down?("left shift"), "though not this one")
assert_true(key_down?("a"), "a letter")
assert_true(key_down?("f1"), "f1")

rem Another window is chosen: what is let go there is never told.
test_window("away")
ok? = game_step?(g@)
assert_false(key_down?("a"), "all keys up")

rem The mouse, in the game's own coordinates.
test_mouse(0, false, 12.5, 30)
ok? = game_step?(g@)
assert_eq(mouse_x(), 12.5, "x")
assert_eq(mouse_y(), 30, "y")
test_mouse(1, true, 20, 40)
test_wheel(1)
test_wheel(2)
ok? = game_step?(g@)
assert_eq(mouse_x(), 20, "a click tells where")
assert_true(mouse_down?(1) and mouse_hit?(1), "the left button")
assert_false(mouse_down?(2), "not the right")
assert_eq(mouse_wheel(), 3, "the wheel, all of it")
test_mouse(3, true, 20, 40)
ok? = game_step?(g@)
assert_true(mouse_down?(2) and mouse_hit?(2), "the right button is 2")
assert_true(mouse_down?(1) and not mouse_hit?(1), "the left still held")
assert_eq(mouse_wheel(), 0, "the wheel is each step's own")

rem Pads that are not there press nothing.
assert_false(pad_down?(8, "south"), "no such pad")
assert_eq(pad_axis(8, "leftx"), 0, "and it points nowhere")

rem Names that do not exist are mistakes.
on error goto fault
m$ = ""
ok? = key_down?("lefft")
on error goto 0
assert_eq(m$, "key_down?: no key is called \"lefft\"", "a key")
on error goto fault
m$ = ""
ok? = pad_down?(1, "x")
on error goto 0
assert_true(instr(m$, "no pad button is called \"x\"") > 0, "a button")
on error goto fault
m$ = ""
ok? = mouse_down?(0)
on error goto 0
assert_true(instr(m$, "a mouse button is 1 (left)") > 0, "a mouse button")
on error goto fault
m$ = ""
ok? = pad_hit?(0, "south")
on error goto 0
assert_true(instr(m$, "the first pad is 1") > 0, "pads count from 1")

game_close@(g@)
assert_false(key_down?("a"), "with no game open nothing is held")
assert_eq(game_error(), 1, "and that is told")
g@ = game_open@("again", 10, 10)
ok? = game_step?(g@)
assert_false(mouse_down?(1), "a new game begins with nothing held")
game_close@(g@)
end
fault:
m$ = errmsg$()
resume next
