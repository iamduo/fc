// Display-only counterpart of fast_kernel.cpp. No changes to export arithmetic.
// The test driver also compiles these functions as C++ for headless checks.
#ifdef __METAL_VERSION__
#include <metal_stdlib>
using namespace metal;
#endif

struct Params {
    uint w, h, mesh, lampSize, viewSize;
    uint keys[4];
    float shift[3], strength, paperEV, invFilm[3], invPaper[3], matrix[9];
    float gain, common, independent;
};

struct Pass {
    uint kind, channel, radius, horizontal, initial, combine;
    float amount, taps[25];
};

inline float bound(float v) { return min(1.f, max(0.f, v)); }

inline float scanSmoothstep(float e0, float e1, float x) {
    float span = e1 - e0;
    float t = span > 1.e-6f ? bound((x - e0) / span) : (x >= e1 ? 1.f : 0.f);
    return t * t * (3.f - 2.f * t);
}

inline void scanBalance(float s[3], float w, float t) {
    if (w == 0.f && t == 0.f) return;
    float kr = exp2(0.5f * w + 0.35f * t);
    float kg = exp2(-0.65f * t);
    float kb = exp2(-0.5f * w + 0.35f * t);
    float lw = max(.2126390059f * kr + .7151686788f * kg + .0721923154f * kb, 1.e-12f);
    kr /= lw; kg /= lw; kb /= lw;
    float y0 = .2126390059f * s[0] + .7151686788f * s[1] + .0721923154f * s[2];
    float nr = s[0] * kr, ng = s[1] * kg, nb = s[2] * kb;
    float y1 = .2126390059f * nr + .7151686788f * ng + .0721923154f * nb;
    if (y0 > 1.e-6f && y1 > 1.e-6f) {
        float sc = min(max(y0 / y1, 0.5f), 2.f);
        nr *= sc; ng *= sc; nb *= sc;
    }
    s[0] = nr; s[1] = ng; s[2] = nb;
}

inline void scanFinish(device float *rgb, constant Pass &op) {
    float s[3] = {rgb[0], rgb[1], rgb[2]};
    float exposure = op.taps[0];
    float midtones = op.taps[1];
    float contrast = op.taps[2];
    float shadows = op.taps[3];
    float highlights = op.taps[4];
    float blackClip = op.taps[5];
    float whiteClip = op.taps[6];
    float blacks = op.taps[7];
    float whites = op.taps[8];
    float shadowRoll = op.taps[9];
    float highlightRoll = op.taps[10];
    float warmth = op.taps[11];
    float tint = op.taps[12];
    float saturation = op.taps[13];
    float shW = op.taps[14], shT = op.taps[15];
    float midW = op.taps[16], midT = op.taps[17];
    float hiW = op.taps[18], hiT = op.taps[19];
    float shEnd = op.taps[20], hiStart = op.taps[21], feather = op.taps[22];

    if (exposure != 0.f) {
        float g = exp2(exposure);
        s[0] *= g; s[1] *= g; s[2] *= g;
    }
    scanBalance(s, warmth, tint);

    bool hasTone = (midtones != 0.f || contrast != 0.f || shadows != 0.f || highlights != 0.f
                    || blackClip != 0.f || whiteClip != 100.f || blacks != 0.f || whites != 100.f
                    || shadowRoll != 0.f || highlightRoll != 0.f);
    if (hasTone) {
        float y = .2126390059f * s[0] + .7151686788f * s[1] + .0721923154f * s[2];
        float y0 = max(y, 0.f);
        float u = y0;
        if (blackClip > 0.f || whiteClip != 100.f) {
            float bIn = blackClip * 0.01f;
            float wIn = whiteClip * 0.01f;
            u = bound((u - bIn) / max(wIn - bIn, 0.05f));
        }
        if (midtones != 0.f) {
            float gm = exp2(-midtones * 0.01f);
            u = u <= 0.f ? 0.f : (u <= 1.f ? pow(u, gm) : (1.f + gm * (u - 1.f)));
        }
        if (contrast != 0.f) {
            float pivot = 0.18f;
            float alpha = exp2(contrast * 0.01f);
            if (u <= 0.f) u = 0.f;
            else if (u <= pivot) u = pivot * pow(u / pivot, alpha);
            else if (u < 1.f) u = 1.f - (1.f - pivot) * pow((1.f - u) / (1.f - pivot), alpha);
            else if (u == 1.f) u = 1.f;
            else u = 1.f + (u - 1.f) * min(1.f, 1.f / alpha);
        }
        if (shadows != 0.f || highlights != 0.f) {
            float sn = shadows * 0.01f, hn = highlights * 0.01f;
            if (u <= 1.f) {
                float t = sqrt(max(u, 0.f));
                if (sn != 0.f) {
                    float ks = sn >= 0.f ? 1.60f * sn : 0.82f * sn;
                    float om = 1.f - t;
                    float om2 = om * om;
                    t = bound(t + ks * t * om2 * om2);
                }
                if (hn != 0.f) {
                    float kh = hn >= 0.f ? 0.82f * hn : 1.60f * hn;
                    float t2 = t * t;
                    t = bound(t + kh * (1.f - t) * t2 * t2);
                }
                u = t * t;
            } else if (hn < 0.f) {
                u = 1.f + (u - 1.f) * (1.f + 0.5f * hn);
            }
        }
        if (shadowRoll > 0.f) {
            float as = shadowRoll * 0.01f;
            float qs = 0.35f * as;
            if (u > 0.f && u < qs) {
                float t = u / qs;
                float m0 = 1.f - 0.65f * as;
                u = qs * t * (m0 + (1.f - m0) * t * (2.f - t));
            }
        }
        if (highlightRoll > 0.f) {
            float ah = highlightRoll * 0.01f;
            float qh = 1.f - 0.45f * ah;
            if (u > qh) {
                float x = (u - qh) / max(1.f - qh, 1.e-6f);
                u = qh + (1.f - qh) * (x / (1.f + ah * x));
            }
        }
        float bOut = blacks * 0.01f;
        float wOut = whites * 0.01f;
        float yOut = (blacks > 0.f || whites < 100.f) ? (bOut + (wOut - bOut) * min(u, 1.f)) : u;
        float yNet = max(yOut - bOut, 0.f);
        if (y0 > 1.e-6f) {
            float ratio = yNet / y0;
            float sc = ratio <= 1.5f ? ratio : (1.5f + (ratio - 1.5f) / (1.f + 0.35f * (ratio - 1.5f)));
            s[0] = yOut + (s[0] - y) * sc;
            s[1] = yOut + (s[1] - y) * sc;
            s[2] = yOut + (s[2] - y) * sc;
        } else {
            s[0] = yOut; s[1] = yOut; s[2] = yOut;
        }
    }
    if (shW != 0.f || shT != 0.f || midW != 0.f || midT != 0.f || hiW != 0.f || hiT != 0.f) {
        float yTone = .2126390059f * s[0] + .7151686788f * s[1] + .0721923154f * s[2];
        float t = sqrt(bound(yTone));
        float wSh = 1.f - scanSmoothstep(shEnd - feather, shEnd + feather, t);
        float wHi = scanSmoothstep(hiStart - feather, hiStart + feather, t);
        float sum = wSh + wHi;
        float wMid = 0.f;
        if (sum > 1.f) { wSh /= sum; wHi /= sum; } else { wMid = 1.f - sum; }
        scanBalance(s, wSh * shW + wMid * midW + wHi * hiW, wSh * shT + wMid * midT + wHi * hiT);
    }
    if (saturation != 100.f) {
        float y = .2126390059f * s[0] + .7151686788f * s[1] + .0721923154f * s[2];
        float sat = saturation * 0.01f;
        s[0] = y + (s[0] - y) * sat;
        s[1] = y + (s[1] - y) * sat;
        s[2] = y + (s[2] - y) * sat;
    }
    float l = bound(.2126390059f * s[0] + .7151686788f * s[1] + .0721923154f * s[2]);
    float hi = max(s[0], max(s[1], s[2])), lo = min(s[0], min(s[1], s[2]));
    float edge = max((hi - l) / max(1.f - l, 1.e-12f), (l - lo) / max(l, 1.e-12f));
    float over = max(0.f, edge - .85f);
    float scale = edge <= .85f ? 1.f : (.85f + .15f * over / (.15f + over)) / edge;
    for (uint c = 0; c < 3; c++) rgb[c] = bound(l + (s[c] - l) * scale);
}

inline float curve(float x, uint c, device const float *table) {
    float q = bound((x + 3.f) * (1.f/7.f)) * 16384.f;
    uint j = min(uint(q), 16383u);
    uint k = c*16385 + j;
    return table[k] + (table[k+1]-table[k])*(q-j);
}

inline float4 cube(device const float4 *table, uint n, float4 v) {
    float x = bound(v[0])*(n-1), y = bound(v[1])*(n-1), z = bound(v[2])*(n-1);
    uint i = min(uint(x), n-2), j = min(uint(y), n-2), k = min(uint(z), n-2);
    x -= i; y -= j; z -= k;
    device const float4 *a = table+(i*n+j)*n+k;
    device const float4 *b = a+n*n;
    float4 low = mix(mix(a[0], a[1], z), mix(a[n], a[n+1], z), y);
    float4 high = mix(mix(b[0], b[1], z), mix(b[n], b[n+1], z), y);
    return mix(low, high, x);
}

inline int mirror(int x, int length) {
    if (x >= 0 && x < length) return x;
    x %= 2*length;
    if (x < 0) x += 2*length;
    return x < length ? x : 2*length-1-x;
}

inline uint neighbor(uint index, int delta, uint horizontal, constant Params &p) {
    int w = int(p.w), i = int(index);
    if (horizontal) return uint(i-i%w + mirror(i%w+delta, w));
    return uint(i%w + w*mirror(i/w+delta, int(p.h)));
}

// Philox4x64-10. Split high multiplication into 32-bit products so no
// 128-bit arithmetic or random texture is required on the device.
inline ulong productHigh(ulong x, ulong y) {
    ulong a = x >> 32, b = uint(x), c = y >> 32, d = uint(y);
    ulong mid = a*d + ((b*d) >> 32);
    return a*c + (mid >> 32) + ((b*c + uint(mid)) >> 32);
}

inline float uniformWord(ulong x) {
    return (float(uint(x >> 40)) + .5f) * (1.f/16777216.f);
}

inline float4 noiseAtKeys(ulong pos, ulong k0, ulong k1) {
    ulong a = pos+1, b = 0, c = 0, d = 0;
    const ulong ma = 0xD2E7470EE14C6C93ul, mc = 0xCA5A826395121157ul;
    for (int j=0; j<10; j++) {
        ulong nextA = productHigh(c, mc)^b^k0;
        ulong nextC = productHigh(a, ma)^d^k1;
        b = c*mc; d = a*ma; a = nextA; c = nextC;
        k0 += 0x9E3779B97F4A7C15ul; k1 += 0xBB67AE8584CAA73Bul;
    }
    float r = sqrt(-2.f*log(uniformWord(a))), t = 6.283185307179586f*uniformWord(b);
    float s = sqrt(-2.f*log(uniformWord(c))), u = 6.283185307179586f*uniformWord(d);
    return float4{r*cos(t), r*sin(t), s*cos(u), s*sin(u)};
}

inline float4 noiseAt(ulong pos, constant Params &p) {
    ulong k0 = (ulong(p.keys[1]) << 32) | p.keys[0];
    ulong k1 = (ulong(p.keys[3]) << 32) | p.keys[2];
    return noiseAtKeys(pos, k0, k1);
}

inline void pixel(uint i, device float *pixels, device float4 *a, device float4 *b,
                  constant Params &p, device const float4 *exposure, device const float *film,
                  device const float4 *lamp, device const float *paper, device const float4 *view,
                  constant Pass &op, device float4 *hbuf, device float4 *sbuf) {
    device float *rgb = pixels+3*i;
    if (op.kind == 0 || op.kind == 13) {
        float r, g, b0;
        if (op.kind == 13) {
            float4 s = sbuf[i];
            r = max(s[0], 0.f); g = max(s[1], 0.f); b0 = max(s[2], 0.f);
        } else {
            r = max(rgb[0], 0.f); g = max(rgb[1], 0.f); b0 = max(rgb[2], 0.f);
        }
        float power = (r+g)+b0;
        float factor = p.mesh/max(1.e-30f,power);
        float x = r*factor, y = g*factor;
        uint j = min(uint(x),p.mesh), k = min(uint(y),p.mesh), n = p.mesh+2;
        x -= j; y -= k;
        device const float4 *tbl = op.kind == 13 ? (exposure + op.channel*n*n) : exposure;
        device const float4 *q = tbl+j*n+k;
        float4 v = (q[0]+(q[n]-q[0])*x+(q[1]-q[0])*y
                    -(q[n+1]+q[0]-q[n]-q[1])*min(0.f,1.f-x-y))*power;
        if (op.kind == 13) hbuf[i] = float4{v[0], v[1], v[2], 0.f};
        else for (uint c=0; c<3; c++) rgb[c] = v[c];
    } else if (op.kind == 12) {
        sbuf[i] = float4{rgb[0], rgb[1], rgb[2], 0.f};
    } else if (op.kind == 14) {
        for (uint c=0; c<3; c++) rgb[c] = max(0.f, rgb[c]) * op.taps[c];
    } else if (op.kind == 15) {
        float4 hv = hbuf[i];
        for (uint c=0; c<3; c++) rgb[c] += hv[c] * op.amount;
    } else if (op.kind == 1) {
        float h[3];
        for (uint c=0; c<3; c++) h[c] = log10(max(rgb[c]*(1.f/.18f),1.e-12f));
        float mean = (h[0]+h[1]+h[2])/3.f;
        for (uint c=0; c<3; c++)
            rgb[c] = curve(h[c]+p.shift[c]+p.strength*.7f*tanh((h[c]-mean)/.7f), c, film);
    } else if (op.kind == 2 || op.kind == 16) {
        float4 v = {0.f,0.f,0.f,0.f};
        for (uint c=0; c<3; c++) v[c] = rgb[c]*p.invFilm[c];
        if (p.lampSize) {
            v = cube(lamp, p.lampSize, v);
            for (uint c=0; c<3; c++) v[c] = curve(v[c]+p.paperEV,c,paper)*p.invPaper[c];
        }
        v = cube(view, p.viewSize, v);
        float x = exp2(v[0]), y = exp2(v[1]), z = exp2(v[2]);
        float s[3];
        for (uint c=0; c<3; c++) s[c] = x*p.matrix[c]+y*p.matrix[3+c]+z*p.matrix[6+c];
        if (op.kind == 16) {
            for (uint c=0; c<3; c++) rgb[c] = s[c];
        } else {
            float l = bound(.2126390059f*s[0]+.7151686788f*s[1]+.0721923154f*s[2]);
            float hi = max(s[0],max(s[1],s[2])), lo = min(s[0],min(s[1],s[2]));
            float edge = max((hi-l)/max(1.f-l,1.e-12f),(l-lo)/max(l,1.e-12f));
            float over = max(0.f,edge-.85f);
            float scale = edge <= .85f ? 1.f : (.85f+.15f*over/(.15f+over))/edge;
            for (uint c=0; c<3; c++) rgb[c] = bound(l+(s[c]-l)*scale);
        }
    } else if (op.kind == 3 || op.kind == 6) {
        // A two-pass separable blur. Keep the unblurred channel in pixels
        // through every box pass so only the last pass mixes the result.
        uint c = op.channel;
        device const float *src = op.initial == 1 ? pixels :
            (op.initial == 2 ? (device const float *)hbuf :
            (op.horizontal ? (device float *)b : (device float *)a));
        uint stride = op.initial == 1 ? 3u : (op.initial == 2 ? 4u : 1u);
        uint offset = op.initial ? c : 0u;
        int w = int(p.w), h = int(p.h), r = int(op.radius);
        int x = int(i % p.w), y = int(i / p.w);
        int coord = op.horizontal ? x : y;
        int len = op.horizontal ? w : h;
        int step = op.horizontal ? 1 : w;
        float value = src[stride*i+offset]*op.taps[0];
        if (coord >= r && coord + r < len) {
            int pstep = int(stride)*step;
            int center = int(stride*i+offset);
            if (op.kind == 6) {
                float w0 = op.taps[0];
                for (int j=1; j<=r; j++)
                    value += (src[center-j*pstep]+src[center+j*pstep])*w0;
            } else {
                for (int j=1; j<=r; j++)
                    value += (src[center-j*pstep]+src[center+j*pstep])*op.taps[j];
            }
        } else {
            int base = op.horizontal ? (y*w) : x;
            for (int j=1; j<=r; j++) {
                uint left = uint(base + mirror(coord-j, len)*step);
                uint right = uint(base + mirror(coord+j, len)*step);
                float weight = op.taps[op.kind == 6 ? 0 : j];
                value += (src[stride*left+offset]+src[stride*right+offset])*weight;
            }
        }
        if (op.combine == 1) rgb[c] = rgb[c]*(1.f-op.amount)+value*op.amount;
        else if (op.combine == 2) rgb[c] += op.amount*.08f*tanh((rgb[c]-value)/.08f);
        else if (op.combine == 3) rgb[c] += value*op.amount;
        else ((device float *)(op.horizontal ? a : b))[i] = value;
    } else if (op.kind == 7 || op.kind == 8) {
        // Packed 3-channel separable blur (kind 7 = box, kind 8 = symmetric Gaussian with r <= 21).
        int w = int(p.w), h = int(p.h), r = int(op.radius);
        int x = int(i % p.w), y = int(i / p.w);
        int coord = op.horizontal ? x : y;
        int len = op.horizontal ? w : h;
        int step = op.horizontal ? 1 : w;
        float4 val;
        if (op.initial == 1) {
            val = float4{rgb[0], rgb[1], rgb[2], 0.f} * op.taps[0];
            if (coord >= r && coord + r < len) {
                int pstep = 3*step;
                int center = int(3*i);
                for (int j=1; j<=r; j++) {
                    float weight = op.taps[op.kind == 7 ? 0 : j];
                    int lo = center - j*pstep, hi = center + j*pstep;
                    val[0] += (pixels[lo]+pixels[hi])*weight;
                    val[1] += (pixels[lo+1]+pixels[hi+1])*weight;
                    val[2] += (pixels[lo+2]+pixels[hi+2])*weight;
                }
            } else {
                int base = op.horizontal ? (y*w) : x;
                for (int j=1; j<=r; j++) {
                    float weight = op.taps[op.kind == 7 ? 0 : j];
                    uint lo = 3u*uint(base + mirror(coord-j, len)*step);
                    uint hi = 3u*uint(base + mirror(coord+j, len)*step);
                    val[0] += (pixels[lo]+pixels[hi])*weight;
                    val[1] += (pixels[lo+1]+pixels[hi+1])*weight;
                    val[2] += (pixels[lo+2]+pixels[hi+2])*weight;
                }
            }
        } else {
            device const float4 *src = op.initial == 2 ? hbuf : (op.horizontal ? b : a);
            val = src[i] * op.taps[0];
            if (coord >= r && coord + r < len) {
                int center = int(i);
                for (int j=1; j<=r; j++) {
                    float weight = op.taps[op.kind == 7 ? 0 : j];
                    val += (src[center-j*step]+src[center+j*step])*weight;
                }
            } else {
                int base = op.horizontal ? (y*w) : x;
                for (int j=1; j<=r; j++) {
                    float weight = op.taps[op.kind == 7 ? 0 : j];
                    uint lo = uint(base + mirror(coord-j, len)*step);
                    uint hi = uint(base + mirror(coord+j, len)*step);
                    val += (src[lo]+src[hi])*weight;
                }
            }
        }
        if (op.combine == 1) {
            uint baseAmt = op.kind == 7 ? 1u : 22u;
            for (uint c=0; c<3; c++) {
                float amt = op.taps[baseAmt+c];
                rgb[c] = rgb[c]*(1.f-amt)+val[c]*amt;
            }
        } else if (op.combine == 2) {
            uint baseAmt = op.kind == 7 ? 1u : 22u;
            for (uint c=0; c<3; c++) {
                float amt = op.taps[baseAmt+c];
                rgb[c] += amt*.08f*tanh((rgb[c]-val[c])/.08f);
            }
        } else if (op.combine == 3) {
            uint baseAmt = op.kind == 7 ? 1u : 22u;
            for (uint c=0; c<3; c++) rgb[c] += val[c]*op.taps[baseAmt+c];
        } else {
            (op.horizontal ? a : b)[i] = val;
        }
    } else if (op.kind == 4) {
        uint fw = op.initial ? op.initial : p.w;
        ulong pos = ulong(op.radius + i / p.w) * ulong(fw) + ulong(op.channel + i % p.w);
        a[i] = noiseAt(pos, p);
    } else if (op.kind == 10) {
        float4 value = a[i];
        for (uint c=0; c<3; c++) {
            float d = bound(rgb[c]*p.invFilm[c]);
            rgb[c] += p.gain*(p.common*value[3]+p.independent*value[c])*sqrt(4.f*d*(1.f-d));
        }
    } else if (op.kind == 11 || op.kind == 17) {
        // Exact 81-band spectral contraction for native 1:1 inspection (matches reference without 3D LUT error).
        float d0 = min(max(rgb[0], 0.f), 1.f/p.invFilm[0]);
        float d1 = min(max(rgb[1], 0.f), 1.f/p.invFilm[1]);
        float d2 = min(max(rgb[2], 0.f), 1.f/p.invFilm[2]);
        float4 acc = {0.f, 0.f, 0.f, 0.f};
        for (uint j=0; j<81; j++) {
            float4 dye = lamp[j];
            float t = exp(d0*dye[0] + d1*dye[1] + d2*dye[2]);
            acc += t * lamp[81+j];
        }
        if (p.lampSize) {
            float q0 = curve(log10(max(acc[0], 1.e-15f)) + p.paperEV, 0, paper);
            float q1 = curve(log10(max(acc[1], 1.e-15f)) + p.paperEV, 1, paper);
            float q2 = curve(log10(max(acc[2], 1.e-15f)) + p.paperEV, 2, paper);
            acc = float4{0.f, 0.f, 0.f, 0.f};
            for (uint j=0; j<81; j++) {
                float4 dye = lamp[162+j];
                float t = exp(q0*dye[0] + q1*dye[1] + q2*dye[2]);
                acc += t * lamp[243+j];
            }
        }
        float s0 = acc[0], s1 = acc[1], s2 = acc[2];
        if (op.kind == 17) {
            rgb[0] = s0; rgb[1] = s1; rgb[2] = s2;
        } else {
            float l = bound(.2126390059f*s0 + .7151686788f*s1 + .0721923154f*s2);
            float hi = max(s0, max(s1, s2)), lo = min(s0, min(s1, s2));
            float edge = max((hi-l)/max(1.f-l, 1.e-12f), (l-lo)/max(l, 1.e-12f));
            float over = max(0.f, edge-.85f);
            float scale = edge <= .85f ? 1.f : (.85f + .15f*over/(.15f+over))/edge;
            rgb[0] = bound(l + (s0-l)*scale);
            rgb[1] = bound(l + (s1-l)*scale);
            rgb[2] = bound(l + (s2-l)*scale);
        }
    } else if (op.kind == 18) {
        scanFinish(rgb, op);
    } else if (op.kind == 19) {
        // Density-coupled neutral-preserving 3x3 asymmetric DIR (K[0..8] in op.taps[0..8]).
        float s0 = p.shift[0], s1 = p.shift[1], s2 = p.shift[2];
        float h0 = log10(max(rgb[0]*(1.f/.18f), 1.e-12f)) + s0;
        float h1 = log10(max(rgb[1]*(1.f/.18f), 1.e-12f)) + s1;
        float h2 = log10(max(rgb[2]*(1.f/.18f), 1.e-12f)) + s2;
        float act0 = curve(h0, 0, film);
        float act1 = curve(h1, 1, film);
        float act2 = curve(h2, 2, film);
        float d0 = 0.f, d1 = 0.f, d2 = 0.f;
        if (op.taps[1] != 0.f) d0 += op.taps[1]*(curve(h0+(s1-s0), 1, film) - act1);
        if (op.taps[2] != 0.f) d0 += op.taps[2]*(curve(h0+(s2-s0), 2, film) - act2);
        if (op.taps[3] != 0.f) d1 += op.taps[3]*(curve(h1+(s0-s1), 0, film) - act0);
        if (op.taps[5] != 0.f) d1 += op.taps[5]*(curve(h1+(s2-s1), 2, film) - act2);
        if (op.taps[6] != 0.f) d2 += op.taps[6]*(curve(h2+(s0-s2), 0, film) - act0);
        if (op.taps[7] != 0.f) d2 += op.taps[7]*(curve(h2+(s1-s2), 1, film) - act1);
        rgb[0] = curve(h0+d0, 0, film);
        rgb[1] = curve(h1+d1, 1, film);
        rgb[2] = curve(h2+d2, 2, film);
    } else if (op.kind == 20) {
        // Coarse Philox stream -> hbuf (4x uint32 key packed as 8 exact uint16 floats in op.taps[0..7]).
        uint fw = op.initial ? op.initial : p.w;
        ulong pos = ulong(op.radius + i / p.w) * ulong(fw) + ulong(op.channel + i % p.w);
        uint w0 = uint(op.taps[0]) | (uint(op.taps[1]) << 16);
        uint w1 = uint(op.taps[2]) | (uint(op.taps[3]) << 16);
        uint w2 = uint(op.taps[4]) | (uint(op.taps[5]) << 16);
        uint w3 = uint(op.taps[6]) | (uint(op.taps[7]) << 16);
        ulong k0 = (ulong(w1) << 32) | ulong(w0);
        ulong k1 = (ulong(w3) << 32) | ulong(w2);
        hbuf[i] = noiseAtKeys(pos, k0, k1);
    } else if (op.kind == 21) {
        // Separable filter for coarse grain: vertical (hbuf -> b) then horizontal (b -> sbuf).
        device float4 *src = op.horizontal ? b : hbuf;
        int w = int(p.w), h = int(p.h), r = int(op.radius);
        int x = int(i % p.w), y = int(i / p.w);
        int coord = op.horizontal ? x : y;
        int len = op.horizontal ? w : h;
        int step = op.horizontal ? 1 : w;
        float4 value = src[i]*op.taps[0];
        if (coord >= r && coord + r < len) {
            int center = int(i);
            for (int j=1; j<=r; j++)
                value += (src[center-j*step]+src[center+j*step])*op.taps[j];
        } else {
            int base = op.horizontal ? (y*w) : x;
            for (int j=1; j<=r; j++) {
                uint lo = uint(base + mirror(coord-j, len)*step);
                uint hi = uint(base + mirror(coord+j, len)*step);
                value += (src[lo]+src[hi])*op.taps[j];
            }
        }
        if (op.horizontal) sbuf[i] = value;
        else b[i] = value;
    } else if (op.kind == 22) {
        // Two-population density-varying grain blend reading fine=a[i], coarse=sbuf[i].
        float4 rf = a[i];
        float4 rc = sbuf[i];
        float sf = op.taps[9] * rf[3], inF = op.taps[10];
        float sc = op.taps[11] * rc[3], inC = op.taps[12];
        float pixRmsC = op.taps[13], invPixC = op.taps[14], skewMax = op.taps[15];
        for (uint c=0; c<3; c++) {
            float d = rgb[c];
            float pf = bound(d * p.invFilm[c]);
            float env = sqrt(4.f * pf * (1.f - pf));
            float u = bound((pf - op.taps[3+c]) * op.taps[6+c]);
            float fFine = u * u * (3.f - 2.f * u);
            if (c == 2) fFine *= fFine;
            float zf = sf + inF * rf[c];
            float zc = sc + inC * rc[c];
            float zcUnit = zc * invPixC;
            float skew = skewMax * (1.f - fFine);
            float zcSkew = (zcUnit + skew * (zcUnit * zcUnit - 1.f)) / sqrt(1.f + 2.f * skew * skew);
            float zcFinal = zcSkew * pixRmsC;
            float mixed = sqrt(fFine) * zf + sqrt(1.f - fFine) * zcFinal;
            rgb[c] = d + op.taps[c] * env * mixed;
        }
    } else {
        // op.kind == 5 (legacy vertical/horizontal+apply) or op.kind == 9 (horizontal -> a[i] for caching)
        device float4 *src = op.horizontal ? b : a;
        int w = int(p.w), h = int(p.h), r = int(op.radius);
        int x = int(i % p.w), y = int(i / p.w);
        int coord = op.horizontal ? x : y;
        int len = op.horizontal ? w : h;
        int step = op.horizontal ? 1 : w;
        float4 value = src[i]*op.taps[0];
        if (coord >= r && coord + r < len) {
            int center = int(i);
            for (int j=1; j<=r; j++)
                value += (src[center-j*step]+src[center+j*step])*op.taps[j];
        } else {
            int base = op.horizontal ? (y*w) : x;
            for (int j=1; j<=r; j++) {
                uint lo = uint(base + mirror(coord-j, len)*step);
                uint hi = uint(base + mirror(coord+j, len)*step);
                value += (src[lo]+src[hi])*op.taps[j];
            }
        }
        if (op.kind == 9) {
            a[i] = value;
        } else if (!op.horizontal) {
            b[i] = value;
        } else {
            for (uint c=0; c<3; c++) {
                float d = bound(rgb[c]*p.invFilm[c]);
                rgb[c] += p.gain*(p.common*value[3]+p.independent*value[c])*sqrt(4.f*d*(1.f-d));
            }
        }
    }
}

#ifdef __METAL_VERSION__
kernel void develop(uint i [[thread_position_in_grid]],
                    device float *pixels [[buffer(0)]], device float4 *a [[buffer(1)]],
                    device float4 *b [[buffer(2)]], constant Params &p [[buffer(3)]],
                    device const float4 *exposure [[buffer(4)]], device const float *film [[buffer(5)]],
                    device const float4 *lamp [[buffer(6)]], device const float *paper [[buffer(7)]],
                    device const float4 *view [[buffer(8)]], constant Pass &op [[buffer(9)]],
                    device float4 *hbuf [[buffer(10)]], device float4 *sbuf [[buffer(11)]]) {
    pixel(i, pixels, a, b, p, exposure, film, lamp, paper, view, op, hbuf, sbuf);
}

kernel void develop2d(uint2 xy [[thread_position_in_grid]],
                      device float *pixels [[buffer(0)]], device float4 *a [[buffer(1)]],
                      device float4 *b [[buffer(2)]], constant Params &p [[buffer(3)]],
                      device const float4 *exposure [[buffer(4)]], device const float *film [[buffer(5)]],
                      device const float4 *lamp [[buffer(6)]], device const float *paper [[buffer(7)]],
                      device const float4 *view [[buffer(8)]], constant Pass &op [[buffer(9)]],
                      device float4 *hbuf [[buffer(10)]], device float4 *sbuf [[buffer(11)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    pixel(xy.y*p.w + xy.x, pixels, a, b, p, exposure, film, lamp, paper, view, op, hbuf, sbuf);
}

struct ResizeParams {
    uint srcW, srcH, cropX, cropY, cropW, cropH, dstW, dstH;
};

struct ResizeTap {
    int index;
    float weight;
};

struct ResizeSpan {
    uint offset;
    uint count;
};

kernel void resizeH(uint2 xy [[thread_position_in_grid]],
                    device const float *src [[buffer(0)]],
                    device float4 *mid [[buffer(1)]],
                    constant ResizeParams &rp [[buffer(2)]],
                    device const ResizeSpan *spans [[buffer(3)]],
                    device const ResizeTap *taps [[buffer(4)]]) {
    if (xy.x >= rp.dstW || xy.y >= rp.cropH) return;
    ResizeSpan sp = spans[xy.x];
    uint rowOffset = (rp.cropY + xy.y) * rp.srcW;
    float3 acc = float3(0.f);
    for (uint k = 0; k < sp.count; k++) {
        ResizeTap t = taps[sp.offset + k];
        uint idx = (rowOffset + rp.cropX + uint(t.index)) * 3u;
        acc += float3(src[idx], src[idx+1], src[idx+2]) * t.weight;
    }
    mid[xy.y * rp.dstW + xy.x] = float4(acc, 0.f);
}

kernel void resizeV(uint2 xy [[thread_position_in_grid]],
                    device const float4 *mid [[buffer(0)]],
                    device float *dst [[buffer(1)]],
                    constant ResizeParams &rp [[buffer(2)]],
                    device const ResizeSpan *spans [[buffer(3)]],
                    device const ResizeTap *taps [[buffer(4)]]) {
    if (xy.x >= rp.dstW || xy.y >= rp.dstH) return;
    ResizeSpan sp = spans[xy.y];
    float3 acc = float3(0.f);
    for (uint k = 0; k < sp.count; k++) {
        ResizeTap t = taps[sp.offset + k];
        acc += mid[uint(t.index) * rp.dstW + xy.x].xyz * t.weight;
    }
    uint outIdx = (xy.y * rp.dstW + xy.x) * 3u;
    dst[outIdx] = acc.x;
    dst[outIdx+1] = acc.y;
    dst[outIdx+2] = acc.z;
}
#endif
