// Optional CPU preview kernels for filmcomputer.fast, C++17.
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <thread>
#include <vector>
#include <cstring>
#include <limits>
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace {
using std::min;
using std::max;
struct Pixel { float r,g,b; };
using Quad = float __attribute__((ext_vector_type(4)));
constexpr int curve_n=16384;

template<typename F> void parallel(int n,int threshold,F fn){
    int workers=min<int>(min(10u,max(1u,std::thread::hardware_concurrency())),max(1,n/threshold));
    if(workers==1){fn(0,n);return;}
#ifdef __APPLE__
    auto task=[&](size_t i){fn(int(i*n/workers),int((i+1)*n/workers));};
    dispatch_apply_f(workers,DISPATCH_APPLY_AUTO,&task,
                     [](void *f,size_t i){ (*static_cast<decltype(task)*>(f))(i); });
#else
    std::vector<std::thread> threads;
    for(int i=1;i<workers;++i){
        int begin=int(int64_t(n)*i/workers),end=int(int64_t(n)*(i+1)/workers);
        try { threads.emplace_back(fn,begin,end); }
        catch(...) { fn(begin,end); }
    }
    fn(0,n/workers);
    for(auto &t:threads)t.join();
#endif
}

inline float bounded(float x){return max(0.f,min(x,1.f));}
inline Pixel gamut(float r,float g,float b){
    float y=bounded(.2126390059f*r+.7151686788f*g+.0721923154f*b);
    float high=max(r,max(g,b)), low=min(r,min(g,b));
    if(high-y<=.85f*(1-y) && y-low<=.85f*y) return {r,g,b};
    float edge=max((high-y)/max(1.f-y,1e-12f),(y-low)/max(y,1e-12f));
    if(edge<=.85f) return {r,g,b};
    float x=edge-.85f;
    float s=(.85f+.15f*x/(.15f+x))/edge;
    return {bounded(y+(r-y)*s),bounded(y+(g-y)*s),bounded(y+(b-y)*s)};
}
inline float curve(float x,int c,const float *profile){
    float q=bounded((x+3.f)*(1.f/7.f))*curve_n;
    int i=min(int(q),curve_n-1);
    const float *p=profile+c*(curve_n+1)+i;
    return p[0]+(p[1]-p[0])*(q-i);
}
inline Quad mix(Quad a,Quad b,float t){return a+(b-a)*t;}
inline Quad tri(const Quad *cells,int n,float r,float g,float b){
    float x=bounded(r)*(n-1),y=bounded(g)*(n-1),z=bounded(b)*(n-1);
    int i=min(int(x),n-2),j=min(int(y),n-2),k=min(int(z),n-2);
    x-=i;y-=j;z-=k;
    const Quad *p=cells+(i*n+j)*n+k;
    const Quad *q=p+n*n;
    Quad a=mix(mix(p[0],p[1],z),mix(p[n],p[n+1],z),y);
    Quad b0=mix(mix(q[0],q[1],z),mix(q[n],q[n+1],z),y);
    return mix(a,b0,x);
}
} // namespace

extern "C" void fc_neutral(int n,const Pixel *in,Pixel *out,const float *gains,const float *matrix){
    parallel(n,32768,[=](int begin,int end){
        for(int i=begin;i<end;++i){
            float r=max(0.f,in[i].r)*gains[0],g=max(0.f,in[i].g)*gains[1],b=max(0.f,in[i].b)*gains[2];
            float y=r*.262700212f+g*.6779980715f+b*.0593017165f;
            float a=max(0.f,y-.18f);
            float z=y<=.18f ? 1.f : (.18f+.82f*a/(.82f+a))/y;
            auto project=[=](int c){return z*(matrix[c]*r+matrix[c+3]*g+matrix[c+6]*b);};
            out[i]=gamut(project(0),project(1),project(2));
        }
    });
}

extern "C" void fc_expose(int n,const Pixel *in,Pixel *out,int grid,const Quad *table){
    parallel(n,24576,[=](int begin,int end){
        for(int i=begin;i<end;++i){
            float r=max(0.f,in[i].r),g=max(0.f,in[i].g),b=max(0.f,in[i].b);
            float power=(r+g)+b;
            float f=grid/max(1e-30f,power);
            float x=r*f,y=g*f;
            int a=min(int(x),grid),s=min(int(y),grid);
            x-=a;y-=s;
            const Quad *p=table+a*(grid+2)+s;
            Quad c=p[0],v=p[1],u=p[grid+2];
            Quad value=(c+(u-c)*x+(v-c)*y-(p[grid+3]+c-u-v)*min(0.f,1.f-x-y))*power;
            out[i]={value[0],value[1],value[2]};
        }
    });
}

extern "C" void fc_develop(int n,Pixel *field,const float *shifts,float strength,const float *film){
    parallel(n,16384,[=](int begin,int end){
        for(int i=begin;i<end;++i){
            auto logh=[](float x){return std::log10(max(x*(1.f/.18f),1e-12f));};
            float r=logh(field[i].r),g=logh(field[i].g),b=logh(field[i].b);
            float avg=(r+g+b)/3.f;
            auto d=[=](float x,int c){
                return curve(x+shifts[c]+strength*.7f*std::tanh((x-avg)/.7f),c,film);
            };
            field[i]={d(r,0),d(g,1),d(b,2)};
        }
    });
}

extern "C" void fc_finish(int n,Pixel *field,const float *inv_film,
                          int lamp_n,const Quad *lamp,float paper_ev,const float *paper,
                          const float *inv_paper,int view_n,const Quad *view,const float *matrix){
    parallel(n,12288,[=](int begin,int end){
        for(int i=begin;i<end;++i){
            Pixel d=field[i];
            float a=d.r*inv_film[0],b=d.g*inv_film[1],c=d.b*inv_film[2];
            if(lamp_n){
                Quad e=tri(lamp,lamp_n,a,b,c);
                a=curve(e[0]+paper_ev,0,paper)*inv_paper[0];
                b=curve(e[1]+paper_ev,1,paper)*inv_paper[1];
                c=curve(e[2]+paper_ev,2,paper)*inv_paper[2];
            }
            Quad logxyz=tri(view,view_n,a,b,c);
            float x=std::exp2(logxyz[0]),y=std::exp2(logxyz[1]),z=std::exp2(logxyz[2]);
            auto project=[=](int k){return x*matrix[k]+y*matrix[k+3]+z*matrix[k+6];};
            field[i]=gamut(project(0),project(1),project(2));
        }
    });
}

namespace {
inline int reflect(int i,int size){
    if(i>=0 && i<size) return i;
    int j=i%(2*size);
    if(j<0) j+=size*2;
    return j<size ? j : 2*size-1-j;
}

// Convolve a row of scalar or four-component samples. Only the margins
// use reflected addressing. Input and output are separate storage.
template<class T> void row_gauss(const T *src,T *dst,int width,int radius,const float *weights){
    auto edge=[&](int i){
        T val=src[i]*weights[0];
        for(int j=1;j<=radius;++j)
            val+=(src[reflect(i-j,width)]+src[reflect(i+j,width)])*weights[j];
        dst[i]=val;
    };
    int i=0;
    for(;i<min(radius,width);++i)edge(i);
    if(i<width-radius){
        for(int a=i;a<width-radius;++a)dst[a]=src[a]*weights[0];
        for(int j=1;j<=radius;++j){
            float k=weights[j];
            for(int a=i;a<width-radius;++a)dst[a]+=(src[a-j]+src[a+j])*k;
        }
        i=width-radius;
    }
    for(;i<width;++i)edge(i);
}

template<class T> void col_gauss(const T *src,T *dst,int h,int w,int y,int radius,const float *weights){
    const T *p=src+y*w;
    for(int x=0;x<w;++x)dst[x]=p[x]*weights[0];
    for(int j=1;j<=radius;++j){
        const T *a=src+reflect(y-j,h)*w;
        const T *b=src+reflect(y+j,h)*w;
        float k=weights[j];
        for(int x=0;x<w;++x)dst[x]+=(a[x]+b[x])*k;
    }
}

void box(const float *src,float *temp,float *out,int w,int h,int radius){
    const double scale=1./(1+2*radius);
    parallel(h,max(1,32768/w),[=](int begin,int end){
        for(int y=begin;y<end;++y){
            const float *a=src+y*w;
            float *dst=temp+y*w;
            double sum=0.;
            for(int i=-radius;i<=radius;++i)sum+=a[reflect(i,w)];
            dst[0]=float(sum*scale);
            int i=1;
            for(;i<min(w,radius+1);++i){
                sum+=double(a[reflect(i+radius,w)])-double(a[reflect(i-radius-1,w)]);
                dst[i]=float(sum*scale);
            }
            for(;i<w-radius;++i){
                sum+=double(a[i+radius])-double(a[i-radius-1]);
                dst[i]=float(sum*scale);
            }
            for(;i<w;++i){
                sum+=double(a[reflect(i+radius,w)])-double(a[reflect(i-radius-1,w)]);
                dst[i]=float(sum*scale);
            }
        }
    });
    parallel(w,max(48,32768/h),[=](int begin,int end){
        const int width=end-begin;
        std::vector<double> state(width,0.);
        double *sum=state.data();
        for(int j=-radius;j<=radius;++j){
            const float *b=temp+reflect(j,h)*w+begin;
            for(int x=0;x<width;++x)sum[x]+=b[x];
        }
        for(int x=0;x<width;++x)out[begin+x]=float(sum[x]*scale);
        for(int y=1;y<h;++y){
            const float *a=temp+reflect(y-radius-1,h)*w+begin;
            const float *b=temp+reflect(y+radius,h)*w+begin;
            float *d=out+y*w+begin;
            for(int x=0;x<width;++x){
                sum[x]+=double(b[x])-double(a[x]);
                d[x]=float(sum[x]*scale);
            }
        }
    });
}
} // namespace

// kernel[0] is the central tap. Negative radius requests four cascaded boxes.
extern "C" void fc_mix(float *field,float *plane,float *temp,int h,int w,int c,
                        int radius,const float *kernel,float amount,int inhibition){
    int n=h*w;
    parallel(n,16384,[=](int start,int stop){
        for(int i=start;i<stop;++i)plane[i]=field[3*i+c];
    });
    if(radius<0){
        for(int i=0;i<4;++i) box(plane,temp,plane,w,h,int(kernel[i]));
    }else{
        parallel(h,max(1,12288/w),[=](int start,int stop){
            for(int y=start;y<stop;++y)col_gauss(plane,temp+y*w,h,w,y,radius,kernel);
        });
        parallel(h,max(1,12288/w),[=](int start,int stop){
            for(int y=start;y<stop;++y)row_gauss(temp+y*w,plane+y*w,w,radius,kernel);
        });
    }
    parallel(n,16384,[=](int start,int stop){
        if(inhibition){
            for(int i=start;i<stop;++i){
                float &x=field[3*i+c];
                x+=amount*.08f*std::tanh((x-plane[i])/.08f);
            }
        }else{
            for(int i=start;i<stop;++i){
                float &x=field[3*i+c];
                x=x*(1.f-amount)+plane[i]*amount;
            }
        }
    });
}

namespace {
using u64=uint64_t;
using u128=__uint128_t;

// Counter position and seed key match the research Philox field. 10 rounds,
// four 64-bit words per pixel. Box-Muller pairs are independent of strip size.
inline Quad noise(u64 position,u64 k0,u64 k1){
    u64 a=position+1,b=0,c=0,d=0;
    for(int i=0;i<10;++i){
        u128 ac=u128(a)*0xD2E7470EE14C6C93ULL,cc=u128(c)*0xCA5A826395121157ULL;
        a=u64(cc>>64)^b^k0;
        c=u64(ac>>64)^d^k1;
        b=u64(cc);d=u64(ac);
        k0+=0x9E3779B97F4A7C15ULL;
        k1+=0xBB67AE8584CAA73BULL;
    }
    auto value=[](u64 x){return (float(x>>40)+.5f)*(1.f/16777216.f);};
    const float tau=6.2831853071795864769f;
    float ra=std::sqrt(-2.f*std::log(value(a))),pb=tau*value(b);
    float rc=std::sqrt(-2.f*std::log(value(c))),pd=tau*value(d);
    return Quad{ra*std::cos(pb),ra*std::sin(pb),rc*std::cos(pd),rc*std::sin(pd)};
}
} // namespace

extern "C" void fc_grain(float *field,int h,int w,const u64 *keys,int radius,const float *weights,
                         float gain,float corr,const float *inv_max){
    int step=max(24,65536/w);
    int slabs=(h+step-1)/step;
    const float share=std::sqrt(corr),residual=std::sqrt(1.f-corr);
    parallel(slabs,1,[=](int begin,int end){
        std::vector<Quad> raw(size_t(min(h,step+2*radius))*w),row(w),filtered(w);
        for(int slab=begin;slab<end;++slab){
            int y0=slab*step,y1=min(h,y0+step);
            int first=max(0,y0-radius),last=min(h,y1+radius);
            for(int i=0;i<(last-first)*w;++i) raw[i]=noise(u64(first)*w+i,keys[0],keys[1]);
            for(int y=y0;y<y1;++y){
                col_gauss(raw.data(),row.data(),last-first,w,y-first,radius,weights);
                row_gauss(row.data(),filtered.data(),w,radius,weights);
                for(int x=0;x<w;++x){
                    Quad value=filtered[x];
                    const float common=value[3]*share;
                    float *p=field+(y*w+x)*3;
                    for(int i=0;i<3;++i){
                        float v=bounded(p[i]*inv_max[i]);
                        p[i]+=gain*(common+residual*value[i])*std::sqrt(4.f*v*(1.f-v));
                    }
                }
            }
        }
    });
}
