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

// All three emulsion layers in one separable pass (fallback + blend==4 normalize).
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

// --- Threadgroup SRAM-tiled 3-channel Gaussian (radius <= 24) ---
kernel void scatterGaussV(uint2 tid [[thread_position_in_threadgroup]],
                          uint2 tgid [[threadgroup_position_in_grid]],
                          constant PrintParameters &p [[buffer(0)]],
                          device const float4 *src [[buffer(1)]],
                          device float4 *out [[buffer(2)]],
                          constant OpticalPass &k [[buffer(3)]]) {
    threadgroup float4 tile[16 + 48][16];
    int w = p.width, h = p.height, r = k.radius;
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src[reflectEdge(by + ly, h) * w + x];
        for (int j = ly; j < r; j += 16) {
            tile[j][tid.x] = src[reflectEdge(by + j - r, h) * w + x];
            tile[j + 16 + r][tid.x] = src[reflectEdge(by + 16 + j, h) * w + x];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float3 sum = tile[ly + r][tid.x].xyz * triplet(k.weights[0]);
    for (int j = 1; j <= r; j++) {
        sum += (tile[ly + r - j][tid.x].xyz + tile[ly + r + j][tid.x].xyz) * triplet(k.weights[j]);
    }
    int idx = y * w + x;
    if (k.blend) {
        float3 a = triplet(k.amount), old = out[idx].xyz;
        sum = k.blend == 2 ? old + a * 0.08f * tanh((old - sum) / 0.08f)
            : (k.blend == 3 ? old + sum * a : old * (1.f - a) + sum * a);
    }
    out[idx] = float4(sum, 0.f);
}

kernel void scatterGaussH(uint2 tid [[thread_position_in_threadgroup]],
                          uint2 tgid [[threadgroup_position_in_grid]],
                          constant PrintParameters &p [[buffer(0)]],
                          device const float4 *src [[buffer(1)]],
                          device float4 *out [[buffer(2)]],
                          constant OpticalPass &k [[buffer(3)]]) {
    threadgroup float4 tile[128 + 48];
    int y = int(tgid.y);
    if (y >= p.height) return;
    int w = p.width, r = k.radius;
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    int rowOff = y * w;
    tile[lx + r] = src[rowOff + reflectEdge(bx + lx, w)];
    if (lx < r) {
        tile[lx] = src[rowOff + reflectEdge(bx + lx - r, w)];
        tile[lx + 128 + r] = src[rowOff + reflectEdge(bx + 128 + lx, w)];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float3 sum = tile[lx + r].xyz * triplet(k.weights[0]);
    for (int j = 1; j <= r; j++) {
        sum += (tile[lx + r - j].xyz + tile[lx + r + j].xyz) * triplet(k.weights[j]);
    }
    int idx = rowOff + x;
    if (k.blend) {
        float3 a = triplet(k.amount), old = out[idx].xyz;
        sum = k.blend == 2 ? old + a * 0.08f * tanh((old - sum) / 0.08f)
            : (k.blend == 3 ? old + sum * a : old * (1.f - a) + sum * a);
    }
    out[idx] = float4(sum, 0.f);
}

// --- O(1) TwoSum compensated vertical box blur + 16x16 coalesced transpose ---
static inline void df_add3(thread float3 &hi, thread float3 &lo, float3 v) {
    float3 s = hi + v;
    float3 bb = s - hi;
    float3 e = (hi - (s - bb)) + (v - bb);
    lo += e;
    float3 t = s + lo;
    lo = (s - t) + lo;
    hi = t;
}

static inline void df_add1(thread float &hi, thread float &lo, float v) {
    float s = hi + v;
    float bb = s - hi;
    float e = (hi - (s - bb)) + (v - bb);
    lo += e;
    float t = s + lo;
    lo = (s - t) + lo;
    hi = t;
}

kernel void boxChunk3V(uint2 gid [[thread_position_in_grid]],
                       device const float4 *src [[buffer(1)]],
                       device float4 *dst [[buffer(2)]],
                       constant PadBoxPass &bp [[buffer(3)]]) {
    uint x = gid.x;
    uint y0 = gid.y * bp.chunk;
    if (x >= bp.w || y0 >= bp.h) return;
    int h = int(bp.h), w = int(bp.w), r = int(bp.radius);
    uint y1 = min(bp.h, y0 + bp.chunk);
    uint safeLo = min(y1, uint(r + 1));
    uint safeHi = (h > r) ? min(y1, uint(h - r)) : y0;
    float3 hi = float3(0.f), lo = float3(0.f);
    for (int j = -r; j <= r; ++j) {
        df_add3(hi, lo, src[uint(reflectEdge(int(y0) + j, h) * w + int(x))].xyz);
    }
    dst[y0 * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
    uint y = y0 + 1;
    for (; y < safeLo; ++y) {
        df_add3(hi, lo, src[uint(reflectEdge(int(y) + r, h) * w + int(x))].xyz);
        df_add3(hi, lo, -src[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))].xyz);
        dst[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
    }
    for (; y < safeHi; ++y) {
        df_add3(hi, lo, src[uint(int(y) + r) * bp.w + x].xyz);
        df_add3(hi, lo, -src[uint(int(y) - r - 1) * bp.w + x].xyz);
        dst[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
    }
    for (; y < y1; ++y) {
        df_add3(hi, lo, src[uint(reflectEdge(int(y) + r, h) * w + int(x))].xyz);
        df_add3(hi, lo, -src[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))].xyz);
        dst[y * bp.w + x] = float4((hi + lo) * bp.invWidth, 0.f);
    }
}

kernel void boxChunk1V(uint2 gid [[thread_position_in_grid]],
                       device const float *src [[buffer(1)]],
                       device float *dst [[buffer(2)]],
                       constant PadBoxPass &bp [[buffer(3)]]) {
    uint x = gid.x;
    uint y0 = gid.y * bp.chunk;
    if (x >= bp.w || y0 >= bp.h) return;
    int h = int(bp.h), w = int(bp.w), r = int(bp.radius);
    uint y1 = min(bp.h, y0 + bp.chunk);
    uint safeLo = min(y1, uint(r + 1));
    uint safeHi = (h > r) ? min(y1, uint(h - r)) : y0;
    float hi = 0.f, lo = 0.f;
    if (bp.channel < 4u) {
        // First pass reads from float4 field channel
        device const float4 *src4 = (device const float4 *)src;
        uint c = bp.channel;
        for (int j = -r; j <= r; ++j) {
            df_add1(hi, lo, src4[uint(reflectEdge(int(y0) + j, h) * w + int(x))][c]);
        }
        dst[y0 * bp.w + x] = (hi + lo) * bp.invWidth;
        uint y = y0 + 1;
        for (; y < safeLo; ++y) {
            df_add1(hi, lo, src4[uint(reflectEdge(int(y) + r, h) * w + int(x))][c]);
            df_add1(hi, lo, -src4[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))][c]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
        for (; y < safeHi; ++y) {
            df_add1(hi, lo, src4[uint(int(y) + r) * bp.w + x][c]);
            df_add1(hi, lo, -src4[uint(int(y) - r - 1) * bp.w + x][c]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
        for (; y < y1; ++y) {
            df_add1(hi, lo, src4[uint(reflectEdge(int(y) + r, h) * w + int(x))][c]);
            df_add1(hi, lo, -src4[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))][c]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
    } else {
        for (int j = -r; j <= r; ++j) {
            df_add1(hi, lo, src[uint(reflectEdge(int(y0) + j, h) * w + int(x))]);
        }
        dst[y0 * bp.w + x] = (hi + lo) * bp.invWidth;
        uint y = y0 + 1;
        for (; y < safeLo; ++y) {
            df_add1(hi, lo, src[uint(reflectEdge(int(y) + r, h) * w + int(x))]);
            df_add1(hi, lo, -src[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
        for (; y < safeHi; ++y) {
            df_add1(hi, lo, src[uint(int(y) + r) * bp.w + x]);
            df_add1(hi, lo, -src[uint(int(y) - r - 1) * bp.w + x]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
        for (; y < y1; ++y) {
            df_add1(hi, lo, src[uint(reflectEdge(int(y) + r, h) * w + int(x))]);
            df_add1(hi, lo, -src[uint(reflectEdge(int(y) - r - 1, h) * w + int(x))]);
            dst[y * bp.w + x] = (hi + lo) * bp.invWidth;
        }
    }
}

kernel void transpose3(uint2 tid [[thread_position_in_threadgroup]],
                       uint2 tgid [[threadgroup_position_in_grid]],
                       device const float4 *src [[buffer(1)]],
                       device float4 *dst [[buffer(2)]],
                       constant PadTransposePass &tp [[buffer(3)]]) {
    threadgroup float4 tile[16][17];
    uint sx = tgid.x * 16u + tid.x, sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint dx = tgid.y * 16u + tid.x, dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        float3 val = tile[tid.x][tid.y].xyz;
        uint idx = dy * tp.srcH + dx;
        if (tp.blend) {
            float3 a = float3(tp.amount[0], tp.amount[1], tp.amount[2]), old = dst[idx].xyz;
            val = tp.blend == 2 ? old + a * 0.08f * tanh((old - val) / 0.08f)
                : (tp.blend == 3 ? old + val * a : old * (1.f - a) + val * a);
        }
        dst[idx] = float4(val, 0.f);
    }
}

kernel void transpose1(uint2 tid [[thread_position_in_threadgroup]],
                       uint2 tgid [[threadgroup_position_in_grid]],
                       device const float *src [[buffer(1)]],
                       device float *dst [[buffer(2)]],
                       constant PadTransposePass &tp [[buffer(3)]]) {
    threadgroup float tile[16][17];
    uint sx = tgid.x * 16u + tid.x, sy = tgid.y * 16u + tid.y;
    if (sx < tp.srcW && sy < tp.srcH) tile[tid.y][tid.x] = src[sy * tp.srcW + sx];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    uint dx = tgid.y * 16u + tid.x, dy = tgid.x * 16u + tid.y;
    if (dx < tp.srcH && dy < tp.srcW) {
        float val = tile[tid.x][tid.y];
        uint idx = dy * tp.srcH + dx;
        if (tp.blend) {
            device float4 *dst4 = (device float4 *)dst;
            float4 cur = dst4[idx];
            uint c = tp.channel;
            float a = tp.amount[c], old = cur[c];
            cur[c] = tp.blend == 2 ? old + a * 0.08f * tanh((old - val) / 0.08f)
                   : (tp.blend == 3 ? old + val * a : old * (1.f - a) + val * a);
            dst4[idx] = cur;
        } else {
            dst[idx] = val;
        }
    }
}

kernel void downsampleBox3(uint2 xy [[thread_position_in_grid]],
                           device const float4 *src [[buffer(1)]],
                           device float4 *dst [[buffer(2)]],
                           constant PadPyramidPass &pp [[buffer(3)]]) {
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
            sum += src[rowOff + uint(sx)].xyz * w;
        }
    }
    dst[xy.y * pp.smallW + xy.x] = float4(sum / max(wsum, 1e-12f), 0.f);
}

static inline float4 catmullWeights(float t) {
    float t2 = t * t, t3 = t2 * t;
    return float4(-0.5f * t3 + t2 - 0.5f * t,
                   1.5f * t3 - 2.5f * t2 + 1.0f,
                  -1.5f * t3 + 2.0f * t2 + 0.5f * t,
                   0.5f * t3 - 0.5f * t2);
}

kernel void upsampleCatmullBlend3(uint2 xy [[thread_position_in_grid]],
                                  device const float4 *small4 [[buffer(1)]],
                                  device float4 *dst [[buffer(2)]],
                                  constant PadPyramidPass &pp [[buffer(3)]]) {
    if (xy.x >= pp.fullW || xy.y >= pp.fullH) return;
    int sw = int(pp.smallW), sh = int(pp.smallH);
    float fx = (float(xy.x) + 0.5f) * float(pp.smallW) / float(pp.fullW) - 0.5f;
    float fy = (float(xy.y) + 0.5f) * float(pp.smallH) / float(pp.fullH) - 0.5f;
    int ix = int(floor(fx)), iy = int(floor(fy));
    float4 wx = catmullWeights(fx - float(ix));
    float4 wy = catmullWeights(fy - float(iy));
    int x0 = reflectEdge(ix - 1, sw), x1 = reflectEdge(ix, sw), x2 = reflectEdge(ix + 1, sw), x3 = reflectEdge(ix + 2, sw);
    int y0 = reflectEdge(iy - 1, sh), y1 = reflectEdge(iy, sh), y2 = reflectEdge(iy + 1, sh), y3 = reflectEdge(iy + 2, sh);
    float3 r0 = small4[uint(y0) * pp.smallW + uint(x0)].xyz * wx.x + small4[uint(y0) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y0) * pp.smallW + uint(x2)].xyz * wx.z + small4[uint(y0) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r1 = small4[uint(y1) * pp.smallW + uint(x0)].xyz * wx.x + small4[uint(y1) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y1) * pp.smallW + uint(x2)].xyz * wx.z + small4[uint(y1) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r2 = small4[uint(y2) * pp.smallW + uint(x0)].xyz * wx.x + small4[uint(y2) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y2) * pp.smallW + uint(x2)].xyz * wx.z + small4[uint(y2) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 r3 = small4[uint(y3) * pp.smallW + uint(x0)].xyz * wx.x + small4[uint(y3) * pp.smallW + uint(x1)].xyz * wx.y +
                small4[uint(y3) * pp.smallW + uint(x2)].xyz * wx.z + small4[uint(y3) * pp.smallW + uint(x3)].xyz * wx.w;
    float3 val = r0 * wy.x + r1 * wy.y + r2 * wy.z + r3 * wy.w;
    uint idx = xy.y * pp.fullW + xy.x;
    float3 a = float3(pp.amount[0], pp.amount[1], pp.amount[2]), old = dst[idx].xyz;
    val = pp.blend == 2 ? old + a * 0.08f * tanh((old - val) / 0.08f)
        : (pp.blend == 3 ? old + val * a : old * (1.f - a) + val * a);
    dst[idx] = float4(val, 0.f);
}

kernel void downsampleTileRGBA16(uint2 xy [[thread_position_in_grid]],
                                 device const ushort4 *src [[buffer(1)]],
                                 device ushort4 *dst [[buffer(2)]],
                                 constant PadDownsamplePass &dp [[buffer(3)]]) {
    if (int(xy.x) >= dp.tw || int(xy.y) >= dp.th) return;
    int dx = dp.dx0 + int(xy.x);
    int dy = dp.dy0 + int(xy.y);
    int r0 = max(dp.sy0, dp.y0 + int((long(dy) * long(dp.regionH)) / long(dp.dstH)));
    int r1 = min(dp.sy1, max(r0 + 1, dp.y0 + int((long(dy + 1) * long(dp.regionH) + long(dp.dstH) - 1L) / long(dp.dstH))));
    int c0 = max(dp.sx0, dp.x0 + int((long(dx) * long(dp.regionW)) / long(dp.dstW)));
    int c1 = min(dp.sx1, max(c0 + 1, dp.x0 + int((long(dx + 1) * long(dp.regionW) + long(dp.dstW) - 1L) / long(dp.dstW))));
    uint3 sum = uint3(0u);
    uint count = uint(r1 - r0) * uint(c1 - c0);
    for (int ry = r0; ry < r1; ++ry) {
        uint rowOff = uint(ry - dp.top) * uint(dp.tileW);
        for (int rx = c0; rx < c1; ++rx) {
            ushort4 px = src[rowOff + uint(rx - dp.left)];
            sum += uint3(px.x, px.y, px.z);
        }
    }
    uint halfC = count >> 1u;
    dst[xy.y * uint(dp.tw) + xy.x] = ushort4(ushort((sum.x + halfC) / count),
                                             ushort((sum.y + halfC) / count),
                                             ushort((sum.z + halfC) / count), 65535u);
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

kernel void grainFilterVTiled(uint2 tid [[thread_position_in_threadgroup]],
                              uint2 tgid [[threadgroup_position_in_grid]],
                              constant PrintParameters &p [[buffer(0)]],
                              device const float4 *src [[buffer(1)]],
                              device float4 *out [[buffer(2)]],
                              constant GrainPass &g [[buffer(3)]],
                              constant float *taps [[buffer(4)]]) {
    threadgroup float4 tile[16 + 48][16];
    int w = p.width, h = p.height, r = g.radius;
    int x = int(tgid.x * 16u + tid.x);
    int by = int(tgid.y * 16u);
    int ly = int(tid.y);
    if (x < w) {
        tile[ly + r][tid.x] = src[reflectEdge(by + ly, h) * w + x];
        for (int j = ly; j < r; j += 16) {
            tile[j][tid.x] = src[reflectEdge(by + j - r, h) * w + x];
            tile[j + 16 + r][tid.x] = src[reflectEdge(by + 16 + j, h) * w + x];
        }
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int y = by + ly;
    if (x >= w || y >= h) return;
    float4 val = tile[ly + r][tid.x] * taps[0];
    for (int j = 1; j <= r; j++) {
        val += (tile[ly + r - j][tid.x] + tile[ly + r + j][tid.x]) * taps[j];
    }
    out[y * w + x] = val;
}

kernel void grainFilterHTiled(uint2 tid [[thread_position_in_threadgroup]],
                              uint2 tgid [[threadgroup_position_in_grid]],
                              constant PrintParameters &p [[buffer(0)]],
                              device const float4 *src [[buffer(1)]],
                              device float4 *out [[buffer(2)]],
                              constant GrainPass &g [[buffer(3)]],
                              constant float *taps [[buffer(4)]]) {
    threadgroup float4 tile[128 + 48];
    int y = int(tgid.y);
    if (y >= p.height) return;
    int w = p.width, r = g.radius;
    int bx = int(tgid.x * 128u);
    int lx = int(tid.x);
    int rowOff = y * w;
    tile[lx + r] = src[rowOff + reflectEdge(bx + lx, w)];
    if (lx < r) {
        tile[lx] = src[rowOff + reflectEdge(bx + lx - r, w)];
        tile[lx + 128 + r] = src[rowOff + reflectEdge(bx + 128 + lx, w)];
    }
    threadgroup_barrier(mem_flags::mem_threadgroup);
    int x = bx + lx;
    if (x >= w) return;
    float4 val = tile[lx + r] * taps[0];
    for (int j = 1; j <= r; j++) {
        val += (tile[lx + r - j] + tile[lx + r + j]) * taps[j];
    }
    float3 combined = val.w * p.common + val.xyz * p.independent;
    out[rowOff + x] = float4(combined, 0.0f);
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
