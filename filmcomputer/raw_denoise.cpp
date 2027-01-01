// C ABI for the same RAW v2 implementation used in the native decoder.
// Keep bayer_chroma_clean.cpp unchanged. It is part of the v1 stock fingerprint.
#include "RawDenoise.hpp"

extern "C" int fc_raw_denoise(uint16_t *raw, int width, int height, int stride, const uint8_t *pattern,
                              const float *black, const float *white, const float *wb) {
    if (!raw || !pattern || !black || !white || !wb) return 0;
    fc::bayer::CleanSpec spec{};
    spec.rawW = width;
    spec.rawH = height;
    spec.rawStride = stride;
    std::memcpy(spec.pattern, pattern, sizeof(spec.pattern));
    std::memcpy(spec.black, black, sizeof(spec.black));
    std::memcpy(spec.white, white, sizeof(spec.white));
    std::memcpy(spec.wb, wb, sizeof(spec.wb));
    try {
        return fc::denoise::process(raw, spec);
    } catch (...) {
        return 0;
    }
}
