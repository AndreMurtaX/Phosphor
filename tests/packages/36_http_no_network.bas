' THE HOST TURNS THE NETWORK OFF (`phosphor --no-network`, 2026-12-30): every way of
' sending a request answers as a dead host does, says why in http_error(), and
' connects to nothing, which the raw server counts.

raw$ = server_url_raw$()
assert_eq(http_status(raw$ + "/"), 200, "the server is there")
assert_eq(http_error(), 0, "and nothing was wrong")

before = raw_hits()
http_test_network(0)
assert_eq(http_get$(raw$ + "/"), "", "http_get$ answers nothing")
assert_eq(http_error(), 7, "and says that the network is off")
assert_eq(http_status(raw$ + "/"), 0, "http_status is 0")
assert_eq(http_error(), 7, "with the same reason")
c@ = http_client@(raw$)
assert_eq(http_get$(c@, "/"), "", "a client answers nothing")
assert_eq(http_error(), 7, "with the same reason")
assert_eq(http_strerror$(7), "the network is turned off for this run", "in words")
assert_eq(raw_hits() - before, 0, "no connection was made")

http_test_network(1)
assert_eq(http_status(raw$ + "/"), 200, "on again, it answers")
assert_eq(http_error(), 0, "and the reason is gone")
