#include "Scene.hpp"
#include "libraw/libraw.h"
#include "../../../filmcomputer/Highlight15D.hpp"
#include "../../../filmcomputer/PartialHighlight.hpp"
#include "../../../filmcomputer/RawDenoise.hpp"
#include "../../../filmcomputer/RawColor.hpp"
#include <atomic>
#include <cmath>
#include <cstdio>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#include <malloc/malloc.h>
#include <TargetConditionals.h>
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
#include <os/proc.h>
#endif
#elif defined(__ANDROID__)
#include <fstream>
#include <string>
#endif

using namespace pad;

namespace {
template<typename F> void parallelInput(int n, int threshold, F fn) {
    int workers = min(10, max(1, n / max(1, threshold)));
    if (workers <= 1) { fn(0, n); return; }
#ifdef __APPLE__
    auto task = [&](size_t i) { fn(int(int64_t(i) * n / workers), int(int64_t(i + 1) * n / workers)); };
    dispatch_apply_f(workers, DISPATCH_APPLY_AUTO, &task,
                     [](void *f, size_t i) { (*static_cast<decltype(task) *>(f))(i); });
#else
    vector<thread> threads;
    for (int i = 1; i < workers; ++i) {
        int begin = int(int64_t(i) * n / workers), end = int(int64_t(i + 1) * n / workers);
        try { threads.emplace_back(fn, begin, end); }
        catch (...) { fn(begin, end); }
    }
    fn(0, n / workers);
    for (auto &t : threads) t.join();
#endif
}
} // namespace

extern "C" void pad_sdr(const uint16_t *rgba,int n,float *dst) {
    // photo._rendered after ColorSync conversion and compositing over white.
    static const auto lut=[] {
        array<float,65536> values{};
        for (int i=0;i<65536;i++) {
            float v=i/65535.f;
            values[i]=v<=.04045f?v/12.92f:powf((v+.055f)/1.055f,2.4f);
        }
        return values;
    }();
    parallelInput(n, 32768, [&](int begin, int end) {
        const uint16_t *in = rgba + size_t(begin) * 4;
        float *out = dst + size_t(begin) * 3;
        for (int i=begin;i<end;i++,in+=4,out+=3) {
            float r=lut[in[0]],g=lut[in[1]],b=lut[in[2]];
            float y=.2126f*r+.7152f*g+.0722f*b;
            float s=y>.18f?(.18f+(y-.18f)*.82f/max(1.f-y,.14f))/y:1.f;
            out[0]=(.6274039f*r+.3292830f*g+.0433131f*b)*s;
            out[1]=(.0690973f*r+.9195404f*g+.0113623f*b)*s;
            out[2]=(.0163914f*r+.0880133f*g+.8955953f*b)*s;
        }
    });
}

extern "C" void pad_encode(const float *src,int n,uint16_t *rgba) {
    parallelInput(n, 16384, [&](int begin, int end) {
        const float *in = src + size_t(begin) * 3;
        uint16_t *out = rgba + size_t(begin) * 4;
        for (int i=begin;i<end;i++,in+=3,out+=4) {
            for (int c=0;c<3;c++) {
                float v=clamp(in[c],0.f,1.f);
                float code=v<=.0031308f?12.92f*v:1.055f*powf(v,1.f/2.4f)-.055f;
                out[c]=uint16_t(lrintf(code*65535));
            }
            out[3]=65535;
        }
    });
}

extern "C" int pad_face_input(const float *src,int n,uint8_t *out) {
    Series lum(n);
    for (int i=0;i<n;i++) lum[i]=.2627*src[3*i]+.678*src[3*i+1]+.0593*src[3*i+2];
    double q=percentile(lum,.95);
    if (q<1e-6) return 0;
    for (int i=0;i<n;i++,src+=3,out+=3) {
        double r=src[0],g=src[1],b=src[2];
        auto encode=[&](double a){return uint8_t(255*pow(unit(a/q),.45));};
        out[0]=encode(1.66049*r-.58764*g-.07285*b);
        out[1]=encode(-.12455*r+1.13290*g-.00835*b);
        out[2]=encode(-.01815*r-.10058*g+1.11873*b);
    }
    return 1;
}

// Coefficients are owned by the synchronous decode or zoom handle, never
// borrowed from the Swift array after pad_zoom_open_profile returns.
struct CameraCurve {
    float amount = 0, pivot = 0;

    void apply(float *row, int length) const {
        if (!amount) return;
        // Match camera_profile.apply_inplace before filtering or resizing.
        for (int i = 0; i < length; ++i, row += 3) {
            float y = .2627f * row[0] + .678f * row[1] + .0593f * row[2];
            float gain = 1.f + amount * y / (pivot + y);
            for (int c = 0; c < 3; ++c) row[c] *= gain;
        }
    }
};

// A linear, unboosted 16-bit LibRaw output has an identity transfer
// curve. Read those samples in display order directly from the developed
// four-channel buffer, including the orientation used by copy_mem_image.
struct RawView {
    const libraw_data_t &image;
    CameraCurve curve{};
    const fc15d::RecoveryMap *recovery = nullptr;
    int fullW = 0, fullH = 0;
    const fc::partial::Map *partialMap = nullptr;
    const uint16_t *rawVisible = nullptr;
    int tileOx = 0, tileOy = 0;
    const float *bradfordMat = nullptr;
    fc::rawcolor::RadialVignette vignette{};
    float vignetteStrength = 0.0f;
    int dispOriginX = 0, dispOriginY = 0;
    int dispFullW = 0, dispFullH = 0;

    const uint16_t *operator()(int x,int y) const {
        const auto &s=image.sizes;
        if (s.flip&4) swap(x,y);
        if (s.flip&2) y=s.height-1-y;
        if (s.flip&1) x=s.width-1-x;
        return image.image[y*s.width+x];
    }

    void convertSpan(int x, int y, int length, float gain, float *row) const {
        const auto &s = image.sizes;
        const auto *src = image.image;
        const bool doPartial = partialMap && partialMap->hasClipped && rawVisible;
        const bool doBrad = bradfordMat != nullptr;
        const bool doVig = vignette.valid && vignetteStrength > 0.0f && dispFullW > 0 && dispFullH > 0;
        if (!s.flip) src += size_t(y) * s.width + x;
        for (int i=0; i<length; ++i) {
            int sx = x + i, sy = y;
            if (s.flip) {
                if (s.flip & 4) swap(sx, sy);
                if (s.flip & 2) sy = s.height - 1 - sy;
                if (s.flip & 1) sx = s.width - 1 - sx;
            }
            const auto *pixel = s.flip ? image.image[size_t(sy) * s.width + sx] : src[i];
            float p3[3] = {
                pixel[0] * (1.f / 65535.f),
                pixel[1] * (1.f / 65535.f),
                pixel[2] * (1.f / 65535.f),
            };
            if (doBrad) {
                float r0 = p3[0], g0 = p3[1], b0 = p3[2];
                p3[0] = max(bradfordMat[0]*r0 + bradfordMat[1]*g0 + bradfordMat[2]*b0, 0.0f);
                p3[1] = max(bradfordMat[3]*r0 + bradfordMat[4]*g0 + bradfordMat[5]*b0, 0.0f);
                p3[2] = max(bradfordMat[6]*r0 + bradfordMat[7]*g0 + bradfordMat[8]*b0, 0.0f);
            }
            if (doPartial) {
                fc::partial::applyPixel(*partialMap, rawVisible, tileOx + sx, tileOy + sy, p3);
            }
            float vg = doVig ? vignette.gainAt(dispOriginX + x + i, dispOriginY + y, dispFullW, dispFullH, vignetteStrength) : 1.0f;
            float gTot = gain * vg;
            row[3*i] = p3[0] * gTot;
            row[3*i+1] = p3[1] * gTot;
            row[3*i+2] = p3[2] * gTot;
        }
        if (recovery && recovery->active && fullW > 0 && fullH > 0) {
            fc15d::apply_region(*recovery, fullW, fullH, x, y, length, 1, gain, row);
        }
        curve.apply(row, length);
    }

    void copy(int x, int y, int w, int h, float gain, float *dst) const {
        parallelInput(h, max(1, 32768 / w), [&](int y0, int y1) {
            for (int i=y0; i<y1; ++i)
                convertSpan(x, y+i, w, gain, dst + size_t(3)*w*i);
        });
    }
};

static shared_ptr<const fc15d::Model> cachedHighlight15D(const char *packPath) {
    if (!packPath || !*packPath) return nullptr;
    static mutex m;
    static string loadedPath;
    static shared_ptr<const fc15d::Model> loadedModel;
    lock_guard<mutex> guard(m);
    if (loadedModel && loadedPath == packPath) return loadedModel;
    auto fresh = make_shared<fc15d::Model>();
    if (!fresh->load(packPath)) return nullptr;
    loadedPath = packPath;
    loadedModel = fresh;
    return loadedModel;
}

static shared_ptr<fc15d::RecoveryMap> analyzeHighlight15D(LibRaw &raw, int oneLight, const char *packPath) {
    auto model = cachedHighlight15D(packPath);
    if (!model) return nullptr;
    const auto &d = raw.imgdata.rawdata;
    const auto &s = raw.imgdata.sizes;
    const auto &col = raw.imgdata.color;
    const auto &id = raw.imgdata.idata;
    if (!d.raw_image || s.width < 16 || s.height < 16) return nullptr;
    if (int(s.top_margin) + int(s.height) > int(s.raw_height) ||
        int(s.left_margin) + int(s.width) > int(s.raw_width)) return nullptr;

    uint8_t pattern[36]{};
    int pat_h = 0, pat_w = 0;
    if (id.filters == 9) {
        pat_h = 6; pat_w = 6;
        for (int r = 0; r < 6; ++r)
            for (int c = 0; c < 6; ++c)
                pattern[r * 6 + c] = uint8_t(id.xtrans[r][c] & 3);
    } else if (id.filters >= 1000) {
        pat_h = 2; pat_w = 2;
        for (int r = 0; r < 2; ++r)
            for (int c = 0; c < 2; ++c)
                pattern[r * 2 + c] = uint8_t(raw.FC(r, c) & 3);
    } else {
        return make_shared<fc15d::RecoveryMap>();
    }

    float black[4];
    for (int c = 0; c < 4; ++c) black[c] = float(col.black + col.cblack[c]);
    if (col.cblack[4] > 0 && col.cblack[5] > 0) {
        int cb_h = int(col.cblack[4]), cb_w = int(col.cblack[5]);
        if (id.filters > 1000 && (cb_h + 1) / 2 == 1 && (cb_w + 1) / 2 == 1) {
            int clrs[4], lastg = -1, gcnt = 0;
            for (int c = 0; c < 4; ++c) {
                clrs[c] = raw.FC(c / 2, c % 2) & 3;
                if (clrs[c] == 1) { ++gcnt; lastg = c; }
            }
            if (gcnt > 1 && lastg >= 0) clrs[lastg] = 3;
            for (int c = 0; c < 4; ++c) {
                black[clrs[c]] += float(col.cblack[6 + (c / 2 % cb_h) * cb_w + (c % 2 % cb_w)]);
            }
        } else if (cb_h == 1 && cb_w == 1) {
            for (int c = 0; c < 4; ++c) black[c] += float(col.cblack[6]);
        } else {
            // General repeating cblack block (e.g. Fujifilm X-Trans 6x6): average per color channel.
            double csum[4]{}; int ccnt[4]{};
            for (int r = 0; r < cb_h; ++r) {
                for (int c = 0; c < cb_w; ++c) {
                    int ch = (id.filters == 9) ? (id.xtrans[r % 6][c % 6] & 3) : (raw.FC(r, c) & 3);
                    csum[ch] += double(col.cblack[6 + r * cb_w + c]);
                    ++ccnt[ch];
                }
            }
            for (int c = 0; c < 4; ++c) {
                if (ccnt[c] > 0) black[c] += float(csum[c] / double(ccnt[c]));
            }
            if (ccnt[3] == 0 && ccnt[1] > 0) black[3] += float(csum[1] / double(ccnt[1]));
        }
    }
    float white = float(col.maximum);
    float nom[4];
    for (int c = 0; c < 4; ++c) nom[c] = col.linear_max[c] > 0 ? float(col.linear_max[c]) : white;

    float rgb_cam[9];
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j)
            rgb_cam[i * 3 + j] = col.rgb_cam[i][j];

    float wb[4];
    if (oneLight) {
        for (int c = 0; c < 4; ++c) wb[c] = col.pre_mul[c];
    } else if (col.cam_mul[0] > 1e-5f && col.cam_mul[1] > 1e-5f && col.cam_mul[2] > 1e-5f) {
        for (int c = 0; c < 4; ++c) wb[c] = col.cam_mul[c];
    } else {
        for (int c = 0; c < 4; ++c) wb[c] = col.pre_mul[c];
    }

    float cam_to_rec2020[9];
    fc15d::build_cam_to_rec2020(rgb_cam, wb, cam_to_rec2020);
    const uint16_t *vis = d.raw_image + size_t(s.top_margin) * s.raw_width + s.left_margin;
    auto map = make_shared<fc15d::RecoveryMap>();
    if (!fc15d::analyze_raw(*model, vis, s.height, s.width, s.raw_width,
                            pattern, pat_h, pat_w, black, white, nom,
                            cam_to_rec2020, s.flip,
                            double(raw.imgdata.other.aperture),
                            double(raw.imgdata.other.shutter),
                            double(raw.imgdata.other.iso_speed), *map)) {
        return nullptr;
    }
    return map;
}

// Same two-stage sample stride and clipped center weighting as photo.load.
static double meter(RawView a,int w,int h) {
    int step=max(1,int(lrint(max(w,h)/512.)));
    step*=max(1,int(lrint(ceil(double(max(w,h))/step)/512.)));
    Series luma;
    int width=(w+step-1)/step,height=(h+step-1)/step;
    float p3[3];
    for (int y=0;y<h;y+=step) for (int x=0;x<w;x+=step) {
        a.convertSpan(x, y, 1, 1.f, p3);
        luma.push_back(.2627f*p3[0]+.678f*p3[1]+.0593f*p3[2]);
    }
    double high=percentile(luma,.995);
    if (high<1e-5) return 0;
    double mass=0,total=0;
    for (int i=0;i<luma.size();i++) {
        double d=sq((i%width+.5)/width-.5)+sq((i/width+.5)/height-.5);
        double weight=.3+.7*exp(-6*d);
        total+=min(luma[i],high)*weight;
        mass+=weight;
    }
    return clamp(min(log2(.16/max(total/mass,1e-5)),log2(3.4/high)),-2.,6.);
}

// Lanczos-3 in linear light. Resample the short working copy once per original.
struct Tap { int index; float weight; };
static vector<vector<Tap>> kernel(int src,int dst) {
    vector<vector<Tap>> kernel(dst);
    double s=double(src)/dst;
    for (int i=0;i<dst;i++) {
        double x=(float(i)+.5f)*(1.f/dst)*src-.5f,total=0;
        // OpenImageIO repeats the outer sample for filter taps beyond the edge.
        for (int j=int(ceil(x-3*s));j<=int(floor(x+3*s));j++) {
            double d=(x-j)*acos(-1.)/s;
            double value=abs(d)<1e-10 ? 1 : sin(d)*sin(d/3)*3/(d*d);
            kernel[i].push_back({clamp(j,0,src-1),float(value)});
            total+=value;
        }
        for (auto &tap:kernel[i]) tap.weight/=total;
    }
    return kernel;
}
// Preserve tap order and edge extension while retaining only rows that
// can contribute to the next vertical filter. An import never needs a
// second full-size float image just to obtain the working preview.
template<class ReadRow>
static void resizeRows(ReadRow read,int w,int h,float *dst,int width,int height) {
    auto kx=kernel(w,width),ky=kernel(h,height);
    int capacity=0;
    for (const auto &taps:ky) capacity=max(capacity,taps.back().index-taps.front().index+1);
    const int minRowsPerWorker = max(1, 24000 / max(1, width));
    parallelInput(height, minRowsPerWorker, [&](int yBegin, int yEnd) {
        vector<float> rows(size_t(3)*width*capacity);
        vector<float> scratch;
        int next=ky[yBegin].front().index;
        for (int y=yBegin;y<yEnd;y++) {
            for (;next<=ky[y].back().index;next++) {
                const float *src=read(next, scratch);
                auto mid=rows.data()+size_t(3)*width*(next%capacity);
                fill_n(mid,size_t(3)*width,0.f);
                for (int x=0;x<width;x++) {
                    float r=0.f, g=0.f, b=0.f;
                    for (auto tap:kx[x]) {
                        const float *p = src + size_t(3)*tap.index;
                        r += p[0]*tap.weight;
                        g += p[1]*tap.weight;
                        b += p[2]*tap.weight;
                    }
                    mid[3*x] = r;
                    mid[3*x+1] = g;
                    mid[3*x+2] = b;
                }
            }
            auto row=dst+size_t(3)*width*y;
            fill_n(row,size_t(3)*width,0.f);
            for (auto tap:ky[y]) {
                const float *mid=rows.data()+size_t(3)*width*(tap.index%capacity);
                const float weight=tap.weight;
                for (int x=0;x<width*3;x++) row[x]+=mid[x]*weight;
            }
            for (int x=0;x<width*3;x++) row[x]=max(0.f,row[x]);
        }
    });
}

extern "C" void pad_scale(const float *src,int w,int h,float *dst,int width,int height) {
    resizeRows([&](int y, vector<float> &){ return src+size_t(3)*w*y; },w,h,dst,width,height);
}

extern "C" uint64_t pad_available_memory(void) {
#if defined(__APPLE__) && TARGET_OS_IOS && !TARGET_OS_SIMULATOR
    return uint64_t(os_proc_available_memory());
#elif defined(__ANDROID__)
    ifstream mem("/proc/meminfo");
    string key;
    uint64_t kb = 0;
    while (mem >> key >> kb) {
        if (key == "MemAvailable:") return kb * 1024ULL;
        mem.ignore(numeric_limits<streamsize>::max(), '\n');
    }
    return 0;
#else
    return 0;
#endif
}

// Low bit identifies the pane. A late cancellation must not invalidate a
// newer request in the same pane or an independent split-detail render.
static atomic<uint64_t> gZoomGen[2]{{0}, {1}};

extern "C" uint64_t pad_zoom_begin(int pane) {
    return gZoomGen[pane == 1].fetch_add(2, memory_order_relaxed) + 2;
}
extern "C" void pad_zoom_cancel_token(uint64_t token) {
    if (token) gZoomGen[token & 1].compare_exchange_strong(token, token + 2, memory_order_relaxed);
}
extern "C" uint64_t pad_zoom_cancel_begin(void) {
    return pad_zoom_begin(0);
}
extern "C" void pad_zoom_cancel(void) {
    for (auto &generation : gZoomGen) generation.fetch_add(2, memory_order_relaxed);
}
extern "C" int pad_zoom_is_cancelled(uint64_t token) {
    return token != 0 && gZoomGen[token & 1].load(memory_order_relaxed) != token;
}

extern "C" const char *pad_raw_error(int code) {
    if (code==PAD_RAW_LIMIT) return "This RAW exceeds the 200 MP image or 240 MP sensor limit.";
    if (code==PAD_RAW_CANCELLED || code==LIBRAW_CANCELLED_BY_CALLBACK) return "Cancelled.";
    if (code==PAD_RAW_MEMORY || code==LIBRAW_UNSUFFICIENT_MEMORY) return "There isn’t enough memory to develop this RAW. Close other apps and try again.";
    return LibRaw::strerror(code);
}

// Read only identification metadata, without allocating a sensor raster.
extern "C" int pad_camera_metadata(const char *path, char *camera, int capacity, double *dngEV) {
    try {
        auto raw = make_unique<LibRaw>();
        if (raw->open_file(path)) return 0;
        const auto &id = raw->imgdata.idata;
        const auto ev = raw->imgdata.color.dng_levels.baseline_exposure;
        *dngEV = id.dng_version && isfinite(ev) && abs(ev) <= 8 ? ev : 0;
        int size = snprintf(camera, capacity, "%.64s/%.64s", id.make, id.model);
        return size > 0 && size < capacity;
    } catch (...) { return 0; }
}

extern "C" void pad_framing(const char *path, int *data) {
    try {
        auto raw = make_unique<LibRaw>();
        if (raw->open_file(path)) return;
        const auto &s = raw->imgdata.sizes;
        int values[] = {s.height, s.width, s.top_margin, s.left_margin, s.flip, s.raw_aspect};
        copy_n(values, 6, data);
        data += 6;
        for (const auto &box : s.raw_inset_crops) {
            int inset[] = {box.cleft, box.ctop, box.cwidth, box.cheight};
            copy_n(inset, 4, data);
            data += 4;
        }
    } catch (...) { /* Optional metadata. Full negative remains available. */ }
}

static bool computeSceneWB(const libraw_colordata_t &col, double out[3]) {
    double M[3][3], cw[3], dw[3];
    for (int i=0;i<3;i++) {
        cw[i] = col.cam_mul[i];
        dw[i] = col.pre_mul[i];
        if (!(cw[i] > 0) || !(dw[i] > 0)) return false;
        for (int j=0;j<3;j++) M[i][j] = col.cam_xyz[i][j];
    }
    // 3x3 inverse via cofactors
    double det = M[0][0]*(M[1][1]*M[2][2]-M[1][2]*M[2][1])
               - M[0][1]*(M[1][0]*M[2][2]-M[1][2]*M[2][0])
               + M[0][2]*(M[1][0]*M[2][1]-M[1][1]*M[2][0]);
    if (!(fabs(det) >= 1e-12)) return false;
    double inv[3][3];
    inv[0][0] = (M[1][1]*M[2][2]-M[1][2]*M[2][1])/det;
    inv[0][1] = (M[0][2]*M[2][1]-M[0][1]*M[2][2])/det;
    inv[0][2] = (M[0][1]*M[1][2]-M[0][2]*M[1][1])/det;
    inv[1][0] = (M[1][2]*M[2][0]-M[1][0]*M[2][2])/det;
    inv[1][1] = (M[0][0]*M[2][2]-M[0][2]*M[2][0])/det;
    inv[1][2] = (M[0][2]*M[1][0]-M[0][0]*M[1][2])/det;
    inv[2][0] = (M[1][0]*M[2][1]-M[1][1]*M[2][0])/det;
    inv[2][1] = (M[0][1]*M[2][0]-M[0][0]*M[2][1])/det;
    inv[2][2] = (M[0][0]*M[1][1]-M[0][1]*M[1][0])/det;
    const double d65[3] = {0.95047, 1.0, 1.08883};
    double xyz[3] = {0, 0, 0};
    for (int i=0;i<3;i++) {
        double rs = inv[i][0] + inv[i][1] + inv[i][2];
        if (fabs(rs) < 1e-12) return false;
        double scale = d65[i] / rs;
        for (int j=0;j<3;j++) xyz[i] += inv[i][j] * scale * (dw[j] / cw[j]);
    }
    const double toRec[3][3] = {
        { 1.7166511880, -0.3556707838, -0.2533662814},
        {-0.6666843518,  1.6164812366,  0.0157685458},
        { 0.0176398574, -0.0427706133,  0.9421031212},
    };
    double r[3];
    for (int i=0;i<3;i++) {
        r[i] = toRec[i][0]*xyz[0] + toRec[i][1]*xyz[1] + toRec[i][2]*xyz[2];
        if (!isfinite(r[i])) return false;
        r[i] = max(r[i], 0.0);
    }
    double y = r[0]*0.2627 + r[1]*0.6780 + r[2]*0.0593;
    if (!(y > 1e-12)) return false;
    for (int i=0;i<3;i++) out[i] = round(clamp(r[i] / y, 0.05, 10.0) * 1e6) / 1e6;
    return true;
}

static int rawProgressCallback(void *data, enum LibRaw_progress, int, int) {
    uint64_t token = data ? *static_cast<const uint64_t *>(data) : 0;
    return pad_zoom_is_cancelled(token) ? 1 : 0;
}

class RawDecoder final : public LibRaw {
public:
    // Only use cropbox for a regular 2x2 Bayer mosaic with global timing.
    // A crop must never choose its own WB, black pattern or exposure.
    bool canTile(bool daylight) {
        const auto &d = imgdata.rawdata;
        const auto &c = d.color;
        const auto f = d.iparams.filters;
        return d.raw_image && d.iparams.raw_count == 1 && d.iparams.colors == 3 &&
               f >= 1000 && f == (f & 255u) * 0x01010101u &&
               !d.ioparams.fuji_width && !d.ioparams.zero_is_bad &&
               !is_phaseone_compressed() && d.sizes.pixel_aspect == 1 &&
               d.sizes.flip >= 0 && d.sizes.flip < 8 &&
               c.cblack[4] <= 2 && c.cblack[5] <= 2 &&
               (daylight || (c.cam_mul[0] > 1e-5 && c.cam_mul[1] > 1e-5 && c.cam_mul[2] > 1e-5));
    }

    void releaseTile() {
        free_image();
        // LibRaw 0.22 creates a fresh ICC profile on each convert_to_rgb.
        // free_image only releases the pixels. Return the profile to the
        // decoder's own allocation pool before processing the next tile.
        auto &profile = libraw_internal_data.output_data.oprof;
        if (profile) { LibRaw::free(profile); profile = nullptr; }
    }
};

// Extract per-channel black, white, and saturation levels matching rawpy.
static void extractBlackWhite(LibRaw &raw, float black[4], float white[4], float sat[4]) {
    const unsigned filters = raw.imgdata.idata.filters;
    const auto &col = raw.imgdata.rawdata.color;
    unsigned bl[4];
    for (int c = 0; c < 4; ++c) bl[c] = col.cblack[c];
    unsigned baseBlack = col.black;
    if (filters > 1000 && (col.cblack[4] + 1) / 2 == 1 && (col.cblack[5] + 1) / 2 == 1) {
        int clrs[4], lastg = -1, gcnt = 0;
        for (int c = 0; c < 4; ++c) {
            clrs[c] = raw.FC(c / 2, c % 2);
            if (clrs[c] == 1) { ++gcnt; lastg = c; }
        }
        if (gcnt > 1 && lastg >= 0) clrs[lastg] = 3;
        for (int c = 0; c < 4; ++c)
            bl[clrs[c]] += col.cblack[6 + (c / 2 % col.cblack[4]) * col.cblack[5] + (c % 2 % col.cblack[5])];
    } else if (filters <= 1000 && col.cblack[4] == 1 && col.cblack[5] == 1) {
        for (int c = 0; c < 4; ++c) bl[c] += col.cblack[6];
    } else if (col.cblack[4] > 0 && col.cblack[5] > 0) {
        int n = int(col.cblack[4] * col.cblack[5]);
        unsigned mn = col.cblack[6];
        for (int k = 1; k < n; ++k) mn = min(mn, col.cblack[6 + k]);
        baseBlack += mn;
    }
    for (int c = 0; c < 4; ++c) bl[c] += baseBlack;
    float wl = float(col.maximum);
    bool hasLinMax = col.linear_max[0] > 0 && col.linear_max[1] > 0 &&
                     col.linear_max[2] > 0 && col.linear_max[3] > 0;
    for (int c = 0; c < 4; ++c) {
        black[c] = float(bl[c]);
        white[c] = wl;
        float lm = hasLinMax ? float(col.linear_max[c]) : wl;
        sat[c] = (lm > black[c] && lm < wl) ? lm : wl;
    }
}

// One sensor pass shared by previews, 1:1 tiles and exports. Keep the v1
// interpretation of the RAW buffer and the original chroma filter for replay.
static void applyRawNoiseReduction(LibRaw &raw, bool daylightGate, int version, uint64_t cancelToken) {
    const auto &rd = raw.imgdata.rawdata;
    if (!rd.raw_image || raw.imgdata.idata.colors != 3) return;
    const unsigned filters = raw.imgdata.idata.filters;
    if (filters < 1000 || filters == LIBRAW_XTRANS) return;
    const auto &rs = rd.sizes;
    if (rs.width < 32 || rs.height < 32 ||
        rs.raw_width < rs.left_margin + rs.width ||
        rs.raw_height < rs.top_margin + rs.height) return;

    fc::bayer::CleanSpec spec{};
    spec.rawW = rs.width;
    spec.rawH = rs.height;
    spec.rawStride = rs.raw_width;
    if (version == 2) {
        if (rs.raw_pitch) {
            if (rs.raw_pitch % sizeof(uint16_t) || rs.raw_pitch / sizeof(uint16_t) < rs.raw_width) return;
            spec.rawStride = int(rs.raw_pitch / sizeof(uint16_t));
        }
        // A longer periodic CFA may still have a Bayer-looking first cell.
        for (int r = 2; r < 8; ++r)
            for (int c = 0; c < 2; ++c)
                if (raw.COLOR(r, c) != raw.COLOR(r % 2, c)) return;
    }
    uint16_t *visible = rd.raw_image + size_t(rs.top_margin) * spec.rawStride + rs.left_margin;
    for (int r = 0; r < 2; ++r) {
        for (int c = 0; c < 2; ++c) {
            spec.pattern[r * 2 + c] = uint8_t(raw.COLOR(r, c) & 3);
        }
    }
    float dummyWhite[4];
    extractBlackWhite(raw, spec.black, dummyWhite, spec.white);
    const auto &col = rd.color;
    for (int i = 0; i < 3; ++i) {
        spec.wb[i] = daylightGate ? col.pre_mul[i]
                                  : (col.cam_mul[0] > 1e-5f ? col.cam_mul[i] : col.pre_mul[i]);
    }
    if (version == 2) {
        fc::denoise::process(visible, spec, [&] { return pad_zoom_is_cancelled(cancelToken); },
                             [](int count, auto run) { parallelInput(count, 1, run); });
    } else {
        fc::bayer::cleanChromaInplace(visible, spec);
    }
}

// Build the deterministic partial-clipping map from an unpacked LibRaw decoder.
// Uses rawdata (immutable across dcraw_process) so it matches rawpy bit-for-bit.
static shared_ptr<fc::partial::Map> buildPartialMap(LibRaw &raw, bool daylightGate,
                                                    const float *bradfordMat,
                                                    const uint16_t **outVisible) {
    *outVisible = nullptr;
    const auto &rd = raw.imgdata.rawdata;
    if (!rd.raw_image || raw.imgdata.idata.colors != 3) return nullptr;
    const unsigned filters = raw.imgdata.idata.filters;
    int patW = 0, patH = 0;
    if (filters == LIBRAW_XTRANS) {
        patW = patH = 6;
    } else if (filters >= 1000) {
        patW = patH = 2;
    } else {
        return nullptr;
    }
    const auto &rs = rd.sizes;
    if (rs.width < 6 || rs.height < 6 || rs.raw_width < rs.left_margin + rs.width ||
        rs.raw_height < rs.top_margin + rs.height) {
        return nullptr;
    }
    const uint16_t *visible = rd.raw_image + size_t(rs.top_margin) * rs.raw_width + rs.left_margin;

    fc::partial::RawSpec spec{};
    spec.rawW = rs.width;
    spec.rawH = rs.height;
    spec.rawStride = rs.raw_width;
    spec.patW = patW;
    spec.patH = patH;
    for (int r = 0; r < patH; ++r) {
        for (int c = 0; c < patW; ++c) {
            spec.pattern[r * patW + c] = uint8_t(raw.COLOR(r, c) & 3);
        }
    }

    extractBlackWhite(raw, spec.black, spec.white, spec.sat);
    const auto &col = rd.color;

    float cm[3][3], cxyz[3][3], wb[3];
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            cm[i][j] = col.cmatrix[i][j];
            cxyz[i][j] = col.cam_xyz[i][j];
        }
        wb[i] = daylightGate ? col.pre_mul[i]
                             : (col.cam_mul[0] > 1e-5f ? col.cam_mul[i] : col.pre_mul[i]);
    }
    if (bradfordMat) {
        double wmax = max({double(wb[0]), double(wb[1]), double(wb[2])});
        if (!(wmax > 1e-6) || !(wb[0] > 0.f && wb[1] > 0.f && wb[2] > 0.f)) return nullptr;
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                spec.matrix[i][j] = float(double(bradfordMat[i * 3 + j]) * (double(wb[j]) / wmax));
    } else if (!fc::partial::computeRec2020Matrix(cm, cxyz, wb, spec.matrix)) {
        return nullptr;
    }

    auto result = make_shared<fc::partial::Map>(fc::partial::buildMap(visible, spec));
    if (!result->hasClipped) return nullptr;
    *outVisible = visible;
    return result;
}

// The callback token and lock must both outlive the decoder.
struct PadZoomRaw {
    unique_lock<mutex> guard;
    uint64_t token;
    unique_ptr<RawDecoder> raw;
    float gain;
    int width, height;
    bool tiled;
    CameraCurve curve;
    shared_ptr<fc15d::RecoveryMap> recovery;
    shared_ptr<fc::partial::Map> partialMap;
    const uint16_t *rawVisible = nullptr;
    bool useBradford = false;
    float bradfordMat[9]{1,0,0, 0,1,0, 0,0,1};
    fc::rawcolor::RadialVignette vignette{};
    float vignetteStrength = 0.0f;

    int copyTile(int x, int y, int w, int h, float *dst) const {
        const auto &s = raw->imgdata.rawdata.sizes;
        // Map the display rectangle back to sensor order before padding.
        int sx = x, sy = y, sw = w, sh = h;
        if (s.flip & 4) { swap(sx, sy); swap(sw, sh); }
        if (s.flip & 1) sx = s.width - sx - sw;
        if (s.flip & 2) sy = s.height - sy - sh;
        // AHD needs neighbouring samples beyond the Metal film halo.
        // Expand outwards on Bayer boundaries, clipping only at real edges.
        constexpr int border = 16;
        int left = max(0, sx - border) & ~1, top = max(0, sy - border) & ~1;
        int right = min<int>(s.width, (sx + sw + border + 1) & ~1);
        int bottom = min<int>(s.height, (sy + sh + border + 1) & ~1);
        auto &box = raw->imgdata.params.cropbox;
        box[0] = left; box[1] = top;
        box[2] = right - left; box[3] = bottom - top;
        int status = raw->dcraw_process();
        if (status != LIBRAW_SUCCESS) return status == LIBRAW_UNSUFFICIENT_MEMORY ? PAD_RAW_MEMORY : 0;
        const auto &tile = raw->imgdata;
        if (pad_zoom_is_cancelled(token) || !tile.image || tile.idata.colors != 3 ||
            tile.sizes.width != box[2] || tile.sizes.height != box[3] || tile.sizes.flip != s.flip)
            return 0;
        int ox = (s.flip & 1) ? right - sx - sw : sx - left;
        int oy = (s.flip & 2) ? bottom - sy - sh : sy - top;
        if (s.flip & 4) swap(ox, oy);
        RawView{tile, {}, nullptr, 0, 0, partialMap.get(), rawVisible, left, top,
                useBradford ? bradfordMat : nullptr, vignette, vignetteStrength,
                x - ox, y - oy, width, height}.copy(ox, oy, w, h, gain, dst);
        if (recovery && recovery->active) {
            fc15d::apply_region(*recovery, width, height, x, y, w, h, gain, dst);
        }
        curve.apply(dst, w * h);
        raw->releaseTile();
        return 1;
    }
};

static int decodeRaw(const char *path, int previewEdge, int oneLight,
                     bool useRegion, int cropX, int cropY, int cropW, int cropH,
                     uint64_t cancelToken,
                     float **out, int *width, int *height,
                     int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                     PadZoomRaw **zoom = nullptr, const double *coefficients = nullptr, int curveCount = 0,
                     const char *highlightPack = nullptr, int highlightRecovery = 0, int bayerChromaClean = 0,
                     int rawBradford = 0, float lensShading = 0.0f) {
    if (bayerChromaClean < 0 || bayerChromaClean > 2) return LIBRAW_DATA_ERROR;
    CameraCurve curve;
    if (curveCount) {
        if (curveCount != 2 || !coefficients || *anchor != 0) return LIBRAW_DATA_ERROR;
        curve = {float(coefficients[0]), float(coefficients[1])};
        if (!isfinite(curve.amount) || !isfinite(curve.pivot) || curve.amount <= 0 || curve.pivot <= 0)
            return LIBRAW_DATA_ERROR;
    }
    if (sceneWB) sceneWB[0] = sceneWB[1] = sceneWB[2] = numeric_limits<double>::quiet_NaN();
    constexpr int64_t maxImage=200000000;
    if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
    try {
        static mutex largeRawMutex;
        unique_lock<mutex> largeGuard(largeRawMutex, defer_lock);
        auto raw=make_unique<RawDecoder>();
        if (cancelToken != 0) raw->set_progress_handler(rawProgressCallback, &cancelToken);
        if (int e=raw->open_file(path)) return e == LIBRAW_CANCELLED_BY_CALLBACK ? PAD_RAW_CANCELLED : e;
        if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
        auto size=raw->imgdata.sizes;
        int64_t pixels=int64_t(size.width)*size.height;
        if (pixels>maxImage || int64_t(size.raw_width)*size.raw_height>240000000) return PAD_RAW_LIMIT;
        int fullW = (size.flip & 4) ? size.height : size.width;
        int fullH = (size.flip & 4) ? size.width : size.height;
        if (useRegion) {
            if (cropX < 0 || cropY < 0 || cropW <= 0 || cropH <= 0 ||
                cropX + cropW > fullW || cropY + cropH > fullH) return LIBRAW_DATA_ERROR;
        }
        // Serialize large RAW decodes across Develop, Zoom/Export, and Contact Sheet
        // so two 100+ MP LibRaw buffers can never overlap in RAM.
        if (pixels>20000000) {
            largeGuard.lock();
            if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
#ifdef __APPLE__
            malloc_zone_pressure_relief(nullptr, 0);
#endif
        }
        // Retain the native negative for smaller files, where Swift can
        // cache it. Large RAWs go straight to the working size on import.
        bool compact=!useRegion && previewEdge>0 && pixels>40000000;
#if (defined(__APPLE__) && TARGET_OS_IOS && !TARGET_OS_SIMULATOR) || defined(__ANDROID__)
        uint64_t available = pad_available_memory();
        // Zoom first admits just the unpacked sensor and bounded scratch.
        // Recheck after unpack when the actual mosaic layout is known.
        uint64_t required;
        if (zoom) required = uint64_t(size.raw_width) * size.raw_height * 2 + (384ULL << 20);
        else if (useRegion) required = pixels * 10 + uint64_t(cropW) * cropH * 12 + (64ULL << 20);
        else required = pixels * (compact ? 12 : 23);
        if (available && required > available)
            return PAD_RAW_MEMORY;
#endif
        if (int e=raw->unpack()) {
            if (e == LIBRAW_CANCELLED_BY_CALLBACK) return PAD_RAW_CANCELLED;
            if (e == LIBRAW_UNSUFFICIENT_MEMORY) return PAD_RAW_MEMORY;
            return e;
        }
        if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
        if (sceneWB) computeSceneWB(raw->imgdata.color, sceneWB);
        // Parse public TIFF/DNG tags once (SubIFD BlackLevel, ColorMatrix1/2, OpcodeList3).
        fc::rawcolor::DngTags dngTags{};
        fc::rawcolor::parseDngTags(path, dngTags);
        int fixedBlack = fc::rawcolor::subifdZeroBlackFix(
            dngTags, raw->imgdata.rawdata.color.black, raw->imgdata.rawdata.color.cblack);
        if (fixedBlack > 0) {
            raw->imgdata.rawdata.color.black = unsigned(fixedBlack);
            raw->imgdata.color.black = unsigned(fixedBlack);
        }
        fc::rawcolor::DngColorSolution dngSol{};
        if ((rawBradford && !oneLight) || lensShading > 0.0f) {
            dngSol = fc::rawcolor::solveDngColor(dngTags, raw->imgdata.rawdata.color.cam_mul);
        }
        bool useBradford = rawBradford != 0 && !oneLight &&
                           (rawBradford >= 2 ? dngSol.valid : dngSol.bradfordRecommended());
        float effVigStrength = (lensShading > 0.0f && dngTags.vignette.valid)
            ? dngTags.vignette.effectiveStrength(lensShading, dngTags.fnumber) : 0.0f;

        // Both highlight paths must see the same mosaic as demosaicing.
        if (bayerChromaClean) {
            applyRawNoiseReduction(*raw, oneLight != 0, bayerChromaClean, cancelToken);
            if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
        }
        shared_ptr<fc15d::RecoveryMap> recovery;
        if (highlightPack && *highlightPack) {
            recovery = analyzeHighlight15D(*raw, oneLight, highlightPack);
            if (!recovery) return LIBRAW_DATA_ERROR;
            if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
        }
        raw->recycle_datastream();
        shared_ptr<fc::partial::Map> partialMap;
        const uint16_t *rawVisible = nullptr;
        if (!recovery && highlightRecovery) {
            partialMap = buildPartialMap(*raw, oneLight != 0, useBradford ? dngSol.camWbToRec2020 : nullptr, &rawVisible);
        }
        // rawpy applies postprocessing options after identification and
        // unpacking. Earlier camera-WB selection changes the input matrix
        // on cameras with their own embedded matrix, including Hasselblad.
        auto &p=raw->imgdata.params;
        p.use_camera_wb=oneLight ? 0 : 1; p.use_auto_wb=0; p.no_auto_bright=1; p.adjust_maximum_thr=0;
        p.gamm[0]=p.gamm[1]=1; p.output_bps=16; p.output_color=useBradford ? 0 : 8; p.highlight=2; p.bright=1;
        if (fixedBlack > 0) p.user_black = fixedBlack;
        if (zoom) {
            bool tiled = isfinite(*anchor) && raw->canTile(oneLight) &&
                         size.width == raw->imgdata.rawdata.sizes.width &&
                         size.height == raw->imgdata.rawdata.sizes.height &&
                         size.flip == raw->imgdata.rawdata.sizes.flip;
            uint64_t freeBytes = pad_available_memory();
            uint64_t needed = tiled ? (384ULL << 20) : pixels * 8 + (320ULL << 20);
            if (freeBytes && freeBytes < needed) return PAD_RAW_MEMORY;
            if (tiled) {
                auto *source = new PadZoomRaw{std::move(largeGuard), cancelToken, std::move(raw),
                                              float(exp2(*anchor)), fullW, fullH, true, curve,
                                              std::move(recovery), std::move(partialMap), rawVisible,
                                              useBradford, {}, dngTags.vignette, effVigStrength};
                if (useBradford) copy_n(dngSol.camWbToRec2020, 9, source->bradfordMat);
                source->raw->set_progress_handler(rawProgressCallback, &source->token);
                *zoom = source;
                *nativeWidth = fullW; *nativeHeight = fullH;
                return LIBRAW_SUCCESS;
            }
        }
        if (int e=raw->dcraw_process()) {
            if (e == LIBRAW_CANCELLED_BY_CALLBACK) return PAD_RAW_CANCELLED;
            if (e == LIBRAW_UNSUFFICIENT_MEMORY) return PAD_RAW_MEMORY;
            return e;
        }
        if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;

        int w,h,colors,bits;
        raw->get_mem_image_format(&w,&h,&colors,&bits);
        const auto &s=raw->imgdata.sizes;
        if (int64_t(w)*h>maxImage) return PAD_RAW_LIMIT;
        if (!w || !h || colors!=3 || bits!=16 || !raw->imgdata.image ||
            w!=((s.flip&4)?s.height:s.width) || h!=((s.flip&4)?s.width:s.height))
            return LIBRAW_DATA_ERROR;
        if (useRegion && (cropX + cropW > w || cropY + cropH > h)) return LIBRAW_DATA_ERROR;
        const float *bradPtr = useBradford ? dngSol.camWbToRec2020 : nullptr;
        // Meter on the unboosted linear RAW so switching highlight recovery on
        // or off preserves the exact exposure anchor.
        if (!isfinite(*anchor)) *anchor=meter(RawView{raw->imgdata, curve, nullptr, 0, 0, nullptr, nullptr, 0, 0, bradPtr, dngTags.vignette, effVigStrength, 0, 0, w, h},w,h);
        RawView view{raw->imgdata, curve, recovery.get(), w, h, partialMap.get(), rawVisible, 0, 0,
                     bradPtr, dngTags.vignette, effVigStrength, 0, 0, w, h};
        float gain=float(exp2(*anchor));
        if (zoom) {
            // The callback data belongs to this stack frame. Subsequent copies
            // read only the developed image, and never invoke LibRaw again.
            raw->set_progress_handler(nullptr, nullptr);
            auto *z = new PadZoomRaw{std::move(largeGuard), cancelToken, std::move(raw), gain, w, h, false, curve,
                                     std::move(recovery), std::move(partialMap), rawVisible,
                                     useBradford, {}, dngTags.vignette, effVigStrength};
            if (useBradford) copy_n(dngSol.camWbToRec2020, 9, z->bradfordMat);
            *zoom = z;
            *nativeWidth=w; *nativeHeight=h;
            return LIBRAW_SUCCESS;
        }

        if (useRegion) {
            unique_ptr<float[]> result(new float[size_t(3)*cropW*cropH]);
            view.copy(cropX, cropY, cropW, cropH, gain, result.get());
            if (pad_zoom_is_cancelled(cancelToken)) return PAD_RAW_CANCELLED;
            *out=result.release(); *width=cropW; *height=cropH;
            *nativeWidth=w; *nativeHeight=h;
            return LIBRAW_SUCCESS;
        }

        double ratio=compact?min(1.,double(previewEdge)/max(w,h)):1.;
        int dw=max(1,int(lrint(w*ratio))), dh=max(1,int(lrint(h*ratio)));
        unique_ptr<float[]> result(new float[size_t(3)*dw*dh]);
        if (ratio<1) {
            resizeRows([&](int y, vector<float> &row) {
                if (row.empty()) row.resize(size_t(3)*w);
                view.convertSpan(0, y, w, gain, row.data());
                return row.data();
            },w,h,result.get(),dw,dh);
        } else {
            view.copy(0, 0, w, h, gain, result.get());
        }
        *out=result.release(); *width=dw; *height=dh;
        *nativeWidth=w; *nativeHeight=h;
        return LIBRAW_SUCCESS;
    } catch (const bad_alloc &) { return PAD_RAW_MEMORY; }
    catch (...) { return LIBRAW_UNSPECIFIED_ERROR; }
}

extern "C" int pad_zoom_open(const char *path, int daylightGate, uint64_t cancelToken,
                             PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB) {
    return pad_zoom_open_profile(path, daylightGate, cancelToken, out, width, height, anchor, sceneWB, nullptr, 0);
}

extern "C" int pad_zoom_open_profile(const char *path, int daylightGate, uint64_t cancelToken,
                                     PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                                     const double *curve, int curveCount) {
    return pad_zoom_open_highlight(path, daylightGate, 0, cancelToken, out, width, height, anchor, sceneWB, curve, curveCount, nullptr);
}

extern "C" int pad_zoom_open_profile_15d(const char *path, int daylightGate, uint64_t cancelToken,
                                         PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                                         const double *curve, int curveCount, const char *highlightPack) {
    return pad_zoom_open_highlight(path, daylightGate, 0, cancelToken, out, width, height, anchor, sceneWB, curve, curveCount, highlightPack);
}

extern "C" int pad_zoom_open_highlight(const char *path, int daylightGate, int highlightRecovery, uint64_t cancelToken,
                                       PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                                       const double *curve, int curveCount, const char *highlightPack) {
    return pad_zoom_open_fidelity(path, daylightGate, highlightRecovery, 0, cancelToken,
                                  out, width, height, anchor, sceneWB, curve, curveCount, highlightPack);
}

extern "C" int pad_zoom_open_fidelity(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean, uint64_t cancelToken,
                                      PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                                      const double *curve, int curveCount, const char *highlightPack) {
    return pad_zoom_open_color(path, daylightGate, highlightRecovery, bayerChromaClean, 0, 0.0f, cancelToken,
                               out, width, height, anchor, sceneWB, curve, curveCount, highlightPack);
}

extern "C" int pad_zoom_open_color(const char *path, int daylightGate, int highlightRecovery, int bayerChromaClean,
                                   int rawBradford, float lensShading, uint64_t cancelToken,
                                   PadZoomRaw **out, int *width, int *height, double *anchor, double *sceneWB,
                                   const double *curve, int curveCount, const char *highlightPack) {
    *out = nullptr;
    return decodeRaw(path, 0, daylightGate, false, 0, 0, 0, 0, cancelToken,
                     nullptr, nullptr, nullptr, width, height, anchor, sceneWB, out, curve, curveCount,
                     highlightPack, highlightRecovery, bayerChromaClean, rawBradford, lensShading);
}

extern "C" int pad_zoom_copy(const PadZoomRaw *source, int x, int y, int w, int h, float *dst) {
    if (!source || !dst || x < 0 || y < 0 || w <= 0 || h <= 0 ||
        x > source->width - w || y > source->height - h) return 0;
    if (pad_zoom_is_cancelled(source->token)) return 0;
    try {
        if (source->tiled) return source->copyTile(x, y, w, h, dst);
        RawView{source->raw->imgdata, source->curve, source->recovery.get(), source->width, source->height,
                source->partialMap.get(), source->rawVisible, 0, 0,
                source->useBradford ? source->bradfordMat : nullptr,
                source->vignette, source->vignetteStrength, 0, 0, source->width, source->height}
            .copy(x, y, w, h, source->gain, dst);
        return 1;
    } catch (const bad_alloc &) { return PAD_RAW_MEMORY; }
    catch (...) { return 0; }
}

extern "C" void pad_zoom_close(PadZoomRaw *source) { delete source; }

extern "C" int pad_raw_timed(const char *path,int previewEdge,int oneLight,float **out,int *width,int *height,
                             int *nativeWidth,int *nativeHeight,double *anchor,double *sceneWB) {
    return pad_raw_timed_profile(path, previewEdge, oneLight, out, width, height, nativeWidth, nativeHeight,
                                 anchor, sceneWB, nullptr, 0);
}
extern "C" int pad_raw_timed_profile(const char *path, int previewEdge, int daylightGate, float **out, int *width, int *height,
                                     int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                     const double *curve, int curveCount) {
    return pad_raw_timed_highlight(path, previewEdge, daylightGate, 0, out, width, height, nativeWidth, nativeHeight,
                                   anchor, sceneWB, curve, curveCount, nullptr);
}
extern "C" int pad_raw_timed_profile_15d(const char *path, int previewEdge, int daylightGate, float **out, int *width, int *height,
                                         int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                         const double *curve, int curveCount, const char *highlightPack) {
    return pad_raw_timed_highlight(path, previewEdge, daylightGate, 0, out, width, height, nativeWidth, nativeHeight,
                                   anchor, sceneWB, curve, curveCount, highlightPack);
}
extern "C" int pad_raw_timed_highlight(const char *path, int previewEdge, int daylightGate, int highlightRecovery,
                                       float **out, int *width, int *height,
                                       int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                       const double *curve, int curveCount, const char *highlightPack) {
    return pad_raw_timed_fidelity(path, previewEdge, daylightGate, highlightRecovery, 0,
                                  out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, curve, curveCount, highlightPack);
}
extern "C" int pad_raw_timed_fidelity(const char *path, int previewEdge, int daylightGate, int highlightRecovery, int bayerChromaClean,
                                      float **out, int *width, int *height,
                                      int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                      const double *curve, int curveCount, const char *highlightPack) {
    return pad_raw_timed_color(path, previewEdge, daylightGate, highlightRecovery, bayerChromaClean, 0, 0.0f,
                               out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, curve, curveCount, highlightPack);
}
extern "C" int pad_raw_timed_color(const char *path, int previewEdge, int daylightGate, int highlightRecovery, int bayerChromaClean,
                                   int rawBradford, float lensShading,
                                   float **out, int *width, int *height,
                                   int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                   const double *curve, int curveCount, const char *highlightPack) {
    return decodeRaw(path, previewEdge, daylightGate, false, 0, 0, 0, 0, 0,
                     out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, nullptr, curve, curveCount,
                     highlightPack, highlightRecovery, bayerChromaClean, rawBradford, lensShading);
}
extern "C" int pad_raw_region_profile(const char *path,int oneLight,int cropX,int cropY,int cropW,int cropH,
                                      uint64_t cancelToken,float **out,int *width,int *height,
                                      int *nativeWidth,int *nativeHeight,double *anchor,double *sceneWB,
                                      const double *curve,int curveCount) {
    return pad_raw_region_fidelity(path, oneLight, 0, 0, cropX, cropY, cropW, cropH, cancelToken,
                                   out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, curve, curveCount);
}
extern "C" int pad_raw_region_fidelity(const char *path, int oneLight, int highlightRecovery, int bayerChromaClean,
                                       int cropX, int cropY, int cropW, int cropH,
                                       uint64_t cancelToken, float **out, int *width, int *height,
                                       int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                       const double *curve, int curveCount) {
    return pad_raw_region_color(path, oneLight, highlightRecovery, bayerChromaClean, 0, 0.0f,
                                cropX, cropY, cropW, cropH, cancelToken,
                                out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, curve, curveCount);
}
extern "C" int pad_raw_region_color(const char *path, int oneLight, int highlightRecovery, int bayerChromaClean,
                                    int rawBradford, float lensShading,
                                    int cropX, int cropY, int cropW, int cropH,
                                    uint64_t cancelToken, float **out, int *width, int *height,
                                    int *nativeWidth, int *nativeHeight, double *anchor, double *sceneWB,
                                    const double *curve, int curveCount) {
    return decodeRaw(path, 0, oneLight, true, cropX, cropY, cropW, cropH, cancelToken,
                     out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, nullptr, curve, curveCount,
                     nullptr, highlightRecovery, bayerChromaClean, rawBradford, lensShading);
}
extern "C" int pad_raw_region(const char *path,int oneLight,int cropX,int cropY,int cropW,int cropH,
                              uint64_t cancelToken,float **out,int *width,int *height,
                              int *nativeWidth,int *nativeHeight,double *anchor,double *sceneWB) {
    return pad_raw_region_profile(path, oneLight, cropX, cropY, cropW, cropH, cancelToken,
                                  out, width, height, nativeWidth, nativeHeight, anchor, sceneWB, nullptr, 0);
}
extern "C" int pad_raw_mode(const char *path,int previewEdge,int oneLight,float **out,int *width,int *height,
                            int *nativeWidth,int *nativeHeight,double *anchor) {
    return pad_raw_timed(path, previewEdge, oneLight, out, width, height, nativeWidth, nativeHeight, anchor, nullptr);
}
extern "C" int pad_raw(const char *path,int previewEdge,float **out,int *width,int *height,
                       int *nativeWidth,int *nativeHeight,double *anchor) {
    return pad_raw_mode(path, previewEdge, 0, out, width, height, nativeWidth, nativeHeight, anchor);
}
extern "C" void pad_release(float *p) { delete[] p; }
