'use strict';
/* Pascade runtime.
   One file, no dependencies, embedded in the compiler, no frameworks.

   - formatting and printing, the value-semantics helpers, the risky
     operations with line numbers, the built-in routines
   - the UI engine: a view compiles to a function returning a plain
     object tree; the runtime compares it with the previous tree by
     position and changes only the differences in the DOM
   - a redraw never loses focus, cursor position or scroll: an input's
     value is written only when it really differs, and fields are not
     touched while an IME composition is running
   - live reload (serve mode): /__version every 500 ms, state saved to
     sessionStorage before the reload */

var __DESC = null;              /* what __start was called with */
var __IS_NODE = (typeof process !== 'undefined') &&
  !!process.stdout;             /* running under Node (pascade run) */

if (__IS_NODE) {
  /* When the reader of stdout closes the pipe (piped into head),
     Node raises EPIPE; die quietly like any Unix tool would. */
  process.stdout.on('error', function () {
    process.exit(0);
  });
}
var __rootEl = null;
var __prevRoot = null;          /* the previous view tree */

/* ---------- formatting and printing ---------- */

function __fmt(x) {
  if (typeof x === 'boolean') return x ? 'True' : 'False';
  if (typeof x === 'number') {
    if (Number.isInteger(x)) return String(x);
    /* up to 12 significant digits, no trailing zeros:
       0.1 + 0.2 prints as 0.3 */
    return String(Number(x.toPrecision(12)));
  }
  return String(x);
}

var __TERM = null;              /* the terminal box in the browser */
var __LOG = null;               /* the collapsible panel in serve mode */

function __output(line) {
  if (__IS_NODE) {
    process.stdout.write(line + '\n');
    return;
  }
  console.log(line);
  if (__TERM) __TERM.textContent += line + '\n';
  if (__LOG) {
    __LOG.textContent += line + '\n';
    __LOG.scrollTop = __LOG.scrollHeight;
  }
}

function __print(args) {
  var parts = [];
  for (var i = 0; i < args.length; i++) parts.push(__fmt(args[i]));
  __output(parts.join(' '));
}

/* ---------- errors ---------- */

function __die(msg, line) {
  var where = __DESC && __DESC.file ? __DESC.file : '?';
  throw new Error(msg + ' (' + where + ':' + line + ')');
}

function __throw(msg, line) { __die(msg, line); }

function __reportError(e) {
  var msg = (e && e.message) ? e.message : String(e);
  if (__IS_NODE) {
    process.stderr.write(msg + '\n');
    process.exit(3);
  }
  showErrorOverlay(msg);
}

function showErrorOverlay(msg) {
  var box = document.getElementById('pd-error');
  var text = document.getElementById('pd-errortext');
  if (box && text) {
    text.textContent = msg;
    box.hidden = false;
  }
}

function hideErrorOverlay() {
  var box = document.getElementById('pd-error');
  if (box) box.hidden = true;
}

/* ---------- value semantics ---------- */

function __copy(x) {
  if (Array.isArray(x)) {
    var r = new Array(x.length);
    for (var i = 0; i < x.length; i++) r[i] = __copy(x[i]);
    return r;
  }
  if (x !== null && typeof x === 'object') {
    var o = {};
    for (var k in x)
      if (Object.prototype.hasOwnProperty.call(x, k)) o[k] = __copy(x[k]);
    return o;
  }
  return x;
}

/* ---------- risky operations, with the .pcd line number ---------- */

function __at(a, i, line) {
  if (!(i >= 0 && i < a.length))
    __die('index ' + i + ' is out of range 0..' + (a.length - 1), line);
  return a[i];
}

function __aset(a, i, v, line) {
  if (!(i >= 0 && i < a.length))
    __die('index ' + i + ' is out of range 0..' + (a.length - 1), line);
  a[i] = v;
}

function __div(a, b, line) {
  if (b === 0) __die('division by zero', line);
  return a / b;
}

function __idiv(a, b, line) {
  if (b === 0) __die('division by zero', line);
  return Math.trunc(a / b);
}

function __imod(a, b, line) {
  if (b === 0) __die('division by zero', line);
  return a % b;                 /* JS % takes the sign of the dividend */
}

/* ---------- built-in routines ---------- */

function __len(x) { return x.length; }
function __upper(s) { return s.toUpperCase(); }
function __lower(s) { return s.toLowerCase(); }
function __trim(s) { return s.trim(); }

function __copystr(s, start, count) {
  if (start < 1) start = 1;     /* one-based, as in Delphi */
  if (count < 0) count = 0;
  if (start > s.length + 1) return '';
  return s.substring(start - 1, start - 1 + count);
}

function __pos(sub, s) { return s.indexOf(sub) + 1; }

function __stoi(s, def) {
  var t = String(s).trim();
  if (/^[+-]?\d+$/.test(t)) {
    var v = parseInt(t, 10);
    if (Number.isSafeInteger(v)) return v;
  }
  return def;
}

function __stof(s, def) {
  var t = String(s).trim();
  if (t === '') return def;
  var v = Number(t);
  if (Number.isNaN(v)) return def;
  return v;
}

function __round(x) {
  return x < 0 ? -Math.round(-x) : Math.round(x);  /* halves away from zero */
}

function __trunc(x) { return Math.trunc(x); }
function __abs(x) { return Math.abs(x); }
function __min(a, b) { return a < b ? a : b; }
function __max(a, b) { return a < b ? b : a; }

function __sqrt(x, line) {
  if (x < 0) __die('square root of a negative number', line);
  return Math.sqrt(x);
}

function __push(a, v) { a.push(v); }

function __remove(a, i, line) {
  if (!(i >= 0 && i < a.length))
    __die('index ' + i + ' is out of range 0..' + (a.length - 1), line);
  a.splice(i, 1);
}

function __clear(a) { a.length = 0; }

/* ---------- UI: building DOM nodes from the tree ---------- */

function makeWidgetEl(n) {
  var el, cb, span;
  switch (n.w) {
    case 'Column':
    case 'Row':
      el = document.createElement('div');
      el.className = 'pd-' + n.w.toLowerCase();
      break;
    case 'Card':
      el = document.createElement('div');
      el.className = 'pd-card pd-column';
      break;
    case 'Text':
      el = document.createElement('div');
      el.className = 'pd-text';
      break;
    case 'Button':
      el = document.createElement('button');
      el.type = 'button';
      el.className = 'pd-button';
      /* the listener is attached once; it reads the live tree node */
      el.onclick = function () {
        var m = el.__node;
        if (m && m.p && m.p.onclick) __fireEvent(m.p.onclick);
      };
      break;
    case 'Input':
      el = document.createElement('input');
      el.type = 'text';
      el.className = 'pd-input';
      el.addEventListener('input', function () { inputChanged(el); });
      el.addEventListener('compositionstart', function () {
        el.__composing = true;
      });
      el.addEventListener('compositionend', function () {
        el.__composing = false;
        inputChanged(el);
      });
      el.addEventListener('keydown', function (ev) {
        /* Enter that confirms an input-method composition is not
           "Enter": Zhuyin and Pinyin send keyCode 229 and set
           isComposing; the composition end fires input itself. */
        if (ev.isComposing || ev.keyCode === 229 || el.__composing)
          return;
        if (ev.key === 'Enter') {
          var m = el.__node;
          if (m && m.p && m.p.onenter) {
            ev.preventDefault();
            __fireEvent(m.p.onenter);
          }
        }
      });
      break;
    case 'Checkbox':
      el = document.createElement('label');
      el.className = 'pd-check';
      cb = document.createElement('input');
      cb.type = 'checkbox';
      span = document.createElement('span');
      el.appendChild(cb);
      el.appendChild(span);
      el.__cb = cb;
      el.__span = span;
      cb.onchange = function () {
        var m = el.__node;
        if (m && m.p && m.p.onchange) __fireEvent(m.p.onchange);
      };
      break;
    case 'Image':
      el = document.createElement('img');
      el.className = 'pd-image';
      break;
    case 'Divider':
      el = document.createElement('hr');
      el.className = 'pd-divider';
      break;
    case 'Spacer':
      el = document.createElement('div');
      el.className = 'pd-spacer';
      break;
    default:
      el = document.createElement('div');
      break;
  }
  return el;
}

function setStyle(el, name, value) {
  if (el.style[name] !== value) el.style[name] = value;
}

/* Text reaches the page only through textContent and DOM properties. */
function setWidgetProps(el, n) {
  var p = n.p || {};
  el.__node = n;

  /* the widget's own text and binding */
  if (n.w === 'Text') el.textContent = __fmt(n.t);
  if (n.w === 'Button') el.textContent = __fmt(n.t);
  if (n.w === 'Image') {
    var src = __fmt(n.t);
    if (el.getAttribute('src') !== src) el.setAttribute('src', src);
  }
  if (n.w === 'Checkbox') {
    el.__span.textContent = __fmt(n.t);
    var want = !!p.checked;
    if (el.__cb.checked !== want) el.__cb.checked = want;
  }
  if (n.w === 'Input' && n.b) {
    var v = String(n.b.g());
    if (!el.__composing && el.value !== v) el.value = v;
    var ph = p.placeholder === undefined ? '' : __fmt(p.placeholder);
    if (el.placeholder !== ph) el.placeholder = ph;
  }

  /* properties shared by all widgets */
  setStyle(el, 'padding', px(p, 'padding'));
  setStyle(el, 'width', px(p, 'width'));
  setStyle(el, 'height', px(p, 'height'));
  setStyle(el, 'borderRadius', px(p, 'radius'));
  setStyle(el, 'color', p.color === undefined ? '' : p.color);
  setStyle(el, 'backgroundColor', p.background === undefined ? '' : p.background);
  setStyle(el, 'flex', p.expand ? '1 1 0' : '');

  /* layout properties of containers */
  setStyle(el, 'gap', px(p, 'spacing'));
  setStyle(el, 'alignItems', p.align === undefined ? '' : p.align);
  setStyle(el, 'justifyContent', p.justify === undefined ? '' : p.justify);

  /* text properties */
  setStyle(el, 'fontSize', px(p, 'size'));
  setStyle(el, 'fontWeight', p.bold ? '700' : '');
  setStyle(el, 'fontStyle', p.italic ? 'italic' : '');
  setStyle(el, 'textDecoration', p.strike ? 'line-through' : '');

  /* button kind */
  if (n.w === 'Button') {
    var kind = p.kind === undefined ? 'secondary' : p.kind;
    var cls = 'pd-button pd-' + kind;
    if (el.className !== cls) el.className = cls;
    var dis = p.enabled === false;
    if (el.disabled !== dis) el.disabled = dis;
  }
}

function px(p, name) {
  return p[name] === undefined ? '' : p[name] + 'px';
}

function inputChanged(el) {
  var n = el.__node;
  if (!n || !n.b) return;
  n.b.s(el.value);              /* the state changed ... */
  __render();                   /* ... so the screen updates by itself */
}

function __fireEvent(ev) {
  try {
    ev.f.apply(null, ev.a);     /* the procedure runs ... */
    __render();                 /* ... then one redraw */
  } catch (e) {
    __reportError(e);
  }
}

/* ---------- UI: diffing the tree by position ---------- */

function buildNode(n) {
  if (n === null || n === undefined) return document.createComment('empty');
  if (n.w === 'if') {
    var b = n.c ? n.t : n.f;
    return buildNode(b);
  }
  var el = makeWidgetEl(n);
  setWidgetProps(el, n);
  var kids = n.k || [];
  for (var i = 0; i < kids.length; i++)
    el.appendChild(buildNode(kids[i]));
  return el;
}

function updateNode(oldEl, oldN, newN) {
  if (oldN === null || oldN === undefined) return buildNode(newN);
  if (newN === null || newN === undefined) return null;

  /* an if keeps its place; only its content changes */
  if (oldN.w === 'if' || newN.w === 'if') {
    var oe = oldN.w === 'if' ? (oldN.c ? oldN.t : oldN.f) : oldN;
    var ne = newN.w === 'if' ? (newN.c ? newN.t : newN.f) : newN;
    if (!oe && !ne) return oldEl;
    if (!oe || !ne) return buildNode(ne);
    return updateNode(oldEl, oe, ne);
  }

  if (oldN.w !== newN.w) return buildNode(newN); /* kind changed: replace */

  /* the same widget: change only what differs */
  setWidgetProps(oldEl, newN);
  syncKids(oldEl, oldN.k || [], newN.k || []);
  return oldEl;
}

function syncKids(parentEl, oldKids, newKids) {
  var both = Math.min(oldKids.length, newKids.length);
  var i, cur, upd;
  for (i = 0; i < both; i++) {
    cur = parentEl.childNodes[i];
    upd = updateNode(cur, oldKids[i], newKids[i]);
    if (upd !== cur) {
      if (upd === null) parentEl.removeChild(cur);
      else parentEl.replaceChild(upd, cur);
    }
  }
  for (i = both; i < newKids.length; i++)
    parentEl.appendChild(buildNode(newKids[i]));
  for (i = oldKids.length - 1; i >= both; i--) {
    cur = parentEl.childNodes[i];
    if (cur) parentEl.removeChild(cur);
  }
}

function __render() {
  try {
    var tree = __DESC.view();
    var cur = __rootEl.firstChild;
    var upd = updateNode(cur, __prevRoot, tree);
    if (__prevRoot === null) {
      __rootEl.appendChild(upd);
    } else if (upd !== cur) {
      if (upd === null) __rootEl.removeChild(cur);
      else __rootEl.replaceChild(upd, cur);
    }
    __prevRoot = tree;
    hideErrorOverlay();
  } catch (e) {
    __reportError(e);
  }
}

/* ---------- UI: state, saved and restored across reloads ---------- */

function __stateSig(desc) {
  var parts = [];
  for (var i = 0; i < desc.state.length; i++)
    parts.push(desc.state[i].name + ':' + desc.state[i].type);
  return parts.join('|');
}

function __typeOk(t, v) {
  switch (t) {
    case 'integer':
    case 'real': return typeof v === 'number';
    case 'boolean': return typeof v === 'boolean';
    case 'string': return typeof v === 'string';
    case 'array': return Array.isArray(v);
    case 'record': return v !== null && typeof v === 'object';
    case 'enum': return typeof v === 'string';
  }
  return true;
}

function __saveState() {
  if (!__DESC || !__DESC.state || __DESC.state.length === 0) return;
  var values = {};
  for (var i = 0; i < __DESC.state.length; i++) {
    try { values[__DESC.state[i].name] = __DESC.state[i].get(); }
    catch (e) { /* a broken getter must not break the save */ }
  }
  try {
    sessionStorage.setItem('__pascade_state',
      JSON.stringify({ sig: __stateSig(__DESC), values: values }));
  } catch (e) { /* private mode and friends */ }
}

function __restoreState(desc) {
  if (!desc.state || desc.state.length === 0) return;
  var saved = null;
  try {
    saved = JSON.parse(sessionStorage.getItem('__pascade_state') || 'null');
  } catch (e) { saved = null; }
  if (!saved || saved.sig !== __stateSig(desc) || !saved.values) return;
  for (var i = 0; i < desc.state.length; i++) {
    var s = desc.state[i];
    var v = saved.values[s.name];
    if (v === undefined) continue;
    if (__typeOk(s.type, v)) s.set(v);
  }
}

/* ---------- UI: start ---------- */

function __startUi(desc) {
  __rootEl = document.getElementById('pd-app');
  __prevRoot = null;
  if (__MODE === 'serve') {
    var panel = document.getElementById('pd-log');
    if (panel) {
      panel.hidden = false;
      __LOG = document.getElementById('pd-logout');
    }
    window.addEventListener('beforeunload', __saveState);
    startLiveReload();
  }
  __restoreState(desc);
  __render();
}

/* ---------- live reload (serve mode) ---------- */

var __RELOAD_ON = false;

function startLiveReload() {
  if (__RELOAD_ON) return;
  __RELOAD_ON = true;
  var lastVersion = null;
  var failed = false;
  setInterval(function () {
    fetch('__version', { cache: 'no-store' }).then(function (r) {
      return r.json();
    }).then(function (j) {
      if (j.error) {
        failed = true;
        showErrorOverlay(j.error);
        return;
      }
      if (failed) { failed = false; hideErrorOverlay(); }
      if (lastVersion !== null && j.version !== lastVersion) {
        __saveState();
        location.reload();
        return;
      }
      lastVersion = j.version;
    }).catch(function () { /* the server is gone; stay as we are */ });
  }, 500);
}

/* ---------- start ---------- */

function __initConsole() {
  if (__IS_NODE) return;
  var term = document.getElementById('pd-term');
  var out = document.getElementById('pd-termout');
  if (term && out) {
    term.hidden = false;
    __TERM = out;
  }
}

function __start(desc) {
  __DESC = desc;
  try {
    if (desc.mode === 'console') {
      __initConsole();
      desc.main();
    } else {
      __startUi(desc);
    }
  } catch (e) {
    __reportError(e);
  }
}

/* In serve mode the page polls from the start, even when the program
   itself never starts: if the first compile failed, the overlay with
   the diagnostic still has to appear over the page. */
if (typeof __MODE !== 'undefined' && __MODE === 'serve') startLiveReload();
