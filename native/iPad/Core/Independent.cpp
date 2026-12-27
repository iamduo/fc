#include "Bridge.h"
#include "../../../filmcomputer/Independent.hpp"
#include "../../../filmcomputer/ScanKernel.hpp"
#include "../../../filmcomputer/ScanIndependent.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <memory>
#include <mutex>
#include <new>
#include <string>
#include <vector>

struct PadVariant {
    std::string path;
    fcfilm::Slide model;
    mutable std::mutex scanMtx;
    mutable std::unique_ptr<fcscan::PreGamutSlide> scanModel;

    explicit PadVariant(const char *file) : path(file), model(file) {}

    const fcscan::PreGamutSlide &pregamut() const {
        std::lock_guard<std::mutex> lock(scanMtx);
        if (!scanModel) scanModel = std::make_unique<fcscan::PreGamutSlide>(path.c_str());
        return *scanModel;
    }
};

extern "C" PadVariant *pad_variant_open(const char *path) {
    try { return path ? new PadVariant(path) : nullptr; }
    catch (...) { return nullptr; }
}

extern "C" void pad_variant_close(PadVariant *slide) { delete slide; }

// Keep only the final 16-bit print and one padded tile in memory. Render
// before reducing large inspection regions, just as the Metal loupe does.
extern "C" int pad_variant_render(const PadVariant *slide, const float *rgb, const PadZoomRaw *raw,
                                  int fullW, int fullH, int x, int y, int w, int h, int dstW, int dstH,
                                  const double *controls, uint32_t seed, int filter, int lightbox,
                                  uint64_t cancelToken, uint16_t *out) {
    using namespace std;
    if (!slide || (rgb == nullptr) == (raw == nullptr) || !controls || !out ||
        x < 0 || y < 0 || dstW <= 0 || dstH <= 0 || w < dstW || h < dstH ||
        fullW < w || fullH < h || x > fullW - w || y > fullH - h) return 0;
    try {
        if (pad_zoom_is_cancelled(cancelToken)) return 2;
        const int edge = max(fullW, fullH);
        // Contact sheets, interactive previews and proofs already fit in
        // one tile. Read the cached negative directly without modifying it.
        if (rgb && edge <= 1440 && dstW == fullW && dstH == fullH) {
            vector<float> print(size_t(w) * h * 3);
            slide->model.render(rgb, w, h, controls, seed, filter, lightbox != 0, print.data());
            pad_encode(print.data(), w * h, out);
            return pad_zoom_is_cancelled(cancelToken) ? 2 : 1;
        }
        const int pad = clamp(slide->model.padding(edge, controls), 0, edge);
        const double scaleX = double(w) / dstW, scaleY = double(h) / dstH;
        const int inner = max(256, 1440 - 2 * pad);
        const int stepX = max(1, int(inner / scaleX)), stepY = max(1, int(inner / scaleY));
        vector<float> tile;
        vector<uint16_t> encoded;
        for (int dy = 0; dy < dstH; dy += stepY) {
            const int endY = min(dy + stepY, dstH);
            const int top = max(0, y + int(floor(dy * scaleY)) - pad);
            const int th = min(fullH, y + int(ceil(endY * scaleY)) + pad) - top;
            for (int dx = 0; dx < dstW; dx += stepX) {
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                const int endX = min(dx + stepX, dstW);
                const int left = max(0, x + int(floor(dx * scaleX)) - pad);
                const int tw = min(fullW, x + int(ceil(endX * scaleX)) + pad) - left;
                const int pixels = tw * th;
                if (pixels > 1440 * 1440) {
                    const auto available = pad_available_memory();
                    if (available && uint64_t(pixels) * 32 + (128ULL << 20) > available) return PAD_RAW_MEMORY;
                }
                tile.resize(size_t(pixels) * 3);
                if (raw) {
                    const int status = pad_zoom_copy(raw, left, top, tw, th, tile.data());
                    if (status != 1) return pad_zoom_is_cancelled(cancelToken) ? 2 : status;
                } else {
                    for (int i = 0; i < th; ++i) {
                        const float *src = rgb + (size_t(top + i) * fullW + left) * 3;
                        copy_n(src, tw * 3, tile.data() + size_t(i) * tw * 3);
                    }
                }
                slide->model.render(tile.data(), tw, th, controls, seed, filter, lightbox != 0,
                                    tile.data(), edge, left, top);
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                encoded.resize(size_t(pixels) * 4);
                pad_encode(tile.data(), pixels, encoded.data());
                for (int j = dy; j < endY; ++j) {
                    const int row = y - top + int(floor(j * scaleY));
                    uint16_t *dst = out + (size_t(j) * dstW + dx) * 4;
                    if (dstW == w && dstH == h) {
                        const auto *src = encoded.data() + (size_t(row) * tw + x + dx - left) * 4;
                        copy_n(src, (endX - dx) * 4, dst);
                        continue;
                    }
                    const int bottom = y - top + min(h, int(ceil((j + 1) * scaleY)));
                    for (int i = dx; i < endX; ++i, dst += 4) {
                        const int col = x - left + int(floor(i * scaleX));
                        const int right = x - left + min(w, int(ceil((i + 1) * scaleX)));
                        const uint64_t count = uint64_t(bottom - row) * (right - col);
                        uint64_t sum[3] = {};
                        for (int r = row; r < bottom; ++r) {
                            const auto *p = encoded.data() + (size_t(r) * tw + col) * 4;
                            for (int c = col; c < right; ++c, p += 4)
                                for (int k = 0; k < 3; ++k) sum[k] += p[k];
                        }
                        for (int k = 0; k < 3; ++k) dst[k] = uint16_t((sum[k] + count / 2) / count);
                        dst[3] = 65535;
                    }
                }
            }
        }
        return pad_zoom_is_cancelled(cancelToken) ? 2 : 1;
    } catch (const bad_alloc &) { return PAD_RAW_MEMORY; }
    catch (...) { return 0; }
}

extern "C" int pad_variant_render_scan(const PadVariant *slide, const float *rgb, const PadZoomRaw *raw,
                                       int fullW, int fullH, int x, int y, int w, int h, int dstW, int dstH,
                                       const double *controls, uint32_t seed, int filter, int lightbox,
                                       const float *scan_params28, uint64_t cancelToken, uint16_t *out) {
    using namespace std;
    if (!scan_params28 || lightbox != 0) {
        return pad_variant_render(slide, rgb, raw, fullW, fullH, x, y, w, h, dstW, dstH,
                                  controls, seed, filter, lightbox, cancelToken, out);
    }
    fcscan::ScanParams sp{};
    memcpy(&sp, scan_params28, sizeof(sp));
    if (fcscan::is_identity(sp)) {
        return pad_variant_render(slide, rgb, raw, fullW, fullH, x, y, w, h, dstW, dstH,
                                  controls, seed, filter, lightbox, cancelToken, out);
    }
    if (!slide || (rgb == nullptr) == (raw == nullptr) || !controls || !out ||
        x < 0 || y < 0 || dstW <= 0 || dstH <= 0 || w < dstW || h < dstH ||
        fullW < w || fullH < h || x > fullW - w || y > fullH - h) return 0;
    try {
        if (pad_zoom_is_cancelled(cancelToken)) return 2;
        const auto &preModel = slide->pregamut();
        const int edge = max(fullW, fullH);
        if (rgb && edge <= 1440 && dstW == fullW && dstH == fullH) {
            vector<float> print(size_t(w) * h * 3);
            preModel.render_pregamut(rgb, w, h, controls, seed, filter, false, print.data());
            if (pad_scan_apply_linear(print.data(), w, h, scan_params28, 1) != 1) return 0;
            pad_encode(print.data(), w * h, out);
            return pad_zoom_is_cancelled(cancelToken) ? 2 : 1;
        }
        const int pad = clamp(preModel.padding(edge, controls) + fcscan::detail_margin(sp), 0, edge);
        const double scaleX = double(w) / dstW, scaleY = double(h) / dstH;
        const int inner = max(256, 1440 - 2 * pad);
        const int stepX = max(1, int(inner / scaleX)), stepY = max(1, int(inner / scaleY));
        vector<float> tile;
        vector<uint16_t> encoded;
        for (int dy = 0; dy < dstH; dy += stepY) {
            const int endY = min(dy + stepY, dstH);
            const int top = max(0, y + int(floor(dy * scaleY)) - pad);
            const int th = min(fullH, y + int(ceil(endY * scaleY)) + pad) - top;
            for (int dx = 0; dx < dstW; dx += stepX) {
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                const int endX = min(dx + stepX, dstW);
                const int left = max(0, x + int(floor(dx * scaleX)) - pad);
                const int tw = min(fullW, x + int(ceil(endX * scaleX)) + pad) - left;
                const int pixels = tw * th;
                if (pixels > 1440 * 1440) {
                    const auto available = pad_available_memory();
                    if (available && uint64_t(pixels) * 32 + (128ULL << 20) > available) return PAD_RAW_MEMORY;
                }
                tile.resize(size_t(pixels) * 3);
                if (raw) {
                    const int status = pad_zoom_copy(raw, left, top, tw, th, tile.data());
                    if (status != 1) return pad_zoom_is_cancelled(cancelToken) ? 2 : status;
                } else {
                    for (int i = 0; i < th; ++i) {
                        const float *src = rgb + (size_t(top + i) * fullW + left) * 3;
                        copy_n(src, tw * 3, tile.data() + size_t(i) * tw * 3);
                    }
                }
                preModel.render_pregamut(tile.data(), tw, th, controls, seed, filter, false,
                                         tile.data(), edge, left, top);
                if (pad_zoom_is_cancelled(cancelToken)) return 2;
                if (pad_scan_apply_linear(tile.data(), tw, th, scan_params28, 1) != 1) return 0;
                encoded.resize(size_t(pixels) * 4);
                pad_encode(tile.data(), pixels, encoded.data());
                for (int j = dy; j < endY; ++j) {
                    const int row = y - top + int(floor(j * scaleY));
                    uint16_t *dst = out + (size_t(j) * dstW + dx) * 4;
                    if (dstW == w && dstH == h) {
                        const auto *src = encoded.data() + (size_t(row) * tw + x + dx - left) * 4;
                        copy_n(src, (endX - dx) * 4, dst);
                        continue;
                    }
                    const int bottom = y - top + min(h, int(ceil((j + 1) * scaleY)));
                    for (int i = dx; i < endX; ++i, dst += 4) {
                        const int col = x - left + int(floor(i * scaleX));
                        const int right = x - left + min(w, int(ceil((i + 1) * scaleX)));
                        const uint64_t count = uint64_t(bottom - row) * (right - col);
                        uint64_t sum[3] = {};
                        for (int r = row; r < bottom; ++r) {
                            const auto *p = encoded.data() + (size_t(r) * tw + col) * 4;
                            for (int c = col; c < right; ++c, p += 4)
                                for (int k = 0; k < 3; ++k) sum[k] += p[k];
                        }
                        for (int k = 0; k < 3; ++k) dst[k] = uint16_t((sum[k] + count / 2) / count);
                        dst[3] = 65535;
                    }
                }
            }
        }
        return pad_zoom_is_cancelled(cancelToken) ? 2 : 1;
    } catch (const bad_alloc &) { return PAD_RAW_MEMORY; }
    catch (...) { return 0; }
}

extern "C" int pad_variant_render_pregamut(const PadVariant *slide, const float *rgb, int w, int h,
                                           const double *controls, uint32_t seed, int filter,
                                           int lightbox, float *pregamut_srgb) {
    if (!slide || !rgb || !controls || !pregamut_srgb || w <= 0 || h <= 0) return 0;
    try {
        slide->pregamut().render_pregamut(rgb, w, h, controls, seed, filter, lightbox != 0, pregamut_srgb);
        return 1;
    } catch (...) {
        return 0;
    }
}
