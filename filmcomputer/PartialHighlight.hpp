#pragma once
// Deterministic, zero-ML local color-line partial-clipping recovery for linear RAWs.
// Shared header compiled into both Mac (partial_highlight.cpp -> ctypes dylib) and
// iPad (native/iPad/Core/Input.cpp) so both platforms execute identical math.
//
// Physics summary:
//   1. Unclipped sensor pixels (< 94% saturation in all channels) are untouched (0.0 diff).
//   2. Partially clipped pixels (1-2 saturated channels, >= 1 surviving channel) recover
//      the clipped channel(s) from the surviving channel multiplied by the local unclipped
//      rim color ratio, weighted by brightness and distance and gated by variance and
//      RGB triangle-closure consistency (gamma -> 0 on ambiguous/mixed rims).
//   3. 3-channel saturated pixels inside colored emitters obey the monotonic physical
//      lower bound (weakest channel >= sat_level) with zero boost on neutral white cores.
//   4. Recovered excess radiance transforms through LibRaw's exact camera-to-Rec.2020
//      linear matrix before exposure gain and camera tone curves.

#include <algorithm>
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
namespace partial {

struct RawSpec {
    int rawW = 0;
    int rawH = 0;
    int rawStride = 0;       // Row stride in uint16_t elements (>= rawW)
    int patW = 2;            // Periodic CFA pattern width (2 Bayer, 6 X-Trans, <= 6)
    int patH = 2;            // Periodic CFA pattern height (2 Bayer, 6 X-Trans, <= 6)
    uint8_t pattern[36]{};   // Raw channel index 0..3 at (r % patH) * patW + (c % patW)
    float black[4]{};        // Per-channel black level
    float white[4]{};        // LibRaw linear normalization ceiling (color.maximum)
    float sat[4]{};          // Sensor saturation ceiling (min(linear_max, maximum))
    float matrix[3][3]{};    // Exact LibRaw raw_norm -> linear Rec.2020 matrix
};

struct Map {
    RawSpec spec{};
    float invSpan[4]{};
    float satNorm[4]{};
    int tileW = 0;
    int tileH = 0;
    int block = 8;
    bool hasClipped = false;
    // Per coarse tile (only allocated when hasClipped == true):
    //   Pair order: 0 = (R,G), 1 = (R,B), 2 = (G,B)
    std::vector<float> pMed;   // tileH * tileW * 3
    std::vector<float> pSd;    // tileH * tileW * 3
    std::vector<uint8_t> pOk;  // tileH * tileW (bitmask: 1=(R,G), 2=(R,B), 4=(G,B))
};

inline float smoothstep(float e0, float e1, float x) {
    if (x <= e0) return 0.f;
    if (x >= e1) return 1.f;
    float t = (x - e0) / (e1 - e0);
    return t * t * (3.f - 2.f * t);
}

// Compute LibRaw's exact linear raw_norm -> Rec.2020 matrix from cam_xyz / cmatrix + WB.
// Matches LibRaw::cam_xyz_coeff + LibRaw::scale_colors (highlight=Blend) + LibRaw::convert_to_rgb.
inline bool computeRec2020Matrix(const float cmatrix[3][3],
                                 const float camXyz[3][3],
                                 const float wb[3],
                                 float out[3][3]) {
    static constexpr double kXyzRgb[3][3] = {
        {0.412453, 0.357580, 0.180423},
        {0.212671, 0.715160, 0.072169},
        {0.019334, 0.119193, 0.950227},
    };
    static constexpr double kRec2020Rgb[3][3] = {
        {0.627452, 0.329249, 0.043299},
        {0.069109, 0.919531, 0.011360},
        {0.016398, 0.088030, 0.895572},
    };
    double wmax = std::max({double(wb[0]), double(wb[1]), double(wb[2])});
    if (!(wmax > 1e-6) || !(wb[0] > 0.f && wb[1] > 0.f && wb[2] > 0.f)) return false;

    double rgbCam[3][3]{};
    bool hasCm = false;
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j)
            if (std::fabs(cmatrix[i][j]) > 1e-8f) hasCm = true;

    if (hasCm) {
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                rgbCam[i][j] = double(cmatrix[i][j]);
    } else {
        double camRgb[3][3]{};
        for (int i = 0; i < 3; ++i) {
            double rowSum = 0.0;
            for (int j = 0; j < 3; ++j) {
                double s = 0.0;
                for (int k = 0; k < 3; ++k) s += double(camXyz[i][k]) * kXyzRgb[k][j];
                camRgb[i][j] = s;
                rowSum += s;
            }
            if (!(rowSum > 1e-6)) return false;
            for (int j = 0; j < 3; ++j) camRgb[i][j] /= rowSum;
        }
        double det = camRgb[0][0] * (camRgb[1][1] * camRgb[2][2] - camRgb[1][2] * camRgb[2][1])
                   - camRgb[0][1] * (camRgb[1][0] * camRgb[2][2] - camRgb[1][2] * camRgb[2][0])
                   + camRgb[0][2] * (camRgb[1][0] * camRgb[2][1] - camRgb[1][1] * camRgb[2][0]);
        if (!(std::fabs(det) > 1e-10)) return false;
        double invDet = 1.0 / det;
        rgbCam[0][0] = (camRgb[1][1] * camRgb[2][2] - camRgb[1][2] * camRgb[2][1]) * invDet;
        rgbCam[0][1] = (camRgb[0][2] * camRgb[2][1] - camRgb[0][1] * camRgb[2][2]) * invDet;
        rgbCam[0][2] = (camRgb[0][1] * camRgb[1][2] - camRgb[0][2] * camRgb[1][1]) * invDet;
        rgbCam[1][0] = (camRgb[1][2] * camRgb[2][0] - camRgb[1][0] * camRgb[2][2]) * invDet;
        rgbCam[1][1] = (camRgb[0][0] * camRgb[2][2] - camRgb[0][2] * camRgb[2][0]) * invDet;
        rgbCam[1][2] = (camRgb[0][2] * camRgb[1][0] - camRgb[0][0] * camRgb[1][2]) * invDet;
        rgbCam[2][0] = (camRgb[1][0] * camRgb[2][1] - camRgb[1][1] * camRgb[2][0]) * invDet;
        rgbCam[2][1] = (camRgb[0][1] * camRgb[2][0] - camRgb[0][0] * camRgb[2][1]) * invDet;
        rgbCam[2][2] = (camRgb[0][0] * camRgb[1][1] - camRgb[0][1] * camRgb[1][0]) * invDet;
    }

    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            double s = 0.0;
            for (int k = 0; k < 3; ++k) s += kRec2020Rgb[i][k] * rgbCam[k][j];
            double val = s * (double(wb[j]) / wmax);
            if (!std::isfinite(val)) return false;
            out[i][j] = float(val);
        }
    }
    return true;
}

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

struct NeighborSample {
    float dist2;
    float lr;
    float br;
};

struct WeightedVal {
    float z;
    float w;
};

// Solve K-nearest good rim tiles for one query tile (qy, qx) via exact expanding
// Chebyshev rings (returns exact Euclidean K-nearest within maxRadius, zero KD-tree).
inline bool solvePairAtTile(int qy, int qx, int tileW, int tileH,
                            const uint8_t *goodMask, const float *lrGrid, const float *brGrid,
                            float &outMed, float &outSd) {
    static constexpr int kMaxK = 48;
    static constexpr int kMaxR = 48;
    static constexpr float kMaxR2 = float(kMaxR * kMaxR);

    NeighborSample best[kMaxK];
    int count = 0;
    float worstD2 = kMaxR2 + 1.f;
    int worstIdx = 0;

    auto consider = [&](int ny, int nx) {
        size_t idx = size_t(ny) * tileW + nx;
        if (!goodMask[idx]) return;
        float dy = float(ny - qy);
        float dx = float(nx - qx);
        float d2 = dy * dy + dx * dx;
        if (d2 > kMaxR2) return;
        if (count < kMaxK) {
            best[count] = {d2, lrGrid[idx], brGrid[idx]};
            if (count == 0 || d2 > worstD2) {
                worstD2 = d2;
                worstIdx = count;
            }
            ++count;
            if (count == kMaxK) {
                worstD2 = best[0].dist2;
                worstIdx = 0;
                for (int i = 1; i < kMaxK; ++i) {
                    if (best[i].dist2 > worstD2) {
                        worstD2 = best[i].dist2;
                        worstIdx = i;
                    }
                }
            }
        } else if (d2 < worstD2) {
            best[worstIdx] = {d2, lrGrid[idx], brGrid[idx]};
            worstD2 = best[0].dist2;
            worstIdx = 0;
            for (int i = 1; i < kMaxK; ++i) {
                if (best[i].dist2 > worstD2) {
                    worstD2 = best[i].dist2;
                    worstIdx = i;
                }
            }
        }
    };

    // Ring r = 0
    consider(qy, qx);
    for (int r = 1; r <= kMaxR; ++r) {
        if (count == kMaxK && float(r * r) > worstD2) break;
        int y0 = qy - r, y1 = qy + r;
        int x0 = std::max(0, qx - r), x1 = std::min(tileW - 1, qx + r);
        if (y0 >= 0) {
            for (int x = x0; x <= x1; ++x) consider(y0, x);
        }
        if (y1 < tileH) {
            for (int x = x0; x <= x1; ++x) consider(y1, x);
        }
        int ys = std::max(0, y0 + 1), ye = std::min(tileH - 1, y1 - 1);
        int xl = qx - r, xr = qx + r;
        if (xl >= 0) {
            for (int y = ys; y <= ye; ++y) consider(y, xl);
        }
        if (xr < tileW) {
            for (int y = ys; y <= ye; ++y) consider(y, xr);
        }
    }

    if (count == 0) return false;

    WeightedVal vals[kMaxK];
    float totalW = 0.f;
    for (int i = 0; i < count; ++i) {
        float dist = std::sqrt(best[i].dist2);
        float w = best[i].br / std::pow(dist + 1.f, 1.25f);
        vals[i] = {best[i].lr, w};
        totalW += w;
    }
    if (!(totalW > 1e-12f)) return false;

    std::sort(vals, vals + count, [](const WeightedVal &a, const WeightedVal &b) {
        return a.z < b.z;
    });

    float halfW = 0.5f * totalW;
    float acc = 0.f;
    float med = vals[count - 1].z;
    for (int i = 0; i < count; ++i) {
        acc += vals[i].w;
        if (acc >= halfW) {
            med = vals[i].z;
            break;
        }
    }

    float meanZ = 0.f;
    for (int i = 0; i < count; ++i) meanZ += vals[i].z * vals[i].w;
    meanZ /= totalW;

    float varZ = 0.f;
    for (int i = 0; i < count; ++i) {
        float d = vals[i].z - meanZ;
        varZ += d * d * vals[i].w;
    }
    varZ /= totalW;

    outMed = med;
    outSd = std::sqrt(std::max(varZ, 0.f));
    return true;
}

// Build the compact full-frame color-line rim map directly from the unpacked raw mosaic.
inline Map buildMap(const uint16_t *rawImage, const RawSpec &spec) {
    Map out;
    out.spec = spec;
    if (!rawImage || spec.rawW < 6 || spec.rawH < 6 || spec.rawStride < spec.rawW ||
        spec.patW < 2 || spec.patW > 6 || spec.patH < 2 || spec.patH > 6) {
        return out;
    }

    for (int c = 0; c < 4; ++c) {
        float span = spec.white[c] - spec.black[c];
        if (!(span > 1.f)) return out;
        out.invSpan[c] = 1.f / span;
        float sVal = (spec.sat[c] > spec.black[c] && spec.sat[c] < spec.white[c]) ? spec.sat[c] : spec.white[c];
        out.satNorm[c] = (sVal - spec.black[c]) * out.invSpan[c];
    }
    const float *invSpan = out.invSpan;
    const float *satNorm = out.satNorm;

    int maxDim = std::max(spec.rawW, spec.rawH);
    // Keep coarse grid around ~400..640 on the long edge (exact match to 8x8 tiles on 24MP)
    int B = std::max(4, 2 * ((maxDim + 1279) / 1280));
    int tileW = (spec.rawW + B - 1) / B;
    int tileH = (spec.rawH + B - 1) / B;
    out.block = B;
    out.tileW = tileW;
    out.tileH = tileH;

    size_t nTiles = size_t(tileW) * tileH;
    std::vector<float> meanV(nTiles * 3, 0.f);
    std::vector<uint8_t> anySat(nTiles, 0);

    // Streaming pass over the raw mosaic to build coarse tile means and any-sat masks.
    parallelFor(tileH, 16, [&](int ty0, int ty1) {
        for (int ty = ty0; ty < ty1; ++ty) {
            int sy0 = ty * B;
            int sy1 = std::min(spec.rawH, sy0 + B);
            for (int tx = 0; tx < tileW; ++tx) {
                int sx0 = tx * B;
                int sx1 = std::min(spec.rawW, sx0 + B);
                float sum[3] = {0.f, 0.f, 0.f};
                int cnt[3] = {0, 0, 0};
                uint8_t satMask = 0;
                for (int sy = sy0; sy < sy1; ++sy) {
                    int pr = (sy % spec.patH) * spec.patW;
                    const uint16_t *row = rawImage + size_t(sy) * spec.rawStride;
                    for (int sx = sx0; sx < sx1; ++sx) {
                        uint8_t ch4 = spec.pattern[pr + (sx % spec.patW)] & 3u;
                        uint8_t ch3 = (ch4 == 3u) ? 1u : ch4;
                        float v = (float(row[sx]) - spec.black[ch4]) * invSpan[ch4];
                        if (v >= 0.99f * satNorm[ch4]) satMask |= uint8_t(1u << ch3);
                        sum[ch3] += std::max(v, 0.f);
                        cnt[ch3] += 1;
                    }
                }
                size_t ti = size_t(ty) * tileW + tx;
                for (int c = 0; c < 3; ++c) {
                    meanV[ti * 3 + c] = cnt[c] ? (sum[c] / float(cnt[c])) : 0.f;
                }
                anySat[ti] = satMask;
            }
        }
    });

    // Collect clipped tiles (plus 1-tile collar so soft-ramp boundary pixels have ratios)
    std::vector<int> queryTiles;
    for (int ty = 0; ty < tileH; ++ty) {
        for (int tx = 0; tx < tileW; ++tx) {
            bool nearClip = false;
            for (int dy = -1; dy <= 1 && !nearClip; ++dy) {
                int ny = ty + dy;
                if (ny < 0 || ny >= tileH) continue;
                for (int dx = -1; dx <= 1; ++dx) {
                    int nx = tx + dx;
                    if (nx < 0 || nx >= tileW) continue;
                    if (anySat[size_t(ny) * tileW + nx]) {
                        nearClip = true;
                        break;
                    }
                }
            }
            if (nearClip) queryTiles.push_back(ty * tileW + tx);
        }
    }

    if (queryTiles.empty()) {
        out.hasClipped = false;
        return out;
    }

    out.hasClipped = true;
    out.pMed.assign(nTiles * 3, 0.f);
    out.pSd.assign(nTiles * 3, 2.f);
    out.pOk.assign(nTiles, 0);

    static constexpr int kPairs[3][2] = {{0, 1}, {0, 2}, {1, 2}};
    std::vector<uint8_t> goodMask(nTiles);
    std::vector<float> lrGrid(nTiles);
    std::vector<float> brGrid(nTiles);

    for (int p = 0; p < 3; ++p) {
        int u = kPairs[p][0], v = kPairs[p][1];
        uint8_t uvMask = uint8_t((1u << u) | (1u << v));
        int goodCount = 0;
        for (size_t ti = 0; ti < nTiles; ++ti) {
            if (anySat[ti] & uvMask) {
                goodMask[ti] = 0;
                continue;
            }
            float au = meanV[ti * 3 + u];
            float av = meanV[ti * 3 + v];
            float mx = std::max(au, av);
            float mn = std::min(au, av);
            if (mx > 0.12f && mx < 0.93f && mn > 0.00045f) {
                goodMask[ti] = 1;
                lrGrid[ti] = std::log2(std::max(au, 4e-4f)) - std::log2(std::max(av, 4e-4f));
                brGrid[ti] = mx * std::sqrt(mx);
                ++goodCount;
            } else {
                goodMask[ti] = 0;
            }
        }
        if (goodCount < 16) {
            goodCount = 0;
            for (size_t ti = 0; ti < nTiles; ++ti) {
                if (anySat[ti] & uvMask) {
                    goodMask[ti] = 0;
                    continue;
                }
                float au = meanV[ti * 3 + u];
                float av = meanV[ti * 3 + v];
                float mx = std::max(au, av);
                float mn = std::min(au, av);
                if (mx > 0.03f && mx < 0.95f && mn > 0.00045f) {
                    goodMask[ti] = 1;
                    lrGrid[ti] = std::log2(std::max(au, 4e-4f)) - std::log2(std::max(av, 4e-4f));
                    brGrid[ti] = mx * std::sqrt(mx);
                    ++goodCount;
                } else {
                    goodMask[ti] = 0;
                }
            }
        }
        if (goodCount == 0) continue;

        int nQ = int(queryTiles.size());
        parallelFor(nQ, 64, [&](int q0, int q1) {
            for (int qi = q0; qi < q1; ++qi) {
                int ti = queryTiles[qi];
                int ty = ti / tileW;
                int tx = ti % tileW;
                float med = 0.f, sd = 2.f;
                if (solvePairAtTile(ty, tx, tileW, tileH, goodMask.data(), lrGrid.data(), brGrid.data(), med, sd)) {
                    out.pMed[size_t(ti) * 3 + p] = med;
                    out.pSd[size_t(ti) * 3 + p] = sd;
                    out.pOk[ti] |= uint8_t(1u << p);
                }
            }
        });
    }

    return out;
}

// Recover clipped highlight radiance in-place for ONE sensor pixel (sx, sy) whose
// LibRaw-decoded Rec.2020 float32 pixel (in [0, 1] before exposure gain/curve) is rgb[0..2].
// Unclipped pixels return immediately with 0.000000 change.
inline void applyPixel(const Map &map, const uint16_t *rawImage, int sx, int sy, float rgb[3]) {
    if (!map.hasClipped) return;
    const auto &sp = map.spec;
    int ty = std::min(sy / map.block, map.tileH - 1);
    int tx = std::min(sx / map.block, map.tileW - 1);
    size_t ti = size_t(ty) * map.tileW + tx;
    uint8_t okMask = map.pOk[ti];
    if (!okMask) return;

    // Sample centered 3x3 raw mosaic cell around (sx, sy) -> exact for Bayer 2x2 and X-Trans 6x6
    float sumV[3] = {0.f, 0.f, 0.f};
    float wtV[3] = {0.f, 0.f, 0.f};
    float satNorm3[3] = {1.f, 1.f, 1.f};
    int satCnt3[3] = {0, 0, 0};

    for (int dy = -1; dy <= 1; ++dy) {
        int ny = std::clamp(sy + dy, 0, sp.rawH - 1);
        int pr = (ny % sp.patH) * sp.patW;
        const uint16_t *row = rawImage + size_t(ny) * sp.rawStride;
        for (int dx = -1; dx <= 1; ++dx) {
            int nx = std::clamp(sx + dx, 0, sp.rawW - 1);
            uint8_t ch4 = sp.pattern[pr + (nx % sp.patW)] & 3u;
            uint8_t ch3 = (ch4 == 3u) ? 1u : ch4;
            float sNorm = map.satNorm[ch4];
            float v = std::max((float(row[nx]) - sp.black[ch4]) * map.invSpan[ch4], 0.f);
            float w = (dy == 0 && dx == 0) ? 4.f : ((dy == 0 || dx == 0) ? 2.f : 1.f);
            sumV[ch3] += w * v;
            wtV[ch3] += w;
            satNorm3[ch3] = (satCnt3[ch3] == 0) ? sNorm : std::min(satNorm3[ch3], sNorm);
            satCnt3[ch3] += 1;
        }
    }

    float vMean[3];
    float soft[3];
    for (int c = 0; c < 3; ++c) {
        vMean[c] = (wtV[c] > 0.f) ? (sumV[c] / wtV[c]) : 0.f;
        float ratio = (satNorm3[c] > 1e-6f) ? (vMean[c] / satNorm3[c]) : 0.f;
        soft[c] = smoothstep(0.95f, 0.99f, ratio);
    }
    if (soft[0] <= 0.f && soft[1] <= 0.f && soft[2] <= 0.f) return;

    // Smoothly bilinear-interpolate pairwise (pMed, pSd) across valid coarse tile centers
    // so large clipped emitters never show block boundaries.
    float fy = (float(sy) + 0.5f) / float(map.block) - 0.5f;
    float fx = (float(sx) + 0.5f) / float(map.block) - 0.5f;
    int y0 = std::clamp(int(std::floor(fy)), 0, map.tileH - 1);
    int x0 = std::clamp(int(std::floor(fx)), 0, map.tileW - 1);
    int y1 = std::min(y0 + 1, map.tileH - 1);
    int x1 = std::min(x0 + 1, map.tileW - 1);
    float wy = std::clamp(fy - float(y0), 0.f, 1.f);
    float wx = std::clamp(fx - float(x0), 0.f, 1.f);
    size_t idx4[4] = {
        size_t(y0) * map.tileW + x0,
        size_t(y0) * map.tileW + x1,
        size_t(y1) * map.tileW + x0,
        size_t(y1) * map.tileW + x1,
    };
    float w4[4] = {(1.f - wy) * (1.f - wx), (1.f - wy) * wx, wy * (1.f - wx), wy * wx};

    float P[3][3]{};
    float SD[3][3]{{2.f, 2.f, 2.f}, {2.f, 2.f, 2.f}, {2.f, 2.f, 2.f}};
    bool OK[3][3]{};
    static constexpr int kPairs[3][2] = {{0, 1}, {0, 2}, {1, 2}};
    for (int p = 0; p < 3; ++p) {
        uint8_t bit = uint8_t(1u << p);
        float wSum = 0.f, mSum = 0.f, sSum = 0.f;
        for (int q = 0; q < 4; ++q) {
            if (map.pOk[idx4[q]] & bit) {
                wSum += w4[q];
                mSum += w4[q] * map.pMed[idx4[q] * 3 + p];
                sSum += w4[q] * map.pSd[idx4[q] * 3 + p];
            }
        }
        if (!(wSum > 1e-6f)) continue;
        int u = kPairs[p][0], v = kPairs[p][1];
        float m = mSum / wSum;
        float s = sSum / wSum;
        P[u][v] = m;
        P[v][u] = -m;
        SD[u][v] = s;
        SD[v][u] = s;
        OK[u][v] = true;
        OK[v][u] = true;
    }
    float center[3] = {
        (P[0][0] + P[0][1] + P[0][2]) * (1.f / 3.f),
        (P[1][0] + P[1][1] + P[1][2]) * (1.f / 3.f),
        (P[2][0] + P[2][1] + P[2][2]) * (1.f / 3.f),
    };

    // Continuous anchor and post-matrix confidence blend (v2):
    //   1. Replace the discontinuous binary mate switch at soft[c] == 1.0 with
    //      a smooth blend of unclipped channels weighted by (1 - soft[j]) * curV[j]
    //      and the 3-channel saturated weakest-channel lower bound weighted by
    //      fullW = min(soft[0], soft[1], soft[2]).
    //   2. Keep rim confidence (gamma) and pixel-to-rim consistency strictly
    //      post-matrix on blendW — never inside exp2(...) before the camera color
    //      matrix — so green-dominant sensors (e.g. Hasselblad X2D 100C) never
    //      under-recover Green relative to R/B and inject pink/magenta banding.
    float curV[3];
    float curLog[3];
    float uW[3];
    for (int c = 0; c < 3; ++c) {
        curV[c] = std::min(vMean[c], satNorm3[c]);
        curLog[c] = std::log2(std::max(curV[c], 1e-4f));
        uW[c] = (curV[c] > 0.0005f) ? ((1.f - soft[c]) * curV[c]) : 0.f;
    }

    int nOk = int(OK[0][1]) + int(OK[0][2]) + int(OK[1][2]);
    float fullW = std::min({soft[0], soft[1], soft[2]});
    int weakest = 0;
    if (center[1] < center[weakest]) weakest = 1;
    if (center[2] < center[weakest]) weakest = 2;
    bool allowFull = (fullW > 0.f && nOk >= 2 && curV[weakest] > 0.0005f);

    float hatV[3] = {vMean[0], vMean[1], vMean[2]};
    float maxDelta = 0.f;
    float softBlend = 0.f;
    float minGamma = 1.f;
    float maxViol = 0.f;
    bool anyRecovered = false;
    static constexpr float kGammaScale2 = 0.65f * 0.65f;
    static constexpr float kMaxStops = 6.0f;

    auto pairStats = [&](int c, int j, float &kMix, float &varC) {
        int other = 3 - c - j;
        bool okTri = OK[c][other] && OK[other][j];
        float kDir = P[c][j];
        float sdCj = SD[c][j];
        float cl = okTri ? std::fabs((P[c][other] + P[other][j]) - kDir) : 0.35f;
        float kLeast = okTri ? (center[c] - center[j]) : kDir;
        kMix = 0.45f * kDir + 0.55f * kLeast;
        varC = sdCj * sdCj + cl * cl;
    };

    for (int c = 0; c < 3; ++c) {
        if (soft[c] <= 0.f) continue;

        float predNum = 0.f;
        float predDen = 0.f;
        float varNum = 0.f;

        for (int j = 0; j < 3; ++j) {
            if (j == c || uW[j] <= 0.f || !OK[c][j]) continue;
            float kMix = 0.f, varC = 0.f;
            pairStats(c, j, kMix, varC);
            float pred = curLog[j] + kMix;
            predNum += uW[j] * pred;
            varNum += uW[j] * varC;
            predDen += uW[j];
        }

        if (allowFull && weakest != c && OK[c][weakest]) {
            float kMix = 0.f, varC = 0.f;
            pairStats(c, weakest, kMix, varC);
            float wF = fullW * curV[weakest];
            float pred = curLog[weakest] + kMix;
            predNum += wF * pred;
            varNum += wF * varC;
            predDen += wF;
        }

        if (!(predDen > 1e-6f)) continue;

        float predLog = predNum / predDen;
        float varC = varNum / predDen;
        float ratio = varC / kGammaScale2;
        float gamma = 1.f / (1.f + ratio * ratio);

        // Clipping can only reduce a measured channel below the rim color line.
        // If curLog[c] exceeds predLog, the pixel's hue contradicts the rim
        // (e.g. a warm highlight beside a neutral rim); damp post-matrix blendW.
        float diff = predLog - curLog[c];
        if (diff < 0.f) {
            if (-diff > maxViol) maxViol = -diff;
            continue;
        }

        float rawDelta = std::clamp(diff, 0.f, kMaxStops);
        if (rawDelta > 1e-4f) {
            hatV[c] = curV[c] * std::exp2(rawDelta);
            anyRecovered = true;
            if (rawDelta > maxDelta) maxDelta = rawDelta;
            if (gamma < minGamma) minGamma = gamma;
            float w = soft[c] * smoothstep(0.f, 0.25f, rawDelta);
            if (w > softBlend) softBlend = w;
        }
    }

    if (!anyRecovered || maxDelta <= 1e-4f) return;

    // Also check pairwise consistency between unclipped channels against the rim.
    for (int u = 0; u < 3; ++u) {
        if (soft[u] > 0.f || curV[u] <= 0.0005f) continue;
        for (int v = u + 1; v < 3; ++v) {
            if (soft[v] > 0.f || curV[v] <= 0.0005f || !OK[u][v]) continue;
            float kMix = 0.f, varC = 0.f;
            pairStats(u, v, kMix, varC);
            float err = std::fabs((curLog[u] - curLog[v]) - kMix);
            if (err > maxViol) maxViol = err;
        }
    }

    float violRatio = maxViol / 0.25f;
    float consistency = 1.f / (1.f + violRatio * violRatio * violRatio * violRatio);
    float blendW = softBlend * minGamma * consistency;
    if (blendW <= 1e-4f) return;

    // Exact linear Rec.2020 radiance of recovered raw vector:
    // Because hatV uses full color-line recovery and gamma/consistency act strictly
    // post-matrix on blendW, neutral highlights stay neutral at every blend weight.
    float recRgb[3];
    for (int i = 0; i < 3; ++i) {
        float val = sp.matrix[i][0] * hatV[0] + sp.matrix[i][1] * hatV[1] + sp.matrix[i][2] * hatV[2];
        recRgb[i] = std::max(val, 0.f);
    }
    for (int i = 0; i < 3; ++i) {
        float blended = (1.f - blendW) * rgb[i] + blendW * recRgb[i];
        rgb[i] = std::max(blended, 0.f);
    }
}

// Apply recovery in-place to a display-oriented float32 Rec.2020 buffer (dispH x dispW x 3).
// flip follows LibRaw sizes.flip (0..7), matching Input.cpp RawView.
inline void applyDisplayBuffer(const Map &map, const uint16_t *rawImage, int flip,
                               float *rgb, int dispW, int dispH) {
    if (!map.hasClipped || !rawImage || !rgb) return;
    const int rawW = map.spec.rawW;
    const int rawH = map.spec.rawH;
    parallelFor(dispH, 16, [&](int dy0, int dy1) {
        for (int dy = dy0; dy < dy1; ++dy) {
            float *row = rgb + size_t(dy) * dispW * 3;
            for (int dx = 0; dx < dispW; ++dx) {
                int sx = dx, sy = dy;
                if (flip & 4) std::swap(sx, sy);
                if (flip & 2) sy = rawH - 1 - sy;
                if (flip & 1) sx = rawW - 1 - sx;
                if (sx >= 0 && sx < rawW && sy >= 0 && sy < rawH) {
                    applyPixel(map, rawImage, sx, sy, row + size_t(dx) * 3);
                }
            }
        }
    });
}

}  // namespace partial
}  // namespace fc
