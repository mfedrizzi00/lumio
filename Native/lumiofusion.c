#include "include/lumiofusion.h"
#include <math.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// MARK: lavoro in parallelo per righe

typedef void (*rows_fn)(void *ctx, int from, int to);
typedef struct { rows_fn fn; void *ctx; int from, to; } job;

static void *run_job(void *p) {
    job *j = (job *)p;
    j->fn(j->ctx, j->from, j->to);
    return NULL;
}

static void parallel(int rows, long work, rows_fn fn, void *ctx) {
    long cpu = sysconf(_SC_NPROCESSORS_ONLN);
    int n = cpu < 1 ? 1 : cpu > 6 ? 6 : (int)cpu;
    if (n > rows) n = rows;
    if (work < 60000 || n < 2) { fn(ctx, 0, rows); return; }
    pthread_t threads[6];
    job jobs[6];
    int started[6] = {0};
    for (int i = 0; i < n; i++) {
        jobs[i] = (job){fn, ctx, (int)((long)rows * i / n), (int)((long)rows * (i + 1) / n)};
        if (i > 0) started[i] = pthread_create(&threads[i], NULL, run_job, &jobs[i]) == 0;
    }
    run_job(&jobs[0]);
    for (int i = 1; i < n; i++) {
        if (started[i]) pthread_join(threads[i], NULL); else run_job(&jobs[i]);
    }
}

static inline int clampi(int v, int lo, int hi) { return v < lo ? lo : v > hi ? hi : v; }
static inline float clampf(float v, float lo, float hi) { return v < lo ? lo : v > hi ? hi : v; }
static inline float step3(float a, float b, float v) {
    float t = clampf((v - a) / (b - a), 0, 1);
    return t * t * (3 - 2 * t);
}

// MARK: operazioni di base

void lf_gray(const float *rgb, int count, float *out) {
    for (int i = 0; i < count; i++) out[i] = 0.25f * rgb[i * 3] + 0.65f * rgb[i * 3 + 1] + 0.10f * rgb[i * 3 + 2];
}

typedef struct { const float *src; float *dst; int w, h, c, dw, dh; } reduce_ctx;
static void reduce_rows(void *p, int from, int to) {
    reduce_ctx *k = (reduce_ctx *)p;
    for (int y = from; y < to; y++) {
        int y0 = (int)((long)y * k->h / k->dh), y1 = (int)((long)(y + 1) * k->h / k->dh);
        if (y1 <= y0) y1 = y0 + 1;
        for (int x = 0; x < k->dw; x++) {
            int x0 = (int)((long)x * k->w / k->dw), x1 = (int)((long)(x + 1) * k->w / k->dw);
            if (x1 <= x0) x1 = x0 + 1;
            for (int c = 0; c < k->c; c++) {
                float s = 0;
                for (int yy = y0; yy < y1; yy++) {
                    const float *row = k->src + ((long)yy * k->w + x0) * k->c + c;
                    for (int xx = x0; xx < x1; xx++, row += k->c) s += *row;
                }
                k->dst[((long)y * k->dw + x) * k->c + c] = s / (float)((y1 - y0) * (x1 - x0));
            }
        }
    }
}

void lf_reduce(const float *src, int w, int h, int channels, float *dst, int dw, int dh) {
    reduce_ctx k = {src, dst, w, h, channels, dw, dh};
    parallel(dh, (long)w * h, reduce_rows, &k);
}

typedef struct { const float *src; float *dst; int w, h, r; const float *kernel; } blur_ctx;
static void blur_x(void *p, int from, int to) {
    blur_ctx *k = (blur_ctx *)p;
    for (int y = from; y < to; y++) {
        const float *s = k->src + (long)y * k->w;
        float *d = k->dst + (long)y * k->w;
        for (int x = 0; x < k->w; x++) {
            float v = 0;
            if (x >= k->r && x < k->w - k->r) for (int i = -k->r; i <= k->r; i++) v += k->kernel[i + k->r] * s[x + i];
            else for (int i = -k->r; i <= k->r; i++) v += k->kernel[i + k->r] * s[clampi(x + i, 0, k->w - 1)];
            d[x] = v;
        }
    }
}
static void blur_y(void *p, int from, int to) {
    blur_ctx *k = (blur_ctx *)p;
    for (int y = from; y < to; y++) {
        float *d = k->dst + (long)y * k->w;
        memset(d, 0, sizeof(float) * (size_t)k->w);
        for (int i = -k->r; i <= k->r; i++) {
            const float *s = k->src + (long)clampi(y + i, 0, k->h - 1) * k->w;
            float a = k->kernel[i + k->r];
            for (int x = 0; x < k->w; x++) d[x] += a * s[x];
        }
    }
}

void lf_blur(const float *src, float *dst, int w, int h, float sigma) {
    int r = (int)ceilf(sigma * 2.5f);
    if (r < 1) { if (dst != src) memcpy(dst, src, sizeof(float) * (size_t)w * h); return; }
    float *kernel = malloc(sizeof(float) * (size_t)(2 * r + 1)), *mid = malloc(sizeof(float) * (size_t)w * h);
    if (!kernel || !mid) { free(kernel); free(mid); if (dst != src) memcpy(dst, src, sizeof(float) * (size_t)w * h); return; }
    float sum = 0;
    for (int i = -r; i <= r; i++) sum += kernel[i + r] = expf(-0.5f * i * i / (sigma * sigma));
    for (int i = 0; i <= 2 * r; i++) kernel[i] /= sum;
    blur_ctx a = {src, mid, w, h, r, kernel}, b = {mid, dst, w, h, r, kernel};
    parallel(h, (long)w * h * r, blur_x, &a);
    parallel(h, (long)w * h * r, blur_y, &b);
    free(kernel);
    free(mid);
}

// lettura bilineare di una mappa piccola alla posizione di un'immagine grande
static inline float sample_map(const float *m, int mw, int mh, float x, float y) {
    x = clampf(x, 0, (float)(mw - 1));
    y = clampf(y, 0, (float)(mh - 1));
    int x0 = (int)x, y0 = (int)y, x1 = x0 + 1 < mw ? x0 + 1 : x0, y1 = y0 + 1 < mh ? y0 + 1 : y0;
    float fx = x - x0, fy = y - y0;
    float a = m[y0 * mw + x0] * (1 - fx) + m[y0 * mw + x1] * fx, b = m[y1 * mw + x0] * (1 - fx) + m[y1 * mw + x1] * fx;
    return a * (1 - fy) + b * fy;
}

// MARK: ridisegno

static inline void cubic(float t, float w[4]) {
    // Catmull-Rom: non ammorbidisce i dettagli come la bilineare
    float t2 = t * t, t3 = t2 * t;
    w[0] = 0.5f * (-t3 + 2 * t2 - t);
    w[1] = 0.5f * (3 * t3 - 5 * t2 + 2);
    w[2] = 0.5f * (-3 * t3 + 4 * t2 + t);
    w[3] = 0.5f * (t3 - t2);
}

typedef struct { const float *src; int sw, sh, c; const double *H; float *dst; int dw, dh; } warp_ctx;
static void warp_rows(void *p, int from, int to) {
    warp_ctx *k = (warp_ctx *)p;
    const double *H = k->H;
    for (int y = from; y < to; y++) {
        float *d = k->dst + (long)y * k->dw * k->c;
        for (int x = 0; x < k->dw; x++, d += k->c) {
            double z = H[6] * x + H[7] * y + H[8];
            double u = (H[0] * x + H[1] * y + H[2]) / z, v = (H[3] * x + H[4] * y + H[5]) / z;
            u = u < 0 ? 0 : u > k->sw - 1 ? k->sw - 1 : u;
            v = v < 0 ? 0 : v > k->sh - 1 ? k->sh - 1 : v;
            int iu = (int)u, iv = (int)v;
            float wx[4], wy[4];
            cubic((float)(u - iu), wx);
            cubic((float)(v - iv), wy);
            for (int c = 0; c < k->c; c++) d[c] = 0;
            for (int j = 0; j < 4; j++) {
                const float *row = k->src + (long)clampi(iv + j - 1, 0, k->sh - 1) * k->sw * k->c;
                for (int i = 0; i < 4; i++) {
                    const float *s = row + (long)clampi(iu + i - 1, 0, k->sw - 1) * k->c;
                    float a = wx[i] * wy[j];
                    for (int c = 0; c < k->c; c++) d[c] += a * s[c];
                }
            }
            for (int c = 0; c < k->c; c++) d[c] = clampf(d[c], 0, 1);
        }
    }
}

void lf_warp(const float *src, int sw, int sh, int channels, const double H[9], float *dst, int dw, int dh) {
    warp_ctx k = {src, sw, sh, channels, H, dst, dw, dh};
    parallel(dh, (long)dw * dh * 4, warp_rows, &k);
}

// MARK: allineamento

// Struttura locale, indipendente da esposizione e contrasto. mask = 0 dove è bruciato o nero
static int features(const float *g, int w, int h, float *f, float *mask) {
    size_t n = (size_t)w * h;
    float *l = malloc(n * 4), *m = malloc(n * 4), *q = malloc(n * 4);
    if (!l || !m || !q) { free(l); free(m); free(q); return 0; }
    for (size_t i = 0; i < n; i++) l[i] = logf(g[i] + 0.03f);
    lf_blur(l, l, w, h, 0.9f);
    float s = fmaxf(2.0f, 0.035f * (w > h ? w : h));
    lf_blur(l, m, w, h, s);
    for (size_t i = 0; i < n; i++) { f[i] = l[i] - m[i]; q[i] = f[i] * f[i]; }
    lf_blur(q, q, w, h, s);
    for (size_t i = 0; i < n; i++) {
        f[i] = clampf(f[i] / (sqrtf(fmaxf(q[i], 0)) + 0.04f), -3, 3);
        mask[i] = step3(0.008f, 0.03f, g[i]) * (1 - step3(0.95f, 0.985f, g[i]));
    }
    free(l); free(m); free(q);
    return 1;
}

static inline int bilinear(const float *m, int w, int h, double x, double y, float *out) {
    if (x < 0 || y < 0 || x > w - 1.001 || y > h - 1.001) return 0;
    int i = (int)x, j = (int)y;
    float fx = (float)(x - i), fy = (float)(y - j);
    const float *p = m + (long)j * w + i;
    *out = (p[0] * (1 - fx) + p[1] * fx) * (1 - fy) + (p[w] * (1 - fx) + p[w + 1] * fx) * fy;
    return 1;
}

static int solve(double *A, double *b, int n) {
    for (int i = 0; i < n; i++) {
        int p = i;
        for (int r = i + 1; r < n; r++) if (fabs(A[r * n + i]) > fabs(A[p * n + i])) p = r;
        if (fabs(A[p * n + i]) < 1e-12) return 0;
        if (p != i) {
            for (int c = 0; c < n; c++) { double t = A[i * n + c]; A[i * n + c] = A[p * n + c]; A[p * n + c] = t; }
            double t = b[i]; b[i] = b[p]; b[p] = t;
        }
        for (int r = i + 1; r < n; r++) {
            double k = A[r * n + i] / A[i * n + i];
            for (int c = i; c < n; c++) A[r * n + c] -= k * A[i * n + c];
            b[r] -= k * b[i];
        }
    }
    for (int i = n - 1; i >= 0; i--) {
        for (int c = i + 1; c < n; c++) b[i] -= A[i * n + c] * b[c];
        b[i] /= A[i * n + i];
    }
    return 1;
}

static void mul(const double *a, const double *b, double *o) {
    double t[9];
    for (int i = 0; i < 3; i++) for (int j = 0; j < 3; j++)
        t[i * 3 + j] = a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j];
    for (int i = 0; i < 9; i++) o[i] = t[i] / t[8];
}

// correlazione tra le strutture sovrapposte
static float agreement(const float *T, const float *Tm, const float *I, const float *Im, int w, int h, const double *H, float *overlap) {
    double ab = 0, aa = 0, bb = 0;
    long inside = 0;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        double z = H[6] * x + H[7] * y + H[8], u = (H[0] * x + H[1] * y + H[2]) / z, v = (H[3] * x + H[4] * y + H[5]) / z;
        float s, sm;
        if (!bilinear(I, w, h, u, v, &s) || !bilinear(Im, w, h, u, v, &sm)) continue;
        inside++;
        float t = T[(long)y * w + x], k = sm * Tm[(long)y * w + x];
        ab += k * s * t; aa += k * s * s; bb += k * t * t;
    }
    if (overlap) *overlap = (float)inside / (float)((long)w * h);
    return aa > 0 && bb > 0 ? (float)(ab / sqrt(aa * bb)) : 0;
}

typedef struct { const float *T, *Tm, *I, *Im; int w, h, n; const double *H; double cx, cy, s; double A[6][64], b[6][8], cost[6], weight[6]; int rows; } gn_ctx;

static void gn_rows(void *p, int from, int to) {
    gn_ctx *k = (gn_ctx *)p;
    // ogni blocco di righe somma nel proprio posto
    int slot = clampi((int)(from * 6.0 / k->rows + 0.5), 0, 5);
    double *A = k->A[slot], *b = k->b[slot];
    int w = k->w, h = k->h, n = k->n;
    const double *H = k->H;
    for (int y = from; y < to; y++) for (int x = 0; x < w; x++) {
        float tm = k->Tm[(long)y * w + x];
        if (tm < 0.05f) continue;
        double z = H[6] * x + H[7] * y + H[8], u = (H[0] * x + H[1] * y + H[2]) / z, v = (H[3] * x + H[4] * y + H[5]) / z;
        float s, sm, l, r, a, d;
        if (!bilinear(k->I, w, h, u, v, &s) || !bilinear(k->Im, w, h, u, v, &sm)) continue;
        if (!bilinear(k->I, w, h, u - 0.5, v, &l) || !bilinear(k->I, w, h, u + 0.5, v, &r)) continue;
        if (!bilinear(k->I, w, h, u, v - 0.5, &a) || !bilinear(k->I, w, h, u, v + 0.5, &d)) continue;
        float e = k->T[(long)y * w + x] - s;
        // gli scostamenti grandi (movimento, sfocato) contano poco
        double q = tm * sm / (1 + (e / 0.6) * (e / 0.6));
        // gradiente rispetto alla posizione nel riferimento, attraverso H
        double gu = r - l, gv = d - a;
        double gx = gu * (H[0] - u * H[6]) / z + gv * (H[3] - v * H[6]) / z;
        double gy = gu * (H[1] - u * H[7]) / z + gv * (H[4] - v * H[7]) / z;
        double X = (x - k->cx) / k->s, Y = (y - k->cy) / k->s;
        gx *= k->s; gy *= k->s;
        double J[8];
        if (n == 2) { J[0] = gx; J[1] = gy; }
        else if (n == 4) { J[0] = gx; J[1] = gy; J[2] = gx * X + gy * Y; J[3] = -gx * Y + gy * X; }
        else {
            J[0] = gx; J[1] = gy; J[2] = gx * X; J[3] = gx * Y; J[4] = gy * X; J[5] = gy * Y;
            double c = gx * X + gy * Y;
            J[6] = -c * X; J[7] = -c * Y;
        }
        for (int i = 0; i < n; i++) {
            for (int j = i; j < n; j++) A[i * n + j] += q * J[i] * J[j];
            b[i] += q * J[i] * e;
        }
        k->cost[slot] += q * e * e;
        k->weight[slot] += q;
    }
}

static void refine(const float *T, const float *Tm, const float *I, const float *Im, int w, int h, int n, int rounds, double *H) {
    gn_ctx *k = malloc(sizeof(gn_ctx));
    if (!k) return;
    for (int round = 0; round < rounds; round++) {
        memset(k, 0, sizeof *k);
        k->T = T; k->Tm = Tm; k->I = I; k->Im = Im;
        k->w = w; k->h = h; k->n = n; k->H = H; k->rows = h;
        k->cx = w / 2.0; k->cy = h / 2.0; k->s = (w > h ? w : h) / 2.0;
        parallel(h, (long)w * h * 8, gn_rows, k);
        double A[64] = {0}, b[8] = {0};
        for (int s = 0; s < 6; s++) {
            for (int i = 0; i < n * n; i++) A[i] += k->A[s][i];
            for (int i = 0; i < n; i++) b[i] += k->b[s][i];
        }
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < i; j++) A[i * n + j] = A[j * n + i];
        }
        double trace = 0;
        for (int i = 0; i < n; i++) trace += A[i * n + i];
        if (trace <= 0) break;
        for (int i = 0; i < n; i++) A[i * n + i] += trace / n * 1e-4 + 1e-9;
        if (!solve(A, b, n)) break;
        double D[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
        if (n == 2) { D[2] = b[0]; D[5] = b[1]; }
        else if (n == 4) { D[0] = D[4] = 1 + b[2]; D[1] = -b[3]; D[3] = b[3]; D[2] = b[0]; D[5] = b[1]; }
        else { D[2] = b[0]; D[5] = b[1]; D[0] = 1 + b[2]; D[1] = b[3]; D[3] = b[4]; D[4] = 1 + b[5]; D[6] = b[6]; D[7] = b[7]; }
        double size = 0;
        for (int i = 0; i < n; i++) size = fmax(size, fabs(b[i]));
        if (!(size < 0.5)) break;           // passo assurdo: ci si ferma
        // dalle coordinate centrate ai pixel
        double N[9] = {1 / k->s, 0, -k->cx / k->s, 0, 1 / k->s, -k->cy / k->s, 0, 0, 1};
        double M[9] = {k->s, 0, k->cx, 0, k->s, k->cy, 0, 0, 1}, t[9];
        mul(M, D, t);
        mul(t, N, t);
        mul(H, t, H);
        if (size * k->s < 0.004) break;
    }
    free(k);
}

float lf_align(const float *reference, const float *moving, int w, int h, double H[9], float *overlap) {
    double best[9] = {1, 0, 0, 0, 1, 0, 0, 0, 1};
    memcpy(H, best, sizeof best);
    if (overlap) *overlap = 1;
    if (w < 32 || h < 32) return 0;
    int levels = 1;
    while (((w > h ? w : h) >> levels) >= 48 && ((w < h ? w : h) >> levels) >= 24 && levels < 8) levels++;
    float quality = 0;
    int pw = 0, ph = 0;
    for (int level = levels - 1; level >= 0; level--) {
        int lw = w >> level, lh = h >> level;
        size_t n = (size_t)lw * lh;
        float *buffer = malloc(n * 4 * 6);
        if (!buffer) return 0;
        float *a = buffer, *b = a + n, *T = b + n, *Tm = T + n, *I = Tm + n, *Im = I + n;
        lf_reduce(reference, w, h, 1, a, lw, lh);
        lf_reduce(moving, w, h, 1, b, lw, lh);
        if (!features(a, lw, lh, T, Tm) || !features(b, lw, lh, I, Im)) { free(buffer); return 0; }
        if (pw == 0) {
            // livello più piccolo: si provano tutti gli spostamenti fino a un quarto della foto
            float top = -1;
            int rx = lw / 4, ry = lh / 4;
            for (int dy = -ry; dy <= ry; dy++) for (int dx = -rx; dx <= rx; dx++) {
                double t[9] = {1, 0, dx, 0, 1, dy, 0, 0, 1};
                float o, c = agreement(T, Tm, I, Im, lw, lh, t, &o) * (0.75f + 0.25f * o);
                if (c > top) { top = c; memcpy(best, t, sizeof t); }
            }
        } else {
            double sx = (double)lw / pw, sy = (double)lh / ph;
            // stesso movimento, in pixel di questo livello (con i centri dei pixel allineati)
            double up[9] = {sx, 0, 0.5 * sx - 0.5, 0, sy, 0.5 * sy - 0.5, 0, 0, 1};
            double down[9] = {1 / sx, 0, 0.5 / sx - 0.5, 0, 1 / sy, 0.5 / sy - 0.5, 0, 0, 1};
            mul(up, best, best);
            mul(best, down, best);
        }
        int big = lw > lh ? lw : lh;
        double before[9];
        memcpy(before, best, sizeof best);
        float was = agreement(T, Tm, I, Im, lw, lh, best, NULL);
        if (big < 100) refine(T, Tm, I, Im, lw, lh, 2, 10, best);
        refine(T, Tm, I, Im, lw, lh, 4, 15, best);
        if (big >= 200) {
            double similar[9];
            memcpy(similar, best, sizeof best);
            float s = agreement(T, Tm, I, Im, lw, lh, best, NULL);
            refine(T, Tm, I, Im, lw, lh, 8, 12, best);
            // la prospettiva si tiene solo se serve davvero
            if (agreement(T, Tm, I, Im, lw, lh, best, NULL) < s + 0.0005f) memcpy(best, similar, sizeof best);
        }
        float now = agreement(T, Tm, I, Im, lw, lh, best, overlap);
        if (now < was) { memcpy(best, before, sizeof best); now = agreement(T, Tm, I, Im, lw, lh, best, overlap); }
        if (big >= 90 && big < 400) quality = fmaxf(quality, now);
        pw = lw; ph = lh;
        free(buffer);
    }
    memcpy(H, best, sizeof best);
    return clampf(quality, 0, 1);
}

// MARK: nitidezza

typedef struct { const float *g; int w, h; float *map; int mw, mh; } sharp_ctx;
static void sharp_rows(void *p, int from, int to) {
    sharp_ctx *k = (sharp_ctx *)p;
    int w = k->w, h = k->h;
    for (int my = from; my < to; my++) {
        int y0 = clampi((int)((long)my * h / k->mh), 1, h - 2), y1 = clampi((int)((long)(my + 1) * h / k->mh), y0 + 1, h - 1);
        for (int mx = 0; mx < k->mw; mx++) {
            int x0 = clampi((int)((long)mx * w / k->mw), 1, w - 2), x1 = clampi((int)((long)(mx + 1) * w / k->mw), x0 + 1, w - 1);
            float s = 0;
            for (int y = y0; y < y1; y++) for (int x = x0; x < x1; x++) {
                const float *c = k->g + (long)y * w + x;
                // laplaciano "modificato": le due direzioni non si annullano a vicenda
                s += fabsf(2 * c[0] - c[-1] - c[1]) + fabsf(2 * c[0] - c[-w] - c[w]);
            }
            k->map[(long)my * k->mw + mx] = s / (float)((y1 - y0) * (x1 - x0));
        }
    }
}

void lf_sharpness(const float *gray, int w, int h, float *map, int mw, int mh) {
    sharp_ctx k = {gray, w, h, map, mw, mh};
    parallel(mh, (long)w * h * 2, sharp_rows, &k);
}

static int compare(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return x < y ? -1 : x > y;
}

void lf_focus_weights(const float *sharp, int n, int mw, int mh, float smooth, float *weights, float *confidence) {
    size_t c = (size_t)mw * mh;
    float *t = calloc(c, 4), *near = calloc(c, 4), *best = calloc(c, 4), *total = calloc(c, 4);
    if (!t || !near || !best || !total) { free(t); free(near); free(best); free(total); for (size_t i = 0; i < c * n; i++) weights[i] = 1.0f / n; return; }
    float unit = (mw > mh ? mw : mh) / 1000.0f;
    for (int k = 0; k < n; k++) {
        const float *s = sharp + c * k;
        float *w = weights + c * k;
        // il rumore di fondo non è nitidezza: si toglie il livello delle zone lisce
        memcpy(t, s, c * 4);
        qsort(t, c, 4, compare);
        float floor = t[c / 20];
        for (size_t i = 0; i < c; i++) t[i] = fmaxf(0, s[i] - floor);
        // il dettaglio vicino decide; dove non ce n'è, decide quello più lontano
        lf_blur(t, w, mw, mh, fmaxf(1.0f, 2.2f * unit));
        lf_blur(t, near, mw, mh, fmaxf(2.5f, 8 * unit));
        for (size_t i = 0; i < c; i++) w[i] += 0.12f * near[i];
        lf_blur(t, near, mw, mh, fmaxf(8, 32 * unit));
        for (size_t i = 0; i < c; i++) { w[i] += 0.02f * near[i] + 1e-7f; best[i] = fmaxf(best[i], w[i]); total[i] += w[i]; }
    }
    float power = 14 - 10 * clampf(smooth, 0, 1);
    for (int k = 0; k < n; k++) {
        float *w = weights + c * k;
        for (size_t i = 0; i < c; i++) w[i] = powf(w[i] / best[i], power);
        lf_blur(w, w, mw, mh, fmaxf(0.6f, (0.8f + 5 * clampf(smooth, 0, 1)) * unit));
    }
    // zone lisce: nessuna foto vince davvero, e scegliere a caso darebbe una mappa a macchie.
    // Lì si prende la scelta delle zone sicure più vicine
    float *sure = t, *spread = near;
    for (size_t i = 0; i < c; i++) sure[i] = n > 1 ? step3(1.12f, 1.0f + 0.35f * fminf(n - 1, 3), best[i] / (total[i] / n)) : 1;
    lf_blur(sure, sure, mw, mh, fmaxf(1, 2 * unit));
    float wide = fmaxf(6, 45 * unit);
    lf_blur(sure, spread, mw, mh, wide);
    float *part = best;     // non serve più: si riusa la memoria
    for (int k = 0; k < n; k++) {
        float *w = weights + c * k;
        for (size_t i = 0; i < c; i++) part[i] = w[i] * sure[i];
        lf_blur(part, part, mw, mh, wide);
        for (size_t i = 0; i < c; i++) w[i] = sure[i] * w[i] + (1 - sure[i]) * (part[i] + 1e-4f / n) / (spread[i] + 1e-4f);
    }
    for (size_t i = 0; i < c; i++) {
        float sum = 0;
        for (int k = 0; k < n; k++) sum += weights[c * k + i];
        for (int k = 0; k < n; k++) weights[c * k + i] /= sum;
        if (confidence) confidence[i] = sure[i];
    }
    free(total);
    free(t); free(near); free(best);
}

// MARK: HDR

void lf_exposure_lut(const float *reference, const float *frame, int count, float *lut) {
    // la distribuzione dei toni dice come un valore del riferimento appare in questa foto
    for (int c = 0; c < 3; c++) {
        double a[256] = {0}, b[256] = {0};
        for (int i = 0; i < count; i++) {
            a[clampi((int)(reference[i * 3 + c] * 255 + 0.5f), 0, 255)]++;
            b[clampi((int)(frame[i * 3 + c] * 255 + 0.5f), 0, 255)]++;
        }
        double ca = 0, cb = 0;
        int j = 0;
        for (int v = 0; v < 256; v++) {
            double middle = ca + a[v] / 2;
            ca += a[v];
            while (j < 255 && cb + b[j] <= middle) cb += b[j++];
            double part = b[j] > 0 ? (middle - cb) / b[j] : 0.5;
            lut[c * 256 + v] = clampf((float)((j - 0.5 + part) / 255), 0, 1);
        }
        float *l = lut + c * 256, soft[256];
        for (int v = 0; v < 256; v++) {
            float s = 0;
            for (int d = -4; d <= 4; d++) s += l[clampi(v + d, 0, 255)];
            soft[v] = s / 9;
        }
        memcpy(l, soft, sizeof soft);
    }
}

static inline float look(const float *l, float v) {
    float p = clampf(v, 0, 1) * 255;
    int i = (int)p;
    if (i > 254) i = 254;
    return l[i] + (l[i + 1] - l[i]) * (p - i);
}

void lf_motion(const float *reference, const float *frame, int w, int h, const float *lut, float strength, float *mask) {
    size_t n = (size_t)w * h;
    memset(mask, 0, n * 4);
    if (strength <= 0) return;
    float *d = malloc(n * 4);
    if (!d) return;
    for (size_t i = 0; i < n; i++) {
        float worst = 0;
        for (int c = 0; c < 3; c++) {
            float r = reference[i * 3 + c], want = look(lut + c * 256, r), have = frame[i * 3 + c];
            // se il riferimento è bruciato o nero non può prevedere nulla: lì il recupero è lecito,
            // purché la foto sia dalla parte giusta
            float known = step3(0.02f, 0.06f, r) * (1 - step3(0.93f, 0.98f, r));
            float slope = (look(lut + c * 256, r + 0.012f) - look(lut + c * 256, r - 0.012f)) / 0.024f;
            float e = fabsf(have - want) / (0.055f + 0.03f * fminf(slope, 6));
            worst = fmaxf(worst, e * known);
        }
        d[i] = worst;
    }
    float unit = (w > h ? w : h) / 1000.0f;
    // un pixel isolato è rumore o un bordo: conta una zona
    lf_blur(d, d, w, h, fmaxf(1.2f, 2.5f * unit));
    float limit = 1.9f - 1.3f * clampf(strength, 0, 1);
    for (size_t i = 0; i < n; i++) d[i] = step3(limit * 0.75f, limit * 1.25f, d[i]);
    // si allarga un po': i contorni del soggetto mosso sono sfumati
    lf_blur(d, mask, w, h, fmaxf(2, 6 * unit));
    for (size_t i = 0; i < n; i++) mask[i] = step3(0.08f, 0.35f, mask[i]);
    lf_blur(mask, mask, w, h, fmaxf(1, 2 * unit));
    free(d);
}

typedef struct { float *f; const float *r; int w, h; const float *lut, *mask; int mw, mh; } swap_ctx;
static void swap_rows(void *p, int from, int to) {
    swap_ctx *k = (swap_ctx *)p;
    for (int y = from; y < to; y++) for (int x = 0; x < k->w; x++) {
        float m = sample_map(k->mask, k->mw, k->mh, (x + 0.5f) * k->mw / k->w - 0.5f, (y + 0.5f) * k->mh / k->h - 0.5f);
        if (m < 0.004f) continue;
        long i = ((long)y * k->w + x) * 3;
        for (int c = 0; c < 3; c++) k->f[i + c] += m * (look(k->lut + c * 256, k->r[i + c]) - k->f[i + c]);
    }
}

void lf_replace_motion(float *frame, const float *reference, int w, int h, const float *lut, const float *mask, int mw, int mh) {
    swap_ctx k = {frame, reference, w, h, lut, mask, mw, mh};
    parallel(h, (long)w * h * 2, swap_rows, &k);
}

void lf_exposure_weights(const float *frames, int n, int w, int h, int reference, float shadows, float highlights, float *weights) {
    size_t c = (size_t)w * h;
    float *base = malloc(c * 4), *g = malloc(c * 4);
    if (!base || !g) { free(base); free(g); for (size_t i = 0; i < c * n; i++) weights[i] = 1.0f / n; return; }
    float unit = (w > h ? w : h) / 1000.0f;
    // zone chiare e scure della scena, non del singolo pixel
    lf_gray(frames + c * 3 * reference, (int)c, base);
    lf_blur(base, base, w, h, fmaxf(3, 40 * unit));
    for (int k = 0; k < n; k++) {
        const float *f = frames + c * 3 * k;
        float *out = weights + c * k;
        lf_gray(f, (int)c, g);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            size_t i = (size_t)y * w + x;
            const float *p = f + i * 3;
            float hi = fmaxf(p[0], fmaxf(p[1], p[2])), lo = fminf(p[0], fminf(p[1], p[2]));
            float target = 0.5f - 0.24f * highlights * step3(0.15f, 1.0f, base[i]) + 0.24f * shadows * (1 - step3(0.05f, 0.7f, base[i]));
            float e = (g[i] - target) / 0.2f;
            float expose = expf(-0.5f * e * e);
            // un canale bruciato o vuoto non porta informazione
            float useful = (1 - 0.995f * step3(0.94f, 0.995f, hi)) * (0.03f + 0.97f * step3(0.0f, 0.05f, hi));
            float l = g[y * w + clampi(x - 1, 0, w - 1)], r = g[y * w + clampi(x + 1, 0, w - 1)];
            float u = g[clampi(y - 1, 0, h - 1) * w + x], d = g[clampi(y + 1, 0, h - 1) * w + x];
            float detail = fabsf(4 * g[i] - l - r - u - d);
            out[i] = expose * useful * (0.15f + fminf(detail, 0.5f)) * (0.25f + (hi - lo)) + 1e-6f;
        }
    }
    for (size_t i = 0; i < c; i++) {
        float sum = 0;
        for (int k = 0; k < n; k++) sum += weights[c * k + i];
        for (int k = 0; k < n; k++) weights[c * k + i] /= sum;
    }
    free(base); free(g);
}

// MARK: piramidi

#define MAXLEVELS 12
struct lf_blend {
    int levels, w[MAXLEVELS], h[MAXLEVELS];
    float *sum[MAXLEVELS], *weight[MAXLEVELS];      // risultato in costruzione
    float *image[MAXLEVELS], *part[MAXLEVELS];      // foto di turno
};

// Riduzione 5x5 a passo 2, con i bordi ripetuti
typedef struct { const float *src; float *dst; int w, h, c, dw, dh; } level_ctx;
static const float K5[5] = {0.0625f, 0.25f, 0.375f, 0.25f, 0.0625f};
static void down_rows(void *p, int from, int to) {
    level_ctx *k = (level_ctx *)p;
    int c = k->c;
    float *line = malloc(sizeof(float) * (size_t)k->w * c);
    if (!line) return;
    for (int y = from; y < to; y++) {
        memset(line, 0, sizeof(float) * (size_t)k->w * c);
        for (int j = -2; j <= 2; j++) {
            const float *s = k->src + (long)clampi(2 * y + j, 0, k->h - 1) * k->w * c;
            float a = K5[j + 2];
            for (int i = 0; i < k->w * c; i++) line[i] += a * s[i];
        }
        float *d = k->dst + (long)y * k->dw * c;
        for (int x = 0; x < k->dw; x++) for (int q = 0; q < c; q++) {
            float v = 0;
            for (int j = -2; j <= 2; j++) v += K5[j + 2] * line[clampi(2 * x + j, 0, k->w - 1) * c + q];
            d[x * c + q] = v;
        }
    }
    free(line);
}

// Aggiunge (sign) a dst l'ingrandimento di src: i pixel nuovi sono medie pesate dei vicini
typedef struct { const float *src; float *dst; int w, h, c, dw, dh; float sign; } up_ctx;
static void up_rows(void *p, int from, int to) {
    up_ctx *k = (up_ctx *)p;
    int c = k->c;
    float *line = malloc(sizeof(float) * (size_t)k->w * c);
    if (!line) return;
    for (int y = from; y < to; y++) {
        int m = y >> 1;
        const float *a = k->src + (long)clampi(m - 1, 0, k->h - 1) * k->w * c, *b = k->src + (long)clampi(m, 0, k->h - 1) * k->w * c;
        const float *e = k->src + (long)clampi(m + 1, 0, k->h - 1) * k->w * c;
        if (y & 1) for (int i = 0; i < k->w * c; i++) line[i] = 0.5f * (b[i] + e[i]);
        else for (int i = 0; i < k->w * c; i++) line[i] = 0.125f * a[i] + 0.75f * b[i] + 0.125f * e[i];
        float *d = k->dst + (long)y * k->dw * c;
        for (int x = 0; x < k->dw; x++) {
            int n = x >> 1, l = clampi(n - 1, 0, k->w - 1) * c, r = clampi(n + 1, 0, k->w - 1) * c, o = clampi(n, 0, k->w - 1) * c;
            for (int q = 0; q < c; q++) {
                float v = x & 1 ? 0.5f * (line[o + q] + line[r + q]) : 0.125f * line[l + q] + 0.75f * line[o + q] + 0.125f * line[r + q];
                d[x * c + q] += k->sign * v;
            }
        }
    }
    free(line);
}

lf_blend *lf_blend_new(int w, int h) {
    lf_blend *b = calloc(1, sizeof(lf_blend));
    if (!b) return NULL;
    b->w[0] = w; b->h[0] = h;
    b->levels = 1;
    while (b->levels < MAXLEVELS && (b->w[b->levels - 1] < b->h[b->levels - 1] ? b->w[b->levels - 1] : b->h[b->levels - 1]) >= 16) {
        b->w[b->levels] = (b->w[b->levels - 1] + 1) / 2;
        b->h[b->levels] = (b->h[b->levels - 1] + 1) / 2;
        b->levels++;
    }
    for (int l = 0; l < b->levels; l++) {
        size_t n = (size_t)b->w[l] * b->h[l];
        b->sum[l] = calloc(n * 3, 4);
        b->weight[l] = calloc(n, 4);
        b->image[l] = malloc(n * 12);
        b->part[l] = malloc(n * 4);
        if (!b->sum[l] || !b->weight[l] || !b->image[l] || !b->part[l]) { lf_blend_free(b); return NULL; }
    }
    return b;
}

void lf_blend_free(lf_blend *b) {
    if (!b) return;
    for (int l = 0; l < MAXLEVELS; l++) { free(b->sum[l]); free(b->weight[l]); free(b->image[l]); free(b->part[l]); }
    free(b);
}

typedef struct { const float *m; int mw, mh; float *o; int w, h; } spread_ctx;
static void spread_rows(void *p, int from, int to) {
    spread_ctx *k = (spread_ctx *)p;
    for (int y = from; y < to; y++) for (int x = 0; x < k->w; x++)
        k->o[(long)y * k->w + x] = sample_map(k->m, k->mw, k->mh, (x + 0.5f) * k->mw / k->w - 0.5f, (y + 0.5f) * k->mh / k->h - 0.5f);
}

typedef struct { float *sum, *weight; const float *image, *part; int w; } add_ctx;
static void add_rows(void *p, int from, int to) {
    add_ctx *k = (add_ctx *)p;
    for (long i = (long)from * k->w; i < (long)to * k->w; i++) {
        float a = k->part[i];
        k->weight[i] += a;
        k->sum[i * 3] += a * k->image[i * 3];
        k->sum[i * 3 + 1] += a * k->image[i * 3 + 1];
        k->sum[i * 3 + 2] += a * k->image[i * 3 + 2];
    }
}

int lf_blend_add(lf_blend *b, const float *rgb, const float *weight, int mw, int mh) {
    size_t n = (size_t)b->w[0] * b->h[0];
    memcpy(b->image[0], rgb, n * 12);
    spread_ctx s = {weight, mw, mh, b->part[0], b->w[0], b->h[0]};
    parallel(b->h[0], (long)n * 2, spread_rows, &s);
    for (int l = 1; l < b->levels; l++) {
        level_ctx a = {b->image[l - 1], b->image[l], b->w[l - 1], b->h[l - 1], 3, b->w[l], b->h[l]};
        parallel(b->h[l], (long)b->w[l] * b->h[l] * 12, down_rows, &a);
        level_ctx c = {b->part[l - 1], b->part[l], b->w[l - 1], b->h[l - 1], 1, b->w[l], b->h[l]};
        parallel(b->h[l], (long)b->w[l] * b->h[l] * 4, down_rows, &c);
    }
    for (int l = 0; l < b->levels; l++) {
        if (l + 1 < b->levels) {
            // il dettaglio di questo livello = immagine meno la sua versione più grossolana
            up_ctx u = {b->image[l + 1], b->image[l], b->w[l + 1], b->h[l + 1], 3, b->w[l], b->h[l], -1};
            parallel(b->h[l], (long)b->w[l] * b->h[l] * 3, up_rows, &u);
        }
        add_ctx a = {b->sum[l], b->weight[l], b->image[l], b->part[l], b->w[l]};
        parallel(b->h[l], (long)b->w[l] * b->h[l], add_rows, &a);
    }
    return 1;
}

int lf_blend_finish(lf_blend *b, float *rgb) {
    for (int l = b->levels - 1; l >= 0; l--) {
        size_t n = (size_t)b->w[l] * b->h[l];
        for (size_t i = 0; i < n; i++) {
            float k = 1 / fmaxf(b->weight[l][i], 1e-8f);
            b->sum[l][i * 3] *= k; b->sum[l][i * 3 + 1] *= k; b->sum[l][i * 3 + 2] *= k;
            b->weight[l][i] = 1;
        }
        if (l + 1 < b->levels) {
            up_ctx u = {b->sum[l + 1], b->sum[l], b->w[l + 1], b->h[l + 1], 3, b->w[l], b->h[l], 1};
            parallel(b->h[l], (long)n * 3, up_rows, &u);
        }
    }
    size_t n = (size_t)b->w[0] * b->h[0] * 3;
    for (size_t i = 0; i < n; i++) rgb[i] = clampf(b->sum[0][i], 0, 1);
    return 1;
}
