#include "include/lumiovideo.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

// MARK: filtri

typedef struct { double b0, b1, b2, a1, a2, z[2][2]; } biquad;

static inline float step(biquad *q, int c, double x) {
    double y = q->b0 * x + q->z[c][0];
    q->z[c][0] = q->b1 * x - q->a1 * y + q->z[c][1];
    q->z[c][1] = q->b2 * x - q->a2 * y;
    return (float)y;
}

static void set(biquad *q, double b0, double b1, double b2, double a0, double a1, double a2) {
    memset(q, 0, sizeof *q);
    q->b0 = b0 / a0; q->b1 = b1 / a0; q->b2 = b2 / a0; q->a1 = a1 / a0; q->a2 = a2 / a0;
}

// formule di R. Bristow-Johnson
static void shelf(biquad *q, double rate, double f, double db, int high) {
    double A = pow(10, db / 40), w = 2 * M_PI * f / rate, c = cos(w), s = sin(w) / 2 * sqrt(2.0), k = 2 * sqrt(A) * s;
    double d = high ? -1 : 1;
    set(q, A * ((A + 1) - d * (A - 1) * c + k), d * 2 * A * ((A - 1) - d * (A + 1) * c), A * ((A + 1) - d * (A - 1) * c - k),
        (A + 1) + d * (A - 1) * c + k, d * -2 * ((A - 1) + d * (A + 1) * c), (A + 1) + d * (A - 1) * c - k);
}

static void bell(biquad *q, double rate, double f, double db) {
    double A = pow(10, db / 40), w = 2 * M_PI * f / rate, c = cos(w), s = sin(w) / (2 * 0.8);
    set(q, 1 + s * A, -2 * c, 1 - s * A, 1 + s / A, -2 * c, 1 - s / A);
}

static void highpass(biquad *q, double rate, double f) {
    double w = 2 * M_PI * f / rate, c = cos(w), s = sin(w) / (2 * 0.7071);
    set(q, (1 + c) / 2, -(1 + c), (1 + c) / 2, 1 + s, -2 * c, 1 - s);
}

struct la_filter {
    la_settings s;
    biquad cut, low, mid, high;
    double level, open, limit;                  // inseguitori
    double attack, release, slow, fast, back;   // costanti di tempo
    int neutral;
};

la_filter *la_filter_new(double rate, const la_settings *s) {
    la_filter *f = calloc(1, sizeof *f);
    if (!f) return NULL;
    if (!(rate > 1000)) rate = 48000;
    f->s = *s;
    double top = rate * 0.45;
    highpass(&f->cut, rate, 90);
    shelf(&f->low, rate, 160, s->low, 0);
    bell(&f->mid, rate, 1200, s->mid);
    shelf(&f->high, rate, fmin(6000, top), s->high, 1);
    f->attack = exp(-1 / (0.006 * rate));
    f->release = exp(-1 / (0.14 * rate));
    f->slow = exp(-1 / (0.18 * rate));
    f->fast = exp(-1 / (0.004 * rate));
    f->back = exp(-1 / (0.08 * rate));
    f->open = 1;
    f->limit = 1;
    f->neutral = s->low == 0 && s->mid == 0 && s->high == 0 && s->cut == 0 && s->gate <= 0 && s->press <= 0 && s->pan == 0 && s->gain == 1;
    return f;
}

void la_filter_run(la_filter *f, float *left, float *right, int count) {
    if (!f || f->neutral) return;
    const la_settings *s = &f->s;
    // compressore: soglia e rapporto crescono insieme, con recupero automatico del volume
    double threshold = -12 - 18 * s->press, slope = 1 - 1 / (1 + 4 * s->press), makeup = -threshold * slope * 0.45;
    double floor_db = -62 + 26 * s->gate, depth = pow(10, -(6 + 24 * s->gate) / 20);
    double angle = (s->pan + 1) * M_PI / 4, pl = cos(angle) * sqrt(2.0), pr = sin(angle) * sqrt(2.0);
    if (s->pan == 0) pl = pr = 1;
    for (int i = 0; i < count; i++) {
        float v[2] = { left[i], right ? right[i] : 0 };
        int n = right ? 2 : 1;
        for (int c = 0; c < n; c++) {
            if (s->cut > 0) v[c] = step(&f->cut, c, v[c]);
            if (s->low != 0) v[c] = step(&f->low, c, v[c]);
            if (s->mid != 0) v[c] = step(&f->mid, c, v[c]);
            if (s->high != 0) v[c] = step(&f->high, c, v[c]);
        }
        double peak = fmax(fabs(v[0]), fabs(v[1])), k = 1;
        // i due canali si muovono insieme: l'immagine stereo non ondeggia
        double coef = peak > f->level ? f->attack : f->release;
        f->level = peak + (f->level - peak) * coef;
        double db = 20 * log10(f->level + 1e-9);
        if (s->gate > 0) {
            double wanted = db > floor_db ? 1 : depth;
            f->open = wanted + (f->open - wanted) * (wanted > f->open ? f->fast : f->slow);
            k *= f->open;
        }
        if (s->press > 0) k *= pow(10, ((db > threshold ? -(db - threshold) * slope : 0) + makeup) / 20);
        k *= s->gain;
        double l = v[0] * k * pl, r = v[1] * k * pr;
        // niente distorsione: oltre il massimo il volume scende subito e risale piano
        double high = fmax(fabs(l), fabs(r)), need = high > 0.97 ? 0.97 / high : 1;
        f->limit = need < f->limit ? need : need + (f->limit - need) * f->back;
        left[i] = (float)(l * f->limit);
        if (right) right[i] = (float)(r * f->limit);
    }
}

void la_filter_free(la_filter *f) { free(f); }

// MARK: volume percepito

struct la_meter {
    biquad pre, rlb;
    double block[4];            // quattro quarti da 100 ms
    double sum;
    int filled, quarter;
    long quarters;
    double *power;
    int count, room;
    float peak;
};

la_meter *la_meter_new(void) {
    la_meter *m = calloc(1, sizeof *m);
    if (!m) return NULL;
    // coefficienti della norma, per 48 kHz
    set(&m->pre, 1.53512485958697, -2.69169618940638, 1.19839281085285, 1, -1.69065929318241, 0.73248077421585);
    set(&m->rlb, 1, -2, 1, 1, -1.99004745483398, 0.99007225036621);
    return m;
}

void la_meter_add(la_meter *m, const float *x, int frames) {
    for (int i = 0; i < frames; i++) {
        for (int c = 0; c < 2; c++) {
            float v = x[2 * i + c];
            if (fabsf(v) > m->peak) m->peak = fabsf(v);
            double y = step(&m->rlb, c, step(&m->pre, c, v));
            m->sum += y * y;
        }
        if (++m->filled == 4800) {
            m->block[m->quarter] = m->sum / 4800;
            m->quarter = (m->quarter + 1) & 3;
            m->sum = 0;
            m->filled = 0;
            if (++m->quarters >= 4) {
                if (m->count == m->room) {
                    int room = m->room ? m->room * 2 : 1024;
                    double *p = realloc(m->power, sizeof(double) * (size_t)room);
                    if (!p) continue;
                    m->power = p;
                    m->room = room;
                }
                m->power[m->count++] = (m->block[0] + m->block[1] + m->block[2] + m->block[3]) / 4;
            }
        }
    }
}

double la_meter_result(const la_meter *m) {
    double total = 0;
    int n = 0;
    double gate = pow(10, (-70 + 0.691) / 10);
    for (int i = 0; i < m->count; i++) if (m->power[i] > gate) { total += m->power[i]; n++; }
    if (!n) return -200;
    double relative = total / n / 10;       // 10 LU sotto la media
    total = 0;
    n = 0;
    for (int i = 0; i < m->count; i++) if (m->power[i] > gate && m->power[i] > relative) { total += m->power[i]; n++; }
    return n ? -0.691 + 10 * log10(total / n) : -200;
}

float la_meter_peak(const la_meter *m) { return m->peak; }

void la_meter_free(la_meter *m) {
    if (m) free(m->power);
    free(m);
}

// MARK: allineamento

// somiglianza (-1...1) tra i pezzi che si coprono quando b parte al passo `lag` di a
static double match(const float *a, int na, const float *b, int nb, int lag, int least) {
    int from = lag > 0 ? lag : 0, to = lag + nb < na ? lag + nb : na, n = to - from;
    if (n < least) return -1;
    double sa = 0, sb = 0, saa = 0, sbb = 0, sab = 0;
    for (int i = from; i < to; i++) {
        double x = a[i], y = b[i - lag];
        sa += x; sb += y; saa += x * x; sbb += y * y; sab += x * y;
    }
    double va = saa - sa * sa / n, vb = sbb - sb * sb / n;
    if (va < 1e-12 || vb < 1e-12) return -1;
    double r = (sab - sa * sb / n) / sqrt(va * vb);
    // una sovrapposizione corta somiglia facilmente per caso
    int full = na < nb ? na : nb;
    return r * sqrt((double)n / full);
}

int la_sync(const float *a, int na, const float *b, int nb, float *confidence) {
    if (confidence) *confidence = 0;
    if (na < 16 || nb < 16) return 0;
    // prima una ricerca grossolana su tutto, poi una fine intorno al punto migliore
    int k = 10;
    while ((na / k) > 6000 || (nb / k) > 6000) k *= 2;
    if (na / k < 32 || nb / k < 32) k = 1;
    int ca = na / k, cb = nb / k;
    float *x = malloc(sizeof(float) * (size_t)(ca + cb));
    if (!x) return 0;
    float *y = x + ca;
    for (int i = 0; i < ca; i++) { float s = 0; for (int j = 0; j < k; j++) s += a[i * k + j]; x[i] = s / k; }
    for (int i = 0; i < cb; i++) { float s = 0; for (int j = 0; j < k; j++) s += b[i * k + j]; y[i] = s / k; }
    int shorter = ca < cb ? ca : cb, least = shorter / 4 > 8 ? shorter / 4 : 8;
    double best = -2, second = -2;
    int lag = 0;
    for (int l = -cb + least; l <= ca - least; l++) {
        double r = match(x, ca, y, cb, l, least);
        if (r > best) {
            if (abs(l - lag) > 3) second = best;
            best = r;
            lag = l;
        } else if (r > second && abs(l - lag) > 3) second = r;
    }
    free(x);
    int out = lag * k;
    if (k > 1) {
        double top = -2;
        int fine = out, room = 2 * k;
        for (int l = out - room; l <= out + room; l++) {
            double r = match(a, na, b, nb, l, (na < nb ? na : nb) / 5);
            if (r > top) { top = r; fine = l; }
        }
        out = fine;
        if (top > best) best = top;
    }
    // ci si fida se somiglia molto e nessun altro punto somiglia quasi altrettanto
    double clear = second < -1 ? 1 : (best - second) / 0.15;
    double c = best < 0 ? 0 : best * (clear < 0 ? 0 : clear > 1 ? 1 : clear);
    if (confidence) *confidence = (float)(c > 1 ? 1 : c);
    return out;
}
