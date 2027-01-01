#pragma once
// Shared pure-C++17 clean-room HNCS-architecture digital finish (Natural).
// Compiled into Mac, iPad, and Android CPU renderers (Material.hpp & Render.cpp)
// and mirrored identically in native/iPad/Core/Preview.metal and filmcomputer/natural.py.

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>

namespace fc::natural {

static constexpr int kLutGrid = 65;
static constexpr int kLutFloats = kLutGrid * kLutGrid * 2; // 8450 floats (~33.8 KB)

// Exact BT.2020 luminance and opponent (Y, Cb, Cr) constants
static constexpr double kKr = 0.2627002120;
static constexpr double kKg = 0.6779980715;
static constexpr double kKb = 0.0593017165;
static constexpr double kCbDen = 2.0 * (1.0 - kKb); // 1.881399576
static constexpr double kCrDen = 2.0 * (1.0 - kKr); // 1.474599576

// Column 1 (Cb) and Column 2 (Cr) of inv(RGB_TO_YCBCR); Column 0 is [1, 1, 1] identically
static constexpr double kOutCb[3] = {
    0.0,
    -kKb * kCbDen / kKg, // -0.1645531268436574
    kCbDen,              //  1.881399576
};
static constexpr double kOutCr[3] = {
    kCrDen,              //  1.474599576
    -kKr * kCrDen / kKg, // -0.5713531268436574
    0.0,
};

struct Params {
    float cbMin = -1.25f;
    float cbMax =  2.75f;
    float crMin = -1.50f;
    float crMax =  2.50f;
    float desatLimit = 0.22f;
    float desatStrength = 0.14f;
    float midContrast = 0.06f;
    float diffuseWhite = 0.74f;
    float hiPerChMix = 0.28f;
};

static inline double linearToLstar(double y) {
    y = std::max(y, 0.0);
    return y <= 0.00885645168 ? 9.03296296296 * y : 1.16 * std::cbrt(y) - 0.16;
}

static inline double lstarToLinear(double l) {
    l = std::max(l, 0.0);
    if (l <= 0.08) return l / 9.03296296296;
    double v = (l + 0.16) / 1.16;
    return v * v * v;
}

static inline double gradation1D(double y, double midContrast, double diffuseWhite) {
    y = std::max(y, 0.0);
    constexpr double yMid = 0.18;
    double yComp = y;
    if (y > yMid) {
        double t = (y - yMid) / (1.0 - yMid);
        constexpr double p = 1.65;
        double ratio = (1.0 - yMid) / std::max(diffuseWhite - yMid, 1e-4);
        double alpha = std::pow(ratio, p) - 1.0;
        yComp = yMid + (1.0 - yMid) * t / std::pow(1.0 + alpha * std::pow(t, p), 1.0 / p);
    }
    double l = linearToLstar(yComp);
    constexpr double lMid = 0.4949610758272219; // linearToLstar(0.18)
    if (midContrast != 0.0) {
        double u = l - lMid;
        l = std::clamp(l + midContrast * (l * (1.0 - l)) * std::tanh(u / 0.25), 0.0, 1.0);
    }
    return lstarToLinear(l);
}

static inline void lookupLut(const float *lut, const Params &p, double cb, double cr, double &mcb, double &mcr) {
    double sx = double(kLutGrid - 1) / double(p.cbMax - p.cbMin);
    double sy = double(kLutGrid - 1) / double(p.crMax - p.crMin);
    double fx = std::clamp((cb - double(p.cbMin)) * sx, 0.0, double(kLutGrid - 1));
    double fy = std::clamp((cr - double(p.crMin)) * sy, 0.0, double(kLutGrid - 1));
    int ix = std::min(int(fx), kLutGrid - 2);
    int iy = std::min(int(fy), kLutGrid - 2);
    double tx = fx - double(ix);
    double ty = fy - double(iy);

    const float *c00 = lut + (iy * kLutGrid + ix) * 2;
    const float *c01 = c00 + 2;
    const float *c10 = c00 + kLutGrid * 2;
    const float *c11 = c10 + 2;

    // Y (Cr) first, then X (Cb)
    double col0_0 = double(c00[0]) + (double(c10[0]) - double(c00[0])) * ty;
    double col0_1 = double(c00[1]) + (double(c10[1]) - double(c00[1])) * ty;
    double col1_0 = double(c01[0]) + (double(c11[0]) - double(c01[0])) * ty;
    double col1_1 = double(c01[1]) + (double(c11[1]) - double(c01[1])) * ty;

    mcb = col0_0 + (col1_0 - col0_0) * tx;
    mcr = col0_1 + (col1_1 - col0_1) * tx;
}

// Evaluate one scene-linear Rec.2020 pixel (after applying channel exposure/WB gain)
// into pre-gamut display-linear Rec.2020 RGB (caller applies screen matrix & gamut/EDR).
static inline std::array<double, 3> evalRec2020(const double rgb[3], const float *lut, const Params &p,
                                                bool hdrEdr = false) {
    double r = std::max(rgb[0], 0.0);
    double g = std::max(rgb[1], 0.0);
    double b = std::max(rgb[2], 0.0);

    double Y = kKr * r + kKg * g + kKb * b;
    if (Y <= 1e-12) return {0.0, 0.0, 0.0};

    double cbNorm = ((b - Y) / kCbDen) / Y;
    double crNorm = ((r - Y) / kCrDen) / Y;
    double mcb = cbNorm, mcr = crNorm;
    if (lut) lookupLut(lut, p, cbNorm, crNorm, mcb, mcr);

    // Quadratic exposure-scaled shadow desaturation
    double wLow = 1.0;
    if (p.desatStrength > 0.0f && Y < double(p.desatLimit)) {
        double u = std::clamp(1.0 - Y / std::max(double(p.desatLimit), 1e-6), 0.0, 1.0);
        wLow = std::max(1.0 - double(p.desatStrength) * u * u, 0.0);
    }

    double cb2 = mcb * Y * wLow;
    double cr2 = mcr * Y * wLow;
    double sr = std::max(Y + kOutCb[0] * cb2 + kOutCr[0] * cr2, 0.0);
    double sg = std::max(Y + kOutCb[1] * cb2 + kOutCr[1] * cr2, 0.0);
    double sb = std::max(Y + kOutCb[2] * cb2 + kOutCr[2] * cr2, 0.0);

    double yS = kKr * sr + kKg * sg + kKb * sb;
    if (yS <= 1e-12) return {0.0, 0.0, 0.0};

    if (hdrEdr) {
        double lBase = linearToLstar(std::min(yS, 1.0));
        constexpr double lMid = 0.4949610758272219;
        double lHdr = std::clamp(lBase + double(p.midContrast) * (lBase * (1.0 - lBase)) * std::tanh((lBase - lMid) / 0.25), 0.0, 1.0);
        double yBase = lstarToLinear(lHdr);
        double yHdr = yS <= 1.0 ? yBase : (1.0 + 5.0 * (yS - 1.0) / (5.0 + (yS - 1.0)));
        double rat = yHdr / yS;
        return {sr * rat, sg * rat, sb * rat};
    }

    double yT = gradation1D(yS, double(p.midContrast), double(p.diffuseWhite));
    double rat = yT / yS;
    double lr = sr * rat, lg = sg * rat, lb = sb * rat;

    if (p.hiPerChMix > 0.0f && yS > 0.50) {
        double ht = std::clamp((yS - 0.50) / 1.10, 0.0, 1.0);
        double hw = ht * ht * (3.0 - 2.0 * ht) * double(p.hiPerChMix);
        double pr = gradation1D(sr, double(p.midContrast), double(p.diffuseWhite));
        double pg = gradation1D(sg, double(p.midContrast), double(p.diffuseWhite));
        double pb = gradation1D(sb, double(p.midContrast), double(p.diffuseWhite));
        return {
            lr * (1.0 - hw) + pr * hw,
            lg * (1.0 - hw) + pg * hw,
            lb * (1.0 - hw) + pb * hw,
        };
    }
    return {lr, lg, lb};
}

} // namespace fc::natural
