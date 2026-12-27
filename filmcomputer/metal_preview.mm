// Synchronous Python FFI. PreviewJobs may submit on multiple threads.
// Immutable pipeline state, thread-safe Metal submission queue, LUT cache and
// per-slot GPU stage caches are synchronized with fine-grained mutexes.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <malloc/malloc.h>
#include <mutex>
#include <unordered_map>
#include <vector>

namespace {

struct PassHost {
    uint32_t kind, channel, radius, horizontal, initial, combine;
    float amount, taps[25];
};
static_assert(sizeof(PassHost) == 128, "Pass ABI mismatch");

struct BoxParams {
    uint32_t w, h, radius, chunk;
    uint32_t srcKind;
    uint32_t channel;
    float invWidth;
    uint32_t _pad;
};

struct TransposeParams {
    uint32_t srcW, srcH, combine, channel;
    float amt[4];
};

struct PyramidParams {
    uint32_t fullW, fullH, smallW, smallH;
    uint32_t ds, srcKind, combine, channel;
    float amt[4];
};

struct PackedGaussParams {
    uint32_t w, h, radius, combine;
    float w0[3];
    float amt[3];
    float weights[25][3];
};

struct FinishFlags {
    uint32_t applyGrain;
    uint32_t exactFinish;
    uint32_t cropX, cropY, cropW, cropH;
};

struct ResizeParams {
    uint32_t srcW, srcH, cropX, cropY, cropW, cropH, dstW, dstH;
};

struct ResizeTap {
    int32_t index;
    float weight;
};

struct ResizeSpan {
    uint32_t offset;
    uint32_t count;
};

static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline2d;
static id<MTLComputePipelineState> pipeExpose;
static id<MTLComputePipelineState> pipeSaveExpose;
static id<MTLComputePipelineState> pipeExposeHal;
static id<MTLComputePipelineState> pipeAccumHal;
static id<MTLComputePipelineState> pipeNormHal;
static id<MTLComputePipelineState> pipeDevelop;
static id<MTLComputePipelineState> pipeBox3V;
static id<MTLComputePipelineState> pipeBox1V;
static id<MTLComputePipelineState> pipeTranspose3;
static id<MTLComputePipelineState> pipeTransposeBlend3;
static id<MTLComputePipelineState> pipeTranspose1;
static id<MTLComputePipelineState> pipeTransposeBlend1;
static id<MTLComputePipelineState> pipeGauss3H;
static id<MTLComputePipelineState> pipeGauss3V;
static id<MTLComputePipelineState> pipeGauss1H;
static id<MTLComputePipelineState> pipeGauss1V;
static id<MTLComputePipelineState> pipeGauss3PerChH;
static id<MTLComputePipelineState> pipeGauss3PerChV;
static id<MTLComputePipelineState> pipeDownsample3;
static id<MTLComputePipelineState> pipeUpsampleBlend3;
static id<MTLComputePipelineState> pipeGrainNoise;
static id<MTLComputePipelineState> pipeGrainFilterV;
static id<MTLComputePipelineState> pipeGrainFilterH;
static id<MTLComputePipelineState> pipeFinishFloat;
static id<MTLComputePipelineState> pipeFinishRGBA16;
static id<MTLComputePipelineState> pipelineResizeH;
static id<MTLComputePipelineState> pipelineResizeV;
static id<MTLComputePipelineState> pipelineResizeVRGBA16;

struct LutEntry {
    id<MTLBuffer> buf;
    uint64_t stamp = 0;
};

static std::mutex lutMutex;
static std::unordered_map<uint64_t, LutEntry> lutCache;
static uint64_t lutClock = 0;

static id<MTLBuffer> getLutBuffer(uint64_t key, const void *data, size_t length) {
    if (!key) {
        return [gpu newBufferWithBytes:data length:length options:MTLResourceStorageModeShared];
    }
    std::lock_guard<std::mutex> lock(lutMutex);
    auto it = lutCache.find(key);
    if (it != lutCache.end() && it->second.buf.length == length) {
        it->second.stamp = ++lutClock;
        return it->second.buf;
    }
    id<MTLBuffer> buf = [gpu newBufferWithBytes:data length:length options:MTLResourceStorageModeShared];
    if (!buf) return nil;
    if (lutCache.size() >= 128) {
        auto oldest = lutCache.begin();
        for (auto cur = lutCache.begin(); cur != lutCache.end(); ++cur) {
            if (cur->second.stamp < oldest->second.stamp) oldest = cur;
        }
        lutCache.erase(oldest);
    }
    lutCache[key] = {buf, ++lutClock};
    return buf;
}

struct AxisFilter {
    int src = 0, dst = 0;
    id<MTLBuffer> spans = nil;
    id<MTLBuffer> taps = nil;

    bool ensure(int s, int d) {
        if (src == s && dst == d && spans && taps) return true;
        std::vector<ResizeSpan> sp(d);
        std::vector<ResizeTap> tp;
        tp.reserve(size_t(d) * std::max(8, int(std::ceil(6.0 * s / d)) + 2));
        const double scale = double(s) / double(d);
        const double support = 3.0 * std::max(1.0, scale);
        const double invScale = 1.0 / std::max(1.0, scale);
        const double pi = std::acos(-1.0);
        for (int i = 0; i < d; ++i) {
            double x = (double(i) + 0.5) * scale - 0.5;
            int lo = int(std::ceil(x - support));
            int hi = int(std::floor(x + support));
            uint32_t start = uint32_t(tp.size());
            double total = 0.0;
            for (int j = lo; j <= hi; ++j) {
                double dist = (x - j) * invScale;
                double a = std::abs(dist);
                if (a >= 3.0) continue;
                double w = a < 1e-10 ? 1.0 : (std::sin(pi * dist) * std::sin(pi * dist / 3.0) * 3.0 / (pi * pi * dist * dist));
                tp.push_back({std::clamp(j, 0, s - 1), float(w)});
                total += w;
            }
            if (tp.size() == start) {
                tp.push_back({std::clamp(int(std::llround(x)), 0, s - 1), 1.0f});
                total = 1.0;
            }
            for (size_t k = start; k < tp.size(); ++k) tp[k].weight = float(double(tp[k].weight) / total);
            sp[i] = {start, uint32_t(tp.size() - start)};
        }
        spans = [gpu newBufferWithBytes:sp.data() length:sp.size() * sizeof(ResizeSpan) options:MTLResourceStorageModeShared];
        taps = [gpu newBufferWithBytes:tp.data() length:tp.size() * sizeof(ResizeTap) options:MTLResourceStorageModeShared];
        if (!spans || !taps) { src = dst = 0; spans = nil; taps = nil; return false; }
        src = s; dst = d;
        return true;
    }
};

struct Slot {
    std::mutex mtx;
    uint32_t w = 0, h = 0;
    uint64_t srcKey = 0, optKey = 0, denKey = 0, grainKey = 0;
    uint64_t stamp = 0;
    bool busy = false;
    id<MTLBuffer> inputBuf = nil;
    id<MTLBuffer> frame = nil;
    id<MTLBuffer> a = nil;
    id<MTLBuffer> b = nil;
    id<MTLBuffer> hbuf = nil;
    id<MTLBuffer> sbuf = nil;
    id<MTLBuffer> exposureBuf = nil;
    id<MTLBuffer> densityBuf = nil;
    id<MTLBuffer> grainBuf = nil;
    id<MTLBuffer> resizeMid = nil;
    id<MTLBuffer> resizeOut = nil;
    id<MTLBuffer> rgbaOut = nil;
    id<MTLBuffer> flagBuf = nil;
    AxisFilter filterX, filterY;

    void resetKeys() {
        srcKey = optKey = denKey = grainKey = 0;
    }

    void reset() {
        resetKeys();
        w = h = 0;
        inputBuf = nil;
        frame = a = b = nil;
        hbuf = sbuf = nil;
        exposureBuf = densityBuf = grainBuf = nil;
        resizeMid = resizeOut = rgbaOut = nil;
        filterX = {};
        filterY = {};
    }

    bool ensureBase(uint32_t width, uint32_t height) {
        const size_t count = size_t(width) * height;
        if (!flagBuf) {
            flagBuf = [gpu newBufferWithLength:sizeof(uint32_t) options:MTLResourceStorageModeShared];
            if (!flagBuf) return false;
        }
        if (w == width && h == height && frame && a && b) return true;
        resetKeys();
        inputBuf = nil;
        hbuf = nil;
        sbuf = nil;
        exposureBuf = nil;
        densityBuf = nil;
        grainBuf = nil;
        resizeMid = nil;
        resizeOut = nil;
        rgbaOut = nil;
        frame = [gpu newBufferWithLength:count * 12 options:MTLResourceStorageModeShared];
        a = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
        b = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
        if (!frame || !a || !b) {
            w = h = 0;
            frame = a = b = nil;
            return false;
        }
        w = width;
        h = height;
        return true;
    }
};

// Slots 0..4 handle preview sizes (<= 2.5 MP); slot 5 handles medium/detail tiles (<= 10 MP);
// slot 6 handles full-size settled frames (> 10 MP).
static constexpr int kPreviewSlots = 5;
static constexpr int kDetailSlot = 5;
static constexpr int kLargeSlot = 6;
static constexpr int kTotalSlots = 7;
static constexpr size_t kPreviewThreshold = 2500000;
static constexpr size_t kDetailThreshold = 10000000;
static std::mutex poolMutex;
static Slot slots[kTotalSlots];
static uint64_t slotClock = 0;

static int acquireSlot(uint32_t w, uint32_t h, uint64_t srcKey, uint64_t optKey, uint64_t denKey) {
    const size_t count = size_t(w) * h;
    if (count > kDetailThreshold) {
        return kLargeSlot;
    }
    if (count > kPreviewThreshold) {
        return kDetailSlot;
    }
    std::lock_guard<std::mutex> lock(poolMutex);
    // 1. Exact density or optical cache hit on an idle slot
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && slots[i].w == w && slots[i].h == h &&
            ((denKey && slots[i].denKey == denKey) || (optKey && slots[i].optKey == optKey))) {
            slots[i].busy = true;
            slots[i].stamp = ++slotClock;
            return i;
        }
    }
    // 2. Source input hit on an idle slot
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && slots[i].w == w && slots[i].h == h && srcKey && slots[i].srcKey == srcKey) {
            slots[i].busy = true;
            slots[i].stamp = ++slotClock;
            return i;
        }
    }
    // 3. Same dimensions on an idle slot
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && slots[i].w == w && slots[i].h == h) {
            slots[i].busy = true;
            slots[i].stamp = ++slotClock;
            return i;
        }
    }
    // 4. LRU idle slot
    int chosen = -1;
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && (chosen < 0 || slots[i].stamp < slots[chosen].stamp)) chosen = i;
    }
    if (chosen < 0) {
        chosen = 0;
        for (int i = 1; i < kPreviewSlots; ++i) {
            if (slots[i].stamp < slots[chosen].stamp) chosen = i;
        }
    }
    slots[chosen].busy = true;
    slots[chosen].stamp = ++slotClock;
    return chosen;
}

static void releaseSlot(int index) {
    if (index >= kPreviewSlots) return;
    std::lock_guard<std::mutex> lock(poolMutex);
    slots[index].busy = false;
}

static bool hasOp(const uint8_t *ops, uint32_t steps, uint32_t kind) {
    for (uint32_t i = 0; i < steps; ++i) {
        uint32_t k = 0;
        memcpy(&k, ops + 128 * i, sizeof(k));
        if (k == kind) return true;
    }
    return false;
}

static uint32_t boxChunkSize(uint32_t width, uint32_t length, uint32_t radius) {
    if (length <= 256) return length;
    uint32_t targetChunks = std::max(1u, std::min(16u, 65536u / std::max(width, 1u)));
    uint32_t chunk = (length + targetChunks - 1u) / targetChunks;
    chunk = std::max(chunk, std::max(128u, 3u * radius));
    return std::min(length, chunk);
}

static void dispatchBox3V(id<MTLComputeCommandEncoder> enc, uint32_t w, uint32_t h,
                          uint32_t radius, uint32_t srcKind,
                          id<MTLBuffer> pixels, id<MTLBuffer> src4, id<MTLBuffer> dst4) {
    uint32_t chunk = boxChunkSize(w, h, radius);
    uint32_t chunksY = (h + chunk - 1u) / chunk;
    BoxParams bp{w, h, radius, chunk, srcKind, 0u, 1.0f / float(2u * radius + 1u), 0u};
    [enc setComputePipelineState:pipeBox3V];
    [enc setBuffer:pixels offset:0 atIndex:0];
    [enc setBuffer:src4 offset:0 atIndex:1];
    [enc setBuffer:dst4 offset:0 atIndex:2];
    [enc setBytes:&bp length:sizeof(bp) atIndex:3];
    MTLSize tg = MTLSizeMake(128, 1, 1);
    [enc dispatchThreads:MTLSizeMake(w, chunksY, 1) threadsPerThreadgroup:tg];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
}

static void dispatchBox1V(id<MTLComputeCommandEncoder> enc, uint32_t w, uint32_t h,
                          uint32_t radius, uint32_t srcKind, uint32_t channel,
                          id<MTLBuffer> pixels, id<MTLBuffer> src1, id<MTLBuffer> dst1) {
    uint32_t chunk = boxChunkSize(w, h, radius);
    uint32_t chunksY = (h + chunk - 1u) / chunk;
    BoxParams bp{w, h, radius, chunk, srcKind, channel, 1.0f / float(2u * radius + 1u), 0u};
    [enc setComputePipelineState:pipeBox1V];
    [enc setBuffer:pixels offset:0 atIndex:0];
    [enc setBuffer:src1 offset:0 atIndex:1];
    [enc setBuffer:dst1 offset:0 atIndex:2];
    [enc setBytes:&bp length:sizeof(bp) atIndex:3];
    MTLSize tg = MTLSizeMake(128, 1, 1);
    [enc dispatchThreads:MTLSizeMake(w, chunksY, 1) threadsPerThreadgroup:tg];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
}

// Convolve 4 box filters of radii r[0..3] (sum <= 24) into an exact symmetric 1D kernel (center + positive half).
static uint32_t fold4Box(const uint32_t radii[4], float outTaps[25]) {
    double cur[51] = {};
    int curR = 0;
    cur[0] = 1.0;
    for (int k = 0; k < 4; ++k) {
        int r = int(radii[k]);
        int nextR = curR + r;
        double next[51] = {};
        double inv = 1.0 / double(2 * r + 1);
        for (int i = -curR; i <= curR; ++i) {
            double v = cur[i + curR] * inv;
            for (int j = -r; j <= r; ++j) {
                next[i + j + nextR] += v;
            }
        }
        for (int i = 0; i <= 2 * nextR; ++i) cur[i] = next[i];
        curR = nextR;
    }
    for (int i = 0; i < 25; ++i) outTaps[i] = (i <= curR) ? float(cur[curR + i]) : 0.f;
    return uint32_t(curR);
}

// Compute 4 box radii for a target sigma (matching fast._kernel).
static void sigmaTo4Box(double sigma, uint32_t outRadii[4]) {
    double v = 3.0 * sigma * sigma + 1.0;
    int low = int((std::sqrt(v) - 1.0) / 2.0) * 2 + 1;
    int count = int(std::lrint(4.0 * (v - low * low) / (4.0 * low + 4.0)));
    for (int k = 0; k < 4; ++k) outRadii[k] = uint32_t(std::max(0, low / 2 + (k < count ? 1 : 0)));
}

static void dispatchTranspose(id<MTLComputeCommandEncoder> enc, id<MTLComputePipelineState> pipe,
                              uint32_t srcW, uint32_t srcH, uint32_t combine, uint32_t channel,
                              const float amt[4], id<MTLBuffer> src, id<MTLBuffer> dst) {
    TransposeParams tp{srcW, srcH, combine, channel, {amt[0], amt[1], amt[2], amt[3]}};
    [enc setComputePipelineState:pipe];
    [enc setBuffer:src offset:0 atIndex:0];
    [enc setBuffer:dst offset:0 atIndex:1];
    [enc setBytes:&tp length:sizeof(tp) atIndex:2];
    MTLSize groups = MTLSizeMake((srcW + 15u) / 16u, (srcH + 15u) / 16u, 1);
    [enc dispatchThreadgroups:groups threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
}

// Fast specialized encoder for opt, den, grain, and fallback stages.
// Assumes caller opens and closes the compute command encoder.
static void encodeFastOps(id<MTLComputeCommandEncoder> enc, uint32_t w, uint32_t h,
                          const uint32_t *config, const uint8_t *rawOps, uint32_t steps,
                          id<MTLBuffer> srcInput, id<MTLBuffer> pixels,
                          id<MTLBuffer> bufA, id<MTLBuffer> bufB,
                          id<MTLBuffer> hbuf, id<MTLBuffer> sbuf,
                          id<MTLBuffer> const buffers[5]) {
    const auto *ops = reinterpret_cast<const PassHost *>(rawOps);
    const MTLSize grid2d = MTLSizeMake(w, h, 1);
    const MTLSize tg2d = MTLSizeMake(16, 8, 1);
    const float zeroAmt[4] = {0, 0, 0, 0};

    auto dispatchFallback = [&](const PassHost &op) {
        [enc setComputePipelineState:pipeline2d];
        [enc setBuffer:pixels offset:0 atIndex:0];
        [enc setBuffer:bufA offset:0 atIndex:1];
        [enc setBuffer:bufB offset:0 atIndex:2];
        [enc setBytes:config length:128 atIndex:3];
        for (unsigned j = 0; j < 5; j++) [enc setBuffer:buffers[j] offset:0 atIndex:4 + j];
        [enc setBytes:&op length:128 atIndex:9];
        [enc setBuffer:(hbuf ?: bufA) offset:0 atIndex:10];
        [enc setBuffer:(sbuf ?: bufB) offset:0 atIndex:11];
        [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
    };

    for (uint32_t i = 0; i < steps; ) {
        const PassHost &op = ops[i];

        // 1. Fused saveRaw (12) + expose (0)
        if (op.kind == 12 && i + 1 < steps && ops[i + 1].kind == 0) {
            [enc setComputePipelineState:pipeSaveExpose];
            [enc setBuffer:(srcInput ?: pixels) offset:0 atIndex:0];
            [enc setBuffer:pixels offset:0 atIndex:1];
            [enc setBuffer:sbuf offset:0 atIndex:2];
            [enc setBytes:config length:128 atIndex:3];
            [enc setBuffer:buffers[0] offset:0 atIndex:4];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            srcInput = nil;
            i += 2;
            continue;
        }

        // 2. Expose (0)
        if (op.kind == 0) {
            [enc setComputePipelineState:pipeExpose];
            [enc setBuffer:(srcInput ?: pixels) offset:0 atIndex:0];
            [enc setBuffer:pixels offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBuffer:buffers[0] offset:0 atIndex:3];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            srcInput = nil;
            i += 1;
            continue;
        }

        // 3. Spectral halation exposure (13)
        if (op.kind == 13) {
            uint32_t ch = op.channel;
            [enc setComputePipelineState:pipeExposeHal];
            [enc setBuffer:sbuf offset:0 atIndex:0];
            [enc setBuffer:hbuf offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBuffer:buffers[0] offset:0 atIndex:3];
            [enc setBytes:&ch length:sizeof(ch) atIndex:4];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }

        // 4. Spectral halation delta-accum (15) & normalize (14)
        if (op.kind == 15) {
            float amt = op.amount;
            [enc setComputePipelineState:pipeAccumHal];
            [enc setBuffer:pixels offset:0 atIndex:0];
            [enc setBuffer:hbuf offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBytes:&amt length:sizeof(amt) atIndex:3];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }
        if (op.kind == 14) {
            float invD[4] = {op.taps[0], op.taps[1], op.taps[2], 0.f};
            [enc setComputePipelineState:pipeNormHal];
            [enc setBuffer:pixels offset:0 atIndex:0];
            [enc setBytes:config length:128 atIndex:1];
            [enc setBytes:invD length:sizeof(invD) atIndex:2];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }

        // 5. Film development (1)
        if (op.kind == 1) {
            [enc setComputePipelineState:pipeDevelop];
            [enc setBuffer:(srcInput ?: pixels) offset:0 atIndex:0];
            [enc setBuffer:pixels offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBuffer:buffers[1] offset:0 atIndex:3];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            srcInput = nil;
            i += 1;
            continue;
        }

        // 5b. Pack 3 consecutive single-channel blurs (c=0,1,2) into ONE RGB SRAM-tiled Gaussian
        // when each channel is either Gaussian (r <= 24) or a 4-box cascade with sum(radii) <= 24.
        if (op.initial == 1 && (op.kind == 3 || op.kind == 6)) {
            uint32_t pos = i;
            bool okPack = true;
            uint32_t seenMask = 0;
            uint32_t sharedCombine = 0;
            PackedGaussParams gp{};
            gp.w = w; gp.h = h; gp.radius = 0;
            for (int chIdx = 0; chIdx < 3 && okPack; ++chIdx) {
                if (pos >= steps) { okPack = false; break; }
                const PassHost &p0 = ops[pos];
                if (p0.initial != 1 || p0.channel >= 3 || (seenMask & (1u << p0.channel))) { okPack = false; break; }
                seenMask |= (1u << p0.channel);
                uint32_t c = p0.channel;
                if (p0.kind == 3 && pos + 1 < steps && p0.horizontal == 1 && p0.radius <= 24 &&
                    ops[pos + 1].kind == 3 && ops[pos + 1].horizontal == 0 && ops[pos + 1].channel == c &&
                    ops[pos + 1].radius == p0.radius && ops[pos + 1].combine != 0) {
                    const PassHost &p1 = ops[pos + 1];
                    if (chIdx == 0) sharedCombine = p1.combine;
                    else if (p1.combine != sharedCombine) { okPack = false; break; }
                    gp.radius = std::max(gp.radius, p0.radius);
                    gp.amt[c] = p1.amount;
                    for (uint32_t t = 0; t <= p0.radius; ++t) gp.weights[t][c] = p0.taps[t];
                    pos += 2;
                } else if (p0.kind == 6 && pos + 7 < steps && p0.horizontal == 1) {
                    uint32_t rads[4], sumR = 0;
                    for (int k = 0; k < 4; ++k) {
                        const PassHost &ph = ops[pos + 2 * k], &pv = ops[pos + 2 * k + 1];
                        if (ph.kind != 6 || pv.kind != 6 || ph.channel != c || pv.channel != c ||
                            ph.horizontal != 1 || pv.horizontal != 0 || ph.radius != pv.radius ||
                            ph.combine != 0 || (k < 3 && pv.combine != 0)) { okPack = false; break; }
                        rads[k] = ph.radius; sumR += ph.radius;
                    }
                    if (!okPack || sumR > 24 || ops[pos + 7].combine == 0) { okPack = false; break; }
                    if (chIdx == 0) sharedCombine = ops[pos + 7].combine;
                    else if (ops[pos + 7].combine != sharedCombine) { okPack = false; break; }
                    float folded[25];
                    uint32_t fr = fold4Box(rads, folded);
                    gp.radius = std::max(gp.radius, fr);
                    gp.amt[c] = ops[pos + 7].amount;
                    for (uint32_t t = 0; t <= fr; ++t) gp.weights[t][c] = folded[t];
                    pos += 8;
                } else {
                    okPack = false;
                }
            }
            if (okPack && seenMask == 7u && gp.radius <= 24) {
                gp.combine = sharedCombine;
                [enc setComputePipelineState:pipeGauss3PerChH];
                [enc setBuffer:pixels offset:0 atIndex:0];
                [enc setBuffer:bufA offset:0 atIndex:1];
                [enc setBytes:&gp length:sizeof(gp) atIndex:2];
                [enc dispatchThreadgroups:MTLSizeMake((w + 127u) / 128u, h, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                [enc setComputePipelineState:pipeGauss3PerChV];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:pixels offset:0 atIndex:1];
                [enc setBytes:&gp length:sizeof(gp) atIndex:2];
                [enc dispatchThreadgroups:MTLSizeMake((w + 15u) / 16u, (h + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                i = pos;
                continue;
            }
        }

        // 6. 4-box cascade (packed RGB kind==7 or single-channel kind==6):
        //   (a) If sum(radii) <= 24: exact 1D kernel fold -> 2 SRAM-tiled Gaussian passes (5x fewer passes!).
        //   (b) If packed RGB and large radius (r >= 32, min(w,h) >= 8*ds): pyramid downsample -> 4-box -> Catmull-Rom upsample!
        //   (c) Otherwise: O(1) TwoSum vertical 4-box -> transpose -> O(1) TwoSum vertical 4-box -> transposeBlend.
        if ((op.kind == 7 || op.kind == 6) && i + 7 < steps && op.horizontal == 1) {
            bool is4Box = true;
            uint32_t radii[4];
            uint32_t sumR = 0;
            for (int k = 0; k < 4; ++k) {
                const PassHost &ph = ops[i + 2 * k];
                const PassHost &pv = ops[i + 2 * k + 1];
                if (ph.kind != op.kind || pv.kind != op.kind ||
                    ph.channel != op.channel || pv.channel != op.channel ||
                    ph.horizontal != 1 || pv.horizontal != 0 ||
                    ph.radius != pv.radius || ph.combine != 0 ||
                    (k < 3 && pv.combine != 0)) {
                    is4Box = false;
                    break;
                }
                radii[k] = ph.radius;
                sumR += ph.radius;
            }
            if (is4Box) {
                const PassHost &last = ops[i + 7];
                if ((op.kind == 7 && sumR <= 21) || (op.kind == 6 && sumR <= 24)) {
                    PassHost folded = op;
                    folded.radius = fold4Box(radii, folded.taps);
                    if (op.kind == 7) {
                        folded.kind = 8;
                        folded.taps[22] = last.taps[1];
                        folded.taps[23] = last.taps[2];
                        folded.taps[24] = last.taps[3];
                        id<MTLBuffer> src = (op.initial == 2) ? hbuf : bufB;
                        [enc setComputePipelineState:pipeGauss3H];
                        [enc setBuffer:pixels offset:0 atIndex:0];
                        [enc setBuffer:src offset:0 atIndex:1];
                        [enc setBuffer:bufA offset:0 atIndex:2];
                        [enc setBytes:config length:128 atIndex:3];
                        [enc setBytes:&folded length:128 atIndex:4];
                        [enc dispatchThreadgroups:MTLSizeMake((w + 127u) / 128u, h, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                        folded.horizontal = 0;
                        folded.combine = last.combine;
                        [enc setComputePipelineState:pipeGauss3V];
                        [enc setBuffer:bufA offset:0 atIndex:0];
                        [enc setBuffer:pixels offset:0 atIndex:1];
                        [enc setBuffer:bufB offset:0 atIndex:2];
                        [enc setBytes:config length:128 atIndex:3];
                        [enc setBytes:&folded length:128 atIndex:4];
                        [enc dispatchThreadgroups:MTLSizeMake((w + 15u) / 16u, (h + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    } else {
                        folded.kind = 3;
                        folded.amount = last.amount;
                        id<MTLBuffer> src = (op.initial == 2) ? hbuf : bufB;
                        [enc setComputePipelineState:pipeGauss1H];
                        [enc setBuffer:pixels offset:0 atIndex:0];
                        [enc setBuffer:src offset:0 atIndex:1];
                        [enc setBuffer:bufA offset:0 atIndex:2];
                        [enc setBytes:config length:128 atIndex:3];
                        [enc setBytes:&folded length:128 atIndex:4];
                        [enc dispatchThreadgroups:MTLSizeMake((w + 127u) / 128u, h, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                        folded.horizontal = 0;
                        folded.combine = last.combine;
                        [enc setComputePipelineState:pipeGauss1V];
                        [enc setBuffer:bufA offset:0 atIndex:0];
                        [enc setBuffer:pixels offset:0 atIndex:1];
                        [enc setBuffer:bufB offset:0 atIndex:2];
                        [enc setBytes:config length:128 atIndex:3];
                        [enc setBytes:&folded length:128 atIndex:4];
                        [enc dispatchThreadgroups:MTLSizeMake((w + 15u) / 16u, (h + 15u) / 16u, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    }
                    i += 8;
                    continue;
                }
                if (op.kind == 7) {
                    // Exact variance of the 4 boxes: sum_k ((2*r_k + 1)^2 - 1) / 12
                    double totalVar = 0.0;
                    for (int k = 0; k < 4; ++k) {
                        double wid = 2.0 * radii[k] + 1.0;
                        totalVar += (wid * wid - 1.0) / 12.0;
                    }
                    double sigma = std::sqrt(totalVar);
                    uint32_t ds = 1;
                    (void)sigma;

                    if (ds > 1) {
                        uint32_t sw = std::max(4u, w / ds), sh = std::max(4u, h / ds);
                        double sx = double(w) / double(sw), sy = double(h) / double(sh);
                        double sigX = std::sqrt(std::max(0.25, totalVar - (sx * sx - 1.0) / 12.0)) / sx;
                        double sigY = std::sqrt(std::max(0.25, totalVar - (sy * sy - 1.0) / 12.0)) / sy;
                        uint32_t radX[4], radY[4];
                        sigmaTo4Box(sigX, radX);
                        sigmaTo4Box(sigY, radY);
                        PyramidParams pp{w, h, sw, sh, ds, (op.initial == 1) ? 1u : 0u, last.combine, 0u,
                                         {last.taps[1], last.taps[2], last.taps[3], 0.f}};
                        id<MTLBuffer> initSrc4 = (op.initial == 2) ? hbuf : bufB;
                        [enc setComputePipelineState:pipeDownsample3];
                        [enc setBuffer:pixels offset:0 atIndex:0];
                        [enc setBuffer:initSrc4 offset:0 atIndex:1];
                        [enc setBuffer:bufA offset:0 atIndex:2];
                        [enc setBytes:&pp length:sizeof(pp) atIndex:3];
                        [enc dispatchThreads:MTLSizeMake(sw, sh, 1) threadsPerThreadgroup:tg2d];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                        // Vertical 4-box on small (sw x sh)
                        dispatchBox3V(enc, sw, sh, radY[0], 0u, pixels, bufA, bufB);
                        dispatchBox3V(enc, sw, sh, radY[1], 0u, pixels, bufB, bufA);
                        dispatchBox3V(enc, sw, sh, radY[2], 0u, pixels, bufA, bufB);
                        dispatchBox3V(enc, sw, sh, radY[3], 0u, pixels, bufB, bufA);
                        // Transpose small (sw x sh -> sh x sw), horizontal 4-box, transpose back
                        dispatchTranspose(enc, pipeTranspose3, sw, sh, 0u, 0u, zeroAmt, bufA, bufB);
                        dispatchBox3V(enc, sh, sw, radX[0], 0u, pixels, bufB, bufA);
                        dispatchBox3V(enc, sh, sw, radX[1], 0u, pixels, bufA, bufB);
                        dispatchBox3V(enc, sh, sw, radX[2], 0u, pixels, bufB, bufA);
                        dispatchBox3V(enc, sh, sw, radX[3], 0u, pixels, bufA, bufB);
                        dispatchTranspose(enc, pipeTranspose3, sh, sw, 0u, 0u, zeroAmt, bufB, bufA);
                        // Catmull-Rom upsample + blend into full-res pixels
                        [enc setComputePipelineState:pipeUpsampleBlend3];
                        [enc setBuffer:bufA offset:0 atIndex:0];
                        [enc setBuffer:pixels offset:0 atIndex:1];
                        [enc setBytes:&pp length:sizeof(pp) atIndex:2];
                        [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
                        [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                        i += 8;
                        continue;
                    }
                    id<MTLBuffer> initSrc4 = (op.initial == 2) ? hbuf : bufB;
                    uint32_t initKind = (op.initial == 1) ? 1u : 0u;
                    dispatchBox3V(enc, w, h, radii[0], initKind, pixels, initSrc4, bufA);
                    dispatchBox3V(enc, w, h, radii[1], 0u, pixels, bufA, bufB);
                    dispatchBox3V(enc, w, h, radii[2], 0u, pixels, bufB, bufA);
                    dispatchBox3V(enc, w, h, radii[3], 0u, pixels, bufA, bufB);
                    dispatchTranspose(enc, pipeTranspose3, w, h, 0u, 0u, zeroAmt, bufB, bufA);
                    dispatchBox3V(enc, h, w, radii[0], 0u, pixels, bufA, bufB);
                    dispatchBox3V(enc, h, w, radii[1], 0u, pixels, bufB, bufA);
                    dispatchBox3V(enc, h, w, radii[2], 0u, pixels, bufA, bufB);
                    dispatchBox3V(enc, h, w, radii[3], 0u, pixels, bufB, bufA);
                    float amt[4] = {last.taps[1], last.taps[2], last.taps[3], 0.f};
                    dispatchTranspose(enc, pipeTransposeBlend3, h, w, last.combine, 0u, amt, bufA, pixels);
                } else {
                    id<MTLBuffer> initSrc1 = (op.initial == 2) ? hbuf : bufB;
                    uint32_t initKind = (op.initial == 1) ? 1u : (op.initial == 2 ? 0u : 2u);
                    dispatchBox1V(enc, w, h, radii[0], initKind, op.channel, pixels, initSrc1, bufA);
                    dispatchBox1V(enc, w, h, radii[1], 2u, op.channel, pixels, bufA, bufB);
                    dispatchBox1V(enc, w, h, radii[2], 2u, op.channel, pixels, bufB, bufA);
                    dispatchBox1V(enc, w, h, radii[3], 2u, op.channel, pixels, bufA, bufB);
                    dispatchTranspose(enc, pipeTranspose1, w, h, 0u, op.channel, zeroAmt, bufB, bufA);
                    dispatchBox1V(enc, h, w, radii[0], 2u, op.channel, pixels, bufA, bufB);
                    dispatchBox1V(enc, h, w, radii[1], 2u, op.channel, pixels, bufB, bufA);
                    dispatchBox1V(enc, h, w, radii[2], 2u, op.channel, pixels, bufA, bufB);
                    dispatchBox1V(enc, h, w, radii[3], 2u, op.channel, pixels, bufB, bufA);
                    float amt[4] = {last.amount, 0.f, 0.f, 0.f};
                    dispatchTranspose(enc, pipeTransposeBlend1, h, w, last.combine, op.channel, amt, bufA, pixels);
                }
                i += 8;
                continue;
            }
        }

        // 7. SRAM-tiled Gaussian blur (kind==8 packed RGB or kind==3 single-channel, radius <= 24)
        if ((op.kind == 8 || op.kind == 3) && op.radius <= 24) {
            if (op.horizontal == 1) {
                id<MTLBuffer> src = (op.initial == 2) ? hbuf : bufB;
                [enc setComputePipelineState:(op.kind == 8 ? pipeGauss3H : pipeGauss1H)];
                [enc setBuffer:pixels offset:0 atIndex:0];
                [enc setBuffer:src offset:0 atIndex:1];
                [enc setBuffer:bufA offset:0 atIndex:2];
                [enc setBytes:config length:128 atIndex:3];
                [enc setBytes:&op length:128 atIndex:4];
                MTLSize groups = MTLSizeMake((w + 127u) / 128u, h, 1);
                [enc dispatchThreadgroups:groups threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            } else {
                [enc setComputePipelineState:(op.kind == 8 ? pipeGauss3V : pipeGauss1V)];
                [enc setBuffer:bufA offset:0 atIndex:0];
                [enc setBuffer:pixels offset:0 atIndex:1];
                [enc setBuffer:bufB offset:0 atIndex:2];
                [enc setBytes:config length:128 atIndex:3];
                [enc setBytes:&op length:128 atIndex:4];
                MTLSize groups = MTLSizeMake((w + 15u) / 16u, (h + 15u) / 16u, 1);
                [enc dispatchThreadgroups:groups threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            }
            i += 1;
            continue;
        }

        // 8. Grain noise (4) and SRAM-tiled separable grain filter (5 vertical, 9 horizontal)
        if (op.kind == 4) {
            [enc setComputePipelineState:pipeGrainNoise];
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBytes:config length:128 atIndex:1];
            [enc setBytes:&op length:128 atIndex:2];
            [enc dispatchThreads:grid2d threadsPerThreadgroup:tg2d];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }
        if (op.kind == 5 && op.horizontal == 0 && op.radius <= 24) {
            [enc setComputePipelineState:pipeGrainFilterV];
            [enc setBuffer:bufA offset:0 atIndex:0];
            [enc setBuffer:bufB offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBytes:&op length:128 atIndex:3];
            MTLSize groups = MTLSizeMake((w + 15u) / 16u, (h + 15u) / 16u, 1);
            [enc dispatchThreadgroups:groups threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }
        if (op.kind == 9 && op.horizontal == 1 && op.radius <= 24) {
            [enc setComputePipelineState:pipeGrainFilterH];
            [enc setBuffer:bufB offset:0 atIndex:0];
            [enc setBuffer:bufA offset:0 atIndex:1];
            [enc setBytes:config length:128 atIndex:2];
            [enc setBytes:&op length:128 atIndex:3];
            MTLSize groups = MTLSizeMake((w + 127u) / 128u, h, 1);
            [enc dispatchThreadgroups:groups threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            i += 1;
            continue;
        }

        // Fallback to uber-kernel for any legacy/unspecialized op (e.g. legacy kind==5 horizontal+apply in fc_run)
        dispatchFallback(op);
        i += 1;
    }
}

static int runCachedImpl(uint64_t src_key, uint64_t opt_key, uint64_t den_key, uint64_t grain_key,
                         const uint64_t *table_keys, const uint32_t *config,
                         const uint8_t *opt_ops, uint32_t n_opt,
                         const uint8_t *den_ops, uint32_t n_den,
                         const uint8_t *grain_ops, uint32_t n_grain,
                         const uint8_t *fin_ops, uint32_t n_fin,
                         const float *image, void *out, bool outRGBA16,
                         const void **tables, const size_t *lengths,
                         int crop_x, int crop_y, int crop_w, int crop_h,
                         int out_w, int out_h) {
    @autoreleasepool {
        const uint32_t w = config[0], h = config[1];
        const size_t count = size_t(w) * h, bytes = count * 3 * sizeof(float);
        const bool needHal = hasOp(opt_ops, n_opt, 12);
        const size_t basePerPx = needHal ? 76 : 44;
        const size_t cachePerPx = basePerPx + 52;
        if (!queue || !count || count > INT32_MAX / 3 || count * 16 > gpu.maxBufferLength) return 0;
        if (count * basePerPx > gpu.recommendedMaxWorkingSetSize / 2) return 2;

        id<MTLBuffer> buffers[5];
        for (unsigned i = 0; i < 5; i++) {
            buffers[i] = getLutBuffer(table_keys[i], tables[i], lengths[i]);
            if (!buffers[i]) return 0;
        }

        const int slotIdx = acquireSlot(w, h, src_key, opt_key, den_key);
        Slot &slot = slots[slotIdx];
        std::unique_lock<std::mutex> lock(slot.mtx);
        struct Guard {
            int idx;
            ~Guard() { releaseSlot(idx); }
        } guard{slotIdx};

        if (!slot.ensureBase(w, h)) return 0;

        const bool canCache = (count * cachePerPx) <= (gpu.recommendedMaxWorkingSetSize / 2);
        const bool useSrcCache = canCache && src_key && slotIdx < kPreviewSlots;
        const bool denHit = canCache && den_key && slot.denKey == den_key && slot.densityBuf != nil;
        const bool optHit = !denHit && canCache && opt_key && slot.optKey == opt_key && slot.exposureBuf != nil;
        const bool srcHit = !denHit && !optHit && useSrcCache && slot.srcKey == src_key && slot.inputBuf != nil;
        const bool grainHit = canCache && n_grain > 0 && grain_key && slot.grainKey == grain_key && slot.grainBuf != nil;

        if (canCache) {
            if (!denHit && !optHit && useSrcCache && !slot.inputBuf)
                slot.inputBuf = [gpu newBufferWithLength:bytes options:MTLResourceStorageModeShared];
            if (!denHit && !optHit && !slot.exposureBuf)
                slot.exposureBuf = [gpu newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            if (!denHit && !slot.densityBuf)
                slot.densityBuf = [gpu newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            if (n_grain > 0 && !grainHit && !slot.grainBuf)
                slot.grainBuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
        } else {
            slot.resetKeys();
            slot.inputBuf = nil;
            slot.exposureBuf = nil;
            slot.densityBuf = nil;
            slot.grainBuf = nil;
        }

        const bool wantResize = out_w > 0 && out_h > 0 && crop_w > 0 && crop_h > 0;
        const bool wantCrop = !wantResize && crop_w > 0 && crop_h > 0 &&
                              (crop_x > 0 || crop_y > 0 || crop_w != int(w) || crop_h != int(h));
        if (wantCrop && (crop_x < 0 || crop_y < 0 || crop_x + crop_w > int(w) || crop_y + crop_h > int(h))) {
            return 0;
        }
        const int finalW = wantResize ? out_w : (wantCrop ? crop_w : int(w));
        const int finalH = wantResize ? out_h : (wantCrop ? crop_h : int(h));
        const int effCropX = (wantCrop || wantResize) ? crop_x : 0;
        const int effCropY = (wantCrop || wantResize) ? crop_y : 0;
        const int effCropW = (wantCrop || wantResize) ? crop_w : int(w);
        const int effCropH = (wantCrop || wantResize) ? crop_h : int(h);

        if (wantResize) {
            const size_t midBytes = size_t(out_w) * crop_h * 16;
            const size_t outBytes = size_t(out_w) * out_h * (outRGBA16 ? 8 : 12);
            if (!slot.resizeMid || slot.resizeMid.length < midBytes) {
                slot.resizeMid = [gpu newBufferWithLength:midBytes options:MTLResourceStorageModePrivate];
            }
            if (!slot.resizeOut || slot.resizeOut.length < outBytes) {
                slot.resizeOut = [gpu newBufferWithLength:outBytes options:MTLResourceStorageModeShared];
            }
            if (!slot.resizeMid || !slot.resizeOut ||
                !slot.filterX.ensure(crop_w, out_w) || !slot.filterY.ensure(crop_h, out_h)) {
                return 0;
            }
        } else if (outRGBA16) {
            const size_t outBytes = size_t(finalW) * finalH * 8;
            if (!slot.rgbaOut || slot.rgbaOut.length < outBytes) {
                slot.rgbaOut = [gpu newBufferWithLength:outBytes options:MTLResourceStorageModeShared];
            }
            if (!slot.rgbaOut) return 0;
        }

        id<MTLBuffer> optInput = slot.frame;
        if (!denHit && !optHit) {
            if (useSrcCache && slot.inputBuf) {
                if (!srcHit) {
                    memcpy(slot.inputBuf.contents, image, bytes);
                }
                optInput = slot.inputBuf;
            } else {
                memcpy(slot.frame.contents, image, bytes);
            }
        }

        *static_cast<uint32_t *>(slot.flagBuf.contents) = 0;

        id<MTLCommandBuffer> command = [queue commandBuffer];
        if (!command) return 0;

        const bool runHal = !denHit && !optHit && needHal;
        if (runHal) {
            if (!slot.hbuf) slot.hbuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
            if (!slot.sbuf) slot.sbuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
            if (!slot.hbuf || !slot.sbuf) return 0;
        }

        id<MTLBuffer> densityInput = slot.densityBuf;
        if (!denHit) {
            if (!optHit && n_opt > 0) {
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                encodeFastOps(enc, w, h, config, opt_ops, n_opt, optInput, slot.frame,
                              slot.a, slot.b, slot.hbuf, slot.sbuf, buffers);
                [enc endEncoding];
                if (slot.exposureBuf && opt_key) {
                    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                    [blit copyFromBuffer:slot.frame sourceOffset:0 toBuffer:slot.exposureBuf destinationOffset:0 size:bytes];
                    [blit endEncoding];
                }
            }
            if (n_den > 0) {
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                id<MTLBuffer> denSrc = optHit ? slot.exposureBuf : nil;
                encodeFastOps(enc, w, h, config, den_ops, n_den, denSrc, slot.frame,
                              slot.a, slot.b, slot.hbuf, slot.sbuf, buffers);
                [enc endEncoding];
                if (slot.densityBuf && den_key) {
                    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                    [blit copyFromBuffer:slot.frame sourceOffset:0 toBuffer:slot.densityBuf destinationOffset:0 size:bytes];
                    [blit endEncoding];
                }
            }
            densityInput = slot.frame;
        }

        if (n_grain > 0 && !grainHit) {
            id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
            encodeFastOps(enc, w, h, config, grain_ops, n_grain, nil, slot.frame,
                          slot.a, slot.b, slot.hbuf, slot.sbuf, buffers);
            [enc endEncoding];
            if (slot.grainBuf && grain_key) {
                id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                [blit copyFromBuffer:slot.a sourceOffset:0 toBuffer:slot.grainBuf destinationOffset:0 size:count * 16];
                [blit endEncoding];
            }
        }

        // Fused grain-apply + finish (+ direct crop/RGBA16 when not resizing)
        if (n_fin > 0) {
            const auto *fops = reinterpret_cast<const PassHost *>(fin_ops);
            bool applyGrain = false;
            bool exactFinish = false;
            bool handledFinish = false;
            if (n_fin == 2 && fops[0].kind == 10 && (fops[1].kind == 2 || fops[1].kind == 11)) {
                applyGrain = true;
                exactFinish = (fops[1].kind == 11);
                handledFinish = true;
            } else if (n_fin == 1 && (fops[0].kind == 2 || fops[0].kind == 11)) {
                applyGrain = false;
                exactFinish = (fops[0].kind == 11);
                handledFinish = true;
            }
            id<MTLBuffer> grainSource = (grainHit && slot.grainBuf) ? slot.grainBuf : slot.a;
            if (handledFinish) {
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                FinishFlags ff{applyGrain ? 1u : 0u, exactFinish ? 1u : 0u,
                               uint32_t(effCropX), uint32_t(effCropY),
                               uint32_t(effCropW), uint32_t(effCropH)};
                if (outRGBA16 && !wantResize) {
                    [enc setComputePipelineState:pipeFinishRGBA16];
                    [enc setBuffer:densityInput offset:0 atIndex:0];
                    [enc setBuffer:grainSource offset:0 atIndex:1];
                    [enc setBuffer:slot.rgbaOut offset:0 atIndex:2];
                    [enc setBytes:config length:128 atIndex:3];
                    [enc setBuffer:buffers[2] offset:0 atIndex:4];
                    [enc setBuffer:buffers[3] offset:0 atIndex:5];
                    [enc setBuffer:buffers[4] offset:0 atIndex:6];
                    [enc setBytes:&ff length:sizeof(ff) atIndex:7];
                    [enc setBuffer:slot.flagBuf offset:0 atIndex:8];
                    [enc dispatchThreads:MTLSizeMake(effCropW, effCropH, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                } else {
                    [enc setComputePipelineState:pipeFinishFloat];
                    [enc setBuffer:densityInput offset:0 atIndex:0];
                    [enc setBuffer:grainSource offset:0 atIndex:1];
                    [enc setBuffer:slot.frame offset:0 atIndex:2];
                    [enc setBytes:config length:128 atIndex:3];
                    [enc setBuffer:buffers[2] offset:0 atIndex:4];
                    [enc setBuffer:buffers[3] offset:0 atIndex:5];
                    [enc setBuffer:buffers[4] offset:0 atIndex:6];
                    [enc setBytes:&ff length:sizeof(ff) atIndex:7];
                    [enc setBuffer:slot.flagBuf offset:0 atIndex:8];
                    [enc dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                }
                if (wantResize) {
                    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    ResizeParams rp{w, h, uint32_t(crop_x), uint32_t(crop_y),
                                    uint32_t(crop_w), uint32_t(crop_h), uint32_t(out_w), uint32_t(out_h)};
                    [enc setComputePipelineState:pipelineResizeH];
                    [enc setBuffer:slot.frame offset:0 atIndex:0];
                    [enc setBuffer:slot.resizeMid offset:0 atIndex:1];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:2];
                    [enc setBuffer:slot.filterX.spans offset:0 atIndex:3];
                    [enc setBuffer:slot.filterX.taps offset:0 atIndex:4];
                    [enc dispatchThreads:MTLSizeMake(out_w, crop_h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                    [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
                    [enc setComputePipelineState:(outRGBA16 ? pipelineResizeVRGBA16 : pipelineResizeV)];
                    [enc setBuffer:slot.resizeMid offset:0 atIndex:0];
                    [enc setBuffer:slot.resizeOut offset:0 atIndex:1];
                    [enc setBytes:&rp length:sizeof(rp) atIndex:2];
                    [enc setBuffer:slot.filterY.spans offset:0 atIndex:3];
                    [enc setBuffer:slot.filterY.taps offset:0 atIndex:4];
                    [enc setBuffer:slot.flagBuf offset:0 atIndex:5];
                    [enc dispatchThreads:MTLSizeMake(out_w, out_h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                }
                [enc endEncoding];
            } else {
                // Unexpected custom fin_ops fallback
                if (denHit) {
                    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                    [blit copyFromBuffer:slot.densityBuf sourceOffset:0 toBuffer:slot.frame destinationOffset:0 size:bytes];
                    [blit endEncoding];
                }
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                encodeFastOps(enc, w, h, config, fin_ops, n_fin, nil, slot.frame,
                              grainSource, slot.b, slot.hbuf, slot.sbuf, buffers);
                [enc endEncoding];
            }
        }

        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted ||
            *static_cast<const uint32_t *>(slot.flagBuf.contents) != 0) {
            if (slotIdx == kLargeSlot) slot.reset();
            else slot.resetKeys();
            return 0;
        }
        if (canCache) {
            if (!denHit && !optHit && useSrcCache && slot.inputBuf) slot.srcKey = src_key;
            if (!denHit && !optHit && slot.exposureBuf && opt_key) slot.optKey = opt_key;
            if (!denHit && slot.densityBuf && den_key) slot.denKey = den_key;
            if (n_grain > 0 && !grainHit && slot.grainBuf && grain_key) slot.grainKey = grain_key;
        }

        if (outRGBA16) {
            if (wantResize) {
                memcpy(out, slot.resizeOut.contents, size_t(out_w) * out_h * 8);
            } else {
                memcpy(out, slot.rgbaOut.contents, size_t(finalW) * finalH * 8);
            }
        } else if (wantResize) {
            memcpy(out, slot.resizeOut.contents, size_t(out_w) * out_h * 12);
        } else if (wantCrop) {
            const float *src = static_cast<const float *>(slot.frame.contents);
            float *dst = static_cast<float *>(out);
            for (int row = 0; row < crop_h; ++row) {
                memcpy(dst + size_t(row) * crop_w * 3,
                       src + (size_t(crop_y + row) * w + crop_x) * 3,
                       size_t(crop_w) * 12);
            }
        } else {
            memcpy(out, slot.frame.contents, bytes);
        }

        if (slotIdx == kLargeSlot) {
            if (!canCache) {
                slot.reset();
            } else if (count * 128 > gpu.recommendedMaxWorkingSetSize / 4) {
                slot.hbuf = nil;
                slot.sbuf = nil;
            }
        }
        return 1;
    }
}

} // namespace

extern "C" int fc_start(const char *source) {
    @autoreleasepool {
        gpu = MTLCreateSystemDefaultDevice();
        if (!gpu || !gpu.hasUnifiedMemory || ![gpu supportsFamily:MTLGPUFamilyApple7]) return 0;
        NSError *error = nil;
        MTLCompileOptions *options = [MTLCompileOptions new];
        if (@available(macOS 15.0, *)) options.mathMode = MTLMathModeSafe;
        else options.fastMathEnabled = NO;
        id<MTLLibrary> library = [gpu newLibraryWithSource:[NSString stringWithUTF8String:source]
                                                  options:options error:&error];
        auto makePipe = [&](NSString *name) -> id<MTLComputePipelineState> {
            id<MTLFunction> fn = [library newFunctionWithName:name];
            return fn ? [gpu newComputePipelineStateWithFunction:fn error:&error] : nil;
        };
        pipeline2d = makePipe(@"develop2d");
        pipeExpose = makePipe(@"exposeKernel");
        pipeSaveExpose = makePipe(@"saveAndExposeKernel");
        pipeExposeHal = makePipe(@"exposeHalKernel");
        pipeAccumHal = makePipe(@"accumHalKernel");
        pipeNormHal = makePipe(@"normHalKernel");
        pipeDevelop = makePipe(@"developKernel");
        pipeBox3V = makePipe(@"boxChunk3V");
        pipeBox1V = makePipe(@"boxChunk1V");
        pipeTranspose3 = makePipe(@"transpose3");
        pipeTransposeBlend3 = makePipe(@"transposeBlend3");
        pipeTranspose1 = makePipe(@"transpose1");
        pipeTransposeBlend1 = makePipe(@"transposeBlend1");
        pipeGauss3H = makePipe(@"gauss3H");
        pipeGauss3V = makePipe(@"gauss3V");
        pipeGauss1H = makePipe(@"gauss1H");
        pipeGauss1V = makePipe(@"gauss1V");
        pipeGauss3PerChH = makePipe(@"gauss3PerChH");
        pipeGauss3PerChV = makePipe(@"gauss3PerChV");
        pipeDownsample3 = makePipe(@"downsampleBox3");
        pipeUpsampleBlend3 = makePipe(@"upsampleCatmullBlend3");
        pipeGrainNoise = makePipe(@"grainNoiseKernel");
        pipeGrainFilterV = makePipe(@"grainFilterVKernel");
        pipeGrainFilterH = makePipe(@"grainFilterHKernel");
        pipeFinishFloat = makePipe(@"finishFloatKernel");
        pipeFinishRGBA16 = makePipe(@"finishRGBA16Kernel");
        pipelineResizeH = makePipe(@"resizeH");
        pipelineResizeV = makePipe(@"resizeV");
        pipelineResizeVRGBA16 = makePipe(@"resizeVRGBA16");
        if (!pipeline2d || !pipeExpose || !pipeSaveExpose || !pipeExposeHal || !pipeAccumHal ||
            !pipeNormHal || !pipeDevelop || !pipeBox3V || !pipeBox1V || !pipeTranspose3 ||
            !pipeTransposeBlend3 || !pipeTranspose1 || !pipeTransposeBlend1 || !pipeGauss3H ||
            !pipeGauss3V || !pipeGauss1H || !pipeGauss1V || !pipeGauss3PerChH || !pipeGauss3PerChV ||
            !pipeDownsample3 || !pipeUpsampleBlend3 || !pipeGrainNoise || !pipeGrainFilterV ||
            !pipeGrainFilterH || !pipeFinishFloat || !pipeFinishRGBA16 || !pipelineResizeH ||
            !pipelineResizeV || !pipelineResizeVRGBA16) {
            fprintf(stderr, "Metal preview unavailable: %s\n",
                    error.localizedDescription.UTF8String ?: "Missing shader");
            return -1;
        }
        queue = [gpu newCommandQueue];
        return queue ? 1 : -1;
    }
}

// Params and Pass are both 128 bytes (see preview.metal). Uncached entry point
// retained for direct shader tests (metal._run) — uses fast kernels so tests verify them too.
extern "C" int fc_run(const uint32_t *config, const uint8_t *ops, uint32_t steps,
                      const float *image, float *out, const void **tables, const size_t *lengths) {
    @autoreleasepool {
        const uint32_t w = config[0], h = config[1];
        const size_t count = size_t(w) * h, bytes = count * 3 * sizeof(float);
        const bool needHal = hasOp(ops, steps, 12);
        if (!queue || !count || count > INT32_MAX / 3 || count * 16 > gpu.maxBufferLength ||
            count * (needHal ? 76 : 44) > gpu.recommendedMaxWorkingSetSize / 2) return 0;
        id<MTLBuffer> frame = [gpu newBufferWithBytes:image length:bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> a = [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate];
        id<MTLBuffer> b = [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate];
        id<MTLBuffer> hbuf = needHal ? [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate] : a;
        id<MTLBuffer> sbuf = needHal ? [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate] : b;
        if (!frame || !a || !b || !hbuf || !sbuf) return 0;
        id<MTLBuffer> buffers[5];
        for (unsigned i = 0; i < 5; i++) {
            buffers[i] = [gpu newBufferWithBytes:tables[i] length:lengths[i] options:MTLResourceStorageModeShared];
            if (!buffers[i]) return 0;
        }
        id<MTLCommandBuffer> command = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
        if (!encoder) return 0;
        encodeFastOps(encoder, w, h, config, ops, steps, nil, frame, a, b, hbuf, sbuf, buffers);
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out, frame.contents, bytes);
        return 1;
    }
}

extern "C" int fc_run_cached(uint64_t opt_key, uint64_t den_key, uint64_t grain_key,
                             const uint64_t *table_keys, const uint32_t *config,
                             const uint8_t *opt_ops, uint32_t n_opt,
                             const uint8_t *den_ops, uint32_t n_den,
                             const uint8_t *grain_ops, uint32_t n_grain,
                             const uint8_t *fin_ops, uint32_t n_fin,
                             const float *image, float *out,
                             const void **tables, const size_t *lengths,
                             int crop_x, int crop_y, int crop_w, int crop_h,
                             int out_w, int out_h) {
    return runCachedImpl(0, opt_key, den_key, grain_key, table_keys, config,
                         opt_ops, n_opt, den_ops, n_den, grain_ops, n_grain, fin_ops, n_fin,
                         image, out, false, tables, lengths,
                         crop_x, crop_y, crop_w, crop_h, out_w, out_h);
}

extern "C" int fc_run_cached_v2(uint64_t src_key, uint64_t opt_key, uint64_t den_key, uint64_t grain_key,
                                const uint64_t *table_keys, const uint32_t *config,
                                const uint8_t *opt_ops, uint32_t n_opt,
                                const uint8_t *den_ops, uint32_t n_den,
                                const uint8_t *grain_ops, uint32_t n_grain,
                                const uint8_t *fin_ops, uint32_t n_fin,
                                const float *image, void *out, int out_rgba16,
                                const void **tables, const size_t *lengths,
                                int crop_x, int crop_y, int crop_w, int crop_h,
                                int out_w, int out_h) {
    return runCachedImpl(src_key, opt_key, den_key, grain_key, table_keys, config,
                         opt_ops, n_opt, den_ops, n_den, grain_ops, n_grain, fin_ops, n_fin,
                         image, out, out_rgba16 != 0, tables, lengths,
                         crop_x, crop_y, crop_w, crop_h, out_w, out_h);
}

extern "C" void fc_trim(void) {
    @autoreleasepool {
        for (int idx : {kDetailSlot, kLargeSlot}) {
            std::lock_guard<std::mutex> lock(slots[idx].mtx);
            slots[idx].reset();
        }
        {
            std::lock_guard<std::mutex> lock(lutMutex);
            lutCache.clear();
        }
        malloc_zone_pressure_relief(nullptr, 0);
    }
}
