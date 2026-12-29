// C ABI wrapper around BayerChromaClean.hpp for Python ctypes.
#include "BayerChromaClean.hpp"
#include <cstring>

extern "C" int fc_bayer_chroma_clean(
    uint16_t *rawImage, int rawW, int rawH, int rawStride,
    const uint8_t *pattern4,
    const float *black4, const float *white4,
    const float *wb3) {
    if (!rawImage || !pattern4 || !black4 || !white4 || !wb3) return 0;
    fc::bayer::CleanSpec spec{};
    spec.rawW = rawW;
    spec.rawH = rawH;
    spec.rawStride = rawStride;
    std::memcpy(spec.pattern, pattern4, 4);
    std::memcpy(spec.black, black4, 4 * sizeof(float));
    std::memcpy(spec.white, white4, 4 * sizeof(float));
    std::memcpy(spec.wb, wb3, 3 * sizeof(float));
    return fc::bayer::cleanChromaInplace(rawImage, spec);
}
