// C ABI bridge for Highlight15D.hpp (compiled as a shared library for Python/Mac).
#include "Highlight15D.hpp"
#include <cstdint>
#include <new>

extern "C" {

void *fc_15d_open(const char *path) {
    if (!path) return nullptr;
    auto *m = new (std::nothrow) fc15d::Model();
    if (!m) return nullptr;
    if (!m->load(path)) {
        delete m;
        return nullptr;
    }
    return m;
}

void fc_15d_close(void *handle) {
    delete static_cast<fc15d::Model *>(handle);
}

int fc_15d_infer_indices(const void *handle,
                         int H, int W,
                         const float *inc,
                         const uint8_t *sat,
                         const uint8_t *anysat,
                         const uint8_t *risk,
                         const float *L,
                         double aperture, double seconds, double iso,
                         int n_idx, const int32_t *idx_y, const int32_t *idx_x, const int32_t *idx_c,
                         float *out_pred_ev) {
    if (!handle) return 0;
    const auto *m = static_cast<const fc15d::Model *>(handle);
    try {
        return fc15d::infer_indices(*m, H, W, inc, sat, anysat, risk, L,
                                    aperture, seconds, iso, n_idx, idx_y, idx_x, idx_c, out_pred_ev)
                   ? 1
                   : 0;
    } catch (...) {
        return 0;
    }
}

int fc_15d_recover_raw(const void *handle,
                       const uint16_t *raw_vis, int vis_h, int vis_w, int raw_stride,
                       const uint8_t *pattern, int pat_h, int pat_w,
                       const float *black4, float white, const float *nom_white4,
                       const float *rgb_cam9, const float *wb4, int flip,
                       double aperture, double seconds, double iso,
                       int full_w, int full_h, float gain,
                       float *rgb2020) {
    if (!handle || !raw_vis || !pattern || !black4 || !rgb_cam9 || !wb4 || !rgb2020) return 0;
    const auto *m = static_cast<const fc15d::Model *>(handle);
    try {
        float cam_to_rec2020[9];
        fc15d::build_cam_to_rec2020(rgb_cam9, wb4, cam_to_rec2020);
        fc15d::RecoveryMap map;
        if (!fc15d::analyze_raw(*m, raw_vis, vis_h, vis_w, raw_stride,
                                pattern, pat_h, pat_w, black4, white, nom_white4,
                                cam_to_rec2020, flip, aperture, seconds, iso, map)) {
            return 0;
        }
        if (map.active) {
            fc15d::apply_region(map, full_w, full_h, 0, 0, full_w, full_h, gain, rgb2020);
        }
        return map.active ? 2 : 1;
    } catch (...) {
        return 0;
    }
}

} // extern "C"
