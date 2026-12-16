#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif
// All buffers are tightly packed, top row first. Each stock belongs to
// one serial rendering queue because the printer lamp cache is mutable.
void *pad_stock(const char *file);
void pad_close(void *stock);
// controls = film EV, print EV, warmth, tint, grain, halation, diffusion, gate mm
int pad_render(void *stock, const float *rgb, int w, int h, const double *controls,
               uint32_t seed, int filter, float *linear_srgb);
// Boxes are normalized x, y, width, height, confidence. count = -1 for a user ROI.
// result = four deltas, gain, risk, source (scene / user / faces), status.
int pad_meter(void *stock, const float *rgb, int w, int h, const char *intent, int locks,
              const double *manual, const double *boxes, int count, int limited,
              double *result, char *reason, int capacity);
int pad_face_input(const float *src,int n,uint8_t *out);
void pad_sdr(const uint16_t *rgba, int pixels, float *rgb);
void pad_encode(const float *linear, int pixels, uint16_t *rgba);
// Zero on success. A zero preview edge always requests native resolution.
enum { PAD_RAW_LIMIT = -200001 };
const char *pad_raw_error(int code);
int pad_raw(const char *path, int previewEdge, float **out, int *width, int *height,
            int *nativeWidth, int *nativeHeight, double *anchor);
void pad_release(float *rgb);
void pad_scale(const float *src, int w, int h, float *dst, int width, int height);
#ifdef __cplusplus
}
#endif
