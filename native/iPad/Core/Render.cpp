#include "Material.hpp"
#include "Framing.hpp"
#include "OpticalLabCore.hpp"
#include "../../../filmcomputer/ScanKernel.hpp"
// Compile the released CPU kernel directly. Only the host-side coordination
// from fast.py lives here. No changes to the Mac renderer or its fingerprint.
#include "../../../filmcomputer/fast_kernel.cpp"
#include "../../../filmcomputer/negative_fidelity_kernel.cpp"

#include <memory>
#include <mutex>
#include <numeric>
#include "Draft.hpp"

extern "C" void *pad_stock_timed_paper_fidelity(const char *path, const char *paper, const double *sceneWB,
                                                int asymDir, int twoPopGrain) {
    try { return new pad::Material(path, 0, sceneWB, paper, asymDir, twoPopGrain); } catch (...) { return nullptr; }
}
extern "C" void *pad_stock_timed_paper(const char *path, const char *paper, const double *sceneWB) {
    return pad_stock_timed_paper_fidelity(path, paper, sceneWB, 0, 0);
}
extern "C" void *pad_stock_timed(const char *path, const double *sceneWB) {
    return pad_stock_timed_paper(path, nullptr, sceneWB);
}
extern "C" void *pad_stock_timed_from(void *baseStock, const double *sceneWB) {
    try {
        if (!baseStock || !sceneWB) return nullptr;
        auto m = std::make_unique<pad::Material>(*static_cast<const pad::Material *>(baseStock));
        if (m->hasOneLight) m->applyLabTiming(sceneWB);
        return m.release();
    } catch (...) { return nullptr; }
}
extern "C" void *pad_stock_paper_fidelity(const char *path, const char *paper, int oneLight,
                                          int asymDir, int twoPopGrain) {
    try { return new pad::Material(path, oneLight, nullptr, paper, asymDir, twoPopGrain); } catch (...) { return nullptr; }
}
extern "C" void *pad_stock_paper(const char *path, const char *paper, int oneLight) {
    return pad_stock_paper_fidelity(path, paper, oneLight, 0, 0);
}
extern "C" void *pad_stock_mode(const char *path, int oneLight) {
    return pad_stock_paper(path, nullptr, oneLight);
}
extern "C" void *pad_stock(const char *path) {
    return pad_stock_mode(path, 0);
}
extern "C" void pad_slide_view(void *stock, const float *lightbox) {
    auto &m = *static_cast<pad::Material *>(stock);
    if (m.outputSpace != 0) {
        m.setOutputSpace(m.outputSpace, lightbox);
    } else if (m.slide) {
        m.hasCustomLightboxMat = (lightbox != nullptr);
        if (lightbox) std::copy_n(lightbox, 9, m.customLightboxMat);
        std::copy_n(lightbox ? lightbox : m.slideScan, 9, m.matrix);
    }
}
extern "C" int pad_stock_set_output_space(void *stock, int outputSpace, const float *lightboxMat) {
    try {
        if (!stock) return 0;
        return static_cast<pad::Material *>(stock)->setOutputSpace(outputSpace, lightboxMat) ? 1 : 0;
    } catch (...) { return 0; }
}
extern "C" void pad_encode_space(const float *linear, int pixels, int outputSpace, uint16_t *rgba) {
    if (outputSpace <= 1) {
        // Both sRGB and Apple Display P3 share the exact sRGB transfer curve
        parallel(pixels, 16384, [&](int lo, int hi) {
            const float *in = linear + size_t(lo) * 3;
            uint16_t *out = rgba + size_t(lo) * 4;
            for (int i = lo; i < hi; i++, in += 3, out += 4) {
                for (int c = 0; c < 3; c++) {
                    float v = std::clamp(in[c], 0.f, 1.f);
                    float code = v <= .0031308f ? 12.92f * v : 1.055f * std::pow(v, 1.f / 2.4f) - .055f;
                    out[c] = uint16_t(std::lrintf(code * 65535.f));
                }
                out[3] = 65535;
            }
        });
        return;
    }
    // Rec.2100 ST 2084 PQ from linear Display P3 (1.0 = 203 nits SDR white)
    static constexpr double m1 = 2610.0 / 16384.0;
    static constexpr double m2 = 2523.0 / 4096.0 * 128.0;
    static constexpr double c1 = 3424.0 / 4096.0;
    static constexpr double c2 = 2413.0 / 4096.0 * 32.0;
    static constexpr double c3 = 2392.0 / 4096.0 * 32.0;
    static constexpr double r2020[3][3] = {
        {0.753833034358478, 0.198597369010988, 0.047569596532401},
        {0.045743848980320, 0.941777219852823, 0.012478931200021},
        {-0.001210340352810, 0.017601717343753, 0.983608623064616},
    };
    parallel(pixels, 4096, [&](int lo, int hi) {
        for (int i = lo; i < hi; i++) {
            double r = linear[3 * i + 0], g = linear[3 * i + 1], b = linear[3 * i + 2];
            for (int c = 0; c < 3; c++) {
                double v = std::max(0.0, r2020[c][0] * r + r2020[c][1] * g + r2020[c][2] * b);
                double y = std::clamp(v * (203.0 / 10000.0), 0.0, 1.0);
                double lm = std::pow(y, m1);
                double pq = std::pow((c1 + c2 * lm) / (1.0 + c3 * lm), m2);
                rgba[4 * i + c] = uint16_t(std::lrint(std::clamp(pq, 0.0, 1.0) * 65535.0));
            }
            rgba[4 * i + 3] = 65535;
        }
    });
}
extern "C" int pad_stock_set_optical_lab(void *stock, const char *fcpPath,
                                         int acutanceMode, int lensGlass,
                                         int devProcess, int sceneLight) {
    try {
        if (!stock) return 0;
        return static_cast<pad::Material *>(stock)->applyOpticalLab(
            fcpPath, acutanceMode, lensGlass, devProcess, sceneLight) ? 1 : 0;
    } catch (...) { return 0; }
}
extern "C" void pad_stock_set_vg_field(void *stock, const float *rgb, int w, int h) {
    if (!stock) return;
    static_cast<pad::Material *>(stock)->setVgField(rgb, w, h);
}
extern "C" int pad_stock_set_enlarger_burn(void *stock, const float *params10) {
    try {
        if (!stock) return 0;
        return static_cast<pad::Material *>(stock)->setEnlargerBurn(params10) ? 1 : 0;
    } catch (...) { return 0; }
}
extern "C" int pad_stock_set_bw_paper(void *stock, double paperGrade, int bwTone) {
    try {
        if (!stock) return 0;
        return static_cast<pad::Material *>(stock)->setBWPaper(paperGrade, bwTone) ? 1 : 0;
    } catch (...) { return 0; }
}
extern "C" void pad_close(void *p) { delete static_cast<pad::Material*>(p); }

namespace pad {
const Texel *printerLUT(Material &m, Knobs x) {
    if (!m.paper) return nullptr;
    Bias bias{x[2],x[3]};
    if (!m.light.empty() && m.cached==bias) return m.light.data();
    auto lamp=m.printer(x);
    m.light.resize(lampSize);
    const double *trans = m.transmission->data();
    parallel(lampSize,1024,[&](int first,int end) {
        for (int i=first;i<end;i++) {
            const double *t=&trans[i*81];
            V sum{};
            for (int j=0;j<81;j++)
                for (int c=0;c<3;c++) sum[c]+=lamp[j][c]*t[j];
            for (int c=0;c<3;c++) m.light[i][c]=log10(max(sum[c],1e-15));
        }
    });
    m.cached=bias;
    return m.light.data();
}

double gaussian(double s,vector<float> &taps) {
    int r=int(4*s+.5);
    double sum=1, squares=1;
    taps.resize(r+1);
    taps[0]=1;
    for (int i=1;i<=r;i++) {
        double v=exp(-.5*i*i/(s*s));
        taps[i]=v; sum+=2*v; squares+=2*v*v;
    }
    for (int i=0;i<=r;i++) taps[i]=exp(-.5*i*i/(s*s))/sum;
    return sum*sum/squares;
}

// NumPy's SeedSequence for the single unsigned 32-bit seed in a .film.json.
array<uint64_t,2> philox(uint32_t seed) {
    using U=uint32_t;
    U k=0x43b0d7e5;
    auto scramble=[&](U v,U m) {
        v^=k; k*=m; v*=k;
        return v^(v>>16);
    };
    U pool[4]={seed};
    for (auto &a:pool) a=scramble(a,0x931e8875);
    for (int i=0;i<4;i++) for (int j=0;j<4;j++) if (i!=j) {
        U v=0xca01f9dd*pool[j]-0x4973f715*scramble(pool[i],0x931e8875);
        pool[j]=v^(v>>16);
    }
    k=0x8b51f9dd;
    for (auto &a:pool) a=scramble(a,0x58f38ded);
    return {pool[0]|(uint64_t(pool[1])<<32),pool[2]|(uint64_t(pool[3])<<32)};
}

// grain_v2.kernel factors the symmetric pixel-area covariance. The short
// kernels here need only the real, even part of the discrete transform.
double grainKernel(vector<float> &taps,double t,double rms,double scale) {
    if (!scale) return gaussian(sqrt(.25/(t*t)+1./12.),taps)*rms;
    const double r=.5/t, pi=acos(-1.);
    const int extent=max(12,int(ceil(10*r))+2), n=8*extent;
    vector<double> primitive(extent+2), spectrum(n/2+1);
    for (int i=0;i<extent+2;i++) {
        double x=i*t;
        primitive[i]=2*r*r*(exp(-x*x)-sqrt(pi)*x*erfc(x));
    }
    for (int i=0;i<=n/2;i++) {
        double a=rms;
        for (int k=1;k<=extent;k++)
            a+=2*(primitive[k+1]-2*primitive[k]+primitive[k-1])*cos(2*pi*i*k/n);
        spectrum[i]=sqrt(max(0.,a));
    }
    for (int i=0;i<=2*extent;i++) {
        double a=spectrum[0]+(i%2?-1:1)*spectrum[n/2];
        for (int k=1;k<n/2;k++) a+=2*spectrum[k]*cos(2*pi*i*k/n);
        taps.push_back(a/n);
    }
    while (taps.size()>2 && abs(taps.back())<=taps[0]*1e-7) taps.pop_back();
    double energy=0;
    for (size_t i=0;i<taps.size();i++) energy+=(i?2:1)*double(taps[i])*taps[i];
    for (float &x:taps) x*=sqrt(rms/energy);
    return scale;
}

// Reuse the release renderer's Philox sequence and filtering for a unit
// grain field. It only changes with the source size, stock, seed or gate.
double previewGrain(float *output,int w,int h,const Optics &o,double pitch,uint32_t seed,double scale) {
    auto keys=philox(seed);
    double t=pitch/(2*o.grain);
    double rms=sqrt(acos(-1.))/t*erf(t)+expm1(-t*t)/(t*t);
    vector<float> taps;
    double gain=grainKernel(taps,t,rms,scale)*o.rms;
    int radius=int(taps.size())-1;
    vector<Quad> raw(w*h);
    parallel(w*h,16384,[&](int first,int end) {
        for (int i=first;i<end;i++) raw[i]=noise(i,keys[0],keys[1]);
    });
    float corr=o.correlation,share=sqrt(corr),residual=sqrt(1.f-corr);
    parallel(h,max(1,16384/w),[&](int first,int end) {
        vector<Quad> row(w),filtered(w);
        for (int y=first;y<end;y++) {
            col_gauss(raw.data(),row.data(),h,w,y,radius,taps.data());
            row_gauss(row.data(),filtered.data(),w,radius,taps.data());
            for (int x=0;x<w;x++) for (int c=0;c<3;c++)
                output[(y*w+x)*3+c]=filtered[x][3]*share+residual*filtered[x][c];
        }
    });
    return gain;
}

static void render(Material &m,const Pixel *in,Pixel *out,int w,int h,Knobs x,
                   double grain,double halation,double diffusion,double gate,uint32_t seed,int filter,double scale) {
    int n=w*h;
    if (m.neutral) {
        float gain[3],screen[9];
        for (int i=0;i<3;i++) {
            gain[i]=exp2(x[0]+m.bias(m.neutralBias[i],x));
            for (int j=0;j<3;j++) screen[3*i+j]=m.screen[i][j];
        }
        fc_neutral(n,in,out,gain,screen);
        return;
    }
    const Optics &o=m.optic;
    double pitch=gate*1000/max(h,w);
    auto field=reinterpret_cast<float*>(out);
    vector<float> plane,temp,taps,glassBuf;
    auto makeKernel=[&](double sigma,int &r) {
        r=1;
        if (sigma<.65) taps={float(1-sigma*sigma),float(.5*sigma*sigma)};
        else if (sigma<=6) { gaussian(sigma,taps); r=int(taps.size())-1; }
        else {
            double v=3*sigma*sigma+1;
            int low=int((sqrt(v)-1)/2)*2+1;
            int count=int(lrint(4*(v-low*low)/(4*low+4)));
            taps.resize(4);
            for (int i=0;i<4;i++) taps[i]=low/2+(i<count);
            r=-1;
        }
    };
    auto blurInto=[&](float *srcRgb,float *dstPlane,float *tmpPlane,int c,double sigma) {
        if (sigma<=.001) {
            for (int i=0;i<n;i++) dstPlane[i]=srcRgb[3*i+c];
            return;
        }
        int r=1;
        makeKernel(sigma,r);
        fc_mix(srcRgb,dstPlane,tmpPlane,h,w,c,r,taps.data(),0.f,0);
    };
    const Pixel *activeIn = in;
    if (m.lensGlass > 0) {
        applyMFGlassCPU(m, reinterpret_cast<const float*>(in), glassBuf, w, h, 0, 0, w, h, plane, temp, blurInto);
        activeIn = reinterpret_cast<const Pixel*>(glassBuf.data());
    }
    fc_expose(n,activeIn,out,36,m.exposure(filter).data());
    {
        if (diffusion || halation) { plane.resize(n); temp.resize(n); }
        auto mix=[&](int c,double sigma,double amount,bool inhibit=false) {
            if (!amount || (!inhibit && sigma<=.001)) return;
            int r=1;
            makeKernel(sigma,r);
            fc_mix(field,plane.data(),temp.data(),h,w,c,r,taps.data(),amount,inhibit);
        };
        float shift[3];
        for (int c=0;c<3;c++) {
            if (m.acutanceMode == 0) {
                double breadth=sqrt(diffusion)/pitch;
                mix(c,o.scatter[c]*breadth,1.);
                mix(c,o.tail[c]*breadth,o.fraction[c]);
            }
            if (!m.hasSpectralHalation) {
                double energy=o.energy[c]*halation;
                mix(c,o.back/pitch,.76*energy);
                mix(c,o.back*2.6/pitch,.24*energy/(1-.76*energy));
            }
            shift[c]=m.offsets[c]+m.edrOffsetDelta+logTwo*x[0]+(m.paper?0:m.bias(m.correction[c],x));
        }
        if (m.hasSpectralHalation && halation>0) {
            double eff=halation/m.halSliderRef;
            vector<Pixel> hbuf(n);
            auto hf=reinterpret_cast<float*>(hbuf.data());
            auto accum=[&](double sigmaUm,double gain) {
                float g=float(gain);
                double sigma=sigmaUm/pitch;
                if (sigma<=.001) {
                    for (int i=0;i<3*n;i++) field[i]+=g*hf[i];
                    return;
                }
                int r=1;
                makeKernel(sigma,r);
                for (int c=0;c<3;c++) {
                    // amount=0 keeps hf intact and leaves the blurred channel in plane.
                    fc_mix(hf,plane.data(),temp.data(),h,w,c,r,taps.data(),0.f,0);
                    parallel(n,16384,[&](int first,int end) {
                        for (int i=first;i<end;i++) field[3*i+c]+=g*plane[i];
                    });
                }
            };
            fc_expose(n,activeIn,hbuf.data(),36,m.halTir.at(filter).data());
            for (size_t k=0;k<m.tirWeights.size();k++) accum(m.tirSigmas[k],eff*m.tirWeights[k]);
            fc_expose(n,activeIn,hbuf.data(),36,m.halPlate.at(filter).data());
            accum(m.plateSigma,eff);
            float invD[3];
            for (int c=0;c<3;c++) invD[c]=float(1.0/(1.0+eff*m.halRatios[c]));
            parallel(n,16384,[&](int first,int end) {
                for (int i=first;i<end;i++)
                    for (int c=0;c<3;c++)
                        field[3*i+c]=max(0.f,field[3*i+c])*invD[c];
            });
        }
        if (m.useAsymDir) {
            float k9[9];
            for (int r=0;r<3;r++) for (int c=0;c<3;c++) k9[r*3+c]=float(m.dirK[r][c]);
            fc_develop_asym(n,field,shift,k9,m.filmCurve.data());
        } else {
            fc_develop(n,out,shift,m.strength,m.filmCurve.data());
        }
        if (diffusion > 0.0) {
            if (m.acutanceMode == 1) {
                applyChemicalAcutanceCPU(m, field, plane, temp, h, w, pitch, diffusion, blurInto);
            } else {
                for (int c=0;c<3;c++) mix(c,o.local/pitch,o.inhibition[c]*diffusion,true);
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
            fc_grain_twopop(field, h, w, 0, 0, w,
                            keysF.data(), keysC.data(),
                            int(tapsF.size()) - 1, tapsF.data(),
                            int(tapsC.size()) - 1, tapsC.data(),
                            float(grain * o.rms), calG, pLo, pHi,
                            float(m.tpRhoFine), float(m.tpRhoCoarse),
                            float(rmsC), float(m.tpSkewMax), m.finv);
        } else {
            auto keys=philox(seed);
            vector<float> taps;
            double t=pitch/(2*o.grain);
            double rms=sqrt(acos(-1.))/t*erf(t)+expm1(-t*t)/(t*t);
            double gain=grainKernel(taps,t,rms,scale)*grain*o.rms;
            fc_grain(field,h,w,keys.data(),int(taps.size())-1,taps.data(),gain,o.correlation,m.finv);
        }
    }
    const bool useFine = (filter && !m.fine.empty());
    if (m.outputSpace == 0 && !(m.paper && m.burnActive)) {
        fc_finish(n,out,m.finv,m.paper?33:0,printerLUT(m,x),logTwo*x[1],m.paperCurve.data(),
                  m.pinv,useFine?81:m.grid,(useFine?m.fine:m.display).data(),m.matrix);
    } else {
        const fcscan::Quad *qlamp = m.paper ? reinterpret_cast<const fcscan::Quad *>(printerLUT(m, x)) : nullptr;
        const auto &viewVec = useFine ? m.fine : m.display;
        const fcscan::Quad *qview = reinterpret_cast<const fcscan::Quad *>(viewVec.data());
        const int viewN = useFine ? 81 : m.grid;
        const float paperEV = float(logTwo * x[1]);
        const bool isP3 = (m.outputSpace >= 1);
        const bool isEdr = (m.outputSpace >= 2);
        const float maxVal = isEdr ? float(!m.paper ? m.edrHeadroom : 1.0) : 1.0f;
        const bool useBurn = (m.paper && m.burnActive);
        parallel(n, 4096, [&](int lo, int hi) {
            if (!useBurn) {
                fcscan::finish_pregamut_range(size_t(lo), size_t(hi), field, m.finv, m.paper ? 33 : 0, qlamp,
                                              paperEV, m.paperCurve.data(), m.pinv, viewN, qview, m.matrix);
            } else {
                for (int i = lo; i < hi; i++) {
                    float *px = field + 3 * i;
                    float a = px[0] * m.finv[0];
                    float b = px[1] * m.finv[1];
                    float c = px[2] * m.finv[2];
                    int pxX = i % w, pxY = i / w;
                    float localEV = paperEV + float(logTwo) * evalEnlargerBurnEV(pxX, pxY, 0, 0, w, h, m.burnActive, m.enlargerBurn);
                    fcscan::Quad e = fcscan::tri_lut(qlamp, 33, a, b, c);
                    a = fcscan::curve_lut(e[0] + localEV, 0, m.paperCurve.data()) * m.pinv[0];
                    b = fcscan::curve_lut(e[1] + localEV, 1, m.paperCurve.data()) * m.pinv[1];
                    c = fcscan::curve_lut(e[2] + localEV, 2, m.paperCurve.data()) * m.pinv[2];
                    fcscan::Quad logxyz = fcscan::tri_lut(qview, viewN, a, b, c);
                    float xv = exp2f(logxyz[0]), yv = exp2f(logxyz[1]), zv = exp2f(logxyz[2]);
                    px[0] = xv * m.matrix[0] + yv * m.matrix[3] + zv * m.matrix[6];
                    px[1] = xv * m.matrix[1] + yv * m.matrix[4] + zv * m.matrix[7];
                    px[2] = xv * m.matrix[2] + yv * m.matrix[5] + zv * m.matrix[8];
                }
            }
            for (int i = lo; i < hi; i++) {
                float &r = field[3 * i + 0], &g = field[3 * i + 1], &b = field[3 * i + 2];
                if (!isP3) {
                    fcscan::gamut_rgb(r, g, b);
                    continue;
                }
                float y = 0.22897456407f * r + 0.69173852184f * g + 0.07928691409f * b;
                if (isEdr) {
                    y = max(y, 0.0f);
                    float low = min(r, min(g, b));
                    if (low < 0.0f) {
                        float sc = y / max(y - low, 1e-12f);
                        r = y + (r - y) * sc;
                        g = y + (g - y) * sc;
                        b = y + (b - y) * sc;
                    }
                    r = clamp(r, 0.0f, maxVal);
                    g = clamp(g, 0.0f, maxVal);
                    b = clamp(b, 0.0f, maxVal);
                } else {
                    y = clamp(y, 0.0f, 1.0f);
                    float mx = max(r, max(g, b));
                    float mn = min(r, min(g, b));
                    float edge = max((mx - y) / max(1.0f - y, 1e-12f), (y - mn) / max(y, 1e-12f));
                    if (edge > 0.85f) {
                        float ov = edge - 0.85f;
                        float sc = (0.85f + 0.15f * ov / (0.15f + ov)) / edge;
                        r = y + (r - y) * sc;
                        g = y + (g - y) * sc;
                        b = y + (b - y) * sc;
                    }
                    r = clamp(r, 0.0f, 1.0f);
                    g = clamp(g, 0.0f, 1.0f);
                    b = clamp(b, 0.0f, 1.0f);
                }
            }
        });
    }
}
} // namespace pad

// Match grain_preview._gain for reduced previews only. Measure the energy
// of a native area filter after Lanczos3 reduction at representative phases.
extern "C" double pad_preview_gain(void *ptr,double gate,int source,int display) {
    if (source<=display || display<=0) return 1;
    const auto &m=*static_cast<pad::Material*>(ptr);
    const double sigma=m.optic.grain, pi=acos(-1.);
    if (sigma<=0) return 1;
    struct GainKey {
        double sigma, gate;
        int source, display;
        bool operator==(const GainKey &o) const {
            return sigma == o.sigma && gate == o.gate && source == o.source && display == o.display;
        }
    };
    static std::mutex cacheMtx;
    static std::vector<std::pair<GainKey, double>> cache;
    const GainKey key{sigma, gate, source, display};
    {
        std::lock_guard<std::mutex> g(cacheMtx);
        for (const auto &entry : cache) {
            if (entry.first == key) return entry.second;
        }
    }
    const double t=gate*1000/source/(2*sigma), ratio=double(source)/display;
    auto rms=[&](double x) { return sqrt(pi)/x*erf(x)+expm1(-x*x)/(x*x); };
    auto sinc=[&](double x) { return x==0 ? 1. : sin(pi*x)/(pi*x); };
    std::vector<float> kernel;
    pad::grainKernel(kernel,t,rms(t),1.);
    const int k=int(kernel.size())-1, radius=int(ceil(3*ratio));
    const int period=display/std::gcd(source,display), phases=std::min(24,period);
    std::vector<double> response(2*(radius+k)+1);
    double energy=0;
    for (int i=0;i<phases;i++) {
        double phase=period<=24 ? fmod((i+.5)*ratio-.5,1.) : (i+.5)/24;
        std::fill(response.begin(),response.end(),0.);
        double sum=0;
        for (int j=-radius;j<=radius;j++) {
            double d=(j-phase)/ratio;
            if (abs(d)>=3) continue;
            double tap=sinc(d)*sinc(d/3);
            for (int p=-k;p<=k;p++) response[radius+k+j+p]+=tap*kernel[abs(p)];
            sum+=tap;
        }
        for (double x:response) energy+=x*x/(sum*sum);
    }
    const double result = energy/phases/rms(t*ratio);
    {
        std::lock_guard<std::mutex> g(cacheMtx);
        if (cache.size() >= 64) cache.erase(cache.begin());
        cache.push_back({key, result});
    }
    return result;
}

extern "C" int pad_render(void *ptr,const float *rgb,int w,int h,const double *x,
                          uint32_t seed,int filter,float *dst) {
    try {
        auto &m=*static_cast<pad::Material*>(ptr);
        pad::render(m,reinterpret_cast<const Pixel*>(rgb),reinterpret_cast<Pixel*>(dst),
                    w,h,{x[0],x[1],x[2],x[3]},x[4],x[5],x[6],x[7],seed,m.filtered.empty() ? 0 : filter,x[8]);
        return 1;
    } catch (...) { return 0; }
}

extern "C" void pad_frame_source_bounds(int srcW, int srcH, const double *crop4,
                                        int rotate, int flipH, int flipV, double angle,
                                        int regionX, int regionY, int regionW, int regionH,
                                        int *outX, int *outY, int *outW, int *outH) {
    pad::CropGeometry g{rotate, flipH != 0, flipV != 0, angle};
    int x = 0, y = 0, w = 0, h = 0;
    pad::sourceBoundsForRegion(srcW, srcH, crop4, g, regionX, regionY, regionW, regionH, x, y, w, h);
    if (outX) *outX = x;
    if (outY) *outY = y;
    if (outW) *outW = w;
    if (outH) *outH = h;
}

extern "C" void pad_frame_geometry_f32(const float *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
                                       int srcW, int srcH, const double *crop4,
                                       int rotate, int flipH, int flipV, double angle,
                                       int regionX, int regionY, int regionW, int regionH,
                                       float *dst) {
    pad::CropGeometry g{rotate, flipH != 0, flipV != 0, angle};
    parallel(regionH, 32, [&](int y0, int y1) {
        pad::frameRegionFloat3(src, tileW, tileH, tileOriginX, tileOriginY,
                               srcW, srcH, crop4, g,
                               regionX, regionY + y0, regionW, y1 - y0,
                               dst + size_t(y0) * regionW * 3);
    });
}

extern "C" void pad_frame_geometry_u16(const uint16_t *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
                                       int srcW, int srcH, const double *crop4,
                                       int rotate, int flipH, int flipV, double angle,
                                       int regionX, int regionY, int regionW, int regionH,
                                       uint16_t *dst) {
    pad::CropGeometry g{rotate, flipH != 0, flipV != 0, angle};
    parallel(regionH, 32, [&](int y0, int y1) {
        pad::frameRegionRGBA16(src, tileW, tileH, tileOriginX, tileOriginY,
                               srcW, srcH, crop4, g,
                               regionX, regionY + y0, regionW, y1 - y0,
                               dst + size_t(y0) * regionW * 4);
    });
}
