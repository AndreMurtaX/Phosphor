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

rem What a second round found (2026-12-29), by the same rule.
draw(g@, a$, p$, "<symbol id='s' viewBox='0 0 10 10'><rect width='10' height='10' fill='red'/></symbol><svg width='10' height='10'><use href='#s' x='4' y='4' width='12' height='12'/></svg>")
assert_int(at(p$, 7, 7), red, "a symbol in a drawing in a drawing")
assert_int(at(p$, 12, 12), white, "ends at that one's border")
draw(g@, a$, p$, "<symbol id='s' viewBox='0 0 10 10'><rect width='10' height='10' fill='red'/></symbol><clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath><use href='#s' x='4' y='4' width='12' height='12' clip-path='url(#c)'/>")
assert_int(at(p$, 7, 10), red, "half the box of a used symbol")
assert_int(at(p$, 13, 10), white, "is half of it")
draw(g@, a$, p$, "<symbol id='s' viewBox='0 0 10 10'><rect width='10' height='10' fill='red'/></symbol><mask id='m' x='0' y='0' width='.5' height='1'><rect width='20' height='20' fill='#fff'/></mask><use href='#s' x='4' y='4' width='12' height='12' mask='url(#m)'/>")
assert_int(at(p$, 7, 10), red, "and of its mask")
assert_int(at(p$, 13, 10), white, "the same")
draw(g@, a$, p$, "<defs><rect id='r' width='12' height='12' fill='red'/></defs><clipPath id='c'><rect width='6' height='6'/></clipPath><use href='#r' x='8' y='8' clip-path='url(#c)'/>")
assert_int(at(p$, 11, 11), red, "the clip-path of a use goes where it goes")
assert_int(at(p$, 16, 16), white, "and cuts there")
draw(g@, a$, p$, "<defs><rect id='r' width='12' height='12' fill='red'/></defs><mask id='c' maskUnits='userSpaceOnUse'><rect width='6' height='6' fill='#fff'/></mask><use href='#r' x='8' y='8' mask='url(#c)'/>")
assert_int(at(p$, 11, 11), red, "the mask of a use goes where it goes")
assert_int(at(p$, 16, 16), white, "and cuts there")
draw(g@, a$, p$, "<clipPath id='c' clip-rule='evenodd'><path d='M0 0h20v20h-20zM5 5h10v10h-10z'/></clipPath><rect width='20' height='20' fill='red' clip-path='url(#c)'/>")
assert_int(at(p$, 2, 10), red, "a rule said of the clip path")
assert_int(at(p$, 10, 10), white, "is of what it holds")
draw(g@, a$, p$, "<clipPath id='c' clipPathUnits='objectBoundingBox'><rect width='.5' height='1'/></clipPath><switch clip-path='url(#c)'><rect width='10' height='20' fill='red'/><rect width='20' height='20' fill='blue'/></switch>")
assert_int(at(p$, 2, 10), red, "the box of a switch")
assert_int(at(p$, 8, 10), white, "is that of what it shows")
draw(g@, a$, p$, "<rect width='20' height='20' fill='red' style='fill:oops'/>")
assert_int(at(p$, 10, 10), red, "a colour nobody knows leaves the one before it")
draw(g@, a$, p$, "<rect width='20' height='20' fill='#FF0000' style='fill:#FF0000;fill:color(display-p3 1 0 0)'/>")
assert_int(at(p$, 10, 10), red, "and so does one of a wider screen")
draw(g@, a$, p$, "<path d='M0 10H20' stroke='red' stroke-width='4' style='stroke:oops;stroke-width:4parsecs'/>")
assert_int(at(p$, 10, 10), red, "of a stroke too")
draw(g@, a$, p$, "<rect width='20' height='20' style='/* x */fill:red'/>")
assert_int(at(p$, 10, 10), red, "a comment in a style")
draw(g@, a$, p$, "<rect width='20' height='20' style='fill:red !important;fill:blue'/>")
assert_int(at(p$, 10, 10), red, "what is important stays")
draw(g@, a$, p$, "<style>@import url(https://x.y/css2?a:wght@400;700&amp;b=c);\n.a{fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "an address with a semicolon in it")
draw(g@, a$, p$, "<style>.a{fill:red !important}</style><rect class='a' style='fill:blue' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "important in the sheet, over the style")
draw(g@, a$, p$, "<style>.a{fill:red !important}#b{fill:blue}</style><rect class='a' id='b' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "and over a weightier rule")
draw(g@, a$, p$, "<style media='print'>.a{fill:blue}</style><rect class='a' width='20' height='20' fill='red'/>")
assert_int(at(p$, 10, 10), red, "a sheet for paper")
draw(g@, a$, p$, "<style>@media \nscreen{.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media and a new line, screen")
draw(g@, a$, p$, "<style>@media only screen{.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media only screen")
draw(g@, a$, p$, "<style>@media screen and (min-width:1px){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media screen and (min-width:1px)")
draw(g@, a$, p$, "<style>@media print, screen{.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media print, screen")
draw(g@, a$, p$, "<style>@media not print{.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media not print")
draw(g@, a$, p$, "<style>@media (prefers-color-scheme: light){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (prefers-color-scheme: light)")
draw(g@, a$, p$, "<style>.a{fill:red}@media (prefers-color-scheme: dark){.a{fill:blue}}@media screen and (max-width:5px){.a{fill:blue}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "but not the dark, nor the narrow")
draw(g@, a$, p$, "<style>.x{font-family:'a}b'}.y{content:'/*'}.a{fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a brace and a comment between quotes")
draw(g@, a$, p$, "<style>:root{--c:red}.a{fill:var(--c)}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a colour with a name")
draw(g@, a$, p$, "<style>svg{--c:red}.a{fill:var(--c,blue)}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "it wins over what is behind it")
draw(g@, a$, p$, "<style>.a{fill:var(--d,red)}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "which is for when there is none")
draw(g@, a$, p$, "<style>.a{fill:red}.a{&:hover{fill:blue}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a rule within a rule")
draw(g@, a$, p$, "<style>path{d:path('M0 0H20V20H0z');fill:red}</style><path/>")
assert_int(at(p$, 10, 10), red, "a path in a style")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:translateX(10px)'/>")
assert_int(at(p$, 15, 10), red, "translateX")
assert_int(at(p$, 5, 10), white, "translateX leaves the other half")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:translate(50%,0)'/>")
assert_int(at(p$, 15, 10), red, "a transform in hundredths")
assert_int(at(p$, 5, 10), white, "a transform in hundredths leaves the other half")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:scale(-1,1) translateX(-20px)'/>")
assert_int(at(p$, 15, 10), red, "scale and translateX")
assert_int(at(p$, 5, 10), white, "scale and translateX leaves the other half")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:rotate(.5turn) translate(-20px,-20px)'/>")
assert_int(at(p$, 15, 10), red, "half a turn")
assert_int(at(p$, 5, 10), white, "half a turn leaves the other half")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:skewX(45deg) translateX(10px) skewX(-45deg)'/>")
assert_int(at(p$, 15, 10), red, "skewX")
assert_int(at(p$, 5, 10), white, "skewX leaves the other half")
draw(g@, a$, p$, "<svg width='10' height='20' transform='translate(10)'><rect width='20' height='20' fill='red'/></svg>")
assert_int(at(p$, 15, 10), red, "a transform of a drawing in a drawing")
assert_int(at(p$, 5, 10), white, "moves its border")
whole(g@, a$, p$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20' transform='translate(10)'><rect width='10' height='20' fill='red'/></svg>")
assert_int(at(p$, 15, 10), red, "and of the outermost")
assert_int(at(p$, 5, 10), white, "which moves all")
draw(g@, a$, p$, "<path d='M4 14A6 6 0 0 1 16 14' fill='none' stroke='red' stroke-width='8' stroke-linejoin='round'/>")
assert_int(at(p$, 3, 12), red, "round joins on a curve")
assert_int(at(p$, 3, 16), white, "leave its ends flat")
draw(g@, a$, p$, "<path d='M4 4L4 10L10 10' fill='none' stroke='red' stroke-width='6' stroke-linejoin='round'/>")
assert_int(at(p$, 2.5, 11.5), red, "a round corner")
assert_int(at(p$, 1.2, 12.8), white, "is round")
draw(g@, a$, p$, "<path d='M2 10H6M14 10' stroke='red' stroke-width='6' stroke-linecap='round'/>")
assert_int(at(p$, 4, 10), red, "a line")
assert_int(at(p$, 14, 10), white, "and a move with nothing after it")
draw(g@, a$, p$, "<path d='M14 10h0' stroke='red' stroke-width='6' stroke-linecap='round'/>")
assert_int(at(p$, 14, 10), red, "a line of no length is a dot")
draw(g@, a$, p$, "<rect x='4' y='4' width='12' height='12' fill='none' stroke='red' stroke-width='1em' font-size='2'/>")
assert_int(at(p$, 4.5, 10), red, "a width in the size of the text")
assert_int(at(p$, 8, 10), white, "wherever that is said")
draw(g@, a$, p$, "<linearGradient id='g' color='red'><stop stop-color='currentColor'/><stop offset='1' stop-color='currentColor'/></linearGradient><rect width='20' height='20' fill='url(#g)'/>")
assert_int(at(p$, 10, 10), red, "the current colour of a stop")
draw(g@, a$, p$, "<linearGradient id='g'><stop/><stop offset='1'/></linearGradient><path d='M0 10H20' stroke='url(#g) red' stroke-width='4'/>")
assert_int(at(p$, 10, 10), red, "the colour behind a gradient that cannot be")
draw(g@, a$, p$, "<radialGradient id='g' fr='40%'><stop stop-color='red'/><stop offset='1' stop-color='blue'/></radialGradient><rect width='20' height='20' fill='url(#g)'/>")
assert_int(at(p$, 10, 3), red, "a radial gradient that begins at a circle")
assert_int(at(p$, 1, 1), blue, "ends at the other")
draw(g@, a$, p$, "<linearGradient id='g' style='transform:rotate(90deg)'><stop stop-color='red'/><stop offset='.5' stop-color='red'/><stop offset='.5' stop-color='blue'/></linearGradient><rect width='20' height='20' fill='url(#g)'/>")
assert_int(at(p$, 17, 3), red, "a gradient turned by its style")
assert_int(at(p$, 3, 17), blue, "goes down")

rem What a third round found (2026-12-29), by the same rule.
draw(g@, a$, p$, "<path d='M4 10H14H6' fill='none' stroke='red' stroke-width='6' stroke-linejoin='round'/>")
assert_int(at(p$, 15.5, 10), red, "a line that turns straight back is round there")
draw(g@, a$, p$, "<path d='M5 10H14Z' fill='none' stroke='red' stroke-width='6' stroke-linejoin='round'/>")
assert_int(at(p$, 15.5, 10), red, "and one that is closed")
assert_int(at(p$, 3.5, 10), red, "at both ends")
draw(g@, a$, p$, "<path d='M10 4V14V6' fill='none' stroke='red' stroke-width='6' stroke-linejoin='round'/>")
assert_int(at(p$, 10, 15.5), red, "downwards too")
draw(g@, a$, p$, "<path d='M4 10C20 10 20 10 6 10' fill='none' stroke='red' stroke-width='6'/>")
assert_int(at(p$, 17.5, 10), red, "a curve that comes back on itself")
draw(g@, a$, p$, "<symbol id='i' viewBox='0 0 20 20'><rect width='20' height='20' fill='var(--c,blue)'/></symbol><use href='#i' width='10' height='20' style='--c:red'/><use href='#i' x='10' width='10' height='20'/>")
assert_int(at(p$, 5, 10), red, "a use gives a colour its name")
assert_int(at(p$, 15, 10), blue, "and the next one does not")
draw(g@, a$, p$, "<g style='--a:var(--b);--b:red'><rect style='--b:blue;fill:var(--a)' width='20' height='20'/></g>")
assert_int(at(p$, 10, 10), red, "a name is worked out where it is said")
draw(g@, a$, p$, "<g style='--a:blue'><rect style='--a:initial;fill:var(--a,red)' width='20' height='20'/></g>")
assert_int(at(p$, 10, 10), red, "and may be taken away")
draw(g@, a$, p$, "<rect style='--a:var(--b);--b:var(--a);fill:var(--a,red)' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "one that comes to itself is nothing")
draw(g@, a$, p$, "<path d='M4 10H16' stroke='red' stroke-width='4' stroke-linecap='round' stroke-dasharray='0 6'/>")
assert_int(at(p$, 4, 10), red, "the first dot of a dotted line")
assert_int(at(p$, 7, 10), white, "and a gap")
assert_int(at(p$, 10, 10), red, "and the next")
draw(g@, a$, p$, "<rect x='4' y='4' width='12' height='12' fill='none' stroke='red' stroke-width='4' stroke-dasharray='3.2'/>")
assert_int(at(p$, 2.6, 2.6), red, "dashes that meet at the first corner make it")
draw(g@, a$, p$, "<rect width='20' height='20' fill='red' style='visibility:Visible'/>")
assert_int(at(p$, 10, 10), red, "a word in capitals")
draw(g@, a$, p$, "<path d='M2 2h16v16h-16zM6 6h8v8h-8z' fill='red' style='fill-rule:EVENODD'/>")
assert_int(at(p$, 10, 10), white, "of a rule")
assert_int(at(p$, 4, 4), red, "too")
draw(g@, a$, p$, "<rect width='20' height='20' fill='red'/><rect width='20' height='20' fill='blue' style='display:NONE'/>")
assert_int(at(p$, 10, 10), red, "and of what is not shown")
draw(g@, a$, p$, "<rect visibility='' width='20' height='20' style='--c:red;fill:VAR(--c)'/>")
assert_int(at(p$, 10, 10), red, "a word that says nothing")
draw(g@, a$, p$, "<style>@media (prefers-reduced-motion:no-preference){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (prefers-reduced-motion:no-preference)")
draw(g@, a$, p$, "<style>@media (width >= 10px){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (width >= 10px)")
draw(g@, a$, p$, "<style>@media (10px &lt;= width &lt;= 30px){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (10px <= width <= 30px)")
draw(g@, a$, p$, "<style>@media (orientation:portrait){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (orientation:portrait)")
draw(g@, a$, p$, "<style>@media (min-width:9999px) or (min-width:1px){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media (min-width:9999px) or (min-width:1px)")
draw(g@, a$, p$, "<style>@media not ((min-width:9999px) or (max-height:2px)){.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media not ((min-width:9999px) or (max-height:2px))")
draw(g@, a$, p$, "<style>.a{fill:red}@media not (whatever:1){.a{fill:blue}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "not of what nobody knows")
draw(g@, a$, p$, "<style>.a{fill:blue;@media screen{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media in a rule")
draw(g@, a$, p$, "<style>@media\nscreen{.a{fill:red}}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "@media and a new line right behind it")
draw(g@, a$, p$, "<style>.a{&:hover{fill:blue} fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "what follows a rule within a rule")
draw(g@, a$, p$, "<rect width='10' height='10' fill='red' style='transform:translate(5px,5px) translateZ(0)'/>")
assert_int(at(p$, 12, 12), red, "translate with a depth")
assert_int(at(p$, 3, 3), white, "has moved it")
draw(g@, a$, p$, "<rect width='10' height='10' fill='red' style='transform:translateZ(0) translate(5px,5px)'/>")
assert_int(at(p$, 12, 12), red, "translateZ with a depth")
assert_int(at(p$, 3, 3), white, "has moved it")
draw(g@, a$, p$, "<rect width='10' height='10' fill='red' style='transform:matrix3d(1,0,0,0,0,1,0,0,0,0,1,0,5,5,0,1)'/>")
assert_int(at(p$, 12, 12), red, "matrix3d with a depth")
assert_int(at(p$, 3, 3), white, "has moved it")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:translateX(20px) rotateY(180deg)'/>")
assert_int(at(p$, 15, 10), red, "turned round a line of the page")
draw(g@, a$, p$, "<rect width='10' height='20' fill='red' style='transform:translate(20px) rotate(100grad)'/>")
assert_int(at(p$, 15, 5), red, "100 grads")
assert_int(at(p$, 15, 15), white, "are a quarter of a turn")
draw(g@, a$, p$, "<style type=''>.a{fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a sheet of no type")
draw(g@, a$, p$, "<style>.b{font-family:'Arial;\n fill:blue}\n.a{fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a quote left open ends with its line")
draw(g@, a$, p$, "<style>.b{font:x(}</style><style>.a{fill:red}</style><rect class='a' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "and a bracket with its sheet")
draw(g@, a$, p$, "<style media='screen'>.b{fill:red}} .a{fill:blue}</style><rect class='a' width='20' height='20' fill='red'/>")
assert_int(at(p$, 10, 10), red, "a brace too many spoils the next rule")
draw(g@, a$, p$, "<style>.a\\:b{fill:red}</style><rect class='a:b' width='20' height='20'/>")
assert_int(at(p$, 10, 10), red, "a name with an escape")
draw(g@, a$, p$, "<rect width='20' height='20' fill='hsl(.6666667turn 100 50)'/>")
assert_int(at(p$, 10, 10), blue, "two thirds of a turn is blue")
draw(g@, a$, p$, "<rect x='10' y='4' width='8' height='6' fill='red' transform='skewX(135)'/>")
assert_int(at(p$, 7, 7), red, "skewed by more than 90")
draw(g@, a$, p$, "<rect systemLanguage='EN-us' width='20' height='20' fill='red'/>")
assert_int(at(p$, 10, 10), red, "a language in capitals")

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
assert_true(instr(said$, "too much memory") > 0, "too large to hold: " + said$)
rem 470 small clip paths, 490 and more, cost little at any size: a page made from a PDF has them.
b$ = ""
for i = 1 to 900
  b$ += "<clipPath id='c" + str$(i) + "'><path d='M0 0h9v9z'/></clipPath><path clip-path='url(#c" + str$(i) + ")' d='M0 0h9v9z' fill='red'/>"
next
file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 1000 1000'>" + b$ + "</svg>")
said$ = ""
on error goto fault
s@ = sprite_svg@(g@, a$, 1920, 1080)
on error goto 0
assert_eq(said$, "", "nine hundred clip paths")
rem But not one within another without end.
b$ = ""
for i = 1 to 2000
  b$ += "<clipPath id='c" + str$(i) + "'><rect width='9' height='9' clip-path='url(#c" + str$(i + 1) + ")'/></clipPath>"
next
file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg' viewBox='0 0 20 20'>" + b$ + "<rect width='9' height='9' clip-path='url(#c1)'/></svg>")
said$ = ""
on error goto fault
s@ = sprite_svg@(g@, a$, 9, 9)
on error goto 0
assert_true(instr(said$, "too much work") > 0, "a clip path in a clip path in a clip path: " + said$)
rem One attribute 2000 times is no drawing anybody made.
b$ = "<g"
for i = 1 to 2000
  b$ += " href=''"
next
file_writealltext(a$, "<svg xmlns='http://www.w3.org/2000/svg'>" + b$ + "/></svg>")
said$ = ""
on error goto fault
s@ = sprite_svg@(g@, a$, 9, 9)
on error goto 0
assert_true(instr(said$, "too much work") > 0, "an element of 2000 attributes: " + said$)
game_close@(g@)
kill(a$)
kill(p$)
end
fault:
said$ = errmsg$()
resume next
