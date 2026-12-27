#include "Material.hpp"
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
void fc_mix(float *field, float *plane, float *temp, int h, int w, int c,
            int radius, const float *kernel, float amount, int inhibition);
void fc_grain(float *field, int h, int w, const uint64_t *keys, int radius, const float *weights,
              float gain, float corr, const float *inv_max);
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

void applyScanBuffer(float *rgb, int w, int h, const fcscan::ScanParams &p, bool applyGamut) {
    const size_t n = size_t(w) * size_t(h);
    const bool detail = fcscan::has_detail(p);
    const bool pixelGamut = applyGamut && !detail;
    scanParallel(n, 4096, [=](size_t lo, size_t hi) {
        for (size_t i = lo; i < hi; ++i) {
            float *px = rgb + 3 * i;
            fcscan::apply_pixel(px[0], px[1], px[2], p, pixelGamut);
        }
    });
    if (detail) {
        fcscan::apply_detail_buffer(rgb, w, h, p);
        if (applyGamut) {
            scanParallel(n, 4096, [=](size_t lo, size_t hi) {
                for (size_t i = lo; i < hi; ++i) {
                    float *px = rgb + 3 * i;
                    fcscan::gamut_rgb(px[0], px[1], px[2]);
                }
            });
        }
    }
}

void renderScan(Material &m, const float *inRgb, float *outRgb, int w, int h, Knobs x,
                double grain, double halation, double diffusion, double gate,
                uint32_t seed, int filter, double scale, const fcscan::ScanParams &sp) {
    const int n = w * h;
    const Optics &o = m.optic;
    const double pitch = gate * 1000.0 / max(h, w);

    // Spectral halation reads the original source after exposure; protect against in-place aliasing.
    vector<float> srcCopy;
    const float *srcPtr = inRgb;
    if (inRgb == outRgb && m.hasSpectralHalation && halation > 0) {
        srcCopy.assign(inRgb, inRgb + size_t(n) * 3);
        srcPtr = srcCopy.data();
    }

    auto *inPx = reinterpret_cast<const Pixel *>(srcPtr);
    auto *outPx = reinterpret_cast<Pixel *>(outRgb);
    fc_expose(n, inPx, outPx, 36, m.exposure(filter).data());
    {
        vector<float> plane, temp, taps;
        if (diffusion || halation) {
            plane.resize(n);
            temp.resize(n);
        }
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
        auto mix = [&](int c, double sigma, double amount, bool inhibit = false) {
            if (!amount || (!inhibit && sigma <= .001)) return;
            int r = 1;
            makeKernel(sigma, r);
            fc_mix(outRgb, plane.data(), temp.data(), h, w, c, r, taps.data(), float(amount), inhibit ? 1 : 0);
        };
        float shift[3];
        for (int c = 0; c < 3; c++) {
            double breadth = sqrt(diffusion) / pitch;
            mix(c, o.scatter[c] * breadth, 1.);
            mix(c, o.tail[c] * breadth, o.fraction[c]);
            if (!m.hasSpectralHalation) {
                double energy = o.energy[c] * halation;
                mix(c, o.back / pitch, .76 * energy);
                mix(c, o.back * 2.6 / pitch, .24 * energy / (1 - .76 * energy));
            }
            shift[c] = float(m.offsets[c] + logTwo * x[0] + (m.paper ? 0 : m.bias(m.correction[c], x)));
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
        fc_develop(n, outPx, shift, float(m.strength), m.filmCurve.data());
        for (int c = 0; c < 3; c++) mix(c, o.local / pitch, o.inhibition[c] * diffusion, true);
    }
    if (grain) {
        auto keys = philox(seed);
        vector<float> taps;
        double t = pitch / (2 * o.grain);
        double rms = sqrt(acos(-1.)) / t * erf(t) + expm1(-t * t) / (t * t);
        double gain = grainKernel(taps, t, rms, scale) * grain * o.rms;
        fc_grain(outRgb, h, w, keys.data(), int(taps.size()) - 1, taps.data(),
                 float(gain), float(o.correlation), m.finv);
    }

    const fcscan::Quad *qlamp = m.paper ? reinterpret_cast<const fcscan::Quad *>(printerLUT(m, x)) : nullptr;
    const auto &viewVec = (filter && !m.fine.empty()) ? m.fine : m.display;
    const fcscan::Quad *qview = reinterpret_cast<const fcscan::Quad *>(viewVec.data());
    const int viewN = filter ? 81 : m.grid;
    const float paperEV = float(logTwo * x[1]);
    scanParallel(size_t(n), 4096, [&](size_t lo, size_t hi) {
        fcscan::finish_pregamut_range(lo, hi, outRgb, m.finv, m.paper ? 33 : 0, qlamp,
                                      paperEV, m.paperCurve.data(), m.pinv, viewN, qview, m.matrix);
    });
    applyScanBuffer(outRgb, w, h, sp, true);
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
