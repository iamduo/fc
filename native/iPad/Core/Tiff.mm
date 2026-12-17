#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <dispatch/dispatch.h>
#include <algorithm>
#include <atomic>
#include <cmath>
#include <memory>
#include <vector>
#include "Bridge.h"

namespace {
template<typename F> void parallelRows(int n, int threshold, F fn) {
    int workers = std::min(10, std::max(1, n / std::max(1, threshold)));
    if (workers <= 1) { fn(0, n); return; }
    auto task = [&](size_t i) { fn(int(int64_t(i) * n / workers), int(int64_t(i + 1) * n / workers)); };
    dispatch_apply_f(workers, DISPATCH_APPLY_AUTO, &task,
                     [](void *f, size_t i) { (*static_cast<decltype(task) *>(f))(i); });
}
} // namespace

// Shared ColorSync path. Keep the source profile until conversion to linear
// Rec.2020. A full-frame 32-bit RGBA scratch surface would cost 1.6 GB at 102 MP.
extern "C" int fc_tiff(const char *path, int edge, float **out, int *w, int *h,
                       int *nw, int *nh, double *peak) {
    @autoreleasepool {
        NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
        if (!source) return 1;
        NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, nullptr));
        NSInteger width = [props[(__bridge NSString *)kCGImagePropertyPixelWidth] integerValue];
        NSInteger height = [props[(__bridge NSString *)kCGImagePropertyPixelHeight] integerValue];
        if (height <= 0 || width <= 0 || width > 128000000 / height) {
            CFRelease(source);
            return 2;
        }
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0,
            (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageSourceShouldAllowFloat: @YES});
        auto status = CGImageSourceGetStatusAtIndex(source, 0);
        CFRelease(source);
        if (!image) return 1;
        std::unique_ptr<CGImage, decltype(&CGImageRelease)> original(image, CGImageRelease);
        if (status != kCGImageStatusComplete) return 1;
        int orientation = [props[(__bridge NSString *)kCGImagePropertyOrientation] intValue];
        if (orientation < 1 || orientation > 8) orientation = 1;
        const bool sideways = orientation >= 5;
        const bool flipX = orientation == 2 || orientation == 3 || orientation == 6 || orientation == 7;
        const bool reverse = orientation == 3 || orientation == 4 || orientation >= 7;
        const int cols = sideways ? int(height) : int(width);
        const int lines = sideways ? int(width) : int(height);
        const double ratio = edge > 0 ? std::min(1., double(edge) / std::max(cols, lines)) : 1.;
        const int destWidth = std::max(1, int(nearbyint(cols * ratio)));
        const int destHeight = std::max(1, int(nearbyint(lines * ratio)));
        id space = CFBridgingRelease(CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearITUR_2020));
        const int rows = std::min(int(height), std::max(1, 1048576 / int(width)));
        std::unique_ptr<float[]> strip(new(std::nothrow) float[4LL * rows * width]);
        std::unique_ptr<float[]> rgb(ratio < 1 ? new(std::nothrow) float[3LL * destWidth * destHeight]()
                                               : new(std::nothrow) float[3LL * destWidth * destHeight]);
        if (!strip || !rgb) return 3;
        std::vector<int> mapX, mapY;
        if (ratio < 1) {
            mapX.resize(width);
            for (int x = 0; x < width; ++x) {
                int coord = sideways ? (reverse ? lines - 1 - x : x) : (flipX ? cols - 1 - x : x);
                mapX[x] = int(int64_t(coord) * (sideways ? destHeight : destWidth) / (sideways ? lines : cols));
            }
            mapY.resize(height);
            for (int y = 0; y < height; ++y) {
                int coord = sideways ? (flipX ? cols - 1 - y : y) : (reverse ? lines - 1 - y : y);
                mapY[y] = int(int64_t(coord) * (sideways ? destWidth : destHeight) / (sideways ? cols : lines));
            }
        }
        std::atomic<int64_t> clipped{0};
        std::atomic<int> bad{0};
        const int W = int(width);
        for (int top = 0; top < height; top += rows) @autoreleasepool {
            int n = std::min(rows, int(height) - top);
            CGContextRef ctx = CGBitmapContextCreate(strip.get(), width, n, 32, 16 * width,
                (__bridge CGColorSpaceRef)space, kCGBitmapFloatComponents | kCGBitmapByteOrder32Host |
                (uint32_t)kCGImageAlphaPremultipliedLast);
            if (!ctx) return 1;
            CGContextSetBlendMode(ctx, kCGBlendModeCopy);
            CGContextDrawImage(ctx, CGRectMake(0, top + n - height, width, height), image);
            CGContextRelease(ctx);
            if (ratio >= 1) {
                parallelRows(n, std::max(1, 16384 / W), [&](int y0, int y1) {
                    int64_t localClip = 0;
                    for (int row = y0; row < y1; ++row) {
                        const int y = top + row;
                        const float *p = strip.get() + 4LL * row * W;
                        if (orientation == 1) {
                            float *q = rgb.get() + 3LL * y * destWidth;
                            for (int x = 0; x < W; ++x, p += 4, q += 3) {
                                float white = 1.f - p[3];
                                float r = std::max(p[0] + white, 0.f);
                                float g = std::max(p[1] + white, 0.f);
                                float b = std::max(p[2] + white, 0.f);
                                float l = .2627f * r + .6780f * g + .0593f * b;
                                if (!std::isfinite(l)) { bad.store(1, std::memory_order_relaxed); return; }
                                localClip += std::max({r, g, b}) >= 1.f;
                                float s = l > .18f ? (.18f + (l - .18f) * .82f / std::max(1.f - l, .14f)) / l : 1.f;
                                q[0] = r * s; q[1] = g * s; q[2] = b * s;
                            }
                        } else {
                            for (int x = 0; x < W; ++x, p += 4) {
                                int u = sideways ? y : x, v = sideways ? x : y;
                                if (flipX) u = cols - 1 - u;
                                if (reverse) v = lines - 1 - v;
                                float white = 1.f - p[3];
                                float r = std::max(p[0] + white, 0.f);
                                float g = std::max(p[1] + white, 0.f);
                                float b = std::max(p[2] + white, 0.f);
                                float l = .2627f * r + .6780f * g + .0593f * b;
                                if (!std::isfinite(l)) { bad.store(1, std::memory_order_relaxed); return; }
                                localClip += std::max({r, g, b}) >= 1.f;
                                float s = l > .18f ? (.18f + (l - .18f) * .82f / std::max(1.f - l, .14f)) / l : 1.f;
                                float *q = rgb.get() + 3LL * (v * destWidth + u);
                                q[0] = r * s; q[1] = g * s; q[2] = b * s;
                            }
                        }
                    }
                    clipped.fetch_add(localClip, std::memory_order_relaxed);
                });
            } else if (!sideways) {
                // Partition by destination row so each worker writes disjoint rows in ascending source order.
                const int d0 = mapY[top], d1 = mapY[top + n - 1];
                const int dyLo = std::min(d0, d1), dyHi = std::max(d0, d1);
                const int count = dyHi - dyLo + 1;
                parallelRows(count, std::max(1, count / 10), [&](int b0, int b1) {
                    const int lo = dyLo + b0, hi = dyLo + b1 - 1;
                    int64_t localClip = 0;
                    for (int row = 0; row < n; ++row) {
                        const int dy = mapY[top + row];
                        if (dy < lo || dy > hi) continue;
                        const float *p = strip.get() + 4LL * row * W;
                        float *dstRow = rgb.get() + 3LL * dy * destWidth;
                        for (int x = 0; x < W; ++x, p += 4) {
                            float white = 1.f - p[3];
                            float r = std::max(p[0] + white, 0.f);
                            float g = std::max(p[1] + white, 0.f);
                            float b = std::max(p[2] + white, 0.f);
                            float l = .2627f * r + .6780f * g + .0593f * b;
                            if (!std::isfinite(l)) { bad.store(1, std::memory_order_relaxed); return; }
                            localClip += std::max({r, g, b}) >= 1.f;
                            float s = l > .18f ? (.18f + (l - .18f) * .82f / std::max(1.f - l, .14f)) / l : 1.f;
                            float *q = dstRow + 3 * mapX[x];
                            q[0] += r * s; q[1] += g * s; q[2] += b * s;
                        }
                    }
                    clipped.fetch_add(localClip, std::memory_order_relaxed);
                });
            } else {
                // Sideways: x maps monotonically to dy, so partition by dy across x.
                parallelRows(destHeight, std::max(1, destHeight / 10), [&](int dy0, int dy1) {
                    int xStart = W, xEnd = 0;
                    for (int x = 0; x < W; ++x) {
                        if (mapX[x] >= dy0 && mapX[x] < dy1) {
                            xStart = std::min(xStart, x);
                            xEnd = std::max(xEnd, x + 1);
                        }
                    }
                    if (xStart >= xEnd) return;
                    int64_t localClip = 0;
                    for (int row = 0; row < n; ++row) {
                        const int dx = mapY[top + row];
                        const float *p = strip.get() + 4LL * (row * W + xStart);
                        for (int x = xStart; x < xEnd; ++x, p += 4) {
                            float white = 1.f - p[3];
                            float r = std::max(p[0] + white, 0.f);
                            float g = std::max(p[1] + white, 0.f);
                            float b = std::max(p[2] + white, 0.f);
                            float l = .2627f * r + .6780f * g + .0593f * b;
                            if (!std::isfinite(l)) { bad.store(1, std::memory_order_relaxed); return; }
                            localClip += std::max({r, g, b}) >= 1.f;
                            float s = l > .18f ? (.18f + (l - .18f) * .82f / std::max(1.f - l, .14f)) / l : 1.f;
                            float *q = rgb.get() + 3LL * (mapX[x] * destWidth + dx);
                            q[0] += r * s; q[1] += g * s; q[2] += b * s;
                        }
                    }
                    clipped.fetch_add(localClip, std::memory_order_relaxed);
                });
            }
            if (bad.load(std::memory_order_relaxed)) return 1;
        }
        if (ratio < 1) {
            auto span = [](int i, int src, int dst) {
                return ((i + 1LL) * src + dst - 1) / dst - (1LL * i * src + dst - 1) / dst;
            };
            parallelRows(destHeight, std::max(1, 16384 / destWidth), [&](int y0, int y1) {
                for (int y = y0; y < y1; ++y) {
                    const float sy = float(span(y, lines, destHeight));
                    float *row = rgb.get() + 3LL * y * destWidth;
                    for (int x = 0; x < destWidth; ++x) {
                        const float inv = 1.f / (sy * float(span(x, cols, destWidth)));
                        row[3 * x] *= inv;
                        row[3 * x + 1] *= inv;
                        row[3 * x + 2] *= inv;
                    }
                }
            });
        }
        *nw = cols;
        *nh = lines;
        *w = destWidth;
        *h = destHeight;
        *peak = double(clipped.load()) / (double(width) * height);
        *out = rgb.release();
        return 0;
    }
}

extern "C" void fc_tiff_free(float *data) { delete[] data; }
