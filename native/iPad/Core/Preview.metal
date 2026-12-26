#include <metal_stdlib>
#include "Preview.h"
using namespace metal;

static float3 triplet(constant float *p) { return float3(p[0], p[1], p[2]); }

static ushort4 display(float3 value, constant PrintParameters &p) {
    float3 rgb = value.x * triplet(p.matrix) + value.y * triplet(p.matrix+3) + value.z * triplet(p.matrix+6);
    float y = saturate(dot(rgb, float3(0.2126390059f, 0.7151686788f, 0.0721923154f)));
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

kernel void grainNoise(constant PrintParameters &p [[buffer(0)]],
                       device float4 *out [[buffer(2)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    ulong fw = p.fullWidth ? ulong(p.fullWidth) : ulong(p.width);
    ulong pos = ulong(p.originY + xy.y) * fw + ulong(p.originX + xy.x);
    ulong k0 = (ulong(p.keys[1]) << 32) | ulong(p.keys[0]);
    ulong k1 = (ulong(p.keys[3]) << 32) | ulong(p.keys[2]);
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
    out[xy.y * p.width + xy.x] = float4(r*cos(t), r*sin(t), s*cos(u), s*sin(u));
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
        float3 combined = val.w * p.common + val.xyz * p.independent;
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

kernel void finishPrint(constant PrintParameters &p [[buffer(0)]],
                        device const float4 *density [[buffer(1)]], device ushort4 *out [[buffer(2)]],
                        device const float4 *noise [[buffer(3)]],
                        device const float4 *light [[buffer(4)]], device const float *paper [[buffer(5)]],
                        device const float4 *view [[buffer(6)]], uint2 xy [[thread_position_in_grid]]) {
    if (int(xy.x) >= p.width || int(xy.y) >= p.height) return;
    uint i = xy.y*p.width + xy.x;
    float3 d = density[i].xyz;
    float3 inv = triplet(p.film);
    if (p.grain != 0) {
        float3 v = saturate(d * inv);
        d += p.grain * noise[i].xyz * sqrt(4.0f*v*(1.0f-v));
    }
    float3 a = d*inv;
    if (p.paper) a = develop(tri(light,33,a)+p.paperEV,paper)*triplet(p.support);
    out[i] = display(exp2(tri(view,p.grid,a)),p);
}
