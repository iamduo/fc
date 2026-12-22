#pragma once
#include <cstdint>
#include <string>

namespace fc_io {

// Writes a 16-bit RGB sRGB PNG (with sRGB chunk) directly via zlib.
// linearRgb is tightly packed w*h*3 linear sRGB floats (0..1).
bool writePng16(const char *path, const float *linearRgb, int w, int h, std::string &err);

// Writes an uncompressed 16-bit RGB baseline/extended TIFF directly.
bool writeTiff16(const char *path, const float *linearRgb, int w, int h, std::string &err);

// Encodes linear sRGB float RGB to RGBA_8888 (alpha=255) for Android Bitmap.
void encodeLinearToRgba8(const float *linearRgb, int w, int h, uint8_t *rgba8, int strideBytes);

// Encodes a tile of linear sRGB float RGB directly to 10-bit P010 (BT.709 YCbCr 4:2:0, MSB-aligned << 6).
// Coordinates outside [0, imgW) x [0, imgH) replicate the edge pixel.
void encodeLinearTileToP010(
    const float *linearRgb, int imgW, int imgH,
    int tileX, int tileY, int tileW, int tileH,
    bool fullRange,
    uint8_t *yDst, int yRowStride,
    uint8_t *uDst, int uRowStride, int uPixelStride,
    uint8_t *vDst, int vRowStride, int vPixelStride
);

// Decodes RGBA_8888 (sRGB) to linear Rec.2020 float RGB matching pad_sdr().
void decodeRgba8ToRec2020(const uint8_t *rgba8, int w, int h, int strideBytes, float *rec2020);

// Reads an uncompressed 8-bit or 16-bit RGB/RGBA TIFF into linear Rec.2020 float RGB.
// Allocates *out with new float[3 * outW * outH].
bool readTiff(const char *path, float **out, int *outW, int *outH, std::string &err);

} // namespace fc_io
