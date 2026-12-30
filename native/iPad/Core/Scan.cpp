#include "Material.hpp"
#include "OpticalLabCore.hpp"
#include "Scene.hpp"
#include "../../../filmcomputer/ScanKernel.hpp"

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace {
struct Pixel { float r, g, b; };
} // namespace

extern "C" {
void fc_expose(int n, const Pixel *in, Pixel *out, int grid, const pad::Texel *table);
void fc_develop(int n, Pixel *field, const float *shifts, float strength, const float *film);
void fc_develop_asym(int n, float *field, const float *shifts, const float *k9, const float *film);
void fc_mix(float *field, float *plane, float *temp, int h, int w, int c,
            int radius, const float *kernel, float amount, int inhibition);
void fc_grain(float *field, int h, int w, const uint64_t *keys, int radius, const float *weights,
              float gain, float corr, const float *inv_max);
void fc_grain_twopop(float *field, int h, int w,
                     int originX, int originY, int fullW,
                     const uint64_t *keysFine, const uint64_t *keysCoarse,
                     int rFine, const float *tapsFine,
                     int rCoarse, const float *tapsCoarse,
                     float amountRms,
                     const float *calGain3, const float *pLo3, const float *pHi3,
                     float rhoFine, float rhoCoarse,
                     float pixRmsCoarse, float skewMax,
                     const float *invMax3);
}

namespace pad {
const Texel *printerLUT(Material &, Knobs);
double gaussian(double, vector<float> &);
array<uint64_t, 2> philox(uint32_t);
double grainKernel(vector<float> &, double, double, double);

namespace {

static_assert(sizeof(fcscan::ScanParams) == 28 * sizeof(float), "ScanParams layout mismatch");
static_assert(sizeof(pad::Texel) == sizeof(fcscan::Quad), "Texel/Quad layout mismatch");

template <class Fn>
void scanParallel(size_t count, size_t chunk, Fn fn) {
#ifdef __APPLE__
    if (count > chunk) {
        size_t groups = (count + chunk - 1) / chunk;
        struct Ctx { size_t count, chunk; Fn *fn; } ctx{count, chunk, &fn};
        dispatch_apply_f(groups, DISPATCH_APPLY_AUTO, &ctx, [](void *raw, size_t g) {
            auto *c = static_cast<Ctx *>(raw);
            size_t lo = g * c->chunk;
            size_t hi = std::min(lo + c->chunk, c->count);
            (*c->fn)(lo, hi);
        });
        return;
    }
#endif
    fn(0, count);
}

fcscan::ScanParams unpackScan(const float *params28) {
    fcscan::ScanParams p{};
    std::memcpy(&p, params28, sizeof(p));
    return p;
}

void gamutP3Pixel(float &r, float &g, float &b, int outputSpace, float maxVal) {
    float y = 0.22897456f * r + 0.69173852f * g + 0.07928691f * b;
    if (outputSpace >= 2) {
        y = std::clamp(y, 0.0f, maxVal);
        float low = std::min(r, std::min(g, b));
        if (low < 0.0f) {
            float sc = y / std::max(y - low, 1e-12f);
            r = y + (r - y) * sc;
            g = y + (g - y) * sc;
            b = y + (b - y) * sc;
        }
        r = std::clamp(r, 0.0f, maxVal);
        g = std::clamp(g, 0.0f, maxVal);
        b = std::clamp(b, 0.0f, maxVal);
    } else {
        y = std::clamp(y, 0.0f, 1.0f);
        float mx = std::max(r, std::max(g, b));
        float mn = std::min(r, std::min(g, b));
        float edge = std::max((mx - y) / std::max(1.0f - y, 1e-12f), (y - mn) / std::max(y, 1e-12f));
        if (edge > 0.85f) {
            float ov = edge - 0.85f;
            float sc = (0.85f + 0.15f * ov / (0.15f + ov)) / edge;
            r = y + (r - y) * sc;
            g = y + (g - y) * sc;
            b = y + (b - y) * sc;
        }
        r = std::clamp(r, 0.0f, 1.0f);
        g = std::clamp(g, 0.0f, 1.0f);
        b = std::clamp(b, 0.0f, 1.0f);
    }
}

void applyScanBuffer(float *rgb, int w, int h, const fcscan::ScanParams &p, bool applyGamut,
                     int outputSpace = 0, float edrHeadroom = 1.0f) {
    const size_t n = size_t(w) * size_t(h);
    const bool detail = fcscan::has_detail(p);
    const bool srgbGamut = applyGamut && outputSpace == 0;
    const bool pixelGamut = srgbGamut && !detail;
    scanParallel(n, 4096, [=](size_t lo, size_t hi) {
        for (size_t i = lo; i < hi; ++i) {
            float *px = rgb + 3 * i;
            fcscan::apply_pixel(px[0], px[1], px[2], p, pixelGamut);
            if (applyGamut && !detail && outputSpace >= 1) {
                gamutP3Pixel(px[0], px[1], px[2], outputSpace, edrHeadroom);
            }
        }
    });
    if (detail) {
        fcscan::apply_detail_buffer(rgb, w, h, p);
        if (applyGamut) {
            scanParallel(n, 4096, [=](size_t lo, size_t hi) {
                for (size_t i = lo; i < hi; ++i) {
                    float *px = rgb + 3 * i;
                    if (outputSpace >= 1) {
                        gamutP3Pixel(px[0], px[1], px[2], outputSpace, edrHeadroom);
                    } else {
                        fcscan::gamut_rgb(px[0], px[1], px[2]);
                    }
                }
            });
        }
    }
}

int opticalKernelRadius(double sigma) {
    if (sigma <= 0.001) return 0;
    if (sigma < 0.65) return 1;
    if (sigma <= 6.0) return int(4.0 * sigma + 0.5);
    double v = 3.0 * sigma * sigma + 1.0;
    int low = int((std::sqrt(v) - 1.0) / 2.0) * 2 + 1;
    int count = int(std::lrint(4.0 * (v - low * low) / (4.0 * low + 4.0)));
    return 4 * (low / 2) + count;
}

int computeOpticalMargin(const Material &m, int fullW, int fullH, const double *controls) {
    if (fullW <= 0 || fullH <= 0 || !controls || m.neutral) return 0;
    const double halation = controls[5];
    const double diffusion = controls[6];
    const double gate = controls[7];
    if (halation == 0.0 && diffusion == 0.0 && m.lensGlass == 0) return 0;
    const double pitch = gate * 1000.0 / double(std::max(fullW, fullH));
    const Optics &o = m.optic;
    int rScatter = 0, rTail = 0, rLocal = 0;
    if (diffusion != 0.0) {
        if (m.acutanceMode == 1) {
            rLocal = std::max(1, opticalKernelRadius(kAcutanceOuterUm / pitch)) +
                     opticalKernelRadius(kAcutanceInnerUm / pitch);
        } else {
            const double breadth = std::sqrt(diffusion) / pitch;
            const double maxScatter = std::max({o.scatter[0], o.scatter[1], o.scatter[2]});
            const double maxTail = std::max({o.tail[0], o.tail[1], o.tail[2]});
            rScatter = opticalKernelRadius(maxScatter * breadth);
            rTail = opticalKernelRadius(maxTail * breadth);
            const bool hasInhib = (o.inhibition[0] != 0.0 || o.inhibition[1] != 0.0 || o.inhibition[2] != 0.0);
            if (hasInhib) rLocal = std::max(1, opticalKernelRadius(o.local / pitch));
        }
    }
    int exposePad = rScatter + rTail;
    if (m.lensGlass > 0) {
        exposePad += opticalKernelRadius(kGlassSbSigmaFrac * double(fullW));
    }
    if (halation > 0.0) {
        if (m.hasSpectralHalation) {
            int rHal = opticalKernelRadius(m.plateSigma / pitch);
            for (double s : m.tirSigmas) {
                rHal = std::max(rHal, opticalKernelRadius(s / pitch));
            }
            exposePad = std::max(exposePad, rHal);
        } else {
            const double backS = o.back / pitch;
            exposePad += opticalKernelRadius(backS) + opticalKernelRadius(backS * 2.6);
        }
    }
    int optPad = exposePad + rLocal;
    if (m.useTwoPopGrain && controls[4] != 0.0 && controls[8] > 0.0) {
        double tc = pitch / (2.0 * m.tpSigmaCoarse);
        double rmsC = std::sqrt(std::acos(-1.0)) / tc * std::erf(tc) + std::expm1(-tc * tc) / (tc * tc);
        vector<float> tapsC;
        grainKernel(tapsC, tc, rmsC, 1.0);
        optPad = std::max(optPad, int(tapsC.size()) - 1);
    }
    return optPad;
}

void applyGrainTile(float *field, int tileW, int tileH,
                    int originX, int originY, int fullW, int fullH,
                    const uint64_t *keys, int radius, const float *weights,
                    float gain, float corr, const float *invMax) {
    if (originX == 0 && originY == 0 && tileW == fullW && tileH == fullH) {
        fc_grain(field, tileH, tileW, keys, radius, weights, gain, corr, invMax);
        return;
    }
    using u64 = uint64_t;
    using u128 = __uint128_t;
    auto sampleNoise = [](u64 pos, u64 k0, u64 k1) -> fcscan::Quad {
        u64 a = pos + 1, b = 0, c = 0, d = 0;
        for (int i = 0; i < 10; ++i) {
            u128 ac = u128(a) * 0xD2E7470EE14C6C93ULL;
            u128 cc = u128(c) * 0xCA5A826395121157ULL;
            a = u64(cc >> 64) ^ b ^ k0;
            c = u64(ac >> 64) ^ d ^ k1;
            b = u64(cc);
            d = u64(ac);
            k0 += 0x9E3779B97F4A7C15ULL;
            k1 += 0xBB67AE8584CAA73BULL;
        }
        auto val = [](u64 x) { return (float(x >> 40) + 0.5f) * (1.0f / 16777216.0f); };
        constexpr float tau = 6.2831853071795864769f;
        float ra = std::sqrt(-2.0f * std::log(val(a))), pb = tau * val(b);
        float rc = std::sqrt(-2.0f * std::log(val(c))), pd = tau * val(d);
        return {ra * std::cos(pb), ra * std::sin(pb), rc * std::cos(pd), rc * std::sin(pd)};
    };

    const float share = std::sqrt(corr);
    const float residual = std::sqrt(1.0f - corr);
    const int extW = tileW + 2 * radius;
    std::vector<int> mapX(static_cast<size_t>(extW));
    for (int kx = 0; kx < extW; ++kx) {
        mapX[size_t(kx)] = fcscan::reflect_index(originX - radius + kx, fullW);
    }

    const int step = std::max(24, 65536 / std::max(1, extW));
    const size_t slabs = size_t((tileH + step - 1) / step);
    const u64 k0 = keys[0], k1 = keys[1];
    const u64 fw = u64(fullW);

    scanParallel(slabs, 1, [&](size_t begin, size_t end) {
        std::vector<fcscan::Quad> raw, row(static_cast<size_t>(extW)), filtered(static_cast<size_t>(tileW));
        for (size_t slab = begin; slab < end; ++slab) {
            const int ty0 = int(slab) * step;
            const int ty1 = std::min(tileH, ty0 + step);
            const int extH = (ty1 - ty0) + 2 * radius;
            raw.resize(size_t(extH) * size_t(extW));
            for (int ry = 0; ry < extH; ++ry) {
                const int gy = fcscan::reflect_index(originY + ty0 - radius + ry, fullH);
                const u64 rowBase = u64(gy) * fw;
                fcscan::Quad *dst = raw.data() + size_t(ry) * size_t(extW);
                for (int kx = 0; kx < extW; ++kx) {
                    dst[kx] = sampleNoise(rowBase + u64(mapX[size_t(kx)]), k0, k1);
                }
            }
            const float w0 = weights[0];
            for (int ty = ty0; ty < ty1; ++ty) {
                const int cy = (ty - ty0) + radius;
                const fcscan::Quad *centerRow = raw.data() + size_t(cy) * size_t(extW);
                for (int kx = 0; kx < extW; ++kx) {
                    fcscan::Quad acc{};
                    for (int c = 0; c < 4; ++c) acc[c] = centerRow[kx][c] * w0;
                    for (int j = 1; j <= radius; ++j) {
                        const fcscan::Quad *a = raw.data() + size_t(cy - j) * size_t(extW);
                        const fcscan::Quad *b = raw.data() + size_t(cy + j) * size_t(extW);
                        const float wj = weights[j];
                        for (int c = 0; c < 4; ++c) acc[c] += (a[kx][c] + b[kx][c]) * wj;
                    }
                    row[size_t(kx)] = acc;
                }
                for (int tx = 0; tx < tileW; ++tx) {
                    const int cx = tx + radius;
                    fcscan::Quad acc{};
                    for (int c = 0; c < 4; ++c) acc[c] = row[size_t(cx)][c] * w0;
                    for (int j = 1; j <= radius; ++j) {
                        const float wj = weights[j];
                        for (int c = 0; c < 4; ++c)
                            acc[c] += (row[size_t(cx - j)][c] + row[size_t(cx + j)][c]) * wj;
                    }
                    filtered[size_t(tx)] = acc;
                }
                for (int tx = 0; tx < tileW; ++tx) {
                    const fcscan::Quad &value = filtered[size_t(tx)];
                    const float common = value[3] * share;
                    float *p = field + (size_t(ty) * size_t(tileW) + size_t(tx)) * 3;
                    for (int c = 0; c < 3; ++c) {
                        float v = fcscan::clamp01(p[c] * invMax[c]);
                        p[c] += gain * (common + residual * value[c]) * std::sqrt(4.0f * v * (1.0f - v));
                    }
                }
            }
        }
    });
}

void renderPregamut(Material &m, const float *inRgb, float *outRgb, int w, int h, Knobs x,
                    double grain, double halation, double diffusion, double gate,
                    uint32_t seed, int filter, double scale,
                    int originX = 0, int originY = 0, int fullW = 0, int fullH = 0) {
    const int n = w * h;
    const int fw = fullW > 0 ? fullW : w;
    const int fh = fullH > 0 ? fullH : h;
    const Optics &o = m.optic;
    const double pitch = gate * 1000.0 / max(fh, fw);

    // Spectral halation reads the original source after exposure; protect against in-place aliasing.
    vector<float> srcCopy, plane, temp, taps;
    auto makeKernel = [&](double sigma, int &r) {
        r = 1;
        if (sigma < .65) taps = {float(1 - sigma * sigma), float(.5 * sigma * sigma)};
        else if (sigma <= 6) { gaussian(sigma, taps); r = int(taps.size()) - 1; }
        else {
            double v = 3 * sigma * sigma + 1;
            int low = int((sqrt(v) - 1) / 2) * 2 + 1;
            int count = int(lrint(4 * (v - low * low) / (4 * low + 4)));
            taps.resize(4);
            for (int i = 0; i < 4; i++) taps[i] = low / 2 + (i < count);
            r = -1;
        }
    };
    auto blurInto = [&](float *srcRgb, float *dstPlane, float *tmpPlane, int c, double sigma) {
        if (sigma <= .001) {
            for (int i = 0; i < n; i++) dstPlane[i] = srcRgb[3 * i + c];
            return;
        }
        int r = 1;
        makeKernel(sigma, r);
        fc_mix(srcRgb, dstPlane, tmpPlane, h, w, c, r, taps.data(), 0.f, 0);
    };
    const float *srcPtr = inRgb;
    if (m.lensGlass > 0) {
        applyMFGlassCPU(m, inRgb, srcCopy, w, h, originX, originY, fw, fh, plane, temp, blurInto);
        srcPtr = srcCopy.data();
    } else if (inRgb == outRgb && m.hasSpectralHalation && halation > 0) {
        srcCopy.assign(inRgb, inRgb + size_t(n) * 3);
        srcPtr = srcCopy.data();
    }

    auto *inPx = reinterpret_cast<const Pixel *>(srcPtr);
    auto *outPx = reinterpret_cast<Pixel *>(outRgb);
    fc_expose(n, inPx, outPx, 36, m.exposure(filter).data());
    {
        if (diffusion || halation) {
            plane.resize(n);
            temp.resize(n);
        }
        auto mix = [&](int c, double sigma, double amount, bool inhibit = false) {
            if (!amount || (!inhibit && sigma <= .001)) return;
            int r = 1;
            makeKernel(sigma, r);
            fc_mix(outRgb, plane.data(), temp.data(), h, w, c, r, taps.data(), float(amount), inhibit ? 1 : 0);
        };
        float shift[3];
        for (int c = 0; c < 3; c++) {
            if (m.acutanceMode == 0) {
                double breadth = sqrt(diffusion) / pitch;
                mix(c, o.scatter[c] * breadth, 1.);
                mix(c, o.tail[c] * breadth, o.fraction[c]);
            }
            if (!m.hasSpectralHalation) {
                double energy = o.energy[c] * halation;
                mix(c, o.back / pitch, .76 * energy);
                mix(c, o.back * 2.6 / pitch, .24 * energy / (1 - .76 * energy));
            }
            shift[c] = float(m.offsets[c] + m.edrOffsetDelta + logTwo * x[0] + (m.paper ? 0 : m.bias(m.correction[c], x)));
        }
        if (m.hasSpectralHalation && halation > 0) {
            double eff = halation / m.halSliderRef;
            vector<Pixel> hbuf(n);
            auto *hf = reinterpret_cast<float *>(hbuf.data());
            auto accum = [&](double sigmaUm, double gain) {
                float g = float(gain);
                double sigma = sigmaUm / pitch;
                if (sigma <= .001) {
                    for (int i = 0; i < 3 * n; i++) outRgb[i] += g * hf[i];
                    return;
                }
                int r = 1;
                makeKernel(sigma, r);
                for (int c = 0; c < 3; c++) {
                    fc_mix(hf, plane.data(), temp.data(), h, w, c, r, taps.data(), 0.f, 0);
                    scanParallel(size_t(n), 16384, [&](size_t first, size_t end) {
                        for (size_t i = first; i < end; i++) outRgb[3 * i + c] += g * plane[i];
                    });
                }
            };
            fc_expose(n, inPx, hbuf.data(), 36, m.halTir.at(filter).data());
            for (size_t k = 0; k < m.tirWeights.size(); k++) accum(m.tirSigmas[k], eff * m.tirWeights[k]);
            fc_expose(n, inPx, hbuf.data(), 36, m.halPlate.at(filter).data());
            accum(m.plateSigma, eff);
            float invD[3];
            for (int c = 0; c < 3; c++) invD[c] = float(1.0 / (1.0 + eff * m.halRatios[c]));
            scanParallel(size_t(n), 16384, [&](size_t first, size_t end) {
                for (size_t i = first; i < end; i++)
                    for (int c = 0; c < 3; c++)
                        outRgb[3 * i + c] = max(0.f, outRgb[3 * i + c]) * invD[c];
            });
        }
        if (m.useAsymDir) {
            float k9[9];
            for (int r = 0; r < 3; r++) for (int c = 0; c < 3; c++) k9[r * 3 + c] = float(m.dirK[r][c]);
            fc_develop_asym(n, outRgb, shift, k9, m.filmCurve.data());
        } else {
            fc_develop(n, outPx, shift, float(m.strength), m.filmCurve.data());
        }
        if (diffusion > 0.0) {
            if (m.acutanceMode == 1) {
                applyChemicalAcutanceCPU(m, outRgb, plane, temp, h, w, pitch, diffusion, blurInto);
            } else {
                for (int c = 0; c < 3; c++) mix(c, o.local / pitch, o.inhibition[c] * diffusion, true);
            }
        }
    }
    if (grain) {
        if (m.useTwoPopGrain && scale > 0.0) {
            auto keysF = philox(seed);
            auto keysC = philox(uint32_t(seed + 1000003u));
            vector<float> tapsF, tapsC;
            double tf = pitch / (2.0 * m.tpSigmaFine);
            double rmsF = sqrt(acos(-1.)) / tf * erf(tf) + expm1(-tf * tf) / (tf * tf);
            grainKernel(tapsF, tf, rmsF, 1.0);
            double tc = pitch / (2.0 * m.tpSigmaCoarse);
            double rmsC = sqrt(acos(-1.)) / tc * erf(tc) + expm1(-tc * tc) / (tc * tc);
            grainKernel(tapsC, tc, rmsC, 1.0);
            float calG[3] = {float(m.tpCalGain[0]), float(m.tpCalGain[1]), float(m.tpCalGain[2])};
            float pLo[3] = {float(m.tpPLo[0]), float(m.tpPLo[1]), float(m.tpPLo[2])};
            float pHi[3] = {float(m.tpPHi[0]), float(m.tpPHi[1]), float(m.tpPHi[2])};
            fc_grain_twopop(outRgb, h, w, originX, originY, fw,
                            keysF.data(), keysC.data(),
                            int(tapsF.size()) - 1, tapsF.data(),
                            int(tapsC.size()) - 1, tapsC.data(),
                            float(grain * o.rms), calG, pLo, pHi,
                            float(m.tpRhoFine), float(m.tpRhoCoarse),
                            float(rmsC), float(m.tpSkewMax), m.finv);
        } else {
            auto keys = philox(seed);
            vector<float> taps;
            double t = pitch / (2 * o.grain);
            double rms = sqrt(acos(-1.)) / t * erf(t) + expm1(-t * t) / (t * t);
            double gain = grainKernel(taps, t, rms, scale) * grain * o.rms;
            applyGrainTile(outRgb, w, h, originX, originY, fw, fh,
                           keys.data(), int(taps.size()) - 1, taps.data(),
                           float(gain), float(o.correlation), m.finv);
        }
    }

    const fcscan::Quad *qlamp = m.paper ? reinterpret_cast<const fcscan::Quad *>(printerLUT(m, x)) : nullptr;
    const bool useFine = (filter && !m.fine.empty());
    const auto &viewVec = useFine ? m.fine : m.display;
    const fcscan::Quad *qview = reinterpret_cast<const fcscan::Quad *>(viewVec.data());
    const int viewN = useFine ? 81 : m.grid;
    const float paperEV = float(logTwo * x[1]);
    const bool useBurn = (m.paper && m.burnActive);
    scanParallel(size_t(n), 4096, [&](size_t lo, size_t hi) {
        if (!useBurn) {
            fcscan::finish_pregamut_range(lo, hi, outRgb, m.finv, m.paper ? 33 : 0, qlamp,
                                          paperEV, m.paperCurve.data(), m.pinv, viewN, qview, m.matrix);
        } else {
            for (size_t i = lo; i < hi; ++i) {
                float *px = outRgb + 3 * i;
                float a = px[0] * m.finv[0];
                float b = px[1] * m.finv[1];
                float c = px[2] * m.finv[2];
                int pxX = int(i % size_t(w));
                int pxY = int(i / size_t(w));
                float localEV = paperEV + float(logTwo) * evalEnlargerBurnEV(pxX, pxY, originX, originY, fw, fh, m.burnActive, m.enlargerBurn);
                fcscan::Quad e = fcscan::tri_lut(qlamp, 33, a, b, c);
                a = fcscan::curve_lut(e[0] + localEV, 0, m.paperCurve.data()) * m.pinv[0];
                b = fcscan::curve_lut(e[1] + localEV, 1, m.paperCurve.data()) * m.pinv[1];
                c = fcscan::curve_lut(e[2] + localEV, 2, m.paperCurve.data()) * m.pinv[2];
                fcscan::Quad logxyz = fcscan::tri_lut(qview, viewN, a, b, c);
                float xv = std::exp2(logxyz[0]);
                float yv = std::exp2(logxyz[1]);
                float zv = std::exp2(logxyz[2]);
                px[0] = xv * m.matrix[0] + yv * m.matrix[3] + zv * m.matrix[6];
                px[1] = xv * m.matrix[1] + yv * m.matrix[4] + zv * m.matrix[7];
                px[2] = xv * m.matrix[2] + yv * m.matrix[5] + zv * m.matrix[8];
            }
        }
    });
}

void renderScan(Material &m, const float *inRgb, float *outRgb, int w, int h, Knobs x,
                double grain, double halation, double diffusion, double gate,
                uint32_t seed, int filter, double scale, const fcscan::ScanParams &sp,
                int originX = 0, int originY = 0, int fullW = 0, int fullH = 0) {
    renderPregamut(m, inRgb, outRgb, w, h, x, grain, halation, diffusion, gate, seed, filter, scale,
                   originX, originY, fullW, fullH);
    const float maxVal = (!m.paper && m.outputSpace >= 2) ? float(m.edrHeadroom) : 1.0f;
    applyScanBuffer(outRgb, w, h, sp, true, m.outputSpace, maxVal);
}

} // namespace
} // namespace pad

extern "C" int pad_scan_apply_linear(float *rgb, int w, int h, const float *scan_params28, int apply_gamut) {
    try {
        if (!rgb || !scan_params28 || w <= 0 || h <= 0) return 0;
        const auto sp = pad::unpackScan(scan_params28);
        pad::applyScanBuffer(rgb, w, h, sp, apply_gamut != 0);
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" int pad_render_pregamut(void *stock, const float *rgb, int w, int h, const double *controls,
                                   uint32_t seed, int filter, float *pregamut_srgb) {
    try {
        if (!stock || !rgb || !controls || !pregamut_srgb || w <= 0 || h <= 0) return 0;
        auto &m = *static_cast<pad::Material *>(stock);
        if (m.neutral) {
            return pad_render(stock, rgb, w, h, controls, seed, filter, pregamut_srgb);
        }
        pad::renderPregamut(m, rgb, pregamut_srgb, w, h,
                            {controls[0], controls[1], controls[2], controls[3]},
                            controls[4], controls[5], controls[6], controls[7],
                            seed, m.filtered.empty() ? 0 : filter, controls[8]);
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" int pad_render_scan(void *stock, const float *rgb, int w, int h, const double *controls,
                               uint32_t seed, int filter, const float *scan_params28, float *linear_srgb) {
    try {
        if (!stock || !rgb || !controls || !linear_srgb || w <= 0 || h <= 0) return 0;
        auto &m = *static_cast<pad::Material *>(stock);
        if (!scan_params28 || m.neutral) {
            return pad_render(stock, rgb, w, h, controls, seed, filter, linear_srgb);
        }
        const auto sp = pad::unpackScan(scan_params28);
        if (fcscan::is_identity(sp)) {
            return pad_render(stock, rgb, w, h, controls, seed, filter, linear_srgb);
        }
        pad::renderScan(m, rgb, linear_srgb, w, h,
                        {controls[0], controls[1], controls[2], controls[3]},
                        controls[4], controls[5], controls[6], controls[7],
                        seed, m.filtered.empty() ? 0 : filter, controls[8], sp);
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" int pad_scan_detail_margin(const float *params28) {
    if (!params28) return 0;
    const auto sp = pad::unpackScan(params28);
    return fcscan::detail_margin(sp);
}

extern "C" int pad_scan_optical_margin(void *stock, int fullW, int fullH, const double *controls) {
    try {
        if (!stock || !controls || fullW <= 0 || fullH <= 0) return 0;
        const auto &m = *static_cast<const pad::Material *>(stock);
        return pad::computeOpticalMargin(m, fullW, fullH, controls);
    } catch (...) {
        return 0;
    }
}

extern "C" int pad_render_scan_tile(void *stock, const float *tile_rgb, int tileW, int tileH,
                                    int originX, int originY, int fullW, int fullH,
                                    const double *controls, uint32_t seed, int filter,
                                    const float *scan_params28, float *linear_srgb) {
    try {
        if (!stock || !tile_rgb || !controls || !linear_srgb ||
            tileW <= 0 || tileH <= 0 || fullW <= 0 || fullH <= 0) return 0;
        auto &m = *static_cast<pad::Material *>(stock);
        if (m.neutral) {
            return pad_render(stock, tile_rgb, tileW, tileH, controls, seed, filter, linear_srgb);
        }
        const fcscan::ScanParams sp = scan_params28 ? pad::unpackScan(scan_params28) : fcscan::identity_params();
        pad::renderScan(m, tile_rgb, linear_srgb, tileW, tileH,
                        {controls[0], controls[1], controls[2], controls[3]},
                        controls[4], controls[5], controls[6], controls[7],
                        seed, m.filtered.empty() ? 0 : filter, controls[8], sp,
                        originX, originY, fullW, fullH);
        return 1;
    } catch (...) {
        return 0;
    }
}

// Matches filmcomputer/scan_tools.py::compute_scopes exactly:
// 64 histogram bins, 64x32 waveform/RGB parade, 40x40 vectorscope, and 3x2 (Cb, Cr) zone casts.
extern "C" int pad_scan_scopes(const float *final_rgb, const float *pregamut_rgb, int w, int h,
                               const float *params28,
                               float *hist_r64, float *hist_g64, float *hist_b64,
                               float *hist_l64, float *hist_in64,
                               float *wf_luma, float *wf_r, float *wf_g, float *wf_b,
                               float *vec_grid, float *zone_casts6) {
#pragma STDC FP_CONTRACT OFF
    try {
        if (!final_rgb || w <= 0 || h <= 0) return 0;
        const fcscan::ScanParams sp = params28 ? pad::unpackScan(params28) : fcscan::identity_params();
        const float gain = (sp.exposure != 0.0f) ? std::exp2(sp.exposure) : 1.0f;

        auto safe01 = [](float v) -> float {
            return std::isfinite(v) ? fcscan::clamp01(v) : 0.0f;
        };
        auto encodeSrgb = [](float v) -> float {
            float c = (v <= 0.0031308f) ? (12.92f * v) : (1.055f * std::pow(std::max(v, 0.0031308f), 1.0f / 2.4f) - 0.055f);
            return fcscan::clamp01(c);
        };
        auto bin64 = [](float v) -> int {
            return std::clamp(int(v * 64.0f), 0, 63);
        };

        std::array<uint64_t, 64> cntR{}, cntG{}, cntB{}, cntL{}, cntIn{};
        const size_t n = size_t(w) * size_t(h);
        for (size_t i = 0; i < n; ++i) {
            const float r = safe01(final_rgb[3 * i]);
            const float g = safe01(final_rgb[3 * i + 1]);
            const float b = safe01(final_rgb[3 * i + 2]);
            const float sr = encodeSrgb(r);
            const float sg = encodeSrgb(g);
            const float sb = encodeSrgb(b);
            const float yd = fcscan::clamp01((0.2126f * sr + 0.7152f * sg) + 0.0722f * sb);
            ++cntR[size_t(bin64(sr))];
            ++cntG[size_t(bin64(sg))];
            ++cntB[size_t(bin64(sb))];
            ++cntL[size_t(bin64(yd))];

            float yIn = 0.0f;
            if (pregamut_rgb) {
                const float pr = pregamut_rgb[3 * i] * gain;
                const float pg = pregamut_rgb[3 * i + 1] * gain;
                const float pb = pregamut_rgb[3 * i + 2] * gain;
                yIn = safe01(fcscan::luma(pr, pg, pb));
            } else {
                yIn = safe01(fcscan::luma(r, g, b));
            }
            ++cntIn[size_t(bin64(yIn))];
        }

        auto writeHist = [](const std::array<uint64_t, 64> &cnt, float *dst) {
            if (!dst) return;
            uint64_t peak = 1;
            for (uint64_t c : cnt) peak = std::max(peak, c);
            const double inv = 1.0 / double(peak);
            for (int i = 0; i < 64; ++i) dst[i] = float(double(cnt[size_t(i)]) * inv);
        };
        writeHist(cntR, hist_r64);
        writeHist(cntG, hist_g64);
        writeHist(cntB, hist_b64);
        writeHist(cntL, hist_l64);
        writeHist(cntIn, hist_in64);

        constexpr int kWfCols = 64;
        constexpr int kWfRows = 32;
        constexpr int kVecSize = 40;
        const int stepY = std::max(1, h / 128);
        const int stepX = std::max(1, w / 256);
        const int sh = (h + stepY - 1) / stepY;
        const int sw = (w + stepX - 1) / stepX;

        std::vector<float> gL(kWfRows * kWfCols, 0.0f);
        std::vector<float> gR(kWfRows * kWfCols, 0.0f);
        std::vector<float> gG(kWfRows * kWfCols, 0.0f);
        std::vector<float> gB(kWfRows * kWfCols, 0.0f);
        std::vector<float> vGrid(kVecSize * kVecSize, 0.0f);

        double sumCb[3] = {0.0, 0.0, 0.0};
        double sumCr[3] = {0.0, 0.0, 0.0};
        uint64_t zoneCnt[3] = {0, 0, 0};

        auto waveRow = [](float v) -> int {
            return std::clamp(int(v * float(kWfRows - 1)), 0, kWfRows - 1);
        };

        for (int sy = 0; sy < sh; ++sy) {
            const int py = sy * stepY;
            for (int sx = 0; sx < sw; ++sx) {
                const int px = sx * stepX;
                const size_t idx = size_t(py) * size_t(w) + size_t(px);
                const float r = safe01(final_rgb[3 * idx]);
                const float g = safe01(final_rgb[3 * idx + 1]);
                const float b = safe01(final_rgb[3 * idx + 2]);
                const float sr = encodeSrgb(r);
                const float sg = encodeSrgb(g);
                const float sb = encodeSrgb(b);
                const float yd = fcscan::clamp01((0.2126f * sr + 0.7152f * sg) + 0.0722f * sb);

                const int col = std::clamp((sx * kWfCols) / std::max(1, sw), 0, kWfCols - 1);
                gL[size_t(waveRow(yd) * kWfCols + col)] += 1.0f;
                gR[size_t(waveRow(sr) * kWfCols + col)] += 1.0f;
                gG[size_t(waveRow(sg) * kWfCols + col)] += 1.0f;
                gB[size_t(waveRow(sb) * kWfCols + col)] += 1.0f;

                const float cb = (sb - yd) * 0.5389f;
                const float cr = (sr - yd) * 0.6350f;
                const int vx = std::clamp(int(std::floor((cb + 0.5f) * float(kVecSize - 1) + 0.5f)), 0, kVecSize - 1);
                const int vy = std::clamp(int(std::floor((cr + 0.5f) * float(kVecSize - 1) + 0.5f)), 0, kVecSize - 1);
                vGrid[size_t(vy * kVecSize + vx)] += 1.0f;

                if (yd < 0.30f) {
                    sumCb[0] += double(cb);
                    sumCr[0] += double(cr);
                    ++zoneCnt[0];
                } else if (yd < 0.70f) {
                    sumCb[1] += double(cb);
                    sumCr[1] += double(cr);
                    ++zoneCnt[1];
                } else if (yd < 1.01f) {
                    sumCb[2] += double(cb);
                    sumCr[2] += double(cr);
                    ++zoneCnt[2];
                }
            }
        }

        auto writeWave = [](const std::vector<float> &grid, float *dst) {
            if (!dst) return;
            std::vector<float> nz;
            nz.reserve(grid.size());
            for (float v : grid) if (v > 0.0f) nz.push_back(v);
            double peak = 1.0;
            if (!nz.empty()) {
                std::sort(nz.begin(), nz.end());
                const double pos = 0.98 * double(nz.size() - 1);
                const size_t lo = size_t(std::floor(pos));
                const size_t hi = std::min(nz.size() - 1, lo + 1);
                const double frac = pos - double(lo);
                peak = std::max(1.0, double(nz[lo]) * (1.0 - frac) + double(nz[hi]) * frac);
            }
            const double inv = 1.0 / peak;
            for (size_t i = 0; i < grid.size(); ++i) {
                dst[i] = fcscan::clamp01(float(double(grid[i]) * inv));
            }
        };
        writeWave(gL, wf_luma);
        writeWave(gR, wf_r);
        writeWave(gG, wf_g);
        writeWave(gB, wf_b);

        if (vec_grid) {
            float vPeak = 1.0f;
            for (float v : vGrid) vPeak = std::max(vPeak, v);
            const float inv = 1.0f / vPeak;
            for (size_t i = 0; i < vGrid.size(); ++i) {
                vec_grid[i] = std::sqrt(vGrid[i] * inv);
            }
        }

        if (zone_casts6) {
            for (int z = 0; z < 3; ++z) {
                if (zoneCnt[z] > 0) {
                    zone_casts6[2 * z] = float(sumCb[z] / double(zoneCnt[z]));
                    zone_casts6[2 * z + 1] = float(sumCr[z] / double(zoneCnt[z]));
                } else {
                    zone_casts6[2 * z] = 0.0f;
                    zone_casts6[2 * z + 1] = 0.0f;
                }
            }
        }
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" int pad_scan_clipping_stats(const float *linear_rgb, int count,
                                       const float *params28, float *out_stats10) {
    try {
        if (!linear_rgb || !out_stats10 || count <= 0) return 0;
        const fcscan::ScanParams sp = params28 ? pad::unpackScan(params28) : fcscan::identity_params();
        const bool ident = fcscan::is_identity(sp);
        const float gain = (sp.exposure != 0.0f) ? std::exp2(sp.exposure) : 1.0f;
        const float b_in = sp.black_clip * 0.01f;
        const float w_in = sp.white_clip * 0.01f;
        const bool has_black_clip = sp.black_clip > 0.0f;
        constexpr float eps_lo = 0.002f;
        constexpr float eps_hi = 0.998f;

        uint64_t in_lo = 0, in_hi = 0, out_lo = 0, out_hi = 0;
        uint64_t r_lo = 0, g_lo = 0, b_lo = 0, r_hi = 0, g_hi = 0, b_hi = 0;

        for (int i = 0; i < count; ++i) {
            const float r0 = linear_rgb[3 * i];
            const float g0 = linear_rgb[3 * i + 1];
            const float b0 = linear_rgb[3 * i + 2];
            const float y_in = fcscan::luma(r0 * gain, g0 * gain, b0 * gain);
            if (has_black_clip ? (y_in < b_in) : (y_in <= 0.0f)) ++in_lo;
            if (y_in > w_in) ++in_hi;

            float r = r0, g = g0, b = b0;
            if (ident) {
                fcscan::gamut_rgb(r, g, b);
            } else {
                fcscan::apply_pixel(r, g, b, sp, true);
            }
            const bool rl = (r <= eps_lo);
            const bool gl = (g <= eps_lo);
            const bool bl = (b <= eps_lo);
            const bool rh = (r >= eps_hi);
            const bool gh = (g >= eps_hi);
            const bool bh = (b >= eps_hi);
            if (rl) ++r_lo;
            if (gl) ++g_lo;
            if (bl) ++b_lo;
            if (rh) ++r_hi;
            if (gh) ++g_hi;
            if (bh) ++b_hi;
            if (rl || gl || bl) ++out_lo;
            if (rh || gh || bh) ++out_hi;
        }
        const double inv = 100.0 / double(count);
        out_stats10[0] = float(double(in_lo) * inv);
        out_stats10[1] = float(double(in_hi) * inv);
        out_stats10[2] = float(double(out_lo) * inv);
        out_stats10[3] = float(double(out_hi) * inv);
        out_stats10[4] = float(double(r_lo) * inv);
        out_stats10[5] = float(double(g_lo) * inv);
        out_stats10[6] = float(double(b_lo) * inv);
        out_stats10[7] = float(double(r_hi) * inv);
        out_stats10[8] = float(double(g_hi) * inv);
        out_stats10[9] = float(double(b_hi) * inv);
        return 1;
    } catch (...) {
        return 0;
    }
}

extern "C" void pad_scan_clipping_overlay(uint16_t *rgba16, int count) {
    if (!rgba16 || count <= 0) return;
    constexpr uint16_t kLo = 131;
    constexpr uint16_t kHi = 65404;
    // Matches scan_tools.py linear overlay hues after sRGB 16-bit encoding:
    // Shadow clip blue:    linear (0.08, 0.28, 1.00) -> sRGB16 (20751, 36954, 65535)
    // Highlight clip coral: linear (1.00, 0.16, 0.12) -> sRGB16 (65535, 28652, 24998)
    pad::scanParallel(size_t(count), 16384, [=](size_t lo, size_t hi) {
        for (size_t i = lo; i < hi; ++i) {
            uint16_t *px = rgba16 + 4 * i;
            const uint16_t r = px[0], g = px[1], b = px[2];
            const bool isHi = (r >= kHi || g >= kHi || b >= kHi);
            const bool isLo = (r <= kLo || g <= kLo || b <= kLo);
            if (isHi) {
                px[0] = 65535;
                px[1] = 28652;
                px[2] = 24998;
                px[3] = 65535;
            } else if (isLo) {
                px[0] = 20751;
                px[1] = 36954;
                px[2] = 65535;
                px[3] = 65535;
            }
        }
    });
}

namespace {

inline double scanRoundDigits(double v, double scale) {
    double r = std::nearbyint(v * scale) / scale;
    return std::fabs(r) < 1e-12 ? 0.0 : r;
}

inline double scanMedian(std::vector<double> &v) {
    if (v.empty()) return 0.0;
    const size_t n = v.size();
    const size_t mid = n / 2;
    std::nth_element(v.begin(), v.begin() + mid, v.end());
    double hi = v[mid];
    if (n & 1u) return hi;
    double lo = *std::max_element(v.begin(), v.begin() + mid);
    return 0.5 * (lo + hi);
}

inline double scanStdPop(const std::vector<double> &v) {
    if (v.empty()) return 0.0;
    double mean = 0.0;
    for (double x : v) mean += x;
    mean /= double(v.size());
    double var = 0.0;
    for (double x : v) {
        double d = x - mean;
        var += d * d;
    }
    var /= double(v.size());
    return std::sqrt(var);
}

} // namespace

// Matches filmcomputer/scan_tools.py::sample_neutral exactly.
// status: 0=ok, 1=too_small, 2=non_finite, 3=too_dark, 4=clipped.
// out11: [req_w, req_t, full_w, full_t, half_w, half_t, limited_flag, box_x, box_y, box_w, box_h].
extern "C" int pad_scan_sample_neutral(const float *pregamut_rgb, int w, int h,
                                       float x, float y, float radius,
                                       float *out11, int *status) {
    try {
        if (!pregamut_rgb || !out11 || !status || w <= 0 || h <= 0) return 0;
        for (int i = 0; i < 11; ++i) out11[i] = 0.0f;

        const double nx = std::clamp(double(x), 0.0, 1.0);
        const double ny = std::clamp(double(y), 0.0, 1.0);
        const double rad = std::clamp(double(radius), 0.005, 0.15);
        const int rx = std::max(2, int(std::nearbyint(rad * double(w))));
        const int ry = std::max(2, int(std::nearbyint(rad * double(h))));
        const int cx = std::clamp(int(std::nearbyint(nx * double(w - 1))), 0, w - 1);
        const int cy = std::clamp(int(std::nearbyint(ny * double(h - 1))), 0, h - 1);
        const int x0 = std::max(0, cx - rx);
        const int x1 = std::min(w, cx + rx + 1);
        const int y0 = std::max(0, cy - ry);
        const int y1 = std::min(h, cy + ry + 1);
        const int pw = x1 - x0;
        const int ph = y1 - y0;
        const int count = pw * ph;

        out11[7] = float(scanRoundDigits(double(x0) / double(std::max(1, w)), 10000.0));
        out11[8] = float(scanRoundDigits(double(y0) / double(std::max(1, h)), 10000.0));
        out11[9] = float(scanRoundDigits(double(pw) / double(std::max(1, w)), 10000.0));
        out11[10] = float(scanRoundDigits(double(ph) / double(std::max(1, h)), 10000.0));

        if (count < 16) {
            *status = 1;
            return 1;
        }

        double sumR = 0.0, sumG = 0.0, sumB = 0.0;
        int clippedCount = 0;
        bool nonFinite = false;
        for (int py = y0; py < y1; ++py) {
            const float *row = pregamut_rgb + (size_t(py) * size_t(w) + size_t(x0)) * 3;
            for (int px = 0; px < pw; ++px) {
                const double r = double(row[3 * px]);
                const double g = double(row[3 * px + 1]);
                const double b = double(row[3 * px + 2]);
                if (!std::isfinite(r) || !std::isfinite(g) || !std::isfinite(b)) {
                    nonFinite = true;
                }
                sumR += r;
                sumG += g;
                sumB += b;
                if (std::max({r, g, b}) >= 0.96) ++clippedCount;
            }
        }
        const double invCount = 1.0 / double(count);
        const double mr = sumR * invCount;
        const double mg = sumG * invCount;
        const double mb = sumB * invCount;
        if (nonFinite || !std::isfinite(mr) || !std::isfinite(mg) || !std::isfinite(mb)) {
            *status = 2;
            return 1;
        }

        const double lumaVal = 0.2126390059 * mr + 0.7151686788 * mg + 0.0721923154 * mb;
        const double minMean = std::min({mr, mg, mb});
        if (lumaVal < 0.015 || minMean < 0.005) {
            *status = 3;
            return 1;
        }

        const double maxMean = std::max({mr, mg, mb});
        const double clippedFrac = double(clippedCount) * invCount;
        if (maxMean >= 0.96 || clippedFrac > 0.25) {
            *status = 4;
            return 1;
        }

        const double reqW = std::log2(mb / mr);
        const double reqT = std::log2(mg / std::sqrt(mr * mb));
        const double fullW = scanRoundDigits(std::clamp(reqW, -0.60, 0.60), 100.0);
        const double fullT = scanRoundDigits(std::clamp(reqT, -0.45, 0.45), 100.0);
        const double halfW = scanRoundDigits(std::clamp(0.5 * reqW, -0.60, 0.60), 100.0);
        const double halfT = scanRoundDigits(std::clamp(0.5 * reqT, -0.45, 0.45), 100.0);
        const bool limited = (std::fabs(reqW - fullW) > 0.015) || (std::fabs(reqT - fullT) > 0.015);

        out11[0] = float(scanRoundDigits(reqW, 1000.0));
        out11[1] = float(scanRoundDigits(reqT, 1000.0));
        out11[2] = float(fullW);
        out11[3] = float(fullT);
        out11[4] = float(halfW);
        out11[5] = float(halfT);
        out11[6] = limited ? 1.0f : 0.0f;
        *status = 0;
        return 1;
    } catch (...) {
        return 0;
    }
}

// Matches filmcomputer/scan_tools.py::suggest_balance exactly.
// withheld_code: 0=ok, 1=insufficient_neutrals, 2=mixed_illumination, 3=strong_color_light.
// out6: [neutral_w, neutral_t, warmer_w, cooler_w, base_t, confidence].
extern "C" int pad_scan_suggest_balance(const float *pregamut_rgb, int w, int h,
                                        float *out6, int *withheld_code) {
    try {
        if (!pregamut_rgb || !out6 || !withheld_code || w <= 0 || h <= 0) return 0;

        const int stepY = std::max(1, h / 128);
        const int stepX = std::max(1, w / 128);
        const int sh = (h + stepY - 1) / stepY;
        const int sw = (w + stepX - 1) / stepX;
        const size_t subCount = size_t(sh) * size_t(sw);

        std::vector<double> subCw(subCount, 0.0), subCt(subCount, 0.0);
        std::vector<uint8_t> subLow(subCount, 0);
        std::vector<double> shCw, shCt, hiCw, hiCt;

        int viableCount = 0;
        int lowCount = 0;
        for (int sy = 0; sy < sh; ++sy) {
            const int py = sy * stepY;
            for (int sx = 0; sx < sw; ++sx) {
                const int px = sx * stepX;
                const float *p = pregamut_rgb + (size_t(py) * size_t(w) + size_t(px)) * 3;
                const double r0 = double(p[0]);
                const double g0 = double(p[1]);
                const double b0 = double(p[2]);
                if (!std::isfinite(r0) || !std::isfinite(g0) || !std::isfinite(b0)) continue;
                const double yv = 0.2126390059 * r0 + 0.7151686788 * g0 + 0.0721923154 * b0;
                const double maxc = std::max({r0, g0, b0});
                const double minc = std::min({r0, g0, b0});
                if (yv > 0.03 && yv < 0.85 && minc > 0.01 && maxc < 0.94) {
                    ++viableCount;
                    const double r = std::max(r0, 1e-6);
                    const double g = std::max(g0, 1e-6);
                    const double b = std::max(b0, 1e-6);
                    const double cw = std::log2(r / b);
                    const double ct = std::log2(std::sqrt(r * b) / g);
                    if (std::hypot(cw, ct) < 0.45) {
                        const size_t idx = size_t(sy) * size_t(sw) + size_t(sx);
                        subLow[idx] = 1;
                        subCw[idx] = cw;
                        subCt[idx] = ct;
                        ++lowCount;
                        if (yv < 0.20) {
                            shCw.push_back(cw);
                            shCt.push_back(ct);
                        } else if (yv > 0.45) {
                            hiCw.push_back(cw);
                            hiCt.push_back(ct);
                        }
                    }
                }
            }
        }

        std::vector<double> regW, regT, cellW, cellT;
        regW.reserve(16);
        regT.reserve(16);
        for (int gy = 0; gy < 4; ++gy) {
            const int y0 = (gy * sh) / 4;
            const int y1 = ((gy + 1) * sh) / 4;
            for (int gx = 0; gx < 4; ++gx) {
                const int x0 = (gx * sw) / 4;
                const int x1 = ((gx + 1) * sw) / 4;
                cellW.clear();
                cellT.clear();
                for (int sy = y0; sy < y1; ++sy) {
                    for (int sx = x0; sx < x1; ++sx) {
                        const size_t idx = size_t(sy) * size_t(sw) + size_t(sx);
                        if (subLow[idx]) {
                            cellW.push_back(subCw[idx]);
                            cellT.push_back(subCt[idx]);
                        }
                    }
                }
                if (cellW.size() >= 6) {
                    regW.push_back(scanMedian(cellW));
                    regT.push_back(scanMedian(cellT));
                }
            }
        }

        double tonalSplit = 0.0;
        if (shCw.size() >= 12 && hiCw.size() >= 12) {
            tonalSplit = std::hypot(scanMedian(shCw) - scanMedian(hiCw),
                                    scanMedian(shCt) - scanMedian(hiCt));
        }

        const double lowFrac = double(lowCount) / double(std::max(1, viableCount));
        int code = 0;
        double neutralW = 0.0, neutralT = 0.0, confidence = 0.0;
        if (viableCount < 32 || lowFrac < 0.08 || regW.size() < 2) {
            code = 1;
        } else {
            const double spread = std::hypot(scanStdPop(regW), scanStdPop(regT));
            const double medW = scanMedian(regW);
            const double medT = scanMedian(regT);
            const double castNorm = std::hypot(medW, medT);
            if (spread > 0.14 || tonalSplit > 0.22) {
                code = 2;
            } else if (castNorm > 0.55) {
                code = 3;
            } else {
                neutralW = scanRoundDigits(std::clamp(-0.80 * medW, -0.60, 0.60), 100.0);
                neutralT = scanRoundDigits(std::clamp(-0.80 * medT, -0.45, 0.45), 100.0);
                confidence = scanRoundDigits(std::clamp(1.0 - spread / 0.16, 0.0, 1.0), 100.0);
                code = 0;
            }
        }

        const double baseW = (code != 0) ? 0.0 : neutralW;
        const double baseT = (code != 0) ? 0.0 : neutralT;
        const double warmerW = scanRoundDigits(std::clamp(baseW + 0.08, -0.60, 0.60), 100.0);
        const double coolerW = scanRoundDigits(std::clamp(baseW - 0.08, -0.60, 0.60), 100.0);

        out6[0] = float(neutralW);
        out6[1] = float(neutralT);
        out6[2] = float(warmerW);
        out6[3] = float(coolerW);
        out6[4] = float(baseT);
        out6[5] = float(confidence);
        *withheld_code = code;
        return 1;
    } catch (...) {
        return 0;
    }
}

// Reuses pad::Scene (Core/Scene.hpp) on decoded linear Rec.2020 preview RGB
// to extract read-only scene lighting evidence matching filmcomputer/scene.py.
// out11: [scene_warmth, scene_tint, confidence, support, spread,
//         regional_disagreement, edge_disagreement, mixed_flag,
//         dark_fraction, highlight_fraction, ev_p50].
extern "C" int pad_measure_scene_evidence(const float *rgb, int w, int h,
                                          const double *subject4, double *out11) {
    try {
        if (!rgb || !out11 || w <= 0 || h <= 0) return 0;
        const size_t total = size_t(w) * size_t(h) * 3;
        for (size_t i = 0; i < total; ++i) {
            if (!std::isfinite(rgb[i])) return 0;
        }
        double box[5] = {0.0, 0.0, 0.0, 0.0, 1.0};
        const double *boxes = nullptr;
        int count = 0;
        if (subject4) {
            bool valid = true;
            for (int k = 0; k < 4; ++k) {
                if (!std::isfinite(subject4[k])) valid = false;
                box[k] = subject4[k];
            }
            if (valid && box[2] > 0.0 && box[3] > 0.0) {
                boxes = box;
                count = -1;
            }
        }
        pad::Scene sc(rgb, w, h, boxes, count, true);
        out11[0] = sc.cast[0];
        out11[1] = sc.cast[1];
        out11[2] = sc.confidence;
        out11[3] = sc.support;
        out11[4] = sc.spread;
        out11[5] = sc.regionalDisagreement;
        out11[6] = sc.edgeDisagreement;
        out11[7] = sc.mixed ? 1.0 : 0.0;
        out11[8] = sc.darkFraction;
        out11[9] = sc.highlightFraction;
        out11[10] = sc.evP50;
        for (int i = 0; i < 11; ++i) {
            if (!std::isfinite(out11[i])) out11[i] = 0.0;
        }
        return 1;
    } catch (...) {
        return 0;
    }
}

// Matches filmcomputer/scan_tools.py::paint_tonal_mask over 16-bit sRGB display copies.
// zone: 0=all, 1=shadows, 2=midtones, 3=highlights.
extern "C" void pad_scan_tonal_mask(uint16_t *rgba16, int count,
                                    float sh_end, float hi_start, float feather, int zone) {
    if (!rgba16 || count <= 0) return;
    static const auto srgbDecode = []() {
        std::array<float, 65536> lut{};
        for (int i = 0; i < 65536; ++i) {
            float c = float(i) * (1.0f / 65535.0f);
            lut[size_t(i)] = (c <= 0.04045f) ? (c / 12.92f) : std::pow((c + 0.055f) / 1.055f, 2.4f);
        }
        return lut;
    }();
    constexpr float blue[3]  = {0.12f, 0.42f, 0.96f};
    constexpr float green[3] = {0.18f, 0.78f, 0.44f};
    constexpr float amber[3] = {0.98f, 0.62f, 0.14f};

    auto encode16 = [](float x) -> uint16_t {
        float v = fcscan::clamp01(x);
        float code = (v <= 0.0031308f) ? (12.92f * v) : (1.055f * std::pow(v, 1.0f / 2.4f) - 0.055f);
        int iv = int(std::lrintf(code * 65535.0f));
        return uint16_t(std::clamp(iv, 0, 65535));
    };

    pad::scanParallel(size_t(count), 16384, [&](size_t lo, size_t hi) {
        for (size_t i = lo; i < hi; ++i) {
            uint16_t *px = rgba16 + 4 * i;
            const float r = srgbDecode[px[0]];
            const float g = srgbDecode[px[1]];
            const float b = srgbDecode[px[2]];
            const float y = fcscan::clamp01(fcscan::luma(r, g, b));
            float w_sh = 0.0f, w_mid = 0.0f, w_hi = 0.0f;
            fcscan::tonal_weights(y, sh_end, hi_start, feather, w_sh, w_mid, w_hi);
            const float gray = fcscan::clamp01(y * 0.45f + 0.08f);
            float or_ = 0.0f, og = 0.0f, ob = 0.0f;
            if (zone == 1) {
                const float a = 0.85f * w_sh;
                or_ = gray * (1.0f - a) + blue[0] * a;
                og  = gray * (1.0f - a) + blue[1] * a;
                ob  = gray * (1.0f - a) + blue[2] * a;
            } else if (zone == 2) {
                const float a = 0.85f * w_mid;
                or_ = gray * (1.0f - a) + green[0] * a;
                og  = gray * (1.0f - a) + green[1] * a;
                ob  = gray * (1.0f - a) + green[2] * a;
            } else if (zone == 3) {
                const float a = 0.85f * w_hi;
                or_ = gray * (1.0f - a) + amber[0] * a;
                og  = gray * (1.0f - a) + amber[1] * a;
                ob  = gray * (1.0f - a) + amber[2] * a;
            } else {
                const float tr = w_sh * blue[0] + w_mid * green[0] + w_hi * amber[0];
                const float tg = w_sh * blue[1] + w_mid * green[1] + w_hi * amber[1];
                const float tb = w_sh * blue[2] + w_mid * green[2] + w_hi * amber[2];
                or_ = 0.25f * gray + 0.75f * tr;
                og  = 0.25f * gray + 0.75f * tg;
                ob  = 0.25f * gray + 0.75f * tb;
            }
            px[0] = encode16(or_);
            px[1] = encode16(og);
            px[2] = encode16(ob);
            px[3] = 65535;
        }
    });
}
