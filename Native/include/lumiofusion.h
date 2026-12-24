// Calcoli pesanti di LUMIO Focus Fusion: allineamento, mappe, piramidi laplaciane.
// C puro e portabile: lo stesso codice gira sull'iPhone e nei test su Linux.
// Immagini: float 0...1, righe dall'alto; a colori = RGB alternati.
#ifndef LUMIOFUSION_H
#define LUMIOFUSION_H

#ifdef __cplusplus
extern "C" {
#endif

// Trova H (3x3, per righe) che porta un punto del riferimento nella foto da allineare.
// Restituisce 0...1: quanto le due foto combaciano. `overlap` = parte di riferimento coperta
float lf_align(const float *reference, const float *moving, int w, int h, double H[9], float *overlap);

// Ridisegna `src` nella posizione del riferimento (bicubica). dst(x, y) = src(H * (x, y))
void lf_warp(const float *src, int sw, int sh, int channels, const double H[9], float *dst, int dw, int dh);

void lf_gray(const float *rgb, int count, float *out);
void lf_reduce(const float *src, int w, int h, int channels, float *dst, int dw, int dh);   // media ad area
void lf_blur(const float *src, float *dst, int w, int h, float sigma);

// Energia dei dettagli fini, riassunta su una griglia mw x mh
void lf_sharpness(const float *gray, int w, int h, float *map, int mw, int mh);

// Focus stacking: da n mappe di nitidezza (una dopo l'altra) a n mappe di pesi che sommano a 1.
// smooth 0...1 = quanto sono morbidi i passaggi. confidence (facoltativa) = 0 dove nessuna foto è nitida
void lf_focus_weights(const float *sharp, int n, int mw, int mh, float smooth, float *weights, float *confidence);

// HDR. lut: 3 x 256, dal valore nel riferimento a quello atteso in questa foto
void lf_exposure_lut(const float *reference, const float *frame, int count, float *lut);
// Dove questa foto non corrisponde a ciò che il riferimento fa prevedere, qualcosa si è mosso
void lf_motion(const float *reference, const float *frame, int w, int h, const float *lut, float strength, float *mask);
// Nelle zone mosse la foto prende il contenuto del riferimento, con la propria esposizione
void lf_replace_motion(float *frame, const float *reference, int w, int h, const float *lut, const float *mask, int mw, int mh);
// Pesi di esposizione. shadows e highlights -1...1
void lf_exposure_weights(const float *frames, int n, int w, int h, int reference, float shadows, float highlights, float *weights);

// Fusione a piramide: si aggiunge una foto alla volta, così la memoria non dipende dal numero di foto
typedef struct lf_blend lf_blend;
lf_blend *lf_blend_new(int w, int h);
int lf_blend_add(lf_blend *b, const float *rgb, const float *weight, int mw, int mh);
int lf_blend_finish(lf_blend *b, float *rgb);
void lf_blend_free(lf_blend *b);

#ifdef __cplusplus
}
#endif
#endif
