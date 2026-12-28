rem ---------------------------------------------------------------
rem Pictures as bitmaps: files, transparency, one drawn on another.
rem
rem The colours compared are plain areas, never an edge: what a curve
rem or a text leaves along its edge differs between widgetsets. Blended
rem values allow 2 either way, which is each one's own rounding.
rem ---------------------------------------------------------------
red = 255
green = 65280
blue = 16711680
white = 16777215
magenta = 16711935
rem Under the sandbox root, as 19_argord_and_size does and says why.
scratch$ = path_combine$(sandboxroot$(), "bin")
dir_create(scratch$)

function plain@(w, h, colour) local b@
  b@ = bitmap@(w, h)
  canvas_brushcolor@(b@, colour)
  canvas_clear@(b@)
  return b@
endfunction

function near?(colour, r, g, b) local cr, cg, cb
  cr = colour mod 256
  cg = int(colour / 256) mod 256
  cb = int(colour / 65536)
  return abs(cr - r) <= 2 and abs(cg - g) <= 2 and abs(cb - b) <= 2
endfunction

rem ---- a colour becomes transparent ----
s@ = plain@(20, 20, magenta)
canvas_brushcolor@(s@, red)
canvas_fillrect@(s@, 5, 5, 15, 15)
assert_false(bitmap_istransparent?(s@), "a bitmap starts opaque")
assert_true(bitmap_transparent@(s@, magenta) = s@, "the setter answers the bitmap")
assert_true(bitmap_istransparent?(s@), "and is a source afterwards")

d@ = plain@(40, 40, green)
canvas_draw@(d@, s@, 10, 10)
assert_int(bitmap_pixel(d@, 20, 20), red, "what is solid is drawn")
assert_int(bitmap_pixel(d@, 12, 12), green, "what is transparent is not")
assert_int(bitmap_pixel(d@, 5, 5), green, "and nothing outside")

rem 128 of 255 is 0.502: red over green is (128, 127, 0)
d@ = plain@(40, 40, green)
canvas_draw@(d@, s@, 0, 0, 40, 40, 128)
assert_true(near?(bitmap_pixel(d@, 20, 20), 128, 127, 0), "half opacity, scaled to twice the size")
assert_int(bitmap_pixel(d@, 3, 3), green, "still transparent there")

o@ = plain@(10, 10, blue)
canvas_draw@(d@, o@, 0, 0, 10, 10, 0)
assert_int(bitmap_pixel(d@, 3, 3), green, "opacity 0 draws nothing")
canvas_draw@(d@, o@, 30, 30, 10, 10, 255)
assert_int(bitmap_pixel(d@, 35, 35), blue, "an opaque bitmap is drawn too")
canvas_draw@(d@, d@, 0, 0, 20, 20, 255)
assert_int(bitmap_pixel(d@, 17, 17), blue, "and one on itself, smaller")

rem ---- drawing ON a source is refused ----
gui_clearerror()
canvas_brushcolor@(s@, blue)
canvas_fillrect@(s@, 0, 0, 20, 20)
assert_int(gui_error(), 1, "refused, and recorded")
assert_int(bitmap_pixel(s@, 10, 10), red, "nothing was drawn")
gui_clearerror()

rem ---- files ----
png$ = path_combine$(scratch$, "38_s.png")
bitmap_save@(s@, png$)
l@ = bitmap_load@(png$)
assert_int(gui_error(), 0, "saved and loaded")
assert_int(bitmap_width(l@) * 1000 + bitmap_height(l@), 20020, "the same size")
assert_true(bitmap_istransparent?(l@), "a PNG keeps its transparency")
d@ = plain@(20, 20, white)
canvas_draw@(d@, l@, 0, 0)
assert_int(bitmap_pixel(d@, 10, 10), red, "and its colours")
assert_int(bitmap_pixel(d@, 1, 1), white, "in the right places")

bitmap_flatten@(l@, blue)
assert_false(bitmap_istransparent?(l@), "flattened, it is opaque")
assert_int(bitmap_pixel(l@, 1, 1), blue, "over the colour named")
assert_int(bitmap_pixel(l@, 10, 10), red, "and what was solid stayed")
canvas_brushcolor@(l@, green)
canvas_fillrect@(l@, 0, 0, 5, 5)
assert_int(bitmap_pixel(l@, 2, 2), green, "it can be drawn on again")

bmp$ = path_combine$(scratch$, "38_s.bmp")
bitmap_save@(l@, bmp$)
m@ = bitmap_load@(bmp$)
assert_int(bitmap_pixel(m@, 1, 10), blue, "a BMP keeps every colour")
jpg$ = path_combine$(scratch$, "38_s.JPG")
bitmap_save@(plain@(32, 32, red), jpg$)
j@ = bitmap_load@(jpg$)
assert_true(bitmap_pixel(j@, 16, 16) mod 256 > 245, "a JPEG comes near, whatever the case of its extension")

rem ---- files written by somebody else ----
rem Made by a Python script from the formats' definitions, so the readers are not
rem checked against our own writer alone. The PNG: solid red, then blue at 64 of 255.
rem The GIF: red, then a green that its header says is transparent.
function digit(i)
  return instr("0123456789ABCDEF", mid$(h$, i, 1)) - 1
endfunction
function written$(name$) local i, t$, path$
  t$ = ""
  for i = 1 to len(h$) step 2
    t$ += bytestr$(digit(i) * 16 + digit(i + 1))
  next
  path$ = path_combine$(scratch$, name$)
  file_writealltext(path$, t$)
  return path$
endfunction
h$ = "89504E470D0A1A0A0000000D4948445200000002000000010806000000F4227F8A0000000E49"
h$ += "444154789C63F8CFC000420E000F3A033EF73BC1690000000049454E44AE426082"
two$ = written$("38_two.png")
t@ = bitmap_load@(two$)
assert_int(bitmap_width(t@) * 10 + bitmap_height(t@), 21, "two pixels by one")
d@ = plain@(2, 1, white)
canvas_draw@(d@, t@, 0, 0)
assert_int(bitmap_pixel(d@, 0, 0), red, "the solid one")
rem blue at 64 of 255 over white: 255 * 191 / 255 = 191 of red and of green
assert_true(near?(bitmap_pixel(d@, 1, 0), 191, 191, 255), "the faint one, blended")
h$ = "47494638396102000100800000FF000000FF0021F90401000001002C00000000020001000002"
h$ += "02440A003B"
gif$ = written$("38_two.gif")
t@ = bitmap_load@(gif$)
assert_int(bitmap_pixel(t@, 0, 0), red, "a GIF")
assert_true(bitmap_istransparent?(t@), "with its transparent colour")

wrong$ = path_combine$(scratch$, "38_not_a_picture.png")
file_writealltext(wrong$, "hello")
assert_true(bitmap_load@(wrong$) = pointer@(0), "what is no picture answers handle 0")
assert_int(gui_error(), 7, "and says it could not be read")
gui_clearerror()
assert_true(bitmap_load@(path_combine$(scratch$, "none.png")) = pointer@(0), "a missing file too")
assert_int(gui_error(), 6, "and says it was not found")
gui_clearerror()
bitmap_save@(l@, path_combine$(path_combine$(scratch$, "nowhere"), "a.png"))
assert_int(gui_error(), 7, "a folder that is not there")
gui_clearerror()

rem ---- a wrong argument is an error ----
bad = 0
on error goto caught
bitmap_save@(l@, path_combine$(scratch$, "38_s.tif"))
bitmap_save@(s@, path_combine$(scratch$, "38_no.jpg"))
canvas_draw@(d@, l@, 0, 0, -1, 5, 255)
canvas_draw@(d@, l@, 0, 0, 5, 5, 256)
on error goto 0
assert_int(bad, 4, "four refusals")
assert_int(file_exists(path_combine$(scratch$, "38_no.jpg")), 0, "a refused save leaves no file")

rem ---- shown in an image, and in a list of icons ----
f@ = form@("pictures", 200, 200)
i@ = image@(f@)
image_setbitmap@(i@, s@)
assert_int(image_picwidth(i@), 20, "an image shows a source")
assert_int(imagelist_addbitmap(imagelist@(20, 20), s@), 1, "a list of icons takes one")
assert_int(gui_error(), 0, "with nothing recorded")

file_delete(png$)
file_delete(bmp$)
file_delete(jpg$)
file_delete(wrong$)
file_delete(two$)
file_delete(gif$)
end

caught:
  bad += 1
  resume next
