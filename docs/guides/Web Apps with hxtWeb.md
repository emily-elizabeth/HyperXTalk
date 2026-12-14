---
group: deployment
---
# Web Apps with hxtWeb

## Introduction

hxtWeb serves an ordinary stack to web browsers. The stack is not converted
or compiled: the file you work on in the IDE is copied to a Linux server,
where a HyperXTalk engine runs it. Every visitor gets a private copy of the
stack. Their clicks and typing arrive as the usual messages (`mouseUp`,
`closeField`, `menuPick`), and whatever your handlers change on the card is
sent back and drawn in the browser as web controls. All your scripts run on
the server; nothing of them reaches the browser.

To put a stack on the web you need a Linux server you can log in to, and a
web address for the app. The IDE does the rest from the Web pane of the
Standalone Application Settings. This guide covers what the server needs,
how to deploy, what is drawn in the browser, and the limits.

## How It Fits Together

![The developer's IDE copies an app folder to the Linux server over SSH; the
app container, started from the server image, holds the engine, the hxtWeb
library and the stack; the visitor's browser reaches it over HTTPS through
Caddy](images/hxtweb-how-it-fits-together.png)

Only two connections cross the internet: the deploy, over SSH, and the
visitor's page, over HTTPS. The IDE never talks to Caddy; the script it runs
on the server writes Caddy's settings.

| Piece | What it is | Where it runs |
|---|---|---|
| Your stack | The app, unmodified | Loaded by the engine |
| The engine | The ordinary HyperXTalk Linux standalone engine, started with `-ui` so it opens no windows (see "Which Engine the Server Runs") | On the server |
| `hxtweb.hyperxtalkscript` | An xTalk library: the web server and the go-between | Inside the engine |
| `hxtweb.js` | A fixed script that draws the page and reports what the visitor does | In the visitor's browser |
| Docker | Packaging and isolation for the engine | On the server |
| Caddy | The web front door: HTTPS and routing | On the server |

No "Linux app" is built from your stack. The engine is the same for every
app; it just loads your stack file.

One click travels like this, and the changes come back the same way:

browser (`hxtweb.js`) → Caddy → that app's container → engine → hxtWeb
library → your stack

## What a Server Needs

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
- **Enough memory and disk.** A server with 1 GB of memory and one processor
  suited tens of people using an app at once when measured. The image
  is stored once, however many apps there are.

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

## Deploying from the IDE

### The Web pane

Open the stack, choose **File > Standalone Application Settings...** and
click the **Web** tab. Nothing is built into a standalone here: the pane
sends the stack as it is.

- **Web address** is the name visitors will type, such as
  `myapp.example.com` or, for a test, `myapp.203-0-113-5.sslip.io`.
- **Server** is where to send it. The menu lists the servers you have
  added; **Servers...** opens the list to add one.
- **Resizing**, **Appearance**, **Visitors at once** and **Largest request
  (MB)** set how the app behaves. They are kept in the stack itself, in its
  `cHxtWeb` custom properties, so they travel with it. The web address and
  server are kept on your computer.
- **Sent with it** lists the libraries and widgets of your own that the
  stack uses. Everything highlighted is sent; click a line to leave it out.
  The data grid library, the geometry manager and the widgets that come
  with the IDE are on the server already.
- **Deploy** saves the stack, copies it to the server over SSH and starts
  it, showing progress as it goes. The first deploy to a new server takes a
  few minutes, because the server builds its image; later ones take
  seconds.
- **Save as Folder...** writes the web app as a folder and sends nothing.
- **Dashboard...** shows what is running on a server.
- **?** opens this guide.

### The hxtWeb Deploy window

**Servers...** and **Dashboard...** open the hxtWeb Deploy window, which
can also deploy by itself. It has three tabs, and a **?** button at the top
right that opens this guide.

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
key yet, "Setting up an SSH key" above goes through making one.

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

## What Is Drawn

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
| Header bar widget | title and action icons, in the look of the visitor's device | `mouseUp`, with `the mouseAction of me` giving the action |
| Navigation bar widget | a row of icons and labels | `hiliteChanged` |
| Tree view widget | rows that fold and unfold, sorted as the widget sorts them | `hiliteChanged`, `actionDoubleClick`, `actionInspect` |
| Line graph widget | the same graph, drawn as SVG | `mouseDown`, `mouseUp` |
| Clock widget | a clock that keeps time in the browser | `mouseDown`, `mouseUp` |
| Spinner widget | a spinner that turns in the browser | `mouseDown`, `mouseUp` |
| Colour swatch widget | the swatch in its colour | `mouseDown`, `mouseUp` |
| Browser widget | a frame showing the same address | none |
| Any other widget | a picture of it, drawn by the widget itself | whatever the widget sends when clicked |

Only colours the stack's author set are sent. Colours that come from the
server's own system theme (dark mode, for one) are left out.

A widget with no web version of its own is still shown and can be clicked.
How well depends on the engine on the server: see "Which Engine the Server
Runs".

## One Code Base for Desktop and Web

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

## Which Engine the Server Runs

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

## Limits

### Protections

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

### Known limits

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
  an `hxtAppearance` property.
- The server engine (`server-community`) accepts connections but never
  delivers the socket messages, so a `-ui` standalone engine is required.

## Reading More

hxtWeb's own README and its longer description of how it works (the
browser script, the library, memory and speed figures, deploying from a
terminal) come with the IDE, in the `Toolset/hxtweb` folder, and are at
<https://github.com/stam66/hxtWeb>.
