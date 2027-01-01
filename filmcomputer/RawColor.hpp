#pragma once
// Shared pure-C++17 clean-room RAW color & DNG/TIFF tag engine.
// Compiled into Mac, iPad, and Android via native/iPad/Core/Input.cpp.
// Mirrors filmcomputer/raw_color.py and filmcomputer/lens_shading.py:
//   1. TIFF IFD0 / SubIFD0 / EXIF tag parser (BlackLevel 50714, ColorMatrix1/2,
//      CalibrationIlluminant1/2, AsShotNeutral, FNumber, OpcodeList3 FixVignetteRadial).
//   2. Automatic SubIFD BlackLevel recovery when LibRaw misreads black_level == 0
//      on a RAW file whose TIFF SubIFD BlackLevel > 64 (e.g. Phocus-denoised .3FR).
//   3. Clean-room CIE 1960 Planckian Robertson isotherm inversion + DNG 1.6 mired
//      interpolation + Bradford chromatic adaptation (CamWB -> linear Rec.2020 D65).
//   4. Aperture-aware even-polynomial radial lens shading V(r).

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

namespace fc::rawcolor {

struct RadialVignette {
    bool valid = false;
    double k2 = 0.0;
    double k4 = 0.0;
    double k6 = 0.0;
    double cx = 0.5;
    double cy = 0.5;
    double refFNumber = 0.0;

    float effectiveStrength(float strength, double fnumber) const {
        if (!valid || strength <= 0.0f) return 0.0f;
        double eff = double(strength);
        if (fnumber > 0.0 && refFNumber > 0.0 && fnumber > refFNumber) {
            double stopsDown = 2.0 * std::log2(fnumber / refFNumber);
            eff *= (0.28 + 0.72 * std::exp(-0.55 * stopsDown));
        }
        return float(eff);
    }

    float gainAt(int x, int y, int w, int h, float effStrength) const {
        if (effStrength <= 0.0f) return 1.0f;
        double dx = double(x) / double(std::max(w - 1, 1)) - cx;
        double dy = double(y) / double(std::max(h - 1, 1)) - cy;
        double maxR = std::hypot(std::max(cx, 1.0 - cx), std::max(cy, 1.0 - cy));
        double r = std::hypot(dx, dy) / std::max(maxR, 1e-6);
        double rc = std::min(r, 1.2);
        double r2 = rc * rc;
        double boost = k2 * r2 + k4 * (r2 * r2) + k6 * (r2 * r2 * r2);
        return float(std::max(1.0 + double(effStrength) * boost, 0.5));
    }
};

struct DngTags {
    bool hasBlackLevel = false;
    double blackLevelMedian = 0.0;
    bool hasCM1 = false;
    bool hasCM2 = false;
    double cm1[9]{};
    double cm2[9]{};
    bool hasCC1 = false;
    bool hasCC2 = false;
    double cc1[9]{1,0,0, 0,1,0, 0,0,1};
    double cc2[9]{1,0,0, 0,1,0, 0,0,1};
    bool hasAnalogBalance = false;
    double analogBalance[3]{1.0, 1.0, 1.0};
    int ci1 = 21;
    int ci2 = 0;
    bool hasCI2 = false;
    bool hasAsShotNeutral = false;
    double asShotNeutral[3]{};
    double fnumber = 0.0;
    RadialVignette vignette{};
};

struct DngColorSolution {
    bool valid = false;
    bool dualIlluminant = false;
    double cct = 5500.0;
    double duv = 0.0;
    double calLoK = 0.0;
    double calHiK = 0.0;
    double fnumber = 0.0;
    float camWbToRec2020[9]{1,0,0, 0,1,0, 0,0,1};
    RadialVignette vignette{};

    bool bradfordRecommended() const {
        if (!valid) return false;
        if (cct < 1500.0 || cct > 25000.0 || std::abs(duv) > 0.05) return false;
        if (!dualIlluminant || calHiK <= 0.0) return true;
        return cct <= calHiK + 600.0;
    }
};

namespace detail {

// Clean-room CIE 1960 Planckian locus (Planck law + CIE 1931 2-deg CMF), 46 rows:
// {mired, u, v, nx, ny}
static constexpr int kPlanckRows = 46;
static constexpr double kPlanckTable[kPlanckRows][5] = {
    {  15.0, 0.180963429163, 0.267206630303, -0.966882734395, +0.255221037393},
    {  20.0, 0.181309337375, 0.268507988375, -0.965540076695, +0.260254414554},
    {  25.0, 0.181676948014, 0.269852353122, -0.963583258869, +0.267408495056},
    {  30.0, 0.182067203217, 0.271237460900, -0.961412036364, +0.275112515773},
    {  35.0, 0.182481013059, 0.272660823646, -0.959014153722, +0.283358170802},
    {  40.0, 0.182919246165, 0.274119757255, -0.956377089462, +0.292135007750},
    {  45.0, 0.183382720798, 0.275611412154, -0.953488165779, +0.301430452541},
    {  50.0, 0.183872196686, 0.277132805273, -0.950334667140, +0.311229851446},
    {  55.0, 0.184388367738, 0.278680852623, -0.946903966124, +0.321516529806},
    {  60.0, 0.184931855846, 0.280252401719, -0.943183654723, +0.332271866794},
    {  65.0, 0.185503205843, 0.281844263162, -0.939161679170, +0.343475385404},
    {  70.0, 0.186102881726, 0.283453240754, -0.934826476268, +0.355104856724},
    {  75.0, 0.186731264131, 0.285076159643, -0.930167109164, +0.367136417466},
    {  80.0, 0.187388649078, 0.286709892088, -0.925173400518, +0.379544699574},
    {  85.0, 0.188075247902, 0.288351380537, -0.919836061038, +0.392302970693},
    {  90.0, 0.188791188319, 0.289997657843, -0.914146811479, +0.405383284144},
    {  95.0, 0.189536516486, 0.291645864505, -0.908098496282, +0.418756637022},
    { 100.0, 0.190311199961, 0.293293262959, -0.900012532563, +0.435864016902},
    { 120.0, 0.193700310283, 0.299824853165, -0.872291100049, +0.488986949494},
    { 140.0, 0.197539014470, 0.306161721156, -0.836982764147, +0.547229250425},
    { 160.0, 0.201797564128, 0.312199098672, -0.796064791481, +0.605211407497},
    { 180.0, 0.206438590928, 0.317867273985, -0.750245793103, +0.661159020154},
    { 200.0, 0.211421366985, 0.323125417339, -0.700537940908, +0.713615157735},
    { 220.0, 0.216704812281, 0.327954819911, -0.648147419012, +0.761514887070},
    { 240.0, 0.222249355474, 0.332352847810, -0.594349835867, +0.804206610645},
    { 260.0, 0.228017934425, 0.336328071758, -0.540373380864, +0.841425343839},
    { 280.0, 0.233976430868, 0.339896572460, -0.487307253815, +0.873230576869},
    { 300.0, 0.240093769805, 0.343079232897, -0.436044334793, +0.899925184721},
    { 320.0, 0.246341838794, 0.345899790293, -0.387258238932, +0.921971288262},
    { 340.0, 0.252695320812, 0.348383447070, -0.341408442029, +0.939915036432},
    { 360.0, 0.259131492441, 0.350555885005, -0.298764189930, +0.954326966409},
    { 380.0, 0.265630013606, 0.352442569246, -0.259437998921, +0.965759765530},
    { 400.0, 0.272172721099, 0.354068262193, -0.223421484391, +0.974721929738},
    { 420.0, 0.278743431001, 0.355456691218, -0.190618771617, +0.981664140074},
    { 440.0, 0.285327752000, 0.356630330576, -0.160875012664, +0.986974787064},
    { 460.0, 0.291912910267, 0.357610268907, -0.133999195996, +0.990981440529},
    { 480.0, 0.298487586151, 0.358416141129, -0.109781460133, +0.993955749021},
    { 500.0, 0.305041762808, 0.359066108649, -0.088005639229, +0.996119976441},
    { 520.0, 0.311566586807, 0.359576875407, -0.068457944261, +0.997654003083},
    { 540.0, 0.318054240635, 0.359963730001, -0.050932663230, +0.998702089622},
    { 560.0, 0.324497826922, 0.360240606159, -0.035235649767, +0.999379031692},
    { 580.0, 0.330891264045, 0.360420155487, -0.021186225001, +0.999775546745},
    { 600.0, 0.337229192614, 0.360513827715, -0.008617976580, +0.999962864550},
    { 620.0, 0.343506892254, 0.360531954765, +0.002621183395, +0.999996564693},
    { 640.0, 0.349720207965, 0.360483835817, +0.012669438532, +0.999919739443},
    { 650.0, 0.352801561888, 0.360437578409, +0.016165966442, +0.999869322226},
};

static inline double dngIlluminantK(int lightSource) {
    switch (lightSource) {
        case 1: return 5500.0;
        case 2: return 4200.0;
        case 3: return 2856.0;
        case 4: return 5500.0;
        case 9: return 5500.0;
        case 10: return 6500.0;
        case 11: return 7500.0;
        case 17: return 2856.0;
        case 18: return 4874.0;
        case 19: return 6774.0;
        case 20: return 5503.0;
        case 21: return 6504.0;
        case 22: return 7504.0;
        case 23: return 5003.0;
        case 24: return 3200.0;
        default: return 5500.0;
    }
}

static inline bool inv3x3(const double m[9], double inv[9]) {
    double a = m[0], b = m[1], c = m[2];
    double d = m[3], e = m[4], f = m[5];
    double g = m[6], h = m[7], i = m[8];
    double A =  (e*i - f*h), B = -(d*i - f*g), C =  (d*h - e*g);
    double D = -(b*i - c*h), E =  (a*i - c*g), F = -(a*h - b*g);
    double G =  (b*f - c*e), H = -(a*f - c*d), I =  (a*e - b*d);
    double det = a*A + b*B + c*C;
    if (!std::isfinite(det) || std::abs(det) < 1e-12) return false;
    double id = 1.0 / det;
    inv[0] = A*id; inv[1] = D*id; inv[2] = G*id;
    inv[3] = B*id; inv[4] = E*id; inv[5] = H*id;
    inv[6] = C*id; inv[7] = F*id; inv[8] = I*id;
    return true;
}

static inline void mul3x3(const double a[9], const double b[9], double out[9]) {
    double r[9]{};
    for (int i = 0; i < 3; ++i)
        for (int j = 0; j < 3; ++j)
            r[3*i + j] = a[3*i]*b[j] + a[3*i+1]*b[3+j] + a[3*i+2]*b[6+j];
    std::memcpy(out, r, sizeof(r));
}

static inline void mul3x3v(const double m[9], const double v[3], double out[3]) {
    double r[3] = {
        m[0]*v[0] + m[1]*v[1] + m[2]*v[2],
        m[3]*v[0] + m[4]*v[1] + m[5]*v[2],
        m[6]*v[0] + m[7]*v[1] + m[8]*v[2],
    };
    out[0] = r[0]; out[1] = r[1]; out[2] = r[2];
}

static inline void uvToCctTint(double u, double v, double &cct, double &duv) {
    double d[kPlanckRows];
    for (int i = 0; i < kPlanckRows; ++i) {
        double tu = kPlanckTable[i][4];
        double tv = -kPlanckTable[i][3];
        d[i] = (u - kPlanckTable[i][1]) * tu + (v - kPlanckTable[i][2]) * tv;
    }
    int k = 0;
    double tk = 0.0;
    if (d[0] <= 0.0) {
        k = 0; tk = 0.0;
    } else if (d[kPlanckRows - 1] >= 0.0) {
        k = kPlanckRows - 2; tk = 1.0;
    } else {
        bool found = false;
        for (int i = 0; i < kPlanckRows - 1; ++i) {
            if (d[i] > 0.0 && d[i + 1] <= 0.0) {
                k = i;
                double denom = d[i] - d[i + 1];
                tk = std::abs(denom) > 1e-18 ? d[i] / denom : 0.0;
                found = true;
                break;
            }
        }
        if (!found) {
            int best = 0;
            for (int i = 1; i < kPlanckRows - 1; ++i)
                if (std::abs(d[i]) < std::abs(d[best])) best = i;
            k = best; tk = 0.0;
        }
    }
    const double *a = kPlanckTable[k];
    const double *b = kPlanckTable[k + 1];
    for (int it = 0; it < 4; ++it) {
        double pu = (1.0 - tk) * a[1] + tk * b[1];
        double pv = (1.0 - tk) * a[2] + tk * b[2];
        double nu = (1.0 - tk) * a[3] + tk * b[3];
        double nv = (1.0 - tk) * a[4] + tk * b[4];
        double tu = nv, tv = -nu;
        double err = (u - pu) * tu + (v - pv) * tv;
        double dpu = b[1] - a[1], dpv = b[2] - a[2];
        double dtu = b[4] - a[4], dtv = -(b[3] - a[3]);
        double deriv = -(dpu * tu + dpv * tv) + (u - pu) * dtu + (v - pv) * dtv;
        if (std::abs(deriv) < 1e-18) break;
        tk = std::clamp(tk - err / deriv, 0.0, 1.0);
    }
    double mired = a[0] + tk * (b[0] - a[0]);
    double pu = (1.0 - tk) * a[1] + tk * b[1];
    double pv = (1.0 - tk) * a[2] + tk * b[2];
    double nu = (1.0 - tk) * a[3] + tk * b[3];
    double nv = (1.0 - tk) * a[4] + tk * b[4];
    double nlen = std::max(std::hypot(nu, nv), 1e-18);
    nu /= nlen; nv /= nlen;
    cct = 1e6 / mired;
    duv = (u - pu) * nu + (v - pv) * nv;
}

static inline void bradfordAdapt(const double srcXyz[3], const double dstXyz[3], double out[9]) {
    static constexpr double B[9] = {
         0.8951,  0.2664, -0.1614,
        -0.7502,  1.7135,  0.0367,
         0.0389, -0.0685,  1.0296,
    };
    double Binv[9];
    inv3x3(B, Binv);
    double sc[3], dc[3];
    mul3x3v(B, srcXyz, sc);
    mul3x3v(B, dstXyz, dc);
    double scaleB[9];
    for (int i = 0; i < 3; ++i) {
        double s = dc[i] / std::max(sc[i], 1e-12);
        for (int j = 0; j < 3; ++j) scaleB[3*i + j] = s * B[3*i + j];
    }
    mul3x3(Binv, scaleB, out);
}

// Lightweight TIFF IFD0/SubIFD0/EXIF reader (supports little & big endian classic TIFF/DNG/3FR).
class TiffReader {
    std::ifstream f;
    bool le = true;
    uint64_t fileSize = 0;

    uint16_t u16(const uint8_t *p) const {
        return le ? uint16_t(p[0] | (uint16_t(p[1]) << 8))
                  : uint16_t((uint16_t(p[0]) << 8) | p[1]);
    }
    uint32_t u32(const uint8_t *p) const {
        return le ? (uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24))
                  : ((uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | uint32_t(p[3]));
    }
    static uint32_t be32(const uint8_t *p) {
        return (uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | uint32_t(p[3]);
    }
    static double beF64(const uint8_t *p) {
        uint64_t v = (uint64_t(be32(p)) << 32) | uint64_t(be32(p + 4));
        double d = 0.0;
        std::memcpy(&d, &v, sizeof(d));
        return d;
    }
    bool readAt(uint64_t off, uint8_t *buf, size_t len) {
        if (off + len > fileSize) return false;
        f.seekg(std::streamoff(off), std::ios::beg);
        return bool(f.read(reinterpret_cast<char *>(buf), std::streamsize(len)));
    }
    static size_t typeSize(uint16_t t) {
        switch (t) {
            case 1: case 2: case 6: case 7: return 1;
            case 3: case 8: return 2;
            case 4: case 9: case 11: case 13: return 4;
            case 5: case 10: case 12: return 8;
            default: return 0;
        }
    }

    bool readTagBytes(uint16_t type, uint32_t count, const uint8_t valOff[4], std::vector<uint8_t> &out) {
        size_t sz = typeSize(type);
        if (!sz || count == 0 || count > 65536) return false;
        size_t total = sz * size_t(count);
        out.resize(total);
        if (total <= 4) {
            std::memcpy(out.data(), valOff, total);
            return true;
        }
        return readAt(u32(valOff), out.data(), total);
    }

    bool readDoubles(uint16_t type, uint32_t count, const uint8_t valOff[4], std::vector<double> &vals) {
        std::vector<uint8_t> b;
        if (!readTagBytes(type, count, valOff, b)) return false;
        vals.clear();
        vals.reserve(count);
        for (uint32_t i = 0; i < count; ++i) {
            if (type == 3) vals.push_back(double(u16(&b[2 * i])));
            else if (type == 4 || type == 13) vals.push_back(double(u32(&b[4 * i])));
            else if (type == 8) vals.push_back(double(int16_t(u16(&b[2 * i]))));
            else if (type == 9) vals.push_back(double(int32_t(u32(&b[4 * i]))));
            else if (type == 5) {
                uint32_t num = u32(&b[8 * i]), den = u32(&b[8 * i + 4]);
                vals.push_back(den ? double(num) / double(den) : 0.0);
            } else if (type == 10) {
                int32_t num = int32_t(u32(&b[8 * i])), den = int32_t(u32(&b[8 * i + 4]));
                vals.push_back(den ? double(num) / double(den) : 0.0);
            } else return false;
        }
        return true;
    }

    void parseIfd(uint64_t off, DngTags &tags, int depth) {
        if (depth > 2 || off == 0 || off + 2 > fileSize) return;
        uint8_t cntBuf[2];
        if (!readAt(off, cntBuf, 2)) return;
        uint16_t n = u16(cntBuf);
        if (n == 0 || n > 512) return;
        std::vector<uint8_t> entries(size_t(n) * 12);
        if (!readAt(off + 2, entries.data(), entries.size())) return;

        std::vector<uint64_t> subIfds;
        uint64_t exifOff = 0;
        for (uint16_t i = 0; i < n; ++i) {
            const uint8_t *e = &entries[size_t(i) * 12];
            uint16_t tag = u16(e);
            uint16_t type = u16(e + 2);
            uint32_t count = u32(e + 4);
            const uint8_t *valOff = e + 8;

            if (tag == 330 && depth == 0) {
                std::vector<double> offs;
                if (readDoubles(type, std::min(count, 4u), valOff, offs)) {
                    for (double v : offs) if (v > 0) subIfds.push_back(uint64_t(v));
                }
            } else if (tag == 34665 && depth == 0) {
                std::vector<double> offs;
                if (readDoubles(type, 1, valOff, offs) && !offs.empty() && offs[0] > 0)
                    exifOff = uint64_t(offs[0]);
            } else if (tag == 33437 && tags.fnumber <= 0.0) {
                std::vector<double> v;
                if (readDoubles(type, 1, valOff, v) && !v.empty() && std::isfinite(v[0]) && v[0] > 0.0)
                    tags.fnumber = v[0];
            } else if (tag == 50714 && !tags.hasBlackLevel) {
                std::vector<double> v;
                if (readDoubles(type, std::min(count, 16u), valOff, v) && !v.empty()) {
                    std::sort(v.begin(), v.end());
                    tags.blackLevelMedian = v[v.size() / 2];
                    tags.hasBlackLevel = true;
                }
            } else if (tag == 50721 && count == 9 && !tags.hasCM1) {
                std::vector<double> v;
                if (readDoubles(type, 9, valOff, v) && v.size() == 9) {
                    for (int k = 0; k < 9; ++k) tags.cm1[k] = v[k];
                    tags.hasCM1 = true;
                }
            } else if (tag == 50722 && count == 9 && !tags.hasCM2) {
                std::vector<double> v;
                if (readDoubles(type, 9, valOff, v) && v.size() == 9) {
                    for (int k = 0; k < 9; ++k) tags.cm2[k] = v[k];
                    tags.hasCM2 = true;
                }
            } else if (tag == 50723 && count == 9 && !tags.hasCC1) {
                std::vector<double> v;
                if (readDoubles(type, 9, valOff, v) && v.size() == 9) {
                    for (int k = 0; k < 9; ++k) tags.cc1[k] = v[k];
                    tags.hasCC1 = true;
                }
            } else if (tag == 50724 && count == 9 && !tags.hasCC2) {
                std::vector<double> v;
                if (readDoubles(type, 9, valOff, v) && v.size() == 9) {
                    for (int k = 0; k < 9; ++k) tags.cc2[k] = v[k];
                    tags.hasCC2 = true;
                }
            } else if (tag == 50727 && count == 3 && !tags.hasAnalogBalance) {
                std::vector<double> v;
                if (readDoubles(type, 3, valOff, v) && v.size() == 3 &&
                    v[0] > 1e-4 && v[1] > 1e-4 && v[2] > 1e-4) {
                    for (int k = 0; k < 3; ++k) tags.analogBalance[k] = v[k];
                    tags.hasAnalogBalance = true;
                }
            } else if (tag == 50778) {
                std::vector<double> v;
                if (readDoubles(type, 1, valOff, v) && !v.empty()) tags.ci1 = int(v[0]);
            } else if (tag == 50779) {
                std::vector<double> v;
                if (readDoubles(type, 1, valOff, v) && !v.empty()) {
                    tags.ci2 = int(v[0]);
                    tags.hasCI2 = true;
                }
            } else if (tag == 50728 && count == 3 && !tags.hasAsShotNeutral) {
                std::vector<double> v;
                if (readDoubles(type, 3, valOff, v) && v.size() == 3) {
                    for (int k = 0; k < 3; ++k) tags.asShotNeutral[k] = v[k];
                    tags.hasAsShotNeutral = true;
                }
            } else if (tag == 51022 && count >= 20 && !tags.vignette.valid) {
                std::vector<uint8_t> b;
                if (readTagBytes(type, count, valOff, b) && b.size() >= 4) {
                    uint32_t opCount = be32(b.data());
                    size_t pos = 4;
                    for (uint32_t oi = 0; oi < opCount && pos + 16 <= b.size(); ++oi) {
                        uint32_t opId = be32(&b[pos]);
                        uint32_t paramLen = be32(&b[pos + 12]);
                        pos += 16;
                        if (pos + paramLen > b.size()) break;
                        if (opId == 3 && paramLen >= 56) {
                            tags.vignette.k2 = beF64(&b[pos]);
                            tags.vignette.k4 = beF64(&b[pos + 8]);
                            tags.vignette.k6 = beF64(&b[pos + 16]);
                            tags.vignette.cx = beF64(&b[pos + 40]);
                            tags.vignette.cy = beF64(&b[pos + 48]);
                            tags.vignette.valid = true;
                            break;
                        }
                        pos += paramLen;
                    }
                }
            }
        }
        if (exifOff) parseIfd(exifOff, tags, depth + 1);
        for (uint64_t sub : subIfds) parseIfd(sub, tags, depth + 1);
    }

public:
    bool parse(const char *path, DngTags &tags) {
        if (!path || !*path) return false;
        f.open(path, std::ios::binary | std::ios::ate);
        if (!f) return false;
        auto sz = f.tellg();
        if (sz < 16) return false;
        fileSize = uint64_t(sz);
        uint8_t hdr[8];
        if (!readAt(0, hdr, 8)) return false;
        if (hdr[0] == 'I' && hdr[1] == 'I') le = true;
        else if (hdr[0] == 'M' && hdr[1] == 'M') le = false;
        else return false;
        if (u16(hdr + 2) != 42) return false;
        uint32_t ifd0 = u32(hdr + 4);
        parseIfd(ifd0, tags, 0);
        return true;
    }
};

} // namespace detail

static inline bool parseDngTags(const char *path, DngTags &tags) {
    detail::TiffReader reader;
    return reader.parse(path, tags);
}

// Recover TIFF SubIFD BlackLevel tag (50714) when LibRaw misses a pedestal and reports 0.
static inline int subifdZeroBlackFix(const DngTags &tags, unsigned librawBlack, const unsigned cblack[6]) {
    if (!tags.hasBlackLevel || tags.blackLevelMedian <= 64.0) return -1;
    if (librawBlack > 0) return -1;
    for (int i = 0; i < 6; ++i) {
        if (cblack[i] > 0) return -1;
    }
    return int(std::lrint(tags.blackLevelMedian));
}

// Solve DNG 1.6 Section 6 dual-illuminant / Bradford CamWB -> linear Rec.2020 (D65) matrix.
static inline DngColorSolution solveDngColor(const DngTags &tags, const float camMul[3]) {
    DngColorSolution sol{};
    sol.fnumber = tags.fnumber;
    sol.vignette = tags.vignette;
    if (!tags.hasCM1) return sol;

    double asn[3];
    if (tags.hasAsShotNeutral && tags.asShotNeutral[0] > 1e-6 && tags.asShotNeutral[1] > 1e-6 && tags.asShotNeutral[2] > 1e-6) {
        for (int i = 0; i < 3; ++i) asn[i] = tags.asShotNeutral[i];
    } else if (camMul && camMul[0] > 1e-6f && camMul[1] > 1e-6f && camMul[2] > 1e-6f) {
        for (int i = 0; i < 3; ++i) asn[i] = double(camMul[1]) / double(camMul[i]);
    } else {
        return sol;
    }

    auto isPlaceholderCM = [](const double m[9]) -> bool {
        double maxOff = 0.0;
        for (int r = 0; r < 3; ++r) {
            for (int c = 0; c < 3; ++c) {
                if (!std::isfinite(m[3*r + c])) return true;
                if (r != c) maxOff = std::max(maxOff, std::abs(m[3*r + c]));
            }
        }
        return maxOff < 0.015;
    };
    if (isPlaceholderCM(tags.cm1)) return sol;

    // Combine DNG 1.6 XYZ_to_Camera = diag(AnalogBalance) * CameraCalibration_i * ColorMatrix_i.
    auto combineDngMat = [&](const double rawCm[9], bool hasCC, const double cc[9], double out[9]) {
        double tmp[9];
        double ccInvCheck[9];
        if (hasCC && detail::inv3x3(cc, ccInvCheck)) {
            detail::mul3x3(cc, rawCm, tmp);
        } else {
            std::memcpy(tmp, rawCm, sizeof(tmp));
        }
        for (int r = 0; r < 3; ++r) {
            double ab = tags.hasAnalogBalance ? tags.analogBalance[r] : 1.0;
            for (int c = 0; c < 3; ++c) out[3*r + c] = ab * tmp[3*r + c];
        }
    };

    double cm1[9], cm2[9], cm[9], cmInv[9];
    combineDngMat(tags.cm1, tags.hasCC1, tags.cc1, cm1);
    bool dual = tags.hasCM2 && tags.hasCI2 && !isPlaceholderCM(tags.cm2);
    sol.dualIlluminant = dual;

    double cct = 5000.0, duv = 0.0;
    double xyzW[3] = {0.95047, 1.0, 1.08883};

    if (dual) {
        combineDngMat(tags.cm2, tags.hasCC2, tags.cc2, cm2);
        double k1 = detail::dngIlluminantK(tags.ci1);
        double k2 = detail::dngIlluminantK(tags.ci2);
        sol.calLoK = std::min(k1, k2);
        sol.calHiK = std::max(k1, k2);
        double m1 = 1e6 / k1, m2 = 1e6 / k2;
        if (m1 > m2) {
            std::swap(m1, m2);
            double tmp[9];
            std::memcpy(tmp, cm1, sizeof(tmp));
            std::memcpy(cm1, cm2, sizeof(cm1));
            std::memcpy(cm2, tmp, sizeof(cm2));
        }
        for (int it = 0; it < 12; ++it) {
            double m = 1e6 / std::max(cct, 1000.0);
            double g = std::clamp((m - m1) / std::max(m2 - m1, 1e-6), 0.0, 1.0);
            for (int k = 0; k < 9; ++k) cm[k] = (1.0 - g) * cm1[k] + g * cm2[k];
            if (!detail::inv3x3(cm, cmInv)) return sol;
            detail::mul3x3v(cmInv, asn, xyzW);
            double den = std::max(xyzW[0] + 15.0 * xyzW[1] + 3.0 * xyzW[2], 1e-12);
            detail::uvToCctTint(4.0 * xyzW[0] / den, 6.0 * xyzW[1] / den, cct, duv);
        }
    } else {
        std::memcpy(cm, cm1, sizeof(cm));
        if (!detail::inv3x3(cm, cmInv)) return sol;
        detail::mul3x3v(cmInv, asn, xyzW);
        double den = std::max(xyzW[0] + 15.0 * xyzW[1] + 3.0 * xyzW[2], 1e-12);
        detail::uvToCctTint(4.0 * xyzW[0] / den, 6.0 * xyzW[1] / den, cct, duv);
    }

    if (xyzW[1] <= 1e-9 || !std::isfinite(xyzW[1])) return sol;
    double xyzWNorm[3] = {xyzW[0] / xyzW[1], 1.0, xyzW[2] / xyzW[1]};
    static constexpr double kXyzD65[3] = {0.95047, 1.0, 1.08883};
    static constexpr double kXyzToRec2020[9] = {
         1.7166511880, -0.3556707838, -0.2533662814,
        -0.6666843518,  1.6164812366,  0.0157685458,
         0.0176398574, -0.0427706133,  0.9421031212,
    };

    double mWbToScene[9];
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c)
            mWbToScene[3*r + c] = cmInv[3*r + c] * asn[c] / xyzW[1];

    double mBrad[9], mXyz65[9], mRec[9];
    detail::bradfordAdapt(xyzWNorm, kXyzD65, mBrad);
    detail::mul3x3(mBrad, mWbToScene, mXyz65);
    detail::mul3x3(kXyzToRec2020, mXyz65, mRec);

    for (int k = 0; k < 9; ++k) {
        if (!std::isfinite(mRec[k])) return sol;
        sol.camWbToRec2020[k] = float(mRec[k]);
    }
    // Sanity check: white-balanced neutral [1, 1, 1] must stay near [1, 1, 1] in Rec.2020.
    for (int r = 0; r < 3; ++r) {
        double rs = mRec[3*r] + mRec[3*r + 1] + mRec[3*r + 2];
        if (!std::isfinite(rs) || std::abs(rs - 1.0) > 0.05) return sol;
    }
    if (!std::isfinite(cct) || !std::isfinite(duv)) return sol;
    sol.cct = cct;
    sol.duv = duv;
    sol.valid = true;
    return sol;
}

} // namespace fc::rawcolor
