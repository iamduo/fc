#pragma once
#include "Bridge.h"
#ifndef ACCELERATE_NEW_LAPACK
#define ACCELERATE_NEW_LAPACK
#endif
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstring>
#include <fstream>
#include <memory>
#include <mutex>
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
struct TransFactor {
    vector<double> ab; // (33*33) x 81
    vector<double> d;  // 33 x 81
};
struct CopyableMutex {
    mutex m;
    CopyableMutex() = default;
    CopyableMutex(const CopyableMutex &) {}
    CopyableMutex &operator=(const CopyableMutex &) { return *this; }
};
struct Material {
    int paper,slide,grid,neutral,hasOneLight = 0,hasSpectralHalation = 0,isScanner = 0;
    double scanUnmix[3][3]{}, scanMatrix[3][3]{}, scanStrength = 0., scanKHill = 1.;
    vector<double> tirWeights, tirSigmas;
    double plateSigma = 0, halSliderRef = 1.0;
    V halRatios{};
    double halWeightTir[3][81]{}, halWeightPlate[3][81]{};
    vector<vector<Texel>> halTir, halPlate;
    Bias neutralBias[3],correction[3],filters[81],oneLightFilters[81],biasMat[3];
    V screen[3],displayY,recY,offsets,greyPaper{};
    double strength,timingFraction = 0.;
    Spectrum view,lamp,oneLightLamp,lightBase,basis;
    Layer film,support;
    shared_ptr<TransFactor> transFactor;
    vector<V> spectral[3];
    Optics optic;
    vector<Texel> table,display,light;
    mutable vector<Texel> fine;
    mutable CopyableMutex fineLock;
    vector<vector<Texel>> filtered;
    const vector<Texel>& exposure(int index) const {
        return index ? filtered.at(index-1) : table;
    }
    const vector<Texel>& displayFine() const {
        if (grid == 81) return display;
        lock_guard<mutex> guard(fineLock.m);
        if (fine.empty()) buildDisplay(81, fine);
        return fine;
    }
    vector<float> filmCurve,paperCurve;
    float finv[3],pinv[3],matrix[9],slideScan[9]{};
    Bias cached{};

    double fmax[3]{}, pmax[3]{}, srgbToXyz[3][3]{};
    streamoff draftOffset = 0;

    template<class Fn> static void parallelWork(int n, int chunk, Fn fn) {
        unsigned hw = max(1u, min(16u, thread::hardware_concurrency()));
        if (n <= chunk || hw <= 1) { fn(0, n); return; }
        int workers = min<int>(hw, (n + chunk - 1) / chunk);
        struct Ctx { Fn *fn; int n, workers; };
        Ctx ctx{&fn, n, workers};
        dispatch_apply_f(size_t(workers), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &ctx,
            [](void *p, size_t t) {
                auto *c = static_cast<Ctx *>(p);
                int first = int((long long)c->n * (long long)t / c->workers);
                int last = int((long long)c->n * (long long)(t + 1) / c->workers);
                (*c->fn)(first, last);
            });
    }

    void buildTransmission() {
        constexpr int n = 33;
        auto tf = make_shared<TransFactor>();
        tf->ab.resize(n * n * 81);
        tf->d.resize(n * 81);
        constexpr double ln10 = 2.30258509299404568402;
        double terms[3][n][81];
        for (int c = 0; c < 3; c++) {
            double scale = -ln10 * fmax[c] / double(n - 1);
            for (int i = 0; i < n; i++) {
                double s = scale * i;
                for (int j = 0; j < 81; j++) terms[c][i][j] = film.dye[c][j] * s;
            }
            int cnt = n * 81;
            vvexp(&terms[c][0][0], &terms[c][0][0], &cnt);
        }
        double *ab = tf->ab.data();
        for (int i0 = 0; i0 < n; i0++) {
            const double *a = terms[0][i0];
            for (int i1 = 0; i1 < n; i1++) {
                const double *b = terms[1][i1];
                double *dst = ab + (i0 * n + i1) * 81;
                for (int j = 0; j < 81; j++) dst[j] = a[j] * b[j];
            }
        }
        memcpy(tf->d.data(), &terms[2][0][0], sizeof(double) * n * 81);
        transFactor = std::move(tf);
    }

    void buildDisplay(int n, vector<Texel> &target) const {
        const int n3 = n * n * n;
        target.resize(n3);
        if (isScanner) {
            parallelWork(n3, 4096, [&](int first, int last) {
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
        constexpr double ln10 = 2.30258509299404568402;
        vector<double> terms(3 * n * 81);
        for (int c = 0; c < 3; c++) {
            double scale = -ln10 * pmax[c] / double(n - 1);
            double *tc = terms.data() + c * n * 81;
            for (int i = 0; i < n; i++) {
                double s = scale * i;
                double *row = tc + i * 81;
                for (int j = 0; j < 81; j++) row[j] = sup.dye[c][j] * s;
            }
            int cnt = n * 81;
            vvexp(tc, tc, &cnt);
        }
        vector<double> AB(n * n * 81);
        const double *t0 = terms.data();
        const double *t1 = terms.data() + n * 81;
        const double *t2 = terms.data() + 2 * n * 81;
        for (int i0 = 0; i0 < n; i0++) {
            const double *a = t0 + i0 * 81;
            for (int i1 = 0; i1 < n; i1++) {
                const double *b = t1 + i1 * 81;
                double *dst = AB.data() + (i0 * n + i1) * 81;
                for (int j = 0; j < 81; j++) dst[j] = a[j] * b[j];
            }
        }
        const int cols = n * 3;
        vector<double> M(81 * cols);
        for (int j = 0; j < 81; j++) {
            double o0 = obs[j][0], o1 = obs[j][1], o2 = obs[j][2];
            double *row = M.data() + j * cols;
            for (int i2 = 0; i2 < n; i2++) {
                double d = t2[i2 * 81 + j];
                row[i2 * 3 + 0] = d * o0;
                row[i2 * 3 + 1] = d * o1;
                row[i2 * 3 + 2] = d * o2;
            }
        }
        vector<double> xyz(size_t(n3) * 3);
        cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                    n * n, cols, 81, 1.0,
                    AB.data(), 81, M.data(), cols, 0.0, xyz.data(), cols);
        parallelWork(n3, 8192, [&](int first, int last) {
            int cnt = (last - first) * 3;
            double *p = xyz.data() + size_t(first) * 3;
            vvlog2(p, p, &cnt);
            for (int i = first; i < last; i++) {
                const double *q = xyz.data() + size_t(i) * 3;
                target[i] = Texel{float(q[0]), float(q[1]), float(q[2]), 0.f};
            }
        });
    }

    static void buildCurve(const Layer &layer, vector<float> &curve, double maxOut[3], float invOut[3]) {
        curve.resize(3 * 16385);
        const int n = int(layer.x.size()) - 1;
        const double xMin = layer.x.front(), xMax = layer.x.back();
        const double *kx = layer.x.data();
        const double *cf = layer.coeff.data();
        double mx[3] = {-1e300, -1e300, -1e300};
        int seg = 0;
        for (int i = 0; i <= 16384; i++) {
            double val = clamp(-3.0 + 7.0 * i / 16384.0, xMin, xMax);
            while (seg + 1 < n && kx[seg + 1] <= val) seg++;
            double t = val - kx[seg];
            for (int c = 0; c < 3; c++) {
                const double *p = cf + c * 4 * n + seg;
                double d = ((p[0] * t + p[n]) * t + p[2 * n]) * t + p[3 * n];
                curve[c * 16385 + i] = float(d);
                if (d > mx[c]) mx[c] = d;
            }
        }
        for (int c = 0; c < 3; c++) {
            maxOut[c] = mx[c];
            invOut[c] = float(1.0 / mx[c]);
        }
    }

    explicit Material(const char *path, int oneLight = 0, const double *sceneWB = nullptr, const char *paperCode = nullptr) {
        Reader r(path);
        if (r.integer()!=0x4643500A) throw runtime_error("Material schema");
        paper=r.integer(); slide=r.integer(); grid=r.integer(); neutral=r.integer();
        if (grid!=49 && grid!=81) throw runtime_error("Material grid");
        r.read(neutralBias); r.read(screen); r.read(displayY); r.read(recY);
        if (neutral) return;
        r.read(offsets); r.read(strength); r.read(correction); r.read(view);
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
                if (oGrid != 49 && oGrid != 81) throw runtime_error("Material output grid");
                Bias oCorr[3];
                Spectrum oView, oLamp, oOlLamp{}, oLightBase{}, oBasis{};
                Bias oFilters[81], oOlFilters[81]{}, oBiasMat[3]{};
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
                }
                int oIsScanner = r.integer();
                double oUnmix[3][3]{}, oMatrix[3][3]{}, oStrength = 0., oKHill = 1.;
                if (oIsScanner) {
                    r.read(oUnmix); r.read(oMatrix); r.read(oStrength); r.read(oKHill);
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
                    if (oIsScanner) {
                        memcpy(scanUnmix, oUnmix, sizeof(scanUnmix));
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
        draftOffset = r.input.tellg();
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
        if (!oneLight && sceneWB && hasOneLight) applyLabTiming(sceneWB);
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
    void applyLabTiming(const double sceneWB[3]) {
        V grayScene{0.18 * sceneWB[0], 0.18 * sceneWB[1], 0.18 * sceneWB[2]};
        V x = expose(grayScene, 0);
        V h{};
        for (int c=0;c<3;c++) h[c] = log10(max(x[c] / 0.18, 1e-12));
        double mean = (h[0]+h[1]+h[2])/3.0;
        V hTarget{};
        for (int c=0;c<3;c++)
            hTarget[c] = timingFraction * (h[c] + strength * 0.7 * tanh((h[c] - mean) / 0.7));
        V central = film.develop(hTarget);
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
    // Exact match to filmcomputer.papers.scan_eval (pre-gamut linear sRGB).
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
        V rgb{};
        for (int i = 0; i < 3; i++) rgb[i] = (y + (srgb[i] - y) * s) * scanKHill;
        static constexpr double inRaw[3][3] = {
            {0.59719, 0.35458, 0.04823},
            {0.07600, 0.90834, 0.01566},
            {0.02840, 0.13383, 0.83777},
        };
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
        if (neutral) {
            double y=0;
            for (int c=0;c<3;c++) {
                double v=a[c]*exp2(x[0]+bias(neutralBias[c],x));
                y+=v*recY[c];
                for (int i=0;i<3;i++) rgb[i]+=v*screen[c][i];
            }
            if (y>.18) for (double &v:rgb) v*=(.18+.82*(y-.18)/(.82+y-.18))/y;
        } else {
            for (double &v:a) v=log10(max(v/.18,1e-12))+logTwo*x[0];
            double mean=(a[0]+a[1]+a[2])/3;
            for (int i=0;i<3;i++)
                a[i]+=offsets[i]+strength*.7*tanh((a[i]-mean)/.7)+(paper?0:bias(correction[i],x));
            auto d=film.develop(a);
            if (paper) {
                V p=film.transmit(d,light);
                for (double &v:p) v=log10(max(v,1e-15))+logTwo*x[1];
                rgb=isScanner ? scanEval(p) : support.transmit(support.develop(p),view);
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
