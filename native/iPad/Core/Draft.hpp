#pragma once
#include "Material.hpp"
#include <unordered_map>

// Match stock_lab.process and preview.prepare. Work on an independent
// material so metering and the parent stock's cached tables stay immutable.
namespace pad {
using Band = array<double,81>;

struct SharedDraftData {
    vector<double> mesh; // tableSize x 81
    Band white;
    vector<Band> filters;
};

struct StockDraftData {
    Band sensitivity[3], base, normWhite;
};

static const SharedDraftData &loadSharedDraft(const string &sharedPath) {
    static mutex mu;
    static unordered_map<string, shared_ptr<SharedDraftData>> cache;
    lock_guard<mutex> guard(mu);
    auto it = cache.find(sharedPath);
    if (it != cache.end()) return *it->second;
    Reader shared(sharedPath.c_str());
    if (shared.integer()!=0x46435331) throw runtime_error("Shared material schema");
    auto data = make_shared<SharedDraftData>();
    vector<Band> mesh;
    shared.read(mesh,tableSize); shared.read(data->white);
    int filterCount=shared.integer();
    shared.read(data->filters,filterCount);
    data->mesh.resize(size_t(tableSize) * 81);
    for (int i = 0; i < tableSize; i++) memcpy(data->mesh.data() + size_t(i) * 81, mesh[i].data(), 81 * sizeof(double));
    cache[sharedPath] = data;
    return *data;
}

static const StockDraftData &loadStockDraft(const char *path, streamoff offset) {
    static mutex mu;
    static unordered_map<string, shared_ptr<StockDraftData>> cache;
    string key = string(path) + "#" + to_string((long long)offset);
    lock_guard<mutex> guard(mu);
    auto it = cache.find(key);
    if (it != cache.end()) return *it->second;
    Reader reader(path);
    reader.input.seekg(offset);
    auto data = make_shared<StockDraftData>();
    reader.read(data->sensitivity); reader.read(data->base); reader.read(data->normWhite);
    cache[key] = data;
    return *data;
}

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
    const auto &stockDraft = loadStockDraft(path, m.draftOffset);
    Band sensitivity[3];
    for (int c = 0; c < 3; c++) sensitivity[c] = stockDraft.sensitivity[c];
    const Band &normWhite = stockDraft.normWhite;
    string pstr(path);
    size_t slash=pstr.find_last_of("/\\");
    string sharedPath=(slash==string::npos?string("shared.fcp"):pstr.substr(0,slash+1)+"shared.fcp");
    const auto &shared = loadSharedDraft(sharedPath);
    if (shared.filters.size()!=m.filtered.size()) throw runtime_error("Shared lens catalog");
    const auto &filters = shared.filters;
    const auto &white = shared.white;
    auto &film=m.film;
    m.strength+=changes[24];
    const double lo=film.x.front(), hi=film.x.back();
    V bottom=film.develop({lo,lo,lo}),top=film.develop({hi,hi,hi});
    bool rebuild=false;
    const int nF = int(filters.size());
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
            double invNorm = 1.0 / norm;
            int ncols = (1 + nF) * (m.hasSpectralHalation ? 3 : 1);
            vector<double> W(81 * ncols);
            for (int j = 0; j < 81; j++) {
                double baseW = white[j] * s[j] * invNorm;
                double *row = W.data() + j * ncols;
                row[0] = baseW;
                for (int k = 0; k < nF; k++) row[1 + k] = baseW * filters[k][j];
                if (m.hasSpectralHalation) {
                    double tW = baseW * m.halWeightTir[c][j];
                    double pW = baseW * m.halWeightPlate[c][j];
                    int offT = 1 + nF, offP = 2 * (1 + nF);
                    row[offT] = tW;
                    row[offP] = pW;
                    for (int k = 0; k < nF; k++) {
                        row[offT + 1 + k] = tW * filters[k][j];
                        row[offP + 1 + k] = pW * filters[k][j];
                    }
                }
            }
            vector<double> out(size_t(tableSize) * ncols);
            cblas_dgemm(CblasRowMajor, CblasNoTrans, CblasNoTrans,
                        tableSize, ncols, 81, 1.0,
                        shared.mesh.data(), 81, W.data(), ncols, 0.0, out.data(), ncols);
            for (int i = 0; i < tableSize; i++) {
                const double *row = out.data() + size_t(i) * ncols;
                m.table[i][c] = float(row[0]);
                for (int k = 0; k < nF; k++) m.filtered[k][i][c] = float(row[1 + k]);
                if (m.hasSpectralHalation) {
                    int offT = 1 + nF, offP = 2 * (1 + nF);
                    m.halTir[0][i][c] = float(row[offT]);
                    m.halPlate[0][i][c] = float(row[offP]);
                    for (int k = 0; k < nF; k++) {
                        m.halTir[k + 1][i][c] = float(row[offT + 1 + k]);
                        m.halPlate[k + 1][i][c] = float(row[offP + 1 + k]);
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
        m.fmax[c]=ceiling[c];
        m.finv[c]=inv;
    }
    if (!rebuild) return;
    if (m.paper) {
        m.buildTransmission();
        m.light.clear();
    } else {
        copy_n(m.fmax, 3, m.pmax);
        copy_n(m.finv, 3, m.pinv);
        m.buildDisplay(m.grid, m.display);
        m.fine.clear();
    }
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
