// hxtWeb browser client. The same file for every app: it draws the controls
// the server describes, reports clicks and edits, and applies the changes
// the server pushes back. No application logic lives here.
(function () {
  'use strict';

  var SVG = 'http://www.w3.org/2000/svg';
  var session = null;   // named by the server when the stream opens
  var stage = document.getElementById('hxt-stage');
  var controls = {};   // id -> { kind, style, el, input, text, ... }
  var dirty = {};      // parameters waiting to go with the next event
  var queue = Promise.resolve();

  var style = document.createElement('style');
  style.textContent =
    // The stack sits in the middle of the browser window. Auto margins do
    // the centring, so a stack bigger than the window can still be scrolled
    // to its top-left corner.
    // Colours the stack leaves to the system follow the visitor's device,
    // light or dark, as they would follow the desktop's, unless the app
    // has chosen one (see appearance below).
    ':root{color-scheme:light;--hxt-page:#f3f3f3;--hxt-card:#ececec;--hxt-edge:#c8c8c8;--hxt-line:#b4b4b4;' +
      '--hxt-text:#1c1c1e;--hxt-field:#fff;--hxt-head:#ececec;--hxt-link:#06c;' +
      // what a widget drawn here uses where its stack gave it no colour
      '--hxt-ink:#000;--hxt-accent:#0a60ff;--hxt-dim:#8a8a8e;--hxt-bar:rgb(244,244,244);--hxt-bar-ink:#000;--hxt-seg:#fff;--hxt-seg-edge:#9a9a9a;' +
      '--hxt-seg-line:#c4c4c4;--hxt-seg-on:#2f6fdf;--hxt-sw:rgb(244,244,244);--hxt-sw-edge:rgb(109,109,109);--hxt-sw-on:rgb(10,95,244);--hxt-tree:rgb(244,244,244);--hxt-tree-ink:rgb(50,50,50);' +
      '--hxt-tree-edge:rgb(109,109,109);--hxt-tree-on:rgb(10,95,244);--hxt-swatch:#fff;--hxt-swatch-edge:rgba(0,0,0,.196);' +
      '--hxt-chequer:rgb(220,220,220)}' +
    ':root[data-hxt-look=dark]{color-scheme:dark;--hxt-page:#1b1b1d;--hxt-card:#2a2a2c;--hxt-edge:#48484c;--hxt-line:#5a5a5e;' +
      '--hxt-text:#f2f2f7;--hxt-field:#1e1e20;--hxt-head:#3a3a3c;--hxt-link:#4da3ff;' +
      '--hxt-ink:#f2f2f7;--hxt-accent:#4da3ff;--hxt-dim:#bebebe;--hxt-bar:rgb(44,44,46);--hxt-bar-ink:rgb(230,230,230);--hxt-seg:#3a3a3c;--hxt-seg-edge:#636366;' +
      '--hxt-seg-line:#55555a;--hxt-seg-on:#2f6fdf;--hxt-sw:rgb(58,58,60);--hxt-sw-edge:rgb(140,140,142);--hxt-sw-on:rgb(10,95,244);--hxt-tree:#1e1e20;--hxt-tree-ink:#e5e5ea;' +
      '--hxt-tree-edge:#6e6e73;--hxt-tree-on:rgb(10,95,244);--hxt-swatch:#2c2c2e;--hxt-swatch-edge:rgba(255,255,255,.25);' +
      '--hxt-chequer:#5a5a5e}' +
    'html,body{height:100%}' +
    'body{margin:0;padding:24px;box-sizing:border-box;display:flex;flex-direction:column;' +
      'background:var(--hxt-page);color:var(--hxt-text);font:13px -apple-system,"Segoe UI",system-ui,sans-serif}' +
    'body>p{margin:0 auto 12px}' +
    '#hxt-stage{margin:auto;flex:none;position:relative;background:var(--hxt-card);border:1px solid var(--hxt-edge);border-radius:6px;overflow:hidden}' +
    '#hxt-stage .hxt-c{position:absolute;box-sizing:border-box;margin:0;font-family:inherit;font-size:13px}' +
    '#hxt-stage .hxt-group{overflow:hidden;pointer-events:none}' +
    '#hxt-stage .hxt-group>.hxt-c{pointer-events:auto}' +
    '#hxt-stage .hxt-group>.hxt-graphic,#hxt-stage .hxt-group>.hxt-group{pointer-events:none}' +
    '#hxt-stage .hxt-label{padding:4px 6px;white-space:pre-wrap;overflow:hidden}' +
    '#hxt-stage .hxt-label a{color:var(--hxt-link);text-decoration:underline;cursor:pointer}' +
    '#hxt-stage .hxt-check{display:flex;align-items:center;gap:6px}' +
    '#hxt-stage .hxt-check input{margin:0 0 0 2px}' +
    '#hxt-stage .hxt-graphic{pointer-events:none}' +
    '#hxt-stage img.hxt-graphic{pointer-events:auto}' +
    '#hxt-stage svg.hxt-graphic{overflow:visible}' +
    '#hxt-stage div.hxt-graphic{display:flex;align-items:center;justify-content:center;white-space:pre;cursor:default;user-select:none}' +
    '#hxt-stage .hxt-flat{background:none;border:none}' +
    // the default button, the one Return presses, in the accent colour
    '#hxt-stage button.hxt-default{background:var(--hxt-seg-on);color:#fff;border:1px solid transparent;border-radius:6px}' +
    '#hxt-stage svg.hxt-icon{overflow:visible;cursor:default}' +
    '#hxt-stage img.hxt-picture{cursor:default}' +
    '#hxt-stage svg.hxt-drawn{overflow:hidden;cursor:default}' +
    '#hxt-stage iframe.hxt-frame{border:0;background:#fff}' +
    '#hxt-stage .hxt-plugin{overflow:hidden}' +
    '#hxt-stage .hxt-tree{overflow-x:hidden;overflow-y:auto;box-sizing:border-box;cursor:default;user-select:none}' +
    '#hxt-stage .hxt-row{display:flex;white-space:nowrap;position:relative}' +
    '#hxt-stage .hxt-row.hxt-alt::before{content:"";position:absolute;inset:0;background:currentColor;opacity:.1;pointer-events:none}' +
    '#hxt-stage .hxt-tree.hxt-hover .hxt-row:hover::after{content:"";position:absolute;inset:0;background:var(--hxt-hilite);opacity:.1;pointer-events:none}' +
    '#hxt-stage .hxt-row.hxt-on{background:var(--hxt-hilite);color:#fff}' +
    '#hxt-stage .hxt-row span{overflow:hidden;text-overflow:ellipsis;box-sizing:border-box}' +
    '#hxt-stage .hxt-key{flex:0 0 auto;max-width:100%;padding-right:12px}' +
    '#hxt-stage .hxt-value{flex:1 1 0;min-width:0}' +
    '#hxt-stage .hxt-row i{display:inline-block;width:16px;height:100%;vertical-align:top;position:relative}' +
    '#hxt-stage .hxt-row i.hxt-open::before,#hxt-stage .hxt-row i.hxt-closed::before{content:"";position:absolute;' +
      'left:2px;top:50%;border:5px solid transparent}' +
    '#hxt-stage .hxt-row i.hxt-closed::before{border-left-color:currentColor;border-right-width:0;margin-top:-5px}' +
    '#hxt-stage .hxt-row i.hxt-open::before{border-top-color:currentColor;border-bottom-width:0;margin-top:-3px;left:0}' +
    '#hxt-stage .hxt-row b{flex:0 0 auto;padding:0 8px;font-weight:normal;cursor:pointer}' +
    '#hxt-stage .hxt-seg{display:flex;overflow:hidden;border:1px solid var(--hxt-seg-edge);background:var(--hxt-seg)}' +
    '#hxt-stage .hxt-seg button{flex:1;min-width:0;border:0;border-left:1px solid var(--hxt-seg-line);background:none;' +
      'font:inherit;color:inherit;padding:0 6px;cursor:pointer;display:flex;align-items:center;justify-content:center}' +
    '#hxt-stage .hxt-seg button:first-child{border-left:0}' +
    '#hxt-stage .hxt-seg button svg{height:60%;max-width:80%}' +
    '#hxt-stage .hxt-seg .hxt-on{background:var(--hxt-seg-on);color:#fff}' +
    '#hxt-stage .hxt-bar{display:flex;align-items:center;border:0 solid var(--hxt-edge);border-bottom-width:1px;overflow:hidden}' +
    '#hxt-stage .hxt-bar>div{display:flex;align-items:center;flex:1;min-width:0}' +
    '#hxt-stage .hxt-bar>div:last-child{justify-content:flex-end}' +
    '#hxt-stage .hxt-bar .hxt-title{flex:2;justify-content:center;font-size:15px;font-weight:600;white-space:nowrap}' +
    '#hxt-stage .hxt-bar.hxt-android .hxt-title{justify-content:flex-start;font-weight:500}' +
    '#hxt-stage .hxt-bar button{border:0;background:none;font:inherit;font-size:14px;color:var(--hxt-accent);cursor:pointer;' +
      'display:flex;align-items:center;gap:5px;padding:0 12px;height:100%}' +
    '#hxt-stage .hxt-bar button svg{height:20px;width:20px;overflow:visible}' +
    '#hxt-stage .hxt-nav{border-bottom-width:0;border-top-width:1px}' +
    '#hxt-stage .hxt-nav button{flex:1;flex-direction:column;justify-content:center;gap:2px;font-size:10px;color:var(--hxt-dim);padding:0 4px}' +
    '#hxt-stage .hxt-nav button svg{height:22px;width:22px}' +
    '#hxt-stage .hxt-nav .hxt-on{color:var(--hxt-accent)}' +
    '#hxt-stage .hxt-switch{display:block}' +
    '#hxt-stage .hxt-switch input{position:absolute;opacity:0;width:100%;height:100%;margin:0;cursor:pointer}' +
    // drawn as the widget draws itself: a track 1.75 times as long as it is
    // high, centred in the control with a margin, and a round knob as high
    // as the track; the track takes the highlight colour when on
    '#hxt-stage .hxt-switch span{position:absolute;left:var(--hxt-sw-x,0);top:var(--hxt-sw-y,0);width:var(--hxt-sw-w,100%);' +
      'height:var(--hxt-sw-h,100%);box-sizing:border-box;border-radius:999px;background:var(--hxt-sw);' +
      'border:1px solid var(--hxt-sw-edge);transition:background .15s}' +
    '#hxt-stage .hxt-switch span::after{content:"";position:absolute;top:-1px;bottom:-1px;left:-1px;aspect-ratio:1;' +
      'box-sizing:border-box;border-radius:50%;background:var(--hxt-sw);border:1px solid var(--hxt-sw-edge);transition:transform .15s}' +
    '#hxt-stage .hxt-switch input:checked+span{background:var(--hxt-sw-on)}' +
    '#hxt-stage .hxt-switch input:checked+span::after{transform:translateX(calc(var(--hxt-travel,20px)))}' +
    '#hxt-stage textarea{resize:none}' +
    '#hxt-stage .hxt-list{overflow:auto;background:var(--hxt-field);border:1px solid var(--hxt-line);cursor:default;user-select:none}' +
    '#hxt-stage .hxt-list .hxt-row{padding:1px 6px;white-space:pre;min-height:1.2em}' +
    '#hxt-stage .hxt-list .hxt-on{background:var(--hxt-hilite,#2f6fdf) !important;color:#fff}' +
    '#hxt-stage .hxt-list table{border-collapse:collapse;width:100%}' +
    '#hxt-stage .hxt-list th{position:sticky;top:0;background:var(--hxt-head);text-align:left;font-weight:600;' +
      'padding:2px 6px;border-bottom:1px solid var(--hxt-line)}' +
    '#hxt-stage .hxt-list table{table-layout:fixed}' +
    '#hxt-stage .hxt-list td{padding:2px 6px;white-space:pre;overflow:hidden;text-overflow:ellipsis}' +
    '#hxt-notice{display:none;position:fixed;top:12px;left:50%;transform:translateX(-50%);z-index:10;' +
      'max-width:min(560px,90vw);padding:10px 16px;border-radius:8px;background:#3a2f1f;color:#fff;' +
      'font:13px -apple-system,"Segoe UI",system-ui,sans-serif;box-shadow:0 4px 18px rgba(0,0,0,.25)}' +
    'dialog.hxt-dialog{border:1px solid var(--hxt-line);border-radius:8px;padding:18px 20px;min-width:260px;max-width:440px;' +
      'font:13px -apple-system,"Segoe UI",system-ui,sans-serif}' +
    'dialog.hxt-dialog p{margin:0 0 14px;white-space:pre-wrap}' +
    'dialog.hxt-dialog input{width:100%;box-sizing:border-box;margin:0 0 14px;font:inherit}' +
    'dialog.hxt-dialog div{display:flex;justify-content:flex-end;gap:8px}';
  document.head.appendChild(style);

  // Engine colours are "r,g,b" or a name. Names the browser does not know
  // are dropped, leaving the default.
  function colour(value) {
    if (!value) return '';
    if (/^\d+,\d+,\d+$/.test(value)) return 'rgb(' + value + ')';
    return CSS.supports('color', value) ? value : '';
  }

  // A short message across the top of the page, for things the visitor needs
  // to know that the stack itself cannot tell them.
  var noticeTimer = null;
  function tell(text) {
    var bar = document.getElementById('hxt-notice');
    if (!bar) {
      bar = document.createElement('div');
      bar.id = 'hxt-notice';
      document.body.appendChild(bar);
    }
    bar.textContent = text;
    bar.style.display = 'block';
    clearTimeout(noticeTimer);
    noticeTimer = setTimeout(function () { bar.style.display = 'none'; }, 8000);
  }

  // Sends one event. If the server refuses it, the page and the server no
  // longer agree about what has happened, so the visitor is told.
  function post(body) {
    return fetch('/event', { method: 'POST', body: body }).then(function (response) {
      if (response.status === 413) {
        tell('That was too much text to send at once, so the app did not receive it. Try a smaller amount.');
      } else if (response.status === 429) {
        tell('Too many actions at once: some were not received. Please wait a moment and try again.');
      } else if (response.status === 410) {
        tell('This session has ended. Reload the page to start a new one.');
      }
      return response;
    });
  }

  // Events go one at a time, in order, each carrying the edits made since
  // the last one, so the server sees the field text the user sees.
  function send(id, message) {
    var body = new URLSearchParams();
    body.set('s', session);
    body.set('id', id);
    body.set('msg', message);
    Object.keys(dirty).forEach(function (key) { body.set(key, dirty[key]); });
    dirty = {};
    queue = queue.then(function () { return post(body); }).catch(function () {});
  }

  // Rebuilds a field's styled text from the engine's htmlText. Nothing from
  // the server is inserted as markup: only these tags are recreated, and
  // text goes in as text.
  function styled(html, id) {
    var source = new DOMParser().parseFromString(html, 'text/html');
    var out = document.createDocumentFragment();
    Array.prototype.forEach.call(source.body.childNodes, function (node) {
      if (node.nodeType === 1) copyNode(node, out, id);   // skip the newlines between paragraphs
    });
    return out;
  }

  function copyNode(node, to, id) {
    if (node.nodeType === 3) {
      to.appendChild(document.createTextNode(node.nodeValue));
      return;
    }
    if (node.nodeType !== 1) return;
    var tag = node.tagName.toLowerCase();
    var el;
    if (tag === 'p') {
      el = document.createElement('div');
      if (node.getAttribute('align')) el.style.textAlign = node.getAttribute('align');
      if (!node.childNodes.length) el.appendChild(document.createElement('br'));
    } else if (['b', 'i', 'u', 'sub', 'sup'].indexOf(tag) >= 0) {
      el = document.createElement(tag);
    } else if (tag === 'strike' || tag === 's') {
      el = document.createElement('s');
    } else if (tag === 'br') {
      to.appendChild(document.createElement('br'));
      return;
    } else if (tag === 'font') {
      el = document.createElement('span');
      el.style.color = colour(node.getAttribute('color'));
      el.style.backgroundColor = colour(node.getAttribute('bgcolor'));
      if (Number(node.getAttribute('size')) > 0) el.style.fontSize = Number(node.getAttribute('size')) + 'px';
      if (node.getAttribute('face')) el.style.fontFamily = JSON.stringify(node.getAttribute('face'));
    } else if (tag === 'a') {
      el = document.createElement('a');
      var target = node.getAttribute('href') || node.getAttribute('name') || node.textContent;
      el.addEventListener('click', function (event) {
        event.preventDefault();
        event.stopPropagation();
        dirty['k_' + id] = target;
        send(id, 'linkClicked');
      });
    } else {
      el = document.createElement('span');
    }
    Array.prototype.forEach.call(node.childNodes, function (child) { copyNode(child, el, id); });
    to.appendChild(el);
  }

  function build(c) {
    var kindStyle = (c.style || '').toLowerCase();
    var entry = { id: c.id, kind: c.kind, style: kindStyle, parent: c.parent || '' };
    var el;
    if (c.kind === 'group') {
      el = document.createElement('div');
      el.className = 'hxt-group';
    } else if (c.kind === 'datagrid') {
      el = document.createElement('div');
      el.className = 'hxt-list';
      entry.table = document.createElement('table');
      el.appendChild(entry.table);
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.svgpath') {
      el = document.createElementNS(SVG, 'svg');
      el.setAttribute('class', 'hxt-icon');
      entry.icon = true;
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.segmented') {
      el = document.createElement('div');
      el.className = 'hxt-seg';
      entry.own = true;
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.headerbar') {
      el = document.createElement('div');
      el.className = 'hxt-bar';
      entry.own = true;
      entry.bar = 'header';
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.navbar') {
      el = document.createElement('div');
      el.className = 'hxt-bar hxt-nav';
      entry.own = true;
      entry.bar = 'nav';
    } else if (c.kind === 'widget' && PLUGINS[kindStyle]) {
      // a widget that brings its own web version
      el = document.createElement('div');
      el.className = 'hxt-plugin';
      entry.plugin = PLUGINS[kindStyle];
      entry.own = entry.plugin.click === false;
      entry.raw = {};
      entry.json = [];
      entry.w = {
        el: el, id: c.id, kind: kindStyle, props: {}, width: 0, height: 0, enabled: true,
        // a property the visitor changed: it reaches the widget with the
        // next message sent
        set: function (name, value) {
          var key = 'w_' + c.id;
          var lines = (dirty[key] || '').split('\n').filter(function (line) {
            return line && line.split('\t')[0] !== name;
          });
          lines.push(name + '\t' + encodeURIComponent(String(value)));
          dirty[key] = lines.join('\n');
        },
        // draws it again, after changing w.props to show a click at once
        redraw: function () {
          try { entry.plugin.draw(entry.w); } catch (error) { if (window.console) console.error(kindStyle, error); }
        },
        send: function (message) {
          var given = Array.prototype.slice.call(arguments, 1);
          if (given.length) dirty['a_' + c.id] = given.map(function (value) { return encodeURIComponent(String(value)); }).join('\n');
          send(c.id, message);
        }
      };
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.browser') {
      // another site, in a frame of its own; it cannot reach this page
      el = document.createElement('iframe');
      el.className = 'hxt-frame';
      el.setAttribute('sandbox', 'allow-scripts allow-forms allow-popups allow-same-origin');
      el.setAttribute('referrerpolicy', 'no-referrer');
      entry.frame = true;
      entry.own = true;
    } else if (c.kind === 'widget' && DRAWN[kindStyle]) {
      entry.drawn = DRAWN[kindStyle];
      if (entry.drawn.rows) {
        el = document.createElement('div');
        el.className = 'hxt-tree';
        entry.own = true;
      } else {
        el = document.createElementNS(SVG, 'svg');
        el.setAttribute('class', 'hxt-drawn');
      }
    } else if (c.kind === 'widget' && kindStyle === 'com.livecode.widget.switchbutton') {
      el = document.createElement('label');
      el.className = 'hxt-switch';
      entry.input = document.createElement('input');
      entry.input.type = 'checkbox';
      el.appendChild(entry.input);
      el.appendChild(document.createElement('span'));
      entry.input.addEventListener('change', function () {
        dirty['w_' + c.id] = entry.input.checked;
        send(c.id, 'hiliteChanged');
      });
    } else if (c.kind === 'widget') {
      // any other widget: a picture of it, drawn by the server
      el = document.createElement('img');
      el.className = 'hxt-picture';
      el.alt = '';
      el.draggable = false;
      entry.picture = true;
      // where it was clicked goes too: the server clicks the widget there,
      // and the widget's own code decides what that means
      el.addEventListener('click', function (event) {
        event.stopPropagation();
        var box = el.getBoundingClientRect();
        var x = Math.round((event.clientX - box.left) * (entry.rect[2] - entry.rect[0]) / (box.width || 1));
        var y = Math.round((event.clientY - box.top) * (entry.rect[3] - entry.rect[1]) / (box.height || 1));
        dirty['c_' + c.id] = Math.max(0, x) + ',' + Math.max(0, y);
        send(c.id, 'mouseUp');
      });
    } else if (c.kind === 'scrollbar' && kindStyle === 'progress') {
      el = document.createElement('progress');
    } else if (c.kind === 'scrollbar') {
      el = document.createElement('input');
      el.type = 'range';
      entry.input = el;
      el.addEventListener('change', function () {
        dirty['v_' + c.id] = el.value;
        send(c.id, 'scrollbarDrag');
      });
    } else if (c.kind === 'button' && (kindStyle === 'checkbox' || kindStyle === 'radiobutton')) {
      el = document.createElement('label');
      el.className = 'hxt-check';
      entry.input = document.createElement('input');
      entry.input.type = kindStyle === 'checkbox' ? 'checkbox' : 'radio';
      entry.text = document.createElement('span');
      el.appendChild(entry.input);
      el.appendChild(entry.text);
      entry.input.addEventListener('change', function () {
        dirty['h_' + c.id] = entry.input.checked;
        send(c.id, 'mouseUp');
      });
    } else if (c.kind === 'button' && kindStyle === 'menu') {
      el = document.createElement('select');
      entry.input = el;
      el.addEventListener('change', function () {
        dirty['m_' + c.id] = el.value;
        send(c.id, 'menuPick');
        // a pulldown goes back to showing its title, as on the desktop
        if (entry.menumode !== 'option' && entry.menumode !== 'combobox') el.value = entry.label;
      });
    } else if (c.kind === 'button') {
      el = document.createElement('button');
      if (kindStyle === 'transparent') el.className = 'hxt-flat';
      if (c.default === 'true') el.classList.add('hxt-default');
      entry.input = el;
      entry.text = el;
      el.addEventListener('click', function () { send(c.id, 'mouseUp'); });
    } else if (c.kind === 'field' && c.list === 'true') {
      el = document.createElement('div');
      el.className = 'hxt-list';
      entry.list = true;
    } else if (c.kind === 'field' && c.locked !== 'true') {
      var rect = c.rect.split(',');
      el = document.createElement(rect[3] - rect[1] > 36 ? 'textarea' : 'input');
      entry.input = el;
      // textChanged goes once typing pauses, not on every keystroke
      el.addEventListener('input', function () {
        dirty['f_' + c.id] = el.value;
        clearTimeout(entry.typing);
        entry.typing = setTimeout(function () { send(c.id, 'textChanged'); }, 200);
      });
      el.addEventListener('change', function () { send(c.id, 'closeField'); });
      el.addEventListener('keydown', function (event) {
        if (event.key !== 'Enter' || event.shiftKey) return;
        // in a many-line field Return is the field's own business unless
        // its script handles returnInField
        if (el.tagName === 'TEXTAREA' && !entry.onreturn) return;
        event.preventDefault();
        clearTimeout(entry.typing);
        send(c.id, 'returnInField');
      });
    } else if (c.kind === 'field') {
      el = document.createElement('div');
      el.className = 'hxt-label';
    } else if (c.kind === 'graphic' && c.points !== undefined) {
      el = document.createElementNS(SVG, 'svg');
      el.setAttribute('class', 'hxt-graphic');
      entry.svg = true;
    } else if (c.kind === 'graphic' && ['rectangle', 'roundrect', 'oval', 'text'].indexOf(kindStyle) >= 0) {
      el = document.createElement('div');
      el.className = 'hxt-graphic';
    } else if (c.kind === 'image') {
      el = document.createElement('img');
      el.className = 'hxt-graphic';
      el.alt = '';
      el.src = '/img?s=' + encodeURIComponent(session) + '&id=' + c.id;
    } else {
      return null;   // control types this client does not draw
    }
    el.classList.add('hxt-c');
    entry.el = el;
    // On the desktop any control can be clicked, not just buttons: a locked
    // field, an image, a filled shape. Their scripts get the click too.
    if (!entry.input && !entry.own && !entry.picture && !entry.list && c.kind !== 'group' && c.kind !== 'datagrid') {
      el.addEventListener('click', function (event) {
        event.stopPropagation();
        if (entry.dragged) { entry.dragged = false; return; }
        // where it was clicked goes too: a control made of shapes by script
        // tells what was meant from that
        var at = within(entry, event);
        dirty['c_' + c.id] = at[0] + ',' + at[1];
        send(c.id, 'mouseUp');
      });
      if (c.kind === 'graphic' || c.kind === 'image') draggable(entry);
    }
    return entry;
  }

  // Controls inside a group are children of the group's element, so the
  // group clips them; their position is relative to the group's corner.
  // Where in a control the mouse is, in the stack's pixels.
  function within(entry, event) {
    var box = entry.el.getBoundingClientRect();
    var x = Math.round((event.clientX - box.left) * (entry.rect[2] - entry.rect[0]) / (box.width || 1));
    var y = Math.round((event.clientY - box.top) * (entry.rect[3] - entry.rect[1]) / (box.height || 1));
    return [Math.max(0, x), Math.max(0, y)];
  }

  // A shape or a picture can be dragged: a divider between two panes, say.
  // The stack's script is what moves things, and it hears of the drag when
  // the mouse is let go: until then the control just follows the mouse, a
  // tall one sideways and a wide one up and down.
  function draggable(entry) {
    var el = entry.el;
    var from = null;
    el.addEventListener('pointerdown', function (event) {
      if (event.button !== 0) return;
      var at = within(entry, event);
      from = { x: event.clientX, y: event.clientY, cx: entry.rect[0] + at[0], cy: entry.rect[1] + at[1], moved: false };
      try { el.setPointerCapture(event.pointerId); } catch (error) {}
    });
    el.addEventListener('pointermove', function (event) {
      if (!from) return;
      var dx = event.clientX - from.x;
      var dy = event.clientY - from.y;
      if (!from.moved && Math.abs(dx) < 4 && Math.abs(dy) < 4) return;
      from.moved = true;
      var wide = entry.rect[2] - entry.rect[0];
      var high = entry.rect[3] - entry.rect[1];
      if (high >= 3 * wide) dy = 0;
      if (wide >= 3 * high) dx = 0;
      el.style.transform = 'translate(' + dx + 'px,' + dy + 'px)';
    });
    function done(event) {
      if (!from) return;
      var was = from;
      from = null;
      if (!was.moved) return;
      entry.dragged = true;   // the click that follows is not one
      setTimeout(function () { entry.dragged = false; }, 0);
      if (event.type === 'pointerup') {
        dirty['d_' + entry.id] = was.cx + ',' + was.cy + ',' +
          Math.round(was.cx + event.clientX - was.x) + ',' + Math.round(was.cy + event.clientY - was.y);
        send(entry.id, 'drag');
      }
      // back to where the stack has it, once the stack has had its say
      queue = queue.then(function () { el.style.transform = ''; });
    }
    el.addEventListener('pointerup', done);
    el.addEventListener('pointercancel', done);
  }

  function place(id) {
    var entry = controls[id];
    var r = entry.rect;
    var origin = controls[entry.parent] ? controls[entry.parent].rect : [0, 0];
    entry.el.style.left = (r[0] - origin[0]) + 'px';
    entry.el.style.top = (r[1] - origin[1]) + 'px';
    entry.el.style.width = (r[2] - r[0]) + 'px';
    entry.el.style.height = (r[3] - r[1]) + 'px';
    entry.wide = (r[2] - r[0]) >= (r[3] - r[1]);
    if (entry.svg) {
      // the points are in card coordinates, so the drawing area is too
      entry.el.setAttribute('viewBox', r[0] + ' ' + r[1] + ' ' + (r[2] - r[0]) + ' ' + (r[3] - r[1]));
    }
    if (entry.kind === 'scrollbar' && entry.input) {
      entry.el.style.writingMode = entry.wide ? '' : 'vertical-lr';
    }
    if (entry.el.classList.contains('hxt-switch')) {
      // the track, as the widget works it out, and how far the knob slides:
      // the track's width less the knob's
      var halfW = (r[2] - r[0]) / 2 - 4;
      var halfH = (r[3] - r[1]) / 2 - 4;
      if (halfH * 1.75 < halfW) halfW = halfH * 1.75; else halfH = halfW / 1.75;
      halfW = Math.max(0, halfW);
      halfH = Math.max(0, halfH);
      entry.el.style.setProperty('--hxt-sw-x', ((r[2] - r[0]) / 2 - halfW) + 'px');
      entry.el.style.setProperty('--hxt-sw-y', ((r[3] - r[1]) / 2 - halfH) + 'px');
      entry.el.style.setProperty('--hxt-sw-w', halfW * 2 + 'px');
      entry.el.style.setProperty('--hxt-sw-h', halfH * 2 + 'px');
      entry.el.style.setProperty('--hxt-travel', Math.max(0, (halfW - halfH) * 2) + 'px');
    }
    if (entry.kind === 'group') {
      Object.keys(controls).forEach(function (other) {
        if (controls[other].parent === String(id)) place(other);
      });
    }
  }

  function rows(entry, lines) {
    var el = entry.el;
    el.textContent = '';
    lines.forEach(function (line, index) {
      var row = document.createElement('div');
      row.className = 'hxt-row';
      row.textContent = line;
      row.addEventListener('click', function () {
        mark(entry, String(index + 1));
        dirty['l_' + entry.id] = index + 1;
        send(entry.id, 'listClick');
      });
      el.appendChild(row);
    });
  }

  function grid(entry) {
    var table = entry.table;
    table.textContent = '';
    var widths = (entry.widths || '').split('\t');
    if (entry.header !== 'false') {
      var head = table.createTHead().insertRow();
      (entry.labels || '').split('\t').forEach(function (label, at) {
        var th = document.createElement('th');
        th.textContent = label;
        if (Number(widths[at]) > 0) th.style.width = widths[at] + 'px';
        head.appendChild(th);
      });
    }
    var body = table.createTBody();
    if (!entry.data) return;
    entry.data.split('\n').forEach(function (line, index) {
      var row = body.insertRow();
      row.className = 'hxt-row';
      if (Number(entry.rowheight) > 0) row.style.height = entry.rowheight + 'px';
      var shade = entry.alternate !== 'false' && index % 2 ? entry.altcolor : entry.rowcolor;
      row.style.background = colour(shade);
      line.split('\t').forEach(function (cell, at) {
        var td = row.insertCell();
        td.textContent = cell.replace(/\u2028/g, '\n');
        if (Number(widths[at]) > 0) {
          td.style.width = td.style.maxWidth = widths[at] + 'px';
        }
      });
      row.addEventListener('click', function () {
        mark(entry, String(index + 1));
        dirty['g_' + entry.id] = index + 1;
        send(entry.id, 'gridClick');
      });
    });
  }

  // Highlights the chosen rows of a list or grid ("2" or "2,5").
  function mark(entry, hilited) {
    var chosen = (hilited || '').split(',');
    var all = entry.el.querySelectorAll('.hxt-row');
    Array.prototype.forEach.call(all, function (row, index) {
      row.classList.toggle('hxt-on', chosen.indexOf(String(index + 1)) >= 0);
    });
    entry.hilited = hilited;
  }

  // An icon widget: its path, scaled to fill the control.
  function icon(entry) {
    var el = entry.el;
    el.textContent = '';
    if (!entry.path) return;
    var shape = document.createElementNS(SVG, 'path');
    shape.setAttribute('d', entry.path);
    shape.setAttribute('fill', colour(entry.color) || 'currentColor');
    shape.setAttribute('fill-rule', entry.fillrule === 'even odd' || entry.fillrule === 'even-odd' ? 'evenodd' : 'nonzero');
    el.appendChild(shape);
    // the path is in its own units; fit the drawing area to it
    var box = shape.getBBox();
    if (box.width > 0 && box.height > 0) {
      el.setAttribute('viewBox', box.x + ' ' + box.y + ' ' + box.width + ' ' + box.height);
    }
    el.setAttribute('preserveAspectRatio', entry.aspect === 'false' ? 'none' : 'xMidYMid meet');
    var turn = Number(entry.angle) ? 'rotate(' + Number(entry.angle) + 'deg)' : '';
    el.style.transform = (entry.flipped === 'true' ? 'scaleY(-1) ' : '') + turn;
  }

  // Widgets that are drawn here from their properties, as the widget's own
  // code draws them on the desktop: each has the properties it is drawn
  // from and a function that draws it. Those that move (a clock's hands)
  // are drawn again by a timer.
  function shape(tag, attributes, parent) {
    var el = document.createElementNS(SVG, tag);
    Object.keys(attributes).forEach(function (key) { el.setAttribute(key, attributes[key]); });
    parent.appendChild(el);
    return el;
  }

  // "r,g,b,a" with each from 0 to 255, as widgets give colours.
  function paint(value) {
    var parts = /^(\d+),(\d+),(\d+),(\d+)$/.exec(value || '');
    if (parts) return 'rgba(' + parts[1] + ',' + parts[2] + ',' + parts[3] + ',' + (parts[4] / 255).toFixed(3) + ')';
    return colour(value);
  }

  function area(entry) {
    var w = entry.rect[2] - entry.rect[0];
    var h = entry.rect[3] - entry.rect[1];
    entry.el.textContent = '';
    entry.el.setAttribute('viewBox', '0 0 ' + w + ' ' + h);
    return { w: w, h: h };
  }

  function swatch(entry) {
    var size = area(entry);
    var el = entry.el;
    var pad = Math.max(4, Math.min(10, Math.min(size.w, size.h) * 0.15));
    var inner = { x: pad, y: pad, width: Math.max(0, size.w - pad * 2), height: Math.max(0, size.h - pad * 2) };
    shape('rect', { x: 0.5, y: 0.5, width: Math.max(0, size.w - 1), height: Math.max(0, size.h - 1), rx: 5,
      fill: 'var(--hxt-swatch)', stroke: 'var(--hxt-swatch-edge)' }, el);
    if (!entry.color) {
      // no colour: a red stroke across the empty space
      shape('line', { x1: pad, y1: pad, x2: size.w - pad, y2: size.h - pad, stroke: '#f00', 'stroke-width': 2 }, el);
      return;
    }
    var alpha = /^\d+,\d+,\d+,(\d+)$/.exec(entry.color);
    if (alpha && Number(alpha[1]) < 255) {
      // a see-through colour shows a chequered ground behind it
      var count = Math.max(1, Math.round(inner.width / 8));
      var cell = inner.width / count;
      for (var row = 0; row * cell < inner.height; row++) {
        for (var col = row % 2; col < count; col += 2) {
          shape('rect', { x: pad + col * cell, y: pad + row * cell, width: cell,
            height: Math.min(cell, inner.height - row * cell), fill: 'var(--hxt-chequer)' }, el);
        }
      }
    }
    inner.fill = paint(entry.color);
    shape('rect', inner, el);
  }

  function spinner(entry, tick) {
    var size = area(entry);
    var count = Math.max(5, Number(entry.count) || 8);
    var radius = Math.min(size.w, size.h) / 2;
    var big = radius / count * 2;
    if (tick) entry.offset = ((entry.offset || 0) + 1) % count;
    for (var marker = 1; marker <= count; marker++) {
      var angle = ((entry.offset || 0) + marker) / count * 2 * Math.PI;
      var scale = 0.3 + 0.7 * marker / count;
      shape('circle', { cx: size.w / 2 + Math.sin(angle) * (radius - big), cy: size.h / 2 - Math.cos(angle) * (radius - big),
        r: entry.scale === 'false' ? big * 0.8 : big * scale, fill: colour(entry.color) || 'var(--hxt-ink)', opacity: scale }, entry.el);
    }
  }

  function clock(entry, tick) {
    var now = new Date();
    var seconds;
    if (entry.zone !== undefined && entry.zone !== '' && !isNaN(Number(entry.zone))) {
      // an offset from universal time, in seconds
      seconds = ((now.getUTCHours() * 3600 + now.getUTCMinutes() * 60 + now.getUTCSeconds() + Number(entry.zone)) % 86400 + 86400) % 86400;
    } else {
      seconds = now.getHours() * 3600 + now.getMinutes() * 60 + now.getSeconds();
    }
    if (tick && seconds === entry.shown) return;
    entry.shown = seconds;
    var hour = Math.floor(seconds / 3600);
    var minute = Math.floor(seconds % 3600 / 60);
    var second = seconds % 60;
    var colours = (entry.colors || '').split('\n');
    var night = (hour > 6 && hour < 20) ? 0 : 1;
    var size = area(entry);
    var el = entry.el;
    var radius = Math.min(size.w, size.h) / 2;
    var cx = size.w / 2;
    var cy = size.h / 2;
    var font = radius / 5;
    shape('circle', { cx: cx, cy: cy, r: radius, fill: paint(colours[8 + night]) || 'none' }, el);
    shape('circle', { cx: cx, cy: cy, r: radius * 0.06, fill: paint(colours[4 + night]) || 'var(--hxt-ink)' }, el);
    for (var number = 1; number <= 12; number++) {
      var angle = number % 12 * Math.PI / 6;
      var label = shape('text', { x: cx + Math.sin(angle) * (radius - font), y: cy - Math.cos(angle) * (radius - font),
        'text-anchor': 'middle', 'dominant-baseline': 'central', 'font-size': font,
        'font-family': 'Helvetica Neue, Helvetica, Arial, sans-serif', 'font-weight': 300,
        fill: paint(colours[night]) || 'var(--hxt-ink)' }, el);
      label.textContent = number;
    }
    function hand(length, turn, width, fill) {
      shape('line', { x1: cx, y1: cy, x2: cx, y2: cy - length, stroke: fill || 'var(--hxt-ink)', 'stroke-width': width,
        transform: 'rotate(' + turn + ' ' + cx + ' ' + cy + ')' }, el);
    }
    hand(radius * 0.7, 6 * minute, size.w / 2 * 0.03, paint(colours[4 + night]));
    hand(radius * 0.45, 30 * (hour + minute / 60), size.w / 2 * 0.03, paint(colours[2 + night]));
    hand(radius * 0.7, 6 * second, size.w / 2 * 0.015, paint(colours[6 + night]));
    shape('circle', { cx: cx, cy: cy, r: radius * 0.02, fill: paint(colours[6 + night]) || 'var(--hxt-ink)' }, el);
  }

  // Text is measured as the graph widget measures it, to leave the same
  // room for its labels.
  var ruler = document.createElement('canvas').getContext('2d');

  function graph(entry) {
    var size = area(entry);
    var el = entry.el;
    var fontSize = Number(entry.size) || 13;
    var family = getComputedStyle(stage).fontFamily || 'sans-serif';
    ruler.font = fontSize + 'px ' + family;
    var textHeight = fontSize * 1.25;
    function wide(text) { return ruler.measureText(String(text)).width; }
    function plain(number) { return String(Number(Number(number).toFixed(6))); }

    var ink = colour(entry.color) || 'var(--hxt-ink)';
    var labels = [];
    var series = [];
    (entry.data || '').split('\n').forEach(function (line, row) {
      var parts = line.split(',');
      labels.push(parts[0]);
      for (var k = 1; k < parts.length; k++) {
        if (!series[k - 1]) series[k - 1] = [];
        var value = parseFloat(parts[k]);
        series[k - 1][row] = isNaN(value) ? 0 : value;
      }
    });
    var steps = labels.length - 1;
    if (steps < 1) return;
    var yMin = null;
    var yMax = null;
    series.forEach(function (points) {
      for (var i = 0; i < labels.length; i++) {
        if (points[i] === undefined) continue;
        yMin = yMin === null ? points[i] : Math.min(yMin, points[i]);
        yMax = yMax === null ? points[i] : Math.max(yMax, points[i]);
      }
    });
    if (yMin === null) { yMin = 0; yMax = 0; }
    var numeric = labels.every(function (label) { return label.trim() !== '' && !isNaN(Number(label)); });
    var xMin = numeric ? Math.min.apply(null, labels.map(Number)) : null;
    var xMax = numeric ? Math.max.apply(null, labels.map(Number)) : null;
    var mark = (entry.hilited || '').split(',');
    if (mark.length === 2 && !isNaN(parseFloat(mark[1]))) {
      if (numeric && !isNaN(parseFloat(mark[0]))) {
        xMin = Math.min(xMin, parseFloat(mark[0]));
        xMax = Math.max(xMax, parseFloat(mark[0]));
      }
      yMin = Math.min(yMin, parseFloat(mark[1]));
      yMax = Math.max(yMax, parseFloat(mark[1]));
    } else {
      mark = null;
    }
    var span = (yMax - yMin) || 1;
    var increment = (yMax - yMin) / steps;

    // the room the labels need decides where the grid goes
    var pad = Math.max(size.h * 0.02, 5);
    var leftOver = wide(labels[0]) / 2;
    var rightOver = wide(labels[steps]) / 2;
    var yWidth = 0;
    for (var i = 0; i <= steps; i++) yWidth = Math.max(yWidth, wide(plain(yMin + increment * i)));
    var cell = (size.w - Math.max(leftOver, yWidth + pad) - 2 * pad) / steps;
    var rows = 1;
    for (i = 1; i <= steps; i++) {
      if (wide(labels[i]) / 2 + wide(labels[i - 1]) / 2 > cell) rows = 2;
    }
    var left = Math.max(yWidth, leftOver) + pad;
    var bottom = size.h - (Math.max(rows * (textHeight + pad), textHeight / 2) + pad);
    var top = pad + textHeight / 2;
    var right = size.w - pad - rightOver;
    var cellW = (right - left) / steps;
    var cellH = (bottom - top) / steps;
    var words = { 'font-size': fontSize, fill: ink, 'fill-opacity': 150 / 255, 'dominant-baseline': 'central' };

    function word(text, x, y, anchor) {
      var attributes = { x: x, y: y, 'text-anchor': anchor };
      Object.keys(words).forEach(function (key) { attributes[key] = words[key]; });
      shape('text', attributes, el).textContent = text;
    }
    for (i = 0; i <= steps; i++) {
      word(Math.round(yMin + increment * i), left - pad, bottom - i * cellH, 'end');
      word(labels[i], left + i * cellW, (size.h + size.h - (((i + 1) % rows) + 1) * (textHeight + pad)) / 2, 'middle');
    }

    var lines = '';
    for (i = 0; i <= steps; i++) {
      if (entry.xlines !== 'false') lines += 'M' + left + ' ' + (top + cellH * i) + 'H' + right;
      if (entry.ylines !== 'false') lines += 'M' + (left + cellW * i) + ' ' + top + 'V' + bottom;
    }
    if (lines) shape('path', { d: lines, stroke: ink, 'stroke-opacity': 50 / 255, 'stroke-width': 1, fill: 'none',
      'shape-rendering': 'crispEdges' }, el);

    var colours = (entry.colors || '').split('\n');
    var styles = entry.markers ? entry.markers.split('\n') : [];
    var icons = (entry.icons || '').split('\n');
    var builtIn = ['filled circle', 'filled square', 'filled diamond', 'circle', 'square', 'diamond'];
    var markerSize = (Number(entry.mscale) || 1) * 4;
    series.forEach(function (points, index) {
      var fill = paint(colours[index]) || ink;
      var line = '';
      var style = styles.length ? (styles[index] || builtIn[index % 6]) : '';
      for (var i = 0; i < labels.length; i++) {
        if (points[i] === undefined) continue;
        var x = left + i * cellW;
        var y = bottom - (bottom - top) * (points[i] - yMin) / span;
        line += (line ? 'L' : 'M') + x + ' ' + y;
        if (!style) continue;
        var look = style.indexOf('filled') >= 0 ? { fill: fill } : { fill: 'none', stroke: fill };
        if (style.indexOf('circle') >= 0) {
          look.cx = x; look.cy = y; look.r = markerSize;
          shape('circle', look, el);
        } else if (style.indexOf('square') >= 0 || style.indexOf('diamond') >= 0) {
          look.x = x - markerSize; look.y = y - markerSize; look.width = markerSize * 2; look.height = markerSize * 2;
          if (style.indexOf('diamond') >= 0) look.transform = 'rotate(45 ' + x + ' ' + y + ')';
          shape('rect', look, el);
        } else if (icons[index]) {
          // any other name is an icon, fitted to the marker's square
          var holder = shape('svg', { x: x - markerSize, y: y - markerSize, width: markerSize * 2, height: markerSize * 2 }, el);
          var drawing = shape('path', { d: icons[index], fill: fill }, holder);
          var box = drawing.getBBox();
          if (box.width > 0 && box.height > 0) holder.setAttribute('viewBox', box.x + ' ' + box.y + ' ' + box.width + ' ' + box.height);
        }
      }
      if (entry.lines !== 'false' && line) shape('path', { d: line, stroke: fill, 'stroke-width': 1, fill: 'none' }, el);
    });

    shape('path', { d: 'M' + (left + 0.5) + ' ' + top + 'V' + bottom + 'M' + left + ' ' + (bottom - 0.5) + 'H' + right,
      stroke: ink, 'stroke-opacity': 150 / 255, 'stroke-width': 1, fill: 'none', 'shape-rendering': 'crispEdges' }, el);

    if (mark) {
      var markX = null;
      if (numeric && !isNaN(parseFloat(mark[0])) && xMax > xMin) {
        markX = (right - left) * (parseFloat(mark[0]) - xMin) / (xMax - xMin);
      } else if (labels.indexOf(mark[0]) >= 0) {
        markX = labels.indexOf(mark[0]) * cellW;
      }
      if (markX !== null) {
        var px = left + markX;
        var py = bottom - (bottom - top) * (parseFloat(mark[1]) - yMin) / span;
        var shade = (!entry.hcolor || entry.hcolor === '0,0,0,255') ? ink : paint(entry.hcolor);
        shape('path', { d: 'M' + left + ' ' + py + 'H' + px + 'V' + bottom, stroke: shade, 'stroke-width': 1,
          'stroke-dasharray': '4 4', fill: 'none', 'shape-rendering': 'crispEdges' }, el);
        shape('circle', { cx: px, cy: py, r: 3, fill: shade }, el);
      }
    }
  }

  // A tree view: the rows the server says are showing, sorted as the widget
  // sorts them. A click on a row's arrow opens or closes it, a click
  // elsewhere on it chooses it, and a second click acts on it. The server
  // does each of those to the real widget and sends the rows back. (The
  // widget itself sends hiliteChanged when a row is chosen, so the browser
  // does not ask for it.)
  function tree(entry) {
    var el = entry.el;
    var keep = el.scrollTop;
    el.textContent = '';
    var fontSize = Number(entry.size) || 13;
    var rowHeight = Number(entry.rowheight) > 0 ? Number(entry.rowheight) + 8 : fontSize + 8;
    var delimiter = entry.delim || ',';
    var chosen = entry.hilited || '';
    if (chosen.slice(-delimiter.length) === delimiter) chosen = chosen.slice(0, -delimiter.length);
    // as for the bars: a colour that is still the widget's light default
    // is one nobody chose, and follows the appearance
    function own(value, standard) { return value === standard ? '' : (paint(value) || colour(value)); }
    var ink = own(entry.color, '50,50,50') || 'var(--hxt-tree-ink)';
    var hilite = own(entry.hilitecolor, '10,95,244') || 'var(--hxt-tree-on)';
    el.style.background = own(entry.bg, '244,244,244') || 'var(--hxt-tree)';
    el.style.color = ink;
    el.style.fontSize = fontSize + 'px';
    el.style.border = entry.border === 'false' ? '0' : '1px solid ' + (own(entry.bordercolor, '109,109,109') || 'var(--hxt-tree-edge)');
    el.style.setProperty('--hxt-hilite', hilite);
    el.classList.toggle('hxt-hover', entry.hover !== 'false');

    // rows arrive parent first; rebuild the branches to sort each one
    var root = { children: [] };
    var open = [root];
    (entry.rows ? entry.rows.split('\n') : []).forEach(function (line) {
      var parts = line.split('\t');
      var level = Number(parts[0]);
      var node = { kind: parts[1], key: parts[2] || '', value: parts.slice(3).join('\t'), children: [], level: level };
      if (!open[level]) return;
      open[level].children.push(node);
      open[level + 1] = node;
      open.length = level + 2;
    });
    var order = (entry.sort || 'numeric ascending').split(' ');
    var up = order[1] !== 'descending';
    function compare(a, b) {
      var x = a.key;
      var y = b.key;
      if (order[0] === 'numeric') {
        var nx = x.trim() === '' ? NaN : Number(x);
        var ny = y.trim() === '' ? NaN : Number(y);
        // numbers come first, whichever way the rest is sorted
        if (isNaN(nx) !== isNaN(ny)) return isNaN(nx) ? 1 : -1;
        if (!isNaN(nx) && nx !== ny) { x = nx; y = ny; }
      }
      if (x === y) return 0;
      return (x < y) === up ? -1 : 1;
    }
    var trim = Number(entry.trim) || 0;
    var keyWidth = (entry.values !== 'false' && entry.separator === 'true')
      ? Math.round((Number(entry.ratio) || 0.5) * (entry.rect[2] - entry.rect[0])) : 0;
    var count = 0;

    function act(what, path, message) {
      if (what) dirty['w_' + entry.id] = what + '\n' + path;
      else dirty['p_' + entry.id] = path;
      send(entry.id, message);
    }
    function add(node, path) {
      count += 1;
      var row = document.createElement('div');
      row.className = 'hxt-row' + (path === chosen ? ' hxt-on' : '') + (entry.alternate !== 'false' && count % 2 === 0 ? ' hxt-alt' : '');
      row.style.height = rowHeight + 'px';
      row.style.lineHeight = rowHeight + 'px';
      var key = document.createElement('span');
      key.className = 'hxt-key';
      key.style.paddingLeft = (6 + node.level * 16) + 'px';
      if (keyWidth) key.style.width = keyWidth + 'px';
      var arrow = document.createElement('i');
      var branch = node.kind === 'o' || node.kind === 'c';
      if (branch) arrow.className = node.kind === 'o' ? 'hxt-open' : 'hxt-closed';
      key.appendChild(arrow);
      var shown = node.key.slice(trim);
      key.appendChild(document.createTextNode(entry.itemstyle === 'true' ? '[' + shown + ']' : shown));
      row.appendChild(key);
      if (!branch && entry.values !== 'false') {
        var value = document.createElement('span');
        value.className = 'hxt-value';
        value.textContent = node.value;
        row.appendChild(value);
        if (node.kind === 'L') {
          var more = document.createElement('b');
          more.textContent = '\u2026';
          more.title = 'Show the whole value';
          more.addEventListener('click', function (event) {
            event.stopPropagation();
            act('', path, 'actionInspect');
          });
          row.appendChild(more);
        }
      }
      arrow.addEventListener('click', function (event) {
        if (!branch) return;
        event.stopPropagation();
        act(node.kind === 'o' ? 'fold' : 'unfold', path, 'fold');
      });
      row.addEventListener('click', function (event) {
        if (event.detail > 1) {
          if (branch) act(node.kind === 'o' ? 'fold' : 'unfold', path, 'fold');
          else act('', path, 'actionDoubleClick');
        } else {
          act(path === chosen ? 'unselect' : 'select', path, 'choose');
        }
      });
      el.appendChild(row);
      node.children.sort(compare).forEach(function (child) { add(child, path + delimiter + child.key); });
    }
    root.children.sort(compare).forEach(function (child) { add(child, child.key); });
    el.scrollTop = keep;
  }

  // Widgets that bring their own web version: a web.js in the widget's
  // folder, which the server sends after this script. It calls
  // hxtWeb.widget(kind, { draw: function (w) {...} }).
  var PLUGINS = {};
  window.hxtWeb = {
    widget: function (kind, definition) {
      if (typeof definition === 'function') definition = { draw: definition };
      if (definition && typeof definition.draw === 'function') PLUGINS[String(kind).toLowerCase()] = definition;
    },
    // "r,g,b" or a colour name, as the engine gives colours, for CSS
    colour: function (value) { return paint(value); }
  };

  var DRAWN = {
    'com.livecode.widget.linegraph': { keys: ['data', 'colors', 'xlines', 'ylines', 'lines', 'markers', 'mscale',
      'hilited', 'hcolor', 'color', 'size', 'icons'], draw: graph },
    'com.livecode.widget.treeview': { keys: ['rows', 'hilited', 'delim', 'sort', 'itemstyle', 'trim', 'alternate',
      'border', 'hover', 'values', 'separator', 'ratio', 'rowheight', 'size', 'color', 'bg', 'hilitecolor',
      'bordercolor'], draw: tree, rows: true },
    'com.livecode.widget.colorswatch': { keys: ['color'], draw: swatch },
    'com.livecode.widget.spinner': { keys: ['count', 'scale', 'color'], draw: spinner, moves: true },
    'com.livecode.widget.clock': { keys: ['zone', 'colors'], draw: clock, moves: true }
  };

  // The ones that move, while they are still on the page.
  var moving = [];
  setInterval(function () {
    moving = moving.filter(function (entry) { return controls[entry.id] === entry; });
    moving.forEach(function (entry) { entry.drawn.draw(entry, true); });
  }, 300);

  // A segmented control: one button per item, the chosen ones highlighted.
  function segments(entry) {
    var el = entry.el;
    el.textContent = '';
    var labels = (entry.labels || '').split(',');
    var icons = (entry.icons || '').split('\n');
    var chosen = (entry.hilited || '').split(',').filter(Boolean);
    el.style.borderRadius = (Number(entry.radius) || 6) + 'px';
    labels.forEach(function (label, index) {
      var number = String(index + 1);
      var button = document.createElement('button');
      button.type = 'button';
      if (entry.itemstyle === 'icons' && icons[index]) {
        var art = document.createElementNS(SVG, 'svg');
        var shape = document.createElementNS(SVG, 'path');
        shape.setAttribute('d', icons[index]);
        shape.setAttribute('fill', 'currentColor');
        art.appendChild(shape);
        button.appendChild(art);
        entry.fit = (entry.fit || []).concat([[art, shape]]);
      } else {
        button.textContent = label;
      }
      if (chosen.indexOf(number) >= 0) button.className = 'hxt-on';
      button.addEventListener('click', function () {
        var now = (entry.hilited || '').split(',').filter(Boolean);
        var at = now.indexOf(number);
        if (entry.multiple === 'true') {
          if (at >= 0) now.splice(at, 1); else now.push(number);
        } else if (at >= 0) {
          if (entry.toggle === 'true') now = [];
        } else {
          now = [number];
        }
        now.sort(function (a, b) { return a - b; });
        entry.hilited = now.join(',');
        segments(entry);
        dirty['w_' + entry.id] = entry.hilited;
        send(entry.id, 'hiliteChanged');
      });
      el.appendChild(button);
    });
    (entry.fit || []).forEach(function (pair) {
      var box = pair[1].getBBox();
      if (box.width > 0) pair[0].setAttribute('viewBox', box.x + ' ' + box.y + ' ' + box.width + ' ' + box.height);
    });
    entry.fit = [];
  }

  // One item of a header or navigation bar: its icon, its label, or both.
  function barItem(entry, index, withIcon, withLabel, iconPaths) {
    var names = (entry.names || '').split(',');
    var labels = (entry.labels || '').split(',');
    var button = document.createElement('button');
    button.type = 'button';
    button.title = labels[index] || names[index] || '';
    if (withIcon && iconPaths[index]) {
      var art = document.createElementNS(SVG, 'svg');
      var shape = document.createElementNS(SVG, 'path');
      shape.setAttribute('d', iconPaths[index]);
      shape.setAttribute('fill', 'currentColor');
      art.appendChild(shape);
      button.appendChild(art);
      entry.fit.push([art, shape]);
    }
    if (withLabel || !button.firstChild) {
      var text = document.createElement('span');
      text.textContent = labels[index] || names[index] || '';
      button.appendChild(text);
    }
    return button;
  }

  // A header bar (a title with actions either side) or a navigation bar (a
  // row of places to go, one of them current).
  function bar(entry) {
    var el = entry.el;
    el.textContent = '';
    entry.fit = [];
    var names = (entry.names || '').split(',').filter(Boolean);
    var icons = (entry.icons || '').split('\n');
    // A bar made in the IDE holds the widget's light colours as its own.
    // The widget takes one that is still its light default as not chosen,
    // and draws it for the appearance; so does this.
    var nav = entry.bar === 'nav';
    var ground = entry.bg === '244,244,244' ? '' : colour(entry.bg);
    var ink = entry.color === (nav ? '128,128,128' : '0,0,0') ? '' : colour(entry.color);
    el.style.background = entry.opaque === 'false' ? '' : (ground || 'var(--hxt-bar)');
    el.style.color = ink || (nav ? '' : 'var(--hxt-bar-ink)');
    el.style.borderWidth = entry.border === 'true' ? '1px' : '0';
    if (entry.bar === 'nav') {
      var chosenIcons = (entry.hiliteicons || '').split('\n');
      var style = entry.itemstyle || 'both';
      names.forEach(function (name, index) {
        var on = String(index + 1) === String(entry.hilited);
        var button = barItem(entry, index, style !== 'text', style !== 'icons', on && chosenIcons[index] ? chosenIcons : icons);
        if (on) button.className = 'hxt-on';
        button.addEventListener('click', function () {
          entry.hilited = String(index + 1);
          bar(entry);
          dirty['w_' + entry.id] = index + 1;
          send(entry.id, 'hiliteChanged');
        });
        el.appendChild(button);
      });
    } else {
      var left = document.createElement('div');
      var title = document.createElement('div');
      var right = document.createElement('div');
      title.className = 'hxt-title';
      if (entry.showlabel !== 'false') title.textContent = entry.label || '';
      // the look the stack chose, or else the visitor's own device's,
      // as the widget takes its computer's on the desktop
      var android = entry.theme ? entry.theme === 'Android'
        : !/Mac|iPhone|iPad|iPod/.test(navigator.platform || navigator.userAgent);
      el.classList.toggle('hxt-android', android);
      names.forEach(function (name, index) {
        var asIcon = entry.itemstyle !== 'text';
        // the action on the left is always its icon, with its label too
        // in the iOS look
        var isLeft = index === 0 && entry.firstleft !== 'false';
        var button = isLeft ? barItem(entry, index, true, !android, icons)
          : barItem(entry, index, asIcon, !asIcon, icons);
        button.addEventListener('click', function () {
          dirty['w_' + entry.id] = name;
          send(entry.id, 'mouseUp');
        });
        (index === 0 && entry.firstleft !== 'false' ? left : right).appendChild(button);
      });
      el.appendChild(left);
      el.appendChild(title);
      el.appendChild(right);
    }
    entry.fit.forEach(function (pair) {
      var box = pair[1].getBBox();
      if (box.width > 0) pair[0].setAttribute('viewBox', box.x + ' ' + box.y + ' ' + box.width + ' ' + box.height);
    });
    entry.fit = [];
  }

  function draw(entry) {
    var el = entry.el;
    el.textContent = '';
    var filled = entry.opaque && entry.style !== 'line';
    (entry.points || '').split('\n\n').forEach(function (part) {
      var points = part.trim().replace(/\n/g, ' ');
      if (!points) return;
      var shape = document.createElementNS(SVG, 'polyline');
      shape.setAttribute('points', points);
      shape.setAttribute('fill', filled ? (colour(entry.bg) || 'var(--hxt-field)') : 'none');
      shape.setAttribute('stroke', entry.line > 0 ? (colour(entry.color) || 'var(--hxt-ink)') : 'none');
      shape.setAttribute('stroke-width', entry.line || 1);
      shape.setAttribute('stroke-linejoin', 'round');
      el.appendChild(shape);
    });
  }

  function apply(entry, c) {
    var el = entry.el;
    if (c.rect !== undefined) {
      entry.rect = c.rect.split(',').map(Number);
      place(c.id);
    }
    if (entry.kind === 'widget') {
      if (entry.plugin) {
        var changed = c.rect !== undefined || c.enabled !== undefined;
        Object.keys(c).forEach(function (key) {
          if (key.slice(0, 2) === 'p.') { entry.raw[key.slice(2)] = c[key]; changed = true; }
        });
        if (c['p:json'] !== undefined) { entry.json = c['p:json'].split(','); changed = true; }
        if (changed) {
          var w = entry.w;
          w.props = {};
          Object.keys(entry.raw).forEach(function (name) {
            w.props[name] = entry.raw[name];
            if (entry.json.indexOf(name) >= 0) {
              try { w.props[name] = JSON.parse(entry.raw[name]); } catch (error) { w.props[name] = null; }
            }
          });
          w.width = entry.rect[2] - entry.rect[0];
          w.height = entry.rect[3] - entry.rect[1];
          if (c.enabled !== undefined) w.enabled = c.enabled === 'true';
          // a mistake in a widget's script must not stop the page
          try { entry.plugin.draw(w); } catch (error) { if (window.console) console.error(entry.style, error); }
        }
      } else if (entry.icon) {
        ['path', 'color', 'fillrule', 'angle', 'flipped', 'aspect'].forEach(function (key) {
          if (c[key] !== undefined) { entry[key] = c[key]; entry.redraw = true; }
        });
        if (entry.redraw) { entry.redraw = false; icon(entry); }
      } else if (entry.frame) {
        if (c.url !== undefined) {
          // only web addresses: nothing that would run as this page
          if (/^https?:\/\//i.test(c.url)) el.src = c.url;
          else el.removeAttribute('src');
        }
      } else if (entry.drawn) {
        entry.drawn.keys.forEach(function (key) {
          if (c[key] !== undefined) { entry[key] = c[key]; entry.redraw = true; }
        });
        if (entry.redraw || c.rect !== undefined) {
          entry.redraw = false;
          entry.drawn.draw(entry);
          if (entry.drawn.moves && moving.indexOf(entry) < 0) moving.push(entry);
        }
      } else if (entry.bar) {
        ['names', 'labels', 'icons', 'hiliteicons', 'itemstyle', 'hilited', 'label', 'showlabel', 'firstleft',
          'theme', 'opaque', 'border', 'color', 'bg'].forEach(function (key) {
          if (c[key] !== undefined) { entry[key] = c[key]; entry.redraw = true; }
        });
        if (entry.redraw) { entry.redraw = false; bar(entry); }
      } else if (entry.own) {
        ['labels', 'icons', 'itemstyle', 'hilited', 'multiple', 'toggle', 'radius'].forEach(function (key) {
          if (c[key] !== undefined) { entry[key] = c[key]; entry.redraw = true; }
        });
        if (entry.redraw) { entry.redraw = false; segments(entry); }
      } else if (entry.picture && (c.sig !== undefined || c.rect !== undefined)) {
        if (c.sig !== undefined) entry.sig = c.sig;
        el.src = '/img?s=' + encodeURIComponent(session) + '&id=' + entry.id + '&v=' + entry.sig + '-' + entry.rect.join('-');
      }
    }
    if (entry.kind === 'scrollbar') {
      if (c.min !== undefined) el.min = c.min;
      if (c.max !== undefined) el.max = c.max;
      if (c.value !== undefined) {
        if (el.tagName === 'PROGRESS') el.max = Number(el.max) || 100;
        el.value = c.value;
      }
    }
    if (c.visible !== undefined) {
      el.style.visibility = c.visible === 'true' ? '' : 'hidden';
    }
    if (c.enabled !== undefined && entry.input) {
      entry.input.disabled = c.enabled !== 'true';
    }
    if (c.label !== undefined) {
      if (entry.text) entry.text.textContent = c.label;
      entry.label = c.label;
    }
    if (c.menumode !== undefined) entry.menumode = c.menumode;
    if (c.onreturn !== undefined) entry.onreturn = c.onreturn === 'true';
    if (c.menu !== undefined && el.tagName === 'SELECT') {
      el.textContent = '';
      // The engine's menu text has its own markup: "-" is a divider, a
      // leading "(" disables an item, "\(" is a real bracket, "!c" and
      // friends are tick marks, and tabs indent a submenu. What a script
      // gets in menuPick is the plain item text.
      c.menu.split('\n').forEach(function (line) {
        var option = document.createElement('option');
        var depth = line.match(/^\t*/)[0].length;
        var text = line.slice(depth);
        var ticked = /^!c/.test(text);
        text = text.replace(/^![cnru]/, '');
        if (text === '-') {
          option.disabled = true;
          option.textContent = '──────────';
        } else {
          if (text.charAt(0) === '(') {
            option.disabled = true;
            text = text.slice(1);
          } else if (text.slice(0, 2) === '\\(') {
            text = text.slice(1);
          }
          option.value = text;
          option.textContent = (ticked ? '✓ ' : '') + new Array(depth + 1).join('\u2003') + text;
        }
        el.appendChild(option);
      });
    }
    if ((c.menu !== undefined || c.label !== undefined) && el.tagName === 'SELECT') {
      // a pulldown shows its own title, which is not one of its choices
      var known = Array.prototype.some.call(el.options, function (o) {
        return !o.hidden && o.value === entry.label;
      });
      var title = el.querySelector('option[hidden]');
      if (title) title.remove();
      if (!known) {
        title = document.createElement('option');
        title.hidden = true;
        title.textContent = entry.label;
        el.insertBefore(title, el.firstChild);
      }
      el.value = entry.label;
    }
    if (c.hilite !== undefined && entry.input &&
        (entry.input.type === 'checkbox' || entry.input.type === 'radio')) {
      entry.input.checked = c.hilite === 'true';
    }

    // Text
    if (entry.list) {
      if (c.text !== undefined) {
        rows(entry, c.text === '' ? [] : c.text.split('\n'));
        mark(entry, entry.hilited);
      }
      if (c.hilited !== undefined) mark(entry, c.hilited);
    } else if (entry.kind === 'datagrid') {
      ['labels', 'data', 'widths', 'header', 'rowheight', 'rowcolor', 'altcolor', 'alternate'].forEach(function (key) {
        if (c[key] !== undefined) { entry[key] = c[key]; entry.redraw = true; }
      });
      if (c.hilitecolor !== undefined) el.style.setProperty('--hxt-hilite', colour(c.hilitecolor) || '');
      if (c.color !== undefined) el.style.color = colour(c.color);
      if (entry.redraw) {
        entry.redraw = false;
        grid(entry);
        mark(entry, entry.hilited);
      }
      if (c.hilited !== undefined) mark(entry, c.hilited);
    } else if (c.html !== undefined) {
      el.textContent = '';
      el.appendChild(styled(c.html, entry.id));
    } else if (c.text !== undefined) {
      if (entry.input) {
        if (entry.input.value !== c.text) entry.input.value = c.text;
      } else {
        el.textContent = c.text;
      }
    }

    // Appearance
    if (c.size !== undefined && c.size) el.style.fontSize = c.size + 'px';
    if (c.align !== undefined) el.style.textAlign = c.align || '';
    if (c.textstyle !== undefined) {
      el.style.fontWeight = /bold/.test(c.textstyle) ? 'bold' : '';
      el.style.fontStyle = /italic/.test(c.textstyle) ? 'italic' : '';
      el.style.textDecoration = /underline/.test(c.textstyle) ? 'underline' : '';
    }
    if (entry.kind === 'field' || entry.kind === 'button') {
      if (c.color !== undefined) el.style.color = colour(c.color);
    }
    if (c.font !== undefined) {
      el.style.fontFamily = c.font && c.font.charAt(0) !== '(' ? JSON.stringify(c.font) + ',inherit' : '';
    }
    if (c.nowrap !== undefined && entry.kind === 'field' && !entry.input && !entry.list) {
      el.style.whiteSpace = c.nowrap === 'true' ? 'pre' : '';
    }
    if (c.tabs !== undefined) el.style.tabSize = Number(c.tabs) > 0 ? c.tabs + 'px' : '';
    if (entry.kind === 'button' && c.bg !== undefined && el.tagName === 'SELECT') {
      el.style.background = colour(c.bg);
    }
    if (entry.kind === 'button' && c.bg !== undefined && el.tagName === 'BUTTON') {
      // a button its author coloured loses the browser's own button look
      el.style.background = colour(c.bg);
      el.style.border = colour(c.bg) ? '1px solid rgba(0,0,0,.35)' : '';
      el.style.borderRadius = colour(c.bg) ? '4px' : '';
    }
    if (entry.kind === 'group') {
      if (c.opaque !== undefined) entry.opaque = c.opaque === 'true';
      if (c.bg !== undefined) entry.bg = c.bg;
      el.style.background = entry.opaque ? colour(entry.bg) : '';
      if (c.border !== undefined) el.style.border = c.border === 'true' ? '1px solid var(--hxt-line)' : '';
    }
    if (entry.kind === 'field' && entry.input) {
      // a field with no fill and no border is a place to type on top of
      // whatever is under it (a frame its stack draws itself, a hint)
      if (c.opaque !== undefined) entry.opaque = c.opaque === 'true';
      if (c.bg !== undefined) entry.bg = c.bg;
      if (c.opaque !== undefined || c.bg !== undefined) {
        el.style.background = entry.opaque ? colour(entry.bg) : 'transparent';
      }
      if (c.border !== undefined) {
        el.style.border = c.border === 'true' ? '' : 'none';
        el.style.outline = c.border === 'true' ? '' : 'none';
        el.style.padding = c.border === 'true' ? '' : '0 6px';
      }
    }
    if (entry.kind === 'field' && !entry.input && !entry.list) {
      if (c.opaque !== undefined) entry.opaque = c.opaque === 'true';
      if (c.bg !== undefined) entry.bg = c.bg;
      if (c.opaque !== undefined || c.bg !== undefined) {
        el.style.background = entry.opaque ? (colour(entry.bg) || 'var(--hxt-field)') : '';
      }
      if (c.border !== undefined) {
        el.style.border = c.border === 'true' ? '1px solid var(--hxt-line)' : '';
      }
      if (c.scroll !== undefined) el.style.overflow = c.scroll === 'true' ? 'auto' : '';
    }
    if (entry.kind === 'graphic') {
      if (c.line !== undefined) entry.line = Number(c.line);
      if (c.color !== undefined) entry.color = c.color;
      if (c.opaque !== undefined) entry.opaque = c.opaque === 'true';
      if (c.bg !== undefined) entry.bg = c.bg;
      if (c.points !== undefined) entry.points = c.points;
      if (c.radius !== undefined) entry.radius = Number(c.radius);
      if (c.blend !== undefined) el.style.opacity = Number(c.blend) > 0 ? String(1 - Number(c.blend) / 100) : '';
      if (c.label !== undefined && !entry.svg) el.textContent = c.label;
      if (c.color !== undefined && !entry.svg) el.style.color = colour(entry.color) || '';
      // an unfilled shape lets clicks through to whatever is under it
      el.style.pointerEvents = entry.opaque ? 'auto' : '';
      if (entry.svg) {
        draw(entry);
      } else {
        el.style.border = entry.line > 0 ? entry.line + 'px solid ' + (colour(entry.color) || 'var(--hxt-ink)') : '';
        el.style.background = entry.opaque ? (colour(entry.bg) || 'var(--hxt-field)') : '';
        el.style.borderRadius =
          entry.style === 'oval' ? '50%' : entry.style === 'roundrect' ? ((entry.radius || 15) / 2) + 'px' : '';
      }
    }
  }

  // webAnswer and webAsk on the server: the handler waits for this reply.
  // It goes straight to the server, not through the queue, because the click
  // that started the handler is still waiting for its own answer.
  function dialog(message) {
    var box = document.createElement('dialog');
    box.className = 'hxt-dialog';
    var text = document.createElement('p');
    text.textContent = message.text;
    box.appendChild(text);
    var input = null;
    if (message.kind === 'ask') {
      input = document.createElement('input');
      input.value = message.value || '';
      box.appendChild(input);
    } else if (message.kind === 'color') {
      // the engine speaks "red,green,blue"; the browser's picker, #rrggbb
      input = document.createElement('input');
      input.type = 'color';
      var parts = (message.value || '').split(',').map(Number);
      if (parts.length === 3 && parts.every(function (n) { return n >= 0 && n <= 255; })) {
        input.value = '#' + parts.map(function (n) { return ('0' + n.toString(16)).slice(-2); }).join('');
      }
      box.appendChild(input);
    }
    function typed() {
      if (message.kind !== 'color') return input.value;
      var hex = input.value;
      return [1, 3, 5].map(function (at) { return parseInt(hex.substr(at, 2), 16); }).join(',');
    }
    var buttons = document.createElement('div');
    box.appendChild(buttons);

    function reply(value, cancelled) {
      var body = new URLSearchParams({
        s: session, msg: 'dialog', n: message.n, reply: value, c: cancelled ? 1 : 0
      });
      post(body).catch(function () {});
      box.close();
      box.remove();
    }
    message.buttons.forEach(function (label, index) {
      var button = document.createElement('button');
      button.textContent = label;
      var last = index === message.buttons.length - 1;
      button.addEventListener('click', function () {
        if (input) reply(last ? typed() : '', !last);
        else reply(label, false);
      });
      buttons.appendChild(button);
      if (last) box.dialogDefault = button;
    });
    // Escape must still send a reply, or the handler would wait for ever
    box.addEventListener('cancel', function (event) {
      event.preventDefault();
      reply(input ? '' : message.buttons[0], !!input);
    });
    if (input && message.kind === 'ask') {
      input.addEventListener('keydown', function (event) {
        if (event.key === 'Enter') reply(input.value, false);
      });
    }
    document.body.appendChild(box);
    box.showModal();
    (input || box.dialogDefault).focus();
  }

  // Resizing. The stack is the size the server says it is; the browser only
  // asks. In "grip" mode the stack has a corner to drag, like a window. In
  // "window" mode it follows the browser window. Either way the server sets
  // the stack's size and sends it resizeStack, and the result comes back.
  //
  // Sizes are sent while the corner is dragged, so the contents follow it.
  // Only one is on its way at a time: the next goes when the server has
  // answered, and it is always the newest. A slow server therefore means
  // fewer steps, never a backlog.
  var known = { w: 0, h: 0 };
  var resizeMode = 'none';
  var wanted = null;
  var asking = false;
  var dragging = false;
  var settleTimer = null;
  var sizeTimer = null;
  var lastSize = 0;

  function sized(w, h) {
    known = { w: Number(w), h: Number(h) };
    // while the corner is held, the pointer decides the frame's size; the
    // server's answer is on its way to being out of date
    if (dragging) return;
    stage.style.width = known.w + 'px';
    stage.style.height = known.h + 'px';
  }

  function ask(w, h) {
    if (resizeMode === 'none') return;
    wanted = { w: Math.round(w), h: Math.round(h) };
    sendSize();
  }

  function sendSize() {
    if (asking) return;
    if (!wanted || (wanted.w === known.w && wanted.h === known.h)) {
      wanted = null;
      // settled: the server has the last word (it may have a size limit).
      // Its answer can arrive a moment after the request returns.
      clearTimeout(settleTimer);
      settleTimer = setTimeout(function () {
        if (!dragging && !asking && !wanted && known.w) sized(known.w, known.h);
      }, 250);
      return;
    }
    // no more than 25 a second, well inside what the server accepts
    var wait = 40 - (Date.now() - lastSize);
    if (wait > 0) {
      clearTimeout(sizeTimer);
      sizeTimer = setTimeout(sendSize, wait);
      return;
    }
    lastSize = Date.now();
    var body = new URLSearchParams({ s: session, msg: 'resize', w: wanted.w, h: wanted.h });
    wanted = null;
    asking = true;
    queue = queue.then(function () { return post(body); }).catch(function () {}).then(function () {
      asking = false;
      sendSize();
    });
  }

  stage.addEventListener('pointerdown', function (event) {
    if (event.target === stage && resizeMode === 'grip') dragging = true;
  });
  window.addEventListener('pointerup', function () {
    if (!dragging) return;
    dragging = false;
    ask(stage.clientWidth, stage.clientHeight);
    sendSize();
  });

  function fill() {
    if (resizeMode === 'window') ask(window.innerWidth - 50, window.innerHeight - 50);
  }

  function resizing(mode, limits) {
    resizeMode = mode || 'none';
    var parts = (limits || '').split(',').map(Number);
    stage.style.resize = resizeMode === 'grip' ? 'both' : '';
    stage.style.minWidth = resizeMode === 'grip' && parts[0] > 0 ? parts[0] + 'px' : '';
    stage.style.minHeight = resizeMode === 'grip' && parts[1] > 0 ? parts[1] + 'px' : '';
    stage.style.maxWidth = resizeMode === 'grip' && parts[2] > 0 && parts[2] < 30000 ? parts[2] + 'px' : '';
    stage.style.maxHeight = resizeMode === 'grip' && parts[3] > 0 && parts[3] < 30000 ? parts[3] + 'px' : '';
    fill();
  }

  window.addEventListener('resize', fill);
  if (window.ResizeObserver) {
    new ResizeObserver(function () {
      // dragging the corner changes the element; the server has the last word
      if (resizeMode === 'grip') ask(stage.clientWidth, stage.clientHeight);
    }).observe(stage);
  }

  // The mouse wheel over a group that has its own scrollbar (a data grid,
  // a scrolling group) moves that scrollbar, as it would on the desktop.
  var wheelTimer = null;
  stage.addEventListener('wheel', function (event) {
    var group = event.target.closest ? event.target.closest('.hxt-group') : null;
    while (group) {
      var bar = null;
      Array.prototype.forEach.call(group.children, function (child) {
        if (child.type === 'range' && child.style.writingMode && child.style.visibility !== 'hidden') bar = child;
      });
      if (bar) {
        var value = Math.max(Number(bar.min), Math.min(Number(bar.max), Number(bar.value) + event.deltaY));
        if (value === Number(bar.value)) return;
        event.preventDefault();
        bar.value = value;
        clearTimeout(wheelTimer);
        wheelTimer = setTimeout(function () { bar.dispatchEvent(new Event('change')); }, 60);
        return;
      }
      group = group.parentElement.closest('.hxt-group');
    }
  }, { passive: false });

  // The stream is what makes a session: the server creates one when it opens
  // and names it in its first message. If the connection drops, the same
  // session is asked for again; the server keeps it for a short while.
  var stream = null;
  var failures = 0;

  // Light or dark: what the app has chosen for everyone, else what the
  // visitor's device has now. The server is told when the device changes
  // (many switch with the time of day), so scripts that follow the
  // appearance can draw again.
  var chosen = document.documentElement.getAttribute('data-hxt-appearance');
  var darkQuery = window.matchMedia ? window.matchMedia('(prefers-color-scheme: dark)') : null;
  // How the visitor's device writes a date (day, month and year in which
  // order) and which day its weeks start on, for scripts that would ask the
  // system on the desktop: the server's own are those of its own country.
  // The weekday is numbered as the engine does, 1 for Sunday.
  function dateHabits() {
    var order = '';
    var first = '';
    try {
      order = new Intl.DateTimeFormat(undefined, { year: 'numeric', month: 'numeric', day: 'numeric' })
        .formatToParts(new Date(2003, 0, 2))
        .filter(function (part) { return /^(year|month|day)$/.test(part.type); })
        .map(function (part) { return part.type.charAt(0); }).join('');
      if (!/^(dmy|mdy|ymd)$/.test(order)) order = '';
      var locale = new Intl.Locale(new Intl.DateTimeFormat().resolvedOptions().locale);
      var week = locale.getWeekInfo ? locale.getWeekInfo() : locale.weekInfo;
      if (week && week.firstDay) {
        first = week.firstDay % 7 + 1;
      } else {
        // a browser that does not say: Sunday where that is the custom
        var region = locale.maximize().region;
        first = /^(US|CA|MX|BR|JP|KR|TW|HK|IL|IN|PH|ZA|AU)$/.test(region) ? (region === 'AU' ? 2 : 1) : 2;
      }
    } catch (e) { /* an old browser: the server's own habits stand */ }
    return (order ? '&d=' + order : '') + (first ? '&w=' + first : '') + dateNames();
  }

  // The names of the months and of the days of the week in the visitor's
  // language, long and short: four lines, the names in each separated by
  // tabs, the days from Sunday. Nothing if any is missing or the whole is
  // unreasonably long.
  function dateNames() {
    try {
      var lines = [['month', 'long', 12], ['month', 'short', 12], ['weekday', 'long', 7], ['weekday', 'short', 7]].map(function (kind) {
        var options = { timeZone: 'UTC' };
        options[kind[0]] = kind[1];
        // A month asked for with its year comes as it stands above a
        // calendar ("December 2026"); alone, some languages give the form
        // that follows a day ("of December").
        if (kind[0] === 'month' && kind[1] === 'long') options.year = 'numeric';
        var format = new Intl.DateTimeFormat(undefined, options);
        var names = [];
        for (var index = 0; index < kind[2]; index++) {
          // 4 January 2026 is a Sunday
          var day = kind[0] === 'month' ? Date.UTC(2026, index, 15, 12) : Date.UTC(2026, 0, 4 + index, 12);
          var name = format.formatToParts(new Date(day))
            .filter(function (part) { return part.type === kind[0]; })
            .map(function (part) { return part.value; }).join('');
          // where that leaves only a number (the 12 of "2026年12月"), the
          // month as it is written alone
          if (/^\d+$/.test(name)) name = new Intl.DateTimeFormat(undefined, { timeZone: 'UTC', month: 'long' }).format(new Date(day));
          names.push(name.replace(/[\t\n\r]/g, ' ').trim());
        }
        if (names.some(function (name) { return !name; })) throw new Error('a name is missing');
        return names.join('\t');
      });
      var all = encodeURIComponent(lines.join('\n'));
      return all.length < 3000 ? '&n=' + all : '';
    } catch (e) {
      return '';
    }
  }

  function appearance() {
    if (chosen === 'light' || chosen === 'dark') return chosen;
    return darkQuery && darkQuery.matches ? 'dark' : 'light';
  }
  document.documentElement.setAttribute('data-hxt-look', appearance());
  if (darkQuery && darkQuery.addEventListener) {
    darkQuery.addEventListener('change', function () {
      document.documentElement.setAttribute('data-hxt-look', appearance());
      if (!session || chosen) return;
      var body = new URLSearchParams({ s: session, msg: 'appearance', a: appearance() });
      queue = queue.then(function () { return post(body); }).catch(function () {});
    });
  }

  function connect() {
    // a new session is told whether this device is in light or dark
    stream = new EventSource('/events' + (session ? '?s=' + encodeURIComponent(session) : '?a=' + appearance() + dateHabits()));
    stream.onopen = function () { failures = 0; };
    stream.onerror = function () {
      stream.close();
      failures += 1;
      if (failures < 4) {
        setTimeout(connect, 700 * failures);
        return;
      }
      var notice = document.createElement('p');
      notice.textContent = session
        ? 'This session has ended. Reload the page to start a new one.'
        : 'This app cannot take another visitor just now. Please try again in a minute.';
      document.body.insertBefore(notice, stage);
    };
    stream.onmessage = receive;
  }

  function receive(event) {
    var message = JSON.parse(event.data);
    if (message.t === 'hello') {
      session = message.s;
    } else if (message.t === 'stage') {
      sized(message.w, message.h);
      stage.style.background = colour(message.bg);
    } else if (message.t === 'init') {
      stage.textContent = '';
      controls = {};
      sized(message.w, message.h);
      stage.style.background = colour(message.bg);
      resizing(message.resize, message.limits);
      message.c.forEach(function (c) {
        var entry = build(c);
        if (!entry) return;
        controls[c.id] = entry;
        (controls[entry.parent] ? controls[entry.parent].el : stage).appendChild(entry.el);
        apply(entry, c);
      });
    } else if (message.t === 'set') {
      message.c.forEach(function (c) {
        if (controls[c.id]) apply(controls[c.id], c);
      });
    } else if (message.t === 'dialog') {
      dialog(message);
    }
  }

  // Not before the page has been read to its end: the scripts of widgets
  // that bring a web version come after this one.
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', connect);
  else connect();
})();
