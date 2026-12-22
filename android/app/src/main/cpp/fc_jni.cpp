#include "Material.hpp"
#include "fc_image_io.hpp"

#include <android/bitmap.h>
#include <android/log.h>
#include <jni.h>

#include <algorithm>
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

} // namespace

#define JNI_FN(ret, name) extern "C" JNIEXPORT ret JNICALL Java_studio_filmcomputer_android_core_NativeEngine_##name

JNI_FN(jlong, nativeLoadStock)(JNIEnv *env, jobject, jstring path, jint oneLight) {
    auto p = jstr(env, path);
    return reinterpret_cast<jlong>(pad_stock_mode(p.c_str(), oneLight));
}

JNI_FN(jlong, nativeLoadStockTimed)(JNIEnv *env, jobject, jstring path, jdoubleArray sceneWB) {
    auto p = jstr(env, path);
    jdouble wb[3] = {1.0, 1.0, 1.0};
    if (sceneWB && env->GetArrayLength(sceneWB) >= 3) {
        env->GetDoubleArrayRegion(sceneWB, 0, 3, wb);
    }
    return reinterpret_cast<jlong>(pad_stock_timed(p.c_str(), wb));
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

JNI_FN(jlong, nativeDecodeRaw)(JNIEnv *env, jobject, jstring path, jint previewEdge,
                               jint daylightGate, jdoubleArray outMeta, jdoubleArray outSceneWB) {
    // outMeta: [errorCode, width, height, nativeWidth, nativeHeight, anchor]
    auto p = jstr(env, path);
    float *rgb = nullptr;
    int w = 0, h = 0, nw = 0, nh = 0;
    double anchor = std::numeric_limits<double>::quiet_NaN();
    double wb[3] = {std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN()};
    int code = pad_raw_timed(p.c_str(), previewEdge, daylightGate, &rgb, &w, &h, &nw, &nh, &anchor, wb);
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
                                     jint cropX, jint cropY, jint cropW, jint cropH,
                                     jlong cancelToken, jdoubleArray outMeta, jdoubleArray outSceneWB) {
    auto p = jstr(env, path);
    float *rgb = nullptr;
    int w = 0, h = 0, nw = 0, nh = 0;
    double anchor = std::numeric_limits<double>::quiet_NaN();
    double wb[3] = {std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN(),
                    std::numeric_limits<double>::quiet_NaN()};
    int code = pad_raw_region(p.c_str(), daylightGate, cropX, cropY, cropW, cropH,
                              uint64_t(cancelToken), &rgb, &w, &h, &nw, &nh, &anchor, wb);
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
                                       jobject outBitmap) {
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

    int ok = pad_render(reinterpret_cast<void *>(stockPtr), src->data, src->w, src->h,
                        controls, uint32_t(seed), filter, linear.data());
    if (!ok) return JNI_FALSE;

    void *pixels = nullptr;
    if (AndroidBitmap_lockPixels(env, outBitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;

    const float *finalPtr = linear.data();
    int fw = src->w, fh = src->h;
    std::vector<float> cropped;
    if (cropW > 0 && cropH > 0 && (cropX != 0 || cropY != 0 || cropW != src->w || cropH != src->h)) {
        cropped = cropLinear(linear.data(), src->w, src->h, cropX, cropY, cropW, cropH);
        finalPtr = cropped.data();
        fw = std::clamp(int(cropW), 1, src->w - std::clamp(int(cropX), 0, src->w - 1));
        fh = std::clamp(int(cropH), 1, src->h - std::clamp(int(cropY), 0, src->h - 1));
    }

    if (int(info.width) == fw && int(info.height) == fh) {
        fc_io::encodeLinearToRgba8(finalPtr, fw, fh, static_cast<uint8_t *>(pixels), int(info.stride));
    } else {
        std::vector<float> scaled(size_t(info.width) * info.height * 3);
        pad_scale(finalPtr, fw, fh, scaled.data(), int(info.width), int(info.height));
        fc_io::encodeLinearToRgba8(scaled.data(), int(info.width), int(info.height),
                                   static_cast<uint8_t *>(pixels), int(info.stride));
    }

    AndroidBitmap_unlockPixels(env, outBitmap);
    return JNI_TRUE;
}

JNI_FN(jlong, nativeCreateLinearFromFloat)(JNIEnv *env, jobject, jfloatArray rgbArr, jint w, jint h) {
    if (!rgbArr || w <= 0 || h <= 0) return 0;
    const size_t count = size_t(w) * size_t(h) * 3;
    if (size_t(env->GetArrayLength(rgbArr)) < count) return 0;
    auto *buf = new (std::nothrow) float[count];
    if (!buf) return 0;
    env->GetFloatArrayRegion(rgbArr, 0, jsize(count), buf);
    return reinterpret_cast<jlong>(new NativeRaster(buf, w, h, true));
}

JNI_FN(jlong, nativeRenderToLinear)(JNIEnv *env, jobject, jlong stockPtr, jlong rasterHandle,
                                    jdoubleArray controlsArr, jint seed, jint filter,
                                    jint cropX, jint cropY, jint cropW, jint cropH) {
    if (!stockPtr || !rasterHandle || !controlsArr) return 0;
    if (env->GetArrayLength(controlsArr) < 9) return 0;
    auto *src = reinterpret_cast<NativeRaster *>(rasterHandle);
    jdouble controls[9];
    env->GetDoubleArrayRegion(controlsArr, 0, 9, controls);

    auto *linear = new (std::nothrow) float[size_t(src->w) * src->h * 3];
    if (!linear) return 0;

    int ok = pad_render(reinterpret_cast<void *>(stockPtr), src->data, src->w, src->h,
                        controls, uint32_t(seed), filter, linear);
    if (!ok) {
        delete[] linear;
        return 0;
    }

    if (cropW > 0 && cropH > 0 && (cropX != 0 || cropY != 0 || cropW != src->w || cropH != src->h)) {
        int cx = std::clamp(int(cropX), 0, std::max(0, src->w - 1));
        int cy = std::clamp(int(cropY), 0, std::max(0, src->h - 1));
        int fw = std::clamp(int(cropW), 1, src->w - cx);
        int fh = std::clamp(int(cropH), 1, src->h - cy);
        auto *cropped = new (std::nothrow) float[size_t(fw) * fh * 3];
        if (!cropped) {
            delete[] linear;
            return 0;
        }
        for (int row = 0; row < fh; ++row) {
            std::memcpy(cropped + size_t(row) * fw * 3,
                        linear + (size_t(cy + row) * src->w + cx) * 3,
                        size_t(fw) * 3 * sizeof(float));
        }
        delete[] linear;
        return reinterpret_cast<jlong>(new NativeRaster(cropped, fw, fh, true));
    }

    return reinterpret_cast<jlong>(new NativeRaster(linear, src->w, src->h, true));
}

JNI_FN(jboolean, nativeLinearToBitmap)(JNIEnv *env, jobject, jlong linearHandle, jobject outBitmap) {
    if (!linearHandle || !outBitmap) return JNI_FALSE;
    auto *src = reinterpret_cast<NativeRaster *>(linearHandle);
    AndroidBitmapInfo info{};
    if (AndroidBitmap_getInfo(env, outBitmap, &info) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;
    if (info.format != ANDROID_BITMAP_FORMAT_RGBA_8888) return JNI_FALSE;
    void *pixels = nullptr;
    if (AndroidBitmap_lockPixels(env, outBitmap, &pixels) != ANDROID_BITMAP_RESULT_SUCCESS) return JNI_FALSE;

    if (int(info.width) == src->w && int(info.height) == src->h) {
        fc_io::encodeLinearToRgba8(src->data, src->w, src->h, static_cast<uint8_t *>(pixels), int(info.stride));
    } else {
        std::vector<float> scaled(size_t(info.width) * info.height * 3);
        pad_scale(src->data, src->w, src->h, scaled.data(), int(info.width), int(info.height));
        fc_io::encodeLinearToRgba8(scaled.data(), int(info.width), int(info.height),
                                   static_cast<uint8_t *>(pixels), int(info.stride));
    }

    AndroidBitmap_unlockPixels(env, outBitmap);
    return JNI_TRUE;
}

JNI_FN(jboolean, nativeEncodeLinearTileToP010)(
    JNIEnv *env, jobject, jlong linearHandle,
    jint tileX, jint tileY, jint tileW, jint tileH, jboolean fullRange,
    jobject yBuf, jint yRowStride,
    jobject uBuf, jint uRowStride, jint uPixelStride,
    jobject vBuf, jint vRowStride, jint vPixelStride
) {
    if (!linearHandle || !yBuf || !uBuf || !vBuf || tileW <= 0 || tileH <= 0) return JNI_FALSE;
    auto *src = reinterpret_cast<NativeRaster *>(linearHandle);
    auto *yPtr = static_cast<uint8_t *>(env->GetDirectBufferAddress(yBuf));
    auto *uPtr = static_cast<uint8_t *>(env->GetDirectBufferAddress(uBuf));
    auto *vPtr = static_cast<uint8_t *>(env->GetDirectBufferAddress(vBuf));
    if (!yPtr || !uPtr || !vPtr) return JNI_FALSE;

    const jlong yCap = env->GetDirectBufferCapacity(yBuf);
    const jlong uCap = env->GetDirectBufferCapacity(uBuf);
    const jlong vCap = env->GetDirectBufferCapacity(vBuf);
    const jlong minY = jlong(tileH - 1) * yRowStride + jlong(tileW) * 2;
    const int chromaH = (tileH + 1) / 2;
    const int chromaW = (tileW + 1) / 2;
    const jlong minU = jlong(chromaH - 1) * uRowStride + jlong(chromaW - 1) * uPixelStride + 2;
    const jlong minV = jlong(chromaH - 1) * vRowStride + jlong(chromaW - 1) * vPixelStride + 2;
    if (yCap < minY || uCap < minU || vCap < minV) {
        LOGE("P010 buffer capacity too small: y=%lld/%lld u=%lld/%lld v=%lld/%lld",
             (long long)yCap, (long long)minY, (long long)uCap, (long long)minU, (long long)vCap, (long long)minV);
        return JNI_FALSE;
    }

    fc_io::encodeLinearTileToP010(
        src->data, src->w, src->h,
        tileX, tileY, tileW, tileH,
        fullRange == JNI_TRUE,
        yPtr, yRowStride,
        uPtr, uRowStride, uPixelStride,
        vPtr, vRowStride, vPixelStride
    );
    return JNI_TRUE;
}

JNI_FN(jstring, nativeExport16Bit)(JNIEnv *env, jobject, jstring outPath, jboolean isTiff,
                                   jlong stockPtr, jlong rasterHandle, jdoubleArray controlsArr,
                                   jint seed, jint filter,
                                   jint cropX, jint cropY, jint cropW, jint cropH) {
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

    int ok = pad_render(reinterpret_cast<void *>(stockPtr), src->data, src->w, src->h,
                        controls, uint32_t(seed), filter, linear.data());
    if (!ok) return env->NewStringUTF("The print could not be developed.");

    const float *finalPtr = linear.data();
    int fw = src->w, fh = src->h;
    std::vector<float> cropped;
    if (cropW > 0 && cropH > 0 && (cropX != 0 || cropY != 0 || cropW != src->w || cropH != src->h)) {
        int cx = std::clamp(int(cropX), 0, src->w - 1);
        int cy = std::clamp(int(cropY), 0, src->h - 1);
        fw = std::clamp(int(cropW), 1, src->w - cx);
        fh = std::clamp(int(cropH), 1, src->h - cy);
        cropped = cropLinear(linear.data(), src->w, src->h, cx, cy, fw, fh);
        finalPtr = cropped.data();
        std::vector<float>().swap(linear);
    }

    std::string err;
    bool written = isTiff
        ? fc_io::writeTiff16(path.c_str(), finalPtr, fw, fh, err)
        : fc_io::writePng16(path.c_str(), finalPtr, fw, fh, err);
    return written ? nullptr : env->NewStringUTF(err.c_str());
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
//       32: hasSpectralHalation, 33..35: reserved
JNI_FN(jobjectArray, nativeExtractShaderLuts)(JNIEnv *env, jobject, jlong stockPtr,
                                            jdouble filmEv, jdouble printEv,
                                            jdouble warmth, jdouble tint, jint filter) {
    if (!stockPtr) return nullptr;
    auto &m = *reinterpret_cast<pad::Material *>(stockPtr);
    pad::Knobs x{filmEv, printEv, warmth, tint};

    jclass objCls = env->FindClass("java/lang/Object");
    jobjectArray out = env->NewObjectArray(7, objCls, nullptr);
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
    if (m.hasSpectralHalation) {
        // CineStill 800T: strong red-orange backing halation ratios
        for (int c = 0; c < 3; ++c) params[29 + c] = float(m.halRatios[c] / std::max(0.05, m.halSliderRef));
    } else {
        for (int c = 0; c < 3; ++c) params[29 + c] = float(m.optic.energy[c]);
    }

    env->SetObjectArrayElement(out, 0, makeFloats(params, 36));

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
