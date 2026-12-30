#pragma once
#include "Material.hpp"
#include <algorithm>
#include <cmath>
#include <vector>

namespace pad {

// Shared MF2A (Decoupled Chemical Acutance) + MF2B (Pre-Emulsion Linear MF Glass)
// CPU primitives used identically by Render.cpp and Scan.cpp.
static constexpr double kAcutanceInnerUm = 4.0;
static constexpr double kAcutanceOuterUm = 36.0;
static constexpr double kAcutanceKNeg[3] = {0.188, 0.201, 0.151};
static constexpr double kAcutanceKneeNeg = 0.08;
static constexpr double kAcutanceKRev[3] = {0.175, 0.175, 0.155};
static constexpr double kAcutanceKneeRev = 0.22;

static constexpr double kGlassVgSigmaFrac = 0.05;
static constexpr double kGlassSbSigmaFrac = 0.0035;

inline void mfGlassFractions(int mode, double &vgFrac, double &sbFrac) {
    if (mode == 1) {
        vgFrac = 0.012;
        sbFrac = 0.022;
    } else if (mode == 2) {
        vgFrac = 0.025;
        sbFrac = 0.045;
    } else {
        vgFrac = 0.0;
        sbFrac = 0.0;
    }
}

template <class MixFn>
inline void applyMFGlassCPU(const Material &m, const float *inRgb, vector<float> &outRgb,
                            int w, int h, int originX, int originY, int fullW, int fullH,
                            vector<float> &plane, vector<float> &temp, MixFn &&makeKernelAndBlur) {
    double vgFrac = 0.0, sbFrac = 0.0;
    mfGlassFractions(m.lensGlass, vgFrac, sbFrac);
    if (vgFrac <= 0.0 && sbFrac <= 0.0) return;

    const int n = w * h;
    const int fw = fullW > 0 ? fullW : w;
    const int fh = fullH > 0 ? fullH : h;
    outRgb.resize(size_t(n) * 3);
    for (int i = 0; i < 3 * n; i++) outRgb[i] = max(0.0f, inRgb[i]);

    if (int(plane.size()) < n) plane.resize(n);
    if (int(temp.size()) < n) temp.resize(n);

    const double sbSigma = kGlassSbSigmaFrac * double(fw);
    const double vgSigma = kGlassVgSigmaFrac * double(fw);
    const float keep = float(1.0 - vgFrac - sbFrac);
    const float fSb = float(sbFrac);
    const float fVg = float(vgFrac);
    const bool useExternalVg = (m.vgW > 0 && m.vgH > 0 && int(m.vgField.size()) >= m.vgW * m.vgH * 3);

    vector<float> sbBuf(static_cast<size_t>(n));
    for (int c = 0; c < 3; c++) {
        // Spherical bloom (tight radius, exact inside padded tile or full frame)
        makeKernelAndBlur(outRgb.data(), sbBuf.data(), temp.data(), c, sbSigma);
        if (useExternalVg) {
            // Bilinearly upsample smooth full-frame veiling glare field at exact full-frame coords
            const double sx = double(m.vgW) / double(max(fw, 1));
            const double sy = double(m.vgH) / double(max(fh, 1));
            for (int y = 0; y < h; y++) {
                double fy = (double(originY + y) + 0.5) * sy - 0.5;
                int y0 = clamp(int(floor(fy)), 0, m.vgH - 1);
                int y1 = min(y0 + 1, m.vgH - 1);
                float wy = float(clamp(fy - y0, 0.0, 1.0));
                for (int x = 0; x < w; x++) {
                    double fx = (double(originX + x) + 0.5) * sx - 0.5;
                    int x0 = clamp(int(floor(fx)), 0, m.vgW - 1);
                    int x1 = min(x0 + 1, m.vgW - 1);
                    float wx = float(clamp(fx - x0, 0.0, 1.0));
                    float v00 = m.vgField[(size_t(y0) * m.vgW + x0) * 3 + c];
                    float v10 = m.vgField[(size_t(y0) * m.vgW + x1) * 3 + c];
                    float v01 = m.vgField[(size_t(y1) * m.vgW + x0) * 3 + c];
                    float v11 = m.vgField[(size_t(y1) * m.vgW + x1) * 3 + c];
                    float v0 = v00 + (v10 - v00) * wx;
                    float v1 = v01 + (v11 - v01) * wx;
                    float vg = v0 + (v1 - v0) * wy;
                    int idx = y * w + x;
                    outRgb[3 * idx + c] = keep * outRgb[3 * idx + c] + fSb * sbBuf[idx] + fVg * vg;
                }
            }
        } else {
            makeKernelAndBlur(outRgb.data(), plane.data(), temp.data(), c, vgSigma);
            for (int i = 0; i < n; i++) {
                outRgb[3 * i + c] = keep * outRgb[3 * i + c] + fSb * sbBuf[i] + fVg * plane[i];
            }
        }
    }
}

template <class BlurFn>
inline void applyChemicalAcutanceCPU(const Material &m, float *field,
                                     vector<float> &plane, vector<float> &temp,
                                     int h, int w, double pitch, double amount,
                                     BlurFn &&blurChannelInto) {
    if (amount <= 0.0) return;
    const int n = w * h;
    if (int(plane.size()) < n) plane.resize(n);
    if (int(temp.size()) < n) temp.resize(n);
    vector<float> innerBuf(static_cast<size_t>(n));

    const double *kVec = m.paper ? kAcutanceKNeg : kAcutanceKRev;
    const float knee = float(m.paper ? kAcutanceKneeNeg : kAcutanceKneeRev);
    const float invKnee = 1.0f / knee;
    const double sIn = kAcutanceInnerUm / max(pitch, 1e-6);
    const double sOut = kAcutanceOuterUm / max(pitch, 1e-6);

    for (int c = 0; c < 3; c++) {
        if (sIn > 0.05) {
            blurChannelInto(field, innerBuf.data(), temp.data(), c, sIn);
        } else {
            for (int i = 0; i < n; i++) innerBuf[i] = field[3 * i + c];
        }
        blurChannelInto(field, plane.data(), temp.data(), c, sOut);
        const float gain = float(kVec[c] * amount) * knee;
        for (int i = 0; i < n; i++) {
            float shift = innerBuf[i] - plane[i];
            field[3 * i + c] += gain * tanhf(shift * invKnee);
        }
    }
}

// Shared MF4C Enlarger-Space Optical Dodge & Burn mask evaluator (in EV).
// Matches filmcomputer/enlarger_burn.py::mask_ev and Preview.metal::evalEnlargerBurnEV identically.
inline float evalEnlargerBurnEV(int x, int y, int originX, int originY, int fullW, int fullH,
                                int burnActive, const float burn[10]) {
    if (!burnActive) return 0.0f;
    const double fw = double(fullW > 0 ? fullW : 1);
    const double fh = double(fullH > 0 ? fullH : 1);
    const double u = (double(originX + x) + 0.5) / fw;
    const double v = (double(originY + y) + 0.5) / fh;
    constexpr double kPi = 3.14159265358979323846;
    double total = 0.0;
    const double gradEV = double(burn[0]);
    if (std::fabs(gradEV) > 1e-6) {
        const double ang = double(burn[3]) * (kPi / 180.0);
        const double t = (v - 0.5) * std::cos(ang) - (u - 0.5) * std::sin(ang) + 0.5;
        const double f = std::max(double(burn[2]), 1e-4);
        const double y0 = double(burn[1]) - 0.5 * f;
        const double s = std::clamp((t - y0) / f, 0.0, 1.0);
        total += gradEV * (0.5 * (1.0 + std::cos(kPi * s)));
    }
    const double radEV = double(burn[4]);
    if (std::fabs(radEV) > 1e-6) {
        const double dx = u - double(burn[5]);
        const double dy = v - double(burn[6]);
        const double r = std::hypot(dx, dy);
        const double f = std::max(double(burn[8]), 1e-4);
        const double r0 = double(burn[7]) - 0.5 * f;
        const double s = std::clamp((r - r0) / f, 0.0, 1.0);
        double mr = 0.5 * (1.0 + std::cos(kPi * s));
        if (burn[9] > 0.5f) mr = 1.0 - mr;
        total += radEV * mr;
    }
    return float(total);
}

} // namespace pad
