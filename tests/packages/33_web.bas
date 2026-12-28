rem The web_* functions with no server around them: an empty request, and a response
rem that is set and never sent. tests/serve_test.py asks the same functions through
rem `phosphor serve`.
test_case("web/request")
assert_eq(web_method$(), "", "no request, no method")
assert_eq(web_path$() + web_query$() + web_query$("a"), "", "no path or query")
assert_eq(web_form$("a") + web_header$("Host") + web_cookie$("a"), "", "no form, header or cookie")
assert_eq(web_body$() + web_remote$(), "", "no body, and nobody asking")

test_case("web/response")
assert_eq(web_status(404), 200, "web_status answers the status it replaces")
assert_eq(web_status(200), 404, "and the next one shows that it was set")
assert_eq(web_setheader("X-One", "1"), 2, "a header beside Content-Type")
assert_eq(web_setheader("x-one", "2"), 2, "a second value replaces the first, in any case")
assert_eq(web_setheader("Set-Cookie", "a=1"), 3, "a cookie")
assert_eq(web_setheader("Set-Cookie", "b=2"), 4, "and another, which does not replace it")
assert_eq(web_redirect("/there"), 303, "a redirect answers its status")

test_case("web/file")
assert_eq(web_file("no_such_file.txt"), -1, "a file that is not there")
assert_true(web_file("tests/packages/33_web.bas") > 100, "one that is answers its size")

test_case("web/refused")
function refused(what)
  on error call note
  said$ = ""
  if what = 1 then a = web_status(199)
  if what = 2 then a = web_status(200.5)
  if what = 3 then a = web_setheader("X Y", "1")
  if what = 4 then a = web_setheader("X", "1\r\nY: 2")
  if what = 5 then a = web_setheader("content-length", "1")
  if what = 6 then a = web_redirect("")
  on error goto 0
  return 0
endfunction
function note(code, msg$)
  said$ = msg$
  return 0
endfunction
a = refused(1)
assert_true(instr(said$, "from 200 to 599") > 0, "a status below 200")
a = refused(2)
assert_true(instr(said$, "whole number") > 0, "a status and a half")
a = refused(3)
assert_true(instr(said$, "not a header name") > 0, "a space in a name")
a = refused(4)
assert_true(instr(said$, "control character") > 0, "a line end in a value")
a = refused(5)
assert_true(instr(said$, "is the server's to set") > 0, "a header the server owns")
a = refused(6)
assert_true(instr(said$, "not a url") > 0, "a redirect to nowhere")
end
