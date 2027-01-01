#pragma once
#include "Bridge.h"
#include "ThreadPool.hpp"
#include "../../../filmcomputer/NaturalColor.hpp"
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

namespace pad {
using namespace std;
using V = array<double,3>;
using Bias = array<double,2>;
using Knobs = array<double,4>;
using Spectrum = array<V,81>;
using Texel = float __attribute__((ext_vector_type(4)));
constexpr double logTwo = 0.3010299956639812;
constexpr int tableSize = 38 * 38;
constexpr int lampSize = 33 * 33 * 33;

struct Reader {
    ifstream input;
    Reader(const char *path): input(path, ios::binary) {
        input.exceptions(ios::failbit | ios::badbit);
    }
    template<class T> void read(T &v) { input.read(reinterpret_cast<char*>(&v),sizeof(v)); }
    template<class T> void read(vector<T> &v, int n) {
        v.resize(n);
        input.read(reinterpret_cast<char*>(v.data()),sizeof(T)*n);
    }
    int integer() { int i; read(i); return i; }
};

struct Layer {
    vector<double> x, coeff;
    double dye[3][81];
    void load(Reader &r) {
        int n = r.integer();
        if (n < 2 || n > 2048) throw runtime_error("Invalid development curve");
        r.read(x,n);
        r.read(coeff,12*(n-1));
        r.read(dye);
    }
    V develop(V h) const {
        int n = int(x.size())-1;
        for (int c=0;c<3;c++) {
            double val = clamp(h[c],x.front(),x.back());
            int i = int(upper_bound(x.begin(),x.end()-1,val)-x.begin())-1;
            double t = val-x[i];
            const double *p = &coeff[c*4*n+i];
            h[c] = ((p[0]*t+p[n])*t+p[2*n])*t+p[3*n];
        }
        return h;
    }
    V transmit(V d, const Spectrum &weights) const {
        V result{};
        for (int i=0;i<81;i++) {
            double t = exp(-log(10.)*(d[0]*dye[0][i]+d[1]*dye[1][i]+d[2]*dye[2][i]));
            for (int c=0;c<3;c++) result[c] += weights[i][c]*t;
        }
        return result;
    }
};

struct Optics {
    V scatter,tail,fraction,inhibition,energy;
    double back,local,grain,rms,correlation;
};
struct Material {
    int paper,slide,grid,neutral,hasOneLight = 0,hasSpectralHalation = 0,isScanner = 0;
    vector<float> naturalLut;
    fc::natural::Params naturalParams{};
    int hasFidelity = 0, useAsymDir = 0, useTwoPopGrain = 0;
    int acutanceMode = 0, lensGlass = 0, devProcess = 0, sceneLight = 0;
    int outputSpace = 0;
    int burnActive = 0;
    float enlargerBurn[10]{};
    double bwPolymax[4][65]{};
    double bwWratten[4][81]{};
    double bwGrade = 2.0;
    int bwTone = 0;
    int bwSplitActive = 0;
    double bwSplitSoft = 0.0, bwSplitHard = 0.0;
    double edrHeadroom = 1.0, edrOffsetDelta = 0.0;
    float baseMatrix[9]{};
    V baseScreen[3]{};
    bool hasCustomLightboxMat = false;
    float customLightboxMat[9]{};
    static uint64_t nextOptLabRev() {
        static std::atomic<uint64_t> counter{1};
        return counter.fetch_add(1, std::memory_order_relaxed);
    }
    uint64_t optLabRev = nextOptLabRev();
    int optLabOneLight = 0, optLabHasSceneWB = 0;
    double optLabSceneWB[3]{};
    vector<float> vgField;
    int vgW = 0, vgH = 0;
    double baseStrength = 0.;
    double dirK[3][3]{};
    double tpPLo[3]{}, tpPHi[3]{}, tpCalGain[3]{};
    double tpSigmaFine = 0., tpSigmaCoarse = 0., tpRhoFine = 0., tpRhoCoarse = 0., tpSkewMax = 0.1;
    double tpVBase = 1., tpVFine = 1., tpVCoarse = 1.;
    double scanUnmix[3][3]{}, scanUnmixAsym[3][3]{}, scanMatrix[3][3]{}, scanStrength = 0., scanKHill = 1.;
    vector<double> tirWeights, tirSigmas;
    double plateSigma = 0, halSliderRef = 1.0;
    V halRatios{};
    double halWeightTir[3][81]{}, halWeightPlate[3][81]{};
    vector<vector<Texel>> halTir, halPlate;
    Bias neutralBias[3],correction[3],filters[81],oneLightFilters[81],asymFilters[81],biasMat[3];
    V screen[3],displayY,recY,offsets,greyPaper{};
    double strength,timingFraction = 0.;
    Spectrum view,lamp,oneLightLamp,asymLamp,lightBase,basis;
    Layer film,support;
    shared_ptr<vector<double>> transmission;
    vector<V> spectral[3];
    Optics optic;
    vector<Texel> table,display,fine,light;
    vector<vector<Texel>> filtered;
    const vector<Texel>& exposure(int index) const {
        return index ? filtered.at(index-1) : table;
    }
    vector<float> filmCurve,paperCurve;
    float finv[3],pinv[3],matrix[9],slideScan[9]{};
    Bias cached{};

    // Clean baseline snapshots for lossless Optical Lab toggling/rebuilds
    V baseOffsets{};
    Optics baseOptic{};
    Spectrum baseLamp{};
    Bias baseFilters[81]{};
    double baseScanUnmix[3][3]{};
    vector<Texel> baseTable;
    vector<vector<Texel>> baseFiltered;
    vector<vector<Texel>> baseHalTir, baseHalPlate;
    double baseTpPLo[3]{}, baseTpPHi[3]{}, baseTpCalGain[3]{};
    double baseTpSigmaFine = 0., baseTpSigmaCoarse = 0., baseTpRhoFine = 0., baseTpRhoCoarse = 0.;
    bool hasBaseSnapshot = false;

    double fmax[3]{}, pmax[3]{}, srgbToXyz[3][3]{};
    streamoff draftOffset = 0;

    template<class Fn> static void parallelWork(int n, int chunk, Fn fn) {
        pad::parallelFor(n, chunk, fn);
    }

    void buildTransmission() {
        transmission = make_shared<vector<double>>(lampSize * 81);
        constexpr int n = 33;
        vector<array<double, 81>> terms(3 * n);
        for (int c = 0; c < 3; c++)
            for (int i = 0; i < n; i++)
                for (int j = 0; j < 81; j++)
                    terms[c * n + i][j] = pow(10.0, -film.dye[c][j] * fmax[c] * i / double(n - 1));
        double *trans = transmission->data();
        parallelWork(lampSize, 1024, [&](int first, int last) {
            for (int i = first; i < last; i++) {
                const auto &a = terms[i / (n * n)];
                const auto &b = terms[n + (i / n) % n];
                const auto &d = terms[2 * n + i % n];
                double *dst = &trans[i * 81];
                for (int j = 0; j < 81; j++) dst[j] = a[j] * b[j] * d[j];
            }
        });
    }

    V bwBarytaRgb(double dSilver, int tone) const {
        const double g = clamp(dSilver, 0.0, 2.30);
        V rgb{};
        double warmW = 0.0, selW = 0.0, dEff = g, selMul = 0.0;
        if (tone == 1) {
            double z = (g - 0.52) / 0.52;
            warmW = exp(-0.5 * z * z) * min(g / 0.20, 1.0);
        } else if (tone == 2) {
            double z = (g - 0.50) / 0.44;
            warmW = exp(-0.5 * z * z) * min(g / 0.16, 1.0);
            selW = 0.5 * (1.0 + tanh((g - 1.24) / 0.30));
            double dBoost = 0.12 * selW * clamp((g - 1.05) / 1.10, 0.0, 1.0);
            dEff = g + dBoost;
            selMul = 0.115 * selW * min(g / 1.20, 1.0);
        }
        for (int j = 0; j < 81; j++) {
            const double wl = 380.0 + 5.0 * j;
            const double bAbs = 0.5 * (1.0 - tanh((wl - 475.0) / 45.0));
            const double zg = (wl - 542.0) / 40.0;
            const double gAbs = exp(-0.5 * zg * zg);
            const double rAbs = 0.5 * (1.0 + tanh((wl - 600.0) / 48.0));
            double dSpec = 0.0;
            if (tone == 1) {
                double baseD = 0.033 + 0.044 * bAbs + 0.011 * gAbs;
                dSpec = baseD
                    + g * (1.0 + 0.018 * bAbs + 0.006 * gAbs - 0.008 * rAbs)
                    + (0.042 * warmW) * (bAbs + 0.22 * gAbs);
            } else if (tone == 2) {
                double baseD = 0.033 + 0.044 * bAbs + 0.010 * gAbs;
                dSpec = baseD
                    + dEff
                    + (0.048 * warmW) * (bAbs + 0.20 * gAbs)
                    + selMul * (0.98 * gAbs + 0.92 * rAbs - 0.64 * bAbs);
                if (dSpec < baseD) dSpec = baseD;
            } else {
                double baseD = 0.036 + 0.008 * bAbs + 0.002 * gAbs;
                dSpec = baseD + g * (1.0 + 0.004 * bAbs);
            }
            const double refl = pow(10.0, -dSpec);
            for (int c = 0; c < 3; c++) rgb[c] += refl * view[j][c];
        }
        for (int c = 0; c < 3; c++) rgb[c] = max(rgb[c], 1e-6);
        return rgb;
    }

    double evalBWPolymax(int idx, double x) const {
        constexpr double lo = -1.60, hi = 1.60;
        const double pos = clamp((x - lo) / (hi - lo), 0.0, 1.0) * 64.0;
        const int i0 = min(63, int(pos));
        const double t = pos - double(i0);
        return bwPolymax[idx][i0] + (bwPolymax[idx][i0 + 1] - bwPolymax[idx][i0]) * t;
    }

    double bwGradeSilver(double x, double grade) const {
        const double g = clamp(grade, 0.0, 5.0);
        if (g < 1.0) {
            const double sc = 1.0 / (1.0 + 0.35 * (1.0 - g));
            return clamp(evalBWPolymax(0, x * sc), 0.0, 2.15);
        }
        if (g <= 4.0) {
            const int i0 = min(2, int(floor(g - 1.0)));
            const double a = (g - 1.0) - double(i0);
            return clamp((1.0 - a) * evalBWPolymax(i0, x) + a * evalBWPolymax(i0 + 1, x), 0.0, 2.15);
        }
        const double sc = 1.0 + 0.35 * (g - 4.0);
        return clamp(evalBWPolymax(3, x * sc), 0.0, 2.15);
    }

    double bwSplitSilver(double x, double softEV, double hardEV) const {
        const double f0 = bwGradeSilver(x + logTwo * softEV, 0.0) / 2.15;
        const double f5 = bwGradeSilver(x + logTwo * hardEV, 5.0) / 2.15;
        return clamp(2.15 * (1.0 - (1.0 - f0) * (1.0 - f5)), 0.0, 2.15);
    }

    double bwPaperSilver(double x) const {
        return bwSplitActive ? bwSplitSilver(x, bwSplitSoft, bwSplitHard) : bwGradeSilver(x, bwGrade);
    }

    void buildDisplay(int n, vector<Texel> &target) const {
        target.resize(n * n * n);
        if (isScanner == 3) {
            parallelWork(n * n * n, 4096, [&](int first, int last) {
                for (int i = first; i < last; i++) {
                    double d0 = pmax[0] * (i / (n * n)) / double(n - 1);
                    double d1 = pmax[1] * ((i / n) % n) / double(n - 1);
                    double d2 = pmax[2] * (i % n) / double(n - 1);
                    V rgb = bwBarytaRgb((d0 + d1 + d2) / 3.0, bwTone);
                    Texel t{};
                    for (int c = 0; c < 3; c++) {
                        double v = srgbToXyz[c][0] * rgb[0] + srgbToXyz[c][1] * rgb[1] + srgbToXyz[c][2] * rgb[2];
                        t[c] = float(log2(max(v, 1e-12)));
                    }
                    target[i] = t;
                }
            });
            return;
        }
        if (isScanner) {
            parallelWork(n * n * n, 4096, [&](int first, int last) {
                for (int i = first; i < last; i++) {
                    double e0 = -2.2 + 4.4 * (i / (n * n)) / double(n - 1);
                    double e1 = -2.2 + 4.4 * ((i / n) % n) / double(n - 1);
                    double e2 = -2.2 + 4.4 * (i % n) / double(n - 1);
                    V rgb = scanEval({e0, e1, e2});
                    Texel t{};
                    for (int c = 0; c < 3; c++) {
                        double v = srgbToXyz[c][0] * rgb[0] + srgbToXyz[c][1] * rgb[1] + srgbToXyz[c][2] * rgb[2];
                        t[c] = float(log2(max(v, 1e-12)));
                    }
                    target[i] = t;
                }
            });
            return;
        }
        const Layer &sup = paper ? support : film;
        Spectrum obs{};
        for (int j = 0; j < 81; j++)
            for (int c = 0; c < 3; c++)
                obs[j][c] = view[j][0] * srgbToXyz[c][0] + view[j][1] * srgbToXyz[c][1] + view[j][2] * srgbToXyz[c][2];
        vector<array<double, 81>> terms(3 * n);
        for (int c = 0; c < 3; c++)
            for (int i = 0; i < n; i++)
                for (int j = 0; j < 81; j++)
                    terms[c * n + i][j] = pow(10.0, -sup.dye[c][j] * pmax[c] * i / double(n - 1));
        parallelWork(n * n * n, 4096, [&](int first, int last) {
            for (int i = first; i < last; i++) {
                const auto &a = terms[i / (n * n)];
                const auto &b = terms[n + (i / n) % n];
                const auto &d = terms[2 * n + i % n];
                V xyz{};
                for (int j = 0; j < 81; j++) {
                    double tr = a[j] * b[j] * d[j];
                    for (int c = 0; c < 3; c++) xyz[c] += obs[j][c] * tr;
                }
                target[i] = Texel{float(log2(xyz[0])), float(log2(xyz[1])), float(log2(xyz[2])), 0.f};
            }
        });
    }

    static void devSpec(int devProc, bool isPaper, double gamma[3], double &evShift, double shCross[3],
                        double &grainUmScale, double &grainRmsScale, double &grainCorrDelta) {
        gamma[0] = gamma[1] = gamma[2] = 1.0;
        evShift = 0.0;
        shCross[0] = shCross[1] = shCross[2] = 0.0;
        grainUmScale = 1.0; grainRmsScale = 1.0; grainCorrDelta = 0.0;
        if (devProc == -1) {
            gamma[0] = gamma[1] = gamma[2] = 0.78;
            evShift = isPaper ? 1.0 : 0.0;
        } else if (devProc == 1) {
            if (isPaper) { gamma[0] = 1.21; gamma[1] = 1.19; gamma[2] = 1.24; evShift = -0.35; shCross[1] = 0.024; shCross[2] = -0.014; }
            else { gamma[0] = 1.18; gamma[1] = 1.18; gamma[2] = 1.21; }
            grainUmScale = 1.143; grainRmsScale = 1.113; grainCorrDelta = 0.04;
        } else if (devProc == 2) {
            if (isPaper) { gamma[0] = 1.36; gamma[1] = 1.33; gamma[2] = 1.40; evShift = -0.70; shCross[1] = 0.048; shCross[2] = -0.028; }
            else { gamma[0] = 1.34; gamma[1] = 1.34; gamma[2] = 1.39; }
            grainUmScale = 1.310; grainRmsScale = 1.208; grainCorrDelta = 0.08;
        }
    }

    static V developWithDev(const Layer &layer, V h, int devProc, bool isPaper, const V &baseOff) {
        V d = layer.develop(h);
        if (devProc == 0) return d;
        double g[3], evShift, shCross[3], gu, gr, gc;
        devSpec(devProc, isPaper, g, evShift, shCross, gu, gr, gc);
        if (isPaper) {
            if (devProc == -1) {
                for (int c = 0; c < 3; c++) d[c] = max(0.0, d[c] * g[c]);
            } else {
                V dMin = layer.develop({layer.x.front(), layer.x.front(), layer.x.front()});
                for (int c = 0; c < 3; c++) {
                    double arg = clamp((h[c] - (baseOff[c] - 0.30)) / 0.15, -40.0, 40.0);
                    double wSh = 1.0 / (1.0 + exp(arg));
                    d[c] = max(0.0, dMin[c] + g[c] * max(0.0, d[c] - dMin[c]) + shCross[c] * wSh);
                }
            }
        } else {
            V dMid = layer.develop(baseOff);
            for (int c = 0; c < 3; c++) d[c] = max(0.0, dMid[c] + g[c] * (d[c] - dMid[c]));
        }
        return d;
    }

    static void buildCurveWithDev(const Layer &layer, int devProc, bool isPaper, const V &baseOff,
                                  vector<float> &curve, double maxOut[3], float invOut[3]) {
        curve.resize(3 * 16385);
        double mx[3] = {-1e300, -1e300, -1e300};
        for (int i = 0; i <= 16384; i++) {
            double x = -3.0 + 7.0 * i / 16384.0;
            V d = developWithDev(layer, {x, x, x}, devProc, isPaper, baseOff);
            for (int c = 0; c < 3; c++) {
                curve[c * 16385 + i] = float(d[c]);
                mx[c] = max(mx[c], d[c]);
            }
        }
        for (int c = 0; c < 3; c++) {
            maxOut[c] = max(mx[c], 1e-6);
            invOut[c] = float(1.0 / maxOut[c]);
        }
    }

    static void buildCurve(const Layer &layer, vector<float> &curve, double maxOut[3], float invOut[3]) {
        buildCurveWithDev(layer, 0, false, {0., 0., 0.}, curve, maxOut, invOut);
    }

    explicit Material(const char *path, int oneLight = 0, const double *sceneWB = nullptr,
                      const char *paperCode = nullptr, int asymDir = 0, int twoPopGrain = 0) {
        Reader r(path);
        if (r.integer()!=0x4643500B) throw runtime_error("Material schema");
        paper=r.integer(); slide=r.integer(); grid=r.integer(); neutral=r.integer();
        if (grid!=33 && grid!=49 && grid!=81) throw runtime_error("Material grid");
        r.read(neutralBias); r.read(screen); r.read(displayY); r.read(recY);
        copy_n(screen, 3, baseScreen);
        if (neutral == 2) {
            r.read(naturalLut, fc::natural::kLutFloats);
            float np[9]{};
            r.read(np);
            naturalParams.cbMin = np[0]; naturalParams.cbMax = np[1];
            naturalParams.crMin = np[2]; naturalParams.crMax = np[3];
            naturalParams.desatLimit = np[4]; naturalParams.desatStrength = np[5];
            naturalParams.midContrast = np[6]; naturalParams.diffuseWhite = np[7];
            naturalParams.hiPerChMix = np[8];
            return;
        }
        if (neutral) return;
        r.read(offsets); r.read(strength); baseStrength = strength; r.read(correction); r.read(view);
        film.load(r);
        if (paper) {
            int outCount = r.integer();
            if (outCount < 1 || outCount > 16) throw runtime_error("Material outputs");
            bool matched = false;
            bool wantDefault = !paperCode || !paperCode[0];
            for (int k = 0; k < outCount; k++) {
                int nameLen = r.integer();
                if (nameLen < 1 || nameLen > 64) throw runtime_error("Material output code");
                string code(nameLen, '\0');
                r.input.read(code.data(), nameLen);
                int oGrid = r.integer();
                if (oGrid != 33 && oGrid != 49 && oGrid != 81) throw runtime_error("Material output grid");
                Bias oCorr[3];
                Spectrum oView, oLamp, oOlLamp{}, oAsymLamp{}, oLightBase{}, oBasis{};
                Bias oFilters[81], oOlFilters[81]{}, oAsymFilters[81]{}, oBiasMat[3]{};
                V oGrey{};
                double oTiming = 0.;
                Layer oSupport;
                r.read(oCorr); r.read(oView);
                oSupport.load(r);
                r.read(oLamp); r.read(oFilters);
                int oHasOL = r.integer();
                if (oHasOL) {
                    r.read(oOlLamp); r.read(oOlFilters);
                    r.read(oLightBase); r.read(oBasis); r.read(oGrey);
                    r.read(oTiming); r.read(oBiasMat);
                    r.read(oAsymLamp); r.read(oAsymFilters);
                }
                int oIsScanner = r.integer();
                double oUnmix[3][3]{}, oUnmixAsym[3][3]{}, oMatrix[3][3]{}, oStrength = 0., oKHill = 1.;
                double oBwPolymax[4][65]{};
                double oBwWratten[4][81]{};
                if (oIsScanner == 3) {
                    r.read(oBwPolymax);
                    r.read(oBwWratten);
                } else if (oIsScanner) {
                    r.read(oUnmix); r.read(oMatrix); r.read(oStrength); r.read(oKHill);
                    r.read(oUnmixAsym);
                }
                if ((wantDefault && k == 0) || (!wantDefault && code == paperCode)) {
                    grid = oGrid;
                    copy_n(oCorr, 3, correction);
                    view = oView;
                    support = std::move(oSupport);
                    lamp = oLamp;
                    copy_n(oFilters, 81, filters);
                    hasOneLight = oHasOL;
                    if (oHasOL) {
                        oneLightLamp = oOlLamp;
                        copy_n(oOlFilters, 81, oneLightFilters);
                        asymLamp = oAsymLamp;
                        copy_n(oAsymFilters, 81, asymFilters);
                        lightBase = oLightBase;
                        basis = oBasis;
                        greyPaper = oGrey;
                        timingFraction = oTiming;
                        copy_n(oBiasMat, 3, biasMat);
                        if (oneLight) {
                            lamp = oneLightLamp;
                            copy_n(oneLightFilters, 81, filters);
                        }
                    }
                    isScanner = oIsScanner;
                    if (oIsScanner == 3) {
                        memcpy(bwPolymax, oBwPolymax, sizeof(bwPolymax));
                        memcpy(bwWratten, oBwWratten, sizeof(bwWratten));
                    } else if (oIsScanner) {
                        memcpy(scanUnmix, oUnmix, sizeof(scanUnmix));
                        memcpy(scanUnmixAsym, oUnmixAsym, sizeof(scanUnmixAsym));
                        memcpy(scanMatrix, oMatrix, sizeof(scanMatrix));
                        scanStrength = oStrength;
                        scanKHill = oKHill;
                    }
                    matched = true;
                }
            }
            if (!matched) throw runtime_error("Unknown paper output");
        }
        for (auto &s:spectral) r.read(s,tableSize);
        r.read(optic);
        r.read(table,tableSize);
        r.read(matrix);
        copy_n(matrix, 9, baseMatrix);
        if (slide) copy_n(matrix, 9, slideScan);
        r.read(srgbToXyz);
        int count=r.integer();
        if (count<1 || count>64) throw runtime_error("Lens catalog");
        filtered.resize(count);
        for (auto &t:filtered) r.read(t,tableSize);
        hasSpectralHalation = r.integer();
        if (hasSpectralHalation) {
            int tirCount = r.integer();
            if (tirCount < 1 || tirCount > 32) throw runtime_error("Material halation");
            r.read(tirWeights, tirCount); r.read(tirSigmas, tirCount);
            r.read(plateSigma); r.read(halSliderRef); r.read(halRatios);
            r.read(halWeightTir); r.read(halWeightPlate);
            halTir.resize(count + 1);
            halPlate.resize(count + 1);
            for (int k = 0; k <= count; k++) {
                r.read(halTir[k], tableSize);
                r.read(halPlate[k], tableSize);
            }
        }
        hasFidelity = r.integer();
        if (hasFidelity) {
            r.read(dirK);
            r.read(tpPLo); r.read(tpPHi); r.read(tpCalGain);
            r.read(tpSigmaFine); r.read(tpSigmaCoarse);
            r.read(tpRhoFine); r.read(tpRhoCoarse); r.read(tpSkewMax);
            r.read(tpVBase); r.read(tpVFine); r.read(tpVCoarse);
        }
        useAsymDir = (asymDir && hasFidelity) ? 1 : 0;
        useTwoPopGrain = (twoPopGrain && hasFidelity) ? 1 : 0;
        if (useAsymDir) {
            if (hasOneLight && !oneLight) {
                lamp = asymLamp;
                copy_n(asymFilters, 81, filters);
            }
            if (isScanner) {
                memcpy(scanUnmix, scanUnmixAsym, sizeof(scanUnmix));
                scanStrength = 0.0;
            }
        }
        draftOffset = r.input.tellg();
        optLabOneLight = oneLight ? 1 : 0;
        buildCurve(film, filmCurve, fmax, finv);
        if (paper) {
            buildCurve(support, paperCurve, pmax, pinv);
            buildTransmission();
        } else {
            paperCurve = filmCurve;
            copy_n(fmax, 3, pmax);
            copy_n(finv, 3, pinv);
        }
        buildDisplay(grid, display);
        if (grid != 81 && isScanner != 3) buildDisplay(81, fine);
        captureBaseSnapshot();
        if (!oneLight && sceneWB && hasOneLight) applyLabTiming(sceneWB);
    }

    void captureBaseSnapshot() {
        baseOffsets = offsets;
        baseOptic = optic;
        baseLamp = lamp;
        copy_n(filters, 81, baseFilters);
        memcpy(baseScanUnmix, scanUnmix, sizeof(baseScanUnmix));
        baseTable = table;
        baseFiltered = filtered;
        baseHalTir = halTir;
        baseHalPlate = halPlate;
        copy_n(tpPLo, 3, baseTpPLo);
        copy_n(tpPHi, 3, baseTpPHi);
        copy_n(tpCalGain, 3, baseTpCalGain);
        baseTpSigmaFine = tpSigmaFine;
        baseTpSigmaCoarse = tpSigmaCoarse;
        baseTpRhoFine = tpRhoFine;
        baseTpRhoCoarse = tpRhoCoarse;
        hasBaseSnapshot = true;
    }

    static double v48Analytic(double sigmaUm) {
        if (sigmaUm <= 1e-6) return 1.0;
        // Exact 16-pt Gauss-Legendre on [0, 2R] matching negative_fidelity.v48_analytic
        static constexpr double kNodes[8] = {
            0.09501250983763744, 0.28160355077925891, 0.45801677765722739, 0.61787624440264375,
            0.75540440835500303, 0.86563120238783174, 0.94457502307323258, 0.98940093499164993
        };
        static constexpr double kWeights[8] = {
            0.18945061045506850, 0.18260341504492359, 0.16915651939500254, 0.14959598881657673,
            0.12462897125553387, 0.09515851168249278, 0.06225352393864789, 0.02715245941175409
        };
        constexpr double R = 24.0;
        constexpr double pi = 3.14159265358979323846;
        auto eval = [&](double r) {
            double u = r / (2.0 * R);
            if (u >= 1.0) return 0.0;
            double overlap = (2.0 / pi) * (acos(u) - u * sqrt(max(0.0, 1.0 - u * u)));
            return (2.0 * r / (R * R)) * overlap * exp(-r * r / (4.0 * sigmaUm * sigmaUm));
        };
        double sum = 0.0;
        for (int i = 0; i < 8; i++) {
            double a = R * (1.0 - kNodes[i]);
            double b = R * (1.0 + kNodes[i]);
            sum += kWeights[i] * (eval(a) + eval(b));
        }
        return R * sum;
    }

    void retimeEnlargerForDev(const double g[3]) {
        if (!paper) return;
        V cBase = film.develop(baseOffsets);
        V cNew = developWithDev(film, offsets, devProcess, true, baseOffsets);
        double tBase[81], tNew[81];
        for (int j = 0; j < 81; j++) {
            tBase[j] = exp(-log(10.0) * (cBase[0] * film.dye[0][j] + cBase[1] * film.dye[1][j] + cBase[2] * film.dye[2][j]));
            tNew[j] = exp(-log(10.0) * (cNew[0] * film.dye[0][j] + cNew[1] * film.dye[1][j] + cNew[2] * film.dye[2][j]));
        }
        V greyExact{};
        for (int c = 0; c < 3; c++) {
            double s = 0.0;
            for (int j = 0; j < 81; j++) s += tBase[j] * baseLamp[j][c];
            greyExact[c] = log10(max(s, 1e-30));
        }
        if (isScanner == 3) {
            double gain = pow(10.0, cNew[0] - cBase[0]);
            for (int j = 0; j < 81; j++)
                for (int c = 0; c < 3; c++) lamp[j][c] = baseLamp[j][c] * gain;
            return;
        }
        if (isScanner) {
            for (int c = 0; c < 3; c++) {
                double sNew = 0.0;
                for (int j = 0; j < 81; j++) sNew += tNew[j] * baseLamp[j][c];
                double gain = pow(10.0, greyExact[c] - log10(max(sNew, 1e-30)));
                for (int j = 0; j < 81; j++) lamp[j][c] = baseLamp[j][c] * gain;
                for (int r = 0; r < 3; r++) scanUnmix[r][c] = baseScanUnmix[r][c] / max(g[c], 0.2);
            }
            return;
        }
        // Universal enlarger subtractive filter basis (656/547/445 nm Gaussians)
        double filtBasis[81][3];
        for (int j = 0; j < 81; j++) {
            double wl = 380.0 + 5.0 * j;
            auto ga = [&](double mu, double sig) { double z = (wl - mu) / sig; return exp(-0.5 * z * z); };
            double b0 = ga(656.0, 47.0), b1 = ga(547.0, 43.0), b2 = ga(445.0, 42.0);
            double s = b0 + b1 + b2;
            filtBasis[j][0] = b0 / s; filtBasis[j][1] = b1 / s; filtBasis[j][2] = b2 / s;
        }
        auto exposeRel = [&](const double db[3]) {
            V sum{};
            for (int j = 0; j < 81; j++) {
                double w = tNew[j] * pow(10.0, filtBasis[j][0] * db[0] + filtBasis[j][1] * db[1] + filtBasis[j][2] * db[2]);
                for (int c = 0; c < 3; c++) sum[c] += w * baseLamp[j][c];
            }
            for (int c = 0; c < 3; c++) sum[c] = log10(max(sum[c], 1e-30));
            return sum;
        };
        double db[3] = {0.0, 0.0, 0.0};
        for (int iter = 0; iter < 24; iter++) {
            V cur = exposeRel(db);
            double rhs[3], err = 0.0;
            for (int c = 0; c < 3; c++) { rhs[c] = greyExact[c] - cur[c]; err = max(err, fabs(rhs[c])); }
            if (err < 1e-12) break;
            double J[3][3];
            for (int col = 0; col < 3; col++) {
                double dp[3] = {db[0], db[1], db[2]}; dp[col] += 1e-6;
                V rp = exposeRel(dp);
                for (int c = 0; c < 3; c++) J[c][col] = (rp[c] - cur[c]) / 1e-6;
            }
            double step[3];
            if (!solve3(J, rhs, step)) break;
            double alpha = 1.0;
            for (int ls = 0; ls < 10; ls++) {
                double bt[3] = {db[0] + alpha * step[0], db[1] + alpha * step[1], db[2] + alpha * step[2]};
                V rt = exposeRel(bt);
                double et = 0.0;
                for (int c = 0; c < 3; c++) et = max(et, fabs(greyExact[c] - rt[c]));
                if (et < err || alpha < 1e-4) { copy_n(bt, 3, db); break; }
                alpha *= 0.5;
            }
        }
        for (int j = 0; j < 81; j++) {
            double mult = pow(10.0, filtBasis[j][0] * db[0] + filtBasis[j][1] * db[1] + filtBasis[j][2] * db[2]);
            for (int c = 0; c < 3; c++) lamp[j][c] = baseLamp[j][c] * mult;
        }
        // Re-solve 2-axis warmth/tint filter tangent around new neutral gray
        static constexpr double kBiasMat[3][2] = {{0.5, 1.0 / 3.0}, {0.0, -2.0 / 3.0}, {-0.5, 1.0 / 3.0}};
        auto viewAt = [&](const double d[3]) {
            double bd[3] = {db[0] + d[0], db[1] + d[1], db[2] + d[2]};
            V s = support.transmit(support.develop(exposeRel(bd)), view);
            return V{log2(max(s[0], 1e-30)), log2(max(s[1], 1e-30)), log2(max(s[2], 1e-30))};
        };
        double T[3][3];
        for (int col = 0; col < 3; col++) {
            double dp[3] = {0, 0, 0}, dm[3] = {0, 0, 0}; dp[col] = 0.001; dm[col] = -0.001;
            V vp = viewAt(dp), vm = viewAt(dm);
            for (int c = 0; c < 3; c++) T[c][col] = (vp[c] - vm[c]) / 0.002;
        }
        double col0[3] = {kBiasMat[0][0], kBiasMat[1][0], kBiasMat[2][0]};
        double col1[3] = {kBiasMat[0][1], kBiasMat[1][1], kBiasMat[2][1]};
        double s0[3], s1[3];
        if (solve3(T, col0, s0) && solve3(T, col1, s1)) {
            for (int j = 0; j < 81; j++) {
                filters[j][0] = filtBasis[j][0] * s0[0] + filtBasis[j][1] * s0[1] + filtBasis[j][2] * s0[2];
                filters[j][1] = filtBasis[j][0] * s1[0] + filtBasis[j][1] * s1[1] + filtBasis[j][2] * s1[2];
            }
        }
    }

    bool rebuildExposureForLight(const char *fcpPath, int lightCode) {
        if (!fcpPath || !*fcpPath || lightCode < 1 || lightCode > 4) return false;
        Reader r(fcpPath);
        r.input.seekg(draftOffset);
        array<double, 81> sens[3];
        r.read(sens);
        string pstr(fcpPath);
        size_t slash = pstr.find_last_of("/\\");
        string sharedPath = (slash == string::npos ? string("shared.fcp") : pstr.substr(0, slash + 1) + "shared.fcp");
        Reader sh(sharedPath.c_str());
        int magic = sh.integer();
        if (magic != 0x46435332) return false;
        // Skip D55 mesh (38*38*81 doubles) + D55 white (81 doubles)
        sh.input.seekg(streamoff(sizeof(double) * (size_t(tableSize) * 81 + 81)), ios::cur);
        int fCount = sh.integer();
        if (size_t(fCount) != baseFiltered.size()) return false;
        vector<array<double, 81>> filtCurves;
        sh.read(filtCurves, fCount);
        if (isScanner == 3) {
            for (int w = 0; w < 4 && int(filtCurves.size()) < int(filtered.size()); w++) {
                array<double, 81> wc{};
                copy_n(bwWratten[w], 81, wc.data());
                filtCurves.push_back(wc);
            }
            fCount = min(int(filtCurves.size()), int(filtered.size()));
        }
        int lightCount = sh.integer();
        if (lightCode > lightCount) return false;
        // Skip earlier illuminants: each stores spd[81] (double) + mesh[tableSize][81] (float)
        const streamoff entryBytes = streamoff(sizeof(double) * 81 + sizeof(float) * size_t(tableSize) * 81);
        if (lightCode > 1) sh.input.seekg(entryBytes * (lightCode - 1), ios::cur);
        array<double, 81> spd{};
        sh.read(spd);
        vector<float> lmesh(size_t(tableSize) * 81);
        sh.input.read(reinterpret_cast<char *>(lmesh.data()), streamsize(lmesh.size() * sizeof(float)));

        double denom0[3]{};
        for (int c = 0; c < 3; c++) {
            double s = 0.0;
            for (int j = 0; j < 81; j++) s += spd[j] * sens[c][j];
            denom0[c] = max(s, 1e-30);
        }
        vector<array<double, 3>> denomF(fCount);
        for (int k = 0; k < fCount; k++) {
            for (int c = 0; c < 3; c++) {
                double s = 0.0;
                for (int j = 0; j < 81; j++) s += spd[j] * filtCurves[k][j] * sens[c][j];
                denomF[k][c] = max(s, 1e-30);
            }
        }
        parallelWork(tableSize, 128, [&](int first, int last) {
            for (int i = first; i < last; i++) {
                const float *mRow = &lmesh[size_t(i) * 81];
                Texel t0{};
                for (int c = 0; c < 3; c++) {
                    double acc = 0.0;
                    for (int j = 0; j < 81; j++) acc += double(mRow[j]) * spd[j] * sens[c][j];
                    t0[c] = float(acc / denom0[c]);
                }
                table[i] = t0;
                for (int k = 0; k < fCount; k++) {
                    Texel tf{};
                    for (int c = 0; c < 3; c++) {
                        double acc = 0.0;
                        for (int j = 0; j < 81; j++) acc += double(mRow[j]) * spd[j] * filtCurves[k][j] * sens[c][j];
                        tf[c] = float(acc / denomF[k][c]);
                    }
                    filtered[k][i] = tf;
                }
                if (hasSpectralHalation) {
                    Texel ht0{}, hp0{};
                    for (int c = 0; c < 3; c++) {
                        double at = 0.0, ap = 0.0;
                        for (int j = 0; j < 81; j++) {
                            double w = double(mRow[j]) * spd[j] * sens[c][j];
                            at += w * halWeightTir[c][j];
                            ap += w * halWeightPlate[c][j];
                        }
                        ht0[c] = float(at / denom0[c]);
                        hp0[c] = float(ap / denom0[c]);
                    }
                    halTir[0][i] = ht0; halPlate[0][i] = hp0;
                    for (int k = 0; k < fCount; k++) {
                        Texel htf{}, hpf{};
                        for (int c = 0; c < 3; c++) {
                            double at = 0.0, ap = 0.0;
                            for (int j = 0; j < 81; j++) {
                                double w = double(mRow[j]) * spd[j] * filtCurves[k][j] * sens[c][j];
                                at += w * halWeightTir[c][j];
                                ap += w * halWeightPlate[c][j];
                            }
                            htf[c] = float(at / denomF[k][c]);
                            hpf[c] = float(ap / denomF[k][c]);
                        }
                        halTir[k + 1][i] = htf; halPlate[k + 1][i] = hpf;
                    }
                }
            }
        });
        return true;
    }

    bool applyOpticalLab(const char *fcpPath, int acutance, int glass, int dev, int lightCode) {
        if (acutance < 0 || acutance > 1 || glass < 0 || glass > 2 ||
            dev < -1 || dev > 2 || lightCode < 0 || lightCode > 4) return false;
        if (acutance == acutanceMode && glass == lensGlass &&
            dev == devProcess && lightCode == sceneLight) return true;
        if (neutral) {
            acutanceMode = acutance; lensGlass = glass; devProcess = dev; sceneLight = lightCode;
            optLabRev = nextOptLabRev();
            return true;
        }
        if (!hasBaseSnapshot) captureBaseSnapshot();
        bool needDevRebuild = (dev != devProcess);
        bool needLightRebuild = (lightCode != sceneLight);

        acutanceMode = acutance;
        lensGlass = glass;
        devProcess = dev;
        sceneLight = lightCode;

        if (needLightRebuild) {
            table = baseTable;
            filtered = baseFiltered;
            halTir = baseHalTir;
            halPlate = baseHalPlate;
            if (sceneLight > 0) {
                if (!rebuildExposureForLight(fcpPath, sceneLight)) return false;
            }
        }
        if (needDevRebuild) {
            offsets = baseOffsets;
            optic = baseOptic;
            lamp = baseLamp;
            copy_n(baseFilters, 81, filters);
            memcpy(scanUnmix, baseScanUnmix, sizeof(scanUnmix));
            copy_n(baseTpPLo, 3, tpPLo);
            copy_n(baseTpPHi, 3, tpPHi);
            copy_n(baseTpCalGain, 3, tpCalGain);
            tpSigmaFine = baseTpSigmaFine;
            tpSigmaCoarse = baseTpSigmaCoarse;
            tpRhoFine = baseTpRhoFine;
            tpRhoCoarse = baseTpRhoCoarse;

            double g[3], evShift, shCross[3], gu, gr, gc;
            devSpec(devProcess, paper != 0, g, evShift, shCross, gu, gr, gc);
            for (int c = 0; c < 3; c++) offsets[c] = baseOffsets[c] + evShift * logTwo;
            optic.grain = baseOptic.grain * gu;
            optic.rms = baseOptic.rms * gr;
            optic.correlation = (isScanner == 3) ? baseOptic.correlation : min(0.92, baseOptic.correlation + gc);

            buildCurveWithDev(film, devProcess, paper != 0, baseOffsets, filmCurve, fmax, finv);
            if (useTwoPopGrain) {
                tpSigmaFine = baseTpSigmaFine * gu;
                tpSigmaCoarse = baseTpSigmaCoarse * gu;
                tpRhoFine = min(0.92, baseTpRhoFine + gc);
                tpRhoCoarse = min(0.92, baseTpRhoCoarse + gc);
                double vBase = v48Analytic(optic.grain);
                double vFine = v48Analytic(tpSigmaFine);
                double vCoarse = v48Analytic(tpSigmaCoarse);
                V dLo = developWithDev(film, {offsets[0] - 3.0 * logTwo, offsets[1] - 3.0 * logTwo, offsets[2] - 3.0 * logTwo}, devProcess, paper != 0, baseOffsets);
                V dMid = developWithDev(film, offsets, devProcess, paper != 0, baseOffsets);
                V dHi = developWithDev(film, {offsets[0] + 2.5 * logTwo, offsets[1] + 2.5 * logTwo, offsets[2] + 2.5 * logTwo}, devProcess, paper != 0, baseOffsets);
                for (int c = 0; c < 3; c++) {
                    double invM = 1.0 / max(fmax[c], 1e-12);
                    tpPLo[c] = clamp(dLo[c] * invM, 0.0, 1.0);
                    double pMid = clamp(dMid[c] * invM, 0.0, 1.0);
                    tpPHi[c] = clamp(dHi[c] * invM, 0.0, 1.0);
                    double u = clamp((pMid - tpPLo[c]) / max(tpPHi[c] - tpPLo[c], 1e-6), 0.0, 1.0);
                    double fMid = u * u * (3.0 - 2.0 * u);
                    if (c == 2) fMid *= fMid;
                    double vMix = fMid * vFine + (1.0 - fMid) * vCoarse;
                    tpCalGain[c] = sqrt(vBase / max(vMix, 1e-12));
                }
            }
            if (paper) {
                if (devProcess != 0) retimeEnlargerForDev(g);
                buildTransmission();
                light.clear();
            } else {
                paperCurve = filmCurve;
                copy_n(fmax, 3, pmax);
                copy_n(finv, 3, pinv);
                buildDisplay(grid, display);
                if (grid != 81) buildDisplay(81, fine);
            }
            if (!optLabOneLight && optLabHasSceneWB && hasOneLight) {
                applyLabTiming(optLabSceneWB);
            }
        }
        if (needDevRebuild) {
            // ... re-apply EDR slide offset after devProcess rebuild below
        }
        optLabRev = nextOptLabRev();
        if (outputSpace >= 2 && !paper && !neutral) {
            solveEdrSlideOffset();
        }
        return true;
    }

    static constexpr double kP3FromSrgb[3][3] = {
        {0.822461968778986, 0.177538031293642, -0.000000000021147},
        {0.033194198872575, 0.966805801192627,  0.000000000069562},
        {0.017082630705251, 0.072397440667228,  0.910519928564340},
    };
    static constexpr double kP3Y[3] = {0.228974564070, 0.691738521837, 0.079286914094};

    void solveEdrSlideOffset() {
        edrOffsetDelta = 0.0;
        if (paper || neutral || outputSpace < 2) return;
        // Build 81-band XYZ observer once, then project through current matrix (already includes H and P3)
        Spectrum obsP3{};
        for (int j = 0; j < 81; j++) {
            double xyz[3] = {
                view[j][0] * srgbToXyz[0][0] + view[j][1] * srgbToXyz[0][1] + view[j][2] * srgbToXyz[0][2],
                view[j][0] * srgbToXyz[1][0] + view[j][1] * srgbToXyz[1][1] + view[j][2] * srgbToXyz[1][2],
                view[j][0] * srgbToXyz[2][0] + view[j][1] * srgbToXyz[2][1] + view[j][2] * srgbToXyz[2][2],
            };
            for (int c = 0; c < 3; c++) {
                obsP3[j][c] = xyz[0] * matrix[c] + xyz[1] * matrix[3 + c] + xyz[2] * matrix[6 + c];
            }
        }
        auto midY = [&](double delta) {
            V h{offsets[0] + delta, offsets[1] + delta, offsets[2] + delta};
            V d = developWithDev(film, h, devProcess, false, baseOffsets);
            V rgb = film.transmit(d, obsP3);
            return rgb[0] * kP3Y[0] + rgb[1] * kP3Y[1] + rgb[2] * kP3Y[2] - 0.18;
        };
        double lo = -2.0, hi = 2.0;
        double fLo = midY(lo), fHi = midY(hi);
        if (fLo * fHi > 0.0) return;
        for (int iter = 0; iter < 56; iter++) {
            double mid = 0.5 * (lo + hi);
            double fMid = midY(mid);
            if (fabs(fMid) < 1e-12) { lo = hi = mid; break; }
            if ((fLo > 0.0) == (fMid > 0.0)) { lo = mid; fLo = fMid; }
            else { hi = mid; fHi = fMid; }
        }
        edrOffsetDelta = 0.5 * (lo + hi);
    }

    bool setOutputSpace(int space, const float *lightboxMat) {
        if (space < 0 || space > 3) return false;
        bool lbChanged = (lightboxMat != nullptr) != hasCustomLightboxMat;
        if (!lbChanged && lightboxMat != nullptr) {
            for (int i = 0; i < 9; i++) if (lightboxMat[i] != customLightboxMat[i]) { lbChanged = true; break; }
        }
        if (space == outputSpace && !lbChanged) return true;
        outputSpace = space;
        hasCustomLightboxMat = (lightboxMat != nullptr);
        if (lightboxMat) copy_n(lightboxMat, 9, customLightboxMat);
        edrHeadroom = (space == 2) ? 2.5 : ((space == 3) ? 4.0 : 1.0);
        if (neutral) {
            if (space == 0) {
                copy_n(baseScreen, 3, screen);
            } else {
                for (int c = 0; c < 3; c++) {
                    for (int r = 0; r < 3; r++) {
                        screen[c][r] = kP3FromSrgb[r][0] * baseScreen[c][0] +
                                       kP3FromSrgb[r][1] * baseScreen[c][1] +
                                       kP3FromSrgb[r][2] * baseScreen[c][2];
                    }
                }
            }
            edrOffsetDelta = 0.0;
            optLabRev = nextOptLabRev();
            return true;
        }
        const float *srcMat = (slide && hasCustomLightboxMat) ? customLightboxMat : (slide ? slideScan : baseMatrix);
        if (space == 0) {
            copy_n(srcMat, 9, matrix);
            edrOffsetDelta = 0.0;
        } else {
            double scale = (!paper && space >= 2) ? edrHeadroom : 1.0;
            // srcMat is stored transposed (row k = column k of M_xyz_to_srgb)
            for (int k = 0; k < 3; k++) {
                for (int r = 0; r < 3; r++) {
                    double val = kP3FromSrgb[r][0] * srcMat[3 * k + 0] +
                                 kP3FromSrgb[r][1] * srcMat[3 * k + 1] +
                                 kP3FromSrgb[r][2] * srcMat[3 * k + 2];
                    matrix[3 * k + r] = float(val * scale);
                }
            }
            if (!paper && space >= 2) solveEdrSlideOffset();
            else edrOffsetDelta = 0.0;
        }
        optLabRev = nextOptLabRev();
        return true;
    }

    bool setEnlargerBurn(const float *params10) {
        if (!params10 || !paper || neutral) {
            if (burnActive != 0) {
                burnActive = 0;
                fill_n(enlargerBurn, 10, 0.0f);
                optLabRev = nextOptLabRev();
            }
            return true;
        }
        const bool active = (fabs(params10[0]) > 1e-6f) || (fabs(params10[4]) > 1e-6f);
        if (!active) {
            if (burnActive != 0) {
                burnActive = 0;
                fill_n(enlargerBurn, 10, 0.0f);
                optLabRev = nextOptLabRev();
            }
            return true;
        }
        bool changed = (burnActive != 1);
        for (int i = 0; i < 10; i++) {
            if (enlargerBurn[i] != params10[i]) { changed = true; break; }
        }
        if (changed) {
            burnActive = 1;
            copy_n(params10, 10, enlargerBurn);
            optLabRev = nextOptLabRev();
        }
        return true;
    }

    bool setBWPaper(double grade, int tone, int splitActive = 0, double splitSoft = 0.0, double splitHard = 0.0) {
        if (isScanner != 3 || neutral) return true;
        const double g = clamp(grade, 0.0, 5.0);
        const int t = clamp(tone, 0, 2);
        const int spAct = splitActive ? 1 : 0;
        const double sSoft = spAct ? clamp(splitSoft, -2.0, 2.0) : 0.0;
        const double sHard = spAct ? clamp(splitHard, -2.0, 2.0) : 0.0;
        if (fabs(g - bwGrade) < 1e-6 && t == bwTone && spAct == bwSplitActive
            && fabs(sSoft - bwSplitSoft) < 1e-6 && fabs(sHard - bwSplitHard) < 1e-6) return true;
        if (!hasBaseSnapshot) captureBaseSnapshot();
        bwGrade = g;
        bwTone = t;
        bwSplitActive = spAct;
        bwSplitSoft = sSoft;
        bwSplitHard = sHard;

        // Rebuild 3 x 16385 paperCurve matching buildCurveWithDev layout on [-3.0, +4.0]
        constexpr double lo = -1.60, hi = 1.60;
        paperCurve.resize(3 * 16385);
        double maxD = 0.0;
        for (int i = 0; i <= 16384; i++) {
            double x = -3.0 + 7.0 * double(i) / 16384.0;
            double d = bwPaperSilver(x);
            if (d > maxD) maxD = d;
            for (int c = 0; c < 3; c++) paperCurve[c * 16385 + i] = float(d);
        }
        for (int c = 0; c < 3; c++) {
            pmax[c] = max(maxD, 1e-6);
            pinv[c] = float(1.0 / pmax[c]);
        }

        auto printY = [&](double h) {
            double d = bwSplitActive ? bwSplitSilver(h, 0.0, 0.0) : bwGradeSilver(h, bwGrade);
            V rgb = bwBarytaRgb(d, bwTone);
            return rgb[0] * displayY[0] + rgb[1] * displayY[1] + rgb[2] * displayY[2];
        };
        double hLo = lo, hHi = hi;
        for (int it = 0; it < 60; it++) {
            double mid = 0.5 * (hLo + hHi);
            if (printY(mid) > 0.18) hLo = mid; else hHi = mid;
        }
        const double hOff = 0.5 * (hLo + hHi);

        const double dMidBase = film.develop(baseOffsets)[0];
        const double dMidActive = developWithDev(film, offsets, devProcess, true, baseOffsets)[0];
        const double baseScale = pow(10.0, dMidBase + hOff) / 81.0;
        const double activeScale = pow(10.0, dMidActive + hOff) / 81.0;
        for (int j = 0; j < 81; j++) {
            for (int c = 0; c < 3; c++) {
                baseLamp[j][c] = baseScale;
                lamp[j][c] = activeScale;
            }
        }
        light.clear();
        buildDisplay(grid, display);
        optLabRev = nextOptLabRev();
        return true;
    }

    void setVgField(const float *rgb, int w, int h) {
        if (!rgb || w <= 0 || h <= 0) {
            if (vgW != 0 || vgH != 0) {
                vgField.clear(); vgW = 0; vgH = 0;
                optLabRev = nextOptLabRev();
            }
            return;
        }
        vgW = w; vgH = h;
        vgField.assign(rgb, rgb + size_t(w) * size_t(h) * 3);
        optLabRev = nextOptLabRev();
    }
    static bool solve3(double A[3][3], const double b[3], double x[3]) {
        double M[3][4];
        for (int i=0;i<3;i++) {
            for (int j=0;j<3;j++) M[i][j]=A[i][j];
            M[i][3]=b[i];
        }
        for (int col=0;col<3;col++) {
            int piv=col;
            for (int r=col+1;r<3;r++) if (fabs(M[r][col])>fabs(M[piv][col])) piv=r;
            if (fabs(M[piv][col])<1e-14) return false;
            if (piv!=col) for (int c=col;c<4;c++) swap(M[col][c],M[piv][c]);
            double inv=1.0/M[col][col];
            for (int c=col;c<4;c++) M[col][c]*=inv;
            for (int r=0;r<3;r++) if (r!=col) {
                double f=M[r][col];
                for (int c=col;c<4;c++) M[r][c]-=f*M[col][c];
            }
        }
        for (int i=0;i<3;i++) x[i]=M[i][3];
        return true;
    }
    V asymHEff(V h) const {
        V hIn{h[0] + offsets[0], h[1] + offsets[1], h[2] + offsets[2]};
        V act = developWithDev(film, hIn, devProcess, paper != 0, baseOffsets);
        V out = hIn;
        for (int i = 0; i < 3; i++) {
            double delta = 0.0;
            for (int j = 0; j < 3; j++) {
                if (dirK[i][j] != 0.0) {
                    V hj{h[i] + offsets[0], h[i] + offsets[1], h[i] + offsets[2]};
                    V same = developWithDev(film, hj, devProcess, paper != 0, baseOffsets);
                    delta += dirK[i][j] * (same[j] - act[j]);
                }
            }
            out[i] += delta;
        }
        return out;
    }
    void applyLabTiming(const double sceneWB[3]) {
        optLabRev = nextOptLabRev();
        optLabHasSceneWB = 1;
        copy_n(sceneWB, 3, optLabSceneWB);
        V grayScene{0.18 * sceneWB[0], 0.18 * sceneWB[1], 0.18 * sceneWB[2]};
        V x = expose(grayScene, 0);
        V h{};
        for (int c=0;c<3;c++) h[c] = log10(max(x[c] / 0.18, 1e-12));
        V hTarget{};
        if (useAsymDir) {
            V he = asymHEff(h);
            for (int c=0;c<3;c++) hTarget[c] = timingFraction * he[c];
        } else {
            double mean = (h[0]+h[1]+h[2])/3.0;
            for (int c=0;c<3;c++)
                hTarget[c] = timingFraction * (h[c] + strength * 0.7 * tanh((h[c] - mean) / 0.7));
        }
        V central = developWithDev(film, {hTarget[0] + (offsets[0] - baseOffsets[0]),
                                          hTarget[1] + (offsets[1] - baseOffsets[1]),
                                          hTarget[2] + (offsets[2] - baseOffsets[2])},
                                   devProcess, paper != 0, baseOffsets);
        double centralT[81];
        for (int i=0;i<81;i++)
            centralT[i] = exp(-log(10.)*(central[0]*film.dye[0][i]+central[1]*film.dye[1][i]+central[2]*film.dye[2][i]));
        auto exposePaper = [&](const double b[3]) {
            V sum{};
            for (int i=0;i<81;i++) {
                double w = centralT[i] * pow(10., basis[i][0]*b[0] + basis[i][1]*b[1] + basis[i][2]*b[2]);
                for (int c=0;c<3;c++) sum[c] += w * lightBase[i][c];
            }
            for (int c=0;c<3;c++) sum[c] = log10(max(sum[c], 1e-30));
            return sum;
        };
        double b[3] = {0., 0., 0.};
        for (int iter=0;iter<24;iter++) {
            V r = exposePaper(b);
            double rhs[3], err=0;
            for (int c=0;c<3;c++) { rhs[c] = greyPaper[c] - r[c]; err = max(err, fabs(rhs[c])); }
            if (err < 1e-12) break;
            double J[3][3];
            for (int j=0;j<3;j++) {
                double bp[3]={b[0],b[1],b[2]}; bp[j]+=1e-6;
                V rp = exposePaper(bp);
                for (int c=0;c<3;c++) J[c][j] = (rp[c] - r[c]) / 1e-6;
            }
            double step[3];
            if (!solve3(J, rhs, step)) break;
            double alpha = 1.0;
            for (int ls=0;ls<10;ls++) {
                double bt[3]={b[0]+alpha*step[0], b[1]+alpha*step[1], b[2]+alpha*step[2]};
                V rt = exposePaper(bt);
                double et=0;
                for (int c=0;c<3;c++) et = max(et, fabs(greyPaper[c] - rt[c]));
                if (et < err || alpha < 1e-4) { copy_n(bt, 3, b); break; }
                alpha *= 0.5;
            }
        }
        for (int i=0;i<81;i++) {
            double g = pow(10., basis[i][0]*b[0] + basis[i][1]*b[1] + basis[i][2]*b[2]);
            for (int c=0;c<3;c++) lamp[i][c] = lightBase[i][c] * g;
        }
        auto see = [&](V pe) { return isScanner ? scanEval(pe) : support.transmit(support.develop(pe), view); };
        auto viewAt = [&](const double d[3]) {
            double bd[3]={b[0]+d[0], b[1]+d[1], b[2]+d[2]};
            V s = see(exposePaper(bd));
            return V{log2(max(s[0],1e-30)), log2(max(s[1],1e-30)), log2(max(s[2],1e-30))};
        };
        double T[3][3];
        for (int j=0;j<3;j++) {
            double dp[3]={0,0,0}, dm[3]={0,0,0}; dp[j]=0.001; dm[j]=-0.001;
            V vp = viewAt(dp), vm = viewAt(dm);
            for (int c=0;c<3;c++) T[c][j] = (vp[c] - vm[c]) / 0.002;
        }
        double col0[3]={biasMat[0][0],biasMat[1][0],biasMat[2][0]}, col1[3]={biasMat[0][1],biasMat[1][1],biasMat[2][1]};
        double s0[3], s1[3];
        if (solve3(T, col0, s0) && solve3(T, col1, s1)) {
            for (int i=0;i<81;i++) {
                filters[i][0] = basis[i][0]*s0[0] + basis[i][1]*s0[1] + basis[i][2]*s0[2];
                filters[i][1] = basis[i][0]*s1[0] + basis[i][1]*s1[1] + basis[i][2]*s1[2];
            }
        }
        light.clear();
    }
    static double bias(Bias b, Knobs x) { return b[0]*x[2]+b[1]*x[3]; }
    Spectrum printer(Knobs x) const {
        Spectrum a=lamp;
        for (int i=0;i<81;i++) {
            double g=pow(10.,bias(filters[i],x));
            for (double &v:a[i]) v*=g;
        }
        return a;
    }
    // Pointwise reference response for test strips. See material.forward.
    V expose(V rgb,int spectrum) const {
        if (neutral) return rgb;
        double power=rgb[0]+rgb[1]+rgb[2], s=36/max(power,1e-30);
        double x=s*rgb[0],y=s*rgb[1];
        int i=int(x), j=int(y);
        x-=i; y-=j;
        const V *t=&spectral[spectrum][i*38+j];
        for (int k=0;k<3;k++) {
            double a=t[1][k], b=t[38][k], c=t[0][k];
            rgb[k]=power*(c+(b-c)*x+(a-c)*y-(t[39][k]+c-a-b)*min(0.,1-x-y));
        }
        return rgb;
    }
    // Exact match to filmcomputer.papers.scan_eval (isScanner == 1) and
    // filmcomputer.drum_scan.scan_eval (isScanner == 2), pre-gamut linear sRGB.
    V scanEval(V e) const {
        V hIl{};
        for (int i = 0; i < 3; i++)
            hIl[i] = -(scanUnmix[i][0]*e[0] + scanUnmix[i][1]*e[1] + scanUnmix[i][2]*e[2]);
        V h = hIl;
        if (scanStrength != 0.0) {
            for (int it = 0; it < 5; it++) {
                double mean = (h[0] + h[1] + h[2]) / 3.0;
                for (int i = 0; i < 3; i++) {
                    double th = tanh((h[i] - mean) / 0.7);
                    h[i] -= (h[i] + scanStrength * 0.7 * th - hIl[i]) / (1.0 + scanStrength * (1.0 - th * th) * (2.0 / 3.0));
                }
            }
        }
        V lin{};
        for (int i = 0; i < 3; i++) lin[i] = 0.18 * pow(10.0, clamp(h[i], -4.5, 4.5));
        V srgb{};
        for (int i = 0; i < 3; i++)
            srgb[i] = scanMatrix[i][0]*lin[0] + scanMatrix[i][1]*lin[1] + scanMatrix[i][2]*lin[2];
        double y = max(0.2126390059*srgb[0] + 0.7151686788*srgb[1] + 0.0721923154*srgb[2], 1e-12);
        double low = min(srgb[0], min(srgb[1], srgb[2]));
        double s = low < 0.0 ? y / max(y - low, 1e-12) : 1.0;
        static constexpr double inRaw[3][3] = {
            {0.59719, 0.35458, 0.04823},
            {0.07600, 0.90834, 0.01566},
            {0.02840, 0.13383, 0.83777},
        };
        if (isScanner == 2) {
            // 4x5 PMT Drum Scan wide-latitude photomechanical Hill curve (10.09 stops, exact 0.18 gray)
            static const struct DrumConst {
                double mIn[3][3], mOut[3][3], v0;
                DrumConst() {
                    double tmp[3][3];
                    for (int r = 0; r < 3; r++) {
                        double rsRaw = inRaw[r][0] + inRaw[r][1] + inRaw[r][2];
                        double rs = 0.0;
                        for (int c = 0; c < 3; c++) {
                            double ac = inRaw[r][c] / rsRaw;
                            tmp[r][c] = 0.5 * (r == c ? 1.0 : 0.0) + 0.5 * ac;
                            rs += tmp[r][c];
                        }
                        for (int c = 0; c < 3; c++) mIn[r][c] = tmp[r][c] / rs;
                    }
                    // Exact 3x3 inverse of mIn
                    for (int col = 0; col < 3; col++) {
                        double rhs[3] = {col == 0 ? 1.0 : 0.0, col == 1 ? 1.0 : 0.0, col == 2 ? 1.0 : 0.0};
                        double sol[3]{};
                        solve3(mIn, rhs, sol);
                        for (int r = 0; r < 3; r++) mOut[r][col] = sol[r];
                    }
                    // Bisection solve for exact v0 pinning 0.18 -> 0.18
                    auto curve = [](double v, double z) {
                        double d = max(v, 0.0) - 0.0048;
                        double u = 0.5 * (d + sqrt(d * d + 0.0020 * 0.0020));
                        double up = pow(u / z, 0.90);
                        return up / (1.0 + up);
                    };
                    double lo = 0.05, hi = 10.0;
                    for (int it = 0; it < 64; it++) {
                        double mid = 0.5 * (lo + hi);
                        if (curve(0.18, mid) > 0.18) lo = mid; else hi = mid;
                    }
                    v0 = 0.5 * (lo + hi);
                }
            } dc;
            V rgb{};
            for (int i = 0; i < 3; i++) rgb[i] = y + (srgb[i] - y) * s;
            V v{};
            for (int i = 0; i < 3; i++) {
                double x = max(dc.mIn[i][0]*rgb[0] + dc.mIn[i][1]*rgb[1] + dc.mIn[i][2]*rgb[2], 0.0);
                double d = x - 0.0048;
                double u = 0.5 * (d + sqrt(d * d + 0.0020 * 0.0020));
                double up = pow(u / dc.v0, 0.90);
                v[i] = max(up / (1.0 + up), 1e-6);
            }
            V out{};
            for (int i = 0; i < 3; i++)
                out[i] = dc.mOut[i][0]*v[0] + dc.mOut[i][1]*v[1] + dc.mOut[i][2]*v[2];
            return out;
        }
        V rgb{};
        for (int i = 0; i < 3; i++) rgb[i] = (y + (srgb[i] - y) * s) * scanKHill;
        static constexpr double outRaw[3][3] = {
            {1.60475, -0.53108, -0.07367},
            {-0.10208, 1.10813, -0.00605},
            {-0.00327, -0.07276, 1.07602},
        };
        V v{};
        for (int i = 0; i < 3; i++) {
            double rs = inRaw[i][0] + inRaw[i][1] + inRaw[i][2];
            double x = max((inRaw[i][0]*rgb[0] + inRaw[i][1]*rgb[1] + inRaw[i][2]*rgb[2]) / rs, 0.0);
            double rrt = (x * (x + 0.0245786) - 0.000090537) / (x * (0.983729 * x + 0.4329510) + 0.238081);
            v[i] = max(rrt, 1e-6);
        }
        V out{};
        for (int i = 0; i < 3; i++) {
            double rs = outRaw[i][0] + outRaw[i][1] + outRaw[i][2];
            out[i] = (outRaw[i][0]*v[0] + outRaw[i][1]*v[1] + outRaw[i][2]*v[2]) / rs;
        }
        return out;
    }
    V forward(V a,Knobs x,const Spectrum &light) const {
        V rgb{};
        if (neutral == 2) {
            double gained[3];
            for (int c = 0; c < 3; c++)
                gained[c] = a[c] * exp2(x[0] + bias(neutralBias[c], x));
            auto rec = fc::natural::evalRec2020(gained, naturalLut.empty() ? nullptr : naturalLut.data(),
                                                naturalParams, outputSpace >= 2);
            for (int c = 0; c < 3; c++)
                for (int i = 0; i < 3; i++)
                    rgb[i] += rec[c] * screen[c][i];
        } else if (neutral) {
            double y=0;
            for (int c=0;c<3;c++) {
                double v=a[c]*exp2(x[0]+bias(neutralBias[c],x));
                y+=v*recY[c];
                for (int i=0;i<3;i++) rgb[i]+=v*screen[c][i];
            }
            if (y>.18) for (double &v:rgb) v*=(.18+.82*(y-.18)/(.82+y-.18))/y;
        } else {
            for (double &v:a) v=log10(max(v/.18,1e-12))+logTwo*x[0];
            if (useAsymDir) {
                a = asymHEff(a);
            } else {
                double mean=(a[0]+a[1]+a[2])/3;
                for (int i=0;i<3;i++)
                    a[i]+=offsets[i]+strength*.7*tanh((a[i]-mean)/.7)+(paper?0:bias(correction[i],x));
            }
            auto d = developWithDev(film, a, devProcess, paper != 0, baseOffsets);
            if (paper) {
                V p=film.transmit(d,light);
                for (double &v:p) v=log10(max(v,1e-15))+logTwo*x[1];
                if (isScanner == 3) {
                    double dSilver = bwPaperSilver((p[0] + p[1] + p[2]) / 3.0);
                    rgb = bwBarytaRgb(dSilver, bwTone);
                } else {
                    rgb=isScanner ? scanEval(p) : support.transmit(support.develop(p),view);
                }
            } else rgb=film.transmit(d,view);
        }
        double y=clamp(rgb[0]*displayY[0]+rgb[1]*displayY[1]+rgb[2]*displayY[2],0.,1.);
        auto ends=minmax_element(rgb.begin(),rgb.end());
        double edge=max((*ends.second-y)/max(1.-y,1e-12),(y-*ends.first)/max(y,1e-12));
        double e=max(0.,edge-.85), scale=1.-e*e/max((.15+e)*edge,1e-24);
        for (double &v:rgb) v=clamp(y+(v-y)*scale,0.,1.);
        return rgb;
    }
};
} // namespace pad
