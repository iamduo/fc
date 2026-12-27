#include "Independent.hpp"

extern "C" fcfilm::Slide *fc_slide_open(const char *path) {
    try { return new fcfilm::Slide(path); } catch (...) { return nullptr; }
}
extern "C" void fc_slide_close(fcfilm::Slide *s) { delete s; }
extern "C" int fc_slide_pad(const fcfilm::Slide *s, int edge, const double *controls) {
    return s->padding(edge, controls);
}
extern "C" int fc_slide_render(const fcfilm::Slide *s, const float *input, int w, int h,
                               const double *controls, uint32_t seed, int filter, int lightbox,
                               float *output, int edge, int x, int y) {
    try {
        s->render(input,w,h,controls,seed,filter,lightbox,output,edge,x,y);
        return 1;
    } catch (...) { return 0; }
}
