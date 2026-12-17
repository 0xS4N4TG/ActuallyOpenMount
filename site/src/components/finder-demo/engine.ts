// @ts-nocheck
/* Interactive fake macOS Finder window for the landing page.
   Ported from the design reference ("FinderDemo"): plain DOM code, no
   dependencies, no network, no innerHTML. It is deliberately kept as one
   imperative module and mounted from a React effect (see FinderDemo.tsx);
   type checking is off for this vendored file only.
   Changes from the reference: no Eject, no upload simulation, no capacity,
   AES-EME wording, and Keep Downloaded / Remove Download / Recently Deleted
   labels, so that every line it shows matches what the app does. */

export interface FinderDemoHandle {
  run(id: string): boolean;
  pause(): void;
  resume(): void;
  /** Scroll-driven mode: show scene `id` at local progress p in [0,1]; null id = idle. */
  scrubTo(id: string | null, p: number): void;
  /** Pre-measure scene lengths so the first scrub does not hitch. */
  warm(): void;
  isPlaying(): boolean;
  on(evt: "scenario" | "interact" | "state", cb: (arg: unknown) => void): () => void;
  destroy(): void;
  element: HTMLElement;
}

  var NS = 'http://www.w3.org/2000/svg';
  var uidN = 0;
  var instN = 0;
  function uid(p) { uidN += 1; return 'fd' + p + uidN; }

  /* ---------- tiny DOM helpers ---------- */
  function el(tag, cls, attrs, kids) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (attrs) {
      for (var k in attrs) {
        if (!Object.prototype.hasOwnProperty.call(attrs, k) || attrs[k] == null) continue;
        if (k === 'text') n.textContent = attrs[k];
        else n.setAttribute(k, String(attrs[k]));
      }
    }
    if (kids) kids.forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }
  function s(tag, attrs, kids) {
    var n = document.createElementNS(NS, tag);
    if (attrs) {
      for (var k in attrs) {
        if (!Object.prototype.hasOwnProperty.call(attrs, k) || attrs[k] == null) continue;
        if (k === 'text') n.textContent = attrs[k];
        else n.setAttribute(k, String(attrs[k]));
      }
    }
    if (kids) kids.forEach(function (c) { if (c) n.appendChild(c); });
    return n;
  }
  function svg(vb, cls, kids) {
    return s('svg', { viewBox: vb, 'class': cls, 'aria-hidden': 'true', focusable: 'false' }, kids);
  }
  function clear(n) { while (n.firstChild) n.removeChild(n.firstChild); }
  function detach(n) { if (n && n.parentNode) n.parentNode.removeChild(n); }
  function lg(id, stops, x2, y2) {
    return s('linearGradient', { id: id, x1: 0, y1: 0, x2: x2 == null ? 0 : x2, y2: y2 == null ? 1 : y2 },
      stops.map(function (st) { return s('stop', { offset: st[0], 'stop-color': st[1] }); }));
  }

  /* ---------- formatting ---------- */
  function commas(n) { return String(Math.round(n)).replace(/\B(?=(\d{3})+(?!\d))/g, ','); }
  function fmtSize(b) {
    if (!b) return 'Zero bytes';
    if (b < 1000) return b + ' bytes';
    var u = ['KB', 'MB', 'GB', 'TB'], v = b, i = -1;
    do { v /= 1000; i++; } while (v >= 999.5 && i < 3);
    var str;
    if (i === 0) str = String(Math.round(v));
    else if (v < 100) { str = (Math.round(v * 10) / 10).toFixed(1); if (str.slice(-2) === '.0') str = str.slice(0, -2); }
    else str = String(Math.round(v));
    return str + ' ' + u[i];
  }
  function onMac(b) { return b ? fmtSize(b) : '0 bytes'; }
  function fnv(str) {
    var h = 0x811c9dc5;
    for (var i = 0; i < str.length; i++) { h ^= str.charCodeAt(i); h = Math.imul(h, 0x01000193) >>> 0; }
    return h >>> 0;
  }
  function prng(seed) {
    var x = (seed >>> 0) || 1;
    return function () {
      x = (x ^ (x << 13)) >>> 0; x = (x ^ (x >>> 17)) >>> 0; x = (x ^ (x << 5)) >>> 0;
      return x / 4294967296;
    };
  }
  var B32 = '0123456789abcdefghijklmnopqrstuv'; // rclone crypt uses base32hex, lower case
  function encFromPath(path) {
    var r = prng(fnv('sealdrive:' + path));
    var len = 32 + Math.floor(r() * 21);
    var out = '';
    for (var i = 0; i < len; i++) out += B32.charAt(Math.floor(r() * 32));
    return out;
  }
  function nowLabel() {
    var d = new Date(), h = d.getHours(), m = d.getMinutes();
    var ap = h >= 12 ? 'PM' : 'AM'; h = h % 12; if (h === 0) h = 12;
    return 'Today, ' + h + ':' + (m < 10 ? '0' : '') + m + ' ' + ap;
  }

  /* ---------- symbols (toolbar + sidebar), 20x20 line icons ---------- */
  var F = { fill: 'currentColor', stroke: 'none' };
  function mix(a, b) { var o = {}; var k; for (k in a) o[k] = a[k]; for (k in b) o[k] = b[k]; return o; }
  var SYM = {
    back: [['path', { d: 'M12.5 4.5 7 10l5.5 5.5' }]],
    fwd: [['path', { d: 'M7.5 4.5 13 10l-5.5 5.5' }]],
    grid: [['rect', { x: 3.2, y: 3.2, width: 5.6, height: 5.6, rx: 1.4 }], ['rect', { x: 11.2, y: 3.2, width: 5.6, height: 5.6, rx: 1.4 }],
      ['rect', { x: 3.2, y: 11.2, width: 5.6, height: 5.6, rx: 1.4 }], ['rect', { x: 11.2, y: 11.2, width: 5.6, height: 5.6, rx: 1.4 }]],
    list: [['path', { d: 'M7.5 5.5h9.5M7.5 10h9.5M7.5 14.5h9.5' }], ['circle', mix(F, { cx: 4, cy: 5.5, r: 1.1 })],
      ['circle', mix(F, { cx: 4, cy: 10, r: 1.1 })], ['circle', mix(F, { cx: 4, cy: 14.5, r: 1.1 })]],
    columns: [['rect', { x: 2.8, y: 4, width: 14.4, height: 12, rx: 2 }], ['path', { d: 'M7.6 4v12M12.4 4v12' }]],
    gallery: [['rect', { x: 2.8, y: 3.5, width: 14.4, height: 8.5, rx: 1.8 }], ['rect', { x: 2.8, y: 14, width: 3.6, height: 2.6, rx: .8 }],
      ['rect', { x: 8.2, y: 14, width: 3.6, height: 2.6, rx: .8 }], ['rect', { x: 13.6, y: 14, width: 3.6, height: 2.6, rx: .8 }]],
    lock: [['rect', { x: 4.6, y: 8.8, width: 10.8, height: 8, rx: 2 }], ['path', { d: 'M7 8.8V6.6a3 3 0 0 1 6 0v2.2' }], ['circle', mix(F, { cx: 10, cy: 12.8, r: 1.1 })]],
    info: [['circle', { cx: 10, cy: 10, r: 7.3 }], ['path', { d: 'M10 9v4.8' }], ['circle', mix(F, { cx: 10, cy: 6.4, r: 1 })]],
    search: [['circle', { cx: 8.6, cy: 8.6, r: 5 }], ['path', { d: 'm12.3 12.3 4.4 4.4' }]],
    sidebar: [['rect', { x: 2.6, y: 4, width: 14.8, height: 12, rx: 2.2 }], ['path', { d: 'M7.6 4v12M4.4 7h1.6M4.4 9.4h1.6' }]],
    clock: [['circle', { cx: 10, cy: 10, r: 7 }], ['path', { d: 'M10 6v4.3l2.8 1.8' }]],
    shared: [['path', { d: 'M2.8 6.4c0-1 .7-1.7 1.7-1.7h3l1.4 1.5h6.6c1 0 1.7.7 1.7 1.7v6.6c0 1-.7 1.7-1.7 1.7H4.5c-1 0-1.7-.7-1.7-1.7z' }],
      ['circle', { cx: 10, cy: 10.2, r: 1.5 }], ['path', { d: 'M7.4 14.2c.5-1.3 1.5-2 2.6-2s2.1.7 2.6 2' }]],
    apps: [['path', { d: 'M6 16 10 4l4 12M7.4 12h5.2' }]],
    desktop: [['rect', { x: 2.8, y: 3.8, width: 14.4, height: 9.6, rx: 1.6 }], ['path', { d: 'M7.6 16.6h4.8M10 13.4v3.2' }]],
    docs: [['path', { d: 'M5.4 3.2h6l3.4 3.4v9.6c0 .4-.3.6-.6.6H5.4c-.3 0-.6-.2-.6-.6V3.8c0-.3.3-.6.6-.6z' }], ['path', { d: 'M11.2 3.4v3.4h3.4M7.4 10.4h5.2M7.4 13h5.2' }]],
    downloads: [['circle', { cx: 10, cy: 10, r: 7.2 }], ['path', { d: 'M10 6.2v7.2M7 10.6l3 3 3-3' }]],
    drive: [['rect', { x: 2.6, y: 6, width: 14.8, height: 8.4, rx: 2.4 }], ['circle', mix(F, { cx: 14.2, cy: 10.2, r: 1 })], ['path', { d: 'M5.4 10.2h4.4' }]],
    hd: [['rect', { x: 2.6, y: 6, width: 14.8, height: 8.4, rx: 1.6 }], ['path', { d: 'M5.4 10.2h3.2' }], ['circle', mix(F, { cx: 14.2, cy: 10.2, r: .9 })]],
    eject: [['path', mix(F, { d: 'M10 4.6 15.2 11H4.8z' })], ['rect', mix(F, { x: 4.8, y: 12.8, width: 10.4, height: 2, rx: .8 })]],
    close: [['path', { d: 'm6 6 8 8M14 6l-8 8' }]],
    play: [['path', mix(F, { d: 'M6.5 4.2v11.6L16 10z' })]],
    pause: [['rect', mix(F, { x: 5.6, y: 4.4, width: 3, height: 11.2, rx: .8 })], ['rect', mix(F, { x: 11.4, y: 4.4, width: 3, height: 11.2, rx: .8 })]],
    disc: [['path', mix(F, { d: 'M7 5.2v9.6l6.4-4.8z' })]],
    check: [['path', { d: 'm4.6 10.4 3.4 3.4 7.4-7.6' }]],
    cloud: [['path', { d: 'M6 15.2h8.4a3.2 3.2 0 0 0 .4-6.4 4.8 4.8 0 0 0-9.2-.6A3.6 3.6 0 0 0 6 15.2z' }]],
    keep: [['circle', mix(F, { cx: 10, cy: 10, r: 5 })]]
  };
  function sym(name, cls) {
    var parts = SYM[name] || [];
    return svg('0 0 20 20', 'fd-sym' + (cls ? ' ' + cls : ''), parts.map(function (p) { return s(p[0], p[1]); }));
  }

  /* ---------- artwork ---------- */
  var KIND = {
    pdf: ['PDF document', '#cf4436'], md: ['Markdown document', '#4b5563'], zip: ['ZIP archive', '#8b6a3c'],
    wav: ['Waveform audio', '#d0612f'], mp3: ['MP3 audio', '#c0406d'], bib: ['BibTeX document', '#4a6fb0'],
    mov: ['QuickTime movie', '#2c6cb0'], psd: ['Adobe Photoshop file', '#2a5aa8']
  };
  var TAGS = [['red', '#ff453a'], ['orange', '#ff9f0a'], ['yellow', '#ffd60a'], ['peach', '#f6a58b'], ['blue', '#0a84ff'], ['purple', '#bf5af2'], ['gray', '#8e8e93']];
  function tagColor(t) { for (var i = 0; i < TAGS.length; i++) if (TAGS[i][0] === t) return TAGS[i][1]; return null; }

  function lockGlyph(cx, cy, k, color) {
    k = k || 1; color = color || '#fff';
    return s('g', { transform: 'translate(' + cx + ' ' + cy + ') scale(' + k + ')' }, [
      s('path', { d: 'M-4 -1.5v-3a4 4 0 0 1 8 0v3', fill: 'none', stroke: color, 'stroke-width': 2, 'stroke-linecap': 'round' }),
      s('rect', { x: -6, y: -2, width: 12, height: 9.5, rx: 2, fill: color })
    ]);
  }
  function iconFolder(locked) {
    var g = uid('g');
    return svg('0 0 64 64', 'fd-art', [
      s('defs', null, [lg(g, locked ? [[0, '#b3b7be'], [1, '#949aa3']] : [[0, '#abc3dc'], [1, '#87a4c5']])]),
      s('path', { d: 'M7 15.5C7 12.6 8.9 11 11.4 11h13.3c1.3 0 2.3.5 3.2 1.4l2.6 2.6h21.9c2.6 0 4.6 2 4.6 4.6V48c0 2.8-2.2 5-5 5H12c-2.8 0-5-2.2-5-5z', fill: locked ? '#80858d' : '#5c7fa6' }),
      s('rect', { x: 7, y: 21, width: 50, height: 32, rx: 4.5, fill: 'url(#' + g + ')' }),
      s('path', { d: 'M11.5 21.7h41', stroke: 'rgba(255,255,255,.6)', 'stroke-width': 1.2, 'stroke-linecap': 'round' }),
      locked ? lockGlyph(32, 37, 1.1, '#fff') : null
    ]);
  }
  function iconDoc(ext, seed) {
    var info = KIND[ext] || ['Document', '#6b7280'];
    var r = prng(fnv(ext + (seed || '')));
    var kids = [
      s('path', { d: 'M15 5.5h23.5L51 18v37.5a3 3 0 0 1-3 3H15a3 3 0 0 1-3-3v-47a3 3 0 0 1 3-3z', fill: '#fdfdfd', stroke: 'rgba(0,0,0,.22)', 'stroke-width': 1 }),
      s('path', { d: 'M38.5 5.5V15a3 3 0 0 0 3 3H51', fill: '#e8ebef', stroke: 'rgba(0,0,0,.22)', 'stroke-width': 1, 'stroke-linejoin': 'round' })
    ];
    var i;
    if (ext === 'zip') {
      for (i = 0; i < 8; i++) kids.push(s('rect', { x: i % 2 ? 31.5 : 29, y: 7 + i * 4, width: 3.5, height: 2.2, rx: .6, fill: '#9a7a48' }));
    } else if (ext === 'wav' || ext === 'mp3') {
      for (i = 0; i < 9; i++) {
        var h = 4 + Math.round(r() * 14);
        kids.push(s('rect', { x: 17.5 + i * 3.2, y: 29 - h / 2, width: 1.9, height: h, rx: .9, fill: info[1], opacity: .85 }));
      }
    } else {
      if (ext === 'pdf') kids.push(s('rect', { x: 17, y: 11, width: 17, height: 3.4, rx: 1, fill: info[1], opacity: .75 }));
      else kids.push(s('rect', { x: 17, y: 11, width: 15, height: 2, rx: 1, fill: '#b8bec7' }));
      for (i = 0; i < 5; i++) {
        var w = 20 + Math.round(r() * 9);
        if (i < 1) w = Math.min(w, 17);
        kids.push(s('rect', { x: 17, y: 18 + i * 4.2, width: i < 1 ? 17 : w, height: 1.7, rx: .85, fill: '#c9ced6' }));
      }
    }
    var label = ext.toUpperCase();
    var bw = Math.max(22, 8 + label.length * 7);
    kids.push(s('rect', { x: 32 - bw / 2, y: 42, width: bw, height: 12, rx: 3, fill: info[1] }));
    kids.push(s('text', {
      x: 32, y: 51, 'text-anchor': 'middle', 'font-size': 8.4, 'font-weight': 700, fill: '#fff',
      'font-family': '-apple-system, BlinkMacSystemFont, Helvetica, Arial, sans-serif', 'letter-spacing': .4, text: label
    }));
    return svg('0 0 64 64', 'fd-art', kids);
  }
  function iconBlob(seed) {
    var r = prng(fnv('blob' + seed));
    var kids = [s('rect', { x: 12, y: 7, width: 40, height: 50, rx: 6, fill: '#3a404d' })];
    for (var y = 0; y < 11; y++) {
      for (var x = 0; x < 8; x++) {
        if (r() < .42) kids.push(s('rect', { x: 15 + x * 4.4, y: 10 + y * 4.3, width: 2.6, height: 2.6, rx: .5, fill: r() < .5 ? '#5a6272' : '#4b5261' }));
      }
    }
    kids.push(s('circle', { cx: 32, cy: 33, r: 10.5, fill: '#2b3039' }));
    kids.push(lockGlyph(32, 33, .85, '#e6e9ee'));
    return svg('0 0 64 64', 'fd-art', kids);
  }
  function iconVolume() {
    var g = uid('v');
    return svg('0 0 64 64', 'fd-art', [
      s('defs', null, [lg(g, [[0, '#eef1f4'], [1, '#c3c9d2']])]),
      s('rect', { x: 6, y: 19, width: 52, height: 28, rx: 7, fill: 'url(#' + g + ')', stroke: 'rgba(0,0,0,.18)' }),
      s('path', { d: 'M12 40h40', stroke: 'rgba(0,0,0,.12)', 'stroke-width': 1.2 }),
      s('circle', { cx: 50, cy: 31, r: 2.2, fill: '#6fa0e8' }),
      lockGlyph(19, 31, .8, '#5d6f86')
    ]);
  }

  var SCENES = {
    coast: function () {
      var a = uid('c');
      return [
        s('defs', null, [lg(a, [[0, '#13819a'], [1, '#0a3563']], 1, 1)]),
        s('rect', { width: 160, height: 90, fill: 'url(#' + a + ')' }),
        s('path', { d: 'M0 0h76c-10 20 8 34-6 54-10 15-2 25-6 36H0z', fill: '#e8d2a4' }),
        s('path', { d: 'M76 0c-10 20 8 34-6 54-10 15-2 25-6 36', stroke: '#6fd6db', 'stroke-width': 9, opacity: .35, fill: 'none' }),
        s('path', { d: 'M76 0c-10 20 8 34-6 54-10 15-2 25-6 36', stroke: '#fff', 'stroke-width': 2, opacity: .85, fill: 'none' }),
        s('path', { d: 'M0 0h34c-6 18 4 30-4 52-6 16 0 26-2 38H0z', fill: '#7ea6d9', opacity: .85 }),
        s('ellipse', { cx: 52, cy: 30, rx: 3, ry: 2, fill: '#7b6a52' }),
        s('ellipse', { cx: 58, cy: 66, rx: 2.4, ry: 1.6, fill: '#7b6a52' }),
        s('path', { d: 'M104 40l7-2 2 3-7 2z', fill: '#fff', opacity: .9 })
      ];
    },
    ridge: function () {
      var a = uid('m');
      return [
        s('defs', null, [lg(a, [[0, '#86afd6'], [1, '#e0ebf4']])]),
        s('rect', { width: 160, height: 90, fill: 'url(#' + a + ')' }),
        s('path', { d: 'M0 60 25 36l20 14 25-26 25 24 25-18 40 25v35H0z', fill: '#8396b0' }),
        s('path', { d: 'M70 24 63 32l7-2 6 3zM120 30l-6 6 6-1 5 2z', fill: '#fff' }),
        s('path', { d: 'M0 72 30 52l25 14 30-20 30 22 25-12 20 10v24H0z', fill: '#4b5c73' }),
        s('path', { d: 'M0 90V80l40-8 40 10 40-8 40 10v6z', fill: '#2d3a4c' })
      ];
    },
    town: function () {
      var a = uid('t');
      var r = prng(77);
      var kids = [s('defs', null, [lg(a, [[0, '#1d2850'], [.7, '#b5687a'], [1, '#ec9a6c']])]), s('rect', { width: 160, height: 90, fill: 'url(#' + a + ')' })];
      var x = 0;
      while (x < 160) {
        var w = 10 + Math.floor(r() * 14), h = 22 + Math.floor(r() * 40);
        kids.push(s('rect', { x: x, y: 90 - h, width: w - 1, height: h, fill: '#171b2e' }));
        for (var wy = 90 - h + 4; wy < 86; wy += 6) {
          for (var wx = x + 2; wx < x + w - 3; wx += 4) if (r() < .32) kids.push(s('rect', { x: wx, y: wy, width: 1.8, height: 2.4, fill: '#ffd27a', opacity: .9 }));
        }
        x += w;
      }
      kids.push(s('circle', { cx: 128, cy: 18, r: 4, fill: '#fff4d8', opacity: .9 }));
      return kids;
    },
    studio: function () {
      var a = uid('k');
      return [
        s('defs', null, [lg(a, [[0, '#2b2f3a'], [1, '#14161c']])]),
        s('rect', { width: 160, height: 90, fill: 'url(#' + a + ')' }),
        s('circle', { cx: 80, cy: 40, r: 22, fill: '#e07a4f', opacity: .9 }),
        s('rect', { x: 52, y: 62, width: 56, height: 28, rx: 6, fill: '#3e4a63' }),
        s('rect', { x: 10, y: 10, width: 30, height: 18, rx: 2, fill: '#f2c14e', opacity: .8 })
      ];
    }
  };
  function videoArt(variant, cls) {
    if (variant === 'meadow') {
      var im = document.createElement('img');
      im.className = (cls || 'fd-scene') + ' fd-meadow';
      im.src = '/art/meadow-800.jpg';
      im.srcset = '/art/meadow-800.jpg 800w, /art/meadow.jpg 1600w';
      im.sizes = '(max-width: 700px) 90vw, 520px';
      im.width = 1600; im.height = 904; im.alt = ''; im.decoding = 'async';
      return im;
    }
    var fn = SCENES[variant] || SCENES.studio;
    return svg('0 0 160 90', cls || 'fd-scene', fn());
  }
  var SWATCH = ['#e4572e', '#f3a712', '#f0e6c8', '#29335c', '#669bbc', '#f4d77a', '#8e5572', '#2d2a32', '#ffcab1'];
  function psdArt(cls) {
    var kids = [];
    for (var i = 0; i < 9; i++) kids.push(s('rect', { x: (i % 3) * 20, y: Math.floor(i / 3) * 20, width: 20, height: 20, fill: SWATCH[i] }));
    kids.push(s('circle', { cx: 30, cy: 30, r: 11, fill: 'none', stroke: '#fff', 'stroke-width': 2, opacity: .85 }));
    return svg('0 0 60 60', cls || 'fd-scene', kids);
  }

  /* ---------- sample data ---------- */
  function buildTree(volName) {
    var id = 0;
    function D(name, created, modified, kids) { return { id: ++id, name: name, type: 'folder', created: created, modified: modified, children: kids || [] }; }
    function f(name, size, created, modified, extra) {
      var o = { id: ++id, name: name, type: 'file', size: size, created: created, modified: modified, cached: 0 };
      if (extra) for (var k in extra) o[k] = extra[k];
      return o;
    }
    var root = D(volName, '12 Sep 2026, 9:12 AM', 'Today, 2:18 PM', [
      D('Thesis 2027', '3 Feb 2026, 11:40 AM', 'Yesterday, 11:52 PM', [
        f('chapter_1_intro.pdf', 2418330, '3 Feb 2026, 11:42 AM', '2 days ago, 6:10 PM'),
        f('chapter_2_methods.pdf', 3905112, '9 Mar 2026, 4:05 PM', 'Yesterday, 11:52 PM'),
        f('figures_draft.pdf', 9742018, '21 Apr 2026, 1:15 PM', '5 days ago, 9:30 AM'),
        f('advisor_notes.md', 12407, '3 Feb 2026, 12:01 PM', '3 days ago, 10:04 AM'),
        f('references.bib', 88213, '3 Feb 2026, 11:58 AM', 'Last week, 3:44 PM')
      ]),
      D('Drone footage', '18 Oct 2026, 7:02 AM', '4 days ago, 7:48 PM', [
        f('DJI_0412_coastline.mov', 58734112768, '18 Oct 2026, 7:05 AM', '18 Oct 2026, 7:05 AM', { thumb: 'coast', dur: '37:12' }),
        f('DJI_0419_ridge.mov', 12604882944, '2 Nov 2026, 6:20 AM', '2 Nov 2026, 6:20 AM', { thumb: 'ridge', dur: '8:05' }),
        f('DJI_0423_old_town.mov', 31276544000, '4 days ago, 7:31 PM', '4 days ago, 7:48 PM', { thumb: 'town', dur: '19:40' })
      ]),
      D('Band practice', '1 Aug 2026, 8:30 PM', '2 weeks ago, 10:12 PM', [
        f('jam_2026-11-28.wav', 412334080, '2 weeks ago, 9:58 PM', '2 weeks ago, 10:12 PM'),
        f('bridge_take3.wav', 187220416, '1 Aug 2026, 9:14 PM', '1 Aug 2026, 9:14 PM'),
        f('riff_ideas.mp3', 8912331, '1 Aug 2026, 8:41 PM', '6 Sep 2026, 11:03 PM'),
        f('demo_mix_v2.mp3', 6402118, '6 Sep 2026, 10:20 PM', '6 Sep 2026, 10:20 PM')
      ]),
      D('Tax papers', '14 Jan 2026, 5:10 PM', 'Last month, 4:22 PM', [
        f('tax_return_2025.pdf', 486201, '14 Jan 2026, 5:12 PM', 'Last month, 4:22 PM'),
        f('receipts_q3.pdf', 1204882, '2 Oct 2026, 1:37 PM', '2 Oct 2026, 1:37 PM'),
        f('donation_receipts.pdf', 310442, '14 Jan 2026, 5:20 PM', '14 Jan 2026, 5:20 PM')
      ]),
      f('meadow_4k.mov', 38214503424, '3 days ago, 10:04 AM', '3 days ago, 10:04 AM', { thumb: 'meadow', dur: '24:16' }),
      f('album_cover.psd', 612448256, '9 Nov 2026, 3:15 PM', 'Yesterday, 8:41 PM'),
      f('ctf_writeups.md', 24118, '20 Jun 2026, 1:02 AM', 'Today, 2:18 PM'),
      f('lecture_notes.pdf', 18402816, '1 Sep 2026, 9:00 AM', '2 days ago, 11:26 AM'),
      f('dataset_v3.zip', 112094617600, '27 Nov 2026, 6:44 PM', '27 Nov 2026, 6:44 PM')
    ]);
    (function link(n, p) { n.parent = p; if (n.children) n.children.forEach(function (c) { link(c, n); }); })(root, null);
    root.nextId = id;
    return root;
  }
  function extOf(n) { if (n.type === 'folder') return ''; var i = n.name.lastIndexOf('.'); return i > 0 ? n.name.slice(i + 1).toLowerCase() : ''; }
  function kindOf(n) { if (n.type === 'folder') return 'Folder'; var k = KIND[extOf(n)]; return k ? k[0] : 'Document'; }
  function sizeOf(n) { if (n.type !== 'folder') return n.size; var t = 0; n.children.forEach(function (c) { t += sizeOf(c); }); return t; }
  function cachedOf(n) { if (n.type !== 'folder') return n.cached || 0; var t = 0; n.children.forEach(function (c) { t += cachedOf(c); }); return t; }
  function countFiles(n) { if (n.type !== 'folder') return 1; var t = 0; n.children.forEach(function (c) { t += countFiles(c); }); return t; }
  function pathOf(n) { var p = []; while (n && n.parent) { p.unshift(n.name); n = n.parent; } return p.join('/'); }
  function encOf(n) { return encFromPath(pathOf(n)); }
  function isVideo(n) { return extOf(n) === 'mov'; }
  function baseName(n) { var e = extOf(n); return e ? n.name.slice(0, n.name.length - e.length - 1) : n.name; }
  function streamPlan(n) {
    var e = extOf(n), size = n.size;
    if (size <= 200e6) return { partial: false, amount: size };
    if (e === 'mov') return { partial: true, amount: n.name === 'meadow_4k.mov' ? 86e6 : 60e6 + (fnv(n.name) % 70) * 1e6 };
    if (e === 'zip') return { partial: true, amount: 4.2e6, note: 'Only the archive\u2019s index was read.' };
    if (e === 'psd') return { partial: true, amount: 9.6e6, note: 'Quick Look read the embedded preview, nothing else.' };
    return { partial: true, amount: 38e6 + (fnv(n.name) % 30) * 1e6 };
  }

  /* ---------- the component ---------- */
  function Finder(host, opts) {
    var NAME = String(opts.name || 'Untitled');
    var INST = ++instN;
    var tree = buildTree(NAME);
    var nextId = tree.nextId;
    var st = {
      folder: tree, place: 'vol', ejected: false, view: 'icon', viewBtn: 'icon', google: false,
      searching: false, search: '', sel: null, hist: [], hidx: -1,
      menu: null, info: null, ql: null, rename: null, sideOpen: false
    };
    var PLACES = { recents: 'Recents', shared: 'Shared', applications: 'Applications', desktop: 'Desktop', documents: 'Documents', downloads: 'Downloads', hd: 'Macintosh HD' };
    var listeners = { scenario: [], interact: [], state: [] };
    var itemEls = {};
    var timers = [];
    var mq = (window.matchMedia ? window.matchMedia('(prefers-reduced-motion: reduce)') : null);
    function rm() { return !!(mq && mq.matches); }
    function later(fn, ms) { var t = setTimeout(function () { var i = timers.indexOf(t); if (i >= 0) timers.splice(i, 1); fn(); }, ms); timers.push(t); return t; }
    function emit(evt, arg) {
      (listeners[evt] || []).slice().forEach(function (cb) {
        try { cb(arg); } catch (e) { setTimeout(function () { throw e; }, 0); }
      });
    }

    /* ----- chrome ----- */
    var root = el('div', 'fd-root', {
      tabindex: '0', role: 'application', 'aria-roledescription': 'interactive demo',
      'aria-label': 'Finder window showing ' + NAME + ', an encrypted drive in the sidebar'
    });
    function lights() {
      return el('div', 'fd-lights', { 'aria-hidden': 'true' }, [el('span', 'fd-l fd-l1'), el('span', 'fd-l fd-l2'), el('span', 'fd-l fd-l3')]);
    }
    function tbtn(icon, label, fn, cls) {
      var b = el('button', 'fd-tb' + (cls ? ' ' + cls : ''), { type: 'button', 'aria-label': label, title: label });
      b.appendChild(sym(icon));
      b.addEventListener('click', function (e) { e.stopPropagation(); fn(e); });
      return b;
    }
    var side = el('nav', 'fd-side', { 'aria-label': 'Sidebar' });
    var sideHead = el('div', 'fd-side-head', null, [lights()]);
    var sideIn = el('div', 'fd-side-in');
    side.appendChild(sideHead); side.appendChild(sideIn);

    var main = el('div', 'fd-main');
    var bar = el('div', 'fd-bar');
    var barLights = lights(); barLights.className += ' fd-bar-lights';
    var sideBtn = tbtn('sidebar', 'Show sidebar', function () { setSide(!st.sideOpen); }, 'fd-side-btn');
    var backBtn = tbtn('back', 'Back', goBack, 'fd-nav-b');
    var fwdBtn = tbtn('fwd', 'Forward', goFwd, 'fd-nav-f');
    var titleEl = el('div', 'fd-title');
    var seg = el('div', 'fd-seg', { role: 'group', 'aria-label': 'View' });
    var viewBtns = {};
    [['icon', 'grid', 'as Icons'], ['list', 'list', 'as List'], ['column', 'columns', 'in Columns'], ['gallery', 'gallery', 'in Gallery']].forEach(function (v) {
      var b = tbtn(v[1], 'View ' + v[2], function () { setView(v[0]); }, 'fd-seg-b fd-seg-' + v[0]);
      viewBtns[v[0]] = b; seg.appendChild(b);
    });
    var lockBtn = el('button', 'fd-tb fd-lockbtn', { type: 'button', 'aria-pressed': 'false', title: 'Show what your cloud sees', 'aria-label': 'Show what your cloud sees' });
    lockBtn.appendChild(sym('lock'));
    lockBtn.appendChild(el('span', 'fd-lockbtn-t', { text: 'What your cloud sees' }));
    lockBtn.addEventListener('click', function (e) { e.stopPropagation(); setGoogle(!st.google); });
    var infoBtn = tbtn('info', 'Get Info', function () { showInfo(st.sel || tree); }, 'fd-info-btn');
    var searchBtn = tbtn('search', 'Search', function () { setSearch(!st.searching); }, 'fd-search-btn');
    [barLights, sideBtn, el('div', 'fd-navs', null, [backBtn, fwdBtn]), titleEl, el('div', 'fd-grow'), seg, lockBtn, infoBtn, searchBtn].forEach(function (n) { bar.appendChild(n); });

    var scope = el('div', 'fd-scope');
    var searchInput = el('input', 'fd-search', { type: 'text', 'aria-label': 'Search this folder', placeholder: 'Search', autocomplete: 'off', spellcheck: 'false' });
    var scopeDone = el('button', 'fd-scope-done', { type: 'button', text: 'Done' });
    scope.appendChild(el('div', 'fd-search-wrap', null, [sym('search', 'fd-search-ic'), searchInput]));
    scope.appendChild(scopeDone);
    searchInput.addEventListener('input', function () { st.search = searchInput.value; st.sel = null; renderContent(); updateStatus(); });
    searchInput.addEventListener('keydown', function (e) {
      if (e.key === 'Escape') { e.preventDefault(); e.stopPropagation(); setSearch(false); root.focus({ preventScroll: true }); }
      else if (e.key === 'ArrowDown' || e.key === 'Enter') {
        e.preventDefault(); e.stopPropagation();
        var v = visibleItems(); if (v.length) { select(v[0]); root.focus({ preventScroll: true }); }
      }
    });
    scopeDone.addEventListener('click', function () { setSearch(false); });

    var area = el('div', 'fd-area');
    var banner = el('div', 'fd-banner', { role: 'status' }, [sym('lock', 'fd-banner-ic'), el('span', null, { text: 'This is all your cloud provider stores: scrambled names and sizes.' })]);
    var scroll = el('div', 'fd-scroll', { role: 'listbox', 'aria-label': 'Files' });
    area.appendChild(banner); area.appendChild(scroll);
    var status = el('div', 'fd-status', { 'aria-live': 'polite' });
    [bar, scope, area, status].forEach(function (n) { main.appendChild(n); });

    var scrim = el('div', 'fd-scrim');
    scrim.addEventListener('click', function () { setSide(false); });
    var pills = el('div', 'fd-pills');
    var toastEl = el('div', 'fd-toast', { role: 'status' });
    var appWin = el('div', 'fd-app', { role: 'dialog', 'aria-label': 'Lockling app' });
    var cursorEl = el('div', 'fd-cursor', { 'aria-hidden': 'true' }, [svg('0 0 24 24', 'fd-cursor-svg', [
      s('path', { d: 'M5 2.6v16.6l4.3-4.1 2.8 6.4 3-1.3-2.8-6.3h6z', fill: '#111', stroke: '#fff', 'stroke-width': 1.5, 'stroke-linejoin': 'round' })
    ])]);
    var replayText = el('span', null, { text: 'Open Lockling app' });
    var replayBtn = el('button', 'fd-pill fd-replay fd-show', { type: 'button' }, [sym('lock'), replayText]);
    replayBtn.addEventListener('click', function (e) { e.stopPropagation(); if (st.app) closeApp(); else openApp('deleted'); });
    pills.appendChild(replayBtn);

    [side, main, scrim, pills, toastEl, appWin, cursorEl].forEach(function (n) { root.appendChild(n); });
    host.appendChild(root);

    /* ----- sizing ----- */
    function measure() {
      var w = root.getBoundingClientRect().width || host.clientWidth || 900;
      root.classList.toggle('fd-narrow', w < 640);
      root.classList.toggle('fd-xs', w < 460);
      root.classList.toggle('fd-mid', w < 900);
      if (w >= 640 && st.sideOpen) setSide(false);
      if (st.menu) closeMenu();
    }
    measure();
    var ro = null;
    if (window.ResizeObserver) { ro = new ResizeObserver(function () { measure(); }); ro.observe(root); }
    else window.addEventListener('resize', measure);
    function narrow() { return root.classList.contains('fd-narrow'); }

    /* ----- rendering ----- */
    function label(n) { return st.google ? encOf(n) : n.name; }
    function art(n) {
      if (st.google) return n.type === 'folder' ? iconFolder(true) : iconBlob(pathOf(n));
      if (n.type === 'folder') return iconFolder(false);
      var e = extOf(n);
      if (e === 'mov') return el('span', 'fd-vt', null, [videoArt(n.thumb || 'studio')]);
      if (e === 'psd') return el('span', 'fd-vt fd-sq', null, [psdArt()]);
      return iconDoc(e, n.name);
    }
    function subText(n) {
      if (n.uploading) return n.uploading.done ? 'Uploaded' : (n.uploading.paused ? 'Paused \u00b7 ' : 'Uploading ') + Math.floor(n.uploading.pct) + '%';
      if (n.type === 'folder') return n.children.length + (n.children.length === 1 ? ' item' : ' items');
      return fmtSize(n.size);
    }
    function visibleItems() {
      if (st.ejected || st.place !== 'vol') return [];
      var q = st.search.trim().toLowerCase();
      return st.folder.children.filter(function (c) { return !q || label(c).toLowerCase().indexOf(q) >= 0; });
    }
    function ring(pct) {
      var C = 2 * Math.PI * 8;
      var arc = s('circle', { cx: 11, cy: 11, r: 8, fill: 'none', stroke: 'currentColor', 'stroke-width': 3, 'stroke-linecap': 'round', 'stroke-dasharray': C, 'stroke-dashoffset': C * (1 - pct / 100), transform: 'rotate(-90 11 11)' });
      var g = svg('0 0 22 22', 'fd-ring', [s('circle', { cx: 11, cy: 11, r: 10, 'class': 'fd-ring-bg' }), s('circle', { cx: 11, cy: 11, r: 8, fill: 'none', 'class': 'fd-ring-track', 'stroke-width': 3 }), arc]);
      return { el: g, set: function (p) { arc.setAttribute('stroke-dashoffset', String(C * (1 - p / 100))); } };
    }
    function badges() { /* no badges: Finder shows none for these files */ }
    function renderSide() {
      clear(sideIn);
      function row(key, text, icon) {
        var on = (key === 'vol' && st.place === 'vol' && !st.ejected) || key === st.place;
        var b = el('button', 'fd-srow' + (on ? ' fd-on' : ''), { type: 'button', 'aria-current': on ? 'true' : null });
        b.appendChild(sym(icon, 'fd-sico'));
        b.appendChild(el('span', 'fd-slb', { text: text }));
        b.addEventListener('click', function () { setSide(false); goPlace(key); });
        return b;
      }
      sideIn.appendChild(row('recents', 'Recents', 'clock'));
      sideIn.appendChild(row('shared', 'Shared', 'shared'));
      sideIn.appendChild(el('div', 'fd-shd', { text: 'Favorites' }));
      sideIn.appendChild(row('applications', 'Applications', 'apps'));
      sideIn.appendChild(row('desktop', 'Desktop', 'desktop'));
      sideIn.appendChild(row('documents', 'Documents', 'docs'));
      sideIn.appendChild(row('downloads', 'Downloads', 'downloads'));
      sideIn.appendChild(el('div', 'fd-shd', { text: 'Locations' }));
      if (!st.ejected) {
        sideIn.appendChild(row('vol', NAME, 'drive'));
      }
      sideIn.appendChild(row('hd', 'Macintosh HD', 'hd'));
    }
    function renderBar() {
      var t;
      if (st.ejected) t = NAME;
      else if (st.place !== 'vol') t = PLACES[st.place];
      else t = (st.google && st.folder !== tree) ? encOf(st.folder) : st.folder.name;
      titleEl.textContent = t;
      titleEl.classList.toggle('fd-mono', st.google && st.folder !== tree && st.place === 'vol');
      backBtn.disabled = st.hidx <= 0;
      fwdBtn.disabled = st.hidx >= st.hist.length - 1;
      for (var k in viewBtns) {
        viewBtns[k].classList.toggle('fd-on', k === st.viewBtn);
        viewBtns[k].setAttribute('aria-pressed', String(k === st.viewBtn));
      }
      lockBtn.classList.toggle('fd-on', st.google);
      lockBtn.setAttribute('aria-pressed', String(st.google));
      var live = !st.ejected && st.place === 'vol';
      infoBtn.disabled = !live; lockBtn.disabled = !live; searchBtn.disabled = !live;
      searchBtn.classList.toggle('fd-on', st.searching);
      root.classList.toggle('fd-searching', st.searching);
      root.classList.toggle('fd-google', st.google && live);
      searchInput.setAttribute('placeholder', 'Search \u201c' + (st.folder === tree ? NAME : st.folder.name) + '\u201d');
    }
    var scrambles = [];
    function stopScrambles() { scrambles.forEach(function (t) { clearInterval(t); }); scrambles = []; }
    function scramble(node, from, to) {
      if (rm() || from === to) { node.textContent = to; return; }
      var t0 = Date.now(), dur = 460;
      var alpha = st.google ? B32 : 'abcdefghijklmnopqrstuvwxyz_0123456789';
      var t = setInterval(function () {
        var p = Math.min(1, (Date.now() - t0) / dur);
        var len = Math.round(from.length + (to.length - from.length) * p);
        var lock = Math.floor(to.length * p);
        var out = '';
        for (var i = 0; i < len; i++) out += i < lock ? to.charAt(i) : alpha.charAt(Math.floor(Math.random() * alpha.length));
        node.textContent = out;
        if (p >= 1) { clearInterval(t); node.textContent = to; }
      }, 32);
      scrambles.push(t);
    }
    function emptyState(icon, title, btnText, fn) {
      var box = el('div', 'fd-empty');
      if (icon) box.appendChild(icon);
      box.appendChild(el('div', 'fd-empty-t', { text: title }));
      if (btnText) {
        var b = el('button', 'fd-linkbtn', { type: 'button', text: btnText });
        b.addEventListener('click', function (e) { e.stopPropagation(); fn(); });
        box.appendChild(b);
      }
      return box;
    }
    function renderContent(scrambleFrom) {
      var keep = scroll.scrollTop;
      stopScrambles();
      clear(scroll);
      itemEls = {};
      scroll.classList.toggle('fd-listmode', st.view === 'list');
      if (st.ejected) {
        var ic = el('div', 'fd-empty-ic fd-dim'); ic.appendChild(iconVolume());
        scroll.appendChild(emptyState(ic, NAME + ' was ejected', 'Mount again', mountAgain));
        return;
      }
      if (st.place !== 'vol') {
        scroll.appendChild(emptyState(null, 'This demo only shows ' + NAME, 'Go to ' + NAME, function () { goPlace('vol'); }));
        return;
      }
      var items = visibleItems();
      if (!items.length) {
        scroll.appendChild(emptyState(null, st.search.trim() ? 'No results for \u201c' + st.search.trim() + '\u201d' : 'This folder is empty', null));
        return;
      }
      if (st.view === 'list') {
        var head = el('div', 'fd-lhead', { 'aria-hidden': 'true' }, [
          el('span', 'fd-c-name', { text: 'Name' }), el('span', 'fd-c-date', { text: 'Date Modified' }),
          el('span', 'fd-c-size', { text: 'Size' }), el('span', 'fd-c-kind', { text: 'Kind' })]);
        scroll.appendChild(head);
        var list = el('div', 'fd-list');
        items.forEach(function (n) { list.appendChild(listRow(n)); });
        scroll.appendChild(list);
      } else {
        var grid = el('div', 'fd-grid');
        items.forEach(function (n) { grid.appendChild(iconItem(n)); });
        scroll.appendChild(grid);
      }
      if (scrambleFrom) {
        items.forEach(function (n) {
          var r = itemEls[n.id];
          if (r) { var from = scrambleFrom === 'g' ? n.name : encOf(n); scramble(r.lb, from, label(n)); }
        });
      }
      scroll.scrollTop = keep;
    }
    function itemId(n) { return 'fdi' + INST + '-' + n.id; }
    function iconItem(n) {
      var sel = st.sel === n;
      var it = el('div', 'fd-it' + (sel ? ' fd-sel' : '') + (n.uploading && !n.uploading.done ? ' fd-busy' : ''), { role: 'option', 'aria-selected': String(sel), id: itemId(n) });
      var ic = el('div', 'fd-ic');
      ic.appendChild(art(n));
      var rg = null;
      if (n.uploading && !n.uploading.done) { rg = ring(n.uploading.pct); ic.appendChild(rg.el); }
      var lbw = el('div', 'fd-lbw');
      var lb = el('span', 'fd-lb' + (st.google ? ' fd-mono' : ''), { text: label(n) });
      lbw.appendChild(lb);
      badges(n, lbw);
      var sub = el('div', 'fd-sub', { text: subText(n) });
      it.appendChild(ic); it.appendChild(lbw); it.appendChild(sub);
      itemEls[n.id] = { root: it, lb: lb, lbw: lbw, sub: sub, ring: rg, node: n };
      return it;
    }
    function listRow(n) {
      var sel = st.sel === n;
      var row = el('div', 'fd-row' + (sel ? ' fd-sel' : ''), { role: 'option', 'aria-selected': String(sel), id: itemId(n) });
      var nm = el('span', 'fd-c-name');
      var ic = el('span', 'fd-sm'); ic.appendChild(art(n));
      var lb = el('span', 'fd-rlb' + (st.google ? ' fd-mono' : ''), { text: label(n) });
      nm.appendChild(ic); nm.appendChild(lb); badges(n, nm);
      var sizeT = n.uploading && !n.uploading.done ? subText(n) : (n.type === 'folder' ? '--' : fmtSize(n.size));
      var sz = el('span', 'fd-c-size', { text: sizeT });
      row.appendChild(nm);
      row.appendChild(el('span', 'fd-c-date', { text: n.modified }));
      row.appendChild(sz);
      row.appendChild(el('span', 'fd-c-kind', { text: st.google ? (n.type === 'folder' ? 'Folder' : 'Encrypted data') : kindOf(n) }));
      itemEls[n.id] = { root: row, lb: lb, lbw: nm, sub: sz, ring: null, node: n };
      return row;
    }
    function updateStatus() {
      var txt;
      if (st.ejected) txt = 'Not mounted';
      else if (st.place !== 'vol') txt = '0 items';
      else {
        var v = visibleItems(), total = st.folder.children.length;
        var lead;
        if (st.sel && v.indexOf(st.sel) >= 0) lead = '1 of ' + v.length + ' selected';
        else if (st.search.trim()) lead = v.length + (v.length === 1 ? ' result' : ' results');
        else lead = total + (total === 1 ? ' item' : ' items');
        txt = lead;
      }
      status.textContent = txt;
    }
    function render(scrambleFrom) { renderSide(); renderBar(); renderContent(scrambleFrom); updateStatus(); }

    /* ----- selection & navigation ----- */
    function select(n) {
      st.sel = n;
      for (var id in itemEls) {
        var r = itemEls[id];
        var on = r.node === n;
        r.root.classList.toggle('fd-sel', on);
        r.root.setAttribute('aria-selected', String(on));
      }
      if (n && itemEls[n.id]) root.setAttribute('aria-activedescendant', itemId(n));
      else root.removeAttribute('aria-activedescendant');
      updateStatus();
    }
    function closeTransient() { closeMenu(); closePreview(); commitRename(); }
    function go(entry, push) {
      closeTransient();
      st.place = entry.place; st.folder = entry.folder || tree;
      if (push) { st.hist = st.hist.slice(0, st.hidx + 1); st.hist.push(entry); st.hidx = st.hist.length - 1; }
      st.sel = null;
      if (st.searching) { st.searching = false; st.search = ''; searchInput.value = ''; }
      scroll.scrollTop = 0;
      render();
    }
    function goPlace(key) {
      if (key === 'vol') { if (st.ejected) { mountAgain(); return; } go({ place: 'vol', folder: tree }, true); }
      else go({ place: key }, true);
    }
    function goBack() { if (st.hidx > 0) { st.hidx--; go(st.hist[st.hidx], false); } }
    function goFwd() { if (st.hidx < st.hist.length - 1) { st.hidx++; go(st.hist[st.hidx], false); } }
    function goUp() { if (st.place === 'vol' && st.folder.parent) { var from = st.folder; go({ place: 'vol', folder: st.folder.parent }, true); select(from); } }
    function openNode(n) {
      if (!n) return;
      if (n.type === 'folder') go({ place: 'vol', folder: n }, true);
      else if (isCloudMov(n)) streamOpen(n);
      else openPreview(n);
    }
    function setView(v) {
      st.viewBtn = v;
      st.view = (v === 'list' || v === 'column') ? 'list' : 'icon';
      closeMenu(); commitRename();
      renderBar(); renderContent();
    }
    function setSide(open) {
      st.sideOpen = !!open && narrow();
      root.classList.toggle('fd-side-open', st.sideOpen);
      sideBtn.setAttribute('aria-expanded', String(st.sideOpen));
    }
    function setSearch(on) {
      if (on && (st.ejected || st.place !== 'vol')) return;
      st.searching = !!on;
      if (!on) { st.search = ''; searchInput.value = ''; }
      renderBar(); renderContent(); updateStatus();
      if (on) later(function () { try { searchInput.focus({ preventScroll: true }); } catch (e) { /* ignore */ } }, 30);
    }

    /* ----- Google view ----- */
    function setGoogle(on) {
      on = !!on;
      if (on === st.google) return;
      if (st.ejected || st.place !== 'vol') return;
      commitRename(); closeMenu();
      st.google = on;
      renderBar(); renderContent(on ? 'g' : 'p'); updateStatus();
    }

    /* ----- toast ----- */
    var toastT = null, toastV = null, toastAct = null;
    /* Only the "Show name in Google Drive" illustration uses this; Finder itself shows no toasts. */
    function toast(msg, o) {
      o = o || {};
      clear(toastEl);
      var m = el('span', 'fd-toast-m');
      if (o.lead) m.appendChild(el('span', 'fd-toast-lead', { text: o.lead }));
      m.appendChild(el('span', o.mono ? 'fd-mono fd-toast-mono' : null, { text: msg }));
      toastEl.appendChild(m);
      var act = null;
      if (o.action) {
        act = el('button', 'fd-toast-a', { type: 'button', text: o.action });
        act.addEventListener('click', function (e) { e.stopPropagation(); hideToast(); o.fn(); });
        toastEl.appendChild(act);
      }
      toastAct = act;
      toastEl.classList.add('fd-show');
      if (toastT) clearTimeout(toastT);
      if (toastV) { vc.tickers = vc.tickers.filter(function (f) { return f !== toastV; }); toastV = null; }
      if (vc.on) {
        var tdue = vc.t + (o.ms || 4200);
        toastV = function () { if (vc.t >= tdue) { toastV = null; hideToast(); return true; } return false; };
        vc.tickers.push(toastV);
      } else toastT = setTimeout(hideToast, o.ms || 4200);
      return act;
    }
    function hideToast() {
      toastEl.classList.remove('fd-show');
      if (toastT) { clearTimeout(toastT); toastT = null; }
      if (toastV) { vc.tickers = vc.tickers.filter(function (f) { return f !== toastV; }); toastV = null; }
    }

    /* ----- context menu ----- */
    function pt(e) { var r = root.getBoundingClientRect(); return { x: e.clientX - r.left, y: e.clientY - r.top }; }
    function closeMenu() { if (!st.menu) return; detach(st.menu.el); st.menu = null; }
    function openMenu(rows, x, y) {
      closeMenu();
      var m = el('div', 'fd-menu', { role: 'menu' });
      var items = [];
      rows.forEach(function (r) {
        if (r.sep) { m.appendChild(el('div', 'fd-msep', { role: 'separator' })); return; }
        if (r.tags) {
          var tr = el('div', 'fd-mtags', { role: 'group', 'aria-label': 'Tags' });
          TAGS.forEach(function (t) {
            var b = el('button', 'fd-mtag' + (r.current === t[0] ? ' fd-on' : ''), { type: 'button', 'aria-label': 'Tag ' + t[0], title: t[0].charAt(0).toUpperCase() + t[0].slice(1) });
            b.style.background = t[1];
            b.addEventListener('click', function (e) { e.stopPropagation(); closeMenu(); r.fn(t[0]); });
            tr.appendChild(b);
          });
          m.appendChild(tr); return;
        }
        var b = el('button', 'fd-mi' + (r.check ? ' fd-checked' : ''), { type: 'button', role: r.check != null ? 'menuitemcheckbox' : 'menuitem' });
        if (r.check != null) b.setAttribute('aria-checked', String(!!r.check));
        var ck = el('span', 'fd-mck'); if (r.check) ck.appendChild(sym('check'));
        b.appendChild(ck);
        b.appendChild(el('span', 'fd-mlb', { text: r.label }));
        if (r.key) b.appendChild(el('span', 'fd-mkey', { text: r.key }));
        if (r.disabled) { b.disabled = true; b.classList.add('fd-dis'); }
        var entry = { el: b, act: r.act, fn: r.fn, disabled: !!r.disabled };
        b.addEventListener('pointerenter', function () { hot(items.indexOf(entry)); });
        b.addEventListener('click', function (e) { e.stopPropagation(); if (entry.disabled) return; closeMenu(); r.fn(); });
        items.push(entry);
        m.appendChild(b);
      });
      root.appendChild(m);
      var W = root.clientWidth || 800, H = root.clientHeight || 560;
      var w = m.offsetWidth || 230, h = m.offsetHeight || 300;
      var px = x, py = y;
      if (px + w > W - 6) px = Math.max(6, x - w);
      if (px + w > W - 6) px = Math.max(6, W - w - 6);
      if (py + h > H - 6) py = Math.max(6, H - h - 6);
      m.style.left = px + 'px'; m.style.top = py + 'px';
      if (h > H - 12) { m.style.maxHeight = (H - 12) + 'px'; m.style.top = '6px'; }
      st.menu = { el: m, items: items, idx: -1 };
      later(function () { m.classList.add('fd-in'); }, 10);
      return st.menu;
    }
    function hot(i) {
      if (!st.menu) return;
      st.menu.items.forEach(function (it, j) { it.el.classList.toggle('fd-hot', j === i); });
      st.menu.idx = i;
    }
    function menuKey(e) {
      var m = st.menu, n = m.items.length;
      if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
        e.preventDefault();
        var d = e.key === 'ArrowDown' ? 1 : -1, i = m.idx;
        for (var k = 0; k < n; k++) { i = (i + d + n) % n; if (!m.items[i].disabled) break; }
        hot(i);
      } else if (e.key === 'Enter' || e.key === ' ') {
        e.preventDefault();
        var it = m.items[m.idx];
        if (it && !it.disabled) { closeMenu(); it.fn(); }
      } else if (e.key === 'Escape' || e.key === 'Tab') { e.preventDefault(); closeMenu(); }
    }
    function menuEntry(act) {
      if (!st.menu) return null;
      for (var i = 0; i < st.menu.items.length; i++) if (st.menu.items[i].act === act) return st.menu.items[i];
      return null;
    }
    function itemMenu(n, x, y) {
      var isFile = n.type === 'file';
      var kept = isFile ? !!n.keep : allKept(n);
      return openMenu([
        { label: 'Open', act: 'open', key: '\u2318O', fn: function () { openNode(n); } },
        { label: 'Quick Look', act: 'ql', key: 'Space', fn: function () { openPreview(n); } },
        { label: 'Get Info', act: 'info', key: '\u2318I', fn: function () { showInfo(n); } },
        { label: 'Rename', act: 'rename', disabled: st.google, fn: function () { startRename(n); } },
        { label: 'Duplicate', act: 'dup', disabled: !!(n.uploading && !n.uploading.done), fn: function () { duplicate(n); } },
        { label: 'Move to Trash', act: 'trash', key: '\u2318\u232b', fn: function () { trash(n); } },
        { sep: true },
        { label: 'Copy', act: 'copy', key: '\u2318C', fn: function () { /* Finder copies silently */ } },
        { label: 'Copy Lockling Link', act: 'share', fn: function () { copyLink(n); } },
        { sep: true },
        { label: kept ? 'Remove Download' : 'Keep Downloaded', act: 'keep', fn: function () { setKeep(n, !kept); } },
        { label: 'Show name in the cloud', act: 'gname', fn: function () { showGName(n); } }
      ], x, y);
    }
    function bgMenu(x, y) {
      return openMenu([
        { label: 'New Folder', act: 'newfolder', key: '\u21e7\u2318N', disabled: st.google, fn: newFolder },
        { label: 'Get Info', act: 'info', key: '\u2318I', fn: function () { showInfo(tree); } },
        { sep: true },
        { label: 'View as Icons', act: 'vicon', check: st.view === 'icon', fn: function () { setView('icon'); } },
        { label: 'View as List', act: 'vlist', check: st.view === 'list', fn: function () { setView('list'); } },
        { sep: true },
        { label: st.google ? 'Show real names' : 'Show what your cloud sees', act: 'google', fn: function () { setGoogle(!st.google); } }
      ], x, y);
    }

    /* ----- actions ----- */
    function allKept(n) {
      if (n.type === 'file') return !!n.keep;
      var files = [];
      (function walk(x) { if (x.type === 'file') files.push(x); else x.children.forEach(walk); })(n);
      return files.length > 0 && files.every(function (f) { return f.keep; });
    }
    function setKeep(n, on) {
      (function walk(x) {
        if (x.type === 'file') {
          if (x.uploading && !x.uploading.done) return;
          x.keep = on;
          x.cached = on ? x.size : (x.streamed || 0);
        } else x.children.forEach(walk);
      })(n);
      renderContent(); updateStatus();
      /* Finder shows nothing here */
    }
    function showGName(n) {
      toast(encOf(n), { lead: 'In the cloud: ', mono: true, ms: 5200 });
      var r = itemEls[n.id];
      if (r) {
        var lb = r.lb, orig = label(n);
        if (!st.google) {
          scramble(lb, orig, encOf(n));
          r.root.classList.add('fd-flash');
          later(function () { if (lb.parentNode && !st.google) { scramble(lb, encOf(n), n.name); } r.root.classList.remove('fd-flash'); }, 2400);
        }
      }
    }
    function uniqueName(parent, want) {
      var names = {}; parent.children.forEach(function (c) { names[c.name] = 1; });
      if (!names[want]) return want;
      var dot = want.lastIndexOf('.'), base = dot > 0 ? want.slice(0, dot) : want, ext = dot > 0 ? want.slice(dot) : '';
      for (var i = 2; i < 999; i++) if (!names[base + ' ' + i + ext]) return base + ' ' + i + ext;
      return want + ' ' + Date.now();
    }
    function clone(n, parent) {
      var c = {};
      for (var k in n) if (k !== 'children' && k !== 'parent' && k !== 'uploading') c[k] = n[k];
      c.id = ++nextId; c.parent = parent; c.cached = 0; c.keep = false; c.streamed = 0;
      if (n.children) c.children = n.children.map(function (x) { return clone(x, c); });
      return c;
    }
    function duplicate(n) {
      var p = n.parent;
      var c = clone(n, p);
      var dot = n.type === 'file' ? n.name.lastIndexOf('.') : -1;
      c.name = uniqueName(p, dot > 0 ? n.name.slice(0, dot) + ' copy' + n.name.slice(dot) : n.name + ' copy');
      c.created = c.modified = nowLabel();
      p.children.splice(p.children.indexOf(n) + 1, 0, c);
      st.sel = c;
      renderContent(); updateStatus();
    }
    /* Move to Trash just makes the item disappear. It waits in Recently Deleted
       in the Lockling app, where Restore brings it back into Finder. */
    var deleted = [];
    function trash(n) {
      if (!n || !n.parent) return;
      closeMenu(); commitRename();
      if (st.info && st.info.node === n) closeInfo();
      if (st.ql && st.ql.node === n) closePreview();
      if (n.uploading && !n.uploading.done) stopUpload();
      var p = n.parent, idx = p.children.indexOf(n);
      if (idx < 0) return;
      var r = itemEls[n.id];
      var finish = function () {
        var i = p.children.indexOf(n);
        if (i >= 0) p.children.splice(i, 1);
        if (st.sel === n) st.sel = null;
        renderContent(); updateStatus();
      };
      if (r && !rm() && !vc.on) { r.root.classList.add('fd-out'); later(finish, 170); } else finish();
      deleted.push({ node: n, parent: p, index: idx });
      if (st.app) renderApp();
    }
    function putBack(d) {
      deleted = deleted.filter(function (x) { return x !== d; });
      if (d.parent.children.indexOf(d.node) < 0) d.parent.children.splice(Math.min(d.index, d.parent.children.length), 0, d.node);
    }
    function restoreDeleted(d) {
      putBack(d);
      if (st.place === 'vol' && st.folder === d.parent) { renderContent(); var r = itemEls[d.node.id]; if (r) r.root.classList.add('fd-back'); }
      updateStatus(); renderApp();
    }
    function restoreAll() { deleted.slice().forEach(putBack); }

    /* ----- the Lockling app window (separate from Finder) ----- */
    st.app = null;
    function openApp(section, link) { st.app = { section: section, link: link || null, rows: {}, side: {} }; renderApp(); appWin.classList.add('fd-show'); }
    function closeApp() { st.app = null; appWin.classList.remove('fd-show'); }
    function renderApp() {
      if (!st.app) return;
      var a = st.app; a.rows = {}; a.side = {};
      clear(appWin);
      appWin.classList.toggle('fd-app-small', a.section === 'link');
      var bar2 = el('div', 'fd-app-bar');
      var x = el('button', 'fd-app-x', { type: 'button', 'aria-label': 'Close Lockling window' });
      x.addEventListener('click', function (e) { e.stopPropagation(); closeApp(); });
      a.close = x;
      bar2.appendChild(x);
      bar2.appendChild(el('span', 'fd-app-title', { text: a.section === 'link' ? 'Lockling \u00b7 Link copied' : NAME }));
      appWin.appendChild(bar2);
      var body = el('div', 'fd-app-body');
      if (a.section === 'link') {
        var lk = a.link;
        var m = el('div', 'fd-app-main fd-app-linkbox');
        m.appendChild(el('div', 'fd-app-h', { text: lk.name }));
        m.appendChild(el('div', 'fd-app-sub', { text: 'The link is on your clipboard. Anyone with it can open the file until it expires.' }));
        m.appendChild(el('div', 'fd-app-link fd-mono', { text: lk.url }));
        m.appendChild(el('div', 'fd-app-sub', { text: 'Expires in 7 days' }));
        body.appendChild(m);
        appWin.appendChild(body); return;
      }
      var side2 = el('div', 'fd-app-side');
      [['deleted', 'Recently Deleted'], ['kept', 'Kept on This Mac']].forEach(function (r) {
        var b = el('button', 'fd-app-row' + (a.section === r[0] ? ' fd-on' : ''), { type: 'button', text: r[1] });
        b.addEventListener('click', function (e) { e.stopPropagation(); a.section = r[0]; renderApp(); });
        a.side[r[0]] = b; side2.appendChild(b);
      });
      body.appendChild(side2);
      var main2 = el('div', 'fd-app-main');
      if (a.section === 'deleted') {
        main2.appendChild(el('div', 'fd-app-h', { text: 'Recently Deleted' }));
        main2.appendChild(el('div', 'fd-app-sub', { text: 'Items stay here for 30 days.' }));
        if (!deleted.length) main2.appendChild(el('div', 'fd-app-empty', { text: 'Nothing here.' }));
        deleted.forEach(function (d) {
          var row = el('div', 'fd-app-item');
          var ic = el('span', 'fd-app-ic'); ic.appendChild(art(d.node));
          row.appendChild(ic);
          row.appendChild(el('span', 'fd-app-nm', null, [el('b', null, { text: d.node.name }), el('small', null, { text: 'Deleted today \u00b7 30 days left' })]));
          var rb = el('button', 'fd-app-btn', { type: 'button', text: 'Restore' });
          rb.addEventListener('click', function (e) { e.stopPropagation(); restoreDeleted(d); });
          var db = el('button', 'fd-app-btn fd-app-btn2', { type: 'button', text: 'Delete Now' });
          db.addEventListener('click', function (e) { e.stopPropagation(); deleted = deleted.filter(function (x) { return x !== d; }); renderApp(); });
          row.appendChild(rb); row.appendChild(db);
          a.rows[d.node.id] = { row: row, restore: rb };
          main2.appendChild(row);
        });
      } else {
        main2.appendChild(el('div', 'fd-app-h', { text: 'Kept on This Mac' }));
        var kept2 = [];
        (function walk(x) { if (x.type === 'file') { if (x.keep) kept2.push(x); } else x.children.forEach(walk); })(tree);
        if (!kept2.length) main2.appendChild(el('div', 'fd-app-empty', { text: 'Files you keep stay on this Mac. Everything else is online only.' }));
        kept2.forEach(function (f) {
          var row = el('div', 'fd-app-item');
          var ic = el('span', 'fd-app-ic'); ic.appendChild(art(f));
          row.appendChild(ic);
          row.appendChild(el('span', 'fd-app-nm', null, [el('b', null, { text: f.name }), el('small', null, { text: fmtSize(f.size) })]));
          var sb = el('button', 'fd-app-btn', { type: 'button', text: 'Stop Keeping' });
          sb.addEventListener('click', function (e) { e.stopPropagation(); setKeep(f, false); renderApp(); });
          row.appendChild(sb);
          main2.appendChild(row);
        });
      }
      body.appendChild(main2);
      appWin.appendChild(body);
    }
    function copyLink(n) {
      openApp('link', { name: n.name, url: 'https://actuallyopenmount.space/s#1xK9mQ7b.7f3a9c2e.Qm2dT8' });
    }
    /* Finder's own cloud-download ring on the icon while a cloud-only file opens. */
    function ringOn(n) {
      var r = itemEls[n.id]; if (!r || r.ring) return;
      var host2 = r.root.querySelector('.fd-ic') || r.root.querySelector('.fd-sm');
      if (!host2) return;
      var rg = ring(0); host2.appendChild(rg.el); r.ring = rg; r.root.classList.add('fd-busy');
    }
    function ringSet(n, p) { var r = itemEls[n.id]; if (r && r.ring) r.ring.set(p); }
    function ringOff(n) {
      var r = itemEls[n.id];
      if (r && r.ring) { detach(r.ring.el); r.ring = null; r.root.classList.remove('fd-busy'); }
    }
    function isCloudMov(n) { return n.type === 'file' && extOf(n) === 'mov' && !n.keep && !n.streamed; }
    function streamOpen(n) {
      n.streamed = 1; ringOn(n);
      var p = 0;
      (function tick() {
        p += 6; ringSet(n, p);
        if (p >= 30) { ringOff(n); openPreview(n); return; }
        later(tick, 110);
      })();
    }
    function newFolder() {
      if (st.ejected || st.place !== 'vol' || st.google) return;
      if (st.searching) setSearch(false);
      var n = { id: ++nextId, name: uniqueName(st.folder, 'untitled folder'), type: 'folder', children: [], parent: st.folder, created: nowLabel(), modified: nowLabel() };
      st.folder.children.push(n);
      st.sel = n;
      renderContent(); updateStatus();
      startRename(n);
    }
    function startRename(n) {
      if (st.google) return;
      commitRename();
      var r = itemEls[n.id];
      if (!r) return;
      select(n);
      var input = el('input', 'fd-rn', { type: 'text', 'aria-label': 'Rename', spellcheck: 'false', autocomplete: 'off' });
      input.value = n.name;
      r.lb.style.display = 'none';
      r.lb.parentNode.insertBefore(input, r.lb);
      st.rename = { node: n, input: input, lb: r.lb };
      input.addEventListener('keydown', function (e) {
        e.stopPropagation();
        if (e.key === 'Enter') { e.preventDefault(); commitRename(); root.focus({ preventScroll: true }); }
        else if (e.key === 'Escape') { e.preventDefault(); cancelRename(); root.focus({ preventScroll: true }); }
      });
      input.addEventListener('blur', function () { commitRename(); });
      input.addEventListener('pointerdown', function (e) { e.stopPropagation(); });
      input.addEventListener('click', function (e) { e.stopPropagation(); });
      try {
        input.focus({ preventScroll: true });
        var b = n.type === 'file' ? baseName(n).length : n.name.length;
        input.setSelectionRange(0, b);
      } catch (e) { /* ignore */ }
    }
    function commitRename() {
      var r = st.rename; if (!r) return;
      st.rename = null;
      var v = String(r.input.value || '').replace(/[\/:]/g, '-').replace(/^\s+|\s+$/g, '').slice(0, 120);
      var n = r.node;
      if (v && v !== n.name) {
        var clash = n.parent.children.some(function (c) { return c !== n && c.name === v; });
        if (clash) toast('The name \u201c' + v + '\u201d is already taken.');
        else { n.name = v; n.modified = nowLabel(); }
      }
      detach(r.input);
      r.lb.textContent = label(n);
      r.lb.style.display = '';
      var row = itemEls[n.id];
      if (row && st.view === 'list' && row.root.childNodes[1]) row.root.childNodes[1].textContent = n.modified;
      updateStatus();
    }
    function cancelRename() {
      var r = st.rename; if (!r) return;
      st.rename = null;
      detach(r.input); r.lb.style.display = '';
    }

    /* ----- eject ----- */
    function eject() {
      closeTransient(); closeInfo(); setSide(false);
      if (upload && !upload.node.uploading.done) upload.node.uploading.paused = true;
      st.google = false; st.ejected = true; st.sel = null;
      st.hist = [{ place: 'vol', folder: tree }]; st.hidx = 0;
      if (st.searching) { st.searching = false; st.search = ''; searchInput.value = ''; }
      render();
    }
    function mountAgain() {
      st.ejected = false;
      go({ place: 'vol', folder: tree }, true);
      if (upload && upload.node.uploading && !upload.node.uploading.done) { upload.node.uploading.paused = false; renderUploadUi(); }
    }

    /* ----- Get Info ----- */
    function closeInfo() { if (!st.info) return; detach(st.info.el); st.info = null; }
    function section(titleText, open, kids) {
      var sec = el('div', 'fd-sec' + (open ? ' fd-open' : ''));
      var hd = el('button', 'fd-sech', { type: 'button', 'aria-expanded': String(!!open) });
      hd.appendChild(sym('disc', 'fd-disc'));
      hd.appendChild(el('span', null, { text: titleText }));
      var body = el('div', 'fd-secb', null, kids);
      hd.addEventListener('click', function (e) {
        e.stopPropagation();
        var o = !sec.classList.contains('fd-open');
        sec.classList.toggle('fd-open', o); hd.setAttribute('aria-expanded', String(o));
      });
      sec.appendChild(hd); sec.appendChild(body);
      return sec;
    }
    function kv(k, v, cls) {
      var r = el('div', 'fd-kv' + (cls ? ' ' + cls : ''));
      r.appendChild(el('span', 'fd-k', { text: k }));
      var vv = el('span', 'fd-v');
      if (typeof v === 'string') vv.textContent = v; else vv.appendChild(v);
      r.appendChild(vv);
      return r;
    }
    function checkRow(text, checked) {
      var lab = el('label', 'fd-chk');
      var cb = el('input', null, { type: 'checkbox' });
      cb.checked = !!checked;
      lab.appendChild(cb); lab.appendChild(el('span', null, { text: text }));
      return lab;
    }
    function para(text, cls) { return el('p', 'fd-p' + (cls ? ' ' + cls : ''), { text: text }); }
    function showInfo(n) {
      if (st.ejected || st.place !== 'vol') return;
      closeMenu(); commitRename(); closeInfo();
      n = n || tree;
      var isVol = n === tree;
      var size = sizeOf(n), cached = cachedOf(n);
      var panel = el('div', 'fd-info', { role: 'dialog', 'aria-label': (isVol ? NAME : n.name) + ' Info' });
      var head = el('div', 'fd-info-bar');
      var close = el('button', 'fd-info-x', { type: 'button', 'aria-label': 'Close Info' });
      close.appendChild(sym('close'));
      close.addEventListener('click', function (e) { e.stopPropagation(); closeInfo(); root.focus({ preventScroll: true }); });
      head.appendChild(close);
      head.appendChild(el('span', 'fd-info-title', { text: (isVol ? NAME : n.name) + ' Info' }));
      panel.appendChild(head);
      var body = el('div', 'fd-info-body');
      var top = el('div', 'fd-info-top');
      var ic = el('div', 'fd-info-ic');
      ic.appendChild(isVol ? iconVolume() : art(n));
      var nameBox = el('div', 'fd-info-nm');
      nameBox.appendChild(el('div', 'fd-info-name', { text: isVol ? NAME : n.name }));
      nameBox.appendChild(el('div', 'fd-info-mod', { text: isVol ? 'Volume' : 'Modified: ' + n.modified }));
      top.appendChild(ic); top.appendChild(nameBox);
      top.appendChild(el('div', 'fd-info-size', { text: fmtSize(size) }));
      body.appendChild(top);

      var zero = el('span', 'fd-zero', { text: isVol ? onMac(cached) + ' on this Mac' : (cached ? onMac(cached) + ' on disk' : 'Zero bytes on disk') });
      var enc = el('span', 'fd-mono fd-encname', { text: isVol ? 'a folder of encrypted files' : encOf(n) });
      var gen = [];
      if (isVol) {
        gen.push(kv('Kind:', 'Volume'));
        gen.push(kv('Where:', 'Locations'));
      } else {
        gen.push(kv('Kind:', kindOf(n)));
        var sz = el('span');
        sz.appendChild(document.createTextNode(commas(size) + ' bytes ('));
        sz.appendChild(zero);
        sz.appendChild(document.createTextNode(')' + (n.type === 'folder' ? ' for ' + countFiles(n) + ' items' : '')));
        gen.push(kv('Size:', sz));
        var where = [], p = n.parent;
        while (p) { where.unshift(p === tree ? NAME : p.name); p = p.parent; }
        gen.push(kv('Where:', where.join(' \u203a ')));
        gen.push(kv('Created:', n.created));
        gen.push(kv('Modified:', n.modified));
        gen.push(el('div', 'fd-chks', null, [checkRow('Stationery pad'), checkRow('Locked')]));
      }
      body.appendChild(section('General:', true, gen));
      if (!isVol) {
        var more = [kv('Last opened:', n.streamed || n.keep ? 'Today' : '--')];
        if (isVideo(n)) { more.push(kv('Dimensions:', '3840 \u00d7 2160')); more.push(kv('Duration:', n.dur || '3:22')); }
        if (n.type === 'folder') more.push(kv('Items:', String(n.children.length)));
        body.appendChild(section('More Info:', false, more));
        var nameField = el('input', 'fd-field', { type: 'text', 'aria-label': 'Name and extension' });
        nameField.value = n.name; nameField.readOnly = true;
        body.appendChild(section('Name & Extension:', false, [nameField, checkRow('Hide extension')]));
        body.appendChild(section('Comments:', false, [el('div', 'fd-field fd-field-ta', { text: 'No comments' })]));
        var pv = el('div', 'fd-info-pv'); pv.appendChild(isVideo(n) ? videoArt(n.thumb || 'studio', 'fd-scene') : (extOf(n) === 'psd' ? psdArt() : art(n)));
        body.appendChild(section('Preview:', false, [pv]));
      }
      body.appendChild(section('Sharing & Permissions:', false, [
        para('You can read and write'),
        kv('you (Me):', 'Read & Write'), kv('everyone:', 'No Access')
      ]));
      panel.appendChild(body);
      panel.addEventListener('contextmenu', function (e) { e.preventDefault(); e.stopPropagation(); });
      root.appendChild(panel);
      st.info = { el: panel, node: n, zero: zero, enc: enc, close: close };
      later(function () { panel.classList.add('fd-in'); }, 10);
      return st.info;
    }

    /* ----- Quick Look / open ----- */
    function closePreview() {
      var q = st.ql; if (!q) return;
      if (q.timer) clearInterval(q.timer);
      if (q.play) clearInterval(q.play);
      if (q.vtick) vc.tickers = vc.tickers.filter(function (f) { return f !== q.vtick; });
      detach(q.el); st.ql = null;
    }
    function hexDump(seed) {
      var r = prng(fnv(seed)), lines = [];
      for (var i = 0; i < 9; i++) {
        var l = ('0000000' + (i * 16).toString(16)).slice(-8) + '  ';
        for (var j = 0; j < 16; j++) { l += ('0' + Math.floor(r() * 256).toString(16)).slice(-2) + (j === 7 ? '  ' : ' '); }
        lines.push(l);
      }
      return lines.join('\n');
    }
    function openPreview(n) {
      if (!n || n.type === 'folder') { if (n) openNode(n); return; }
      closeMenu(); commitRename(); closePreview();
      select(n);
      var back = el('div', 'fd-ql-back');
      var panel = el('div', 'fd-ql', { role: 'dialog', 'aria-label': 'Quick Look: ' + n.name });
      var head = el('div', 'fd-ql-head');
      var close = el('button', 'fd-ql-x', { type: 'button', 'aria-label': 'Close preview' });
      close.appendChild(sym('close'));
      head.appendChild(close);
      var tt = el('div', 'fd-ql-title');
      tt.appendChild(el('div', 'fd-ql-name' + (st.google ? ' fd-mono' : ''), { text: label(n) }));
      tt.appendChild(el('div', 'fd-ql-meta', { text: fmtSize(n.size) + ' \u00b7 ' + (st.google ? 'Encrypted data' : kindOf(n)) }));
      head.appendChild(tt);
      panel.appendChild(head);
      var body = el('div', 'fd-ql-body');
      panel.appendChild(body);
      back.appendChild(panel);
      var q = { el: back, node: n, close: close, done: false, timer: null, play: null };
      st.ql = q;
      var doClose = function () { closePreview(); root.focus({ preventScroll: true }); };
      close.addEventListener('click', function (e) { e.stopPropagation(); doClose(); });
      back.addEventListener('click', function (e) { if (e.target === back) doClose(); });
      back.addEventListener('contextmenu', function (e) { e.preventDefault(); e.stopPropagation(); });

      if (st.google) {
        body.appendChild(el('pre', 'fd-hex', { text: hexDump(pathOf(n)) }));
        body.appendChild(el('div', 'fd-ql-line', { text: 'This is the file as your cloud stores it: ciphertext. Without your key it is noise.' }));
        q.done = true;
        root.appendChild(back);
        later(function () { back.classList.add('fd-in'); }, 10);
        return q;
      }
      var e = extOf(n);
      var stage = el('div', 'fd-stage');
      var scrub = null, fill = null, head2 = null, playBtn = null;
      if (e === 'mov') {
        stage.classList.add('fd-stage-v');
        stage.appendChild(videoArt(n.thumb || 'studio', 'fd-scene fd-scene-big'));
        playBtn = el('button', 'fd-playbtn', { type: 'button', 'aria-label': 'Play' }, [sym('play')]);
        stage.appendChild(playBtn);
        var ctr = el('div', 'fd-vctl');
        scrub = el('div', 'fd-scrub');
        fill = el('div', 'fd-scrub-buf'); head2 = el('div', 'fd-scrub-head');
        scrub.appendChild(fill); scrub.appendChild(head2);
        ctr.appendChild(el('span', 'fd-vtime', { text: '0:00' }));
        ctr.appendChild(scrub);
        ctr.appendChild(el('span', 'fd-vtime', { text: n.dur || '3:22' }));
        stage.appendChild(ctr);
      } else if (e === 'psd') {
        stage.classList.add('fd-stage-sq');
        stage.appendChild(psdArt('fd-scene fd-scene-sq'));
      } else if (e === 'wav' || e === 'mp3') {
        stage.classList.add('fd-stage-a');
        var r = prng(fnv(n.name)), wave = [];
        for (var i = 0; i < 60; i++) { var h = 8 + Math.round(Math.abs(Math.sin(i / 5)) * 30 + r() * 22); wave.push(s('rect', { x: i * 5, y: 40 - h / 2, width: 3, height: h, rx: 1.5 })); }
        stage.appendChild(svg('0 0 300 80', 'fd-wave', wave));
      } else if (e === 'zip') {
        stage.classList.add('fd-stage-doc');
        var zl = el('div', 'fd-zip');
        [['train/', '84,212 files'], ['val/', '9,400 files'], ['test/', '9,388 files'], ['labels.csv', '41.8 MB'], ['README.txt', '3 KB']].forEach(function (z) {
          zl.appendChild(el('div', 'fd-zip-r', null, [el('span', null, { text: z[0] }), el('span', 'fd-muted', { text: z[1] })]));
        });
        stage.appendChild(zl);
      } else {
        stage.classList.add('fd-stage-doc');
        var page = el('div', 'fd-page');
        if (e === 'md') {
          ['# CTF writeups', '', '## Heap overflow, 300 pts', 'Leaked a libc address from the unsorted bin, then', 'overwrote a function pointer to get a shell.', '', '## Web, "sealed notes"', 'The JWT was signed with "none". Changed alg, got admin.']
            .forEach(function (t) { page.appendChild(el('div', t.charAt(0) === '#' ? 'fd-md-h' : 'fd-md-l', { text: t || '\u00a0' })); });
        } else {
          page.appendChild(el('div', 'fd-pg-t', { text: baseName(n).replace(/_/g, ' ') }));
          for (var k = 0; k < 9; k++) { var ln = el('div', 'fd-pg-l'); ln.style.width = (62 + ((k * 37) % 34)) + '%'; page.appendChild(ln); }
        }
        stage.appendChild(page);
      }
      body.appendChild(stage);
      q.done = true;
      if (fill) fill.style.width = '3%';
      if (playBtn) {
        var pos = 0;
        playBtn.addEventListener('click', function (ev) {
          ev.stopPropagation();
          if (q.play) { clearInterval(q.play); q.play = null; clear(playBtn); playBtn.appendChild(sym('play')); playBtn.classList.remove('fd-playing'); return; }
          clear(playBtn); playBtn.appendChild(sym('pause')); playBtn.classList.add('fd-playing');
          q.play = setInterval(function () { pos = Math.min(100, pos + .35); head2.style.left = pos + '%'; if (pos >= 100) { clearInterval(q.play); q.play = null; } }, 60);
        });
      }
      root.appendChild(back);
      later(function () { back.classList.add('fd-in'); }, 10);
      return q;
    }

    /* ----- upload ----- */
    var upload = null;
    var upPill = el('div', 'fd-pill fd-up', { role: 'status' });
    var upRing = ring(0);
    var upText = el('span', 'fd-up-t');
    var upBtn = el('button', 'fd-up-b', { type: 'button', 'aria-label': 'Pause upload', title: 'Pause upload' });
    upPill.appendChild(upRing.el); upPill.appendChild(upText); /* the app has no per-upload pause, so there is no button */
    pills.insertBefore(upPill, replayBtn);
    function renderUploadUi() {
      if (!upload) { upPill.classList.remove('fd-show'); return; }
      var u = upload.node.uploading;
      upPill.classList.add('fd-show');
      upRing.set(u.pct);
      upText.textContent = u.done ? 'Uploaded ' + upload.node.name : (u.paused ? 'Paused \u00b7 ' : 'Uploading ') + Math.floor(u.pct) + '%';
      upPill.classList.toggle('fd-done', !!u.done);
      clear(upBtn);
      upBtn.appendChild(sym(u.done ? 'check' : (u.paused ? 'play' : 'pause')));
      upBtn.setAttribute('aria-label', u.done ? 'Upload finished' : (u.paused ? 'Resume upload' : 'Pause upload'));
      upBtn.title = upBtn.getAttribute('aria-label');
      upBtn.disabled = !!u.done;
      var r = itemEls[upload.node.id];
      if (r) {
        r.sub.textContent = subText(upload.node);
        if (r.ring) r.ring.set(u.pct);
        if (u.done && r.ring) { detach(r.ring.el); r.ring = null; r.root.classList.remove('fd-busy'); }
      }
    }
    function toggleUploadPause() {
      if (!upload || upload.node.uploading.done) return;
      upload.node.uploading.paused = !upload.node.uploading.paused;
      renderUploadUi();
    }
    function stopUpload() {
      if (!upload) return;
      clearInterval(upload.timer);
      if (upload.node.uploading) upload.node.uploading = null;
      upload = null; renderUploadUi();
    }
    function startUpload() {
      if (upload) stopUpload();
      if (st.ejected) mountAgain();
      if (st.place !== 'vol' || st.folder !== tree) go({ place: 'vol', folder: tree }, true);
      tree.children = tree.children.filter(function (c) { return c.name !== 'client_cut_v3.mov'; });
      var n = { id: ++nextId, name: 'client_cut_v3.mov', type: 'file', size: 5204118528, parent: tree, created: nowLabel(), modified: nowLabel(), thumb: 'studio', dur: '3:22', cached: 5204118528, uploading: { pct: 0, paused: false, done: false } };
      tree.children.push(n);
      st.sel = n;
      upload = { node: n, timer: null };
      renderContent(); updateStatus(); renderUploadUi();
      var r = itemEls[n.id]; if (r) { r.root.classList.add('fd-back'); ensureVisible(r.root); }
      var last = Date.now();
      upload.timer = setInterval(function () {
        var now = Date.now(), dt = now - last; last = now;
        var u = n.uploading;
        if (!u) return;
        if (u.done) return;
        if (!u.paused && !frozen() && !st.ejected) u.pct = Math.min(100, u.pct + dt / 6000 * 100);
        if (u.pct >= 100) {
          u.done = true; n.cached = 0;
          renderUploadUi(); updateStatus();
          var me = upload;
          later(function () {
            if (upload !== me) return;
            clearInterval(me.timer); n.uploading = null; upload = null; renderUploadUi();
            var rr = itemEls[n.id]; if (rr) rr.sub.textContent = subText(n);
            if (st.place === 'vol' && st.folder === tree) renderContent();
          }, 1800);
          return;
        }
        renderUploadUi();
      }, 100);
      return n;
    }

    /* ----- geometry helpers ----- */
    function ensureVisible(node) {
      if (!node || !node.getBoundingClientRect) return;
      var r = node.getBoundingClientRect(), c = scroll.getBoundingClientRect();
      var hdr = st.view === 'list' ? 26 : 0;
      if (r.top < c.top + hdr) scroll.scrollTop -= (c.top + hdr - r.top) + 6;
      else if (r.bottom > c.bottom) scroll.scrollTop += (r.bottom - c.bottom) + 6;
    }
    function gridCols() {
      var ids = Object.keys(itemEls);
      if (!ids.length) return 1;
      var first = itemEls[ids[0]].root.offsetTop, c = 0;
      ids.forEach(function (id) { if (itemEls[id].root.offsetTop === first) c++; });
      return Math.max(1, c);
    }
    function moveSel(key) {
      var list = visibleItems(); if (!list.length) return;
      var i = st.sel ? list.indexOf(st.sel) : -1;
      if (i < 0) { select(list[0]); ensureVisible(itemEls[list[0].id] && itemEls[list[0].id].root); return; }
      var cols = st.view === 'icon' ? gridCols() : 1, ni = i;
      if (key === 'ArrowRight' && st.view === 'icon') ni = i + 1;
      else if (key === 'ArrowLeft' && st.view === 'icon') ni = i - 1;
      else if (key === 'ArrowDown') ni = i + cols;
      else if (key === 'ArrowUp') ni = i - cols;
      ni = Math.max(0, Math.min(list.length - 1, ni));
      select(list[ni]);
      ensureVisible(itemEls[list[ni].id] && itemEls[list[ni].id].root);
    }
    function isField(t) { return !!t && (t.tagName === 'INPUT' || t.tagName === 'TEXTAREA'); }
    function isButton(t) { return !!t && t.tagName === 'BUTTON'; }
    function itemAt(t) {
      while (t && t !== scroll && t !== root) {
        for (var id in itemEls) if (itemEls[id].root === t) return itemEls[id].node;
        t = t.parentNode;
      }
      return null;
    }

    /* ----- input handling ----- */
    var everInteracted = false, autoDone = false;
    function userAct() {
      var wasScene = !!scn;
      if (wasScene) cancelScenario();
      if (wasScene || !everInteracted) {
        everInteracted = true;
        if (!autoDone) { autoDone = true; showReplay(); }
        emit('interact');
      }
    }
    root.addEventListener('pointerdown', function (e) {
      userAct();
      if (st.menu && !st.menu.el.contains(e.target)) closeMenu();
      if (st.sideOpen && !side.contains(e.target) && e.target !== scrim && !sideBtn.contains(e.target)) setSide(false);
      if (!isField(e.target) && !isButton(e.target)) { try { root.focus({ preventScroll: true }); } catch (x) { /* ignore */ } }
    }, true);
    root.addEventListener('wheel', function () { if (st.menu) closeMenu(); }, { passive: true });
    scroll.addEventListener('scroll', function () { if (st.menu) closeMenu(); });

    var lp = null, lpOpenedAt = 0, suppressClick = false, lastTap = null;
    scroll.addEventListener('pointerdown', function (e) {
      suppressClick = false;
      var n = itemAt(e.target);
      if (st.rename && n === st.rename.node) return;
      if (e.pointerType === 'mouse') {
        if (e.button === 0) { if (n) select(n); else select(null); }
        return;
      }
      if (lp) clearTimeout(lp.t);
      var p = pt(e);
      lp = { x: e.clientX, y: e.clientY, t: setTimeout(function () {
        lp = null; lpOpenedAt = Date.now(); suppressClick = true;
        if (n) { select(n); itemMenu(n, p.x, p.y); } else { select(null); bgMenu(p.x, p.y); }
      }, 500) };
    });
    function cancelLp() { if (lp) { clearTimeout(lp.t); lp = null; } }
    scroll.addEventListener('pointermove', function (e) { if (lp && (Math.abs(e.clientX - lp.x) > 9 || Math.abs(e.clientY - lp.y) > 9)) cancelLp(); });
    scroll.addEventListener('pointerup', cancelLp);
    scroll.addEventListener('pointercancel', cancelLp);
    scroll.addEventListener('click', function (e) {
      if (suppressClick) { suppressClick = false; return; }
      var n = itemAt(e.target);
      if (st.rename && n === st.rename.node) return;
      if (!n) { select(null); return; }
      select(n);
      var now = Date.now();
      if (lastTap && lastTap.node === n && now - lastTap.t < 450) { lastTap = null; openNode(n); return; }
      lastTap = { node: n, t: now };
    });
    scroll.addEventListener('contextmenu', function (e) {
      e.preventDefault();
      if (Date.now() - lpOpenedAt < 900) return;
      var n = itemAt(e.target), p = pt(e);
      commitRename();
      if (n) { select(n); itemMenu(n, p.x, p.y); } else { select(null); bgMenu(p.x, p.y); }
    });
    root.addEventListener('contextmenu', function (e) { if (!isField(e.target)) e.preventDefault(); });

    function escape() {
      if (st.menu) { closeMenu(); return true; }
      if (st.ql) { closePreview(); return true; }
      if (st.info) { closeInfo(); return true; }
      if (st.searching) { setSearch(false); return true; }
      if (st.sideOpen) { setSide(false); return true; }
      if (st.google) { setGoogle(false); return true; }
      return false;
    }
    root.addEventListener('keydown', function (e) {
      if (e.key !== 'Tab' && e.key !== 'Shift' && e.key !== 'Meta' && e.key !== 'Control' && e.key !== 'Alt') userAct();
      var t = e.target;
      if (e.key === 'Escape') { if (escape()) e.preventDefault(); return; }
      if (isField(t)) return;
      if (st.menu) { menuKey(e); return; }
      var mod = e.metaKey || e.ctrlKey, k = e.key;
      if (mod && (k === 'i' || k === 'I')) { e.preventDefault(); showInfo(st.sel || tree); return; }
      if (mod && (k === 'Backspace' || k === 'Delete')) { if (st.sel) { e.preventDefault(); trash(st.sel); } return; }
      if (mod && k === '[') { e.preventDefault(); goBack(); return; }
      if (mod && k === ']') { e.preventDefault(); goFwd(); return; }
      if (mod && k === 'ArrowUp') { e.preventDefault(); goUp(); return; }
      if (mod && (k === 'ArrowDown' || k === 'o' || k === 'O')) { if (st.sel) { e.preventDefault(); openNode(st.sel); } return; }
      if (mod && e.shiftKey && (k === 'n' || k === 'N')) { e.preventDefault(); newFolder(); return; }
      if (mod || e.altKey) return;
      if (st.ql) {
        if (k === ' ' || k === 'Enter') { e.preventDefault(); closePreview(); }
        return;
      }
      if (isButton(t) && (k === ' ' || k === 'Enter')) return;
      if (k === 'ArrowDown' || k === 'ArrowUp' || k === 'ArrowLeft' || k === 'ArrowRight') {
        if (st.ejected || st.place !== 'vol') return;
        e.preventDefault(); moveSel(k); return;
      }
      if (k === 'Enter') { if (st.sel) { e.preventDefault(); openNode(st.sel); } return; }
      if (k === ' ' || k === 'Spacebar') { if (st.sel) { e.preventDefault(); openPreview(st.sel); } return; }
    });

    /* ----- guided tour engine ----- */
    var CANCEL = { cancelled: true };
    var scn = null, paused = false, visible = true, lastPlaying = false;
    var cur = { x: 0, y: 0, shown: false };
    var marks = [];
    function hidden() { return !visible; }
    function frozen() { return !!scn && (paused || hidden()); }
    function playingNow() { return !!scn && !paused && visible; }
    function emitState() { var p = playingNow(); if (p !== lastPlaying) { lastPlaying = p; emit('state', { playing: p }); } }
    function setCursor(x, y) { cur.x = x; cur.y = y; cursorEl.style.transform = 'translate(' + Math.round(x) + 'px,' + Math.round(y) + 'px)'; }
    function showCursor(x, y) {
      if (rm() && !vc.on) return;
      setCursor(x, y); cur.shown = true; cursorEl.classList.add('fd-show');
    }
    function hideCursor() { cur.shown = false; cursorEl.classList.remove('fd-show'); cursorEl.classList.remove('fd-press'); }
    /* Virtual clock for scroll-driven scenes: scripts wait on vc.t instead of real time. */
    var Q = 20;
    var vc = { on: false, t: 0, waiters: [], tickers: [] };
    function vcReset() {
      var w = vc.waiters; vc.waiters = []; vc.tickers = []; vc.on = false;
      w.forEach(function (x) { x.rej(CANCEL); });
    }
    function stepClock() {
      vc.t += Q;
      var ts = vc.tickers, keep = [];
      ts.forEach(function (f) { if (!f()) keep.push(f); });
      vc.tickers = keep.concat(vc.tickers.filter(function (f) { return ts.indexOf(f) < 0; }));
      var due = [], rest = [];
      vc.waiters.forEach(function (w) { (w.due <= vc.t ? due : rest).push(w); });
      vc.waiters = rest;
      due.forEach(function (w) { w.tok.cancelled ? w.rej(CANCEL) : w.res(); });
    }
    function wait(tok, ms) {
      if (vc.on) {
        return new Promise(function (res, rej) {
          if (tok.cancelled) { rej(CANCEL); return; }
          if (ms <= 0) { res(); return; }
          vc.waiters.push({ due: vc.t + ms, res: res, rej: rej, tok: tok });
        });
      }
      return new Promise(function (res, rej) {
        var left = ms, last = Date.now();
        (function step() {
          if (tok.cancelled) { rej(CANCEL); return; }
          var now = Date.now();
          if (!(paused || hidden())) left -= now - last;
          last = now;
          if (left <= 0) { res(); return; }
          setTimeout(step, Math.min(40, Math.max(10, left)));
        })();
      });
    }
    var raf = window.requestAnimationFrame ? function (f) { return window.requestAnimationFrame(f); } : function (f) { return setTimeout(f, 16); };
    function centerOf(node, fx, fy) {
      var r = node.getBoundingClientRect(), R = root.getBoundingClientRect();
      return { x: r.left - R.left + r.width * (fx == null ? .5 : fx), y: r.top - R.top + r.height * (fy == null ? .5 : fy) };
    }
    function glide(tok, target, fx, fy) {
      var p = target.nodeType ? centerOf(target, fx, fy) : target;
      if ((rm() && !vc.on) || !cur.shown) { setCursor(p.x, p.y); return wait(tok, rm() ? 200 : 60); }
      var sx = cur.x, sy = cur.y, dx = p.x - sx, dy = p.y - sy;
      var dist = Math.sqrt(dx * dx + dy * dy);
      var dur = Math.max(280, Math.min(760, dist * 1.5));
      var arc = Math.min(26, dist * .08);
      if (vc.on) {
        return new Promise(function (res, rej) {
          var t0 = vc.t;
          function tick() {
            if (tok.cancelled) { rej(CANCEL); return true; }
            var q = Math.min(1, (vc.t - t0) / dur);
            var e = q < .5 ? 4 * q * q * q : 1 - Math.pow(-2 * q + 2, 3) / 2;
            setCursor(sx + dx * e, sy + dy * e - Math.sin(q * Math.PI) * arc);
            if (q >= 1) { res(); return true; }
            return false;
          }
          if (!tick()) vc.tickers.push(tick);
        });
      }
      return new Promise(function (res, rej) {
        var el2 = 0, last = Date.now();
        (function step() {
          if (tok.cancelled) { rej(CANCEL); return; }
          var now = Date.now();
          if (!(paused || hidden())) el2 += now - last;
          last = now;
          var q = Math.min(1, el2 / dur);
          var e = q < .5 ? 4 * q * q * q : 1 - Math.pow(-2 * q + 2, 3) / 2;
          setCursor(sx + dx * e, sy + dy * e - Math.sin(q * Math.PI) * arc);
          if (q >= 1) { res(); return; }
          raf(step);
        })();
      });
    }
    function ripple() {
      if ((rm() && !vc.on) || !cur.shown) return;
      var r = el('div', 'fd-ripple');
      r.style.left = cur.x + 'px'; r.style.top = cur.y + 'px';
      root.appendChild(r);
      setTimeout(function () { detach(r); }, 520);
    }
    function press(tok, times) {
      times = times || 1;
      var chain = Promise.resolve();
      for (var i = 0; i < times; i++) {
        chain = chain.then(function () {
          cursorEl.classList.add('fd-press'); ripple();
          return wait(tok, 110).then(function () { cursorEl.classList.remove('fd-press'); return wait(tok, 70); });
        });
      }
      return chain;
    }
    function click(tok, target, fx, fy, times) {
      if (!target) return wait(tok, 100);
      if (target.nodeType && scroll.contains(target)) ensureVisible(target);
      return glide(tok, target, fx, fy).then(function () { return press(tok, times); });
    }
    function mark(node) { if (!node) return; node.classList.add('fd-mark'); marks.push(node); }
    function clearMarks() { marks.forEach(function (m) { m.classList.remove('fd-mark'); }); marks = []; }
    function itemEl(n) { return n && itemEls[n.id] ? itemEls[n.id].root : null; }
    function iconOf(n) { var r = n && itemEls[n.id]; if (!r) return null; return st.view === 'icon' ? r.root.firstChild : r.lb; }
    function find(name, pred) {
      var c = tree.children, i;
      for (i = 0; i < c.length; i++) if (c[i].name === name) return c[i];
      for (i = 0; i < c.length; i++) if (pred(c[i])) return c[i];
      return null;
    }
    function startPoint() { var W = root.clientWidth || 800, H = root.clientHeight || 560; return { x: W * .62, y: H * .82 }; }
    function resetForScene() {
      closeMenu(); closePreview(); closeInfo(); cancelRename(); hideToast(); clearMarks(); setSide(false); closeApp(); restoreAll();
      Object.keys(itemEls).forEach(function (k) { ringOff(itemEls[k].node); });
      if (st.google) { st.google = false; }
      if (st.searching) { st.searching = false; st.search = ''; searchInput.value = ''; }
      if (st.ejected) st.ejected = false;
      st.place = 'vol'; st.folder = tree; st.sel = null;
      if (!st.hist.length || st.hist[st.hidx].folder !== tree || st.hist[st.hidx].place !== 'vol') { st.hist = st.hist.slice(0, st.hidx + 1); st.hist.push({ place: 'vol', folder: tree }); st.hidx = st.hist.length - 1; }
      scroll.scrollTop = 0;
      render();
    }
    function until(tok, fn, max) {
      var t = 0;
      return (function loop() { if (fn() || t >= max) return Promise.resolve(); t += 100; return wait(tok, 100).then(loop); })();
    }

    function contextAt(tok, n) {
      var ic = iconOf(n);
      if (!ic) return Promise.resolve(null);
      return glide(tok, ic, .62, .6).then(function () { return press(tok); }).then(function () {
        var p = centerOf(ic, .62, .6);
        select(n); itemMenu(n, p.x + 2, p.y + 2);
        return wait(tok, 520);
      });
    }
    function menuPick(tok, act, dwell) {
      var m = menuEntry(act);
      if (!m) return Promise.resolve(false);
      return glide(tok, m.el, .3, .5).then(function () {
        hot(st.menu ? st.menu.items.indexOf(m) : -1);
        return wait(tok, dwell || 260);
      }).then(function () { return press(tok); }).then(function () {
        if (!st.menu) return false;
        closeMenu(); m.fn(); return true;
      });
    }

    function scrubWaitFor(tok, ms) { return wait(tok, ms); }
    function ringTo(tok, n, steps) {
      var chain = Promise.resolve();
      for (var i = 1; i <= steps; i++) (function (k) { chain = chain.then(function () { ringSet(n, k * 6); return wait(tok, 140); }); })(i);
      return chain;
    }
    function betweenScenes(tok) { return wait(tok, 500).then(function () { restoreAll(); closeApp(); resetForScene(); return wait(tok, 250); }); }
    function sceneTail(tok) { return Promise.resolve(); }

    var SCRIPTS = {
      getinfo: function (tok) {
        var n = find('dataset_v3.zip', function (c) { return c.type === 'file'; });
        var sp = startPoint(); showCursor(sp.x, sp.y);
        return wait(tok, 350)
          .then(function () { return n ? click(tok, iconOf(n)) : null; })
          .then(function () { if (n) select(n); return wait(tok, 350); })
          .then(function () { return n ? contextAt(tok, n) : null; })
          .then(function () { return menuPick(tok, 'info', 320); })
          .then(function () { return wait(tok, 650); })
          .then(function () { if (st.info) mark(st.info.zero); return wait(tok, 2400); })
          .then(function () { hideCursor(); });
      },
      stream: function (tok) {
        var n = find('meadow_4k.mov', isVideo);
        var sp = startPoint(); showCursor(sp.x, sp.y);
        if (n) { n.streamed = 0; if (!n.keep) n.cached = 0; }
        return wait(tok, 350)
          .then(function () { return n ? click(tok, iconOf(n), .5, .5, 2) : null; })
          .then(function () { if (n) { n.streamed = 1; ringOn(n); } return wait(tok, 200); })
          .then(function () { return n ? ringTo(tok, n, 5) : null; })
          .then(function () { if (n) { ringOff(n); openPreview(n); } return wait(tok, 2200); })
          .then(function () { hideCursor(); });
      },
      google: function (tok) {
        var sp = startPoint(); showCursor(sp.x, sp.y);
        return wait(tok, 350)
          .then(function () { return click(tok, lockBtn); })
          .then(function () { setGoogle(true); return wait(tok, 900); })
          .then(function () { var f = st.folder.children[0]; return f && itemEl(f) ? glide(tok, iconOf(f), .6, .8) : null; })
          .then(function () { return wait(tok, 700); })
          .then(function () { var f = st.folder.children[4] || st.folder.children[1]; return f && itemEl(f) ? glide(tok, iconOf(f), .6, .8) : null; })
          .then(function () { return wait(tok, 900); })
          .then(function () { hideCursor(); });
      },
      share: function (tok) {
        var n = find('lecture_notes.pdf', function (c) { return c.type === 'file'; });
        var sp = startPoint(); showCursor(sp.x, sp.y);
        return wait(tok, 350)
          .then(function () { return n ? contextAt(tok, n) : null; })
          .then(function () { return menuPick(tok, 'share', 380); })
          .then(function () { return wait(tok, 2800); })
          .then(function () { hideCursor(); });
      },
      trash: function (tok) {
        var n = find('album_cover.psd', function (c) { return c.type === 'file'; });
        var sp = startPoint(); showCursor(sp.x, sp.y);
        return wait(tok, 350)
          .then(function () { return n ? contextAt(tok, n) : null; })
          .then(function () { return menuPick(tok, 'trash', 380); })
          .then(function () { return wait(tok, 1100); })
          .then(function () { openApp('kept'); return wait(tok, 900); })
          .then(function () { return st.app && st.app.side.deleted ? click(tok, st.app.side.deleted) : null; })
          .then(function () { if (st.app) { st.app.section = 'deleted'; renderApp(); } return wait(tok, 700); })
          .then(function () { var r = n && st.app && st.app.rows[n.id]; return r ? click(tok, r.restore) : null; })
          .then(function () { var d = null; deleted.forEach(function (x) { if (x.node === n) d = x; }); if (d) restoreDeleted(d); return wait(tok, 1800); })
          .then(function () { hideCursor(); });
      },
      tour: function (tok) {
        return SCRIPTS.getinfo(tok).then(function () { return betweenScenes(tok); })
          .then(function () { return SCRIPTS.stream(tok); }).then(function () { return betweenScenes(tok); })
          .then(function () { return SCRIPTS.google(tok); }).then(function () { return betweenScenes(tok); })
          .then(function () { return SCRIPTS.share(tok); }).then(function () { return betweenScenes(tok); })
          .then(function () { return SCRIPTS.trash(tok); });
      }
    };

    /* ----- scroll-driven scrubbing -----
       Scenes are the same scripts, run on the virtual clock in fixed 20 ms steps,
       so any position can be reached deterministically. Going backwards restarts
       the scene and fast-forwards to the target. */
    var sc = { id: null, tok: null, done: false, dur: {}, idle: false, busy: false, want: null, tasks: [] };
    function flush() { return (async function () { for (var i = 0; i < 10; i++) await null; })(); }
    function stopScrubScene() {
      if (scn) { scn.tok.cancelled = true; scn = null; }
      sc.id = null; sc.tok = null;
      vcReset();
      restoreAll(); closeApp();
      hideToast(); hideCursor(); clearMarks();
      Array.prototype.slice.call(root.querySelectorAll('.fd-ripple')).forEach(detach);
    }
    function scrubStart(id, quiet) {
      stopScrubScene();
      vc.on = true; vc.t = 0;
      var tok = { cancelled: false };
      scn = { id: id, tok: tok, scrub: true };
      toured = true; autoDone = true; paused = false;
      resetForScene();
      sc.id = id; sc.tok = tok; sc.done = false; sc.idle = false;
      if (!quiet) emit('scenario', id);
      emitState();
      SCRIPTS[id](tok).then(function () {
        if (scn && scn.tok === tok) { sc.done = true; hideCursor(); }
      }, function (err) {
        if (err === CANCEL) return;
        setTimeout(function () { throw err; }, 0);
      });
    }
    function scrubIdle() {
      if (sc.idle && !scn) return;
      stopScrubScene();
      resetForScene();
      sc.idle = true;
      emit('scenario', '');
      emitState();
    }
    async function calibrate(id) {
      scrubStart(id, true);
      var guard = 0;
      while (!sc.done && guard++ < 2500) { stepClock(); await flush(); }
      sc.dur[id] = Math.max(1000, vc.t);
      stopScrubScene();
      resetForScene();
      sc.idle = true;
    }
    async function gotoScrub(id, p) {
      if (!id) { scrubIdle(); return; }
      if (!sc.dur[id]) await calibrate(id);
      var target = Math.round(Math.max(0, Math.min(1, p)) * sc.dur[id] / Q) * Q;
      if (sc.id !== id || !scn || !scn.scrub || scn.tok !== sc.tok || target < vc.t) scrubStart(id);
      var guard = 0;
      while (vc.t < target && !sc.done && scn && scn.tok === sc.tok && guard++ < 2500) { stepClock(); await flush(); }
    }
    function pump() {
      if (sc.busy) return;
      sc.busy = true;
      (async function () {
        try {
          for (;;) {
            if (sc.tasks.length) { await sc.tasks.shift()(); continue; }
            if (sc.want) { var w = sc.want; sc.want = null; await gotoScrub(w.id, w.p); continue; }
            break;
          }
        } catch (err) { setTimeout(function () { throw err; }, 0); }
        sc.busy = false;
      })();
    }
    function scrubTo(id, p) { sc.want = { id: id, p: p }; pump(); }
    function warm() {
      ['getinfo', 'stream', 'google', 'share', 'trash'].forEach(function (id) {
        sc.tasks.push(function () { return sc.dur[id] ? null : calibrate(id); });
      });
      pump();
    }

    var toured = false;
    function showReplay() { }
    function hideReplay() { }
    function cancelScenario() {
      if (!scn) return;
      var wasScrub = !!scn.scrub;
      scn.tok.cancelled = true;
      scn = null;
      sc.id = null;
      vcReset();
      if (wasScrub && toastEl.classList.contains('fd-show')) later(hideToast, 4200);
      hideCursor(); clearMarks();
      showReplay();
      emitState();
    }
    function run(id) {
      if (!SCRIPTS[id]) return false;
      if (scn) { scn.tok.cancelled = true; scn = null; hideCursor(); clearMarks(); }
      sc.id = null; vcReset();
      var tok = { cancelled: false };
      scn = { id: id, tok: tok };
      toured = true; autoDone = true;
      paused = false;
      hideReplay();
      resetForScene();
      emit('scenario', id);
      emitState();
      SCRIPTS[id](tok).then(function () {
        if (scn && scn.tok === tok) { scn = null; hideCursor(); clearMarks(); showReplay(); emitState(); }
      }, function (err) {
        if (err === CANCEL) return;
        if (scn && scn.tok === tok) { scn = null; hideCursor(); clearMarks(); showReplay(); emitState(); }
        setTimeout(function () { throw err; }, 0);
      });
      return true;
    }

    /* ----- visibility / autotour ----- */
    var io = null;
    if (window.IntersectionObserver) {
      io = new IntersectionObserver(function (entries) {
        entries.forEach(function (en) {
          var rb = en.rootBounds, ih = en.intersectionRect ? en.intersectionRect.height : 0;
          var vis = en.isIntersecting && (en.intersectionRatio >= .5 || (!!rb && rb.height > 0 && ih >= rb.height * .6));
          if (vis && opts.autoTour && !autoDone && !everInteracted) { autoDone = true; run('tour'); }
          if (vis !== visible) { visible = vis; emitState(); }
        });
      }, { threshold: [0, .25, .5, .75, 1] });
      io.observe(root);
    } else if (opts.autoTour) {
      later(function () { if (!everInteracted) { autoDone = true; run('tour'); } }, 800);
    }

    /* ----- boot ----- */
    st.hist = [{ place: 'vol', folder: tree }]; st.hidx = 0;
    render();
    if (!opts.autoTour) showReplay();

    return {
      run: run,
      scrubTo: scrubTo,
      warm: warm,
      pause: function () { paused = true; emitState(); },
      resume: function () { paused = false; emitState(); },
      isPlaying: playingNow,
      on: function (evt, cb) {
        if (!listeners[evt] || typeof cb !== 'function') return function () {};
        listeners[evt].push(cb);
        return function () { var i = listeners[evt].indexOf(cb); if (i >= 0) listeners[evt].splice(i, 1); };
      },
      destroy: function () {
        if (scn) { scn.tok.cancelled = true; scn = null; }
        timers.forEach(function (t) { clearTimeout(t); });
        stopScrambles(); closePreview(); stopUpload(); hideToast();
        if (ro) ro.disconnect(); else window.removeEventListener('resize', measure);
        if (io) io.disconnect();
        detach(root);
      },
      element: root
    };
  }


  export function mountFinderDemo(elm: HTMLElement, opts: { name: string; autoTour?: boolean }): FinderDemoHandle {
    return new Finder(elm, { name: opts.name, autoTour: opts.autoTour !== false });
  }
