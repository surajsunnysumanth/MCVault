/* The picture: an Apple Log movie, developed live in WebGL with MCVault's own maths.
   Ported from GradePipeline, LocalTone and StandardLook in Sources/MCRAWCore. Two things differ from the app: a clip's
   white balance is a Bradford shift from its as-shot colour (the app re-develops the raw), and the neighbourhood that
   Highlights, Shadows and Clarity read comes from the texture's mipmaps. */
(function () {
  "use strict";

  var FRAG = `#version 300 es
precision highp float;
uniform sampler2D tex; uniform mat3 wb; uniform vec3 mono;
uniform float gain, con, hi, sh, wh, bl, sat, vib, cla, logOn; uniform int look;
in vec2 uv; out vec4 o;
const vec3 LUMA = vec3(.2627, .6780, .0593);
const float G = 1.2238653;                       // 2.4 / 1.961
vec3 toLin(vec3 v) {
  const float r0 = -.05641088, c = 47.28711236;
  return mix(sqrt(max(v, 0.) / c) + r0, exp2((v - .69336945) / .08550479) - .00964052, step(vec3(c * (.01 - r0) * (.01 - r0)), v));
}
float screen(float v) { v = max(v, 0.); return pow(v > .018 ? 1.099 * pow(v, .45) - .099 : 4.5 * v, G); }
float unscreen(float x) { float e = pow(max(x, 0.), 1. / G); return e >= .081 ? pow((e + .099) / 1.099, 1. / .45) : e / 4.5; }
float bump(float x, float a, float p, float b) { return smoothstep(a, p, x) * (1. - smoothstep(p, b, x)); }
float tones(float x) {                           // Highlights and Shadows
  if (hi < 0. && x > .45) { float t = x - .45; x = .45 + t / (1. - hi * 1.6 * t); }
  else if (hi > 0.) x += hi * .12 * bump(x, .35, .72, 1.05);
  if (x < .6) x += sh * (sh > 0. ? 1.6 : .9) * x * (1. - x / .6) * (1. - x / .6);
  return x;
}
float l2(vec3 l) { return max(log2(max(dot(LUMA, l), 1e-9)), -14.); }
vec3 display(vec3 l) {
  vec3 r = clamp(vec3(dot(vec3(1.660491, -.587641, -.072850), l), dot(vec3(-.124550, 1.132900, -.008349), l),
                      dot(vec3(-.018151, -.100579, 1.118730), l)), 0., 1.);
  return pow(mix(4.5 * r, 1.099 * pow(r, vec3(.45)) - .099, step(.018, r)), vec3(G));
}
vec3 looked(vec3 c) {                            // the demo's own looks
  float y = dot(c, vec3(.2126, .7152, .0722));
  vec3 s = c * c * (3. - 2. * c);
  if (look == 1) return clamp(mix(c, s, .45) * vec3(1.09, 1.0, .86) + vec3(.022, .008, -.004), 0., 1.);
  if (look == 2) return clamp(mix(vec3(y), mix(c, s, .5), .82) * vec3(.88, 1.0, 1.13) + vec3(-.006, .004, .028), 0., 1.);
  if (look == 3) { vec3 b = mix(vec3(y), c, .42); return clamp(mix(b, b * b * (3. - 2. * b), .85) * 1.06, 0., 1.); }
  if (look == 4) return clamp(mix(vec3(y * .10, y * .16, y * .30), vec3(1.16, .86, .42) * mix(vec3(y), c, .6), smoothstep(.08, .62, y)), 0., 1.);
  if (look == 5) return clamp(mix(vec3(y), c, .78) * .80 + vec3(.085, .082, .092), 0., 1.);
  return c;
}
void main() {
  vec3 v = texture(tex, uv).rgb;
  if (logOn > .5) { o = vec4(v, 1.); return; }
  vec3 l = toLin(v);
  float pk = max(l.r, max(l.g, l.b));            // clipped lamps lose their false colour
  if (pk > .7) l += (dot(LUMA, l) - l) * smoothstep(.7, 1., pk) * smoothstep(0., .03, (min(l.r, l.b) - l.g) / pk);
  if (hi != 0. || sh != 0. || cla != 0.) {
    vec2 q = 24. / vec2(textureSize(tex, 0)) * (float(textureSize(tex, 0).x) / 640.);
    float lod = 4. + log2(float(textureSize(tex, 0).x) / 640.), b = 0., w = 0.;
    for (int y = -1; y <= 1; y++) for (int x = -1; x <= 1; x++) {
      float k = x == 0 && y == 0 ? 4. : x == 0 || y == 0 ? 2. : 1.;
      b += k * l2(toLin(textureLod(tex, uv + vec2(x, y) * q, lod).rgb)); w += k;
    }
    b /= w;
    float p = l2(l), d = p - b, at = mix(p, b, exp(-d * d / 4.5)), lv = gain * exp2(at);
    float st = clamp(log2(max(unscreen(tones(screen(lv))), 1e-12) / lv), -6., 6.);
    st += cla * clamp(d, -2.5, 2.5) * exp(-d * d / 18.) * bump(screen(gain * exp2(b)), 0., .35, 1.);
    l *= exp2(st);
  }
  l = wb * l * gain;
  pk = max(l.r, max(l.g, l.b));
  if (pk > 1e-9) {
    float x = screen(pk);
    if (x < 1.) x += con * 1.3 * (x - .3346) * x * (1. - x);
    x += wh * .15 * (wh > 0. ? smoothstep(.5, 1., x) : smoothstep(.55, 1.1, x));
    if (bl > 0. && x < .25) x += bl * .05 * (1. - x / .25) * (1. - x / .25);
    else if (bl < 0. && x < .3) x *= 1. + bl * .7 * (1. - x / .3) * (1. - x / .3);
    x = max(x, 0.);
    if (x > .8) { float u = (x - .8) / .2, m = (screen(12.) - .8) / .2; x = .8 + .2 * min(1., u * (1. + u / (m * m)) / (1. + u)); }
    l *= unscreen(x) / pk;
    if (x > .9) l += (dot(LUMA, l) - l) * smoothstep(.9, 1., x) * .7;
  }
  float y = dot(LUMA, l); pk = max(l.r, max(l.g, l.b));
  float ch = clamp((pk - min(l.r, min(l.g, l.b))) / max(pk, 1e-7), 0., 1.);
  l = y + (l - y) * max(0., (1. + sat) * (1. + vib * (1. - ch) * (1. - ch)));
  o = vec4(looked(display(l)), 1.);
}`;
  var VERT = "#version 300 es\nout vec2 uv;void main(){vec2 p=vec2((gl_VertexID<<1)&2,gl_VertexID&2);uv=vec2(p.x,1.-p.y);gl_Position=vec4(p*2.-1.,0.,1.);}";

  /* ---- white balance, as in CameraColour ---- */
  var TT = [[0, .18006, .26352, -.24341], [10, .18066, .26589, -.25479], [20, .18133, .26846, -.26876], [30, .18208, .27119, -.28539],
    [40, .18293, .27407, -.3047], [50, .18388, .27709, -.32675], [60, .18494, .28021, -.35156], [70, .18611, .28342, -.37915],
    [80, .1874, .28668, -.40955], [90, .1888, .28997, -.44278], [100, .19032, .29326, -.47888], [125, .19462, .30141, -.58204],
    [150, .19962, .30921, -.70471], [175, .20525, .31647, -.84901], [200, .21142, .32312, -1.0182], [225, .21807, .32909, -1.2168],
    [250, .22511, .33439, -1.4512], [275, .23247, .33904, -1.7298], [300, .2401, .34308, -2.0637], [325, .24702, .34655, -2.4681],
    [350, .25591, .34951, -2.9641], [375, .264, .352, -3.5814], [400, .27218, .35407, -4.3633], [425, .28039, .35577, -5.3762],
    [450, .28863, .35714, -6.7262], [475, .29685, .35823, -8.5955], [500, .30505, .35907, -11.324], [525, .3132, .35968, -15.628]];
  function xy(T, tint) {
    var r = 1e6 / T, off = -tint / 3000, i = 0;
    while (i < TT.length - 2 && r >= TT[i + 1][0]) i++;
    var a = TT[i], b = TT[i + 1], f = (b[0] - r) / (b[0] - a[0]);
    var l1 = Math.hypot(1, a[3]), l2 = Math.hypot(1, b[3]), du = f / l1 + (1 - f) / l2, dv = f * a[3] / l1 + (1 - f) * b[3] / l2, n = Math.hypot(du, dv);
    var u = a[1] * f + b[1] * (1 - f) + du / n * off, v = a[2] * f + b[2] * (1 - f) + dv / n * off, d = u - 4 * v + 2;
    return [1.5 * u / d, v / d];
  }
  var mul = function (a, b) { return a.map(function (r) { return [0, 1, 2].map(function (j) { return r[0] * b[0][j] + r[1] * b[1][j] + r[2] * b[2][j]; }); }); };
  var mv = function (m, v) { return m.map(function (r) { return r[0] * v[0] + r[1] * v[1] + r[2] * v[2]; }); };
  function inv(m) {
    var a = m[0], b = m[1], c = m[2], x = b[1] * c[2] - b[2] * c[1], y = b[2] * c[0] - b[0] * c[2], z = b[0] * c[1] - b[1] * c[0], d = a[0] * x + a[1] * y + a[2] * z;
    return [[x, a[2] * c[1] - a[1] * c[2], a[1] * b[2] - a[2] * b[1]], [y, a[0] * c[2] - a[2] * c[0], a[2] * b[0] - a[0] * b[2]],
      [z, a[1] * c[0] - a[0] * c[1], a[0] * b[1] - a[1] * b[0]]].map(function (r) { return r.map(function (q) { return q / d; }); });
  }
  var CONE = [[.8951, .2664, -.1614], [-.7502, 1.7135, .0367], [.0389, -.0685, 1.0296]], CINV = inv(CONE);
  var X2R = [[1.716651187971268, -.355670783776392, -.25336628137366], [-.666684351832489, 1.616481236634939, .015768545813911], [.017639857445311, -.042770613257809, .942103121235474]], R2X = inv(X2R);
  var AS = { t: 4798, tint: 2 }, XYZ = function (p) { return [p[0] / p[1], 1, (1 - p[0] - p[1]) / p[1]]; };
  function balance(t, tint) {
    if (Math.abs(t - AS.t) < 1 && Math.abs(tint - AS.tint) < .5) return [[1, 0, 0], [0, 1, 0], [0, 0, 1]];
    var a = xy(t, tint), b = xy(AS.t, AS.tint), s = mv(CONE, XYZ([.3127 + a[0] - b[0], .329 + a[1] - b[1]])), w = mv(CONE, XYZ([.3127, .329]));
    return mul(X2R, mul(mul(CINV, mul([[w[0] / s[0], 0, 0], [0, w[1] / s[1], 0], [0, 0, w[2] / s[2]]], CONE)), R2X));
  }
  function lin(v) { var r0 = -.05641088, c = 47.28711236; return v >= c * (.01 - r0) * (.01 - r0) ? Math.pow(2, (v - .69336945) / .08550479) - .00964052 : Math.sqrt(Math.max(v, 0) / c) + r0; }

  /* The temperature and tint that turn this scene-linear colour grey. */
  function neutral(rgb) {
    var best = [1e9, AS.t, AS.tint];
    function scan(t0, t1, dt, k0, k1, dk) {
      for (var t = t0; t <= t1; t += dt) for (var k = k0; k <= k1; k += dk) {
        var m = mv(balance(t, k), rgb), y = (m[0] + m[1] + m[2]) / 3, e = (Math.abs(m[0] - y) + Math.abs(m[1] - y) + Math.abs(m[2] - y)) / Math.max(y, 1e-6);
        if (e < best[0]) best = [e, t, k];
      }
    }
    scan(2000, 12000, 250, -150, 150, 15);
    scan(Math.max(2000, best[1] - 250), Math.min(12000, best[1] + 250), 25, Math.max(-150, best[2] - 15), Math.min(150, best[2] + 15), 1);
    return { t: best[1], tint: best[2] };
  }

  var BASE = document.currentScript.src.replace(/[^/]*$/, "");

  function Pic(onframe) {
    var me = this, el = document.createElement("div");
    el.className = "pic";
    el.innerHTML = '<img alt="" draggable="false"><canvas aria-hidden="true"></canvas><video muted playsinline loop preload="auto" aria-hidden="true" tabindex="-1"></video>';
    me.el = el; me.img = el.children[0]; me.cv = el.children[1]; me.v = el.children[2];
    me.v.muted = true; me.onframe = onframe || function () {}; me.grade = {}; me.log = false; me.look = 0; me.clip = null;
    var gl = me.gl = me.cv.getContext("webgl2", { antialias: false, alpha: false, preserveDrawingBuffer: true });
    if (gl) {
      var p = gl.createProgram();
      [[gl.VERTEX_SHADER, VERT], [gl.FRAGMENT_SHADER, FRAG]].forEach(function (s) { var h = gl.createShader(s[0]); gl.shaderSource(h, s[1]); gl.compileShader(h); gl.attachShader(p, h); });
      gl.linkProgram(p);
      if (!gl.getProgramParameter(p, gl.LINK_STATUS)) { console.error("MCVault demo: " + gl.getProgramInfoLog(p)); me.gl = gl = null; }
      else {
        gl.useProgram(p); me.u = {};
        ["wb", "gain", "con", "hi", "sh", "wh", "bl", "sat", "vib", "cla", "logOn", "look"].forEach(function (n) { me.u[n] = gl.getUniformLocation(p, n); });
        gl.bindTexture(gl.TEXTURE_2D, gl.createTexture());
        gl.texParameteri(gl.TEXTURE_2D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
        [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T].forEach(function (w) { gl.texParameteri(gl.TEXTURE_2D, w, gl.CLAMP_TO_EDGE); });
        gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
      }
    }
    var tick = function () { if (me.v.paused) { me.going = false; return; } me.frame(); requestAnimationFrame(tick); };
    me.v.addEventListener("loadeddata", function () { me.frame(); });
    me.v.addEventListener("suspend", function () { me.wake(); });
    me.v.addEventListener("seeked", function () { me.frame(); });
    me.v.addEventListener("play", function () { if (!me.going) { me.going = true; requestAnimationFrame(tick); } me.onframe(); });
    me.v.addEventListener("pause", function () { me.onframe(); });
  }
  Pic.prototype = {
    /* Some phones hold back a movie's first frame until it plays. */
    wake: function () {
      var v = this.v;
      if (this.ready || this.waking || v.readyState >= 2 || !v.getAttribute("src")) return;
      this.waking = true; var me = this, done = function () { me.waking = false; };
      v.play().then(function () { v.pause(); v.currentTime = 0; done(); }, done);
    },
    load: function (clip, big) {
      var id = clip ? clip.id : 0, src = clip && BASE + clip.id + (big && clip.big ? "-big" : "") + ".mp4";
      if (this.clip && this.clip.id === id && this.src === src) return;
      var keep = this.clip && this.clip.id === id, t = keep ? this.v.currentTime : 0, was = keep && !this.v.paused, v = this.v;
      this.clip = clip; this.src = src; this.ready = false;
      if (!keep) { this.cv.style.visibility = "hidden"; v.pause(); }
      if (!clip) { this.img.style.visibility = "hidden"; v.removeAttribute("src"); v.load(); return; }
      this.img.style.visibility = ""; this.img.src = BASE + clip.id + ".webp";
      if (clip.offline) { v.removeAttribute("src"); v.load(); return; }
      v.src = src;
      if (t) v.currentTime = t;
      if (was) v.play().catch(function () {});
    },
    frame: function () {
      var gl = this.gl, v = this.v;
      if (v.readyState >= 2 && gl) {
        if (this.cv.width !== v.videoWidth) { this.cv.width = v.videoWidth; this.cv.height = v.videoHeight; gl.viewport(0, 0, v.videoWidth, v.videoHeight); }
        gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, v);
        gl.generateMipmap(gl.TEXTURE_2D);
        this.ready = true; this.draw();
      }
      this.onframe();
    },
    draw: function () {
      var gl = this.gl, g = this.grade, u = this.u, n = function (k) { return (g[k] || 0) / 100; };
      if (!gl || !this.ready) return;
      gl.uniformMatrix3fv(u.wb, true, [].concat.apply([], balance(g.t || AS.t, g.tint == null ? AS.tint : g.tint)));
      gl.uniform1f(u.gain, Math.pow(2, g.ev || 0)); gl.uniform1f(u.con, n("con")); gl.uniform1f(u.hi, n("hi")); gl.uniform1f(u.sh, n("sh"));
      gl.uniform1f(u.wh, n("wh")); gl.uniform1f(u.bl, n("bl")); gl.uniform1f(u.sat, n("sat")); gl.uniform1f(u.vib, n("vib")); gl.uniform1f(u.cla, n("cla"));
      gl.uniform1f(u.logOn, this.log ? 1 : 0); gl.uniform1i(u.look, this.look);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      this.cv.style.visibility = "";
    },
    set: function (grade, log, look) { this.grade = grade || {}; this.log = !!log; this.look = look || 0; if (this.v.networkState === 1) this.wake(); this.draw(); },
    toggle: function () { if (this.v.paused) this.v.play().catch(function () {}); else this.v.pause(); },
    seek: function (t) { if (this.v.readyState) this.v.currentTime = Math.max(0, Math.min(this.v.duration - .04, t)); },
    /* Scene-linear average of a small square (fx, fy are 0 to 1), or of the whole frame's middle tones. */
    sample: function (fx, fy) {
      if (this.v.readyState < 2) return null;
      var c = document.createElement("canvas"), x = c.getContext("2d"), s = [0, 0, 0], n = 0;
      c.width = 160; c.height = 120; x.drawImage(this.v, 0, 0, 160, 120);
      var all = fx == null, d = all ? x.getImageData(0, 0, 160, 120).data : x.getImageData(Math.min(156, Math.max(0, fx * 160 - 2 | 0)), Math.min(116, Math.max(0, fy * 120 - 2 | 0)), 4, 4).data, ys = [];
      for (var i = 0; i < d.length; i += 4) {
        var p = [lin(d[i] / 255), lin(d[i + 1] / 255), lin(d[i + 2] / 255)], y = .2627 * p[0] + .678 * p[1] + .0593 * p[2];
        ys.push(y); if (all && (y < .004 || y > .5)) continue;
        for (var k = 0; k < 3; k++) s[k] += p[k] / (all ? y : 1); n++;
      }
      ys.sort(function (a, b) { return a - b; });
      return n ? { rgb: s.map(function (q) { return q / n; }), median: ys[ys.length >> 1] } : null;
    }
  };

  window.MCVPic = { Pic: Pic, neutral: neutral, AS: AS, BASE: BASE };
})();
