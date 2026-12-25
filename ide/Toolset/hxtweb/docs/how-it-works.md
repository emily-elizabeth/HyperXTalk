# How hxtWeb works

A plain-language tour of the pieces: what each one is, where it runs and
what it does. The README has the reference detail (settings, what is drawn,
measured limits).

## The pieces

![The developer's IDE copies an app folder to the Linux server over SSH; the
app container, started from the server image, holds the engine, the hxtWeb
library and the stack; the visitor's browser reaches it over HTTPS through
Caddy](how-it-fits-together.png)

Only two connections cross the internet: the deploy, over SSH, and the
visitor's page, over HTTPS. The IDE never talks to Caddy; the script it runs
on the server writes Caddy's settings.

| Piece | What it is | Where it runs |
|---|---|---|
| Your stack | The app, unmodified | Loaded by the engine |
| The engine | The ordinary HyperXTalk Linux standalone engine, started with `-ui` so it opens no windows (see "Which engine") | On the server |
| `hxtweb.hyperxtalkscript` | An xTalk library: the web server and the go-between | Inside the engine |
| `hxtweb.js` | A fixed script that draws the page and reports what the visitor does | In the visitor's browser |
| Docker | Packaging and isolation for the engine | On the server |
| Caddy | The web front door: HTTPS and routing | On the server |

No "Linux app" is built from your stack. The engine is the same for every
app; it just loads your stack file.

One click travels like this, and the changes come back the same way:

browser (`hxtweb.js`) → Caddy → that app's container → engine → hxtWeb
library → your stack

## What generates the HTML

The visitor's browser does, using `hxtweb.js`. Neither the server nor your
stack writes HTML.

1. The browser asks for the page. The library answers with a nearly empty
   page that loads `hxtweb.js`.
2. The library makes an invisible copy of your stack for that visitor and
   sends it the messages it would get on the desktop.
3. The library walks the card's controls and sends a description of them:
   kind, position, size, text, colours. That description is data, not HTML.
4. `hxtweb.js` turns each control into a page element.
5. When the visitor clicks or types, `hxtweb.js` posts the event. The
   library sends the matching message (`mouseUp`, `textChanged`...) to the
   visitor's copy of the stack, so your handlers run in the real engine. A
   click or drag on a shape, picture or widget is replayed by the engine
   itself at the same place (`click at`, `drag from ... to`), for scripts
   that work out what was hit from where the mouse is.
6. The library compares the controls with what it last sent and pushes only
   the differences. `hxtweb.js` updates those elements.

Your scripts never know they are on the web. They change controls as usual;
the library notices and the browser redraws.

## Docker: images and containers

Docker plays no part in generating pages. It packages the engine and keeps
apps apart.

**An image** is like a `.dmg`: a sealed, read-only bundle of files that
gives identical contents on any machine. It differs in three ways:

- It holds a whole small system, not one app: a minimal Ubuntu, the engine,
  the X11 libraries and fonts the engine needs even headless, the data grid
  and database libraries, the widgets and script libraries that come with
  the IDE, and the two hxtWeb files. So the server needs nothing installed
  except Docker.
- It is built from a recipe, `deploy/image/Dockerfile`. Docker runs the
  steps once and keeps the result. That is the "Building the server image"
  line on a first deploy: minutes the first time, seconds afterwards.
- It says what to run: the engine, headless, with hxtWeb's serve script.

**A container** is a running program started from an image, fenced off from
the rest of the server. The closest Mac comparison is a sandboxed app
launched from a read-only disk image:

- It sees the image's files as its whole disk, and none of the server's
  other files.
- It cannot see or disturb processes in other containers, and only the
  ports that are opened can be reached.
- Anything it writes inside itself is lost when the container is removed.
  What an app saves goes to a separate volume, which is the piece most like
  an external disk.

It is not a virtual machine: a container shares the server's Linux kernel
and starts in about a second.

**What runs on a server.** Two kinds of container:

- One per app, each a running copy of the same engine image. The app's
  folder (its stack, libraries and extensions) is attached from outside,
  read-only. One engine in that container serves every visitor of the app;
  there is not a container for each visitor.
- One for Caddy, from Caddy's own image.

Six apps means seven containers sharing one engine image, so the engine and
Ubuntu are stored once. Stop, Start and Restart in the deploy window are
Docker stopping and starting an app's container; Restart always gives a
fresh engine from the unchanged image. Docker also brings an app back after
a crash or a server reboot.

Only Caddy uses the server's ports 80 and 443. The app containers listen on
an internal port (8765) that only Caddy can reach.

Without Docker, `run-linux.sh` runs the engine directly on a Linux machine.
You then install the libraries, manage the processes and set up HTTPS
yourself.

### Which engine

The image is built around the HyperXTalk release named in the Dockerfile.
A different Linux x86-64 engine is used instead when its AppImage is on the
server as `~/hxtweb/engine.AppImage`; the next deploy rebuilds the image
around it.

That matters for three things, which need an engine later than 0.9.15:

- widgets drawn as SVG and clicked by their own code (`export snapshot ...
  as SVG`, `click at` with no window, `the redrawCount`);
- dragging a script-built control such as the Splitter (`drag` with no
  window, and `the mouseLoc` answering with the place of the scripted
  mouse);
- clicking a script-built control that asks for `the mouseLoc`.

On an older engine the rest works. Such a widget is a PNG, and a click on
it is passed on as plain `mouseDown` and `mouseUp`. A click on a shape is
passed on the same way, after a `mouseMove` to the place. A drag is ignored
and the shape goes back where it was. For the mouse, hxtWeb tests the engine once, when it first needs to
know, and does not guess from the version number.

### What is sent with an app

The app's folder on the server holds the stack, an `app.conf` with its
settings, a `libs` folder of library stacks and an `extensions` folder of
widgets and script libraries (one folder each, as the IDE keeps them). The
deploy window fills these from what the stack uses, and sends everything
it lists unless you click a line to leave it out:

- libraries you have loaded whose handlers the stack calls;
- widgets of your own that the stack contains;
- script libraries the stack names or calls, such as the Date Picker.

The image has its own copy of everything that comes with the IDE. When an
extension is in both places, the one sent with the app is used, so a newer
copy on your computer is the one that runs.

## Caddy, and why not nginx

Caddy owns ports 80 and 443, obtains the HTTPS certificates and passes each
web address to the right app's container. It also serves the "not running"
page when an app's container does not answer.

It was chosen over nginx because deployment should need no setup:

- **Certificates.** Naming a web address in Caddy's configuration is enough:
  it requests a Let's Encrypt certificate and renews it. nginx needs
  certbot or a companion container, a renewal job and a first-run step.
- **Configuration size.** Each app is a few lines in the generated
  Caddyfile. nginx needs proxy headers, certificate paths and a redirect
  spelled out per app.
- **Streaming.** Changes are pushed to the browser over a long-lived
  connection. Caddy passes them through with one setting. nginx buffers
  proxied responses by default; getting that wrong shows up as a laggy app.

nginx would offer familiarity and a little more throughput. Neither matters
much here: nobody edits the configuration by hand, and the engine, not the
front end, limits how many visitors an app handles.

### A server that already runs nginx or Apache

hxtWeb brings its own web server. The first deploy starts a Caddy container
that takes the server's ports 80 and 443, obtains the certificates and
serves every hxtWeb app. It cannot share those ports, so a web server that
is already there has to be turned off first. Running hxtWeb behind an
existing nginx or Apache is not supported yet.

Turning it off takes down any site it serves, so move those first, or give
hxtWeb a server of its own (the smallest VPS is enough).

1. See what holds the ports. The last column names the program: `nginx`,
   `apache2` (Debian, Ubuntu) or `httpd` (Fedora, RHEL, Rocky, Alma).

   ```
   sudo ss -ltnp | grep -E ':(80|443)\s'
   ```

2. Stop it and keep it from starting at boot. Use the one that matches:

   ```
   sudo systemctl disable --now nginx
   sudo systemctl disable --now apache2
   sudo systemctl disable --now httpd
   ```

   This survives a reboot. The package and its settings stay on the disk,
   and `sudo systemctl enable --now nginx` brings it back. A package
   upgrade on Debian or Ubuntu can turn the service on again;
   `sudo systemctl mask nginx` prevents that until it is unmasked.

3. Run the first command again. It should print nothing. Then deploy.

Two things to watch for:

- **Certbot.** If certificates were set up with certbot, its renewal timer
  keeps trying and failing. `sudo systemctl disable --now certbot.timer`
  stops it. Caddy obtains its own certificates.
- **A web server inside Docker.** If the first command shows
  `docker-proxy`, another container holds the ports. `docker ps` shows
  which, and `docker stop <name>` stops it.

These are the usual commands for those systems. They have not been run as
part of testing hxtWeb, which has only been deployed to servers with no
other web server.

If the old web server is left running (from reading the server script; not
tried), the deploy copies the app and builds the image, then fails when
Caddy starts, with Docker reporting that the port is already in use. The
web server that was there is not touched and keeps working.

Why the two cannot simply be combined:

- **Moving Caddy does not help.** The server script can put Caddy on other
  ports (`HXTWEB_HTTP_PORT` and `HXTWEB_HTTPS_PORT`, set when running it
  from a terminal; the deploy window has no setting for them). Caddy then
  cannot obtain certificates, because Let's Encrypt checks a name on ports
  80 and 443, and it still answers plain HTTP with a redirect to HTTPS. So
  the other web server cannot pass requests on to it.
- **The other web server cannot reach the apps directly.** The app
  containers open no port on the server. Only Caddy, inside Docker's own
  network, can reach them.

A "behind my own web server" setting, which would leave Caddy out and open
each app on a local port, is the proper answer. It is not built.

## What a server needs

Any Linux machine where you can install Docker and log in over SSH: a VPS,
a cloud instance, a spare PC. Nothing else is installed on it: the engine,
its libraries and Ubuntu itself are inside the image.

On the server:

- **Linux, of any distribution that runs Docker.** Ubuntu, Debian, Fedora,
  Arch and the rest should all do, because the server only runs Docker and
  the Ubuntu the engine needs is inside the image. Only Ubuntu, and Docker
  Desktop on a Mac for local tests, have been tried.
- **Docker with the Compose plugin.** "Check server" in the deploy window
  offers to install both, using Docker's own script from `get.docker.com`.
- **SSH access with a key**, as root or as a user allowed to run Docker. A
  password login will not do: the deploy cannot type one. Shared web
  hosting of the PHP-and-FTP kind will not do either.
- **An x86-64 processor, ideally.** The Linux engine is built for x86-64
  only. On ARM it runs under emulation if that is set up, but slower.
- **Ports 80 and 443 free, and open in any firewall**, for Caddy. An
  nginx or Apache already on the server has to be turned off: see
  "A server that already runs nginx or Apache".
- **A web address pointing at it**, one per app. Certificates need a name:
  your own domain, or a free `sslip.io` name for testing (see "No domain?
  Use sslip.io"). A bare IP address gets no certificate.
- **Internet access from the server on the first deploy**, to fetch Ubuntu,
  the engine and Caddy while the image is built.
- **Enough memory and disk.** See "What limits the number of visitors". The
  image is stored once, however many apps there are.

On the computer you deploy from:

- **The HyperXTalk IDE**, with `ssh` and `tar`. macOS and Linux have both.
  Windows 10 and later have them once OpenSSH Client is turned on; the
  Windows side has not been tested.
- **An SSH key the server accepts.** One with a passphrase has to be
  unlocked first with `ssh-add`. See "Setting up an SSH key" if you have
  none.

Managed container platforms that run a container without giving you a
server could run the image, but the deploy window and script assume SSH and
Docker Compose on a machine you control. That route has not been tried.

The server has to be Linux, whatever the computer you deploy from.

### Setting up an SSH key

An SSH key is a pair of files: a private one that stays on your computer
and a public one, ending in `.pub`, that goes on the server. The server
lets in whoever holds the private half of a public key it has been given.
The tool that makes them is `ssh-keygen`, part of OpenSSH, which macOS,
Linux and Windows all have. Do this on the computer you deploy from, in a
terminal (PowerShell on Windows).

**1. Make a key**, once:

```
ssh-keygen -t ed25519
```

It asks where to save the key, showing a name in brackets. Press Return to
accept it: that is `id_ed25519` in the `.ssh` folder of your home folder,
the name `ssh` looks for by itself. If it says the file already exists,
you have a key already: answer no and use that one, because overwriting it
locks you out of every server that trusts it. It then asks twice for a
passphrase. That is optional (Return twice for none); it protects the key
if the computer is stolen.

The "fingerprint" and the box of characters it prints at the end are for
information. Nothing is done with them.

**2. Give the server the public key.** How depends on whether the server
accepts a password.

*A server that still accepts a password.* One command copies the key
over, asking for the server password once:

- macOS and Linux:

  ```
  ssh-copy-id root@203.0.113.5
  ```

- Windows, which has no `ssh-copy-id`:

  ```
  type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh root@203.0.113.5 "mkdir -p ~/.ssh && cat >> ~/.ssh/authorized_keys"
  ```

*A server that accepts keys only.* Many hosts set a new server up this
way when you give them a key as you create it, and a login then fails
with `Permission denied (publickey)`. A new computer cannot add its own
key to such a server; it has to be added from somewhere that can already
get in.

- Show the public key and copy the single line it prints, which starts
  with `ssh-ed25519`. On macOS and Linux:

  ```
  cat ~/.ssh/id_ed25519.pub
  ```

  On Windows:

  ```
  type $env:USERPROFILE\.ssh\id_ed25519.pub
  ```

- On a computer that can already log in, or in the web console most hosts
  offer for a server, add that line to the server's list. Paste it
  between the single quotes:

  ```
  ssh root@203.0.113.5 "echo 'PASTE THE LINE HERE' >> ~/.ssh/authorized_keys"
  ```

  In the host's web console you are on the server already, so leave out
  the `ssh root@203.0.113.5` and the double quotes.

**3. Check.**

```
ssh root@203.0.113.5
```

The first time, `ssh` shows the server's own fingerprint and asks whether
to continue. Answer `yes`; it remembers the server and does not ask again.
You should then be logged in without being asked for the server password.
Type `exit` to leave.

The server is now ready to be added in the deploy window's Servers tab.

#### A key with its own name

To keep a separate key for hxtWeb, name it with `-f` and point the other
steps at it with `-i`:

```
ssh-keygen -t ed25519 -f ~/.ssh/hxtweb
ssh-copy-id -i ~/.ssh/hxtweb.pub root@203.0.113.5
ssh -i ~/.ssh/hxtweb root@203.0.113.5
```

On Windows write `$env:USERPROFILE\.ssh\hxtweb` in place of
`~/.ssh/hxtweb`. If you type the name at `ssh-keygen`'s question instead
of using `-f`, give the whole path: a bare name saves the key in whatever
folder the terminal is in.

In the deploy window, choose the private file (`hxtweb`, not
`hxtweb.pub`) with "Key file..." on the Servers tab.

#### A key with a passphrase

The deploy cannot type a passphrase, so unlock the key once in a
terminal:

- macOS: `ssh-add --apple-use-keychain ~/.ssh/hxtweb`, which the keychain
  keeps across restarts.
- Linux: `ssh-add ~/.ssh/hxtweb`, until you log out.
- Windows: `ssh-add $env:USERPROFILE\.ssh\hxtweb`. This needs the
  "OpenSSH Authentication Agent" service, which is off until you start it
  in Services.

These are the standard OpenSSH steps. The macOS ones are the ones used
while building hxtWeb; the Windows commands have not been run from start
to finish.

### No domain? Use sslip.io

Every app needs a name, because a bare IP address cannot get an HTTPS
certificate. Buying a domain and setting up its DNS is a lot to ask before
a first test. [sslip.io](https://sslip.io) removes that step: it is a free
public DNS service that turns any name containing an IP address into that
address. There is nothing to register and nothing to set up.

- `myapp.203-0-113-5.sslip.io` resolves to `203.0.113.5`. Put the
  server's own IP address in the name, with dashes or with dots:
  `myapp.203.0.113.5.sslip.io` works as well. Dashes are the safer habit,
  because a form that checks the name may refuse the dotted one.
- Give such a name as the web address and deploy. Caddy obtains a real
  certificate for it, so the app is on HTTPS within a minute.
- Any word in front works, so one server holds as many test apps as you
  like: `orders.203-0-113-5.sslip.io`, `demo.203-0-113-5.sslip.io`.

A new VPS and its IP address are therefore enough to try hxtWeb end to end.

For a real app use your own domain. An sslip.io name depends on a service
run by someone else, it shows the server's IP address, and it changes if
the server's address does.

## The browser script, `hxtweb.js`

About 1,600 lines of plain JavaScript, the same file for every app, with no
application logic in it.

**Starting a session.** On loading, it opens one long-lived connection to
the server (an event stream), saying whether the device is in light or
dark. The server creates the visitor's copy of the stack at that moment and
sends back a session name. If the connection
drops, the script retries a few times asking for the same session, which
the server keeps for a short while.

**Messages from the server.** Small JSON messages on that stream:

- `hello`: the session's name.
- `init`: the whole card, with the stack's size and colour and every
  control. Sent on first load and when the card changes.
- `set`: only what changed, as control ids with the properties that differ.
- `stage`: the stack's size or background changed.
- `dialog`: the stack asked the visitor a question.

**Drawing.** Each control becomes a matching page element:

- buttons, checkboxes, radio buttons and menus: the browser's own;
- editable fields: an input or text area;
- locked fields: styled text, rebuilt tag by tag;
- lists and table-style data grids: rows in an HTML table;
- graphics: a rectangle, rounded rectangle or oval is a box, with its
  label, corner radius and blend level; lines, polygons and curves are SVG
  shapes;
- icon widgets: SVG shapes;
- header bars, navigation bars and segmented controls: rows of buttons;
- line graphs, clocks, spinners and colour swatches: SVG, drawn from the
  widget's properties as the widget draws itself on the desktop;
- tree views: rows that fold and unfold;
- browser widgets: a frame showing the same address;
- a widget with a `web.js` in its folder: whatever that script draws (the
  README's "A web version for a widget of your own" has the details);
- any other widget: a picture of it made on the server. Where the engine
  can, the picture is SVG (`export snapshot ... as SVG` records what the
  widget draws instead of rendering it), a click is replayed on the
  server with `click at` so the widget's own code handles it, and
  `the redrawCount` of the widget tells the server when to offer a new
  picture. Otherwise it is a PNG, redrawn when a property changes;
- groups: a box that holds and clips its children.

A control that a script builds out of shapes and fields, such as the Date
Picker's calendar, needs nothing of its own: its shapes are drawn one by
one like any others.

Every control sits at the exact pixel position it has in the stack, so the
page looks like the card and does not reflow like an ordinary web page.

**Reporting.** Clicks, typing, selections and key presses are posted to the
server as the control's id and a message name. Two details keep the page
and the server in agreement:

- Events go one at a time, in order.
- Text typed since the last event rides along with the next one, so a
  handler reading a field sees what the visitor sees.

A click on a shape, picture or field also carries where in the control it
landed. A shape or picture can be dragged: it follows the mouse in the
browser (a tall one sideways, a wide one up and down), and when it is let
go the start and end points are sent as one drag. The server replays the
drag, the stack's script lays things out, and the page shows the result.
If the server does nothing with it, the shape returns to where it was.
Hovering is not reported.

**Light and dark.** Colours the stack leaves to the system (the card, plain
fields and lists, text, and the default colours of the widgets drawn here)
are the browser's to choose, and follow the visitor's device unless the app
has chosen one appearance for everyone. The
script tells the server when the device switches. Colours a script sets are
the server's business: see "Light and dark" below.

If the server refuses an event, a short notice appears across the top of
the page.

**Also:** dialogs (shows the question, returns the answer to the waiting
handler), resizing (asks the server for a size; the real stack is resized
and sent `resizeStack`) and the mouse wheel over scrolling groups.

**Safety.** Nothing from the server is inserted into the page as raw HTML.
Text goes in as text, and styled text is rebuilt from a fixed list of
allowed tags. HTML or script that one visitor types and your stack shows to
others appears as typed and does not run.

## The library, `hxtweb.hyperxtalkscript`

About 2,300 lines of xTalk, loaded with `start using`. Seven parts:

1. **The web server.** The engine has none built in, so the library reads
   HTTP requests from a socket and routes them: the page, `hxtweb.js`, the
   event stream, posted events and images.
2. **Sessions.** One per visitor. When a browser opens the stream, the
   library clones the stack invisibly, notes the visitor's light or dark
   in it, sends the clone the opening messages a headless engine would not
   send by itself, asks data grids to draw, and sends the whole card. A session whose browser has gone is kept for 30
   seconds, then its clone is deleted. No closing messages are sent, since
   `closeStack` handlers written for the desktop often quit. Database
   connections the session opened are closed, unless held in a global.
3. **Snapshots and differences.** A snapshot records what the browser needs
   to draw every control on the card. After each event a new one is taken
   and compared with the last; only the differences are sent.
4. **Browser events.** For a posted event the library finds the session and
   control, writes typed text into the real fields, sends the message to
   the control, takes one snapshot and sends the differences. Handlers run
   as on the desktop, with `the target` and `me` the real control. Clicks
   and drags on shapes are replayed with `click at` and `drag`, so the
   engine works out the target and sends the mouse messages itself.
5. **Changes nobody clicked for.** Timers, `send ... in`, socket callbacks.
   A loop ten times a second re-checks sessions in which something is known
   to have happened, and a small time budget re-checks the rest in turn.
   `hxtWebChanged` lets a script flag a change the library cannot foresee.
6. **Dialogs.** `answer` and `ask` are rewritten, in memory only, into
   versions that put the question in the right visitor's browser and wait
   for the reply.
7. **Limits and settings.** Visitors at once, events a second, request
   size; resizing mode, appearance, idle time, data grids as tables;
   loading widgets, script libraries and the database, XML and zip
   externals.

The library has no HTTPS and no logins. HTTPS comes from Caddy; a login is
up to the stack.

## Light and dark

A server has no desktop, so `the systemAppearance` is always `light` there,
and one engine draws for every visitor of an app. The visitor's own mode
therefore travels another way:

1. The browser says `light` or `dark` when it connects, and again when the
   device switches (many do by time of day).
2. The library keeps that in `the webAppearance` of the visitor's copy of
   the stack, set before `preOpenStack`. Being on the copy, it cannot leak
   from one visitor to another.
3. `systemAppearanceChanged` is sent to the card when the stack opens and
   each time the value changes, which is the message a stack already
   handles to redraw for a new appearance on the desktop.

A script that sets its own colours reads `the webAppearance of this stack`
and, where that is empty (on the desktop), `the systemAppearance`. The Date
Picker library does this itself. A script that reads only
`the systemAppearance` stays light on the web.

An app can instead be light or dark for everyone: "Appearance" in the
deploy window, or `appearance = dark` in `app.conf`. The page's own colours
and `the webAppearance` then use that, whatever the visitor's device says.

A widget made in the IDE stores its light default colours as if they had
been chosen. The widgets treat a colour that is still that default as not
chosen, and so does `hxtweb.js`, or every bar and tree view made in the IDE
would stay light.

Two things stay as they are: colours you set yourself, in both modes, and
widgets the engine draws as pictures. Before drawing one for a visitor the
library sets its `hxtAppearance` to that visitor's light or dark. A widget
that has that property (the icon picker does, and a widget of your own can)
draws for it; one that has not is drawn in light.

## Other things taken from the visitor

Light and dark are one case of a general point: whatever a stack would ask
the computer on the desktop, on the web the server would answer for itself,
and for every visitor alike. Where that matters the browser answers
instead, when it connects:

- **How dates are written.** The order of day, month and year and the day
  a week starts on go into `the webDateOrder` and `the webFirstWeekday` of
  the visitor's copy of the stack, and the names of the months and
  weekdays in the visitor's language into `the webDateNames`. The Date
  Picker reads them.
- **A header bar's look.** "Native" means iOS on Apple devices and Android
  elsewhere, decided in the browser from the visitor's device, unless a
  script chose a look.

## What limits the number of visitors

1. **The cap.** New visitors beyond a set number (200 by default) get a
   "busy" page. It is a safety setting, changed with "max visitors".
2. **Memory.** Every visitor has a copy of the stack in memory. On a 1 GB
   server: Docker and Caddy about 120 MB, an idle app under 20 MB, each
   visitor roughly 0.6 MB for a stack of 135 controls.
3. **One event at a time.** The engine runs scripts on a single thread, so
   an app works through visitors' events in a queue. This is the real
   ceiling. It depends on how many visitors are active at once and how long
   each event takes, not on how many are connected. Idle visitors are
   nearly free.

The README's "What a small server holds" has the measured figures.

What follows:

- A slow handler slows everyone for as long as it runs.
- More memory holds more sessions, but more processors do not speed up one
  app. They do let several different apps run at full speed side by side,
  since each has its own engine.
- Running several copies of one app to share the load is not built. It
  would need each visitor pinned to one copy, and globals or files shared
  between visitors would no longer be shared across copies.

## Where an event's time goes

Measured on a Mac; the README's "What an event costs" has the table.

- hxtWeb's own work after a handler is about 1 to 4 ms for the stacks
  tried. Nearly all of it is reading the controls' properties. Comparing
  them is about a tenth, and writing the JSON is too small to matter.
- For those apps the handler takes longer than hxtWeb does. One app spends
  about 22 ms an event, of which hxtWeb's part is about 2 ms.
- A table-style data grid is read as one control, so it is cheap.
- hxtWeb writes its own JSON. A general JSON library (PhotonJSON was
  tried) is also xTalk and was slower, 7 times on the usual small message.

## Would a cut-down engine help?

Not much. It would trim image size, start-up time, some of an idle app's
memory and the X11 dependency. It would not change the time per event (the
handler, plus reading and comparing the card's controls, all in xTalk; with
`-ui` nothing is drawn already), the memory per visitor (the stack copy) or
the single thread.

Adding to the engine would help a little. The engine knows when a property
is set. If it could report which controls changed since last asked, the
library would read only those. But that reading is a few milliseconds an
event at most, and less than the handlers of the apps measured, so the
gain would be small for apps like them. It has not been tried.

The larger gains are in how stacks are written: fast handlers, heavy work
kept out of event handlers, and fewer controls on a card.
