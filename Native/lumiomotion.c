#include "include/lumiovideo.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// Movimento tra due fotogrammi: spostamento, rotazione e ingrandimento che fanno combaciare
// il secondo con il primo. Gauss-Newton dal piccolo al grande; ciò che si muove per conto suo pesa poco

static void half(const float *s, int w, int h, float *d) {
    int dw = w / 2, dh = h / 2;
    for (int y = 0; y < dh; y++) for (int x = 0; x < dw; x++) {
        const float *p = s + 2 * y * w + 2 * x;
        d[y * dw + x] = (p[0] + p[1] + p[w] + p[w + 1]) * 0.25f;
    }
}

static void smooth(const float *s, float *d, float *t, int w, int h) {
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        int a = x > 0 ? x - 1 : 0, b = x < w - 1 ? x + 1 : w - 1;
        t[y * w + x] = (s[y * w + a] + 2 * s[y * w + x] + s[y * w + b]) * 0.25f;
    }
    for (int y = 0; y < h; y++) {
        int a = y > 0 ? y - 1 : 0, b = y < h - 1 ? y + 1 : h - 1;
        for (int x = 0; x < w; x++) d[y * w + x] = (t[a * w + x] + 2 * t[y * w + x] + t[b * w + x]) * 0.25f;
    }
}

// risolve A x = b, simmetrica 5 x 5
static int solve(double A[5][6]) {
    for (int c = 0; c < 5; c++) {
        int p = c;
        for (int r = c + 1; r < 5; r++) if (fabs(A[r][c]) > fabs(A[p][c])) p = r;
        if (fabs(A[p][c]) < 1e-12) return 0;
        if (p != c) for (int k = 0; k < 6; k++) { double t = A[c][k]; A[c][k] = A[p][k]; A[p][k] = t; }
        for (int r = 0; r < 5; r++) if (r != c) {
            double f = A[r][c] / A[c][c];
            for (int k = c; k < 6; k++) A[r][k] -= f * A[c][k];
        }
    }
    return 1;
}

// q: (a, b, tx, ty), x' = (1 + a) x - b y + tx, y' = b x + (1 + a) y + ty, dal centro
static float refine(const float *I, const float *J, int w, int h, double q[4], int rounds) {
    double cx = (w - 1) * 0.5, cy = (h - 1) * 0.5, unit = 1.0 / (w > h ? w : h), bias = 0, scale = 0.05;
    float agree = 0;
    int skip = w > 200 ? 2 : 1;
    for (int it = 0; it < rounds; it++) {
        double A[5][6] = {{0}}, err = 0, si = 0, sj = 0, sii = 0, sjj = 0, sij = 0;
        long used = 0;
        for (int y = 1; y < h - 1; y += skip) for (int x = 1; x < w - 1; x += skip) {
            double px = x - cx, py = y - cy;
            double u = (1 + q[0]) * px - q[1] * py + q[2] + cx, v = q[1] * px + (1 + q[0]) * py + q[3] + cy;
            int iu = (int)u, iv = (int)v;
            if (u < 1 || v < 1 || iu >= w - 2 || iv >= h - 2) continue;
            float fu = (float)(u - iu), fv = (float)(v - iv);
            const float *p = J + iv * w + iu;
            float j = (p[0] * (1 - fu) + p[1] * fu) * (1 - fv) + (p[w] * (1 - fu) + p[w + 1] * fu) * fv;
            // pendenza nella foto spostata, interpolata
            float gx = ((p[1] - p[-1]) * (1 - fu) + (p[2] - p[0]) * fu) * 0.5f * (1 - fv) + ((p[w + 1] - p[w - 1]) * (1 - fu) + (p[w + 2] - p[w]) * fu) * 0.5f * fv;
            float gy = ((p[w] - p[-w]) * (1 - fv) + (p[2 * w] - p[0]) * fv) * 0.5f * (1 - fu) + ((p[w + 1] - p[1 - w]) * (1 - fv) + (p[2 * w + 1] - p[1]) * fv) * 0.5f * fu;
            double e = I[y * w + x] - j - bias, m = fabs(e) / scale;
            double k = 1 / (1 + m * m);     // chi non segue il movimento comune conta poco
            k *= k;
            double g[5] = { (gx * px + gy * py) * unit, (-gx * py + gy * px) * unit, gx, gy, 1 };
            for (int r = 0; r < 5; r++) {
                for (int c = r; c < 5; c++) A[r][c] += k * g[r] * g[c];
                A[r][5] += k * g[r] * e;
            }
            err += fabs(e);
            used++;
            double i0 = I[y * w + x];
            si += i0; sj += j; sii += i0 * i0; sjj += (double)j * j; sij += i0 * j;
        }
        if (used < 100) return 0;
        // quanto si somigliano davvero le due foto sovrapposte
        double vi = sii - si * si / used, vj = sjj - sj * sj / used;
        agree = vi > 1e-9 && vj > 1e-9 ? (float)fmax(0, (sij - si * sj / used) / sqrt(vi * vj)) : 0;
        for (int r = 0; r < 5; r++) for (int c = 0; c < r; c++) A[r][c] = A[c][r];
        for (int r = 0; r < 4; r++) A[r][r] = A[r][r] * 1.0001 + 1e-6;
        A[4][4] += 1e-6;
        if (!solve(A)) return 0;
        double d[5];
        for (int r = 0; r < 5; r++) d[r] = A[r][5] / A[r][r];
        q[0] += d[0] * unit; q[1] += d[1] * unit; q[2] += d[2]; q[3] += d[3];
        bias += d[4];
        scale = fmax(0.012, 1.5 * err / used);
        if (fabs(d[2]) + fabs(d[3]) < 0.004 && fabs(d[0]) + fabs(d[1]) < 0.004) break;
    }
    return agree;
}

// Nel livello più piccolo si prova ogni spostamento: così si recuperano anche gli scossoni
static void guess(const float *I, const float *J, int w, int h, double q[4]) {
    int rx = w / 3, ry = h / 3;
    double best = -2;
    for (int dy = -ry; dy <= ry; dy++) for (int dx = -rx; dx <= rx; dx++) {
        double si = 0, sj = 0, sii = 0, sjj = 0, sij = 0;
        int n = 0;
        for (int y = dy < 0 ? -dy : 0; y < h && y + dy < h; y++) for (int x = dx < 0 ? -dx : 0; x < w && x + dx < w; x++) {
            double a = I[y * w + x], b = J[(y + dy) * w + x + dx];
            si += a; sj += b; sii += a * a; sjj += b * b; sij += a * b;
            n++;
        }
        double vi = sii - si * si / n, vj = sjj - sj * sj / n;
        if (vi < 1e-9 || vj < 1e-9) continue;
        double r = (sij - si * sj / n) / sqrt(vi * vj) - 0.0006 * (abs(dx) + abs(dy));
        if (r > best) { best = r; q[2] = dx; q[3] = dy; }
    }
}

static float descend(float **A, float **B, const int *w, const int *h, int levels, double q[4]) {
    float sure = 0;
    for (int i = levels - 1; i >= 0; i--) {
        sure = refine(A[i], B[i], w[i], h[i], q, i == 0 ? 6 : 14);
        if (i > 0) { q[2] = q[2] * w[i - 1] / w[i]; q[3] = q[3] * h[i - 1] / h[i]; }
    }
    return sure;
}

float lv_motion(const float *before, const float *after, int w, int h, float out[4]) {
    memset(out, 0, sizeof(float) * 4);
    if (w < 32 || h < 32) return 0;
    int lw[5] = { w }, lh[5] = { h }, levels = 1;
    size_t total = (size_t)w * h;
    while (levels < 5 && lw[levels - 1] / 2 >= 24 && lh[levels - 1] / 2 >= 24) {
        lw[levels] = lw[levels - 1] / 2;
        lh[levels] = lh[levels - 1] / 2;
        total += (size_t)lw[levels] * lh[levels];
        levels++;
    }
    float *mem = malloc(sizeof(float) * (total * 2 + (size_t)w * h));
    if (!mem) return 0;
    float *t = mem + total * 2, *A[5] = {0}, *B[5] = {0}, *p = mem;
    for (int i = 0; i < levels; i++) {
        A[i] = p; p += (size_t)lw[i] * lh[i];
        B[i] = p; p += (size_t)lw[i] * lh[i];
    }
    smooth(before, A[0], t, w, h);
    smooth(after, B[0], t, w, h);
    double texture = 0;
    for (int i = 1; i < levels; i++) {
        half(A[i - 1], lw[i - 1], lh[i - 1], A[i]);
        half(B[i - 1], lw[i - 1], lh[i - 1], B[i]);
    }
    for (int y = 1; y < h - 1; y++) for (int x = 1; x < w - 1; x++) texture += fabsf(A[0][y * w + x + 1] - A[0][y * w + x - 1]);
    texture /= (double)w * h;
    // si parte da "quasi fermo". Solo se non convince si cerca lontano, e si accetta se è molto meglio:
    // un filare o una ringhiera somigliano a se stessi anche spostati di un passo
    double q[4] = {0}, far[4] = {0};
    float sure = descend(A, B, lw, lh, levels, q);
    if (sure < 0.93f) {
        guess(A[levels - 1], B[levels - 1], lw[levels - 1], lh[levels - 1], far);
        float other = descend(A, B, lw, lh, levels, far);
        if (other > sure + 0.08f) { sure = other; memcpy(q, far, sizeof q); }
    }
    free(mem);
    double s = hypot(1 + q[0], q[1]);
    if (!(s > 0.5 && s < 2) || fabs(q[2]) > w * 0.5 || fabs(q[3]) > h * 0.5 || texture < 0.0008) return 0;
    out[0] = (float)q[2];
    out[1] = (float)q[3];
    out[2] = (float)atan2(q[1], 1 + q[0]);
    out[3] = (float)log(s);
    return sure;
}
