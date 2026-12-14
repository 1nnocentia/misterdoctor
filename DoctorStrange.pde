import java.io.*;
import java.net.Socket;
import java.util.*;
import java.util.concurrent.atomic.AtomicReference;
import java.awt.image.BufferedImage;
import javax.imageio.ImageIO;

final int W = 640, H = 480, HW = 320, HH = 240;

final int[][] FINGERS = { {5, 6, 7, 8}, {9, 10, 11, 12}, {13, 14, 15, 16}, {17, 18, 19, 20} };
final int[] PALM_IDS = {5, 9, 13, 17};
final int SLING = 0, FIST = 1, OPEN_HAND = 2, NONE = -1;
final float TAU_F = 0.06f, ENTER_T = 0.62f, EXIT_T = 0.42f, DWELL = 0.08f, COAST = 0.4f, MATCH_DIST = 0.35f;

final int IDLE = 0, DRAWING = 1, OPENED = 2, CLOSING = 3;
final float PATH_WINDOW = 4.0f, GRACE = 0.7f, MIN_STEP = 3, MIN_RADIUS = 30, SWEEP = 0.8f, MAX_STD = 0.40f;
final float OPEN_TIME = 0.6f, CLOSE_TIME = 0.5f, ROT_SPEED = 3.0f, FIST_HOLD = 0.5f;

class Packet {
  float[][][] hands;
  PImage img;
}

final AtomicReference<Packet> latest = new AtomicReference<Packet>();
volatile boolean connected = false;
Portal portal;
GestureTracker tracker;
PImage camImg;
boolean drawRight = true, fistKey = false;
long t0;
float prevTime = 0;

void setup() {
  size(640, 480);
  pixelDensity(1);
  frameRate(30);
  portal = new Portal();
  tracker = new GestureTracker();
  t0 = System.nanoTime();
  thread("receiveLoop");
}

float seconds() {
  return (System.nanoTime() - t0) / 1e9f;
}

// Thread terpisah: membaca data dari bridge.py, mencoba ulang bila belum ada
void receiveLoop() {
  while (true) {
    try (Socket s = new Socket("127.0.0.1", 5005);
         DataInputStream in = new DataInputStream(new BufferedInputStream(s.getInputStream()))) {
      while (true) {
        Packet p = new Packet();
        p.hands = new float[in.readInt()][21][3];
        for (float[][] hand : p.hands)
          for (float[] pt : hand)
            for (int k = 0; k < 3; k++) pt[k] = in.readFloat();
        byte[] jpg = new byte[in.readInt()];
        in.readFully(jpg);
        BufferedImage b = ImageIO.read(new ByteArrayInputStream(jpg));
        p.img = new PImage(b.getWidth(), b.getHeight(), RGB);
        b.getRGB(0, 0, b.getWidth(), b.getHeight(), p.img.pixels, 0, b.getWidth());
        latest.set(p);
        connected = true;
      }
    }
    catch (IOException e) {
      connected = false;
    }
    delay(1000);
  }
}

// ---------- Program utama (main.py) ----------
void draw() {
  List<Hand> hands = new ArrayList<Hand>();
  boolean mouseMode = !connected;
  Packet p = latest.getAndSet(null);
  if (!mouseMode && p == null) return;   // tunggu frame kamera berikutnya

  float now = seconds();
  float dt = min(now - prevTime, 0.1f);
  prevTime = now;

  if (!mouseMode) {
    camImg = p.img;
    hands = tracker.update(p.hands, now);
  }

  Hand drawH = null, anchorH = null;
  if (hands.size() >= 2) {
    Hand a = hands.get(0), b = hands.get(1);
    Hand l = a.palmX() <= b.palmX() ? a : b;
    Hand r = l == a ? b : a;
    drawH = drawRight ? r : l;
    anchorH = drawRight ? l : r;
  } else if (hands.size() == 1) {
    Hand h = hands.get(0);
    if ((h.palmX() >= W / 2) == drawRight) drawH = h;
    else anchorH = h;
  }

  float[] tip = null;
  if (drawH != null && drawH.visible && drawH.pose == SLING) tip = drawH.tip();
  boolean anchorOk = anchorH != null && anchorH.pose == SLING;
  boolean fist = false;
  for (Hand h : hands) fist |= h.pose == FIST && h.visible;

  if (mouseMode) {
    camImg = null;
    tip = mousePressed ? new float[] {mouseX, mouseY} : null;
    anchorOk = true;
    fist = fistKey;
  }

  portal.update(dt, now, tip, anchorOk, fist);
  portal.render(camImg);

  // Bar skor tiap jari di bawah telapak (hijau = SLING)
  noStroke();
  for (Hand h : new Hand[] {drawH, anchorH}) {
    if (h == null) continue;
    int x = (int) h.palmX(), y = (int) h.palmY() + 45;
    fill(h.pose == SLING ? color(0, 255, 0) : color(255, 0, 0));
    for (int i = 0; i < 4; i++) rect(x - 25 + i * 14, y + 8, 10, (int) (30 * h.f[i]));
  }

  if (mouseMode) {
    fill(255);
    textSize(14);
    text("MODE MOUSE (bridge.py belum tersambung): tahan klik = gambar, tahan F = tutup", 12, 24);
  }
}

void keyPressed() {
  if (key == 'c' || key == 'C') portal.close();
  if (key == 'h' || key == 'H') drawRight = !drawRight;
  if (key == 'f' || key == 'F') fistKey = true;
  if (key == 'q' || key == 'Q') exit();
}

void keyReleased() {
  if (key == 'f' || key == 'F') fistKey = false;
}

// ---------- Matematika vektor (pengganti NumPy) ----------
float ramp(float x, float lo, float hi) {
  return constrain((x - lo) / (hi - lo), 0, 1);
}

float dist3(float[] a, float[] b) {
  return dist(a[0], a[1], a[2], b[0], b[1], b[2]);
}

float jointAngle(float[] a, float[] b, float[] c) {
  float dot = 0;
  for (int k = 0; k < 3; k++) dot += (a[k] - b[k]) * (c[k] - b[k]);
  return degrees(acos(constrain(dot / (dist3(a, b) * dist3(c, b) + 1e-9f), -1, 1)));
}

float[] palmOf(float[][] P) {
  float[] c = new float[3];
  for (int i : PALM_IDS)
    for (int k = 0; k < 3; k++) c[k] += P[i][k] / 4;
  return c;
}

float[] fingerScores(float[][] P) {
  float[] palm = palmOf(P), out = new float[4];
  for (int n = 0; n < 4; n++) {
    int m = FINGERS[n][0], p = FINGERS[n][1], d = FINGERS[n][2], t = FINGERS[n][3];
    float sAng = 0.5f * ramp(jointAngle(P[m], P[p], P[d]), 100, 160)
      + 0.2f * ramp(jointAngle(P[p], P[d], P[t]), 120, 165)
      + 0.3f * ramp(jointAngle(P[0], P[m], P[p]), 110, 165);
    float r = dist3(P[t], palm) / (dist3(P[p], palm) + 1e-9f);
    out[n] = 0.6f * sAng + 0.4f * ramp(r, 1.0f, 2.0f);
  }
  return out;
}

float comb4(float a, float b, float c, float d) {
  return 0.5f * (a + b + c + d) / 4 + 0.5f * min(min(a, b), min(c, d));
}

float alphaFor(float cut, float dt) {
  return 1.0f / (1.0f + 1.0f / (TWO_PI * cut) / dt);
}

class OneEuro {
  float[][] x, dx;

  float[][] apply(float[][] in, float dt) {
    if (x == null) {
      x = new float[21][];
      for (int i = 0; i < 21; i++) x[i] = in[i].clone();
      dx = new float[21][3];
    } else {
      float ad = alphaFor(1.0f, dt);
      for (int i = 0; i < 21; i++) {
        for (int k = 0; k < 3; k++) dx[i][k] += ad * ((in[i][k] - x[i][k]) / dt - dx[i][k]);
        float speed = sqrt(sq(dx[i][0]) + sq(dx[i][1]) + sq(dx[i][2]));
        float a = alphaFor(1.2f + 0.02f * speed, dt);
        for (int k = 0; k < 3; k++) x[i][k] += a * (in[i][k] - x[i][k]);
      }
    }
    float[][] out = new float[21][];
    for (int i = 0; i < 21; i++) out[i] = x[i].clone();
    return out;
  }
}

class Hand {
  float t, seen, candT = 0;
  OneEuro filt = new OneEuro();
  float[][] P;
  float[] f, ps = new float[3];
  int pose = NONE, cand = NONE;
  boolean visible = true;

  Hand(float now) {
    t = seen = now;
  }

  float palmX() {
    return palmOf(P)[0];
  }

  float palmY() {
    return palmOf(P)[1];
  }

  float[] tip() {
    return new float[] {(P[8][0] + P[12][0]) * 0.5f, (P[8][1] + P[12][1]) * 0.5f};
  }

  void update(float[][] raw, float now) {
    float dt = constrain(now - t, 1e-3f, 0.1f);
    t = seen = now;
    visible = true;
    P = filt.apply(raw, dt);
    float[] nf = fingerScores(P);
    if (f == null) f = nf;
    else {
      float a = 1 - exp(-dt / TAU_F);
      for (int n = 0; n < 4; n++) f[n] += a * (nf[n] - f[n]);
    }
    ps[SLING] = comb4(f[0], f[1], 1 - f[2], 1 - f[3]);
    ps[FIST] = comb4(1 - f[0], 1 - f[1], 1 - f[2], 1 - f[3]);
    ps[OPEN_HAND] = comb4(f[0], f[1], f[2], f[3]);

    if (pose != NONE && ps[pose] < EXIT_T) pose = NONE;
    int best = 0;
    for (int i = 1; i < 3; i++) if (ps[i] > ps[best]) best = i;
    if (best != pose && ps[best] >= ENTER_T) {
      candT = cand == best ? candT + dt : dt;
      cand = best;
      if (candT >= DWELL) {
        pose = best;
        cand = NONE;
        candT = 0;
      }
    } else {
      cand = NONE;
      candT = 0;
    }
  }
}

class GestureTracker {
  ArrayList<Hand> hands = new ArrayList<Hand>();

  List<Hand> update(float[][][] detections, float now) {
    int n = detections.length;
    float[][][] dets = new float[n][21][3];
    for (int i = 0; i < n; i++)
      for (int j = 0; j < 21; j++) {
        dets[i][j][0] = detections[i][j][0] * W;
        dets[i][j][1] = detections[i][j][1] * H;
        dets[i][j][2] = detections[i][j][2] * W;
      }
    ArrayList<float[]> pairs = new ArrayList<float[]>();   // {jarak, deteksi, tangan}
    for (int i = 0; i < n; i++) {
      float[] c = palmOf(dets[i]);
      for (int j = 0; j < hands.size(); j++)
        pairs.add(new float[] {dist(c[0], c[1], hands.get(j).palmX(), hands.get(j).palmY()), i, j});
    }
    Collections.sort(pairs, new Comparator<float[]>() {
      public int compare(float[] a, float[] b) {
        return Float.compare(a[0], b[0]);
      }
    });
    boolean[] usedD = new boolean[n], usedH = new boolean[hands.size()];
    for (float[] pr : pairs) {
      int i = (int) pr[1], j = (int) pr[2];
      if (pr[0] < MATCH_DIST * W && !usedD[i] && !usedH[j]) {
        hands.get(j).update(dets[i], now);
        usedD[i] = usedH[j] = true;
      }
    }
    for (int j = 0; j < usedH.length; j++) if (!usedH[j]) hands.get(j).visible = false;
    for (int i = 0; i < n; i++) {
      if (!usedD[i] && hands.size() < 4) {
        Hand h = new Hand(now);
        h.update(dets[i], now);
        hands.add(h);
      }
    }
    for (int j = hands.size() - 1; j >= 0; j--)
      if (now - hands.get(j).seen > COAST) hands.remove(j);
    return new ArrayList<Hand>(hands);
  }
}

// ---------- Partikel (particles.py): ring buffer ----------
class Sparks {
  final int cap = 6000;
  final float gravity = 120, drag = 1.2f;
  int head = 0;
  float[] x = new float[cap], y = new float[cap], vx = new float[cap], vy = new float[cap];
  float[] life = new float[cap], maxLife = new float[cap];
  float[] cr = new float[cap], cg = new float[cap], cb = new float[cap];

  void emit(float px, float py, float pvx, float pvy, float l, float dim) {
    int i = head;
    head = (i + 1) % cap;   // yang tertua tertimpa
    x[i] = px;
    y[i] = py;
    vx[i] = pvx;
    vy[i] = pvy;
    life[i] = maxLife[i] = l;
    cr[i] = 255 * dim;
    cg[i] = random(110, 200) * dim;
    cb[i] = random(0, 60) * dim;
  }

  void update(float dt) {
    float damp = max(0, 1 - drag * dt);
    for (int i = 0; i < cap; i++) {
      if (life[i] <= 0) continue;
      vy[i] = (vy[i] + gravity * dt) * damp;
      vx[i] *= damp;
      x[i] += vx[i] * dt;
      y[i] += vy[i] * dt;
      life[i] -= dt;
    }
  }

  void render(Layer layer) {
    for (int i = 0; i < cap; i++) {
      if (life[i] <= 0) continue;
      float a = constrain(life[i] / maxLife[i], 0, 1), hot = 150 * a * a * a * a;
      for (int s = 0; s < 3; s++) {   // ekor percikan
        float k = s * 0.015f;
        layer.stamp((int) (x[i] - vx[i] * k), (int) (y[i] - vy[i] * k), 1,
          cr[i] * a + hot, cg[i] * a + hot, cb[i] * a + hot);
      }
    }
  }
}

// ---------- Layer cahaya + glow (pengganti cv2.dilate / GaussianBlur / add) ----------
class Layer {
  float[][] c = new float[3][W * H];
  float[][] small = new float[3][HW * HH];
  float[] tmp = new float[HW * HH];

  void clear() {
    for (float[] ch : c) Arrays.fill(ch, 0);
  }

  // kotak (2*rad+1) x (2*rad+1), memakai nilai maksimum
  void stamp(int px, int py, int rad, float r, float g, float b) {
    if (px < 0 || px >= W || py < 0 || py >= H) return;
    for (int yy = max(0, py - rad); yy <= min(H - 1, py + rad); yy++)
      for (int xx = max(0, px - rad); xx <= min(W - 1, px + rad); xx++) {
        int o = yy * W + xx;
        c[0][o] = max(c[0][o], r);
        c[1][o] = max(c[1][o], g);
        c[2][o] = max(c[2][o], b);
      }
  }

  void segment(float x0, float y0, float x1, float y1, float r, float g, float b) {
    int steps = max(1, ceil(max(abs(x1 - x0), abs(y1 - y0))));
    for (int i = 0; i <= steps; i++) {
      float t = i / (float) steps;
      stamp(round(lerp(x0, x1, t)), round(lerp(y0, y1, t)), 1, r, g, b);
    }
  }

  // box blur satu arah dengan running sum
  void boxPass(float[] src, float[] dst, int len, int lines, int step, int lineStep, int rad) {
    for (int l = 0; l < lines; l++) {
      int base = l * lineStep;
      float sum = 0;
      for (int i = 0; i <= rad; i++) sum += src[base + i * step];
      for (int i = 0; i < len; i++) {
        dst[base + i * step] = sum / (2 * rad + 1);
        if (i + rad + 1 < len) sum += src[base + (i + rad + 1) * step];
        if (i - rad >= 0) sum -= src[base + (i - rad) * step];
      }
    }
  }

  void addTo(int[] px) {
    for (int k = 0; k < 3; k++) {
      for (int y = 0; y < HH; y++)
        for (int x = 0; x < HW; x++) {
          int o = 2 * y * W + 2 * x;
          small[k][y * HW + x] = (c[k][o] + c[k][o + 1] + c[k][o + W] + c[k][o + W + 1]) / 4;
        }
      for (int rad : new int[] {3, 4, 4}) {   // tiga box blur ~ Gaussian sigma 4
        boxPass(small[k], tmp, HW, HH, 1, HW, rad);
        boxPass(tmp, small[k], HH, HW, HW, 1, rad);
      }
    }
    float[] out = new float[3];
    for (int y = 0; y < H; y++) {
      float fy = constrain(y / 2.0f - 0.25f, 0, HH - 1);
      int y0 = (int) fy, y1 = min(y0 + 1, HH - 1);
      float wy = fy - y0;
      for (int x = 0; x < W; x++) {
        float fx = constrain(x / 2.0f - 0.25f, 0, HW - 1);
        int x0 = (int) fx, x1 = min(x0 + 1, HW - 1);
        float wx = fx - x0;
        int o = y * W + x, argb = px[o];
        for (int k = 0; k < 3; k++) {
          float[] s = small[k];
          float top = s[y0 * HW + x0] + (s[y0 * HW + x1] - s[y0 * HW + x0]) * wx;
          float bot = s[y1 * HW + x0] + (s[y1 * HW + x1] - s[y1 * HW + x0]) * wx;
          float base = (argb >> (16 - 8 * k)) & 0xFF;
          out[k] = min(255, min(255, base + c[k][o]) + 2.5f * (top + (bot - top) * wy));
        }
        px[o] = 0xFF000000 | ((int) out[0] << 16) | ((int) out[1] << 8) | (int) out[2];
      }
    }
  }
}

// ---------- Portal (portal.py) ----------
class Fit {
  float cx, cy, r, progress = 0;
  boolean ok = false;
}

class Node {
  float t, x, y;

  Node(float t, float x, float y) {
    this.t = t;
    this.x = x;
    this.y = y;
  }
}

Fit circleFit(List<Node> pts) {
  int n = pts.size();
  Fit best = new Fit();
  if (n < 12) return best;
  for (int st : new int[] {0, n / 4, n / 2}) {
    int m = n - st;
    if (m < 10) break;
    float cx = 0, cy = 0, mr = 0, variance = 0;
    for (int i = st; i < n; i++) {
      cx += pts.get(i).x / m;
      cy += pts.get(i).y / m;
    }
    for (int i = st; i < n; i++) mr += dist(pts.get(i).x, pts.get(i).y, cx, cy) / m;
    for (int i = st; i < n; i++) variance += sq(dist(pts.get(i).x, pts.get(i).y, cx, cy) - mr) / m;
    if (mr < MIN_RADIUS || sqrt(variance) / mr > MAX_STD) continue;
    // pengganti np.unwrap
    float total = 0, last = 0;
    for (int i = st; i < n; i++) {
      float a = atan2(pts.get(i).y - cy, pts.get(i).x - cx);
      if (i > st) total += atan2(sin(a - last), cos(a - last));
      last = a;
    }
    float prog = min(abs(total) / (TWO_PI * SWEEP), 1.0f);
    if (prog >= 1.0f || prog > best.progress) {
      best.cx = cx;
      best.cy = cy;
      best.r = mr;
      best.progress = prog;
      best.ok = prog >= 1.0f;
      if (best.ok) return best;
    }
  }
  return best;
}

class Portal {
  Sparks sparks = new Sparks();
  Layer layer = new Layer();
  ArrayList<Node> path = new ArrayList<Node>();
  int state = IDLE;
  float[] cursor = null;
  float lastSeen = 0, cx = 0, cy = 0, R = 0, t = 0, rot = 0, fistT = 0, progress = 0;

  void update(float dt, float now, float[] tip, boolean anchorOk, boolean fist) {
    if (state == IDLE || state == DRAWING) {
      drawPath(now, anchorOk ? tip : null);
    } else if (state == OPENED) {
      t += dt;
      rot += ROT_SPEED * dt;
      emitRing(dt);
      fistT = fist ? fistT + dt : max(0, fistT - dt * 0.5f);
      if (fistT > FIST_HOLD) close();
    } else {
      t += dt;
      emitRing(dt * 0.5f);
      if (t >= CLOSE_TIME) state = IDLE;
    }
    sparks.update(dt);
  }

  void close() {
    if (state == OPENED) {
      state = CLOSING;
      t = 0;
      fistT = 0;
    }
  }

  void drawPath(float now, float[] tip) {
    if (tip == null) {
      cursor = null;
      if (now - lastSeen > GRACE) {
        path.clear();
        state = IDLE;
        progress = 0;
      }
      return;
    }
    lastSeen = now;
    cursor = tip.clone();
    Node last = path.isEmpty() ? null : path.get(path.size() - 1);
    if (last == null || dist(tip[0], tip[1], last.x, last.y) > MIN_STEP) {
      if (last != null) emitTrail(last.x, last.y, tip[0], tip[1]);
      path.add(new Node(now, tip[0], tip[1]));
      state = DRAWING;
    }
    while (!path.isEmpty() && now - path.get(0).t > PATH_WINDOW) path.remove(0);

    Fit fit = circleFit(path);
    progress = fit.progress;
    if (fit.ok) openPortal(fit.cx, fit.cy, fit.r);
  }

  void openPortal(float x, float y, float r) {
    cx = x;
    cy = y;
    R = r;
    state = OPENED;
    t = rot = progress = 0;
    path.clear();
    cursor = null;
    for (int i = 0; i < 500; i++) {
      float a = random(TWO_PI), dx = cos(a), dy = sin(a), s = random(80, 380);
      sparks.emit(cx + dx * r, cy + dy * r, dx * s, dy * s, random(0.6f, 1.2f), 1);
    }
  }

  void emitTrail(float ax, float ay, float bx, float by) {
    int n = max(1, (int) (dist(ax, ay, bx, by) / 1.5f));
    for (int i = 0; i < n; i++) {
      float u = random(1);
      sparks.emit(lerp(ax, bx, u), lerp(ay, by, u),
        randomGaussian() * 30, randomGaussian() * 30, random(0.9f, 1.5f), 1);
    }
  }

  float radius() {
    if (state == OPENED) {
      float u = 1 - min(t / OPEN_TIME, 1.0f);
      return R * (1 - u * u * u);
    }
    if (state == CLOSING) return R * sq(max(0, 1 - t / CLOSE_TIME));
    return 0;
  }

  void emitRing(float dt) {
    float r = radius();
    if (r < 5) return;
    int n = (int) ((60 + r * 5) * dt) + 1;
    for (int i = 0; i < n; i++) {
      float arm = (int) random(3) * (TWO_PI / 3) + randomGaussian() * 0.2f;
      float a = random(1) < 0.6f ? rot + arm : random(TWO_PI);
      float c = cos(a), s = sin(a), d = r * (1 + randomGaussian() * 0.02f);
      float vt = random(120, 300), vr = random(-30, 70);
      sparks.emit(cx + c * d, cy + s * d, -s * vt + c * vr, c * vt + s * vr, random(0.4f, 0.9f), 1);
    }
    for (int i = 0; i < n / 4; i++) {
      float a = random(TWO_PI), d = r * sqrt(random(1)) * 0.9f, v = ROT_SPEED * d * 0.6f;
      sparks.emit(cx + cos(a) * d, cy + sin(a) * d, -sin(a) * v, cos(a) * v, random(0.3f, 0.6f), 0.6f);
    }
  }

  // Gelapkan dan beri rona oranye di dalam portal (pengganti _shade)
  void shade(int[] px, float r) {
    float soft = 2 * max(2.0f, r * 0.08f);
    for (int y = max(0, (int) (cy - r - soft)); y < min(H, (int) (cy + r + soft) + 1); y++)
      for (int x = max(0, (int) (cx - r - soft)); x < min(W, (int) (cx + r + soft) + 1); x++) {
        float m = constrain((r + soft - dist(x, y, cx, cy)) / (2 * soft), 0, 1);
        if (m <= 0) continue;
        int o = y * W + x, v = px[o];
        float keep = 1 - 0.55f * m;
        int rr = (int) (((v >> 16) & 0xFF) * keep + 55 * m);
        int gg = (int) (((v >> 8) & 0xFF) * keep + 25 * m);
        int bb = (int) ((v & 0xFF) * keep + 5 * m);
        px[o] = 0xFF000000 | (rr << 16) | (gg << 8) | bb;
      }
  }

  void render(PImage cam) {
    background(20, 20, 24);
    if (cam != null) image(cam, 0, 0, W, H);
    loadPixels();
    layer.clear();
    float r = radius();

    if (r > 2) {
      shade(pixels, r);
      float[] px = new float[90], py = new float[90];
      for (int i = 0; i < 90; i++) {
        float a = i * TWO_PI / 90, rr = r + randomGaussian() * 2.0f;
        px[i] = cx + cos(a) * rr;
        py[i] = cy + sin(a) * rr;
      }
      float k = random(0.75f, 1.0f);
      for (int i = 0; i < 90; i++) {
        int j = (i + 1) % 90;
        layer.segment(px[i], py[i], px[j], py[j], 235 * k, 110 * k, 20 * k);
        layer.segment(px[i], py[i], px[j], py[j], 255, 200, 150);
      }
    }

    if (state == DRAWING && path.size() > 1) {
      float now = path.get(path.size() - 1).t;
      for (int i = 1; i < path.size(); i++) {
        Node a = path.get(i - 1), b = path.get(i);
        float f = pow(max(0, 1 - (now - b.t) / PATH_WINDOW), 0.7f);
        layer.segment(a.x, a.y, b.x, b.y, 255 * f, 120 * f, 20 * f);
      }
    }

    sparks.render(layer);
    if (cursor != null) layer.stamp((int) cursor[0], (int) cursor[1], 4, 255, 235, 210);
    layer.addTo(pixels);
    updatePixels();
  }
}
