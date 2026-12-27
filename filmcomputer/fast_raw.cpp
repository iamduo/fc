// GCD-parallel LibRaw 0.22.2 decoder + fused SIMD Lanczos-3 resizer for Mac.
// Matches filmcomputer/photo.py (rawpy postprocess + OIIO lanczos3 resize) bit-for-bit
// on RAW decode and to ~1e-7 on Lanczos-3 resize.
#ifndef ACCELERATE_NEW_LAPACK
#define ACCELERATE_NEW_LAPACK
#endif
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include "libraw/libraw.h"

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <thread>
#include <vector>

namespace {

template <typename F>
void parallelFor(int n, int threshold, F fn) {
    int hw = std::max(1, std::min(16, int(std::thread::hardware_concurrency())));
    int workers = std::min(hw, std::max(1, n / std::max(1, threshold)));
    if (workers <= 1) {
        fn(0, n);
        return;
    }
    auto task = [&](size_t i) {
        fn(int(int64_t(i) * n / workers), int(int64_t(i + 1) * n / workers));
    };
    dispatch_apply_f(size_t(workers), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &task,
                     [](void *p, size_t i) { (*static_cast<decltype(task) *>(p))(i); });
}

struct Tap {
    int index;
    float weight;
};

struct FlatKernel {
    std::vector<int> start;
    std::vector<int> len;
    std::vector<Tap> taps;
    int maxSpan = 1;
};

static FlatKernel buildLanczos3(int src, int dst) {
    FlatKernel fk;
    fk.start.resize(dst);
    fk.len.resize(dst);
    const double s = double(src) / double(dst);
    const double pi = std::acos(-1.0);
    // Match OpenImageIO ImageBufAlgo::resize("lanczos3") filter support & clamped edge extension.
    const double support = 3.0 * std::max(1.0, s);
    const double invS = 1.0 / std::max(1.0, s);
    fk.taps.reserve(size_t(dst) * (int(std::ceil(2.0 * support)) + 2));
    for (int i = 0; i < dst; i++) {
        double x = (double(i) + 0.5) * s - 0.5;
        int j0 = int(std::ceil(x - support));
        int j1 = int(std::floor(x + support));
        fk.start[i] = int(fk.taps.size());
        double total = 0.0;
        for (int j = j0; j <= j1; j++) {
            double d = (x - double(j)) * pi * invS;
            double v = std::abs(d) < 1e-10 ? 1.0 : (std::sin(d) * std::sin(d / 3.0) * 3.0 / (d * d));
            int idx = std::max(0, std::min(src - 1, j));
            fk.taps.push_back({idx, float(v)});
            total += v;
        }
        int cnt = int(fk.taps.size()) - fk.start[i];
        fk.len[i] = cnt;
        float invTotal = float(1.0 / total);
        for (int k = 0; k < cnt; k++) fk.taps[fk.start[i] + k].weight *= invTotal;
        int lo = fk.taps[fk.start[i]].index;
        int hi = fk.taps[fk.start[i] + cnt - 1].index;
        fk.maxSpan = std::max(fk.maxSpan, hi - lo + 1);
    }
    return fk;
}

template <class ReadRow>
static void resizeLanczos3(ReadRow readRow, int srcW, int srcH, float *dst, int dstW, int dstH, bool clampNonNeg) {
    FlatKernel kx = buildLanczos3(srcW, dstW);
    FlatKernel ky = buildLanczos3(srcH, dstH);
    const int capacity = ky.maxSpan;
    const int minRowsPerWorker = std::max(1, 12000 / std::max(1, dstW));
    parallelFor(dstH, minRowsPerWorker, [&](int yBegin, int yEnd) {
        std::vector<float> ring(size_t(3) * dstW * capacity);
        std::vector<float> scratch;
        int next = ky.taps[ky.start[yBegin]].index;
        for (int y = yBegin; y < yEnd; y++) {
            int yStart = ky.start[y];
            int yLen = ky.len[y];
            int yLast = ky.taps[yStart + yLen - 1].index;
            for (; next <= yLast; next++) {
                const float *src = readRow(next, scratch);
                float *mid = ring.data() + size_t(3) * dstW * (next % capacity);
                for (int x = 0; x < dstW; x++) {
                    const Tap *tp = kx.taps.data() + kx.start[x];
                    const int n = kx.len[x];
                    float r = 0.f, g = 0.f, b = 0.f;
                    for (int k = 0; k < n; k++) {
                        const float *p = src + size_t(3) * tp[k].index;
                        const float wt = tp[k].weight;
                        r += p[0] * wt;
                        g += p[1] * wt;
                        b += p[2] * wt;
                    }
                    mid[3 * x + 0] = r;
                    mid[3 * x + 1] = g;
                    mid[3 * x + 2] = b;
                }
            }
            float *row = dst + size_t(3) * dstW * y;
            std::fill_n(row, size_t(3) * dstW, 0.f);
            for (int k = 0; k < yLen; k++) {
                const Tap &t = ky.taps[yStart + k];
                const float *mid = ring.data() + size_t(3) * dstW * (t.index % capacity);
                float w = t.weight;
                vDSP_vsma(mid, 1, &w, row, 1, row, 1, vDSP_Length(size_t(dstW) * 3));
            }
            if (clampNonNeg) {
                for (int x = 0; x < dstW * 3; x++) {
                    if (row[x] < 0.f) row[x] = 0.f;
                }
            }
        }
    });
}

struct RawView {
    const libraw_data_t &img;
    float curveAmount = 0.f;
    float curvePivot = 0.f;

    inline const uint16_t *pixel(int x, int y) const {
        const auto &s = img.sizes;
        if (s.flip & 4) std::swap(x, y);
        if (s.flip & 2) y = s.height - 1 - y;
        if (s.flip & 1) x = s.width - 1 - x;
        return img.image[size_t(y) * s.width + x];
    }

    void readRowFloat(int y, int w, float scale, float *dst) const {
        const auto &s = img.sizes;
        if (s.flip == 0) {
            const uint16_t (*src)[4] = img.image + size_t(y) * s.width;
            for (int x = 0; x < w; x++) {
                dst[3 * x + 0] = float(src[x][0]) * scale;
                dst[3 * x + 1] = float(src[x][1]) * scale;
                dst[3 * x + 2] = float(src[x][2]) * scale;
            }
        } else {
            for (int x = 0; x < w; x++) {
                const uint16_t *p = pixel(x, y);
                dst[3 * x + 0] = float(p[0]) * scale;
                dst[3 * x + 1] = float(p[1]) * scale;
                dst[3 * x + 2] = float(p[2]) * scale;
            }
        }
        if (curveAmount != 0.f) {
            for (int x = 0; x < w; x++) {
                float r = dst[3 * x + 0], g = dst[3 * x + 1], b = dst[3 * x + 2];
                float lum = 0.2627f * r + 0.678f * g + 0.0593f * b;
                float gain = 1.f + curveAmount * lum / (curvePivot + lum);
                dst[3 * x + 0] = r * gain;
                dst[3 * x + 1] = g * gain;
                dst[3 * x + 2] = b * gain;
            }
        }
    }
};

} // namespace

struct FcRawResult {
    int width;
    int height;
    int preview_width;
    int preview_height;
    int meter_width;
    int meter_height;
    int white_level;
    int status;
    double source_peak_fraction;
    double camera_wb[4];
    double daylight_wb[4];
    double rgb_xyz[9];
    float *native_rgb;
    float *preview_rgb;
    float *meter_rgb;
    uint16_t *raw16; // optional exact uint16 output for verification
    char make[68];
    char model[68];
    char version[32];
};

extern "C" {

void fc_raw_free(void *ptr) {
    std::free(ptr);
}

void fc_resize_lanczos3_f32(const float *src, int srcW, int srcH, float *dst, int dstW, int dstH, int clampNonNeg) {
    resizeLanczos3(
        [&](int y, std::vector<float> &) { return src + size_t(3) * srcW * y; },
        srcW, srcH, dst, dstW, dstH, clampNonNeg != 0);
}

void fc_resize_lanczos3_u16(const uint16_t *src, int srcW, int srcH, float *dst, int dstW, int dstH, int clampNonNeg) {
    const float inv = 1.f / 65535.f;
    resizeLanczos3(
        [&](int y, std::vector<float> &buf) {
            buf.resize(size_t(3) * srcW);
            const uint16_t *row = src + size_t(3) * srcW * y;
            for (int x = 0; x < srcW * 3; x++) buf[x] = float(row[x]) * inv;
            return buf.data();
        },
        srcW, srcH, dst, dstW, dstH, clampNonNeg != 0);
}

int fc_raw_decode(const char *path, int use_daylight, int want_meter_sample,
                  int apply_curve, float curve_amount, float curve_pivot,
                  int edge, int want_native, int want_raw16, FcRawResult *out) {
    std::memset(out, 0, sizeof(*out));
    std::snprintf(out->version, sizeof(out->version), "%s", LibRaw::version());
    try {
        auto raw = std::make_unique<LibRaw>();
        int rc = raw->open_file(path);
        if (rc != LIBRAW_SUCCESS) { out->status = rc; return rc; }

        std::snprintf(out->make, sizeof(out->make), "%.64s", raw->imgdata.idata.make);
        std::snprintf(out->model, sizeof(out->model), "%.64s", raw->imgdata.idata.model);

        rc = raw->unpack();
        if (rc != LIBRAW_SUCCESS) { out->status = rc; return rc; }
        raw->recycle_datastream();

        {
            const auto &col = raw->imgdata.color;
            for (int i = 0; i < 4; i++) {
                out->camera_wb[i] = col.cam_mul[i];
                out->daylight_wb[i] = col.pre_mul[i];
            }
            for (int r = 0; r < 3; r++)
                for (int c = 0; c < 3; c++)
                    out->rgb_xyz[r * 3 + c] = col.cam_xyz[r][c];
            out->white_level = int(col.maximum);
        }

        auto &p = raw->imgdata.params;
        p.use_camera_wb = use_daylight ? 0 : 1;
        p.use_auto_wb = 0;
        p.no_auto_bright = 1;
        p.adjust_maximum_thr = 0.0f;
        p.gamm[0] = 1.0;
        p.gamm[1] = 1.0;
        p.output_bps = 16;
        p.output_color = 8; // Rec.2020
        p.highlight = 2; // Blend
        p.bright = 1.0f;

        rc = raw->dcraw_process();
        if (rc != LIBRAW_SUCCESS) { out->status = rc; return rc; }

        const auto &s = raw->imgdata.sizes;
        const int w = (s.flip & 4) ? s.height : s.width;
        const int h = (s.flip & 4) ? s.width : s.height;
        out->width = w;
        out->height = h;

        RawView view{raw->imgdata, apply_curve ? curve_amount : 0.f, apply_curve ? curve_pivot : 0.f};

        // Exact match to sample = a[::4, ::4]; mean(sample.max(axis=-1) == 65535)
        uint64_t peakCount = 0, sampleCount = 0;
        for (int y = 0; y < h; y += 4) {
            for (int x = 0; x < w; x += 4) {
                const uint16_t *px = view.pixel(x, y);
                if (px[0] == 65535 || px[1] == 65535 || px[2] == 65535) peakCount++;
                sampleCount++;
            }
        }
        out->source_peak_fraction = sampleCount ? double(peakCount) / double(sampleCount) : 0.0;

        if (want_meter_sample) {
            int step = std::max(1, int(std::lrint(double(std::max(w, h)) / 512.0)));
            int mw = (w + step - 1) / step;
            int mh = (h + step - 1) / step;
            out->meter_width = mw;
            out->meter_height = mh;
            out->meter_rgb = static_cast<float *>(std::malloc(size_t(mw) * mh * 3 * sizeof(float)));
            if (!out->meter_rgb) { out->status = LIBRAW_UNSUFFICIENT_MEMORY; return out->status; }
            const float inv = 1.f / 65535.f;
            for (int my = 0; my < mh; my++) {
                int sy = my * step;
                float *dst = out->meter_rgb + size_t(my) * mw * 3;
                for (int mx = 0; mx < mw; mx++) {
                    const uint16_t *px = view.pixel(mx * step, sy);
                    dst[3 * mx + 0] = float(px[0]) * inv;
                    dst[3 * mx + 1] = float(px[1]) * inv;
                    dst[3 * mx + 2] = float(px[2]) * inv;
                }
            }
        }

        if (want_raw16) {
            out->raw16 = static_cast<uint16_t *>(std::malloc(size_t(w) * h * 3 * sizeof(uint16_t)));
            if (!out->raw16) { out->status = LIBRAW_UNSUFFICIENT_MEMORY; return out->status; }
            parallelFor(h, std::max(1, 32768 / std::max(1, w)), [&](int y0, int y1) {
                for (int y = y0; y < y1; y++) {
                    uint16_t *dst = out->raw16 + size_t(y) * w * 3;
                    if (s.flip == 0) {
                        const uint16_t (*src)[4] = raw->imgdata.image + size_t(y) * s.width;
                        for (int x = 0; x < w; x++) {
                            dst[3 * x + 0] = src[x][0];
                            dst[3 * x + 1] = src[x][1];
                            dst[3 * x + 2] = src[x][2];
                        }
                    } else {
                        for (int x = 0; x < w; x++) {
                            const uint16_t *px = view.pixel(x, y);
                            dst[3 * x + 0] = px[0];
                            dst[3 * x + 1] = px[1];
                            dst[3 * x + 2] = px[2];
                        }
                    }
                }
            });
        }

        const bool needResize = (edge > 0 && std::max(w, h) > edge);
        const bool needNative = (want_native != 0) || !needResize;
        const float inv = 1.f / 65535.f;

        if (needNative) {
            out->native_rgb = static_cast<float *>(std::malloc(size_t(w) * h * 3 * sizeof(float)));
            if (!out->native_rgb) { out->status = LIBRAW_UNSUFFICIENT_MEMORY; return out->status; }
            parallelFor(h, std::max(1, 32768 / std::max(1, w)), [&](int y0, int y1) {
                for (int y = y0; y < y1; y++) {
                    view.readRowFloat(y, w, inv, out->native_rgb + size_t(y) * w * 3);
                }
            });
        }

        if (needResize) {
            double sc = double(edge) / double(std::max(w, h));
            int pw = std::max(1, int(std::lrint(double(w) * sc)));
            int ph = std::max(1, int(std::lrint(double(h) * sc)));
            out->preview_width = pw;
            out->preview_height = ph;
            out->preview_rgb = static_cast<float *>(std::malloc(size_t(pw) * ph * 3 * sizeof(float)));
            if (!out->preview_rgb) { out->status = LIBRAW_UNSUFFICIENT_MEMORY; return out->status; }
            if (out->native_rgb) {
                // Resize directly from already-converted (and curve-applied) native_rgb
                resizeLanczos3(
                    [&](int y, std::vector<float> &) { return out->native_rgb + size_t(3) * w * y; },
                    w, h, out->preview_rgb, pw, ph, true);
            } else {
                // Stream rows directly from LibRaw buffer without allocating a full-size float raster!
                resizeLanczos3(
                    [&](int y, std::vector<float> &scratch) {
                        scratch.resize(size_t(3) * w);
                        view.readRowFloat(y, w, inv, scratch.data());
                        return scratch.data();
                    },
                    w, h, out->preview_rgb, pw, ph, true);
            }
        }
        out->status = 0;
        return 0;
    } catch (...) {
        out->status = -999;
        return -999;
    }
}

} // extern "C"
