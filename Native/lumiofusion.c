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

static int compare(const void *a, const void *b) {
    float x = *(const float *)a, y = *(const float *)b;
    return x < y ? -1 : x > y;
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

// MARK: rete di piccoli spostamenti

// Dopo l'allineamento generale restano 1-2 pixel: prospettiva vicina, obiettivo che respira, mano.
// Su una griglia di punti si misura lo spostamento locale che manca; dove non c'è nulla da seguire decide il vicinato
typedef struct { const float *T, *Tm, *I, *Im; int w, h, gw, gh, r; const float *dx0, *dy0; float *dx, *dy, *trust; float reach; } mesh_ctx;

static void mesh_rows(void *p, int from, int to) {
    mesh_ctx *k = (mesh_ctx *)p;
    int w = k->w, h = k->h, r = k->r;
    for (int gy = from; gy < to; gy++) for (int gx = 0; gx < k->gw; gx++) {
        int cx = (int)((gx + 0.5f) * w / k->gw), cy = (int)((gy + 0.5f) * h / k->gh), at = gy * k->gw + gx;
        double u = k->dx0[at], v = k->dy0[at], su = u, sv = v;
        double hxx = 0, hyy = 0, sab = 0, saa = 0, sbb = 0;
        for (int round = 0; round < 8; round++) {
            double xx = 1e-9, xy = 0, yy = 1e-9, bx = 0, by = 0;
            sab = saa = sbb = 0;
            for (int y = cy - r; y <= cy + r; y += 2) {
                if (y < 1 || y > h - 2) continue;
                for (int x = cx - r; x <= cx + r; x += 2) {
                    if (x < 1 || x > w - 2) continue;
                    float tm = k->Tm[(long)y * w + x], s, sm, a, b, c, d;
                    if (tm < 0.05f) continue;
                    double px = x + u, py = y + v;
                    if (!bilinear(k->I, w, h, px, py, &s) || !bilinear(k->Im, w, h, px, py, &sm)) continue;
                    if (!bilinear(k->I, w, h, px - 0.5, py, &a) || !bilinear(k->I, w, h, px + 0.5, py, &b)) continue;
                    if (!bilinear(k->I, w, h, px, py - 0.5, &c) || !bilinear(k->I, w, h, px, py + 0.5, &d)) continue;
                    float t = k->T[(long)y * w + x], e = t - s, gu = b - a, gv = d - c;
                    double fx = (x - cx) / (double)r, fy = (y - cy) / (double)r;
                    double q = tm * sm * (1 - fx * fx) * (1 - fy * fy) / (1 + (e / 0.6) * (e / 0.6));
                    xx += q * gu * gu; xy += q * gu * gv; yy += q * gv * gv;
                    bx += q * gu * e; by += q * gv * e;
                    sab += q * s * t; saa += q * s * s; sbb += q * t * t;
                }
            }
            hxx = xx; hyy = yy;
            double damp = 0.02 * (xx + yy) + 1e-6, a = xx + damp, b = yy + damp, det = a * b - xy * xy;
            if (det <= 0) break;
            double mx = (b * bx - xy * by) / det, my = (a * by - xy * bx) / det;
            double far = hypot(mx, my);
            if (far > 1.5) { mx *= 1.5 / far; my *= 1.5 / far; }
            u += mx; v += my;
            if (far < 0.01) break;
        }
        double alike = saa > 0 && sbb > 0 ? sab / sqrt(saa * sbb) : 0, texture = fmin(hxx, hyy);
        // troppo lontano, senza dettagli nelle due direzioni o poco somigliante: non ci si fida
        float good = step3(0.55f, 0.85f, (float)alike) * step3(0.5f, 6.0f, (float)texture) * (hypot(u - su, v - sv) < k->reach ? 1 : 0);
        k->dx[at] = good > 0 ? (float)u : 0;
        k->dy[at] = good > 0 ? (float)v : 0;
        k->trust[at] = good;
    }
}

// media dei vicini, ognuno per quanto è sicuro; chi si scosta troppo dal vicinato perde credito
static void mesh_smooth(float *dx, float *dy, float *trust, int gw, int gh) {
    int n = gw * gh;
    float *a = malloc(sizeof(float) * (size_t)n * 3);
    if (!a) return;
    for (int pass = 0; pass < 2; pass++) {
        for (int y = 0; y < gh; y++) for (int x = 0; x < gw; x++) {
            float vx[25], vy[25];
            int m = 0;
            for (int j = -2; j <= 2; j++) for (int i = -2; i <= 2; i++) {
                int X = x + i, Y = y + j;
                if (X < 0 || Y < 0 || X >= gw || Y >= gh || trust[Y * gw + X] < 0.3f) continue;
                vx[m] = dx[Y * gw + X]; vy[m++] = dy[Y * gw + X];
            }
            float keep = trust[y * gw + x];
            if (m >= 4) {
                qsort(vx, (size_t)m, 4, compare); qsort(vy, (size_t)m, 4, compare);
                float off = hypotf(dx[y * gw + x] - vx[m / 2], dy[y * gw + x] - vy[m / 2]);
                keep *= 1 - step3(0.8f, 2.5f, off);
            } else keep = 0;
            a[y * gw + x] = keep;
        }
        memcpy(trust, a, sizeof(float) * (size_t)n);
    }
    float *sx = a, *sy = a + n, *st = a + 2 * n;
    for (int i = 0; i < n; i++) { sx[i] = dx[i] * trust[i]; sy[i] = dy[i] * trust[i]; st[i] = trust[i]; }
    float *near = malloc(sizeof(float) * (size_t)n * 3), *wide = malloc(sizeof(float) * (size_t)n * 3);
    if (near && wide) {
        for (int c = 0; c < 3; c++) { lf_blur(a + n * c, near + n * c, gw, gh, 0.7f); lf_blur(a + n * c, wide + n * c, gw, gh, 2.5f); }
        for (int i = 0; i < n; i++) {
            // dove manca tutto lo spostamento torna a zero: vale l'allineamento generale
            float t = near[2 * n + i] + 0.15f * wide[2 * n + i] + 0.01f;
            dx[i] = (near[i] + 0.15f * wide[i]) / t;
            dy[i] = (near[n + i] + 0.15f * wide[n + i]) / t;
        }
    }
    free(near); free(wide); free(a);
}

int lf_mesh(const float *reference, const float *moving, int w, int h, int gw, int gh, float *dx, float *dy) {
    int cells = gw * gh;
    memset(dx, 0, sizeof(float) * (size_t)cells);
    memset(dy, 0, sizeof(float) * (size_t)cells);
    float *work = malloc(sizeof(float) * (size_t)cells * 3);
    if (!work) return 0;
    float *trust = work, *px = work + cells, *py = work + 2 * cells;
    int done = 0;
    // prima a mezza misura, per spostamenti fino a molti pixel, poi alla misura intera
    for (int level = 1; level >= 0; level--) {
        int lw = w >> level, lh = h >> level;
        size_t n = (size_t)lw * lh;
        float *b = malloc(n * 4 * 6);
        if (!b) break;
        float *a = b, *c = a + n, *T = c + n, *Tm = T + n, *I = Tm + n, *Im = I + n;
        lf_reduce(reference, w, h, 1, a, lw, lh);
        lf_reduce(moving, w, h, 1, c, lw, lh);
        if (features(a, lw, lh, T, Tm) && features(c, lw, lh, I, Im)) {
            if (level == 0) for (int i = 0; i < cells; i++) { dx[i] *= 2; dy[i] *= 2; }
            memcpy(px, dx, sizeof(float) * (size_t)cells);
            memcpy(py, dy, sizeof(float) * (size_t)cells);
            int r = (int)(0.9f * fmaxf((float)lw / gw, (float)lh / gh));
            mesh_ctx k = {T, Tm, I, Im, lw, lh, gw, gh, r < 8 ? 8 : r, px, py, dx, dy, trust, level ? 0.012f * (lw > lh ? lw : lh) : 3};
            parallel(gh, (long)n * 8, mesh_rows, &k);
            mesh_smooth(dx, dy, trust, gw, gh);
            done = 1;
        }
        free(b);
    }
    free(work);
    return done;
}

typedef struct { warp_ctx base; const float *dx, *dy; int gw, gh; float sx, sy; } warp_mesh_ctx;
static void warp_mesh_rows(void *p, int from, int to) {
    warp_mesh_ctx *m = (warp_mesh_ctx *)p;
    warp_ctx *k = &m->base;
    const double *H = k->H;
    for (int y = from; y < to; y++) {
        float *d = k->dst + (long)y * k->dw * k->c;
        float gy = (y + 0.5f) * m->gh / k->dh - 0.5f;
        for (int x = 0; x < k->dw; x++, d += k->c) {
            float gx = (x + 0.5f) * m->gw / k->dw - 0.5f;
            double X = x + m->sx * sample_map(m->dx, m->gw, m->gh, gx, gy), Y = y + m->sy * sample_map(m->dy, m->gw, m->gh, gx, gy);
            double z = H[6] * X + H[7] * Y + H[8];
            double u = (H[0] * X + H[1] * Y + H[2]) / z, v = (H[3] * X + H[4] * Y + H[5]) / z;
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

// dx, dy in parti della larghezza e dell'altezza
void lf_warp_mesh(const float *src, int sw, int sh, int channels, const double H[9], const float *dx, const float *dy, int gw, int gh, float *dst, int dw, int dh) {
    warp_mesh_ctx k = {{src, sw, sh, channels, H, dst, dw, dh}, dx, dy, gw, gh, (float)dw, (float)dh};
    parallel(dh, (long)dw * dh * 4, warp_mesh_rows, &k);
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

// dalla foto e dal peso alla loro versione sempre più piccola
static void descend(lf_blend *b) {
    for (int l = 1; l < b->levels; l++) {
        level_ctx a = {b->image[l - 1], b->image[l], b->w[l - 1], b->h[l - 1], 3, b->w[l], b->h[l]};
        parallel(b->h[l], (long)b->w[l] * b->h[l] * 12, down_rows, &a);
        level_ctx c = {b->part[l - 1], b->part[l], b->w[l - 1], b->h[l - 1], 1, b->w[l], b->h[l]};
        parallel(b->h[l], (long)b->w[l] * b->h[l] * 4, down_rows, &c);
    }
}

// il dettaglio di questo livello = immagine meno la sua versione più grossolana
static void detail(lf_blend *b, int l) {
    if (l + 1 >= b->levels) return;
    up_ctx u = {b->image[l + 1], b->image[l], b->w[l + 1], b->h[l + 1], 3, b->w[l], b->h[l], -1};
    parallel(b->h[l], (long)b->w[l] * b->h[l] * 3, up_rows, &u);
}

static void collect(lf_blend *b, int l) {
    add_ctx a = {b->sum[l], b->weight[l], b->image[l], b->part[l], b->w[l]};
    parallel(b->h[l], (long)b->w[l] * b->h[l], add_rows, &a);
}

static void gather(lf_blend *b, int l) {
    detail(b, l);
    collect(b, l);
}

static void build(lf_blend *b) {
    for (int l = b->levels - 1; l >= 0; l--) {
        size_t n = (size_t)b->w[l] * b->h[l];
        for (size_t i = 0; i < n; i++) {
            float k = 1 / fmaxf(b->weight[l][i], 1e-30f);
            b->sum[l][i * 3] *= k; b->sum[l][i * 3 + 1] *= k; b->sum[l][i * 3 + 2] *= k;
            b->weight[l][i] = 1;
        }
        if (l + 1 < b->levels) {
            up_ctx u = {b->sum[l + 1], b->sum[l], b->w[l + 1], b->h[l + 1], 3, b->w[l], b->h[l], 1};
            parallel(b->h[l], (long)n * 3, up_rows, &u);
        }
    }
}

int lf_blend_finish(lf_blend *b, float *rgb) {
    build(b);
    size_t n = (size_t)b->w[0] * b->h[0] * 3;
    for (size_t i = 0; i < n; i++) rgb[i] = clampf(b->sum[0][i], 0, 1);
    return 1;
}

// MARK: fuoco, scelto dettaglio per dettaglio

static inline float top3(const float *p) { return fmaxf(p[0], fmaxf(p[1], p[2])); }
static inline float gray3(const float *p) { return 0.25f * p[0] + 0.65f * p[1] + 0.10f * p[2]; }

// media 5x5 (o 3x3) dell'energia: un solo punto non decide
static void box_blur(float *a, float *tmp, int w, int h, int r) {
    float k = 1.0f / (2 * r + 1);
    for (int y = 0; y < h; y++) {
        const float *s = a + (long)y * w;
        float *d = tmp + (long)y * w, v = 0;
        for (int i = -r; i <= r; i++) v += s[clampi(i, 0, w - 1)];
        for (int x = 0; x < w; x++) { d[x] = v * k; v += s[clampi(x + r + 1, 0, w - 1)] - s[clampi(x - r, 0, w - 1)]; }
    }
    float *sum = calloc((size_t)w, sizeof(float));
    if (!sum) { memcpy(a, tmp, sizeof(float) * (size_t)w * h); return; }
    for (int i = -r; i <= r; i++) { const float *s = tmp + (long)clampi(i, 0, h - 1) * w; for (int x = 0; x < w; x++) sum[x] += s[x]; }
    for (int y = 0; y < h; y++) {
        float *d = a + (long)y * w;
        const float *in = tmp + (long)clampi(y + r + 1, 0, h - 1) * w, *out = tmp + (long)clampi(y - r, 0, h - 1) * w;
        for (int x = 0; x < w; x++) { d[x] = fmaxf(0, sum[x] * k); sum[x] += in[x] - out[x]; }
    }
    free(sum);
}

typedef struct { float *part; const float *energy, *painted; int w, h, mw, mh; float floor; } focus_ctx;
static void focus_rows(void *p, int from, int to) {
    focus_ctx *k = (focus_ctx *)p;
    for (int y = from; y < to; y++) for (int x = 0; x < k->w; x++) {
        long i = (long)y * k->w + x;
        float e = k->energy[i] + k->floor, a = k->part[i], hand = k->painted ? sample_map(k->painted, k->mw, k->mh, (x + 0.5f) * k->mw / k->w - 0.5f, (y + 0.5f) * k->mh / k->h - 0.5f) : 0;
        // vince chi ha più dettaglio qui, con la mappa a fare da guida; dove hai dipinto decidi tu
        k->part[i] = ((a + 0.02f) * e * e * e * (1 - hand) + a * hand) * 1e6f + 1e-20f;
    }
}

int lf_blend_add_focus(lf_blend *b, const float *rgb, const float *weight, const float *painted, int mw, int mh) {
    size_t n = (size_t)b->w[0] * b->h[0];
    float *energy = malloc(n * 4), *tmp = malloc(n * 4);
    if (!energy || !tmp) { free(energy); free(tmp); return 0; }
    memcpy(b->image[0], rgb, n * 12);
    spread_ctx s = {weight, mw, mh, b->part[0], b->w[0], b->h[0]};
    parallel(b->h[0], (long)n * 2, spread_rows, &s);
    descend(b);
    const float noise = 0.006f;
    for (int l = 0; l < b->levels; l++) {
        int w = b->w[l], h = b->h[l];
        detail(b, l);
        // ai livelli grossi, che sono luce e non dettaglio, vale solo la mappa
        if (l + 1 < b->levels && (w > h ? w : h) >= 60) {
            size_t m = (size_t)w * h;
            for (size_t i = 0; i < m; i++) { float g = gray3(b->image[l] + i * 3); energy[i] = g * g; }
            box_blur(energy, tmp, w, h, 2);
            float floor = noise * noise / (float)(1 << (2 * (l < 4 ? l : 4)));
            focus_ctx k = {b->part[l], energy, painted, w, h, mw, mh, floor};
            parallel(h, (long)m * 2, focus_rows, &k);
        }
        collect(b, l);
    }
    free(energy); free(tmp);
    return 1;
}

// MARK: luce (HDR)

// Ogni foto si riporta alla luce vera della scena, in stop, e lì si uniscono: le zone chiare restano chiare.
// Poi si comprime solo la luce d'insieme, senza toccare i dettagli

#define STEPS 4096
#define LOW 0.00048828125f                      // 2^-11: sotto è rumore

static float decode(float v) { return v <= 0.04045f ? v / 12.92f : powf((v + 0.055f) / 1.055f, 2.4f); }
static float encode(float v) { return v <= 0 ? 0 : v <= 0.0031308f ? v * 12.92f : 1.055f * powf(v, 1 / 2.4f) - 0.055f; }
static inline float table(const float *t, float v) {
    float p = clampf(v, 0, 1) * (STEPS - 1);
    int i = (int)p;
    if (i > STEPS - 2) i = STEPS - 2;
    return t[i] + (t[i + 1] - t[i]) * (p - i);
}
// Quanti stop di luce in più ha raccolto `frame` rispetto a `other`: mediana dove tutte e due sono esposte bene
float lf_light_gain(const float *frame, const float *other, int count) {
    static const float range[3][2] = {{0.08f, 0.88f}, {0.03f, 0.95f}, {0.01f, 0.985f}};
    float *v = malloc(sizeof(float) * (size_t)count);
    if (!v) return 0;
    float out = 0;
    int found = 0;
    for (int r = 0; r < 3 && !found; r++) {
        int n = 0;
        for (int i = 0; i < count; i++) {
            const float *a = frame + i * 3, *b = other + i * 3;
            float x = top3(a), y = top3(b);
            if (x < range[r][0] || y < range[r][0] || x > range[r][1] || y > range[r][1]) continue;
            float la = 0.25f * decode(a[0]) + 0.65f * decode(a[1]) + 0.10f * decode(a[2]), lb = 0.25f * decode(b[0]) + 0.65f * decode(b[1]) + 0.10f * decode(b[2]);
            v[n++] = log2f((la + 1e-5f) / (lb + 1e-5f));
        }
        if (n > count / 200 + 50) { qsort(v, (size_t)n, 4, compare); out = v[n / 2]; found = 1; }
    }
    if (!found) {
        double a = 0, b = 0;
        for (int i = 0; i < count; i++) { a += decode(frame[i * 3 + 1]); b += decode(other[i * 3 + 1]); }
        out = (float)log2((a / count + 1e-4) / (b / count + 1e-4));
    }
    free(v);
    return out;
}

// Peso di una foto per ogni luminosità, già diviso per la somma di tutte: quello che una vede, le altre si possono prevedere
static float quality(float v, float gain, int darkest, int brightest) {
    // la più scura risponde delle luci, la più chiara delle ombre: lì qualcosa resta sempre
    return (1 - step3(0.86f, 0.975f, v)) * step3(0, 0.45f, v) * powf(2, 0.5f * gain) + 1e-6f
        + (darkest ? 1e-3f * step3(0.5f, 0.9f, v) : 0) + (brightest ? 1e-3f * (1 - step3(0.1f, 0.4f, v)) : 0);
}

static void light_table(const float *gains, int n, int k, float *out) {
    int first = 0, last = 0;
    for (int j = 1; j < n; j++) { if (gains[j] < gains[first]) first = j; if (gains[j] > gains[last]) last = j; }
    for (int i = 0; i < STEPS; i++) {
        float v = (float)i / (STEPS - 1), light = decode(v), sum = 0;
        for (int j = 0; j < n; j++) sum += quality(j == k ? v : clampf(encode(light * powf(2, gains[j] - gains[k])), 0, 1), gains[j], j == first, j == last);
        out[i] = quality(v, gains[k], k == first, k == last) / sum;
    }
}

void lf_light_weights(const float *frames, int n, int count, const float *gains, float *weights) {
    float *t = malloc(sizeof(float) * STEPS);
    if (!t) return;
    for (int k = 0; k < n; k++) {
        light_table(gains, n, k, t);
        for (int i = 0; i < count; i++) weights[(size_t)count * k + i] = table(t, top3(frames + ((size_t)count * k + i) * 3));
    }
    free(t);
}

// MARK: soggetti mossi

// Come un valore di `a` appare in `b`: la mediana di quello che si vede davvero. Chi si è mosso è una minoranza e non la sposta
void lf_tone_lut(const float *a, const float *b, int count, float *lut) {
    float *hist = malloc(sizeof(float) * 65536 * 2);
    if (!hist) { for (int i = 0; i < 768; i++) lut[i] = (i & 255) / 255.0f; return; }
    float *soft = hist + 65536;
    for (int c = 0; c < 3; c++) {
        memset(hist, 0, sizeof(float) * 65536);
        for (int i = 0; i < count; i++) hist[clampi((int)(a[i * 3 + c] * 255 + 0.5f), 0, 255) * 256 + clampi((int)(b[i * 3 + c] * 255 + 0.5f), 0, 255)]++;
        lf_blur(hist, soft, 256, 256, 2.2f);
        double level[256], weight[256];
        int length[256], blocks = 0;
        double last = 0;
        for (int v = 0; v < 256; v++) {
            const float *row = soft + v * 256;
            double total = 0, sum = 0;
            for (int j = 0; j < 256; j++) total += row[j];
            if (total > 1e-3) {
                int j = 0;
                while (j < 255 && sum + row[j] < total / 2) sum += row[j++];
                last = j + (row[j] > 0 ? (total / 2 - sum) / row[j] - 0.5 : 0);
            }
            // più luce non può dare un valore più basso
            level[blocks] = last; weight[blocks] = total + 1e-3; length[blocks++] = 1;
            while (blocks > 1 && level[blocks - 2] > level[blocks - 1]) {
                double w = weight[blocks - 2] + weight[blocks - 1];
                level[blocks - 2] = (level[blocks - 2] * weight[blocks - 2] + level[blocks - 1] * weight[blocks - 1]) / w;
                weight[blocks - 2] = w;
                length[blocks - 2] += length[blocks - 1];
                blocks--;
            }
        }
        float raw[256];
        for (int b2 = 0, v = 0; b2 < blocks; b2++) for (int j = 0; j < length[b2]; j++) raw[v++] = (float)level[b2];
        for (int v = 0; v < 256; v++) {
            float s = 0;
            for (int d = -3; d <= 3; d++) s += raw[clampi(v + d, 0, 255)];
            lut[c * 256 + v] = clampf(s / 7 / 255, 0, 1);
        }
    }
    free(hist);
}

static inline float look(const float *l, float v) {
    float p = clampf(v, 0, 1) * 255;
    int i = (int)p;
    if (i > 254) i = 254;
    return l[i] + (l[i + 1] - l[i]) * (p - i);
}

static inline float stops(float v) { return log2f(decode(clampf(v, 0, 1)) + 0.001953125f); }

// Scarto in stop tra `b` e ciò che `a` fa prevedere. Ogni valore è un intervallo (rumore, canali bruciati);
// le differenze larghe e morbide sono la fotocamera che ha schiarito una zona, non un movimento
static int mismatch(const float *a, const float *b, int w, int h, float *out) {
    size_t n = (size_t)w * h;
    float *work = malloc(n * 4 * 5), lut[768], st[1025];
    if (!work) return 0;
    float *s = work, *t = work + n, *q = work + 2 * n, *num = work + 3 * n, *den = work + 4 * n;
    lf_tone_lut(a, b, (int)n, lut);
    for (int i = 0; i <= 1024; i++) st[i] = stops(i / 1024.0f);
    #define ST(v) st[(int)(clampf(v, 0, 1) * 1024 + 0.5f)]
    float wide = 0.045f * (w > h ? w : h);
    for (size_t i = 0; i < n; i++) {
        const float *x = a + i * 3, *y = b + i * 3;
        float d = 0;
        for (int c = 0; c < 3; c++) d += ST(y[c]) - ST(look(lut + c * 256, x[c]));
        s[i] = d / 3;
        t[i] = (1 - step3(0.90f, 0.97f, top3(x))) * step3(0.05f, 0.16f, gray3(x)) * (1 - step3(0.90f, 0.97f, top3(y))) * step3(0.05f, 0.16f, gray3(y));
        q[i] = t[i];
        out[i] = 0;
    }
    // l'ampiezza della sfocatura è grande: si calcola in piccolo
    int sw = w > 256 ? 256 : w, sh = (int)((long)h * sw / w);
    if (sh < 8) sh = h;
    float *mini = malloc(sizeof(float) * (size_t)sw * sh * 2);
    if (!mini) { free(work); return 0; }
    for (int round = 0; round < 3; round++) {
        for (size_t i = 0; i < n; i++) num[i] = s[i] * q[i];
        lf_reduce(num, w, h, 1, mini, sw, sh);
        lf_reduce(q, w, h, 1, mini + (size_t)sw * sh, sw, sh);
        lf_blur(mini, mini, sw, sh, wide * sw / w);
        lf_blur(mini + (size_t)sw * sh, mini + (size_t)sw * sh, sw, sh, wide * sw / w);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
            size_t i = (size_t)y * w + x;
            float fx = (x + 0.5f) * sw / w - 0.5f, fy = (y + 0.5f) * sh / h - 0.5f;
            den[i] = clampf(sample_map(mini, sw, sh, fx, fy) / (sample_map(mini + (size_t)sw * sh, sw, sh, fx, fy) + 0.02f), -0.6f, 0.6f);
            float e = (s[i] - den[i]) / 0.35f;
            q[i] = t[i] / (1 + e * e * e * e);
        }
    }
    free(mini);
    for (size_t i = 0; i < n; i++) {
        const float *x = a + i * 3, *y = b + i * 3;
        float slack = 1.1f * (1 - step3(0.04f, 0.16f, gray3(x))) + 0.6f * (1 - step3(0.03f, 0.12f, gray3(y))), worst = 0, mean = 0;
        for (int c = 0; c < 3; c++) {
            const float *l = lut + c * 256;
            float lo = x[c] > 0.93f ? ST(look(l, 0.92f)) : ST(look(l, x[c] - 0.022f)), hi = x[c] > 0.93f ? 8 : ST(look(l, x[c] + 0.022f));
            float from = ST(y[c] - 0.022f), to = y[c] > 0.93f ? 8 : ST(y[c] + 0.022f);
            float d = from > hi ? from - hi : to < lo ? to - lo : 0;
            if (d * den[i] > 0) d = d > 0 ? fmaxf(0, d - fabsf(den[i])) : fminf(0, d + fabsf(den[i]));
            d = d > 0 ? fmaxf(0, d - slack) : fminf(0, d + slack);
            worst = fmaxf(worst, fabsf(d));
            mean += d / 3;
        }
        out[i] = 0.5f * worst + 0.5f * fabsf(mean);
    }
    #undef ST
    free(work);
    return 1;
}

// `near`, `near_mask`: la foto vicina già controllata, che decide dove il riferimento è nero o bruciato. Facoltative
void lf_motion(const float *reference, const float *frame, const float *near, const float *near_mask, int w, int h, float strength, float *mask) {
    size_t n = (size_t)w * h;
    memset(mask, 0, n * 4);
    if (strength <= 0) return;
    float *d = malloc(n * 8);
    if (!d) return;
    if (!mismatch(reference, frame, w, h, d)) { free(d); return; }
    if (near && near_mask && mismatch(near, frame, w, h, d + n)) for (size_t i = 0; i < n; i++) {
        const float *r = reference + i * 3;
        float known = step3(0.05f, 0.2f, gray3(r)) * (1 - step3(0.85f, 0.93f, top3(r))), use = (1 - near_mask[i]) * (1 - known);
        d[i] += (d[n + i] - d[i]) * use;
    }
    float unit = (w > h ? w : h) / 1000.0f;
    // un pixel isolato è rumore o un bordo: conta una zona
    lf_blur(d, d, w, h, fmaxf(1.2f, 2.5f * unit));
    float limit = 0.8f - 0.6f * clampf(strength, 0, 1);
    for (size_t i = 0; i < n; i++) d[i] = step3(limit * 0.75f, limit * 1.25f, d[i]);
    // si allarga un po': i contorni del soggetto mosso sono sfumati
    lf_blur(d, mask, w, h, fmaxf(2, 6 * unit));
    for (size_t i = 0; i < n; i++) mask[i] = step3(0.10f, 0.35f, mask[i]);
    lf_blur(mask, mask, w, h, fmaxf(1, 2 * unit));
    free(d);
}

// MARK: unione della luce

typedef struct {
    const float *rgb, *ref;
    float *image, *part;
    int w, h, mw, mh;
    const float *weight, *light, *autom, *own, *mask;
    float gain, ref_gain;
} light_ctx;
static void light_rows(void *p, int from, int to) {
    light_ctx *k = (light_ctx *)p;
    int w = k->w;
    for (int y = from; y < to; y++) {
        float gy = (y + 0.5f) * k->mh / k->h - 0.5f;
        const float *up = k->rgb + (long)clampi(y - 1, 0, k->h - 1) * w * 3, *at = k->rgb + (long)y * w * 3, *dn = k->rgb + (long)clampi(y + 1, 0, k->h - 1) * w * 3;
        for (int x = 0; x < w; x++) {
            float gx = (x + 0.5f) * k->mw / w - 0.5f;
            long i = (long)y * w + x;
            int l = clampi(x - 1, 0, w - 1) * 3, r = clampi(x + 1, 0, w - 1) * 3, c = x * 3;
            // appena ammorbidito: il rumore di un pixel non deve cambiare foto
            float v = 0.4f * top3(at + c) + 0.15f * (top3(at + l) + top3(at + r) + top3(up + c) + top3(dn + c));
            float m = k->mask && k->ref ? sample_map(k->mask, k->mw, k->mh, gx, gy) : 0;
            // un riferimento bruciato non ha niente da prestare
            if (m > 0.004f) m *= 1 - step3(0.88f, 0.96f, top3(k->ref + i * 3));
            k->part[i] = table(k->weight, v) * sample_map(k->autom, k->mw, k->mh, gx, gy) + (k->own ? sample_map(k->own, k->mw, k->mh, gx, gy) : 0) + 1e-12f;
            for (int q = 0; q < 3; q++) {
                float s = table(k->light, at[c + q]) - k->gain;
                if (m > 0.004f) s += m * (table(k->light, k->ref[i * 3 + q]) - k->ref_gain - s);
                k->image[i * 3 + q] = s;
            }
        }
    }
}

// `autom`: quanto vale la scelta automatica in ogni zona; `own`: dove questa foto è stata scelta a mano (facoltativa)
int lf_blend_add_light(lf_blend *b, const float *rgb, const float *reference, const float *gains, int n, int k, int ref,
                       const float *autom, const float *own, const float *mask, int mw, int mh) {
    float *weight = malloc(sizeof(float) * STEPS * 2);
    if (!weight) return 0;
    float *light = weight + STEPS;
    light_table(gains, n, k, weight);
    for (int i = 0; i < STEPS; i++) light[i] = log2f(decode((float)i / (STEPS - 1)) + LOW);
    light_ctx c = {rgb, reference, b->image[0], b->part[0], b->w[0], b->h[0], mw, mh, weight, light, autom, own, mask, gains[k], gains[ref]};
    parallel(b->h[0], (long)b->w[0] * b->h[0] * 4, light_rows, &c);
    free(weight);
    descend(b);
    for (int l = 0; l < b->levels; l++) gather(b, l);
    return 1;
}

// MARK: dalla luce alla foto

// La luce d'insieme, che segue i contorni e non lascia aloni: i coefficienti si calcolano in piccolo
static int overall(const float *y, int w, int h, float *a, float *b, int r) {
    size_t n = (size_t)w * h;
    float *t = malloc(n * 12);
    if (!t) return 0;
    float *m = t, *s = t + n, *tmp = t + 2 * n;
    for (size_t i = 0; i < n; i++) { m[i] = y[i] + 32; s[i] = m[i] * m[i]; }         // sempre positivi
    box_blur(m, tmp, w, h, r); box_blur(s, tmp, w, h, r);
    for (size_t i = 0; i < n; i++) {
        float v = fmaxf(0, s[i] - m[i] * m[i]);
        a[i] = v / (v + 0.35f);
        b[i] = (m[i] - 32) * (1 - a[i]) + 64;
    }
    box_blur(a, tmp, w, h, r); box_blur(b, tmp, w, h, r);
    for (size_t i = 0; i < n; i++) b[i] -= 64;
    free(t);
    return 1;
}

#define CEILING -0.1f          // un po' di spazio sopra le luci più forti
typedef struct { float top, low, floor, power, shadows, highlights, black; } tone_curve;

static inline float curve(const tone_curve *c, float base) {
    // 0 = le ombre più profonde, 1 = le luci più forti: le luci restano dove sono, i toni medi vanno al loro posto
    float t = clampf((base - c->low) / (c->top - c->low), 0, 1.15f);
    float o = c->floor + (CEILING - c->floor) * powf(t, c->power);
    return o + 2.0f * c->shadows * (1 - step3(0, 0.7f, t)) - 1.4f * c->highlights * step3(0.45f, 1, t);
}

static inline void develop(const tone_curve *c, const float *light, float y, float base, float *out) {
    float add = curve(c, base) + 1.2f * (y - base);
    // vicino al bianco il colore si spegne piano, invece di virare quando un canale si taglia
    float colour = 1.0f * (1 - 0.55f * step3(-1.2f, 0.6f, add));
    for (int q = 0; q < 3; q++) {
        float v = exp2f(add + colour * (light[q] - y));
        if (v > 0.6f) v = 0.6f + 0.36f * (1 - expf(-(v - 0.6f) / 0.36f));         // niente tagli netti in alto
        v = clampf((encode(v) - c->black) / (1 - c->black), 0, 1);
        out[q] = v + 0.45f * (v * v * (3 - 2 * v) - v);
    }
}

typedef struct { float *rgb; const float *a, *b; int w, h, mw, mh; tone_curve c; } tone_ctx;
static inline float bright(const float *p) { return log2f(0.25f * exp2f(p[0]) + 0.65f * exp2f(p[1]) + 0.10f * exp2f(p[2]) + 1e-6f); }
static void tone_rows(void *p, int from, int to) {
    tone_ctx *k = (tone_ctx *)p;
    for (int y = from; y < to; y++) for (int x = 0; x < k->w; x++) {
        float *v = k->rgb + ((long)y * k->w + x) * 3, gx = (x + 0.5f) * k->mw / k->w - 0.5f, gy = (y + 0.5f) * k->mh / k->h - 0.5f, o[3];
        float l = bright(v), base = l * sample_map(k->a, k->mw, k->mh, gx, gy) + sample_map(k->b, k->mw, k->mh, gx, gy);
        develop(&k->c, v, l, base, o);
        v[0] = o[0]; v[1] = o[1]; v[2] = o[2];
    }
}

// `middle`: luminosità voluta per i toni medi (0...1, lineare). shadows e highlights -1...1
int lf_blend_finish_light(lf_blend *b, float middle, float shadows, float highlights, float *rgb) {
    build(b);
    int w = b->w[0], h = b->h[0];
    size_t n = (size_t)w * h;
    memcpy(rgb, b->sum[0], n * 12);
    int big = w > h ? w : h, mw = big > 1000 ? (int)((long)w * 1000 / big) : w, mh = big > 1000 ? (int)((long)h * 1000 / big) : h;
    size_t m = (size_t)mw * mh;
    float *small = malloc(m * 4 * 7);
    if (!small) return 0;
    float *y = small + m * 3, *a = y + m, *c = a + m, *o = c + m;
    lf_reduce(rgb, w, h, 3, small, mw, mh);
    for (size_t i = 0; i < m; i++) y[i] = bright(small + i * 3);
    int r = (int)(0.02f * (mw > mh ? mw : mh));
    if (!overall(y, mw, mh, a, c, r < 3 ? 3 : r)) { free(small); return 0; }
    for (size_t i = 0; i < m; i++) o[i] = y[i] * a[i] + c[i];
    qsort(o, m, 4, compare);
    tone_curve t = {0};
    t.top = o[(size_t)(m * 0.996)];
    t.low = fminf(o[(size_t)(m * 0.015)], t.top - 0.5f);
    float half = o[m / 2], span = t.top - t.low;
    // una scena normale tiene il suo contrasto; una molto ampia si stringe, mai sotto i due quinti
    t.floor = -fmaxf(0.5f, fminf(span, fmaxf(6.8f, span * 0.42f)));
    float place = clampf((half - t.low) / span, 0.05f, 0.95f), want = clampf((log2f(middle) - t.floor) / (CEILING - t.floor), 0.2f, 0.92f);
    t.power = clampf(logf(want) / logf(place), 0.55f, 1.8f);
    // il nero: poco sotto il punto più scuro che resta. Si decide prima dei cursori, che altrimenti si annullerebbero
    for (size_t i = 0; i < m; i++) {
        float v[3];
        develop(&t, small + i * 3, y[i], y[i] * a[i] + c[i], v);
        o[i] = top3(v);
    }
    qsort(o, m, 4, compare);
    t.black = clampf(0.8f * o[(size_t)(m * 0.003)], 0, 0.16f);
    t.shadows = clampf(shadows, -1, 1);
    t.highlights = clampf(highlights, -1, 1);
    tone_ctx k = {rgb, a, c, w, h, mw, mh, t};
    parallel(h, (long)n * 8, tone_rows, &k);
    free(small);
    return 1;
}
