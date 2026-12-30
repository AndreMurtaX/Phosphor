' binary_file.bas -- reading and writing a file BYTE BY BYTE.
'
' A Phosphor string carries all 256 byte values intact, so it doubles as a byte
' buffer. But the ordinary string functions count UTF-8 CHARACTERS, which is
' right for text and wrong for binary. For byte work use the byte family:
'
'   bytelen(s$)         how many BYTES the string holds
'   byteat(s$, i)       the value 0..255 of byte i (1-based)
'   bytestr$(v)         a ONE-BYTE string holding v   <-- not chr$(v)
'   bytemid$(s$, i, n)  n bytes starting at byte i
'
' and read/write whole files with file_readalltext$ / file_writealltext, which
' are raw byte primitives despite the "text" in their names: no BOM, no newline
' translation, no transcoding.
'
' Those READ bytes. To BUILD or EDIT them, use a buffer -- a mutable block of
' bytes behind a handle (section 8), which is what file_readallbytes@ already
' hands you:
'
'   buffer_new@(n)          n zero bytes         buffer_len(b@)
'   buffer_get(b@, i)       buffer_set(b@, i, v) one byte, 1-based
'   buffer_setint(b@, i, w, v[, bigendian?])     a 1/2/4/8-byte integer
'   buffer_tostr$(b@)       buffer_fromstr@(s$)  cross over to strings
'
' Run it with:  phosphor run examples/binary_file.bas

f$ = path_combine$(temppath$(), "phosphor_bytes.bin")

' --- 1. build a binary file from computed byte values ----------------------
' A 7-byte record: the magic "PB", a version byte, three data bytes, and a
' checksum byte. Every non-ASCII byte comes from bytestr$ -- chr$ would
' UTF-8-ENCODE the value and emit two bytes instead of one.
blob$ = "PB" + bytestr$(1) + bytestr$(0) + bytestr$(128) + bytestr$(255)
sum% = 0
for i = 1 to bytelen(blob$)
  sum% = (sum% + byteat(blob$, i)) mod 256
next
blob$ = blob$ + bytestr$(sum%)
ok% = file_writealltext(f$, blob$)
println "wrote "; bytelen(blob$); " bytes, checksum "; sum%

' --- 2. read it back and walk every byte -----------------------------------
raw$ = file_readalltext$(f$)
print "bytes:"
for i = 1 to bytelen(raw$)
  print " "; byteat(raw$, i)
next
println ""
println "size on disk = "; file_getsize(f$)

' --- 3. change ONE byte, rebuilding the whole blob --------------------------
' Fine for a small file: everything before it, the new byte, everything after.
' Note what it costs though -- a string is immutable, so this rebuilds all n
' bytes to change one, and doing it in a loop is quadratic. Section 8 does the
' same edit in place.
pos% = 6
was% = byteat(raw$, pos%)
new$ = bytemid$(raw$, 1, pos% - 1) + bytestr$(64) + bytemid$(raw$, pos% + 1, bytelen(raw$) - pos%)
ok% = file_writealltext(f$, new$)
chk$ = file_readalltext$(f$)
println "byte "; pos%; " was "; was%; ", now "; byteat(chk$, pos%)
println "size unchanged = "; bytelen(chk$) = bytelen(raw$)

' --- 4. change ONE byte IN PLACE, without reading the file ------------------
' OPEN ... FOR BINARY is read/write and positionable: SEEK moves the cursor,
' PRINT # overwrites at it. This is the way to patch a large file -- nothing is
' loaded and nothing else in the file is touched.
open f$ for binary as #1
seek #1, 4
print #1, bytestr$(7)
close #1
println "byte 4 in place = "; byteat(file_readalltext$(f$), 4)

' --- 5. read at any position; loc() reports the cursor, 1-based -------------
open f$ for binary as #1
seek #1, 2
two$ = input$(2, #1)
println "bytes 2..3 = "; byteat(two$, 1); " "; byteat(two$, 2); ", loc now "; loc(1)
println "file length = "; lof(1)
close #1

' --- 6. reading forward only: FOR INPUT streams, it does not load the file --
' input$(k, #n) reads k BYTES (not characters); a file larger than memory is fine.
open f$ for input as #1
magic$ = input$(2, #1)
left% = lof(1) - 2
close #1
println "magic = "; magic$; ", bytes left = "; left%

' --- 7. the two traps, side by side ----------------------------------------
' len() counts CHARACTERS and chr$ ENCODES one. On text that is what you want;
' on bytes it quietly misleads, and nothing raises an error.
t$ = "café"
println "'café': bytelen = "; bytelen(t$); " but len = "; len(t$)
println "bytestr$(200) is "; bytelen(bytestr$(200)); " byte, chr$(200) is "; bytelen(chr$(200)); " bytes"

' --- 8. a BUFFER: build and edit bytes in place ----------------------------
' A buffer is mutable, so changing a byte costs one byte of work rather than
' rebuilding the payload. The same record as section 1, built without a single
' string concatenation:
b@ = buffer_new@(7)
x% = buffer_set(b@, 1, 80)                  ' "P"
x% = buffer_set(b@, 2, 66)                  ' "B"
x% = buffer_set(b@, 3, 1)                   ' version
x% = buffer_set(b@, 4, 0)
x% = buffer_set(b@, 5, 128)
x% = buffer_set(b@, 6, 255)
sum% = 0
for i = 1 to 6
  sum% = (sum% + buffer_get(b@, i)) mod 256
next
x% = buffer_set(b@, 7, sum%)

' the buffer IS the handle file_writeallbytes takes -- no conversion step
g$ = path_combine$(temppath$(), "phosphor_buffer.bin")
ok% = file_writeallbytes(g$, b@)
back@ = file_readallbytes@(g$)
println "buffer wrote "; buffer_len(back@); " bytes, identical = "; buffer_equal(b@, back@)

' edit in place: no rebuild, no reread
x% = buffer_set(back@, 5, 64)
println "byte 5 now   "; buffer_get(back@, 5); ", byte 6 untouched "; buffer_get(back@, 6)

' a multi-byte integer, with the byte order stated rather than assumed
h@ = buffer_new@(4)
x% = buffer_setint(h@, 1, 4, 305419896)              ' little-endian
println "LE bytes     "; buffer_get(h@,1); " "; buffer_get(h@,2); " "; buffer_get(h@,3); " "; buffer_get(h@,4)
x% = buffer_setint(h@, 1, 4, 305419896, true)        ' big-endian
println "BE bytes     "; buffer_get(h@,1); " "; buffer_get(h@,2); " "; buffer_get(h@,3); " "; buffer_get(h@,4)
println "reads back   "; buffer_getint(h@, 1, 4, true)

ok% = file_delete(g$)
x% = buffer_free(b@)
x% = buffer_free(back@)
x% = buffer_free(h@)

ok% = file_delete(f$)
