#import <Metal/Metal.h>
#include "Material.hpp"
#include "Preview.h"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>

namespace pad {
const Texel *printerLUT(Material &, Knobs);
double gaussian(double, vector<float> &);
array<uint64_t, 2> philox(uint32_t);
double grainKernel(vector<float> &, double, double, double);
double previewGrain(float *, int, int, const Optics &, double, uint32_t, double);

namespace {
using Buffer = id<MTLBuffer>;
using Pipeline = id<MTLComputePipelineState>;
using Encoder = id<MTLComputeCommandEncoder>;

struct Kernels {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    Pipeline expose, scatter, scatterGaussV, scatterGaussH;
    Pipeline boxChunk3V, boxChunk1V, transpose3, transpose1;
    Pipeline downsampleBox3, upsampleCatmullBlend3, downsampleTileRGBA16;
    Pipeline develop, finish, neutral, grainNoise, grainFilter, grainFilterVTiled, grainFilterHTiled;

    Kernels() {
        id<MTLLibrary> library = [device newDefaultLibrary];
        auto build = [&](NSString *name) -> Pipeline {
            id<MTLFunction> function = [library newFunctionWithName:name];
            return function ? [device newComputePipelineStateWithFunction:function error:nil] : nil;
        };
        expose = build(@"exposeFilm");
        scatter = build(@"scatterLight");
        scatterGaussV = build(@"scatterGaussV");
        scatterGaussH = build(@"scatterGaussH");
        boxChunk3V = build(@"boxChunk3V");
        boxChunk1V = build(@"boxChunk1V");
        transpose3 = build(@"transpose3");
        transpose1 = build(@"transpose1");
        downsampleBox3 = build(@"downsampleBox3");
        upsampleCatmullBlend3 = build(@"upsampleCatmullBlend3");
        downsampleTileRGBA16 = build(@"downsampleTileRGBA16");
        develop = build(@"developFilm");
        finish = build(@"finishPrint");
        neutral = build(@"neutralPrint");
        grainNoise = build(@"grainNoise");
        grainFilter = build(@"grainFilter");
        grainFilterVTiled = build(@"grainFilterVTiled");
        grainFilterHTiled = build(@"grainFilterHTiled");
    }
    bool ready() const {
        return queue && expose && scatter && scatterGaussV && scatterGaussH &&
               boxChunk3V && boxChunk1V && transpose3 && transpose1 &&
               downsampleBox3 && upsampleCatmullBlend3 && downsampleTileRGBA16 &&
               develop && finish && neutral && grainNoise && grainFilter &&
               grainFilterVTiled && grainFilterHTiled;
    }
};

static const Kernels &sharedKernels() {
    static const Kernels kernels;
    return kernels;
}

static uint32_t boxChunkSize(uint32_t width, uint32_t length, uint32_t radius) {
    if (length <= 256) return length;
    uint32_t targetChunks = std::max(1u, std::min(16u, 65536u / std::max(width, 1u)));
    uint32_t chunk = (length + targetChunks - 1u) / targetChunks;
    chunk = std::max(chunk, std::max(128u, 3u * radius));
    return std::min(length, chunk);
}

static int fold4Box(const int radii[4], float outTaps[25]) {
    double cur[51] = {};
    int curR = 0;
    cur[0] = 1.0;
    for (int k = 0; k < 4; ++k) {
        int r = radii[k];
        int nextR = curR + r;
        double next[51] = {};
        double inv = 1.0 / double(2 * r + 1);
        for (int i = -curR; i <= curR; ++i) {
            double v = cur[i + curR] * inv;
            for (int j = -r; j <= r; ++j) next[i + j + nextR] += v;
        }
        for (int i = 0; i <= 2 * nextR; ++i) cur[i] = next[i];
        curR = nextR;
    }
    for (int i = 0; i < 25; ++i) outTaps[i] = (i <= curR) ? float(cur[curR + i]) : 0.f;
    return curR;
}

static void sigmaTo4Box(double sigma, int outRadii[4]) {
    double v = 3.0 * sigma * sigma + 1.0;
    int low = int((sqrt(v) - 1.0) / 2.0) * 2 + 1;
    int count = int(lrint(4.0 * (v - low * low) / (4.0 * low + 4.0)));
    for (int k = 0; k < 4; ++k) outRadii[k] = max(0, low / 2 + (k < count ? 1 : 0));
}

struct TileEngine {
    const Kernels &kernels;
    int w = 0, h = 0;
    size_t capacity = 0;
    Buffer input, exposure, density, temp, boxes, grain, view, filmCurve, paperCurve, exposureTable, lampBuffer;
    Buffer halBuf, halTirTable, halPlateTable, grainTapsBuf;
    bool grainShared = false;
    Material *stock = nullptr;
    int filtered = 0;
    double gate = 0, diffusion = 0, halation = 0, optPitch = 0;
    double grainUm = 0, grainCorr = 0, grainPitch = 0, grainScale = 0, areaScale = 0;
    uint32_t grainSeed = 0, grainOriginX = 0, grainOriginY = 0, grainFullW = 0;
    bool grainValid = false;
    bool densityValid = false;
    bool opticalValid = false;
    float densityShift[3] = {0, 0, 0};
    double lampWarmth = 0, lampTint = 0;

    explicit TileEngine(const Kernels &k) : kernels(k) {}

    Buffer buffer(size_t size, const void *data = nullptr) const {
        Buffer b = data ? [kernels.device newBufferWithBytes:data length:size options:MTLResourceStorageModeShared]
                        : [kernels.device newBufferWithLength:size options:MTLResourceStorageModeShared];
        if (!b) throw bad_alloc();
        return b;
    }
    Buffer privateBuffer(size_t size) const {
        Buffer b = [kernels.device newBufferWithLength:size options:MTLResourceStorageModePrivate];
        if (!b) throw bad_alloc();
        return b;
    }
    template<class T> Buffer upload(const vector<T> &values) const {
        return buffer(values.size() * sizeof(T), values.data());
    }

    void invalidatePixels() {
        opticalValid = false;
        densityValid = false;
        grainValid = false;
    }

    void invalidate() {
        stock = nullptr;
        opticalValid = false;
        densityValid = false;
        grainValid = false;
        lampBuffer = nil;
        exposureTable = nil;
        halTirTable = nil;
        halPlateTable = nil;
    }

    uint64_t tileBytes() const {
        return input.length + exposure.length + density.length + temp.length +
               boxes.length + grain.length + halBuf.length;
    }

    void ensureTile(int width, int height, bool allocateInput) {
        size_t pixels = size_t(width) * height;
        if (w != width || h != height) {
            invalidatePixels();
            w = width;
            h = height;
        }
        if (pixels > capacity) {
            capacity = pixels;
            if (allocateInput) input = nil;
            exposure = nil;
            density = nil;
            temp = nil;
            boxes = nil;
            grain = nil;
            halBuf = nil;
            grainShared = false;
            invalidatePixels();
        }
        if (allocateInput && !input) {
            input = buffer(capacity * 12);
        }
    }

    void launch(Encoder encoder, Pipeline pipeline, Buffer src, Buffer dst) const {
        [encoder setComputePipelineState:pipeline];
        if (src) [encoder setBuffer:src offset:0 atIndex:1];
        [encoder setBuffer:dst offset:0 atIndex:2];
        [encoder dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
    }

    void dispatchGaussVH(Encoder e, Buffer srcField, Buffer dstField, OpticalPass &k, int blendMode) const {
        k.horizontal = 0; k.blend = 0;
        [e setComputePipelineState:kernels.scatterGaussV];
        [e setBuffer:srcField offset:0 atIndex:1];
        [e setBuffer:temp offset:0 atIndex:2];
        [e setBytes:&k length:sizeof(k) atIndex:3];
        [e dispatchThreadgroups:MTLSizeMake((w + 15) / 16, (h + 15) / 16, 1) threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];

        k.horizontal = 1; k.blend = blendMode;
        [e setComputePipelineState:kernels.scatterGaussH];
        [e setBuffer:temp offset:0 atIndex:1];
        [e setBuffer:dstField offset:0 atIndex:2];
        [e setBytes:&k length:sizeof(k) atIndex:3];
        [e dispatchThreadgroups:MTLSizeMake((w + 127) / 128, h, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    }

    void dispatchBox3V(Encoder e, uint32_t bw, uint32_t bh, int radius, Buffer src, Buffer dst) const {
        uint32_t chunk = boxChunkSize(bw, bh, uint32_t(radius));
        uint32_t chunksY = (bh + chunk - 1u) / chunk;
        PadBoxPass bp{bw, bh, uint32_t(radius), chunk, 0u, 1.f / float(2 * radius + 1), 0u, 0u};
        [e setComputePipelineState:kernels.boxChunk3V];
        [e setBuffer:src offset:0 atIndex:1];
        [e setBuffer:dst offset:0 atIndex:2];
        [e setBytes:&bp length:sizeof(bp) atIndex:3];
        [e dispatchThreads:MTLSizeMake(bw, chunksY, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    }

    void dispatchBox1V(Encoder e, uint32_t bw, uint32_t bh, int radius, uint32_t channel, Buffer src, Buffer dst) const {
        uint32_t chunk = boxChunkSize(bw, bh, uint32_t(radius));
        uint32_t chunksY = (bh + chunk - 1u) / chunk;
        PadBoxPass bp{bw, bh, uint32_t(radius), chunk, channel, 1.f / float(2 * radius + 1), 0u, 0u};
        [e setComputePipelineState:kernels.boxChunk1V];
        [e setBuffer:src offset:0 atIndex:1];
        [e setBuffer:dst offset:0 atIndex:2];
        [e setBytes:&bp length:sizeof(bp) atIndex:3];
        [e dispatchThreads:MTLSizeMake(bw, chunksY, 1) threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
    }

    void dispatchTranspose(Encoder e, Pipeline pipe, uint32_t srcW, uint32_t srcH,
                           uint32_t blend, uint32_t channel, V amount, Buffer src, Buffer dst) const {
        PadTransposePass tp{srcW, srcH, blend, channel, {float(amount[0]), float(amount[1]), float(amount[2]), 0.f}};
        [e setComputePipelineState:pipe];
        [e setBuffer:src offset:0 atIndex:1];
        [e setBuffer:dst offset:0 atIndex:2];
        [e setBytes:&tp length:sizeof(tp) atIndex:3];
        [e dispatchThreadgroups:MTLSizeMake((srcW + 15u) / 16u, (srcH + 15u) / 16u, 1)
          threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
    }

    void blurBoxChannel(Encoder e, Buffer field, int c, double sigma, double amount, bool inhibit) {
        if (!boxes) boxes = privateBuffer(capacity * 16);
        int radii[4];
        sigmaTo4Box(sigma, radii);
        V amt{}; amt[c] = amount;
        uint32_t W = uint32_t(w), H = uint32_t(h);
        dispatchBox1V(e, W, H, radii[0], uint32_t(c), field, temp);
        dispatchBox1V(e, W, H, radii[1], 4u, temp, boxes);
        dispatchBox1V(e, W, H, radii[2], 4u, boxes, temp);
        dispatchBox1V(e, W, H, radii[3], 4u, temp, boxes);
        dispatchTranspose(e, kernels.transpose1, W, H, 0u, uint32_t(c), amt, boxes, temp);
        dispatchBox1V(e, H, W, radii[0], 4u, temp, boxes);
        dispatchBox1V(e, H, W, radii[1], 4u, boxes, temp);
        dispatchBox1V(e, H, W, radii[2], 4u, temp, boxes);
        dispatchBox1V(e, H, W, radii[3], 4u, boxes, temp);
        dispatchTranspose(e, kernels.transpose1, H, W, inhibit ? 2u : 1u, uint32_t(c), amt, temp, field);
    }

    // Scalar CPU taps with RGB packed into each Metal pass. Broad backing
    // reflections and high-MP asymmetric kernels use the O(1) four-box cascade
    // or Catmull-Rom pyramid for huge halos.
    void blur(Encoder e, Buffer field, V sigma, V amount, bool inhibit = false) {
        blurFrom(e, field, field, sigma, amount, inhibit ? 2 : 1);
    }

    void blurFrom(Encoder e, Buffer srcField, Buffer dstField, V sigma, V amount, int blendMode) {
        if (amount == V{}) return;
        bool inhibit = blendMode == 2;
        if (sigma[0] > 6 && sigma[0] == sigma[1] && sigma[1] == sigma[2]) {
            int radii[4];
            sigmaTo4Box(sigma[0], radii);
            int sumR = radii[0] + radii[1] + radii[2] + radii[3];
            if (sumR <= 24) {
                float folded[25];
                int fr = fold4Box(radii, folded);
                OpticalPass k{};
                k.radius = fr;
                for (int c = 0; c < 3; c++) {
                    k.amount[c] = float(amount[c]);
                    for (int t = 0; t <= fr; t++) k.weights[t][c] = folded[t];
                }
                dispatchGaussVH(e, srcField, dstField, k, blendMode);
                return;
            }
            if (!boxes) boxes = privateBuffer(capacity * 16);
            uint32_t W = uint32_t(w), H = uint32_t(h);
            double totalVar = 0.0;
            for (int k = 0; k < 4; ++k) {
                double wid = 2.0 * radii[k] + 1.0;
                totalVar += (wid * wid - 1.0) / 12.0;
            }
            double effSigma = sqrt(totalVar);
            uint32_t ds = 1;
            (void)effSigma;

            if (ds > 1) {
                uint32_t sw = max(4u, W / ds), sh = max(4u, H / ds);
                double sx = double(W) / double(sw), sy = double(H) / double(sh);
                double sigX = sqrt(max(0.25, totalVar - (sx * sx - 1.0) / 12.0)) / sx;
                double sigY = sqrt(max(0.25, totalVar - (sy * sy - 1.0) / 12.0)) / sy;
                int radX[4], radY[4];
                sigmaTo4Box(sigX, radX);
                sigmaTo4Box(sigY, radY);
                PadPyramidPass pp{W, H, sw, sh, uint32_t(blendMode), 0u, 0u, 0u,
                                  {float(amount[0]), float(amount[1]), float(amount[2]), 0.f}};
                [e setComputePipelineState:kernels.downsampleBox3];
                [e setBuffer:srcField offset:0 atIndex:1];
                [e setBuffer:temp offset:0 atIndex:2];
                [e setBytes:&pp length:sizeof(pp) atIndex:3];
                [e dispatchThreads:MTLSizeMake(sw, sh, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                dispatchBox3V(e, sw, sh, radY[0], temp, boxes);
                dispatchBox3V(e, sw, sh, radY[1], boxes, temp);
                dispatchBox3V(e, sw, sh, radY[2], temp, boxes);
                dispatchBox3V(e, sw, sh, radY[3], boxes, temp);
                dispatchTranspose(e, kernels.transpose3, sw, sh, 0u, 0u, amount, temp, boxes);
                dispatchBox3V(e, sh, sw, radX[0], boxes, temp);
                dispatchBox3V(e, sh, sw, radX[1], temp, boxes);
                dispatchBox3V(e, sh, sw, radX[2], boxes, temp);
                dispatchBox3V(e, sh, sw, radX[3], temp, boxes);
                dispatchTranspose(e, kernels.transpose3, sh, sw, 0u, 0u, amount, boxes, temp);
                [e setComputePipelineState:kernels.upsampleCatmullBlend3];
                [e setBuffer:temp offset:0 atIndex:1];
                [e setBuffer:dstField offset:0 atIndex:2];
                [e setBytes:&pp length:sizeof(pp) atIndex:3];
                [e dispatchThreads:MTLSizeMake(W, H, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                return;
            }
            dispatchBox3V(e, W, H, radii[0], srcField, temp);
            dispatchBox3V(e, W, H, radii[1], temp, boxes);
            dispatchBox3V(e, W, H, radii[2], boxes, temp);
            dispatchBox3V(e, W, H, radii[3], temp, boxes);
            dispatchTranspose(e, kernels.transpose3, W, H, 0u, 0u, amount, boxes, temp);
            dispatchBox3V(e, H, W, radii[0], temp, boxes);
            dispatchBox3V(e, H, W, radii[1], boxes, temp);
            dispatchBox3V(e, H, W, radii[2], temp, boxes);
            dispatchBox3V(e, H, W, radii[3], boxes, temp);
            dispatchTranspose(e, kernels.transpose3, H, W, uint32_t(blendMode), 0u, amount, temp, dstField);
            return;
        }
        Buffer field = dstField;
        bool anyWide = false;
        for (int c = 0; c < 3; c++) {
            if (amount[c] != 0 && sigma[c] > 6) anyWide = true;
        }
        if (anyWide) {
            bool anySmall = false;
            OpticalPass k{};
            vector<float> taps;
            for (int c = 0; c < 3; c++) {
                if (amount[c] == 0) {
                    k.weights[0][c] = 1.f;
                    continue;
                }
                if (sigma[c] > 6) {
                    int radii[4];
                    sigmaTo4Box(sigma[c], radii);
                    int sumR = radii[0] + radii[1] + radii[2] + radii[3];
                    if (sumR <= 24) {
                        float folded[25];
                        int fr = fold4Box(radii, folded);
                        anySmall = true;
                        k.amount[c] = float(amount[c]);
                        k.radius = max(k.radius, fr);
                        for (int i = 0; i <= fr; i++) k.weights[i][c] = folded[i];
                    } else {
                        blurBoxChannel(e, field, c, sigma[c], amount[c], inhibit);
                        k.weights[0][c] = 1.f;
                    }
                } else {
                    double s = sigma[c];
                    if (!inhibit && s <= .001) {
                        k.weights[0][c] = 1.f;
                        continue;
                    }
                    anySmall = true;
                    k.amount[c] = float(amount[c]);
                    if (s < .65) taps = {float(1 - s * s), float(.5 * s * s)};
                    else gaussian(s, taps);
                    k.radius = max(k.radius, int(taps.size()) - 1);
                    for (size_t i = 0; i < taps.size(); i++) k.weights[i][c] = taps[i];
                }
            }
            if (anySmall) {
                dispatchGaussVH(e, field, field, k, inhibit ? 2 : 1);
            }
            return;
        }
        OpticalPass k{};
        vector<float> taps;
        for (int c = 0; c < 3; c++) {
            k.amount[c] = float(amount[c]);
            double s = sigma[c];
            if (!inhibit && blendMode != 3 && s <= .001) k.amount[c] = 0;
            if (s <= .001) taps = {1.f};
            else if (s < .65) taps = {float(1 - s * s), float(.5 * s * s)};
            else gaussian(s, taps);
            k.radius = max(k.radius, int(taps.size()) - 1);
            for (size_t i = 0; i < taps.size(); i++) k.weights[i][c] = taps[i];
        }
        dispatchGaussVH(e, srcField, dstField, k, blendMode);
    }

    bool renderInto(Material &m, const double *x, uint32_t seed, int filter,
                    double pitch, uint32_t originX, uint32_t originY, uint32_t fullW,
                    bool allowCpuGrain, Buffer output,
                    const PadDownsamplePass *dsPass = nullptr, Buffer dsOut = nil) {
        PrintParameters p{};
        p.width = w; p.height = h; p.paper = m.paper; p.grid = filter ? 81 : m.grid;
        p.originX = originX; p.originY = originY; p.fullWidth = fullW;
        Knobs controls{x[0], x[1], x[2], x[3]};

        vector<float> grainTaps;
        int grainRadius = 0;
        bool needGrain = !m.neutral && x[4] != 0;
        bool grainDirty = false;
        bool useGpuGrain = false;
        if (needGrain) {
            const auto &o = m.optic;
            grainDirty = !grainValid || !grain ||
                grainUm != o.grain || grainCorr != o.correlation ||
                grainPitch != pitch || grainSeed != seed || areaScale != x[8] ||
                grainOriginX != originX || grainOriginY != originY || grainFullW != fullW;
            if (grainDirty) {
                double t = pitch / (2.0 * o.grain);
                double rms = sqrt(acos(-1.0)) / t * erf(t) + expm1(-t * t) / (t * t);
                grainScale = grainKernel(grainTaps, t, rms, x[8]) * o.rms;
                grainRadius = int(grainTaps.size()) - 1;
                if (!allowCpuGrain || grainRadius <= 24) {
                    useGpuGrain = true;
                } else if (allowCpuGrain && originX == 0 && originY == 0 && fullW == uint32_t(w)) {
                    vector<float> raw(size_t(w) * h * 3);
                    grainScale = previewGrain(raw.data(), w, h, o, pitch, seed, x[8]);
                    if (!grain || !grainShared) {
                        grain = buffer(capacity * 16);
                        grainShared = true;
                    }
                    auto *dst = static_cast<float *>(grain.contents);
                    size_t n = size_t(w) * h;
                    for (size_t i = 0; i < n; i++) {
                        dst[4 * i] = raw[3 * i];
                        dst[4 * i + 1] = raw[3 * i + 1];
                        dst[4 * i + 2] = raw[3 * i + 2];
                        dst[4 * i + 3] = 0.f;
                    }
                } else {
                    return false;
                }
            }
            auto keys = philox(seed);
            p.keys[0] = uint32_t(keys[0] & 0xffffffffu);
            p.keys[1] = uint32_t(keys[0] >> 32);
            p.keys[2] = uint32_t(keys[1] & 0xffffffffu);
            p.keys[3] = uint32_t(keys[1] >> 32);
            p.common = sqrtf(float(o.correlation));
            p.independent = sqrtf(1.f - float(o.correlation));
        }

        id<MTLCommandBuffer> command = [kernels.queue commandBuffer];
        Encoder e = [command computeCommandEncoder];
        if (!e) return false;
        if (m.neutral) {
            for (int c = 0; c < 3; c++) {
                p.shift[c] = float(exp2(x[0] + m.bias(m.neutralBias[c], controls)));
                for (int j = 0; j < 3; j++) p.matrix[c * 3 + j] = float(m.screen[c][j]);
            }
            [e setBytes:&p length:sizeof(p) atIndex:0];
            launch(e, kernels.neutral, input, output);
        } else {
            bool changed = stock != &m || filtered != filter;
            const auto &o = m.optic;
            if (!exposure || !density || !temp) {
                exposure = privateBuffer(capacity * 16);
                density = privateBuffer(capacity * 16);
                temp = privateBuffer(capacity * 16);
            }
            if (changed) {
                view = upload(filter ? m.displayFine() : m.display);
                filmCurve = upload(m.filmCurve);
                paperCurve = upload(m.paperCurve);
                exposureTable = upload(m.exposure(filter));
                if (m.hasSpectralHalation) {
                    halTirTable = upload(m.halTir.at(filter));
                    halPlateTable = upload(m.halPlate.at(filter));
                } else {
                    halTirTable = nil;
                    halPlateTable = nil;
                }
                lampBuffer = nil;
                opticalValid = false;
                densityValid = false;
            }
            p.strength = float(m.strength);
            p.paperEV = float(logTwo * x[1]);
            p.grain = float(x[4] * grainScale);
            copy_n(m.matrix, 9, p.matrix);
            copy_n(m.finv, 3, p.film);
            copy_n(m.pinv, 3, p.support);
            for (int c = 0; c < 3; c++)
                p.shift[c] = float(m.offsets[c] + logTwo * x[0] + (m.paper ? 0 : m.bias(m.correction[c], controls)));
            [e setBytes:&p length:sizeof(p) atIndex:0];

            bool opticalDirty = changed || !opticalValid || optPitch != pitch ||
                                gate != x[7] || diffusion != x[6] || halation != x[5];
            if (opticalDirty) {
                [e setBuffer:exposureTable offset:0 atIndex:3];
                launch(e, kernels.expose, input, exposure);
                V scatter{}, tail{}, near{}, far{};
                for (int c = 0; c < 3; c++) {
                    double breadth = sqrt(x[6]) / pitch;
                    scatter[c] = o.scatter[c] * breadth;
                    tail[c] = o.tail[c] * breadth;
                    double energy = o.energy[c] * x[5];
                    near[c] = .76 * energy;
                    far[c] = .24 * energy / (1 - .76 * energy);
                }
                if (x[6]) {
                    blur(e, exposure, scatter, {1, 1, 1});
                    blur(e, exposure, tail, o.fraction);
                }
                if (m.hasSpectralHalation) {
                    if (x[5] > 0) {
                        double eff = x[5] / m.halSliderRef;
                        if (!halBuf) halBuf = privateBuffer(capacity * 16);
                        [e setBuffer:halTirTable offset:0 atIndex:3];
                        launch(e, kernels.expose, input, halBuf);
                        for (size_t k = 0; k < m.tirWeights.size(); k++) {
                            double s = m.tirSigmas[k] / pitch;
                            double g = eff * m.tirWeights[k];
                            blurFrom(e, halBuf, exposure, {s, s, s}, {g, g, g}, 3);
                        }
                        [e setBuffer:halPlateTable offset:0 atIndex:3];
                        launch(e, kernels.expose, input, halBuf);
                        double sp = m.plateSigma / pitch;
                        blurFrom(e, halBuf, exposure, {sp, sp, sp}, {eff, eff, eff}, 3);
                        OpticalPass norm{};
                        norm.blend = 4;
                        for (int c = 0; c < 3; c++) norm.amount[c] = float(1.0 / (1.0 + eff * m.halRatios[c]));
                        [e setBytes:&norm length:sizeof(norm) atIndex:3];
                        launch(e, kernels.scatter, exposure, exposure);
                    }
                } else {
                    double a = o.back / pitch, b = o.back * 2.6 / pitch;
                    blur(e, exposure, {a, a, a}, near);
                    blur(e, exposure, {b, b, b}, far);
                }
                densityValid = false;
            }
            bool shiftChanged = !densityValid ||
                densityShift[0] != p.shift[0] || densityShift[1] != p.shift[1] || densityShift[2] != p.shift[2];
            if (shiftChanged) {
                [e setBuffer:filmCurve offset:0 atIndex:3];
                launch(e, kernels.develop, exposure, density);
                double r = o.local / pitch;
                V inhibition = o.inhibition;
                for (double &v : inhibition) v *= x[6];
                blur(e, density, {r, r, r}, inhibition, true);
            }
            if (needGrain && grainDirty && useGpuGrain) {
                if (!grain || grainShared) {
                    grain = privateBuffer(capacity * 16);
                    grainShared = false;
                }
                launch(e, kernels.grainNoise, nil, grain);
                GrainPass gp{};
                gp.radius = grainRadius;
                size_t tapBytes = grainTaps.size() * sizeof(float);
                if (!grainTapsBuf || grainTapsBuf.length < tapBytes) {
                    grainTapsBuf = buffer(max<size_t>(tapBytes, 256));
                }
                memcpy(grainTapsBuf.contents, grainTaps.data(), tapBytes);
                [e setBuffer:grainTapsBuf offset:0 atIndex:4];
                if (grainRadius <= 24) {
                    gp.horizontal = 0;
                    [e setComputePipelineState:kernels.grainFilterVTiled];
                    [e setBuffer:grain offset:0 atIndex:1];
                    [e setBuffer:temp offset:0 atIndex:2];
                    [e setBytes:&gp length:sizeof(gp) atIndex:3];
                    [e dispatchThreadgroups:MTLSizeMake((w + 15) / 16, (h + 15) / 16, 1)
                      threadsPerThreadgroup:MTLSizeMake(16, 16, 1)];
                    gp.horizontal = 1;
                    [e setComputePipelineState:kernels.grainFilterHTiled];
                    [e setBuffer:temp offset:0 atIndex:1];
                    [e setBuffer:grain offset:0 atIndex:2];
                    [e setBytes:&gp length:sizeof(gp) atIndex:3];
                    [e dispatchThreadgroups:MTLSizeMake((w + 127) / 128, h, 1)
                      threadsPerThreadgroup:MTLSizeMake(128, 1, 1)];
                } else {
                    gp.horizontal = 0;
                    [e setBytes:&gp length:sizeof(gp) atIndex:3];
                    launch(e, kernels.grainFilter, grain, temp);
                    gp.horizontal = 1;
                    [e setBytes:&gp length:sizeof(gp) atIndex:3];
                    launch(e, kernels.grainFilter, temp, grain);
                }
            }
            Buffer lamp = view;
            if (m.paper) {
                if (!lampBuffer || lampWarmth != x[2] || lampTint != x[3]) {
                    const Texel *lut = printerLUT(m, controls);
                    if (!lampBuffer || lampBuffer.length < lampSize * sizeof(Texel)) {
                        lampBuffer = buffer(lampSize * sizeof(Texel), lut);
                    } else {
                        memcpy(lampBuffer.contents, lut, lampSize * sizeof(Texel));
                    }
                    lampWarmth = x[2]; lampTint = x[3];
                }
                lamp = lampBuffer;
            }
            [e setBuffer:grain ?: density offset:0 atIndex:3];
            [e setBuffer:lamp offset:0 atIndex:4];
            [e setBuffer:paperCurve offset:0 atIndex:5];
            [e setBuffer:view offset:0 atIndex:6];
            launch(e, kernels.finish, density, output);
        }
        if (dsPass && dsOut) {
            [e setComputePipelineState:kernels.downsampleTileRGBA16];
            [e setBuffer:output offset:0 atIndex:1];
            [e setBuffer:dsOut offset:0 atIndex:2];
            [e setBytes:dsPass length:sizeof(*dsPass) atIndex:3];
            [e dispatchThreads:MTLSizeMake(dsPass->tw, dsPass->th, 1)
         threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
        }
        [e endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return false;
        if (!m.neutral) {
            stock = &m; filtered = filter; gate = x[7]; diffusion = x[6]; halation = x[5]; optPitch = pitch;
            opticalValid = true;
            densityValid = true;
            copy_n(p.shift, 3, densityShift);
            if (needGrain && grainDirty) {
                grainUm = m.optic.grain; grainCorr = m.optic.correlation;
                grainPitch = pitch; grainSeed = seed; areaScale = x[8];
                grainOriginX = originX; grainOriginY = originY; grainFullW = fullW;
                grainValid = true;
            }
        }
        return true;
    }
};

struct Preview {
    TileEngine engine;

    Preview(const Kernels &k, const float *rgb, int width, int height) : engine(k) {
        engine.w = width;
        engine.h = height;
        engine.capacity = size_t(width) * height;
        engine.input = engine.buffer(engine.capacity * 12, rgb);
    }

    Buffer render(Material &m, const double *x, uint32_t seed, int filter) {
        Buffer output = engine.buffer(size_t(engine.w) * engine.h * 8);
        double pitch = x[7] * 1000.0 / max(engine.h, engine.w);
        if (!engine.renderInto(m, x, seed, filter, pitch, 0, 0, uint32_t(engine.w), true, output)) {
            engine.invalidate();
            return nil;
        }
        return output;
    }
};

struct RegionState {
    std::mutex mtx;
    std::unique_ptr<TileEngine> engine;
    Buffer tileOutput = nil;
    Buffer dsOutput = nil;
    uint64_t cachedToken = 0;
    uint64_t cachedStockToken = 0;
    int cachedLeft = -1, cachedTop = -1, cachedW = 0, cachedH = 0;

    void resetLocked() {
        engine.reset();
        tileOutput = nil;
        dsOutput = nil;
        cachedToken = 0;
        cachedStockToken = 0;
        cachedLeft = cachedTop = -1;
        cachedW = cachedH = 0;
    }

    void trim() {
        std::lock_guard<std::mutex> lock(mtx);
        resetLocked();
    }

    uint64_t scratchBytes() {
        std::lock_guard<std::mutex> lock(mtx);
        return tileOutput.length + dsOutput.length + (engine ? engine->tileBytes() : 0);
    }

    static int computePad(const Material &m, int fullW, int fullH, const double *x) {
        if (fullW <= 0 || fullH <= 0) return -1;
        if (m.neutral) return 0;
        double pitch = x[7] * 1000.0 / max(fullW, fullH);
        int pad = 0;
        const auto &o = m.optic;
        auto supportRadius = [](double sigma) { return max(1, int(ceil(4.0 * sigma + 4.0))); };
        if (x[6] != 0) {
            double f = sqrt(x[6]) / pitch;
            double maxScatter = max({o.scatter[0], o.scatter[1], o.scatter[2]});
            double maxTail = max({o.tail[0], o.tail[1], o.tail[2]});
            pad += supportRadius(maxScatter * f) + supportRadius(maxTail * f);
            pad += supportRadius(o.local / pitch);
        }
        if (x[5] != 0) {
            if (m.hasSpectralHalation) {
                double maxS = m.plateSigma;
                for (double s : m.tirSigmas) maxS = max(maxS, s);
                pad += supportRadius(maxS / pitch);
            } else {
                double s = o.back / pitch;
                pad += supportRadius(s) + supportRadius(2.6 * s);
            }
        }
        if (x[4] != 0) {
            double t = pitch / (2.0 * o.grain);
            double rms = sqrt(acos(-1.0)) / t * erf(t) + expm1(-t * t) / (t * t);
            vector<float> taps;
            grainKernel(taps, t, rms, x[8]);
            int grainRadius = int(taps.size()) - 1;
            pad = max(pad, grainRadius);
        }
        return pad;
    }

    int render(const float *rgb, const PadZoomRaw *raw,
               int fullW, int fullH, uint64_t sourceToken,
               int x0, int y0, int regionW, int regionH, int dstW, int dstH,
               Material &m, uint64_t stockToken, const double *x, uint32_t seed, int filter,
               uint64_t cancelToken, uint16_t *outRGBA) {
        std::lock_guard<std::mutex> lock(mtx);
        struct ScratchGuard {
            RegionState &state;
            bool keep = false;
            ~ScratchGuard() { if (!keep) state.resetLocked(); }
        } scratch{*this};
        if (pad_zoom_is_cancelled(cancelToken)) return 2;
        if ((rgb == nullptr) == (raw == nullptr) || !outRGBA || !x) return 0;
        if (raw) sourceToken = 0;
        const Kernels &k = sharedKernels();
        if (!k.ready() || fullW <= 0 || fullH <= 0 ||
            regionW <= 0 || regionH <= 0 || dstW <= 0 || dstH <= 0) return 0;
        if (x0 < 0 || y0 < 0 || x0 > fullW - regionW || y0 > fullH - regionH) return 0;
        if (dstW > regionW || dstH > regionH) return 0;

        double pitch = x[7] * 1000.0 / max(fullW, fullH);
        int pad = computePad(m, fullW, fullH, x);
        if (pad < 0) return 0;

        // Avoid degenerate overlapping micro-tiles when optical halation padding is wide:
        // size the tile budget to available headroom (capped at 16 MP on large-RAM devices,
        // 4 MP when headroom is tight, 1.8 MP fallback).
        constexpr size_t kBaseTilePixels = 1800000;
        const uint64_t bytesPerPixel = m.hasSpectralHalation ? 132ULL : 116ULL;
        const uint64_t available = pad_available_memory();
        size_t maxTilePixels = kBaseTilePixels;
        if (available == 0) {
            maxTilePixels = 16000000;
        } else if (available > (256ULL << 20)) {
            uint64_t usable = (available - (256ULL << 20)) / 2;
            maxTilePixels = max(kBaseTilePixels, min<size_t>(16000000, size_t(usable / bytesPerPixel)));
        }

        const bool downsample = (dstW < regionW || dstH < regionH);
        const double scaleX = double(regionW) / double(dstW);
        const double scaleY = double(regionH) / double(dstH);

        int fullLeft = max(0, x0 - pad), fullTop = max(0, y0 - pad);
        int fullRight = min(fullW, x0 + regionW + pad), fullBottom = min(fullH, y0 + regionH + pad);
        size_t singlePixels = size_t(fullRight - fullLeft) * size_t(fullBottom - fullTop);
        const bool multiTile = singlePixels > maxTilePixels;

        int dStepW = dstW, dStepH = dstH;
        if (multiTile) {
            int sideBudget = int(sqrt(double(maxTilePixels)));
            int maxInnerSrc = max(512, sideBudget - 2 * pad);
            size_t tileBudget = maxTilePixels;
            if (2 * pad >= sideBudget - 512) {
                size_t minTile = size_t(min(fullW, 2 * pad + 512)) * size_t(min(fullH, 2 * pad + 512));
                tileBudget = max(maxTilePixels, minTile);
            }
            dStepW = max(64, min(dstW, int(floor(maxInnerSrc / scaleX))));
            dStepH = max(64, min(dstH, int(floor(maxInnerSrc / scaleY))));
            auto tileArea = [&](int dw, int dh) -> size_t {
                int sw = min(fullW, int(ceil(dw * scaleX)) + 1 + 2 * pad);
                int sh = min(fullH, int(ceil(dh * scaleY)) + 1 + 2 * pad);
                return size_t(sw) * size_t(sh);
            };
            while (tileArea(dStepW, dStepH) > tileBudget && (dStepW > 64 || dStepH > 64)) {
                if (dStepW >= dStepH && dStepW > 64) dStepW = max(64, dStepW * 3 / 4);
                else if (dStepH > 64) dStepH = max(64, dStepH * 3 / 4);
            }
            const size_t largestTile = tileArea(dStepW, dStepH);
            if (largestTile > maxTilePixels) {
                resetLocked();
                if (available && largestTile * bytesPerPixel + (128ULL << 20) > available) return PAD_RAW_MEMORY;
            }
        }

        if (!engine) engine = std::make_unique<TileEngine>(k);
        if (stockToken == 0 || cachedStockToken != stockToken) {
            engine->invalidate();
            cachedStockToken = stockToken;
        }

        for (int dy0 = 0; dy0 < dstH; dy0 += dStepH) {
            int dy1 = min(dstH, dy0 + dStepH);
            int sy0 = downsample ? (y0 + int(floor(dy0 * scaleY))) : (y0 + dy0);
            int sy1 = downsample ? min(y0 + regionH, y0 + int(ceil(dy1 * scaleY))) : (y0 + dy1);
            int top = max(0, sy0 - pad);
            int bottom = min(fullH, sy1 + pad);
            int tileH = bottom - top;
            for (int dx0 = 0; dx0 < dstW; dx0 += dStepW) @autoreleasepool {
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                int dx1 = min(dstW, dx0 + dStepW);
                int sx0 = downsample ? (x0 + int(floor(dx0 * scaleX))) : (x0 + dx0);
                int sx1 = downsample ? min(x0 + regionW, x0 + int(ceil(dx1 * scaleX))) : (x0 + dx1);
                int left = max(0, sx0 - pad);
                int right = min(fullW, sx1 + pad);
                int tileW = right - left;

                bool inputHit = !multiTile && sourceToken != 0 && cachedToken == sourceToken &&
                                cachedLeft == left && cachedTop == top &&
                                cachedW == tileW && cachedH == tileH &&
                                engine->input != nil;
                engine->ensureTile(tileW, tileH, true);
                size_t outBytes = size_t(tileW) * tileH * 8;
                if (!tileOutput || tileOutput.length < outBytes) {
                    tileOutput = nil;
                    tileOutput = downsample ? engine->privateBuffer(outBytes) : engine->buffer(outBytes);
                } else if (downsample && tileOutput.storageMode != MTLStorageModePrivate) {
                    tileOutput = nil;
                    tileOutput = engine->privateBuffer(outBytes);
                } else if (!downsample && tileOutput.storageMode != MTLStorageModeShared) {
                    tileOutput = nil;
                    tileOutput = engine->buffer(outBytes);
                }
                int tw = dx1 - dx0, th = dy1 - dy0;
                PadDownsamplePass dsPass{};
                if (downsample) {
                    size_t dsBytes = size_t(tw) * th * 8;
                    if (!dsOutput || dsOutput.length < dsBytes) {
                        dsOutput = nil;
                        dsOutput = engine->buffer(dsBytes);
                    }
                    dsPass = PadDownsamplePass{tileW, tileH, left, top, x0, y0, regionW, regionH,
                                               dx0, dy0, tw, th, dstW, dstH, sx0, sx1, sy0, sy1};
                }
                if (!inputHit) {
                    auto *dst = static_cast<float *>(engine->input.contents);
                    if (raw) {
                        int status = pad_zoom_copy(raw, left, top, tileW, tileH, dst);
                        if (status == PAD_RAW_MEMORY) return PAD_RAW_MEMORY;
                        if (status != 1)
                            return pad_zoom_is_cancelled(cancelToken) ? 2 : 0;
                    } else {
                        for (int row = 0; row < tileH; row++) {
                            const float *srcRow = rgb + (size_t(top + row) * fullW + left) * 3;
                            memcpy(dst + size_t(row) * tileW * 3, srcRow, size_t(tileW) * 12);
                        }
                    }
                    if (pad_zoom_is_cancelled(cancelToken)) return 2;
                    engine->invalidatePixels();
                    cachedToken = multiTile ? 0 : sourceToken;
                    cachedLeft = left; cachedTop = top;
                    cachedW = tileW; cachedH = tileH;
                }

                bool rendered = engine->renderInto(m, x, seed, m.filtered.empty() ? 0 : filter,
                                                   pitch, uint32_t(left), uint32_t(top), uint32_t(fullW),
                                                   false, tileOutput,
                                                   downsample ? &dsPass : nullptr,
                                                   downsample ? dsOutput : nil);
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                if (!rendered) return 0;

                if (!downsample) {
                    const auto *src = static_cast<const uint16_t *>(tileOutput.contents);
                    int ox = sx0 - left, oy = sy0 - top;
                    for (int row = 0; row < th; row++) {
                        const uint16_t *srcRow = src + (size_t(oy + row) * tileW + ox) * 4;
                        uint16_t *dstRow = outRGBA + (size_t(dy0 + row) * dstW + dx0) * 4;
                        memcpy(dstRow, srcRow, size_t(tw) * 8);
                    }
                } else {
                    const auto *src = static_cast<const uint16_t *>(dsOutput.contents);
                    for (int row = 0; row < th; row++) {
                        const uint16_t *srcRow = src + size_t(row) * tw * 4;
                        uint16_t *dstRow = outRGBA + (size_t(dy0 + row) * dstW + dx0) * 4;
                        memcpy(dstRow, srcRow, size_t(tw) * 8);
                    }
                }
            }
        }
        if (pad_zoom_is_cancelled(cancelToken)) return 2;
        scratch.keep = !multiTile && sourceToken != 0;
        return 1;
    }
};

static RegionState &sharedRegion() {
    static RegionState state;
    return state;
}

} // namespace
} // namespace pad

extern "C" void *pad_gpu_create(const float *rgb, int w, int h) {
    @autoreleasepool {
        try {
            const auto &kernels = pad::sharedKernels();
            if (!kernels.ready() || w <= 0 || h <= 0 || std::max(w, h) > 1440) return nullptr;
            return new pad::Preview(kernels, rgb, w, h);
        } catch (...) { return nullptr; }
    }
}
extern "C" void pad_gpu_close(void *preview) {
    @autoreleasepool { delete static_cast<pad::Preview *>(preview); }
}
extern "C" void pad_gpu_release(void *surface) {
    @autoreleasepool { CFRelease(surface); }
}

extern "C" void *pad_gpu_render(void *preview, void *stock, const double *x, uint32_t seed,
                                int filter, const uint16_t **rgba) {
    auto &gpu = *static_cast<pad::Preview *>(preview);
    @autoreleasepool {
        try {
            auto &m = *static_cast<pad::Material *>(stock);
            auto result = gpu.render(m, x, seed, m.filtered.empty() ? 0 : filter);
            if (!result) return nullptr;
            *rgba = static_cast<const uint16_t *>(result.contents);
            return (__bridge_retained void *)result;
        } catch (...) { gpu.engine.invalidate(); return nullptr; }
    }
}

extern "C" int pad_gpu_render_subregion(const float *rgb, const PadZoomRaw *raw,
                                        int fullW, int fullH, uint64_t sourceToken,
                                        int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                        void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                                        uint64_t cancelToken, uint16_t *outRGBA) {
    @autoreleasepool {
        try {
            if (!stock) {
                pad::sharedRegion().trim();
                return 0;
            }
            auto &m = *static_cast<pad::Material *>(stock);
            return pad::sharedRegion().render(rgb, raw, fullW, fullH, sourceToken,
                                              x0, y0, regionW, regionH, dstW, dstH,
                                              m, stockToken, controls, seed, filter, cancelToken, outRGBA);
        } catch (const std::bad_alloc &) { return PAD_RAW_MEMORY; }
        catch (...) { return 0; }
    }
}

extern "C" int pad_gpu_render_region(const float *rgb, int fullW, int fullH, uint64_t sourceToken,
                                     int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                     void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                                     uint16_t *outRGBA) {
    return pad_gpu_render_subregion(rgb, nullptr, fullW, fullH, sourceToken,
                                    x0, y0, regionW, regionH, dstW, dstH,
                                    stock, stockToken, controls, seed, filter, 0, outRGBA) == 1 ? 1 : 0;
}

extern "C" void pad_gpu_trim(void) {
    @autoreleasepool {
        pad::sharedRegion().trim();
    }
}

extern "C" uint64_t pad_gpu_zoom_scratch_bytes(void) {
    return pad::sharedRegion().scratchBytes();
}
