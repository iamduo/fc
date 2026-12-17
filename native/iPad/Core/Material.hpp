#pragma once
#include "Bridge.h"
#include <algorithm>
#include <array>
#include <cmath>
#include <fstream>
#include <memory>
#include <vector>

namespace pad {
using namespace std;
using V = array<double,3>;
using Bias = array<double,2>;
using Knobs = array<double,4>;
using Spectrum = array<V,81>;
using Texel = float __attribute__((ext_vector_type(4)));
constexpr double logTwo = 0.3010299956639812;
constexpr int tableSize = 38 * 38;
constexpr int lampSize = 33 * 33 * 33;

struct Reader {
    ifstream input;
    Reader(const char *path): input(path, ios::binary) {
        input.exceptions(ios::failbit | ios::badbit);
    }
    template<class T> void read(T &v) { input.read(reinterpret_cast<char*>(&v),sizeof(v)); }
    template<class T> void read(vector<T> &v, int n) {
        v.resize(n);
        input.read(reinterpret_cast<char*>(v.data()),sizeof(T)*n);
    }
    int integer() { int i; read(i); return i; }
};

struct Layer {
    vector<double> x, coeff;
    double dye[3][81];
    void load(Reader &r) {
        int n = r.integer();
        if (n < 2 || n > 2048) throw runtime_error("Invalid development curve");
        r.read(x,n);
        r.read(coeff,12*(n-1));
        r.read(dye);
    }
    V develop(V h) const {
        int n = int(x.size())-1;
        for (int c=0;c<3;c++) {
            double val = clamp(h[c],x.front(),x.back());
            int i = int(upper_bound(x.begin(),x.end()-1,val)-x.begin())-1;
            double t = val-x[i];
            const double *p = &coeff[c*4*n+i];
            h[c] = ((p[0]*t+p[n])*t+p[2*n])*t+p[3*n];
        }
        return h;
    }
    V transmit(V d, const Spectrum &weights) const {
        V result{};
        for (int i=0;i<81;i++) {
            double t = exp(-log(10.)*(d[0]*dye[0][i]+d[1]*dye[1][i]+d[2]*dye[2][i]));
            for (int c=0;c<3;c++) result[c] += weights[i][c]*t;
        }
        return result;
    }
};

struct Optics {
    V scatter,tail,fraction,inhibition,energy;
    double back,local,grain,rms,correlation;
};
struct Material {
    int paper,slide,grid,neutral,hasOneLight = 0,hasSpectralHalation = 0;
    array<double,5> tirWeights{}, tirSigmas{};
    double plateSigma = 0;
    V halRatios{};
    double halWeightTir[3][81]{}, halWeightPlate[3][81]{};
    vector<vector<Texel>> halTir, halPlate;
    Bias neutralBias[3],correction[3],filters[81],oneLightFilters[81];
    V screen[3],displayY,recY,offsets;
    double strength;
    Spectrum view,lamp,oneLightLamp;
    Layer film,support;
    shared_ptr<vector<double>> transmission;
    vector<V> spectral[3];
    Optics optic;
    vector<Texel> table,display,fine,light;
    vector<vector<Texel>> filtered;
    const vector<Texel>& exposure(int index) const {
        return index ? filtered.at(index-1) : table;
    }
    vector<float> filmCurve,paperCurve;
    float finv[3],pinv[3],matrix[9];
    Bias cached{};

    streamoff draftOffset = 0;
    explicit Material(const char *path, int oneLight = 0) {
        Reader r(path);
        if (r.integer()!=0x46435005) throw runtime_error("Material schema");
        paper=r.integer(); slide=r.integer(); grid=r.integer(); neutral=r.integer();
        if (grid!=49 && grid!=81) throw runtime_error("Material grid");
        r.read(neutralBias); r.read(screen); r.read(displayY); r.read(recY);
        if (neutral) return;
        r.read(offsets); r.read(strength); r.read(correction); r.read(view);
        film.load(r);
        if (paper) {
            support.load(r);
            transmission = make_shared<vector<double>>();
            r.read(lamp); r.read(filters); r.read(*transmission,lampSize*81);
            hasOneLight = r.integer();
            if (hasOneLight) {
                r.read(oneLightLamp); r.read(oneLightFilters);
                if (oneLight) {
                    lamp = oneLightLamp;
                    copy_n(oneLightFilters, 81, filters);
                }
            }
        }
        for (auto &s:spectral) r.read(s,tableSize);
        r.read(optic);
        r.read(table,tableSize);
        r.read(filmCurve,3*16385); r.read(finv);
        r.read(paperCurve,3*16385); r.read(pinv);
        r.read(display,grid*grid*grid); r.read(matrix);
        int count=r.integer();
        if (count<1 || count>64) throw runtime_error("Lens catalog");
        filtered.resize(count);
        for (auto &t:filtered) r.read(t,tableSize);
        if (grid!=81) r.read(fine,81*81*81);
        hasSpectralHalation = r.integer();
        if (hasSpectralHalation) {
            r.read(tirWeights); r.read(tirSigmas); r.read(plateSigma); r.read(halRatios);
            r.read(halWeightTir); r.read(halWeightPlate);
            halTir.resize(count + 1);
            halPlate.resize(count + 1);
            for (int k = 0; k <= count; k++) {
                r.read(halTir[k], tableSize);
                r.read(halPlate[k], tableSize);
            }
        }
        draftOffset = r.input.tellg();
    }
    static double bias(Bias b, Knobs x) { return b[0]*x[2]+b[1]*x[3]; }
    Spectrum printer(Knobs x) const {
        Spectrum a=lamp;
        for (int i=0;i<81;i++) {
            double g=pow(10.,bias(filters[i],x));
            for (double &v:a[i]) v*=g;
        }
        return a;
    }
    // Pointwise reference response for test strips. See material.forward.
    V expose(V rgb,int spectrum) const {
        if (neutral) return rgb;
        double power=rgb[0]+rgb[1]+rgb[2], s=36/max(power,1e-30);
        double x=s*rgb[0],y=s*rgb[1];
        int i=int(x), j=int(y);
        x-=i; y-=j;
        const V *t=&spectral[spectrum][i*38+j];
        for (int k=0;k<3;k++) {
            double a=t[1][k], b=t[38][k], c=t[0][k];
            rgb[k]=power*(c+(b-c)*x+(a-c)*y-(t[39][k]+c-a-b)*min(0.,1-x-y));
        }
        return rgb;
    }
    V forward(V a,Knobs x,const Spectrum &light) const {
        V rgb{};
        if (neutral) {
            double y=0;
            for (int c=0;c<3;c++) {
                double v=a[c]*exp2(x[0]+bias(neutralBias[c],x));
                y+=v*recY[c];
                for (int i=0;i<3;i++) rgb[i]+=v*screen[c][i];
            }
            if (y>.18) for (double &v:rgb) v*=(.18+.82*(y-.18)/(.82+y-.18))/y;
        } else {
            for (double &v:a) v=log10(max(v/.18,1e-12))+logTwo*x[0];
            double mean=(a[0]+a[1]+a[2])/3;
            for (int i=0;i<3;i++)
                a[i]+=offsets[i]+strength*.7*tanh((a[i]-mean)/.7)+(paper?0:bias(correction[i],x));
            auto d=film.develop(a);
            if (paper) {
                V p=film.transmit(d,light);
                for (double &v:p) v=log10(max(v,1e-15))+logTwo*x[1];
                rgb=support.transmit(support.develop(p),view);
            } else rgb=film.transmit(d,view);
        }
        double y=clamp(rgb[0]*displayY[0]+rgb[1]*displayY[1]+rgb[2]*displayY[2],0.,1.);
        auto ends=minmax_element(rgb.begin(),rgb.end());
        double edge=max((*ends.second-y)/max(1.-y,1e-12),(y-*ends.first)/max(y,1e-12));
        double e=max(0.,edge-.85), scale=1.-e*e/max((.15+e)*edge,1e-24);
        for (double &v:rgb) v=clamp(y+(v-y)*scale,0.,1.);
        return rgb;
    }
};
} // namespace pad
