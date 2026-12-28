#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace pad {

struct CropGeometry {
    int rotate = 0;       // 0, 90, 180, 270 clockwise
    bool flipH = false;   // horizontal mirror after discrete rotation
    bool flipV = false;   // vertical mirror after discrete rotation
    double angle = 0.0;   // fine clockwise straighten in degrees [-45, +45]

    bool isIdentity() const {
        return rotate == 0 && !flipH && !flipV && std::abs(angle) < 1e-6;
    }

    bool hasStraighten() const {
        return std::abs(angle) >= 1e-6;
    }

    void orientedSize(int srcW, int srcH, int &outW, int &outH) const {
        if (rotate == 90 || rotate == 270) {
            outW = srcH;
            outH = srcW;
        } else {
            outW = srcW;
            outH = srcH;
        }
    }
};

inline void cropBounds(const double *crop4, int w, int h, int &left, int &top, int &cw, int &ch) {
    if (!crop4) {
        left = 0; top = 0; cw = w; ch = h;
        return;
    }
    left = std::min(w - 1, std::max(0, int(std::floor(crop4[0] * w + 0.5))));
    top = std::min(h - 1, std::max(0, int(std::floor(crop4[1] * h + 0.5))));
    cw = std::min(w - left, std::max(1, int(std::floor(crop4[2] * w + 0.5))));
    ch = std::min(h - top, std::max(1, int(std::floor(crop4[3] * h + 0.5))));
}

inline void mapOrientedToSource(double u, double v, int srcW, int srcH, int w1, int h1,
                                const CropGeometry &g, double &sx, double &sy) {
    if (g.hasStraighten()) {
        const double cx = (w1 - 1) * 0.5;
        const double cy = (h1 - 1) * 0.5;
        const double rad = g.angle * (3.14159265358979323846 / 180.0);
        const double c = std::cos(rad);
        const double s = std::sin(rad);
        const double dx = u - cx;
        const double dy = v - cy;
        u = cx + dx * c + dy * s;
        v = cy - dx * s + dy * c;
    }
    if (g.flipH) u = (w1 - 1) - u;
    if (g.flipV) v = (h1 - 1) - v;
    switch (g.rotate) {
        case 90:
            sx = v;
            sy = (srcH - 1) - u;
            break;
        case 180:
            sx = (srcW - 1) - u;
            sy = (srcH - 1) - v;
            break;
        case 270:
            sx = (srcW - 1) - v;
            sy = u;
            break;
        default:
            sx = u;
            sy = v;
            break;
    }
}

inline void catmullWeights(double t, float w[4]) {
    const double t2 = t * t;
    const double t3 = t2 * t;
    w[0] = float(-0.5 * t + t2 - 0.5 * t3);
    w[1] = float(1.0 - 2.5 * t2 + 1.5 * t3);
    w[2] = float(0.5 * t + 2.0 * t2 - 1.5 * t3);
    w[3] = float(-0.5 * t2 + 0.5 * t3);
}

// Transform a source buffer (tile or full image with top-left at tileOriginX/Y inside srcW×srcH)
// into an output region (regionX, regionY, regionW, regionH) of the framed/cropped output.
// Works on 3-channel float RGB (linear sRGB) or 4-channel uint16 RGBA (sRGB16).
inline void frameRegionFloat3(
    const float *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
    int srcW, int srcH,
    const double *crop4, const CropGeometry &g,
    int regionX, int regionY, int regionW, int regionH,
    float *dst
) {
    int w1 = 0, h1 = 0;
    g.orientedSize(srcW, srcH, w1, h1);
    int left = 0, top = 0, cw = 0, ch = 0;
    cropBounds(crop4, w1, h1, left, top, cw, ch);

    if (!g.hasStraighten()) {
        for (int oy = 0; oy < regionH; ++oy) {
            const int v0 = top + regionY + oy;
            float *rowDst = dst + size_t(oy) * regionW * 3;
            for (int ox = 0; ox < regionW; ++ox) {
                int u = left + regionX + ox;
                int v = v0;
                if (g.flipH) u = w1 - 1 - u;
                if (g.flipV) v = h1 - 1 - v;
                int sx = u, sy = v;
                if (g.rotate == 90) { sx = v; sy = srcH - 1 - u; }
                else if (g.rotate == 180) { sx = srcW - 1 - u; sy = srcH - 1 - v; }
                else if (g.rotate == 270) { sx = srcW - 1 - v; sy = u; }
                int tx = std::clamp(sx - tileOriginX, 0, tileW - 1);
                int ty = std::clamp(sy - tileOriginY, 0, tileH - 1);
                const float *p = src + (size_t(ty) * tileW + tx) * 3;
                rowDst[ox * 3 + 0] = p[0];
                rowDst[ox * 3 + 1] = p[1];
                rowDst[ox * 3 + 2] = p[2];
            }
        }
        return;
    }

    const double cx = (w1 - 1) * 0.5;
    const double cy = (h1 - 1) * 0.5;
    const double rad = g.angle * (3.14159265358979323846 / 180.0);
    const double cosA = std::cos(rad);
    const double sinA = std::sin(rad);

    for (int oy = 0; oy < regionH; ++oy) {
        const double dy = double(top + regionY + oy) - cy;
        float *rowDst = dst + size_t(oy) * regionW * 3;
        for (int ox = 0; ox < regionW; ++ox) {
            const double dx = double(left + regionX + ox) - cx;
            double u = cx + dx * cosA + dy * sinA;
            double v = cy - dx * sinA + dy * cosA;
            if (g.flipH) u = (w1 - 1) - u;
            if (g.flipV) v = (h1 - 1) - v;
            double sx = u, sy = v;
            if (g.rotate == 90) { sx = v; sy = (srcH - 1) - u; }
            else if (g.rotate == 180) { sx = (srcW - 1) - u; sy = (srcH - 1) - v; }
            else if (g.rotate == 270) { sx = (srcW - 1) - v; sy = u; }

            const double lx = sx - tileOriginX;
            const double ly = sy - tileOriginY;
            const int ix = int(std::floor(lx));
            const int iy = int(std::floor(ly));
            float wx[4], wy[4];
            catmullWeights(lx - ix, wx);
            catmullWeights(ly - iy, wy);

            float r = 0.f, gVal = 0.f, b = 0.f;
            for (int ky = 0; ky < 4; ++ky) {
                const int py = std::clamp(iy + ky - 1, 0, tileH - 1);
                const float *rowSrc = src + size_t(py) * tileW * 3;
                const float wyK = wy[ky];
                float rr = 0.f, gg = 0.f, bb = 0.f;
                for (int kx = 0; kx < 4; ++kx) {
                    const int px = std::clamp(ix + kx - 1, 0, tileW - 1);
                    const float wK = wx[kx];
                    rr += rowSrc[px * 3 + 0] * wK;
                    gg += rowSrc[px * 3 + 1] * wK;
                    bb += rowSrc[px * 3 + 2] * wK;
                }
                r += rr * wyK;
                gVal += gg * wyK;
                b += bb * wyK;
            }
            rowDst[ox * 3 + 0] = std::max(0.f, r);
            rowDst[ox * 3 + 1] = std::max(0.f, gVal);
            rowDst[ox * 3 + 2] = std::max(0.f, b);
        }
    }
}

inline void frameRegionRGBA16(
    const uint16_t *src, int tileW, int tileH, int tileOriginX, int tileOriginY,
    int srcW, int srcH,
    const double *crop4, const CropGeometry &g,
    int regionX, int regionY, int regionW, int regionH,
    uint16_t *dst
) {
    int w1 = 0, h1 = 0;
    g.orientedSize(srcW, srcH, w1, h1);
    int left = 0, top = 0, cw = 0, ch = 0;
    cropBounds(crop4, w1, h1, left, top, cw, ch);

    if (!g.hasStraighten()) {
        for (int oy = 0; oy < regionH; ++oy) {
            const int v0 = top + regionY + oy;
            uint16_t *rowDst = dst + size_t(oy) * regionW * 4;
            for (int ox = 0; ox < regionW; ++ox) {
                int u = left + regionX + ox;
                int v = v0;
                if (g.flipH) u = w1 - 1 - u;
                if (g.flipV) v = h1 - 1 - v;
                int sx = u, sy = v;
                if (g.rotate == 90) { sx = v; sy = srcH - 1 - u; }
                else if (g.rotate == 180) { sx = srcW - 1 - u; sy = srcH - 1 - v; }
                else if (g.rotate == 270) { sx = srcW - 1 - v; sy = u; }
                int tx = std::clamp(sx - tileOriginX, 0, tileW - 1);
                int ty = std::clamp(sy - tileOriginY, 0, tileH - 1);
                const uint16_t *p = src + (size_t(ty) * tileW + tx) * 4;
                rowDst[ox * 4 + 0] = p[0];
                rowDst[ox * 4 + 1] = p[1];
                rowDst[ox * 4 + 2] = p[2];
                rowDst[ox * 4 + 3] = 65535;
            }
        }
        return;
    }

    const double cx = (w1 - 1) * 0.5;
    const double cy = (h1 - 1) * 0.5;
    const double rad = g.angle * (3.14159265358979323846 / 180.0);
    const double cosA = std::cos(rad);
    const double sinA = std::sin(rad);

    for (int oy = 0; oy < regionH; ++oy) {
        const double dy = double(top + regionY + oy) - cy;
        uint16_t *rowDst = dst + size_t(oy) * regionW * 4;
        for (int ox = 0; ox < regionW; ++ox) {
            const double dx = double(left + regionX + ox) - cx;
            double u = cx + dx * cosA + dy * sinA;
            double v = cy - dx * sinA + dy * cosA;
            if (g.flipH) u = (w1 - 1) - u;
            if (g.flipV) v = (h1 - 1) - v;
            double sx = u, sy = v;
            if (g.rotate == 90) { sx = v; sy = (srcH - 1) - u; }
            else if (g.rotate == 180) { sx = (srcW - 1) - u; sy = (srcH - 1) - v; }
            else if (g.rotate == 270) { sx = (srcW - 1) - v; sy = u; }

            const double lx = sx - tileOriginX;
            const double ly = sy - tileOriginY;
            const int ix = int(std::floor(lx));
            const int iy = int(std::floor(ly));
            float wx[4], wy[4];
            catmullWeights(lx - ix, wx);
            catmullWeights(ly - iy, wy);

            float r = 0.f, gVal = 0.f, b = 0.f;
            for (int ky = 0; ky < 4; ++ky) {
                const int py = std::clamp(iy + ky - 1, 0, tileH - 1);
                const uint16_t *rowSrc = src + size_t(py) * tileW * 4;
                const float wyK = wy[ky];
                float rr = 0.f, gg = 0.f, bb = 0.f;
                for (int kx = 0; kx < 4; ++kx) {
                    const int px = std::clamp(ix + kx - 1, 0, tileW - 1);
                    const float wK = wx[kx];
                    rr += float(rowSrc[px * 4 + 0]) * wK;
                    gg += float(rowSrc[px * 4 + 1]) * wK;
                    bb += float(rowSrc[px * 4 + 2]) * wK;
                }
                r += rr * wyK;
                gVal += gg * wyK;
                b += bb * wyK;
            }
            rowDst[ox * 4 + 0] = uint16_t(std::clamp(std::nearbyint(r), 0.f, 65535.f));
            rowDst[ox * 4 + 1] = uint16_t(std::clamp(std::nearbyint(gVal), 0.f, 65535.f));
            rowDst[ox * 4 + 2] = uint16_t(std::clamp(std::nearbyint(b), 0.f, 65535.f));
            rowDst[ox * 4 + 3] = 65535;
        }
    }
}

// Compute tight padded bounding box in native full-frame source coordinates needed
// to evaluate output region (regionX, regionY, regionW, regionH) with Catmull-Rom margin.
inline void sourceBoundsForRegion(
    int srcW, int srcH, const double *crop4, const CropGeometry &g,
    int regionX, int regionY, int regionW, int regionH,
    int &outX, int &outY, int &outW, int &outH
) {
    int w1 = 0, h1 = 0;
    g.orientedSize(srcW, srcH, w1, h1);
    int left = 0, top = 0, cw = 0, ch = 0;
    cropBounds(crop4, w1, h1, left, top, cw, ch);
    const double us[2] = { double(left + regionX), double(left + regionX + regionW - 1) };
    const double vs[2] = { double(top + regionY), double(top + regionY + regionH - 1) };
    double minX = srcW, maxX = -1.0, minY = srcH, maxY = -1.0;
    for (int i = 0; i < 2; ++i) {
        for (int j = 0; j < 2; ++j) {
            double sx = 0, sy = 0;
            mapOrientedToSource(us[i], vs[j], srcW, srcH, w1, h1, g, sx, sy);
            minX = std::min(minX, sx);
            maxX = std::max(maxX, sx);
            minY = std::min(minY, sy);
            maxY = std::max(maxY, sy);
        }
    }
    const int pad = g.hasStraighten() ? 3 : 0;
    const int x0 = std::clamp(int(std::floor(minX)) - pad, 0, srcW - 1);
    const int y0 = std::clamp(int(std::floor(minY)) - pad, 0, srcH - 1);
    const int x1 = std::clamp(int(std::ceil(maxX)) + pad, x0, srcW - 1);
    const int y1 = std::clamp(int(std::ceil(maxY)) + pad, y0, srcH - 1);
    outX = x0;
    outY = y0;
    outW = x1 - x0 + 1;
    outH = y1 - y0 + 1;
}

} // namespace pad
