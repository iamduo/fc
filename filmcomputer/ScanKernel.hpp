#pragma once
// Shared C++17 post-development Scan transform, pre-gamut LUT finish, native-scale
// manual detail filters, and scope histograms. Compiled identically by Mac Python
// (filmcomputer/scan_kernel.cpp) and iPad (native/iPad/Core/Scan.cpp).

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace fcscan {

using Quad = std::array<float, 4>;

static constexpr float kWR = 0.2126390059f;
static constexpr float kWG = 0.7151686788f;
static constexpr float kWB = 0.0721923154f;

// Packed 28-float scan parameter layout shared across Python, C++ and Swift bridges.
// First 23 floats match Metal Pass.taps[0..22] identically.
struct ScanParams {
    // Tone (0..10)
    float exposure;          // -3..+3 EV (0)
    float midtones;          // -100..+100 (0)
    float contrast;          // -100..+100 (0)
    float shadows;           // -100..+100 (0)
    float highlights;        // -100..+100 (0)
    float black_clip;        // 0..20 % (0)
    float white_clip;        // 80..200 % (100)
    float blacks;            // 0..20 % (0)
    float whites;            // 80..100 % (100)
    float shadow_rolloff;    // 0..100 (0)
    float highlight_rolloff; // 0..100 (0)
    // Color (11..22)
    float warmth;            // -0.60..+0.60 (0)
    float tint;              // -0.45..+0.45 (0)
    float saturation;        // 0..200 % (100)
    float shadows_warmth;    // -0.60..+0.60 (0)
    float shadows_tint;      // -0.45..+0.45 (0)
    float midtones_warmth;   // -0.60..+0.60 (0)
    float midtones_tint;     // -0.45..+0.45 (0)
    float highlights_warmth; // -0.60..+0.60 (0)
    float highlights_tint;   // -0.45..+0.45 (0)
    float shadow_end;        // 0.05..0.60 (0.30)
    float highlight_start;   // 0.40..0.95 (0.70)
    float feather;           // 0.02..0.35 (0.15)
    // Detail (23..27)
    float sharpen_amount;    // 0..100 (0)
    float sharpen_radius;    // 0.4..4.0 px (1.2)
    float sharpen_threshold; // 0.0..0.25 (0.02)
    float grain_smooth;      // 0..100 (0)
    float chroma_smooth;     // 0..100 (0)
};

inline ScanParams identity_params() {
    ScanParams p{};
    p.white_clip = 100.0f;
    p.whites = 100.0f;
    p.saturation = 100.0f;
    p.shadow_end = 0.30f;
    p.highlight_start = 0.70f;
    p.feather = 0.15f;
    p.sharpen_radius = 1.2f;
    p.sharpen_threshold = 0.02f;
    return p;
}

inline bool has_tone_curve(const ScanParams &p) {
    return p.midtones != 0.0f || p.contrast != 0.0f || p.shadows != 0.0f || p.highlights != 0.0f
        || p.black_clip != 0.0f || p.white_clip != 100.0f || p.blacks != 0.0f || p.whites != 100.0f
        || p.shadow_rolloff != 0.0f || p.highlight_rolloff != 0.0f;
}

inline bool has_tonal_color(const ScanParams &p) {
    return p.shadows_warmth != 0.0f || p.shadows_tint != 0.0f
        || p.midtones_warmth != 0.0f || p.midtones_tint != 0.0f
        || p.highlights_warmth != 0.0f || p.highlights_tint != 0.0f;
}

inline bool has_detail(const ScanParams &p) {
    return p.sharpen_amount > 0.0f || p.grain_smooth > 0.0f || p.chroma_smooth > 0.0f;
}

inline bool is_identity(const ScanParams &p) {
    return p.exposure == 0.0f && !has_tone_curve(p)
        && p.warmth == 0.0f && p.tint == 0.0f && p.saturation == 100.0f
        && !has_tonal_color(p) && !has_detail(p);
}

inline float clamp01(float v) { return v < 0.0f ? 0.0f : (v > 1.0f ? 1.0f : v); }

inline float luma(float r, float g, float b) {
    return kWR * r + kWG * g + kWB * b;
}

inline float smoothstep_f(float e0, float e1, float x) {
    float span = e1 - e0;
    float t = span > 1.0e-6f ? clamp01((x - e0) / span) : (x >= e1 ? 1.0f : 0.0f);
    return t * t * (3.0f - 2.0f * t);
}

// Identical rational chroma-shoulder gamut compression used by material.py / fast_kernel.cpp.
inline void gamut_rgb(float &r, float &g, float &b) {
    float l = clamp01(luma(r, g, b));
    float hi = std::max(r, std::max(g, b));
    float lo = std::min(r, std::min(g, b));
    float edge = std::max((hi - l) / std::max(1.0f - l, 1.0e-12f),
                          (l - lo) / std::max(l, 1.0e-12f));
    float over = std::max(0.0f, edge - 0.85f);
    float s = edge <= 0.85f ? 1.0f : (0.85f + 0.15f * over / (0.15f + over)) / edge;
    r = clamp01(l + (r - l) * s);
    g = clamp01(l + (g - l) * s);
    b = clamp01(l + (b - l) * s);
}

inline void apply_balance_luma_preserving(float &r, float &g, float &b, float w, float t) {
    if (w == 0.0f && t == 0.0f) return;
    float kr = std::exp2(0.5f * w + 0.35f * t);
    float kg = std::exp2(-0.65f * t);
    float kb = std::exp2(-0.5f * w + 0.35f * t);
    float lw = std::max(kWR * kr + kWG * kg + kWB * kb, 1.0e-12f);
    kr /= lw; kg /= lw; kb /= lw;
    float y0 = luma(r, g, b);
    float nr = r * kr, ng = g * kg, nb = b * kb;
    float y1 = luma(nr, ng, nb);
    if (y0 > 1.0e-6f && y1 > 1.0e-6f) {
        float sc = std::clamp(y0 / y1, 0.5f, 2.0f);
        nr *= sc; ng *= sc; nb *= sc;
    }
    r = nr; g = ng; b = nb;
}

inline float eval_tone_curve(float y0, const ScanParams &p) {
    float u = std::max(y0, 0.0f);
    bool clip_in = (p.black_clip > 0.0f || p.white_clip != 100.0f);
    if (clip_in) {
        float b_in = p.black_clip * 0.01f;
        float w_in = p.white_clip * 0.01f;
        float span = std::max(w_in - b_in, 0.05f);
        u = clamp01((u - b_in) / span);
    }
    if (p.midtones != 0.0f) {
        float gamma = std::exp2(-p.midtones * 0.01f);
        if (u <= 0.0f) {
            u = 0.0f;
        } else if (u <= 1.0f) {
            u = std::pow(u, gamma);
        } else {
            u = 1.0f + gamma * (u - 1.0f);
        }
    }
    if (p.contrast != 0.0f) {
        constexpr float pivot = 0.18f;
        float alpha = std::exp2(p.contrast * 0.01f);
        if (u <= 0.0f) {
            u = 0.0f;
        } else if (u <= pivot) {
            u = pivot * std::pow(u / pivot, alpha);
        } else if (u <= 1.0f) {
            u = 1.0f - (1.0f - pivot) * std::pow((1.0f - u) / (1.0f - pivot), alpha);
        } else {
            u = 1.0f + (u - 1.0f) * std::min(1.0f, 1.0f / alpha);
        }
    }
    if (p.shadows != 0.0f || p.highlights != 0.0f) {
        float sn = p.shadows * 0.01f;
        float hn = p.highlights * 0.01f;
        if (u <= 1.0f) {
            float t = std::sqrt(std::max(u, 0.0f));
            if (sn != 0.0f) {
                float ks = sn >= 0.0f ? 1.60f * sn : 0.82f * sn;
                float om = 1.0f - t;
                float om2 = om * om;
                t = clamp01(t + ks * t * om2 * om2);
            }
            if (hn != 0.0f) {
                float kh = hn >= 0.0f ? 0.82f * hn : 1.60f * hn;
                float t2 = t * t;
                t = clamp01(t + kh * (1.0f - t) * t2 * t2);
            }
            u = t * t;
        } else if (hn < 0.0f) {
            u = 1.0f + (u - 1.0f) * (1.0f + 0.5f * hn);
        }
    }
    if (p.shadow_rolloff > 0.0f) {
        float as = p.shadow_rolloff * 0.01f;
        float qs = 0.35f * as;
        if (u > 0.0f && u < qs) {
            float t = u / qs;
            float m0 = 1.0f - 0.65f * as;
            u = qs * t * (m0 + (1.0f - m0) * t * (2.0f - t));
        }
    }
    if (p.highlight_rolloff > 0.0f) {
        float ah = p.highlight_rolloff * 0.01f;
        float qh = 1.0f - 0.45f * ah;
        if (u > qh) {
            float inv = 1.0f / std::max(1.0f - qh, 1.0e-6f);
            float x = (u - qh) * inv;
            u = qh + (1.0f - qh) * (x / (1.0f + ah * x));
        }
    }
    float b_out = p.blacks * 0.01f;
    float w_out = p.whites * 0.01f;
    if (p.blacks > 0.0f || p.whites < 100.0f) {
        return b_out + (w_out - b_out) * std::min(u, 1.0f);
    }
    return u;
}

inline void tonal_weights(float y_tone, float sh_end, float hi_start, float feather,
                          float &w_sh, float &w_mid, float &w_hi) {
    float t = std::sqrt(clamp01(y_tone));
    w_sh = 1.0f - smoothstep_f(sh_end - feather, sh_end + feather, t);
    w_hi = smoothstep_f(hi_start - feather, hi_start + feather, t);
    float sum = w_sh + w_hi;
    if (sum > 1.0f) {
        w_sh /= sum;
        w_hi /= sum;
        w_mid = 0.0f;
    } else {
        w_mid = 1.0f - sum;
    }
}

// Applies Tone + Global Color + Tonal Color + Saturation to pre-gamut linear RGB.
// If apply_gamut is true, ends with a single gamut compression + [0,1] clamp.
inline void apply_pixel(float &r, float &g, float &b, const ScanParams &p, bool apply_gamut) {
    if (p.exposure != 0.0f) {
        float gain = std::exp2(p.exposure);
        r *= gain; g *= gain; b *= gain;
    }
    if (p.warmth != 0.0f || p.tint != 0.0f) {
        apply_balance_luma_preserving(r, g, b, p.warmth, p.tint);
    }
    if (has_tone_curve(p)) {
        float y = luma(r, g, b);
        float y0 = std::max(y, 0.0f);
        float y_out = eval_tone_curve(y0, p);
        float b_out = p.blacks * 0.01f;
        float y_net = std::max(y_out - b_out, 0.0f);
        if (y0 > 1.0e-6f) {
            float ratio = y_net / y0;
            float sc = ratio <= 1.5f ? ratio : (1.5f + (ratio - 1.5f) / (1.0f + 0.35f * (ratio - 1.5f)));
            r = y_out + (r - y) * sc;
            g = y_out + (g - y) * sc;
            b = y_out + (b - y) * sc;
        } else {
            r = y_out; g = y_out; b = y_out;
        }
    }
    if (has_tonal_color(p)) {
        float y_tone = luma(r, g, b);
        float w_sh, w_mid, w_hi;
        tonal_weights(y_tone, p.shadow_end, p.highlight_start, p.feather, w_sh, w_mid, w_hi);
        float we = w_sh * p.shadows_warmth + w_mid * p.midtones_warmth + w_hi * p.highlights_warmth;
        float te = w_sh * p.shadows_tint + w_mid * p.midtones_tint + w_hi * p.highlights_tint;
        apply_balance_luma_preserving(r, g, b, we, te);
    }
    if (p.saturation != 100.0f) {
        float y = luma(r, g, b);
        float s = p.saturation * 0.01f;
        r = y + (r - y) * s;
        g = y + (g - y) * s;
        b = y + (b - y) * s;
    }
    if (apply_gamut) {
        gamut_rgb(r, g, b);
    }
}

// Mirror boundary index helper matching optics/Preview.metal reflectEdge.
inline int reflect_index(int i, int n) {
    if (n <= 1) return 0;
    if (i >= 0 && i < n) return i;
    int period = 2 * n;
    int j = i % period;
    if (j < 0) j += period;
    return j < n ? j : period - 1 - j;
}

inline int detail_margin(const ScanParams &p) {
    int pad = 0;
    if (p.chroma_smooth > 0.0f) pad += 6;
    if (p.grain_smooth > 0.0f) pad += 4;
    if (p.sharpen_amount > 0.0f) {
        int r = std::max(1, std::min(16, int(std::ceil(3.0f * p.sharpen_radius))));
        pad += r;
    }
    return pad;
}

// Native-scale detail chain applied on pre-gamut (tone+color-adjusted) linear RGB
// before final display gamut compression. Reflected boundary handling guarantees
// native crops padded by detail_margin(p) match full-frame export pixels exactly.
inline void apply_detail_buffer(float *rgb, int w, int h, const ScanParams &p) {
    if (!has_detail(p) || w <= 0 || h <= 0) return;
    const size_t n = size_t(w) * size_t(h);

    // 1. Chroma smoothing: edge-aware separable smoothing on opponent (Cr, Cb) only.
    if (p.chroma_smooth > 0.0f) {
        const float amt = clamp01(p.chroma_smooth * 0.01f);
        const float sigma = 1.0f + 1.5f * amt;
        const int rad = std::max(1, std::min(6, int(std::ceil(2.5f * sigma))));
        float wts[13];
        for (int k = -rad; k <= rad; ++k) wts[k + rad] = std::exp(-0.5f * (k * k) / (sigma * sigma));
        const float inv_r2 = 1.0f / (2.0f * 0.08f * 0.08f);

        std::vector<float> luma_buf(n), cr(n), cb(n), cr_h(n), cb_h(n);
        for (size_t i = 0; i < n; ++i) {
            float r = rgb[3 * i], g = rgb[3 * i + 1], b = rgb[3 * i + 2];
            float y = luma(r, g, b);
            luma_buf[i] = std::sqrt(clamp01(y));
            cr[i] = r - y;
            cb[i] = b - y;
        }
        // Horizontal pass
        for (int y = 0; y < h; ++y) {
            const int row = y * w;
            for (int x = 0; x < w; ++x) {
                float lc = luma_buf[row + x];
                float scr = 0.0f, scb = 0.0f, sw = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    int xx = reflect_index(x + k, w);
                    float dl = luma_buf[row + xx] - lc;
                    float wt = wts[k + rad] * std::exp(-dl * dl * inv_r2);
                    scr += wt * cr[row + xx];
                    scb += wt * cb[row + xx];
                    sw += wt;
                }
                float inv = sw > 1.0e-12f ? 1.0f / sw : 1.0f;
                cr_h[row + x] = scr * inv;
                cb_h[row + x] = scb * inv;
            }
        }
        // Vertical pass & blend
        for (int y = 0; y < h; ++y) {
            const int row = y * w;
            for (int x = 0; x < w; ++x) {
                float lc = luma_buf[row + x];
                float scr = 0.0f, scb = 0.0f, sw = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    int yy = reflect_index(y + k, h);
                    int idx = yy * w + x;
                    float dl = luma_buf[idx] - lc;
                    float wt = wts[k + rad] * std::exp(-dl * dl * inv_r2);
                    scr += wt * cr_h[idx];
                    scb += wt * cb_h[idx];
                    sw += wt;
                }
                float inv = sw > 1.0e-12f ? 1.0f / sw : 1.0f;
                float ncr = cr[row + x] + amt * (scr * inv - cr[row + x]);
                float ncb = cb[row + x] + amt * (scb * inv - cb[row + x]);
                size_t i = size_t(row + x);
                float y_orig = luma(rgb[3 * i], rgb[3 * i + 1], rgb[3 * i + 2]);
                float nr = y_orig + ncr;
                float nb = y_orig + ncb;
                float ng = (y_orig - kWR * nr - kWB * nb) / kWG;
                rgb[3 * i] = nr;
                rgb[3 * i + 1] = ng;
                rgb[3 * i + 2] = nb;
            }
        }
    }

    // 2. Grain smoothing: edge-preserving separable bilateral filter on perceptual luminance.
    if (p.grain_smooth > 0.0f) {
        const float amt = clamp01(p.grain_smooth * 0.01f);
        const int rad = 3;
        const float sigma_s = 1.25f;
        const float sigma_r = 0.025f + 0.085f * amt;
        const float inv_r2 = 1.0f / (2.0f * sigma_r * sigma_r);
        float wts[7];
        for (int k = -rad; k <= rad; ++k) wts[k + rad] = std::exp(-0.5f * (k * k) / (sigma_s * sigma_s));

        std::vector<float> y_lin(n), y_per(n), y_h(n);
        for (size_t i = 0; i < n; ++i) {
            float y = std::max(luma(rgb[3 * i], rgb[3 * i + 1], rgb[3 * i + 2]), 0.0f);
            y_lin[i] = y;
            y_per[i] = std::sqrt(y);
        }
        for (int y = 0; y < h; ++y) {
            int row = y * w;
            for (int x = 0; x < w; ++x) {
                float c = y_per[row + x];
                float acc = 0.0f, sw = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    int xx = reflect_index(x + k, w);
                    float v = y_per[row + xx];
                    float d = v - c;
                    float wt = wts[k + rad] * std::exp(-d * d * inv_r2);
                    acc += wt * v;
                    sw += wt;
                }
                y_h[row + x] = sw > 1.0e-12f ? acc / sw : c;
            }
        }
        for (int y = 0; y < h; ++y) {
            int row = y * w;
            for (int x = 0; x < w; ++x) {
                float c = y_per[row + x];
                float acc = 0.0f, sw = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    int yy = reflect_index(y + k, h);
                    float v = y_h[yy * w + x];
                    float d = y_per[yy * w + x] - c;
                    float wt = wts[k + rad] * std::exp(-d * d * inv_r2);
                    acc += wt * v;
                    sw += wt;
                }
                float smooth_p = sw > 1.0e-12f ? acc / sw : c;
                float blended_p = c + amt * (smooth_p - c);
                float y_new = blended_p * blended_p;
                size_t i = size_t(row + x);
                float y_old = y_lin[i];
                if (y_old > 1.0e-6f) {
                    float sc = std::clamp(y_new / y_old, 0.25f, 4.0f);
                    rgb[3 * i] *= sc;
                    rgb[3 * i + 1] *= sc;
                    rgb[3 * i + 2] *= sc;
                } else {
                    float d = y_new - y_old;
                    rgb[3 * i] += d; rgb[3 * i + 1] += d; rgb[3 * i + 2] += d;
                }
            }
        }
    }

    // 3. Edge sharpening: thresholded halo-controlled unsharp mask on perceptual luminance.
    if (p.sharpen_amount > 0.0f) {
        const float amt = clamp01(p.sharpen_amount * 0.01f) * 1.35f;
        const float sigma = std::clamp(p.sharpen_radius, 0.4f, 4.0f);
        const float thresh = std::clamp(p.sharpen_threshold, 0.0f, 0.25f);
        const int rad = std::max(1, std::min(16, int(std::ceil(3.0f * sigma))));
        std::vector<float> wts(size_t(2 * rad + 1));
        float wsum = 0.0f;
        for (int k = -rad; k <= rad; ++k) {
            float wt = std::exp(-0.5f * (k * k) / (sigma * sigma));
            wts[size_t(k + rad)] = wt;
            wsum += wt;
        }
        for (float &wt : wts) wt /= wsum;

        std::vector<float> y_lin(n), y_per(n), y_h(n);
        for (size_t i = 0; i < n; ++i) {
            float y = std::max(luma(rgb[3 * i], rgb[3 * i + 1], rgb[3 * i + 2]), 0.0f);
            y_lin[i] = y;
            y_per[i] = std::sqrt(y);
        }
        for (int y = 0; y < h; ++y) {
            int row = y * w;
            for (int x = 0; x < w; ++x) {
                float acc = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    acc += wts[size_t(k + rad)] * y_per[row + reflect_index(x + k, w)];
                }
                y_h[row + x] = acc;
            }
        }
        for (int y = 0; y < h; ++y) {
            int row = y * w;
            for (int x = 0; x < w; ++x) {
                float blur = 0.0f;
                for (int k = -rad; k <= rad; ++k) {
                    blur += wts[size_t(k + rad)] * y_h[reflect_index(y + k, h) * w + x];
                }
                size_t i = size_t(row + x);
                float yp = y_per[i];
                float diff = yp - blur;
                float ad = std::fabs(diff);
                if (ad > thresh) {
                    float signed_d = (diff > 0.0f ? 1.0f : -1.0f) * (ad - thresh);
                    // Soft halo limiter avoids harsh bright/dark ringing on hard edges.
                    float delta = amt * signed_d / (1.0f + 4.0f * std::fabs(amt * signed_d));
                    float np = std::max(0.0f, yp + delta);
                    float y_new = np * np;
                    float y_old = y_lin[i];
                    if (y_old > 1.0e-6f) {
                        float sc = std::clamp(y_new / y_old, 0.35f, 2.8f);
                        rgb[3 * i] *= sc;
                        rgb[3 * i + 1] *= sc;
                        rgb[3 * i + 2] *= sc;
                    } else {
                        float d = y_new - y_old;
                        rgb[3 * i] += d; rgb[3 * i + 1] += d; rgb[3 * i + 2] += d;
                    }
                }
            }
        }
    }
}

// Pre-gamut LUT finish matching fast_kernel.cpp::fc_finish exactly, but stopping
// before gamut compression so the Scan transform receives true unclipped float RGB.
inline float curve_lut(float x, int c, const float *table) {
    float p = std::clamp(x + 3.0f, 0.0f, 7.0f) * (16384.0f / 7.0f);
    int i = std::min(int(p), 16383);
    const float *row = table + c * 16385 + i;
    return row[0] + (row[1] - row[0]) * (p - i);
}

inline Quad tri_lut(const Quad *cells, int n, float x, float y, float z) {
    float fx = clamp01(x) * (n - 1);
    float fy = clamp01(y) * (n - 1);
    float fz = clamp01(z) * (n - 1);
    int ix = std::min(int(fx), n - 2);
    int iy = std::min(int(fy), n - 2);
    int iz = std::min(int(fz), n - 2);
    fx -= ix; fy -= iy; fz -= iz;
    const Quad *v = cells + (ix * n + iy) * n + iz;
    const Quad *u = v + n * n;
    Quad out{};
    for (int c = 0; c < 3; ++c) {
        float c00 = v[0][c] + (v[1][c] - v[0][c]) * fz;
        float c01 = v[n][c] + (v[n + 1][c] - v[n][c]) * fz;
        float c10 = u[0][c] + (u[1][c] - u[0][c]) * fz;
        float c11 = u[n][c] + (u[n + 1][c] - u[n][c]) * fz;
        float c0 = c00 + (c01 - c00) * fy;
        float c1 = c10 + (c11 - c10) * fy;
        out[c] = c0 + (c1 - c0) * fx;
    }
    return out;
}

inline void finish_pregamut_range(size_t begin, size_t end, float *rgb,
                                  const float *inv_film, int lamp_n, const Quad *lamp,
                                  float paper_ev, const float *paper, const float *inv_paper,
                                  int view_n, const Quad *view, const float *matrix) {
    for (size_t i = begin; i < end; ++i) {
        float *px = rgb + 3 * i;
        float a = px[0] * inv_film[0];
        float b = px[1] * inv_film[1];
        float c = px[2] * inv_film[2];
        if (lamp_n) {
            Quad e = tri_lut(lamp, lamp_n, a, b, c);
            a = curve_lut(e[0] + paper_ev, 0, paper) * inv_paper[0];
            b = curve_lut(e[1] + paper_ev, 1, paper) * inv_paper[1];
            c = curve_lut(e[2] + paper_ev, 2, paper) * inv_paper[2];
        }
        Quad logxyz = tri_lut(view, view_n, a, b, c);
        float x = std::exp2(logxyz[0]);
        float y = std::exp2(logxyz[1]);
        float z = std::exp2(logxyz[2]);
        px[0] = x * matrix[0] + y * matrix[3] + z * matrix[6];
        px[1] = x * matrix[1] + y * matrix[4] + z * matrix[7];
        px[2] = x * matrix[2] + y * matrix[5] + z * matrix[8];
    }
}

} // namespace fcscan
