#pragma once
// RAW noise reduction v2. Run once on the visible Bayer mosaic, before
// demosaicing, highlight recovery, exposure, film transforms and grain.
// The v1 filter and its stock fingerprint live in BayerChromaClean.hpp.
#include "BayerChromaClean.hpp"

namespace fc::denoise {
using bayer::CleanSpec;

struct Phase {
    float black, white, wb;
    float gain, read;
};

// A single-tone photograph may not span enough stops for a shot/read fit.
// In that case measure one local noise level instead of inventing a gain.
inline bool flatVariance(const uint16_t *raw, const CleanSpec &s, int offset, Phase &p) {
    std::vector<float> hh;
    const int step = 4 * std::max(1, std::max(s.rawW, s.rawH) / 1024);
    for (int y = offset / 2; y + 2 < s.rawH; y += step) {
        const auto *a = raw + size_t(y) * s.rawStride;
        const auto *b = a + size_t(2) * s.rawStride;
        for (int x = offset % 2; x + 2 < s.rawW; x += step) {
            if (std::max({a[x], a[x + 2], b[x], b[x + 2]}) >= p.white) continue;
            hh.push_back(std::abs(0.5f * (a[x] - a[x + 2] - b[x] + b[x + 2])));
        }
    }
    if (hh.size() < 48) return false;
    float sigma = bayer::vectorMedian(hh) / 0.67448975f;
    if (!(sigma > 0 && sigma < (p.white - p.black) * .08f)) return false;
    p.gain = 0;
    p.read = sigma * sigma;
    return true;
}

inline bool measure(const uint16_t *raw, const CleanSpec &s, Phase *phase) {
    if (!raw || s.rawW < 32 || s.rawH < 32 || s.rawStride < s.rawW || s.rawW > 65535 || s.rawH > 65535 ||
        !(s.wb[1] > 0.f))
        return false;
    int red = -1, blue = -1;
    for (int i = 0; i < 4; ++i) {
        int c = s.pattern[i];
        if (c > 3) return false;
        if (c == 0) {
            if (red >= 0) return false;
            red = i;
        }
        if (c == 2) {
            if (blue >= 0) return false;
            blue = i;
        }
        float wb = s.wb[c == 3 ? 1 : c] / s.wb[1];
        if (!(wb > 0.01f && wb < 100.f && s.black[c] >= 0 && s.white[c] > s.black[c] + 16.f &&
              s.white[c] <= 65535.f))
            return false;
        phase[i] = {s.black[c], s.white[c], wb, 0, 0};
    }
    if (red < 0 || blue != (red ^ 3)) return false;
    // Fit one phase at a time. This bounds histogram memory and lets
    // allocation failures reach the decoder's normal memory-pressure path.
    for (int i = 0; i < 4; ++i) {
        auto &p = phase[i];
        double gain, read;
        if (bayer::estimatePhaseVariance(raw, s.rawW, s.rawH, s.rawStride, i / 2, i % 2, p.black,
                                         p.white - p.black, gain, read)) {
            p.gain = float(gain);
            p.read = float(read);
            if (!std::isfinite(p.gain) || !std::isfinite(p.read)) return false;
        } else if (!flatVariance(raw, s, i, p)) {
            return false;
        }
    }
    return true;
}

// Whole-sample symmetry preserves the Bayer phase at all four edges.
inline int mirror(int x, int n) {
    if (x >= 0 && x < n) return x;
    x = std::abs(x) % (2 * n - 2);
    return x < n ? x : 2 * n - 2 - x;
}

// Full spatial support is 4 + (4 + 8 + 16) + 6 for chroma, then
// 1 + 2 + 4 + 4 for luminance. Keep the halo and all origins even.
constexpr int pad = 52;
constexpr int tileW = 384;
constexpr int tileH = 256;

struct Tile {
    int w, h;
    std::vector<float> src, base, variance, band, low, guide, scratch, energy, middle, coarse;

    void prepare(int width, int height) {
        w = width + 2 * pad;
        h = height + 2 * pad;
        for (auto *v : {&src, &base, &variance, &band, &low, &guide, &scratch, &energy, &middle, &coarse})
            v->resize(w * h);
    }

    // The symmetric filters only consume their valid interior. The caller
    // supplies the complete support, including at internal tile boundaries.
    template <int step> void smooth(const float *in, float *out) {
        const int n = w * h;
        float *t = scratch.data();
        for (int i = 2 * step; i < n - 2 * step; ++i)
            t[i] = ((in[i - 2 * step] + in[i + 2 * step]) + 4.f * (in[i - step] + in[i + step]) + 6.f * in[i]) /
                   16.f;
        int d = w * step;
        for (int i = 2 * d; i < n - 2 * d; ++i)
            out[i] = ((t[i - 2 * d] + t[i + 2 * d]) + 4.f * (t[i - d] + t[i + d]) + 6.f * t[i]) / 16.f;
    }

    // Use the same spatial center for all four phases. The even taps of
    // the order-eight binomial normalized to unit sum sample only the
    // center phase. Its even and odd taps have equal mass and variance.
    template <bool phaseOnly> void binomial(float *out) {
        const float *in = src.data();
        float *t = scratch.data();
        for (int d : {1, w}) {
            for (int i = 4 * d; i < w * h - 4 * d; ++i) {
                float even =
                    in[i - 4 * d] + in[i + 4 * d] + 28.f * (in[i - 2 * d] + in[i + 2 * d]) + 70.f * in[i];
                if constexpr (phaseOnly) {
                    t[i] = even / 128.f;
                } else {
                    float odd = 8.f * (in[i - 3 * d] + in[i + 3 * d]) + 56.f * (in[i - d] + in[i + d]);
                    t[i] = (even + odd) / 256.f;
                }
            }
            in = t;
            t = out;
        }
    }

    // Measure band energy relative to propagated noise. Near unity means
    // that the variation in this neighbourhood is consistent with noise.
    template <int radius> void localPower(const float *a, const float *b, float noisePower) {
        const int n = w * h;
        for (int i = 0; i < n; ++i) {
            float v = a[i] - b[i];
            energy[i] = v * v / (variance[i] * noisePower + 1.e-6f);
        }
        const float *in = energy.data();
        float *out = scratch.data();
        for (int d : {1, w}) {
            for (int i = radius * d; i < n - radius * d; ++i) {
                float sum = in[i];
                for (int k = 1; k <= radius; ++k) sum += in[i - d * k] + in[i + d * k];
                out[i] = sum / (2 * radius + 1);
            }
            in = out;
            out = energy.data();
        }
    }

    static float ramp(float x) {
        x = std::clamp(x, 0.f, 1.f);
        return x * x * (3.f - 2.f * x);
    }

    template <int step, int radius> void chroma(float noisePower) {
        smooth<step>(band.data(), low.data());
        localPower<radius>(band.data(), low.data(), noisePower);
        for (int i = 0; i < w * h; ++i) guide[i] -= ramp((energy[i] - 1.7f) / 3.8f) * (band[i] - low[i]);
        band.swap(low);
    }

    void luma() {
        // Binomial [1 2 1]/4, exact null at both color carriers.
        int n = w * h;
        for (int i = 1; i < n - 1; ++i) scratch[i] = .25f * (guide[i - 1] + 2.f * guide[i] + guide[i + 1]);
        for (int i = w; i < n - w; ++i) low[i] = .25f * (scratch[i - w] + 2.f * scratch[i] + scratch[i + w]);
        // Detect fine texture and broader edges separately. All bands
        // remain at sensor resolution, including the finest detail.
        localPower<3>(guide.data(), low.data(), .640625f);
        band.swap(energy);
        smooth<1>(low.data(), src.data());
        localPower<2>(low.data(), src.data(), .04197788f);
        middle.swap(energy);
        smooth<2>(src.data(), coarse.data());
        localPower<4>(src.data(), coarse.data(), .02159773f);
        for (int i = 1; i < n - 1; ++i) scratch[i] = .25f * (low[i - 1] + 2.f * low[i] + low[i + 1]);
        for (int i = w; i < n - w; ++i) {
            float fine = .25f * (scratch[i - w] + 2.f * scratch[i] + scratch[i + w]);
            float detail = std::max(ramp((band[i] - 1.55f) / 5.5f), ramp((middle[i] - 10.f) / 18.f));
            float edge = std::max(ramp((middle[i] - 1.30f) / 2.4f), ramp((energy[i] - 1.5f) / 3.f));
            // Back off at high SNR. The half-strength point is about
            // 1.2% RMS noise. In deep shadows, where a single outlier
            // can look like a real edge, taper the detail compensation.
            float strength = variance[i] / (variance[i] + .00014f * base[i] * base[i] + 1.e-6f);
            float dark = variance[i] / (variance[i] + .17f * base[i] * base[i] + 1.e-6f);
            float shadow = ramp((dark - .20f) / .65f);
            edge *= 1.f - .30f * shadow;
            float remove = (.970f + .030f * dark) * strength * (1.f - detail);
            // Compensate for the softening of coherent fine detail by the
            // binomial filter, with a gentler response at broad steps.
            float step = ramp((energy[i] - 5.0f) / 15.f);
            float high = (1.85f + strength - 1.25f * step - 1.1f * dark) * (low[i] - fine) -
                         (1.0f - step) * (fine - src[i]);
            float mid = src[i] - coarse[i];
            float flat = (.76f - 1.86f * dark - .47f * shadow) * (low[i] - fine) - .96f * mid;
            guide[i] = remove * (low[i] - guide[i] + edge * high + (1.f - edge) * flat);
        }
    }

    void run(const uint16_t *data, const Phase *phase, int x0, int pitch, int width, int height,
             uint16_t *dst) {
        prepare(width, height);
        for (int y = 0; y < h; ++y) {
            const uint16_t *row = data + size_t(y) * pitch;
            for (int x = 0; x < w; ++x) {
                const Phase &p = phase[2 * (y & 1) + (x & 1)];
                src[y * w + x] = (float(row[mirror(x0 + x - pad, pitch)]) - p.black) * p.wb;
            }
        }
        // Compare same-phase and all-site averages at the same physical
        // position. A neutral ramp has zero chroma, at every pixel phase.
        binomial<false>(base.data());
        binomial<true>(band.data());
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) {
                const Phase &p = phase[2 * (y & 1) + (x & 1)];
                int i = y * w + x;
                low[i] = p.wb * (p.gain * std::max(0.f, band[i]) + p.wb * p.read);
                band[i] -= base[i];
            }
        smooth<1>(low.data(), variance.data());
        // Subtract coherent colour from the white-balanced mosaic. The
        // residual contains luminance detail and incoherent colour noise.
        // Only the noise correction gets written back to each photosite.
        std::copy(src.begin(), src.end(), guide.begin());
        // Noise powers are sums of squared impulse response coefficients.
        chroma<2, 3>(.04043945f);
        chroma<4, 4>(.01653197f);
        chroma<8, 6>(.00474711f);
        for (int i = 0; i < w * h; ++i) guide[i] -= band[i];
        luma();
        for (int y = 0; y < height; ++y) {
            for (int x = 0; x < width; ++x) {
                const Phase &p = phase[2 * (y & 1) + (x & 1)];
                uint16_t code = data[size_t(y + pad) * pitch + x0 + x];
                float limit = p.white - p.black;
                // Feather the last seven percent before the highlight lock.
                if (float(code) - p.black < .97f * limit) {
                    float blend = ramp((.97f * limit - (float(code) - p.black)) / (.07f * limit));
                    float correction = guide[(y + pad) * w + x + pad] / p.wb;
                    code = uint16_t(std::clamp(code + blend * correction + .5f, 0.f, p.white - 1.f));
                }
                dst[size_t(y) * pitch + x0 + x] = code;
            }
        }
    }
};

// Status 1 is a no-op, 2 means processed, -1 means the caller must discard
// the partially decoded image. Memory is bounded by one strip and worker tiles.
template <class Cancel, class Parallel>
inline int process(uint16_t *raw, const CleanSpec &s, Cancel cancelled, Parallel parallel) {
    Phase phase[4];
    if (!measure(raw, s, phase)) return 1;
    const int w = s.rawW, h = s.rawH;
    const int count = (w + tileW - 1) / tileW, workers = std::min(count, 8);
    if (cancelled()) return -1;
    std::vector<Tile> tiles(workers);
    // No allocations inside dispatch or std::thread callbacks.
    for (int i = 0; i < workers; ++i) tiles[i].prepare(std::min(tileW, w - i * tileW), std::min(tileH, h));
    std::vector<uint16_t> rows(size_t(w) * (tileH + 2 * pad)), out(size_t(w) * tileH);
    for (int y = 0; y < h; y += tileH) {
        if (cancelled()) return -1;
        int height = std::min(tileH, h - y);
        // Preserve the original overlap before writing a strip in place.
        // At the bottom a reflected neighbour can lie in the previous strip.
        if (y > 0)
            std::memmove(rows.data(), rows.data() + size_t(tileH) * w, size_t(2 * pad) * w * sizeof(uint16_t));
        for (int j = y ? 2 * pad : 0; j < height + 2 * pad; ++j) {
            int k = mirror(y + j - pad, h);
            if (k < y) {
                int idx = k - y + pad;
                std::memcpy(rows.data() + size_t(j) * w, rows.data() + size_t(idx) * w,
                            size_t(w) * sizeof(uint16_t));
            } else {
                std::memcpy(rows.data() + size_t(j) * w, raw + size_t(k) * s.rawStride,
                            size_t(w) * sizeof(uint16_t));
            }
        }
        parallel(workers, [&](int begin, int end) {
            for (int worker = begin; worker < end; ++worker)
                for (int x = worker * tileW; x < w; x += workers * tileW)
                    tiles[worker].run(rows.data(), phase, x, w, std::min(tileW, w - x), height, out.data());
        });
        for (int j = 0; j < height; ++j)
            std::memcpy(raw + size_t(y + j) * s.rawStride, out.data() + size_t(j) * w,
                        size_t(w) * sizeof(uint16_t));
    }
    return 2;
}
inline int process(uint16_t *raw, const CleanSpec &s) {
    return process(
        raw, s, [] { return false; }, [](int count, auto run) { bayer::parallelFor(count, 1, run); });
}
} // namespace fc::denoise
