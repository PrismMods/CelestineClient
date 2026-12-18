'use strict';
// The Prism mods' crystals, turning and floating: Home's Crystals effect with Settings, Floating on (app.js). How they are cut and drawn is
// PrismWebsite's site.js, with only the changes a small one in a window needs: change a crystal's shape there first.
const Crystals = (() => {

const rgb = (s) => {
  const m = /^#?([\da-f]{6})$/i.exec(s.trim());
  const n = m ? parseInt(m[1], 16) : 0x8b5cf6;
  return [(n >> 16) / 255, ((n >> 8) & 255) / 255, (n & 255) / 255];
};
const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const add = (a, b) => [a[0] + b[0], a[1] + b[1], a[2] + b[2]];
const dot = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const unit = (a) => { const l = Math.hypot(...a) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const mean = (ps) => ps.reduce((m, p) => [m[0] + p[0] / ps.length, m[1] + p[1] / ps.length, m[2] + p[2] / ps.length], [0, 0, 0]);
const scale = (a, k) => [a[0] * k, a[1] * k, a[2] * k];

const ring = (n, r, y) => Array.from({ length: n }, (_, i) => {
  const a = (i / n) * 2 * Math.PI;
  return [r * Math.cos(a), y, r * Math.sin(a)];
});

// A convex solid from vertices and faces: outward normals (away from its
// centre, so winding never matters), a tint per vertex for colour zoning, and
// its edges as lines. Each edge carries the sum of its two faces' normals, so
// the shader can tell an edge at the front from one round the back.
const solid = ({ v, f, tint }, alpha = 1) => {
  const c = mean(v), faces = [], seen = new Map();
  for (const idx of f) {
    const pts = idx.map((i) => v[i]);
    // Newell's normal, from every edge, so corners in a line don't matter.
    let n = unit(pts.reduce((s, p, k) => {
      const q = pts[(k + 1) % pts.length];
      return add(s, [(p[1] - q[1]) * (p[2] + q[2]), (p[2] - q[2]) * (p[0] + q[0]), (p[0] - q[0]) * (p[1] + q[1])]);
    }, [0, 0, 0]));
    if (dot(n, sub(mean(pts), c)) < 0) n = scale(n, -1);
    faces.push({ pts, n, tint: idx.map((i) => tint[i]) });
    idx.forEach((a, k) => {
      const b = idx[(k + 1) % idx.length], key = Math.min(a, b) + ',' + Math.max(a, b);
      if (seen.has(key)) seen.get(key).n = unit(add(seen.get(key).n, n));
      else seen.set(key, { a: v[a], b: v[b], n, w: 1 });
    });
  }
  return { faces, lines: [...seen.values()], alpha };
};

// Cuts a convex solid's vertices and faces by a plane, keeping the side where
// dot(p, n) <= k, and closes the cut with a face of its own: a bevel.
const slice = ({ v, f }, n, k) => {
  const side = v.map((p) => dot(p, n) - k), pts = [...v], made = new Map();
  const meet = (a, b) => {
    const key = Math.min(a, b) + ',' + Math.max(a, b);
    if (!made.has(key)) made.set(key, pts.push(add(v[a], scale(sub(v[b], v[a]), side[a] / (side[a] - side[b])))) - 1);
    return made.get(key);
  };
  const faces = f.map((idx) => idx.flatMap((a, j) => {
    const b = idx[(j + 1) % idx.length], keep = side[a] <= 0 ? [a] : [];
    return (side[a] <= 0) === (side[b] <= 0) ? keep : [...keep, meet(a, b)];
  })).filter((idx) => idx.length > 2);
  // The new face: the cut's points in order round their centre.
  const cut = [...made.values()], c = mean(cut.map((i) => pts[i]));
  const u = unit(sub(pts[cut[0]], c)), w = cross(n, u);
  const turn = (i) => Math.atan2(dot(sub(pts[i], c), w), dot(sub(pts[i], c), u));
  faces.push(cut.sort((a, b) => turn(a) - turn(b)));
  // Renumbered, without the vertices cut away.
  const used = [...new Set(faces.flat())], at = new Map(used.map((i, j) => [i, j]));
  return { v: used.map((i) => pts[i]), f: faces.map((idx) => idx.map((i) => at.get(i))) };
};

// Leans a part over its base (about z, then x) and moves it, lines and all.
const place = (part, rz, rx, at) => {
  const cz = Math.cos(rz), sz = Math.sin(rz), cx = Math.cos(rx), sx = Math.sin(rx);
  const R = ([x, y, z]) => {
    const x1 = x * cz - y * sz, y1 = x * sz + y * cz;
    return [x1, y1 * cx - z * sx, y1 * sx + z * cx];
  };
  const P = (p) => add(R(p), at);
  return {
    ...part,
    faces: part.faces.map((f) => ({ ...f, pts: f.pts.map(P), n: R(f.n) })),
    lines: part.lines.map((l) => ({ ...l, a: P(l.a), b: P(l.b), n: R(l.n) })),
  };
};

// One crystal of a cluster, planted `out` from the middle in the direction
// `toward` (degrees round the cluster) and leaning that same way by `lean`
// radians, so a cluster opens upward like a bouquet.
const bouquet = (part, toward, out, lean) => {
  const a = (toward * Math.PI) / 180;
  return place(part, -lean * Math.cos(a), lean * Math.sin(a), [out * Math.cos(a), -1.4, out * Math.sin(a)]);
};

// Quartz's habit: a six-sided prism under a point whose faces alternate large
// and small (the r and z rhombohedra), which is the top ring stepping up and
// down. `foot` points the bottom the same way, out of step; with none the base
// is flat. Tint runs from 0 at the foot to 1 at the tip.
const quartzPoint = ({ r, length, tip, foot = 0, step = 0.2 }, alpha = 1) => {
  const lift = (i) => (i % 2 ? step * r : 0);
  const lo = ring(6, r, 0).map(([x, , z], i) => [x, foot ? -lift(i + 1) : 0, z]);
  const hi = ring(6, r, length).map(([x, , z], i) => [x, length + lift(i), z]);
  const v = [...lo, ...hi, [0, length + step * r + tip, 0]];
  const f = [];
  for (let i = 0; i < 6; i++) {
    const j = (i + 1) % 6;
    f.push([i, j, 6 + j, 6 + i], [6 + i, 6 + j, 12]);
  }
  if (foot) {
    v.push([0, -step * r - foot, 0]);
    for (let i = 0; i < 6; i++) f.push([i, (i + 1) % 6, 13]);
  } else {
    f.push([0, 1, 2, 3, 4, 5]);
  }
  const top = v[12][1], bottom = foot ? v[13][1] : 0;
  return solid({ v, f, tint: v.map(([, y]) => (y - bottom) / (top - bottom)) }, alpha);
};

// Topaz grows as stout prisms, a six-sided lozenge in section, under a
// wedge: two sloping faces meeting in a ridge that runs the lozenge's long
// way, `roof` above the sides and tipped `tip` higher at one end. `bevel`
// takes a corner off the low end's top and the high end's foot, and `heel` a
// smaller one off the low end's foot, each that far in from the side. Tint
// runs from 0 at the foot to 1 at the ridge's top.
const topazPrism = ({ w, d, length, roof, tip = 0, bevel = 0, heel = 0 }) => {
  // Counter-clockwise from the ridge's high end, through the low end.
  const section = [[1, 0], [0.3, 1], [-0.3, 1], [-1, 0], [-0.3, -1], [0.3, -1]].map(([x, z]) => [x * w, z * d]);
  const n = section.length, m = section.findIndex(([x]) => x === -w);
  const v = [
    ...section.map(([x, z]) => [x, 0, z]),
    ...section.map(([x, z]) => [x, length + roof * (1 - Math.abs(z) / d) + (tip * x) / w, z]),
  ];
  // The two roof faces split the top ring where it crosses the ridge.
  const top = (from, to) => Array.from({ length: to - from + 1 }, (_, i) => n + ((from + i) % n));
  const f = [[...Array(n).keys()], top(0, m), top(m, n)];
  for (let i = 0; i < n; i++) f.push([i, (i + 1) % n, n + ((i + 1) % n), n + i]);
  // A bevel is the plane through two points, cutting away what lies to the
  // left going from the first to the second (y up): one on the side, 2.5 ×
  // the bevel along it, the other the bevel in on the ridge or the floor.
  const across = ([x0, y0], [x1, y1]) => { const p = unit([y0 - y1, x1 - x0, 0]); return [p, dot(p, [x0, y0, 0])]; };
  const ridge = (x) => length + roof + (tip * x) / w;
  let shape = { v, f };
  if (bevel) {
    shape = slice(shape, ...across([-w, ridge(-w) - 2.5 * bevel], [-w + bevel, ridge(-w + bevel)]));
    shape = slice(shape, ...across([w, 2.5 * bevel], [w - bevel, 0]));
  }
  if (heel) shape = slice(shape, ...across([-w + heel, 0], [-w, 2.5 * heel]));
  return solid({ ...shape, tint: shape.v.map(([, y]) => y / ridge(w)) });
};

// Celestine here is a four-sided crystal, a lozenge `w` by `d` from middle to
// corner at its shoulders, `length` up. Above them is a sharp point, `tip`
// higher: four diamond faces, each standing on a corner. Below, the sides close
// in toward a spot `root` under the floor. `turn` spins it about its own length
// (degrees). It is planted like `bouquet`, then cut level at the floor, so a
// cluster rests flat however its crystals lean. Tint runs from 0 at the floor
// to 1 at the point.
const celestinePoint = ({ w, d, length, tip, root, turn = 0 }, toward, out, lean) => {
  const a = (turn * Math.PI) / 180, next = (i) => (i + 1) % 4;
  const spin = ([x, y, z]) => [x * Math.cos(a) + z * Math.sin(a), y, z * Math.cos(a) - x * Math.sin(a)];
  const top = [0, length + tip, 0], aim = [0, -root, 0];
  const ring = [[w, length, 0], [0, length, d], [-w, length, 0], [0, length, -d]];
  // Neighbouring diamonds share an edge that runs down from the point until it
  // meets the side below, so every face stays flat.
  const meets = ring.map((p, i) => {
    const q = ring[next(i)], n = cross(sub(q, p), sub(aim, p));
    const down = sub(add(scale(add(p, q), 0.5), [0, tip / 2, 0]), top);
    return add(top, scale(down, dot(sub(p, top), n) / dot(down, n)));
  });
  const v = [...ring, ...meets, top, aim].map(spin), f = [];
  for (let i = 0; i < 4; i++) f.push([next(i), 4 + next(i), 8, 4 + i], [9, next(i), 4 + i, i]);
  // The page's down, as the leaning crystal sees it.
  const b = (toward * Math.PI) / 180, rz = -lean * Math.cos(b), rx = lean * Math.sin(b);
  const shape = slice({ v, f }, [-Math.sin(rz) * Math.cos(rx), -Math.cos(rz) * Math.cos(rx), Math.sin(rx)], 0);
  return bouquet(solid({ ...shape, tint: shape.v.map(([, y]) => Math.max(0, y / (length + tip))) }), toward, out, lean);
};

// `pale` is how far glass leans toward clear, `milk` how cloudy it is, and
// `glow` makes it a deep saturated colour with light edges on a dark page.
// `fade` dissolves a crystal's foot into the page over that height, measured
// up from its lowest point.
const CRYSTALS = {
  // Rose quartz: a doubly terminated point, pale and milky.
  quartz: {
    pitch: 0.28, pale: 0.5, milk: 1, parts: [
      place(quartzPoint({ r: 0.95, length: 2.1, tip: 1, foot: 1 }), 0, 0, [0, -1.05, 0]),
    ],
  },
  // Sapphire crystals are steep six-sided bipyramids; here a cluster of them,
  // fading out below.
  sapphire: {
    pitch: 0.22, glow: 1, fade: 0.55, parts: [
      bouquet(quartzPoint({ r: 0.5, length: 0.6, tip: 0.85, step: 0 }), 0, 0, 0.05),
      bouquet(quartzPoint({ r: 0.38, length: 0.45, tip: 0.8, step: 0 }), 20, 0.45, 0.38),
      bouquet(quartzPoint({ r: 0.32, length: 0.3, tip: 0.65, step: 0 }), 85, 0.4, 0.32),
      bouquet(quartzPoint({ r: 0.36, length: 0.4, tip: 0.7, step: 0 }), 150, 0.45, 0.4),
      bouquet(quartzPoint({ r: 0.3, length: 0.3, tip: 0.6, step: 0 }), 210, 0.42, 0.35),
      bouquet(quartzPoint({ r: 0.26, length: 0.25, tip: 0.5, step: 0 }), 270, 0.4, 0.42),
      bouquet(quartzPoint({ r: 0.3, length: 0.35, tip: 0.6, step: 0 }), 330, 0.45, 0.3),
    ],
  },
  // Imperial topaz: one stout crystal under a tipped wedge, bevelled at three
  // corners, leaning a little and fading out below. Nearly opaque, as dim orange glass reads
  // as brown on a dark page.
  topaz: {
    pitch: 0.25, milk: 0.9, fade: 0.3, parts: [
      place(topazPrism({ w: 0.95, d: 0.62, length: 3.1, roof: 0.55, tip: 0.45, bevel: 0.3, heel: 0.12 }), -0.2, 0.08, [0, 0, 0]),
    ],
  },
  // Amethyst is quartz too, but grows in clusters of single points, deepest
  // purple at the tips.
  amethyst: {
    pitch: 0.18, pale: 0.35, fade: 0.5, parts: [
      bouquet(quartzPoint({ r: 0.3, length: 1.8, tip: 0.55, step: 0.3 }), 200, 0.05, 0.1),
      bouquet(quartzPoint({ r: 0.22, length: 1.4, tip: 0.42, step: 0.3 }), 40, 0.32, 0.22),
      bouquet(quartzPoint({ r: 0.18, length: 1, tip: 0.34, step: 0.3 }), 140, 0.3, 0.3),
      bouquet(quartzPoint({ r: 0.15, length: 0.7, tip: 0.28, step: 0.3 }), 290, 0.32, 0.34),
      bouquet(quartzPoint({ r: 0.13, length: 0.5, tip: 0.22, step: 0.3 }), 230, 0.38, 0.4),
      bouquet(quartzPoint({ r: 0.12, length: 0.45, tip: 0.2, step: 0.3 }), 340, 0.36, 0.38),
    ],
  },
  // Celestine: a cluster of large, clear crystals, sharp at the tips,
  // closing in below and grown into one another at a level base.
  celestine: {
    pitch: 0.2, pale: 0.25, milk: 0.1, fade: 0.45, parts: [
      celestinePoint({ w: 0.66, d: 0.56, length: 1, tip: 1.1, root: 1.6, turn: 20 }, 0, 0, 0.04),
      celestinePoint({ w: 0.5, d: 0.42, length: 0.7, tip: 0.85, root: 1.3, turn: 50 }, 15, 0.425, 0.5),
      celestinePoint({ w: 0.46, d: 0.4, length: 0.6, tip: 0.8, root: 1.3, turn: 0 }, 165, 0.425, 0.54),
      celestinePoint({ w: 0.38, d: 0.32, length: 0.4, tip: 0.6, root: 1.2, turn: 30 }, 255, 0.425, 0.48),
      celestinePoint({ w: 0.4, d: 0.34, length: 0.45, tip: 0.65, root: 1.2, turn: 70 }, 85, 0.41, 0.46),
      celestinePoint({ w: 0.34, d: 0.29, length: 0.28, tip: 0.5, root: 1.1, turn: 10 }, 210, 0.425, 0.5),
      celestinePoint({ w: 0.34, d: 0.29, length: 0.32, tip: 0.52, root: 1.1, turn: 55 }, 315, 0.425, 0.5),
    ],
  },
};

const LIGHT = unit([-0.45, 0.75, -0.5]); // up, left, and toward the viewer
const FOCAL = 900;                       // in units of a 400 × 400 drawing

// Camera space: y up, z away from the viewer, turned by yaw and tipped by
// pitch so the top shows.
const rotation = (yaw, pitch) => {
  const cy = Math.cos(yaw), sy = Math.sin(yaw), cp = Math.cos(pitch), sp = Math.sin(pitch);
  return [[cy, 0, sy], [-sy * sp, cp, cy * sp], [-sy * cp, -sp, cy * cp]];
};

// Centres a crystal on its turning axis and sizes it so that, perspective
// included, it stays inside the drawing at any angle.
const fit = (spec) => {
  const lo = [Infinity, Infinity, Infinity], hi = [-Infinity, -Infinity, -Infinity];
  const all = spec.parts.flatMap((p) => p.faces.flatMap((f) => f.pts));
  for (const p of all) for (let k = 0; k < 3; k++) { lo[k] = Math.min(lo[k], p[k]); hi[k] = Math.max(hi[k], p[k]); }
  const mid = scale(add(lo, hi), 0.5);
  const reach = Math.max(...all.map((p) => Math.hypot(...sub(p, mid))));
  return { mid, reach, scale: (190 * FOCAL) / (reach * (FOCAL + 190)), floor: lo[1] - mid[1] };
};

// One program draws every face. Glass reflects a small studio, fixed to the
// camera, so as a crystal turns its faces sweep through the lights and flash.
// It is tinted toward clear, brighter where it catches the light, deeper
// toward the tips, and most reflective at grazing angles, as glass is.
// `pass` picks back faces (0) or front faces (1).
const VERT = `
attribute vec3 p; attribute vec3 n; attribute float h; attribute float d;
uniform mat3 rot; uniform vec3 mid; uniform float scale, focal;
varying vec3 vp, vn; varying float vh, vd, vy;
void main() {
  vec3 c = rot * (p - mid);
  vp = c; vn = rot * n; vh = h; vd = d; vy = p.y - mid.y;
  float s = focal / (focal + c.z * scale);
  gl_Position = vec4(c.xy * scale * s / 200.0, c.z / 4.0, 1.0);
}`;
const FRAG = `
precision mediump float;
varying vec3 vp, vn; varying float vh, vd, vy;
uniform vec3 light, eye, gem;
uniform float pass, pale, milk, glow, fadeLo, fadeHi, reach, sweep;
// The studio, as seen along a reflected ray in camera space: a big softbox
// overhead and to the left, strip lights either side, a bright ceiling and a
// faint wall all round, so most turns catch something.
vec3 studio(vec3 r) {
  float box = pow(max(dot(r, normalize(vec3(-0.5, 0.65, -0.55))), 0.0), 8.0);
  float right = pow(max(dot(r, normalize(vec3(0.9, 0.1, -0.4))), 0.0), 30.0);
  float left = pow(max(dot(r, normalize(vec3(-0.95, -0.1, -0.3))), 0.0), 40.0);
  float ceiling = smoothstep(0.1, 0.8, r.y);
  float wall = smoothstep(-0.3, 0.2, r.y) * (1.0 - smoothstep(0.2, 0.7, r.y));
  return vec3(1.5 * box + 1.2 * right + 0.8 * left + 0.4 * ceiling + 0.12 * wall);
}
void main() {
  vec3 n = normalize(vn), v = normalize(eye - vp);
  float facing = dot(n, v);
  float fade = fadeHi > fadeLo ? smoothstep(fadeLo, fadeHi, vy) : 1.0;
  float lit = max(dot(n, light), 0.0);
  // A broad highlight from the key light and a tight glint from a second,
  // behind and to the right.
  float shine = pow(max(dot(n, normalize(light + v)), 0.0), 48.0)
    + 0.8 * pow(max(dot(n, normalize(normalize(vec3(0.7, 0.3, 0.6)) + v)), 0.0), 90.0);
  vec3 shown = studio(reflect(-v, n));
  float grazing = pow(1.0 - abs(facing), 3.0);
  // Play's glint: a band of light crossing the glass from lower left to upper right, [sweep] along it, in parts of the
  // crystal's reach; none far outside.
  float offset = (dot(vp.xy / reach, vec2(0.8, 0.6)) - sweep) / 0.14;
  float glint = exp(-offset * offset);
  if ((pass < 0.5) == (facing > 0.0)) discard;
  vec3 c; float a;
  // Glowing glass is pushed toward a deep electric blue and whitens only
  // where light catches it, so the body colour stays saturated.
  vec3 body = mix(gem, vec3(0.08, 0.25, 1.0), 0.45 * glow) * (1.0 + 0.15 * glow);
  if (facing > 0.0) {
    float mirror = (0.55 + 0.9 * grazing) * (1.0 - 0.45 * milk);
    float white = pale * (1.0 - 0.6 * vd) + (0.45 - 0.3 * glow) * pow(lit, 1.5) + 0.8 * shine
      + 0.15 * glow * vd + mirror * shown.r;
    c = mix(body, vec3(1.0), clamp(white + 1.2 * glint, 0.0, 1.0));
    a = 0.22 + 0.34 * lit + 0.4 * shine + 0.35 * (1.0 - milk) * grazing + 0.12 * vd + 0.28 * milk + 0.15 * glow
      + 0.5 * mirror * shown.r + 0.6 * glint;
  } else {
    c = mix(body * 0.85, vec3(1.0), 0.5 * glint);
    a = 0.1 + 0.08 * vd + 0.15 * milk + 0.1 * glow + 0.2 * glint;
  }
  a = clamp(a, 0.0, 1.0) * vh * fade;
  gl_FragColor = vec4(c * a, a);
}`;

// Glass edges are soft quads rather than GL lines, so they can widen and
// blur. Each corner knows both ends of its edge; the shader projects them and
// pushes the corner out sideways in screen space. Edges farther from the
// viewer are wider, softer and fainter. `hidden` draws the edges that sit
// behind glass, found with the depth test: wide, blurred and faint.
const EDGE_VERT = `
attribute vec3 a, b, n; attribute float w, end, side;
uniform mat3 rot; uniform vec3 mid; uniform float scale, focal, reach, px, dpr, hidden;
varying float vSide, vFar, vW, vy;
vec4 project(vec3 p) {
  vec3 c = rot * (p - mid);
  float s = focal / (focal + c.z * scale);
  return vec4(c.xy * scale * s / 200.0, c.z / 4.0, 1.0);
}
void main() {
  vec4 A = project(a), B = project(b);
  vec3 here = end < 0.5 ? a : b;
  vec2 d = B.xy - A.xy;
  d = length(d) > 0.00001 ? normalize(d) : vec2(1.0, 0.0);
  vFar = clamp((rot * (here - mid)).z / (2.0 * reach) + 0.5, 0.0, 1.0);
  float width = mix(1.1, 2.6, vFar) * (hidden > 0.5 ? 2.8 : 1.0) * dpr;
  gl_Position = end < 0.5 ? A : B;
  gl_Position.xy += vec2(-d.y, d.x) * side * width / px;
  vSide = side; vW = w; vy = here.y - mid.y;
}`;
const EDGE_FRAG = `
precision mediump float;
varying float vSide, vFar, vW, vy;
uniform vec3 gem, ink;
uniform highp float hidden; // shared with the vertex shader, so same precision
uniform float lightEdges, fadeLo, fadeHi;
void main() {
  float x = abs(vSide);
  float soft = hidden > 0.5 ? exp(-x * x * 3.0) : 1.0 - smoothstep(0.65 - 0.35 * vFar, 1.0, x);
  float fade = fadeHi > fadeLo ? smoothstep(fadeLo, fadeHi, vy) : 1.0;
  float a = vW * (hidden > 0.5 ? 0.2 : 0.8) * mix(1.0, 0.35, vFar) * soft * fade;
  vec3 c = mix(gem, lightEdges > 0.5 ? vec3(1.0) : ink, lightEdges > 0.5 ? 0.55 : 0.45);
  gl_FragColor = vec4(c * a, a);
}`;

const link = (gl, vert, frag) => {
  const program = gl.createProgram();
  for (const [type, src] of [[gl.VERTEX_SHADER, vert], [gl.FRAGMENT_SHADER, frag]]) {
    const sh = gl.createShader(type);
    gl.shaderSource(sh, src);
    gl.compileShader(sh);
    if (!gl.getShaderParameter(sh, gl.COMPILE_STATUS)) console.error(gl.getShaderInfoLog(sh));
    gl.attachShader(program, sh);
  }
  gl.linkProgram(program);
  if (!gl.getProgramParameter(program, gl.LINK_STATUS)) console.error(gl.getProgramInfoLog(program));
  return program;
};

const drawCrystal = (canvas, spec) => {
  const gl = canvas.getContext && canvas.getContext('webgl', { antialias: true, premultipliedAlpha: true });
  if (!gl) return null;
  // Asked for once: asking on every frame took WebKit as long as the rest.
  const once = (get) => {
    const known = new Map();
    return (program, name) => {
      if (!known.has(program)) known.set(program, {});
      const at = known.get(program);
      return name in at ? at[name] : (at[name] = gl[get](program, name));
    };
  };
  const uniform = once('getUniformLocation'), attrib = once('getAttribLocation');
  const faceProgram = link(gl, VERT, FRAG), edgeProgram = link(gl, EDGE_VERT, EDGE_FRAG);

  // Faces become triangle fans, each part's run of them remembered so glass
  // can draw part by part. Per vertex: position, normal, opacity and tint.
  // Edges become quads, six corners per edge.
  const { mid, reach, scale: S, floor } = fit(spec);
  const tris = [], quads = [], runs = [];
  for (const part of spec.parts) {
    const first = tris.length / 8;
    for (const f of part.faces) {
      const v = (i) => [...f.pts[i], ...f.n, part.alpha, f.tint[i]];
      for (let i = 1; i < f.pts.length - 1; i++) tris.push(...v(0), ...v(i), ...v(i + 1));
    }
    for (const l of part.lines) {
      for (const [end, side] of [[0, -1], [0, 1], [1, 1], [0, -1], [1, 1], [1, -1]]) {
        quads.push(...l.a, ...l.b, ...l.n, l.w * part.alpha, end, side);
      }
    }
    runs.push({ first, count: tris.length / 8 - first, centre: mean(part.faces.flatMap((f) => f.pts)) });
  }
  const upload = (data, stride) => {
    const buf = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(data), gl.STATIC_DRAW);
    return { buf, stride, count: data.length / stride };
  };
  const faceBuf = upload(tris, 8), quadBuf = upload(quads, 12);
  const LAYOUT = {
    8: [['p', 3], ['n', 3], ['h', 1], ['d', 1]],
    12: [['a', 3], ['b', 3], ['n', 3], ['w', 1], ['end', 1], ['side', 1]],
  };
  const bind = (program, { buf, stride }) => {
    gl.useProgram(program);
    gl.bindBuffer(gl.ARRAY_BUFFER, buf);
    let offset = 0;
    for (const [name, size] of LAYOUT[stride]) {
      const loc = attrib(program, name);
      if (loc >= 0) {
        gl.enableVertexAttribArray(loc);
        gl.vertexAttribPointer(loc, size, gl.FLOAT, false, stride * 4, offset * 4);
      }
      offset += size;
    }
  };
  const set = (program, values) => {
    gl.useProgram(program);
    for (const [name, value] of Object.entries(values)) {
      const loc = uniform(program, name);
      if (loc === null) continue;
      if (Array.isArray(value)) (value.length === 9 ? gl.uniformMatrix3fv(loc, false, value) : gl.uniform3fv(loc, value));
      else gl.uniform1f(loc, value);
    }
  };
  const shared = {
    mid, scale: S, focal: FOCAL, reach,
    fadeLo: spec.fade ? floor : 0, fadeHi: spec.fade ? floor + spec.fade : 0,
  };
  set(faceProgram, {
    ...shared, light: LIGHT, eye: [0, 0, -FOCAL / S],
    pale: spec.pale || 0, milk: spec.milk || 0, glow: spec.glow || 0,
  });
  set(edgeProgram, shared);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.enable(gl.DEPTH_TEST);

  // [sweep]: where Play's glint is, from -1.4 (not yet in) to 1.4 (gone by).
  return (yaw, colour, sweep = -9) => {
    // Drawn at twice the element's real pixel size: these are small, and their edges as thin as on the site's large ones.
    const px = Math.round(canvas.clientWidth * (window.devicePixelRatio || 1) * 2);
    if (px && canvas.width !== px) canvas.width = canvas.height = px;
    const r = rotation(yaw, spec.pitch);
    const rot = [r[0][0], r[1][0], r[2][0], r[0][1], r[1][1], r[2][1], r[0][2], r[1][2], r[2][2]];
    const gem = rgb(colour);
    set(faceProgram, { rot, gem, sweep });
    set(edgeProgram, {
      rot, gem, ink: rgb('#f1f2f5'), px: canvas.width, dpr: canvas.width / 400,
      lightEdges: spec.glow ? 1 : 0,
    });
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0);
    gl.colorMask(true, true, true, true);
    gl.depthMask(true);
    gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
    gl.depthFunc(gl.LEQUAL);

    bind(faceProgram, faceBuf);
    const pass = (n) => gl.uniform1f(uniform(faceProgram, 'pass'), n);
    // Farthest part first, back faces before front, writing no depth,
    // so glass never hides glass.
    gl.depthMask(false);
    const depth = (run) => dot(r[2], sub(run.centre, mid));
    for (const run of runs.slice().sort((a, b) => depth(b) - depth(a))) {
      for (const n of [0, 1]) {
        pass(n);
        gl.drawArrays(gl.TRIANGLES, run.first, run.count);
      }
    }
    // Then the nearest glass surface goes into the depth buffer alone, nudged
    // back so the edges lying on it count as in front.
    gl.colorMask(false, false, false, false);
    gl.depthMask(true);
    gl.enable(gl.POLYGON_OFFSET_FILL);
    gl.polygonOffset(2, 2);
    pass(1);
    gl.drawArrays(gl.TRIANGLES, 0, faceBuf.count);
    gl.disable(gl.POLYGON_OFFSET_FILL);
    gl.colorMask(true, true, true, true);
    gl.depthMask(false);
    // Edges in the open, then edges behind glass.
    bind(edgeProgram, quadBuf);
    for (const [hidden, test] of [[0, gl.LEQUAL], [1, gl.GREATER]]) {
      gl.uniform1f(uniform(edgeProgram, 'hidden'), hidden);
      gl.depthFunc(test);
      gl.drawArrays(gl.TRIANGLES, 0, quadBuf.count);
    }
  };
};

// Each one's colours on dark and on light, the second of each showing behind the glass, or the page dulls it, as in
// logos/render.mjs there. Then the first angle, and its height and where its foot is, as parts of the drawing, at that
// angle: there it looks as its picture does. Last, the seconds a turn takes; below 0 it turns the other way.
const LOOKS = {
  quartz: [['#e5484d', '#e5484dd6'], ['#d42a31', '#d42a31d6'], 0.6, 0.757, 0.859, -42],
  topaz: [['#f0703c', '#f0703cd6'], ['#e3622a', '#e3622aa3'], 0.6, 0.645, 0.826, 56],
  sapphire: [['#3a6ff0', '#3a6ff0d6'], ['#2f64ea', '#2f64eaa3'], 0.6, 0.617, 0.835, -64],
  amethyst: [['#8b5cf6', '#8b5cf6d6'], ['#7b4cde', '#7b4cdea3'], 0.6, 0.736, 0.868, 48],
  celestine: [['#78aeda', '#78aedad6'], ['#498dc1', '#498dc1a3'], 0, 0.635, 0.839, 75],
};
const onLight = matchMedia('(prefers-color-scheme: light)');
const made = {}; // kept: a browser has only a few WebGL drawings at once
let shown = [], moves, raf = 0, last = 0, clock = 0, floats = true;

// [it], the [i]th shown, at [now]. One on a hidden page can't be sized: it's drawn again once it shows (run).
const frame = (it, i, now) => {
  const { el, draw, look } = it;
  it.stale = !el.clientWidth;
  if (it.stale) return;
  const [colour, behind] = look[onLight.matches ? 1 : 0];
  if (it.behind !== behind) el.style.filter = `drop-shadow(0 0 0 ${it.behind = behind})`;
  // Each in its own time.
  el.style.transform = floats ? `translateY(${-3 - 3 * Math.cos(clock * 0.0007 + i * 1.9)}px)` : '';
  // Play's turn: one more, its own way, easing out; a whole turn ends where it began. Its glint crosses as it slows, or
  // alone over the whole time.
  let extra = 0, sweep = -9;
  if (it.spin) {
    const { at, ms, turn, glint } = it.spin, p = (now - at) / ms;
    if (p >= 1) it.spin = null;
    else if (p > 0) {
      if (turn) extra = Math.sign(look[5]) * 2 * Math.PI * (1 - (1 - p) ** 3);
      const g = turn ? (p - 0.35) / 0.65 : p;
      if (glint && g > 0) sweep = -1.4 + 2.8 * (0.5 - 0.5 * Math.cos(Math.PI * g));
    }
  }
  draw(look[2] + (floats ? clock * 0.002 * Math.PI / look[5] : 0) + extra, colour, sweep);
};

const tick = (now) => {
  raf = 0;
  // Stopped: a turn ends where it began.
  if (!moves()) { shown.forEach((it, i) => { if (it.spin) { it.spin = null; frame(it, i, now); } }); return; }
  const playing = shown.some((it) => it.spin);
  if (!floats && !playing) return;
  raf = requestAnimationFrame(tick);
  // Only idle floating is capped. Play needs every display frame for the fast turn and narrow glint.
  if (!playing && now - last < 30) return;
  if (floats) clock += Math.min(now - last, 50); // on from where it stopped
  last = now;
  shown.forEach((it, i) => {
    if (floats || it.stale || (it.spin && now >= it.spin.at)) frame(it, i, now);
  });
};
// Still ones are drawn once, and again only when they couldn't be, the colours change, or [again]: WebKitGTK forgets a
// canvas's drawing while it is hidden, so Home opened from another tab asks for them all again.
const run = (again) => {
  if (again) for (const it of shown) it.stale = true;
  if (!floats) shown.forEach((it, i) => { if (it.stale) frame(it, i, performance.now()); });
  if (!raf && (floats ? shown.length : shown.some((it) => it.spin))) raf = requestAnimationFrame(tick);
};
onLight.addEventListener('change', () => run(true));

const make = (mod) => {
  const el = document.createElement('canvas'), it = { el, mod, look: LOOKS[mod], draw: drawCrystal(el, CRYSTALS[mod]) };
  el.addEventListener('webglcontextlost', () => { it.draw = null; hide(it); });
  return it;
};
const hide = (it) => {
  it.el.parentNode?.classList.remove('live');
  it.el.remove();
  shown = shown.filter((x) => x !== it);
};

// Draws each [mod, its picture, the picture's height] in place of its picture, floating and turning if [float], for as
// long as [may] says so; where WebGL doesn't work, the pictures stay. Drawn the same way still or moving, they look the
// same: the pictures, made larger elsewhere, don't quite.
const show = (list, may, float) => {
  moves = may;
  floats = float;
  shown.forEach(hide);
  for (const [mod, picture, height] of list) {
    const it = made[mod] ??= make(mod);
    if (!it.draw) continue;
    const size = height / it.look[3];
    Object.assign(it.el.style, { width: `${size}px`, height: `${size}px`, marginLeft: `${-size / 2}px`, bottom: `${(it.look[4] - 1) * size}px` });
    picture.append(it.el);
    picture.classList.add('live');
    it.stale = true;
    shown.push(it);
  }
  run();
};

// Each shown one turns once more, and a glint crosses it, or one of the two, as [how] says ({ turn, glint }), over
// [ms], [delay](its mod) ms from now.
const spin = (delay, ms, how) => {
  const now = performance.now();
  for (const it of shown) it.spin = { at: now + (delay(it.mod) || 0), ms, ...how }; // NaN: one it has no place for
  run();
};

return { show, run, spin };
})();
