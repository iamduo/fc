#import <Metal/Metal.h>
#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#include <dispatch/dispatch.h>
#include "Material.hpp"
#include "OpticalLabCore.hpp"
#include "Preview.h"
#include "../../../filmcomputer/ScanKernel.hpp"
#include <algorithm>
#include <cmath>
#include <cstdlib>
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
    id<MTLCommandQueue> regionQueue = [device newCommandQueue];
    Pipeline expose, scatter, boxLine, develop, finish, finishScan, neutral, natural, grainNoise, grainNoiseCoarse, grainFilter;
    Pipeline copyPacked, glassBlend, chemAcutance;

    Kernels() {
        id<MTLLibrary> library = [device newDefaultLibrary];
        if (!library) {
            NSMutableArray<NSString *> *candidates = [NSMutableArray array];
            if (const char *envPath = std::getenv("FC_METALLIB"); envPath && *envPath) {
                [candidates addObject:[NSString stringWithUTF8String:envPath]];
            }
            if (NSString *res = [[NSBundle mainBundle] pathForResource:@"default" ofType:@"metallib"]) {
                [candidates addObject:res];
            }
            if (NSString *execDir = [[[NSBundle mainBundle] executablePath] stringByDeletingLastPathComponent]) {
                [candidates addObject:[execDir stringByAppendingPathComponent:@"default.metallib"]];
                [candidates addObject:[execDir stringByAppendingPathComponent:@"mac/default.metallib"]];
            }
            [candidates addObject:@".work/mac/default.metallib"];
            for (NSString *path in candidates) {
                if ([[NSFileManager defaultManager] fileExistsAtPath:path]) {
                    library = [device newLibraryWithURL:[NSURL fileURLWithPath:path] error:nil];
                    if (library) break;
                }
            }
        }
        auto build = [&](NSString *name) -> Pipeline {
            id<MTLFunction> function = [library newFunctionWithName:name];
            return function ? [device newComputePipelineStateWithFunction:function error:nil] : nil;
        };
        expose = build(@"exposeFilm");
        scatter = build(@"scatterLight");
        boxLine = build(@"boxBlurLine");
        develop = build(@"developFilm");
        finish = build(@"finishPrint");
        finishScan = build(@"finishPrintScan");
        neutral = build(@"neutralPrint");
        natural = build(@"naturalPrint");
        grainNoise = build(@"grainNoise");
        grainNoiseCoarse = build(@"grainNoiseCoarse");
        grainFilter = build(@"grainFilter");
        copyPacked = build(@"copyPackedToFloat4");
        glassBlend = build(@"mfGlassBlend");
        chemAcutance = build(@"chemicalAcutance");
    }
    bool ready() const {
        return queue && regionQueue && expose && scatter && boxLine && develop && finish && finishScan && neutral && natural &&
               grainNoise && grainNoiseCoarse && grainFilter && copyPacked && glassBlend && chemAcutance;
    }
};

static bool buildScanParameters(const Material &m, const float *scanParams28, ScanParameters &out, bool &needsCpu) {
    out = ScanParameters{};
    needsCpu = false;
    if (!scanParams28 || m.neutral) return false;
    fcscan::ScanParams sp{};
    std::memcpy(&sp, scanParams28, sizeof(sp));
    if (fcscan::is_identity(sp)) return false;
    if (fcscan::has_detail(sp)) {
        needsCpu = true;
        return false;
    }
    out.active = 1;
    std::memcpy(out.taps, scanParams28, 23 * sizeof(float));
    out.taps[23] = 0.0f;
    out.taps[24] = 0.0f;
    return true;
}

static const Kernels &sharedKernels() {
    static const Kernels kernels;
    return kernels;
}

struct TileEngine {
    const Kernels &kernels;
    id<MTLCommandQueue> commandQueue;
    int w = 0, h = 0;
    size_t capacity = 0;
    Buffer input, exposure, density, temp, boxes, grain, grainCoarse, view, filmCurve, paperCurve, exposureTable, lampBuffer;
    Buffer halBuf, halTirTable, halPlateTable;
    Buffer glassInput, glassSrc4, glassSb, glassVg, extVgBuf, acutInner, acutOuter, naturalLutBuf;
    Material *naturalLutStock = nullptr;
    bool grainShared = false;
    bool grainTwoPop = false;
    Material *stock = nullptr;
    uint64_t stockOptRev = ~0ULL;
    int filtered = 0;
    double gate = 0, diffusion = 0, halation = 0, optPitch = 0;
    double grainUm = 0, grainCorr = 0, grainPitch = 0, grainScale = 0, areaScale = 0;
    double grainSigmaF = 0, grainSigmaC = 0, grainRhoC = 0, grainPixRmsC = 0;
    uint32_t grainSeed = 0, grainOriginX = 0, grainOriginY = 0, grainFullW = 0;
    bool grainValid = false;
    bool densityValid = false;
    bool opticalValid = false;
    float densityShift[3] = {0, 0, 0};
    double lampWarmth = 0, lampTint = 0;

    explicit TileEngine(const Kernels &k, id<MTLCommandQueue> q = nil)
        : kernels(k), commandQueue(q ?: k.queue) {}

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
        naturalLutStock = nullptr;
        naturalLutBuf = nil;
        stockOptRev = ~0ULL;
        opticalValid = false;
        densityValid = false;
        grainValid = false;
        lampBuffer = nil;
        exposureTable = nil;
        halTirTable = nil;
        halPlateTable = nil;
        extVgBuf = nil;
    }

    uint64_t tileBytes() const {
        return input.length + exposure.length + density.length + temp.length +
               boxes.length + grain.length + grainCoarse.length + halBuf.length +
               glassInput.length + glassSrc4.length + glassSb.length + glassVg.length +
               acutInner.length + acutOuter.length;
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
            grainCoarse = nil;
            halBuf = nil;
            glassInput = nil;
            glassSrc4 = nil;
            glassSb = nil;
            glassVg = nil;
            acutInner = nil;
            acutOuter = nil;
            grainShared = false;
            grainTwoPop = false;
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

    void launchBoxPass(Encoder e, OpticalPass &k, Buffer src, Buffer dst) const {
        const int length = k.horizontal ? w : h;
        if (k.radius >= 8 && length >= 32) {
            const int chunkLen = max(128, min(length, 4 * k.radius));
            const int chunks = (length + chunkLen - 1) / chunkLen;
            k.chunkLen = chunkLen;
            [e setBytes:&k length:sizeof(k) atIndex:3];
            [e setComputePipelineState:kernels.boxLine];
            [e setBuffer:src offset:0 atIndex:1];
            [e setBuffer:dst offset:0 atIndex:2];
            if (k.horizontal) {
                [e dispatchThreads:MTLSizeMake(chunks, h, 1)
                    threadsPerThreadgroup:MTLSizeMake(min(chunks, 4), min(h, 16), 1)];
            } else {
                [e dispatchThreads:MTLSizeMake(w, chunks, 1)
                    threadsPerThreadgroup:MTLSizeMake(min(w, 32), min(chunks, 2), 1)];
            }
            return;
        }
        [e setBytes:&k length:sizeof(k) atIndex:3];
        launch(e, kernels.scatter, src, dst);
    }

    void blurBoxChannel(Encoder e, Buffer field, int c, double sigma, double amount, bool inhibit) {
        if (!boxes) boxes = privateBuffer(capacity * 16);
        OpticalPass k{};
        k.box = 2;
        k.channel = c;
        k.amount[c] = float(amount);
        double v = 3 * sigma * sigma + 1;
        int low = int((sqrt(v) - 1) / 2) * 2 + 1;
        int count = int(lrint(4 * (v - low * low) / (4 * low + 4)));
        auto run = [&](Buffer src, Buffer dst, bool horizontal, bool finalPass) {
            k.horizontal = horizontal;
            k.blend = finalPass ? (inhibit ? 2 : 1) : 0;
            launchBoxPass(e, k, src, dst);
        };
        for (int i = 0; i < 4; i++) {
            k.radius = low / 2 + (i < count);
            run(i == 0 ? field : boxes, temp, true, false);
            run(temp, i == 3 ? field : boxes, false, i == 3);
        }
    }

    // Scalar CPU taps with RGB packed into each Metal pass. Broad backing
    // reflections and high-MP asymmetric kernels use the four-box cascade.
    void blur(Encoder e, Buffer field, V sigma, V amount, bool inhibit = false) {
        blurFrom(e, field, field, sigma, amount, inhibit ? 2 : 1);
    }

    void blurFrom(Encoder e, Buffer srcField, Buffer dstField, V sigma, V amount, int blendMode) {
        if (amount == V{}) return;
        bool inhibit = blendMode == 2;
        if (sigma[0] > 6 && sigma[0] == sigma[1] && sigma[1] == sigma[2]) {
            if (!boxes) boxes = privateBuffer(capacity * 16);
            OpticalPass k{};
            for (int c = 0; c < 3; c++) k.amount[c] = float(amount[c]);
            double v = 3 * sigma[0] * sigma[0] + 1;
            int low = int((sqrt(v) - 1) / 2) * 2 + 1;
            int count = int(lrint(4 * (v - low * low) / (4 * low + 4)));
            k.box = 1;
            auto run = [&](Buffer src, Buffer dst, bool horizontal, bool finalPass) {
                k.horizontal = horizontal;
                k.blend = finalPass ? blendMode : 0;
                launchBoxPass(e, k, src, dst);
            };
            for (int i = 0; i < 4; i++) {
                k.radius = low / 2 + (i < count);
                run(i == 0 ? srcField : boxes, temp, true, false);
                run(temp, i == 3 ? dstField : boxes, false, i == 3);
            }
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
                    blurBoxChannel(e, field, c, sigma[c], amount[c], inhibit);
                    k.weights[0][c] = 1.f;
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
                k.horizontal = 0; k.blend = 0;
                [e setBytes:&k length:sizeof(k) atIndex:3];
                launch(e, kernels.scatter, field, temp);
                k.horizontal = 1; k.blend = inhibit ? 2 : 1;
                [e setBytes:&k length:sizeof(k) atIndex:3];
                launch(e, kernels.scatter, temp, field);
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
        k.horizontal = 0; k.blend = 0;
        [e setBytes:&k length:sizeof(k) atIndex:3];
        launch(e, kernels.scatter, srcField, temp);
        k.horizontal = 1; k.blend = blendMode;
        [e setBytes:&k length:sizeof(k) atIndex:3];
        launch(e, kernels.scatter, temp, dstField);
    }

    bool renderInto(Material &m, const double *x, uint32_t seed, int filter,
                    double pitch, uint32_t originX, uint32_t originY, uint32_t fullW, uint32_t fullH,
                    bool allowCpuGrain, Buffer output, const ScanParameters *scan = nullptr) {
        PrintParameters p{};
        p.width = w; p.height = h; p.paper = m.paper; p.grid = (filter && !m.fine.empty()) ? 81 : m.grid;
        p.originX = originX; p.originY = originY; p.fullWidth = fullW; p.fullHeight = fullH;
        p.outputSpace = m.outputSpace;
        p.edrHeadroom = float((!m.paper && m.outputSpace >= 2) ? m.edrHeadroom : 1.0);
        p.burnActive = (m.paper && m.burnActive) ? 1 : 0;
        for (int i = 0; i < 10; i++) p.burn[i] = m.enlargerBurn[i];
        Knobs controls{x[0], x[1], x[2], x[3]};

        vector<float> grainTaps, grainTapsCoarse;
        int grainRadius = 0, grainRadiusCoarse = 0;
        bool needGrain = !m.neutral && x[4] != 0;
        bool useTwoPop = needGrain && m.useTwoPopGrain && x[8] > 0.0;
        bool grainDirty = false;
        bool useGpuGrain = false;
        if (needGrain) {
            const auto &o = m.optic;
            grainDirty = !grainValid || !grain || grainTwoPop != useTwoPop || (useTwoPop && !grainCoarse) ||
                grainUm != o.grain || grainCorr != o.correlation ||
                grainPitch != pitch || grainSeed != seed || areaScale != x[8] ||
                grainOriginX != originX || grainOriginY != originY || grainFullW != fullW ||
                (useTwoPop && (grainSigmaF != m.tpSigmaFine || grainSigmaC != m.tpSigmaCoarse || grainRhoC != m.tpRhoCoarse));
            if (useTwoPop) {
                double tc = pitch / (2.0 * m.tpSigmaCoarse);
                double rmsC = sqrt(acos(-1.0)) / tc * erf(tc) + expm1(-tc * tc) / (tc * tc);
                if (grainDirty) {
                    double tf = pitch / (2.0 * m.tpSigmaFine);
                    double rmsF = sqrt(acos(-1.0)) / tf * erf(tf) + expm1(-tf * tf) / (tf * tf);
                    grainKernel(grainTaps, tf, rmsF, 1.0);
                    grainRadius = int(grainTaps.size()) - 1;
                    grainKernel(grainTapsCoarse, tc, rmsC, 1.0);
                    grainRadiusCoarse = int(grainTapsCoarse.size()) - 1;
                    useGpuGrain = true;
                }
                grainPixRmsC = rmsC;
                grainScale = o.rms;
                auto keysF = philox(seed);
                auto keysC = philox(uint32_t(seed + 1000003u));
                p.keys[0] = uint32_t(keysF[0] & 0xffffffffu);
                p.keys[1] = uint32_t(keysF[0] >> 32);
                p.keys[2] = uint32_t(keysF[1] & 0xffffffffu);
                p.keys[3] = uint32_t(keysF[1] >> 32);
                p.coarseKeys[0] = uint32_t(keysC[0] & 0xffffffffu);
                p.coarseKeys[1] = uint32_t(keysC[0] >> 32);
                p.coarseKeys[2] = uint32_t(keysC[1] & 0xffffffffu);
                p.coarseKeys[3] = uint32_t(keysC[1] >> 32);
                p.useTwoPopGrain = 1;
                p.common = sqrtf(float(m.tpRhoFine));
                p.independent = sqrtf(1.f - float(m.tpRhoFine));
                p.tpShC = sqrtf(float(m.tpRhoCoarse));
                p.tpInC = sqrtf(1.f - float(m.tpRhoCoarse));
                p.tpPixRmsC = float(rmsC);
                p.tpInvPixC = 1.f / max(float(rmsC), 1e-6f);
                p.tpSkewMax = float(m.tpSkewMax);
                for (int c = 0; c < 3; c++) {
                    p.tpAmp[c] = float(x[4] * o.rms * m.tpCalGain[c]);
                    p.tpPLo[c] = float(m.tpPLo[c]);
                    p.tpInvSpan[c] = 1.f / max(float(m.tpPHi[c] - m.tpPLo[c]), 1e-6f);
                }
            } else {
                if (grainDirty) {
                    double t = pitch / (2.0 * o.grain);
                    double rms = sqrt(acos(-1.0)) / t * erf(t) + expm1(-t * t) / (t * t);
                    grainScale = grainKernel(grainTaps, t, rms, x[8]) * o.rms;
                    grainRadius = int(grainTaps.size()) - 1;
                    // Keep the existing whole-proof fallback. Native tiles need
                    // the full kernel at their absolute Philox coordinates.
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
        }

        id<MTLCommandBuffer> command = [commandQueue commandBuffer];
        Encoder e = [command computeCommandEncoder];
        if (!e) return false;
        if (m.neutral) {
            for (int c = 0; c < 3; c++) {
                p.shift[c] = float(exp2(x[0] + m.bias(m.neutralBias[c], controls)));
                for (int j = 0; j < 3; j++) p.matrix[c * 3 + j] = float(m.screen[c][j]);
            }
            if (m.neutral == 2 && !m.naturalLut.empty()) {
                if (naturalLutStock != &m || !naturalLutBuf) {
                    naturalLutBuf = upload(m.naturalLut);
                    naturalLutStock = &m;
                }
                const auto &np = m.naturalParams;
                p.natParams[0] = np.cbMin; p.natParams[1] = np.cbMax;
                p.natParams[2] = np.crMin; p.natParams[3] = np.crMax;
                p.natParams[4] = np.desatLimit; p.natParams[5] = np.desatStrength;
                p.natParams[6] = np.midContrast; p.natParams[7] = np.diffuseWhite;
                p.natParams[8] = np.hiPerChMix;
                [e setBytes:&p length:sizeof(p) atIndex:0];
                [e setBuffer:naturalLutBuf offset:0 atIndex:3];
                launch(e, kernels.natural, input, output);
            } else {
                [e setBytes:&p length:sizeof(p) atIndex:0];
                launch(e, kernels.neutral, input, output);
            }
        } else {
            bool changed = stock != &m || filtered != filter || stockOptRev != m.optLabRev;
            const auto &o = m.optic;
            if (!exposure || !density || !temp) {
                exposure = privateBuffer(capacity * 16);
                density = privateBuffer(capacity * 16);
                temp = privateBuffer(capacity * 16);
            }
            if (changed) {
                view = upload(filter && !m.fine.empty() ? m.fine : m.display);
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
                if (m.lensGlass > 0 && m.vgW > 0 && m.vgH > 0 && int(m.vgField.size()) >= m.vgW * m.vgH * 3) {
                    extVgBuf = upload(m.vgField);
                } else {
                    extVgBuf = nil;
                }
                lampBuffer = nil;
                opticalValid = false;
                densityValid = false;
            }
            p.strength = float(m.strength);
            p.useAsymDir = m.useAsymDir ? 1 : 0;
            if (m.useAsymDir) {
                for (int r = 0; r < 3; r++)
                    for (int c = 0; c < 3; c++)
                        p.dirK[r * 3 + c] = float(m.dirK[r][c]);
            }
            p.paperEV = float(logTwo * x[1]);
            p.grain = float(x[4] * grainScale);
            copy_n(m.matrix, 9, p.matrix);
            copy_n(m.finv, 3, p.film);
            copy_n(m.pinv, 3, p.support);
            for (int c = 0; c < 3; c++)
                p.shift[c] = float(m.offsets[c] + m.edrOffsetDelta + logTwo * x[0] + (m.paper ? 0 : m.bias(m.correction[c], controls)));
            [e setBytes:&p length:sizeof(p) atIndex:0];

            // EV and printer adjustments happen after the optical exposure.
            // Preserve that plane across all five steps and subsequent drags.
            bool opticalDirty = changed || !opticalValid || optPitch != pitch ||
                                gate != x[7] || diffusion != x[6] || halation != x[5];
            if (opticalDirty) {
                Buffer activeIn = input;
                if (m.lensGlass > 0) {
                    double vgFrac = 0.0, sbFrac = 0.0;
                    mfGlassFractions(m.lensGlass, vgFrac, sbFrac);
                    if (!glassInput) glassInput = privateBuffer(capacity * 12);
                    if (!glassSrc4) glassSrc4 = privateBuffer(capacity * 16);
                    if (!glassSb) glassSb = privateBuffer(capacity * 16);
                    bool useExtVg = (extVgBuf != nil && m.vgW > 0 && m.vgH > 0);
                    if (!useExtVg && !glassVg) glassVg = privateBuffer(capacity * 16);
                    launch(e, kernels.copyPacked, input, glassSrc4);
                    double refW = double(fullW ? fullW : uint32_t(w));
                    double sbSig = kGlassSbSigmaFrac * refW;
                    double vgSig = kGlassVgSigmaFrac * refW;
                    blurFrom(e, glassSrc4, glassSb, {sbSig, sbSig, sbSig}, {1, 1, 1}, 0);
                    if (!useExtVg) {
                        blurFrom(e, glassSrc4, glassVg, {vgSig, vgSig, vgSig}, {1, 1, 1}, 0);
                    }
                    GlassPass gp{};
                    gp.keep = float(1.0 - vgFrac - sbFrac);
                    gp.sb = float(sbFrac);
                    gp.vg = float(vgFrac);
                    gp.useExternalVg = useExtVg ? 1 : 0;
                    gp.vgW = m.vgW; gp.vgH = m.vgH;
                    gp.originX = int(originX); gp.originY = int(originY);
                    gp.fullW = int(fullW ? fullW : uint32_t(w));
                    gp.fullH = int(fullH ? fullH : uint32_t(h));
                    [e setBuffer:glassSb offset:0 atIndex:3];
                    [e setBuffer:(useExtVg ? glassSb : glassVg) offset:0 atIndex:4];
                    [e setBuffer:(useExtVg ? extVgBuf : input) offset:0 atIndex:5];
                    [e setBytes:&gp length:sizeof(gp) atIndex:6];
                    launch(e, kernels.glassBlend, input, glassInput);
                    activeIn = glassInput;
                }
                [e setBuffer:exposureTable offset:0 atIndex:3];
                launch(e, kernels.expose, activeIn, exposure);
                V scatter{}, tail{}, near{}, far{};
                for (int c = 0; c < 3; c++) {
                    double breadth = sqrt(x[6]) / pitch;
                    scatter[c] = o.scatter[c] * breadth;
                    tail[c] = o.tail[c] * breadth;
                    double energy = o.energy[c] * x[5];
                    near[c] = .76 * energy;
                    far[c] = .24 * energy / (1 - .76 * energy);
                }
                if (x[6] && m.acutanceMode == 0) {
                    blur(e, exposure, scatter, {1, 1, 1});
                    blur(e, exposure, tail, o.fraction);
                }
                if (m.hasSpectralHalation) {
                    if (x[5] > 0) {
                        double eff = x[5] / m.halSliderRef;
                        if (!halBuf) halBuf = privateBuffer(capacity * 16);
                        [e setBuffer:halTirTable offset:0 atIndex:3];
                        launch(e, kernels.expose, activeIn, halBuf);
                        for (size_t k = 0; k < m.tirWeights.size(); k++) {
                            double s = m.tirSigmas[k] / pitch;
                            double g = eff * m.tirWeights[k];
                            blurFrom(e, halBuf, exposure, {s, s, s}, {g, g, g}, 3);
                        }
                        [e setBuffer:halPlateTable offset:0 atIndex:3];
                        launch(e, kernels.expose, activeIn, halBuf);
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
                if (x[6] > 0.0) {
                    if (m.acutanceMode == 1) {
                        double sIn = kAcutanceInnerUm / max(pitch, 1e-6);
                        double sOut = kAcutanceOuterUm / max(pitch, 1e-6);
                        if (!acutOuter) acutOuter = privateBuffer(capacity * 16);
                        Buffer inSrc = density;
                        if (sIn > 0.05) {
                            if (!acutInner) acutInner = privateBuffer(capacity * 16);
                            blurFrom(e, density, acutInner, {sIn, sIn, sIn}, {1, 1, 1}, 0);
                            inSrc = acutInner;
                        }
                        blurFrom(e, density, acutOuter, {sOut, sOut, sOut}, {1, 1, 1}, 0);
                        AcutancePass ap{};
                        const double *kVec = m.paper ? kAcutanceKNeg : kAcutanceKRev;
                        float knee = float(m.paper ? kAcutanceKneeNeg : kAcutanceKneeRev);
                        for (int c = 0; c < 3; c++) ap.k[c] = float(kVec[c] * x[6]);
                        ap.knee = knee;
                        ap.invKnee = 1.0f / knee;
                        [e setComputePipelineState:kernels.chemAcutance];
                        [e setBuffer:density offset:0 atIndex:1];
                        [e setBuffer:inSrc offset:0 atIndex:2];
                        [e setBuffer:acutOuter offset:0 atIndex:3];
                        [e setBytes:&ap length:sizeof(ap) atIndex:4];
                        [e dispatchThreads:MTLSizeMake(w, h, 1) threadsPerThreadgroup:MTLSizeMake(16, 8, 1)];
                    } else {
                        double r = o.local / pitch;
                        V inhibition = o.inhibition;
                        for (double &v : inhibition) v *= x[6];
                        blur(e, density, {r, r, r}, inhibition, true);
                    }
                }
            }
            if (needGrain && grainDirty && useGpuGrain) {
                if (!grain || grainShared) {
                    grain = privateBuffer(capacity * 16);
                    grainShared = false;
                }
                launch(e, kernels.grainNoise, nil, grain);
                GrainPass gp{};
                gp.radius = grainRadius;
                gp.coarse = 0;
                // Grain support varies with sensor resolution and film gate.
                // Bind all coefficients for both axes, independent of OpticalPass.
                [e setBuffer:upload(grainTaps) offset:0 atIndex:4];
                gp.horizontal = 0;
                [e setBytes:&gp length:sizeof(gp) atIndex:3];
                launch(e, kernels.grainFilter, grain, temp);
                gp.horizontal = 1;
                [e setBytes:&gp length:sizeof(gp) atIndex:3];
                launch(e, kernels.grainFilter, temp, grain);
                if (useTwoPop) {
                    if (!grainCoarse) grainCoarse = privateBuffer(capacity * 16);
                    launch(e, kernels.grainNoiseCoarse, nil, grainCoarse);
                    GrainPass gpc{};
                    gpc.radius = grainRadiusCoarse;
                    gpc.coarse = 1;
                    [e setBuffer:upload(grainTapsCoarse) offset:0 atIndex:4];
                    gpc.horizontal = 0;
                    [e setBytes:&gpc length:sizeof(gpc) atIndex:3];
                    launch(e, kernels.grainFilter, grainCoarse, temp);
                    gpc.horizontal = 1;
                    [e setBytes:&gpc length:sizeof(gpc) atIndex:3];
                    launch(e, kernels.grainFilter, temp, grainCoarse);
                }
            }
            Buffer lamp = view;
            if (m.paper) {
                if (!lampBuffer || lampWarmth != x[2] || lampTint != x[3]) {
                    lampBuffer = buffer(lampSize * sizeof(Texel), printerLUT(m, controls));
                    lampWarmth = x[2]; lampTint = x[3];
                }
                lamp = lampBuffer;
            }
            [e setBuffer:grain ?: density offset:0 atIndex:3];
            [e setBuffer:lamp offset:0 atIndex:4];
            [e setBuffer:paperCurve offset:0 atIndex:5];
            [e setBuffer:view offset:0 atIndex:6];
            [e setBuffer:(useTwoPop && grainCoarse) ? grainCoarse : (grain ?: density) offset:0 atIndex:8];
            if (scan && scan->active != 0) {
                [e setBytes:scan length:sizeof(*scan) atIndex:7];
                launch(e, kernels.finishScan, density, output);
            } else {
                launch(e, kernels.finish, density, output);
            }
        }
        [e endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return false;
        if (!m.neutral) {
            stock = &m; stockOptRev = m.optLabRev; filtered = filter; gate = x[7]; diffusion = x[6]; halation = x[5]; optPitch = pitch;
            opticalValid = true;
            densityValid = true;
            copy_n(p.shift, 3, densityShift);
            if (needGrain && grainDirty) {
                grainUm = m.optic.grain; grainCorr = m.optic.correlation;
                grainPitch = pitch; grainSeed = seed; areaScale = x[8];
                grainOriginX = originX; grainOriginY = originY; grainFullW = fullW;
                grainTwoPop = useTwoPop;
                if (useTwoPop) {
                    grainSigmaF = m.tpSigmaFine; grainSigmaC = m.tpSigmaCoarse; grainRhoC = m.tpRhoCoarse;
                }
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

    Buffer render(Material &m, const double *x, uint32_t seed, int filter, const ScanParameters *scan = nullptr) {
        Buffer output = engine.buffer(size_t(engine.w) * engine.h * 8);
        double pitch = x[7] * 1000.0 / max(engine.h, engine.w);
        if (!engine.renderInto(m, x, seed, filter, pitch, 0, 0, uint32_t(engine.w), uint32_t(engine.h), true, output, scan)) {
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
    uint64_t cachedToken = 0;
    uint64_t cachedStockToken = 0;
    int cachedLeft = -1, cachedTop = -1, cachedW = 0, cachedH = 0;

    void resetLocked() {
        engine.reset();
        tileOutput = nil;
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
        return tileOutput.length + (engine ? engine->tileBytes() : 0);
    }

    static int computePad(const Material &m, int fullW, int fullH, const double *x) {
        if (fullW <= 0 || fullH <= 0) return -1;
        if (m.neutral) return 0;
        double pitch = x[7] * 1000.0 / max(fullW, fullH);
        int pad = 0;
        const auto &o = m.optic;
        auto supportRadius = [](double sigma) { return max(1, int(ceil(4.0 * sigma + 4.0))); };
        if (x[6] != 0) {
            if (m.acutanceMode == 1) {
                pad += supportRadius(kAcutanceOuterUm / pitch) + supportRadius(kAcutanceInnerUm / pitch);
            } else {
                double f = sqrt(x[6]) / pitch;
                double maxScatter = max({o.scatter[0], o.scatter[1], o.scatter[2]});
                double maxTail = max({o.tail[0], o.tail[1], o.tail[2]});
                pad += supportRadius(maxScatter * f) + supportRadius(maxTail * f);
                pad += supportRadius(o.local / pitch);
            }
        }
        if (m.lensGlass > 0) {
            pad += supportRadius(kGlassSbSigmaFrac * double(fullW));
        }
        if (x[5] != 0) {
            if (m.hasSpectralHalation) {
                double maxS = m.plateSigma;
                for (double s : m.tirSigmas) maxS = max(maxS, s);
                int rHal = supportRadius(maxS / pitch);
                int rLocal = (x[6] != 0)
                    ? (m.acutanceMode == 1
                        ? supportRadius(kAcutanceOuterUm / pitch) + supportRadius(kAcutanceInnerUm / pitch)
                        : supportRadius(o.local / pitch))
                    : 0;
                int rGlass = m.lensGlass > 0 ? supportRadius(kGlassSbSigmaFrac * double(fullW)) : 0;
                pad = max(pad, rHal + rLocal + rGlass);
            } else {
                double s = o.back / pitch;
                pad += supportRadius(s) + supportRadius(2.6 * s);
            }
        }
        if (x[4] != 0) {
            if (m.useTwoPopGrain && x[8] > 0.0) {
                double tc = pitch / (2.0 * m.tpSigmaCoarse);
                double rmsC = sqrt(acos(-1.0)) / tc * erf(tc) + expm1(-tc * tc) / (tc * tc);
                vector<float> tapsC;
                grainKernel(tapsC, tc, rmsC, 1.0);
                pad = max(pad, int(tapsC.size()) - 1);
            } else {
                double t = pitch / (2.0 * o.grain);
                double rms = sqrt(acos(-1.0)) / t * erf(t) + expm1(-t * t) / (t * t);
                vector<float> taps;
                grainKernel(taps, t, rms, x[8]);
                int grainRadius = int(taps.size()) - 1;
                pad = max(pad, grainRadius);
            }
        }
        return pad;
    }

    int render(const float *rgb, const PadZoomRaw *raw,
               int fullW, int fullH, uint64_t sourceToken,
               int x0, int y0, int regionW, int regionH, int dstW, int dstH,
               Material &m, uint64_t stockToken, const double *x, uint32_t seed, int filter,
               uint64_t cancelToken, uint16_t *outRGBA, const ScanParameters *scan = nullptr) {
        std::lock_guard<std::mutex> lock(mtx);
        // Retain only a completed, reusable single tile. Release every buffer
        // under the lock on cancellation, allocation failure or a RAW pass.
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

        // Bound peak Metal scratch per platform: ~180 MB on iPad (Jetsam safe),
        // scaling up to 25M px on >=64 GB macOS unified memory to avoid huge
        // halo overdraw on 12–100 MP photographs and wide spectral halation.
#if TARGET_OS_OSX
        const uint64_t physMem = NSProcessInfo.processInfo.physicalMemory;
        const size_t kMaxTilePixels = physMem >= (64ULL << 30) ? 25000000
                                    : (physMem >= (32ULL << 30) ? 16777216
                                    : (physMem >= (16ULL << 30) ? 9000000 : 4500000));
#else
        constexpr size_t kMaxTilePixels = 1800000;
#endif
        const bool downsample = (dstW < regionW || dstH < regionH);
        const double scaleX = double(regionW) / double(dstW);
        const double scaleY = double(regionH) / double(dstH);

        int fullLeft = max(0, x0 - pad), fullTop = max(0, y0 - pad);
        int fullRight = min(fullW, x0 + regionW + pad), fullBottom = min(fullH, y0 + regionH + pad);
        size_t singlePixels = size_t(fullRight - fullLeft) * size_t(fullBottom - fullTop);
        const bool multiTile = singlePixels > kMaxTilePixels;

        int dStepW = dstW, dStepH = dstH;
        if (multiTile) {
            const int maxSide = int(std::sqrt(double(kMaxTilePixels)));
            int maxInnerSrc = max(192, maxSide - 2 * pad - 2);
            size_t tileBudget = kMaxTilePixels;
            if (2 * pad >= maxSide - 384) {
#if TARGET_OS_OSX
                int targetInner = clamp(pad / 2, 512, 2048);
#else
                int targetInner = 256;
#endif
                maxInnerSrc = targetInner;
                size_t minTile = size_t(min(fullW, 2 * pad + targetInner + 2)) * size_t(min(fullH, 2 * pad + targetInner + 2));
                tileBudget = max(kMaxTilePixels, minTile);
            }
            dStepW = max(32, min(dstW, int(floor(maxInnerSrc / scaleX))));
            dStepH = max(32, min(dstH, int(floor(maxInnerSrc / scaleY))));
            auto tileArea = [&](int dw, int dh) -> size_t {
                int sw = min(fullW, int(ceil(dw * scaleX)) + 1 + 2 * pad);
                int sh = min(fullH, int(ceil(dh * scaleY)) + 1 + 2 * pad);
                return size_t(sw) * size_t(sh);
            };
            while (tileArea(dStepW, dStepH) > tileBudget && (dStepW > 32 || dStepH > 32)) {
                if (dStepW >= dStepH && dStepW > 32) dStepW = max(32, dStepW * 3 / 4);
                else if (dStepH > 32) dStepH = max(32, dStepH * 3 / 4);
            }
            // Very wide optical halos can exceed the normal tile budget.
            // Keep full support or decline this pass before allocating it.
            const size_t largestTile = tileArea(dStepW, dStepH);
            if (largestTile > kMaxTilePixels) {
                resetLocked();
                constexpr uint64_t bytesPerPixel = 12 + 8 + 6 * 16;
                const uint64_t available = pad_available_memory();
                if (available && largestTile * bytesPerPixel + (128ULL << 20) > available) return PAD_RAW_MEMORY;
            }
        }

        if (!engine) engine = std::make_unique<TileEngine>(k, k.regionQueue);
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
                    tileOutput = engine->buffer(outBytes);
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
                                                   pitch, uint32_t(left), uint32_t(top), uint32_t(fullW), uint32_t(fullH),
                                                   false, tileOutput, scan);
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                if (!rendered) return 0;

                const auto *src = static_cast<const uint16_t *>(tileOutput.contents);
                if (!downsample) {
                    int ox = sx0 - left, oy = sy0 - top;
                    int tw = dx1 - dx0, th = dy1 - dy0;
                    for (int row = 0; row < th; row++) {
                        const uint16_t *srcRow = src + (size_t(oy + row) * tileW + ox) * 4;
                        uint16_t *dstRow = outRGBA + (size_t(dy0 + row) * dstW + dx0) * 4;
                        memcpy(dstRow, srcRow, size_t(tw) * 8);
                    }
                } else {
                    auto downsampleRows = [&](int rowBegin, int rowEnd) {
                        for (int dy = rowBegin; dy < rowEnd; dy++) {
                            int r0 = max(sy0, y0 + int(floor(dy * scaleY)));
                            int r1 = min(sy1, max(r0 + 1, y0 + int(ceil((dy + 1) * scaleY))));
                            uint16_t *dstRow = outRGBA + (size_t(dy) * dstW + dx0) * 4;
                            for (int dx = dx0; dx < dx1; dx++, dstRow += 4) {
                                int c0 = max(sx0, x0 + int(floor(dx * scaleX)));
                                int c1 = min(sx1, max(c0 + 1, x0 + int(ceil((dx + 1) * scaleX))));
                                uint64_t sr = 0, sg = 0, sb = 0;
                                uint64_t count = uint64_t(r1 - r0) * uint64_t(c1 - c0);
                                for (int ry = r0; ry < r1; ry++) {
                                    const uint16_t *p = src + (size_t(ry - top) * tileW + (c0 - left)) * 4;
                                    for (int rx = c0; rx < c1; rx++, p += 4) {
                                        sr += p[0]; sg += p[1]; sb += p[2];
                                    }
                                }
                                dstRow[0] = uint16_t((sr + count / 2) / count);
                                dstRow[1] = uint16_t((sg + count / 2) / count);
                                dstRow[2] = uint16_t((sb + count / 2) / count);
                                dstRow[3] = 65535;
                            }
                        }
                    };
                    const int rows = dy1 - dy0;
                    if (rows >= 32 && size_t(sx1 - sx0) * size_t(sy1 - sy0) >= 200000) {
                        const int workers = min(10, max(1, rows / 16));
                        auto task = [&](size_t t) {
                            int rb = dy0 + int(int64_t(t) * rows / workers);
                            int re = dy0 + int(int64_t(t + 1) * rows / workers);
                            downsampleRows(rb, re);
                        };
                        dispatch_apply_f(workers, DISPATCH_APPLY_AUTO, &task,
                                         [](void *f, size_t i) { (*static_cast<decltype(task) *>(f))(i); });
                    } else {
                        downsampleRows(dy0, dy1);
                    }
                }
            }
        }
        if (pad_zoom_is_cancelled(cancelToken)) return 2;
#if TARGET_OS_OSX
        scratch.keep = !multiTile && sourceToken != 0 &&
                       (tileOutput.length + (engine ? engine->tileBytes() : 0)) <= physMem / 8;
#else
        scratch.keep = !multiTile && sourceToken != 0;
#endif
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

extern "C" void *pad_gpu_render_scan(void *preview, void *stock, const double *x, uint32_t seed,
                                     int filter, const float *scan_params28, const uint16_t **rgba) {
    if (!scan_params28) return pad_gpu_render(preview, stock, x, seed, filter, rgba);
    auto &gpu = *static_cast<pad::Preview *>(preview);
    @autoreleasepool {
        try {
            auto &m = *static_cast<pad::Material *>(stock);
            ScanParameters sp{};
            bool needsCpu = false;
            bool active = pad::buildScanParameters(m, scan_params28, sp, needsCpu);
            if (needsCpu) return nullptr;
            auto result = gpu.render(m, x, seed, m.filtered.empty() ? 0 : filter, active ? &sp : nullptr);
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

extern "C" int pad_gpu_render_subregion_scan(const float *rgb, const PadZoomRaw *raw,
                                             int fullW, int fullH, uint64_t sourceToken,
                                             int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                             void *stock, uint64_t stockToken, const double *controls, uint32_t seed, int filter,
                                             const float *scan_params28, uint64_t cancelToken, uint16_t *outRGBA) {
    if (!scan_params28) {
        return pad_gpu_render_subregion(rgb, raw, fullW, fullH, sourceToken,
                                        x0, y0, regionW, regionH, dstW, dstH,
                                        stock, stockToken, controls, seed, filter, cancelToken, outRGBA);
    }
    @autoreleasepool {
        try {
            if (!stock) {
                pad::sharedRegion().trim();
                return 0;
            }
            auto &m = *static_cast<pad::Material *>(stock);
            ScanParameters sp{};
            bool needsCpu = false;
            bool active = pad::buildScanParameters(m, scan_params28, sp, needsCpu);
            if (needsCpu) return 0;
            return pad::sharedRegion().render(rgb, raw, fullW, fullH, sourceToken,
                                              x0, y0, regionW, regionH, dstW, dstH,
                                              m, stockToken, controls, seed, filter, cancelToken, outRGBA,
                                              active ? &sp : nullptr);
        } catch (const std::bad_alloc &) { return PAD_RAW_MEMORY; }
        catch (...) { return 0; }
    }
}

extern "C" int pad_cpu_render_subregion_scan(const float *rgb, const PadZoomRaw *raw,
                                             int fullW, int fullH,
                                             int x0, int y0, int regionW, int regionH, int dstW, int dstH,
                                             void *stock, const double *controls, uint32_t seed, int filter,
                                             const float *scan_params28, uint64_t cancelToken, uint16_t *outRGBA) {
    using namespace std;
    if (pad_zoom_is_cancelled(cancelToken)) return 2;
    if (!stock || (rgb == nullptr) == (raw == nullptr) || !controls || !outRGBA) return 0;
    if (fullW <= 0 || fullH <= 0 || regionW <= 0 || regionH <= 0 || dstW <= 0 || dstH <= 0) return 0;
    if (x0 < 0 || y0 < 0 || x0 > fullW - regionW || y0 > fullH - regionH) return 0;
    if (dstW > regionW || dstH > regionH) return 0;
    try {
        const int optPad = pad_scan_optical_margin(stock, fullW, fullH, controls);
        const int detailPad = scan_params28 ? pad_scan_detail_margin(scan_params28) : 0;
        const int pad = clamp(optPad + detailPad, 0, max(fullW, fullH));

        constexpr size_t kMaxTilePixels = 1800000;
        const bool downsample = (dstW < regionW || dstH < regionH);
        const double scaleX = double(regionW) / double(dstW);
        const double scaleY = double(regionH) / double(dstH);

        const int fullLeft = max(0, x0 - pad), fullTop = max(0, y0 - pad);
        const int fullRight = min(fullW, x0 + regionW + pad), fullBottom = min(fullH, y0 + regionH + pad);
        const size_t singlePixels = size_t(fullRight - fullLeft) * size_t(fullBottom - fullTop);
        const bool multiTile = singlePixels > kMaxTilePixels;

        int dStepW = dstW, dStepH = dstH;
        if (multiTile) {
            int maxInnerSrc = max(192, 1340 - 2 * pad);
            size_t tileBudget = kMaxTilePixels;
            if (2 * pad >= 1024) {
                size_t minTile = size_t(min(fullW, 2 * pad + 256)) * size_t(min(fullH, 2 * pad + 256));
                tileBudget = max(kMaxTilePixels, minTile);
            }
            dStepW = max(32, min(dstW, int(floor(maxInnerSrc / scaleX))));
            dStepH = max(32, min(dstH, int(floor(maxInnerSrc / scaleY))));
            auto tileArea = [&](int dw, int dh) -> size_t {
                int sw = min(fullW, int(ceil(dw * scaleX)) + 1 + 2 * pad);
                int sh = min(fullH, int(ceil(dh * scaleY)) + 1 + 2 * pad);
                return size_t(sw) * size_t(sh);
            };
            while (tileArea(dStepW, dStepH) > tileBudget && (dStepW > 32 || dStepH > 32)) {
                if (dStepW >= dStepH && dStepW > 32) dStepW = max(32, dStepW * 3 / 4);
                else if (dStepH > 32) dStepH = max(32, dStepH * 3 / 4);
            }
            const size_t largestTile = tileArea(dStepW, dStepH);
            if (largestTile > kMaxTilePixels) {
                constexpr uint64_t bytesPerPixel = 64;
                const uint64_t available = pad_available_memory();
                if (available && largestTile * bytesPerPixel + (128ULL << 20) > available) return PAD_RAW_MEMORY;
            }
        }

        vector<float> tileIn, tileOut;
        vector<uint16_t> encoded;
        for (int dy0 = 0; dy0 < dstH; dy0 += dStepH) {
            const int dy1 = min(dstH, dy0 + dStepH);
            const int sy0 = downsample ? (y0 + int(floor(dy0 * scaleY))) : (y0 + dy0);
            const int sy1 = downsample ? min(y0 + regionH, y0 + int(ceil(dy1 * scaleY))) : (y0 + dy1);
            const int top = max(0, sy0 - pad);
            const int bottom = min(fullH, sy1 + pad);
            const int tileH = bottom - top;
            for (int dx0 = 0; dx0 < dstW; dx0 += dStepW) {
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                const int dx1 = min(dstW, dx0 + dStepW);
                const int sx0 = downsample ? (x0 + int(floor(dx0 * scaleX))) : (x0 + dx0);
                const int sx1 = downsample ? min(x0 + regionW, x0 + int(ceil(dx1 * scaleX))) : (x0 + dx1);
                const int left = max(0, sx0 - pad);
                const int right = min(fullW, sx1 + pad);
                const int tileW = right - left;
                const size_t pixels = size_t(tileW) * size_t(tileH);

                tileIn.resize(pixels * 3);
                if (raw) {
                    const int status = pad_zoom_copy(raw, left, top, tileW, tileH, tileIn.data());
                    if (status == PAD_RAW_MEMORY) return PAD_RAW_MEMORY;
                    if (status != 1) return pad_zoom_is_cancelled(cancelToken) ? 2 : 0;
                } else {
                    for (int row = 0; row < tileH; ++row) {
                        const float *srcRow = rgb + (size_t(top + row) * size_t(fullW) + size_t(left)) * 3;
                        memcpy(tileIn.data() + size_t(row) * size_t(tileW) * 3, srcRow, size_t(tileW) * 12);
                    }
                }
                if (pad_zoom_is_cancelled(cancelToken)) return 2;

                tileOut.resize(pixels * 3);
                if (pad_render_scan_tile(stock, tileIn.data(), tileW, tileH,
                                         left, top, fullW, fullH,
                                         controls, seed, filter, scan_params28, tileOut.data()) != 1) {
                    return 0;
                }
                if (pad_zoom_is_cancelled(cancelToken)) return 2;

                encoded.resize(pixels * 4);
                const int outSpace = static_cast<const pad::Material *>(stock)->outputSpace;
                pad_encode_space(tileOut.data(), int(pixels), outSpace, encoded.data());
                const uint16_t *src = encoded.data();
                if (!downsample) {
                    const int ox = sx0 - left, oy = sy0 - top;
                    const int tw = dx1 - dx0, th = dy1 - dy0;
                    for (int row = 0; row < th; ++row) {
                        const uint16_t *srcRow = src + (size_t(oy + row) * size_t(tileW) + size_t(ox)) * 4;
                        uint16_t *dstRow = outRGBA + (size_t(dy0 + row) * size_t(dstW) + size_t(dx0)) * 4;
                        memcpy(dstRow, srcRow, size_t(tw) * 8);
                    }
                } else {
                    for (int dy = dy0; dy < dy1; ++dy) {
                        const int r0 = max(sy0, y0 + int(floor(dy * scaleY)));
                        const int r1 = min(sy1, max(r0 + 1, y0 + int(ceil((dy + 1) * scaleY))));
                        uint16_t *dstRow = outRGBA + (size_t(dy) * size_t(dstW) + size_t(dx0)) * 4;
                        for (int dx = dx0; dx < dx1; ++dx, dstRow += 4) {
                            const int c0 = max(sx0, x0 + int(floor(dx * scaleX)));
                            const int c1 = min(sx1, max(c0 + 1, x0 + int(ceil((dx + 1) * scaleX))));
                            uint64_t sr = 0, sg = 0, sb = 0;
                            const uint64_t count = uint64_t(r1 - r0) * uint64_t(c1 - c0);
                            for (int ry = r0; ry < r1; ++ry) {
                                const uint16_t *p = src + (size_t(ry - top) * size_t(tileW) + size_t(c0 - left)) * 4;
                                for (int rx = c0; rx < c1; ++rx, p += 4) {
                                    sr += p[0]; sg += p[1]; sb += p[2];
                                }
                            }
                            dstRow[0] = uint16_t((sr + count / 2) / count);
                            dstRow[1] = uint16_t((sg + count / 2) / count);
                            dstRow[2] = uint16_t((sb + count / 2) / count);
                            dstRow[3] = 65535;
                        }
                    }
                }
            }
        }
        return pad_zoom_is_cancelled(cancelToken) ? 2 : 1;
    } catch (const std::bad_alloc &) { return PAD_RAW_MEMORY; }
    catch (...) { return 0; }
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
