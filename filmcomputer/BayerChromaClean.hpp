#pragma once
// Variance-calibrated, strictly chroma-only pre-film Bayer shadow noise cleanup.
// Shared pure-C++17 header compiled into both Python (bayer_chroma_clean.cpp) and
// native Mac/iPad/Android LibRaw decode (native/iPad/Core/Input.cpp) so all platforms
// execute identical bounded-memory math.
//
// Physics summary:
//   1. Operates ONLY on 2x2 Bayer RAW mosaics (4-phase R/G1/G2/B) before demosaicing.
//      Non-Bayer sensors (e.g. X-Trans) and flat/degenerate frames return untouched.
//   2. Estimates per-phase shot+read variance (var = gain * mean + read) directly from
//      the 16-bit mosaic via robust octave-binned same-color HH median absolute deviation
//      and soft-L1 regression (matching research/tungsten/sensor.py).
//   3. Applies a 4-scale undecimated B3-spline wavelet transform (steps 1, 2, 4, 8) in
//      bounded horizontal strips (256 half-res rows + 48-row halo -> ~32 MB on 102 MP).
//   4. Decomposes WB-normalized RGGB wavelet detail into an EXACT invertible basis:
//        - Luminance detail d_L = 0.2627 d_R + 0.3390 d_G1 + 0.3390 d_G2 + 0.0593 d_B
//          (100% UNTOUCHED — leaves edges, fabric, foliage, hair and ISO 64 detail intact)
//        - Opponent chroma details: RG = d_R - G_avg, BG = d_B - G_avg, GG = d_G1 - d_G2
//      Applies Wiener shrinkage ONLY to (RG, BG, GG) using exact propagated shot+read
//      variance, automatically backing off on clean low-ISO RAWs.
//   5. Clipped / near-saturated photosites (>= 97% of per-channel ceiling) are untouched.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#else
#include <thread>
#endif

namespace fc {
namespace bayer {

struct CleanSpec {
    int rawW = 0;
    int rawH = 0;
    int rawStride = 0;        // Row stride in uint16_t elements (>= rawW)
    uint8_t pattern[4]{};     // 2x2 row-major raw color indices (0=R, 1=G1, 2=B, 3=G2)
    float black[4]{};         // Per-raw-channel black level (indexed by pattern value 0..3)
    float white[4]{};         // Per-raw-channel saturation ceiling (indexed by pattern value 0..3)
    float wb[3]{1.f, 1.f, 1.f}; // White balance multipliers [R, G, B]
};

template <typename F>
inline void parallelFor(int n, int threshold, F fn) {
    int workers = std::min(8, std::max(1, n / std::max(1, threshold)));
    if (workers <= 1) {
        fn(0, n);
        return;
    }
#ifdef __APPLE__
    auto task = [&](size_t i) {
        fn(int(int64_t(i) * n / workers), int(int64_t(i + 1) * n / workers));
    };
    dispatch_apply_f(workers, DISPATCH_APPLY_AUTO, &task,
                     [](void *f, size_t i) { (*static_cast<decltype(task) *>(f))(i); });
#else
    std::vector<std::thread> threads;
    threads.reserve(workers - 1);
    for (int i = 1; i < workers; ++i) {
        int b = int(int64_t(i) * n / workers);
        int e = int(int64_t(i + 1) * n / workers);
        threads.emplace_back(fn, b, e);
    }
    fn(0, n / workers);
    for (auto &t : threads) t.join();
#endif
}

inline int reflectIdx(int x, int n) {
    if (x >= 0 && x < n) return x;
    if (n <= 1) return 0;
    int period = 2 * n;
    x %= period;
    if (x < 0) x += period;
    return (x < n) ? x : (period - 1 - x);
}

inline float vectorMedian(std::vector<float> &v) {
    size_t n = v.size();
    if (n == 0) return 0.f;
    size_t mid = n / 2;
    std::nth_element(v.begin(), v.begin() + mid, v.end());
    float hi = v[mid];
    if (n & 1u) return hi;
    float lo = *std::max_element(v.begin(), v.begin() + mid);
    return 0.5f * (lo + hi);
}

// Fit var = gain * mu + read (gain >= 0.01, read >= 0.01) minimizing soft-L1 loss on
// log(mu * gain + read) - 2 * log(sigma) with f_scale = 0.12 (exact match to sensor.py).
inline bool fitShotReadSoftL1(const std::vector<double> &mu,
                              const std::vector<double> &sigma,
                              double &outGain,
                              double &outRead) {
    const size_t m = mu.size();
    if (m < 3) return false;
    static constexpr double kFScale = 0.12;
    static constexpr double kMinVal = 0.01;
    // Optimize in u = log(max(g - kMinVal, eps)), or directly constrained damped Gauss-Newton on (g, r).
    double g = 1.0;
    double r = 25.0;

    auto cost = [&](double cg, double cr) -> double {
        double total = 0.0;
        for (size_t i = 0; i < m; ++i) {
            double v = std::max(mu[i] * cg + cr, 1e-12);
            double res = std::log(v) - 2.0 * std::log(sigma[i]);
            double z = res / kFScale;
            total += (kFScale * kFScale) * (std::sqrt(1.0 + z * z) - 1.0);
        }
        return total;
    };

    double curCost = cost(g, r);
    double lambda = 1e-3;
    for (int iter = 0; iter < 60; ++iter) {
        double H00 = 0.0, H01 = 0.0, H11 = 0.0;
        double b0 = 0.0, b1 = 0.0;
        for (size_t i = 0; i < m; ++i) {
            double v = std::max(mu[i] * g + r, 1e-12);
            double res = std::log(v) - 2.0 * std::log(sigma[i]);
            double z = res / kFScale;
            double w = 1.0 / std::sqrt(1.0 + z * z);
            // Parameterize steps multiplicatively: dg = g * du, dr = r * dv
            double j0 = (mu[i] * g) / v;
            double j1 = r / v;
            H00 += w * j0 * j0;
            H01 += w * j0 * j1;
            H11 += w * j1 * j1;
            b0 -= w * j0 * res;
            b1 -= w * j1 * res;
        }
        double d00 = H00 + lambda * (H00 + 1e-6);
        double d11 = H11 + lambda * (H11 + 1e-6);
        double det = d00 * d11 - H01 * H01;
        if (!(std::fabs(det) > 1e-18)) break;
        double du = (d11 * b0 - H01 * b1) / det;
        double dv = (-H01 * b0 + d00 * b1) / det;
        du = std::clamp(du, -1.5, 1.5);
        dv = std::clamp(dv, -1.5, 1.5);
        double ng = std::max(kMinVal, g * std::exp(du));
        double nr = std::max(kMinVal, r * std::exp(dv));
        double nextCost = cost(ng, nr);
        if (nextCost < curCost) {
            double rel = (curCost - nextCost) / std::max(curCost, 1e-12);
            g = ng;
            r = nr;
            curCost = nextCost;
            lambda = std::max(lambda * 0.5, 1e-7);
            if (rel < 1e-11 && std::fabs(du) < 1e-7 && std::fabs(dv) < 1e-7) break;
        } else {
            lambda = std::min(lambda * 4.0, 1e6);
            if (lambda >= 1e6) break;
        }
    }
    if (!std::isfinite(g) || !std::isfinite(r) || !(g >= kMinVal) || !(r >= kMinVal)) return false;
    outGain = g;
    outRead = r;
    return true;
}

// Estimate shot+read variance for one Bayer phase from the full 16-bit mosaic.
inline bool estimatePhaseVariance(const uint16_t *rawImage,
                                  int rawW, int rawH, int rawStride,
                                  int py, int px, float black, float limit,
                                  double &outGain, double &outRead) {
    const int ph = (rawH / 2) & ~1;
    const int pw = (rawW / 2) & ~1;
    if (ph < 12 || pw < 12 || !(limit > 16.f)) return false;

    const int nCellsY = ph / 2;
    const int nCellsX = pw / 2;
    // Match research/tungsten/sensor.py's ::5 row stride on large images; use stride 1 on small frames.
    const int rowStride = (nCellsY >= 200) ? 5 : 1;
    const size_t minSamples = (nCellsY >= 200 && nCellsX >= 200) ? 3000u : 64u;

    std::array<std::vector<float>, 12> binLv;
    std::array<std::vector<float>, 12> binHH;
    const float maxLv = 0.94f * limit;

    for (int cy = 0; cy < nCellsY; cy += rowStride) {
        int y0 = (2 * cy) * 2 + py;
        int y1 = (2 * cy + 1) * 2 + py;
        const uint16_t *r0 = rawImage + size_t(y0) * rawStride;
        const uint16_t *r1 = rawImage + size_t(y1) * rawStride;
        for (int cx = 0; cx < nCellsX; ++cx) {
            int x0 = (2 * cx) * 2 + px;
            int x1 = (2 * cx + 1) * 2 + px;
            float v00 = float(r0[x0]) - black;
            float v01 = float(r0[x1]) - black;
            float v10 = float(r1[x0]) - black;
            float v11 = float(r1[x1]) - black;
            float lv = 0.25f * (v00 + v01 + v10 + v11);
            if (!(lv >= 8.f && lv < maxLv)) continue;
            // Octave bin k: 2^(3+k) <= lv < 2^(4+k) for k in 0..11
            int k = 0;
            float edge = 16.f;
            while (k < 11 && lv >= edge) {
                edge *= 2.f;
                ++k;
            }
            float hh = std::fabs(0.5f * (v00 - v01 - v10 + v11));
            binLv[k].push_back(lv);
            binHH[k].push_back(hh);
        }
    }

    std::vector<double> mu;
    std::vector<double> sigma;
    for (int k = 0; k < 12; ++k) {
        if (binLv[k].size() < minSamples) continue;
        float medHH = vectorMedian(binHH[k]);
        float sig = medHH / 0.67448975f;
        if (sig > 0.f) {
            float medMu = vectorMedian(binLv[k]);
            if (medMu > 0.f) {
                mu.push_back(double(medMu));
                sigma.push_back(double(sig));
            }
        }
    }
    if (mu.size() < 3) return false;
    return fitShotReadSoftL1(mu, sigma, outGain, outRead);
}

// Separable 2D box filter (uniform_filter) with exact SciPy mode='reflect'.
// O(1) per pixel using running sums.
inline void boxFilter2D(const float *src, float *dst, float *tmp, int h, int w, int side) {
    const int rad = side / 2;
    const float inv = 1.f / float(side);
    // Horizontal pass: src -> tmp
    parallelFor(h, 16, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            const float *srow = src + size_t(y) * w;
            float *trow = tmp + size_t(y) * w;
            double acc = 0.0;
            for (int k = -rad; k <= rad; ++k) acc += double(srow[reflectIdx(k, w)]);
            trow[0] = float(acc * inv);
            for (int x = 1; x < w; ++x) {
                acc += double(srow[reflectIdx(x + rad, w)]) - double(srow[reflectIdx(x - 1 - rad, w)]);
                trow[x] = float(acc * inv);
            }
        }
    });
    // Vertical pass: tmp -> dst (parallel over columns in tiles for cache friendliness)
    parallelFor(w, 64, [&](int x0, int x1) {
        for (int x = x0; x < x1; ++x) {
            double acc = 0.0;
            for (int k = -rad; k <= rad; ++k) acc += double(tmp[size_t(reflectIdx(k, h)) * w + x]);
            dst[x] = float(acc * inv);
            for (int y = 1; y < h; ++y) {
                acc += double(tmp[size_t(reflectIdx(y + rad, h)) * w + x])
                     - double(tmp[size_t(reflectIdx(y - 1 - rad, h)) * w + x]);
                dst[size_t(y) * w + x] = float(acc * inv);
            }
        }
    });
}

// Separable 5-tap à-trous B3-spline [1, 4, 6, 4, 1]/16 at stride `step` (SciPy mode='reflect').
inline void splineSmooth2D(const float *src, float *dst, float *tmp, int h, int w, int step) {
    const int s1 = step;
    const int s2 = 2 * step;
    static constexpr float k1 = 1.f / 16.f;
    static constexpr float k4 = 4.f / 16.f;
    static constexpr float k6 = 6.f / 16.f;

    // Horizontal pass: src -> tmp
    parallelFor(h, 16, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            const float *srow = src + size_t(y) * w;
            float *trow = tmp + size_t(y) * w;
            int innerStart = std::min(s2, w);
            int innerEnd = std::max(innerStart, w - s2);
            for (int x = 0; x < innerStart; ++x) {
                trow[x] = k1 * (srow[reflectIdx(x - s2, w)] + srow[reflectIdx(x + s2, w)])
                        + k4 * (srow[reflectIdx(x - s1, w)] + srow[reflectIdx(x + s1, w)])
                        + k6 * srow[x];
            }
            for (int x = innerStart; x < innerEnd; ++x) {
                trow[x] = k1 * (srow[x - s2] + srow[x + s2])
                        + k4 * (srow[x - s1] + srow[x + s1])
                        + k6 * srow[x];
            }
            for (int x = innerEnd; x < w; ++x) {
                trow[x] = k1 * (srow[reflectIdx(x - s2, w)] + srow[reflectIdx(x + s2, w)])
                        + k4 * (srow[reflectIdx(x - s1, w)] + srow[reflectIdx(x + s1, w)])
                        + k6 * srow[x];
            }
        }
    });

    // Vertical pass: tmp -> dst
    parallelFor(h, 16, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            const float *rm2 = tmp + size_t(reflectIdx(y - s2, h)) * w;
            const float *rm1 = tmp + size_t(reflectIdx(y - s1, h)) * w;
            const float *r0  = tmp + size_t(y) * w;
            const float *rp1 = tmp + size_t(reflectIdx(y + s1, h)) * w;
            const float *rp2 = tmp + size_t(reflectIdx(y + s2, h)) * w;
            float *drow = dst + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                drow[x] = k1 * (rm2[x] + rp2[x]) + k4 * (rm1[x] + rp1[x]) + k6 * r0[x];
            }
        }
    });
}

// Compute exact 2D noise power factor for each à-trous B3-spline wavelet band.
inline std::array<float, 4> waveletNoisePowers() {
    static constexpr int kSteps[4] = {1, 2, 4, 8};
    static constexpr double kTaps5[5] = {1.0 / 16.0, 4.0 / 16.0, 6.0 / 16.0, 4.0 / 16.0, 1.0 / 16.0};
    std::vector<double> kernel(1, 1.0);
    std::array<float, 4> powers{};
    for (int s = 0; s < 4; ++s) {
        int step = kSteps[s];
        std::vector<double> taps(4 * step + 1, 0.0);
        for (int j = 0; j < 5; ++j) taps[j * step] = kTaps5[j];
        std::vector<double> next(kernel.size() + taps.size() - 1, 0.0);
        for (size_t i = 0; i < kernel.size(); ++i)
            for (size_t j = 0; j < taps.size(); ++j)
                next[i + j] += kernel[i] * taps[j];
        double kk = 0.0, nn = 0.0, dot = 0.0;
        for (double v : kernel) kk += v * v;
        for (double v : next) nn += v * v;
        for (size_t i = 0; i < kernel.size(); ++i) dot += kernel[i] * next[i + 2 * step];
        powers[s] = float(kk * kk + nn * nn - 2.0 * dot * dot);
        kernel = std::move(next);
    }
    return powers;
}

// Clean high-ISO Bayer shadow chroma noise in-place on an unpacked 16-bit Bayer mosaic.
// Returns:
//   0 = unsupported / invalid input (non-Bayer, invalid limits) -> untouched
//   1 = insufficient tonal bins for variance fit -> untouched
//   2 = chroma cleanup applied successfully
inline int cleanChromaInplace(uint16_t *rawImage, const CleanSpec &spec) {
    if (!rawImage || spec.rawW < 32 || spec.rawH < 32 || spec.rawStride < spec.rawW) return 0;
    if (!(spec.wb[0] > 1e-5f && spec.wb[1] > 1e-5f && spec.wb[2] > 1e-5f)) return 0;

    // Map arbitrary 2x2 Bayer ordering (RGGB, BGGR, GRBG, GBRG) into canonical [R, G1, G2, B].
    int phaseY[4] = {-1, -1, -1, -1};
    int phaseX[4] = {-1, -1, -1, -1};
    int rawCh[4] = {-1, -1, -1, -1};
    int gFound = 0;
    for (int py = 0; py < 2; ++py) {
        for (int px = 0; px < 2; ++px) {
            uint8_t ch = spec.pattern[py * 2 + px] & 3u;
            int slot = -1;
            if (ch == 0) slot = 0;
            else if (ch == 2) slot = 3;
            else {
                slot = (gFound == 0) ? 1 : 2;
                ++gFound;
            }
            if (slot < 0 || phaseY[slot] >= 0) return 0;
            phaseY[slot] = py;
            phaseX[slot] = px;
            rawCh[slot] = int(ch);
        }
    }
    if (gFound != 2 || phaseY[0] < 0 || phaseY[3] < 0) return 0;

    float black[4], white[4], limit[4];
    for (int p = 0; p < 4; ++p) {
        black[p] = spec.black[rawCh[p]];
        white[p] = spec.white[rawCh[p]];
        limit[p] = white[p] - black[p];
        if (!(limit[p] > 16.f)) return 0;
    }

    // Normalize WB relative to G so values stay O(1) regardless of camera scale.
    float invG = 1.f / spec.wb[1];
    float wbP[4] = {spec.wb[0] * invG, 1.f, 1.f, spec.wb[2] * invG};
    float invWbP[4] = {1.f / wbP[0], 1.f, 1.f, 1.f / wbP[3]};

    // Step 1: Fit per-phase shot+read variance on the full 16-bit mosaic.
    double gainD[4]{}, readD[4]{};
    bool okVar[4]{};
    parallelFor(4, 1, [&](int p0, int p1) {
        for (int p = p0; p < p1; ++p) {
            okVar[p] = estimatePhaseVariance(rawImage, spec.rawW, spec.rawH, spec.rawStride,
                                             phaseY[p], phaseX[p], black[p], limit[p],
                                             gainD[p], readD[p]);
        }
    });
    if (!okVar[0] || !okVar[1] || !okVar[2] || !okVar[3]) return 1;

    float gain[4], readV[4];
    for (int p = 0; p < 4; ++p) {
        gain[p] = float(gainD[p]);
        readV[p] = float(readD[p]);
    }

    // Step 2: Process in bounded horizontal half-res strips (256 rows + 48-row halo).
    // 48 half-res rows exceeds the exact accumulated support (30 + 16 = 46) for steps (1,2,4,8).
    const int ph = spec.rawH / 2;
    const int pw = spec.rawW / 2;
    static constexpr int kStripH = 256;
    static constexpr int kPad = 48;
    static constexpr int kSteps[4] = {1, 2, 4, 8};
    static constexpr float kAlphaC = 2.2f;
    static constexpr float kAlphaGG = 1.5f;
    static constexpr float kWR = 0.2627f, kWG1 = 0.3390f, kWG2 = 0.3390f, kWB = 0.0593f;
    const auto powers = waveletNoisePowers();

    const size_t maxStripPixels = size_t(std::min(ph, kStripH + 2 * kPad)) * pw;
    std::vector<float> cur[4], acc[4], smooth[4], varP[4], s2[4];
    for (int p = 0; p < 4; ++p) {
        cur[p].resize(maxStripPixels);
        acc[p].resize(maxStripPixels);
        smooth[p].resize(maxStripPixels);
        varP[p].resize(maxStripPixels);
        s2[p].resize(maxStripPixels);
    }
    std::vector<float> tmp(maxStripPixels);
    std::vector<float> rgBuf(maxStripPixels), bgBuf(maxStripPixels), ggBuf(maxStripPixels);
    std::vector<float> eRg(maxStripPixels), eBg(maxStripPixels), eGg(maxStripPixels);

    for (int yStart = 0; yStart < ph; yStart += kStripH) {
        const int yEnd = std::min(ph, yStart + kStripH);
        const int ry0 = std::max(0, yStart - kPad);
        const int ry1 = std::min(ph, yEnd + kPad);
        const int sh = ry1 - ry0;
        const size_t sn = size_t(sh) * pw;

        // Extract black-subtracted planes and build local variance map var_p = wb_p^2 * (gain * box5(raw) + read).
        for (int p = 0; p < 4; ++p) {
            const int py = phaseY[p], px = phaseX[p];
            const float bl = black[p];
            float *rawDst = smooth[p].data();
            float *curDst = cur[p].data();
            const float wbMul = wbP[p];
            parallelFor(sh, 16, [&](int r0, int r1) {
                for (int r = r0; r < r1; ++r) {
                    const uint16_t *srcRow = rawImage + size_t(2 * (ry0 + r) + py) * spec.rawStride;
                    float *rd = rawDst + size_t(r) * pw;
                    float *cd = curDst + size_t(r) * pw;
                    for (int x = 0; x < pw; ++x) {
                        float v = float(srcRow[2 * x + px]) - bl;
                        rd[x] = v;
                        cd[x] = v * wbMul;
                    }
                }
            });
            boxFilter2D(rawDst, varP[p].data(), tmp.data(), sh, pw, 5);
            const float g = gain[p], rd = readV[p], wb2 = wbMul * wbMul;
            float *vp = varP[p].data();
            parallelFor(sh, 16, [&](int r0, int r1) {
                for (int r = r0; r < r1; ++r) {
                    float *row = vp + size_t(r) * pw;
                    for (int x = 0; x < pw; ++x) {
                        row[x] = wb2 * (g * std::max(row[x], 0.f) + rd);
                    }
                }
            });
            std::memset(acc[p].data(), 0, sn * sizeof(float));
        }

        // 4-scale undecimated B3-spline wavelet chroma shrinkage (luminance d_L untouched).
        for (int si = 0; si < 4; ++si) {
            const int step = kSteps[si];
            const int side = std::min(4 * step + 1, 33);
            const float pwr = powers[si];

            for (int p = 0; p < 4; ++p) {
                splineSmooth2D(cur[p].data(), smooth[p].data(), tmp.data(), sh, pw, step);
                boxFilter2D(varP[p].data(), s2[p].data(), tmp.data(), sh, pw, side);
            }

            // Compute opponent chroma details (rg, bg, gg) and their squared energies.
            parallelFor(sh, 16, [&](int r0, int r1) {
                for (int r = r0; r < r1; ++r) {
                    size_t off = size_t(r) * pw;
                    for (int x = 0; x < pw; ++x) {
                        size_t i = off + x;
                        float d0 = cur[0][i] - smooth[0][i];
                        float d1 = cur[1][i] - smooth[1][i];
                        float d2 = cur[2][i] - smooth[2][i];
                        float d3 = cur[3][i] - smooth[3][i];
                        float gAvg = 0.5f * (d1 + d2);
                        float rg = d0 - gAvg;
                        float bg = d3 - gAvg;
                        float gg = d1 - d2;
                        rgBuf[i] = rg * rg;
                        bgBuf[i] = bg * bg;
                        ggBuf[i] = gg * gg;
                    }
                }
            });

            boxFilter2D(rgBuf.data(), eRg.data(), tmp.data(), sh, pw, side);
            boxFilter2D(bgBuf.data(), eBg.data(), tmp.data(), sh, pw, side);
            boxFilter2D(ggBuf.data(), eGg.data(), tmp.data(), sh, pw, side);

            // Shrink ONLY (rg, bg, gg); invert basis keeping d_L strictly invariant.
            parallelFor(sh, 16, [&](int r0, int r1) {
                for (int r = r0; r < r1; ++r) {
                    size_t off = size_t(r) * pw;
                    for (int x = 0; x < pw; ++x) {
                        size_t i = off + x;
                        float d0 = cur[0][i] - smooth[0][i];
                        float d1 = cur[1][i] - smooth[1][i];
                        float d2 = cur[2][i] - smooth[2][i];
                        float d3 = cur[3][i] - smooth[3][i];

                        float dL = kWR * d0 + kWG1 * d1 + kWG2 * d2 + kWB * d3;
                        float gAvg = 0.5f * (d1 + d2);
                        float rg = d0 - gAvg;
                        float bg = d3 - gAvg;
                        float gg = d1 - d2;

                        float s20 = pwr * s2[0][i];
                        float s21 = pwr * s2[1][i];
                        float s22 = pwr * s2[2][i];
                        float s23 = pwr * s2[3][i];

                        float vRg = std::max(s20 + 0.25f * (s21 + s22), 1e-9f);
                        float vBg = std::max(s23 + 0.25f * (s21 + s22), 1e-9f);
                        float vGg = std::max(s21 + s22, 1e-9f);

                        float snrRg = std::max(eRg[i] / vRg, 1e-9f);
                        float snrBg = std::max(eBg[i] / vBg, 1e-9f);
                        float snrGg = std::max(eGg[i] / vGg, 1e-9f);

                        float keepRg = std::clamp(1.f - kAlphaC / snrRg, 0.f, 1.f);
                        float keepBg = std::clamp(1.f - kAlphaC / snrBg, 0.f, 1.f);
                        float keepGg = std::clamp(1.f - kAlphaGG / snrGg, 0.f, 1.f);

                        float rgS = rg * keepRg;
                        float bgS = bg * keepBg;
                        float ggS = gg * keepGg;

                        float gAvgS = dL - kWR * rgS - kWB * bgS;
                        acc[0][i] += gAvgS + rgS;
                        acc[1][i] += gAvgS + 0.5f * ggS;
                        acc[2][i] += gAvgS - 0.5f * ggS;
                        acc[3][i] += gAvgS + bgS;
                    }
                }
            });

            for (int p = 0; p < 4; ++p) std::swap(cur[p], smooth[p]);
        }

        // Write back ONLY interior rows [yStart, yEnd), leaving >= 97% saturated pixels untouched.
        const int outH = yEnd - yStart;
        const int rOff = yStart - ry0;
        for (int p = 0; p < 4; ++p) {
            const int py = phaseY[p], px = phaseX[p];
            const float bl = black[p];
            const float invWb = invWbP[p];
            const int lim = int(0.97f * white[p]);
            const int maxVal = std::max(0, lim - 1);
            const float *accP = acc[p].data();
            const float *curP = cur[p].data();
            parallelFor(outH, 16, [&](int i0, int i1) {
                for (int i = i0; i < i1; ++i) {
                    int y = yStart + i;
                    uint16_t *dstRow = rawImage + size_t(2 * y + py) * spec.rawStride;
                    size_t off = size_t(rOff + i) * pw;
                    for (int x = 0; x < pw; ++x) {
                        uint16_t &cell = dstRow[2 * x + px];
                        if (int(cell) < lim) {
                            float v = (accP[off + x] + curP[off + x]) * invWb + bl;
                            int iv = int(std::lrintf(v));
                            cell = uint16_t(std::clamp(iv, 0, maxVal));
                        }
                    }
                }
            });
        }
    }

    return 2;
}

}  // namespace bayer
}  // namespace fc
