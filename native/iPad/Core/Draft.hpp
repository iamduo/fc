#pragma once
#include "Material.hpp"

// Match stock_lab.process and preview.prepare. Work on an independent
// material so metering and the parent stock's cached tables stay immutable.
namespace pad {
using Band = array<double,81>;

static void reshape(Band &band,double shift,double width) {
    if (!shift && !width) return;
    auto src=band;
    double peak=max_element(src.begin(),src.end())-src.begin();
    for (int i=0;i<81;i++) {
        double x=clamp(peak+(i-peak-shift/5)/(1+width/100),0.,80.);
        int j=min(79,int(x));
        band[i]=src[j]+(x-j)*(src[j+1]-src[j]);
    }
}

static void customize(Material &m,const char *path,const double *changes,double *profile) {
    if (m.neutral) throw runtime_error("Choose a film");
    Reader reader(path);
    reader.input.seekg(m.draftOffset);
    Band sensitivity[3],base,white,normWhite;
    vector<Band> filters;
    Spectrum observer{};
    for (int j=0;j<81;j++)
        for (int c=0;c<3;c++)
            observer[j][c]=m.view[j][0]*m.srgbToXyz[c][0]+m.view[j][1]*m.srgbToXyz[c][1]+m.view[j][2]*m.srgbToXyz[c][2];
    reader.read(sensitivity); reader.read(base); reader.read(normWhite);
    string pstr(path);
    size_t slash=pstr.find_last_of("/\\");
    string sharedPath=(slash==string::npos?string("shared.fcp"):pstr.substr(0,slash+1)+"shared.fcp");
    Reader shared(sharedPath.c_str());
    int sharedMagic=shared.integer();
    if (sharedMagic!=0x46435331 && sharedMagic!=0x46435332) throw runtime_error("Shared material schema");
    vector<Band> mesh;
    shared.read(mesh,tableSize); shared.read(white);
    int filterCount=shared.integer();
    if (size_t(filterCount)!=m.filtered.size()) throw runtime_error("Shared lens catalog");
    shared.read(filters,filterCount);
    auto &film=m.film;
    m.strength+=changes[24];
    if (m.useAsymDir && m.baseStrength > 1e-6) {
        double dirScale = max(0.0, m.strength / m.baseStrength);
        for (int i=0;i<3;i++) for (int j=0;j<3;j++) m.dirK[i][j] *= dirScale;
    }
    const double lo=film.x.front(), hi=film.x.back();
    V bottom=film.develop({lo,lo,lo}),top=film.develop({hi,hi,hi});
    bool rebuild=false;
    for (int c=0;c<3;c++) {
        const double *p=changes+c*8;
        Band &s=sensitivity[c];
        reshape(s,p[0],p[1]);
        double peak=*max_element(s.begin(),s.end());
        Band dye;
        copy_n(film.dye[c],81,dye.begin());
        reshape(dye,p[5],p[6]);
        double norm=0;
        for (int j=0;j<81;j++) {
            norm+=normWhite[j]*s[j];
            profile[81*c+j]=s[j]/peak;
            profile[243+81*c+j]=film.dye[c][j]=dye[j]*(1+p[7]*.01);
        }
        if (p[0] || p[1]) {
            if (!(norm>0)) throw runtime_error("Invalid response");
            vector<double> b(filters.size());
            vector<double> bt(filters.size()), bp(filters.size());
            for (int i=0;i<tableSize;i++) {
                double a=0, at=0, ap=0;
                fill(b.begin(),b.end(),0.);
                if (m.hasSpectralHalation) {
                    fill(bt.begin(),bt.end(),0.);
                    fill(bp.begin(),bp.end(),0.);
                }
                for (int j=0;j<81;j++) {
                    double t=mesh[i][j]*white[j]*s[j];
                    a+=t;
                    for (size_t k=0;k<b.size();k++) b[k]+=t*filters[k][j];
                    if (m.hasSpectralHalation) {
                        double tt=t*m.halWeightTir[c][j], tp=t*m.halWeightPlate[c][j];
                        at+=tt; ap+=tp;
                        for (size_t k=0;k<b.size();k++) {
                            bt[k]+=tt*filters[k][j];
                            bp[k]+=tp*filters[k][j];
                        }
                    }
                }
                m.table[i][c]=a/norm;
                for (size_t k=0;k<b.size();k++) m.filtered[k][i][c]=b[k]/norm;
                if (m.hasSpectralHalation) {
                    m.halTir[0][i][c]=at/norm;
                    m.halPlate[0][i][c]=ap/norm;
                    for (size_t k=0;k<b.size();k++) {
                        m.halTir[k+1][i][c]=bt[k]/norm;
                        m.halPlate[k+1][i][c]=bp[k]/norm;
                    }
                }
            }
        }
        rebuild |= p[5] || p[6] || p[7];
    }
    auto develop=[&](V x) {
        for (int c=0;c<3;c++) {
            const double *p=changes+c*8;
            x[c]=clamp(x[c],lo,hi);
            x[c]=m.offsets[c]+(x[c]-m.offsets[c]+logTwo*p[2])*(1+p[3]*.01);
        }
        V d=film.develop(x);
        for (int c=0;c<3;c++) d[c]*=1+changes[8*c+4]*.01*d[c]/max(bottom[c],top[c]);
        return d;
    };
    for (int i=0;i<97;i++) {
        auto h=m.offsets;
        for (double &v:h) v+=logTwo*(i-48)/8.;
        V d=develop(h);
        for (int c=0;c<3;c++) profile[486+c*97+i]=d[c];
    }
    V ceiling{};
    for (int i=0;i<=16384;i++) {
        double x=-3+7.*i/16384;
        V d=develop({x,x,x});
        for (int c=0;c<3;c++) {
            m.filmCurve[c*16385+i]=d[c];
            ceiling[c]=max(ceiling[c],d[c]);
        }
    }
    for (int c=0;c<3;c++) {
        if (!(ceiling[c]>0)) throw runtime_error("Invalid density");
        float inv=1/ceiling[c];
        rebuild |= m.finv[c]!=inv;
        m.finv[c]=inv;
    }
    if (m.useTwoPopGrain) {
        V dLo = develop({m.offsets[0] - 3.0 * logTwo, m.offsets[1] - 3.0 * logTwo, m.offsets[2] - 3.0 * logTwo});
        V dMid = develop(m.offsets);
        V dHi = develop({m.offsets[0] + 2.5 * logTwo, m.offsets[1] + 2.5 * logTwo, m.offsets[2] + 2.5 * logTwo});
        for (int c = 0; c < 3; c++) {
            double invM = 1.0 / max(ceiling[c], 1e-12);
            m.tpPLo[c] = clamp(dLo[c] * invM, 0.0, 1.0);
            double pMid = clamp(dMid[c] * invM, 0.0, 1.0);
            m.tpPHi[c] = clamp(dHi[c] * invM, 0.0, 1.0);
            double u = clamp((pMid - m.tpPLo[c]) / max(m.tpPHi[c] - m.tpPLo[c], 1e-6), 0.0, 1.0);
            double fMid = u * u * (3.0 - 2.0 * u);
            if (c == 2) fMid *= fMid;
            double vMix = fMid * m.tpVFine + (1.0 - fMid) * m.tpVCoarse;
            m.tpCalGain[c] = sqrt(m.tpVBase / max(vMix, 1e-12));
        }
    }
    if (!rebuild) return;
    if (m.paper) {
        m.transmission = make_shared<vector<double>>(lampSize*81);
        m.light.clear();
    }
    auto grid=[&](int n,vector<Texel> &target) {
        vector<Band> terms(3*n);
        for (int c=0;c<3;c++) for (int i=0;i<n;i++) for (int j=0;j<81;j++)
            terms[c*n+i][j]=pow(10.,-film.dye[c][j]*ceiling[c]*i/(n-1));
        double *trans = m.paper ? m.transmission->data() : nullptr;
        pad::parallelFor(n*n*n,1024,[&](int first,int last) {
            for (int i=first;i<last;i++) {
                auto &a=terms[i/(n*n)], &b=terms[n+(i/n)%n], &d=terms[2*n+i%n];
                V xyz{};
                for (int j=0;j<81;j++) {
                    double light=a[j]*b[j]*d[j];
                    if (m.paper) trans[i*81+j]=light;
                    else for (int c=0;c<3;c++) xyz[c]+=observer[j][c]*light;
                }
                if (!m.paper) for (int c=0;c<3;c++) target[i][c]=log2(xyz[c]);
            }
        });
    };
    grid(m.paper?33:m.grid,m.display);
    if (!m.paper && !m.fine.empty()) grid(81,m.fine);
    m.optLabRev = Material::nextOptLabRev();
}
}

extern "C" void *pad_draft_paper(const char *path,const char *paper,const double *changes,double *profile) {
    try {
        auto m=std::make_unique<pad::Material>(path,0,nullptr,paper);
        pad::customize(*m,path,changes,profile);
        return m.release();
    } catch (...) { return nullptr; }
}

extern "C" void *pad_draft(const char *path,const double *changes,double *profile) {
    return pad_draft_paper(path,nullptr,changes,profile);
}

extern "C" void *pad_draft_from(void *baseStock,const char *path,const double *changes,double *profile) {
    try {
        auto m = baseStock ? std::make_unique<pad::Material>(*static_cast<const pad::Material*>(baseStock))
                           : std::make_unique<pad::Material>(path);
        pad::customize(*m,path,changes,profile);
        return m.release();
    } catch (...) { return nullptr; }
}
