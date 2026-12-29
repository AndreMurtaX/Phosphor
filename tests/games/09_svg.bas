rem Drawings. Each is made here, and read back from a saved frame at points whose colour
rem comes from the shapes and not from a run.
a$ = "gametest-09.svg"
p$ = "gametest-09-shot.png"
red = 255
green = 65280
blue = 16711680
white = 16777215
g@ = game_open@("s", 60, 60)
game_background@(g@, white)

rem An outline: sprite at the middle of a 40 by 40 drawing, so its corner is at 10, 10.
sub draw(g@, a$, p$, body$) local s@, ok?
  file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20'>" + body$ + "</svg>")
  s@ = sprite_move@(sprite_svg@(g@, a$, 40, 40), 30, 30)
  ok? = game_step?(g@)
  game_save@(g@, p$)
  sprite_free@(s@)
endsub
rem What is at x, y of the drawing, which is shown twice as large.
function at(p$, x, y)
  return test_pixel(p$, 10 + x * 2, 10 + y * 2)
endfunction

draw(g@, a$, p$, "<rect x='5' y='5' width='10' height='10' fill='red'/>")
assert_int(at(p$, 5, 5), red, "its first corner")
assert_int(at(p$, 14.5, 14.5), red, "its last pixel")
assert_int(at(p$, 4.5, 5), white, "before it")
assert_int(at(p$, 15, 15), white, "after it")

draw(g@, a$, p$, "<circle cx='10' cy='10' r='8' fill='#0f0'/>")
assert_int(at(p$, 10, 2.5), green, "the top of a circle")
assert_int(at(p$, 4.8, 4.8), green, "7.4 from its middle")
assert_int(at(p$, 3.5, 3.5), white, "9.2 from it")

draw(g@, a$, p$, "<path d='M2 2h16v16h-16zM6 6v8h8v-8z' fill='blue'/>")
assert_int(at(p$, 10, 10), white, "a hole goes the other way round")
draw(g@, a$, p$, "<path d='M2 2h16v16h-16zM6 6h8v8h-8z' fill='blue'/>")
assert_int(at(p$, 10, 10), blue, "the same way, it is no hole")
draw(g@, a$, p$, "<path fill-rule='evenodd' d='M2 2h16v16h-16zM6 6h8v8h-8z' fill='blue'/>")
assert_int(at(p$, 10, 10), white, "unless the rule is evenodd")

draw(g@, a$, p$, "<path d='M4 10H16' stroke='red' stroke-width='4'/>")
assert_int(at(p$, 10, 8.5), red, "a line has a width")
assert_int(at(p$, 10, 7), white, "of 4")
assert_int(at(p$, 3, 10), white, "and ends where it ends")
draw(g@, a$, p$, "<path d='M4 10H16' stroke='red' stroke-width='4' stroke-linecap='square'/>")
assert_int(at(p$, 3, 10), red, "or half its width further")
draw(g@, a$, p$, "<path d='M0 10H20' stroke='red' stroke-width='4' stroke-dasharray='4 6'/>")
assert_int(at(p$, 2, 10), red, "a dash")
assert_int(at(p$, 7, 10), white, "a gap")
assert_int(at(p$, 12, 10), red, "a dash again")

draw(g@, a$, p$, "<g transform='translate(10 10) rotate(90)'><rect x='-9' y='-2' width='18' height='4' fill='red'/></g>")
assert_int(at(p$, 10, 3), red, "lying down, turned to stand")
assert_int(at(p$, 3, 10), white, "and no longer lying")

draw(g@, a$, p$, "<linearGradient id='g'><stop offset='0' stop-color='#000'/><stop offset='1' stop-color='#f00'/></linearGradient><rect width='20' height='20' fill='url(#g)'/>")
c = at(p$, 10, 10)
assert_true(c >= 124 and c <= 133, "half way from black to red: " + str$(c))
assert_true(at(p$, 1, 10) < 20 and at(p$, 19, 10) > 235, "and its ends")

draw(g@, a$, p$, "<g opacity='.5'><rect width='20' height='20' fill='red'/><rect width='20' height='20' fill='blue'/></g>")
c = at(p$, 10, 10)
assert_true(abs(c mod 256 - 127) <= 2 and abs(int(c / 65536) - 255) <= 2, "what is behind in a group does not show through")

draw(g@, a$, p$, "<style>.a{fill:red} #b{fill:blue}</style><rect class='a' width='10' height='20'/><rect id='b' class='a' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a class")
assert_int(at(p$, 15, 5), blue, "a name is stronger")

draw(g@, a$, p$, "<clipPath id='c'><rect width='10' height='20'/></clipPath><mask id='m'><rect width='20' height='10' fill='white'/></mask><g clip-path='url(#c)'><rect width='20' height='20' fill='red' mask='url(#m)'/></g>")
assert_int(at(p$, 5, 5), red, "in the clip and the mask")
assert_int(at(p$, 15, 5), white, "out of the clip")
assert_int(at(p$, 5, 15), white, "out of the mask")

draw(g@, a$, p$, "<defs><rect id='r' width='4' height='4' fill='red'/></defs><use href='#r' x='8' y='8'/><text x='1' y='9'>no</text><use href='other.svg#r'/>")
assert_int(at(p$, 9, 9), red, "a shape used elsewhere")
assert_int(at(p$, 2, 2), white, "and not where it was defined")

rem Very small and very large. The gradient begins again more often than a pixel can show,
rem so each is somewhere between its two colours; the end of the line is a circle of
rem 9,500,000 round a point 9,000,000 to the left, so the whole picture is in it.
draw(g@, a$, p$, "<linearGradient id='g' gradientUnits='userSpaceOnUse' x2='1e-10' spreadMethod='repeat'><stop offset='0' stop-color='#400'/><stop offset='1' stop-color='#f00'/></linearGradient><rect width='20' height='20' fill='url(#g)'/>")
low = 255
for x = 1 to 19
  low = min(low, at(p$, x, 10))
next
assert_true(low >= 68 and low < 256, "always between its colours: " + str$(low))
draw(g@, a$, p$, "<path d='M-9e6 10h1' stroke='red' stroke-width='1.9e7' stroke-linecap='round'/>")
assert_int(at(p$, 1, 10), red, "the cap reaches past the picture")

rem Its size: 0 is what the drawing's own shape makes of it.
file_writealltext(a$, "<svg width='30' height='10'><rect width='30' height='10'/></svg>")
s@ = sprite_svg@(g@, a$, 90, 0)
assert_eq(sprite_width(s@), 90, "90 wide")
assert_eq(sprite_height(s@), 30, "is 30 high")
s@ = sprite_svg@(g@, a$, 0, 20)
assert_eq(sprite_width(s@), 60, "20 high is 60 wide")
s@ = sprite_svg@(g@, a$, 0, 0)
assert_eq(sprite_width(s@), 30, "its own size")

rem What is no drawing, and what never ends.
s@ = sprite_svg@(g@, "gametest-none.svg", 9, 9)
assert_eq(game_error(), 2, "no file")
sub damaged(g@, a$, text$)
  game_clearerror()
  file_writealltext(a$, text$)
  assert_false(ishandle?(sprite_svg@(g@, a$, 9, 9)), "not drawn: " + left$(text$, 20))
  assert_eq(game_error(), 3, "error 3: " + game_errmsg$())
endsub
damaged(g@, a$, "")
damaged(g@, a$, "no drawing")
damaged(g@, a$, "<html></html>")
damaged(g@, a$, "<svg><rect></svg>")
damaged(g@, a$, "<svg><rect width='9'")
t$ = "<svg>"
for i = 1 to 12
  u$ = "<use href='#l" + str$(i + 1) + "'/>"
  t$ = t$ + "<g id='l" + str$(i) + "'>" + u$ + u$ + u$ + u$ + u$ + u$ + u$ + u$ + u$ + u$ + "</g>"
next
file_writealltext(a$, t$ + "</svg>")
said$ = ""
rem The real ceiling is some ten seconds, which a test need not wait for.
most = test_svgwork(20000000)
assert_true(most > 0 and most <= 1000000000, "there is a ceiling")
on error goto fault
s@ = sprite_svg@(g@, a$, 9, 9)
on error goto 0
test_svgwork(most)
assert_eq(said$, "sprite_svg@: the drawing asks for too much work", "ten of ten of ten, twelve times")
on error goto fault
s@ = sprite_svg@(g@, a$, 20000, 9)
on error goto 0
assert_true(instr(said$, "the width must be between 0 and 16384") > 0, "too wide")
game_close@(g@)
kill(a$)
kill(p$)
end
fault:
said$ = errmsg$()
resume next
