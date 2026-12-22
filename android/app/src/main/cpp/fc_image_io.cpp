#include "fc_image_io.hpp"
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <vector>
#include <zlib.h>

namespace fc_io {

namespace {

inline float linearToSrgb(float v) {
    v = std::clamp(v, 0.f, 1.f);
    return v <= 0.0031308f ? 12.92f * v : 1.055f * std::pow(v, 1.f / 2.4f) - 0.055f;
}

inline void writeBE32(std::ofstream &out, uint32_t v) {
    uint8_t b[4] = {uint8_t(v >> 24), uint8_t(v >> 16), uint8_t(v >> 8), uint8_t(v)};
    out.write(reinterpret_cast<const char *>(b), 4);
}

inline void writeChunk(std::ofstream &out, const char type[4], const uint8_t *data, uint32_t len) {
    writeBE32(out, len);
    out.write(type, 4);
    if (len > 0 && data) out.write(reinterpret_cast<const char *>(data), len);
    uLong crc = crc32(0L, Z_NULL, 0);
    crc = crc32(crc, reinterpret_cast<const Bytef *>(type), 4);
    if (len > 0 && data) crc = crc32(crc, data, len);
    writeBE32(out, uint32_t(crc));
}

inline void writeLE16(std::ofstream &out, uint16_t v) {
    uint8_t b[2] = {uint8_t(v & 0xFF), uint8_t(v >> 8)};
    out.write(reinterpret_cast<const char *>(b), 2);
}

inline void writeLE32(std::ofstream &out, uint32_t v) {
    uint8_t b[4] = {uint8_t(v), uint8_t(v >> 8), uint8_t(v >> 16), uint8_t(v >> 24)};
    out.write(reinterpret_cast<const char *>(b), 4);
}

inline uint16_t readU16(const uint8_t *p, bool le) {
    return le ? uint16_t(p[0] | (p[1] << 8)) : uint16_t((p[0] << 8) | p[1]);
}

inline uint32_t readU32(const uint8_t *p, bool le) {
    return le
        ? (uint32_t(p[0]) | (uint32_t(p[1]) << 8) | (uint32_t(p[2]) << 16) | (uint32_t(p[3]) << 24))
        : ((uint32_t(p[0]) << 24) | (uint32_t(p[1]) << 16) | (uint32_t(p[2]) << 8) | uint32_t(p[3]));
}

inline const float *srgb8Lut() {
    static const auto lut = [] {
        std::vector<float> v(256);
        for (int i = 0; i < 256; ++i) {
            float x = i / 255.f;
            v[i] = x <= 0.04045f ? x / 12.92f : std::pow((x + 0.055f) / 1.055f, 2.4f);
        }
        return v;
    }();
    return lut.data();
}

} // namespace

void encodeLinearToRgba8(const float *linearRgb, int w, int h, uint8_t *rgba8, int strideBytes) {
    for (int y = 0; y < h; ++y) {
        const float *src = linearRgb + size_t(y) * w * 3;
        uint8_t *dst = rgba8 + size_t(y) * strideBytes;
        for (int x = 0; x < w; ++x) {
            dst[0] = uint8_t(std::lrintf(linearToSrgb(src[0]) * 255.f));
            dst[1] = uint8_t(std::lrintf(linearToSrgb(src[1]) * 255.f));
            dst[2] = uint8_t(std::lrintf(linearToSrgb(src[2]) * 255.f));
            dst[3] = 255;
            src += 3;
            dst += 4;
        }
    }
}

void encodeLinearTileToP010(
    const float *linearRgb, int imgW, int imgH,
    int tileX, int tileY, int tileW, int tileH,
    bool fullRange,
    uint8_t *yDst, int yRowStride,
    uint8_t *uDst, int uRowStride, int uPixelStride,
    uint8_t *vDst, int vRowStride, int vPixelStride
) {
    if (!linearRgb || imgW <= 0 || imgH <= 0 || tileW <= 0 || tileH <= 0) return;

    // ITU-R BT.709 luma/chroma matrix (same primaries as sRGB)
    constexpr float KR = 0.2126f;
    constexpr float KG = 0.7152f;
    constexpr float KB = 0.0722f;
    constexpr float CB_SCALE = 0.5f / (1.0f - KB);
    constexpr float CR_SCALE = 0.5f / (1.0f - KR);

    const float yScale = fullRange ? 1023.f : 876.f;
    const float yOffset = fullRange ? 0.f : 64.f;
    const int yMin = fullRange ? 0 : 64;
    const int yMax = fullRange ? 1023 : 940;

    const float cScale = fullRange ? 1023.f : 896.f;
    const int cMin = fullRange ? 0 : 64;
    const int cMax = fullRange ? 1023 : 960;

    auto writeU16LE = [](uint8_t *p, uint16_t v) {
        p[0] = uint8_t(v & 0xFF);
        p[1] = uint8_t(v >> 8);
    };

    for (int by = 0; by < tileH; by += 2) {
        const int sy0 = std::clamp(tileY + by, 0, imgH - 1);
        const int sy1 = std::clamp(tileY + by + 1, 0, imgH - 1);
        const float *srcRow0 = linearRgb + size_t(sy0) * imgW * 3;
        const float *srcRow1 = linearRgb + size_t(sy1) * imgW * 3;

        uint8_t *yRow0 = yDst + size_t(by) * yRowStride;
        uint8_t *yRow1 = (by + 1 < tileH) ? (yDst + size_t(by + 1) * yRowStride) : nullptr;
        uint8_t *uRow = uDst + size_t(by / 2) * uRowStride;
        uint8_t *vRow = vDst + size_t(by / 2) * vRowStride;

        for (int bx = 0; bx < tileW; bx += 2) {
            const int sx0 = std::clamp(tileX + bx, 0, imgW - 1);
            const int sx1 = std::clamp(tileX + bx + 1, 0, imgW - 1);

            const float *p00 = srcRow0 + size_t(sx0) * 3;
            const float *p01 = srcRow0 + size_t(sx1) * 3;
            const float *p10 = srcRow1 + size_t(sx0) * 3;
            const float *p11 = srcRow1 + size_t(sx1) * 3;

            const float r00 = linearToSrgb(p00[0]), g00 = linearToSrgb(p00[1]), b00 = linearToSrgb(p00[2]);
            const float r01 = linearToSrgb(p01[0]), g01 = linearToSrgb(p01[1]), b01 = linearToSrgb(p01[2]);
            const float r10 = linearToSrgb(p10[0]), g10 = linearToSrgb(p10[1]), b10 = linearToSrgb(p10[2]);
            const float r11 = linearToSrgb(p11[0]), g11 = linearToSrgb(p11[1]), b11 = linearToSrgb(p11[2]);

            const float y00 = KR * r00 + KG * g00 + KB * b00;
            const float y01 = KR * r01 + KG * g01 + KB * b01;
            const float y10 = KR * r10 + KG * g10 + KB * b10;
            const float y11 = KR * r11 + KG * g11 + KB * b11;

            auto quantY = [&](float y) -> uint16_t {
                int q = std::clamp(int(std::lrintf(yOffset + y * yScale)), yMin, yMax);
                return uint16_t(q << 6);
            };

            writeU16LE(yRow0 + size_t(bx) * 2, quantY(y00));
            if (bx + 1 < tileW) {
                writeU16LE(yRow0 + size_t(bx + 1) * 2, quantY(y01));
            }
            if (yRow1) {
                writeU16LE(yRow1 + size_t(bx) * 2, quantY(y10));
                if (bx + 1 < tileW) {
                    writeU16LE(yRow1 + size_t(bx + 1) * 2, quantY(y11));
                }
            }

            const float rAvg = 0.25f * (r00 + r01 + r10 + r11);
            const float bAvg = 0.25f * (b00 + b01 + b10 + b11);
            const float yAvg = 0.25f * (y00 + y01 + y10 + y11);
            const float cb = (bAvg - yAvg) * CB_SCALE;
            const float cr = (rAvg - yAvg) * CR_SCALE;

            const int qCb = std::clamp(int(std::lrintf(512.f + cb * cScale)), cMin, cMax);
            const int qCr = std::clamp(int(std::lrintf(512.f + cr * cScale)), cMin, cMax);
            writeU16LE(uRow + size_t(bx / 2) * uPixelStride, uint16_t(qCb << 6));
            writeU16LE(vRow + size_t(bx / 2) * vPixelStride, uint16_t(qCr << 6));
        }
    }
}

void decodeRgba8ToRec2020(const uint8_t *rgba8, int w, int h, int strideBytes, float *rec2020) {
    const float *lut = srgb8Lut();
    for (int y = 0; y < h; ++y) {
        const uint8_t *src = rgba8 + size_t(y) * strideBytes;
        float *dst = rec2020 + size_t(y) * w * 3;
        for (int x = 0; x < w; ++x) {
            float r = lut[src[0]], g = lut[src[1]], b = lut[src[2]];
            float luma = 0.2126f * r + 0.7152f * g + 0.0722f * b;
            float s = luma > 0.18f ? (0.18f + (luma - 0.18f) * 0.82f / std::max(1.f - luma, 0.14f)) / luma : 1.f;
            dst[0] = (0.6274039f * r + 0.3292830f * g + 0.0433131f * b) * s;
            dst[1] = (0.0690973f * r + 0.9195404f * g + 0.0113623f * b) * s;
            dst[2] = (0.0163914f * r + 0.0880133f * g + 0.8955953f * b) * s;
            src += 4;
            dst += 3;
        }
    }
}

bool writePng16(const char *path, const float *linearRgb, int w, int h, std::string &err) {
    if (w <= 0 || h <= 0) { err = "Invalid dimensions"; return false; }
    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out) { err = "Could not open output PNG"; return false; }

    static const uint8_t sig[8] = {137, 80, 78, 71, 13, 10, 26, 10};
    out.write(reinterpret_cast<const char *>(sig), 8);

    uint8_t ihdr[13] = {};
    ihdr[0] = uint8_t(w >> 24); ihdr[1] = uint8_t(w >> 16); ihdr[2] = uint8_t(w >> 8); ihdr[3] = uint8_t(w);
    ihdr[4] = uint8_t(h >> 24); ihdr[5] = uint8_t(h >> 16); ihdr[6] = uint8_t(h >> 8); ihdr[7] = uint8_t(h);
    ihdr[8] = 16; // bit depth
    ihdr[9] = 2;  // color type: truecolor RGB
    ihdr[10] = 0; // compression: deflate
    ihdr[11] = 0; // filter: adaptive
    ihdr[12] = 0; // interlace: none
    writeChunk(out, "IHDR", ihdr, 13);

    uint8_t srgb[1] = {0}; // Perceptual intent
    writeChunk(out, "sRGB", srgb, 1);

    z_stream zs{};
    if (deflateInit(&zs, 1) != Z_OK) { err = "deflateInit failed"; return false; }

    const size_t rowBytes = 1 + size_t(w) * 6;
    std::vector<uint8_t> row(rowBytes);
    std::vector<uint8_t> zbuf(262144);
    std::vector<uint8_t> idat;
    idat.reserve(std::min<size_t>(size_t(w) * h * 6, 4 * 1024 * 1024));

    auto flushZ = [&](int flush) -> bool {
        do {
            zs.next_out = zbuf.data();
            zs.avail_out = uInt(zbuf.size());
            int ret = deflate(&zs, flush);
            if (ret == Z_STREAM_ERROR) return false;
            size_t have = zbuf.size() - zs.avail_out;
            if (have > 0) {
                idat.insert(idat.end(), zbuf.data(), zbuf.data() + have);
                if (idat.size() >= 1024 * 1024) {
                    writeChunk(out, "IDAT", idat.data(), uint32_t(idat.size()));
                    idat.clear();
                }
            }
        } while (zs.avail_out == 0);
        return true;
    };

    for (int y = 0; y < h; ++y) {
        const float *src = linearRgb + size_t(y) * w * 3;
        row[0] = 0; // None filter
        uint8_t *dst = row.data() + 1;
        for (int x = 0; x < w * 3; ++x) {
            uint16_t v = uint16_t(std::lrintf(linearToSrgb(src[x]) * 65535.f));
            dst[2 * x] = uint8_t(v >> 8);
            dst[2 * x + 1] = uint8_t(v & 0xFF);
        }
        zs.next_in = row.data();
        zs.avail_in = uInt(row.size());
        if (!flushZ(Z_NO_FLUSH)) {
            deflateEnd(&zs);
            err = "PNG compression error";
            return false;
        }
    }
    if (!flushZ(Z_FINISH)) {
        deflateEnd(&zs);
        err = "PNG finish error";
        return false;
    }
    deflateEnd(&zs);

    if (!idat.empty()) writeChunk(out, "IDAT", idat.data(), uint32_t(idat.size()));
    writeChunk(out, "IEND", nullptr, 0);
    if (!out.good()) { err = "Error writing PNG"; return false; }
    return true;
}

bool writeTiff16(const char *path, const float *linearRgb, int w, int h, std::string &err) {
    if (w <= 0 || h <= 0) { err = "Invalid dimensions"; return false; }
    uint64_t imageBytes = uint64_t(w) * uint64_t(h) * 6ULL;
    if (imageBytes > 0xE0000000ULL) { err = "Image exceeds classic TIFF 4 GB limit"; return false; }

    std::ofstream out(path, std::ios::binary | std::ios::trunc);
    if (!out) { err = "Could not open output TIFF"; return false; }

    const uint16_t numEntries = 11;
    const uint32_t ifdOffset = 8;
    const uint32_t bpsOffset = ifdOffset + 2 + numEntries * 12 + 4;
    const uint32_t xresOffset = bpsOffset + 6;
    const uint32_t yresOffset = xresOffset + 8;
    const uint32_t dataOffset = yresOffset + 8;

    // Header (little-endian)
    out.write("II", 2);
    writeLE16(out, 42);
    writeLE32(out, ifdOffset);

    auto entry = [&](uint16_t tag, uint16_t type, uint32_t count, uint32_t value) {
        writeLE16(out, tag);
        writeLE16(out, type);
        writeLE32(out, count);
        writeLE32(out, value);
    };

    writeLE16(out, numEntries);
    entry(256, 4, 1, uint32_t(w));              // ImageWidth
    entry(257, 4, 1, uint32_t(h));              // ImageLength
    entry(258, 3, 3, bpsOffset);                // BitsPerSample (16,16,16)
    entry(259, 3, 1, 1);                        // Compression = None
    entry(262, 3, 1, 2);                        // PhotometricInterpretation = RGB
    entry(273, 4, 1, dataOffset);               // StripOffsets
    entry(277, 3, 1, 3);                        // SamplesPerPixel
    entry(278, 4, 1, uint32_t(h));              // RowsPerStrip
    entry(279, 4, 1, uint32_t(imageBytes));     // StripByteCounts
    entry(282, 5, 1, xresOffset);               // XResolution
    entry(283, 5, 1, yresOffset);               // YResolution
    writeLE32(out, 0);                          // Next IFD = 0

    writeLE16(out, 16); writeLE16(out, 16); writeLE16(out, 16);
    writeLE32(out, 300); writeLE32(out, 1);
    writeLE32(out, 300); writeLE32(out, 1);

    std::vector<uint16_t> row(size_t(w) * 3);
    for (int y = 0; y < h; ++y) {
        const float *src = linearRgb + size_t(y) * w * 3;
        for (int x = 0; x < w * 3; ++x) {
            row[x] = uint16_t(std::lrintf(linearToSrgb(src[x]) * 65535.f));
        }
        out.write(reinterpret_cast<const char *>(row.data()), std::streamsize(row.size() * 2));
    }
    if (!out.good()) { err = "Error writing TIFF"; return false; }
    return true;
}

bool readTiff(const char *path, float **out, int *outW, int *outH, std::string &err) {
    std::ifstream in(path, std::ios::binary | std::ios::ate);
    if (!in) { err = "Could not open TIFF"; return false; }
    std::streamsize size = in.tellg();
    if (size < 16 || size > 1024LL * 1024LL * 1024LL) { err = "Unsupported TIFF size"; return false; }
    in.seekg(0);
    std::vector<uint8_t> buf(static_cast<size_t>(size));
    if (!in.read(reinterpret_cast<char *>(buf.data()), size)) { err = "Failed reading TIFF"; return false; }

    bool le = (buf[0] == 'I' && buf[1] == 'I');
    bool be = (buf[0] == 'M' && buf[1] == 'M');
    if ((!le && !be) || readU16(buf.data() + 2, le) != 42) { err = "Not a classic TIFF file"; return false; }

    uint32_t ifd = readU32(buf.data() + 4, le);
    if (ifd + 2 > buf.size()) { err = "Invalid TIFF IFD"; return false; }
    uint16_t count = readU16(buf.data() + ifd, le);

    uint32_t w = 0, h = 0, compression = 1, photo = 2, spp = 3, bps = 8, rowsPerStrip = 0;
    std::vector<uint32_t> stripOffsets, stripCounts;

    for (uint16_t i = 0; i < count; ++i) {
        size_t off = ifd + 2 + size_t(i) * 12;
        if (off + 12 > buf.size()) break;
        uint16_t tag = readU16(buf.data() + off, le);
        uint16_t type = readU16(buf.data() + off + 2, le);
        uint32_t cnt = readU32(buf.data() + off + 4, le);
        uint32_t valOff = readU32(buf.data() + off + 8, le);

        auto readScalar = [&]() -> uint32_t {
            if (type == 3 && cnt == 1) return readU16(buf.data() + off + 8, le);
            if (type == 4 && cnt == 1) return valOff;
            if (type == 3 && cnt > 1 && valOff + 2 <= buf.size()) return readU16(buf.data() + valOff, le);
            return valOff;
        };
        auto readArray = [&](std::vector<uint32_t> &dst) {
            dst.clear();
            if (cnt == 1) { dst.push_back(readScalar()); return; }
            size_t elem = (type == 3) ? 2 : 4;
            if (uint64_t(valOff) + uint64_t(cnt) * elem > buf.size()) return;
            for (uint32_t k = 0; k < cnt; ++k) {
                dst.push_back(type == 3 ? readU16(buf.data() + valOff + k * 2, le)
                                        : readU32(buf.data() + valOff + k * 4, le));
            }
        };

        switch (tag) {
            case 256: w = readScalar(); break;
            case 257: h = readScalar(); break;
            case 258: bps = readScalar(); break;
            case 259: compression = readScalar(); break;
            case 262: photo = readScalar(); break;
            case 273: readArray(stripOffsets); break;
            case 277: spp = readScalar(); break;
            case 278: rowsPerStrip = readScalar(); break;
            case 279: readArray(stripCounts); break;
        }
    }

    if (w == 0 || h == 0 || compression != 1 || photo != 2 || (spp != 3 && spp != 4) || (bps != 8 && bps != 16)) {
        err = "Only uncompressed 8/16-bit RGB TIFF is supported";
        return false;
    }
    if (rowsPerStrip == 0) rowsPerStrip = h;
    if (stripOffsets.empty()) { err = "Missing TIFF strip offsets"; return false; }

    auto *rgb = new float[size_t(w) * h * 3];
    auto srgbToLin = [](float v) {
        v = std::clamp(v, 0.f, 1.f);
        return v <= 0.04045f ? v / 12.92f : std::pow((v + 0.055f) / 1.055f, 2.4f);
    };

    uint32_t y = 0;
    const size_t bytesPerPixel = spp * (bps / 8);
    for (size_t s = 0; s < stripOffsets.size() && y < h; ++s) {
        size_t pos = stripOffsets[s];
        uint32_t stripRows = std::min(rowsPerStrip, h - y);
        if (pos + uint64_t(stripRows) * w * bytesPerPixel > buf.size()) {
            delete[] rgb;
            err = "Truncated TIFF strip";
            return false;
        }
        for (uint32_t ry = 0; ry < stripRows; ++ry, ++y) {
            float *dst = rgb + size_t(y) * w * 3;
            const uint8_t *src = buf.data() + pos + size_t(ry) * w * bytesPerPixel;
            for (uint32_t x = 0; x < w; ++x) {
                float r, g, b;
                if (bps == 8) {
                    r = srgbToLin(src[0] / 255.f);
                    g = srgbToLin(src[1] / 255.f);
                    b = srgbToLin(src[2] / 255.f);
                } else {
                    r = srgbToLin(readU16(src, le) / 65535.f);
                    g = srgbToLin(readU16(src + 2, le) / 65535.f);
                    b = srgbToLin(readU16(src + 4, le) / 65535.f);
                }
                float luma = 0.2126f * r + 0.7152f * g + 0.0722f * b;
                float sc = luma > 0.18f ? (0.18f + (luma - 0.18f) * 0.82f / std::max(1.f - luma, 0.14f)) / luma : 1.f;
                dst[0] = (0.6274039f * r + 0.3292830f * g + 0.0433131f * b) * sc;
                dst[1] = (0.0690973f * r + 0.9195404f * g + 0.0113623f * b) * sc;
                dst[2] = (0.0163914f * r + 0.0880133f * g + 0.8955953f * b) * sc;
                src += bytesPerPixel;
                dst += 3;
            }
        }
    }

    *out = rgb;
    *outW = int(w);
    *outH = int(h);
    return true;
}

} // namespace fc_io
