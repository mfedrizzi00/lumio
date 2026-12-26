// Calcoli di LUMIO Video Studio: filtro audio, volume percepito, allineamento dei suoni,
// movimento tra due fotogrammi. C puro: lo stesso codice gira sull'iPhone e nei test su Linux.
#ifndef LUMIOVIDEO_H
#define LUMIOVIDEO_H

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float low, mid, high;   // dB
    float cut;              // 1 = toglie i rombi
    float gate, press;      // 0...1
    float pan;              // -1...1
    float gain;             // moltiplicatore
} la_settings;

// Filtro con memoria: un'istanza per traccia. left e right si modificano sul posto; right può essere NULL
typedef struct la_filter la_filter;
la_filter *la_filter_new(double rate, const la_settings *s);
void la_filter_run(la_filter *f, float *left, float *right, int count);
void la_filter_free(la_filter *f);

// Volume percepito secondo ITU-R BS.1770 (LUFS). Campioni a 48 kHz, stereo alternato
typedef struct la_meter la_meter;
la_meter *la_meter_new(void);
void la_meter_add(la_meter *m, const float *stereo, int frames);
double la_meter_result(const la_meter *m);      // -200 = silenzio
float la_meter_peak(const la_meter *m);
void la_meter_free(la_meter *m);

// Trova di quanti passi `b` va spostato in avanti per combaciare con `a`. confidence 0...1
int la_sync(const float *a, int na, const float *b, int nb, float *confidence);

// Movimento da `before` a `after` (grigi 0...1): dx, dy in pixel, angolo in radianti, ingrandimento (0 = uguale).
// Restituisce 0...1: quanto ci si può fidare
float lv_motion(const float *before, const float *after, int w, int h, float out[4]);

#ifdef __cplusplus
}
#endif
#endif
