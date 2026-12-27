// Accelerated CPU operations for Film Computer (macOS / Apple Silicon):
//   1. Factored BLAS DGEMM + vForce LUT builders (view 49^3/81^3, scanner 81^3, print 33^3)
//   2. Bit-exact scene reduction + fast C++ Lab Tech pointwise forward evaluator
//   3. 16-core GCD + vForce SIMD deterministic CPU export renderer (matches fast_kernel.cpp)
//   4. Deterministic multi-threaded SIMD sRGB quantization + parallel zlib PNG-16 & TIFF-16 writers
#ifndef ACCELERATE_NEW_LAPACK
#define ACCELERATE_NEW_LAPACK
#endif
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include <zlib.h>

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <thread>
#include <vector>

namespace {

using std::max;
using std::min;
using Quad = float __attribute__((ext_vector_type(4)));
constexpr int CURVE_N = 16384;
constexpr double LN10 = 2.30258509299404568402;

inline int hwWorkers(int cap = 16) {
    int hw = int(std::thread::hardware_concurrency());
    if (hw < 1) hw = 1;
    return min(hw, cap);
}

template <typename F>
void parallelFor(int n, int threshold, F fn) {
    int workers = min(hwWorkers(16), max(1, n / max(1, threshold)));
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

inline float bounded(float x) { return x < 0.f ? 0.f : (x > 1.f ? 1.f : x); }

inline void gamutPixel(float r, float g, float b, float &or_, float &og, float &ob) {
    float y = bounded(0.2126390059f * r + 0.7151686788f * g + 0.0721923154f * b);
    float high = max(r, max(g, b)), low = min(r, min(g, b));
    if (high - y <= 0.85f * (1.f - y) && y - low <= 0.85f * y) {
        or_ = r; og = g; ob = b;
        return;
    }
    float edge = max((high - y) / max(1.f - y, 1e-12f), (y - low) / max(y, 1e-12f));
    if (edge <= 0.85f) {
        or_ = r; og = g; ob = b;
        return;
    }
    float x = edge - 0.85f;
    float s = (0.85f + 0.15f * x / (0.15f + x)) / edge;
    or_ = bounded(y + (r - y) * s);
    og = bounded(y + (g - y) * s);
    ob = bounded(y + (b - y) * s);
}

inline float evalCurve16k(float x, int c, const float *profile) {
    float q = bounded((x + 3.f) * (1.f / 7.f)) * float(CURVE_N);
    int i = min(int(q), CURVE_N - 1);
    const float *p = profile + c * (CURVE_N + 1) + i;
    return p[0] + (p[1] - p[0]) * (q - float(i));
}

inline Quad mixQ(Quad a, Quad b, float t) { return a + (b - a) * t; }

inline Quad triLUT(const Quad *cells, int n, float r, float g, float b) {
    float x = bounded(r) * float(n - 1);
    float y = bounded(g) * float(n - 1);
    float z = bounded(b) * float(n - 1);
    int i = min(int(x), n - 2), j = min(int(y), n - 2), k = min(int(z), n - 2);
    x -= float(i); y -= float(j); z -= float(k);
    const Quad *p = cells + (i * n + j) * n + k;
    const Quad *q = p + n * n;
    Quad a = mixQ(mixQ(p[0], p[1], z), mixQ(p[n], p[n + 1], z), y);
    Quad b0 = mixQ(mixQ(q[0], q[1], z), mixQ(q[n], q[n + 1], z), y);
    return mixQ(a, b0, x);
}

inline int reflectIdx(int i, int size) {
    if (i >= 0 && i < size) return i;
    int j = i % (2 * size);
    if (j < 0) j += size * 2;
    return j < size ? j : 2 * size - 1 - j;
}

static int fold4Box(const int radii[4], float outTaps[25]) {
    double cur[51] = {};
    int curR = 0;
    cur[0] = 1.0;
    for (int k = 0; k < 4; ++k) {
        int r = radii[k];
        int nextR = curR + r;
        double next[51] = {};
        double inv = 1.0 / double(2 * r + 1);
        for (int i = -curR; i <= curR; ++i) {
            double v = cur[i + curR] * inv;
            for (int d = -r; d <= r; ++d) next[i + d + nextR] += v;
        }
        std::memcpy(cur, next, sizeof(double) * size_t(2 * nextR + 1));
        curR = nextR;
    }
    for (int i = 0; i <= curR; ++i) outTaps[i] = float(cur[curR + i]);
    return curR;
}

static void scanEvalPoint(const double e[3], const double unmix[9], const double matrix[9],
                          double strength, double kHill, double rgbOut[3]) {
    double hIl[3], h[3];
    for (int i = 0; i < 3; i++) {
        hIl[i] = -(unmix[i * 3 + 0] * e[0] + unmix[i * 3 + 1] * e[1] + unmix[i * 3 + 2] * e[2]);
        h[i] = hIl[i];
    }
    if (strength != 0.0) {
        for (int it = 0; it < 5; it++) {
            double mean = (h[0] + h[1] + h[2]) / 3.0;
            for (int i = 0; i < 3; i++) {
                double th = std::tanh((h[i] - mean) / 0.7);
                h[i] -= (h[i] + strength * 0.7 * th - hIl[i]) /
                        (1.0 + strength * (1.0 - th * th) * (2.0 / 3.0));
            }
        }
    }
    double lin[3];
    for (int i = 0; i < 3; i++) {
        double hc = h[i] < -4.5 ? -4.5 : (h[i] > 4.5 ? 4.5 : h[i]);
        lin[i] = 0.18 * std::exp(LN10 * hc);
    }
    double srgb[3];
    for (int i = 0; i < 3; i++)
        srgb[i] = matrix[i * 3 + 0] * lin[0] + matrix[i * 3 + 1] * lin[1] + matrix[i * 3 + 2] * lin[2];
    double y = max(0.2126390059 * srgb[0] + 0.7151686788 * srgb[1] + 0.0721923154 * srgb[2], 1e-12);
    double low = min(srgb[0], min(srgb[1], srgb[2]));
    double s = low < 0.0 ? y / max(y - low, 1e-12) : 1.0;
    double rgb[3];
    for (int i = 0; i < 3; i++) rgb[i] = (y + (srgb[i] - y) * s) * kHill;
    static constexpr double inRaw[3][3] = {
        {0.59719, 0.35458, 0.04823},
        {0.07600, 0.90834, 0.01566},
        {0.02840, 0.13383, 0.83777},
    };
    static constexpr double outRaw[3][3] = {
        {1.60475, -0.53108, -0.07367},
        {-0.10208, 1.10813, -0.00605},
        {-0.00327, -0.07276, 1.07602},
    };
    double v[3];
    for (int i = 0; i < 3; i++) {
        double rs = inRaw[i][0] + inRaw[i][1] + inRaw[i][2];
        double x = max((inRaw[i][0] * rgb[0] + inRaw[i][1] * rgb[1] + inRaw[i][2] * rgb[2]) / rs, 0.0);
        double rrt = (x * (x + 0.0245786) - 0.000090537) / (x * (0.983729 * x + 0.4329510) + 0.238081);
        v[i] = max(rrt, 1e-6);
    }
    for (int i = 0; i < 3; i++) {
        double rs = outRaw[i][0] + outRaw[i][1] + outRaw[i][2];
        rgbOut[i] = (outRaw[i][0] * v[0] + outRaw[i][1] * v[1] + outRaw[i][2] * v[2]) / rs;
    }
}

static void writeBE32(std::vector<uint8_t> &buf, uint32_t v) {
    buf.push_back(uint8_t((v >> 24) & 0xFF));
    buf.push_back(uint8_t((v >> 16) & 0xFF));
    buf.push_back(uint8_t((v >> 8) & 0xFF));
    buf.push_back(uint8_t(v & 0xFF));
}

static void appendPngChunk(std::vector<uint8_t> &buf, const char type[4], const uint8_t *data, size_t len) {
    writeBE32(buf, uint32_t(len));
    size_t start = buf.size();
    buf.insert(buf.end(), type, type + 4);
    if (len > 0) buf.insert(buf.end(), data, data + len);
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, buf.data() + start, uInt(4 + len));
    writeBE32(buf, uint32_t(crc));
}

// Helper for 1D packed Quad Gaussian convolution (L1-tiled over 256-pixel strips)
static void rowGaussQ(const Quad *src, Quad *dst, int width, int radius, const float *weights) {
    auto edge = [&](int i) {
        Quad val = src[i] * weights[0];
        for (int j = 1; j <= radius; ++j)
            val += (src[reflectIdx(i - j, width)] + src[reflectIdx(i + j, width)]) * weights[j];
        dst[i] = val;
    };
    int i = 0;
    for (; i < min(radius, width); ++i) edge(i);
    const int midEnd = width - radius;
    if (i < midEnd) {
        const float w0 = weights[0];
        constexpr int TILE = 256;
        for (int t0 = i; t0 < midEnd; t0 += TILE) {
            int t1 = min(midEnd, t0 + TILE);
            for (int a = t0; a < t1; ++a) dst[a] = src[a] * w0;
            for (int j = 1; j <= radius; ++j) {
                float k = weights[j];
                for (int a = t0; a < t1; ++a) dst[a] += (src[a - j] + src[a + j]) * k;
            }
        }
        i = midEnd;
    }
    for (; i < width; ++i) edge(i);
}

static void colGaussQ(const Quad *src, Quad *dst, int h, int w, int y, int radius, const float *weights) {
    const Quad *p = src + size_t(y) * w;
    const float w0 = weights[0];
    constexpr int TILE = 256;
    for (int t0 = 0; t0 < w; t0 += TILE) {
        int t1 = min(w, t0 + TILE);
        for (int x = t0; x < t1; ++x) dst[x] = p[x] * w0;
        for (int j = 1; j <= radius; ++j) {
            const Quad *a = src + size_t(reflectIdx(y - j, h)) * w;
            const Quad *b = src + size_t(reflectIdx(y + j, h)) * w;
            float k = weights[j];
            for (int x = t0; x < t1; ++x) dst[x] += (a[x] + b[x]) * k;
        }
    }
}

// Per-channel weighted 1D Quad Gaussian (for RGB with distinct radii/taps in ONE pass!)
static void rowGaussPerChQ(const Quad *src, Quad *dst, int width, int radius, const Quad *weights) {
    auto edge = [&](int i) {
        Quad val = src[i] * weights[0];
        for (int j = 1; j <= radius; ++j)
            val += (src[reflectIdx(i - j, width)] + src[reflectIdx(i + j, width)]) * weights[j];
        dst[i] = val;
    };
    int i = 0;
    for (; i < min(radius, width); ++i) edge(i);
    if (i < width - radius) {
        Quad w0 = weights[0];
        for (int a = i; a < width - radius; ++a) dst[a] = src[a] * w0;
        for (int j = 1; j <= radius; ++j) {
            Quad k = weights[j];
            for (int a = i; a < width - radius; ++a) dst[a] += (src[a - j] + src[a + j]) * k;
        }
        i = width - radius;
    }
    for (; i < width; ++i) edge(i);
}

static void colGaussPerChQ(const Quad *src, Quad *dst, int h, int w, int y, int radius, const Quad *weights) {
    const Quad *p = src + size_t(y) * w;
    Quad w0 = weights[0];
    for (int x = 0; x < w; ++x) dst[x] = p[x] * w0;
    for (int j = 1; j <= radius; ++j) {
        const Quad *a = src + size_t(reflectIdx(y - j, h)) * w;
        const Quad *b = src + size_t(reflectIdx(y + j, h)) * w;
        Quad k = weights[j];
        for (int x = 0; x < w; ++x) dst[x] += (a[x] + b[x]) * k;
    }
}

static void boxRGB(const Quad *src, Quad *temp, Quad *out, int w, int h, int radius) {
    const double scale = 1.0 / double(1 + 2 * radius);
    parallelFor(h, max(1, 24576 / max(1, w)), [=](int begin, int end) {
        for (int y = begin; y < end; ++y) {
            const Quad *a = src + size_t(y) * w;
            Quad *dst = temp + size_t(y) * w;
            double s0 = 0.0, s1 = 0.0, s2 = 0.0;
            for (int i = -radius; i <= radius; ++i) {
                Quad q = a[reflectIdx(i, w)];
                s0 += q[0]; s1 += q[1]; s2 += q[2];
            }
            dst[0] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            int i = 1;
            int lim1 = min(w, radius + 1);
            for (; i < lim1; ++i) {
                Quad add = a[reflectIdx(i + radius, w)], sub = a[reflectIdx(i - radius - 1, w)];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
            int lim2 = w - radius;
            for (; i < lim2; ++i) {
                Quad add = a[i + radius], sub = a[i - radius - 1];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
            for (; i < w; ++i) {
                Quad add = a[reflectIdx(i + radius, w)], sub = a[reflectIdx(i - radius - 1, w)];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
        }
    });
    // Split vertically into row bands so every row read/write streams sequentially
    // across x=0..w-1 (hardware prefetcher + zero TLB thrashing).
    int workers = min(hwWorkers(16), max(1, h / max(64, 2 * radius)));
    auto runBand = [&](int y0, int y1) {
        std::vector<double> st(size_t(w) * 3, 0.0);
        double *sum = st.data();
        for (int j = y0 - radius; j <= y0 + radius; ++j) {
            const Quad *b = temp + size_t(reflectIdx(j, h)) * w;
            for (int x = 0; x < w; ++x) {
                sum[3 * x + 0] += b[x][0];
                sum[3 * x + 1] += b[x][1];
                sum[3 * x + 2] += b[x][2];
            }
        }
        Quad *d0 = out + size_t(y0) * w;
        for (int x = 0; x < w; ++x)
            d0[x] = Quad{float(sum[3 * x] * scale), float(sum[3 * x + 1] * scale), float(sum[3 * x + 2] * scale), 0.f};
        for (int y = y0 + 1; y < y1; ++y) {
            const Quad *a = temp + size_t(reflectIdx(y - radius - 1, h)) * w;
            const Quad *b = temp + size_t(reflectIdx(y + radius, h)) * w;
            Quad *d = out + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                double s0 = sum[3 * x + 0] + double(b[x][0]) - double(a[x][0]);
                double s1 = sum[3 * x + 1] + double(b[x][1]) - double(a[x][1]);
                double s2 = sum[3 * x + 2] + double(b[x][2]) - double(a[x][2]);
                sum[3 * x + 0] = s0; sum[3 * x + 1] = s1; sum[3 * x + 2] = s2;
                d[x] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
        }
    };
    if (workers <= 1) {
        runBand(0, h);
    } else {
        auto task = [&](size_t t) {
            runBand(int(int64_t(t) * h / workers), int(int64_t(t + 1) * h / workers));
        };
        dispatch_apply_f(size_t(workers), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &task,
                         [](void *p, size_t i) { (*static_cast<decltype(task) *>(p))(i); });
    }
}

static void box1Ch(const float *src, float *temp, float *out, int w, int h, int radius) {
    const double scale = 1.0 / double(1 + 2 * radius);
    parallelFor(h, max(1, 32768 / max(1, w)), [=](int begin, int end) {
        for (int y = begin; y < end; ++y) {
            const float *a = src + size_t(y) * w;
            float *dst = temp + size_t(y) * w;
            double sum = 0.0;
            for (int i = -radius; i <= radius; ++i) sum += a[reflectIdx(i, w)];
            dst[0] = float(sum * scale);
            int i = 1;
            int lim1 = min(w, radius + 1);
            for (; i < lim1; ++i) {
                sum += double(a[reflectIdx(i + radius, w)]) - double(a[reflectIdx(i - radius - 1, w)]);
                dst[i] = float(sum * scale);
            }
            int lim2 = w - radius;
            for (; i < lim2; ++i) {
                sum += double(a[i + radius]) - double(a[i - radius - 1]);
                dst[i] = float(sum * scale);
            }
            for (; i < w; ++i) {
                sum += double(a[reflectIdx(i + radius, w)]) - double(a[reflectIdx(i - radius - 1, w)]);
                dst[i] = float(sum * scale);
            }
        }
    });
    parallelFor(w, max(48, 32768 / max(1, h)), [=](int begin, int end) {
        const int width = end - begin;
        std::vector<double> st(width, 0.0);
        double *sum = st.data();
        for (int j = -radius; j <= radius; ++j) {
            const float *b = temp + size_t(reflectIdx(j, h)) * w + begin;
            for (int x = 0; x < width; ++x) sum[x] += b[x];
        }
        for (int x = 0; x < width; ++x) out[begin + x] = float(sum[x] * scale);
        for (int y = 1; y < h; ++y) {
            const float *a = temp + size_t(reflectIdx(y - radius - 1, h)) * w + begin;
            const float *b = temp + size_t(reflectIdx(y + radius, h)) * w + begin;
            float *d = out + size_t(y) * w + begin;
            for (int x = 0; x < width; ++x) {
                sum[x] += double(b[x]) - double(a[x]);
                d[x] = float(sum[x] * scale);
            }
        }
    });
}

} // namespace

extern "C" {

// -----------------------------------------------------------------------------
// 1. BLAS DGEMM + vForce LUT builders
// -----------------------------------------------------------------------------

// dye: [3 x nBand] row-major, fmax: [3], out_ab: [n*n x nBand], out_d: [n x nBand]
void fc_build_trans_factor(const double *dye, const double *fmax, int nBand, int n,
                           double *out_ab, double *out_d) {
    std::vector<double> terms(size_t(3) * n * nBand);
    for (int c = 0; c < 3; c++) {
        double scale = -LN10 * fmax[c] / double(n - 1);
        double *tc = terms.data() + size_t(c) * n * nBand;
        for (int i = 0; i < n; i++) {
            double s = scale * i;
            double *row = tc + size_t(i) * nBand;
            for (int j = 0; j < nBand; j++) row[j] = dye[c * nBand + j] * s;
        }
        int cnt = n * nBand;
        vvexp(tc, tc, &cnt);
    }
    const double *t0 = terms.data();
    const double *t1 = terms.data() + size_t(n) * nBand;
    const double *t2 = terms.data() + size_t(2) * n * nBand;
    for (int i0 = 0; i0 < n; i0++) {
        const double *a = t0 + size_t(i0) * nBand;
        for (int i1 = 0; i1 < n; i1++) {
            const double *b = t1 + size_t(i1) * nBand;
            double *dst = out_ab + size_t(i0 * n + i1) * nBand;
            for (int j = 0; j < nBand; j++) dst[j] = a[j] * b[j];
        }
    }
    std::memcpy(out_d, t2, sizeof(double) * size_t(n) * nBand);
}

// Build 3D view or print LUT (n^3 x 4 float32):
//   mode == 0 -> log2(T @ weights)         (view LUT, n = 49 or 81)
//   mode == 1 -> log10(max(T @ weights, 1e-15)) (print LUT, n = 33)
// dye: [3 x nBand], ceiling: [3], weights: [nBand x 3]
int fc_build_spectral_lut(const double *dye, const double *ceiling, const double *weights,
                          int nBand, int n, int mode, float *out_quad) {
    const int n3 = n * n * n;
    std::vector<double> ab(size_t(n) * n * nBand);
    std::vector<double> d(size_t(n) * nBand);
    fc_build_trans_factor(dye, ceiling, nBand, n, ab.data(), d.data());
    const int cols = n * 3;
    std::vector<double> M(size_t(nBand) * cols);
    for (int j = 0; j < nBand; j++) {
        double w0 = weights[j * 3 + 0], w1 = weights[j * 3 + 1], w2 = weights[j * 3 + 2];
        double *row = M.data() + size_t(j) * cols;
        for (int i2 = 0; i2 < n; i2++) {
            double dv = d[size_t(i2) * nBand + j];
            row[i2 * 3 + 0] = dv * w0;
            row[i2 * 3 + 1] = dv * w1;
            row[i2 * 3 + 2] = dv * w2;
        }
    }
    std::vector<double> res(size_t(n3) * 3);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                n * n, cols, nBand, 1.0,
                ab.data(), nBand, M.data(), cols, 0.0, res.data(), cols);
    std::atomic<int> bad(0);
    parallelFor(n3, 8192, [&](int first, int last) {
        int cnt = (last - first) * 3;
        double *p = res.data() + size_t(first) * 3;
        if (mode == 1) {
            for (int k = 0; k < cnt; k++) if (p[k] < 1e-15) p[k] = 1e-15;
            vvlog10(p, p, &cnt);
        } else {
            vvlog2(p, p, &cnt);
        }
        int localBad = 0;
        for (int i = first; i < last; i++) {
            const double *q = res.data() + size_t(i) * 3;
            float r = float(q[0]), g = float(q[1]), b = float(q[2]);
            if (!std::isfinite(r) || !std::isfinite(g) || !std::isfinite(b)) localBad = 1;
            float *dst = out_quad + size_t(i) * 4;
            dst[0] = r; dst[1] = g; dst[2] = b; dst[3] = 0.f;
        }
        if (localBad) bad.store(1, std::memory_order_relaxed);
    });
    return bad.load() ? 0 : 1;
}

// Fast print LUT from cached (ab, d) factor: ~0.05 ms!
void fc_build_print_lut_from_factor(const double *ab, const double *d, const double *lamp,
                                    int nBand, int n, float *out_quad) {
    const int n3 = n * n * n;
    const int cols = n * 3;
    std::vector<double> M(size_t(nBand) * cols);
    for (int j = 0; j < nBand; j++) {
        double w0 = lamp[j * 3 + 0], w1 = lamp[j * 3 + 1], w2 = lamp[j * 3 + 2];
        double *row = M.data() + size_t(j) * cols;
        for (int i2 = 0; i2 < n; i2++) {
            double dv = d[size_t(i2) * nBand + j];
            row[i2 * 3 + 0] = dv * w0;
            row[i2 * 3 + 1] = dv * w1;
            row[i2 * 3 + 2] = dv * w2;
        }
    }
    thread_local std::vector<double> res;
    if (res.size() < size_t(n3) * 3) res.resize(size_t(n3) * 3);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                n * n, cols, nBand, 1.0,
                ab, nBand, M.data(), cols, 0.0, res.data(), cols);
    int cnt = n3 * 3;
    double *p = res.data();
    for (int k = 0; k < cnt; k++) if (p[k] < 1e-15) p[k] = 1e-15;
    vvlog10(p, p, &cnt);
    for (int i = 0; i < n3; i++) {
        float *dst = out_quad + size_t(i) * 4;
        dst[0] = float(p[3 * i + 0]);
        dst[1] = float(p[3 * i + 1]);
        dst[2] = float(p[3 * i + 2]);
        dst[3] = 0.f;
    }
}

// Parallel scanner 3D view LUT (matches papers.prepared scanner branch)
void fc_build_scanner_lut(const double *unmix, const double *matrix, double strength, double kHill,
                          const double *srgbToXyz, double eMin, double eMax, int n, float *out_quad) {
    const int n3 = n * n * n;
    const double step = (eMax - eMin) / double(n - 1);
    parallelFor(n3, 4096, [&](int first, int last) {
        for (int i = first; i < last; i++) {
            double e[3] = {
                eMin + step * double(i / (n * n)),
                eMin + step * double((i / n) % n),
                eMin + step * double(i % n),
            };
            double rgb[3];
            scanEvalPoint(e, unmix, matrix, strength, kHill, rgb);
            float *dst = out_quad + size_t(i) * 4;
            for (int c = 0; c < 3; c++) {
                double xyz = srgbToXyz[c * 3 + 0] * rgb[0] + srgbToXyz[c * 3 + 1] * rgb[1] + srgbToXyz[c * 3 + 2] * rgb[2];
                dst[c] = float(std::log2(max(xyz, 1e-12)));
            }
            dst[3] = 0.f;
        }
    });
}

// -----------------------------------------------------------------------------
// 2. Scene reduction (bit-exact with scene._reduce) + Lab Tech fast forward
// -----------------------------------------------------------------------------

int fc_scene_reduce(const float *rgb, int h, int w, int dstH, int dstW, int nStrat, double *out) {
    std::vector<int> ys(size_t(nStrat) * dstH);
    std::vector<int> xs(size_t(nStrat) * dstW);
    for (int j = 0; j < nStrat; j++) {
        for (int r = 0; r < dstH; r++)
            ys[size_t(j) * dstH + r] = int((double(r) + (double(j) + 0.5) / double(nStrat)) * double(h) / double(dstH));
        for (int c = 0; c < dstW; c++)
            xs[size_t(j) * dstW + c] = int((double(c) + (double(j) + 0.5) / double(nStrat)) * double(w) / double(dstW));
    }
    const double denom = double(nStrat * nStrat);
    std::atomic<int> nonFinite(0);
    parallelFor(dstH, max(1, dstH / 16), [&](int r0, int r1) {
        int bad = 0;
        for (int r = r0; r < r1; r++) {
            double *row = out + size_t(r) * dstW * 3;
            std::memset(row, 0, sizeof(double) * size_t(dstW) * 3);
            for (int j = 0; j < nStrat; j++) {
                const float *srcRow = rgb + size_t(ys[size_t(j) * dstH + r]) * w * 3;
                for (int i = 0; i < nStrat; i++) {
                    const int *xrow = xs.data() + size_t(i) * dstW;
                    for (int c = 0; c < dstW; c++) {
                        const float *px = srcRow + size_t(xrow[c]) * 3;
                        row[3 * c + 0] += double(px[0]);
                        row[3 * c + 1] += double(px[1]);
                        row[3 * c + 2] += double(px[2]);
                    }
                }
            }
            for (int k = 0; k < dstW * 3; k++) {
                double v = row[k];
                if (!std::isfinite(v)) bad = 1;
                v /= denom;
                row[k] = v > 0.0 ? v : 0.0;
            }
        }
        if (bad) nonFinite.store(1, std::memory_order_relaxed);
    });
    return nonFinite.load() ? 0 : 1;
}

// Fast piecewise-cubic PCHIP curve + spectral transmit + gamut for Lab Tech (_Objective._eval_forward).
// filmKnots/paperKnots: 3 channels, each length nKnots (same knots count across channels).
// coeffs: [3, 4, nKnots-1] row-major double (matches PPoly.c transposed per channel).
static void evalPchipBatch(const double *in, int nPts,
                           const double *knots, const double *coeffs, int nKnots,
                           double lo, double hi, double *out) {
    const int segs = nKnots - 1;
    for (int c = 0; c < 3; c++) {
        const double *kn = knots + size_t(c) * nKnots;
        const double *cc = coeffs + size_t(c) * 4 * segs;
        for (int i = 0; i < nPts; i++) {
            double v = in[3 * i + c];
            if (v < lo) v = lo;
            if (v > hi) v = hi;
            int idx = int(std::upper_bound(kn, kn + segs, v) - kn) - 1;
            if (idx < 0) idx = 0;
            if (idx >= segs) idx = segs - 1;
            double dx = v - kn[idx];
            double c0 = cc[0 * segs + idx], c1 = cc[1 * segs + idx],
                   c2 = cc[2 * segs + idx], c3 = cc[3 * segs + idx];
            out[3 * i + c] = ((c0 * dx + c1) * dx + c2) * dx + c3;
        }
    }
}

static void transmitBatch(const double *d, int nPts, const double *dye, const double *weights,
                          int nBand, double *out) {
    // T[nPts x nBand] = exp(-ln10 * (d[nPts x 3] * dye[3 x nBand]))
    // out[nPts x 3] = T[nPts x nBand] * weights[nBand x 3]
    std::vector<double> T(size_t(nPts) * nBand);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                nPts, nBand, 3, -LN10, d, 3, dye, nBand, 0.0, T.data(), nBand);
    int cnt = nPts * nBand;
    vvexp(T.data(), T.data(), &cnt);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                nPts, 3, nBand, 1.0, T.data(), nBand, weights, 3, 0.0, out, 3);
}

void fc_lab_eval_forward(
    const double *baseH, int nPts, int nBand,
    double filmEv, double printEv, const double *bias,
    int hasPaper, int isScanner,
    const double *filmKnots, const double *filmCoeffs, int filmNKnots, double filmLo, double filmHi,
    const double *filmDye, const double *correction,
    const double *lamp, const double *filters,
    const double *paperKnots, const double *paperCoeffs, int paperNKnots, double paperLo, double paperHi,
    const double *paperDye, const double *view,
    const double *scanUnmix, const double *scanMatrix, double scanStrength, double scanKHill,
    double *outRGB) {
    constexpr double LOG2_10 = 0.3010299956639812;
    std::vector<double> h(size_t(nPts) * 3), d(size_t(nPts) * 3);
    double shift[3] = {LOG2_10 * filmEv, LOG2_10 * filmEv, LOG2_10 * filmEv};
    if (!hasPaper) {
        for (int c = 0; c < 3; c++)
            shift[c] += correction[c * 2 + 0] * bias[0] + correction[c * 2 + 1] * bias[1];
    }
    for (int i = 0; i < nPts; i++)
        for (int c = 0; c < 3; c++)
            h[3 * i + c] = baseH[3 * i + c] + shift[c];
    evalPchipBatch(h.data(), nPts, filmKnots, filmCoeffs, filmNKnots, filmLo, filmHi, d.data());

    std::vector<double> rgb(size_t(nPts) * 3);
    if (hasPaper) {
        std::vector<double> lampFilt(size_t(nBand) * 3);
        for (int j = 0; j < nBand; j++) {
            double g = std::exp(LN10 * (filters[j * 2 + 0] * bias[0] + filters[j * 2 + 1] * bias[1]));
            lampFilt[j * 3 + 0] = lamp[j * 3 + 0] * g;
            lampFilt[j * 3 + 1] = lamp[j * 3 + 1] * g;
            lampFilt[j * 3 + 2] = lamp[j * 3 + 2] * g;
        }
        std::vector<double> pe(size_t(nPts) * 3);
        transmitBatch(d.data(), nPts, filmDye, lampFilt.data(), nBand, pe.data());
        int cnt = nPts * 3;
        for (int k = 0; k < cnt; k++) if (pe[k] < 1e-15) pe[k] = 1e-15;
        vvlog10(pe.data(), pe.data(), &cnt);
        double pev = LOG2_10 * printEv;
        for (int k = 0; k < cnt; k++) pe[k] += pev;
        if (isScanner) {
            for (int i = 0; i < nPts; i++)
                scanEvalPoint(pe.data() + 3 * i, scanUnmix, scanMatrix, scanStrength, scanKHill, rgb.data() + 3 * i);
        } else {
            std::vector<double> pd(size_t(nPts) * 3);
            evalPchipBatch(pe.data(), nPts, paperKnots, paperCoeffs, paperNKnots, paperLo, paperHi, pd.data());
            transmitBatch(pd.data(), nPts, paperDye, view, nBand, rgb.data());
        }
    } else {
        transmitBatch(d.data(), nPts, filmDye, view, nBand, rgb.data());
    }

    // Double-precision material._gamut
    for (int i = 0; i < nPts; i++) {
        double r = rgb[3 * i + 0], g = rgb[3 * i + 1], b = rgb[3 * i + 2];
        double y = 0.2126390059 * r + 0.7151686788 * g + 0.0721923154 * b;
        if (y < 0.0) y = 0.0; else if (y > 1.0) y = 1.0;
        double hi = max(r, max(g, b)), lo = min(r, min(g, b));
        double edge = max((hi - y) / max(1.0 - y, 1e-12), (y - lo) / max(y, 1e-12));
        double e = max(0.0, edge - 0.85);
        double scale = 1.0 - e * e / max((0.15 + e) * edge, 1e-24);
        double o0 = y + (r - y) * scale;
        double o1 = y + (g - y) * scale;
        double o2 = y + (b - y) * scale;
        outRGB[3 * i + 0] = o0 < 0.0 ? 0.0 : (o0 > 1.0 ? 1.0 : o0);
        outRGB[3 * i + 1] = o1 < 0.0 ? 0.0 : (o1 > 1.0 ? 1.0 : o1);
        outRGB[3 * i + 2] = o2 < 0.0 ? 0.0 : (o2 > 1.0 ? 1.0 : o2);
    }
}

// -----------------------------------------------------------------------------
// 3. Fast 16-core GCD + vForce deterministic CPU export kernels
// -----------------------------------------------------------------------------

void fc_fast_neutral(int n, const float *in, float *out, const float *gains, const float *matrix) {
    const float g0 = gains[0], g1 = gains[1], g2 = gains[2];
    const float m0 = matrix[0], m1 = matrix[1], m2 = matrix[2],
                m3 = matrix[3], m4 = matrix[4], m5 = matrix[5],
                m6 = matrix[6], m7 = matrix[7], m8 = matrix[8];
    parallelFor(n, 32768, [=](int begin, int end) {
        for (int i = begin; i < end; ++i) {
            float r = max(0.f, in[3 * i + 0]) * g0;
            float g = max(0.f, in[3 * i + 1]) * g1;
            float b = max(0.f, in[3 * i + 2]) * g2;
            float y = r * 0.262700212f + g * 0.6779980715f + b * 0.0593017165f;
            float a = max(0.f, y - 0.18f);
            float z = y <= 0.18f ? 1.f : (0.18f + 0.82f * a / (0.82f + a)) / y;
            float pr = z * (m0 * r + m3 * g + m6 * b);
            float pg = z * (m1 * r + m4 * g + m7 * b);
            float pb = z * (m2 * r + m5 * g + m8 * b);
            gamutPixel(pr, pg, pb, out[3 * i + 0], out[3 * i + 1], out[3 * i + 2]);
        }
    });
}

void fc_fast_expose(int n, const float *in, float *out, int grid, const Quad *table) {
    const int stride = grid + 2;
    const float fgrid = float(grid);
    parallelFor(n, 24576, [=](int begin, int end) {
        for (int i = begin; i < end; ++i) {
            float r = max(0.f, in[3 * i + 0]);
            float g = max(0.f, in[3 * i + 1]);
            float b = max(0.f, in[3 * i + 2]);
            float power = (r + g) + b;
            float f = fgrid / max(1e-30f, power);
            float x = r * f, y = g * f;
            int a = min(int(x), grid), s = min(int(y), grid);
            x -= float(a); y -= float(s);
            const Quad *p = table + a * stride + s;
            Quad c = p[0], v = p[1], u = p[stride];
            Quad val = (c + (u - c) * x + (v - c) * y - (p[stride + 1] + c - u - v) * min(0.f, 1.f - x - y)) * power;
            out[3 * i + 0] = val[0];
            out[3 * i + 1] = val[1];
            out[3 * i + 2] = val[2];
        }
    });
}

void fc_fast_develop(int n, float *field, const float *shifts, float strength, const float *film) {
    const float s0 = shifts[0], s1 = shifts[1], s2 = shifts[2];
    const float str07 = strength * 0.7f;
    const float inv07 = 1.f / 0.7f;
    const float invMid = 1.f / 0.18f;
    parallelFor(n, 16384, [=](int begin, int end) {
        constexpr int CHUNK = 1024;
        float buf[CHUNK * 3];
        float diff[CHUNK * 3];
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos);
            int total = cnt * 3;
            float *fp = field + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = fp[k] * invMid;
                buf[k] = v > 1e-12f ? v : 1e-12f;
            }
            vvlog10f(buf, buf, &total);
            if (strength != 0.f) {
                for (int i = 0; i < cnt; ++i) {
                    float r = buf[3 * i], g = buf[3 * i + 1], b = buf[3 * i + 2];
                    float avg = (r + g + b) * (1.f / 3.f);
                    diff[3 * i + 0] = (r - avg) * inv07;
                    diff[3 * i + 1] = (g - avg) * inv07;
                    diff[3 * i + 2] = (b - avg) * inv07;
                }
                vvtanhf(diff, diff, &total);
                for (int i = 0; i < cnt; ++i) {
                    fp[3 * i + 0] = evalCurve16k(buf[3 * i + 0] + s0 + str07 * diff[3 * i + 0], 0, film);
                    fp[3 * i + 1] = evalCurve16k(buf[3 * i + 1] + s1 + str07 * diff[3 * i + 1], 1, film);
                    fp[3 * i + 2] = evalCurve16k(buf[3 * i + 2] + s2 + str07 * diff[3 * i + 2], 2, film);
                }
            } else {
                for (int i = 0; i < cnt; ++i) {
                    fp[3 * i + 0] = evalCurve16k(buf[3 * i + 0] + s0, 0, film);
                    fp[3 * i + 1] = evalCurve16k(buf[3 * i + 1] + s1, 1, film);
                    fp[3 * i + 2] = evalCurve16k(buf[3 * i + 2] + s2, 2, film);
                }
            }
        }
    });
}

void fc_fast_finish(int n, float *field, const float *inv_film,
                    int lamp_n, const Quad *lamp, float paper_ev, const float *paper,
                    const float *inv_paper, int view_n, const Quad *view, const float *matrix) {
    const float if0 = inv_film[0], if1 = inv_film[1], if2 = inv_film[2];
    const float ip0 = inv_paper[0], ip1 = inv_paper[1], ip2 = inv_paper[2];
    const float m0 = matrix[0], m1 = matrix[1], m2 = matrix[2],
                m3 = matrix[3], m4 = matrix[4], m5 = matrix[5],
                m6 = matrix[6], m7 = matrix[7], m8 = matrix[8];
    parallelFor(n, 16384, [=](int begin, int end) {
        constexpr int CHUNK = 1024;
        float buf[CHUNK * 3];
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos);
            int total = cnt * 3;
            float *fp = field + size_t(pos) * 3;
            for (int i = 0; i < cnt; ++i) {
                float a = fp[3 * i + 0] * if0, b = fp[3 * i + 1] * if1, c = fp[3 * i + 2] * if2;
                if (lamp_n) {
                    Quad e = triLUT(lamp, lamp_n, a, b, c);
                    a = evalCurve16k(e[0] + paper_ev, 0, paper) * ip0;
                    b = evalCurve16k(e[1] + paper_ev, 1, paper) * ip1;
                    c = evalCurve16k(e[2] + paper_ev, 2, paper) * ip2;
                }
                Quad logxyz = triLUT(view, view_n, a, b, c);
                buf[3 * i + 0] = logxyz[0];
                buf[3 * i + 1] = logxyz[1];
                buf[3 * i + 2] = logxyz[2];
            }
            vvexp2f(buf, buf, &total);
            for (int i = 0; i < cnt; ++i) {
                float x = buf[3 * i + 0], y = buf[3 * i + 1], z = buf[3 * i + 2];
                float r = x * m0 + y * m3 + z * m6;
                float g = x * m1 + y * m4 + z * m7;
                float b = x * m2 + y * m5 + z * m8;
                gamutPixel(r, g, b, fp[3 * i + 0], fp[3 * i + 1], fp[3 * i + 2]);
            }
        }
    });
}

void *fc_alloc(size_t bytes) { return std::malloc(bytes); }
void fc_free(void *ptr) { std::free(ptr); }

// Packed RGB blur (shared radius or 4-box) from srcField into dstField:
//   combine == 0: dst = dst * (1 - amt) + blur * amt
//   combine == 1: dst = dst + amt * 0.08 * tanh((dst - blur) / 0.08)
//   combine == 2: dst = dst + blur * amt   (spectral halation accumulate)
// scratchA / scratchB are optional caller-owned uninitialized buffers of n * 16 bytes.
void fc_fast_mix_rgb(const float *srcField, float *dstField, int h, int w,
                     int radius, const float *kernel, const float *amount, int combine,
                     void *scratchA, void *scratchB) {
    const int n = h * w;
    bool ownA = !scratchA, ownB = !scratchB;
    Quad *pa = ownA ? static_cast<Quad *>(std::malloc(size_t(n) * sizeof(Quad))) : static_cast<Quad *>(scratchA);
    Quad *pb = ownB ? static_cast<Quad *>(std::malloc(size_t(n) * sizeof(Quad))) : static_cast<Quad *>(scratchB);
    parallelFor(n, 32768, [=](int s, int e) {
        for (int i = s; i < e; ++i)
            pa[i] = Quad{srcField[3 * i], srcField[3 * i + 1], srcField[3 * i + 2], 0.f};
    });

    int useRadius = radius;
    float folded[25];
    const float *taps = kernel;
    if (radius < 0) {
        int rads[4] = {int(kernel[0]), int(kernel[1]), int(kernel[2]), int(kernel[3])};
        int sumR = rads[0] + rads[1] + rads[2] + rads[3];
        if (sumR <= 24) {
            useRadius = fold4Box(rads, folded);
            taps = folded;
        } else {
            for (int k = 0; k < 4; ++k) boxRGB(pa, pb, pa, w, h, rads[k]);
        }
    }
    if (useRadius >= 0) {
        parallelFor(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
            for (int y = y0; y < y1; ++y) colGaussQ(pa, pb + size_t(y) * w, h, w, y, useRadius, taps);
        });
        parallelFor(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
            for (int y = y0; y < y1; ++y) rowGaussQ(pb + size_t(y) * w, pa + size_t(y) * w, w, useRadius, taps);
        });
    }

    const float a0 = amount[0], a1 = amount[1], a2 = amount[2];
    parallelFor(n, 16384, [=](int s, int e) {
        if (combine == 1) {
            constexpr int CHUNK = 1024;
            float diff[CHUNK * 3];
            const float inv008 = 1.f / 0.08f;
            for (int pos = s; pos < e; pos += CHUNK) {
                int cnt = min(CHUNK, e - pos);
                int total = cnt * 3;
                float *dp = dstField + size_t(pos) * 3;
                for (int i = 0; i < cnt; ++i) {
                    Quad q = pa[pos + i];
                    diff[3 * i + 0] = (dp[3 * i + 0] - q[0]) * inv008;
                    diff[3 * i + 1] = (dp[3 * i + 1] - q[1]) * inv008;
                    diff[3 * i + 2] = (dp[3 * i + 2] - q[2]) * inv008;
                }
                vvtanhf(diff, diff, &total);
                for (int i = 0; i < cnt; ++i) {
                    dp[3 * i + 0] += a0 * 0.08f * diff[3 * i + 0];
                    dp[3 * i + 1] += a1 * 0.08f * diff[3 * i + 1];
                    dp[3 * i + 2] += a2 * 0.08f * diff[3 * i + 2];
                }
            }
        } else if (combine == 2) {
            for (int i = s; i < e; ++i) {
                Quad q = pa[i];
                dstField[3 * i + 0] += q[0] * a0;
                dstField[3 * i + 1] += q[1] * a1;
                dstField[3 * i + 2] += q[2] * a2;
            }
        } else {
            const float o0 = 1.f - a0, o1 = 1.f - a1, o2 = 1.f - a2;
            for (int i = s; i < e; ++i) {
                Quad q = pa[i];
                dstField[3 * i + 0] = dstField[3 * i + 0] * o0 + q[0] * a0;
                dstField[3 * i + 1] = dstField[3 * i + 1] * o1 + q[1] * a1;
                dstField[3 * i + 2] = dstField[3 * i + 2] * o2 + q[2] * a2;
            }
        }
    });
    if (ownA) std::free(pa);
    if (ownB) std::free(pb);
}

// Per-channel packed 3-channel blur (for scatter / tail where R, G, B have distinct sigmas):
// Any channel with radius >= 0 or folded 4-box (sumR <= 24) runs together in ONE packed Quad pass!
// Any remaining wide 4-box channel runs via 16-core O(1) box1Ch.
void fc_fast_mix_per_ch(float *field, int h, int w,
                        const int radii[3], const float *kernels[3],
                        const float amount[3], int inhibition,
                        void *scratchA, void *scratchB) {
    const int n = h * w;
    Quad weights[25];
    for (int t = 0; t < 25; ++t) weights[t] = Quad{0.f, 0.f, 0.f, 0.f};
    float packedAmt[3] = {0.f, 0.f, 0.f};
    int maxR = 0;
    bool anyPacked = false;
    bool wideCh[3] = {false, false, false};

    for (int c = 0; c < 3; ++c) {
        if (amount[c] == 0.f) {
            weights[0][c] = 1.f;
            continue;
        }
        if (radii[c] >= 0 && radii[c] <= 24) {
            anyPacked = true;
            packedAmt[c] = amount[c];
            maxR = max(maxR, radii[c]);
            for (int t = 0; t <= radii[c]; ++t) weights[t][c] = kernels[c][t];
        } else if (radii[c] < 0) {
            int rads[4] = {int(kernels[c][0]), int(kernels[c][1]), int(kernels[c][2]), int(kernels[c][3])};
            int sumR = rads[0] + rads[1] + rads[2] + rads[3];
            if (sumR <= 24) {
                float folded[25];
                int fr = fold4Box(rads, folded);
                anyPacked = true;
                packedAmt[c] = amount[c];
                maxR = max(maxR, fr);
                for (int t = 0; t <= fr; ++t) weights[t][c] = folded[t];
            } else {
                wideCh[c] = true;
                weights[0][c] = 1.f;
            }
        } else {
            // Very large Gaussian radius (>24) -> handle per-channel
            wideCh[c] = true;
            weights[0][c] = 1.f;
        }
    }

    if (anyPacked) {
        bool ownA = !scratchA, ownB = !scratchB;
        Quad *pa = ownA ? static_cast<Quad *>(std::malloc(size_t(n) * sizeof(Quad))) : static_cast<Quad *>(scratchA);
        Quad *pb = ownB ? static_cast<Quad *>(std::malloc(size_t(n) * sizeof(Quad))) : static_cast<Quad *>(scratchB);
        parallelFor(n, 32768, [=](int s, int e) {
            for (int i = s; i < e; ++i)
                pa[i] = Quad{field[3 * i], field[3 * i + 1], field[3 * i + 2], 0.f};
        });
        parallelFor(h, max(1, 12288 / max(1, w)), [=, &weights](int y0, int y1) {
            for (int y = y0; y < y1; ++y) colGaussPerChQ(pa, pb + size_t(y) * w, h, w, y, maxR, weights);
        });
        parallelFor(h, max(1, 12288 / max(1, w)), [=, &weights](int y0, int y1) {
            for (int y = y0; y < y1; ++y) rowGaussPerChQ(pb + size_t(y) * w, pa + size_t(y) * w, w, maxR, weights);
        });
        const float a0 = packedAmt[0], a1 = packedAmt[1], a2 = packedAmt[2];
        const float o0 = 1.f - a0, o1 = 1.f - a1, o2 = 1.f - a2;
        parallelFor(n, 16384, [=](int s, int e) {
            if (inhibition) {
                constexpr int CHUNK = 1024;
                float diff[CHUNK * 3];
                const float inv008 = 1.f / 0.08f;
                for (int pos = s; pos < e; pos += CHUNK) {
                    int cnt = min(CHUNK, e - pos);
                    int total = cnt * 3;
                    float *dp = field + size_t(pos) * 3;
                    for (int i = 0; i < cnt; ++i) {
                        Quad q = pa[pos + i];
                        diff[3 * i + 0] = (dp[3 * i + 0] - q[0]) * inv008;
                        diff[3 * i + 1] = (dp[3 * i + 1] - q[1]) * inv008;
                        diff[3 * i + 2] = (dp[3 * i + 2] - q[2]) * inv008;
                    }
                    vvtanhf(diff, diff, &total);
                    for (int i = 0; i < cnt; ++i) {
                        if (a0) dp[3 * i + 0] += a0 * 0.08f * diff[3 * i + 0];
                        if (a1) dp[3 * i + 1] += a1 * 0.08f * diff[3 * i + 1];
                        if (a2) dp[3 * i + 2] += a2 * 0.08f * diff[3 * i + 2];
                    }
                }
            } else {
                for (int i = s; i < e; ++i) {
                    Quad q = pa[i];
                    if (a0) field[3 * i + 0] = field[3 * i + 0] * o0 + q[0] * a0;
                    if (a1) field[3 * i + 1] = field[3 * i + 1] * o1 + q[1] * a1;
                    if (a2) field[3 * i + 2] = field[3 * i + 2] * o2 + q[2] * a2;
                }
            }
        });
        if (ownA) std::free(pa);
        if (ownB) std::free(pb);
    }

    if (wideCh[0] || wideCh[1] || wideCh[2]) {
        float *pp = scratchA ? static_cast<float *>(scratchA) : static_cast<float *>(std::malloc(size_t(n) * sizeof(float)));
        float *tp = scratchB ? static_cast<float *>(scratchB) : static_cast<float *>(std::malloc(size_t(n) * sizeof(float)));
        for (int c = 0; c < 3; ++c) {
            if (!wideCh[c]) continue;
            parallelFor(n, 32768, [=](int s, int e) {
                for (int i = s; i < e; ++i) pp[i] = field[3 * i + c];
            });
            if (radii[c] < 0) {
                for (int k = 0; k < 4; ++k) box1Ch(pp, tp, pp, w, h, int(kernels[c][k]));
            } else {
                int r = radii[c];
                const float *kt = kernels[c];
                parallelFor(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
                    for (int y = y0; y < y1; ++y) {
                        const float *p = pp + size_t(y) * w;
                        float *d = tp + size_t(y) * w;
                        for (int x = 0; x < w; ++x) d[x] = p[x] * kt[0];
                        for (int j = 1; j <= r; ++j) {
                            const float *a = pp + size_t(reflectIdx(y - j, h)) * w;
                            const float *b = pp + size_t(reflectIdx(y + j, h)) * w;
                            float kj = kt[j];
                            for (int x = 0; x < w; ++x) d[x] += (a[x] + b[x]) * kj;
                        }
                    }
                });
                parallelFor(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
                    for (int y = y0; y < y1; ++y) {
                        const float *srcRow = tp + size_t(y) * w;
                        float *dstRow = pp + size_t(y) * w;
                        for (int x = 0; x < w; ++x) {
                            float val = srcRow[x] * kt[0];
                            for (int j = 1; j <= r; ++j)
                                val += (srcRow[reflectIdx(x - j, w)] + srcRow[reflectIdx(x + j, w)]) * kt[j];
                            dstRow[x] = val;
                        }
                    }
                });
            }
            float amt = amount[c];
            parallelFor(n, 16384, [=](int s, int e) {
                if (inhibition) {
                    for (int i = s; i < e; ++i) {
                        float &x = field[3 * i + c];
                        x += amt * 0.08f * std::tanh((x - pp[i]) / 0.08f);
                    }
                } else {
                    float om = 1.f - amt;
                    for (int i = s; i < e; ++i) {
                        float &x = field[3 * i + c];
                        x = x * om + pp[i] * amt;
                    }
                }
            });
        }
        if (!scratchA) std::free(pp);
        if (!scratchB) std::free(tp);
    }
}

void fc_fast_grain(float *field, int h, int w, const uint64_t *keys, int radius,
                   const float *weights, float gain, float corr, const float *inv_max) {
    const int nWorkers = hwWorkers(16);
    const int step = max(64, max(4 * radius, (h + nWorkers - 1) / nWorkers));
    const int slabs = (h + step - 1) / step;
    const float share = std::sqrt(corr), residual = std::sqrt(1.f - corr);
    const uint64_t k0Init = keys[0], k1Init = keys[1];
    const float inv0 = inv_max[0], inv1 = inv_max[1], inv2 = inv_max[2];
    constexpr float INV24 = 1.f / 16777216.f;
    constexpr float TAU = 6.2831853071795864769f;

    parallelFor(slabs, 1, [=](int begin, int end) {
        const int maxRows = min(h, step + 2 * radius);
        std::vector<Quad> raw(size_t(maxRows) * w), row(w), filtered(w);
        std::vector<float> uA(w * 2), uB(w * 2), sB(w * 2), cB(w * 2);
        for (int slab = begin; slab < end; ++slab) {
            int y0 = slab * step, y1 = min(h, y0 + step);
            int first = max(0, y0 - radius), last = min(h, y1 + radius);
            int n2 = w * 2;
            for (int ry = first; ry < last; ++ry) {
                uint64_t basePos = uint64_t(ry) * uint64_t(w) + 1ULL;
                for (int x = 0; x < w; ++x) {
                    uint64_t a = basePos + uint64_t(x), b = 0, c = 0, d = 0;
                    uint64_t k0 = k0Init, k1 = k1Init;
                    for (int r = 0; r < 10; ++r) {
                        __uint128_t ac = __uint128_t(a) * 0xD2E7470EE14C6C93ULL;
                        __uint128_t cc = __uint128_t(c) * 0xCA5A826395121157ULL;
                        a = uint64_t(cc >> 64) ^ b ^ k0;
                        c = uint64_t(ac >> 64) ^ d ^ k1;
                        b = uint64_t(cc);
                        d = uint64_t(ac);
                        k0 += 0x9E3779B97F4A7C15ULL;
                        k1 += 0xBB67AE8584CAA73BULL;
                    }
                    uA[2 * x + 0] = (float(a >> 40) + 0.5f) * INV24;
                    uA[2 * x + 1] = (float(c >> 40) + 0.5f) * INV24;
                    uB[2 * x + 0] = (float(b >> 40) + 0.5f) * (INV24 * TAU);
                    uB[2 * x + 1] = (float(d >> 40) + 0.5f) * (INV24 * TAU);
                }
                vvlogf(uA.data(), uA.data(), &n2);
                for (int k = 0; k < n2; ++k) uA[k] = -2.f * uA[k];
                vvsqrtf(uA.data(), uA.data(), &n2);
                vvsincosf(sB.data(), cB.data(), uB.data(), &n2);
                Quad *dst = raw.data() + size_t(ry - first) * w;
                for (int x = 0; x < w; ++x) {
                    float ra = uA[2 * x], rc = uA[2 * x + 1];
                    dst[x] = Quad{ra * cB[2 * x], ra * sB[2 * x], rc * cB[2 * x + 1], rc * sB[2 * x + 1]};
                }
            }
            for (int y = y0; y < y1; ++y) {
                colGaussQ(raw.data(), row.data(), last - first, w, y - first, radius, weights);
                rowGaussQ(row.data(), filtered.data(), w, radius, weights);
                float *fp = field + size_t(y) * w * 3;
                for (int x = 0; x < w; ++x) {
                    Quad val = filtered[x];
                    const float common = val[3] * share;
                    float v0 = bounded(fp[3 * x + 0] * inv0);
                    float v1 = bounded(fp[3 * x + 1] * inv1);
                    float v2 = bounded(fp[3 * x + 2] * inv2);
                    fp[3 * x + 0] += gain * (common + residual * val[0]) * std::sqrt(4.f * v0 * (1.f - v0));
                    fp[3 * x + 1] += gain * (common + residual * val[1]) * std::sqrt(4.f * v1 * (1.f - v1));
                    fp[3 * x + 2] += gain * (common + residual * val[2]) * std::sqrt(4.f * v2 * (1.f - v2));
                }
            }
        }
    });
}

// -----------------------------------------------------------------------------
// 4. Fast deterministic SIMD sRGB quantization + parallel PNG-16 & TIFF-16
// -----------------------------------------------------------------------------

// Fast parallel linear float32 RGB -> little-endian uint16 RGBA (alpha=65535) for Mac linear_surface
void fc_linear_to_rgba16(const float *rgb, int n, uint16_t *rgba) {
    parallelFor(n, 16384, [=](int begin, int end) {
        const float *in = rgb + size_t(begin) * 3;
        uint16_t *out = rgba + size_t(begin) * 4;
        for (int i = begin; i < end; ++i, in += 3, out += 4) {
            float r = bounded(in[0]), g = bounded(in[1]), b = bounded(in[2]);
            out[0] = uint16_t(std::lrintf(r * 65535.f));
            out[1] = uint16_t(std::lrintf(g * 65535.f));
            out[2] = uint16_t(std::lrintf(b * 65535.f));
            out[3] = 65535u;
        }
    });
}

int fc_encode_srgb_u16(const float *rgb, int n, uint16_t *out) {
    std::atomic<int> bad(0);
    parallelFor(n, 16384, [&](int begin, int end) {
        constexpr int CHUNK = 2048;
        float buf[CHUNK * 3];
        const float gamma = 1.f / 2.4f;
        int localBad = 0;
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos);
            int total = cnt * 3;
            const float *in = rgb + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = in[k];
                if (!std::isfinite(v)) localBad = 1;
                buf[k] = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
            }
            vvpowsf(buf, &gamma, buf, &total);
            uint16_t *dst = out + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = in[k];
                v = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
                float code = v <= 0.0031308f ? 12.92f * v : 1.055f * buf[k] - 0.055f;
                dst[k] = uint16_t(std::lrintf(code * 65535.f));
            }
        }
        if (localBad) bad.store(1, std::memory_order_relaxed);
    });
    return bad.load() ? 0 : 1;
}

int fc_encode_srgb_u8(const float *rgb, int n, uint8_t *out) {
    std::atomic<int> bad(0);
    parallelFor(n, 16384, [&](int begin, int end) {
        constexpr int CHUNK = 2048;
        float buf[CHUNK * 3];
        const float gamma = 1.f / 2.4f;
        int localBad = 0;
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos);
            int total = cnt * 3;
            const float *in = rgb + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = in[k];
                if (!std::isfinite(v)) localBad = 1;
                buf[k] = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
            }
            vvpowsf(buf, &gamma, buf, &total);
            uint8_t *dst = out + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = in[k];
                v = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
                float code = v <= 0.0031308f ? 12.92f * v : 1.055f * buf[k] - 0.055f;
                dst[k] = uint8_t(std::lrintf(code * 255.f));
            }
        }
        if (localBad) bad.store(1, std::memory_order_relaxed);
    });
    return bad.load() ? 0 : 1;
}

// Deterministic parallel 16-bit RGB PNG writer (RFC 2083 + RFC 1950 + RFC 1951).
// Returns: 0 = OK, -1 = non-finite pixels, -2 = I/O or zlib error.
int fc_write_png16(const char *path, const float *rgb, int w, int h, int level) {
    if (w <= 0 || h <= 0) return -2;
    const int nBlocks = min(16, max(1, h / 64));
    struct BlockOut {
        std::vector<uint8_t> comp;
        uLong adler = 0;
        z_off_t rawLen = 0;
        int err = 0;
    };
    std::vector<BlockOut> blocks(nBlocks);
    std::atomic<int> nonFinite(0);

    auto runBlock = [&](size_t b) {
        int y0 = int((int64_t(b) * h) / nBlocks);
        int y1 = int((int64_t(b + 1) * h) / nBlocks);
        int rows = y1 - y0;
        const size_t rowRawBytes = 1 + size_t(w) * 6;
        std::vector<uint8_t> raw(size_t(rows) * rowRawBytes);
        std::vector<float> fbuf(size_t(w) * 3);
        const float gamma = 1.f / 2.4f;
        int totalRow = w * 3;
        int localBad = 0;
        for (int ry = 0; ry < rows; ++ry) {
            const float *in = rgb + size_t(y0 + ry) * w * 3;
            for (int k = 0; k < totalRow; ++k) {
                float v = in[k];
                if (!std::isfinite(v)) localBad = 1;
                fbuf[k] = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
            }
            vvpowsf(fbuf.data(), &gamma, fbuf.data(), &totalRow);
            uint8_t *dst = raw.data() + size_t(ry) * rowRawBytes;
            dst[0] = 1; // PNG Sub filter (bpp = 6 bytes)
            uint8_t prev[6] = {0, 0, 0, 0, 0, 0};
            uint8_t *outp = dst + 1;
            for (int x = 0; x < w; ++x) {
                uint8_t cur[6];
                for (int c = 0; c < 3; ++c) {
                    float v = in[3 * x + c];
                    v = v < 0.f ? 0.f : (v > 1.f ? 1.f : v);
                    float code = v <= 0.0031308f ? 12.92f * v : 1.055f * fbuf[3 * x + c] - 0.055f;
                    uint16_t u = uint16_t(std::lrintf(code * 65535.f));
                    cur[2 * c + 0] = uint8_t(u >> 8);
                    cur[2 * c + 1] = uint8_t(u & 0xFF);
                }
                for (int k = 0; k < 6; ++k) {
                    outp[k] = uint8_t(cur[k] - prev[k]);
                    prev[k] = cur[k];
                }
                outp += 6;
            }
        }
        if (localBad) {
            nonFinite.store(1, std::memory_order_relaxed);
            return;
        }
        BlockOut &bo = blocks[b];
        bo.rawLen = z_off_t(raw.size());
        bo.adler = adler32(1L, raw.data(), uInt(raw.size()));

        z_stream zs{};
        // Raw deflate (-15) so blocks concatenate seamlessly inside one zlib wrapper
        if (deflateInit2(&zs, level, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY) != Z_OK) {
            bo.err = 1;
            return;
        }
        uLong bound = deflateBound(&zs, uLong(raw.size())) + 64;
        bo.comp.resize(bound);
        zs.next_in = raw.data();
        zs.avail_in = uInt(raw.size());
        zs.next_out = bo.comp.data();
        zs.avail_out = uInt(bo.comp.size());
        int flush = (int(b) == nBlocks - 1) ? Z_FINISH : Z_SYNC_FLUSH;
        int rc = deflate(&zs, flush);
        if ((flush == Z_FINISH && rc != Z_STREAM_END) || (flush == Z_SYNC_FLUSH && rc != Z_OK)) {
            deflateEnd(&zs);
            bo.err = 1;
            return;
        }
        bo.comp.resize(zs.total_out);
        deflateEnd(&zs);
    };

    dispatch_apply_f(size_t(nBlocks), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &runBlock,
                     [](void *ctx, size_t b) { (*static_cast<decltype(runBlock) *>(ctx))(b); });

    if (nonFinite.load()) return -1;
    for (const auto &bo : blocks) if (bo.err) return -2;

    // Combine zlib payload: 2-byte header (0x78, 0x5E) + compressed blocks + 4-byte combined adler32
    size_t zlibBytes = 2 + 4;
    for (const auto &bo : blocks) zlibBytes += bo.comp.size();
    std::vector<uint8_t> zlibStream;
    zlibStream.reserve(zlibBytes);
    zlibStream.push_back(0x78);
    zlibStream.push_back(0x5E);
    uLong combinedAdler = 1L;
    for (int b = 0; b < nBlocks; ++b) {
        zlibStream.insert(zlibStream.end(), blocks[b].comp.begin(), blocks[b].comp.end());
        combinedAdler = adler32_combine(combinedAdler, blocks[b].adler, blocks[b].rawLen);
    }
    writeBE32(zlibStream, uint32_t(combinedAdler));

    // Build complete PNG file buffer and write in one shot
    std::vector<uint8_t> png;
    png.reserve(zlibStream.size() + 4096);
    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    png.insert(png.end(), sig, sig + 8);
    uint8_t ihdr[13] = {
        uint8_t(w >> 24), uint8_t(w >> 16), uint8_t(w >> 8), uint8_t(w),
        uint8_t(h >> 24), uint8_t(h >> 16), uint8_t(h >> 8), uint8_t(h),
        16, 2, 0, 0, 0
    };
    appendPngChunk(png, "IHDR", ihdr, 13);
    uint8_t srgbIntent = 0; // Perceptual
    appendPngChunk(png, "sRGB", &srgbIntent, 1);
    // Chunk IDAT into 4 MB pieces (well within PNG's 2^31-1 chunk limit)
    constexpr size_t CHUNK_MAX = 4u << 20;
    for (size_t off = 0; off < zlibStream.size(); off += CHUNK_MAX) {
        size_t len = min(CHUNK_MAX, zlibStream.size() - off);
        appendPngChunk(png, "IDAT", zlibStream.data() + off, len);
    }
    appendPngChunk(png, "IEND", nullptr, 0);

    FILE *fp = std::fopen(path, "wb");
    if (!fp) return -2;
    size_t written = std::fwrite(png.data(), 1, png.size(), fp);
    int closed = std::fclose(fp);
    return (written == png.size() && closed == 0) ? 0 : -2;
}

// Fast deterministic uncompressed 16-bit RGB TIFF writer with exact sRGB ICC profile.
// Returns: 0 = OK, -1 = non-finite pixels, -2 = I/O error.
int fc_write_tiff16(const char *path, const float *rgb, int w, int h,
                    const uint8_t *icc, int iccLen) {
    if (w <= 0 || h <= 0) return -2;
    const size_t pixels = size_t(w) * size_t(h);
    const size_t dataBytes = pixels * 6;
    // Standard 32-bit TIFF supports up to 4 GiB; fall back to tifffile for huge images (> 3.5 GiB).
    if (dataBytes > (3500ULL << 20)) return -3;

    std::vector<uint16_t> raster(pixels * 3);
    if (!fc_encode_srgb_u16(rgb, int(pixels), raster.data())) return -1;

    const int rowsPerStrip = 64;
    const int nStrips = (h + rowsPerStrip - 1) / rowsPerStrip;

    // Layout: [8B header] [IFD] [extra values: bps(6B), xres(8B), yres(8B), stripOffsets(4*n), stripCounts(4*n), icc] [pixel data]
    const uint16_t nTags = icc && iccLen > 0 ? 12 : 11;
    const uint32_t ifdOff = 8;
    const uint32_t ifdSize = 2 + uint32_t(nTags) * 12 + 4;
    uint32_t cursor = ifdOff + ifdSize;
    auto align4 = [&](uint32_t v) { return (v + 3u) & ~3u; };

    uint32_t bpsOff = cursor; cursor += 6; cursor = align4(cursor);
    uint32_t xresOff = cursor; cursor += 8;
    uint32_t yresOff = cursor; cursor += 8;
    uint32_t stripOffOff = (nStrips > 1) ? cursor : 0;
    if (nStrips > 1) cursor += uint32_t(nStrips) * 4;
    uint32_t stripCntOff = (nStrips > 1) ? cursor : 0;
    if (nStrips > 1) cursor += uint32_t(nStrips) * 4;
    uint32_t iccOff = (icc && iccLen > 0) ? cursor : 0;
    if (icc && iccLen > 0) cursor = align4(cursor + uint32_t(iccLen));
    const uint32_t pixelOff = align4(cursor);

    std::vector<uint8_t> hdr(pixelOff, 0);
    auto put16 = [&](uint32_t off, uint16_t v) { std::memcpy(hdr.data() + off, &v, 2); };
    auto put32 = [&](uint32_t off, uint32_t v) { std::memcpy(hdr.data() + off, &v, 4); };

    // Little-endian TIFF header ("II", 42, ifdOff)
    hdr[0] = 'I'; hdr[1] = 'I';
    put16(2, 42);
    put32(4, ifdOff);
    put16(ifdOff, nTags);

    uint32_t entry = ifdOff + 2;
    auto addTag = [&](uint16_t tag, uint16_t type, uint32_t count, uint32_t val) {
        put16(entry + 0, tag);
        put16(entry + 2, type);
        put32(entry + 4, count);
        put32(entry + 8, val);
        entry += 12;
    };

    // Tags must be in strictly ascending tag order (TIFF 6.0 spec)
    addTag(256, 4, 1, uint32_t(w));                                  // ImageWidth (LONG)
    addTag(257, 4, 1, uint32_t(h));                                  // ImageLength (LONG)
    addTag(258, 3, 3, bpsOff);                                       // BitsPerSample (SHORT[3])
    addTag(259, 3, 1, 1);                                            // Compression = None
    addTag(262, 3, 1, 2);                                            // PhotometricInterpretation = RGB
    addTag(273, 4, uint32_t(nStrips), nStrips > 1 ? stripOffOff : pixelOff); // StripOffsets
    addTag(277, 3, 1, 3);                                            // SamplesPerPixel = 3
    addTag(278, 4, 1, uint32_t(rowsPerStrip));                       // RowsPerStrip
    addTag(279, 4, uint32_t(nStrips), nStrips > 1 ? stripCntOff : uint32_t(dataBytes)); // StripByteCounts
    addTag(282, 5, 1, xresOff);                                      // XResolution (RATIONAL)
    addTag(283, 5, 1, yresOff);                                      // YResolution (RATIONAL)
    if (icc && iccLen > 0) addTag(34675, 7, uint32_t(iccLen), iccOff); // ICCProfile (UNDEFINED)
    put32(entry, 0); // Next IFD = 0

    put16(bpsOff + 0, 16); put16(bpsOff + 2, 16); put16(bpsOff + 4, 16);
    put32(xresOff + 0, 72); put32(xresOff + 4, 1);
    put32(yresOff + 0, 72); put32(yresOff + 4, 1);
    if (nStrips > 1) {
        uint32_t off = pixelOff;
        for (int s = 0; s < nStrips; ++s) {
            int rows = min(rowsPerStrip, h - s * rowsPerStrip);
            uint32_t bytes = uint32_t(size_t(rows) * size_t(w) * 6);
            put32(stripOffOff + uint32_t(s) * 4, off);
            put32(stripCntOff + uint32_t(s) * 4, bytes);
            off += bytes;
        }
    }
    if (icc && iccLen > 0) std::memcpy(hdr.data() + iccOff, icc, size_t(iccLen));

    FILE *fp = std::fopen(path, "wb");
    if (!fp) return -2;
    bool ok = (std::fwrite(hdr.data(), 1, hdr.size(), fp) == hdr.size()) &&
              (std::fwrite(raster.data(), 1, dataBytes, fp) == dataBytes);
    int closed = std::fclose(fp);
    return (ok && closed == 0) ? 0 : -2;
}

} // extern "C"
