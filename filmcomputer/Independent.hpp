#pragma once
// Shared CPU path for the independent D55 E100 proofs. No installed stock tables.
#include "IndependentGrain.hpp"
#include <Accelerate/Accelerate.h>
#include <dispatch/dispatch.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <fstream>
#include <memory>
#include <stdexcept>
#include <vector>

namespace fcfilm {
namespace slide_detail {
using Pixel = std::array<float, 3>;

template<class Work>
inline void parallel(size_t count, Work work) {
    dispatch_apply_f(count, DISPATCH_APPLY_AUTO, &work, [](void *ctx, size_t i) {
        (*static_cast<Work *>(ctx))(i);
    });
}

template<class T> void read(std::istream &in, T *out, size_t count) {
    if (!in.read(reinterpret_cast<char *>(out), count * sizeof(T)))
        throw std::runtime_error("Incomplete E100 version");
}
inline int count(std::istream &in, int lo, int hi) {
    int32_t n;
    read(in, &n, 1);
    if (n < lo || n > hi) throw std::runtime_error("Invalid E100 table size");
    return n;
}
template<class T> void load(std::istream &in, std::vector<T> &v, int n) {
    v.resize(n);
    read(in, v.data(), n);
}

struct PSF {
    int radius;
    float pitch;
    std::vector<float> taps;
    float at(int c, int x, int y) const {
        if (std::abs(x)>radius || std::abs(y)>radius) return 0;
        int n=radius*2+1;
        return taps[(c*n + radius+y)*n + radius+x];
    }
};

inline int mirror(int i, int n) {
    int j=i%(2*n);
    if (j<0) j+=2*n;
    return j<n ? j : 2*n-1-j;
}

// Linear convolution by overlap-save, with symmetric extension at the frame
// boundaries. Use the same neighboring film pitches for full frames and tiles.
struct Diffusion {
    const PSF &a, &b;
    int radius;
    float blend;

    void apply(const float *src, float *dst, int w, int h) const {
        const int logN=radius>=96 ? 9 : (radius>=48 ? 8 : 7);
        const int n=1<<logN, size=n*n, span=n-2*radius;
        const int cols=(w+span-1)/span, rows=(h+span-1)/span;
        FFTSetup setup=vDSP_create_fftsetup(logN, kFFTRadix2);
        if (!setup) throw std::runtime_error("Could not prepare film diffusion");
        std::vector<float> impulse(6*size);
        for (int c=0;c<3;++c) {
            float *t=impulse.data()+c*2*size;
            for (int j=-radius;j<=radius;++j) for (int i=-radius;i<=radius;++i) {
                float u=a.at(c,i,j), v=b.at(c,i,j);
                t[((j+n)%n)*n+(i+n)%n]=(u+blend*(v-u))/size;
            }
            DSPSplitComplex kernel{t,t+size};
            vDSP_fft2d_zip(setup,&kernel,1,n,logN,logN,FFT_FORWARD);
        }
        parallel(3*rows*cols,[&](size_t job){
            int c=job%3, x0=(job/3%cols)*span, y0=(job/3/cols)*span;
            std::vector<float> cells(2*size);
            float *t=impulse.data()+c*2*size;
            DSPSplitComplex kernel{t,t+size}, data{cells.data(),cells.data()+size};
            for (int y=0;y<n;++y) {
                auto row=src+3*w*mirror(y0+y-radius,h)+c;
                for (int x=0;x<n;++x)
                    data.realp[y*n+x]=row[3*mirror(x0+x-radius,w)];
            }
            vDSP_fft2d_zip(setup,&data,1,n,logN,logN,FFT_FORWARD);
            vDSP_zvmul(&data,1,&kernel,1,&data,1,size,1);
            vDSP_fft2d_zip(setup,&data,1,n,logN,logN,FFT_INVERSE);
            for (int y=0;y<std::min(h-y0,span);++y) {
                auto row=dst+3*((y0+y)*w+x0)+c;
                for (int x=0;x<std::min(w-x0,span);++x)
                    row[3*x]=std::max(0.f,data.realp[(y+radius)*n+x+radius]);
            }
        });
        vDSP_destroy_fftsetup(setup);
    }
};

inline int bracket(const std::vector<float> &x, float v, float &t) {
    int i=std::clamp(int(std::upper_bound(x.begin(),x.end(),v)-x.begin())-1,0,int(x.size())-2);
    t=std::clamp((v-x[i])/(x[i+1]-x[i]),0.f,1.f);
    return i;
}
} // namespace slide_detail

class Slide {
    using Pixel=slide_detail::Pixel;
    using PSF=slide_detail::PSF;
    float scale, correction[6], matrix[2][9];
    Pixel low, high;
    int filterCount;
    std::vector<float> grid, knots;
    std::vector<Pixel> response, neutral, mesh, xyz;
    std::vector<PSF> optics;
    std::unique_ptr<Grain> grain;

    slide_detail::Diffusion diffusion(double pitch, double amount) const {
        float p=pitch/std::sqrt(amount);
        auto b=std::lower_bound(optics.begin()+1,optics.end()-1,p,
                                 [](const PSF &k,float q){return k.pitch<q;});
        auto a=b-1;
        return {*a,*b,std::max(a->radius,b->radius),
                std::clamp((p-a->pitch)/(b->pitch-a->pitch),0.f,1.f)};
    }

    static void expose(const float *src, float *dst, const Pixel *table) {
        // Same triangular spectral reconstruction as spectra.expose.
        double r=std::max(0.f,src[0]), g=std::max(0.f,src[1]);
        double sum=r+g+std::max(0.f,src[2]), s=36./std::max(1.e-30,sum);
        double u=r*s, v=g*s;
        int i=int(u), j=int(v);
        u-=i; v-=j;
        auto p=table+38*i+j;
        for (int c=0;c<3;++c) {
            double a=p[0][c], b=p[38][c], d=p[1][c], e=p[39][c];
            dst[c]=float(sum*(a+(b-a)*u+(d-a)*v-(e+a-b-d)*std::min(0.,1-u-v)));
        }
    }

    void develop(float *a, const Pixel &offset) const {
        // Interpolate the neutral curves separately. The tetrahedral residual
        // is exactly zero along the gray diagonal even between exposure knots.
        int n=int(grid.size()), step[]={n*n,n,1}, index=0;
        Pixel f;
        for (int c=0;c<3;++c) {
            float h=std::log10(std::max(1.e-30f,a[c]))+offset[c], t;
            int k=slide_detail::bracket(knots,h,t);
            a[c]=neutral[k][c]+t*(neutral[k+1][c]-neutral[k][c]);
            index+=step[c]*slide_detail::bracket(grid,h,f[c]);
        }
        for (int i : {0,1,0}) if (f[i]<f[i+1]) {
            std::swap(f[i],f[i+1]);
            std::swap(step[i],step[i+1]);
        }
        auto p=response.data()+index;
        int end=n*n+n+1;
        for (int c=0;c<3;++c) {
            float d=(1-f[0])*p[0][c]+(f[0]-f[1])*p[step[0]][c]+
                    (f[1]-f[2])*p[end-step[2]][c]+f[2]*p[end][c];
            a[c]=std::clamp(a[c]+d,low[c],high[c]);
        }
    }

    void view(float *a, const float *m) const {
        // Quadratic interpolation in physical dye amounts on the squared grid.
        // This keeps the saturated edges accurate without enlarging each pack.
        int base=0;
        Pixel t[3], v{};
        for (int c=0;c<3;++c) {
            float z=std::clamp(a[c],0.f,5.f)*(4096.f/5.f);
            int i=std::clamp(int(std::sqrt(z)+.5f),1,63);
            base=base*65+i-1;
            float d=z-i*i, left=2*i-1, right=2*i+1;
            float l=d*(d-right)/(left*(left+right));
            float r=d*(d+left)/(right*(left+right));
            t[c]={l,1-l-r,r};
        }
        for (int i=0;i<3;++i) for (int j=0;j<3;++j) {
            const Pixel *p=xyz.data()+base+65*(65*i+j);
            float weight=t[0][i]*t[1][j];
            for (int c=0;c<3;++c)
                v[c]+=weight*(t[2][0]*p[0][c]+t[2][1]*p[1][c]+t[2][2]*p[2][c]);
        }
        for (auto &value:v) value=std::exp(value);
        for (int c=0;c<3;++c) a[c]=v[0]*m[c]+v[1]*m[c+3]+v[2]*m[c+6];
        float l=std::clamp(.212639006f*a[0]+.715168679f*a[1]+.072192315f*a[2],0.f,1.f);
        float reach=std::max((std::max({a[0],a[1],a[2]})-l)/std::max(1-l,1.e-12f),
                             (l-std::min({a[0],a[1],a[2]}))/std::max(l,1.e-12f));
        float shoulder=std::max(0.f,reach-.85f);
        float s=1-shoulder*shoulder/std::max((.15f+shoulder)*reach,1.e-24f);
        for (int c=0;c<3;++c) a[c]=std::clamp(l+s*(a[c]-l),0.f,1.f);
    }

public:
    explicit Slide(const char *path) {
        using namespace slide_detail;
        std::ifstream in(path,std::ios::binary);
        count(in,0x45464301,0x45464301);
        int n=count(in,2,128), k=count(in,2,16384);
        filterCount=count(in,1,32);
        read(in,&scale,1); read(in,correction,6); read(in,&low,1); read(in,&high,1);
        load(in,grid,n); load(in,response,n*n*n); load(in,knots,k); load(in,neutral,k);
        load(in,mesh,filterCount*38*38); read(in,matrix,2); load(in,xyz,65*65*65);
        optics.resize(count(in,2,256));
        for (auto &o:optics) {
            int width=count(in,1,301);
            if (width%2==0) throw std::runtime_error("Invalid optical support");
            o.radius=width/2;
            read(in,&o.pitch,1); load(in,o.taps,3*width*width);
        }
        grain=std::make_unique<Grain>(in);
        if (!in || in.peek()!=EOF) throw std::runtime_error("Wrong E100 pack format");
    }

    int padding(int fullEdge, const double *controls) const {
        return controls[6]>0 ? diffusion(controls[7]*1000/fullEdge,controls[6]).radius : 0;
    }

    void render(const float *rgb,int w,int h,const double *controls,uint32_t seed,int filter,
                bool lightbox,float *out,int fullEdge=0,int originX=0,int originY=0) const {
        using slide_detail::parallel;
        if (w<=0 || h<=0 || filter<0 || filter>=filterCount || controls[7]<=0)
            throw std::runtime_error("Invalid E100 input");
        if (!fullEdge) fullEdge=std::max(w,h);
        double pitch=controls[7]*1000/fullEdge;
        Pixel offset;
        for (int c=0;c<3;++c)
            offset[c]=std::log10(scale)+std::log10(2.)*controls[0]+
                      correction[2*c]*controls[2]+correction[2*c+1]*controls[3];
        auto table=mesh.data()+filter*38*38;
        bool spread=controls[6]>0;
        std::vector<float> layer(spread ? size_t(h)*w*3 : 0);
        auto field=spread ? layer.data() : out;
        parallel(h,[&](size_t y){
            for (int x=0;x<w;++x) {
                size_t i=3*(y*w+x);
                expose(rgb+i,field+i,table);
            }
        });
        if (spread) {
            diffusion(pitch,controls[6]).apply(field,out,w,h);
            std::vector<float>().swap(layer);
        }
        parallel(h,[&](size_t y){
            for (int x=0;x<w;++x) develop(out+3*(y*w+x),offset);
        });
        if (controls[4]>0) {
            int stripe=std::max(1,786432/w);
            for (int y=0;y<h;y+=stripe)
                grain->apply(out+size_t(y)*w*3,w,std::min(h-y,stripe),pitch,seed,
                             originX,originY+y,controls[4]);
        }
        parallel(h,[&](size_t y){
            for (int x=0;x<w;++x) view(out+3*(y*w+x),matrix[lightbox]);
        });
    }
};
} // namespace fcfilm
