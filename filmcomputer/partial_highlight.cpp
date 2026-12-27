// C entry points wrapping PartialHighlight.hpp for Python/ctypes on Mac.
#include "PartialHighlight.hpp"
#include <cstring>

extern "C" {

int fc_partial_highlight_apply(
    const uint16_t *rawImage,
    int rawW,
    int rawH,
    int rawStride,
    int patW,
    int patH,
    const uint8_t *pattern,
    const float *black4,
    const float *white4,
    const float *sat4,
    const float *cmatrix9,
    const float *camXyz9,
    const float *wb3,
    int flip,
    float *rgbDisplay,
    int dispW,
    int dispH
) {
    if (!rawImage || !pattern || !black4 || !white4 || !sat4 ||
        !cmatrix9 || !camXyz9 || !wb3 || !rgbDisplay) {
        return 0;
    }
    if (patW < 2 || patW > 6 || patH < 2 || patH > 6) return 0;

    fc::partial::RawSpec spec{};
    spec.rawW = rawW;
    spec.rawH = rawH;
    spec.rawStride = rawStride;
    spec.patW = patW;
    spec.patH = patH;
    std::memcpy(spec.pattern, pattern, size_t(patW) * patH);
    for (int i = 0; i < 4; ++i) {
        spec.black[i] = black4[i];
        spec.white[i] = white4[i];
        spec.sat[i] = sat4[i];
    }

    float cm[3][3], cxyz[3][3];
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            cm[i][j] = cmatrix9[i * 3 + j];
            cxyz[i][j] = camXyz9[i * 3 + j];
        }
    }
    if (!fc::partial::computeRec2020Matrix(cm, cxyz, wb3, spec.matrix)) {
        return 0;
    }

    fc::partial::Map map = fc::partial::buildMap(rawImage, spec);
    if (!map.hasClipped) return 1;

    fc::partial::applyDisplayBuffer(map, rawImage, flip, rgbDisplay, dispW, dispH);
    return 2;
}

}  // extern "C"
