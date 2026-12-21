# Server sessions: opt-in protection against session fixation (security)

`start session` used to take whatever session id the browser's cookie named
and make a session under it. A page that sent a visitor to the site with a
cookie whose id it chose therefore knew the visitor's session id, and once
the visitor signed in, the session was the page's too (session fixation).

The new global property **sessionStrictMode** (false by default, so nothing
changes until a script sets it) closes this: when it is true, an id from
the cookie that names no live session gets a new id instead, and the cookie
names the new one. An id the script sets itself with `the sessionID` is
taken as before. It works like PHP's `session.use_strict_mode`; set it
before `start session` on every request, for example in a file every page
includes.

`sessionStrictMode` is not a reserved word, so a variable, a custom
property, and a handler called as a command or as `sessionStrictMode(...)`
work as before. The one change: a script function named `sessionStrictMode`
can no longer be called as `the sessionStrictMode`.

Also fixed: two requests of the same session at the same time (two calls a
page makes at once) no longer wait for each other until the web server ends
one of them and its `$_SESSION` changes are lost. The second request now
waits for the first to finish with the session and goes on from there.

Together with the private session files and session ids that must be plain
file names (from the OpenXTalk-Beyond fixes series), this completes #721.
