#include "include/lumiomask.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

static float clampf(float v, float a, float b) { return v < a ? a : v > b ? b : v; }
static int clampi(int v, int a, int b) { return v < a ? a : v > b ? b : v; }

// MARK: pennello

void lm_stroke(float *keep, float *add, int w, int h, const float *p, int count,
               float radius, float hardness, float flow, int erase) {
    if (count < 1 || w < 1 || h < 1 || !(radius > 0)) return;
    float x0 = p[0], x1 = p[0], y0 = p[1], y1 = p[1];
    for (int i = 1; i < count; i++) {
        x0 = fminf(x0, p[2 * i]); x1 = fmaxf(x1, p[2 * i]);
        y0 = fminf(y0, p[2 * i + 1]); y1 = fmaxf(y1, p[2 * i + 1]);
    }
    int left = clampi((int)floorf(x0 - radius), 0, w), right = clampi((int)ceilf(x1 + radius) + 1, 0, w);
    int top = clampi((int)floorf(y0 - radius), 0, h), bottom = clampi((int)ceilf(y1 + radius) + 1, 0, h);
    int bw = right - left, bh = bottom - top;
    if (bw < 1 || bh < 1) return;
    // distanza al quadrato dal tratto: così una pennellata che si incrocia non si somma con se stessa
    float *d = malloc(sizeof(float) * (size_t)bw * bh);
    if (!d) return;
    float limit = radius * radius;
    for (int i = 0; i < bw * bh; i++) d[i] = limit;
    int segments = count > 1 ? count - 1 : 1;
    for (int s = 0; s < segments; s++) {
        const float *a = p + 2 * s, *b = count > 1 ? a + 2 : a;
        float dx = b[0] - a[0], dy = b[1] - a[1], len = dx * dx + dy * dy;
        int sx0 = clampi((int)floorf(fminf(a[0], b[0]) - radius), left, right), sx1 = clampi((int)ceilf(fmaxf(a[0], b[0]) + radius) + 1, left, right);
        int sy0 = clampi((int)floorf(fminf(a[1], b[1]) - radius), top, bottom), sy1 = clampi((int)ceilf(fmaxf(a[1], b[1]) + radius) + 1, top, bottom);
        for (int y = sy0; y < sy1; y++) {
            float *row = d + (size_t)(y - top) * bw - left;
            float py = y + 0.5f - a[1];
            for (int x = sx0; x < sx1; x++) {
                float px = x + 0.5f - a[0];
                float t = len > 0 ? clampf((px * dx + py * dy) / len, 0, 1) : 0;
                float ex = px - t * dx, ey = py - t * dy, e = ex * ex + ey * ey;
                if (e < row[x]) row[x] = e;
            }
        }
    }
    // pieno fino a `hardness`, poi sfuma; almeno un pixel di bordo
    float inner = fminf(radius * clampf(hardness, 0, 1), fmaxf(radius - 1, 0));
    for (int y = 0; y < bh; y++) {
        for (int x = 0; x < bw; x++) {
            float e = d[(size_t)y * bw + x];
            if (e >= limit) continue;
            float t = clampf((radius - sqrtf(e)) / (radius - inner), 0, 1);
            float c = t * t * (3 - 2 * t) * clampf(flow, 0, 1);
            size_t i = (size_t)(y + top) * w + x + left;
            keep[i] *= 1 - c;
            add[i] = add[i] * (1 - c) + (erase ? 0 : c);
        }
    }
    free(d);
}

// MARK: filtro guidato

// media su una finestra quadrata, con i bordi corretti
static void box(const float *src, float *dst, float *tmp, int w, int h, int r) {
    for (int y = 0; y < h; y++) {
        const float *s = src + (size_t)y * w;
        float *o = tmp + (size_t)y * w;
        double sum = 0;
        for (int x = 0; x < r && x < w; x++) sum += s[x];
        for (int x = 0; x < w; x++) {
            if (x + r < w) sum += s[x + r];
            if (x - r - 1 >= 0) sum -= s[x - r - 1];
            o[x] = (float)(sum / (clampi(x + r, 0, w - 1) - clampi(x - r, 0, w - 1) + 1));
        }
    }
    double *col = calloc((size_t)w, sizeof(double));
    if (!col) { memcpy(dst, tmp, sizeof(float) * (size_t)w * h); return; }
    for (int y = 0; y < r && y < h; y++) for (int x = 0; x < w; x++) col[x] += tmp[(size_t)y * w + x];
    for (int y = 0; y < h; y++) {
        int n = clampi(y + r, 0, h - 1) - clampi(y - r, 0, h - 1) + 1;
        for (int x = 0; x < w; x++) {
            if (y + r < h) col[x] += tmp[(size_t)(y + r) * w + x];
            if (y - r - 1 >= 0) col[x] -= tmp[(size_t)(y - r - 1) * w + x];
            dst[(size_t)y * w + x] = (float)(col[x] / n);
        }
    }
    free(col);
}

void lm_refine(const float *g, float *m, int w, int h, int r, float strength) {
    size_t n = (size_t)w * h;
    float *b = malloc(sizeof(float) * n * 6);
    if (!b) return;
    float *mg = b, *mm = b + n, *gg = b + 2 * n, *gm = b + 3 * n, *t = b + 4 * n, *u = b + 5 * n;
    for (size_t i = 0; i < n; i++) { gg[i] = g[i] * g[i]; gm[i] = g[i] * m[i]; }
    box(g, mg, t, w, h, r);
    box(m, mm, t, w, h, r);
    box(gg, u, t, w, h, r); memcpy(gg, u, sizeof(float) * n);
    box(gm, u, t, w, h, r); memcpy(gm, u, sizeof(float) * n);
    for (size_t i = 0; i < n; i++) {
        float a = (gm[i] - mg[i] * mm[i]) / (gg[i] - mg[i] * mg[i] + strength);
        gm[i] = a;
        gg[i] = mm[i] - a * mg[i];
    }
    box(gm, u, t, w, h, r); memcpy(gm, u, sizeof(float) * n);
    box(gg, u, t, w, h, r);
    for (size_t i = 0; i < n; i++) m[i] = clampf(gm[i] * g[i] + u[i], 0, 1);
    free(b);
}

// MARK: cielo

#define BINS 16
#define CELLS (BINS * BINS * BINS)

static int cell(const float *f) {
    int a = clampi((int)(f[0] * BINS), 0, BINS - 1);
    int b = clampi((int)((f[1] * 1.6f + 0.5f) * BINS), 0, BINS - 1);
    int c = clampi((int)((f[2] * 1.2f + 0.5f) * BINS), 0, BINS - 1);
    return (a * BINS + b) * BINS + c;
}

// istogramma ammorbidito sulle celle vicine
static void soften(float *hist) {
    float *t = malloc(sizeof(float) * CELLS);
    if (!t) return;
    int step[3] = { BINS * BINS, BINS, 1 };
    for (int axis = 0; axis < 3; axis++) {
        int s = step[axis];
        for (int i = 0; i < CELLS; i++) {
            int k = (i / s) % BINS;
            t[i] = 0.5f * hist[i] + 0.25f * (k > 0 ? hist[i - s] : hist[i]) + 0.25f * (k < BINS - 1 ? hist[i + s] : hist[i]);
        }
        memcpy(hist, t, sizeof(float) * CELLS);
    }
    free(t);
}

typedef struct { double n, s[3], q[6]; } Stats;

static void put(Stats *t, const float *f) {
    t->n += 1;
    for (int i = 0; i < 3; i++) t->s[i] += f[i];
    t->q[0] += f[0] * f[0]; t->q[1] += f[0] * f[1]; t->q[2] += f[0] * f[2];
    t->q[3] += f[1] * f[1]; t->q[4] += f[1] * f[2]; t->q[5] += f[2] * f[2];
}

// determinante e autovalore più grande della covarianza, in scala 0...255
static void spread(const Stats *t, double *det, double *top) {
    double k = 255.0 * 255.0, c[6], m[3];
    for (int i = 0; i < 3; i++) m[i] = t->s[i] / t->n;
    c[0] = (t->q[0] / t->n - m[0] * m[0]) * k; c[1] = (t->q[1] / t->n - m[0] * m[1]) * k; c[2] = (t->q[2] / t->n - m[0] * m[2]) * k;
    c[3] = (t->q[3] / t->n - m[1] * m[1]) * k; c[4] = (t->q[4] / t->n - m[1] * m[2]) * k; c[5] = (t->q[5] / t->n - m[2] * m[2]) * k;
    *det = fabs(c[0] * (c[3] * c[5] - c[4] * c[4]) - c[1] * (c[1] * c[5] - c[4] * c[2]) + c[2] * (c[1] * c[4] - c[3] * c[2]));
    double v[3] = { 1, 1, 1 }, e = 0;
    for (int i = 0; i < 12; i++) {
        double x = c[0] * v[0] + c[1] * v[1] + c[2] * v[2], y = c[1] * v[0] + c[3] * v[1] + c[4] * v[2], z = c[2] * v[0] + c[4] * v[1] + c[5] * v[2];
        e = sqrt(x * x + y * y + z * z);
        if (e < 1e-9) break;
        v[0] = x / e; v[1] = y / e; v[2] = z / e;
    }
    *top = e;
}

float lm_sky(const float *rgb, int w, int h, float *mask) {
    size_t n = (size_t)w * h;
    memset(mask, 0, sizeof(float) * n);
    if (w < 24 || h < 24) return 0;
    float *f = malloc(sizeof(float) * n * 3), *grad = calloc(n, sizeof(float)), *gray = malloc(sizeof(float) * n);
    float *tmp = malloc(sizeof(float) * n), *one = malloc(sizeof(float) * n), *busy = malloc(sizeof(float) * n);
    float *score = malloc(sizeof(float) * n), *hs = malloc(sizeof(float) * CELLS), *hg = malloc(sizeof(float) * CELLS);
    int *border = malloc(sizeof(int) * w), *best = malloc(sizeof(int) * w), *queue = malloc(sizeof(int) * n);
    unsigned char *label = calloc(n, 1);
    float share = 0;
    if (!f || !grad || !gray || !tmp || !one || !busy || !score || !hs || !hg || !border || !best || !queue || !label) goto done;

    // luminosità, rosso contro verde, blu contro giallo
    for (int c = 0; c < 3; c++) {
        for (size_t i = 0; i < n; i++) {
            float r = rgb[3 * i], g = rgb[3 * i + 1], b = rgb[3 * i + 2];
            one[i] = c == 0 ? 0.25f * r + 0.6f * g + 0.15f * b : c == 1 ? r - g : b - 0.5f * (r + g);
            if (c == 0) gray[i] = one[i];
        }
        box(one, score, tmp, w, h, 1);
        for (size_t i = 0; i < n; i++) f[3 * i + c] = score[i];
        for (int y = 1; y < h - 1; y++) for (int x = 1; x < w - 1; x++) {
            size_t i = (size_t)y * w + x;
            float gx = score[i + 1] - score[i - 1], gy = score[i + w] - score[i - w];
            grad[i] = fmaxf(grad[i], sqrtf(gx * gx + gy * gy));
        }
    }
    for (int x = 0; x < w; x++) { grad[x] = grad[x + w]; grad[(size_t)(h - 1) * w + x] = grad[(size_t)(h - 2) * w + x]; }
    for (int y = 0; y < h; y++) { grad[(size_t)y * w] = grad[(size_t)y * w + 1]; grad[(size_t)y * w + w - 1] = grad[(size_t)y * w + w - 2]; }
    box(grad, busy, tmp, w, h, 3);

    // Primo confine: in ogni colonna il cielo finisce al primo stacco netto. La soglia migliore
    // è quella che rende cielo e terra il più possibile uniformi al loro interno
    double winner = 0;
    for (int k = 0; k < 28; k++) {
        float limit = 0.012f * powf(1.14f, (float)k);
        Stats sky = {0}, ground = {0};
        for (int x = 0; x < w; x++) {
            int y = 0;
            while (y < h && grad[(size_t)y * w + x] < limit) y++;
            border[x] = y;
            for (int v = x % 3; v < h; v += 3) put(v < y ? &sky : &ground, f + 3 * ((size_t)v * w + x));
        }
        double total = sky.n + ground.n;
        if (sky.n < 0.02 * total || ground.n < 0.04 * total) continue;
        double ds, dg, es, eg;
        spread(&sky, &ds, &es);
        spread(&ground, &dg, &eg);
        double j = 1 / (2 * ds + dg + 2 * es + eg + 1e-6);
        if (j > winner) { winner = j; memcpy(best, border, sizeof(int) * w); }
    }
    if (winner == 0) goto done;
    for (int x = 0; x < w; x++) for (int y = 0; y < best[x]; y++) label[(size_t)y * w + x] = 1;

    // Poi si imparano i colori di cielo e terra e si ricontrolla ogni punto; resta solo ciò che tocca il bordo alto
    for (int round = 0; round < 5; round++) {
        memset(hs, 0, sizeof(float) * CELLS);
        memset(hg, 0, sizeof(float) * CELLS);
        double ns = 0, ng = 0, depth = 0, calm = 0;
        for (size_t i = 0; i < n; i++) {
            if (label[i]) { hs[cell(f + 3 * i)] += 1; ns += 1; depth += (double)(i / w); calm += busy[i]; }
            else { hg[cell(f + 3 * i)] += 1; ng += 1; }
        }
        if (ns < 0.01 * n || ng < 0.01 * n) break;
        soften(hs);
        soften(hg);
        float bottom = (float)(2 * depth / ns / h), quiet = (float)(calm / ns);
        for (size_t i = 0; i < n; i++) {
            int c = cell(f + 3 * i);
            float y = (float)(i / w) / h;
            float s = logf((hs[c] / (float)ns + 2e-5f) / (hg[c] / (float)ng + 2e-5f));
            s = clampf(s, -5, 5) + clampf((bottom - y) * 5, -4, 2) - clampf((busy[i] - 2.5f * quiet - 0.012f) * 40, 0, 4);
            score[i] = s;
        }
        box(score, one, tmp, w, h, 2);
        memset(label, 0, n);
        int head = 0, tail = 0;
        for (int x = 0; x < w; x++) if (one[x] > 0) { label[x] = 1; queue[tail++] = x; }
        while (head < tail) {
            int i = queue[head++], x = i % w, y = i / w;
            int near[4] = { x > 0 ? i - 1 : -1, x < w - 1 ? i + 1 : -1, y > 0 ? i - w : -1, y < h - 1 ? i + w : -1 };
            for (int k = 0; k < 4; k++) if (near[k] >= 0 && !label[near[k]] && one[near[k]] > 0) { label[near[k]] = 1; queue[tail++] = near[k]; }
        }
    }
    double count = 0, rough = 0, step = 0, edges = 0;
    for (size_t i = 0; i < n; i++) if (label[i]) { count++; rough += busy[i]; }
    // sotto il cielo comincia qualcos'altro: se il colore continua uguale, è un muro o un'ombra
    int gap = clampi(h / 40, 3, 20);
    for (int x = 0; x < w; x++) {
        int y = 0;
        while (y < h && label[(size_t)y * w + x]) y++;
        if (y < gap || y + gap >= h) continue;
        const float *up = f + 3 * ((size_t)(y - gap) * w + x), *down = f + 3 * ((size_t)(y + gap) * w + x);
        step += sqrtf((up[0] - down[0]) * (up[0] - down[0]) + (up[1] - down[1]) * (up[1] - down[1]) + (up[2] - down[2]) * (up[2] - down[2]));
        edges++;
    }
    if (count < 0.02 * n || count > 0.97 * n || edges < 1) goto done;
    rough /= count;
    step /= edges;
    // erba, pelo e mattoni non sono cielo
    if (rough > 0.038f || step < 0.035f) goto done;
    share = (float)(count / n);
    for (size_t i = 0; i < n; i++) mask[i] = label[i];
    int r = clampi((w > h ? w : h) / 100, 2, 12);
    lm_refine(gray, mask, w, h, r, 0.0008f);
    // sotto e sopra si torna a pieno: il filtro non deve lasciare un velo
    for (size_t i = 0; i < n; i++) mask[i] = clampf((mask[i] - 0.12f) / 0.76f, 0, 1);
done:
    free(f); free(grad); free(gray); free(tmp); free(one); free(busy); free(score); free(hs); free(hg);
    free(border); free(best); free(queue); free(label);
    return share;
}
