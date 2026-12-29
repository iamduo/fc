// Compiled C++17 kernels for Film Computer negative fidelity upgrades:
//   1. fc_develop_asym: neutral-preserving density-coupled 3x3 asymmetric DIR
//   2. fc_grain_twopop: density-varying two-population grain (fine highlight / coarse shadow)
// Kept separate from fast_kernel.cpp so all frozen legacy stock hashes stay bit-identical.
// Also included directly by native/iPad/Core/Render.cpp for Mac, iPad, and Android parity.

#ifndef FC_NEGATIVE_FIDELITY_KERNEL_HPP
#define FC_NEGATIVE_FIDELITY_KERNEL_HPP

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <thread>
#include <vector>

namespace fc_nf {

using Quad = std::array<float, 4>;

inline int reflectEdge(int x, int n) {
    if (x >= 0 && x < n) return x;
    if (n <= 1) return 0;
    int period = 2 * n;
    x %= period;
    if (x < 0) x += period;
    return (x < n) ? x : (period - 1 - x);
}

template <class Fn>
inline void parallelFor(int n, int chunk, Fn fn) {
    int hw = int(std::max(1u, std::min(8u, std::thread::hardware_concurrency())));
    if (n <= chunk || hw <= 1) {
        fn(0, n);
        return;
    }
    int workers = std::min(hw, (n + chunk - 1) / chunk);
    std::vector<std::thread> pool;
    pool.reserve(workers - 1);
    for (int t = 1; t < workers; ++t) {
        int b = int((int64_t)n * t / workers);
        int e = int((int64_t)n * (t + 1) / workers);
        pool.emplace_back(fn, b, e);
    }
    fn(0, int((int64_t)n / workers));
    for (auto &th : pool) th.join();
}

inline float evalCurve(float x, int c, const float *table) {
    float q = std::clamp((x + 3.f) * (1.f / 7.f), 0.f, 1.f) * 16384.f;
    int i = std::min(int(q), 16383);
    const float *v = table + c * 16385 + i;
    return v[0] + (v[1] - v[0]) * (q - float(i));
}

// Philox4x64-10 matching fast_kernel.cpp / Preview.metal bit-for-bit.
inline Quad philoxNoise(uint64_t pos, uint64_t k0, uint64_t k1) {
    uint64_t a = pos + 1, b = 0, c = 0, d = 0;
    constexpr uint64_t ma = 0xD2E7470EE14C6C93ULL;
    constexpr uint64_t mc = 0xCA5A826395121157ULL;
    for (int j = 0; j < 10; ++j) {
        __uint128_t pa = __uint128_t(a) * ma;
        __uint128_t pc = __uint128_t(c) * mc;
        a = uint64_t(pc >> 64) ^ b ^ k0;
        c = uint64_t(pa >> 64) ^ d ^ k1;
        b = uint64_t(pc);
        d = uint64_t(pa);
        k0 += 0x9E3779B97F4A7C15ULL;
        k1 += 0xBB67AE8584CAA73BULL;
    }
    auto u = [](uint64_t v) { return (float(uint32_t(v >> 40)) + 0.5f) * (1.f / 16777216.f); };
    float r = std::sqrt(-2.f * std::log(u(a)));
    float t = 6.283185307179586f * u(b);
    float s = std::sqrt(-2.f * std::log(u(c)));
    float w = 6.283185307179586f * u(d);
    return {r * std::cos(t), r * std::sin(t), s * std::cos(w), s * std::sin(w)};
}

inline void filterStripRow(const Quad *strip, int stripY0, int h, int w, int y,
                           int r, const float *taps, Quad *colBuf, Quad *rowOut) {
    // Vertical pass into colBuf[0..w-1]
    float w0 = taps[0];
    const Quad *center = strip + size_t(y - stripY0) * w;
    for (int x = 0; x < w; ++x) {
        for (int c = 0; c < 4; ++c) colBuf[x][c] = center[x][c] * w0;
    }
    for (int k = 1; k <= r; ++k) {
        float wk = taps[k];
        int ym = reflectEdge(y - k, h);
        int yp = reflectEdge(y + k, h);
        const Quad *rm = strip + size_t(ym - stripY0) * w;
        const Quad *rp = strip + size_t(yp - stripY0) * w;
        for (int x = 0; x < w; ++x) {
            for (int c = 0; c < 4; ++c) colBuf[x][c] += (rm[x][c] + rp[x][c]) * wk;
        }
    }
    // Horizontal pass into rowOut[0..w-1]
    int innerStart = std::min(r, w);
    int innerEnd = std::max(innerStart, w - r);
    for (int x = 0; x < innerStart; ++x) {
        Quad v;
        for (int c = 0; c < 4; ++c) v[c] = colBuf[x][c] * w0;
        for (int k = 1; k <= r; ++k) {
            float wk = taps[k];
            const Quad &a = colBuf[reflectEdge(x - k, w)];
            const Quad &b = colBuf[reflectEdge(x + k, w)];
            for (int c = 0; c < 4; ++c) v[c] += (a[c] + b[c]) * wk;
        }
        rowOut[x] = v;
    }
    for (int x = innerStart; x < innerEnd; ++x) {
        Quad v;
        for (int c = 0; c < 4; ++c) v[c] = colBuf[x][c] * w0;
        for (int k = 1; k <= r; ++k) {
            float wk = taps[k];
            const Quad &a = colBuf[x - k];
            const Quad &b = colBuf[x + k];
            for (int c = 0; c < 4; ++c) v[c] += (a[c] + b[c]) * wk;
        }
        rowOut[x] = v;
    }
    for (int x = innerEnd; x < w; ++x) {
        Quad v;
        for (int c = 0; c < 4; ++c) v[c] = colBuf[x][c] * w0;
        for (int k = 1; k <= r; ++k) {
            float wk = taps[k];
            const Quad &a = colBuf[reflectEdge(x - k, w)];
            const Quad &b = colBuf[reflectEdge(x + k, w)];
            for (int c = 0; c < 4; ++c) v[c] += (a[c] + b[c]) * wk;
        }
        rowOut[x] = v;
    }
}

}  // namespace fc_nf

extern "C" void fc_develop_asym(
    int n, float *field, const float *shift, const float *k9, const float *curve) {
    const float s0 = shift[0], s1 = shift[1], s2 = shift[2];
    const float k01 = k9[1], k02 = k9[2];
    const float k10 = k9[3], k12 = k9[5];
    const float k20 = k9[6], k21 = k9[7];
    fc_nf::parallelFor(n, 16384, [&](int first, int last) {
        for (int i = first; i < last; ++i) {
            float *p = field + size_t(i) * 3;
            float h0 = std::log10(std::max(p[0] * (1.f / 0.18f), 1e-12f)) + s0;
            float h1 = std::log10(std::max(p[1] * (1.f / 0.18f), 1e-12f)) + s1;
            float h2 = std::log10(std::max(p[2] * (1.f / 0.18f), 1e-12f)) + s2;

            float act0 = fc_nf::evalCurve(h0, 0, curve);
            float act1 = fc_nf::evalCurve(h1, 1, curve);
            float act2 = fc_nf::evalCurve(h2, 2, curve);

            float d0 = 0.f;
            if (k01 != 0.f) d0 += k01 * (fc_nf::evalCurve(h0 + (s1 - s0), 1, curve) - act1);
            if (k02 != 0.f) d0 += k02 * (fc_nf::evalCurve(h0 + (s2 - s0), 2, curve) - act2);

            float d1 = 0.f;
            if (k10 != 0.f) d1 += k10 * (fc_nf::evalCurve(h1 + (s0 - s1), 0, curve) - act0);
            if (k12 != 0.f) d1 += k12 * (fc_nf::evalCurve(h1 + (s2 - s1), 2, curve) - act2);

            float d2 = 0.f;
            if (k20 != 0.f) d2 += k20 * (fc_nf::evalCurve(h2 + (s0 - s2), 0, curve) - act0);
            if (k21 != 0.f) d2 += k21 * (fc_nf::evalCurve(h2 + (s1 - s2), 1, curve) - act1);

            p[0] = fc_nf::evalCurve(h0 + d0, 0, curve);
            p[1] = fc_nf::evalCurve(h1 + d1, 1, curve);
            p[2] = fc_nf::evalCurve(h2 + d2, 2, curve);
        }
    });
}

// Bounded-memory striped two-population density-varying grain kernel.
// Supports arbitrary full-frame coordinates (originX, originY, fullW) so 1:1 tiles match full frames.
extern "C" void fc_grain_twopop(
    float *field, int h, int w,
    int originX, int originY, int fullW,
    const uint64_t *keysFine, const uint64_t *keysCoarse,
    int rFine, const float *tapsFine,
    int rCoarse, const float *tapsCoarse,
    float amountRms,
    const float *calGain3,
    const float *pLo3,
    const float *pHi3,
    float rhoFine, float rhoCoarse,
    float pixRmsCoarse,
    float skewMax,
    const float *invMax3) {
    if (h <= 0 || w <= 0 || amountRms == 0.f) return;
    const uint64_t kf0 = keysFine[0], kf1 = keysFine[1];
    const uint64_t kc0 = keysCoarse[0], kc1 = keysCoarse[1];
    const uint64_t fw = (fullW > 0) ? uint64_t(fullW) : uint64_t(w);
    const float shF = std::sqrt(rhoFine), inF = std::sqrt(1.f - rhoFine);
    const float shC = std::sqrt(rhoCoarse), inC = std::sqrt(1.f - rhoCoarse);
    const float invPixC = 1.f / std::max(pixRmsCoarse, 1e-6f);
    const float amp[3] = {amountRms * calGain3[0], amountRms * calGain3[1], amountRms * calGain3[2]};
    const float span[3] = {
        std::max(pHi3[0] - pLo3[0], 1e-6f),
        std::max(pHi3[1] - pLo3[1], 1e-6f),
        std::max(pHi3[2] - pLo3[2], 1e-6f),
    };

    const int maxR = std::max(rFine, rCoarse);
    // Keep peak strip RAM bounded (~48 MB even at 12000 px wide)
    const int stripH = std::max(32, std::min(h, 1500000 / std::max(1, w)));
    std::vector<fc_nf::Quad> stripF, stripC;

    for (int yStart = 0; yStart < h; yStart += stripH) {
        const int yEnd = std::min(h, yStart + stripH);
        const int sy0 = std::max(0, yStart - maxR);
        const int sy1 = std::min(h, yEnd + maxR);
        const int sh = sy1 - sy0;
        const size_t sn = size_t(sh) * w;
        stripF.resize(sn);
        stripC.resize(sn);

        // Generate independent full-frame-indexed Philox streams for this strip
        fc_nf::parallelFor(sh, std::max(1, 8192 / std::max(1, w)), [&](int r0, int r1) {
            for (int r = r0; r < r1; ++r) {
                uint64_t gy = uint64_t(originY + sy0 + r);
                fc_nf::Quad *df = stripF.data() + size_t(r) * w;
                fc_nf::Quad *dc = stripC.data() + size_t(r) * w;
                for (int x = 0; x < w; ++x) {
                    uint64_t pos = gy * fw + uint64_t(originX + x);
                    df[x] = fc_nf::philoxNoise(pos, kf0, kf1);
                    dc[x] = fc_nf::philoxNoise(pos, kc0, kc1);
                }
            }
        });

        // Filter and blend row-by-row for y in [yStart, yEnd)
        fc_nf::parallelFor(yEnd - yStart, std::max(1, 8192 / std::max(1, w)), [&](int i0, int i1) {
            std::vector<fc_nf::Quad> colF(w), rowF(w), colC(w), rowC(w);
            for (int i = i0; i < i1; ++i) {
                int y = yStart + i;
                fc_nf::filterStripRow(stripF.data(), sy0, h, w, y, rFine, tapsFine, colF.data(), rowF.data());
                fc_nf::filterStripRow(stripC.data(), sy0, h, w, y, rCoarse, tapsCoarse, colC.data(), rowC.data());
                float *dst = field + size_t(y) * w * 3;
                for (int x = 0; x < w; ++x) {
                    float *p = dst + size_t(x) * 3;
                    const fc_nf::Quad &rf = rowF[x];
                    const fc_nf::Quad &rc = rowC[x];
                    const float sf = shF * rf[3];
                    const float sc = shC * rc[3];
                    for (int c = 0; c < 3; ++c) {
                        float d = p[c];
                        float pf = std::clamp(d * invMax3[c], 0.f, 1.f);
                        float env = std::sqrt(4.f * pf * (1.f - pf));
                        float u = std::clamp((pf - pLo3[c]) / span[c], 0.f, 1.f);
                        float fFine = u * u * (3.f - 2.f * u);
                        if (c == 2) fFine *= fFine;  // Delayed blue/yellow recruitment
                        float zf = sf + inF * rf[c];
                        float zc = sc + inC * rc[c];
                        float zcUnit = zc * invPixC;
                        float skew = skewMax * (1.f - fFine);
                        float zcSkew = (zcUnit + skew * (zcUnit * zcUnit - 1.f)) / std::sqrt(1.f + 2.f * skew * skew);
                        float zcFinal = zcSkew * pixRmsCoarse;
                        float mixed = std::sqrt(fFine) * zf + std::sqrt(1.f - fFine) * zcFinal;
                        p[c] = d + amp[c] * env * mixed;
                    }
                }
            }
        });
    }
}

#endif  // FC_NEGATIVE_FIDELITY_KERNEL_HPP
