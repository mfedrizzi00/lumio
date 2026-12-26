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

// Dopo lf_align restano pochi pixel di scarto, diversi da zona a zona. Su una griglia gw x gh trova lo spostamento
// che manca a `moving`, già ridisegnata sul riferimento: moving(x + dx, y + dy) = reference(x, y). In pixel
int lf_mesh(const float *reference, const float *moving, int w, int h, int gw, int gh, float *dx, float *dy);
// Come lf_warp, più la griglia: dx e dy in parti della larghezza e dell'altezza
void lf_warp_mesh(const float *src, int sw, int sh, int channels, const double H[9], const float *dx, const float *dy, int gw, int gh, float *dst, int dw, int dh);

// HDR. Stop di luce in più raccolti da `frame` rispetto a `other`, misurati sulle foto
float lf_light_gain(const float *frame, const float *other, int count);
// Quanto pesa ogni foto in ogni punto. gains: stop di ognuna rispetto al riferimento
void lf_light_weights(const float *frames, int n, int count, const float *gains, float *weights);
// 3 x 256: come un valore di `a` appare in `b`
void lf_tone_lut(const float *a, const float *b, int count, float *lut);
// Dove `frame` non corrisponde a ciò che il riferimento fa prevedere, qualcosa si è mosso. `near` è la foto vicina
// già controllata, con la sua maschera: decide dove il riferimento è nero o bruciato. Può mancare
void lf_motion(const float *reference, const float *frame, const float *near, const float *near_mask, int w, int h, float strength, float *mask);

// Fusione a piramide: si aggiunge una foto alla volta, così la memoria non dipende dal numero di foto
typedef struct lf_blend lf_blend;
lf_blend *lf_blend_new(int w, int h);
void lf_blend_free(lf_blend *b);
// Fuoco: in ogni punto, a ogni misura di dettaglio, vince la foto più nitida. `painted` 0...1 = scelto a mano (facoltativa)
int lf_blend_add_focus(lf_blend *b, const float *rgb, const float *weight, const float *painted, int mw, int mh);
int lf_blend_finish(lf_blend *b, float *rgb);
// HDR: le foto si uniscono in stop di luce. `autom` = quanto vale la scelta automatica, `own` = dove questa foto è scelta a mano,
// `mask` = dove si prende il contenuto del riferimento. `reference`, `own` e `mask` possono mancare
int lf_blend_add_light(lf_blend *b, const float *rgb, const float *reference, const float *gains, int n, int k, int ref,
                       const float *autom, const float *own, const float *mask, int mw, int mh);
// Dalla luce alla foto. `middle`: luminosità voluta per i toni medi (lineare). shadows e highlights -1...1
int lf_blend_finish_light(lf_blend *b, float middle, float shadows, float highlights, float *rgb);

#ifdef __cplusplus
}
#endif
#endif
