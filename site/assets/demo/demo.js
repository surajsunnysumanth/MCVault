/* The working demos. One small MCVault; each figure on the page opens it in a different state:
   <div class="demo" data-demo="grid|list|cal|cull|phone|develop|looks">. Whatever is inside that element is the picture
   shown until the demo starts, and stays if it cannot. Nothing is sent anywhere or saved. */
(function () {
  "use strict";
  var P = window.MCVPic, CLIPS = window.MCV_CLIPS, AS = P.AS;
  if (!document.createElement("canvas").getContext("webgl2")) return;   // keep the pictures

  /* ---------- lettering made of lamps, as in DotMatrix.swift ---------- */
  var F = {}, LIT = "#f6f7f4", DIM = "#878c89", OFF = "#202223", TRACK = "#3b3f3f", TIME = "#00c4ff";
  "0:3E5149453E 1:00427F4000 2:4261514946 3:2141454B31 4:1814127F10 5:2745454539 6:3C4A494930 7:0171090503 8:3649494936 9:064949291E A:7E1111117E B:7F49494936 C:3E41414122 D:7F4141221C E:7F49494941 F:7F09090901 G:3E4149497A H:7F0808087F I:00417F4100 J:2040413F01 K:7F08142241 L:7F40404040 M:7F020C027F N:7F0408107F O:3E4141413E P:7F09090906 Q:3E4151215E R:7F09192946 S:4649494931 T:01017F0101 U:3F4040403F V:1F2040201F W:3F4038403F X:6314081463 Y:0708700807 Z:6151494543 /:2010080402 +:08083E0808 -:0808080808 _:4040404040"
    .split(" ").forEach(function (e) { F[e[0]] = e.slice(2).match(/../g).map(function (h) { return parseInt(h, 16); }); });
  F[":"] = [0x36]; F["."] = [0x40]; F[" "] = [0, 0]; F["−"] = F["-"];
  var SMALL = {}; "0:111,101,101,101,111 1:010,110,010,010,111 2:111,001,111,100,111 3:111,001,111,001,111 4:101,101,111,001,001 5:111,100,111,001,111 6:111,100,111,101,111 7:111,001,001,001,001 8:111,101,111,101,111 9:111,101,111,001,111"
    .split(" ").forEach(function (e) { SMALL[e[0]] = e.slice(2).split(","); });
  var glyphs = function (t) { return Array.from(String(t).toUpperCase()).map(function (c) { return F[c] || F[" "]; }); };
  var width = function (t) { return glyphs(t).reduce(function (s, g) { return s + g.length + 1; }, -1); };
  function board(cv, cols, rows, pitch) {
    var k = 2.5, c = cv.getContext("2d");
    cv.width = Math.round(cols * pitch * k); cv.height = Math.round(rows * pitch * k);
    cv.style.width = cols * pitch + "px"; cv.style.height = rows * pitch + "px"; c.scale(k, k);
    return function (x, y, col, r) { c.fillStyle = col; c.beginPath(); c.arc((x + .5) * pitch, (y + .5) * pitch, pitch * (r || .44), 0, 7); c.fill(); };
  }
  function write(d, t, x, y, col) { glyphs(t).forEach(function (g) { g.forEach(function (b, i) { for (var r = 0; r < 7; r++) if (b >> r & 1) d(x + i, y + r, col); }); x += g.length + 1; }); return x; }
  function unlit(d, cols, rows) { for (var x = 0; x < cols; x++) for (var y = 0; y < rows; y++) d(x, y, OFF, .3); }
  /* Lettering: data-t text, data-p pitch, data-c colour, data-w columns (the unlit lamps show), data-r a right-hand part. */
  function letter(cv) {
    var s = cv.dataset, p = +s.p || 2.2, w = +s.w || width(s.t), d = board(cv, w, 7, p), t = s.t;
    if (s.w) { var room = w - 2 - (s.r ? width(s.r) + 4 : 0); if (width(t) > room) { while (width(t + "..") > room) t = t.slice(0, -1); t += ".."; } unlit(d, w, 7); }
    write(d, t, s.w ? 1 : 0, 0, s.c || LIT);
    if (s.r) { var x = w - width(s.r) - 1, parts = s.r.split("/"); x = write(d, parts[0], x, 0, LIT); if (parts[1]) write(d, "/" + parts[1], x, 0, DIM); }
  }
  var ICONS = { drive: ["111111111", "100000001", "100000001", "100000101", "111111111"], phone: ["11111", "10001", "10001", "10001", "10101", "11111"] };
  function icon(cv) { var a = ICONS[cv.dataset.i], d = board(cv, a[0].length, a.length, 2.3); a.forEach(function (r, y) { Array.from(r).forEach(function (b, x) { if (b === "1") d(x, y, cv.dataset.c); }); }); }
  function meter(cv) { // share only here, share also elsewhere, other files
    var v = cv.dataset.m.split(","), n = 43, d = board(cv, n, 3, 3.2), a = +v[0], b = a + +v[1], o = b + +v[2];
    for (var x = 0; x < n; x++) for (var y = 0; y < 3; y++) { if (x < a) d(x, y, cv.dataset.c); else if (x < b) d(x, y, (x + y) % 2 ? "#4d86ff" : cv.dataset.c); else d(x, y, x < o ? "#7b817e" : TRACK, .3); }
  }
  function swatch(cv) { var d = board(cv, 6, 3, 3.4), c = cv.dataset.s.split(","); for (var x = 0; x < 6; x++) for (var y = 0; y < 3; y++) d(x, y, c[(y) % c.length], c[0] === TRACK ? .3 : .44); }
  function lamps(root) {
    root.querySelectorAll("canvas[data-t]").forEach(letter); root.querySelectorAll("canvas[data-i]").forEach(icon);
    root.querySelectorAll("canvas[data-m]").forEach(meter); root.querySelectorAll("canvas[data-s]").forEach(swatch);
  }
  var led = function (t, o) { o = o || {}; return '<canvas role="img" aria-label="' + t + (o.r ? " " + o.r : "") + '" data-t="' + t + '" data-p="' + (o.p || 2.2) + '"' + (o.c ? ' data-c="' + o.c + '"' : "") + (o.w ? ' data-w="' + o.w + '"' : "") + (o.r ? ' data-r="' + o.r + '"' : "") + "></canvas>"; };

  function ruler(cv, w, t, dur) {
    var p = 2.4, n = Math.floor(w / p), at = Math.round(t / dur * (n - 1)), key = n + "|" + at + "|" + dur;
    if (n < 30 || cv._k === key) return; cv._k = key;
    var d = board(cv, n, 14, p), per = (n - 1) / dur, x, y, i;
    for (x = 0; x < n; x++) { for (y = 0; y < 8; y++) d(x, y, OFF, .3); d(x, 7, x <= at ? LIT : TRACK, .42); }
    for (i = 0; i / 4 <= dur; i++) { x = Math.round(i / 4 * per); var h = i % 4 === 0 ? 5 : i % 2 === 0 ? 3 : 2; for (y = 1; y < h; y++) d(x, 7 - y, x <= at ? LIT : DIM);
      if (i % 4 === 0) (SMALL[i / 4] || []).forEach(function (r, j) { Array.from(r).forEach(function (b, q) { if (b === "1") d(Math.max(0, Math.min(n - 3, x - 1)) + q, 9 + j, DIM); }); }); }
    for (y = 0; y < 8; y++) d(at, y, TIME); if (at > 0) d(at - 1, 0, TIME); if (at < n - 1) d(at + 1, 0, TIME);
  }
  function track(cv, w, s, v) {
    var p = 3, n = Math.floor(w / p), d = board(cv, n, 2, p), f = (v - s.lo) / (s.hi - s.lo), at = Math.round(f * (n - 1)), mid = (n - 1) / 2, x;
    for (x = 0; x < n; x++) { var c = TRACK, on = false, u = x / (n - 1);
      if (s.ends) c = u < .5 ? mixc("#16333d", s.ends[0], 1 - u * 2) : mixc("#33261a", s.ends[1], u * 2 - 1); else if ((x >= mid && x <= at) || (x <= mid && x >= at)) { c = LIT; on = Math.abs(at - mid) > .5; if (!on) c = TRACK; }
      d(x, 0, c, on || s.ends ? .42 : .32); d(x, 1, c, on || s.ends ? .42 : .32); }
  }
  function mixc(a, b, t) { var h = function (c, i) { return parseInt(c.slice(1 + i * 2, 3 + i * 2), 16); }; return "rgb(" + [0, 1, 2].map(function (i) { return Math.round(h(a, i) + (h(b, i) - h(a, i)) * t); }) + ")"; }

  /* ---------- icons: the app's 20-point set ---------- */
  var IC = {
    grid: '<path class="fi" d="M3 3h6v6H3zM11 3h6v6h-6zM3 11h6v6H3zM11 11h6v6h-6z"/>', flag: '<path d="M5 18V3"/><path class="fi" d="M5 3h11l-3 4 3 4H5z"/>', no: '<path d="M4 4l12 12M16 4L4 16" stroke-width="2.6"/>',
    L: '<path d="M4 9a6.5 6.5 0 1 1 1.6 5.6"/><path class="ac" d="M3.6 4v5.2h5.2"/>', R: '<path d="M16 9a6.5 6.5 0 1 0-1.6 5.6"/><path class="ac" d="M16.4 4v5.2h-5.2"/>',
    still: '<path d="M2.5 4h15v12h-15z"/><path d="M3 14l4-4.5 3 3 2.5-2.5 4.5 4"/><circle class="fi" cx="13" cy="7.3" r="1.6"/>', proxy: '<path d="M2 3.5h13v9H2z"/><path class="fi" d="M10 9.500h8v6.500h-8z"/>',
    move: '<path d="M2.500 16V4.500h5l1.500 2h8.500V9"/><path d="M2.500 16h5"/><path stroke-width="2.300" d="M9.500 14h8M14.500 11l3 3-3 3"/>', copy: '<path d="M2.500 16V4.500h5l1.500 2h8.500V9"/><path d="M2.500 16h6"/><path stroke-width="2.300" d="M14 10.500v7M10.500 14h7"/>',
    look: '<circle cx="10" cy="7.200" r="4.400"/><circle cx="7" cy="12.300" r="4.400"/><circle class="ac" cx="13" cy="12.300" r="4.400"/>', big: '<path d="M3 8V3h5M17 12v5h-5"/><path class="ac" d="M11.500 8.500L17 3M12.500 3H17v4.500M8.500 11.500L3 17M7.500 17H3v-4.500"/>',
    undo: '<path d="M7 4L3 8l4 4"/><path d="M3.500 8H12a4.500 4.500 0 0 1 0 9H8"/>', keep: '<path d="M5 2.500h10V17l-5-4-5 4z"/>', find: '<circle cx="8.500" cy="8.500" r="5.500"/><path d="M12.700 12.700L17.500 17.500"/>',
    drop: '<path d="M11 5.500l3.500 3.500M12.200 7.300L4.500 15v1.500H6l7.700-7.700"/><path class="ac fi" d="M12.500 4.500l2-2 3 3-2 2z"/>', auto: '<path d="M3 17L10 10"/><path class="ac" d="M12.500 2v4M12.500 10v3M7.500 7.800h3M14.800 7.800h3.200"/>',
    split: '<circle cx="10" cy="10" r="7"/><path class="fi" d="M10 3a7 7 0 0 0 0 14z"/>', reset: '<path d="M3 6h14M3 14h14"/><circle class="ac fi" cx="10" cy="6" r="2.300"/><circle class="ac fi" cx="10" cy="14" r="2.300"/>',
    gcopy: '<path d="M2.500 6h8M2.500 14h8"/><circle class="fi" cx="5" cy="6" r="1.900"/><circle class="fi" cx="8" cy="14" r="1.900"/><path class="ac" d="M15.500 16V5M12.700 7.800L15.500 5l2.800 2.800"/>', gpaste: '<path d="M2.500 6h8M2.500 14h8"/><circle class="fi" cx="5" cy="6" r="1.900"/><circle class="fi" cx="8" cy="14" r="1.900"/><path class="ac" d="M15.500 4v11M12.700 12.200l2.800 2.800 2.800-2.800"/>',
    prev: '<path d="M12.500 4l-6 6 6 6"/>', next: '<path d="M7.500 4l6 6-6 6"/>', play: '<path class="fi" d="M5.500 2.500v15l12-7.500z"/>', pause: '<path class="fi" d="M4.500 3H8v14H4.500zM12 3h3.500v14H12z"/>', stop: '<path class="fi" d="M4.500 4.500h11v11h-11z"/>',
    out: '<path d="M11 6V3H2.500v14H11v-3"/><path d="M7 10h11M14.500 6.500L18 10l-3.500 3.500"/>', p2m: '<path d="M1.500 4h6v12h-6z"/><path d="M14 5.500h4.500v9H14"/><path d="M9.500 10h6M13 7.500l2.500 2.500-2.500 2.500"/>', trash: '<path d="M3 5.500h14M8 5V3h4v2M5 5.500l1 12h8l1-12M8.500 9v5M11.500 9v5"/>'
  };
  var I = function (n, z) { return '<svg class="i" width="' + (z || 18) + '" height="' + (z || 18) + '" viewBox="0 0 20 20" aria-hidden="true">' + IC[n] + "</svg>"; };
  var esc = function (s) { return String(s).replace(/[&<>"]/g, function (c) { return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]; }); };
  var key = function (act, inner, o) { o = o || {}; return '<button type="button" class="k ' + (o.c || "") + '" data-a="' + act + '"' + (o.al ? ' aria-label="' + o.al + '" title="' + o.al + '"' : "") + (o.on != null ? ' aria-pressed="' + !!o.on + '"' : "") + (o.off ? " disabled" : "") + ">" + inner + "</button>"; };

  /* ---------- what is in the library ---------- */
  var LOC = {
    archive: { name: "Archive", c: "#4d86ff", free: "3.1 TB", other: .68 }, travel: { name: "Travel SSD", c: "#ff7fb6", free: "212 GB", other: .86 },
    studio: { name: "Studio", c: "#d0a27c", free: "1.6 TB", other: .64 }, field: { name: "Field Card", c: "#9aa19e", offline: true }, phone: { name: "Galaxy S25", c: "#b27bff", free: "185 GB", phone: true }
  }, DRIVES = ["archive", "travel", "studio", "field"], LABELS = { red: "#ff6b66", orange: "#ff9d42", yellow: "#f2c94c", green: "#48d597", blue: "#4ea1ff", purple: "#a48cff" };
  var VIEWS = { evening: ["Evening", "Tag", function (c) { return c.tags.indexOf("evening") >= 0; }], five: ["Five stars", "Rating", function (c) { return c.rate === 5; }], tele: ["Telephoto", "Lens", function (c) { return c.mm > 100; }] };
  var LOOKS = [[0, "Standard", "Apple Log to Rec.709", "#b7aea2,#6c7b86,#3c4440,#c96d4e"], [1, "Warm Print", "Demo prints", "#d9b38a,#7f7a66,#4a3a2c,#d86a35"], [2, "Cool Print", "Demo prints", "#a9bccb,#5c7f99,#24343f,#b96a5f"], [3, "Bleach", "Demo prints", "#cfccc6,#7f8384,#272727,#a4776a"], [4, "Night Sodium", "Test looks", "#ffcf7a,#c98a34,#1d2a44,#e0792a"], [5, "Soft Matte", "Test looks", "#bdb6b0,#85898f,#55555a,#b98d7f"]];
  var DAY = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"], MON = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"];
  var when = function (c) { var m = c.at.match(/\d+/g).map(Number); return { y: m[0], m: m[1] - 1, d: m[2], t: c.at.slice(11), day: c.at.slice(0, 10), w: new Date(m[0], m[1] - 1, m[2]).getDay() }; };
  var SL = [
    { k: "t", n: "Temperature", lo: 2000, hi: 12000, def: AS.t, step: 50, ends: ["#12a5d6", "#e0a96a"], f: function (v) { return Math.round(v) + " K"; } }, { k: "tint", n: "Tint", lo: -150, hi: 150, def: AS.tint, step: 1, ends: ["#35a06c", "#d0458f"] },
    { k: "ev", n: "Exposure", lo: -4, hi: 4, def: 0, step: .05, f: function (v) { return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v).toFixed(2) + " EV"; } }, { k: "con", n: "Contrast" }, { k: "hi", n: "Highlights" }, { k: "sh", n: "Shadows" }, { k: "wh", n: "Whites" }, { k: "bl", n: "Blacks" },
    { k: "cla", n: "Clarity" }, { k: "vib", n: "Vibrance" }, { k: "sat", n: "Saturation" }];
  SL.forEach(function (s) { if (s.lo == null) { s.lo = -100; s.hi = 100; s.def = 0; s.step = 1; } s.f = s.f || function (v) { v = Math.round(v); return (v > 0 ? "+" : v < 0 ? "−" : "") + Math.abs(v); }; });
  var SLK = {}; SL.forEach(function (s) { SLK[s.k] = s; });
  var tc = function (t, fps) { var f = Math.floor(t * (fps || 24) + .01), p = function (n) { return String(n).padStart(2, "0"); }; return "00:" + p(Math.floor(f / 1440) % 60) + ":" + p(Math.floor(f / 24) % 60) + ":" + p(f % 24); };
  var stars = function (n) { return "★★★★★".slice(0, n); };

  /* ---------- one demo ---------- */
  function App(host) {
    var a = this, kind = host.dataset.demo;
    a.host = host; a.kind = kind;
    a.clips = CLIPS.map(function (c) { return Object.assign({ flag: 0, rate: 0, label: "", note: "", rot: 0 }, c, { tags: (c.tags || "").split(" ").filter(Boolean), g: Object.assign({}, c.g), offline: c.loc === "field" }); });
    a.s = { page: "lib", view: kind === "list" ? "list" : kind === "cal" ? "cal" : "grid", loc: kind === "phone" ? "phone" : kind === "cal" ? "all" : "studio", q: "", flag: 0, min: 0, fmt: 0, sort: "at", asc: false, cols: kind === "phone" ? 3 : 4, pg: 0, log: false, look: 0, sheet: "", tab: "develop", zoom: 1, month: [2025, 11], day: "2025-12-27", off: false };
    a.sel = kind === "cal" ? [] : kind === "phone" ? [] : [kind === "cull" ? 1 : 9]; a.cur = a.sel[0] || 0; a.undo = []; a.clipboard = null;
    if (kind === "phone") { a.clips.filter(function (c) { return c.loc === "phone"; }).forEach(function (c, i) { c.flag = [1, 0, 1, 0, 1, 0, -1, 0][i]; }); a.sel = a.list().filter(function (c) { return c.flag === 1; }).map(function (c) { return c.id; }); a.cur = a.sel[0]; }
    if (kind === "cull") a.list().forEach(function (c) { c.flag = 0; });
    if (kind === "develop") a.s.page = "view";
    a.pic = new P.Pic(function () { a.clock(); });
    host.textContent = ""; host.classList.add("on");
    var el = a.el = document.createElement("div");
    el.className = "mc"; el.tabIndex = -1; host.appendChild(el);
    el.setAttribute("role", "group"); el.setAttribute("aria-label", "Working demo of MCVault");
    el.addEventListener("click", function (e) { a.click(e); });
    el.addEventListener("dblclick", function (e) { var t = e.target.closest("[data-clip]"), s = e.target.closest("[data-sl]"); if (s) a.slide(s.dataset.sl, SLK[s.dataset.sl].def); else if (t && a.s.loc !== "phone") { a.s.page = "view"; a.render(); } });
    el.addEventListener("keydown", function (e) { a.keydown(e); });
    el.addEventListener("pointerdown", function (e) { a.down(e); });
    el.addEventListener("input", function (e) { if (e.target.dataset.in === "q") { a.s.q = e.target.value; a.s.pg = 0; a.main(); a.lines(); } });
    new ResizeObserver(function () { a.fit(); }).observe(host);
    a.fit(true);
  }
  var A = App.prototype;

  A.fit = function (first) {
    var w = this.host.clientWidth, mode = this.kind === "looks" ? "looks" : w < 760 ? "compact" : w < 1180 ? "mid" : "full", was = this.mode, z;
    if (!w || (!first && w === this.w)) return;
    this.w = w; this.mode = mode; this.W = mode === "full" ? 1600 : mode === "mid" ? 1200 : w; this.H = mode === "full" ? 1000 : mode === "mid" ? 900 : 0;
    this.compact = mode === "compact"; z = this.z = this.H ? w / this.W : 1;
    this.el.className = "mc " + mode; this.el.style.width = this.W + "px"; this.el.style.height = this.H ? this.H + "px" : ""; this.el.style.transform = this.H ? "scale(" + z + ")" : "";
    this.host.style.height = this.H ? this.H * z + "px" : "auto";
    if (first || was !== mode || !this.H) this.render();
  };
  A.get = function (id) { return this.clips.find(function (c) { return c.id === id; }); };
  A.at = function (loc) { return this.clips.filter(function (c) { return loc === "all" ? c.loc !== "phone" : c.loc === loc || c.also === loc; }); };
  A.scope = function () {
    var l = this.s.loc;
    if (VIEWS[l]) return this.at("all").filter(VIEWS[l][2]);
    return l === "picks" ? this.at("all").filter(function (c) { return c.flag === 1; }) : this.at(l);
  };
  A.list = function () {
    var s = this.s, q = s.q.trim().toLowerCase(), k = s.sort;
    return this.scope().filter(function (c) {
      return (!s.flag || c.flag === (s.flag === 3 ? 0 : s.flag === 2 ? -1 : 1)) && c.rate >= s.min && (!s.fmt || c.mm === s.fmt) && (!s.only || c.at.slice(0, 10) === s.only) &&
        (!q || (c.file + " " + c.mm + "mm " + c.tags.join(" ") + " " + c.note + " " + LOC[c.loc].name).toLowerCase().indexOf(q) >= 0);
    }).sort(function (x, y) { var a = k === "file" ? x.file : x[k], b = k === "file" ? y.file : y[k]; return (a < b ? -1 : a > b ? 1 : 0) * (s.asc ? 1 : -1); });
  };
  A.title = function () { var l = this.s.loc; return l === "all" ? ["All clips", LIT] : l === "picks" ? ["Picks", "#48d597"] : VIEWS[l] ? [VIEWS[l][0], LIT] : [LOC[l].name, LOC[l].c]; };
  A.say = function (t) { var m = this.el.querySelector(".msg"), a = this; if (!m) return; m.textContent = t; m.classList.add("on"); clearTimeout(this.tm); this.tm = setTimeout(function () { m.classList.remove("on"); }, 5000); };

  /* ---------- drawing ---------- */
  A.render = function () {
    var a = this, s = a.s, f = document.activeElement, keep = f && a.el.contains(f) && f.dataset.a, cls = a.el.className.split(" ").slice(0, 2).join(" "), list, h;
    a.pic.el.remove();
    if (a.kind === "looks") h = a.looksDemo(); else if (s.page === "view") h = a.viewer(); else h = a.library();
    a.el.innerHTML = h + '<div class="msg" role="status" aria-live="polite"></div>'; a.el.className = cls + (s.page === "view" ? " viewing" : "");
    lamps(a.el); a.place(); a.lines(); a.measure();
    if (keep) { list = a.el.querySelector('[data-a="' + CSS.escape(keep) + '"]'); if (list) list.focus({ preventScroll: true }); }
  };
  A.place = function () { // put the one live picture where this screen wants it
    var a = this, slot = a.el.querySelector(".slot"), c = a.get(a.cur), s = a.s;
    if (!slot) { a.pic.v.pause(); return; }
    slot.prepend(a.pic.el);
    a.pic.load(c || null, s.page === "view" || a.kind === "looks"); a.paintPic();
    a.pic.el.style.transform = c && c.rot ? "rotate(" + c.rot + "deg)" + (c.rot % 180 ? " scale(.75)" : "") : "";
    if (c) a.pic.img.alt = "Frame from " + c.file;
    a.clock();
  };
  A.paintPic = function () { var c = this.get(this.cur); this.pic.set(this.before ? {} : c && c.g, this.s.log, this.s.look); };
  A.measure = function () { var a = this; a.el.querySelectorAll("[data-sl]").forEach(function (e) { a.slider(e); }); };
  A.slider = function (e) {
    var s = SLK[e.dataset.sl], g = this.get(this.cur).g, v = g[s.k] == null ? s.def : g[s.k], w = e.querySelector(".tr").clientWidth, cv = e.querySelector("output canvas"), f = (v - s.lo) / (s.hi - s.lo);
    track(e.querySelector(".tr canvas"), w, s, v); e.querySelector(".th").style.left = f * 100 + "%";
    cv.dataset.t = s.f(v); cv.dataset.c = v === s.def ? DIM : LIT; letter(cv);
    e.setAttribute("aria-valuenow", Math.round(v * 100) / 100); e.setAttribute("aria-valuetext", s.f(v));
  };
  A.clock = function () {
    var a = this, c = a.get(a.cur), t = a.pic.v.readyState ? a.pic.v.currentTime : 0, r = a.el.querySelector(".ruler"), k = a.el.querySelector("[data-tc]"), b = a.el.querySelector('[data-a="play"]'), on = !a.pic.v.paused, o = a.el.querySelector(".otc");
    if (!c) return;
    if (k) { var x = tc(t); if (k._t !== x) { k._t = x; var p = +k.dataset.tc, n = Math.floor(k.parentNode.clientWidth / p) - 4, d = board(k, Math.max(n, width(x)), 7, p); unlit(d, n, 7); write(d, x, 0, 0, LIT); k.setAttribute("aria-label", x); } }
    if (r) { ruler(r.querySelector("canvas"), r.clientWidth - 16, t, c.s); r.setAttribute("aria-valuenow", t.toFixed(2)); r.setAttribute("aria-valuetext", tc(t)); }
    if (o) o.textContent = tc(t);
    if (b && b._on !== on) { b._on = on; b.innerHTML = I(on ? "pause" : "play", 17); b.classList.toggle("lit", on); b.setAttribute("aria-label", on ? "Pause" : "Play"); }
  };

  A.library = function () {
    var s = this.s, t = this.title(), all = this.at("all").length, n = this.list().length, phone = s.loc === "phone", w = this.compact ? Math.floor((this.W - 30) / 2.3) : 116, tabs = phone ? ["grid"] : ["grid", "list", "cal"];
    var top = '<header class="bar"><h4 class="scr ttl">' + led(t[0].toUpperCase(), { p: this.compact ? 2.3 : 2.6, c: t[1], w: w, r: phone ? String(n) : n + "/" + all }) + "</h4>" +
      (phone ? "" : '<div class="scr vp" role="radiogroup" aria-label="View">' + tabs.map(function (v) { return '<button type="button" role="radio" aria-checked="' + (s.view === v) + '" data-a="view:' + v + '" aria-label="' + { grid: "Grid", list: "List", cal: "Calendar" }[v] + '">' + led(v.toUpperCase(), { p: 2.2, c: s.view === v ? LIT : DIM }) + "</button>"; }).join("") + "</div>") +
      (this.compact ? "" : '<label class="well find">' + I("find", 16) + '<input data-in="q" type="search" placeholder="File, lens, tag, drive" aria-label="Search the demo library" value="' + esc(s.q) + '"></label>' + key("sheet:looks", I("look", 18) + "<b>" + LOOKS[s.look][1] + "</b>", { c: "lk" })) + "</header>";
    return top + (this.compact ? this.chips() : '<nav class="side" aria-label="Library">' + this.sidebar() + "</nav>") + '<div class="main">' + this.mainHTML() + '</div><aside class="insp" aria-label="Inspector">' + this.inspector() + "</aside>" + '<svg class="lines" aria-hidden="true"></svg>' + this.sheet();
  };
  A.chips = function () {
    var a = this, s = a.s;
    return '<div class="chips">' + ["all", "picks"].concat(DRIVES, "phone").map(function (l) { var o = LOC[l]; return '<button type="button" data-a="loc:' + l + '" aria-pressed="' + (s.loc === l) + '" style="--c:' + (o ? o.c : l === "picks" ? "#48d597" : "#ecedeb") + '">' + (o ? o.name : l === "all" ? "All clips" : "Picks") + " <i>" + (l === "picks" ? a.at("all").filter(function (c) { return c.flag === 1; }).length : a.at(l).length) + "</i></button>"; }).join("") + "</div>";
  };
  A.sidebar = function () {
    var a = this, s = a.s, all = a.at("all"), row = function (l, ic, n, v) { return '<button type="button" class="row" data-a="loc:' + l + '" aria-current="' + (s.loc === l) + '">' + ic + "<span>" + n + "</span>" + v + "</button>"; };
    var h = '<div class="scr grp">' + row("all", I("grid", 15), "All clips", led(all.length)) + row("picks", '<em class="gr">' + I("flag", 15) + "</em>", "Picks", led(all.filter(function (c) { return c.flag === 1; }).length)) + "</div>";
    h += '<h5>Saved views</h5><div class="scr grp">' + Object.keys(VIEWS).map(function (v) { return row(v, I("keep", 15), VIEWS[v][0], "<small>" + VIEWS[v][1] + "</small>"); }).join("") + "</div>";
    h += '<h5>Locations</h5><div class="scr grp locs">' + DRIVES.concat("phone").map(function (l) {
      var o = LOC[l], cs = a.at(l), both = cs.filter(function (c) { return c.also; }).length, on = s.loc === l, sub = o.offline ? "Not connected" : o.phone ? cs.length ? cs.length + " new, by cable" : "Everything is copied" : o.free + " free";
      var m = o.offline ? "" : '<canvas class="mt" aria-hidden="true" data-m="' + (o.phone ? Math.round(cs.length / 8 * 43) + ",0,0" : Math.max(2, Math.round((cs.length - both) / 5)) + "," + (both ? 2 : 0) + "," + Math.round(o.other * 43)) + '" data-c="' + o.c + '"></canvas>';
      var x = on && !o.offline ? '<span class="more">' + (o.phone ? [["New", cs.length, o.c], ["Free", o.free, TRACK]] : [["Only here", cs.length - both, o.c], [l === "archive" ? "Also on Studio" : "Also on Archive", both, o.c + "," + (l === "archive" ? LOC.studio.c : LOC.archive.c)], ["Free", o.free, TRACK]]).map(function (r) { return '<span><canvas data-s="' + r[2] + '" aria-hidden="true"></canvas>' + r[0] + "<b>" + r[1] + "</b></span>"; }).join("") + "</span>" : "";
      return '<button type="button" class="row loc' + (o.offline ? " off" : "") + '" style="--c:' + o.c + '" data-a="loc:' + l + '" data-st="' + l + '" aria-current="' + on + '"><canvas data-i="' + (o.phone ? "phone" : "drive") + '" data-c="' + o.c + '" aria-hidden="true"></canvas><span>' + o.name + "</span>" + led((o.phone ? "+" : "") + cs.length, o.offline ? { c: DIM } : 0) + m + "<small>" + sub + "</small>" + x + "</button>";
    }).join("") + "</div>";
    return h;
  };
  A.main = function () { var m = this.el.querySelector(".main"), f = document.activeElement, keep = f && m.contains(f) && f.dataset.a, t = this.el.querySelector(".ttl canvas"), e; if (!m) return; m.innerHTML = this.mainHTML(); lamps(m); if (t && this.s.loc !== "phone") { t.dataset.r = this.list().length + "/" + this.at("all").length; letter(t); } if (keep) { e = m.querySelector('[data-a="' + CSS.escape(keep) + '"]'); if (e) e.focus({ preventScroll: true }); } };
  A.mainHTML = function () {
    var a = this, s = a.s, list = a.list(), cyc = function (act, n, v, on) { return '<button type="button" data-a="' + act + '" class="' + (on ? "on" : "") + '">' + n + " <b>" + v + "</b></button>"; };
    var fl = ["ANY", "PICKS", "REJECTS", "NONE"][s.flag], bar, body, foot, per, pages, show;
    if (s.view === "cal" && s.loc !== "phone") return a.calendar();
    bar = '<div class="filt">' + cyc("f:flag", "FLAG", fl, s.flag) + (s.loc === "phone" ? '<button type="button" data-a="all">SELECT ALL</button>' : cyc("f:min", "RATING", s.min ? stars(s.min) + (s.min < 5 ? "+" : "") : "ANY", s.min) + cyc("f:fmt", "LENS", s.fmt ? s.fmt + " MM" : "ALL", s.fmt) + (s.only ? '<button type="button" class="on" data-a="only">DAY <b>' + s.only.slice(8) + " " + MON[+s.only.slice(5, 7) - 1].slice(0, 3).toUpperCase() + " ×</b></button>" : "")) +
      '<span class="sp"></span>' + cyc("sort", "SORT", (s.sort === "at" ? "SHOT" : s.sort === "s" ? "LENGTH" : s.sort === "gb" ? "SIZE" : s.sort.toUpperCase()) + (s.asc ? " ↑" : " ↓")) + "</div>";
    var h = a.H ? a.H - 74 - 66 - 58 : 0, w = a.H ? a.W - 250 - 344 - 22 : a.W - 16;
    if (s.view === "list" && s.loc !== "phone") {
      per = a.H ? Math.floor((h - 34) / 46) : 5; pages = Math.max(1, Math.ceil(list.length / per)); s.pg = Math.min(s.pg, pages - 1); show = list.slice(s.pg * per, s.pg * per + per);
      var cols = [["file", "FILE"], ["at", "SHOT"], ["s", "DUR"], ["iso", "ISO"], ["sh", "SHUTTER"], ["mm", "LENS"], ["gb", "SIZE"]];
      body = '<div class="tb"><div class="hd"><span></span>' + cols.map(function (c) { return '<button type="button" class="c-' + c[0] + (s.sort === c[0] ? " on" : "") + '" data-a="by:' + c[0] + '">' + c[1] + (s.sort === c[0] ? s.asc ? " ↑" : " ↓" : "") + "</button>"; }).join("") + "</div>" + show.map(function (c) {
        var d = when(c), on = a.sel.indexOf(c.id) >= 0;
        return '<button type="button" class="tr1' + (on ? " on" : "") + '" data-a="clip:' + c.id + '" data-clip="' + c.id + '" aria-pressed="' + on + '"><img src="' + P.BASE + c.id + '.webp" alt="" loading="lazy"><span class="c-file">' + a.dots(c) + "<u>" + c.file + "</u>" + a.badge(c) + "<small>" + stars(c.rate) + "</small></span><span class=c-at>" + d.d + " " + MON[d.m].slice(0, 3) + " " + d.t.slice(0, 5) + '</span><span class="c-s">' + c.s.toFixed(1) + ' s</span><span class="c-iso">' + c.iso + '</span><span class="c-sh">1/' + c.sh + '</span><span class="c-mm">' + c.mm + ' mm</span><span class="c-gb">' + c.gb.toFixed(2) + " GB</span></button>";
      }).join("") + "</div>";
    } else {
      var cn = a.H ? Math.max(a.mode === "mid" ? 2 : 3, s.cols - (a.mode === "mid" ? 1 : 0)) : 2, rows = a.H ? Math.max(1, Math.round(h / ((w / cn) * .75))) : 3; per = cn * rows; pages = Math.max(1, Math.ceil(list.length / per)); s.pg = Math.min(s.pg, pages - 1); show = list.slice(s.pg * per, s.pg * per + per);
      body = '<div class="gr1" style="grid-template-columns:repeat(' + cn + ",1fr);" + (a.H ? "height:" + h + "px;grid-template-rows:repeat(" + rows + ',1fr)"' : '"') + ">" + show.map(function (c) { return a.tile(c); }).join("") + "</div>";
    }
    if (!list.length) body = '<div class="none" style="height:' + (h || 200) + 'px"><p>' + (s.loc === "phone" ? "Everything is off the phone." : "No clips match.") + "</p>" + (s.loc === "phone" ? key("loc:travel", "Show them on Travel SSD") : key("clear", "Clear filters")) + "</div>";
    foot = '<div class="filt foot"><span><b>' + list.length + "</b> " + (s.loc === "phone" ? "ON PHONE" : "OF " + a.at("all").length) + "</span>" + (a.compact ? "" : "<span>" + list.reduce(function (t, c) { return t + c.gb; }, 0).toFixed(1) + " GB</span>") +
      (pages > 1 ? '<span class="pg"><button type="button" data-a="pg:-1" aria-label="Previous page"' + (s.pg ? "" : " disabled") + ">‹</button><b>" + (s.pg * per + 1) + "–" + Math.min(list.length, s.pg * per + per) + '</b><button type="button" data-a="pg:1" aria-label="Next page"' + (s.pg < pages - 1 ? "" : " disabled") + ">›</button></span>" : "") +
      "<span>" + (a.sel.length ? "<b>" + a.sel.length + "</b> SELECTED" : "NONE SELECTED") + '</span><span class="sp"></span>' + (a.undo.length ? '<button type="button" data-a="undo">UNDO ' + a.undo[a.undo.length - 1].n + "</button>" : "") + (s.view === "grid" && a.H ? '<label class="sz">SIZE <input type="range" min="3" max="6" step="1" value="' + (9 - s.cols) + '" data-size aria-label="Picture size"></label>' : "") + "</div>";
    return bar + body + foot;
  };
  A.dots = function (c) { return '<span class="dts">' + (c.label ? '<i class="sq" style="--c:' + LABELS[c.label] + '"></i>' : "") + '<i style="--c:' + LOC[c.loc].c + '"' + (c.offline ? ' class="ho"' : "") + "></i>" + (c.also ? '<i style="--c:' + LOC[c.also].c + '"></i>' : "") + "</span>"; };
  A.badge = function (c) { return c.flag === 1 ? '<em class="bd p" role="img" aria-label="Pick">' + I("flag", 12) + "</em>" : c.flag === -1 ? '<em class="bd x" role="img" aria-label="Reject">' + I("no", 11) + "</em>" : ""; };
  A.tile = function (c) {
    var on = this.sel.indexOf(c.id) >= 0;
    return '<button type="button" class="tile' + (on ? " on" : "") + (this.cur === c.id && on ? " cur" : "") + (c.flag === -1 ? " rej" : "") + (c.loc === "phone" && !on ? " dull" : "") + '" data-a="clip:' + c.id + '" data-clip="' + c.id + '" aria-pressed="' + on + '" aria-label="' + c.file + '"><img src="' + P.BASE + c.id + '.webp" alt="" loading="lazy" draggable="false"><span class="ov">' + this.dots(c) + "<b>MCRAW</b><small>" + stars(c.rate) + '</small><span class="sp"></span>' + (c.loc === "phone" ? "" : "<b>" + c.s.toFixed(1) + " s</b>") + this.badge(c) + "</span>" +
      (this.cur === c.id && on ? '<span class="nm"><b>' + c.file + "</b><br>" + (c.loc === "phone" ? c.gb + " GB · " + when(c).t.slice(0, 5) : "24.00 FPS · " + c.fr + " FR · " + c.mm + " MM") + "</span>" : "") + "</button>";
  };
  A.calendar = function () {
    var a = this, s = a.s, y = s.month[0], m = s.month[1], first = new Date(y, m, 1).getDay(), n = new Date(y, m + 1, 0).getDate(), by = {}, cells = "", p = function (v) { return String(v).padStart(2, "0"); }, all = a.scope(), cnt = 0;
    all.forEach(function (c) { var d = c.at.slice(0, 10); (by[d] = by[d] || []).push(c); });
    for (var i = 0; i < first; i++) cells += "<span></span>";
    for (var d = 1; d <= n; d++) { var k = y + "-" + p(m + 1) + "-" + p(d), cs = by[k]; if (cs) cnt += cs.length;
      cells += cs ? '<button type="button" class="day' + (s.day === k ? " on" : "") + '" data-a="day:' + k + '" aria-pressed="' + (s.day === k) + '" aria-label="' + d + " " + MON[m] + ", " + cs.length + ' clips"><b>' + d + '</b><i style="--c:' + LOC[cs[0].loc].c + '">' + LOC[cs[0].loc].name + "</i><small>" + cs.length + " CLIPS</small></button>" : '<span class="day mt0"><b>' + d + "</b></span>"; }
    var dc = by[s.day] || [], w = dc[0] && when(dc[0]), ds = Object.keys(by).filter(function (k) { return k.indexOf(y + "-" + p(m + 1)) === 0; }).length;
    return '<div class="filt"><button type="button" data-a="mon:-1" aria-label="Previous month">‹</button><b>' + MON[m].slice(0, 3).toUpperCase() + " " + y + '</b><button type="button" data-a="mon:1" aria-label="Next month">›</button><span class="sp"></span><span>' + (a.compact ? "" : "<b>" + ds + "</b> SHOOTING DAYS · ") + "<b>" + cnt + '</b> CLIPS</span></div><div class="cal"><div class="wk">' + DAY.map(function (x) { return "<span>" + x.slice(0, 3).toUpperCase() + "</span>"; }).join("") + '</div><div class="dys">' + cells + "</div></div>" +
      '<div class="scr dayb">' + (dc.length ? "<div><h4>" + DAY[w.w] + " <span>" + w.d + " " + MON[w.m] + " " + w.y + '</span></h4><span class="sp"></span>' + key("show:grid", I("grid", 14) + "<b>Show in grid</b>") + key("show:list", "<b>List</b>") + '</div><div class="strip">' + dc.slice(0, a.compact ? 3 : 4).map(function (c) { return a.tile(c); }).join("") + "</div>" : "<p>Pick a shooting day to see its clips.</p>") + "</div>";
  };

  /* ---------- the inspector ---------- */
  A.inspector = function () {
    var a = this, s = a.s, c = a.get(a.cur), n = a.sel.length, chosen = a.chosen();
    if (!n || !c) return s.view === "cal" && s.loc !== "phone" ? a.dayInfo() : a.empty();
    var all = function (f) { return chosen.every(f); }, ph = c.loc === "phone", play = !c.offline, same = all(function (x) { return x.rate === c.rate; }), d = when(c);
    var h = '<div class="slot pv"><span class="tl">MCRAW · ' + c.mm + ' MM</span><span class="tr0">' + (ph ? "ON THE PHONE" : c.offline ? "NOT CONNECTED" : "24.00 FPS") + '</span><span class="bl otc">00:00:00:00</span><span class="br">' + (ph ? c.gb + " GB" : "ISO " + c.iso) + "</span></div>";
    h += '<div class="scr ruler" data-ruler tabindex="0" role="slider" aria-label="Position in the clip" aria-valuemin="0" aria-valuemax="' + c.s + '"><canvas aria-hidden="true"></canvas></div>';
    h += '<div class="tp">' + key("play", I("play", 17), { c: "ro time", al: "Play", off: !play }) + key("stop", I("stop", 14), { c: "ro", al: "Stop", off: !play }) + '<span class="sp"></span><span class="sw">' + [["1", "LOG"], ["", "709"]].map(function (x) { return '<button type="button" data-a="log:' + x[0] + '" aria-pressed="' + (s.log === !!x[0]) + '">' + x[1] + "</button>"; }).join("") + "</span>" + (ph ? "" : key("open", I("big", 17), { al: "Open the large viewer" })) + "</div>";
    h += n > 1 ? '<h4 class="nm1">' + n + " clips <span>of " + a.list().length + " shown</span></h4>" : '<h4 class="nm1">' + c.file + "<span>.mcraw</span></h4>";
    h += '<div class="scr rd"><div><canvas data-tc="3.1" role="img"></canvas></div><dl>' + (n > 1 ? [[n, "CLIPS"], [chosen.reduce(function (t, x) { return t + x.fr; }, 0), "FRAMES"], [chosen.reduce(function (t, x) { return t + x.s; }, 0).toFixed(1), "SECONDS"]] : [["24.00", "FPS"], [c.iso, "ISO"], [c.mm, "LENS MM"], [c.s.toFixed(1), "SECONDS"]]).map(function (x) { return "<div><dd>" + led(x[0], { p: 2.1 }) + "</dd><dt>" + x[1] + "</dt></div>"; }).join("") + "</dl></div>";
    h += '<div class="pl"><i style="--c:' + LOC[c.loc].c + '"></i>' + LOC[c.loc].name + (c.also && n === 1 ? '<u style="background:linear-gradient(90deg,' + LOC[c.loc].c + " 50%," + LOC[c.also].c + ' 50%)"></u><i style="--c:' + LOC[c.also].c + '"></i>' + LOC[c.also].name : "<span>" + (n > 1 ? "" : ph ? "Not copied yet" : "Only copy") + "</span>") + "</div>";
    if (!ph) h += '<div class="rt"><span class="st" role="group" aria-label="Rating">' + [1, 2, 3, 4, 5].map(function (i) { return '<button type="button" data-a="rate:' + i + '" aria-label="' + i + ' stars" aria-pressed="' + (same && c.rate >= i) + '">★</button>'; }).join("") + '</span><span class="lb" role="group" aria-label="Colour label">' + Object.keys(LABELS).map(function (l) { return '<button type="button" data-a="label:' + l + '" aria-label="' + l + ' label" aria-pressed="' + all(function (x) { return x.label === l; }) + '" style="--c:' + LABELS[l] + '"></button>'; }).join("") + "</span></div>";
    h += '<div class="px">' + key("pick", I("flag", 17) + "<b>Pick</b>", { c: "pk", al: "Pick (P)", on: all(function (x) { return x.flag === 1; }) }) + key("reject", I("no", 15) + "<b>Reject</b>", { c: "rj", al: "Reject (X)", on: all(function (x) { return x.flag === -1; }) }) + "</div>";
    if (ph) return h + a.phoneKeys();
    h += '<div class="tg">' + (n > 1 ? "" : c.tags.map(function (t) { return '<button type="button" data-a="untag:' + esc(t) + '" aria-label="Remove the tag ' + esc(t) + '">' + esc(t) + " ×</button>"; }).join("")) + '<input class="well" data-in="tag" placeholder="Add a tag" aria-label="Add a tag" maxlength="20"></div>';
    h += '<div class="tl1">' + key("rot:-90", I("L", 18), { al: "Rotate left" }) + key("rot:90", I("R", 18), { al: "Rotate right" }) + '<span class="scr tls">' + key("still", I("still", 18), { c: "ti", al: "Save this frame as a still" }) + key("proxy", I("proxy", 18), { c: "ti v", al: "Make a proxy" }) + key("move", I("move", 18), { c: "ti r", al: "Move to another drive", off: c.offline }) + key("copy", I("copy", 18), { c: "ti g", al: "Copy to another drive", off: c.offline }) + "</span></div>";
    if (n === 1) h += '<dl class="scr info">' + [["SHOT", DAY[d.w].slice(0, 3) + " " + d.d + " " + MON[d.m].slice(0, 3) + " " + d.y + " · " + d.t], ["SENSOR", c.res], ["FRAMES", c.fr], ["SHUTTER", "1/" + c.sh + " s"], ["APERTURE", "f/" + c.f], ["SIZE", c.gb.toFixed(2) + " GB"]].map(function (r) { return "<dt>" + r[0] + "</dt><dd>" + r[1] + "</dd>"; }).join("") + "</dl>";
    return h + '<div class="send">' + key("sheet:send", I("out", 24) + "<b>" + (n > 1 ? "Resolve · " + n : "Resolve") + "</b>", { c: "go", al: "Send to Resolve", off: c.offline }) + "</div>";
  };
  A.chosen = function () { var a = this; return a.sel.map(function (i) { return a.get(i); }).filter(Boolean); };
  A.empty = function () {
    var a = this, max = Math.max.apply(null, DRIVES.map(function (l) { return a.at(l).length; }));
    return '<div class="pv"><span class="tl">NO CLIP</span></div><h4 class="nt">Nothing selected</h4><p>Click a clip to review, rate and flag it. Click it again to clear.</p>' + '<h6>Clips per drive</h6><div class="wh">' + DRIVES.map(function (l) { var n = a.at(l).length, o = LOC[l]; return '<div style="--c:' + o.c + ";--n:" + n / max + '"><span>' + o.name + "</span><b>" + n + "</b><i></i></div>"; }).join("") + "</div>" + (a.s.loc === "phone" ? a.phoneKeys() : "");
  };
  A.dayInfo = function () {
    var a = this, cs = a.scope().filter(function (c) { return c.at.slice(0, 10) === a.s.day; }).sort(function (x, y) { return x.at < y.at ? -1 : 1; }), w = cs[0] && when(cs[0]), u = function (f) { return Array.from(new Set(cs.map(f))).join(" · "); };
    if (!w) return '<h4 class="nt">No day chosen</h4><p>Only days with footage fill the calendar.</p>';
    return '<h6>' + DAY[w.w] + " " + w.d + " " + MON[w.m] + " " + w.y + '</h6><h4 class="nt">' + cs.length + " clips</h4>" + '<div class="scr rd"><dl>' + [[cs.length, "CLIPS"], [cs.reduce(function (t, c) { return t + c.fr; }, 0), "FRAMES"], [cs.reduce(function (t, c) { return t + c.s; }, 0).toFixed(1), "SECONDS"]].map(function (x) { return "<div><dd>" + led(x[0], { p: 2.1 }) + "</dd><dt>" + x[1] + "</dt></div>"; }).join("") + '</dl></div><dl class="scr info">' +
      [["TIME", w.t.slice(0, 5) + " to " + when(cs[cs.length - 1]).t.slice(0, 5)], ["SIZE", cs.reduce(function (t, c) { return t + c.gb; }, 0).toFixed(1) + " GB"], ["DRIVE", u(function (c) { return LOC[c.loc].name; })], ["LENSES", u(function (c) { return c.mm + " mm"; })], ["RATED", cs.filter(function (c) { return c.rate; }).length], ["PICKS", cs.filter(function (c) { return c.flag === 1; }).length], ["REJECTS", cs.filter(function (c) { return c.flag === -1; }).length]].map(function (r) { return "<dt>" + r[0] + "</dt><dd>" + r[1] + "</dd>"; }).join("") + '</dl><div class="px">' + key("show:list", "<b>Show in list</b>") + key("show:grid", "<b>In grid</b>") + "</div>";
  };
  A.phoneKeys = function () {
    var a = this, s = a.s, ph = a.at("phone"), pk = ph.filter(function (c) { return c.flag === 1; }).length, rj = ph.filter(function (c) { return c.flag === -1; }).length, ch = a.chosen(), n = ch.length, gb = ch.reduce(function (t, c) { return t + c.gb; }, 0).toFixed(2), j = a.job;
    var h = '<h6>Destination</h6><div class="scr ds"><canvas data-i="drive" data-c="' + LOC.travel.c + '" aria-hidden="true"></canvas><span><b>Travel SSD</b><small>Folder 20260103, filed by shooting day</small></span><em>' + (n ? "+" + n : "") + "</em></div>";
    if (j) return h + '<div class="scr job" role="progressbar" aria-label="Copying" aria-valuemin="0" aria-valuemax="' + j.n + '"><canvas class="jb"></canvas><b></b><i><u></u></i></div>';
    return h + '<div class="px sm">' + key("selpick", I("flag", 13) + "<b>Select " + pk + (pk === 1 ? " pick" : " picks") + "</b>", { c: "gr", off: !pk }) + key("selrej", I("no", 12) + "<b>Select " + rj + (rj === 1 ? " reject" : " rejects") + "</b>", { c: "re", off: !rj }) + '</div><div class="scr sw2">' + [["", "copy", "Copy"], ["1", "move", "Offload"]].map(function (x) { return '<button type="button" data-a="off:' + x[0] + '" aria-pressed="' + (s.off === !!x[0]) + '">' + I(x[1], 16) + x[2] + "</button>"; }).join("") + "</div><p>" + (s.off ? "Each clip is deleted from the phone only after its copy is checked." : "The phone is left as it is.") + '</p><div class="send">' + key("run", I("p2m", 22) + "<b>" + (n ? (s.off ? "Offload " : "Copy ") + n + (n > 1 ? " clips" : " clip") + "<small>" + gb + " GB</small>" : "Choose clips to copy") + "</b>", { c: "go", off: !n }) + "</div>";
  };
  A.run = function () {
    var a = this, ids = a.sel.slice(), n = ids.length, t0 = performance.now(), dur = 900 * n + 600, off = a.s.off;
    a.job = { n: n }; a.pic.v.pause(); a.side(); a.insp();
    (function step(t) {
      if (!a.job) return;
      var p = Math.min(1, Math.max(0, (t - t0) / dur)), i = Math.min(n, Math.floor(p * n) + 1), e = a.el.querySelector(".job"), u = p * n % 1;
      if (e) { var cv = e.querySelector("canvas"); cv.dataset.t = i + "/" + n; cv.dataset.p = 3.4; letter(cv); e.querySelector("b").textContent = p >= 1 ? "Finished" : u < .65 ? "Copying" : off ? "Checking, then deleting" : "Checking size and MD5"; e.querySelector("u").style.width = p * 100 + "%"; e.setAttribute("aria-valuenow", i); }
      if (p < 1) return requestAnimationFrame(step);
      setTimeout(function () {
        ids.forEach(function (id) { a.get(id).loc = "travel"; });
        a.job = null; a.sel = []; a.cur = 0; a.render(); a.say(n + (n > 1 ? " clips are" : " clip is") + " now on Travel SSD" + (off ? " and gone from the phone." : ". The phone still has them too; this page lists only new clips.") + " Click Travel SSD to see " + (n > 1 ? "them." : "it."));
      }, 500);
    })(t0);
  };

  /* ---------- sheets ---------- */
  A.sheet = function () {
    var a = this, s = a.s, ch = a.chosen();
    if (s.sheet === "looks") return '<div class="veil" data-a="sheet:"></div><div class="sheet" role="dialog" aria-label="Looks">' + a.looks() + '<div class="sf"><span class="sp"></span>' + key("sheet:", "<b>Done</b>") + "</div></div>";
    if (s.sheet === "send") return '<div class="veil" data-a="sheet:"></div><div class="sheet" role="dialog" aria-label="Send to Resolve"><h4>Send ' + ch.length + (ch.length > 1 ? " clips" : " clip") + ' to DaVinci Resolve</h4><p>They arrive on a new timeline in the order you shot them, with flags, labels, tags and notes.</p><div class="scr sl">' + ch.slice().sort(function (x, y) { return x.at < y.at ? -1 : 1; }).slice(0, 7).map(function (c) { return '<div><img src="' + P.BASE + c.id + '.webp" alt=""><b>' + c.file + "</b><span>" + c.fr + " FR</span>" + a.badge(c) + "</div>"; }).join("") + '</div><div class="sf"><span class="sp"></span>' + key("sheet:", "<b>Cancel</b>") + key("sent", "<b>Send</b>", { c: "go" }) + "</div></div>";
    return "";
  };
  A.looks = function () {
    var s = this.s, g = "";
    return '<div class="scr lks"><header>' + led("LOOKS", { p: 2.4 }) + "<small>5 for Apple Log</small></header>" + LOOKS.map(function (l) { var h = l[0] && l[2] !== g ? "<h6>" + l[2] + "</h6>" : ""; g = l[2]; return h + '<button type="button" class="lr" data-a="look:' + l[0] + '" aria-pressed="' + (s.look === l[0]) + '"><i></i><em style="background:linear-gradient(90deg,' + l[3].split(",").map(function (c, i) { return c + " " + i * 25 + "% " + (i + 1) * 25 + "%"; }).join(",") + ')"></em><b>' + l[1] + "</b><small>" + (l[0] ? "APPLE LOG" : "AS RESOLVE SHOWS IT") + "</small></button>"; }).join("") + '<h6>Other logs</h6><button type="button" class="lr" disabled><i></i><em style="background:#34383a"></em><b>ALEXA Warm Test</b><small class="am">ARRI LOGC3</small></button></div>';
  };
  A.looksDemo = function () { return '<div class="slot pv big"><span class="tl">' + LOOKS[this.s.look][1].toUpperCase() + '</span><span class="bl otc">00:00:00:00</span></div><div class="tp">' + key("play", I("play", 17), { c: "ro time", al: "Play" }) + '<div class="scr ruler" data-ruler tabindex="0" role="slider" aria-label="Position in the clip" aria-valuemin="0" aria-valuemax="5.8"><canvas aria-hidden="true"></canvas></div></div>' + this.looks(); };

  /* ---------- the large viewer ---------- */
  A.viewer = function () {
    var a = this, s = a.s, c = a.get(a.cur), l = a.list(), i = l.indexOf(c) + 1, sl = function (k) { var o = SLK[k]; return '<div class="sl1" data-sl="' + k + '" tabindex="0" role="slider" aria-label="' + o.n + '" aria-valuemin="' + o.lo + '" aria-valuemax="' + o.hi + '"><span>' + o.n + '</span><output><canvas data-p="2" data-t="0"></canvas></output><div class="tr"><canvas aria-hidden="true"></canvas><i class="th"></i></div></div>'; };
    var W = a.compact ? Math.floor((a.W - 36) / 2.3) : Math.floor((a.W - 344 - (a.kind === "develop" ? 250 : 240)) / 2.6);
    var h = '<div class="vw"><header class="bar"><h4 class="scr ttl">' + led(c.file.toUpperCase(), { p: a.compact ? 2.3 : 2.6, c: LOC[c.loc].c, w: W, r: i + "/" + l.length }) + "</h4>" + key("step:-1", I("prev", 17), { al: "Previous clip" }) + key("step:1", I("next", 17), { al: "Next clip" }) + (a.kind === "develop" ? key("close", "<b>Library</b>") : key("close", "<b>Close</b>")) + "</header>" +
      '<div class="slot scr stagepic' + (a.picking ? " picking" : "") + (s.zoom > 1 ? " zoomed" : "") + '"><span class="zm">' + (a.before ? "BEFORE" : "") + "</span></div>" +
      '<div class="tcr"><div class="scr tcb"><canvas data-tc="3" role="img"></canvas></div><div class="scr ruler" data-ruler tabindex="0" role="slider" aria-label="Position in the clip" aria-valuemin="0" aria-valuemax="' + c.s + '"><canvas aria-hidden="true"></canvas></div></div>' +
      '<div class="tp">' + key("play", I("play", 19), { c: "ro time lg", al: "Play", off: c.offline }) + key("stop", I("stop", 15), { c: "ro", al: "Stop", off: c.offline }) + key("look+", I("look", 18) + "<b>" + LOOKS[s.look][1] + "</b>", { al: "Next look" }) + '<span class="sp"></span><span class="sw">' + [["1", "LOG"], ["", "709"]].map(function (x) { return '<button type="button" data-a="log:' + x[0] + '" aria-pressed="' + (s.log === !!x[0]) + '">' + x[1] + "</button>"; }).join("") + '</span><span class="sw">' + [[1, "Fit"], [2, "200%"], [4, "400%"]].map(function (x) { return '<button type="button" data-a="zoom:' + x[0] + '" aria-pressed="' + (s.zoom === x[0]) + '">' + x[1] + "</button>"; }).join("") + "</span></div></div>";
    var few = a.compact && !a.more, edited = Object.keys(c.g).some(function (k) { return c.g[k] && c.g[k] !== (SLK[k] || {}).def; });
    h += '<aside class="dev"><header class="scr">' + led("DEVELOP", { p: 2.5 }) + "<em" + (edited ? "" : " class=as") + ">" + (edited ? "Edited" : "As shot") + '</em></header><div class="pn"><div class="gh"><h5>White balance</h5>' + key("drop", I("drop", 17), { al: "Pick something grey in the picture", on: a.picking }) + key("awb", I("auto", 17), { al: "Auto white balance" }) + '</div><div class="scr">' + sl("t") + sl("tint") + '</div><div class="gh"><h5>Light</h5>' + key("alight", I("auto", 17), { al: "Auto light" }) + '</div><div class="scr">' + (few ? ["ev", "con", "hi", "sh"] : ["ev", "con", "hi", "sh", "wh", "bl"]).map(sl).join("") + '</div>' + (few ? '<div class="gh">' + key("more", "<b>More sliders</b>") + "</div>" : '<div class="gh"><h5>Presence</h5></div><div class="scr">' + ["cla", "vib", "sat"].map(sl).join("") + "</div>") + '</div><div class="gk">' +
      [["gcopy", "gcopy", "Copy"], ["gpaste", "gpaste", "Paste", !a.clipboard], ["before", "split", "Before"], ["greset", "reset", "Reset"]].map(function (x) { return "<span>" + key(x[0], I(x[1], 19), { al: x[2] + (x[0] === "before" ? " and after" : " grade"), off: x[3], on: x[0] === "before" ? !!a.before : null }) + x[2] + "</span>"; }).join("") + "</div></aside>";
    return h;
  };
  A.slide = function (k, v) {
    var s = SLK[k], c = this.get(this.cur), e = this.el.querySelector('[data-sl="' + k + '"]'), em;
    v = Math.max(s.lo, Math.min(s.hi, Math.round(v / s.step) * s.step)); if (Math.abs(v - s.def) < s.step * .6) v = s.def;
    c.g[k] = v; this.before = false; this.paintPic(); if (e) this.slider(e);
    em = this.el.querySelector(".dev header em"); if (em) { em.textContent = "Edited"; em.className = ""; }
  };

  /* ---------- the lines from each drive to its clips ---------- */
  A.lines = function () {
    var a = this, g = a.el.querySelector(".lines"), s = a.s, o = "", W = a.W, right = W - 344, vis, n = 0;
    if (!g || a.compact) return;
    g.setAttribute("width", W); g.setAttribute("height", a.H);
    vis = {}; a.list().forEach(function (c) { vis[c.loc] = 1; if (c.also && (s.loc === c.also || s.loc === "all")) vis[c.also] = 1; }); if (LOC[s.loc] && s.loc !== "phone") { vis = {}; vis[s.loc] = 1; }
    if (s.loc === "phone") vis = { phone: 1 };
    var cur = a.get(a.cur);
    a.el.querySelectorAll("[data-st]").forEach(function (e) {
      var l = e.dataset.st, c = LOC[l], y = e.offsetTop + e.offsetParent.offsetTop + 17, x0 = 38, on = vis[l], p = e.offsetParent; while (p && p.offsetParent && p.offsetParent !== a.el) { p = p.offsetParent; y += p.offsetTop; }
      var run = s.loc === "phone" ? l === "phone" : l !== "phone", i = n++, x = 27 - i * 7, ty = 69 - i * 7;
      if (s.loc === "phone") { x = 27; ty = 69; }
      if (run) { var end = on && cur && a.sel.length && (cur.loc === l || cur.also === l) ? W : right; o += '<path d="M' + x0 + " " + y + "H" + (x + 8) + "Q" + x + " " + y + " " + x + " " + (y - 8) + "V" + (ty + 8) + "Q" + x + " " + ty + " " + (x + 8) + " " + ty + "H" + end + '" stroke="' + (on ? c.c : "#4b5051") + '"' + (c.offline ? ' stroke-dasharray="8 4"' : "") + "/>" + (end === W ? '<circle cx="' + (right + 18) + '" cy="' + ty + '" r="5" fill="#fff" stroke="#17191a" stroke-width="2"/>' : ""); }
      o += '<circle cx="' + x0 + '" cy="' + y + '" r="4.500" fill="' + (run && !c.offline ? "#fff" : "#1c1c1e") + '" stroke="' + (run && !c.offline ? "#17191a" : c.c) + '" stroke-width="2"/>';
    });
    g.innerHTML = o;
  };

  /* ---------- doing things ---------- */
  A.side = function () { var e = this.el.querySelector(".side") || this.el.querySelector(".chips"), t; if (!e) return; if (this.compact) { t = e.scrollLeft; e.outerHTML = this.chips(); this.el.querySelector(".chips").scrollLeft = t; } else { e.innerHTML = this.sidebar(); lamps(e); } };
  A.insp = function () { var e = this.el.querySelector(".insp"), f = document.activeElement, keep = f && e && e.contains(f) && f.dataset.a, x; if (!e) return; this.pic.el.remove(); e.innerHTML = this.inspector(); lamps(e); this.place(); if (keep) { x = e.querySelector('[data-a="' + CSS.escape(keep) + '"]'); if (x) x.focus({ preventScroll: true }); } };
  A.update = function () { if (this.s.page === "view" || this.kind === "looks") return this.render(); var f = document.activeElement, keep = f && this.el.contains(f) && f.dataset.a; this.side(); this.main(); this.insp(); this.lines(); if (keep && !this.el.contains(document.activeElement)) { f = this.el.querySelector('[data-a="' + CSS.escape(keep) + '"]') || this.el; f.focus({ preventScroll: true }); } };
  A.pick = function (id, add) {
    var i = this.sel.indexOf(id), l, a, b;
    if (add === "range" && this.cur) { l = this.list().map(function (c) { return c.id; }); a = l.indexOf(this.cur); b = l.indexOf(id); if (a >= 0) { this.sel = l.slice(Math.min(a, b), Math.max(a, b) + 1); this.cur = id; return this.update(); } }
    if (add) { if (i >= 0) { this.sel.splice(i, 1); if (this.cur === id) this.cur = this.sel[this.sel.length - 1] || 0; } else { this.sel.push(id); this.cur = id; } }
    else if (i >= 0 && this.sel.length === 1) { this.sel = []; this.cur = 0; } else { this.sel = [id]; this.cur = id; }
    this.update();
  };
  A.go = function (d) {
    var l = this.list(), i = l.findIndex(function (c) { return c.id === this.cur; }, this), n = Math.max(0, Math.min(l.length - 1, i < 0 ? 0 : i + d)), per;
    if (!l.length) return; this.cur = l[n].id; this.sel = [this.cur];
    if (this.s.page === "lib" && this.s.view !== "cal") { per = this.el.querySelectorAll(".main [data-clip]").length || 1; if (n >= (this.s.pg + 1) * per) this.s.pg++; else if (n < this.s.pg * per) this.s.pg = Math.max(0, this.s.pg - 1); }
    this.update();
  };
  A.keepUndo = function (n, ch, keys) { this.undo.push({ n: n, was: ch.map(function (c) { var o = { id: c.id }; keys.forEach(function (k) { o[k] = c[k]; }); return o; }) }); if (this.undo.length > 30) this.undo.shift(); };
  A.flag = function (f, advance) {
    var a = this, ch = a.chosen(), l, i, next; if (!ch.length) return;
    a.keepUndo("FLAG", ch, ["flag"]); l = a.list(); i = l.indexOf(a.get(a.cur)); next = l[i + 1];
    ch.forEach(function (c) { c.flag = f; });
    if (advance && ch.length === 1 && next) { a.cur = next.id; a.sel = [next.id]; var per = a.el.querySelectorAll(".main [data-clip]").length || 1; if (i + 1 >= (a.s.pg + 1) * per && a.list().indexOf(next) >= (a.s.pg + 1) * per) a.s.pg++; }
    a.update();
  };
  A.act = function (act, e) {
    var a = this, s = a.s, p = act.indexOf(":"), k = p < 0 ? act : act.slice(0, p), v = p < 0 ? "" : act.slice(p + 1), ch = a.chosen(), c = a.get(a.cur), r;
    switch (k) {
      case "view": s.view = v; s.pg = 0; a.render(); break;
      case "loc": s.loc = v; s.q = ""; s.only = ""; s.flag = s.min = s.fmt = 0; s.pg = 0; if (s.view === "cal" && v === "phone") s.view = "grid"; r = a.list(); if (!c || r.indexOf(c) < 0) { a.sel = s.view === "cal" || !r.length ? [] : [r[0].id]; a.cur = a.sel[0] || 0; } a.render(); break;
      case "clip": a.pick(+v, e && e.shiftKey ? "range" : e && (e.metaKey || e.ctrlKey) || s.loc === "phone"); break;
      case "f": if (v === "flag") s.flag = (s.flag + 1) % 4; else if (v === "min") s.min = s.min ? (s.min + 1) % 6 : 3; else { r = [0].concat(Array.from(new Set(a.scope().map(function (x) { return x.mm; }))).sort(function (x, y) { return x - y; })); s.fmt = r[(r.indexOf(s.fmt) + 1) % r.length]; } s.pg = 0; a.main(); a.lines(); break;
      case "only": s.only = ""; a.main(); a.lines(); break;
      case "clear": s.q = s.only = ""; s.flag = s.min = s.fmt = 0; a.render(); break;
      case "sort": r = ["at", "s", "gb"]; s.sort = r[(r.indexOf(s.sort) + 1) % 3]; a.main(); break;
      case "by": if (s.sort === v) s.asc = !s.asc; else { s.sort = v; s.asc = v === "file"; } a.main(); break;
      case "pg": s.pg += +v; a.main(); break;
      case "all": a.sel = a.list().map(function (x) { return x.id; }); a.cur = a.sel[0] || 0; a.update(); break;
      case "undo": r = a.undo.pop(); if (r) { r.was.forEach(function (w) { Object.assign(a.get(w.id), w); }); a.sel = r.was.map(function (w) { return w.id; }); a.cur = a.sel[0]; if (a.list().indexOf(a.get(a.cur)) < 0) { a.sel = []; a.cur = 0; } a.update(); } break;
      case "pick": a.flag(ch.every(function (x) { return x.flag === 1; }) ? 0 : 1); break;
      case "reject": a.flag(ch.every(function (x) { return x.flag === -1; }) ? 0 : -1, s.loc !== "phone"); break;
      case "rate": a.keepUndo("RATING", ch, ["rate"]); r = ch.every(function (x) { return x.rate === +v; }) ? 0 : +v; ch.forEach(function (x) { x.rate = r; }); a.update(); break;
      case "label": a.keepUndo("LABEL", ch, ["label"]); r = ch.every(function (x) { return x.label === v; }) ? "" : v; ch.forEach(function (x) { x.label = r; }); a.update(); break;
      case "untag": c.tags = c.tags.filter(function (t) { return t !== v; }); a.insp(); break;
      case "rot": ch.forEach(function (x) { x.rot = (x.rot + +v + 360) % 360; }); a.place(); break;
      case "play": a.pic.toggle(); break;
      case "stop": a.pic.v.pause(); a.pic.seek(0); break;
      case "log": s.log = !!v; a.el.querySelectorAll('[data-a^="log:"]').forEach(function (b) { b.setAttribute("aria-pressed", b.dataset.a === act); }); a.paintPic(); break;
      case "open": s.page = "view"; a.render(); break;
      case "close": s.page = "lib"; a.before = a.picking = false; s.zoom = 1; a.render(); break;
      case "still": a.say("In MCVault this saves frame " + (Math.floor(a.pic.v.currentTime * 24) + 1) + " as a DNG or a graded picture."); break;
      case "proxy": a.say("In MCVault this makes a small ProRes copy for a fast edit."); break;
      case "copy": r = ch.filter(function (x) { return !x.also && x.loc !== "archive"; }); if (!r.length) return a.say("Archive already has " + (ch.length > 1 ? "these clips." : "this clip.")); a.keepUndo("COPY", r, ["also"]); r.forEach(function (x) { x.also = "archive"; }); a.update(); a.say((r.length > 1 ? r.length + " clips" : "The clip") + " copied to Archive. It now has two dots: one for each drive."); break;
      case "move": a.keepUndo("MOVE", ch, ["loc"]); r = c.loc === "travel" ? "studio" : "travel"; ch.forEach(function (x) { x.loc = r; }); a.sel = []; a.cur = 0; a.update(); a.say((ch.length > 1 ? ch.length + " clips" : "The clip") + " moved to " + LOC[r].name + ". Undo is at the foot of the window."); break;
      case "sheet": s.sheet = v; r = !a.pic.v.paused; a.render(); if (v) { r = a.el.querySelector('.sheet button:not([disabled])'); if (r) r.focus({ preventScroll: true }); } break;
      case "sent": s.sheet = ""; a.render(); a.say("In MCVault " + (ch.length > 1 ? "these " + ch.length + " clips" : "this clip") + " would now be on a timeline in Resolve."); break;
      case "look": s.look = +v; if (a.kind === "looks") { a.el.querySelector(".tl").textContent = LOOKS[s.look][1].toUpperCase(); } a.el.querySelectorAll(".lr").forEach(function (b) { b.setAttribute("aria-pressed", b.dataset.a === act); }); r = a.el.querySelector(".lk b"); if (r) r.textContent = LOOKS[s.look][1]; a.paintPic(); break;
      case "look+": s.look = (s.look + 1) % LOOKS.length; a.el.querySelector('[data-a="look+"] b').textContent = LOOKS[s.look][1]; a.paintPic(); break;
      case "day": s.day = v; a.sel = []; a.cur = 0; a.update(); break;
      case "mon": r = new Date(s.month[0], s.month[1] + +v, 1); s.month = [r.getFullYear(), r.getMonth()]; a.main(); break;
      case "show": s.view = v; s.only = s.day; s.pg = 0; r = a.list(); a.sel = r.length ? [r[0].id] : []; a.cur = a.sel[0] || 0; a.render(); break;
      case "selpick": case "selrej": a.sel = a.at("phone").filter(function (x) { return x.flag === (k === "selpick" ? 1 : -1); }).map(function (x) { return x.id; }); a.cur = a.sel[0]; a.update(); break;
      case "off": s.off = !!v; a.insp(); break;
      case "run": a.run(); break;
      case "step": a.go(+v); break;
      case "zoom": s.zoom = +v; a.pan = [0, 0]; a.zoom(); a.el.querySelector(".stagepic").classList.toggle("zoomed", s.zoom > 1); a.el.querySelectorAll('[data-a^="zoom:"]').forEach(function (b) { b.setAttribute("aria-pressed", b.dataset.a === act); }); break;
      case "drop": a.picking = !a.picking; a.render(); if (a.picking) a.say("Click something in the picture that should be grey, such as the paving."); break;
      case "awb": r = a.sample(act); if (r) { r = P.neutral(r.rgb); c.g.t = Math.round(AS.t + (r.t - AS.t) * .5); c.g.tint = Math.round(AS.tint + (r.tint - AS.tint) * .5); a.before = false; a.render(); } break;
      case "alight": r = a.sample(act); if (r) { Object.assign(c.g, { ev: Math.round(Math.max(-1, Math.min(2.2, 1 + Math.log2(.04 / Math.max(r.median, 1e-4)) * .35)) * 20) / 20, con: 12, hi: -25, sh: 14, wh: 0, bl: 0 }); a.before = false; a.render(); } break;
      case "gcopy": a.clipboard = Object.assign({}, c.g); a.render(); a.say("Grade copied. Step to another clip and paste it."); break;
      case "gpaste": Object.assign(c.g, a.clipboard); a.render(); break;
      case "more": a.more = true; a.render(); break;
      case "before": a.before = !a.before; a.render(); break;
      case "greset": c.g = {}; a.before = false; a.render(); break;
    }
  };
  A.sample = function (act) { // Auto needs a frame; if the clip is still arriving, run it again when it is here
    var a = this, id = a.cur, r = a.pic.sample();
    if (!r && !a.get(id).offline) a.pic.v.addEventListener("loadeddata", function () { if (a.cur === id) a.act(act); }, { once: true });
    return r;
  };
  A.zoom = function () { var z = this.s.zoom, p = this.pan || [0, 0]; this.pic.el.style.transform = z > 1 ? "translate(" + p[0] + "px," + p[1] + "px) scale(" + z + ")" : ""; };
  A.click = function (e) { var b = e.target.closest("[data-a]"); if (b && !b.disabled) this.act(b.dataset.a, e); };
  A.keydown = function (e) {
    var a = this, t = e.target, k = e.key, n = t.dataset, s, v;
    if (n.in === "tag") { if (k === "Enter" && t.value.trim()) { v = t.value.trim().toLowerCase().replace(/\s+/g, "-"); a.chosen().forEach(function (c) { if (c.tags.indexOf(v) < 0) c.tags.push(v); }); a.update(); t = a.el.querySelector('[data-in="tag"]'); if (t) t.focus({ preventScroll: true }); } return; }
    if (t.tagName === "INPUT" || e.metaKey || e.ctrlKey || e.altKey) return;
    if (n.sl) { s = SLK[n.sl]; v = a.get(a.cur).g[s.k]; v = v == null ? s.def : v; var d = s.step * (e.shiftKey ? 10 : s.hi === 100 ? 2 : 1); if (k === "ArrowLeft" || k === "ArrowDown") v -= d; else if (k === "ArrowRight" || k === "ArrowUp") v += d; else if (k === "Home") v = s.lo; else if (k === "End") v = s.hi; else if (k === "Backspace" || k === "Delete") v = s.def; else return; e.preventDefault(); return a.slide(s.k, v); }
    if ("ruler" in n && /^Arrow/.test(k)) { e.preventDefault(); a.pic.v.pause(); return a.pic.seek(a.pic.v.currentTime + (k === "ArrowLeft" || k === "ArrowDown" ? -1 : 1) / 24); }
    if (k === "Escape" && (a.s.sheet || a.s.page === "view")) { e.preventDefault(); return a.act(a.s.sheet ? "sheet:" : "close"); }
    if (a.s.sheet || a.kind === "looks") return;
    if (k === " " && t.tagName !== "BUTTON" || k === " " && n.clip) { e.preventDefault(); return a.pic.toggle(); }
    if (k === "ArrowLeft" || k === "ArrowRight") { e.preventDefault(); return a.go(k === "ArrowLeft" ? -1 : 1); }
    if ((k === "ArrowUp" || k === "ArrowDown") && a.s.page === "lib" && a.s.view !== "cal") { e.preventDefault(); s = a.el.querySelector(".gr1"); return a.go((k === "ArrowUp" ? -1 : 1) * (s ? getComputedStyle(s).gridTemplateColumns.split(" ").length : 1)); }
    k = k.toLowerCase();
    if (k === "x" && !e.shiftKey) a.flag(-1, true); else if (k === "p" || k === "x") a.flag(1); else if (k === "u") a.flag(0); else if (/^[0-5]$/.test(k) && a.s.loc !== "phone") { if (a.chosen().length) { a.keepUndo("RATING", a.chosen(), ["rate"]); a.chosen().forEach(function (c) { c.rate = +k; }); a.update(); } }
  };
  A.down = function (e) {
    var a = this, sl = e.target.closest("[data-sl] .tr"), ru = e.target.closest("[data-ruler]"), st = e.target.closest(".stagepic"), move, box, x0, y0, p0;
    if (!e.target.closest("button,input,[tabindex='0']")) a.el.focus({ preventScroll: true });
    if (e.button) return;
    if (sl) { box = sl.getBoundingClientRect(); var s = SLK[sl.parentNode.dataset.sl]; sl.parentNode.focus({ preventScroll: true }); move = function (q) { a.slide(s.k, s.lo + Math.max(0, Math.min(1, (q.clientX - box.left) / box.width)) * (s.hi - s.lo)); }; }
    else if (ru) { box = ru.getBoundingClientRect(); ru.focus({ preventScroll: true }); move = function (q) { a.pic.v.pause(); a.pic.seek((q.clientX - box.left - 8) / (box.width - 16) * a.get(a.cur).s); }; }
    else if (st && a.picking) { box = a.pic.cv.getBoundingClientRect(); p0 = a.pic.sample((e.clientX - box.left) / box.width, (e.clientY - box.top) / box.height); if (p0) { p0 = P.neutral(p0.rgb); Object.assign(a.get(a.cur).g, { t: p0.t, tint: p0.tint }); a.picking = a.before = false; a.render(); a.say("Balanced on that spot: " + p0.t + " K, tint " + SLK.tint.f(p0.tint) + "."); } return; }
    else if (st && a.s.zoom > 1) { x0 = e.clientX; y0 = e.clientY; p0 = (a.pan || [0, 0]).slice(); box = st.getBoundingClientRect(); move = function (q) { var m = [st.clientWidth * (a.s.zoom - 1) / 2, st.clientHeight * (a.s.zoom - 1) / 2]; a.pan = [p0[0] + (q.clientX - x0) / a.z, p0[1] + (q.clientY - y0) / a.z].map(function (v, i) { return Math.max(-m[i], Math.min(m[i], v)); }); a.zoom(); }; }
    if (!move) return;
    if (e.pointerType === "touch" && (sl || ru)) { // scrolling past must not change anything: wait for a sideways move or a tap
      var act = move, live = false; x0 = e.clientX;
      move = function (q) { if (!live && Math.abs(q.clientX - x0) > 6) live = true; if (live) act(q); };
    } else { if (sl || ru) move(e); if (!sl) e.preventDefault(); }
    var up = function (q) { if (act && !live && q.type === "pointerup") act(q); removeEventListener("pointermove", move); removeEventListener("pointerup", up); removeEventListener("pointercancel", up); };
    addEventListener("pointermove", move); addEventListener("pointerup", up); addEventListener("pointercancel", up);
  };

  /* Hold each demo's height before it starts, so links further down the page land where they should. On narrow screens
     that is an estimate: so much per unit of width for the pictures, plus the controls. */
  var TALL = { grid: [1.69, 818], cull: [1.69, 818], phone: [1.69, 869], list: [.56, 1122], cal: [.25, 831], develop: [.75, 1093], looks: [.75, 529] };
  function reserve(el) { var w = el.clientWidth, k = TALL[el.dataset.demo]; el.style.height = Math.round(el.dataset.demo === "looks" || w < 760 ? w * k[0] + k[1] : w < 1180 ? w * .75 : w * .625) + "px"; }

  /* ---------- start each one as it comes near ---------- */
  var apps = {}, start = function (el) {
    if (el._app) return el._app;
    var pic = el.innerHTML, n = apps[el.dataset.demo];
    try { n = el._app = apps[el.dataset.demo] = new App(el); } catch (err) { console.error(err); el.innerHTML = pic; el.classList.remove("on"); el.style.height = ""; }
    return n;
  };
  document.addEventListener("input", function (e) { if ("size" in e.target.dataset) { var el = e.target.closest(".demo"), a = el && el._app; if (a) { a.s.cols = 9 - e.target.value; a.s.pg = 0; a.main(); a = a.el.querySelector("[data-size]"); if (a) a.focus({ preventScroll: true }); } } });
  var io = new IntersectionObserver(function (es) { es.forEach(function (e) { if (e.isIntersecting) start(e.target); else if (e.target._app && e.boundingClientRect.bottom < -50 | e.boundingClientRect.top > innerHeight + 50) e.target._app.pic.v.pause(); }); }, { rootMargin: "500px 0px" });
  addEventListener("resize", function () { document.querySelectorAll(".demo:not(.on)").forEach(reserve); });
  var ready = function () {
    document.querySelectorAll(".demo").forEach(function (d) { reserve(d); io.observe(d); });
    document.querySelectorAll("[data-cull]").forEach(function (b) { b.addEventListener("click", function () { var a = start(document.querySelector('[data-demo="cull"]')); if (!a) return; if (!a.sel.length) a.go(0); if (b.dataset.cull === "x") a.flag(-1, true); else a.flag(b.dataset.cull === "p" ? 1 : 0); }); });
  };
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(ready); else ready();
})();
