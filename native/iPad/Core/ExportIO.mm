#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <cstdint>

static NSMutableDictionary *sanitizedMetadataForSource(const char *srcPath, int outW, int outH, BOOL *hasAny) {
    if (hasAny) *hasAny = NO;
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    if (!srcPath || !*srcPath) return out;
    NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:srcPath]];
    NSDictionary *opts = @{ (__bridge NSString *)kCGImageSourceShouldCache: @NO };
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, (__bridge CFDictionaryRef)opts);
    if (!source) return out;
    NSDictionary *props = CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source, 0, (__bridge CFDictionaryRef)opts));
    CFRelease(source);
    if (!props) return out;

    BOOL copied = NO;
    NSDictionary *rawExif = props[(__bridge NSString *)kCGImagePropertyExifDictionary];
    if ([rawExif isKindOfClass:[NSDictionary class]] && rawExif.count > 0) {
        NSMutableDictionary *exif = [rawExif mutableCopy];
        [exif removeObjectForKey:(__bridge NSString *)kCGImagePropertyExifMakerNote];
        [exif removeObjectForKey:(__bridge NSString *)kCGImagePropertyExifPixelXDimension];
        [exif removeObjectForKey:(__bridge NSString *)kCGImagePropertyExifPixelYDimension];
        [exif removeObjectForKey:(__bridge NSString *)kCGImagePropertyExifColorSpace];
        if (exif.count > 0) {
            exif[(__bridge NSString *)kCGImagePropertyExifPixelXDimension] = @(outW);
            exif[(__bridge NSString *)kCGImagePropertyExifPixelYDimension] = @(outH);
            exif[(__bridge NSString *)kCGImagePropertyExifColorSpace] = @1;
            out[(__bridge NSString *)kCGImagePropertyExifDictionary] = exif;
            copied = YES;
        }
    }
    NSDictionary *gps = props[(__bridge NSString *)kCGImagePropertyGPSDictionary];
    if ([gps isKindOfClass:[NSDictionary class]] && gps.count > 0) {
        out[(__bridge NSString *)kCGImagePropertyGPSDictionary] = gps;
        copied = YES;
    }
    NSDictionary *iptc = props[(__bridge NSString *)kCGImagePropertyIPTCDictionary];
    if ([iptc isKindOfClass:[NSDictionary class]] && iptc.count > 0) {
        out[(__bridge NSString *)kCGImagePropertyIPTCDictionary] = iptc;
        copied = YES;
    }
    NSDictionary *rawAux = props[(__bridge NSString *)kCGImagePropertyExifAuxDictionary];
    if ([rawAux isKindOfClass:[NSDictionary class]] && rawAux.count > 0) {
        NSArray *auxKeys = @[
            (__bridge NSString *)kCGImagePropertyExifAuxLensModel,
            (__bridge NSString *)kCGImagePropertyExifAuxLensInfo,
            (__bridge NSString *)kCGImagePropertyExifAuxLensID,
            (__bridge NSString *)kCGImagePropertyExifAuxSerialNumber,
        ];
        NSMutableDictionary *aux = [NSMutableDictionary dictionary];
        for (NSString *k in auxKeys) {
            id v = rawAux[k];
            if (v) aux[k] = v;
        }
        if (aux.count > 0) {
            out[(__bridge NSString *)kCGImagePropertyExifAuxDictionary] = aux;
            copied = YES;
        }
    }
    NSDictionary *rawTiff = props[(__bridge NSString *)kCGImagePropertyTIFFDictionary];
    NSMutableDictionary *tiff = [NSMutableDictionary dictionary];
    if ([rawTiff isKindOfClass:[NSDictionary class]]) {
        NSArray *tiffKeys = @[
            (__bridge NSString *)kCGImagePropertyTIFFMake,
            (__bridge NSString *)kCGImagePropertyTIFFModel,
            (__bridge NSString *)kCGImagePropertyTIFFDateTime,
            (__bridge NSString *)kCGImagePropertyTIFFArtist,
            (__bridge NSString *)kCGImagePropertyTIFFCopyright,
            (__bridge NSString *)kCGImagePropertyTIFFImageDescription,
        ];
        for (NSString *k in tiffKeys) {
            id v = rawTiff[k];
            if (v) tiff[k] = v;
        }
    }
    if (tiff.count > 0 || copied) {
        tiff[(__bridge NSString *)kCGImagePropertyTIFFOrientation] = @1;
        tiff[(__bridge NSString *)kCGImagePropertyTIFFSoftware] = @"Film Computer";
        out[(__bridge NSString *)kCGImagePropertyTIFFDictionary] = tiff;
        out[(__bridge NSString *)kCGImagePropertyOrientation] = @1;
        copied = YES;
    }
    if (hasAny) *hasAny = copied;
    return out;
}

extern "C" int fc_source_has_metadata(const char *srcPath) {
    @autoreleasepool {
        BOOL hasAny = NO;
        (void)sanitizedMetadataForSource(srcPath, 1, 1, &hasAny);
        return hasAny ? 1 : 0;
    }
}

// format: 0 = JPEG (uint8 RGB), 1 = PNG (uint16 RGB), 2 = TIFF (uint16 RGB)
// colorSpace: 0 = sRGB, 1 = Display P3, 2 = Rec.2100 PQ (HDR)
extern "C" int fc_write_image_metadata_space(
    const char *srcPath, const char *dstPath, int format,
    const void *rgbPixels, int width, int height, int quality, int preserveMetadata, int colorSpace
) {
    @autoreleasepool {
        if (!dstPath || !rgbPixels || width <= 0 || height <= 0) return 0;
        CFStringRef uti = nullptr;
        if (format == 0) uti = CFSTR("public.jpeg");
        else if (format == 1) uti = CFSTR("public.png");
        else if (format == 2) uti = CFSTR("public.tiff");
        else return 0;

        CFStringRef csName = kCGColorSpaceSRGB;
        if (colorSpace == 1) csName = kCGColorSpaceDisplayP3;
        else if (colorSpace >= 2 && format != 0) csName = kCGColorSpaceITUR_2100_PQ;
        else if (colorSpace >= 2 && format == 0) csName = kCGColorSpaceDisplayP3;
        CGColorSpaceRef cgSpace = CGColorSpaceCreateWithName(csName);
        if (!cgSpace) cgSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        if (!cgSpace) return 0;

        CGImageRef image = nullptr;
        NSData *pixelData = nil;
        if (format == 0) {
            // Convert tightly packed RGB8 -> RGBA8 for CGImage
            const uint8_t *src = static_cast<const uint8_t *>(rgbPixels);
            size_t count = size_t(width) * size_t(height);
            NSMutableData *rgba = [NSMutableData dataWithLength:count * 4];
            if (!rgba) { CGColorSpaceRelease(cgSpace); return 0; }
            uint8_t *dst = static_cast<uint8_t *>(rgba.mutableBytes);
            for (size_t i = 0; i < count; ++i) {
                dst[4 * i + 0] = src[3 * i + 0];
                dst[4 * i + 1] = src[3 * i + 1];
                dst[4 * i + 2] = src[3 * i + 2];
                dst[4 * i + 3] = 255;
            }
            pixelData = rgba;
            CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixelData);
            if (provider) {
                image = CGImageCreate(width, height, 8, 32, size_t(width) * 4, cgSpace,
                                      (CGBitmapInfo)kCGImageAlphaNoneSkipLast,
                                      provider, nullptr, false, kCGRenderingIntentDefault);
                CGDataProviderRelease(provider);
            }
        } else {
            // Convert tightly packed RGB16 -> RGBA16 (host byte order) for CGImage
            const uint16_t *src = static_cast<const uint16_t *>(rgbPixels);
            size_t count = size_t(width) * size_t(height);
            NSMutableData *rgba = [NSMutableData dataWithLength:count * 8];
            if (!rgba) { CGColorSpaceRelease(cgSpace); return 0; }
            uint16_t *dst = static_cast<uint16_t *>(rgba.mutableBytes);
            for (size_t i = 0; i < count; ++i) {
                dst[4 * i + 0] = src[3 * i + 0];
                dst[4 * i + 1] = src[3 * i + 1];
                dst[4 * i + 2] = src[3 * i + 2];
                dst[4 * i + 3] = 65535;
            }
            pixelData = rgba;
            CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixelData);
            if (provider) {
                image = CGImageCreate(width, height, 16, 64, size_t(width) * 8, cgSpace,
                                      kCGBitmapByteOrder16Little | kCGImageAlphaNoneSkipLast,
                                      provider, nullptr, false, kCGRenderingIntentDefault);
                CGDataProviderRelease(provider);
            }
        }
        CGColorSpaceRelease(cgSpace);
        if (!image) return 0;

        NSURL *dstURL = [NSURL fileURLWithPath:[NSString stringWithUTF8String:dstPath]];
        CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)dstURL,
                                                                     uti, 1, nullptr);
        if (!dest) {
            CGImageRelease(image);
            return 0;
        }
        BOOL hasAny = NO;
        NSMutableDictionary *meta = preserveMetadata
            ? sanitizedMetadataForSource(srcPath, width, height, &hasAny)
            : [NSMutableDictionary dictionary];
        if (colorSpace >= 1 && meta[(__bridge NSString *)kCGImagePropertyExifDictionary]) {
            NSMutableDictionary *exif = [meta[(__bridge NSString *)kCGImagePropertyExifDictionary] mutableCopy];
            exif[(__bridge NSString *)kCGImagePropertyExifColorSpace] = @65535; // Uncalibrated / ICC profile authoritative
            meta[(__bridge NSString *)kCGImagePropertyExifDictionary] = exif;
        }
        if (format == 0) {
            int q = std::clamp(quality, 60, 100);
            meta[(__bridge NSString *)kCGImageDestinationLossyCompressionQuality] = @(double(q) / 100.0);
        }
        CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)meta);
        BOOL ok = CGImageDestinationFinalize(dest);
        CFRelease(dest);
        CGImageRelease(image);
        return ok ? 1 : 0;
    }
}

extern "C" int fc_write_image_metadata(
    const char *srcPath, const char *dstPath, int format,
    const void *rgbPixels, int width, int height, int quality, int preserveMetadata
) {
    return fc_write_image_metadata_space(srcPath, dstPath, format, rgbPixels, width, height, quality, preserveMetadata, 0);
}
