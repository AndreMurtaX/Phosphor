# web — answering HTTP requests

`host/packages/PhosphorWebLib.pas` · 12 functions · opt-in host package, linked into the shipped console host

## What it is for

`phosphor serve app.bas` is an HTTP server that runs `app.bas` once for each request.
What the program prints is the page; these functions read the request and set the rest
of the response.

```basic
rem hello.bas -- phosphor serve hello.bas, then open http://127.0.0.1:8080/?name=Ana
if web_path$() = "/" then
  name$ = web_query$("name")
  if name$ = "" then name$ = "world"
  println "<h1>Hello, " + http_htmlencode$(name$) + "</h1>"
else
  previous = web_status(404)
  println "Not here."
end if
```

**Whatever came from the client goes through `http_htmlencode$` before it is
printed** in a page. Without it, a name can be a script.

## The server

```text
phosphor serve [--port N] [--host A] [--timeout MS] [--sandbox DIR | --no-sandbox] <file.bas|file.pbc>
```

| option | default | meaning |
| --- | --- | --- |
| `--port` | `8080` | `0` takes a free port; the first line on stderr says which |
| `--host` | `127.0.0.1` | the IPv4 address to listen on. The default serves this machine only; `0.0.0.0` serves the network |
| `--timeout` | `10000` | milliseconds a request may run; `0` is no limit |
| `--sandbox` | the program's directory | the only directory the program may read or write, and its current directory |
| `--no-sandbox` | | no confinement, and the current directory is where the server was started |

- **Every request starts from nothing**: no variable survives. What must last goes in
  a file or in SQLite.
- **Requests run one at a time.** A slow client delays nobody, but a slow program
  delays the next request.
- **The program is read again at each request**, so an edit shows on reload. One that
  does not compile when the server starts stops it from starting.
- **An error is a `500` with no detail**; file, line and message go to the server's
  stderr, where each request also leaves a line.
- `input` reads nothing, and the GUI functions are absent: neither could be answered.
- Limits: 64 KB of headers, 16 MB of body, 30 s to send them, 64 connections, 64 MB of
  page. No `Transfer-Encoding: chunked` requests, no multipart forms, one request per
  connection. For HTTPS, or to face the internet, put a proxy such as nginx or Caddy in
  front.

## Functions

Outside `phosphor serve` they all work: the request is empty and the response goes
nowhere, so a page can be tried from the command line.

| function | what it answers |
| --- | --- |
| `web_method$() → str` | `GET`, `POST`, …; `""` when no server is running the program |
| `web_path$() → str` | the path, decoded, without the query. One with `..`, a backslash or a NUL never reaches the program |
| `web_query$() → str` | the whole query as sent |
| `web_query$(name$) → str` | one field of the query, decoded; `""` when absent |
| `web_form$(name$) → str` | one field of a posted form (`application/x-www-form-urlencoded`), decoded |
| `web_header$(name$) → str` | a request header, in any case |
| `web_cookie$(name$) → str` | a cookie's value |
| `web_body$() → str` | the request's body, byte for byte |
| `web_remote$() → str` | the client's address; behind a proxy, the proxy's |
| `web_status(n) → num` | set the status, 200 to 599; answers the one it replaces |
| `web_setheader(name$, value$) → num` | set a response header; answers how many there are. A second value replaces the first, except for `Set-Cookie`. A control character in it is an error, and `Content-Length`, `Connection` and `Transfer-Encoding` belong to the server. The page is `text/html; charset=utf-8` until `Content-Type` says otherwise |
| `web_redirect(url$) → num` | send the client to `url$` with `303`; answers `303` |
| `web_file(path$) → num` | send a file instead of what was printed, with the type its extension says; answers its size, or `-1` when it cannot be read |

## Files

`web_file` reads anything the sandbox allows, and by default that includes the program
itself. Serve only from a directory kept for it:

```basic
if left$(web_path$(), 8) = "/public/" then
  if web_file("." + web_path$()) < 0 then previous = web_status(404)
end if
```
