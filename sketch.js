// Control: c = close portal | h = swap drawing hands | m = mouse mode | q = stop

const W = 640, H = 480;
const VISION_URL = 'https://cdn.jsdelivr.net/npm/@mediapipe/tasks-vision@0.10.14';
const MODEL_URL = 'https://storage.googleapis.com/mediapipe-models/hand_landmarker/hand_landmarker/float16/1/hand_landmarker.task';

// ---------- Gesture constants  ----------
const FINGERS = { index: [5, 6, 7, 8], middle: [9, 10, 11, 12], ring: [13, 14, 15, 16], pinky: [17, 18, 19, 20] };
const NAMES = Object.keys(FINGERS);
const PALM_IDS = [5, 9, 13, 17];
const ANG_PIP = [100, 160], ANG_DIP = [120, 165], ANG_MCP = [110, 165];
const DIST_RATIO = [1.0, 2.0], W_ANG = 0.6, W_DIST = 0.4;
const TAU_F = 0.06, ENTER_T = 0.62, EXIT_T = 0.42, DWELL = 0.08, COAST = 0.4, MATCH_DIST = 0.35;

// ----------  Portal constants ----------
const IDLE = 0, DRAWING = 1, OPENED = 2, CLOSING = 3;
const PATH_WINDOW = 4.0, GRACE = 0.7, MIN_STEP = 3, MIN_RADIUS = 30, SWEEP = 0.8, MAX_STD = 0.40;
const OPEN_TIME = 0.6, CLOSE_TIME = 0.5, ROT_SPEED = 3.0, FIST_HOLD = 0.5;

// ---------- Math ----------
const clamp = (x, lo, hi) => Math.min(Math.max(x, lo), hi);
const ramp = (x, [lo, hi]) => clamp((x - lo) / (hi - lo), 0, 1);
const sub = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const norm3 = (v) => Math.hypot(v[0], v[1], v[2]);
const avg = (v) => v.reduce((s, x) => s + x, 0) / v.length;
const uni = (a, b) => a + Math.random() * (b - a);
const gauss = (mu, sd) => mu + sd * Math.sqrt(-2 * Math.log(1 - Math.random())) * Math.cos(2 * Math.PI * Math.random());
const palmOf = (P) => [0, 1, 2].map((k) => avg(PALM_IDS.map((i) => P[i][k])));

function angle(a, b, c) {
  const u = sub(a, b), v = sub(c, b);
  const dot = u[0] * v[0] + u[1] * v[1] + u[2] * v[2];
  return Math.acos(clamp(dot / (norm3(u) * norm3(v) + 1e-9), -1, 1)) * 180 / Math.PI;
}

function fingerScores(P) {
  const palm = palmOf(P), out = {};
  for (const [n, [m, p, d, t]] of Object.entries(FINGERS)) {
    const sAng = 0.5 * ramp(angle(P[m], P[p], P[d]), ANG_PIP)
      + 0.2 * ramp(angle(P[p], P[d], P[t]), ANG_DIP)
      + 0.3 * ramp(angle(P[0], P[m], P[p]), ANG_MCP);
    const r = norm3(sub(P[t], palm)) / (norm3(sub(P[p], palm)) + 1e-9);
    out[n] = W_ANG * sAng + W_DIST * ramp(r, DIST_RATIO);
  }
  return out;
}

function poseScores(f) {
  const comb = (v) => 0.5 * avg(v) + 0.5 * Math.min(...v);
  return {
    SLING: comb([f.index, f.middle, 1 - f.ring, 1 - f.pinky]),
    FIST: comb(NAMES.map((n) => 1 - f[n])),
    OPEN: comb(NAMES.map((n) => f[n])),
  };
}

// One Euro filter for 21 landmarks (x, y, z)
class OneEuro {
  constructor(mincut = 1.2, beta = 0.02, dcut = 1.0) {
    Object.assign(this, { mincut, beta, dcut, x: null, dx: null });
  }

  static alpha(cut, dt) { return 1 / (1 + 1 / (2 * Math.PI * cut) / dt); }

  apply(x, dt) {
    if (!this.x) {
      this.x = x.map((p) => [...p]);
      this.dx = x.map(() => [0, 0, 0]);
    } else {
      const ad = OneEuro.alpha(this.dcut, dt);
      x.forEach((p, i) => {
        const dx = this.dx[i], cur = this.x[i];
        for (let k = 0; k < 3; k++) dx[k] += ad * ((p[k] - cur[k]) / dt - dx[k]);
        const a = OneEuro.alpha(this.mincut + this.beta * norm3(dx), dt);
        for (let k = 0; k < 3; k++) cur[k] += a * (p[k] - cur[k]);
      });
    }
    return this.x.map((p) => [...p]);
  }
}

class Hand {
  constructor(id, now) {
    Object.assign(this, { id, t: now, seen: now, P: null, f: null, pose: null, cand: null, candT: 0, visible: true });
    this.filt = new OneEuro();
    this.ps = { SLING: 0, FIST: 0, OPEN: 0 };
  }

  get palm() { return palmOf(this.P).slice(0, 2); }
  get tip() { return [(this.P[8][0] + this.P[12][0]) / 2, (this.P[8][1] + this.P[12][1]) / 2]; }

  update(P, now) {
    const dt = clamp(now - this.t, 1e-3, 0.1);
    this.t = this.seen = now;
    this.visible = true;
    this.P = this.filt.apply(P, dt);
    const f = fingerScores(this.P);
    if (!this.f) this.f = f;
    else {
      const a = 1 - Math.exp(-dt / TAU_F);
      for (const n of NAMES) this.f[n] += a * (f[n] - this.f[n]);
    }
    this.ps = poseScores(this.f);

    if (this.pose && this.ps[this.pose] < EXIT_T) this.pose = null;
    const best = Object.keys(this.ps).reduce((b, k) => (this.ps[k] > this.ps[b] ? k : b));
    if (best !== this.pose && this.ps[best] >= ENTER_T) {
      this.candT = this.cand === best ? this.candT + dt : dt;
      this.cand = best;
      if (this.candT >= DWELL) [this.pose, this.cand, this.candT] = [best, null, 0];
    } else {
      [this.cand, this.candT] = [null, 0];
    }
  }
}

class GestureTracker {
  constructor() { this.hands = []; this.next = 0; }

  update(detections, now) {
    const dets = detections.map((d) => d.map((l) => [l.x * W, l.y * H, l.z * W]));
    const pairs = [];
    dets.forEach((d, i) => {
      const c = palmOf(d);
      this.hands.forEach((h, j) => {
        const p = h.palm;
        pairs.push([Math.hypot(c[0] - p[0], c[1] - p[1]), i, j]);
      });
    });
    pairs.sort((a, b) => a[0] - b[0]);
    const usedD = new Set(), usedH = new Set();
    for (const [dist, i, j] of pairs) {
      if (dist < MATCH_DIST * W && !usedD.has(i) && !usedH.has(j)) {
        this.hands[j].update(dets[i], now);
        usedD.add(i);
        usedH.add(j);
      }
    }
    this.hands.forEach((h, j) => { if (!usedH.has(j)) h.visible = false; });
    dets.forEach((d, i) => {
      if (!usedD.has(i) && this.hands.length < 4) {
        const h = new Hand(this.next++, now);
        h.update(d, now);
        this.hands.push(h);
      }
    });
    this.hands = this.hands.filter((h) => now - h.seen <= COAST);
    return this.hands;
  }
}

// ---------- Particles: ring buffer typed array ----------
class Sparks {
  constructor(cap = 6000, gravity = 120, drag = 1.2) {
    Object.assign(this, { cap, gravity, drag, head: 0 });
    for (const k of ['x', 'y', 'vx', 'vy', 'life', 'maxLife', 'r', 'g', 'b']) this[k] = new Float32Array(cap);
  }

  emit(x, y, vx, vy, life, dim = 1) {
    const i = this.head;
    this.head = (i + 1) % this.cap;
    this.x[i] = x; this.y[i] = y; this.vx[i] = vx; this.vy[i] = vy;
    this.life[i] = this.maxLife[i] = life;
    // fire color
    this.r[i] = 255 * dim; this.g[i] = uni(110, 200) * dim; this.b[i] = uni(0, 60) * dim;
  }

  update(dt) {
    const damp = Math.max(0, 1 - this.drag * dt);
    for (let i = 0; i < this.cap; i++) {
      if (this.life[i] <= 0) continue;
      this.vy[i] = (this.vy[i] + this.gravity * dt) * damp;
      this.vx[i] *= damp;
      this.x[i] += this.vx[i] * dt;
      this.y[i] += this.vy[i] * dt;
      this.life[i] -= dt;
    }
  }

  // Write directly to pixels
  render(data) {
    for (let i = 0; i < this.cap; i++) {
      if (this.life[i] <= 0) continue;
      const a = clamp(this.life[i] / this.maxLife[i], 0, 1), hot = 150 * a ** 4;
      const r = this.r[i] * a + hot, g = this.g[i] * a + hot, b = this.b[i] * a + hot;
      for (const k of [0, 0.015, 0.03]) {
        const px = Math.trunc(this.x[i] - this.vx[i] * k);
        const py = Math.trunc(this.y[i] - this.vy[i] * k);
        if (px < 0 || px >= W || py < 0 || py >= H) continue;
        for (let y = Math.max(0, py - 1); y <= Math.min(H - 1, py + 1); y++) {
          for (let x = Math.max(0, px - 1); x <= Math.min(W - 1, px + 1); x++) {
            const o = (y * W + x) * 4;
            data[o] = Math.max(data[o], r);
            data[o + 1] = Math.max(data[o + 1], g);
            data[o + 2] = Math.max(data[o + 2], b);
          }
        }
      }
    }
  }
}

// ---------- Portal ----------
function circleFit(pts) {
  const n = pts.length;
  let best = { progress: 0, ok: false };
  if (n < 12) return best;
  for (const st of [0, Math.floor(n / 4), Math.floor(n / 2)]) {
    const p = pts.slice(st);
    if (p.length < 10) break;
    const c = [avg(p.map((q) => q[0])), avg(p.map((q) => q[1]))];
    const rs = p.map((q) => Math.hypot(q[0] - c[0], q[1] - c[1]));
    const mr = avg(rs);
    const std = Math.sqrt(avg(rs.map((r) => (r - mr) ** 2)));
    if (mr < MIN_RADIUS || std / mr > MAX_STD) continue;
    let total = 0, last = null;
    for (const q of p) {
      const a = Math.atan2(q[1] - c[1], q[0] - c[0]);
      if (last !== null) total += Math.atan2(Math.sin(a - last), Math.cos(a - last));
      last = a;
    }
    const prog = Math.min(Math.abs(total) / (2 * Math.PI * SWEEP), 1);
    if (prog >= 1) return { c, r: mr, progress: 1, ok: true };
    if (prog > best.progress) best = { c, r: mr, progress: prog, ok: false };
  }
  return best;
}

class Portal {
  constructor() {
    this.sparks = new Sparks();
    Object.assign(this, { state: IDLE, path: [], cursor: null, lastSeen: 0, center: [0, 0], R: 0, t: 0, rot: 0, fistT: 0, progress: 0 });
    this.layer = makeCanvas(W, H);
    this.small = makeCanvas(W / 2, H / 2);
    this.lctx = this.layer.getContext('2d', { willReadFrequently: true });
    this.sctx = this.small.getContext('2d');
  }

  update(dt, now, tip, anchorOk, fist) {
    if (this.state === IDLE || this.state === DRAWING) {
      this.drawPath(now, anchorOk ? tip : null);
    } else if (this.state === OPENED) {
      this.t += dt;
      this.rot += ROT_SPEED * dt;
      this.emitRing(dt);
      this.fistT = fist ? this.fistT + dt : Math.max(0, this.fistT - dt * 0.5);
      if (this.fistT > FIST_HOLD) this.close();
    } else {
      this.t += dt;
      this.emitRing(dt * 0.5);
      if (this.t >= CLOSE_TIME) this.state = IDLE;
    }
    this.sparks.update(dt);
  }

  close() {
    if (this.state === OPENED) [this.state, this.t, this.fistT] = [CLOSING, 0, 0];
  }

  drawPath(now, tip) {
    if (!tip) {
      this.cursor = null;
      if (now - this.lastSeen > GRACE) {
        this.path = [];
        this.state = IDLE;
        this.progress = 0;
      }
      return;
    }
    this.lastSeen = now;
    this.cursor = [...tip]; // faktor smoothing di Python = 1.0, jadi posisi dipakai apa adanya
    const last = this.path.at(-1);
    if (!last || Math.hypot(tip[0] - last.p[0], tip[1] - last.p[1]) > MIN_STEP) {
      if (last) this.emitTrail(last.p, tip);
      this.path.push({ t: now, p: [...tip] });
      this.state = DRAWING;
    }
    while (this.path.length && now - this.path[0].t > PATH_WINDOW) this.path.shift();

    const fit = circleFit(this.path.map((e) => e.p));
    this.progress = fit.progress;
    if (fit.ok) this.open(fit.c, fit.r);
  }

  open(c, r) {
    Object.assign(this, { center: c, R: r, state: OPENED, t: 0, rot: 0, path: [], cursor: null, progress: 0 });
    for (let i = 0; i < 500; i++) {
      const a = uni(0, 2 * Math.PI), dx = Math.cos(a), dy = Math.sin(a), s = uni(80, 380);
      this.sparks.emit(c[0] + dx * r, c[1] + dy * r, dx * s, dy * s, uni(0.6, 1.2));
    }
  }

  emitTrail(a, b) {
    const n = Math.max(1, Math.floor(Math.hypot(b[0] - a[0], b[1] - a[1]) / 1.5));
    for (let i = 0; i < n; i++) {
      const t = Math.random();
      this.sparks.emit(a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t,
        gauss(0, 30), gauss(0, 30), uni(0.9, 1.5));
    }
  }

  radius() {
    if (this.state === OPENED) return this.R * (1 - (1 - Math.min(this.t / OPEN_TIME, 1)) ** 3);
    if (this.state === CLOSING) return this.R * Math.max(0, 1 - this.t / CLOSE_TIME) ** 2;
    return 0;
  }

  emitRing(dt) {
    const r = this.radius();
    if (r < 5) return;
    const [cx, cy] = this.center;
    const n = Math.floor((60 + r * 5) * dt) + 1;
    for (let i = 0; i < n; i++) {
      const arm = Math.floor(Math.random() * 3) * (2 * Math.PI / 3) + gauss(0, 0.2);
      const a = Math.random() < 0.6 ? this.rot + arm : uni(0, 2 * Math.PI);
      const c = Math.cos(a), s = Math.sin(a), d = r * (1 + gauss(0, 0.02));
      const vt = uni(120, 300), vr = uni(-30, 70);
      this.sparks.emit(cx + c * d, cy + s * d, -s * vt + c * vr, c * vt + s * vr, uni(0.4, 0.9));
    }
    for (let i = 0; i < Math.floor(n / 4); i++) {
      const a = uni(0, 2 * Math.PI), d = r * Math.sqrt(Math.random()) * 0.9, v = ROT_SPEED * d * 0.6;
      this.sparks.emit(cx + Math.cos(a) * d, cy + Math.sin(a) * d,
        -Math.sin(a) * v, Math.cos(a) * v, uni(0.3, 0.6), 0.6);
    }
  }

  // Darken and shade orange inside the portal (substitute for _shade)
  shade(ctx, r) {
    const [cx, cy] = this.center, soft = 2 * Math.max(2, r * 0.08);
    const g = ctx.createRadialGradient(cx, cy, Math.max(0, r - soft), cx, cy, r + soft);
    g.addColorStop(0, 'rgba(100,45,9,0.55)');
    g.addColorStop(1, 'rgba(100,45,9,0)');
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(cx, cy, r + soft, 0, 2 * Math.PI);
    ctx.fill();
  }

  // Called after the camera frame is drawn on the ctx
  render(ctx) {
    const l = this.lctx, r = this.radius();
    l.fillStyle = '#000';
    l.fillRect(0, 0, W, H);
    l.lineCap = l.lineJoin = 'round';

    if (r > 2) {
      this.shade(ctx, r);
      l.beginPath();
      for (let i = 0; i < 90; i++) {
        const a = i * 2 * Math.PI / 90, rr = r + gauss(0, 2);
        l.lineTo(this.center[0] + Math.cos(a) * rr, this.center[1] + Math.sin(a) * rr);
      }
      l.closePath();
      const k = uni(0.75, 1);
      l.lineWidth = 4;
      l.strokeStyle = `rgb(${235 * k},${110 * k},${20 * k})`;
      l.stroke();
      l.lineWidth = 3;
      l.strokeStyle = 'rgb(255,200,150)';
      l.stroke();
    }

    if (this.state === DRAWING && this.path.length > 1) {
      const now = this.path.at(-1).t;
      l.lineWidth = 4;
      for (let i = 1; i < this.path.length; i++) {
        const f = Math.max(0, 1 - (now - this.path[i].t) / PATH_WINDOW) ** 0.7;
        l.strokeStyle = `rgb(${255 * f},${120 * f},${20 * f})`;
        l.beginPath();
        l.moveTo(...this.path[i - 1].p);
        l.lineTo(...this.path[i].p);
        l.stroke();
      }
    }

    const img = l.getImageData(0, 0, W, H);
    this.sparks.render(img.data);
    l.putImageData(img, 0, 0);

    if (this.cursor) {
      l.fillStyle = 'rgb(255,235,210)';
      l.beginPath();
      l.arc(this.cursor[0], this.cursor[1], 5, 0, 2 * Math.PI);
      l.fill();
    }

    // Glow: core + blur half resolution x 2.5
    const s = this.sctx;
    s.filter = 'blur(4px)';
    s.drawImage(this.layer, 0, 0, W / 2, H / 2);
    s.filter = 'none';
    ctx.save();
    ctx.globalCompositeOperation = 'lighter';
    ctx.drawImage(this.layer, 0, 0);
    for (const alpha of [1, 1, 0.5]) {
      ctx.globalAlpha = alpha;
      ctx.drawImage(this.small, 0, 0, W, H);
    }
    ctx.restore();
  }
}

// Main
let video, landmarker, portal, tracker, mirror, mctx;
let drawHandSide = 'Right';
let mouseMode = false, fistKey = false, status = 'Memuat model tangan...';
let t0, prev, lastTs = -1;

function makeCanvas(w, h) {
  const c = document.createElement('canvas');
  c.width = w;
  c.height = h;
  return c;
}

function setup() {
  pixelDensity(1);
  createCanvas(W, H);
  frameRate(30);
  portal = new Portal();
  tracker = new GestureTracker();
  mirror = makeCanvas(W, H);
  mctx = mirror.getContext('2d');
  video = createCapture({ video: { width: W, height: H }, audio: false });
  video.hide();
  t0 = prev = performance.now() / 1000;
  initLandmarker();
}

async function initLandmarker() {
  try {
    const { FilesetResolver, HandLandmarker } = await import(`${VISION_URL}/vision_bundle.mjs`);
    const files = await FilesetResolver.forVisionTasks(`${VISION_URL}/wasm`);
    landmarker = await HandLandmarker.createFromOptions(files, {
      baseOptions: { modelAssetPath: MODEL_URL },
      runningMode: 'VIDEO',
      numHands: 2,
      minHandDetectionConfidence: 0.6,
      minHandPresenceConfidence: 0.6,
      minTrackingConfidence: 0.6,
    });
    status = 'Model failed to load. Press m for mouse mode';
  } catch (e) {
    console.error(e);
    status = '.';
  }
}

// Mirrored camera image (cv2.flip) with crop to fit 4:3
function drawMirror() {
  const v = video.elt;
  mctx.fillStyle = '#141418';
  mctx.fillRect(0, 0, W, H);
  if (v.readyState < 2 || !v.videoWidth) return false;
  const s = Math.max(W / v.videoWidth, H / v.videoHeight);
  const dw = v.videoWidth * s, dh = v.videoHeight * s;
  mctx.save();
  mctx.translate(W, 0);
  mctx.scale(-1, 1);
  mctx.drawImage(v, (W - dw) / 2, (H - dh) / 2, dw, dh);
  mctx.restore();
  return true;
}

function assignHands(hands, side) {
  if (hands.length >= 2) {
    const [l, r] = hands.slice(0, 2).sort((a, b) => a.palm[0] - b.palm[0]);
    return side === 'Right' ? [r, l] : [l, r];
  }
  if (hands.length === 1) {
    const h = hands[0];
    return (h.palm[0] >= W / 2) === (side === 'Right') ? [h, null] : [null, h];
  }
  return [null, null];
}

function draw() {
  const now = performance.now() / 1000;
  const dt = Math.min(now - prev, 0.1);
  prev = now;
  const hasVideo = drawMirror();

  let hands = [];
  if (!mouseMode && landmarker && hasVideo) {
    lastTs = Math.max(Math.floor((now - t0) * 1000), lastTs + 1);
    const res = landmarker.detectForVideo(mirror, lastTs);
    hands = tracker.update(res.landmarks, now - t0);
  }

  const [drawH, anchorH] = assignHands(hands, drawHandSide);
  let tip = drawH && drawH.visible && drawH.pose === 'SLING' ? drawH.tip : null;
  let anchorOk = !!anchorH && anchorH.pose === 'SLING';
  let fist = hands.some((h) => h.pose === 'FIST' && h.visible);
  if (mouseMode) {
    tip = mouseIsPressed ? [mouseX, mouseY] : null;
    anchorOk = true;
    fist = fistKey;
  }

  portal.update(dt, now - t0, tip, anchorOk, fist);
  const ctx = drawingContext;
  ctx.drawImage(mirror, 0, 0, W, H);
  portal.render(ctx);

  // Score bar for each finger under the palm (green = SLING)
  noStroke();
  for (const h of [drawH, anchorH]) {
    if (!h) continue;
    const x = Math.trunc(h.palm[0]), y = Math.trunc(h.palm[1]) + 45;
    fill(h.pose === 'SLING' ? color(0, 255, 0) : color(255, 0, 0));
    NAMES.forEach((n, i) => rect(x - 25 + i * 14, y + 8, 10, Math.trunc(30 * h.f[n])));
  }

  const msg = mouseMode ? 'MOUSE MODE: hold click = image, hold F = close' : status;
  if (msg) {
    fill(255);
    textSize(14);
    text(msg, 12, 24);
  }
}

function keyPressed() {
  const k = key.toLowerCase();
  if (k === 'c') portal.close();
  if (k === 'h') drawHandSide = drawHandSide === 'Right' ? 'Left' : 'Right';
  if (k === 'm') mouseMode = !mouseMode;
  if (k === 'f') fistKey = true;
  if (k === 'q' || k === 'escape') {
    noLoop();
    video.elt.srcObject?.getTracks().forEach((t) => t.stop());
  }
}

function keyReleased() {
  if (key.toLowerCase() === 'f') fistKey = false;
}
