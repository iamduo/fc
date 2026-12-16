#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <cmath>
#include <memory>
#include "Bridge.h"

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
        const bool reverse = orientation == 3 || orientation == 4 || orientation >= 7;
        const int cols = sideways ? height : width;
        const int lines = sideways ? width : height;
        double ratio = edge > 0 ? std::min(1., double(edge)/std::max(cols,lines)) : 1.;
        const int destWidth = std::max(1, int(nearbyint(cols * ratio)));
        const int destHeight = std::max(1, int(nearbyint(lines * ratio)));
        id space = CFBridgingRelease(CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearITUR_2020));
        const int rows = std::min(int(height), std::max(1, 1048576 / int(width)));
        std::unique_ptr<float[]> strip(new(std::nothrow) float[4LL * rows * width]());
        std::unique_ptr<float[]> rgb(new(std::nothrow) float[3LL * destWidth * destHeight]());
        if (!strip || !rgb) return 3;
        int clipped = 0;
        for (int top=0; top<height; top+=rows) @autoreleasepool {
            int n = std::min(rows, int(height)-top);
            CGContextRef ctx = CGBitmapContextCreate(strip.get(), width, n, 32, 16*width,
                (__bridge CGColorSpaceRef)space, kCGBitmapFloatComponents | kCGBitmapByteOrder32Host |
                (uint32_t)kCGImageAlphaPremultipliedLast);
            if (!ctx) return 1;
            CGContextSetBlendMode(ctx, kCGBlendModeCopy);
            CGContextDrawImage(ctx, CGRectMake(0,top+n-height,width,height), image);
            CGContextRelease(ctx);
            for (int y=top; y<top+n; ++y) {
                for (int x=0; x<width; ++x) {
                    int u = sideways ? y : x, v = sideways ? x : y;
                    if (orientation == 2 || orientation == 3 || orientation == 6 || orientation == 7)
                        u = cols-1-u;
                    if (reverse) v = lines-1-v;
                    int dx = int64_t(u) * destWidth / cols;
                    int dy = int64_t(v) * destHeight / lines;
                    float *p = strip.get()+4*((y-top)*width+x);
                    // Core Graphics returns premultiplied pixels. Composite over white.
                    float white = 1-p[3];
                    float r = std::max(p[0]+white,0.f), g = std::max(p[1]+white,0.f), b = std::max(p[2]+white,0.f);
                    float l = .2627f*r+.6780f*g+.0593f*b;
                    if (!std::isfinite(l)) return 1;
                    clipped += std::max({r,g,b}) >= 1.f;
                    // Same bounded inverse shoulder as the SDR importer.
                    float s = l>.18f ? (.18f+(l-.18f)*.82f/std::max(1-l,.14f))/l : 1;
                    float *q = rgb.get()+3*(dy*destWidth+dx);
                    q[0]+=r*s; q[1]+=g*s; q[2]+=b*s;
                }
            }
        }
        if (ratio < 1) {
            auto span = [](int i, int src, int dst) {
                return ((i+1LL)*src+dst-1)/dst - (1LL*i*src+dst-1)/dst;
            };
            for (int y=0; y<destHeight; ++y) for (int x=0; x<destWidth; ++x) {
                float count = span(y,lines,destHeight)*span(x,cols,destWidth);
                for (int c=0; c<3; ++c) rgb[3*(y*destWidth+x)+c] /= count;
            }
        }
        *nw = cols;
        *nh = lines;
        *w = destWidth;
        *h = destHeight;
        *peak = double(clipped)/(width*height);
        *out = rgb.release();
        return 0;
    }
}

extern "C" void fc_tiff_free(float *data) { delete[] data; }
