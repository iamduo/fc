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

struct PSF {
    float pitch;
    int radius;
    std::vector<float> taps;

    float at(int c, int x, int y) const {
        if (std::abs(x) > radius || std::abs(y) > radius) return 0.f;
        int w = 2 * radius + 1;
        return taps[size_t((c * w + (y + radius)) * w + (x + radius))];
    }
};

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

inline int mirror_idx(int i, int n) {
    if (n <= 1) return 0;
    int j = i % (2 * n);
    if (j < 0) j += 2 * n;
    return j < n ? j : 2 * n - 1 - j;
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
    const PSF &a, &b;
    int radius;
    float blend;

    void apply(const float *src, float *dst, int w, int h) const {
        const int logN = radius >= 96 ? 9 : (radius >= 48 ? 8 : 7);
        const int n = 1 << logN, size = n * n, span = n - 2 * radius;
        const int cols = (w + span - 1) / span, rows = (h + span - 1) / span;
        FFTSetup setup = vDSP_create_fftsetup(logN, kFFTRadix2);
        if (!setup) throw std::runtime_error("Could not prepare film diffusion");
        std::vector<float> impulse(size_t(6 * size));
        for (int c = 0; c < 3; ++c) {
            float *t = impulse.data() + size_t(c * 2 * size);
            for (int j = -radius; j <= radius; ++j)
                for (int i = -radius; i <= radius; ++i) {
                    float u = a.at(c, i, j), v = b.at(c, i, j);
                    t[size_t(((j + n) % n) * n + (i + n) % n)] = (u + blend * (v - u)) / float(size);
                }
            DSPSplitComplex kernel{t, t + size};
            vDSP_fft2d_zip(setup, &kernel, 1, n, logN, logN, FFT_FORWARD);
        }
        parallel_rows(size_t(3 * rows * cols), [&](size_t job) {
            int c = int(job % 3), x0 = int(job / 3 % cols) * span, y0 = int(job / 3 / cols) * span;
            std::vector<float> cells(size_t(2 * size));
            float *t = impulse.data() + size_t(c * 2 * size);
            DSPSplitComplex kernel{t, t + size}, data{cells.data(), cells.data() + size};
            for (int y = 0; y < n; ++y) {
                auto row = src + size_t(3 * w) * size_t(mirror_idx(y0 + y - radius, h)) + c;
                for (int x = 0; x < n; ++x)
                    data.realp[size_t(y * n + x)] = row[3 * mirror_idx(x0 + x - radius, w)];
            }
            vDSP_fft2d_zip(setup, &data, 1, n, logN, logN, FFT_FORWARD);
            vDSP_zvmul(&data, 1, &kernel, 1, &data, 1, size, 1);
            vDSP_fft2d_zip(setup, &data, 1, n, logN, logN, FFT_INVERSE);
            for (int y = 0; y < std::min(h - y0, span); ++y) {
                auto row = dst + 3 * (size_t(y0 + y) * w + x0) + c;
                for (int x = 0; x < std::min(w - x0, span); ++x)
                    row[3 * x] = std::max(0.f, data.realp[size_t((y + radius) * n + x + radius)]);
            }
        });
        vDSP_destroy_fftsetup(setup);
    }
};

} // namespace indep_detail

class PreGamutSlide {
    using Pixel = indep_detail::Pixel;
    using PSF = indep_detail::PSF;

    float scale = 1.f;
    float correction[6]{};
    float matrix[2][9]{};
    Pixel low{}, high{};
    int filterCount = 0;
    std::vector<float> grid, knots;
    std::vector<Pixel> response, neutral, mesh, xyz;
    std::vector<PSF> optics;
    std::unique_ptr<fcfilm::Grain> grain;

    indep_detail::Diffusion diffusion(double pitch, double amount) const {
        float p = float(pitch / std::sqrt(amount));
        auto b = std::lower_bound(optics.begin() + 1, optics.end() - 1, p,
                                  [](const PSF &k, float q) { return k.pitch < q; });
        auto a = b - 1;
        return {*a, *b, std::max(a->radius, b->radius),
                std::clamp((p - a->pitch) / (b->pitch - a->pitch), 0.f, 1.f)};
    }

    static void expose(const float *src, float *dst, const Pixel *table) {
        double r = std::max(0.f, src[0]), g = std::max(0.f, src[1]);
        double sum = r + g + std::max(0.f, src[2]), s = 36. / std::max(1.e-30, sum);
        double u = r * s, v = g * s;
        int i = std::min(int(u), 36), j = std::min(int(v), 36);
        u -= i; v -= j;
        auto p = table + 38 * i + j;
        for (int c = 0; c < 3; ++c) {
            double a = p[0][c], b = p[38][c], d = p[1][c], e = p[39][c];
            dst[c] = float(sum * (a + (b - a) * u + (d - a) * v - (e + a - b - d) * std::min(0., 1. - u - v)));
        }
    }

    static int bracket(const std::vector<float> &x, float v, float &t) {
        int i = std::clamp(int(std::upper_bound(x.begin(), x.end(), v) - x.begin()) - 1, 0, int(x.size()) - 2);
        t = std::clamp((v - x[i]) / (x[i + 1] - x[i]), 0.f, 1.f);
        return i;
    }

    void develop(float *a, const Pixel &offset) const {
        int n = int(grid.size()), step[3]{n * n, n, 1}, index = 0;
        Pixel f;
        for (int c = 0; c < 3; ++c) {
            float h = std::log10(std::max(1.e-30f, a[c])) + offset[c], t = 0.f;
            int k = bracket(knots, h, t);
            a[c] = neutral[k][c] + t * (neutral[k + 1][c] - neutral[k][c]);
            index += step[c] * bracket(grid, h, f[c]);
        }
        for (int i : {0, 1, 0}) {
            if (f[i] < f[i + 1]) {
                std::swap(f[i], f[i + 1]);
                std::swap(step[i], step[i + 1]);
            }
        }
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
