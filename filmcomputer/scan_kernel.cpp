// Compiled C++ wrapper around ScanKernel.hpp for Mac Python accelerated rendering.
#include "ScanKernel.hpp"
#include "ScanIndependent.hpp"

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace {

template <class Fn>
void run_parallel(size_t count, Fn fn) {
#ifdef __APPLE__
    constexpr size_t chunk = 4096;
    if (count > chunk) {
        size_t groups = (count + chunk - 1) / chunk;
        struct Ctx { size_t count; Fn *fn; } ctx{count, &fn};
        dispatch_apply_f(groups, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &ctx,
                         [](void *raw, size_t g) {
                             auto *c = static_cast<Ctx *>(raw);
                             size_t lo = g * chunk;
                             size_t hi = std::min(lo + chunk, c->count);
                             (*c->fn)(lo, hi);
                         });
        return;
    }
#endif
    fn(0, count);
}

} // namespace

extern "C" {

void fc_finish_pregamut(size_t n, float *rgb, const float *inv_film,
                        int lamp_n, const float *lamp, float paper_ev,
                        const float *paper, const float *inv_paper,
                        int view_n, const float *view, const float *matrix) {
    auto *qlamp = reinterpret_cast<const fcscan::Quad *>(lamp);
    auto *qview = reinterpret_cast<const fcscan::Quad *>(view);
    run_parallel(n, [=](size_t lo, size_t hi) {
        fcscan::finish_pregamut_range(lo, hi, rgb, inv_film, lamp_n, qlamp,
                                      paper_ev, paper, inv_paper, view_n, qview, matrix);
    });
}

void fc_scan_apply(size_t n, float *rgb, const fcscan::ScanParams *params, int apply_gamut) {
    const fcscan::ScanParams p = *params;
    const bool do_gamut = apply_gamut != 0;
    run_parallel(n, [=](size_t lo, size_t hi) {
        for (size_t i = lo; i < hi; ++i) {
            float *px = rgb + 3 * i;
            fcscan::apply_pixel(px[0], px[1], px[2], p, do_gamut);
        }
    });
}

void fc_scan_detail(float *rgb, int w, int h, const fcscan::ScanParams *params, int apply_gamut) {
    const fcscan::ScanParams p = *params;
    fcscan::apply_detail_buffer(rgb, w, h, p);
    if (apply_gamut) {
        const size_t n = size_t(w) * size_t(h);
        run_parallel(n, [=](size_t lo, size_t hi) {
            for (size_t i = lo; i < hi; ++i) {
                float *px = rgb + 3 * i;
                fcscan::gamut_rgb(px[0], px[1], px[2]);
            }
        });
    }
}

void *fc_scan_slide_open(const char *path) {
    try { return new fcscan::PreGamutSlide(path); } catch (...) { return nullptr; }
}

void fc_scan_slide_close(void *handle) {
    delete static_cast<fcscan::PreGamutSlide *>(handle);
}

int fc_scan_slide_pad(const void *handle, int full_edge, const double *controls) {
    return static_cast<const fcscan::PreGamutSlide *>(handle)->padding(full_edge, controls);
}

int fc_scan_slide_render(const void *handle, const float *rgb, int w, int h,
                         const double *controls, uint32_t seed, int filter,
                         int lightbox, float *out, int full_edge, int origin_x, int origin_y) {
    try {
        static_cast<const fcscan::PreGamutSlide *>(handle)->render_pregamut(
            rgb, w, h, controls, seed, filter, lightbox != 0, out, full_edge, origin_x, origin_y);
        return 1;
    } catch (...) {
        return 0;
    }
}

} // extern "C"
