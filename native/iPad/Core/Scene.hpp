#pragma once
#include "Material.hpp"
#include <numeric>
#include <string>

// Scene evidence mirrors scene.py. Coordinates use the oriented photo's top left.
namespace pad {
using Series=vector<double>;
using Mask=vector<float>;
inline double sq(double x) { return x*x; }
inline double unit(double x) { return clamp(x,0.,1.); }
inline double percentile(Series a,double p=.5) {
    sort(a.begin(),a.end());
    double x=p*(a.size()-1);
    size_t i=size_t(x);
    return a[i]+(x-i)*(a[size_t(ceil(x))]-a[i]);
}
inline Bias chroma(V rgb) {
    for (auto &v:rgb) v=log2(max(v,.0001));
    return {rgb[0]-rgb[2],.5*(rgb[0]+rgb[2])-rgb[1]};
}
inline double distance(Bias a,Bias b={}) { return hypot(a[0]-b[0],a[1]-b[1]); }
inline Bias median(const vector<Bias> &a) {
    Series x,y;
    for (auto b:a) { x.push_back(b[0]); y.push_back(b[1]); }
    return {percentile(x),percentile(y)};
}

struct Scene {
    int w,h,n,source=0;
    vector<V> rgb;
    Series ev;
    Mask detail,neutrals;
    vector<Mask> masks;
    Bias cast{};
    double confidence=0;
    double support=0,spread=0,regionalDisagreement=0,edgeDisagreement=0;
    double darkFraction=0,highlightFraction=0,evP50=0;
    bool mixed=false;
    bool silhouette=false,outside=false;
    string caution;

    Series blur(Series a,double sigma,int derivative=0) const {
        const int r=int(4*sigma+.5);
        Series out(n),kernel;
        double sum=0;
        for (int j=-r;j<=r;j++) { kernel.push_back(exp(-.5*sq(j/sigma))); sum+=kernel.back(); }
        for (auto &v:kernel) v/=sum;
        Series dkernel(2*r+1);
        for (int j=-r;j<=r;j++) dkernel[r+j]=kernel[r+j]*(j/sq(sigma));
        for (int axis=1;axis<=2;axis++) {
            const int length=axis==1?h:w, stride=axis==1?w:1;
            const double *wt=(derivative==axis?dkernel:kernel).data()+r;
            if (axis==2) {
                for (int y=0;y<h;y++) {
                    const double *src=a.data()+y*w;
                    double *dst=out.data()+y*w;
                    const int innerStart=min(r,w), innerEnd=max(innerStart,w-r);
                    for (int x=0;x<innerStart;x++) {
                        double total=0;
                        for (int j=-r;j<=r;j++) {
                            int u=(x+j+2*w*(r+1))%(2*w);
                            if (u>=w) u=2*w-1-u;
                            total+=src[u]*wt[j];
                        }
                        dst[x]=total;
                    }
                    for (int x=innerStart;x<innerEnd;x++) {
                        double total=0;
                        for (int j=-r;j<=r;j++) total+=src[x+j]*wt[j];
                        dst[x]=total;
                    }
                    for (int x=innerEnd;x<w;x++) {
                        double total=0;
                        for (int j=-r;j<=r;j++) {
                            int u=(x+j+2*w*(r+1))%(2*w);
                            if (u>=w) u=2*w-1-u;
                            total+=src[u]*wt[j];
                        }
                        dst[x]=total;
                    }
                }
            } else {
                for (int y=0;y<h;y++) {
                    double *dst=out.data()+y*w;
                    fill_n(dst,w,0.);
                    for (int j=-r;j<=r;j++) {
                        int u=y+j;
                        if (u<0 || u>=h) {
                            u=(u+2*h*(r+1))%(2*h);
                            if (u>=h) u=2*h-1-u;
                        }
                        const double *src=a.data()+u*w;
                        const double k=wt[j];
                        for (int x=0;x<w;x++) dst[x]+=src[x]*k;
                    }
                }
            }
            swap(out,a);
        }
        return a;
    }
    double x(int i) const { return (i%w+.5)/w; }
    double y(int i) const { return (i/w+.5)/h; }

    void illuminant(const vector<Bias> &ch,bool fullEvidence=false) {
        vector<Bias> selected,low,high,regions[16];
        int diversity=0;
        neutrals.resize(n);
        auto viable=[&](int i){ return ev[i]>-1.9 && ev[i]<2.3; };
        for (int i=0;i<n;i++) {
            double norm=distance(ch[i]);
            diversity+=norm>.45;
            if (!viable(i) || norm>=.43) continue;
            selected.push_back(ch[i]);
            (ev[i]<0?low:high).push_back(ch[i]);
            regions[int(x(i)*4)+4*int(y(i)*4)].push_back(ch[i]);
            neutrals[i]=1;
        }
        support=double(selected.size())/double(max(1,n));
        if (selected.size()<16) {
            mixed=true;
            return;
        }
        cast=median(selected);
        Series dist,regional;
        for (auto b:selected) dist.push_back(distance(b,cast));
        for (auto &r:regions) if (r.size()>=max(4,n/800)) regional.push_back(distance(median(r),cast));
        double spreadVal=percentile(dist), disagree=regional.empty()?1:percentile(regional,.8);
        double tonal=min(low.size(),high.size())>16?distance(median(low),median(high)):0;
        spread=spreadVal;
        regionalDisagreement=disagree;
        mixed=(disagree>.17 || tonal>.19 || spreadVal>.19);
        bool reject=(mixed || distance(cast)>.34);
        if (reject && !fullEvidence) return;
        vector<V> d(n);
        for (int c=0;c<3;c++) {
            Series a(n);
            for (int i=0;i<n;i++) a[i]=rgb[i][c];
            auto dx=blur(a,1,2), dy=blur(a,1,1);
            for (int i=0;i<n;i++) d[i][c]=hypot(dx[i],dy[i]);
        }
        Series edges[3];
        for (int i=0;i<n;i++) {
            if (distance(ch[i],cast)>=max(.035,1.7*spreadVal)) neutrals[i]=0;
            if (viable(i) && distance(ch[i])<.65 && *max_element(d[i].begin(),d[i].end())>.0004)
                for (int c=0;c<3;c++) edges[c].push_back(d[i][c]);
        }
        if (edges[0].size()<16) {
            edgeDisagreement=1.;
            return;
        }
        V mean{};
        for (int c=0;c<3;c++) {
            double ceiling=percentile(edges[c],.95);
            for (double v:edges[c]) mean[c]+=min(v,ceiling);
            mean[c]/=edges[c].size();
        }
        double error=distance(chroma(mean),cast);
        edgeDisagreement=error;
        if (reject) return;
        confidence=min({selected.size()/(n*.14),regional.size()/8.,diversity/(n*.08),1.})
                  *unit(1-max({spreadVal/.31,disagree/.31,error/.44,tonal/.34}));
    }

    Scene(const float *src,int width,int height,const double *boxes,int count,bool fullEvidence=false) {
        double scale=min(1.,224./max(width,height));
        w=max(1,int(lrint(width*scale))); h=max(1,int(lrint(height*scale))); n=w*h;
        int samples=min(6,int(ceil(1/scale)));
        rgb.resize(n); ev.resize(n); detail.resize(n);
        Series center(n),square(n),central;
        vector<Bias> ch(n);
        int dark=0,bright=0,strong=0;
        for (int i=0;i<n;i++) {
            auto &p=rgb[i];
            for (int j=0;j<samples;j++) for (int k=0;k<samples;k++) {
                int yy=int((i/w+(j+.5)/samples)*height/h);
                int xx=int((i%w+(k+.5)/samples)*width/w);
                for (int c=0;c<3;c++) p[c]+=src[3*(yy*width+xx)+c];
            }
            for (auto &v:p) v=max(0.,v/(samples*samples));
            ev[i]=log2(max((p[0]*.2627+p[1]*.678+p[2]*.0593)/.18,1./16384));
            square[i]=sq(ev[i]);
            center[i]=.16+exp(-(sq(x(i)-.5)+sq(y(i)-.49))/.125);
            if (center[i]>.7) central.push_back(ev[i]);
            ch[i]=chroma(p);
            dark+=ev[i]<-3; bright+=ev[i]>2; strong+=distance(ch[i])>1.45;
        }
        double sigma=max(.6,max(h,w)/110.);
        auto mu=blur(ev,sigma),second=blur(square,sigma);
        for (int i=0;i<n;i++) {
            double t=sqrt(max(0.,second[i]-sq(mu[i])));
            detail[i]=unit((t-.015)/.15)*unit((1.25-t)/.75);
        }
        illuminant(ch,fullEvidence);
        for (int j=0;j<abs(count) && masks.size()<5;j++) {
            const double *b=boxes+j*5;
            if (count>0 && (b[4]<.65 || min(b[2]*w,b[3]*h)<4)) continue;
            Mask m(n);
            double nearest=1e10; int closest=0;
            for (int i=0;i<n;i++) {
                double u=x(i)-b[0],v=y(i)-b[1];
                if (count<0) {
                    m[i]=u>=0 && u<b[2] && v>=0 && v<b[3];
                    double d=sq(u-.5*b[2])+sq(v-.5*b[3]);
                    if (d<nearest) { nearest=d; closest=i; }
                } else {
                    double d=sq((u/b[2]-.5)/.46)+sq((v/b[3]-.52)/.46);
                    if (d<=1) m[i]=1-.8*d;
                }
            }
            if (count<0 && *max_element(m.begin(),m.end())==0) m[closest]=1;
            masks.push_back(std::move(m));
            source=count<0?1:2;
        }
        if (masks.empty()) {
            auto local=blur(ev,max(1.,h/15.));
            Mask m(n);
            for (int i=0;i<n;i++) {
                double salience=unit(abs(ev[i]-local[i])/1.3)+.6*unit(distance(ch[i])/1.4);
                m[i]=center[i]*(.65+.75*detail[i]+.5*salience);
            }
            masks.push_back(std::move(m));
        }
        double q01=percentile(ev,.01),q05=percentile(ev,.05),q50=percentile(ev),q99=percentile(ev,.99);
        darkFraction=double(dark)/double(max(1,n));
        highlightFraction=double(bright)/double(max(1,n));
        evP50=q50;
        silhouette=percentile(central.empty()?ev:central)<-1.9 && bright>.019*n && dark>.12*n && q99-q05>5.3;
        outside=q99<-6 || q01>5;
        if (q99-q01<1.9) caution="The tonal range is narrow. Keep the existing atmosphere.";
        else if (q50>1.12 && q05>-.9) caution="The bright key may be intentional. Keep its placement.";
        else if (silhouette) caution="The dark subject may be a silhouette. Keep its placement.";
        else if (q50<-1.5 && percentile(ev,.75)<-.35 && q99>2.4)
            caution="The deep shadows may be intentional. Keep the existing mood.";
        else if (strong>.4*n && confidence<.25)
            caution="The color may come from the subject or the light. Keep the as-shot treatment.";
        // Scene snapshots use float32 on the Mac, including sort keys.
        for (double &v:ev) v=float(v);
        for (auto &p:rgb) for (double &v:p) v=float(v);
    }
};
} // namespace pad
