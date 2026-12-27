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

inline float4 noiseAt(ulong pos, constant Params &p) {
    ulong k0 = (ulong(p.keys[1]) << 32) | p.keys[0];
    ulong k1 = (ulong(p.keys[3]) << 32) | p.keys[2];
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
    } else if (op.kind == 2) {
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
        float l = bound(.2126390059f*s[0]+.7151686788f*s[1]+.0721923154f*s[2]);
        float hi = max(s[0],max(s[1],s[2])), lo = min(s[0],min(s[1],s[2]));
        float edge = max((hi-l)/max(1.f-l,1.e-12f),(l-lo)/max(l,1.e-12f));
        float over = max(0.f,edge-.85f);
        float scale = edge <= .85f ? 1.f : (.85f+.15f*over/(.15f+over))/edge;
        for (uint c=0; c<3; c++) rgb[c] = bound(l+(s[c]-l)*scale);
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
    } else if (op.kind == 11) {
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
        float l = bound(.2126390059f*s0 + .7151686788f*s1 + .0721923154f*s2);
        float hi = max(s0, max(s1, s2)), lo = min(s0, min(s1, s2));
        float edge = max((hi-l)/max(1.f-l, 1.e-12f), (l-lo)/max(l, 1.e-12f));
        float over = max(0.f, edge-.85f);
        float scale = edge <= .85f ? 1.f : (.85f + .15f*over/(.15f+over))/edge;
        rgb[0] = bound(l + (s0-l)*scale);
        rgb[1] = bound(l + (s1-l)*scale);
        rgb[2] = bound(l + (s2-l)*scale);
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

// --- Specialized high-occupancy Metal kernels ---

inline float3 exposePixel(float3 rgb, uint mesh, device const float4 *tbl) {
    float r = max(rgb.x, 0.f), g = max(rgb.y, 0.f), b0 = max(rgb.z, 0.f);
    float power = (r + g) + b0;
    float factor = float(mesh) / max(1.e-30f, power);
    float x = r * factor, y = g * factor;
    uint j = min(uint(x), mesh), k = min(uint(y), mesh), n = mesh + 2;
    x -= j; y -= k;
    device const float4 *q = tbl + j * n + k;
    float4 v = (q[0] + (q[n] - q[0]) * x + (q[1] - q[0]) * y
                - (q[n + 1] + q[0] - q[n] - q[1]) * min(0.f, 1.f - x - y)) * power;
    return v.xyz;
}

kernel void exposeKernel(uint2 xy [[thread_position_in_grid]],
                         device const float *src [[buffer(0)]],
                         device float *dst [[buffer(1)]],
                         constant Params &p [[buffer(2)]],
                         device const float4 *exposure [[buffer(3)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint i = (xy.y * p.w + xy.x) * 3u;
    float3 v = exposePixel(float3(src[i], src[i + 1], src[i + 2]), p.mesh, exposure);
    dst[i] = v.x; dst[i + 1] = v.y; dst[i + 2] = v.z;
}

kernel void saveAndExposeKernel(uint2 xy [[thread_position_in_grid]],
                                device const float *src [[buffer(0)]],
                                device float *dst [[buffer(1)]],
                                device float4 *sbuf [[buffer(2)]],
                                constant Params &p [[buffer(3)]],
                                device const float4 *exposure [[buffer(4)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint idx = xy.y * p.w + xy.x;
    uint i = idx * 3u;
    float3 raw = float3(src[i], src[i + 1], src[i + 2]);
    sbuf[idx] = float4(raw, 0.f);
    float3 v = exposePixel(raw, p.mesh, exposure);
    dst[i] = v.x; dst[i + 1] = v.y; dst[i + 2] = v.z;
}

kernel void exposeHalKernel(uint2 xy [[thread_position_in_grid]],
                            device const float4 *sbuf [[buffer(0)]],
                            device float4 *hbuf [[buffer(1)]],
                            constant Params &p [[buffer(2)]],
                            device const float4 *exposure [[buffer(3)]],
                            constant uint &channel [[buffer(4)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint idx = xy.y * p.w + xy.x;
    uint n = p.mesh + 2;
    float3 v = exposePixel(sbuf[idx].xyz, p.mesh, exposure + channel * n * n);
    hbuf[idx] = float4(v, 0.f);
}

kernel void accumHalKernel(uint2 xy [[thread_position_in_grid]],
                           device float *pixels [[buffer(0)]],
                           device const float4 *hbuf [[buffer(1)]],
                           constant Params &p [[buffer(2)]],
                           constant float &amount [[buffer(3)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint idx = xy.y * p.w + xy.x;
    uint i = idx * 3u;
    float3 hv = hbuf[idx].xyz * amount;
    pixels[i] += hv.x; pixels[i + 1] += hv.y; pixels[i + 2] += hv.z;
}

kernel void normHalKernel(uint2 xy [[thread_position_in_grid]],
                          device float *pixels [[buffer(0)]],
                          constant Params &p [[buffer(1)]],
                          constant float4 &invDenom [[buffer(2)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint i = (xy.y * p.w + xy.x) * 3u;
    pixels[i] = max(0.f, pixels[i]) * invDenom.x;
    pixels[i + 1] = max(0.f, pixels[i + 1]) * invDenom.y;
    pixels[i + 2] = max(0.f, pixels[i + 2]) * invDenom.z;
}

kernel void developKernel(uint2 xy [[thread_position_in_grid]],
                          device const float *src [[buffer(0)]],
                          device float *dst [[buffer(1)]],
                          constant Params &p [[buffer(2)]],
                          device const float *film [[buffer(3)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint i = (xy.y * p.w + xy.x) * 3u;
    float h0 = log10(max(src[i] * (1.f / .18f), 1.e-12f));
    float h1 = log10(max(src[i + 1] * (1.f / .18f), 1.e-12f));
    float h2 = log10(max(src[i + 2] * (1.f / .18f), 1.e-12f));
    float mean = (h0 + h1 + h2) * (1.f / 3.f);
    dst[i]     = curve(h0 + p.shift[0] + p.strength * .7f * tanh((h0 - mean) / .7f), 0, film);
    dst[i + 1] = curve(h1 + p.shift[1] + p.strength * .7f * tanh((h1 - mean) / .7f), 1, film);
    dst[i + 2] = curve(h2 + p.shift[2] + p.strength * .7f * tanh((h2 - mean) / .7f), 2, film);
}

// --- O(1) TwoSum compensated sliding-window vertical box blur + 32x32 coalesced transpose ---
// Knuth TwoSum keeps 48 bits of mantissa precision without double-precision ALU support.
inline void df_add3(thread float3 &hi, thread float3 &lo, float3 v) {
    float3 s = hi + v;
    float3 bb = s - hi;
    float3 e = (hi - (s - bb)) + (v - bb);
    lo += e;
    float3 t = s + lo;
    lo = (s - t) + lo;
    hi = t;
}

inline void df_add1(thread float &hi, thread float &lo, float v) {
    float s = hi + v;
    float bb = s - hi;
    float e = (hi - (s - bb)) + (v - bb);
    lo += e;
    float t = s + lo;
    lo = (s - t) + lo;
    hi = t;
}

struct BoxParams {
    uint w, h, radius, chunk;
    uint srcKind; // 0 = float4 buffer, 1 = packed float3 pixels, 2 = scalar float buffer
    uint channel;
    float invWidth;
    uint _pad;
};

kernel void boxChunk3V(uint2 gid [[thread_position_in_grid]],
                       device const float *pixels [[buffer(0)]],
                       device const float4 *src4 [[buffer(1)]],
                       device float4 *dst4 [[buffer(2)]],
                       constant BoxParams &bp [[buffer(3)]]) {
    uint x = gid.x;
    uint y0 = gid.y * bp.chunk;
    if (x >= bp.w || y0 >= bp.h) return;
    int h = int(bp.h), w = int(bp.w), r = int(bp.radius);
    uint y1 = min(bp.h, y0 + bp.chunk);
    uint safeLo = min(y1, uint(r + 1));
    uint safeHi = (h > r) ? min(y1, uint(h - r)) : y0;
    float3 hi = float3(0.f), lo = float3(0.f);
    if (bp.srcKind == 1) {
        for (int j = -r; j <= r; ++j) {
            int row = mirror(int(y0) + j, h);
            uint idx = uint(row * w + int(x)) * 3u;
            df_add3(hi, lo, float3(pixels[idx], pixels[idx + 1], pixels[idx + 2]));
        }
        dst4[y0 * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        uint y = y0 + 1;
        for (; y < safeLo; ++y) {
            uint aIdx = uint(mirror(int(y) + r, h) * w + int(x)) * 3u;
            uint sIdx = uint(mirror(int(y) - r - 1, h) * w + int(x)) * 3u;
            df_add3(hi, lo, float3(pixels[aIdx], pixels[aIdx + 1], pixels[aIdx + 2]));
            df_add3(hi, lo, -float3(pixels[sIdx], pixels[sIdx + 1], pixels[sIdx + 2]));
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
        for (; y < safeHi; ++y) {
            uint aIdx = (uint(int(y) + r) * bp.w + x) * 3u;
            uint sIdx = (uint(int(y) - r - 1) * bp.w + x) * 3u;
            df_add3(hi, lo, float3(pixels[aIdx], pixels[aIdx + 1], pixels[aIdx + 2]));
            df_add3(hi, lo, -float3(pixels[sIdx], pixels[sIdx + 1], pixels[sIdx + 2]));
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
        for (; y < y1; ++y) {
            uint aIdx = uint(mirror(int(y) + r, h) * w + int(x)) * 3u;
            uint sIdx = uint(mirror(int(y) - r - 1, h) * w + int(x)) * 3u;
            df_add3(hi, lo, float3(pixels[aIdx], pixels[aIdx + 1], pixels[aIdx + 2]));
            df_add3(hi, lo, -float3(pixels[sIdx], pixels[sIdx + 1], pixels[sIdx + 2]));
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
    } else {
        for (int j = -r; j <= r; ++j) {
            int row = mirror(int(y0) + j, h);
            df_add3(hi, lo, src4[uint(row * w + int(x))].xyz);
        }
        dst4[y0 * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        uint y = y0 + 1;
        for (; y < safeLo; ++y) {
            df_add3(hi, lo, src4[uint(mirror(int(y) + r, h) * w + int(x))].xyz);
            df_add3(hi, lo, -src4[uint(mirror(int(y) - r - 1, h) * w + int(x))].xyz);
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
        for (; y < safeHi; ++y) {
            df_add3(hi, lo, src4[uint(int(y) + r) * bp.w + x].xyz);
            df_add3(hi, lo, -src4[uint(int(y) - r - 1) * bp.w + x].xyz);
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
        for (; y < y1; ++y) {
            df_add3(hi, lo, src4[uint(mirror(int(y) + r, h) * w + int(x))].xyz);
            df_add3(hi, lo, -src4[uint(mirror(int(y) - r - 1, h) * w + int(x))].xyz);
            dst4[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
        }
    }
}

struct PyramidParams {
    uint fullW, fullH, smallW, smallH;
    uint ds, srcKind, combine, channel;
    float amt[4];
};

// Area-average downsample with exact fractional bin weights so arbitrary (fullW, fullH)
// maintain exact boundary alignment and symmetry at every pyramid level.
kernel void downsampleBox3(uint2 xy [[thread_position_in_grid]],
                           device const float *pixels [[buffer(0)]],
                           device const float4 *src4 [[buffer(1)]],
                           device float4 *dst4 [[buffer(2)]],
                           constant PyramidParams &pp [[buffer(3)]]) {
    if (xy.x >= pp.smallW || xy.y >= pp.smallH) return;
    float sx0 = float(xy.x) * float(pp.fullW) / float(pp.smallW);
    float sx1 = float(xy.x + 1u) * float(pp.fullW) / float(pp.smallW);
    float sy0 = float(xy.y) * float(pp.fullH) / float(pp.smallH);
    float sy1 = float(xy.y + 1u) * float(pp.fullH) / float(pp.smallH);
    int ix0 = int(floor(sx0)), ix1 = min(int(pp.fullW) - 1, int(ceil(sx1)) - 1);
    int iy0 = int(floor(sy0)), iy1 = min(int(pp.fullH) - 1, int(ceil(sy1)) - 1);
    float3 sum = float3(0.f);
    float wsum = 0.f;
    for (int sy = iy0; sy <= iy1; ++sy) {
        float wy = min(sy1, float(sy + 1)) - max(sy0, float(sy));
        uint rowOff = uint(sy) * pp.fullW;
        for (int sx = ix0; sx <= ix1; ++sx) {
            float wx = min(sx1, float(sx + 1)) - max(sx0, float(sx));
            float w = wx * wy;
            wsum += w;
            if (pp.srcKind == 1) {
                uint idx = (rowOff + uint(sx)) * 3u;
                sum += float3(pixels[idx], pixels[idx + 1], pixels[idx + 2]) * w;
            } else {
                sum += src4[rowOff + uint(sx)].xyz * w;
            }
        }
    }
    dst4[xy.y * pp.smallW + xy.x] = float4(sum / max(wsum, 1e-12f), 0.f);
}

// Separable Catmull-Rom cubic upsample + blend into full-res float3 pixels.
inline float4 catmullWeights(float t) {
    float t2 = t * t, t3 = t2 * t;
    return float4(-0.5f * t3 + t2 - 0.5f * t,
                   1.5f * t3 - 2.5f * t2 + 1.0f,
                  -1.5f * t3 + 2.0f * t2 + 0.5f * t,
                   0.5f * t3 - 0.5f * t2);
}

kernel void upsampleCatmullBlend3(uint2 xy [[thread_position_in_grid]],
                                  device const float4 *small4 [[buffer(0)]],
                                  device float *pixels [[buffer(1)]],
                                  constant PyramidParams &pp [[buffer(2)]]) {
    if (xy.x >= pp.fullW || xy.y >= pp.fullH) return;
    int sw = int(pp.smallW), sh = int(pp.smallH);
    float fx = (float(xy.x) + 0.5f) * float(pp.smallW) / float(pp.fullW) - 0.5f;
    float fy = (float(xy.y) + 0.5f) * float(pp.smallH) / float(pp.fullH) - 0.5f;
    int ix = int(floor(fx)), iy = int(floor(fy));
    float4 wx = catmullWeights(fx - float(ix));
    float4 wy = catmullWeights(fy - float(iy));
    int x0 = mirror(ix - 1, sw), x1 = mirror(ix, sw), x2 = mirror(ix + 1, sw), x3 = mirror(ix + 2, sw);
    int y0 = mirror(iy - 1, sh), y1 = mirror(iy, sh), y2 = mirror(iy + 1, sh), y3 = mirror(iy + 2, sh);
    float3 r0 = small4[uint(y0) * pp.smallW + uint(x0)].xyz * wx.x +
                small4[uint(y0) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y0) * pp.smallW + uint(x2)].xyz * wx.z +
                small4[uint(y0) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r1 = small4[uint(y1) * pp.smallW + uint(x0)].xyz * wx.x +
                small4[uint(y1) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y1) * pp.smallW + uint(x2)].xyz * wx.z +
                small4[uint(y1) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r2 = small4[uint(y2) * pp.smallW + uint(x0)].xyz * wx.x +
                small4[uint(y2) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y2) * pp.smallW + uint(x2)].xyz * wx.z +
                small4[uint(y2) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r3 = small4[uint(y3) * pp.smallW + uint(x0)].xyz * wx.x +
                small4[uint(y3) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y3) * pp.smallW + uint(x2)].xyz * wx.z +
                small4[uint(y3) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 val = r0 * wy.x + r1 * wy.y + r2 * wy.z + r3 * wy.w;
    uint i = (xy.y * pp.fullW + xy.x) * 3u;
    float3 amt = float3(pp.amt[0], pp.amt[1], pp.amt[2]);
    if (pp.combine == 1) {
        pixels[i]     = pixels[i]     * (1.f - amt.x) + val.x * amt.x;
        pixels[i + 1] = pixels[i + 1] * (1.f - amt.y) + val.y * amt.y;
        pixels[i + 2] = pixels[i + 2] * (1.f - amt.z) + val.z * amt.z;
    } else if (pp.combine == 2) {
        pixels[i]     += amt.x * .08f * tanh((pixels[i]     - val.x) / .08f);
        pixels[i + 1] += amt.y * .08f * tanh((pixels[i + 1] - val.y) / .08f);
        pixels[i + 2] += amt.z * .08f * tanh((pixels[i + 2] - val.z) / .08f);
    } else if (pp.combine == 3) {
        pixels[i]     += val.x * amt.x;
        pixels[i + 1] += val.y * amt.y;
        pixels[i + 2] += val.z * amt.z;
    }
}

struct PackedGaussParams {
    uint w, h, radius, combine;
    float w0[3];
    float amt[3];
    float weights[25][3];
};

// Packed 3-channel SRAM-tiled Gaussian with independent per-channel weights (e.g. R/G/B scatter & tail).
kernel void gauss3PerChH(uint2 tid [[thread_position_in_threadgroup]],
                         uint2 tgid [[threadgroup_position_in_grid]],
                         device const float *pixels [[buffer(0)]],
                         device float4 *dst4 [[buffer(1)]],
                         constant PackedGaussParams &gp [[buffer(2)]]) {
    threadgroup float4 tile[128 + 48];
    uint y = tgid.y;
    if (y >= gp.h) return;
    int w = int(gp.w), r = int(gp.radius);
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    uint rowOff = y * gp.w;
    uint iC = (rowOff + uint(mirror(bx + lx, w))) * 3u;
    tile[lx + r] = float4(pixels[iC], pixels[iC + 1], pixels[iC + 2], 0.f);
    if (lx < r) {
        uint iL = (rowOff + uint(mirror(bx + lx - r, w))) * 3u;
        uint iR = (rowOff + uint(mirror(bx + 128 + lx, w))) * 3u;
        tile[lx] = float4(pixels[iL], pixels[iL + 1], pixels[iL + 2], 0.f);
        tile[lx + 128 + r] = float4(pixels[iR], pixels[iR + 1], pixels[iR + 2], 0.f);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float3 val = tile[lx + r].xyz * float3(gp.weights[0][0], gp.weights[0][1], gp.weights[0][2]);
    for (int j = 1; j <= r; ++j) {
        float3 s = tile[lx + r - j].xyz + tile[lx + r + j].xyz;
        val += s * float3(gp.weights[j][0], gp.weights[j][1], gp.weights[j][2]);
    }
    dst4[rowOff + uint(x)] = float4(val, 0.f);
}

kernel void gauss3PerChV(uint2 tid [[thread_position_in_threadgroup]],
                         uint2 tgid [[threadgroup_position_in_grid]],
                         device const float4 *src4 [[buffer(0)]],
                         device float *pixels [[buffer(1)]],
                         constant PackedGaussParams &gp [[buffer(2)]]) {
    threadgroup float4 tile[16 + 48][16];
    int w = int(gp.w), h = int(gp.h), r = int(gp.radius);
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src4[uint(mirror(by + ly, h)) * gp.w + uint(x)];
        for (int k = ly; k < r; k += 16) {
            tile[k][tid.x] = src4[uint(mirror(by + k - r, h)) * gp.w + uint(x)];
            tile[k + 16 + r][tid.x] = src4[uint(mirror(by + 16 + k, h)) * gp.w + uint(x)];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float3 val = tile[ly + r][tid.x].xyz * float3(gp.weights[0][0], gp.weights[0][1], gp.weights[0][2]);
    for (int j = 1; j <= r; ++j) {
        float3 s = tile[ly + r - j][tid.x].xyz + tile[ly + r + j][tid.x].xyz;
        val += s * float3(gp.weights[j][0], gp.weights[j][1], gp.weights[j][2]);
    }
    uint i = (uint(y) * gp.w + uint(x)) * 3u;
    float3 amt = float3(gp.amt[0], gp.amt[1], gp.amt[2]);
    if (gp.combine == 1) {
        pixels[i]     = pixels[i]     * (1.f - amt.x) + val.x * amt.x;
        pixels[i + 1] = pixels[i + 1] * (1.f - amt.y) + val.y * amt.y;
        pixels[i + 2] = pixels[i + 2] * (1.f - amt.z) + val.z * amt.z;
    } else if (gp.combine == 2) {
        pixels[i]     += amt.x * .08f * tanh((pixels[i]     - val.x) / .08f);
        pixels[i + 1] += amt.y * .08f * tanh((pixels[i + 1] - val.y) / .08f);
        pixels[i + 2] += amt.z * .08f * tanh((pixels[i + 2] - val.z) / .08f);
    } else if (gp.combine == 3) {
        pixels[i]     += val.x * amt.x;
        pixels[i + 1] += val.y * amt.y;
        pixels[i + 2] += val.z * amt.z;
    }
}

kernel void boxChunk1V(uint2 gid [[thread_position_in_grid]],
                       device const float *pixels [[buffer(0)]],
                       device const float *src1 [[buffer(1)]],
                       device float *dst1 [[buffer(2)]],
                       constant BoxParams &bp [[buffer(3)]]) {
    uint x = gid.x;
    uint y0 = gid.y * bp.chunk;
    if (x >= bp.w || y0 >= bp.h) return;
    int h = int(bp.h), w = int(bp.w), r = int(bp.radius);
    uint y1 = min(bp.h, y0 + bp.chunk);
    float hi = 0.f, lo = 0.f;
    if (bp.srcKind == 1) {
        uint c = bp.channel;
        for (int j = -r; j <= r; ++j) {
            int row = mirror(int(y0) + j, h);
            df_add1(hi, lo, pixels[uint(row * w + int(x)) * 3u + c]);
        }
        dst1[y0 * bp.w + x] = (hi + lo) * bp.invWidth;
        for (uint y = y0 + 1; y < y1; ++y) {
            int addRow = mirror(int(y) + r, h);
            int subRow = mirror(int(y) - r - 1, h);
            df_add1(hi, lo, pixels[uint(addRow * w + int(x)) * 3u + c]);
            df_add1(hi, lo, -pixels[uint(subRow * w + int(x)) * 3u + c]);
            dst1[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
    } else if (bp.srcKind == 0) {
        device const float4 *src4 = (device const float4 *)src1;
        uint c = bp.channel;
        for (int j = -r; j <= r; ++j) {
            int row = mirror(int(y0) + j, h);
            df_add1(hi, lo, src4[uint(row * w + int(x))][c]);
        }
        dst1[y0 * bp.w + x] = (hi + lo) * bp.invWidth;
        for (uint y = y0 + 1; y < y1; ++y) {
            int addRow = mirror(int(y) + r, h);
            int subRow = mirror(int(y) - r - 1, h);
            df_add1(hi, lo, src4[uint(addRow * w + int(x))][c]);
            df_add1(hi, lo, -src4[uint(subRow * w + int(x))][c]);
            dst1[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
    } else {
        for (int j = -r; j <= r; ++j) {
            int row = mirror(int(y0) + j, h);
            df_add1(hi, lo, src1[uint(row * w + int(x))]);
        }
        dst1[y0 * bp.w + x] = (hi + lo) * bp.invWidth;
        for (uint y = y0 + 1; y < y1; ++y) {
            int addRow = mirror(int(y) + r, h);
            int subRow = mirror(int(y) - r - 1, h);
            df_add1(hi, lo, src1[uint(addRow * w + int(x))]);
            df_add1(hi, lo, -src1[uint(subRow * w + int(x))]);
            dst1[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
    }
}

struct TransposeParams {
    uint srcW, srcH, combine, channel;
    float amt[4];
};

// 16x16 bank-conflict-free coalesced transpose (srcW x srcH -> srcH x srcW).
kernel void transpose3(uint2 tid [[thread_position_in_threadgroup]],
                       uint2 tgid [[threadgroup_position_in_grid]],
                       device const float4 *src [[buffer(0)]],
                       device float4 *dst [[buffer(1)]],
                       constant TransposeParams &tp [[buffer(2)]]) {
    threadgroup float4 tile[16][17];
    uint sx = tgid.x * 16u + tid.x;
    uint sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) {
        tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint dx = tgid.y * 16u + tid.x;
    uint dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        dst[dy * tp.srcH + dx] = tile[tid.x][tid.y];
    }
}

kernel void transposeBlend3(uint2 tid [[thread_position_in_threadgroup]],
                            uint2 tgid [[threadgroup_position_in_grid]],
                            device const float4 *src [[buffer(0)]],
                            device float *pixels [[buffer(1)]],
                            constant TransposeParams &tp [[buffer(2)]]) {
    threadgroup float4 tile[16][17];
    uint sx = tgid.x * 16u + tid.x;
    uint sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) {
        tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    // Transposed destination is (dstW = srcH, dstH = srcW).
    uint dx = tgid.y * 16u + tid.x;
    uint dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        float3 val = tile[tid.x][tid.y].xyz;
        uint i = (dy * tp.srcH + dx) * 3u;
        float3 amt = float3(tp.amt[0], tp.amt[1], tp.amt[2]);
        if (tp.combine == 1) {
            pixels[i]     = pixels[i]     * (1.f - amt.x) + val.x * amt.x;
            pixels[i + 1] = pixels[i + 1] * (1.f - amt.y) + val.y * amt.y;
            pixels[i + 2] = pixels[i + 2] * (1.f - amt.z) + val.z * amt.z;
        } else if (tp.combine == 2) {
            pixels[i]     += amt.x * .08f * tanh((pixels[i]     - val.x) / .08f);
            pixels[i + 1] += amt.y * .08f * tanh((pixels[i + 1] - val.y) / .08f);
            pixels[i + 2] += amt.z * .08f * tanh((pixels[i + 2] - val.z) / .08f);
        } else if (tp.combine == 3) {
            pixels[i]     += val.x * amt.x;
            pixels[i + 1] += val.y * amt.y;
            pixels[i + 2] += val.z * amt.z;
        }
    }
}

kernel void transpose1(uint2 tid [[thread_position_in_threadgroup]],
                       uint2 tgid [[threadgroup_position_in_grid]],
                       device const float *src [[buffer(0)]],
                       device float *dst [[buffer(1)]],
                       constant TransposeParams &tp [[buffer(2)]]) {
    threadgroup float tile[16][17];
    uint sx = tgid.x * 16u + tid.x;
    uint sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) {
        tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint dx = tgid.y * 16u + tid.x;
    uint dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        dst[dy * tp.srcH + dx] = tile[tid.x][tid.y];
    }
}

kernel void transposeBlend1(uint2 tid [[thread_position_in_threadgroup]],
                            uint2 tgid [[threadgroup_position_in_grid]],
                            device const float *src [[buffer(0)]],
                            device float *pixels [[buffer(1)]],
                            constant TransposeParams &tp [[buffer(2)]]) {
    threadgroup float tile[16][17];
    uint sx = tgid.x * 16u + tid.x;
    uint sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) {
        tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint dx = tgid.y * 16u + tid.x;
    uint dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        float val = tile[tid.x][tid.y];
        uint i = (dy * tp.srcH + dx) * 3u + tp.channel;
        float amt = tp.amt[0];
        if (tp.combine == 1) pixels[i] = pixels[i] * (1.f - amt) + val * amt;
        else if (tp.combine == 2) pixels[i] += amt * .08f * tanh((pixels[i] - val) / .08f);
        else if (tp.combine == 3) pixels[i] += val * amt;
    }
}

// --- Threadgroup SRAM-tiled Gaussian & Grain kernels (radius <= 24) ---

inline float4 loadGauss3H(device const float *pixels, device const float4 *src4,
                          uint rowOff, int cx, int w, uint initial) {
    uint idx = rowOff + uint(mirror(cx, w));
    if (initial == 1) {
        uint k = idx * 3u;
        return float4(pixels[k], pixels[k + 1], pixels[k + 2], 0.f);
    }
    return src4[idx];
}

kernel void gauss3H(uint2 tid [[thread_position_in_threadgroup]],
                    uint2 tgid [[threadgroup_position_in_grid]],
                    device const float *pixels [[buffer(0)]],
                    device const float4 *src4 [[buffer(1)]],
                    device float4 *dst4 [[buffer(2)]],
                    constant Params &p [[buffer(3)]],
                    constant Pass &op [[buffer(4)]]) {
    threadgroup float4 tile[128 + 48];
    uint y = tgid.y;
    if (y >= p.h) return;
    int w = int(p.w), r = int(op.radius);
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    uint rowOff = y * p.w;
    tile[lx + r] = loadGauss3H(pixels, src4, rowOff, bx + lx, w, op.initial);
    if (lx < r) {
        tile[lx] = loadGauss3H(pixels, src4, rowOff, bx + lx - r, w, op.initial);
        tile[lx + 128 + r] = loadGauss3H(pixels, src4, rowOff, bx + 128 + lx, w, op.initial);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float4 val = tile[lx + r] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[lx + r - j] + tile[lx + r + j]) * op.taps[j];
    }
    dst4[rowOff + uint(x)] = val;
}

kernel void gauss3V(uint2 tid [[thread_position_in_threadgroup]],
                    uint2 tgid [[threadgroup_position_in_grid]],
                    device const float4 *src4 [[buffer(0)]],
                    device float *pixels [[buffer(1)]],
                    device float4 *dst4 [[buffer(2)]],
                    constant Params &p [[buffer(3)]],
                    constant Pass &op [[buffer(4)]]) {
    threadgroup float4 tile[16 + 48][16];
    int w = int(p.w), h = int(p.h), r = int(op.radius);
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src4[uint(mirror(by + ly, h)) * p.w + uint(x)];
        for (int k = ly; k < r; k += 16) {
            tile[k][tid.x] = src4[uint(mirror(by + k - r, h)) * p.w + uint(x)];
            tile[k + 16 + r][tid.x] = src4[uint(mirror(by + 16 + k, h)) * p.w + uint(x)];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float4 val = tile[ly + r][tid.x] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[ly + r - j][tid.x] + tile[ly + r + j][tid.x]) * op.taps[j];
    }
    uint idx = uint(y) * p.w + uint(x);
    if (op.combine == 0) {
        dst4[idx] = val;
        return;
    }
    uint i = idx * 3u;
    if (op.combine == 1) {
        pixels[i]     = pixels[i]     * (1.f - op.taps[22]) + val.x * op.taps[22];
        pixels[i + 1] = pixels[i + 1] * (1.f - op.taps[23]) + val.y * op.taps[23];
        pixels[i + 2] = pixels[i + 2] * (1.f - op.taps[24]) + val.z * op.taps[24];
    } else if (op.combine == 2) {
        pixels[i]     += op.taps[22] * .08f * tanh((pixels[i]     - val.x) / .08f);
        pixels[i + 1] += op.taps[23] * .08f * tanh((pixels[i + 1] - val.y) / .08f);
        pixels[i + 2] += op.taps[24] * .08f * tanh((pixels[i + 2] - val.z) / .08f);
    } else if (op.combine == 3) {
        pixels[i]     += val.x * op.taps[22];
        pixels[i + 1] += val.y * op.taps[23];
        pixels[i + 2] += val.z * op.taps[24];
    }
}

inline float loadGauss1H(device const float *pixels, device const float *src1,
                         uint rowOff, int cx, int w, uint initial, uint c) {
    uint idx = rowOff + uint(mirror(cx, w));
    if (initial == 1) return pixels[idx * 3u + c];
    if (initial == 2) return ((device const float4 *)src1)[idx][c];
    return src1[idx];
}

kernel void gauss1H(uint2 tid [[thread_position_in_threadgroup]],
                    uint2 tgid [[threadgroup_position_in_grid]],
                    device const float *pixels [[buffer(0)]],
                    device const float *src1 [[buffer(1)]],
                    device float *dst1 [[buffer(2)]],
                    constant Params &p [[buffer(3)]],
                    constant Pass &op [[buffer(4)]]) {
    threadgroup float tile[128 + 48];
    uint y = tgid.y;
    if (y >= p.h) return;
    int w = int(p.w), r = int(op.radius);
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    uint rowOff = y * p.w;
    uint c = op.channel;
    tile[lx + r] = loadGauss1H(pixels, src1, rowOff, bx + lx, w, op.initial, c);
    if (lx < r) {
        tile[lx] = loadGauss1H(pixels, src1, rowOff, bx + lx - r, w, op.initial, c);
        tile[lx + 128 + r] = loadGauss1H(pixels, src1, rowOff, bx + 128 + lx, w, op.initial, c);
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float val = tile[lx + r] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[lx + r - j] + tile[lx + r + j]) * op.taps[j];
    }
    dst1[rowOff + uint(x)] = val;
}

kernel void gauss1V(uint2 tid [[thread_position_in_threadgroup]],
                    uint2 tgid [[threadgroup_position_in_grid]],
                    device const float *src1 [[buffer(0)]],
                    device float *pixels [[buffer(1)]],
                    device float *dst1 [[buffer(2)]],
                    constant Params &p [[buffer(3)]],
                    constant Pass &op [[buffer(4)]]) {
    threadgroup float tile[16 + 48][16];
    int w = int(p.w), h = int(p.h), r = int(op.radius);
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src1[uint(mirror(by + ly, h)) * p.w + uint(x)];
        for (int k = ly; k < r; k += 16) {
            tile[k][tid.x] = src1[uint(mirror(by + k - r, h)) * p.w + uint(x)];
            tile[k + 16 + r][tid.x] = src1[uint(mirror(by + 16 + k, h)) * p.w + uint(x)];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float val = tile[ly + r][tid.x] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[ly + r - j][tid.x] + tile[ly + r + j][tid.x]) * op.taps[j];
    }
    uint idx = uint(y) * p.w + uint(x);
    if (op.combine == 0) {
        dst1[idx] = val;
        return;
    }
    uint i = idx * 3u + op.channel;
    if (op.combine == 1) pixels[i] = pixels[i] * (1.f - op.amount) + val * op.amount;
    else if (op.combine == 2) pixels[i] += op.amount * .08f * tanh((pixels[i] - val) / .08f);
    else if (op.combine == 3) pixels[i] += val * op.amount;
}

kernel void grainNoiseKernel(uint2 xy [[thread_position_in_grid]],
                             device float4 *dst [[buffer(0)]],
                             constant Params &p [[buffer(1)]],
                             constant Pass &op [[buffer(2)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    ulong fw = op.initial ? ulong(op.initial) : ulong(p.w);
    ulong pos = ulong(op.radius + xy.y) * fw + ulong(op.channel + xy.x);
    dst[xy.y * p.w + xy.x] = noiseAt(pos, p);
}

kernel void grainFilterVKernel(uint2 tid [[thread_position_in_threadgroup]],
                               uint2 tgid [[threadgroup_position_in_grid]],
                               device const float4 *src [[buffer(0)]],
                               device float4 *dst [[buffer(1)]],
                               constant Params &p [[buffer(2)]],
                               constant Pass &op [[buffer(3)]]) {
    threadgroup float4 tile[16 + 48][16];
    int w = int(p.w), h = int(p.h), r = int(op.radius);
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src[uint(mirror(by + ly, h)) * p.w + uint(x)];
        for (int k = ly; k < r; k += 16) {
            tile[k][tid.x] = src[uint(mirror(by + k - r, h)) * p.w + uint(x)];
            tile[k + 16 + r][tid.x] = src[uint(mirror(by + 16 + k, h)) * p.w + uint(x)];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float4 val = tile[ly + r][tid.x] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[ly + r - j][tid.x] + tile[ly + r + j][tid.x]) * op.taps[j];
    }
    dst[uint(y) * p.w + uint(x)] = val;
}

kernel void grainFilterHKernel(uint2 tid [[thread_position_in_threadgroup]],
                               uint2 tgid [[threadgroup_position_in_grid]],
                               device const float4 *src [[buffer(0)]],
                               device float4 *dst [[buffer(1)]],
                               constant Params &p [[buffer(2)]],
                               constant Pass &op [[buffer(3)]]) {
    threadgroup float4 tile[128 + 48];
    uint y = tgid.y;
    if (y >= p.h) return;
    int w = int(p.w), r = int(op.radius);
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    uint rowOff = y * p.w;
    tile[lx + r] = src[rowOff + uint(mirror(bx + lx, w))];
    if (lx < r) {
        tile[lx] = src[rowOff + uint(mirror(bx + lx - r, w))];
        tile[lx + 128 + r] = src[rowOff + uint(mirror(bx + 128 + lx, w))];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float4 val = tile[lx + r] * op.taps[0];
    for (int j = 1; j <= r; ++j) {
        val += (tile[lx + r - j] + tile[lx + r + j]) * op.taps[j];
    }
    dst[rowOff + uint(x)] = val;
}

inline float3 finishEval(float3 d, float4 grainVal, uint applyGrain, constant Params &p,
                         device const float4 *lamp, device const float *paper,
                         device const float4 *view, uint exactFinish) {
    if (applyGrain) {
        float3 inv = float3(p.invFilm[0], p.invFilm[1], p.invFilm[2]);
        float3 v = clamp(d * inv, 0.f, 1.f);
        d += p.gain * (p.common * grainVal.w + p.independent * grainVal.xyz) * sqrt(4.f * v * (1.f - v));
    }
    float s0, s1, s2;
    if (exactFinish) {
        float d0 = min(max(d.x, 0.f), 1.f / p.invFilm[0]);
        float d1 = min(max(d.y, 0.f), 1.f / p.invFilm[1]);
        float d2 = min(max(d.z, 0.f), 1.f / p.invFilm[2]);
        float4 acc = float4(0.f);
        for (uint j = 0; j < 81; j++) {
            float4 dye = lamp[j];
            float t = exp(d0 * dye[0] + d1 * dye[1] + d2 * dye[2]);
            acc += t * lamp[81 + j];
        }
        if (p.lampSize) {
            float q0 = curve(log10(max(acc[0], 1.e-15f)) + p.paperEV, 0, paper);
            float q1 = curve(log10(max(acc[1], 1.e-15f)) + p.paperEV, 1, paper);
            float q2 = curve(log10(max(acc[2], 1.e-15f)) + p.paperEV, 2, paper);
            acc = float4(0.f);
            for (uint j = 0; j < 81; j++) {
                float4 dye = lamp[162 + j];
                float t = exp(q0 * dye[0] + q1 * dye[1] + q2 * dye[2]);
                acc += t * lamp[243 + j];
            }
        }
        s0 = acc[0]; s1 = acc[1]; s2 = acc[2];
    } else {
        float4 v = float4(d.x * p.invFilm[0], d.y * p.invFilm[1], d.z * p.invFilm[2], 0.f);
        if (p.lampSize) {
            v = cube(lamp, p.lampSize, v);
            v.x = curve(v.x + p.paperEV, 0, paper) * p.invPaper[0];
            v.y = curve(v.y + p.paperEV, 1, paper) * p.invPaper[1];
            v.z = curve(v.z + p.paperEV, 2, paper) * p.invPaper[2];
        }
        v = cube(view, p.viewSize, v);
        float x = exp2(v.x), y = exp2(v.y), z = exp2(v.z);
        s0 = x * p.matrix[0] + y * p.matrix[3] + z * p.matrix[6];
        s1 = x * p.matrix[1] + y * p.matrix[4] + z * p.matrix[7];
        s2 = x * p.matrix[2] + y * p.matrix[5] + z * p.matrix[8];
    }
    float l = bound(.2126390059f * s0 + .7151686788f * s1 + .0721923154f * s2);
    float hi = max(s0, max(s1, s2)), lo = min(s0, min(s1, s2));
    float edge = max((hi - l) / max(1.f - l, 1.e-12f), (l - lo) / max(l, 1.e-12f));
    float over = max(0.f, edge - .85f);
    float scale = edge <= .85f ? 1.f : (.85f + .15f * over / (.15f + over)) / edge;
    return float3(bound(l + (s0 - l) * scale),
                  bound(l + (s1 - l) * scale),
                  bound(l + (s2 - l) * scale));
}

struct FinishFlags {
    uint applyGrain;
    uint exactFinish;
    uint cropX, cropY, cropW, cropH;
};

kernel void finishFloatKernel(uint2 xy [[thread_position_in_grid]],
                              device const float *density [[buffer(0)]],
                              device const float4 *grain [[buffer(1)]],
                              device float *dst [[buffer(2)]],
                              constant Params &p [[buffer(3)]],
                              device const float4 *lamp [[buffer(4)]],
                              device const float *paper [[buffer(5)]],
                              device const float4 *view [[buffer(6)]],
                              constant FinishFlags &ff [[buffer(7)]],
                              device atomic_uint *nonFinite [[buffer(8)]]) {
    if (xy.x >= p.w || xy.y >= p.h) return;
    uint idx = xy.y * p.w + xy.x;
    uint i = idx * 3u;
    float3 d = float3(density[i], density[i + 1], density[i + 2]);
    float4 gv = ff.applyGrain ? grain[idx] : float4(0.f);
    float3 out = finishEval(d, gv, ff.applyGrain, p, lamp, paper, view, ff.exactFinish);
    if (!isfinite(out.x) || !isfinite(out.y) || !isfinite(out.z)) {
        atomic_store_explicit(nonFinite, 1u, memory_order_relaxed);
    }
    dst[i] = out.x; dst[i + 1] = out.y; dst[i + 2] = out.z;
}

kernel void finishRGBA16Kernel(uint2 xy [[thread_position_in_grid]],
                               device const float *density [[buffer(0)]],
                               device const float4 *grain [[buffer(1)]],
                               device ushort4 *dst [[buffer(2)]],
                               constant Params &p [[buffer(3)]],
                               device const float4 *lamp [[buffer(4)]],
                               device const float *paper [[buffer(5)]],
                               device const float4 *view [[buffer(6)]],
                               constant FinishFlags &ff [[buffer(7)]],
                               device atomic_uint *nonFinite [[buffer(8)]]) {
    if (xy.x >= ff.cropW || xy.y >= ff.cropH) return;
    uint sx = ff.cropX + xy.x;
    uint sy = ff.cropY + xy.y;
    uint idx = sy * p.w + sx;
    uint i = idx * 3u;
    float3 d = float3(density[i], density[i + 1], density[i + 2]);
    float4 gv = ff.applyGrain ? grain[idx] : float4(0.f);
    float3 out = finishEval(d, gv, ff.applyGrain, p, lamp, paper, view, ff.exactFinish);
    if (!isfinite(out.x) || !isfinite(out.y) || !isfinite(out.z)) {
        atomic_store_explicit(nonFinite, 1u, memory_order_relaxed);
    }
    dst[xy.y * ff.cropW + xy.x] = ushort4(ushort3(rint(clamp(out, 0.f, 1.f) * 65535.f)), 65535u);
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
                    device const ResizeTap *taps [[buffer(4)]],
                    device atomic_uint *nonFinite [[buffer(5)]]) {
    if (xy.x >= rp.dstW || xy.y >= rp.dstH) return;
    ResizeSpan sp = spans[xy.y];
    float3 acc = float3(0.f);
    for (uint k = 0; k < sp.count; k++) {
        ResizeTap t = taps[sp.offset + k];
        acc += mid[uint(t.index) * rp.dstW + xy.x].xyz * t.weight;
    }
    if (!isfinite(acc.x) || !isfinite(acc.y) || !isfinite(acc.z)) {
        atomic_store_explicit(nonFinite, 1u, memory_order_relaxed);
    }
    uint outIdx = (xy.y * rp.dstW + xy.x) * 3u;
    dst[outIdx] = acc.x;
    dst[outIdx+1] = acc.y;
    dst[outIdx+2] = acc.z;
}

kernel void resizeVRGBA16(uint2 xy [[thread_position_in_grid]],
                          device const float4 *mid [[buffer(0)]],
                          device ushort4 *dst [[buffer(1)]],
                          constant ResizeParams &rp [[buffer(2)]],
                          device const ResizeSpan *spans [[buffer(3)]],
                          device const ResizeTap *taps [[buffer(4)]],
                          device atomic_uint *nonFinite [[buffer(5)]]) {
    if (xy.x >= rp.dstW || xy.y >= rp.dstH) return;
    ResizeSpan sp = spans[xy.y];
    float3 acc = float3(0.f);
    for (uint k = 0; k < sp.count; k++) {
        ResizeTap t = taps[sp.offset + k];
        acc += mid[uint(t.index) * rp.dstW + xy.x].xyz * t.weight;
    }
    if (!isfinite(acc.x) || !isfinite(acc.y) || !isfinite(acc.z)) {
        atomic_store_explicit(nonFinite, 1u, memory_order_relaxed);
    }
    dst[xy.y * rp.dstW + xy.x] = ushort4(ushort3(rint(clamp(acc, 0.f, 1.f) * 65535.f)), 65535u);
}
#endif
