#pragma once
// Separately versioned pre-gamut viewer for Independent E100 .fcv packs.
// Preserves filmcomputer/Independent.hpp and filmcomputer/independent.cpp untouched
// so all existing E100 variant hashes remain identical.

#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <vector>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

#include "IndependentGrain.hpp"

namespace fcscan {

namespace indep_detail {

using Pixel = std::array<float, 3>;

template <class T>
void read_vals(std::ifstream &in, T *data, size_t n) {
    if (!in.read(reinterpret_cast<char *>(data), std::streamsize(n * sizeof(T))))
        throw std::runtime_error("Truncated E100 pack");
}

template <class T>
void load_vec(std::ifstream &in, std::vector<T> &out, size_t n) {
    out.resize(n);
    read_vals(in, out.data(), n);
}

inline int read_count(std::ifstream &in, int low, int high) {
    uint32_t value = 0;
    read_vals(in, &value, 1);
    if (value < uint32_t(low) || value > uint32_t(high))
        throw std::runtime_error("Invalid E100 pack header");
    return int(value);
}

template <class Fn>
void parallel_rows(size_t count, Fn fn) {
#ifdef __APPLE__
    if (count > 1) {
        dispatch_apply_f(count, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &fn,
                         [](void *raw, size_t i) { (*static_cast<Fn *>(raw))(i); });
        return;
    }
#endif
    for (size_t i = 0; i < count; ++i) fn(i);
}

struct Diffusion {
    int radius = 0;
    std::vector<float> taps;

    void apply(const float *src, float *dst, int w, int h) const {
        if (!radius) {
            std::copy(src, src + size_t(h) * w * 3, dst);
            return;
        }
        int width = 2 * radius + 1;
        auto clamp_idx = [](int i, int n) { return std::clamp(i, 0, n - 1); };
        auto power = [](int need) {
            int n = 1;
            while (n < need) n <<= 1;
            return n;
        };
        int fft_w = power(std::min(w, 512) + 2 * radius);
        int fft_h = power(std::min(h, 512) + 2 * radius);
        int step_x = std::max(1, fft_w - 2 * radius);
        int step_y = std::max(1, fft_h - 2 * radius);
        vDSP_Length log_w = vDSP_Length(std::log2(fft_w));
        vDSP_Length log_h = vDSP_Length(std::log2(fft_h));
        FFTSetup setup = vDSP_create_fftsetup(std::max(log_w, log_h), kFFTRadix2);
        if (!setup) throw std::runtime_error("FFT setup failed");
        size_t block = size_t(fft_w) * fft_h;
        size_t half = block / 2;
        std::array<std::vector<float>, 3> kr, ki;
        for (int c = 0; c < 3; ++c) {
            kr[c].assign(half, 0.f);
            ki[c].assign(half, 0.f);
            std::vector<float> spatial(block, 0.f);
            for (int y = -radius; y <= radius; ++y)
                for (int x = -radius; x <= radius; ++x)
                    spatial[size_t((y + fft_h) % fft_h) * fft_w + size_t((x + fft_w) % fft_w)] =
                        taps[size_t((c * width + (y + radius)) * width + (x + radius))];
            DSPSplitComplex k{kr[c].data(), ki[c].data()};
            vDSP_ctoz(reinterpret_cast<const DSPComplex *>(spatial.data()), 2, &k, 1, half);
            vDSP_fft2d_zrip(setup, &k, 1, 0, log_w, log_h, kFFTDirection_Forward);
        }
        int tiles_x = (w + step_x - 1) / step_x;
        int tiles_y = (h + step_y - 1) / step_y;
        float norm = 0.25f / float(block);
        parallel_rows(size_t(tiles_x) * tiles_y, [&](size_t t) {
            int tx = int(t % tiles_x) * step_x, ty = int(t / tiles_x) * step_y;
            int out_w = std::min(step_x, w - tx), out_h = std::min(step_y, h - ty);
            std::vector<float> buf(block), re(half), im(half), pr(half), pi(half);
            DSPSplitComplex a{re.data(), im.data()}, prod{pr.data(), pi.data()};
            for (int c = 0; c < 3; ++c) {
                for (int y = 0; y < fft_h; ++y) {
                    int sy = clamp_idx(ty + y - radius, h);
                    for (int x = 0; x < fft_w; ++x)
                        buf[size_t(y) * fft_w + x] =
                            src[3 * (size_t(sy) * w + clamp_idx(tx + x - radius, w)) + c];
                }
                vDSP_ctoz(reinterpret_cast<const DSPComplex *>(buf.data()), 2, &a, 1, half);
                vDSP_fft2d_zrip(setup, &a, 1, 0, log_w, log_h, kFFTDirection_Forward);
                DSPSplitComplex k{kr[c].data(), ki[c].data()};
                vDSP_zvmul(&a, 1, &k, 1, &prod, 1, half, 1);
                pr[0] = re[0] * kr[c][0];
                pi[0] = im[0] * ki[c][0];
                vDSP_fft2d_zrip(setup, &prod, 1, 0, log_w, log_h, kFFTDirection_Inverse);
                vDSP_ztoc(&prod, 1, reinterpret_cast<DSPComplex *>(buf.data()), 2, half);
                for (int y = 0; y < out_h; ++y)
                    for (int x = 0; x < out_w; ++x)
                        dst[3 * (size_t(ty + y) * w + (tx + x)) + c] =
                            buf[size_t(y + radius) * fft_w + (x + radius)] * norm;
            }
        });
        vDSP_destroy_fftsetup(setup);
    }
};

} // namespace indep_detail

class PreGamutSlide {
    using Pixel = indep_detail::Pixel;
    struct Optic {
        float pitch;
        int radius;
        std::vector<float> taps;
    };

    float scale = 1.f;
    float correction[6]{};
    Pixel low{}, high{};
    int filterCount = 0;
    std::vector<float> grid, knots, neutral;
    std::vector<Pixel> response, mesh, xyz;
    float matrix[2][9]{};
    std::vector<Optic> optics;
    std::unique_ptr<fcfilm::Grain> grain;

    static void blend(const Optic &o, float weight, int radius, std::vector<float> &out) {
        int dst_w = 2 * radius + 1, src_w = 2 * o.radius + 1, shift = radius - o.radius;
        for (int c = 0; c < 3; ++c)
            for (int y = 0; y < src_w; ++y)
                for (int x = 0; x < src_w; ++x)
                    out[size_t((c * dst_w + y + shift) * dst_w + x + shift)] +=
                        weight * o.taps[size_t((c * src_w + y) * src_w + x)];
    }

    indep_detail::Diffusion diffusion(double pitch, double amount) const {
        if (amount <= 0 || optics.empty()) return {};
        auto it = std::lower_bound(optics.begin(), optics.end(), float(pitch),
                                   [](const Optic &o, float p) { return o.pitch < p; });
        const Optic &hi = it == optics.end() ? optics.back() : *it;
        const Optic &lo = it == optics.begin() ? optics.front() : *(it - 1);
        float w = hi.pitch > lo.pitch ? float((pitch - lo.pitch) / (hi.pitch - lo.pitch)) : 0.f;
        int radius = std::max(lo.radius, hi.radius);
        int width = 2 * radius + 1;
        indep_detail::Diffusion d{radius, std::vector<float>(size_t(3 * width * width), 0.f)};
        blend(lo, (1.f - w) * float(amount), radius, d.taps);
        blend(hi, w * float(amount), radius, d.taps);
        for (int c = 0; c < 3; ++c)
            d.taps[size_t((c * width + radius) * width + radius)] += float(1.0 - amount);
        return d;
    }

    static void expose(const float *rgb, float *out, const Pixel *table) {
        float r = std::max(rgb[0], 0.f), g = std::max(rgb[1], 0.f), b = std::max(rgb[2], 0.f);
        float power = (r + g) + b;
        float factor = 36.f / std::max(1.e-30f, power);
        float x = r * factor, y = g * factor;
        int j = std::min(int(x), 36), k = std::min(int(y), 36);
        x -= j; y -= k;
        const Pixel *q = table + j * 38 + k;
        float overlap = std::min(0.f, 1.f - x - y);
        for (int c = 0; c < 3; ++c)
            out[c] = (q[0][c] + (q[38][c] - q[0][c]) * x + (q[1][c] - q[0][c]) * y
                      - (q[39][c] + q[0][c] - q[38][c] - q[1][c]) * overlap) * power;
    }

    void develop(float *a, const Pixel &offset) const {
        int n = int(grid.size()), step[3]{n * n, n, 1}, index = 0;
        float f[3];
        for (int c = 0; c < 3; ++c) {
            float e = std::log10(std::max(a[c], 1.e-12f)) + offset[c];
            int k = std::clamp(int(std::upper_bound(knots.begin(), knots.end(), e) - knots.begin()) - 1,
                               0, int(knots.size()) - 2);
            float t = std::clamp((e - knots[k]) / (knots[k + 1] - knots[k]), 0.f, 1.f);
            a[c] = neutral[k] + (neutral[k + 1] - neutral[k]) * t;
            int i = std::clamp(int(std::upper_bound(grid.begin(), grid.end(), e) - grid.begin()) - 1,
                               0, n - 2);
            index = index * n + i;
            f[c] = std::clamp((e - grid[i]) / (grid[i + 1] - grid[i]), 0.f, 1.f);
        }
        for (int i = 0; i < 2; ++i)
            for (int j = i + 1; j < 3; ++j)
                if (f[j] > f[i]) { std::swap(f[i], f[j]); std::swap(step[i], step[j]); }
        auto p = response.data() + index;
        int end = n * n + n + 1;
        for (int c = 0; c < 3; ++c) {
            float d = (1 - f[0]) * p[0][c] + (f[0] - f[1]) * p[step[0]][c]
                      + (f[1] - f[2]) * p[end - step[2]][c] + f[2] * p[end][c];
            a[c] = std::clamp(a[c] + d, low[c], high[c]);
        }
    }

    void view_pregamut(float *a, const float *m) const {
        int base = 0;
        Pixel t[3], v{};
        for (int c = 0; c < 3; ++c) {
            float z = std::clamp(a[c], 0.f, 5.f) * (4096.f / 5.f);
            int i = std::clamp(int(std::sqrt(z) + .5f), 1, 63);
            base = base * 65 + i - 1;
            float d = z - i * i, left = 2 * i - 1, right = 2 * i + 1;
            float l = d * (d - right) / (left * (left + right));
            float r = d * (d + left) / (right * (left + right));
            t[c] = {l, 1 - l - r, r};
        }
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j) {
                const Pixel *p = xyz.data() + base + 65 * (65 * i + j);
                float weight = t[0][i] * t[1][j];
                for (int c = 0; c < 3; ++c)
                    v[c] += weight * (t[2][0] * p[0][c] + t[2][1] * p[1][c] + t[2][2] * p[2][c]);
            }
        for (auto &value : v) value = std::exp(value);
        for (int c = 0; c < 3; ++c) a[c] = v[0] * m[c] + v[1] * m[c + 3] + v[2] * m[c + 6];
    }

public:
    explicit PreGamutSlide(const char *path) {
        using namespace indep_detail;
        std::ifstream in(path, std::ios::binary);
        read_count(in, 0x45464301, 0x45464301);
        int n = read_count(in, 2, 128), k = read_count(in, 2, 16384);
        filterCount = read_count(in, 1, 32);
        read_vals(in, &scale, 1); read_vals(in, correction, 6);
        read_vals(in, &low, 1); read_vals(in, &high, 1);
        load_vec(in, grid, n); load_vec(in, response, size_t(n) * n * n);
        load_vec(in, knots, k); load_vec(in, neutral, k);
        load_vec(in, mesh, size_t(filterCount) * 38 * 38);
        read_vals(in, matrix, 2);
        load_vec(in, xyz, 65 * 65 * 65);
        optics.resize(read_count(in, 2, 256));
        for (auto &o : optics) {
            int width = read_count(in, 1, 301);
            if (width % 2 == 0) throw std::runtime_error("Invalid optical support");
            o.radius = width / 2;
            read_vals(in, &o.pitch, 1);
            load_vec(in, o.taps, size_t(3) * width * width);
        }
        grain = std::make_unique<fcfilm::Grain>(in);
        if (!in || in.peek() != EOF) throw std::runtime_error("Wrong E100 pack format");
    }

    int padding(int fullEdge, const double *controls) const {
        return controls[6] > 0 ? diffusion(controls[7] * 1000 / fullEdge, controls[6]).radius : 0;
    }

    void render_pregamut(const float *rgb, int w, int h, const double *controls, uint32_t seed,
                         int filter, bool lightbox, float *out, int fullEdge = 0,
                         int originX = 0, int originY = 0) const {
        using indep_detail::parallel_rows;
        if (w <= 0 || h <= 0 || filter < 0 || filter >= filterCount || controls[7] <= 0)
            throw std::runtime_error("Invalid E100 input");
        if (!fullEdge) fullEdge = std::max(w, h);
        double pitch = controls[7] * 1000 / fullEdge;
        Pixel offset;
        for (int c = 0; c < 3; ++c)
            offset[c] = std::log10(scale) + std::log10(2.) * controls[0]
                        + correction[2 * c] * controls[2] + correction[2 * c + 1] * controls[3];
        auto table = mesh.data() + filter * 38 * 38;
        bool spread = controls[6] > 0;
        std::vector<float> layer(spread ? size_t(h) * w * 3 : 0);
        auto field = spread ? layer.data() : out;
        parallel_rows(h, [&](size_t y) {
            for (int x = 0; x < w; ++x) {
                size_t i = 3 * (y * w + x);
                expose(rgb + i, field + i, table);
            }
        });
        if (spread) {
            diffusion(pitch, controls[6]).apply(field, out, w, h);
            std::vector<float>().swap(layer);
        }
        parallel_rows(h, [&](size_t y) {
            for (int x = 0; x < w; ++x) develop(out + 3 * (y * w + x), offset);
        });
        if (controls[4] > 0) {
            int stripe = std::max(1, 786432 / w);
            for (int y = 0; y < h; y += stripe)
                grain->apply(out + size_t(y) * w * 3, w, std::min(h - y, stripe), pitch, seed,
                             originX, originY + y, controls[4]);
        }
        parallel_rows(h, [&](size_t y) {
            for (int x = 0; x < w; ++x) view_pregamut(out + 3 * (y * w + x), matrix[lightbox]);
        });
    }
};

} // namespace fcscan
