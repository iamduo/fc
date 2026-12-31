#pragma once
#include <cstdint>
#include <string>

namespace fc_io {

// Writes a 16-bit RGB PNG (sRGB chunk for outputSpace=0, cICP Display P3 / Rec.2100 PQ for 1..3).
bool writePng16(const char *path, const float *linearRgb, int w, int h, std::string &err, int outputSpace = 0);

// Writes an uncompressed 16-bit RGB baseline/extended TIFF directly (sRGB/P3 or Rec.2100 PQ).
bool writeTiff16(const char *path, const float *linearRgb, int w, int h, std::string &err, int outputSpace = 0);

// Encodes linear sRGB float RGB to RGBA_8888 (alpha=255) for Android Bitmap.
void encodeLinearToRgba8(const float *linearRgb, int w, int h, uint8_t *rgba8, int strideBytes);

// Decodes RGBA_8888 (sRGB) to linear Rec.2020 float RGB matching pad_sdr().
void decodeRgba8ToRec2020(const uint8_t *rgba8, int w, int h, int strideBytes, float *rec2020);

// Reads an uncompressed 8-bit or 16-bit RGB/RGBA TIFF into linear Rec.2020 float RGB.
// Allocates *out with new float[3 * outW * outH].
bool readTiff(const char *path, float **out, int *outW, int *outH, std::string &err);

} // namespace fc_io
