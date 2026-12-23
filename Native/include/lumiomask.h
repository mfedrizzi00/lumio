// Maschere di Photo Studio: pennellate e riconoscimento del cielo.
// C puro e portabile: lo stesso codice gira sull'iPhone e nei test su Linux.
// Righe dall'alto, valori 0...1.
#ifndef LUMIOMASK_H
#define LUMIOMASK_H

#ifdef __cplusplus
extern "C" {
#endif

// Una pennellata aggiornata su due piani: maschera finale = keep * maschera di partenza + add.
// All'inizio keep = 1 e add = 0. points: x, y alternati, in pixel. hardness 0...1, flow 0...1
void lm_stroke(float *keep, float *add, int w, int h, const float *points, int count,
               float radius, float hardness, float flow, int erase);

// Cerca il cielo. rgb alternati, valori sRGB. mask: 0...1, con i bordi morbidi.
// Restituisce la parte di foto coperta, 0 se il cielo non c'è
float lm_sky(const float *rgb, int w, int h, float *mask);

// Adatta una maschera ai bordi della foto (filtro guidato sulla luminosità)
void lm_refine(const float *gray, float *mask, int w, int h, int radius, float strength);

#ifdef __cplusplus
}
#endif

#endif
