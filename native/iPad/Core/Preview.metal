#include <metal_stdlib>
#include "Preview.h"
using namespace metal;

static float3 triplet(constant float *p) { return float3(p[0], p[1], p[2]); }

static ushort4 encodeDisplay(float3 rgb, int outputSpace, float edrHeadroom) {
    if (outputSpace >= 2) {
        float y = max(dot(rgb, float3(0.2289745641f, 0.6917385218f, 0.0792869141f)), 0.0f);
        float low = min3(rgb.x, rgb.y, rgb.z);
        if (low < 0.0f) {
            float sc = y / max(y - low, 1e-12f);
            rgb = y + (rgb - y) * sc;
        }
        rgb = clamp(rgb, float3(0.0f), float3(edrHeadroom));
        float3 r2020 = max(float3(
            0.7538330344f * rgb.x + 0.1985973690f * rgb.y + 0.0475695965f * rgb.z,
            0.0457438490f * rgb.x + 0.9417772199f * rgb.y + 0.0124789312f * rgb.z,
            -0.0012103404f * rgb.x + 0.0176017173f * rgb.y + 0.9836086231f * rgb.z
        ), float3(0.0f));
        float3 n = saturate(r2020 * (203.0f / 10000.0f));
        const float m1 = 2610.0f / 16384.0f;
        const float m2 = 2523.0f / 4096.0f * 128.0f;
        const float c1 = 3424.0f / 4096.0f;
        const float c2 = 2413.0f / 4096.0f * 32.0f;
        const float c3 = 2392.0f / 4096.0f * 32.0f;
        float3 lm = pow(n, float3(m1));
        float3 pq = saturate(pow((c1 + c2 * lm) / (1.0f + c3 * lm), float3(m2)));
        return ushort4(ushort3(rint(pq * 65535.0f)), 65535);
    }
    float3 lw = outputSpace == 1 ? float3(0.2289745641f, 0.6917385218f, 0.0792869141f)
                                 : float3(0.2126390059f, 0.7151686788f, 0.0721923154f);
    float y = saturate(dot(rgb, lw));
    float edge = max((max3(rgb.x, rgb.y, rgb.z)-y) / max(1-y, 1e-12f),
                     (y-min3(rgb.x, rgb.y, rgb.z)) / max(y, 1e-12f));
    if (edge > 0.85f) {
        float x = edge - 0.85f;
        rgb = y + (rgb-y) * ((0.85f + 0.15f*x/(0.15f+x))/edge);
    }
    rgb = saturate(rgb);
    float3 code = select(1.055f*pow(rgb, float3(1.0f/2.4f))-0.055f, 12.92f*rgb, rgb <= 0.0031308f);
    return ushort4(ushort3(rint(code*65535.0f)), 65535);
}

static ushort4 display(float3 value, constant PrintParameters &p) {
    float3 rgb = value.x * triplet(p.matrix) + value.y * triplet(p.matrix+3) + value.z * triplet(p.matrix+6);
    return encodeDisplay(rgb, p.outputSpace, p.edrHeadroom);
}

kernel void neutralPrint(constant PrintParameters &p [[buffer(0)]],
                         device const packed_float3 *src [[buffer(1)]],
                         device ushort4 *out [[buffer(2)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y*p.width + xy.x;
    float3 rgb = max(float3(src[i]), 0.0f) * triplet(p.shift);
    float y = dot(rgb, float3(0.262700212f, 0.6779980715f, 0.0593017165f));
    float a = max(0.0f, y - 0.18f);
    if (y > 0.18f) rgb *= (0.18f + 0.82f*a/(0.82f+a))/y;
    out[i] = display(rgb, p);
}

static inline float natLinearToLstar(float y) {
    y = max(y, 0.0f);
    return y <= 0.00885645168f ? 9.03296296296f * y : 1.16f * pow(y, 1.0f / 3.0f) - 0.16f;
}

static inline float natLstarToLinear(float l) {
    l = max(l, 0.0f);
    if (l <= 0.08f) return l / 9.03296296296f;
    float v = (l + 0.16f) / 1.16f;
    return v * v * v;
}

static inline float natGradation1D(float y, float midContrast, float diffuseWhite) {
    y = max(y, 0.0f);
    const float yMid = 0.18f;
    float yComp = y;
    if (y > yMid) {
        float t = (y - yMid) / (1.0f - yMid);
        const float gp = 1.65f;
        float ratio = (1.0f - yMid) / max(diffuseWhite - yMid, 1e-4f);
        float alpha = pow(ratio, gp) - 1.0f;
        yComp = yMid + (1.0f - yMid) * t / pow(1.0f + alpha * pow(t, gp), 1.0f / gp);
    }
    float l = natLinearToLstar(yComp);
    const float lMid = 0.4949610758f;
    if (midContrast != 0.0f) {
        l = clamp(l + midContrast * (l * (1.0f - l)) * tanh((l - lMid) / 0.25f), 0.0f, 1.0f);
    }
    return natLstarToLinear(l);
}

kernel void naturalPrint(constant PrintParameters &p [[buffer(0)]],
                         device const packed_float3 *src [[buffer(1)]],
                         device ushort4 *out [[buffer(2)]],
                         device const float2 *lut [[buffer(3)]],
                         uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y * p.width + xy.x;
    float3 rgb = max(float3(src[i]), 0.0f) * triplet(p.shift);
    const float3 recW = float3(0.2627002120f, 0.6779980715f, 0.0593017165f);
    float Y = dot(rgb, recW);
    if (Y <= 1e-12f) {
        out[i] = display(float3(0.0f), p);
        return;
    }
    const float cbDen = 1.881399576f;
    const float crDen = 1.474599576f;
    float cbNorm = ((rgb.z - Y) / cbDen) / Y;
    float crNorm = ((rgb.x - Y) / crDen) / Y;

    // 65x65x2 Scaled2DLUT bilinear lookup (Y/Cr first, then X/Cb)
    const int G = 65;
    float sx = float(G - 1) / (p.natParams[1] - p.natParams[0]);
    float sy = float(G - 1) / (p.natParams[3] - p.natParams[2]);
    float fx = clamp((cbNorm - p.natParams[0]) * sx, 0.0f, float(G - 1));
    float fy = clamp((crNorm - p.natParams[2]) * sy, 0.0f, float(G - 1));
    int ix = min(int(fx), G - 2);
    int iy = min(int(fy), G - 2);
    float tx = fx - float(ix);
    float ty = fy - float(iy);
    int baseIdx = iy * G + ix;
    float2 c00 = lut[baseIdx];
    float2 c01 = lut[baseIdx + 1];
    float2 c10 = lut[baseIdx + G];
    float2 c11 = lut[baseIdx + G + 1];
    float2 col0 = mix(c00, c10, ty);
    float2 col1 = mix(c01, c11, ty);
    float2 mapped = mix(col0, col1, tx);

    float desatLimit = p.natParams[4];
    float desatStr = p.natParams[5];
    float wLow = 1.0f;
    if (desatStr > 0.0f && Y < desatLimit) {
        float u = clamp(1.0f - Y / max(desatLimit, 1e-6f), 0.0f, 1.0f);
        wLow = max(1.0f - desatStr * u * u, 0.0f);
    }
    float cb2 = mapped.x * Y * wLow;
    float cr2 = mapped.y * Y * wLow;
    float3 sc = max(float3(
        Y + 1.474599576f * cr2,
        Y - 0.1645531268f * cb2 - 0.5713531268f * cr2,
        Y + 1.881399576f * cb2
    ), 0.0f);

    float yS = dot(sc, recW);
    if (yS <= 1e-12f) {
        out[i] = display(float3(0.0f), p);
        return;
    }
    float midC = p.natParams[6];
    float diffW = p.natParams[7];
    float hiMix = p.natParams[8];
    float3 toned;
    if (p.outputSpace >= 2) {
        float lBase = natLinearToLstar(min(yS, 1.0f));
        float lHdr = clamp(lBase + midC * (lBase * (1.0f - lBase)) * tanh((lBase - 0.4949610758f) / 0.25f), 0.0f, 1.0f);
        float yBase = natLstarToLinear(lHdr);
        float yHdr = yS <= 1.0f ? yBase : (1.0f + 5.0f * (yS - 1.0f) / (5.0f + (yS - 1.0f)));
        toned = sc * (yHdr / yS);
    } else {
        float yT = natGradation1D(yS, midC, diffW);
        float3 lumaToned = sc * (yT / yS);
        if (hiMix > 0.0f && yS > 0.50f) {
            float ht = clamp((yS - 0.50f) / 1.10f, 0.0f, 1.0f);
            float hw = ht * ht * (3.0f - 2.0f * ht) * hiMix;
            float3 perCh = float3(
                natGradation1D(sc.x, midC, diffW),
                natGradation1D(sc.y, midC, diffW),
                natGradation1D(sc.z, midC, diffW)
            );
            toned = mix(lumaToned, perCh, hw);
        } else {
            toned = lumaToned;
        }
    }
    out[i] = display(toned, p);
}

kernel void exposeFilm(constant PrintParameters &p [[buffer(0)]],
                       device const packed_float3 *src [[buffer(1)]],
                       device float4 *field [[buffer(2)]],
                       device const float4 *table [[buffer(3)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y*p.width + xy.x;
    float3 rgb = max(float3(src[i]), 0.0f);
    float power = (rgb.x + rgb.y) + rgb.z;
    float2 pos = rgb.xy * (36.0f / max(1e-30f, power));
    int2 cell = min(int2(pos), 36);
    float2 t = pos - float2(cell);
    device const float4 *base = table + cell.x*38 + cell.y;
    float4 c = base[0], u = base[38], v = base[1];
    field[i] = (c + (u-c)*t.x + (v-c)*t.y - (base[39]+c-u-v)*min(0.0f, 1-t.x-t.y))*power;
}

static int reflectEdge(int i, int length) {
    if (i >= 0 && i < length) return i;
    int j = i % (2*length);
    if (j < 0) j += 2*length;
    return j < length ? j : 2*length-1-j;
}

// Compensated float-float (48-bit significand) accumulation prevents drift
// across high-contrast HDR edges in O(1) sliding-window box blurs.
static inline void twoSumAdd3(thread float3 &hi, thread float3 &lo, float3 v) {
    float3 s = hi + v;
    float3 bb = s - hi;
    float3 err = (hi - (s - bb)) + (v - bb);
    float3 nlo = lo + err;
    float3 r = s + nlo;
    lo = nlo - (r - s);
    hi = r;
}

static inline void twoSumAdd1(thread float &hi, thread float &lo, float v) {
    float s = hi + v;
    float bb = s - hi;
    float err = (hi - (s - bb)) + (v - bb);
    float nlo = lo + err;
    float r = s + nlo;
    lo = nlo - (r - s);
    hi = r;
}

// O(1)-per-pixel chunked sliding-window box blur for wide halation and
// scatter kernels (radius >= 8). Matches CPU double-precision box() to <= 1 LSB.
kernel void boxBlurLine(constant PrintParameters &p [[buffer(0)]],
                        device const float4 *src [[buffer(1)]],
                        device float4 *out [[buffer(2)]],
                        constant OpticalPass &k [[buffer(3)]],
                        uint2 gid [[thread_position_in_grid]]) {
    const int length = k.horizontal ? p.width : p.height;
    const int lines = k.horizontal ? p.height : p.width;
    const int line = k.horizontal ? int(gid.y) : int(gid.x);
    const int chunk = k.horizontal ? int(gid.x) : int(gid.y);
    const int start = chunk * k.chunkLen;
    if (line >= lines || start >= length) return;
    const int end = min(length, start + k.chunkLen);
    const int stride = k.horizontal ? 1 : p.width;
    const int base = k.horizontal ? line * p.width : line;
    const int r = k.radius;
    const float inv = 1.0f / float(2 * r + 1);
    const bool interior = (start >= r) && (end + r <= length);

    if (k.box == 2) {
        const int c = k.channel;
        const float a = k.amount[c];
        float hi = 0.0f, lo = 0.0f;
        if (interior) {
            for (int j = -r; j <= r; j++) {
                twoSumAdd1(hi, lo, src[base + (start + j) * stride][c]);
            }
        } else {
            for (int j = -r; j <= r; j++) {
                twoSumAdd1(hi, lo, src[base + reflectEdge(start + j, length) * stride][c]);
            }
        }
        for (int x = start; x < end; x++) {
            if (x > start) {
                float addV = interior ? src[base + (x + r) * stride][c]
                                      : src[base + reflectEdge(x + r, length) * stride][c];
                float subV = interior ? src[base + (x - r - 1) * stride][c]
                                      : src[base + reflectEdge(x - r - 1, length) * stride][c];
                twoSumAdd1(hi, lo, addV);
                twoSumAdd1(hi, lo, -subV);
            }
            float val = (hi + lo) * inv;
            int outIdx = base + x * stride;
            float4 dst = out[outIdx];
            if (k.blend) {
                float old = dst[c];
                val = k.blend == 2 ? old + a * 0.08f * tanh((old - val) / 0.08f)
                    : (k.blend == 3 ? old + val * a : old * (1.0f - a) + val * a);
            }
            dst[c] = val;
            out[outIdx] = dst;
        }
        return;
    }

    const float3 a = triplet(k.amount);
    float3 hi = float3(0.0f), lo = float3(0.0f);
    if (interior) {
        for (int j = -r; j <= r; j++) {
            twoSumAdd3(hi, lo, src[base + (start + j) * stride].xyz);
        }
    } else {
        for (int j = -r; j <= r; j++) {
            twoSumAdd3(hi, lo, src[base + reflectEdge(start + j, length) * stride].xyz);
        }
    }
    for (int x = start; x < end; x++) {
        if (x > start) {
            float3 addV = interior ? src[base + (x + r) * stride].xyz
                                   : src[base + reflectEdge(x + r, length) * stride].xyz;
            float3 subV = interior ? src[base + (x - r - 1) * stride].xyz
                                   : src[base + reflectEdge(x - r - 1, length) * stride].xyz;
            twoSumAdd3(hi, lo, addV);
            twoSumAdd3(hi, lo, -subV);
        }
        float3 val = (hi + lo) * inv;
        int outIdx = base + x * stride;
        if (k.blend) {
            float3 old = out[outIdx].xyz;
            val = k.blend == 2 ? old + a * 0.08f * tanh((old - val) / 0.08f)
                : (k.blend == 3 ? old + val * a : old * (1.0f - a) + val * a);
        }
        out[outIdx] = float4(val, 0.0f);
    }
}

// All three emulsion layers in one separable pass. The final direction
// mixes the result back into the original plane, once per output pixel.
kernel void scatterLight(constant PrintParameters &p [[buffer(0)]],
                         device const float4 *src [[buffer(1)]], device float4 *out [[buffer(2)]],
                         constant OpticalPass &k [[buffer(3)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    int i = int(xy.y)*p.width + int(xy.x);
    if (k.blend == 4) {
        out[i] = float4(max(float3(0.0f), out[i].xyz) * triplet(k.amount), 0.0f);
        return;
    }
    int stride = k.horizontal ? 1 : p.width;
    int n = k.horizontal ? p.width : p.height;
    int x = k.horizontal ? int(xy.x) : int(xy.y);
    if (k.box == 2) {
        int c = k.channel;
        float sum = src[i][c];
        if (x >= k.radius && x + k.radius < n) {
            for (int j=1; j<=k.radius; j++) {
                sum += src[i - j*stride][c] + src[i + j*stride][c];
            }
        } else {
            int base = i - x*stride;
            for (int j=1; j<=k.radius; j++) {
                sum += src[base + reflectEdge(x-j, n)*stride][c] + src[base + reflectEdge(x+j, n)*stride][c];
            }
        }
        sum /= float(2*k.radius+1);
        float4 dst = out[i];
        if (k.blend) {
            float a = k.amount[c], old = dst[c];
            sum = k.blend == 2 ? old + a*0.08f*tanh((old-sum)/0.08f)
                : (k.blend == 3 ? old + sum*a : old*(1-a) + sum*a);
        }
        dst[c] = sum;
        out[i] = dst;
        return;
    }
    float3 sum = src[i].xyz;
    if (k.box == 1) {
        if (x >= k.radius && x + k.radius < n) {
            for (int j=1; j<=k.radius; j++) {
                sum += src[i - j*stride].xyz + src[i + j*stride].xyz;
            }
        } else {
            int base = i - x*stride;
            for (int j=1; j<=k.radius; j++) {
                sum += src[base + reflectEdge(x-j, n)*stride].xyz + src[base + reflectEdge(x+j, n)*stride].xyz;
            }
        }
        sum /= float(2*k.radius+1);
    } else {
        sum *= triplet(k.weights[0]);
        if (x >= k.radius && x + k.radius < n) {
            for (int j=1; j<=k.radius; j++) {
                sum += (src[i - j*stride].xyz + src[i + j*stride].xyz) * triplet(k.weights[j]);
            }
        } else {
            int base = i - x*stride;
            for (int j=1; j<=k.radius; j++) {
                sum += (src[base + reflectEdge(x-j, n)*stride].xyz + src[base + reflectEdge(x+j, n)*stride].xyz) * triplet(k.weights[j]);
            }
        }
    }
    if (k.blend) {
        float3 a = triplet(k.amount), old = out[i].xyz;
        sum = k.blend == 2 ? old + a*0.08f*tanh((old-sum)/0.08f)
            : (k.blend == 3 ? old + sum*a : old*(1-a) + sum*a);
    }
    out[i] = float4(sum, 0);
}

static float curve(float x, int c, device const float *profile) {
    float q = saturate((x+3.0f)*(1.0f/7.0f))*16384.0f;
    int i = min(int(q),16383);
    device const float *v = profile + c*16385 + i;
    return v[0]+(v[1]-v[0])*(q-i);
}

static float3 develop(float3 x, device const float *profile) {
    return float3(curve(x.x,0,profile),curve(x.y,1,profile),curve(x.z,2,profile));
}

kernel void developFilm(constant PrintParameters &p [[buffer(0)]],
                        device const float4 *field [[buffer(1)]], device float4 *out [[buffer(2)]],
                        device const float *profile [[buffer(3)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y*p.width + xy.x;
    float3 x = log10(max(field[i].xyz*(1.0f/0.18f), 1e-12f));
    if (p.useAsymDir) {
        float3 s = triplet(p.shift);
        float3 h = x + s;
        float act0 = curve(h.x, 0, profile);
        float act1 = curve(h.y, 1, profile);
        float act2 = curve(h.z, 2, profile);
        float d0 = 0.0f, d1 = 0.0f, d2 = 0.0f;
        if (p.dirK[1] != 0.0f) d0 += p.dirK[1] * (curve(h.x + (s.y - s.x), 1, profile) - act1);
        if (p.dirK[2] != 0.0f) d0 += p.dirK[2] * (curve(h.x + (s.z - s.x), 2, profile) - act2);
        if (p.dirK[3] != 0.0f) d1 += p.dirK[3] * (curve(h.y + (s.x - s.y), 0, profile) - act0);
        if (p.dirK[5] != 0.0f) d1 += p.dirK[5] * (curve(h.y + (s.z - s.y), 2, profile) - act2);
        if (p.dirK[6] != 0.0f) d2 += p.dirK[6] * (curve(h.z + (s.x - s.z), 0, profile) - act0);
        if (p.dirK[7] != 0.0f) d2 += p.dirK[7] * (curve(h.z + (s.y - s.z), 1, profile) - act1);
        out[i] = float4(curve(h.x + d0, 0, profile), curve(h.y + d1, 1, profile), curve(h.z + d2, 2, profile), 0.0f);
        return;
    }
    float avg = (x.x+x.y+x.z)/3.0f;
    float3 h = x + triplet(p.shift) + p.strength*0.7f*tanh((x-avg)/0.7f);
    out[i] = float4(develop(h,profile), 0);
}

// Philox4x64-10 matching fast_kernel.cpp in global full-frame coordinates.
static ulong productHigh(ulong x, ulong y) {
    ulong a = x >> 32, b = uint(x), c = y >> 32, d = uint(y);
    ulong mid = a*d + ((b*d) >> 32);
    return a*c + (mid >> 32) + ((b*c + uint(mid)) >> 32);
}

static float uniformWord(ulong x) {
    return (float(uint(x >> 40)) + 0.5f) * (1.0f / 16777216.0f);
}

static float4 philox4(ulong pos, ulong k0, ulong k1) {
    ulong a = pos + 1, b = 0, c = 0, d = 0;
    const ulong ma = 0xD2E7470EE14C6C93ul, mc = 0xCA5A826395121157ul;
    for (int j = 0; j < 10; j++) {
        ulong nextA = productHigh(c, mc) ^ b ^ k0;
        ulong nextC = productHigh(a, ma) ^ d ^ k1;
        b = c * mc; d = a * ma; a = nextA; c = nextC;
        k0 += 0x9E3779B97F4A7C15ul; k1 += 0xBB67AE8584CAA73Bul;
    }
    float r = sqrt(-2.0f * log(uniformWord(a))), t = 6.283185307179586f * uniformWord(b);
    float s = sqrt(-2.0f * log(uniformWord(c))), u = 6.283185307179586f * uniformWord(d);
    return float4(r*cos(t), r*sin(t), s*cos(u), s*sin(u));
}

kernel void grainNoise(constant PrintParameters &p [[buffer(0)]],
                       device float4 *out [[buffer(2)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    ulong fw = p.fullWidth ? ulong(p.fullWidth) : ulong(p.width);
    ulong pos = ulong(p.originY + xy.y) * fw + ulong(p.originX + xy.x);
    ulong k0 = (ulong(p.keys[1]) << 32) | ulong(p.keys[0]);
    ulong k1 = (ulong(p.keys[3]) << 32) | ulong(p.keys[2]);
    out[xy.y * p.width + xy.x] = philox4(pos, k0, k1);
}

kernel void grainNoiseCoarse(constant PrintParameters &p [[buffer(0)]],
                             device float4 *out [[buffer(2)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    ulong fw = p.fullWidth ? ulong(p.fullWidth) : ulong(p.width);
    ulong pos = ulong(p.originY + xy.y) * fw + ulong(p.originX + xy.x);
    ulong k0 = (ulong(p.coarseKeys[1]) << 32) | ulong(p.coarseKeys[0]);
    ulong k1 = (ulong(p.coarseKeys[3]) << 32) | ulong(p.coarseKeys[2]);
    out[xy.y * p.width + xy.x] = philox4(pos, k0, k1);
}

kernel void grainFilter(constant PrintParameters &p [[buffer(0)]],
                        device const float4 *src [[buffer(1)]], device float4 *out [[buffer(2)]],
                        constant GrainPass &g [[buffer(3)]], constant float *taps [[buffer(4)]],
                        uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    int i = int(xy.y) * p.width + int(xy.x);
    int stride = g.horizontal ? 1 : p.width;
    int n = g.horizontal ? p.width : p.height;
    int x = g.horizontal ? int(xy.x) : int(xy.y);
    float4 val = src[i] * taps[0];
    if (x >= g.radius && x + g.radius < n) {
        for (int j = 1; j <= g.radius; j++) {
            val += (src[i - j*stride] + src[i + j*stride]) * taps[j];
        }
    } else {
        int base = i - x*stride;
        for (int j = 1; j <= g.radius; j++) {
            val += (src[base + reflectEdge(x-j, n)*stride] + src[base + reflectEdge(x+j, n)*stride]) * taps[j];
        }
    }
    if (g.horizontal) {
        float sh = g.coarse ? p.tpShC : p.common;
        float ind = g.coarse ? p.tpInC : p.independent;
        float3 combined = val.w * sh + val.xyz * ind;
        out[i] = float4(combined, 0.0f);
    } else {
        out[i] = val;
    }
}

// Match fast_kernel's order of interpolation with full floating-point
// weights. Texture samplers can quantize the fractions between LUT cells.
static float3 tri(device const float4 *cells, int n, float3 d) {
    float3 pos = saturate(d)*float(n-1);
    int3 cell = min(int3(pos),n-2);
    float3 t = pos - float3(cell);
    device const float4 *v = cells+(cell.x*n+cell.y)*n+cell.z;
    device const float4 *u = v+n*n;
    float4 a = mix(mix(v[0],v[1],t.z),mix(v[n],v[n+1],t.z),t.y);
    float4 b = mix(mix(u[0],u[1],t.z),mix(u[n],u[n+1],t.z),t.y);
    return mix(a,b,t.x).xyz;
}

static float3 applyGrainDensity(float3 d, float3 inv, float3 zf, float3 zc, constant PrintParameters &p) {
    if (p.useTwoPopGrain) {
        float3 pf = saturate(d * inv);
        float3 env = sqrt(4.0f * pf * (1.0f - pf));
        float3 u = saturate((pf - triplet(p.tpPLo)) * triplet(p.tpInvSpan));
        float3 fFine = u * u * (3.0f - 2.0f * u);
        fFine.z *= fFine.z;
        float3 zcUnit = zc * p.tpInvPixC;
        float3 skew = p.tpSkewMax * (1.0f - fFine);
        float3 zcSkew = (zcUnit + skew * (zcUnit * zcUnit - 1.0f)) / sqrt(1.0f + 2.0f * skew * skew);
        float3 zcFinal = zcSkew * p.tpPixRmsC;
        float3 mixed = sqrt(fFine) * zf + sqrt(1.0f - fFine) * zcFinal;
        return d + triplet(p.tpAmp) * env * mixed;
    }
    float3 v = saturate(d * inv);
    return d + p.grain * zf * sqrt(4.0f * v * (1.0f - v));
}

static float evalEnlargerBurnEV(uint2 xy, constant PrintParameters &p) {
    if (!p.burnActive) return 0.0f;
    float fw = float(p.fullWidth ? p.fullWidth : uint(p.width));
    float fh = float(p.fullHeight ? p.fullHeight : uint(p.height));
    float u = (float(p.originX + xy.x) + 0.5f) / fw;
    float v = (float(p.originY + xy.y) + 0.5f) / fh;
    float total = 0.0f;
    float gradEV = p.burn[0];
    if (fabs(gradEV) > 1.0e-6f) {
        float ang = p.burn[3] * (3.14159265358979323846f / 180.0f);
        float t = (v - 0.5f) * cos(ang) - (u - 0.5f) * sin(ang) + 0.5f;
        float f = max(p.burn[2], 1.0e-4f);
        float y0 = p.burn[1] - 0.5f * f;
        float s = saturate((t - y0) / f);
        total += gradEV * (0.5f * (1.0f + cos(3.14159265358979323846f * s)));
    }
    float radEV = p.burn[4];
    if (fabs(radEV) > 1.0e-6f) {
        float dx = u - p.burn[5], dy = v - p.burn[6];
        float r = sqrt(dx * dx + dy * dy);
        float f = max(p.burn[8], 1.0e-4f);
        float r0 = p.burn[7] - 0.5f * f;
        float s = saturate((r - r0) / f);
        float mr = 0.5f * (1.0f + cos(3.14159265358979323846f * s));
        if (p.burn[9] > 0.5f) mr = 1.0f - mr;
        total += radEV * mr;
    }
    return total;
}

kernel void finishPrint(constant PrintParameters &p [[buffer(0)]],
                        device const float4 *density [[buffer(1)]], device ushort4 *out [[buffer(2)]],
                        device const float4 *noise [[buffer(3)]],
                        device const float4 *light [[buffer(4)]], device const float *paper [[buffer(5)]],
                        device const float4 *view [[buffer(6)]],
                        device const float4 *noiseCoarse [[buffer(8)]],
                        uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y*p.width + xy.x;
    float3 d = density[i].xyz;
    float3 inv = triplet(p.film);
    if (p.grain != 0) {
        d = applyGrainDensity(d, inv, noise[i].xyz, noiseCoarse[i].xyz, p);
    }
    float3 a = d*inv;
    if (p.paper) {
        float localEV = p.paperEV + 0.3010299956639812f * evalEnlargerBurnEV(xy, p);
        a = develop(tri(light,33,a)+localEV,paper)*triplet(p.support);
    }
    out[i] = display(exp2(tri(view,p.grid,a)),p);
}

static float scanSmoothstep(float e0, float e1, float x) {
    float span = e1 - e0;
    float t = span > 1.0e-6f ? saturate((x - e0) / span) : (x >= e1 ? 1.0f : 0.0f);
    return t * t * (3.0f - 2.0f * t);
}

static float3 scanBalance(float3 s, float w, float t) {
    if (w == 0.0f && t == 0.0f) return s;
    float kr = exp2(0.5f * w + 0.35f * t);
    float kg = exp2(-0.65f * t);
    float kb = exp2(-0.5f * w + 0.35f * t);
    float lw = max(0.2126390059f * kr + 0.7151686788f * kg + 0.0721923154f * kb, 1.0e-12f);
    float3 gains = float3(kr, kg, kb) / lw;
    float y0 = dot(s, float3(0.2126390059f, 0.7151686788f, 0.0721923154f));
    float3 n = s * gains;
    float y1 = dot(n, float3(0.2126390059f, 0.7151686788f, 0.0721923154f));
    if (y0 > 1.0e-6f && y1 > 1.0e-6f) {
        n *= clamp(y0 / y1, 0.5f, 2.0f);
    }
    return n;
}

static ushort4 displayScan(float3 value, constant PrintParameters &p, constant ScanParameters &sp) {
    float3 s = value.x * triplet(p.matrix) + value.y * triplet(p.matrix + 3) + value.z * triplet(p.matrix + 6);
    float exposure = sp.taps[0];
    float midtones = sp.taps[1];
    float contrast = sp.taps[2];
    float shadows = sp.taps[3];
    float highlights = sp.taps[4];
    float blackClip = sp.taps[5];
    float whiteClip = sp.taps[6];
    float blacks = sp.taps[7];
    float whites = sp.taps[8];
    float shadowRoll = sp.taps[9];
    float highlightRoll = sp.taps[10];
    float warmth = sp.taps[11];
    float tint = sp.taps[12];
    float saturation = sp.taps[13];
    float shW = sp.taps[14], shT = sp.taps[15];
    float midW = sp.taps[16], midT = sp.taps[17];
    float hiW = sp.taps[18], hiT = sp.taps[19];
    float shEnd = sp.taps[20], hiStart = sp.taps[21], feather = sp.taps[22];

    if (exposure != 0.0f) {
        s *= exp2(exposure);
    }
    s = scanBalance(s, warmth, tint);

    bool hasTone = (midtones != 0.0f || contrast != 0.0f || shadows != 0.0f || highlights != 0.0f
                    || blackClip != 0.0f || whiteClip != 100.0f || blacks != 0.0f || whites != 100.0f
                    || shadowRoll != 0.0f || highlightRoll != 0.0f);
    if (hasTone) {
        float y = dot(s, float3(0.2126390059f, 0.7151686788f, 0.0721923154f));
        float y0 = max(y, 0.0f);
        float u = y0;
        if (blackClip > 0.0f || whiteClip != 100.0f) {
            float bIn = blackClip * 0.01f;
            float wIn = whiteClip * 0.01f;
            u = saturate((u - bIn) / max(wIn - bIn, 0.05f));
        }
        if (midtones != 0.0f) {
            float gm = exp2(-midtones * 0.01f);
            u = u <= 0.0f ? 0.0f : (u <= 1.0f ? pow(u, gm) : (1.0f + gm * (u - 1.0f)));
        }
        if (contrast != 0.0f) {
            float pivot = 0.18f;
            float alpha = exp2(contrast * 0.01f);
            if (u <= 0.0f) u = 0.0f;
            else if (u <= pivot) u = pivot * pow(u / pivot, alpha);
            else if (u < 1.0f) u = 1.0f - (1.0f - pivot) * pow((1.0f - u) / (1.0f - pivot), alpha);
            else if (u == 1.0f) u = 1.0f;
            else u = 1.0f + (u - 1.0f) * min(1.0f, 1.0f / alpha);
        }
        if (shadows != 0.0f || highlights != 0.0f) {
            float sn = shadows * 0.01f, hn = highlights * 0.01f;
            if (u <= 1.0f) {
                float t = sqrt(max(u, 0.0f));
                if (sn != 0.0f) {
                    float ks = sn >= 0.0f ? 1.60f * sn : 0.82f * sn;
                    float om = 1.0f - t;
                    float om2 = om * om;
                    t = saturate(t + ks * t * om2 * om2);
                }
                if (hn != 0.0f) {
                    float kh = hn >= 0.0f ? 0.82f * hn : 1.60f * hn;
                    float t2 = t * t;
                    t = saturate(t + kh * (1.0f - t) * t2 * t2);
                }
                u = t * t;
            } else if (hn < 0.0f) {
                u = 1.0f + (u - 1.0f) * (1.0f + 0.5f * hn);
            }
        }
        if (shadowRoll > 0.0f) {
            float as = shadowRoll * 0.01f;
            float qs = 0.35f * as;
            if (u > 0.0f && u < qs) {
                float t = u / qs;
                float m0 = 1.0f - 0.65f * as;
                u = qs * t * (m0 + (1.0f - m0) * t * (2.0f - t));
            }
        }
        if (highlightRoll > 0.0f) {
            float ah = highlightRoll * 0.01f;
            float qh = 1.0f - 0.45f * ah;
            if (u > qh) {
                float x = (u - qh) / max(1.0f - qh, 1.0e-6f);
                u = qh + (1.0f - qh) * (x / (1.0f + ah * x));
            }
        }
        float bOut = blacks * 0.01f;
        float wOut = whites * 0.01f;
        float yOut = (blacks > 0.0f || whites < 100.0f) ? (bOut + (wOut - bOut) * min(u, 1.0f)) : u;
        float yNet = max(yOut - bOut, 0.0f);
        if (y0 > 1.0e-6f) {
            float ratio = yNet / y0;
            float sc = ratio <= 1.5f ? ratio : (1.5f + (ratio - 1.5f) / (1.0f + 0.35f * (ratio - 1.5f)));
            s = yOut + (s - y) * sc;
        } else {
            s = float3(yOut);
        }
    }
    if (shW != 0.0f || shT != 0.0f || midW != 0.0f || midT != 0.0f || hiW != 0.0f || hiT != 0.0f) {
        float yTone = dot(s, float3(0.2126390059f, 0.7151686788f, 0.0721923154f));
        float t = sqrt(saturate(yTone));
        float wSh = 1.0f - scanSmoothstep(shEnd - feather, shEnd + feather, t);
        float wHi = scanSmoothstep(hiStart - feather, hiStart + feather, t);
        float sum = wSh + wHi;
        float wMid = 0.0f;
        if (sum > 1.0f) { wSh /= sum; wHi /= sum; } else { wMid = 1.0f - sum; }
        s = scanBalance(s, wSh * shW + wMid * midW + wHi * hiW, wSh * shT + wMid * midT + wHi * hiT);
    }
    if (saturation != 100.0f) {
        float3 lw = p.outputSpace >= 1 ? float3(0.2289745641f, 0.6917385218f, 0.0792869141f)
                                       : float3(0.2126390059f, 0.7151686788f, 0.0721923154f);
        float y = dot(s, lw);
        s = y + (s - y) * (saturation * 0.01f);
    }
    return encodeDisplay(s, p.outputSpace, p.edrHeadroom);
}

kernel void finishPrintScan(constant PrintParameters &p [[buffer(0)]],
                            device const float4 *density [[buffer(1)]], device ushort4 *out [[buffer(2)]],
                            device const float4 *noise [[buffer(3)]],
                            device const float4 *light [[buffer(4)]], device const float *paper [[buffer(5)]],
                            device const float4 *view [[buffer(6)]],
                            constant ScanParameters &sp [[buffer(7)]],
                            device const float4 *noiseCoarse [[buffer(8)]],
                            uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y * p.width + xy.x;
    float3 d = density[i].xyz;
    float3 inv = triplet(p.film);
    if (p.grain != 0) {
        d = applyGrainDensity(d, inv, noise[i].xyz, noiseCoarse[i].xyz, p);
    }
    float3 a = d * inv;
    if (p.paper) {
        float localEV = p.paperEV + 0.3010299956639812f * evalEnlargerBurnEV(xy, p);
        a = develop(tri(light, 33, a) + localEV, paper) * triplet(p.support);
    }
    out[i] = displayScan(exp2(tri(view, p.grid, a)), p, sp);
}

kernel void copyPackedToFloat4(constant PrintParameters &p [[buffer(0)]],
                               device const packed_float3 *src [[buffer(1)]],
                               device float4 *out [[buffer(2)]],
                               uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y * p.width + xy.x;
    out[i] = float4(max(float3(src[i]), 0.0f), 0.0f);
}

kernel void mfGlassBlend(constant PrintParameters &p [[buffer(0)]],
                         device const packed_float3 *src [[buffer(1)]],
                         device packed_float3 *out [[buffer(2)]],
                         device const float4 *sbBuf [[buffer(3)]],
                         device const float4 *vgBuf [[buffer(4)]],
                         device const packed_float3 *extVg [[buffer(5)]],
                         constant GlassPass &g [[buffer(6)]],
                         uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y * p.width + xy.x;
    float3 base = max(float3(src[i]), 0.0f);
    float3 sb = sbBuf[i].xyz;
    float3 vg;
    if (g.useExternalVg) {
        float sx = float(g.vgW) / float(max(g.fullW, 1));
        float sy = float(g.vgH) / float(max(g.fullH, 1));
        float fx = (float(g.originX + int(xy.x)) + 0.5f) * sx - 0.5f;
        float fy = (float(g.originY + int(xy.y)) + 0.5f) * sy - 0.5f;
        int x0 = clamp(int(floor(fx)), 0, g.vgW - 1);
        int y0 = clamp(int(floor(fy)), 0, g.vgH - 1);
        int x1 = min(x0 + 1, g.vgW - 1);
        int y1 = min(y0 + 1, g.vgH - 1);
        float wx = saturate(fx - float(x0));
        float wy = saturate(fy - float(y0));
        float3 v00 = float3(extVg[y0 * g.vgW + x0]);
        float3 v10 = float3(extVg[y0 * g.vgW + x1]);
        float3 v01 = float3(extVg[y1 * g.vgW + x0]);
        float3 v11 = float3(extVg[y1 * g.vgW + x1]);
        vg = mix(mix(v00, v10, wx), mix(v01, v11, wx), wy);
    } else {
        vg = vgBuf[i].xyz;
    }
    out[i] = packed_float3(g.keep * base + g.sb * sb + g.vg * vg);
}

kernel void chemicalAcutance(constant PrintParameters &p [[buffer(0)]],
                             device float4 *density [[buffer(1)]],
                             device const float4 *innerBuf [[buffer(2)]],
                             device const float4 *outerBuf [[buffer(3)]],
                             constant AcutancePass &a [[buffer(4)]],
                             uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y * p.width + xy.x;
    float3 d = density[i].xyz;
    float3 shift = innerBuf[i].xyz - outerBuf[i].xyz;
    float3 k = float3(a.k[0], a.k[1], a.k[2]);
    density[i] = float4(d + k * a.knee * tanh(shift * a.invKnee), 0.0f);
}
