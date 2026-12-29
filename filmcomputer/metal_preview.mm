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

static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline2d;
static id<MTLComputePipelineState> pipelineResizeH;
static id<MTLComputePipelineState> pipelineResizeV;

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
    if (lutCache.size() >= 48) {
        auto oldest = lutCache.begin();
        for (auto cur = lutCache.begin(); cur != lutCache.end(); ++cur) {
            if (cur->second.stamp < oldest->second.stamp) oldest = cur;
        }
        lutCache.erase(oldest);
    }
    lutCache[key] = {buf, ++lutClock};
    return buf;
}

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
    uint64_t optKey = 0, denKey = 0, grainKey = 0;
    uint64_t stamp = 0;
    bool busy = false;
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
    AxisFilter filterX, filterY;

    void resetKeys() {
        optKey = denKey = grainKey = 0;
    }

    void reset() {
        resetKeys();
        w = h = 0;
        frame = a = b = nil;
        hbuf = sbuf = nil;
        exposureBuf = densityBuf = grainBuf = nil;
        resizeMid = resizeOut = nil;
        filterX = {};
        filterY = {};
    }

    bool ensureBase(uint32_t width, uint32_t height) {
        const size_t count = size_t(width) * height;
        if (w == width && h == height && frame && a && b) return true;
        resetKeys();
        hbuf = nil;
        sbuf = nil;
        exposureBuf = nil;
        densityBuf = nil;
        grainBuf = nil;
        resizeMid = nil;
        resizeOut = nil;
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

// Slots 0..2 handle preview sizes (<= 2.5 MP); slot 3 handles medium/detail tiles (<= 10 MP);
// slot 4 handles full-size settled frames (> 10 MP).
static constexpr int kPreviewSlots = 3;
static constexpr int kDetailSlot = 3;
static constexpr int kLargeSlot = 4;
static constexpr int kTotalSlots = 5;
static constexpr size_t kPreviewThreshold = 2500000;
static constexpr size_t kDetailThreshold = 10000000;
static std::mutex poolMutex;
static Slot slots[kTotalSlots];
static uint64_t slotClock = 0;

static int acquireSlot(uint32_t w, uint32_t h, uint64_t optKey, uint64_t denKey) {
    const size_t count = size_t(w) * h;
    if (count > kDetailThreshold) {
        return kLargeSlot;
    }
    if (count > kPreviewThreshold) {
        return kDetailSlot;
    }
    std::lock_guard<std::mutex> lock(poolMutex);
    // 1. Exact cache hit on an idle slot
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && slots[i].w == w && slots[i].h == h &&
            ((denKey && slots[i].denKey == denKey) || (optKey && slots[i].optKey == optKey))) {
            slots[i].busy = true;
            slots[i].stamp = ++slotClock;
            return i;
        }
    }
    // 2. Same dimensions on an idle slot
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && slots[i].w == w && slots[i].h == h) {
            slots[i].busy = true;
            slots[i].stamp = ++slotClock;
            return i;
        }
    }
    // 3. LRU idle slot
    int chosen = -1;
    for (int i = 0; i < kPreviewSlots; ++i) {
        if (!slots[i].busy && (chosen < 0 || slots[i].stamp < slots[chosen].stamp)) chosen = i;
    }
    if (chosen < 0) {
        // All busy: pick matching size or oldest and wait on its mutex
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

static void encodeOps(id<MTLComputeCommandEncoder> encoder, uint32_t w, uint32_t h,
                      const uint8_t *ops, uint32_t steps, bool barrierAfterLast) {
    const MTLSize grid = MTLSizeMake(w, h, 1);
    const MTLSize tg = MTLSizeMake(16, 8, 1);
    for (uint32_t i = 0; i < steps; ++i) {
        [encoder setBytes:ops + 128 * i length:128 atIndex:9];
        [encoder dispatchThreads:grid threadsPerThreadgroup:tg];
        if (i + 1 < steps || barrierAfterLast) {
            [encoder memoryBarrierWithScope:MTLBarrierScopeBuffers];
        }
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
        pipelineResizeH = makePipe(@"resizeH");
        pipelineResizeV = makePipe(@"resizeV");
        if (!pipeline2d || !pipelineResizeH || !pipelineResizeV) {
            fprintf(stderr, "Metal preview unavailable: %s\n",
                    error.localizedDescription.UTF8String ?: "Missing shader");
            return -1;
        }
        queue = [gpu newCommandQueue];
        return queue ? 1 : -1;
    }
}

// Params and Pass are both 128 bytes (see preview.metal). Uncached entry point
// retained for direct shader tests (metal._run).
extern "C" int fc_run(const uint32_t *config, const uint8_t *ops, uint32_t steps,
                      const float *image, float *out, const void **tables, const size_t *lengths) {
    @autoreleasepool {
        const uint32_t w = config[0], h = config[1];
        const size_t count = size_t(w) * h, bytes = count * 3 * sizeof(float);
        const bool needAux = hasOp(ops, steps, 12) || hasOp(ops, steps, 20);
        if (!queue || !count || count > INT32_MAX / 3 || count * 16 > gpu.maxBufferLength ||
            count * (needAux ? 76 : 44) > gpu.recommendedMaxWorkingSetSize / 2) return 0;
        id<MTLBuffer> frame = [gpu newBufferWithBytes:image length:bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> a = [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate];
        id<MTLBuffer> b = [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate];
        id<MTLBuffer> hbuf = needAux ? [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate] : a;
        id<MTLBuffer> sbuf = needAux ? [gpu newBufferWithLength:16 * count options:MTLResourceStorageModePrivate] : b;
        if (!frame || !a || !b || !hbuf || !sbuf) return 0;
        id<MTLBuffer> buffers[5];
        for (unsigned i = 0; i < 5; i++) {
            buffers[i] = [gpu newBufferWithBytes:tables[i] length:lengths[i] options:MTLResourceStorageModeShared];
            if (!buffers[i]) return 0;
        }
        id<MTLCommandBuffer> command = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
        if (!encoder) return 0;
        [encoder setComputePipelineState:pipeline2d];
        [encoder setBuffer:frame offset:0 atIndex:0];
        [encoder setBuffer:a offset:0 atIndex:1];
        [encoder setBuffer:b offset:0 atIndex:2];
        [encoder setBytes:config length:128 atIndex:3];
        for (unsigned i = 0; i < 5; i++) [encoder setBuffer:buffers[i] offset:0 atIndex:4 + i];
        [encoder setBuffer:hbuf offset:0 atIndex:10];
        [encoder setBuffer:sbuf offset:0 atIndex:11];
        encodeOps(encoder, w, h, ops, steps, false);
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
    @autoreleasepool {
        const uint32_t w = config[0], h = config[1];
        const size_t count = size_t(w) * h, bytes = count * 3 * sizeof(float);
        const bool needHal = hasOp(opt_ops, n_opt, 12);
        const bool needTwoPop = hasOp(grain_ops, n_grain, 20);
        const bool needAux = needHal || needTwoPop;
        const size_t basePerPx = needAux ? 76 : 44;
        const size_t cachePerPx = basePerPx + 40;
        if (!queue || !count || count > INT32_MAX / 3 || count * 16 > gpu.maxBufferLength) return 0;
        if (count * basePerPx > gpu.recommendedMaxWorkingSetSize / 2) return 2;

        id<MTLBuffer> buffers[5];
        for (unsigned i = 0; i < 5; i++) {
            buffers[i] = getLutBuffer(table_keys[i], tables[i], lengths[i]);
            if (!buffers[i]) return 0;
        }

        const int slotIdx = acquireSlot(w, h, opt_key, den_key);
        Slot &slot = slots[slotIdx];
        std::unique_lock<std::mutex> lock(slot.mtx);
        struct Guard {
            int idx;
            ~Guard() { releaseSlot(idx); }
        } guard{slotIdx};

        if (!slot.ensureBase(w, h)) return 0;

        // Allow GPU stage caching when buffers (including spectral halation scratch) fit within half the working set.
        const bool canCache = (count * cachePerPx) <= (gpu.recommendedMaxWorkingSetSize / 2);
        const bool denHit = canCache && den_key && slot.denKey == den_key && slot.densityBuf != nil;
        const bool optHit = !denHit && canCache && opt_key && slot.optKey == opt_key && slot.exposureBuf != nil;
        const bool grainHit = !needTwoPop && canCache && n_grain > 0 && grain_key && slot.grainKey == grain_key && slot.grainBuf != nil;

        if (canCache) {
            if (!denHit && !optHit && !slot.exposureBuf)
                slot.exposureBuf = [gpu newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            if (!denHit && !slot.densityBuf)
                slot.densityBuf = [gpu newBufferWithLength:bytes options:MTLResourceStorageModePrivate];
            if (!needTwoPop && n_grain > 0 && !grainHit && !slot.grainBuf)
                slot.grainBuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
        } else {
            slot.resetKeys();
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
        if (wantResize) {
            const size_t midBytes = size_t(out_w) * crop_h * 16;
            const size_t outBytes = size_t(out_w) * out_h * 12;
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
        }

        if (!denHit && !optHit) {
            memcpy(slot.frame.contents, image, bytes);
        }

        id<MTLCommandBuffer> command = [queue commandBuffer];
        if (!command) return 0;

        const bool runAux = (!denHit && !optHit && needHal) || (n_grain > 0 && needTwoPop);
        if (runAux) {
            if (!slot.hbuf) slot.hbuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
            if (!slot.sbuf) slot.sbuf = [gpu newBufferWithLength:count * 16 options:MTLResourceStorageModePrivate];
            if (!slot.hbuf || !slot.sbuf) return 0;
        }
        auto bindCompute = [&](id<MTLComputeCommandEncoder> enc, id<MTLBuffer> bufA) {
            [enc setComputePipelineState:pipeline2d];
            [enc setBuffer:slot.frame offset:0 atIndex:0];
            [enc setBuffer:bufA offset:0 atIndex:1];
            [enc setBuffer:slot.b offset:0 atIndex:2];
            [enc setBytes:config length:128 atIndex:3];
            for (unsigned i = 0; i < 5; i++) [enc setBuffer:buffers[i] offset:0 atIndex:4 + i];
            [enc setBuffer:(slot.hbuf ?: bufA) offset:0 atIndex:10];
            [enc setBuffer:(slot.sbuf ?: slot.b) offset:0 atIndex:11];
        };

        if (denHit) {
            id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
            [blit copyFromBuffer:slot.densityBuf sourceOffset:0 toBuffer:slot.frame destinationOffset:0 size:bytes];
            [blit endEncoding];
        } else {
            if (optHit) {
                id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                [blit copyFromBuffer:slot.exposureBuf sourceOffset:0 toBuffer:slot.frame destinationOffset:0 size:bytes];
                [blit endEncoding];
            } else if (n_opt > 0) {
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                bindCompute(enc, slot.a);
                encodeOps(enc, w, h, opt_ops, n_opt, false);
                [enc endEncoding];
                if (slot.exposureBuf && opt_key) {
                    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                    [blit copyFromBuffer:slot.frame sourceOffset:0 toBuffer:slot.exposureBuf destinationOffset:0 size:bytes];
                    [blit endEncoding];
                }
            }
            if (n_den > 0) {
                id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
                bindCompute(enc, slot.a);
                encodeOps(enc, w, h, den_ops, n_den, false);
                [enc endEncoding];
                if (slot.densityBuf && den_key) {
                    id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                    [blit copyFromBuffer:slot.frame sourceOffset:0 toBuffer:slot.densityBuf destinationOffset:0 size:bytes];
                    [blit endEncoding];
                }
            }
        }

        if (n_grain > 0 && !grainHit) {
            id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
            bindCompute(enc, slot.a);
            encodeOps(enc, w, h, grain_ops, n_grain, false);
            [enc endEncoding];
            if (!needTwoPop && slot.grainBuf && grain_key) {
                id<MTLBlitCommandEncoder> blit = [command blitCommandEncoder];
                [blit copyFromBuffer:slot.a sourceOffset:0 toBuffer:slot.grainBuf destinationOffset:0 size:count * 16];
                [blit endEncoding];
            }
        }

        if (n_fin > 0) {
            id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
            id<MTLBuffer> grainSource = (grainHit && slot.grainBuf) ? slot.grainBuf : slot.a;
            bindCompute(enc, grainSource);
            encodeOps(enc, w, h, fin_ops, n_fin, false);
            [enc endEncoding];
        }

        if (wantResize) {
            ResizeParams rp{w, h, uint32_t(crop_x), uint32_t(crop_y),
                            uint32_t(crop_w), uint32_t(crop_h), uint32_t(out_w), uint32_t(out_h)};
            id<MTLComputeCommandEncoder> enc = [command computeCommandEncoder];
            [enc setComputePipelineState:pipelineResizeH];
            [enc setBuffer:slot.frame offset:0 atIndex:0];
            [enc setBuffer:slot.resizeMid offset:0 atIndex:1];
            [enc setBytes:&rp length:sizeof(rp) atIndex:2];
            [enc setBuffer:slot.filterX.spans offset:0 atIndex:3];
            [enc setBuffer:slot.filterX.taps offset:0 atIndex:4];
            [enc dispatchThreads:MTLSizeMake(out_w, crop_h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
            [enc memoryBarrierWithScope:MTLBarrierScopeBuffers];
            [enc setComputePipelineState:pipelineResizeV];
            [enc setBuffer:slot.resizeMid offset:0 atIndex:0];
            [enc setBuffer:slot.resizeOut offset:0 atIndex:1];
            [enc setBytes:&rp length:sizeof(rp) atIndex:2];
            [enc setBuffer:slot.filterY.spans offset:0 atIndex:3];
            [enc setBuffer:slot.filterY.taps offset:0 atIndex:4];
            [enc dispatchThreads:MTLSizeMake(out_w, out_h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
            [enc endEncoding];
        }

        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) {
            if (slotIdx == kLargeSlot) slot.reset();
            else slot.resetKeys();
            return 0;
        }
        if (canCache) {
            if (!denHit && !optHit && slot.exposureBuf && opt_key) slot.optKey = opt_key;
            if (!denHit && slot.densityBuf && den_key) slot.denKey = den_key;
            if (!needTwoPop && n_grain > 0 && !grainHit && slot.grainBuf && grain_key) slot.grainKey = grain_key;
        }
        if (wantResize) {
            memcpy(out, slot.resizeOut.contents, size_t(out_w) * out_h * 12);
        } else if (wantCrop) {
            const float *src = static_cast<const float *>(slot.frame.contents);
            for (int row = 0; row < crop_h; ++row) {
                memcpy(out + size_t(row) * crop_w * 3,
                       src + (size_t(crop_y + row) * w + crop_x) * 3,
                       size_t(crop_w) * 12);
            }
        } else {
            memcpy(out, slot.frame.contents, bytes);
        }
        // Release transient large-slot halation scratch (32 B/px) immediately,
        // and drop uncacheable large frames instead of pinning gigabytes.
        if (slotIdx == kLargeSlot) {
            if (!canCache) {
                slot.reset();
            } else {
                slot.hbuf = nil;
                slot.sbuf = nil;
            }
        }
        return 1;
    }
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
