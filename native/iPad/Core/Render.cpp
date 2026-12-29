#include "Material.hpp"
#include "Framing.hpp"
// Compile the released CPU kernel directly. Only the host-side coordination
// from fast.py lives here. No changes to the Mac renderer or its fingerprint.
#include "../../../filmcomputer/fast_kernel.cpp"
#include "../../../filmcomputer/negative_fidelity_kernel.cpp"

#include <memory>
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
    if (m.slide) std::copy_n(lightbox ? lightbox : m.slideScan, 9, m.matrix);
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
    fc_expose(n,in,out,36,m.exposure(filter).data());
    {
        vector<float> plane,temp,taps;
        if (diffusion || halation) { plane.resize(n); temp.resize(n); }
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
        auto mix=[&](int c,double sigma,double amount,bool inhibit=false) {
            if (!amount || (!inhibit && sigma<=.001)) return;
            int r=1;
            makeKernel(sigma,r);
            fc_mix(field,plane.data(),temp.data(),h,w,c,r,taps.data(),amount,inhibit);
        };
        float shift[3];
        for (int c=0;c<3;c++) {
            double breadth=sqrt(diffusion)/pitch;
            mix(c,o.scatter[c]*breadth,1.);
            mix(c,o.tail[c]*breadth,o.fraction[c]);
            if (!m.hasSpectralHalation) {
                double energy=o.energy[c]*halation;
                mix(c,o.back/pitch,.76*energy);
                mix(c,o.back*2.6/pitch,.24*energy/(1-.76*energy));
            }
            shift[c]=m.offsets[c]+logTwo*x[0]+(m.paper?0:m.bias(m.correction[c],x));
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
            fc_expose(n,in,hbuf.data(),36,m.halTir.at(filter).data());
            for (size_t k=0;k<m.tirWeights.size();k++) accum(m.tirSigmas[k],eff*m.tirWeights[k]);
            fc_expose(n,in,hbuf.data(),36,m.halPlate.at(filter).data());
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
        for (int c=0;c<3;c++) mix(c,o.local/pitch,o.inhibition[c]*diffusion,true);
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
    fc_finish(n,out,m.finv,m.paper?33:0,printerLUT(m,x),logTwo*x[1],m.paperCurve.data(),
              m.pinv,filter?81:m.grid,(filter&&!m.fine.empty()?m.fine:m.display).data(),m.matrix);
}
} // namespace pad

// Match grain_preview._gain for reduced previews only. Measure the energy
// of a native area filter after Lanczos3 reduction at representative phases.
extern "C" double pad_preview_gain(void *ptr,double gate,int source,int display) {
    if (source<=display || display<=0) return 1;
    const auto &m=*static_cast<pad::Material*>(ptr);
    const double sigma=m.optic.grain, pi=acos(-1.);
    if (sigma<=0) return 1;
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
    return energy/phases/rms(t*ratio);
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
