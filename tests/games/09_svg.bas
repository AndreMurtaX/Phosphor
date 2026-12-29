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
sub draw(g@, a$, p$, body$)
  whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' xmlns:xlink='http://www.w3.org/1999/xlink' viewBox='0 0 20 20'>" + body$ + "</svg>")
endsub
sub whole(g@, a$, p$, text$) local s@, ok?
  file_writealltext(a$, text$)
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

rem What a round of judges found (2026-12-29): each was once drawn otherwise, with no word.
rem The expected colours are those of SVG's own definition.
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' opacity='.5'><rect width='20' height='20' fill='red'/></svg>")
c = at(p$, 10, 10)
assert_true(c mod 256 = 255 and abs(int(c / 65536) - 127) <= 2, "opacity of the whole drawing: " + str$(c))
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' style='opacity:.5'><rect width='20' height='20' fill='red'/></svg>")
c = at(p$, 10, 10)
assert_true(c mod 256 = 255 and abs(int(c / 65536) - 127) <= 2, "said in a style: " + str$(c))
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' display='none'><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 10, 10), white, "a drawing that is not shown")
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' clip-path='url(#c)'><clipPath id='c'><rect width='10' height='20'/></clipPath><mask id='m'><rect width='10' height='20' fill='white'/></mask><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 5, 10), red, "in the clip of the whole")
assert_int(at(p$, 15, 10), white, "out of it")
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' mask='url(#m)'><clipPath id='c'><rect width='10' height='20'/></clipPath><mask id='m'><rect width='10' height='20' fill='white'/></mask><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 5, 10), red, "in the mask of the whole")
assert_int(at(p$, 15, 10), white, "out of it")
draw(g@, a$, p$, "<style>@import url(x.css); .a{fill:red}.b{fill:blue}</style><rect class='a c' width='10' height='20'/><rect class='b' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a rule after an @import")
assert_int(at(p$, 15, 5), blue, "and the next")
draw(g@, a$, p$, "<style>@charset 'utf-8';.a{fill:red}.b{fill:blue}</style><rect class='a c' width='10' height='20'/><rect class='b' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a rule after a @charset")
assert_int(at(p$, 15, 5), blue, "and the next")
draw(g@, a$, p$, "<style>@media print{.x{fill:lime} .a{fill:lime}}.a{fill:red}.b{fill:blue}</style><rect class='a c' width='10' height='20'/><rect class='b' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a rule after a @media for paper")
assert_int(at(p$, 15, 5), blue, "and the next")
draw(g@, a$, p$, "<style>.a{fill:red}@media screen{.b{fill:blue}}</style><rect class='a c' width='10' height='20'/><rect class='b' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a rule in a @media for the screen")
assert_int(at(p$, 15, 5), blue, "and the next")
draw(g@, a$, p$, "<style>.a{fill:lime}.a.c{fill:red}.b.c{fill:lime}.b{fill:blue}</style><rect class='a c' width='10' height='20'/><rect class='b' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 5), red, "a rule two classes at once")
assert_int(at(p$, 15, 5), blue, "and the next")
draw(g@, a$, p$, "<svg width='10' height='10'><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 5, 5), red, "a drawing in a drawing")
assert_int(at(p$, 15, 5), white, "ends at its border")
draw(g@, a$, p$, "<svg width='10' height='10' overflow='visible'><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 15, 15), red, "unless it says otherwise")
draw(g@, a$, p$, "<symbol id='s' viewBox='0 0 10 10'><rect width='20' height='20' fill='red'/></symbol><use href='#s' width='10' height='10'/>")
assert_int(at(p$, 5, 5), red, "a symbol")
assert_int(at(p$, 15, 5), white, "ends at its border too")
draw(g@, a$, p$, "<g transform='rotate(90 10 10)'><svg width='10' height='20'><rect width='20' height='20' fill='red'/></svg></g>")
assert_int(at(p$, 5, 5), red, "a border turned")
assert_int(at(p$, 5, 15), white, "cuts turned")
draw(g@, a$, p$, "<clipPath id='a'><rect width='10' height='20'/></clipPath><clipPath id='c' clip-path='url(#a)'><rect width='20' height='10'/></clipPath><g clip-path='url(#c)'><rect width='20' height='20' fill='red'/></g>")
assert_int(at(p$, 5, 5), red, "a clip path of a clip path")
assert_int(at(p$, 15, 5), white, "cuts it")
assert_int(at(p$, 5, 15), white, "both do")
draw(g@, a$, p$, "<clipPath id='a'><rect width='10' height='20'/></clipPath><clipPath id='c'><rect width='20' height='10' clip-path='url(#a)'/></clipPath><g clip-path='url(#c)'><rect width='20' height='20' fill='red'/></g>")
assert_int(at(p$, 5, 5), red, "and of a shape in one")
assert_int(at(p$, 15, 5), white, "the same")
draw(g@, a$, p$, "<defs><clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath><mask id='m' maskContentUnits='objectBoundingBox'><rect width='.5' height='1' fill='white'/></mask><mask id='n' x='0' y='0' width='.5' height='1'><rect width='20' height='20' fill='white'/></mask><g id='u'><rect x='10' width='10' height='20' fill='red'/></g></defs><g clip-path='url(#c)'><g transform='translate(-10)'><use href='#u'/><use href='#u' x='10'/></g></g>")
assert_int(at(p$, 5, 5), red, "half the box of a group: url(#c)")
assert_int(at(p$, 15, 5), white, "is half of it")
draw(g@, a$, p$, "<defs><clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath><mask id='m' maskContentUnits='objectBoundingBox'><rect width='.5' height='1' fill='white'/></mask><mask id='n' x='0' y='0' width='.5' height='1'><rect width='20' height='20' fill='white'/></mask><g id='u'><rect x='10' width='10' height='20' fill='red'/></g></defs><g mask='url(#m)'><g transform='translate(-10)'><use href='#u'/><use href='#u' x='10'/></g></g>")
assert_int(at(p$, 5, 5), red, "half the box of a group: url(#m)")
assert_int(at(p$, 15, 5), white, "is half of it")
draw(g@, a$, p$, "<defs><clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath><mask id='m' maskContentUnits='objectBoundingBox'><rect width='.5' height='1' fill='white'/></mask><mask id='n' x='0' y='0' width='.5' height='1'><rect width='20' height='20' fill='white'/></mask><g id='u'><rect x='10' width='10' height='20' fill='red'/></g></defs><g mask='url(#n)'><g transform='translate(-10)'><use href='#u'/><use href='#u' x='10'/></g></g>")
assert_int(at(p$, 5, 5), red, "half the box of a group: url(#n)")
assert_int(at(p$, 15, 5), white, "is half of it")
draw(g@, a$, p$, "<g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><g><rect width='20' height='20' fill='red'/></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g></g>")
assert_int(at(p$, 10, 10), red, "200 groups deep")
draw(g@, a$, p$, "<g id='a'><rect width='4' height='4' fill='red'/><use href='#a' x='8'/></g>")
assert_int(at(p$, 2, 2), red, "a group that uses itself")
assert_int(at(p$, 10, 2), white, "does so once")
draw(g@, a$, p$, "<rect x='8' y='8' width='4' height='4' fill='red' transform='scale(2)' transform-origin='10 10'/>")
assert_int(at(p$, 6.5, 6.5), red, "a transform round its origin")
assert_int(at(p$, 17, 17), white, "and not round the corner")
draw(g@, a$, p$, "<rect x='8' y='8' width='4' height='4' fill='red' style='transform:scale(2);transform-origin:center'/>")
assert_int(at(p$, 6.5, 6.5), red, "which has names too")
draw(g@, a$, p$, "<path d='M0 10H20' pathLength='4' stroke='red' stroke-width='4' stroke-dasharray='1 1'/>")
assert_int(at(p$, 4, 10), red, "a dash of a quarter")
assert_int(at(p$, 6, 10), white, "and a gap")
draw(g@, a$, p$, "<path d='M0 10H20' stroke='red' stroke-width='4' stroke-dasharray='25%'/>")
assert_int(at(p$, 4, 10), red, "a dash in hundredths")
assert_int(at(p$, 6, 10), white, "and its gap")
draw(g@, a$, p$, "<ellipse cx='10' cy='10' rx='8' fill='red'/>")
assert_int(at(p$, 10, 3), red, "an ellipse of one radius is a circle")
draw(g@, a$, p$, "<g transform='scale(10)'><path d='M0 1H2' stroke='red' stroke-width='4' vector-effect='non-scaling-stroke'/></g>")
assert_int(at(p$, 10, 9.5), red, "a stroke of 4 pixels")
assert_int(at(p$, 10, 7), white, "however large the rest is drawn")
draw(g@, a$, p$, "<rect x='4' y='4' width='12' height='12' fill='red' stroke='blue' stroke-width='4' paint-order='stroke'/>")
assert_int(at(p$, 5, 10), red, "the stroke first, and the fill over it")
assert_int(at(p$, 3, 10), blue, "but for its outer half")
draw(g@, a$, p$, "<linearGradient id='g'><stop stop-color='blue'/><stop offset='1' stop-color='red'/></linearGradient><path d='M0 10H20' stroke='url(#g)' stroke-width='4'/>")
assert_int(at(p$, 10, 10), white, "a gradient in the box of a line has no box")
draw(g@, a$, p$, "<path d='M0 0L1e9 5e8L0 1e9z' fill='red'/>")
assert_int(at(p$, 16, 9), red, "a slope that goes on for ever")
assert_int(at(p$, 16, 7), white, "is that slope")
draw(g@, a$, p$, "<linearGradient id='g' gradientUnits='userSpaceOnUse' x1='10' x2='20'><stop stop-color='red'/><stop offset='0' stop-color='lime'/><stop offset='1' stop-color='blue'/></linearGradient><rect width='20' height='20' fill='url(#g)'/>")
assert_int(at(p$, 5, 5), red, "before a gradient is its first colour")
draw(g@, a$, p$, "<defs><rect id='a' width='20' height='20' fill='blue'/><rect id='b' width='20' height='20' fill='red'/></defs><use xlink:href='#a' href='#b'/><use/>")
assert_int(at(p$, 5, 5), red, "href wins over the older xlink:href")
draw(g@, a$, p$, "<switch><g requiredExtensions='x'><rect width='20' height='20' fill='blue'/></g><rect width='20' height='20' fill='red'/><rect width='20' height='20' fill='lime'/></switch>")
assert_int(at(p$, 5, 5), red, "the first of a switch that can be shown")
whole(g@, a$, p$, "<!DOCTYPE svg [<!ENTITY st0 \"fill:#FF0000;\"><!ENTITY other SYSTEM \"x.txt\">]><svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' ><rect style='&st0;' width='20' height='20'/></svg>")
assert_int(at(p$, 5, 5), red, "a name the file gives to a piece of text")
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' width='37.5' height='37.5'><rect width='37.5' height='37.5' fill='red'/></svg>")
assert_int(at(p$, 19, 19), red, "a size with a fraction and no viewBox, whatever the machine writes in it")
rem The same with a comma for the point, which is how this machine may write.
w$ = formatsettings$("decimalseparator")
formatsettings("decimalseparator", ",")
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' width='37.5' height='37.5'><rect width='37.5' height='37.5' fill='red'/></svg>")
assert_int(at(p$, 19, 19), red, "and where a comma is written")
formatsettings("decimalseparator", w$)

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
rem A gradient of 1000 colours costs by the colour, each time it is used: 1000 uses are
rem 100 million of the units above, which 20 million do not pay.
b$ = "<linearGradient id='g'>"
for i = 1 to 1000
  b$ += "<stop offset='" + str$(i / 1000) + "' stop-color='red'/>"
next
b$ += "</linearGradient>"
for i = 1 to 1000
  b$ += "<rect width='1' height='1' fill='url(#g)'/>"
next
file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20'>" + b$ + "</svg>")
said$ = ""
most = test_svgwork(20000000)
on error goto fault
s@ = sprite_svg@(g@, a$, 9, 9)
on error goto 0
test_svgwork(most)
assert_eq(said$, "sprite_svg@: the drawing asks for too much work", "a thousand gradients of a thousand colours")
rem 14500 by 14500 is 840 MB of picture: the limit it meets is of memory, and says so.
file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20'><rect width='1' height='1'/></svg>")
said$ = ""
on error goto fault
s@ = sprite_svg@(g@, a$, 14500, 14500)
on error goto 0
assert_true(instr(said$, "too much memory at that size") > 0, "too large to hold: " + said$)
game_close@(g@)
kill(a$)
kill(p$)
end
fault:
said$ = errmsg$()
resume next
