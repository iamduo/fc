#import <Metal/Metal.h>
#include "Material.hpp"
#include "Preview.h"
#include <memory>

namespace pad {
const Texel *printerLUT(Material &, Knobs);
double gaussian(double, vector<float> &);
double previewGrain(float *, int, int, const Optics &, double, uint32_t, double);

namespace {
using Buffer = id<MTLBuffer>;
using Pipeline = id<MTLComputePipelineState>;
using Encoder = id<MTLComputeCommandEncoder>;

struct Kernels {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    Pipeline expose, scatter, develop, finish, neutral;

    Kernels() {
        id<MTLLibrary> library = [device newDefaultLibrary];
        auto build = [&](NSString *name) -> Pipeline {
            id<MTLFunction> function = [library newFunctionWithName:name];
            return function ? [device newComputePipelineStateWithFunction:function error:nil] : nil;
        };
        expose = build(@"exposeFilm");
        scatter = build(@"scatterLight");
        develop = build(@"developFilm");
        finish = build(@"finishPrint");
        neutral = build(@"neutralPrint");
    }
    bool ready() const { return queue && expose && scatter && develop && finish && neutral; }
};

struct Preview {
    const Kernels &kernels;
    int w, h;
    Buffer input, exposure, density, temp, boxes, grain, view, filmCurve, paperCurve, exposureTable, lampBuffer;
    Material *stock = nullptr;
    int filtered = 0;
    double gate = 0, diffusion = 0, halation = 0;
    double grainUm = 0, grainCorr = 0, grainGate = 0, grainScale = 0, areaScale = 0;
    uint32_t grainSeed = 0;
    bool densityValid = false;
    float densityShift[3] = {0, 0, 0};
    double lampWarmth = 0, lampTint = 0;

    Buffer buffer(size_t size, const void *data = nullptr) const {
        Buffer b = data ? [kernels.device newBufferWithBytes:data length:size options:MTLResourceStorageModeShared]
                        : [kernels.device newBufferWithLength:size options:MTLResourceStorageModeShared];
        if (!b) throw bad_alloc();
        return b;
    }
    Buffer privateBuffer(size_t size) const {
        Buffer b = [kernels.device newBufferWithLength:size options:MTLResourceStorageModePrivate];
        if (!b) throw bad_alloc();
        return b;
    }
    template<class T> Buffer upload(const vector<T> &values) const {
        return buffer(values.size()*sizeof(T),values.data());
    }
    Preview(const Kernels &k,const float *rgb,int width,int height)
        : kernels(k),w(width),h(height),input(buffer(size_t(width)*height*12,rgb)) {}

    void invalidate() {
        stock = nullptr;
        densityValid = false;
        lampBuffer = nil;
        exposureTable = nil;
    }

    void launch(Encoder encoder, Pipeline pipeline, Buffer src, Buffer dst) const {
        [encoder setComputePipelineState:pipeline];
        [encoder setBuffer:src offset:0 atIndex:1];
        [encoder setBuffer:dst offset:0 atIndex:2];
        [encoder dispatchThreads:MTLSizeMake(w,h,1) threadsPerThreadgroup:MTLSizeMake(16,8,1)];
    }

    // Scalar CPU taps with RGB packed into each Metal pass. Only the broad
    // backing reflections need the four box approximation at proof sizes.
    void blur(Encoder e, Buffer field, V sigma, V amount, bool inhibit = false) {
        OpticalPass k{};
        if (amount == V{}) return;
        for (int c=0;c<3;c++) k.amount[c]=amount[c];
        auto run = [&](Buffer src, Buffer dst, bool horizontal, bool final) {
            k.horizontal=horizontal;
            k.blend=final ? (inhibit ? 2 : 1) : 0;
            [e setBytes:&k length:sizeof(k) atIndex:3];
            launch(e,kernels.scatter,src,dst);
        };
        if (sigma[0]>6 && sigma[0]==sigma[1] && sigma[1]==sigma[2]) {
            if (!boxes) boxes=privateBuffer(size_t(w)*h*16);
            double v=3*sigma[0]*sigma[0]+1;
            int low=int((sqrt(v)-1)/2)*2+1;
            int count=int(lrint(4*(v-low*low)/(4*low+4)));
            k.box=1;
            for (int i=0;i<4;i++) {
                k.radius=low/2+(i<count);
                run(i==0 ? field : boxes,temp,true,false);
                run(temp,i==3 ? field : boxes,false,i==3);
            }
        } else {
            vector<float> taps;
            for (int c=0;c<3;c++) {
                double s=sigma[c];
                if (s>6) throw runtime_error("Unsupported asymmetric box filter");
                if (!inhibit && s<=.001) k.amount[c]=0;
                if (s<.65) taps={float(1-s*s),float(.5*s*s)};
                else gaussian(s,taps);
                k.radius=max(k.radius,int(taps.size())-1);
                for (size_t i=0;i<taps.size();i++) k.weights[i][c]=taps[i];
            }
            run(field,temp,false,false);
            run(temp,field,true,true);
        }
    }

    Buffer render(Material &m,const double *x,uint32_t seed,int filter) {
        PrintParameters p{};
        p.width=w; p.height=h; p.paper=m.paper; p.grid=filter?81:m.grid;
        Knobs controls{x[0],x[1],x[2],x[3]};
        Buffer output=buffer(size_t(w)*h*8);
        id<MTLCommandBuffer> command=[kernels.queue commandBuffer];
        Encoder e=[command computeCommandEncoder];
        if (!e) return nil;
        if (m.neutral) {
            for (int c=0;c<3;c++) {
                p.shift[c]=exp2(x[0]+m.bias(m.neutralBias[c],controls));
                for (int j=0;j<3;j++) p.matrix[c*3+j]=m.screen[c][j];
            }
            [e setBytes:&p length:sizeof(p) atIndex:0];
            launch(e,kernels.neutral,input,output);
        } else {
            bool changed=stock!=&m || filtered!=filter;
            const auto &o=m.optic;
            double pitch=x[7]*1000/max(h,w);
            if (!exposure || !density || !temp) {
                exposure=privateBuffer(size_t(w)*h*16);
                density=privateBuffer(size_t(w)*h*16);
                temp=privateBuffer(size_t(w)*h*16);
            }
            if (changed) {
                view=upload(filter && !m.fine.empty() ? m.fine : m.display);
                filmCurve=upload(m.filmCurve);
                paperCurve=upload(m.paperCurve);
                exposureTable=upload(m.exposure(filter));
                lampBuffer=nil;
                densityValid=false;
            }
            if (x[4] && (!grain || grainUm!=o.grain || grainCorr!=o.correlation ||
                         grainGate!=x[7] || grainSeed!=seed || areaScale!=x[8])) {
                if (!grain) grain=buffer(size_t(w)*h*12);
                grainScale=previewGrain(static_cast<float *>(grain.contents),w,h,o,pitch,seed,x[8]);
                grainUm=o.grain; grainCorr=o.correlation;
                areaScale=x[8];
                grainGate=x[7]; grainSeed=seed;
            }
            p.strength=m.strength;
            p.paperEV=logTwo*x[1];
            p.grain=x[4]*grainScale;
            copy_n(m.matrix,9,p.matrix);
            copy_n(m.finv,3,p.film);
            copy_n(m.pinv,3,p.support);
            for (int c=0;c<3;c++)
                p.shift[c]=m.offsets[c]+logTwo*x[0]+(m.paper?0:m.bias(m.correction[c],controls));
            [e setBytes:&p length:sizeof(p) atIndex:0];

            // EV and printer adjustments happen after the optical exposure.
            // Preserve that plane across all five steps and subsequent drags.
            bool opticalDirty = changed || gate!=x[7] || diffusion!=x[6] || halation!=x[5];
            if (opticalDirty) {
                [e setBuffer:exposureTable offset:0 atIndex:3];
                launch(e,kernels.expose,input,exposure);
                V scatter{},tail{},near{},far{};
                for (int c=0;c<3;c++) {
                    double breadth=sqrt(x[6])/pitch;
                    scatter[c]=o.scatter[c]*breadth;
                    tail[c]=o.tail[c]*breadth;
                    double energy=o.energy[c]*x[5];
                    near[c]=.76*energy;
                    far[c]=.24*energy/(1-.76*energy);
                }
                if (x[6]) {
                    blur(e,exposure,scatter,{1,1,1});
                    blur(e,exposure,tail,o.fraction);
                }
                double a=o.back/pitch,b=o.back*2.6/pitch;
                blur(e,exposure,{a,a,a},near);
                blur(e,exposure,{b,b,b},far);
                densityValid=false;
            }
            bool shiftChanged = !densityValid ||
                densityShift[0]!=p.shift[0] || densityShift[1]!=p.shift[1] || densityShift[2]!=p.shift[2];
            if (shiftChanged) {
                [e setBuffer:filmCurve offset:0 atIndex:3];
                launch(e,kernels.develop,exposure,density);
                double r=o.local/pitch;
                V inhibition=o.inhibition;
                for (double &v:inhibition) v*=x[6];
                blur(e,density,{r,r,r},inhibition,true);
            }
            Buffer lamp = view;
            if (m.paper) {
                if (!lampBuffer || lampWarmth!=x[2] || lampTint!=x[3]) {
                    lampBuffer=buffer(lampSize*sizeof(Texel),printerLUT(m,controls));
                    lampWarmth=x[2]; lampTint=x[3];
                }
                lamp=lampBuffer;
            }
            [e setBuffer:grain ?: input offset:0 atIndex:3];
            [e setBuffer:lamp offset:0 atIndex:4];
            [e setBuffer:paperCurve offset:0 atIndex:5];
            [e setBuffer:view offset:0 atIndex:6];
            launch(e,kernels.finish,density,output);
        }
        [e endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status!=MTLCommandBufferStatusCompleted) return nil;
        if (!m.neutral) {
            stock=&m; filtered=filter; gate=x[7]; diffusion=x[6]; halation=x[5];
            densityValid=true;
            copy_n(p.shift,3,densityShift);
        }
        return output;
    }
};
} // namespace
} // namespace pad

extern "C" void *pad_gpu_create(const float *rgb,int w,int h) {
    @autoreleasepool {
        try {
            static const pad::Kernels kernels;
            if (!kernels.ready() || w<=0 || h<=0 || std::max(w,h)>1440) return nullptr;
            return new pad::Preview(kernels,rgb,w,h);
        } catch (...) { return nullptr; }
    }
}
extern "C" void pad_gpu_close(void *preview) { delete static_cast<pad::Preview *>(preview); }
extern "C" void pad_gpu_release(void *surface) { CFRelease(surface); }

extern "C" void *pad_gpu_render(void *preview,void *stock,const double *x,uint32_t seed,
                                 int filter,const uint16_t **rgba) {
    auto &gpu=*static_cast<pad::Preview *>(preview);
    @autoreleasepool {
        try {
            auto &m=*static_cast<pad::Material *>(stock);
            auto result=gpu.render(m,x,seed,m.slide ? filter : 0);
            if (!result) { gpu.invalidate(); return nullptr; }
            *rgba=static_cast<const uint16_t *>(result.contents);
            return (__bridge_retained void *)result;
        } catch (...) { gpu.invalidate(); return nullptr; }
    }
}
