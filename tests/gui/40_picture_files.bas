rem ---------------------------------------------------------------
rem Pictures from everywhere: the odd corners of GIF, BMP and PNG, and
rem files that are damaged or lie.
rem
rem The bytes were made by a Python script from the formats'
rem definitions, and the letters beside each are what went in: red,
rem green, blue, white, and a point where nothing is. Each damaged file
rem once hung the reader, or wrote outside its memory, or gave a
rem picture that was not there.
rem ---------------------------------------------------------------
scratch$ = path_combine$(sandboxroot$(), "bin")
dir_create(scratch$)
file$ = path_combine$(scratch$, "40_picture")
magenta = 16711935

function digit(i)
  return instr("0123456789ABCDEF", mid$(h$, i, 1)) - 1
endfunction

sub written() local i, t$
  t$ = ""
  for i = 1 to len(h$) step 2
    t$ += bytestr$(digit(i) * 16 + digit(i + 1))
  next
  file_writealltext(file$, t$)
endsub

function letter$(colour)
  select case colour
    case 255
      return "r"
    case 65280
      return "g"
    case 16711680
      return "b"
    case 16777215
      return "w"
    case magenta
      return "."
  endselect
  return "?"
endfunction

rem The picture over magenta, a letter a pixel, "/" between the rows.
sub same(pixels$, why$) local p@, d@, x, y, got$
  written()
  p@ = bitmap_load@(file$)
  d@ = bitmap@(bitmap_width(p@), bitmap_height(p@))
  canvas_brushcolor@(d@, magenta)
  canvas_clear@(d@)
  canvas_draw@(d@, p@, 0, 0)
  got$ = ""
  for y = 0 to bitmap_height(p@) - 1
    if y > 0 then got$ += "/"
    for x = 0 to bitmap_width(p@) - 1
      got$ += letter$(bitmap_pixel(d@, x, y))
    next
  next
  assert_eq(got$, pixels$, why$)
endsub

sub refused(why$) local none?
  written()
  none? = bitmap_load@(file$) = pointer@(0)
  assert_true(none? and gui_error() = 7, why$)
  gui_clearerror()
endsub

h$ = "47494638396103000500810000FF000000FF000000FFFFFFFF2C000000000300050040"
h$ += "0209442810A246841A07A6003B"
same("rgb/gbw/bwr/wrg/rrb", "an interlaced GIF of five rows")
h$ = "47494638396103000300810000FF000000FF000000FFFFFFFF2C000000000300030040"
h$ += "020644287160C415003B"
same("rgb/gbw/bwr", "and of three")
h$ = "47494638396103000200810100FF000000FF000000FFFFFFFF2C000000000300020000"
h$ += "020444A8502B003B"
same("rgb/gbw", "the background colour is not transparent")
h$ = "47494638396103000200810000FF000000FF000000FFFFFFFF21F90401000001002C00"
h$ += "0000000300020000020444A8502B003B"
same("r.b/.bw", "a transparent colour is")
h$ = "47494638396104000300810000FF000000FF000000FFFFFFFF2C010001000200020000"
h$ += "020344A815003B"
same("..../.rg./.bw.", "a frame inside its screen")
h$ = "47494638396101000100810000FF000000FF000000FFFFFFFF2C000000000200020000"
h$ += "020344A815003B"
same("rg/bw", "a frame larger than its screen")
h$ = "424D42000000000000003600000028000000030000000100000001002000000000000C"
h$ += "000000000000000000000000000000000000000000FFFF00FF00FFFF0000FF"
same("rgb", "32 bits, whose fourth byte is 255 and no opacity")
h$ = "424D96000000000000008A0000007C000000030000000100000001002000030000000C"
h$ += "00000000000000000000000000000000000000FF00000000FF00000000FF00000000FF"
h$ += "0000000000000000000000000000000000000000000000000000000000000000000000"
h$ += "000000000000000000000000000000000000000000000000000000000000000000FF00"
h$ += "00FF00FF00FF0000FFFF"
same("rgb", "a V5 header, with the colours in another order")
h$ = "424D4E000000000000004200000028000000030000000100000001002000030000000C"
h$ += "00000000000000000000000000000000000000FF00000000FF00000000FF0000FF0000"
h$ += "0000FF00FFFFFF00"
same("gbw", "masks after a header of 40 bytes")
h$ = "424D52000000000000004600000028000000040000000200000001000800010000000C"
h$ += "000000000000000000000004000000000000000000FF0000FF0000FF000000FFFFFF00"
h$ += "030100000002010001020001"
same("rbrr/gggr", "runs, a jump and single values")
h$ = "424D4A00000000000000460000002800000002000000FFFFFFFF010008000000000004"
h$ += "0000000000000000000000A0860100000000000000FF0000FF0000FF000000FFFFFF00"
h$ += "02010000"
same("bg", "a palette said to be of 100,000")
h$ = "424D2800000000000000200000000C00000003000200010001000000FFFF0000A00000"
h$ += "0040000000"
same("rbr/brb", "OS/2, one bit a pixel")
h$ = "89504E470D0A1A0A0000000D4948445200000005000000030403000001DE1FE85D0000"
h$ += "000C504C5445FF000000FF000000FFFFFFFFFB0060F60000000274524E53FF00E5B730"
h$ += "4A000000174944415478DA6360000205060505066106430621030100061100F762DF4C"
h$ += "650000000049454E44AE426082"
same("r.bwr/.bwr./bwr.b", "an interlaced PNG of 16 colours, one transparent")
h$ = "89504E470D0A1A0A0000000D49484452000000020000000110020000002BD0349E0000"
h$ += "00104944415478DA63F8FF9F010AFEFF070019F303FDA00EAEFE0000000049454E44AE"
h$ += "426082"
same("rb", "a PNG of 16 bits a colour")

rem ---- damaged: no picture, and no wait ----
h$ = "47494638396103000500810000FF000000FF000000FFFFFFFF21FF0B4E45545343"
refused("a GIF cut inside an extension")
h$ = "47494638396103000500810000FF000000FF000000FFFFFFFF2C000000000300050000"
h$ += "0C0944A850A3468C0801AA003B"
refused("a GIF whose code size is 12")
h$ = "47494638396103000500810000FF000000FF000000FFFFFFFF2C000000000300050000"
h$ += "020944A850"
refused("a GIF with half its picture")
h$ = "47494638396103000500000000FF000000FF000000FFFFFFFF2C000000000300050000"
h$ += "020944A850A3468C0801AA003B"
refused("a GIF without colours")
h$ = "89504E470D0A1A0A0000000D4948445200000028000000280802000000039C2F3A0000"
h$ += "000C4944415478DA6360200E0000002800010BA9A1280000000049454E44AE426082"
refused("a PNG with less picture than it says")
h$ = "89504E470D0A1A0A0000000D49484452000000020000000110020000002BD0349E0000"
h$ += "000B4944415478DA63F88F04004DBF0BF5450B1F720000000049454E44AE426082"
refused("a PNG whose checksum is wrong")
h$ = "424D72000000000000003600000028000000030000000500000001001800000000003C"
h$ += "0000000000000000000000000000000000000001010101010101010101010101010101"
h$ += "010101010101010101010101010101010101010101010101"
refused("a BMP cut short")
h$ = "424D490000000000000046000000280000000400000002000000010008000100000003"
h$ += "000000000000000000000004000000000000000000FF0000FF0000FF000000FFFFFF00"
h$ += "030100"
refused("a BMP of runs cut short")

rem ---- a JPEG, made here ----
b@ = bitmap@(16, 16)
canvas_brushcolor@(b@, 255)
canvas_clear@(b@)
jpg$ = path_combine$(scratch$, "40_picture.jpg")
bitmap_save@(b@, jpg$)
whole$ = file_readalltext$(jpg$)
rem What a camera writes before the picture: 0x1390 is 5008, its own two bytes counted.
file_writealltext(file$, left$(whole$, 2) + bytestr$(255) + bytestr$(225) + bytestr$(19) + bytestr$(144) + mulstring$("x", 5006) + mid$(whole$, 3))
assert_int(bitmap_width(bitmap_load@(file$)), 16, "a JPEG with 5 KB of notes before the picture")
file_writealltext(file$, left$(whole$, len(whole$) - 20))
assert_true(bitmap_load@(file$) = pointer@(0), "a JPEG cut short")
gui_clearerror()

rem ---- the same reader serves an image and a list of icons ----
h$ = "47494638396104000400F10000FF000000FF000000FFFFFFFF21FF0B4E45545343"
written()
f@ = form@("pictures", 200, 200)
image_load@(image@(f@), file$)
assert_int(gui_error(), 7, "a GIF cut short, in an image")
gui_clearerror()
assert_int(imagelist_addfile(imagelist@(16, 16), file$), 0, "and in a list of icons")
gui_clearerror()

rem ---- what a file claims is judged before the memory is taken ----
rem A GIF of 45 bytes that says 65535 by 65535.
h$ = "474946383961FFFFFFFFF10000FF000000FF000000FFFFFFFF2C00000000040004000002064434869A3705003B"
written()
bad = 0
on error goto caught
p@ = bitmap_load@(file$)
on error goto 0
assert_int(bad, 1, "a picture larger than the memory allowed is an error")

file_delete(file$)
file_delete(jpg$)

rem ---- what a GIF costs ----
rem A screen of 2000 x 2000 is 22.9 MB of the 1024 a program has for its pictures. A
rem bitmap of 13200 x 13200 (it takes its room, and no memory before it is drawn on)
rem leaves 26.9: enough for one such GIF, and not for one and what is left of another.
file$ = path_combine$(scratch$, "40_picture")
h$ = "474946383961D007D007810000FF000000FF000000FFFFFFFF2C000000000300050040"
h$ += "0209442810A246841A07A6003B"
written()
f@ = form@("x", 50, 50)
i@ = image@(f@)
g@ = imagelist@(16, 16)
most@ = bitmap@(13200, 13200)
image_load@(i@, file$)
image_load@(i@, file$)
assert_int(image_picwidth(i@), 2000, "one takes the room of the one before")
assert_int(gui_error(), 0, "and there is enough")
control_free(i@)
for k = 1 to 3
  n = imagelist_addfile(g@, file$)
  assert_int(n, k, "a list keeps the icon and not the picture")
next
control_free(most@)
file_delete(file$)

end

caught:
  bad += 1
  resume next
