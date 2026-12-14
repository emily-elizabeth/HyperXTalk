# hxtWeb

A proof of concept: serve a HyperXTalk stack to web browsers from one
long-running engine, in the way Xojo web apps work.

- The app's xTalk scripts all run on the server.
- Every page load gets its own invisible clone of the stack (a session).
- A click or edit in the browser is dispatched to the matching control in
  that session's clone.
- Whatever the script changed is pushed back to that browser over
  Server-Sent Events, with no page reload.

This is a throwaway slice to test the idea, not a framework. It speaks plain HTTP and has no
login, so it belongs behind an HTTPS front end; see "Limits and protections".

For a plain-language tour of the pieces (the engine, Docker, Caddy, the
browser script and the library), see [How hxtWeb works](docs/how-it-works.md).
It has a figure of how the pieces fit together, the list of what a server
needs, and what happens on a server that already runs nginx or Apache.

## Files

| File | Purpose |
|---|---|
| `hxtweb.hyperxtalkscript` | The server library: HTTP, sessions, event dispatch, change detection |
| `hxtweb.js` | The browser client, the same for every app |
| `demo.hyperxtalkscript` | Builds a small demo stack and serves it |
| `run-linux.sh` | Fetches a Linux engine and runs the demo on a server with no display |
| `hxtWeb Deploy.hyperxtalk`, `hxtWebDeploy.hyperxtalkscript` | A window in the IDE that deploys a stack without a terminal, and its code |
| `deploy.sh`, `deploy/` | Puts an app on a server: image, per-app containers, HTTPS front end |
| `examples/rating/` | A small widget with its own web version, to copy from |
| `loadtest.js` | Simulates users clicking a button and reports response times (needs Node) |

## Running

macOS, with any HyperXTalk engine:

    /path/to/HyperXTalk.app/Contents/MacOS/HyperXTalk -ui demo.hyperxtalkscript

Linux x86_64:

    ./run-linux.sh

Then open http://localhost:8765/ in two browser tabs.

Environment variables:

- `HXTWEB_PORT`: port to listen on (default 8765)
- `HXTWEB_STACK`: path of a stack file to serve instead of the demo
- `HXTWEB_DEMO`: `controls` serves a second built-in stack showing lists, styled text, shapes and dialogs
- `HXTWEB_EXTENSIONS`: folders of extension modules (widgets), separated by colons
- `HXTWEB_LIBS`: libraries to load first, separated by colons (see "When a session starts")
- `HXTWEB_BENCH`: clone the stack this many times, print the cost, and quit
- `HXTWEB_IDLE`: seconds a session is kept after its browser has gone (default 30)
- `HXTWEB_BACKGROUND`: milliseconds per sweep for re-checking quiet sessions (default 5, 0 for off)
- `HXTWEB_RESIZE`: `grip`, `window` or `none` (see "Size and resizing")
- `HXTWEB_MAX`: visitors served at once (default 200)
- `HXTWEB_MAX_REQUEST_MB`: the largest event a browser may send (default 1)
- `HXTWEB_LOG`: print a status line (sessions, stacks, memory) every this many seconds

On a Linux server the engine needs the X11 client libraries and at least one
font, even with `-ui`:

    apt install libx11-6 libxi6 libxext6 libxfixes3 libxinerama1 libxrender1 \
        libxcb-render0 libxcb-shm0 fontconfig-config fonts-dejavu-core

## Deploying to a server

### From the IDE

Open `hxtWeb Deploy.hyperxtalk` in the IDE (it has to stay in this folder,
beside `hxtWebDeploy.hyperxtalkscript`, which holds its code). Choose the
stack, give the web address it should have and the
server to put it on (`root@203.0.113.5`), and press Deploy. With no domain
of your own, a name such as `myapp.203-0-113-5.sslip.io` works for testing:
see "No domain? Use sslip.io" in [How hxtWeb works](docs/how-it-works.md).
The window:

- lists the libraries the stack uses among those you have loaded, found by
  looking for their handler names in the stack's scripts; adjust the list
  or add files if it guessed wrong. Everything listed is sent unless you
  click a line to leave it out;
- lists the widgets of your own that the stack uses (those installed in
  your Extensions folder; the ones that come with the IDE are already on
  the server) and sends them with it;
- lists the script libraries the stack uses, such as the Date Picker and
  the Splitter, including the ones that come with the IDE, and sends them
  too. The server uses the copy sent with the app in preference to its
  own, so what runs there is what you have here;
- saves the stack, builds the app folder described below, copies it to the
  server over SSH and starts the app, showing progress as it goes;
- remembers what you typed for each stack. How the app behaves (resizing,
  appearance, visitors at once, largest paste) is kept in the stack itself, in its
  `cHxtWeb` custom properties, so it travels with the stack; where it goes
  (server, web address) is kept on this computer.

The window has three cards, with tabs to move between them. The "?" button
at the top right opens the hxtWeb guide in the IDE's guides, or this
repository's description of how it works in an IDE that has no such guide.

**Dashboard**, the first tab, shows what is on a server: each app's name,
address and how long it has been up. It opens on the server you used last
and reads it by itself, again whenever you choose another server; Refresh
reads it once more. The buttons act on the chosen app:

- Stop ends the app. It stays on the server, and its address shows a
  short "This web app is not running" page until it is started or
  deployed again. (The same page shows for the few seconds an app takes
  to start.)
- Start and Restart run it afresh: its engine ends and a new one begins,
  so nothing held in memory is kept and its uptime starts from zero.
- Open in browser visits it, Show log shows the last lines it wrote
  (script errors land there) and Remove deletes it from the server after
  asking.

A server set up by an older hxtWeb is brought up to date the first time
one of these is used.

What that page says can be changed. Stopped page, on the Dashboard, asks
for a heading and a message for the chosen app; the button of the same
name on the Servers tab sets them for every app on that server that has
none of its own. They are shown as plain text, and deploying keeps them.
An empty heading goes back a step: from the app's page to the server's,
from the server's to the usual one.

**Servers** holds the servers you deploy to, so their details are typed
once. Add asks where to log in (`root@203.0.113.5`), for an optional name,
and which SSH key to use: your default keys or a key file. Only the key
file's place is stored, never the key or its passphrase. Check server tests
the login and offers to install Docker if it is missing. If you have no SSH
key yet, "Setting up an SSH key" in [How hxtWeb works](docs/how-it-works.md)
goes through making one.

A key with a passphrase has to be unlocked once in a terminal (`ssh-add
--apple-use-keychain ~/.ssh/yourkey` on a Mac). With the key file chosen
for the server, a Mac then reads the passphrase from its keychain each
time, so nothing needs unlocking after a restart. On Windows the OpenSSH
Authentication Agent service remembers keys added with `ssh-add`; on Linux
the desktop's keyring usually offers to.

**Deploy** sends a stack: choose it, its web address and the server.
"Save as folder..." stops after the first half: it writes the web app as a
folder (the stack, its libraries and `app.conf`, with the files a server
needs to run it) and sends nothing. No server has to be chosen for that.

The two halves can also be called from script, with the window closed:

    start using stack ".../hxtWebDeploy.hyperxtalkscript"
    put "/path/My App.hyperxtalk" into tSettings["stack"]
    hxtDeployBuild tSettings, "/path/my-app-web"       -- build only
    hxtDeployFolder "/path/my-app-web", "root@203.0.113.5"  -- send it
    put "root@203.0.113.5" into tSettings["server"]
    hxtDeploy tSettings                                -- or both at once

Each leaves empty in `the result`, or what went wrong. Settings left out
of the array are taken from the stack's own (`hxtDeployAppSettings` reads
them, `hxtDeploySetAppSettings` sets them), and with no web address the
app answers at its name followed by `.localhost`.

The window is built by its own code the first time it opens in the IDE,
which is where the dashboard's data grid comes from.

On Windows the window uses the `ssh` and `tar` that come with Windows 10
and later. That path is written but has not been run on Windows yet.

### From a terminal

One command puts an app on a Linux server and starts it, with HTTPS:

    ./deploy.sh my-app user@my-server

`my-app` is a folder holding:

- the stack file;
- `app.conf`, with at least `domain = myapp.example.com`;
- `libs/`, only if the stack needs libraries from your own collection (a
  script library is put in use automatically);
- `extensions/`, only if the stack uses widgets of your own: one folder per
  widget, named by its identifier (`com.example.widget.thing`), holding its
  `module.lcm` and `manifest.xml`, and its `web.js` if it has one.

The data grid library and the geometry manager are supplied automatically
when the stack uses them. Other `app.conf` settings, all optional: `stack`
(if the folder has more than one), `resize` (`grip`, `window` or `none`),
`idle` (seconds a session outlives its browser), `max_sessions` (visitors
at once, default 200; the rest see a "busy" page) and `max_request_mb` (the
largest paste accepted, default 1).

**Light and dark.** By default the app follows each visitor's own device,
and changes with it when the device switches (by time of day, say). To have
it light or dark for everyone, choose that under Appearance in the deploy
window (kept in the stack with its other web settings) or put
`appearance = light` or `appearance = dark` in `app.conf`; the page and
`the webAppearance` then use that instead of the visitor's.

- Colours the stack leaves to the system (the card, plain fields and lists,
  text) are drawn by the browser in the visitor's light or dark.
- Colours set by script cannot be guessed by the browser, so the script is
  told. `the webAppearance of this stack` is `light` or `dark` for that
  visitor, set before `preOpenStack`, and `systemAppearanceChanged` is sent
  to the card when the stack opens and whenever the visitor's device
  switches. On the desktop the property is empty, so a handler can read:
  `if the webAppearance of this stack is empty then` use
  `the systemAppearance`. The date field and calendar do this themselves.
- `the systemAppearance` itself is always `light` on a server, which has no
  desktop, so a script that reads only that stays light.
- Colours you set yourself are kept in both, as on the desktop: dark text
  you set on a card left at its default colour will be hard to read for a
  visitor in dark.
- Widgets the browser draws (bars, segmented control, switch, tree view,
  clock, spinner, graph, swatch) and plain shapes take light or dark
  defaults where the stack gave them no colour. A widget made in the IDE
  holds its light default colours as its own; like the widget itself, the
  browser takes a colour that is still that default as not chosen.
- Widgets the engine draws as pictures draw themselves. A widget with an
  `hxtAppearance` property is told the visitor's light or dark and can draw
  for it; any other is drawn in light.

The server needs Docker and nothing else; the script says how to install it
if it is missing. Point the domain's DNS at the server first and the
certificate is obtained by itself. Deploying again replaces the app and
restarts it. Several apps can share a server, each with its own folder name
and domain. Two apps may not share an address; the deploy stops and says
which two if they do.

What it sets up, under `~/hxtweb` on the server:

- one image holding a Linux HyperXTalk engine, the system libraries it needs
  to start without a display, and hxtWeb;
- one container per app, reachable only from inside the server;
- one [Caddy](https://caddyserver.com) container in front, which gives each
  app its address and certificate.

To try it on your own machine: `./deploy.sh my-app --local`, with a domain
such as `myapp.localhost` and `HXTWEB_HTTP_PORT=8088` if port 80 is taken,
then open http://myapp.localhost:8088/. `docker compose -p hxtweb down`
stops everything.

On the server, `sh hxtweb/hxtweb-up.sh list` shows what is deployed,
`sh hxtweb/hxtweb-up.sh log NAME` an app's last lines of output, and
`sh hxtweb/hxtweb-up.sh remove NAME` deletes an app and stops serving it. `stop NAME`,
`start NAME` and `restart NAME` do what they say.

**Serving with another engine.** The server builds its image around the
HyperXTalk release named in `deploy/image/Dockerfile`. To serve with a
different Linux x86-64 engine (a build that is in no release yet), put its
AppImage on the server as `~/hxtweb/engine.AppImage`, or give its address
in `ENGINE_URL` when running `hxtweb-up.sh`; the next deploy rebuilds the
image with it. Delete the file to go back to the release.

**Databases and saved files.** The database library (SQLite, MySQL,
PostgreSQL), revxml and revzip are loaded for every app. An app's own
folder is read-only on the server, so a stack that saves anything, an
SQLite file for instance, should keep it in `specialFolderPath("documents")`
or `specialFolderPath("home")`. Those live in a storage volume of the app's
own (`hxtweb_data-NAME`), which survives deploying again and even removing
the app. A database file kept beside the stack cannot be written to.

Each visitor's copy of the stack opens its own database connection, and
gets no closing messages when the visitor leaves, so hxtWeb closes the
connections a session opened when it ends. A connection whose number is
also held in a global variable is left open, since globals are shared by
every visitor. That sharing is worth knowing about in general: on the web,
one visitor's global is every visitor's global. Keep per-visitor state in
script locals or custom properties.

`deploy.sh` has been used against a real server (a 1 GB Ubuntu 24.04
droplet, with an `sslip.io` address for the certificate).

## What is drawn

| Control | In the browser | Event sent to its script |
|---|---|---|
| Push button | button, in its own colour if it has one; the default button is filled in the accent colour | `mouseDown`, then `mouseUp` |
| Checkbox, radio button | checkbox, radio | `mouseUp` (radio buttons in a group clear each other) |
| Option or pulldown menu | select, in its own colour; dividers, disabled items and ticks shown | `menuPick` (a pulldown keeps its title) |
| Editable field | input or textarea | `textChanged` when typing pauses, `returnInField` on Enter (in a many-line field only if its script handles it), `closeField` on leaving |
| Locked field | styled text: bold, italic, colours, sizes, fonts, tab stops | `mouseDown`, `mouseUp`; `linkClicked` for a link in it |
| List field | list with a highlighted line | `selectionChanged`, then `mouseUp` |
| Data grid, table style | table: visible columns, widths, row colours | `selectionChanged`, with the selected and previous indexes |
| Data grid, form style | the row controls the data grid lays out itself; its scrollbar and the mouse wheel scroll it | whatever the row controls handle |
| Scrollbar, scale | slider | `scrollbarDrag` |
| Progress scrollbar | progress bar | none |
| Rectangle, round rectangle, oval | box with its corners, and its label if it shows one | none unless filled |
| Line, polygon, curve, regular polygon | drawn from its points | none unless filled |
| Image, filled shape | image, shape | a click where it was made (`mouseMove`, `mouseDown`, `mouseUp`); a drag when the mouse is let go |
| Group | clips its contents | none |
| Icon widget (SVG path) | the same path, drawn as SVG in its colour | `mouseDown`, `mouseUp` |
| Segmented control widget | a row of buttons, the chosen ones highlighted | `hiliteChanged` |
| Switch widget | a switch of the widget's own shape: a track 1.75 times as long as it is high, centred in the control | `hiliteChanged` |
| Header bar widget | title and action icons, in the look of the visitor's device (see below) | `mouseUp`, with `the mouseAction of me` giving the action |
| Navigation bar widget | a row of icons and labels | `hiliteChanged` |
| Tree view widget | rows that fold and unfold, sorted as the widget sorts them | `hiliteChanged`, `actionDoubleClick`, `actionInspect` |
| Line graph widget | the same graph, drawn as SVG | `mouseDown`, `mouseUp` |
| Clock widget | a clock that keeps time in the browser | `mouseDown`, `mouseUp` |
| Spinner widget | a spinner that turns in the browser | `mouseDown`, `mouseUp` |
| Colour swatch widget | the swatch in its colour | `mouseDown`, `mouseUp` |
| Browser widget | a frame showing the same address | none |
| Any other widget | a picture of it, drawn by the widget itself (see below) | whatever the widget sends when clicked |

Only colours the stack's author set are sent. Colours that come from the
server's own system theme (dark mode, for one) are left out.

**Controls built by script.** A control made of shapes and fields whose
script works out what was clicked from where the mouse is (the Date Picker
and Splitter that come with HyperXTalk are two) is drawn shape by shape and
clicked by the engine at the place the browser was clicked, so its script
runs as on the desktop. A drag is passed on when the mouse is let go, as one
`mouseDown`, `mouseMove`, `mouseUp`: until then the shape follows the mouse
in the browser. Dragging needs an engine that can drag with no window and
answers `the mouseLoc` with the place (later than 0.9.15); on an older one
clicks still work, for a script that takes the place from `mouseMove`.
Hovering is not passed on.

**Script libraries.** The script libraries that come as extensions (a
folder with a manifest and a script-only stack) are loaded when the stack
names one, as a control with the library as its behaviour does, or calls
one of its commands. The server's engine has the ones the IDE comes with;
the deploy window also sends the ones the stack uses, so a newer library or
one of your own reaches a server that lacks it. Where both have one, the
copy sent with the app is used.

Editing a cell in a table-style data grid is not supported; curves are
drawn with straight segments. Menu accelerators, mnemonics and tags (`/K`,
`&`, `|tag`) are not interpreted.

**Widgets.** A widget only works once its extension module is loaded, which
the IDE does for you and a bare engine does not. The deploy tools load the
modules a stack uses, with the modules those depend on, from the ones shipped
with the engine and from an `extensions/` folder in the app folder (one
folder per extension, each with its `module.lcm` and `manifest.xml`). When
running a stack file directly, name the folders in `HXTWEB_EXTENSIONS`.

A widget with no web version is shown as a picture of itself, so any
widget appears on the web with nothing done by its author. How good that
picture is depends on the engine:

- An engine with `export snapshot ... as SVG`, `click at` with no window
  and `the redrawCount` of a widget (the `feat/vector-snapshot` engine
  branch; in no release yet) gives a vector picture, sharp at any size.
  A click is passed on with its place, and the server clicks the widget
  there, so the widget's own code decides what the click means and sends
  its own messages, as on the desktop. The picture is fetched again
  whenever the widget redraws itself.
- Any other engine gives a PNG, refreshed when the widget's properties
  change. It is display only: a click reaches the script as `mouseDown`
  and `mouseUp`, but not the widget's own handling of where it was
  clicked.

hxtWeb finds out which it has by trying, so the same files run on both.

Either way only clicks are passed on: not hovering, dragging, scrolling
or typing inside the widget. A picture that changes by itself (a clock)
is only looked at again when something else happens or the page's regular
check comes round, so it can lag by some seconds. Widgets that draw with
the graphics card cannot be shown. A widget that should feel at home in
the browser can bring its own web version instead (below).

Limits of the widgets drawn in the browser:

- Tree view: read-only. A visitor can choose, fold and unfold rows, but
  not add or delete them. Only the first 2000 rows are sent.
- Clock: with no time zone set it shows the visitor's time, not the
  server's.
- Colour swatch: a click reaches the script as `mouseUp`; the widget's own
  colour dialog does not open. Use `answer color` and set its `swatchColor`.
- Browser widget: only its `URL` is shown, not `htmlText`, and only `http`
  and `https` addresses. A site that forbids being framed shows empty.
  The page is loaded by the visitor's browser, not by the server, and the
  widget's messages and `do ... in widget` do not work.
- Tile widget: still a picture; its colours cannot be read from script.

**A web version for a widget of your own.** This is optional: without
it the widget is the picture described above. A widget whose folder holds
a `web.js` beside `module.lcm` is drawn by that script instead: hxtWeb
sends it to the browser and lets it draw the widget. The deploy tools copy the whole folder, so nothing else
needs doing. `examples/rating/` is a complete widget to copy from.

Near its top, in comments, `web.js` says what the server has to know:

    // hxtweb properties: rating, starCount, starColor
    // hxtweb sets: rating
    // hxtweb messages: ratingChanged

- `properties`: what the drawing needs. They are read after every event
  and sent when they change. Any property of the control can be named,
  `foregroundColor` included.
- `sets`: the properties a visitor's click may change.
- `messages`: the messages it may send to the widget's script. `mouseUp`
  needs no mention.

A browser can do nothing to the widget beyond these two lists. The rest of
the file registers the drawing:

    hxtWeb.widget('com.example.widget.thing', {
      draw: function (w) { ... }
    });

`draw` is called when the widget first appears and whenever a property,
the size or `enabled` changes. It is given:

| | |
|---|---|
| `w.el` | the widget's own element, already placed and sized; put anything in it. It is not emptied between calls |
| `w.props` | the properties, by name, as text. An array arrives as an object, or as a list if its keys are 1 to n |
| `w.width`, `w.height` | the size in pixels |
| `w.enabled` | whether the control is enabled |
| `w.set(name, value)` | records a property the visitor changed; it is set on the server with the next message |
| `w.send(message, ...)` | sends a message to the widget's script, with up to four parameters |
| `w.redraw()` | calls `draw` again, after changing `w.props` to show a click at once |

`hxtWeb.colour(value)` turns an engine colour (`r,g,b`, `r,g,b,a` or a
name) into a CSS one. A click on the widget sends `mouseUp` unless the
definition has `click: false`.

Setting a property from the browser does not make the widget post its own
message, since nothing was really clicked on the server: `web.js` sends
it, as the example does. The script runs in the visitor's page with the
same freedom as `hxtweb.js`, so use one only from a widget you trust, as
with the widget itself.

A header bar's script asks `the mouseAction of me` which action was
clicked. Nothing is really clicked on the server, so scripts are read as
`the hxtMouseAction of me`, which hxtWeb sets from the browser's click.
Like the dialog translation, this happens in memory only.

`go to card` works: the page is rebuilt with the new card.

A data grid needs the data grid library in memory. A standalone built by the
IDE carries it; when running a stack file directly, name the library in
`HXTWEB_LIBS`.

## Limits and protections

hxtWeb is meant to sit behind a front end that provides HTTPS (the deploy
tools set up Caddy for this). Within that, it protects itself as follows:

- **A session is made only when a browser's script connects.** Fetching the
  page alone, as crawlers and link previews do, costs nothing.
- **A limit on visitors at once** (`max_sessions`, default 200). Beyond it
  people get a "busy" page.
- **A limit on events**: 40 a second from one visitor; more are refused.
  This is per visitor, not for the app as a whole, and is far above what a
  person produces (typing is sent when it pauses, not key by key).
- **A limit on request size**: 1 MB by default (`max_request_mb`). What a
  browser sends is the text typed or pasted into fields since its last
  event, so this is in effect the largest paste the app accepts.

When an event is refused for either reason, the visitor sees a message
saying so, since the page and the server would otherwise disagree silently.
- **Stalled connections are dropped** after 20 seconds of silence.
- **Browser rules**: a page may only load its own script and images, and
  cannot be embedded in another site's page.
- **Session names** are random and cannot be guessed; a retired or unknown
  one is refused.
- **Only known events reach scripts**, and only for controls on the card
  the browser is showing.

There is no login or user accounts: anyone who can reach an app can use it.
An app that needs that has to do it in its own stack for now.

## What a small server holds

Measured on a 1 GB, one-processor droplet (about $6 a month) over the
internet, with two real apps:

- **Memory.** Docker and the front end take about 120 MB; an idle app under
  20 MB; each connected visitor roughly 0.6 MB for a stack of 135 controls
  (most of them inside its two data grids). A hundred idle visitors left
  about 400 MB free.
- **Idle visitors cost almost no processor time**: 100 connected and doing
  nothing used about 3%.
- **Active visitors are limited by the single processor**, because each app
  handles one event at a time. An app whose event took about 50 ms of work
  answered 20 visitors (9 events a second) in 74 ms and 50 visitors (18 a
  second) in about 300 ms; at 100 it fell behind, with waits of 6 seconds.
  A heavier app, about 110 ms an event, was comfortable at 20 visitors and
  overloaded at 50.

These figures predate a change that halved the work done per event (the
card is now compared once, after the handler, where it used to be compared
before as well). On a Mac that took one app from 65 to about 150 events a
second and the heavier one from 13 to about 45; the droplet has not been
measured again.

So a server this size suits tens of people using an app at once, and
hundreds merely connected. Apps do not slow each other's event handling
beyond sharing the one processor.

## What an event costs

After a handler has run, hxtWeb reads the card's controls, compares them
with what the browser last saw and sends the differences. Measured on a
Mac (Apple silicon, release engine, headless, each figure the mean of 50
runs), with real stacks set up as they are on a server:

| Stack | Controls sent | Reading them | Comparing | JSON for one changed field |
|---|---|---|---|---|
| Regex builder (2 data grids) | 29 | 1.9 ms | about 0.3 ms | 0.008 ms |
| Theme demo (1 data grid, 3 widgets) | 22 | 1.2 ms | about 0.2 ms | 0.006 ms |
| TinyColor demo (no grids) | 70 | 3.0 ms | 0.5 ms | 0.006 ms |

The comparing figures for the first two are scaled from runs with more
controls (about 0.009 ms a control); the others were measured directly. A
server's processor is slower, so expect larger numbers there in the same
proportions.

What they say:

- **Reading the controls is nearly all of hxtWeb's own work.** Comparing
  is about a tenth of it, and writing the JSON too small to matter.
- **For these apps the handler costs more than hxtWeb does.** The regex
  builder manages about 45 events a second on the same Mac, some 22 ms an
  event, of which hxtWeb's part is about 2 ms. Making handlers quicker is
  what raises the number of people an app can serve.
- **A data grid is cheap as a table.** With the data grid library loaded,
  a table-style grid is read as one control. Without it the regex
  builder's grids are 106 separate controls and reading takes 5.6 ms.
- **A control is read by its id.** `control id 5 of stack "x"` is found in
  about a quarter of the time of the long id ('button id 5 of group id 7 of
  card id 1002 of stack "x"'), and that is paid for every property. Reading
  this way took the three stacks above from 2.5, 1.6 and 5.0 ms to the
  figures shown, with identical results.
- **hxtWeb's own JSON writer was kept.** The same messages through the
  PhotonJSON library took 0.06 ms for one changed field (7 times longer)
  and 9.0 ms against 6.8 ms for a whole card of 33 KB.

## When a session starts

A visitor's copy of the stack is made when their browser connects. It is
opened invisibly and sent `preOpenStack`,
`openStack`, `preOpenCard` and `openCard`, as if it had just been opened on
the desktop, so start-up code (`start using` a library, filling in fields) runs once per
visitor. Nothing is sent when a session ends: `closeStack` handlers written
for the desktop often `quit`, which would stop the server.

Libraries the stack relies on must be loaded on the server too. The IDE
loads these for you on the desktop; here, name them in `HXTWEB_LIBS`: library
stacks (the data grid library), script libraries (also put in use) and
compiled extension modules (`module.lcm`).

## A header bar in the visitor's look

A header bar's look is "native" unless a script sets it, and the widget
takes native from the computer it runs on: iOS on a Mac (a centred title,
the left action's label beside its icon), Android elsewhere (the title on
the left, no label). A server is Linux, so every visitor would get the
Android look. The browser decides instead: the iOS look on a Mac, iPhone or
iPad, the Android look on anything else. A look a script chose with
`set the theme of widget ...` is kept for everyone.

## Dates as the visitor writes them

The server's own date format and first weekday are those of the server, not
of the person looking. So the browser also says how the visitor's device
writes a date, which day its weeks start on and what it calls the months
and weekdays, and the library keeps them on the visitor's copy of the stack before `preOpenStack`:

- `the webDateOrder of this stack`: `dmy`, `mdy` or `ymd`;
- `the webFirstWeekday of this stack`: 1 (Sunday) to 7 (Saturday).

- `the webDateNames of this stack`: the names of the months and weekdays in
  the visitor's language, as four lines (months, short months, weekdays
  from Sunday, short weekdays) with the names in each separated by tabs.

All three are empty on the desktop, and for a browser too old to say. The
Date Picker library reads them itself. Its own words ("Today") are not
translated.

## Size and resizing

A stack appears at its own size, centred in the browser window. If its
`resizable` property is true it can be resized, and is then sent
`resizeStack` with the new and old sizes, as on the desktop, so its own
resize handler rearranges the controls. The stack's minimum and maximum
sizes are respected. `HXTWEB_RESIZE` (or `hxtWebSetResize`) chooses how:

- `grip` (the default): the stack has a corner to drag, like a window;
- `window`: the stack follows the size of the browser window;
- `none`: the stack stays at its own size.

Resizing is live: sizes are sent while the corner is dragged, and the
contents follow. One size is on its way at a time (at most 25 a second),
and the next is always the newest, so a slow server or a stack with a
heavy `resizeStack` handler gives fewer steps, never a backlog.

Stacks laid out with the IDE's geometry manager need its libraries loaded
(`revcommonlibrary` and `revgeometrylibrary`, through `HXTWEB_LIBS`) for
resizing to move anything. Without them `revUpdateGeometry` does nothing.

## How changes reach the browser

A session's controls are compared with what its browser last saw, and the
differences sent, only when something has happened in that session:

- a browser event, straight after its handler has run;
- a message sent `in time` to one of the session's objects, once it has run;
- a call to `hxtWebChanged`.

As a safety net, quiet sessions are also re-checked in turn, within a fixed
allowance of 5 ms in every 100 ms (`HXTWEB_BACKGROUND`; 0 turns it off). So
idle users cost about 5% of a processor core in total, however many there
are: measured with a 135-control stack, 20 and 100 idle users both used
about 5%, where comparing every session five times a second used 59% for 20.

## One code base for desktop and web

**Dialogs need no changes.** The built-in `answer` and `ask` cannot reach a
browser (on a headless engine they return at once without asking). So when a
stack is served, hxtWeb translates these statements in its scripts, in
memory only; the stack file is never touched:

| In the stack | Becomes | In the browser |
|---|---|---|
| `answer "Sure?" with "No" or "Yes"` | `webAnswer` | a dialog with those buttons |
| `ask "Name?" with "Stam"` | `webAsk` | a dialog with a text box |
| `answer color` | `webAnswerColor` | a colour picker |

They report back as the built-ins do: the choice or text in `it`, and
`the result` set to `Cancel` when `ask` or `answer color` is cancelled. The
handler waits for the reply, as on the desktop. So this runs unchanged in
both places:

    ask "Your name?" with "Stam"
    if the result is "Cancel" then exit mouseUp
    put it into field "name"

What the translation does not carry over: the dialog type (`information`,
`question`...), `titled`, and `as sheet`. File, folder, printer and the other
system dialogs are left alone, as they have no web form. A dialog statement
assembled at run time with `do` is not seen. `hxtWebSetTranslateDialogs
false` before `hxtWebStart` turns translation off.

`webAnswer`, `webAsk` and `webAnswerColor` can also be called directly;
outside a web session they show the ordinary desktop dialog:

    webAnswer "Delete this record?", "Cancel,Delete"
    if it is "Delete" then ...

**Anything else that differs.** Every session's stack has a custom property,
`isWebApp`, set to true, so a script can branch without needing this library
on the desktop:

    if the isWebApp of this stack is true then
       -- web only
    else
       launch url tLink
    end if

With the library loaded, the function `isWebApp()` gives the same answer.

## Known limits

- File dialogs (`answer file`, `answer folder`, `ask file`) have no web
  equivalent.
- Changes made from a socket or other callback, or by one session's script
  to another session's stack, are not noticed at once; they wait for the
  background check, which can take seconds with many sessions. Call
  `hxtWebChanged` after such a change to send it immediately.
- A session is deleted 30 seconds after its browser has gone.
- Hovering is not passed on: a script hears nothing as the mouse moves
  over a control, only clicks and drags.
- A widget drawn by the engine as a picture is drawn in light unless it has
  an `hxtAppearance` property (see "Light and dark").
- The server engine (`server-community`) accepts connections but never
  delivers the socket messages, so a `-ui` standalone engine is required.

## To do

- A proper colour picker. `answer color` currently shows the browser's own
  colour control inside a dialog, which needs a second click to open and
  looks different in every browser.
- Running the deploy window on Windows, and confirming it.
- A ready-made server image, so a server downloads it and need not build
  it (a few minutes saved on the first deploy).

## Licence

hxtWeb is free software under the GNU General Public License, version 3,
the same licence as HyperXTalk. The full text is in [LICENSE](LICENSE). It
comes with no warranty.

The licence covers hxtWeb itself. A stack you serve with hxtWeb is a
separate work: hxtWeb loads it as it is, and the licence makes no claim on
it.
