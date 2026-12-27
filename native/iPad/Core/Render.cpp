#include "Material.hpp"
// Compile the released CPU kernel directly. Only the host-side coordination
// from fast.py lives here. No changes to the Mac renderer or its fingerprint.
#include "../../../filmcomputer/fast_kernel.cpp"

#include <memory>
#include <numeric>
#include "Draft.hpp"

extern "C" void *pad_stock_timed_paper(const char *path, const char *paper, const double *sceneWB) {
    try { return new pad::Material(path, 0, sceneWB, paper); } catch (...) { return nullptr; }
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
extern "C" void *pad_stock_paper(const char *path, const char *paper, int oneLight) {
    try { return new pad::Material(path, oneLight, nullptr, paper); } catch (...) { return nullptr; }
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
    constexpr int n = 33;
    const auto &tf = *m.transFactor;
    double M[81 * n * 3];
    for (int j = 0; j < 81; j++) {
        double l0 = lamp[j][0], l1 = lamp[j][1], l2 = lamp[j][2];
        double *row = M + j * (n * 3);
        for (int i2 = 0; i2 < n; i2++) {
            double d = tf.d[i2 * 81 + j];
            row[i2 * 3 + 0] = d * l0;
            row[i2 * 3 + 1] = d * l1;
            row[i2 * 3 + 2] = d * l2;
        }
    }
    thread_local vector<double> out(lampSize * 3);
    cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                n * n, n * 3, 81, 1.0,
                tf.ab.data(), 81, M, n * 3, 0.0, out.data(), n * 3);
    const int total = lampSize * 3;
    double *op = out.data();
    for (int k = 0; k < total; k++) op[k] = max(op[k], 1e-15);
    vvlog10(op, op, &total);
    for (int i = 0; i < lampSize; i++)
        m.light[i] = Texel{float(op[3*i]), float(op[3*i+1]), float(op[3*i+2]), 0.f};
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

static int padFold4Box(const int radii[4], float outTaps[25]) {
    double cur[51] = {};
    int curR = 0;
    cur[0] = 1.0;
    for (int k = 0; k < 4; ++k) {
        int r = radii[k];
        int nextR = curR + r;
        double next[51] = {};
        double inv = 1.0 / double(2 * r + 1);
        for (int i = -curR; i <= curR; ++i) {
            double v = cur[i + curR] * inv;
            for (int d = -r; d <= r; ++d) next[i + d + nextR] += v;
        }
        memcpy(cur, next, sizeof(double) * size_t(2 * nextR + 1));
        curR = nextR;
    }
    for (int i = 0; i <= curR; ++i) outTaps[i] = float(cur[curR + i]);
    return curR;
}

static void padRowGaussQ(const Quad *src, Quad *dst, int width, int radius, const float *weights) {
    auto edge = [&](int i) {
        Quad val = src[i] * weights[0];
        for (int j = 1; j <= radius; ++j)
            val += (src[reflect(i - j, width)] + src[reflect(i + j, width)]) * weights[j];
        dst[i] = val;
    };
    int i = 0;
    for (; i < min(radius, width); ++i) edge(i);
    const int midEnd = width - radius;
    if (i < midEnd) {
        const float w0 = weights[0];
        constexpr int TILE = 256;
        for (int t0 = i; t0 < midEnd; t0 += TILE) {
            int t1 = min(midEnd, t0 + TILE);
            for (int a = t0; a < t1; ++a) dst[a] = src[a] * w0;
            for (int j = 1; j <= radius; ++j) {
                float k = weights[j];
                for (int a = t0; a < t1; ++a) dst[a] += (src[a - j] + src[a + j]) * k;
            }
        }
        i = midEnd;
    }
    for (; i < width; ++i) edge(i);
}

static void padColGaussQ(const Quad *src, Quad *dst, int h, int w, int y, int radius, const float *weights) {
    const Quad *p = src + size_t(y) * w;
    const float w0 = weights[0];
    constexpr int TILE = 256;
    for (int t0 = 0; t0 < w; t0 += TILE) {
        int t1 = min(w, t0 + TILE);
        for (int x = t0; x < t1; ++x) dst[x] = p[x] * w0;
        for (int j = 1; j <= radius; ++j) {
            const Quad *a = src + size_t(reflect(y - j, h)) * w;
            const Quad *b = src + size_t(reflect(y + j, h)) * w;
            float k = weights[j];
            for (int x = t0; x < t1; ++x) dst[x] += (a[x] + b[x]) * k;
        }
    }
}

static void padRowGaussPerCh(const Quad *src, Quad *dst, int width, int radius, const Quad *weights) {
    auto edge = [&](int i) {
        Quad val = src[i] * weights[0];
        for (int j = 1; j <= radius; ++j)
            val += (src[reflect(i - j, width)] + src[reflect(i + j, width)]) * weights[j];
        dst[i] = val;
    };
    int i = 0;
    for (; i < min(radius, width); ++i) edge(i);
    if (i < width - radius) {
        Quad w0 = weights[0];
        for (int a = i; a < width - radius; ++a) dst[a] = src[a] * w0;
        for (int j = 1; j <= radius; ++j) {
            Quad k = weights[j];
            for (int a = i; a < width - radius; ++a) dst[a] += (src[a - j] + src[a + j]) * k;
        }
        i = width - radius;
    }
    for (; i < width; ++i) edge(i);
}

static void padColGaussPerCh(const Quad *src, Quad *dst, int h, int w, int y, int radius, const Quad *weights) {
    const Quad *p = src + size_t(y) * w;
    Quad w0 = weights[0];
    for (int x = 0; x < w; ++x) dst[x] = p[x] * w0;
    for (int j = 1; j <= radius; ++j) {
        const Quad *a = src + size_t(reflect(y - j, h)) * w;
        const Quad *b = src + size_t(reflect(y + j, h)) * w;
        Quad k = weights[j];
        for (int x = 0; x < w; ++x) dst[x] += (a[x] + b[x]) * k;
    }
}

static void padBoxRGB(const Quad *src, Quad *temp, Quad *out, int w, int h, int radius) {
    const double scale = 1.0 / double(1 + 2 * radius);
    Material::parallelWork(h, max(1, 24576 / max(1, w)), [=](int begin, int end) {
        for (int y = begin; y < end; ++y) {
            const Quad *a = src + size_t(y) * w;
            Quad *dst = temp + size_t(y) * w;
            double s0 = 0., s1 = 0., s2 = 0.;
            for (int i = -radius; i <= radius; ++i) {
                Quad q = a[reflect(i, w)];
                s0 += q[0]; s1 += q[1]; s2 += q[2];
            }
            dst[0] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            int i = 1, lim1 = min(w, radius + 1), lim2 = w - radius;
            for (; i < lim1; ++i) {
                Quad add = a[reflect(i + radius, w)], sub = a[reflect(i - radius - 1, w)];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
            for (; i < lim2; ++i) {
                Quad add = a[i + radius], sub = a[i - radius - 1];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
            for (; i < w; ++i) {
                Quad add = a[reflect(i + radius, w)], sub = a[reflect(i - radius - 1, w)];
                s0 += double(add[0]) - double(sub[0]);
                s1 += double(add[1]) - double(sub[1]);
                s2 += double(add[2]) - double(sub[2]);
                dst[i] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
        }
    });
    int hw = int(max(1u, min(16u, thread::hardware_concurrency())));
    int workers = min(hw, max(1, h / max(64, 2 * radius)));
    auto runBand = [&](int y0, int y1) {
        vector<double> st(size_t(w) * 3, 0.0);
        double *sum = st.data();
        for (int j = y0 - radius; j <= y0 + radius; ++j) {
            const Quad *b = temp + size_t(reflect(j, h)) * w;
            for (int x = 0; x < w; ++x) {
                sum[3 * x + 0] += b[x][0]; sum[3 * x + 1] += b[x][1]; sum[3 * x + 2] += b[x][2];
            }
        }
        Quad *d0 = out + size_t(y0) * w;
        for (int x = 0; x < w; ++x)
            d0[x] = Quad{float(sum[3 * x] * scale), float(sum[3 * x + 1] * scale), float(sum[3 * x + 2] * scale), 0.f};
        for (int y = y0 + 1; y < y1; ++y) {
            const Quad *a = temp + size_t(reflect(y - radius - 1, h)) * w;
            const Quad *b = temp + size_t(reflect(y + radius, h)) * w;
            Quad *d = out + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                double s0 = sum[3 * x + 0] + double(b[x][0]) - double(a[x][0]);
                double s1 = sum[3 * x + 1] + double(b[x][1]) - double(a[x][1]);
                double s2 = sum[3 * x + 2] + double(b[x][2]) - double(a[x][2]);
                sum[3 * x + 0] = s0; sum[3 * x + 1] = s1; sum[3 * x + 2] = s2;
                d[x] = Quad{float(s0 * scale), float(s1 * scale), float(s2 * scale), 0.f};
            }
        }
    };
    if (workers <= 1) {
        runBand(0, h);
    } else {
        auto task = [&](size_t t) {
            runBand(int(int64_t(t) * h / workers), int(int64_t(t + 1) * h / workers));
        };
        dispatch_apply_f(size_t(workers), dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), &task,
                         [](void *p, size_t i) { (*static_cast<decltype(task) *>(p))(i); });
    }
}

static void padFastMixRGB(const float *srcField, float *dstField, Quad *pa, Quad *pb,
                          int h, int w, int radius, const float *kernel, const float amt[3], int combine) {
    const int n = h * w;
    Material::parallelWork(n, 32768, [=](int s, int e) {
        for (int i = s; i < e; ++i)
            pa[i] = Quad{srcField[3 * i], srcField[3 * i + 1], srcField[3 * i + 2], 0.f};
    });
    int useR = radius;
    float folded[25];
    const float *taps = kernel;
    if (radius < 0) {
        int rads[4] = {int(kernel[0]), int(kernel[1]), int(kernel[2]), int(kernel[3])};
        if (rads[0] + rads[1] + rads[2] + rads[3] <= 24) {
            useR = padFold4Box(rads, folded);
            taps = folded;
        } else {
            for (int k = 0; k < 4; ++k) padBoxRGB(pa, pb, pa, w, h, rads[k]);
        }
    }
    if (useR >= 0) {
        Material::parallelWork(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
            for (int y = y0; y < y1; ++y) padColGaussQ(pa, pb + size_t(y) * w, h, w, y, useR, taps);
        });
        Material::parallelWork(h, max(1, 12288 / max(1, w)), [=](int y0, int y1) {
            for (int y = y0; y < y1; ++y) padRowGaussQ(pb + size_t(y) * w, pa + size_t(y) * w, w, useR, taps);
        });
    }
    const float a0 = amt[0], a1 = amt[1], a2 = amt[2];
    Material::parallelWork(n, 16384, [=](int s, int e) {
        if (combine == 1) {
            constexpr int CHUNK = 1024;
            float diff[CHUNK * 3];
            const float inv008 = 1.f / 0.08f;
            for (int pos = s; pos < e; pos += CHUNK) {
                int cnt = min(CHUNK, e - pos), total = cnt * 3;
                float *dp = dstField + size_t(pos) * 3;
                for (int i = 0; i < cnt; ++i) {
                    Quad q = pa[pos + i];
                    diff[3 * i + 0] = (dp[3 * i + 0] - q[0]) * inv008;
                    diff[3 * i + 1] = (dp[3 * i + 1] - q[1]) * inv008;
                    diff[3 * i + 2] = (dp[3 * i + 2] - q[2]) * inv008;
                }
                vvtanhf(diff, diff, &total);
                for (int i = 0; i < cnt; ++i) {
                    dp[3 * i + 0] += a0 * 0.08f * diff[3 * i + 0];
                    dp[3 * i + 1] += a1 * 0.08f * diff[3 * i + 1];
                    dp[3 * i + 2] += a2 * 0.08f * diff[3 * i + 2];
                }
            }
        } else if (combine == 2) {
            for (int i = s; i < e; ++i) {
                Quad q = pa[i];
                dstField[3 * i + 0] += q[0] * a0;
                dstField[3 * i + 1] += q[1] * a1;
                dstField[3 * i + 2] += q[2] * a2;
            }
        } else {
            const float o0 = 1.f - a0, o1 = 1.f - a1, o2 = 1.f - a2;
            for (int i = s; i < e; ++i) {
                Quad q = pa[i];
                dstField[3 * i + 0] = dstField[3 * i + 0] * o0 + q[0] * a0;
                dstField[3 * i + 1] = dstField[3 * i + 1] * o1 + q[1] * a1;
                dstField[3 * i + 2] = dstField[3 * i + 2] * o2 + q[2] * a2;
            }
        }
    });
}

static void padFastDevelop(int n, float *field, const float shifts[3], float strength, const float *film) {
    const float s0 = shifts[0], s1 = shifts[1], s2 = shifts[2];
    const float str07 = strength * 0.7f, inv07 = 1.f / 0.7f, invMid = 1.f / 0.18f;
    Material::parallelWork(n, 16384, [=](int begin, int end) {
        constexpr int CHUNK = 1024;
        float buf[CHUNK * 3], diff[CHUNK * 3];
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos), total = cnt * 3;
            float *fp = field + size_t(pos) * 3;
            for (int k = 0; k < total; ++k) {
                float v = fp[k] * invMid;
                buf[k] = v > 1e-12f ? v : 1e-12f;
            }
            vvlog10f(buf, buf, &total);
            if (strength != 0.f) {
                for (int i = 0; i < cnt; ++i) {
                    float r = buf[3 * i], g = buf[3 * i + 1], b = buf[3 * i + 2];
                    float avg = (r + g + b) * (1.f / 3.f);
                    diff[3 * i + 0] = (r - avg) * inv07;
                    diff[3 * i + 1] = (g - avg) * inv07;
                    diff[3 * i + 2] = (b - avg) * inv07;
                }
                vvtanhf(diff, diff, &total);
                for (int i = 0; i < cnt; ++i) {
                    fp[3 * i + 0] = curve(buf[3 * i + 0] + s0 + str07 * diff[3 * i + 0], 0, film);
                    fp[3 * i + 1] = curve(buf[3 * i + 1] + s1 + str07 * diff[3 * i + 1], 1, film);
                    fp[3 * i + 2] = curve(buf[3 * i + 2] + s2 + str07 * diff[3 * i + 2], 2, film);
                }
            } else {
                for (int i = 0; i < cnt; ++i) {
                    fp[3 * i + 0] = curve(buf[3 * i + 0] + s0, 0, film);
                    fp[3 * i + 1] = curve(buf[3 * i + 1] + s1, 1, film);
                    fp[3 * i + 2] = curve(buf[3 * i + 2] + s2, 2, film);
                }
            }
        }
    });
}

static void padFastGrain(float *field, int h, int w, const uint64_t *keys, int radius,
                         const float *weights, float gain, float corr, const float *invMax) {
    const int nWorkers = int(max(1u, min(16u, thread::hardware_concurrency())));
    const int step = max(64, max(4 * radius, (h + nWorkers - 1) / nWorkers));
    const int slabs = (h + step - 1) / step;
    const float share = sqrtf(corr), residual = sqrtf(1.f - corr);
    const uint64_t k0Init = keys[0], k1Init = keys[1];
    const float inv0 = invMax[0], inv1 = invMax[1], inv2 = invMax[2];
    constexpr float INV24 = 1.f / 16777216.f;
    constexpr float TAU = 6.2831853071795864769f;
    Material::parallelWork(slabs, 1, [=](int begin, int end) {
        const int maxRows = min(h, step + 2 * radius);
        vector<Quad> raw(size_t(maxRows) * w), row(w), filtered(w);
        vector<float> uA(w * 2), uB(w * 2), sB(w * 2), cB(w * 2);
        for (int slab = begin; slab < end; ++slab) {
            int y0 = slab * step, y1 = min(h, y0 + step);
            int first = max(0, y0 - radius), last = min(h, y1 + radius);
            int n2 = w * 2;
            for (int ry = first; ry < last; ++ry) {
                uint64_t basePos = uint64_t(ry) * uint64_t(w) + 1ULL;
                for (int x = 0; x < w; ++x) {
                    uint64_t a = basePos + uint64_t(x), b = 0, c = 0, d = 0;
                    uint64_t k0 = k0Init, k1 = k1Init;
                    for (int r = 0; r < 10; ++r) {
                        __uint128_t ac = __uint128_t(a) * 0xD2E7470EE14C6C93ULL;
                        __uint128_t cc = __uint128_t(c) * 0xCA5A826395121157ULL;
                        a = uint64_t(cc >> 64) ^ b ^ k0;
                        c = uint64_t(ac >> 64) ^ d ^ k1;
                        b = uint64_t(cc);
                        d = uint64_t(ac);
                        k0 += 0x9E3779B97F4A7C15ULL;
                        k1 += 0xBB67AE8584CAA73BULL;
                    }
                    uA[2 * x + 0] = (float(a >> 40) + 0.5f) * INV24;
                    uA[2 * x + 1] = (float(c >> 40) + 0.5f) * INV24;
                    uB[2 * x + 0] = (float(b >> 40) + 0.5f) * (INV24 * TAU);
                    uB[2 * x + 1] = (float(d >> 40) + 0.5f) * (INV24 * TAU);
                }
                vvlogf(uA.data(), uA.data(), &n2);
                for (int k = 0; k < n2; ++k) uA[k] = -2.f * uA[k];
                vvsqrtf(uA.data(), uA.data(), &n2);
                vvsincosf(sB.data(), cB.data(), uB.data(), &n2);
                Quad *dst = raw.data() + size_t(ry - first) * w;
                for (int x = 0; x < w; ++x) {
                    float ra = uA[2 * x], rc = uA[2 * x + 1];
                    dst[x] = Quad{ra * cB[2 * x], ra * sB[2 * x], rc * cB[2 * x + 1], rc * sB[2 * x + 1]};
                }
            }
            for (int y = y0; y < y1; ++y) {
                padColGaussQ(raw.data(), row.data(), last - first, w, y - first, radius, weights);
                padRowGaussQ(row.data(), filtered.data(), w, radius, weights);
                float *fp = field + size_t(y) * w * 3;
                for (int x = 0; x < w; ++x) {
                    Quad val = filtered[x];
                    const float common = val[3] * share;
                    float v0 = bounded(fp[3 * x + 0] * inv0);
                    float v1 = bounded(fp[3 * x + 1] * inv1);
                    float v2 = bounded(fp[3 * x + 2] * inv2);
                    fp[3 * x + 0] += gain * (common + residual * val[0]) * sqrtf(4.f * v0 * (1.f - v0));
                    fp[3 * x + 1] += gain * (common + residual * val[1]) * sqrtf(4.f * v1 * (1.f - v1));
                    fp[3 * x + 2] += gain * (common + residual * val[2]) * sqrtf(4.f * v2 * (1.f - v2));
                }
            }
        }
    });
}

static void padFastFinish(int n, float *field, const float *invFilm,
                          int lampN, const Quad *lamp, float paperEV, const float *paper,
                          const float *invPaper, int viewN, const Quad *view, const float *matrix) {
    const float if0 = invFilm[0], if1 = invFilm[1], if2 = invFilm[2];
    const float ip0 = invPaper[0], ip1 = invPaper[1], ip2 = invPaper[2];
    const float m0 = matrix[0], m1 = matrix[1], m2 = matrix[2],
                m3 = matrix[3], m4 = matrix[4], m5 = matrix[5],
                m6 = matrix[6], m7 = matrix[7], m8 = matrix[8];
    Material::parallelWork(n, 16384, [=](int begin, int end) {
        constexpr int CHUNK = 1024;
        float buf[CHUNK * 3];
        for (int pos = begin; pos < end; pos += CHUNK) {
            int cnt = min(CHUNK, end - pos), total = cnt * 3;
            float *fp = field + size_t(pos) * 3;
            for (int i = 0; i < cnt; ++i) {
                float a = fp[3 * i + 0] * if0, b = fp[3 * i + 1] * if1, c = fp[3 * i + 2] * if2;
                if (lampN) {
                    Quad e = tri(lamp, lampN, a, b, c);
                    a = curve(e[0] + paperEV, 0, paper) * ip0;
                    b = curve(e[1] + paperEV, 1, paper) * ip1;
                    c = curve(e[2] + paperEV, 2, paper) * ip2;
                }
                Quad logxyz = tri(view, viewN, a, b, c);
                buf[3 * i + 0] = logxyz[0]; buf[3 * i + 1] = logxyz[1]; buf[3 * i + 2] = logxyz[2];
            }
            vvexp2f(buf, buf, &total);
            for (int i = 0; i < cnt; ++i) {
                float x = buf[3 * i + 0], y = buf[3 * i + 1], z = buf[3 * i + 2];
                Pixel p = gamut(x * m0 + y * m3 + z * m6, x * m1 + y * m4 + z * m7, x * m2 + y * m5 + z * m8);
                fp[3 * i + 0] = p.r; fp[3 * i + 1] = p.g; fp[3 * i + 2] = p.b;
            }
        }
    });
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
    {
        const Quad *table = m.exposure(filter).data();
        Material::parallelWork(n, 24576, [=](int begin, int end) {
            for (int i = begin; i < end; ++i) {
                float r = max(0.f, in[i].r), g = max(0.f, in[i].g), b = max(0.f, in[i].b);
                float power = (r + g) + b;
                float f = 36.f / max(1e-30f, power);
                float px = r * f, py = g * f;
                int a = min(int(px), 36), s = min(int(py), 36);
                px -= a; py -= s;
                const Quad *p = table + a * 38 + s;
                Quad c = p[0], v = p[1], u = p[38];
                Quad val = (c + (u - c) * px + (v - c) * py - (p[39] + c - u - v) * min(0.f, 1.f - px - py)) * power;
                out[i] = {val[0], val[1], val[2]};
            }
        });
    }
    {
        unique_ptr<Quad[], decltype(&free)> bufA(nullptr, &free), bufB(nullptr, &free);
        vector<float> taps;
        if (diffusion || halation) {
            bufA.reset(static_cast<Quad *>(malloc(size_t(n) * sizeof(Quad))));
            bufB.reset(static_cast<Quad *>(malloc(size_t(n) * sizeof(Quad))));
            if (!bufA || !bufB) throw bad_alloc();
        }
        Quad *pa = bufA.get(), *pb = bufB.get();
        auto makeKernel=[&](double sigma,int &r,vector<float> &kt) {
            r=1;
            if (sigma<.65) kt={float(1-sigma*sigma),float(.5*sigma*sigma)};
            else if (sigma<=6) { gaussian(sigma,kt); r=int(kt.size())-1; }
            else {
                double v=3*sigma*sigma+1;
                int low=int((sqrt(v)-1)/2)*2+1;
                int count=int(lrint(4*(v-low*low)/(4*low+4)));
                kt.resize(4);
                for (int i=0;i<4;i++) kt[i]=low/2+(i<count);
                r=-1;
            }
        };
        auto mixPerCh=[&](const double sigmas[3],const double amts[3]) {
            Quad weights[25];
            for (int t = 0; t < 25; ++t) weights[t] = Quad{0.f, 0.f, 0.f, 0.f};
            float packedAmt[3] = {0.f, 0.f, 0.f};
            int maxR = 0;
            bool anyPacked = false;
            int wideR[3] = {0, 0, 0};
            vector<float> wideTaps[3];
            bool wideCh[3] = {false, false, false};
            for (int c = 0; c < 3; ++c) {
                if (amts[c] == 0. || sigmas[c] <= .001) { weights[0][c] = 1.f; continue; }
                int r = 1; vector<float> kt;
                makeKernel(sigmas[c], r, kt);
                if (r >= 0 && r <= 24) {
                    anyPacked = true; packedAmt[c] = float(amts[c]); maxR = max(maxR, r);
                    for (int t = 0; t <= r; ++t) weights[t][c] = kt[t];
                } else if (r < 0) {
                    int rads[4] = {int(kt[0]), int(kt[1]), int(kt[2]), int(kt[3])};
                    if (rads[0] + rads[1] + rads[2] + rads[3] <= 24) {
                        float folded[25];
                        int fr = padFold4Box(rads, folded);
                        anyPacked = true; packedAmt[c] = float(amts[c]); maxR = max(maxR, fr);
                        for (int t = 0; t <= fr; ++t) weights[t][c] = folded[t];
                    } else {
                        wideCh[c] = true; wideR[c] = r; wideTaps[c] = std::move(kt); weights[0][c] = 1.f;
                    }
                } else {
                    wideCh[c] = true; wideR[c] = r; wideTaps[c] = std::move(kt); weights[0][c] = 1.f;
                }
            }
            if (anyPacked) {
                Material::parallelWork(n, 32768, [=](int s, int e) {
                    for (int i = s; i < e; ++i) pa[i] = Quad{field[3 * i], field[3 * i + 1], field[3 * i + 2], 0.f};
                });
                Material::parallelWork(h, max(1, 12288 / max(1, w)), [=, &weights](int y0, int y1) {
                    for (int y = y0; y < y1; ++y) padColGaussPerCh(pa, pb + size_t(y) * w, h, w, y, maxR, weights);
                });
                Material::parallelWork(h, max(1, 12288 / max(1, w)), [=, &weights](int y0, int y1) {
                    for (int y = y0; y < y1; ++y) padRowGaussPerCh(pb + size_t(y) * w, pa + size_t(y) * w, w, maxR, weights);
                });
                const float a0 = packedAmt[0], a1 = packedAmt[1], a2 = packedAmt[2];
                const float o0 = 1.f - a0, o1 = 1.f - a1, o2 = 1.f - a2;
                Material::parallelWork(n, 16384, [=](int s, int e) {
                    for (int i = s; i < e; ++i) {
                        Quad q = pa[i];
                        if (a0) field[3 * i + 0] = field[3 * i + 0] * o0 + q[0] * a0;
                        if (a1) field[3 * i + 1] = field[3 * i + 1] * o1 + q[1] * a1;
                        if (a2) field[3 * i + 2] = field[3 * i + 2] * o2 + q[2] * a2;
                    }
                });
            }
            for (int c = 0; c < 3; ++c) {
                if (!wideCh[c]) continue;
                fc_mix(field, reinterpret_cast<float *>(pa), reinterpret_cast<float *>(pb), h, w, c, wideR[c], wideTaps[c].data(), float(amts[c]), 0);
            }
        };
        if (diffusion) {
            double breadth = sqrt(diffusion) / pitch;
            double sSig[3] = {o.scatter[0] * breadth, o.scatter[1] * breadth, o.scatter[2] * breadth};
            double sAmt[3] = {1., 1., 1.};
            mixPerCh(sSig, sAmt);
            double tSig[3] = {o.tail[0] * breadth, o.tail[1] * breadth, o.tail[2] * breadth};
            double tAmt[3] = {o.fraction[0], o.fraction[1], o.fraction[2]};
            mixPerCh(tSig, tAmt);
        }
        if (halation && !m.hasSpectralHalation) {
            float near[3], far[3];
            for (int c = 0; c < 3; ++c) {
                double energy = o.energy[c] * halation;
                near[c] = float(.76 * energy);
                far[c] = float(.24 * energy / (1. - .76 * energy));
            }
            if ((near[0] || near[1] || near[2]) && o.back / pitch > .001) {
                int r = 1; makeKernel(o.back / pitch, r, taps);
                padFastMixRGB(field, field, pa, pb, h, w, r, taps.data(), near, 0);
            }
            if ((far[0] || far[1] || far[2]) && o.back * 2.6 / pitch > .001) {
                int r = 1; makeKernel(o.back * 2.6 / pitch, r, taps);
                padFastMixRGB(field, field, pa, pb, h, w, r, taps.data(), far, 0);
            }
        }
        if (m.hasSpectralHalation && halation>0) {
            double eff=halation/m.halSliderRef;
            vector<Pixel> hbuf(n);
            auto hf=reinterpret_cast<float*>(hbuf.data());
            auto accum=[&](double sigmaUm,double gain) {
                float g=float(gain);
                if (g == 0.f) return;
                double sigma=sigmaUm/pitch;
                if (sigma<=.001) {
                    Material::parallelWork(3 * n, 32768, [=](int s, int e) {
                        for (int i = s; i < e; ++i) field[i] += g * hf[i];
                    });
                    return;
                }
                int r=1; makeKernel(sigma,r,taps);
                float ga[3] = {g, g, g};
                padFastMixRGB(hf, field, pa, pb, h, w, r, taps.data(), ga, 2);
            };
            fc_expose(n,in,hbuf.data(),36,m.halTir.at(filter).data());
            for (size_t k=0;k<m.tirWeights.size();k++) accum(m.tirSigmas[k],eff*m.tirWeights[k]);
            fc_expose(n,in,hbuf.data(),36,m.halPlate.at(filter).data());
            accum(m.plateSigma,eff);
            float invD[3];
            for (int c=0;c<3;c++) invD[c]=float(1.0/(1.0+eff*m.halRatios[c]));
            Material::parallelWork(n,16384,[&](int first,int end) {
                for (int i=first;i<end;i++)
                    for (int c=0;c<3;c++)
                        field[3*i+c]=max(0.f,field[3*i+c])*invD[c];
            });
        }
        float shift[3];
        for (int c=0;c<3;c++)
            shift[c]=m.offsets[c]+logTwo*x[0]+(m.paper?0:m.bias(m.correction[c],x));
        padFastDevelop(n,field,shift,m.strength,m.filmCurve.data());
        if (diffusion) {
            float inh[3] = {float(o.inhibition[0]*diffusion), float(o.inhibition[1]*diffusion), float(o.inhibition[2]*diffusion)};
            if (inh[0] || inh[1] || inh[2]) {
                int r = 1; makeKernel(o.local / pitch, r, taps);
                padFastMixRGB(field, field, pa, pb, h, w, r, taps.data(), inh, 1);
            }
        }
    }
    if (grain) {
        auto keys=philox(seed);
        vector<float> taps;
        double t=pitch/(2*o.grain);
        double rms=sqrt(acos(-1.))/t*erf(t)+expm1(-t*t)/(t*t);
        double gain=grainKernel(taps,t,rms,scale)*grain*o.rms;
        padFastGrain(field,h,w,keys.data(),int(taps.size())-1,taps.data(),gain,o.correlation,m.finv);
    }
    padFastFinish(n,field,m.finv,m.paper?33:0,printerLUT(m,x),logTwo*x[1],m.paperCurve.data(),
                  m.pinv,filter?81:m.grid,(filter?m.displayFine():m.display).data(),m.matrix);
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
