#include "Scene.hpp"
#include <cstdio>

// Port of assistant.py's strips-3 hybrid solver. The assistant only selects
// controls. It never alters the photograph, filter, or physical finish.
namespace pad {
static V bands(const Series &a,int start=0,int count=50) {
    V out{};
    int step=count/10;
    for (int j=0;j<3;j++) {
        int i=start+(1+3*j)*step;
        out[j]=accumulate(a.begin()+i,a.begin()+i+2*step,0.)/(2*step);
    }
    return out;
}
static double below(double actual,double goal) {
    double d=max(0.,goal-actual);
    return d<.5 ? d*d : d-.25;
}

struct Region {
    int sign,start;
    double center,tolerance,separation,weight;
};
struct Plan {
    const Scene &scene;
    const Material &m;
    string intent,caution;
    Knobs base{},bounds{},seed{};
    vector<Region> regions;
    vector<V> points;
    double color=0;

    V sample(const Mask &mask,int count,bool save=true) {
        vector<int> index;
        for (int i=0;i<scene.n;i++) if (mask[i]>0) index.push_back(i);
        if (index.empty()) throw runtime_error("Empty selection");
        stable_sort(index.begin(),index.end(),[&](int a,int b){return scene.ev[a]<scene.ev[b];});
        Series cdf,stops;
        double mass=0;
        for (int i:index) cdf.push_back(mass+=mask[i]);
        for (int j=0;j<count;j++) {
            auto it=lower_bound(cdf.begin(),cdf.end(),mass*(j+.5)/count);
            int i=index[it-cdf.begin()];
            if (save) points.push_back(scene.rgb[i]);
            stops.push_back(scene.ev[i]);
        }
        return bands(stops,0,count);
    }

    Plan(const Scene &s,const Material &film,string key,int locks,const double *manual):
        scene(s),m(film),intent(key) {
        if (s.outside) caution="The input has too little usable exposure information.";
        else if (intent=="auto" && !s.source) caution=s.caution;
        if (s.source==2 && intent=="auto" && s.silhouette) {
            auto b=sample(s.masks.front(),40,false);
            if (b[1]<-4 || b[2]-b[0]<.2) caution="The face has too little separation to rule out a silhouette.";
        }
        double cast=distance(s.cast);
        if (s.confidence>.46 && cast>.045 && cast<.35) color=s.confidence;
        bounds={m.slide?.72:1.,m.paper?.46:0.,color?.12:0.,color?.09:0.};
        for (int i=0;i<4;i++) {
            if (!caution.empty() || key=="low-key" || key=="high-key") bounds[i]*=.5;
            if (locks&(1<<i)) {
                bounds[i]=0;
                base[i]=i==1&&!m.paper ? 0 : manual[i];
            }
            if (i>=2 && color) seed[i]=clamp(-.38*s.cast[i-2],-bounds[i],bounds[i]);
        }
        bool portrait=s.source || key=="portrait";
        for (auto &mask:s.masks) {
            int start=int(points.size());
            auto b=sample(mask,50);
            double center=clamp(49.5+(portrait?8.5:9.)*b[1],11.,86.);
            center+=key=="portrait"?2:key=="low-key"?-5:key=="high-key"?5:0;
            regions.push_back({0,start,center,portrait?4.:7.,min(2.5,b[2]-b[0])*(portrait?8.5:6.),
                               (portrait?1.:.72)/sqrt(double(s.masks.size()))});
        }
        for (int sign:{-1,1}) {
            bool high=sign>0;
            Mask mask(s.n);
            for (int i=0;i<s.n;i++) {
                double ev=sign*s.ev[i];
                if (ev>(high?1.15:1.55) && ev<(high?4.:5.8)) mask[i]=s.detail[i];
            }
            double mass=accumulate(mask.begin(),mask.end(),0.)/s.n;
            if (mass<.001) continue;
            int start=int(points.size());
            auto b=sample(mask,50);
            double weight=min(1.,sqrt(mass/.07))*(high?1.:.68);
            if (key==(high?"high-key":"low-key")) weight*=.22;
            regions.push_back({sign,start,0,0,min(2.5,b[2]-b[0])*(high?6.:3.8),weight});
        }
        if (color) sample(s.neutrals,30);
    }
};

struct Result {
    Knobs x{},terms{};
    double loss=0;
    Series residual,levels,gaps;
    void add(int part,double value) {
        residual.push_back(value);
        terms[part]+=value*value;
        loss+=value*value;
    }
};

struct Objective {
    const Plan &plan;
    vector<V> exposed;
    Bias target{};
    Result initial;
    Objective(const Plan &p,int spectrum):plan(p) {
        for (auto a:p.points) exposed.push_back(p.m.expose(a,spectrum));
        initial=evaluate({},true);
    }
    Series lightness(Knobs x,Bias *color=nullptr) const {
        const auto &m=plan.m;
        Spectrum lamp{};
        if (m.paper) lamp=m.printer(x);
        Series l;
        l.reserve(exposed.size());
        for (auto point:exposed) {
            auto rgb=m.forward(point,x,lamp);
            if (color && plan.color && l.size()>=exposed.size()-30) {
                auto c=chroma(rgb);
                for (int k=0;k<2;k++) (*color)[k]+=c[k]/30;
            }
            double y=.2126729*rgb[0]+.7151522*rgb[1]+.072175*rgb[2];
            l.push_back(y>216./24389?116*cbrt(y)-16:24389./27*y);
        }
        return l;
    }
    Result evaluate(Knobs x,bool baseline=false) {
        Result r;
        r.x=x;
        Knobs setting=plan.base;
        for (int k=0;k<4;k++) setting[k]+=x[k];
        Bias color{};
        auto l=lightness(setting,&color);
        for (auto &region:plan.regions) {
            auto [lo,mid,hi]=bands(l,region.start);
            double w=region.weight,gap=hi-lo;
            if (!region.sign) {
                r.add(0,w*below(mid,region.center-region.tolerance)/6);
                r.add(0,w*below(-mid,-region.center-region.tolerance)/6);
                r.add(0,w*below(gap,region.separation)/5);
                r.levels.push_back(mid);
            } else {
                bool high=region.sign>0;
                r.add(1,w*(high?below(-hi,-95.5)/4:below(lo,5.5)/5));
                r.add(1,w*below(gap,region.separation)/(high?4:4.5));
                r.add(1,below(gap,.82*(baseline?gap:initial.gaps[r.gaps.size()]))/1.7);
                r.levels.push_back(high?hi:lo);
            }
            r.gaps.push_back(gap);
        }
        if (plan.color) for (int k=0;k<2;k++) {
            if (baseline) target[k]=color[k]+plan.seed[k+2];
            r.add(2,plan.color*(color[k]-target[k])/.17);
        }
        Knobs weights{.24,.5,1.25,1.5};
        for (int k=0;k<4;k++) r.add(3,x[k]*weights[k]);
        return r;
    }
    bool safe(const Result &r) const {
        for (int i=0;i<plan.regions.size();i++) {
            int sign=plan.regions[i].sign;
            double gap=initial.gaps[i],a=initial.levels[i],b=r.levels[i];
            if (!sign) {
                if (plan.intent=="low-key" && b>a+1) return false;
                if (plan.intent=="high-key" && b<a-1) return false;
                if (r.gaps[i]<.70*gap && gap-r.gaps[i]>2) return false;
            } else {
                if (r.gaps[i]<.67*gap && gap-r.gaps[i]>1.7) return false;
                if (sign>0 && b>98.7 && a<96) return false;
            }
        }
        return true;
    }
    // Damped Gauss-Newton step. Inactive columns are zero, so the diagonal
    // damping fixes their steps at zero and keeps the 4x4 system definite.
    Knobs step(const Result &best) {
        auto b=plan.bounds;
        Series j[4];
        for (int i=0;i<4;i++) {
            j[i].resize(best.residual.size());
            if (!b[i]) continue;
            Knobs plus=best.x,minus=best.x;
            plus[i]=min(b[i],plus[i]+.002);
            minus[i]=max(-b[i],minus[i]-.002);
            auto up=evaluate(plus),down=evaluate(minus);
            for (int k=0;k<j[i].size();k++)
                j[i][k]=(up.residual[k]-down.residual[k])*b[i]/(plus[i]-minus[i]);
        }
        double a[4][5]{};
        for (int i=0;i<4;i++) {
            for (int k=0;k<4;k++) a[i][k]=inner_product(j[i].begin(),j[i].end(),j[k].begin(),0.);
            a[i][i]+=.008;
            a[i][4]=-inner_product(j[i].begin(),j[i].end(),best.residual.begin(),0.);
        }
        for (int i=0;i<4;i++) {
            double pivot=a[i][i];
            for (int k=i;k<=4;k++) a[i][k]/=pivot;
            for (int r=0;r<4;r++) if (r!=i) {
                double f=a[r][i];
                for (int k=i;k<=4;k++) a[r][k]-=f*a[i][k];
            }
        }
        Knobs d{};
        double scale=1.;
        for (int i=0;i<4;i++) scale=max(scale,abs(a[i][4])/.72);
        for (int i=0;i<4;i++) d[i]=b[i]*a[i][4]/scale;
        return d;
    }
    Result solve() {
        Result best=initial;
        auto b=plan.bounds;
        for (int bias=0;bias<(plan.seed==Knobs{}?1:2);bias++)
            for (int f=-2;f<=2;f++) {
                if (f && !b[0]) continue;
                Knobs x=bias?plan.seed:Knobs{};
                x[0]=b[0]*f/2;
                for (int p=-2;p<=(b[1]?1:-2);p++) {
                    x[1]=p==-2?0:clamp(.55*x[0]+.65*p*b[1],-b[1],b[1]);
                    if (x==Knobs{}) continue;
                    auto test=evaluate(x);
                    if (test.loss<best.loss && safe(test)) best=std::move(test);
                }
            }
        if (best.loss<1e-8) return best;
        for (int i=0;i<5;i++) {
            auto d=step(best);
            double loss=best.loss;
            for (double f:{1.,.5,.25,.125}) {
                auto x=best.x;
                for (int k=0;k<4;k++) x[k]=clamp(x[k]+f*d[k],-b[k],b[k]);
                auto test=evaluate(x);
                if (test.loss<best.loss-1e-8 && safe(test)) { best=std::move(test); break; }
            }
            if (loss-best.loss<1e-5) break;
        }
        return best;
    }
};

struct Decision {
    int status; // 0 hold, 1 apply, 2 abstain
    string reason;
    Knobs x{};
    double gain=0,risk=0;
    double highlightL=-1.0,minSubjectL=100.0;
};

static Decision recommend(Plan plan) {
    if (plan.intent=="preserve") return {0,"Preserve the manual settings."};
    if (plan.intent=="silhouette") return {0,"Keep the intended silhouette."};
    if (plan.bounds==Knobs{}) return {0,"No eligible control is unlocked."};
    if (!plan.caution.empty()) return {2,plan.caution,{},0,1};
    Objective obj(plan,0);
    auto best=obj.solve();
    const auto &start=obj.initial;
    double gain=start.loss-best.loss,risk=0;
    if (start.loss<.004 && gain<.004) return {0,"The current print is within its exposure and color ranges.",{},gain};
    if (gain<.018 || gain<.04*start.loss) return {2,"No test strip improves enough on the current result.",{},gain};

    if (!plan.m.neutral) {
        Objective other[]={Objective(plan,1),Objective(plan,2)};
        Knobs limits{.30,.18,.07,.055};
        double span=0,trade=0,bias=0;
        for (auto &alt:other) {
            auto test=alt.solve();
            Knobs d{};
            for (int k=0;k<4;k++) {
                d[k]=test.x[k]-best.x[k];
                risk=max(risk,abs(d[k])/limits[k]);
            }
            span=max(span,abs(d[0]));
            trade=max(trade,abs(.55*d[0]-d[1]));
            bias=max({bias,abs(d[2]),abs(d[3])});
        }
        bool safe=false;
        for (double fraction:{1.,.875,.75,.5}) {
            if (fraction!=1 && risk>=1) break;
            auto x=best.x;
            for (auto &v:x) v*=fraction;
            auto trial=obj.evaluate(x);
            if (!obj.safe(trial) || start.loss-trial.loss<max(.018,.04*start.loss)) continue;
            safe=true;
            for (auto &alt:other) {
                auto transfer=alt.evaluate(x);
                if (alt.initial.loss-transfer.loss+transfer.terms[3]<-1e-8 || !alt.safe(transfer)) safe=false;
            }
            if (safe) { best=std::move(trial); gain=start.loss-best.loss; break; }
        }
        if (!safe) risk=max(risk,1.);
        // Resolve film / paper trades by solving again at nominal film exposure.
        auto x=best.x;
        bool disputed=risk>=1 && span>=.30 && trade<.18 && bias<.055;
        bool tradeoff=abs(x[0])>=.25 && abs(x[1])>=.10 && x[0]*x[1]>0;
        if (plan.bounds[0] && plan.bounds[1] && (disputed || (risk<1 && tradeoff))) {
            Plan fixed=plan;
            fixed.bounds[0]=0;
            auto fallback=recommend(fixed);
            if (fallback.status==1) {
                bool tie=fallback.gain>=gain-1e-8;
                auto y=fallback.x;
                if (!tie && !disputed && !x[2] && !x[3] && !y[2] && !y[3]) {
                    for (int k=0;k<4;k++) { x[k]+=plan.base[k]; y[k]+=plan.base[k]; }
                    auto a=obj.lightness(x),b=obj.lightness(y);
                    for (int i=0;i<a.size();i++) a[i]=abs(a[i]-b[i]);
                    tie=percentile(a,.95)<=1.;
                }
                if (tie || disputed) {
                    fallback.reason="Hold film exposure. "+fallback.reason;
                    return fallback;
                }
            }
        }
    }
    if (risk>=1) return {2,"Plausible spectra disagree on the adjustment.",{},gain,risk};
    int area=0;
    for (int k=1;k<3;k++)
        if (start.terms[k]-best.terms[k]>start.terms[area]-best.terms[area]) area=k;
    string reason;
    if (area==2) reason="Partial color balance supported by neutral areas and image edges.";
    else if (area==0) {
        reason=best.levels[0]>start.levels[0]?"Lift ":"Lower ";
        reason+=plan.scene.source==2?"facial shadows":plan.scene.source==1?"the selected area":"the midtones";
        reason+=" while retaining tonal separation.";
    } else {
        reason="Improve separation in textured shadows.";
        for (int i=0;i<plan.regions.size();i++) if (plan.regions[i].sign>0 && best.levels[i]<start.levels[i])
            reason="Leave more room for texture in the highlights.";
    }
    double highlightL=-1.0,minSubjectL=100.0;
    for (size_t i=0;i<plan.regions.size() && i<best.levels.size();i++) {
        if (plan.regions[i].sign==0) minSubjectL=min(minSubjectL,best.levels[i]);
        else if (plan.regions[i].sign>0) highlightL=best.levels[i];
    }
    return {1,reason,best.x,gain,risk,highlightL,minSubjectL};
}
} // namespace pad

static int meterScene(void *ptr, const pad::Scene &scene, const char *intent, int locks,
                      const double *manual, int limited, double *result, char *reason, int capacity,
                      bool extended = false) {
    pad::Plan plan(scene, *static_cast<pad::Material*>(ptr), intent, locks, manual);
    auto d = pad::recommend(plan);
    pad::Knobs limits{.33, .2, .07, .06};
    if (limited) for (int i = 0; i < 4; i++) if (std::abs(d.x[i]) > limits[i])
        d = {2, "The rendered source has limited highlight latitude.", {}, d.gain, d.risk};
    std::copy(d.x.begin(), d.x.end(), result);
    result[4] = d.gain; result[5] = d.risk; result[6] = scene.source; result[7] = d.status;
    if (extended) {
        result[8] = d.highlightL;
        result[9] = d.minSubjectL;
        pad::Series mids;
        for (const auto &mask : scene.masks) {
            float m = 0.0f;
            for (float v : mask) if (v > m) m = v;
            if (m <= 0.0f) continue;
            float thresh = 0.4f * m;
            pad::Series vals;
            for (int i = 0; i < scene.n; i++) {
                if (mask[i] > thresh) vals.push_back(scene.ev[i]);
            }
            if (!vals.empty()) mids.push_back(pad::percentile(std::move(vals), 0.5));
        }
        result[10] = mids.empty() ? 0.0 : pad::percentile(std::move(mids), 0.5);
    }
    std::snprintf(reason, capacity, "%s", d.reason.c_str());
    return 1;
}

extern "C" void *pad_scene_create(const float *rgb, int w, int h, const double *boxes, int count) {
    try { return new pad::Scene(rgb, w, h, boxes, count); } catch (...) { return nullptr; }
}

extern "C" void pad_scene_close(void *scene) {
    delete static_cast<pad::Scene*>(scene);
}

extern "C" int pad_meter_scene(void *ptr, const void *scene, const char *intent, int locks,
                               const double *manual, int limited, double *result, char *reason, int capacity) {
    try {
        return meterScene(ptr, *static_cast<const pad::Scene*>(scene), intent, locks, manual,
                          limited, result, reason, capacity, false);
    } catch (...) { return 0; }
}

extern "C" int pad_meter_scene_ext(void *ptr, const void *scene, const char *intent, int locks,
                                   const double *manual, int limited, double *result11, char *reason, int capacity) {
    try {
        return meterScene(ptr, *static_cast<const pad::Scene*>(scene), intent, locks, manual,
                          limited, result11, reason, capacity, true);
    } catch (...) { return 0; }
}

extern "C" int pad_meter(void *ptr,const float *rgb,int w,int h,const char *intent,int locks,
                         const double *manual,const double *boxes,int count,int limited,
                         double *result,char *reason,int capacity) {
    try {
        pad::Scene scene(rgb,w,h,boxes,count);
        return meterScene(ptr,scene,intent,locks,manual,limited,result,reason,capacity);
    } catch (...) { return 0; }
}
