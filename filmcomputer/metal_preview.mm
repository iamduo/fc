// Synchronous Python FFI. PreviewJobs may submit on multiple threads. Only
// immutable pipeline state and the thread-safe Metal submission queue are shared.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#include <cstring>
#include <cstdio>

static id<MTLDevice> gpu;
static id<MTLCommandQueue> queue;
static id<MTLComputePipelineState> pipeline;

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
        id<MTLFunction> function = [library newFunctionWithName:@"develop"];
        if (function) pipeline = [gpu newComputePipelineStateWithFunction:function error:&error];
        if (!pipeline) {
            fprintf(stderr, "Metal preview unavailable: %s\n",
                    error.localizedDescription.UTF8String ?: "Missing shader");
            return -1;
        }
        queue = [gpu newCommandQueue];
        return queue ? 1 : -1;
    }
}

// Params and Pass are both 128 bytes (see preview.metal). Keep the image,
// scratch planes and tables on device through the entire processing chain.
extern "C" int fc_run(const uint32_t *config, const uint8_t *ops, uint32_t steps,
                      const float *image, float *out, const void **tables, const size_t *lengths) {
    @autoreleasepool {
        const size_t count = size_t(config[0])*config[1], bytes = count*3*sizeof(float);
        if (!queue || !count || count > INT32_MAX/3 || count*16 > gpu.maxBufferLength ||
            count*44 > gpu.recommendedMaxWorkingSetSize/2) return 0;
        id<MTLBuffer> frame = [gpu newBufferWithBytes:image length:bytes options:MTLResourceStorageModeShared];
        id<MTLBuffer> a = [gpu newBufferWithLength:16*count options:MTLResourceStorageModePrivate];
        id<MTLBuffer> b = [gpu newBufferWithLength:16*count options:MTLResourceStorageModePrivate];
        if (!frame || !a || !b) return 0;
        id<MTLBuffer> buffers[5];
        for (unsigned i=0; i<5; i++) {
            buffers[i] = [gpu newBufferWithBytes:tables[i] length:lengths[i] options:MTLResourceStorageModeShared];
            if (!buffers[i]) return 0;
        }
        id<MTLCommandBuffer> command = [queue commandBuffer];
        id<MTLComputeCommandEncoder> encoder = [command computeCommandEncoder];
        if (!encoder) return 0;
        [encoder setComputePipelineState:pipeline];
        [encoder setBuffer:frame offset:0 atIndex:0];
        [encoder setBuffer:a offset:0 atIndex:1];
        [encoder setBuffer:b offset:0 atIndex:2];
        [encoder setBytes:config length:128 atIndex:3];
        for (unsigned i=0; i<5; i++) [encoder setBuffer:buffers[i] offset:0 atIndex:4+i];
        NSUInteger width = MIN(pipeline.maxTotalThreadsPerThreadgroup, 256u);
        for (unsigned i=0; i<steps; i++) {
            [encoder setBytes:ops+128*i length:128 atIndex:9];
            [encoder dispatchThreads:MTLSizeMake(count,1,1) threadsPerThreadgroup:MTLSizeMake(width,1,1)];
            if (i+1<steps) [encoder memoryBarrierWithScope:MTLBarrierScopeBuffers];
        }
        [encoder endEncoding];
        [command commit];
        [command waitUntilCompleted];
        if (command.status != MTLCommandBufferStatusCompleted) return 0;
        memcpy(out, frame.contents, bytes);
        return 1;
    }
}
