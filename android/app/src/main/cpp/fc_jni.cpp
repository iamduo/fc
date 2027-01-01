#include "Material.hpp"
#include "fc_image_io.hpp"

#include <android/bitmap.h>
#include <android/log.h>
#include <jni.h>

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "FilmComputerJNI", __VA_ARGS__)

namespace pad {
const Texel *printerLUT(Material &m, Knobs x);
}

namespace {

struct NativeRaster {
    float *data;
    int w;
    int h;
    bool owned;
    NativeRaster(float *d, int width, int height, bool own = true)
        : data(d), w(width), h(height), owned(own) {}
    ~NativeRaster() {
        if (owned && data) pad_release(data);
    }
};

struct NativeCpuPreview {
    void *handle;
    int w;
    int h;
    std::vector<float> linear;
    NativeCpuPreview(void *p, int width, int height)
        : handle(p), w(width), h(height), linear(size_t(width) * height * 3) {}
    ~NativeCpuPreview() {
        if (handle) pad_cpu_preview_close(handle);
    }
};

std::string jstr(JNIEnv *env, jstring s) {
    if (!s) return {};
    const char *c = env->GetStringUTFChars(s, nullptr);
    if (!c) return {};
    std::string out(c);
    env->ReleaseStringUTFChars(s, c);
    return out;
}

std::vector<float> cropLinear(const float *src, int w, int h, int cx, int cy, int cw, int ch) {
    cx = std::clamp(cx, 0, std::max(0, w - 1));
    cy = std::clamp(cy, 0, std::max(0, h - 1));
    cw = std::clamp(cw, 1, w - cx);
    ch = std::clamp(ch, 1, h - cy);
    std::vector<float> dst(size_t(cw) * ch * 3);
    for (int y = 0; y < ch; ++y) {
        std::memcpy(dst.data() + size_t(y) * cw * 3,
                    src + (size_t(cy + y) * w + cx) * 3,
                    size_t(cw) * 3 * sizeof(float));
    }
    return dst;
}

struct WorkingHeader {
    uint64_t magic;
    uint64_t version;
    int32_t w;
    int32_t h;
    int32_t nativeWidth;
    int32_t nativeHeight;
    double anchor;
    int64_t sourceSize;
    double sceneWB0;
    double sceneWB1;
    double sceneWB2;
};

constexpr uint64_t WORKING_MAGIC = 0x4643574E30303032ULL;

// Native Scan order and size match ScanParams in the shared ScanKernel.
using ScanParams = std::array<float, 28>;
bool readScan(JNIEnv *env, jfloatArray values, ScanParams &params) {
    if (!values || env->GetArrayLength(values) != params.size()) return false;
    env->GetFloatArrayRegion(values, 0, params.size(), params.data());
    return std::all_of(params.begin(), params.end(), [](float v) { return std::isfinite(v); });
}

bool develop(JNIEnv *env, jlong stock, NativeRaster *src, const double *controls, int seed,
             int filter, jfloatArray values, float *linear) {
    void *ptr = reinterpret_cast<void *>(stock);
    if (!values) return pad_render(ptr, src->data, src->w, src->h, controls, uint32_t(seed), filter, linear);
    ScanParams params;
    return readScan(env, values, params) && pad_render_scan(
        ptr, src->data, src->w, src->h, controls, uint32_t(seed), filter, params.data(), linear);
}

bool validCrop(const NativeRaster *src, int x, int y, int w, int h) {
    return src && x >= 0 && y >= 0 && w > 0 && h > 0 && x <= src->w - w && y <= src->h - h;
}

const float *cropView(const float *rgb, const NativeRaster *src, int x, int y, int w, int h,
                      std::vector<float> &storage) {
    if (w == src->w) return rgb + size_t(y) * w * 3;
    storage = cropLinear(rgb, src->w, src->h, x, y, w, h);
    return storage.data();
}

// Final render buffers are disposable. Pack their crop in place to avoid a
// second full-size linear allocation while exporting a large original.
void compactCrop(float *rgb, int &w, int &h, int x, int y, int cw, int ch) {
    if (cw <= 0 || ch <= 0) return;
    x = std::clamp(x, 0, w - 1);
    y = std::clamp(y, 0, h - 1);
    cw = std::min(cw, w - x);
    ch = std::min(ch, h - y);
    if (x || y || cw != w) {
        for (int row = 0; row < ch; ++row) {
            std::memmove(rgb + size_t(row) * cw * 3, rgb + (size_t(row + y) * w + x) * 3,
                         size_t(cw) * 3 * sizeof(float));
        }
    }
    w = cw;
    h = ch;
}

// Overlays operate on display copies. No scope or mask affects the working
// raster, exported print, or a subsequent neutral sample.
bool scanBitmap(JNIEnv *env, jobject bitmap, const float *linear, int w, int h,
                const float *params = nullptr, bool clipping = false, int zone = -1) {
    AndroidBitmapInfo info{};
    if (!bitmap || AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        info.format != ANDROID_BITMAP_FORMAT_RGBA_8888 || int(info.width) != w || int(info.height) != h) return false;
    std::vector<uint16_t> rgba;
    if (clipping || (params && zone >= 0 && zone <= 2)) {
        rgba.resize(size_t(w) * h * 4);
        pad_encode(linear, w * h, rgba.data());
        if (clipping) pad_scan_clipping_overlay(rgba.data(), w * h);
        else pad_scan_tonal_mask(rgba.data(), w * h, params[20], params[21], params[22], zone + 1);
    }
    void *pixels = nullptr;
    if (AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) return false;
    auto *dest = static_cast<uint8_t *>(pixels);
    if (rgba.empty()) {
        fc_io::encodeLinearToRgba8(linear, w, h, dest, int(info.stride));
    } else {
        for (int row = 0; row < h; ++row) {
            const auto *from = rgba.data() + size_t(row) * w * 4;
            auto *to = dest + size_t(row) * info.stride;
            for (int i = 0; i < w * 4; ++i) to[i] = uint8_t((from[i] + 128) / 257);
        }
    }
    AndroidBitmap_unlockPixels(env, bitmap);
    return true;
}

} // namespace

#define JNI_FN(ret, name) extern "C" JNIEXPORT ret JNICALL Java_studio_filmcomputer_android_core_NativeEngine_##name

JNI_FN(void, nativeSlideView)(JNIEnv *env, jobject, jlong stockPtr, jfloatArray matrix) {
    if (!stockPtr) return;
    float view[9];
    if (matrix && env->GetArrayLength(matrix) == 9) env->GetFloatArrayRegion(matrix, 0, 9, view);
    else matrix = nullptr;
    pad_slide_view(reinterpret_cast<void *>(stockPtr), matrix ? view : nullptr);
}

JNI_FN(jboolean, nativeSetOpticalLab)(JNIEnv *env, jobject, jlong stockPtr, jstring fcpPath,
                                      jint acutanceMode, jint lensGlass, jint devProcess, jint sceneLight) {
    if (!stockPtr) return JNI_FALSE;
    auto path = jstr(env, fcpPath);
    return pad_stock_set_optical_lab(
        reinterpret_cast<void *>(stockPtr), path.c_str(),
        acutanceMode, lensGlass, devProcess, sceneLight) ? JNI_TRUE : JNI_FALSE;
}

JNI_FN(jboolean, nativeSetOutputSpace)(JNIEnv *env, jobject, jlong stockPtr, jint outputSpace, jfloatArray lightboxMat) {
    if (!stockPtr) return JNI_FALSE;
    float mat[9];
    const float *matPtr = nullptr;
    if (lightboxMat && env->GetArrayLength(lightboxMat) == 9) {
        env->GetFloatArrayRegion(lightboxMat, 0, 9, mat);
        matPtr = mat;
    }
    return pad_stock_set_output_space(reinterpret_cast<void *>(stockPtr), outputSpace, matPtr) ? JNI_TRUE : JNI_FALSE;
}

JNI_FN(jboolean, nativeSetEnlargerBurn)(JNIEnv *env, jobject, jlong stockPtr, jfloatArray params10) {
    if (!stockPtr) return JNI_FALSE;
    float p[10];
    const float *ptr = nullptr;
    if (params10 && env->GetArrayLength(params10) == 10) {
        env->GetFloatArrayRegion(params10, 0, 10, p);
        ptr = p;
    }
    return pad_stock_set_enlarger_burn(reinterpret_cast<void *>(stockPtr), ptr) ? JNI_TRUE : JNI_FALSE;
}

JNI_FN(jboolean, nativeSetBWPaperSplit)(JNIEnv *, jobject, jlong stockPtr, jdouble paperGrade, jint bwTone,
                                        jint splitActive, jdouble splitSoft, jdouble splitHard) {
    if (!stockPtr) return JNI_FALSE;
    return pad_stock_set_bw_paper_split(
        reinterpret_cast<void *>(stockPtr), paperGrade, bwTone, splitActive, splitSoft, splitHard) ? JNI_TRUE : JNI_FALSE;
}

JNI_FN(jlong, nativeLoadStock)(JNIEnv *env, jobject, jstring path, jstring paper, jint oneLight,
                               jint asymDir, jint twoPopGrain) {
    auto p = jstr(env, path);
    auto paperStr = paper ? jstr(env, paper) : std::string();
    return reinterpret_cast<jlong>(
        pad_stock_paper_fidelity(p.c_str(), paperStr.empty() ? nullptr : paperStr.c_str(),
                                 oneLight, asymDir, twoPopGrain)
    );
}

JNI_FN(jlong, nativeLoadStockTimed)(JNIEnv *env, jobject, jstring path, jstring paper, jdoubleArray sceneWB,
                                    jint asymDir, jint twoPopGrain) {
    auto p = jstr(env, path);
    auto paperStr = paper ? jstr(env, paper) : std::string();
    jdouble wb[3] = {1.0, 1.0, 1.0};
    if (sceneWB && env->GetArrayLength(sceneWB) >= 3) {
        env->GetDoubleArrayRegion(sceneWB, 0, 3, wb);
    }
    return reinterpret_cast<jlong>(
        pad_stock_timed_paper_fidelity(p.c_str(), paperStr.empty() ? nullptr : paperStr.c_str(),
                                       wb, asymDir, twoPopGrain)
    );
}

JNI_FN(jlong, nativeLoadStockTimedFrom)(JNIEnv *env, jobject, jlong basePtr, jdoubleArray sceneWB) {
    if (!basePtr || !sceneWB || env->GetArrayLength(sceneWB) < 3) return 0;
    jdouble wb[3];
    env->GetDoubleArrayRegion(sceneWB, 0, 3, wb);
    return reinterpret_cast<jlong>(pad_stock_timed_from(reinterpret_cast<void *>(basePtr), wb));
}

JNI_FN(jlong, nativeCreateDraftFrom)(JNIEnv *env, jobject, jlong basePtr, jstring path,
                                     jdoubleArray changes, jdoubleArray outProfile) {
    if (!basePtr || !changes || env->GetArrayLength(changes) < 25) return 0;
    auto p = jstr(env, path);
    jdouble ch[25];
    env->GetDoubleArrayRegion(changes, 0, 25, ch);
    std::vector<double> profile(777, 0.0);
    void *ptr = pad_draft_from(reinterpret_cast<void *>(basePtr), p.c_str(), ch, profile.data());
    if (ptr && outProfile && env->GetArrayLength(outProfile) >= 777) {
        env->SetDoubleArrayRegion(outProfile, 0, 777, profile.data());
    }
    return reinterpret_cast<jlong>(ptr);
}

JNI_FN(void, nativeCloseStock)(JNIEnv *, jobject, jlong ptr) {
    if (ptr) pad_close(reinterpret_cast<void *>(ptr));
}

JNI_FN(jstring, nativeReadCameraMetadata)(JNIEnv *env, jobject, jstring path, jdoubleArray outDngEv) {
    auto p = jstr(env, path);
    char camera[130] = {};
    double dngEv = 0.0;
    if (pad_camera_metadata(p.c_str(), camera, int(sizeof(camera)), &dngEv) != 1) return nullptr;
    if (outDngEv && env->GetArrayLength(outDngEv) >= 1) {
        jdouble v = dngEv;
        env->SetDoubleArrayRegion(outDngEv, 0, 1, &v);
    }
    return env->NewStringUTF(camera);
}

JNI_FN(jlong, nativeDecodeRaw)(JNIEnv *env, jobject, jstring path, jint previewEdge,
                               jint daylightGate, jint highlightRecovery, jint bayerChromaClean,
                               jint rawBradford, jfloat lensShading,
                               jdouble anchor, jdoubleArray curveArr,
                               jdoubleArray outMeta, jdoubleArray outSceneWB) {
    // outMeta: [errorCode, width, height, nativeWidth, nativeHeight, anchor]
    auto p = jstr(env, path);
    float *rgb = nullptr;
    int w = 0, h = 0, nw = 0, nh = 0;
    double wb[3] = {std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN()};
    std::vector<double> curve;
    if (curveArr) {
        jsize len = env->GetArrayLength(curveArr);
        if (len > 0) {
            curve.resize(size_t(len));
            env->GetDoubleArrayRegion(curveArr, 0, len, curve.data());
        }
    }
    int code = pad_raw_timed_color(
        p.c_str(), previewEdge, daylightGate, highlightRecovery, bayerChromaClean,
        rawBradford, lensShading,
        &rgb, &w, &h, &nw, &nh, &anchor, wb,
        curve.empty() ? nullptr : curve.data(), int(curve.size()), nullptr);
    if (outMeta && env->GetArrayLength(outMeta) >= 6) {
        jdouble meta[6] = {double(code), double(w), double(h), double(nw), double(nh), anchor};
        env->SetDoubleArrayRegion(outMeta, 0, 6, meta);
    }
    if (outSceneWB && env->GetArrayLength(outSceneWB) >= 3) {
        env->SetDoubleArrayRegion(outSceneWB, 0, 3, wb);
    }
    if (code != 0 || !rgb) return 0;
    return reinterpret_cast<jlong>(new NativeRaster(rgb, w, h, true));
}

JNI_FN(jlong, nativeDecodeRawRegion)(JNIEnv *env, jobject, jstring path, jint daylightGate,
                                     jint highlightRecovery, jint bayerChromaClean,
                                     jint rawBradford, jfloat lensShading,
                                     jint cropX, jint cropY, jint cropW, jint cropH,
                                     jlong cancelToken, jdouble anchor, jdoubleArray curveArr,
                                     jdoubleArray outMeta, jdoubleArray outSceneWB) {
    auto p = jstr(env, path);
    float *rgb = nullptr;
    int w = 0, h = 0, nw = 0, nh = 0;
    double wb[3] = {std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN()};
    std::vector<double> curve;
    if (curveArr) {
        jsize len = env->GetArrayLength(curveArr);
        if (len > 0) {
            curve.resize(size_t(len));
            env->GetDoubleArrayRegion(curveArr, 0, len, curve.data());
        }
    }
    int code = pad_raw_region_color(
        p.c_str(), daylightGate, highlightRecovery, bayerChromaClean,
        rawBradford, lensShading,
        cropX, cropY, cropW, cropH,
        uint64_t(cancelToken), &rgb, &w, &h, &nw, &nh, &anchor, wb,
        curve.empty() ? nullptr : curve.data(), int(curve.size()));
    if (outMeta && env->GetArrayLength(outMeta) >= 6) {
        jdouble meta[6] = {double(code), double(w), double(h), double(nw), double(nh), anchor};
        env->SetDoubleArrayRegion(outMeta, 0, 6, meta);
    }
    if (outSceneWB && env->GetArrayLength(outSceneWB) >= 3) {
        env->SetDoubleArrayRegion(outSceneWB, 0, 3, wb);
    }
    if (code != 0 || !rgb) return 0;
    return reinterpret_cast<jlong>(new NativeRaster(rgb, w, h, true));
}

JNI_FN(jintArray, nativeReadRawFraming)(JNIEnv *env, jobject, jstring path) {
    auto p = jstr(env, path);
    int data[14] = {};
    pad_framing(p.c_str(), data);
    jintArray arr = env->NewIntArray(14);
    if (arr) env->SetIntArrayRegion(arr, 0, 14, reinterpret_cast<const jint *>(data));
    return arr;
}

JNI_FN(jstring, nativeRawError)(JNIEnv *env, jobject, jint code) {
    return env->NewStringUTF(pad_raw_error(code));
}

JNI_FN(jlong, nativeDecodeTiff)(JNIEnv *env, jobject, jstring path, jintArray outDims) {
    auto p = jstr(env, path);
    float *rgb = nullptr;
    int w = 0, h = 0;
    std::string err;
    if (!fc_io::readTiff(p.c_str(), &rgb, &w, &h, err)) {
        LOGE("TIFF decode failed: %s", err.c_str());
        return 0;
    }
    if (outDims && env->GetArrayLength(outDims) >= 2) {
        jint dims[2] = {w, h};
        env->SetIntArrayRegion(outDims, 0, 2, dims);
    }
    return reinterpret_cast<jlong>(new NativeRaster(rgb, w, h, true));
}

JNI_FN(jlong, nativeCreateRasterFromBitmap)(JNIEnv *env, jobject, jobject bitmap) {
    if (!bitmap) return 0;
    AndroidBitmapInfo info{};
    if (AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) return 0;
    if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) return 0;
    void *pixels = nullptr;
    if (AndroidBitmap_lockPixels(env, bitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) return 0;
    auto *rgb = new (std::nothrow) float[size_t(info.width) * info.height * 3];
    if (rgb) {
        fc_io::decodeRgba8ToRec2020(static_cast<const uint8_t *>(pixels),
                                    int(info.width), int(info.height), int(info.stride), rgb);
    }
    AndroidBitmap_unlockPixels(env, bitmap);
    if (!rgb) return 0;
    return reinterpret_cast<jlong>(new NativeRaster(rgb, int(info.width), int(info.height), true));
}

JNI_FN(jlong, nativeScaleRaster)(JNIEnv *, jobject, jlong handle, jint dstW, jint dstH) {
    if (!handle || dstW <= 0 || dstH <= 0) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    auto *dst = new (std::nothrow) float[size_t(dstW) * dstH * 3];
    if (!dst) return 0;
    pad_scale(src->data, src->w, src->h, dst, dstW, dstH);
    return reinterpret_cast<jlong>(new NativeRaster(dst, dstW, dstH, true));
}

JNI_FN(jlong, nativeCropRaster)(JNIEnv *, jobject, jlong handle, jint x, jint y, jint w, jint h) {
    if (!handle || w <= 0 || h <= 0) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    int cx = std::clamp(int(x), 0, std::max(0, src->w - 1));
    int cy = std::clamp(int(y), 0, std::max(0, src->h - 1));
    int cw = std::clamp(int(w), 1, src->w - cx);
    int ch = std::clamp(int(h), 1, src->h - cy);
    auto *dst = new (std::nothrow) float[size_t(cw) * ch * 3];
    if (!dst) return 0;
    for (int row = 0; row < ch; ++row) {
        std::memcpy(dst + size_t(row) * cw * 3,
                    src->data + (size_t(cy + row) * src->w + cx) * 3,
                    size_t(cw) * 3 * sizeof(float));
    }
    return reinterpret_cast<jlong>(new NativeRaster(dst, cw, ch, true));
}

JNI_FN(void, nativeReleaseRaster)(JNIEnv *, jobject, jlong handle) {
    delete reinterpret_cast<NativeRaster *>(handle);
}

JNI_FN(jint, nativeRasterWidth)(JNIEnv *, jobject, jlong handle) {
    return handle ? reinterpret_cast<NativeRaster *>(handle)->w : 0;
}

JNI_FN(jint, nativeRasterHeight)(JNIEnv *, jobject, jlong handle) {
    return handle ? reinterpret_cast<NativeRaster *>(handle)->h : 0;
}

JNI_FN(jboolean, nativeRenderToBitmap)(JNIEnv *env, jobject, jlong stockPtr, jlong rasterHandle,
                                       jdoubleArray controlsArr, jint seed, jint filter,
                                       jint cropX, jint cropY, jint cropW, jint cropH,
                                       jobject outBitmap, jfloatArray scan) {
    if (!stockPtr || !rasterHandle || !controlsArr || !outBitmap) return JNI_FALSE;
    if (env->GetArrayLength(controlsArr) < 9) return JNI_FALSE;
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    jdouble controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);

    AndroidBitmapInfo info{};
    if (AndroidBitmap_getInfo(env, outBitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) return JNI_FALSE;

    std::vector<float> linear;
    try {
        linear.resize(size_t(src->w) * src->h * 3);
    } catch (...) {
        return JNI_FALSE;
    }

    bool ok = develop(env, stockPtr, src, controls, seed, filter, scan, linear.data());
    if (!ok) return JNI_FALSE;

    int fw = src->w, fh = src->h;
    compactCrop(linear.data(), fw, fh, cropX, cropY, cropW, cropH);
    if (int(info.width) == fw && int(info.height) == fh) {
        return scanBitmap(env, outBitmap, linear.data(), fw, fh);
    }
    try {
        std::vector<float> scaled(size_t(info.width) * info.height * 3);
        pad_scale(linear.data(), fw, fh, scaled.data(), int(info.width), int(info.height));
        return scanBitmap(env, outBitmap, scaled.data(), info.width, info.height);
    } catch (...) { return JNI_FALSE; }
}

JNI_FN(jlong, nativeCpuPreviewCreate)(JNIEnv *, jobject, jlong rasterHandle) {
    if (!rasterHandle) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    void *preview = pad_cpu_preview_create(src->data, src->w, src->h);
    if (!preview) return 0;
    try {
        return reinterpret_cast<jlong>(new NativeCpuPreview(preview, src->w, src->h));
    } catch (...) {
        pad_cpu_preview_close(preview);
        return 0;
    }
}

JNI_FN(void, nativeCpuPreviewClose)(JNIEnv *, jobject, jlong previewHandle) {
    delete reinterpret_cast<NativeCpuPreview *>(previewHandle);
}

JNI_FN(jboolean, nativeCpuPreviewRenderToBitmap)(JNIEnv *env, jobject, jlong previewHandle, jlong stockPtr,
                                                 jdoubleArray controlsArr, jint seed, jint filter,
                                                 jint cropX, jint cropY, jint cropW, jint cropH,
                                                 jobject outBitmap, jfloatArray scan) {
    if (!previewHandle || !stockPtr || !controlsArr || !outBitmap) return JNI_FALSE;
    if (env->GetArrayLength(controlsArr) < 9) return JNI_FALSE;
    auto *preview = reinterpret_cast<NativeCpuPreview *>(previewHandle);
    jdouble controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);

    AndroidBitmapInfo info{};
    if (AndroidBitmap_getInfo(env, outBitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) return JNI_FALSE;

    ScanParams params{};
    const float *scanPtr = nullptr;
    if (scan) {
        if (!readScan(env, scan, params)) return JNI_FALSE;
        scanPtr = params.data();
    }

    if (preview->linear.size() != size_t(preview->w) * preview->h * 3) {
        try { preview->linear.resize(size_t(preview->w) * preview->h * 3); }
        catch (...) { return JNI_FALSE; }
    }
    int ok = pad_cpu_preview_render(preview->handle, reinterpret_cast<void *>(stockPtr),
                                    controls, uint32_t(seed), filter, scanPtr, preview->linear.data());
    if (!ok) return JNI_FALSE;

    int fw = preview->w, fh = preview->h;
    compactCrop(preview->linear.data(), fw, fh, cropX, cropY, cropW, cropH);
    if (int(info.width) == fw && int(info.height) == fh) {
        return scanBitmap(env, outBitmap, preview->linear.data(), fw, fh);
    }
    try {
        std::vector<float> scaled(size_t(info.width) * info.height * 3);
        pad_scale(preview->linear.data(), fw, fh, scaled.data(), int(info.width), int(info.height));
        return scanBitmap(env, outBitmap, scaled.data(), int(info.width), int(info.height));
    } catch (...) { return JNI_FALSE; }
}

JNI_FN(jstring, nativeExport16Bit)(JNIEnv *env, jobject, jstring outPath, jboolean isTiff,
                                   jlong stockPtr, jlong rasterHandle, jdoubleArray controlsArr,
                                   jint seed, jint filter,
                                   jint cropX, jint cropY, jint cropW, jint cropH, jfloatArray scan,
                                   jint outputEdge) {
    if (!stockPtr || !rasterHandle || !controlsArr || env->GetArrayLength(controlsArr) < 9) {
        return env->NewStringUTF("Invalid export arguments.");
    }
    auto path = jstr(env, outPath);
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    jdouble controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);

    std::vector<float> linear;
    try {
        linear.resize(size_t(src->w) * src->h * 3);
    } catch (...) {
        return env->NewStringUTF("Not enough memory to develop at full resolution.");
    }

    bool ok = develop(env, stockPtr, src, controls, seed, filter, scan, linear.data());
    if (!ok) return env->NewStringUTF("The print could not be developed.");

    int fw = src->w, fh = src->h;
    compactCrop(linear.data(), fw, fh, cropX, cropY, cropW, cropH);
    try {
        const float *writePtr = linear.data();
        std::vector<float> scaled;
        if (outputEdge > 0 && std::max(fw, fh) > outputEdge) {
            double ratio = double(outputEdge) / double(std::max(fw, fh));
            int dstW = std::max(1, int(std::nearbyint(fw * ratio)));
            int dstH = std::max(1, int(std::nearbyint(fh * ratio)));
            scaled.resize(size_t(dstW) * dstH * 3);
            pad_scale(linear.data(), fw, fh, scaled.data(), dstW, dstH);
            writePtr = scaled.data();
            fw = dstW;
            fh = dstH;
        }
        int outSpace = reinterpret_cast<const pad::Material *>(stockPtr)->outputSpace;
        std::string err;
        bool written = isTiff
            ? fc_io::writeTiff16(path.c_str(), writePtr, fw, fh, err, outSpace)
            : fc_io::writePng16(path.c_str(), writePtr, fw, fh, err, outSpace);
        return written ? nullptr : env->NewStringUTF(err.c_str());
    } catch (...) {
        return env->NewStringUTF("Not enough memory to encode the print.");
    }
}

JNI_FN(jlong, nativePrepareScan)(JNIEnv *env, jobject, jlong stockPtr, jlong handle,
                                jdoubleArray controlsArr, jint seed, jint filter) {
    if (!stockPtr || !handle || !controlsArr || env->GetArrayLength(controlsArr) != 9) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    double controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);
    try {
        std::unique_ptr<float[]> pre(new float[size_t(src->w) * src->h * 3]);
        if (!pad_render_pregamut(reinterpret_cast<void *>(stockPtr), src->data, src->w, src->h,
                                 controls, uint32_t(seed), filter, pre.get())) return 0;
        return reinterpret_cast<jlong>(new NativeRaster(pre.release(), src->w, src->h));
    } catch (...) { return 0; }
}

JNI_FN(jboolean, nativeFinishScan)(JNIEnv *env, jobject, jlong handle, jfloatArray scan,
                                   jint x, jint y, jint w, jint h, jobject bitmap, jboolean clipping,
                                   jint zone, jfloatArray stats, jfloatArray scopes) {
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    ScanParams params;
    if (!validCrop(src, x, y, w, h) || !readScan(env, scan, params)) return JNI_FALSE;
    try {
        // Spatial filters use the complete image, including neighbors just
        // outside the crop. Scope measurements use only the visible region.
        std::vector<float> linear(src->data, src->data + size_t(src->w) * src->h * 3);
        if (!pad_scan_apply_linear(linear.data(), src->w, src->h, params.data(), 1)) return JNI_FALSE;
        int fw = src->w, fh = src->h;
        compactCrop(linear.data(), fw, fh, x, y, w, h);
        const float *post = linear.data();
        std::vector<float> preCrop;
        const float *pre = (stats || scopes) ? cropView(src->data, src, x, y, w, h, preCrop) : nullptr;
        if (stats) {
            float values[10];
            if (env->GetArrayLength(stats) != 10 ||
                !pad_scan_clipping_stats(pre, w * h, params.data(), values)) return JNI_FALSE;
            env->SetFloatArrayRegion(stats, 0, 10, values);
        }
        if (scopes) {
            constexpr int hist = 64, wave = 64 * 32, vec = 40 * 40;
            constexpr int count = 5 * hist + 4 * wave + vec + 6;
            if (env->GetArrayLength(scopes) != count) return JNI_FALSE;
            std::vector<float> values(count);
            float *a = values.data(), *b = a + 5 * hist, *c = b + 4 * wave;
            if (!pad_scan_scopes(post, pre, w, h, params.data(),
                                 a, a + hist, a + 2 * hist, a + 3 * hist, a + 4 * hist,
                                 b, b + wave, b + 2 * wave, b + 3 * wave, c, c + vec)) return JNI_FALSE;
            env->SetFloatArrayRegion(scopes, 0, count, values.data());
        }
        return scanBitmap(env, bitmap, post, w, h, params.data(), clipping, zone);
    } catch (...) { return JNI_FALSE; }
}

JNI_FN(jint, nativeScanBalance)(JNIEnv *env, jobject, jlong handle, jint x, jint y, jint w, jint h,
                               jboolean suggest, jfloat sampleX, jfloat sampleY, jfloatArray result) {
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    if (!validCrop(src, x, y, w, h) || !result || env->GetArrayLength(result) != 11 ||
        !std::isfinite(sampleX) || !std::isfinite(sampleY)) return -1;
    try {
        std::vector<float> cropped;
        const float *pre = cropView(src->data, src, x, y, w, h, cropped);
        int status = -1;
        float values[11]{};
        int ok = suggest ? pad_scan_suggest_balance(pre, w, h, values, &status)
                         : pad_scan_sample_neutral(pre, w, h, sampleX, sampleY, 0.025f, values, &status);
        if (!ok) return -1;
        env->SetFloatArrayRegion(result, 0, 11, values);
        return status;
    } catch (...) { return -1; }
}

JNI_FN(jint, nativeScanMargin)(JNIEnv *env, jobject, jlong stockPtr, jdoubleArray controlsArr,
                              jfloatArray scan, jint fullW, jint fullH) {
    ScanParams params;
    if (!stockPtr || !controlsArr || env->GetArrayLength(controlsArr) != 9 ||
        (scan && !readScan(env, scan, params))) return -1;
    double controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);
    // Reserve max chroma (6), grain (4), and sharpening (3 x 4 px)
    // together so a radius drag can reuse the same decoded RAW region.
    return pad_scan_optical_margin(reinterpret_cast<void *>(stockPtr), fullW, fullH, controls)
        + std::max(22, pad_scan_detail_margin(scan ? params.data() : nullptr));
}

JNI_FN(jboolean, nativeScanTile)(JNIEnv *env, jobject, jlong stockPtr, jlong handle, jdoubleArray controlsArr,
                                jint seed, jint filter, jfloatArray scan, jint originX, jint originY,
                                jint fullW, jint fullH, jint cropX, jint cropY, jobject bitmap) {
    auto *src = reinterpret_cast<NativeRaster *>(handle);
    ScanParams params;
    AndroidBitmapInfo info{};
    if (!stockPtr || !src || !controlsArr || env->GetArrayLength(controlsArr) != 9 ||
        (scan && !readScan(env, scan, params)) || originX < 0 || originY < 0 ||
        originX + src->w > fullW || originY + src->h > fullH ||
        !bitmap || AndroidBitmap_getInfo(env, bitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS ||
        !validCrop(src, cropX, cropY, info.width, info.height)) return JNI_FALSE;
    double controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);
    try {
        std::vector<float> linear(size_t(src->w) * src->h * 3);
        if (!pad_render_scan_tile(reinterpret_cast<void *>(stockPtr), src->data, src->w, src->h,
                                  originX, originY, fullW, fullH, controls, uint32_t(seed), filter,
                                  scan ? params.data() : nullptr, linear.data())) return JNI_FALSE;
        int fw = src->w, fh = src->h;
        compactCrop(linear.data(), fw, fh, cropX, cropY, info.width, info.height);
        return scanBitmap(env, bitmap, linear.data(), fw, fh);
    } catch (...) { return JNI_FALSE; }
}

JNI_FN(jbyteArray, nativeEncodeFaceInput)(JNIEnv *env, jobject, jlong rasterHandle) {
    if (!rasterHandle) return nullptr;
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    int n = src->w * src->h;
    std::vector<uint8_t> rgb8(size_t(n) * 3);
    if (!pad_face_input(src->data, n, rgb8.data())) return nullptr;
    jbyteArray arr = env->NewByteArray(jsize(rgb8.size()));
    if (arr) env->SetByteArrayRegion(arr, 0, jsize(rgb8.size()), reinterpret_cast<const jbyte *>(rgb8.data()));
    return arr;
}

JNI_FN(jlong, nativeCreateScene)(JNIEnv *env, jobject, jlong rasterHandle, jdoubleArray boxes, jint count) {
    if (!rasterHandle) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    std::vector<double> buf;
    if (boxes && count != 0) {
        jsize len = env->GetArrayLength(boxes);
        buf.resize(size_t(len));
        env->GetDoubleArrayRegion(boxes, 0, len, buf.data());
    }
    return reinterpret_cast<jlong>(pad_scene_create(src->data, src->w, src->h,
                                                    buf.empty() ? nullptr : buf.data(), count));
}

JNI_FN(void, nativeCloseScene)(JNIEnv *, jobject, jlong ptr) {
    if (ptr) pad_scene_close(reinterpret_cast<void *>(ptr));
}

JNI_FN(jstring, nativeMeterScene)(JNIEnv *env, jobject, jlong stockPtr, jlong scenePtr,
                                  jstring intent, jint locks, jdoubleArray manualArr,
                                  jint limited, jdoubleArray outResult) {
    if (!stockPtr || !scenePtr || !manualArr || !outResult) return nullptr;
    if (env->GetArrayLength(manualArr) < 4 || env->GetArrayLength(outResult) < 8) return nullptr;
    auto intentStr = jstr(env, intent);
    jdouble manual[4];
    env->GetDoubleArrayRegion(manualArr, 0, 4, manual);
    double result[8] = {};
    char reason[512] = {};
    int ok = pad_meter_scene(reinterpret_cast<void *>(stockPtr),
                             reinterpret_cast<const void *>(scenePtr),
                             intentStr.c_str(), locks, manual, limited, result, reason, sizeof(reason));
    if (!ok) return nullptr;
    env->SetDoubleArrayRegion(outResult, 0, 8, result);
    return env->NewStringUTF(reason);
}

JNI_FN(jdouble, nativePreviewGain)(JNIEnv *, jobject, jlong stockPtr, jdouble gate,
                                   jint sourceEdge, jint displayEdge) {
    if (!stockPtr) return 1.0;
    return pad_preview_gain(reinterpret_cast<void *>(stockPtr), gate, sourceEdge, displayEdge);
}

JNI_FN(jlong, nativeAvailableMemory)(JNIEnv *, jobject) {
    return jlong(pad_available_memory());
}

JNI_FN(jlong, nativeZoomCancelBegin)(JNIEnv *, jobject) {
    return jlong(pad_zoom_cancel_begin());
}

JNI_FN(void, nativeZoomCancel)(JNIEnv *, jobject) {
    pad_zoom_cancel();
}

JNI_FN(jboolean, nativeSaveWorkingRaster)(JNIEnv *env, jobject, jstring path, jlong rasterHandle,
                                          jlong versionHash, jint nw, jint nh, jdouble anchor,
                                          jlong sourceSize, jdouble wb0, jdouble wb1, jdouble wb2) {
    if (!rasterHandle) return JNI_FALSE;
    auto p = jstr(env, path);
    auto *r = reinterpret_cast<NativeRaster *>(rasterHandle);
    WorkingHeader hdr{
        WORKING_MAGIC, uint64_t(versionHash), r->w, r->h, nw, nh, anchor, sourceSize, wb0, wb1, wb2
    };
    std::ofstream out(p, std::ios::binary | std::ios::trunc);
    if (!out) return JNI_FALSE;
    out.write(reinterpret_cast<const char *>(&hdr), sizeof(hdr));
    out.write(reinterpret_cast<const char *>(r->data), std::streamsize(size_t(r->w) * r->h * 3 * sizeof(float)));
    return out.good() ? JNI_TRUE : JNI_FALSE;
}

JNI_FN(jlong, nativeLoadWorkingRaster)(JNIEnv *env, jobject, jstring path, jlong versionHash,
                                       jlong sourceSize, jdoubleArray outMeta) {
    // outMeta: [w, h, nw, nh, anchor, wb0, wb1, wb2]
    auto p = jstr(env, path);
    std::ifstream in(p, std::ios::binary);
    if (!in) return 0;
    WorkingHeader hdr{};
    in.read(reinterpret_cast<char *>(&hdr), sizeof(hdr));
    if (!in || hdr.magic != WORKING_MAGIC || hdr.version != uint64_t(versionHash) ||
        hdr.sourceSize != sourceSize || hdr.w <= 0 || hdr.h <= 0 || hdr.w > 16384 || hdr.h > 16384) {
        return 0;
    }
    size_t count = size_t(hdr.w) * hdr.h * 3;
    auto *data = new (std::nothrow) float[count];
    if (!data) return 0;
    in.read(reinterpret_cast<char *>(data), std::streamsize(count * sizeof(float)));
    if (!in) { delete[] data; return 0; }
    if (outMeta && env->GetArrayLength(outMeta) >= 8) {
        jdouble meta[8] = {
            double(hdr.w), double(hdr.h), double(hdr.nativeWidth), double(hdr.nativeHeight),
            hdr.anchor, hdr.sceneWB0, hdr.sceneWB1, hdr.sceneWB2
        };
        env->SetDoubleArrayRegion(outMeta, 0, 8, meta);
    }
    return reinterpret_cast<jlong>(new NativeRaster(data, hdr.w, hdr.h, true));
}

// Extracts the exact spectral LUTs + optical grain/halation params for the OpenGL ES 3.0 live camera viewfinder shader.
// Returns Object[] of:
//   [0] FloatArray params (36 floats):
//       0: neutral, 1: paper, 2: grid, 3: strength, 4: paperEV,
//       5..7: shift, 8..10: finv, 11..13: pinv,
//       14..22: matrix (row-major 3x3, matches Preview.metal),
//       23..25: neutralGain,
//       26: opticRms, 27: opticCorrelation, 28: opticGrainUm,
//       29..31: halationRgb (per-channel halation scatter energy/ratios),
//       32: hasSpectralHalation, 33: useAsymDir, 34..35: reserved
//   [7] FloatArray dirK (9 floats, row-major 3x3 asymmetric DIR coupling matrix)
JNI_FN(jobjectArray, nativeExtractShaderLuts)(JNIEnv *env, jobject, jlong stockPtr,
                                            jdouble filmEv, jdouble printEv,
                                            jdouble warmth, jdouble tint, jint filter) {
    if (!stockPtr) return nullptr;
    auto &m = *reinterpret_cast<pad::Material *>(stockPtr);
    pad::Knobs x{filmEv, printEv, warmth, tint};

    jclass objCls = env->FindClass("java/lang/Object");
    jobjectArray out = env->NewObjectArray(8, objCls, nullptr);
    if (!out) return nullptr;

    auto makeFloats = [&](const float *src, size_t n) -> jfloatArray {
        jfloatArray a = env->NewFloatArray(jsize(n));
        if (a && src) env->SetFloatArrayRegion(a, 0, jsize(n), src);
        return a;
    };

    float params[36] = {};
    params[0] = float(m.neutral);
    params[1] = float(m.paper);

    int useFilter = (m.filtered.empty() || filter < 0 || size_t(filter) > m.filtered.size()) ? 0 : filter;
    const auto &viewLut = (useFilter && !m.fine.empty()) ? m.fine : m.display;
    int grid = (useFilter && !m.fine.empty()) ? 81 : m.grid;
    params[2] = float(grid);

    if (m.neutral) {
        for (int c = 0; c < 3; ++c) {
            params[23 + c] = float(std::exp2(x[0] + m.bias(m.neutralBias[c], x)));
        }
        float screen[9];
        for (int i = 0; i < 3; ++i)
            for (int j = 0; j < 3; ++j)
                screen[3 * i + j] = float(m.screen[i][j]);
        env->SetObjectArrayElement(out, 0, makeFloats(params, 36));
        env->SetObjectArrayElement(out, 6, makeFloats(screen, 9));
        return out;
    }

    params[3] = float(m.strength);
    params[4] = float(pad::logTwo * x[1]);
    for (int c = 0; c < 3; ++c) {
        params[5 + c] = float(m.offsets[c] + pad::logTwo * x[0] + (m.paper ? 0.0 : m.bias(m.correction[c], x)));
        params[8 + c] = m.finv[c];
        params[11 + c] = m.pinv[c];
    }
    for (int i = 0; i < 9; ++i) params[14 + i] = m.matrix[i];

    // Optical grain & halation parameters from the stock's calibrated Optics.
    params[26] = float(m.optic.rms);
    params[27] = float(m.optic.correlation);
    params[28] = float(m.optic.grain);
    params[32] = float(m.hasSpectralHalation);
    params[33] = float((m.useAsymDir && m.hasFidelity) ? 1 : 0);
    if (m.hasSpectralHalation) {
        // CineStill 800T: strong red-orange backing halation ratios
        for (int c = 0; c < 3; ++c) params[29 + c] = float(m.halRatios[c] / std::max(0.05, m.halSliderRef));
    } else {
        for (int c = 0; c < 3; ++c) params[29 + c] = float(m.optic.energy[c]);
    }

    env->SetObjectArrayElement(out, 0, makeFloats(params, 36));
    if (m.useAsymDir && m.hasFidelity) {
        float dirK9[9];
        for (int r = 0; r < 3; ++r)
            for (int c = 0; c < 3; ++c)
                dirK9[3 * r + c] = float(m.dirK[r][c]);
        env->SetObjectArrayElement(out, 7, makeFloats(dirK9, 9));
    }

    const auto &expTable = m.exposure(useFilter);
    env->SetObjectArrayElement(out, 1, makeFloats(reinterpret_cast<const float *>(expTable.data()), expTable.size() * 4));
    env->SetObjectArrayElement(out, 2, makeFloats(m.filmCurve.data(), m.filmCurve.size()));

    if (m.paper) {
        const pad::Texel *pLut = pad::printerLUT(m, x);
        if (pLut) {
            env->SetObjectArrayElement(out, 3, makeFloats(reinterpret_cast<const float *>(pLut), pad::lampSize * 4));
        }
        env->SetObjectArrayElement(out, 4, makeFloats(m.paperCurve.data(), m.paperCurve.size()));
    }

    env->SetObjectArrayElement(out, 5, makeFloats(reinterpret_cast<const float *>(viewLut.data()), viewLut.size() * 4));
    return out;
}
