#include "Scene.hpp"
#include "libraw/libraw.h"
#include <memory>
#include <TargetConditionals.h>
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
#include <os/proc.h>
#endif

using namespace pad;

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
    for (int i=0;i<n;i++,rgba+=4,dst+=3) {
        float r=lut[rgba[0]],g=lut[rgba[1]],b=lut[rgba[2]];
        float y=.2126f*r+.7152f*g+.0722f*b;
        float s=y>.18f?(.18f+(y-.18f)*.82f/max(1-y,.14f))/y:1;
        dst[0]=(.6274039f*r+.3292830f*g+.0433131f*b)*s;
        dst[1]=(.0690973f*r+.9195404f*g+.0113623f*b)*s;
        dst[2]=(.0163914f*r+.0880133f*g+.8955953f*b)*s;
    }
}

extern "C" void pad_encode(const float *src,int n,uint16_t *rgba) {
    for (int i=0;i<n;i++,src+=3,rgba+=4) {
        for (int c=0;c<3;c++) {
            float v=clamp(src[c],0.f,1.f);
            float code=v<=.0031308f?12.92f*v:1.055f*powf(v,1.f/2.4f)-.055f;
            rgba[c]=uint16_t(lrintf(code*65535));
        }
        rgba[3]=65535;
    }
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

// A linear, unboosted 16-bit LibRaw output has an identity transfer
// curve. Read those samples in display order directly from the developed
// four-channel buffer, including the orientation used by copy_mem_image.
struct RawView {
    const libraw_data_t &image;

    const uint16_t *operator()(int x,int y) const {
        const auto &s=image.sizes;
        if (s.flip&4) swap(x,y);
        if (s.flip&2) y=s.height-1-y;
        if (s.flip&1) x=s.width-1-x;
        return image.image[y*s.width+x];
    }
};

// Same two-stage sample stride and clipped center weighting as photo.load.
static double meter(RawView a,int w,int h) {
    int step=max(1,int(lrint(max(w,h)/512.)));
    step*=max(1,int(lrint(ceil(double(max(w,h))/step)/512.)));
    Series luma;
    int width=(w+step-1)/step,height=(h+step-1)/step;
    for (int y=0;y<h;y+=step) for (int x=0;x<w;x+=step) {
        auto p=a(x,y);
        luma.push_back(.2627f*(p[0]/65535.f)+.678f*(p[1]/65535.f)+.0593f*(p[2]/65535.f));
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
    vector<float> rows(3*width*capacity);
    int next=0;
    for (int y=0;y<height;y++) {
        for (;next<=ky[y].back().index;next++) {
            const float *src=read(next);
            auto mid=rows.data()+3*width*(next%capacity);
            fill_n(mid,3*width,0.f);
            for (int x=0;x<width;x++) for (auto tap:kx[x])
                for (int c=0;c<3;c++) mid[3*x+c]+=src[3*tap.index+c]*tap.weight;
        }
        auto row=dst+3*width*y;
        fill_n(row,3*width,0.f);
        for (auto tap:ky[y]) {
            const float *mid=rows.data()+3*width*(tap.index%capacity);
            for (int x=0;x<width*3;x++) row[x]+=mid[x]*tap.weight;
        }
        for (int x=0;x<width*3;x++) row[x]=max(0.f,row[x]);
    }
}

extern "C" void pad_scale(const float *src,int w,int h,float *dst,int width,int height) {
    resizeRows([&](int y){ return src+3*w*y; },w,h,dst,width,height);
}

extern "C" const char *pad_raw_error(int code) {
    if (code==PAD_RAW_LIMIT) return "This RAW exceeds the 128 MP image or 160 MP sensor limit.";
    if (code==LIBRAW_UNSUFFICIENT_MEMORY) return "There isn’t enough memory to develop this RAW. Close other apps and try again.";
    return LibRaw::strerror(code);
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

extern "C" int pad_raw(const char *path,int previewEdge,float **out,int *width,int *height,
                       int *nativeWidth,int *nativeHeight,double *anchor) {
    constexpr int64_t maxImage=128000000;
    try {
        auto raw=make_unique<LibRaw>();
        if (int e=raw->open_file(path)) return e;
        auto size=raw->imgdata.sizes;
        int64_t pixels=int64_t(size.width)*size.height;
        if (pixels>maxImage || int64_t(size.raw_width)*size.raw_height>160000000) return PAD_RAW_LIMIT;
        // Retain the native negative for smaller files, where Swift can
        // cache it. Large RAWs go straight to the working size on import.
        bool compact=previewEdge>0 && pixels>40000000;
#if TARGET_OS_IOS && !TARGET_OS_SIMULATOR
        auto available=os_proc_available_memory();
        if (available && uint64_t(pixels)*(compact?12:23)>available)
            return LIBRAW_UNSUFFICIENT_MEMORY;
#endif
        if (int e=raw->unpack()) return e;
        // rawpy applies postprocessing options after identification and
        // unpacking. Earlier camera-WB selection changes the input matrix
        // on cameras with their own embedded matrix, including Hasselblad.
        auto &p=raw->imgdata.params;
        p.use_camera_wb=1; p.use_auto_wb=0; p.no_auto_bright=1; p.adjust_maximum_thr=0;
        p.gamm[0]=p.gamm[1]=1; p.output_bps=16; p.output_color=8; p.highlight=2; p.bright=1;
        if (int e=raw->dcraw_process()) return e;

        int w,h,colors,bits;
        raw->get_mem_image_format(&w,&h,&colors,&bits);
        const auto &s=raw->imgdata.sizes;
        if (int64_t(w)*h>maxImage) return PAD_RAW_LIMIT;
        if (!w || !h || colors!=3 || bits!=16 || !raw->imgdata.image ||
            w!=((s.flip&4)?s.height:s.width) || h!=((s.flip&4)?s.width:s.height))
            return LIBRAW_DATA_ERROR;
        RawView view{raw->imgdata};
        if (!isfinite(*anchor)) *anchor=meter(view,w,h);
        float gain=float(exp2(*anchor));
        auto convert=[&](int y,float *row) {
            for (int x=0;x<w;x++) {
                auto pixel=view(x,y);
                for (int c=0;c<3;c++) row[3*x+c]=(pixel[c]*(1.f/65535))*gain;
            }
        };

        double ratio=compact?min(1.,double(previewEdge)/max(w,h)):1.;
        int dw=max(1,int(lrint(w*ratio))), dh=max(1,int(lrint(h*ratio)));
        unique_ptr<float[]> result(new float[3*dw*dh]);
        if (ratio<1) {
            vector<float> row(3*w);
            resizeRows([&](int y) {
                convert(y,row.data());
                return row.data();
            },w,h,result.get(),dw,dh);
        } else {
            for (int y=0;y<h;y++) convert(y,result.get()+3*w*y);
        }
        *out=result.release(); *width=dw; *height=dh;
        *nativeWidth=w; *nativeHeight=h;
        return LIBRAW_SUCCESS;
    } catch (const bad_alloc &) { return LIBRAW_UNSUFFICIENT_MEMORY; }
    catch (...) { return LIBRAW_UNSPECIFIED_ERROR; }
}
extern "C" void pad_release(float *p) { delete[] p; }
