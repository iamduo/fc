// Shared pure-C++17 implementation of frozen 15D single-RAW highlight recovery
// (Mac Python/ctypes + iPad LibRaw/Swift). Zero external ML or vision dependencies.
#pragma once

#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <numeric>
#include <thread>
#include <vector>

#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace fc15d {

namespace detail {

template <typename F>
inline void parallel_for(int n, int grain, F &&fn) {
    if (n <= 0) return;
    int workers = std::min(10, std::max(1, n / std::max(1, grain)));
    if (workers <= 1) {
        fn(0, n);
        return;
    }
#ifdef __APPLE__
    auto task = [&](size_t i) {
        int b = int(int64_t(i) * n / workers);
        int e = int(int64_t(i + 1) * n / workers);
        if (b < e) fn(b, e);
    };
    dispatch_apply_f(size_t(workers), DISPATCH_APPLY_AUTO, &task,
                     [](void *ctx, size_t i) { (*static_cast<decltype(task) *>(ctx))(i); });
#else
    std::vector<std::thread> threads;
    threads.reserve(size_t(workers - 1));
    for (int i = 1; i < workers; ++i) {
        int b = int(int64_t(i) * n / workers);
        int e = int(int64_t(i + 1) * n / workers);
        if (b < e) threads.emplace_back([&, b, e]() { fn(b, e); });
    }
    fn(0, n / workers);
    for (auto &t : threads) t.join();
#endif
}

inline float clampf(float x, float lo, float hi) {
    return x < lo ? lo : (x > hi ? hi : x);
}

inline float log2_1e4(float x) {
    return std::log2(x > 1.e-4f ? x : 1.e-4f);
}

inline float log2_3e5(float x) {
    return std::log2(x > 3.e-5f ? x : 3.e-5f);
}

inline float log2_5e4(float x) {
    return std::log2(x > 5.e-4f ? x : 5.e-4f);
}

inline float lightblend(float prior, float cand, float amount) {
    float v = std::exp2(prior) * (1.f - amount) + std::exp2(cand) * amount;
    return log2_5e4(v);
}

inline int reflect_index(int i, int n) {
    // OpenCV BORDER_REFLECT: fedcba|abcdefgh|hgfedcb
    if (n <= 1) return 0;
    while (i < 0 || i >= n) {
        if (i < 0) i = -i - 1;
        if (i >= n) i = 2 * n - 1 - i;
    }
    return i;
}

inline int reflect101_index(int i, int n) {
    // OpenCV BORDER_REFLECT_101: gfedcb|abcdefgh|gfedcba
    if (n <= 1) return 0;
    while (i < 0 || i >= n) {
        if (i < 0) i = -i;
        if (i >= n) i = 2 * n - 2 - i;
    }
    return i;
}

// Separable 2D box filter matching cv2.boxFilter(..., normalize=True, borderType=BORDER_REFLECT)
// including OpenCV's anchor = ksize/2 for both odd and even kernels.
inline void box_filter_plane(const float *src, float *dst, int h, int w, int ksize,
                             std::vector<float> &tmp) {
    if (h <= 0 || w <= 0) return;
    tmp.resize(size_t(h) * size_t(w));
    const int left = ksize / 2;
    const int right = ksize - 1 - left;
    const double inv_k = 1.0 / double(ksize);

    // Horizontal pass
    parallel_for(h, 32, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            const float *row = src + size_t(y) * w;
            float *out = tmp.data() + size_t(y) * w;
            double acc = 0.0;
            for (int dx = -left; dx <= right; ++dx) acc += row[reflect_index(dx, w)];
            out[0] = float(acc * inv_k);
            for (int x = 1; x < w; ++x) {
                int add_i = x + right;
                int rem_i = x - 1 - left;
                acc += double(row[add_i < w ? add_i : reflect_index(add_i, w)]) -
                       double(row[rem_i >= 0 ? rem_i : reflect_index(rem_i, w)]);
                out[x] = float(acc * inv_k);
            }
        }
    });

    // Vertical pass
    parallel_for(w, 64, [&](int x0, int x1) {
        std::vector<double> acc(size_t(x1 - x0), 0.0);
        const int span = x1 - x0;
        for (int dy = -left; dy <= right; ++dy) {
            const float *row = tmp.data() + size_t(reflect_index(dy, h)) * w + x0;
            for (int dx = 0; dx < span; ++dx) acc[dx] += row[dx];
        }
        float *out0 = dst + x0;
        for (int dx = 0; dx < span; ++dx) out0[dx] = float(acc[dx] * inv_k);
        for (int y = 1; y < h; ++y) {
            int add_y = y + right;
            int rem_y = y - 1 - left;
            const float *r_add = tmp.data() + size_t(add_y < h ? add_y : reflect_index(add_y, h)) * w + x0;
            const float *r_rem = tmp.data() + size_t(rem_y >= 0 ? rem_y : reflect_index(rem_y, h)) * w + x0;
            float *out = dst + size_t(y) * w + x0;
            for (int dx = 0; dx < span; ++dx) {
                acc[dx] += double(r_add[dx]) - double(r_rem[dx]);
                out[dx] = float(acc[dx] * inv_k);
            }
        }
    });
}

// 4x4 erosion matching cv2.erode(dd, np.ones((4,4), 'u1')) (anchor=(2,2), BORDER_CONSTANT=+inf)
inline void erode_4x4(const float *src, float *dst, int h, int w, std::vector<float> &tmp) {
    tmp.resize(size_t(h) * w);
    const float INF = std::numeric_limits<float>::infinity();
    parallel_for(h, 64, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            const float *row = src + size_t(y) * w;
            float *out = tmp.data() + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                float m = INF;
                for (int dx = -2; dx <= 1; ++dx) {
                    int xi = x + dx;
                    if (xi >= 0 && xi < w && row[xi] < m) m = row[xi];
                }
                out[x] = m;
            }
        }
    });
    parallel_for(h, 64, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            float *out = dst + size_t(y) * w;
            for (int x = 0; x < w; ++x) {
                float m = INF;
                for (int dy = -2; dy <= 1; ++dy) {
                    int yi = y + dy;
                    if (yi >= 0 && yi < h) {
                        float v = tmp[size_t(yi) * w + x];
                        if (v < m) m = v;
                    }
                }
                out[x] = m;
            }
        }
    });
}

// OpenCV cv2.distanceTransform(u8, DIST_L2, 5): exact 2-pass 5x5 chamfer in 16.16 fixed point.
inline void dist_l2_mask5(const uint8_t *mask, float *dst, int h, int w, float clip_max = 0.f) {
    constexpr int32_t A = 65536;   // 1.0
    constexpr int32_t B = 91750;   // 1.399993896484375
    constexpr int32_t C = 143976;  // 2.1968994140625
    constexpr int32_t INF = 0x3fffffff;
    const int pw = w + 4;
    const int ph = h + 4;
    std::vector<int32_t> buf(size_t(ph) * pw, INF);

    // Forward pass (top-left -> bottom-right)
    for (int y = 0; y < h; ++y) {
        const uint8_t *m = mask + size_t(y) * w;
        int32_t *d = buf.data() + size_t(y + 2) * pw + 2;
        const int32_t *dm1 = d - pw;
        const int32_t *dm2 = d - 2 * pw;
        for (int x = 0; x < w; ++x) {
            if (!m[x]) {
                d[x] = 0;
            } else {
                int32_t t = d[x - 1] + A;
                int32_t v;
                v = dm1[x] + A; if (v < t) t = v;
                v = dm1[x - 1] + B; if (v < t) t = v;
                v = dm1[x + 1] + B; if (v < t) t = v;
                v = dm1[x - 2] + C; if (v < t) t = v;
                v = dm1[x + 2] + C; if (v < t) t = v;
                v = dm2[x - 1] + C; if (v < t) t = v;
                v = dm2[x + 1] + C; if (v < t) t = v;
                d[x] = t;
            }
        }
    }

    // Backward pass (bottom-right -> top-left)
    constexpr float SCALE = 1.f / 65536.f;
    for (int y = h - 1; y >= 0; --y) {
        int32_t *d = buf.data() + size_t(y + 2) * pw + 2;
        const int32_t *dp1 = d + pw;
        const int32_t *dp2 = d + 2 * pw;
        float *out = dst + size_t(y) * w;
        for (int x = w - 1; x >= 0; --x) {
            int32_t t = d[x];
            if (t > A) {
                int32_t v;
                v = d[x + 1] + A; if (v < t) t = v;
                v = dp1[x] + A; if (v < t) t = v;
                v = dp1[x - 1] + B; if (v < t) t = v;
                v = dp1[x + 1] + B; if (v < t) t = v;
                v = dp1[x - 2] + C; if (v < t) t = v;
                v = dp1[x + 2] + C; if (v < t) t = v;
                v = dp2[x - 1] + C; if (v < t) t = v;
                v = dp2[x + 1] + C; if (v < t) t = v;
                d[x] = t;
            }
            float f = (t >= INF) ? 0.f : float(t) * SCALE;
            if (clip_max > 0.f && f > clip_max) f = clip_max;
            out[x] = f;
        }
    }
}

// Exact 2D Euclidean Distance Transform with nearest feature pixel (ny, nx)
// using Felzenszwalb & Huttenlocher's O(N) 2-pass lower-envelope parabola algorithm.
// Feature pixels have `is_feature[i] != 0` (distance 0); computes distance & nearest feature for all pixels.
inline void exact_edt_2d(const uint8_t *is_feature, int h, int w,
                         float *out_dist, int32_t *out_ny, int32_t *out_nx) {
    const float INF = 1e20f;
    std::vector<float> col_d2(size_t(h) * w, INF);
    std::vector<int32_t> col_ny(size_t(h) * w, -1);

    // Pass 1: 1D exact nearest feature along each column (y)
    parallel_for(w, 64, [&](int x0, int x1) {
        for (int x = x0; x < x1; ++x) {
            int last = -1;
            for (int y = 0; y < h; ++y) {
                if (is_feature[size_t(y) * w + x]) last = y;
                if (last >= 0) {
                    float dy = float(y - last);
                    col_d2[size_t(y) * w + x] = dy * dy;
                    col_ny[size_t(y) * w + x] = last;
                }
            }
            last = -1;
            for (int y = h - 1; y >= 0; --y) {
                if (is_feature[size_t(y) * w + x]) last = y;
                if (last >= 0) {
                    float dy = float(last - y);
                    float d2 = dy * dy;
                    size_t idx = size_t(y) * w + x;
                    if (d2 < col_d2[idx]) {
                        col_d2[idx] = d2;
                        col_ny[idx] = last;
                    }
                }
            }
        }
    });

    // Pass 2: 1D lower envelope of parabolas along each row (x)
    parallel_for(h, 32, [&](int y0, int y1) {
        std::vector<int> v(size_t(w) + 1);
        std::vector<float> z(size_t(w) + 2);
        for (int y = y0; y < y1; ++y) {
            const float *f = col_d2.data() + size_t(y) * w;
            const int32_t *ny_row = col_ny.data() + size_t(y) * w;
            int k = -1;
            for (int q = 0; q < w; ++q) {
                if (f[q] >= INF * 0.5f) continue;
                while (k >= 0) {
                    int p = v[k];
                    float s = ((f[q] + float(q) * float(q)) - (f[p] + float(p) * float(p))) /
                              (2.f * float(q - p));
                    if (s <= z[k]) {
                        --k;
                    } else {
                        z[k + 1] = s;
                        break;
                    }
                }
                if (k < 0) z[0] = -INF;
                ++k;
                v[k] = q;
                z[k + 1] = INF;
            }
            float *od = out_dist ? (out_dist + size_t(y) * w) : nullptr;
            int32_t *ony = out_ny ? (out_ny + size_t(y) * w) : nullptr;
            int32_t *onx = out_nx ? (out_nx + size_t(y) * w) : nullptr;
            if (k < 0) {
                for (int q = 0; q < w; ++q) {
                    if (od) od[q] = 0.f;
                    if (ony) ony[q] = 0;
                    if (onx) onx[q] = 0;
                }
                continue;
            }
            int idx_env = 0;
            for (int q = 0; q < w; ++q) {
                while (z[idx_env + 1] < float(q)) ++idx_env;
                int best_x = v[idx_env];
                float dx = float(q - best_x);
                if (od) od[q] = std::sqrt(dx * dx + f[best_x]);
                if (ony) ony[q] = ny_row[best_x];
                if (onx) onx[q] = best_x;
            }
        }
    });
}

struct CompStats {
    int num = 1;  // includes background 0
    std::vector<int32_t> labels;
    std::vector<int32_t> left, top, width, height, area;
    std::vector<double> cx, cy;
};

// 8-connected components matching cv2.connectedComponentsWithStats(..., 8)
inline CompStats connected_components_8(const uint8_t *mask, int h, int w) {
    CompStats st;
    const size_t n = size_t(h) * w;
    st.labels.assign(n, 0);
    st.left.push_back(0);
    st.top.push_back(0);
    st.width.push_back(w);
    st.height.push_back(h);
    st.area.push_back(0);
    st.cx.push_back(0.0);
    st.cy.push_back(0.0);

    std::vector<int32_t> stack;
    stack.reserve(1024);
    int32_t bg_area = 0;
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            size_t pos = size_t(y) * w + x;
            if (!mask[pos]) {
                ++bg_area;
                continue;
            }
            if (st.labels[pos] != 0) continue;
            int32_t id = st.num++;
            int min_x = x, max_x = x, min_y = y, max_y = y, cnt = 0;
            double sx = 0.0, sy = 0.0;
            st.labels[pos] = id;
            stack.push_back(int32_t(pos));
            while (!stack.empty()) {
                int32_t cur = stack.back();
                stack.pop_back();
                int cy_i = cur / w;
                int cx_i = cur - cy_i * w;
                ++cnt;
                sx += double(cx_i);
                sy += double(cy_i);
                if (cx_i < min_x) min_x = cx_i;
                if (cx_i > max_x) max_x = cx_i;
                if (cy_i < min_y) min_y = cy_i;
                if (cy_i > max_y) max_y = cy_i;
                int ylo = cy_i > 0 ? cy_i - 1 : 0;
                int yhi = cy_i + 1 < h ? cy_i + 1 : h - 1;
                int xlo = cx_i > 0 ? cx_i - 1 : 0;
                int xhi = cx_i + 1 < w ? cx_i + 1 : w - 1;
                for (int ny = ylo; ny <= yhi; ++ny) {
                    size_t row_off = size_t(ny) * w;
                    for (int nx = xlo; nx <= xhi; ++nx) {
                        size_t np = row_off + nx;
                        if (mask[np] && st.labels[np] == 0) {
                            st.labels[np] = id;
                            stack.push_back(int32_t(np));
                        }
                    }
                }
            }
            st.left.push_back(min_x);
            st.top.push_back(min_y);
            st.width.push_back(max_x - min_x + 1);
            st.height.push_back(max_y - min_y + 1);
            st.area.push_back(cnt);
            st.cx.push_back(sx / double(cnt));
            st.cy.push_back(sy / double(cnt));
        }
    }
    st.area[0] = bg_area;
    return st;
}

inline double percentile_linear(std::vector<float> &vals, double q_0_to_1) {
    if (vals.empty()) return 0.0;
    double pos = q_0_to_1 * double(vals.size() - 1);
    size_t lo = size_t(std::floor(pos));
    size_t hi = size_t(std::ceil(pos));
    std::nth_element(vals.begin(), vals.begin() + lo, vals.end());
    double vlo = vals[lo];
    if (hi == lo) return vlo;
    auto it = std::min_element(vals.begin() + lo + 1, vals.end());
    double vhi = *it;
    return vlo + (vhi - vlo) * (pos - double(lo));
}

// Fast static 2D KD-tree for exact k-NN queries (k <= 48)
struct KDTree2D {
    struct Point {
        float y, x, r, bright;
    };
    struct Node {
        int32_t left = -1, right = -1;
        int32_t start = 0, end = 0;
        uint8_t axis = 0;
        float split = 0.f;
    };
    std::vector<Point> pts;
    std::vector<Node> nodes;

    void build(std::vector<Point> &&in) {
        pts = std::move(in);
        nodes.clear();
        if (pts.empty()) return;
        nodes.reserve(pts.size() / 8 + 16);
        build_rec(0, int32_t(pts.size()), 0);
    }

    int32_t build_rec(int32_t s, int32_t e, int depth) {
        int32_t id = int32_t(nodes.size());
        nodes.push_back({});
        if (e - s <= 16) {
            nodes[id].start = s;
            nodes[id].end = e;
            return id;
        }
        uint8_t axis = uint8_t(depth & 1);
        int32_t mid = s + (e - s) / 2;
        std::nth_element(pts.begin() + s, pts.begin() + mid, pts.begin() + e,
                         [axis](const Point &a, const Point &b) {
                             return axis == 0 ? (a.y < b.y) : (a.x < b.x);
                         });
        float split = axis == 0 ? pts[mid].y : pts[mid].x;
        int32_t l = build_rec(s, mid, depth + 1);
        int32_t r = build_rec(mid, e, depth + 1);
        nodes[id].axis = axis;
        nodes[id].split = split;
        nodes[id].left = l;
        nodes[id].right = r;
        return id;
    }

    struct Neighbor {
        float d2;
        int32_t idx;
    };

    void query_knn(float qy, float qx, int k, std::vector<Neighbor> &heap) const {
        heap.clear();
        if (nodes.empty() || k <= 0) return;
        auto cmp = [](const Neighbor &a, const Neighbor &b) { return a.d2 < b.d2; };
        int32_t stack[64];
        int sp = 0;
        stack[sp++] = 0;
        while (sp > 0) {
            const Node &nd = nodes[stack[--sp]];
            if (nd.left < 0) {
                for (int32_t i = nd.start; i < nd.end; ++i) {
                    float dy = pts[i].y - qy;
                    float dx = pts[i].x - qx;
                    float d2 = dy * dy + dx * dx;
                    if (int(heap.size()) < k) {
                        heap.push_back({d2, i});
                        if (int(heap.size()) == k) std::make_heap(heap.begin(), heap.end(), cmp);
                    } else if (d2 < heap.front().d2) {
                        std::pop_heap(heap.begin(), heap.end(), cmp);
                        heap.back() = {d2, i};
                        std::push_heap(heap.begin(), heap.end(), cmp);
                    }
                }
            } else {
                float diff = (nd.axis == 0 ? qy : qx) - nd.split;
                int32_t near_c = diff <= 0.f ? nd.left : nd.right;
                int32_t far_c = diff <= 0.f ? nd.right : nd.left;
                float diff2 = diff * diff;
                if (int(heap.size()) < k || diff2 < heap.front().d2) {
                    if (sp < 63) stack[sp++] = far_c;
                }
                if (sp < 63) stack[sp++] = near_c;
            }
        }
    }
};

// Binary model structures matching research/pack_15d.py
struct HgbNode {
    int16_t feat;
    uint16_t left;
    uint16_t right;
    uint16_t missing_left;
    double val;
};
static_assert(sizeof(HgbNode) == 16, "HgbNode layout mismatch");

struct HgbModel {
    uint32_t n_features = 0;
    uint32_t n_trees = 0;
    double baseline = 0.0;
    std::vector<uint32_t> tree_offsets;
    std::vector<HgbNode> nodes;

    inline double predict_row(const float *x) const {
        double sum = baseline;
        for (uint32_t t = 0; t < n_trees; ++t) {
            const HgbNode *tree = nodes.data() + tree_offsets[t];
            uint32_t idx = 0;
            while (tree[idx].feat >= 0) {
                float v = x[tree[idx].feat];
                if (std::isnan(v)) {
                    idx = tree[idx].missing_left ? tree[idx].left : tree[idx].right;
                } else {
                    idx = (double(v) <= tree[idx].val) ? tree[idx].left : tree[idx].right;
                }
            }
            sum += tree[idx].val;
        }
        return sum;
    }
};

struct EtNode {
    int16_t feat;
    uint16_t left;
    uint16_t right;
    uint16_t pad;
    float val;
};
static_assert(sizeof(EtNode) == 12, "EtNode layout mismatch");

struct EtModel {
    uint32_t n_features = 0;
    uint32_t n_outputs = 1;
    uint32_t n_trees = 0;
    std::vector<uint32_t> tree_offsets;
    std::vector<EtNode> nodes;
    std::vector<uint32_t> leaf_offsets;
    std::vector<float> leaf_values;

    inline double predict_scalar(const float *x) const {
        double sum = 0.0;
        for (uint32_t t = 0; t < n_trees; ++t) {
            const EtNode *tree = nodes.data() + tree_offsets[t];
            uint32_t idx = 0;
            while (tree[idx].feat >= 0) {
                float v = x[tree[idx].feat];
                idx = (v <= tree[idx].val) ? tree[idx].left : tree[idx].right;
            }
            sum += double(tree[idx].val);
        }
        return sum / double(n_trees);
    }

    inline void predict_rgb(const float *x, float out[3]) const {
        double s0 = 0.0, s1 = 0.0, s2 = 0.0;
        for (uint32_t t = 0; t < n_trees; ++t) {
            const EtNode *tree = nodes.data() + tree_offsets[t];
            uint32_t idx = 0;
            while (tree[idx].feat >= 0) {
                float v = x[tree[idx].feat];
                idx = (v <= tree[idx].val) ? tree[idx].left : tree[idx].right;
            }
            const float *lv = leaf_values.data() + size_t(leaf_offsets[t] + tree[idx].left) * 3;
            s0 += double(lv[0]);
            s1 += double(lv[1]);
            s2 += double(lv[2]);
        }
        double inv = 1.0 / double(n_trees);
        out[0] = float(s0 * inv);
        out[1] = float(s1 * inv);
        out[2] = float(s2 * inv);
    }
};

struct RidgeModel {
    uint32_t n_features = 0;
    uint32_t n_outputs = 3;
    std::vector<double> mean;
    std::vector<double> scale;
    std::vector<double> coef;      // n_outputs * n_features
    std::vector<double> intercept; // n_outputs

    inline void predict_rgb(const float *x, float out[3]) const {
        for (uint32_t o = 0; o < 3; ++o) {
            double acc = intercept[o];
            const double *c = coef.data() + size_t(o) * n_features;
            for (uint32_t j = 0; j < n_features; ++j) {
                double z = (double(x[j]) - mean[j]) / scale[j];
                acc += c[j] * z;
            }
            out[o] = float(acc);
        }
    }
};

enum HgbId : int {
    H_F14_SMALL_0 = 0, H_F14_SMALL_1 = 1,
    H_F14_CTX_0 = 2,   H_F14_CTX_1 = 3,
    H_F14_RICH_0 = 4,  H_F14_RICH_1 = 5,
    H_OLD_0 = 6,       H_OLD_1 = 7,
    H_PRE_SHAPE_0 = 8, H_PRE_SHAPE_1 = 9,
    H_PRE_NEAR_0 = 10, H_PRE_NEAR_1 = 11,
    H_PRE_BROAD_0 = 12, H_PRE_BROAD_1 = 13,
    H_PRE_POWER_0 = 14, H_PRE_POWER_1 = 15,
    H_PRE_ADAPT_0 = 16, H_PRE_ADAPT_1 = 17,
    H_PRE_RATIO_0 = 18, H_PRE_RATIO_1 = 19,
    H_PHYS_CELL_0 = 20, H_PHYS_CELL_1 = 21,
    H_PHYS_CTX_0 = 22,  H_PHYS_CTX_1 = 23,
    H_SIGN_CAL_0 = 24,  H_SIGN_CAL_1 = 25,
    H_SIGN_NOPT_0 = 26, H_SIGN_NOPT_1 = 27,
    H_SIGN_NRAT_0 = 28, H_SIGN_NRAT_1 = 29,
    H_B_RESID_0 = 30,   H_B_RESID_1 = 31,
    H_B_CAP_0 = 32,     H_B_CAP_1 = 33,
    H_COUNT = 34
};

enum EtId : int {
    E_PRE_SLOPE_0 = 0, E_PRE_SLOPE_1 = 1,
    E_PHYS_TREE_0 = 2, E_PHYS_TREE_1 = 3,
    E_B_FOREST_0 = 4,  E_B_FOREST_1 = 5,
    E_D_NATIVE = 6,
    E_COUNT = 7
};

inline bool read_exact(std::ifstream &in, void *dst, size_t nbytes) {
    in.read(static_cast<char *>(dst), std::streamsize(nbytes));
    return bool(in);
}

inline double ev100(double aperture, double seconds, double iso) {
    if (!(aperture > 0.0) || !(seconds > 0.0) || !(iso > 0.0) ||
        !std::isfinite(aperture) || !std::isfinite(seconds) || !std::isfinite(iso)) {
        return std::numeric_limits<double>::quiet_NaN();
    }
    return std::log2((aperture * aperture / seconds) * (100.0 / iso));
}

inline float ev_weight(double ev, double center) {
    if (!std::isfinite(ev)) return 0.f;
    double x = std::clamp((center + 2.0 - ev) / 4.0, 0.0, 1.0);
    return float(x * x * (3.0 - 2.0 * x));
}

inline float smoothstep(float edge0, float edge1, float x) {
    float t = clampf((x - edge0) / (edge1 - edge0), 0.f, 1.f);
    return t * t * (3.f - 2.f * t);
}

// Compute 5 component descriptors + depth ratio on an HxW binary mask
inline void grouping_features(const uint8_t *mask, int H, int W,
                              const int32_t *idx_y, const int32_t *idx_x,
                              const std::vector<int32_t> &rows,
                              float *out_6, int stride_6) {
    CompStats cs = connected_components_8(mask, H, W);
    std::vector<float> d(size_t(H) * W);
    dist_l2_mask5(mask, d.data(), H, W, 400.f);
    std::vector<float> peak(size_t(cs.num), 0.f);
    for (size_t i = 0; i < size_t(H) * W; ++i) {
        int32_t lbl = cs.labels[i];
        if (d[i] > peak[lbl]) peak[lbl] = d[i];
    }
    for (int32_t r : rows) {
        size_t pos = size_t(idx_y[r]) * W + idx_x[r];
        int32_t lbl = cs.labels[pos];
        float *o = out_6 + size_t(r) * stride_6;
        if (lbl == 0) {
            o[0] = o[1] = o[2] = o[3] = o[4] = 0.f;
        } else {
            float cnt = float(std::max(1, cs.area[lbl]));
            float ww = float(cs.width[lbl]);
            float hh = float(cs.height[lbl]);
            float mn = std::min(ww, hh);
            float mx = std::max(1.f, std::max(ww, hh));
            o[0] = std::log2(cnt);
            o[1] = std::log2(1.f + mn);
            o[2] = mn / mx;
            o[3] = cnt / std::max(1.f, ww * hh);
            o[4] = std::log2(1.f + peak[lbl]);
        }
        float pk = std::max(1.f, peak[lbl]);
        o[5] = d[pos] / pk;
    }
}

// Pool 4x4 block (4H x 4W -> H x W) using exact area average matching cv2.resize(..., INTER_AREA)
inline void pool4x4(const float *src, float *dst, int H, int W) {
    const int W4 = 4 * W;
    parallel_for(H, 32, [&](int y0, int y1) {
        for (int y = y0; y < y1; ++y) {
            float *out = dst + size_t(y) * W;
            for (int x = 0; x < W; ++x) {
                float sum = 0.f;
                for (int dy = 0; dy < 4; ++dy) {
                    const float *row = src + size_t(4 * y + dy) * W4 + 4 * x;
                    sum += row[0] + row[1] + row[2] + row[3];
                }
                out[x] = sum * (1.f / 16.f);
            }
        }
    });
}

} // namespace detail

struct Model {
    float f14_priors[24]{};
    float signs_pat[24]{};
    std::array<detail::HgbModel, detail::H_COUNT> hgb;
    std::array<detail::EtModel, detail::E_COUNT> et;
    detail::RidgeModel ridge;
    bool valid = false;

    bool load(const char *path) {
        valid = false;
        std::ifstream in(path, std::ios::binary);
        if (!in) return false;
        char magic[8]{};
        if (!detail::read_exact(in, magic, 8) || std::memcmp(magic, "FC15D\0\0\1", 8) != 0) return false;
        uint32_t hdr[7]{};
        if (!detail::read_exact(in, hdr, sizeof(hdr))) return false;
        if (hdr[0] != 1 || hdr[1] != detail::H_COUNT || hdr[2] != detail::E_COUNT || hdr[3] != 1) return false;
        if (!detail::read_exact(in, f14_priors, sizeof(f14_priors))) return false;
        if (!detail::read_exact(in, signs_pat, sizeof(signs_pat))) return false;

        for (int i = 0; i < detail::H_COUNT; ++i) {
            auto &m = hgb[i];
            uint32_t meta[3]{};
            if (!detail::read_exact(in, meta, sizeof(meta))) return false;
            if (!detail::read_exact(in, &m.baseline, sizeof(double))) return false;
            m.n_features = meta[0];
            m.n_trees = meta[1];
            uint32_t total_nodes = meta[2];
            if (m.n_trees > 2000 || total_nodes > 500000) return false;
            m.tree_offsets.resize(size_t(m.n_trees) + 1);
            if (!detail::read_exact(in, m.tree_offsets.data(), m.tree_offsets.size() * sizeof(uint32_t))) return false;
            if (m.tree_offsets.back() != total_nodes) return false;
            m.nodes.resize(total_nodes);
            if (!detail::read_exact(in, m.nodes.data(), m.nodes.size() * sizeof(detail::HgbNode))) return false;
        }
        for (int i = 0; i < detail::E_COUNT; ++i) {
            auto &m = et[i];
            uint32_t meta[5]{};
            if (!detail::read_exact(in, meta, sizeof(meta))) return false;
            m.n_features = meta[0];
            m.n_outputs = meta[1];
            m.n_trees = meta[2];
            uint32_t total_nodes = meta[3];
            uint32_t total_leaves = meta[4];
            if (m.n_trees > 1000 || total_nodes > 2000000 || (m.n_outputs != 1 && m.n_outputs != 3)) return false;
            m.tree_offsets.resize(size_t(m.n_trees) + 1);
            if (!detail::read_exact(in, m.tree_offsets.data(), m.tree_offsets.size() * sizeof(uint32_t))) return false;
            if (m.tree_offsets.back() != total_nodes) return false;
            m.nodes.resize(total_nodes);
            if (!detail::read_exact(in, m.nodes.data(), m.nodes.size() * sizeof(detail::EtNode))) return false;
            if (m.n_outputs > 1) {
                m.leaf_offsets.resize(size_t(m.n_trees) + 1);
                if (!detail::read_exact(in, m.leaf_offsets.data(), m.leaf_offsets.size() * sizeof(uint32_t))) return false;
                if (m.leaf_offsets.back() != total_leaves) return false;
                m.leaf_values.resize(size_t(total_leaves) * m.n_outputs);
                if (!detail::read_exact(in, m.leaf_values.data(), m.leaf_values.size() * sizeof(float))) return false;
            }
        }
        uint32_t rmeta[2]{};
        if (!detail::read_exact(in, rmeta, sizeof(rmeta))) return false;
        if (rmeta[0] != 139 || rmeta[1] != 3) return false;
        ridge.n_features = rmeta[0];
        ridge.n_outputs = rmeta[1];
        ridge.mean.resize(rmeta[0]);
        ridge.scale.resize(rmeta[0]);
        ridge.coef.resize(size_t(rmeta[0]) * rmeta[1]);
        ridge.intercept.resize(rmeta[1]);
        if (!detail::read_exact(in, ridge.mean.data(), ridge.mean.size() * sizeof(double))) return false;
        if (!detail::read_exact(in, ridge.scale.data(), ridge.scale.size() * sizeof(double))) return false;
        if (!detail::read_exact(in, ridge.coef.data(), ridge.coef.size() * sizeof(double))) return false;
        if (!detail::read_exact(in, ridge.intercept.data(), ridge.intercept.size() * sizeof(double))) return false;
        valid = true;
        return true;
    }
};

// Exact implementation of frozen 15D (`single15.infer_all`) on pre-extracted 8x8 tiles and 2x2 native L.
inline bool infer_indices(const Model &model,
                          int H, int W,
                          const float *inc,
                          const uint8_t *sat,
                          const uint8_t *anysat,
                          const uint8_t *risk,
                          const float *L,
                          double aperture, double seconds, double iso,
                          int n_idx, const int32_t *idx_y, const int32_t *idx_x, const int32_t *idx_c,
                          float *out_pred_ev) {
    using namespace detail;
    if (!model.valid || H <= 0 || W <= 0 || n_idx < 0) return false;
    if (n_idx == 0) return true;

    const size_t HW = size_t(H) * W;
    const int H4 = 4 * H, W4 = 4 * W;
    const size_t HW4 = size_t(H4) * W4;

    // Censored tile RGB a[y,x,c] = sat ? 1 : clip(inc, 0, 1), split by plane for fast boxFilter
    std::array<std::vector<float>, 3> a_pl, a2_pl, sat_pl;
    std::array<std::vector<uint8_t>, 3> sat_u8, anysat_u8, risk_u8;
    std::vector<uint8_t> sat_all_u8(HW), sat_any_u8(HW), clear_u8(HW);
    for (int c = 0; c < 3; ++c) {
        a_pl[c].resize(HW);
        a2_pl[c].resize(HW);
        sat_pl[c].resize(HW);
        sat_u8[c].resize(HW);
        anysat_u8[c].resize(HW);
        risk_u8[c].resize(HW);
    }
    int n_partial_sky = 0, n_red_only_sky = 0;
    std::vector<float> inc_g_all(HW);
    bool any_clear = false;
    for (size_t i = 0; i < HW; ++i) {
        uint8_t s0 = sat[3 * i + 0] ? 1 : 0;
        uint8_t s1 = sat[3 * i + 1] ? 1 : 0;
        uint8_t s2 = sat[3 * i + 2] ? 1 : 0;
        uint8_t r0 = risk[3 * i + 0] ? 1 : 0;
        uint8_t r1 = risk[3 * i + 1] ? 1 : 0;
        uint8_t r2 = risk[3 * i + 2] ? 1 : 0;
        sat_u8[0][i] = s0; sat_u8[1][i] = s1; sat_u8[2][i] = s2;
        anysat_u8[0][i] = anysat[3 * i + 0] ? 1 : 0;
        anysat_u8[1][i] = anysat[3 * i + 1] ? 1 : 0;
        anysat_u8[2][i] = anysat[3 * i + 2] ? 1 : 0;
        risk_u8[0][i] = r0; risk_u8[1][i] = r1; risk_u8[2][i] = r2;
        sat_pl[0][i] = float(s0); sat_pl[1][i] = float(s1); sat_pl[2][i] = float(s2);
        sat_all_u8[i] = (s0 & s1 & s2);
        sat_any_u8[i] = (s0 | s1 | s2);
        int bits = s0 + 2 * s1 + 4 * s2;
        if (bits > 0 && bits < 7) ++n_partial_sky;
        if (bits == 1) ++n_red_only_sky;
        inc_g_all[i] = inc[3 * i + 1];

        float mx_a = 0.f;
        for (int c = 0; c < 3; ++c) {
            float v = sat_u8[c][i] ? 1.f : clampf(inc[3 * i + c], 0.f, 1.f);
            a_pl[c][i] = v;
            a2_pl[c][i] = v * v;
            if (v > mx_a) mx_a = v;
        }
        uint8_t clr = (!(r0 | r1 | r2) && mx_a > 0.008f) ? 1 : 0;
        clear_u8[i] = clr;
        if (clr) any_clear = true;
    }

    // Atmosphere (route15.atmosphere)
    double median_green = percentile_linear(inc_g_all, 0.5);
    inc_g_all.clear();
    inc_g_all.shrink_to_fit();
    float sky_night = clampf(float(std::log2(0.12 / std::max(0.0001, median_green)) / 1.5), 0.f, 1.f);
    float red_share = float(n_red_only_sky) / float(std::max(n_partial_sky, 1));
    float sky_isolated = std::min({1.f, float(n_red_only_sky) / 64.f, red_share / 0.125f});
    float sky_expert = sky_isolated * sky_night;

    // Per-index base fields
    const size_t N = static_cast<size_t>(n_idx);
    std::vector<uint8_t> is_full(N);
    std::vector<uint8_t> tags(N);
    std::vector<int> best_ch(N);
    bool any_full = false;
    for (int i = 0; i < n_idx; ++i) {
        size_t pos = size_t(idx_y[i]) * W + idx_x[i];
        int c = idx_c[i];
        uint8_t s0 = sat_u8[0][pos], s1 = sat_u8[1][pos], s2 = sat_u8[2][pos];
        uint8_t full = (s0 & s1 & s2);
        is_full[i] = full;
        if (full) any_full = true;
        tags[i] = uint8_t((s0 + 2 * s1 + 4 * s2) * 3 + c);
        int best = 0;
        float best_sc = -2.f;
        for (int k = 0; k < 3; ++k) {
            float sc = risk_u8[k][pos] ? -1.f : a_pl[k][pos];
            if (sc > best_sc) { best_sc = sc; best = k; }
        }
        best_ch[i] = best;
    }

    std::vector<float> tmp_box;
    std::vector<float> buf_plane(HW);

    // =========================================================================
    // 1. predictors14.make -> X_orig (n_idx x 79), ratio, local19, f14 base
    // =========================================================================
    std::vector<float> X_orig(size_t(n_idx) * 79, 0.f);
    std::vector<float> f14_ratio(size_t(n_idx), 0.f);
    std::vector<float> f14_local19(size_t(n_idx), 0.f);

    for (int i = 0; i < n_idx; ++i) {
        size_t pos = size_t(idx_y[i]) * W + idx_x[i];
        int c = idx_c[i];
        float *row = X_orig.data() + size_t(i) * 79;
        row[0] = float(c == 0); row[1] = float(c == 1); row[2] = float(c == 2);
        for (int k = 0; k < 3; ++k) {
            row[3 + k] = float(sat_u8[k][pos]);
            row[6 + k] = float(!risk_u8[k][pos]);
            row[9 + k] = log2_1e4(a_pl[k][pos]);
            row[14 + k] = float(anysat_u8[k][pos]);
        }
        row[12] = float(is_full[i]);
        row[13] = float(is_full[i] ? 0 : best_ch[i]);
    }
    // Distance transforms on risky[3] and sat_all
    for (int k = 0; k < 3; ++k) {
        dist_l2_mask5(risk_u8[k].data(), buf_plane.data(), H, W, 600.f);
        for (int i = 0; i < n_idx; ++i) {
            X_orig[size_t(i) * 79 + 17 + k] = std::log1p(buf_plane[size_t(idx_y[i]) * W + idx_x[i]]);
        }
    }
    dist_l2_mask5(sat_all_u8.data(), buf_plane.data(), H, W, 600.f);
    for (int i = 0; i < n_idx; ++i) {
        X_orig[size_t(i) * 79 + 20] = std::log1p(buf_plane[size_t(idx_y[i]) * W + idx_x[i]]);
    }
    // 4 boxFilter scales (3, 9, 31, 99) -> cols 21..56
    const int p14_scales[4] = {3, 9, 31, 99};
    std::vector<float> buf_u(HW), buf_f(HW), buf_u2(HW);
    for (int si = 0; si < 4; ++si) {
        int ks = p14_scales[si];
        int base_col = 21 + si * 9;
        for (int k = 0; k < 3; ++k) {
            box_filter_plane(a_pl[k].data(), buf_u.data(), H, W, ks, tmp_box);
            box_filter_plane(sat_pl[k].data(), buf_f.data(), H, W, ks, tmp_box);
            box_filter_plane(a2_pl[k].data(), buf_u2.data(), H, W, ks, tmp_box);
            for (int i = 0; i < n_idx; ++i) {
                size_t pos = size_t(idx_y[i]) * W + idx_x[i];
                float u = buf_u[pos];
                float f = buf_f[pos];
                float sp = std::sqrt(std::max(buf_u2[pos] - u * u, 0.f));
                float *row = X_orig.data() + size_t(i) * 79 + base_col;
                row[k] = log2_1e4(u);
                row[3 + k] = f;
                row[6 + k] = sp;
            }
        }
    }
    // Nearest clear pixel EDT -> cols 57..61
    if (any_clear) {
        std::vector<int32_t> nrc_y(HW), nrc_x(HW);
        exact_edt_2d(clear_u8.data(), H, W, buf_plane.data(), nrc_y.data(), nrc_x.data());
        for (int i = 0; i < n_idx; ++i) {
            size_t pos = size_t(idx_y[i]) * W + idx_x[i];
            size_t qpos = size_t(nrc_y[pos]) * W + nrc_x[pos];
            int c = idx_c[i], b = best_ch[i];
            float *row = X_orig.data() + size_t(i) * 79 + 57;
            row[0] = log2_1e4(buf_plane[pos] + 1.f);
            for (int k = 0; k < 3; ++k) row[1 + k] = log2_1e4(a_pl[k][qpos]);
            float r = 0.f;
            if (!is_full[i]) {
                r = clampf(log2_1e4(a_pl[b][pos]) + log2_1e4(a_pl[c][qpos]) - log2_1e4(a_pl[b][qpos]), 0.f, 7.f);
            }
            row[4] = r;
            f14_ratio[i] = r;
        }
    } else {
        for (int i = 0; i < n_idx; ++i) {
            float *row = X_orig.data() + size_t(i) * 79 + 57;
            row[0] = 10.f;
            row[1] = row[2] = row[3] = row[4] = 0.f;
        }
    }
    // Shoulder scales (5, 19, 65) -> cols 62..76 + diffs 77..78
    std::vector<float> sh_w(HW);
    for (size_t i = 0; i < HW; ++i) {
        float mx = std::max({a_pl[0][i], a_pl[1][i], a_pl[2][i]});
        sh_w[i] = clear_u8[i] ? (mx * mx) : 0.f;
    }
    const int sh_scales[3] = {5, 19, 65};
    std::array<std::vector<float>, 3> m_sh;
    std::vector<float> s_sh(HW);
    for (int k = 0; k < 3; ++k) {
        m_sh[k].resize(HW);
        for (size_t i = 0; i < HW; ++i) m_sh[k][i] = a_pl[k][i] * sh_w[i];
    }
    std::vector<float> sh_tmp_c(HW);
    std::vector<float> loc0(N), loc1(N);
    for (int si = 0; si < 3; ++si) {
        int ks = sh_scales[si];
        int base_col = 62 + si * 5;
        box_filter_plane(sh_w.data(), s_sh.data(), H, W, ks, tmp_box);
        std::array<std::vector<float>, 3> mu_s;
        for (int k = 0; k < 3; ++k) {
            mu_s[k].resize(HW);
            box_filter_plane(m_sh[k].data(), mu_s[k].data(), H, W, ks, tmp_box);
        }
        for (int i = 0; i < n_idx; ++i) {
            size_t pos = size_t(idx_y[i]) * W + idx_x[i];
            float s = s_sh[pos];
            float inv_s = 1.f / std::max(s, 1.e-9f);
            float mu[3] = {mu_s[0][pos] * inv_s, mu_s[1][pos] * inv_s, mu_s[2][pos] * inv_s};
            int c = idx_c[i], b = best_ch[i];
            float rhat = f14_ratio[i];
            if (s > 1.e-8f && !is_full[i]) {
                rhat = clampf(log2_1e4(a_pl[b][pos]) + log2_1e4(mu[c]) - log2_1e4(mu[b]), 0.f, 7.f);
            }
            float *row = X_orig.data() + size_t(i) * 79 + base_col;
            row[0] = s;
            row[1] = log2_1e4(mu[0]);
            row[2] = log2_1e4(mu[1]);
            row[3] = log2_1e4(mu[2]);
            row[4] = rhat;
            if (si == 0) loc0[i] = rhat;
            if (si == 1) loc1[i] = rhat;
        }
    }
    for (int i = 0; i < n_idx; ++i) {
        X_orig[size_t(i) * 79 + 77] = std::fabs(f14_ratio[i] - loc0[i]);
        X_orig[size_t(i) * 79 + 78] = std::fabs(f14_ratio[i] - loc1[i]);
        f14_local19[i] = loc1[i];
    }

    // frozen14 inference -> base, near, local, prior
    std::vector<float> f14_base(N), f14_near(N),
                       f14_loc(N), f14_prior(N);
    parallel_for(n_idx, 256, [&](int i0, int i1) {
        for (int i = i0; i < i1; ++i) {
            const float *x = X_orig.data() + size_t(i) * 79;
            int f = tags[i] >= 21 ? 1 : 0;
            float pri = model.f14_priors[tags[i]];
            f14_prior[i] = pri;
            f14_near[i] = f ? pri : f14_ratio[i];
            f14_loc[i] = f ? pri : f14_local19[i];
            float p_sm = clampf(float(model.hgb[H_F14_SMALL_0 + f].predict_row(x)), 0.f, 7.f);
            float p_ct = clampf(float(model.hgb[H_F14_CTX_0 + f].predict_row(x)), 0.f, 7.f);
            float p_ri = clampf(float(model.hgb[H_F14_RICH_0 + f].predict_row(x)), 0.f, 7.f);
            f14_base[i] = (p_sm + p_ct + p_ri) / 3.f;
        }
    });

    // =========================================================================
    // 2. features15.cues -> X_extra (n_idx x 163), ncore=71, local=149
    // =========================================================================
    std::vector<float> X_extra(size_t(n_idx) * 163, 0.f);
    for (int i = 0; i < n_idx; ++i) {
        size_t pos = size_t(idx_y[i]) * W + idx_x[i];
        int c = idx_c[i], b = best_ch[i];
        float *row = X_extra.data() + size_t(i) * 163;
        row[0] = float(c == 0); row[1] = float(c == 1); row[2] = float(c == 2);
        int sum_s = 0, sum_safe = 0;
        for (int k = 0; k < 3; ++k) {
            uint8_t s = sat_u8[k][pos];
            uint8_t sf = !risk_u8[k][pos];
            sum_s += s; sum_safe += sf;
            row[3 + k] = float(s);
            row[6 + k] = float(sf);
            row[9 + k] = log2_1e4(a_pl[k][pos]);
            row[16 + k] = float(anysat_u8[k][pos]);
        }
        row[12] = log2_1e4(a_pl[b][pos]);
        row[13] = float(is_full[i]);
        row[14] = float(sum_s);
        row[15] = float(sum_safe);
    }
    // Distance maps D (sat), Dn (anysat) -> cols 19..31
    std::vector<float> D_idx(size_t(n_idx) * 3), Dn_idx(size_t(n_idx) * 3);
    for (int k = 0; k < 3; ++k) {
        dist_l2_mask5(sat_u8[k].data(), buf_plane.data(), H, W, 400.f);
        for (int i = 0; i < n_idx; ++i) D_idx[size_t(i) * 3 + k] = buf_plane[size_t(idx_y[i]) * W + idx_x[i]];
        dist_l2_mask5(anysat_u8[k].data(), buf_plane.data(), H, W, 400.f);
        for (int i = 0; i < n_idx; ++i) Dn_idx[size_t(i) * 3 + k] = buf_plane[size_t(idx_y[i]) * W + idx_x[i]];
    }
    for (int i = 0; i < n_idx; ++i) {
        int c = idx_c[i];
        const float *Dv = D_idx.data() + size_t(i) * 3;
        const float *Dnv = Dn_idx.data() + size_t(i) * 3;
        float d = Dv[c], dn = Dnv[c];
        float *row = X_extra.data() + size_t(i) * 163 + 19;
        for (int k = 0; k < 3; ++k) {
            row[k] = log2_1e4(1.f + Dv[k]);
            row[3 + k] = log2_1e4(1.f + Dnv[k]);
            row[8 + k] = Dv[k] / (d + 0.1f);
        }
        row[6] = log2_1e4(1.f + d);
        row[7] = log2_1e4(1.f + dn);
        row[11] = log2_1e4(1.f + std::max({Dv[0], Dv[1], Dv[2]}));
        row[12] = log2_1e4(1.f + std::min({Dv[0], Dv[1], Dv[2]}));
    }
    // 3 level distance transforms (.78, .42, .16) -> cols 32..52
    const float f15_levels[3] = {0.78f, 0.42f, 0.16f};
    std::vector<uint8_t> lvl_mask(HW);
    std::vector<float> E_idx(size_t(n_idx) * 3);
    for (int li = 0; li < 3; ++li) {
        float lv = f15_levels[li];
        float neg_log_lv = -std::log2(lv);
        for (int k = 0; k < 3; ++k) {
            for (size_t p = 0; p < HW; ++p) lvl_mask[p] = (a_pl[k][p] >= lv) ? 1 : 0;
            dist_l2_mask5(lvl_mask.data(), buf_plane.data(), H, W, 400.f);
            for (int i = 0; i < n_idx; ++i) E_idx[size_t(i) * 3 + k] = buf_plane[size_t(idx_y[i]) * W + idx_x[i]];
        }
        int col = 32 + li * 7;
        for (int i = 0; i < n_idx; ++i) {
            int c = idx_c[i];
            float d = D_idx[size_t(i) * 3 + c];
            const float *Ev = E_idx.data() + size_t(i) * 3;
            float e = Ev[c];
            float *row = X_extra.data() + size_t(i) * 163 + col;
            row[0] = log2_1e4(1.f + Ev[0]);
            row[1] = log2_1e4(1.f + Ev[1]);
            row[2] = log2_1e4(1.f + Ev[2]);
            row[3] = log2_1e4(1.f + e);
            row[4] = log2_1e4(1.f + std::max(e - d, 0.f));
            row[5] = clampf(neg_log_lv * d * d / std::max(0.1f, e * e - d * d), 0.f, 8.f);
            row[6] = d / (e + 0.01f);
        }
    }
    // Grouping features -> cols 53..70 (ncore = 71)
    {
        std::vector<int32_t> all_rows(N);
        std::iota(all_rows.begin(), all_rows.end(), 0);
        for (int k = 0; k < 3; ++k) {
            std::vector<int32_t> sub;
            for (int i = 0; i < n_idx; ++i) if (idx_c[i] == k) sub.push_back(i);
            if (!sub.empty()) {
                grouping_features(sat_u8[k].data(), H, W, idx_y, idx_x, sub, X_extra.data() + 53, 163);
            }
        }
        grouping_features(sat_all_u8.data(), H, W, idx_y, idx_x, all_rows, X_extra.data() + 59, 163);
        grouping_features(sat_any_u8.data(), H, W, idx_y, idx_x, all_rows, X_extra.data() + 65, 163);
    }
    // Coast / shoulder -> cols 71..77
    {
        std::vector<float> coast(size_t(n_idx) * 3, 0.f);
        std::vector<float> sh_d(size_t(n_idx), 0.f);
        std::vector<int32_t> ny(HW), nx(HW);
        for (int k = 0; k < 3; ++k) {
            bool any_t = false;
            for (int i = 0; i < n_idx; ++i) if (idx_c[i] == k) { any_t = true; break; }
            if (!any_t) continue;
            bool any_u = false;
            for (size_t p = 0; p < HW; ++p) {
                uint8_t u = (!risk_u8[k][p] && a_pl[k][p] > 0.006f) ? 1 : 0;
                lvl_mask[p] = u;
                if (u) any_u = true;
            }
            if (!any_u) continue;
            exact_edt_2d(lvl_mask.data(), H, W, buf_plane.data(), ny.data(), nx.data());
            for (int i = 0; i < n_idx; ++i) {
                if (idx_c[i] != k) continue;
                size_t pos = size_t(idx_y[i]) * W + idx_x[i];
                size_t qpos = size_t(ny[pos]) * W + nx[pos];
                coast[size_t(i) * 3 + 0] = a_pl[0][qpos];
                coast[size_t(i) * 3 + 1] = a_pl[1][qpos];
                coast[size_t(i) * 3 + 2] = a_pl[2][qpos];
                sh_d[i] = buf_plane[pos];
            }
        }
        for (int i = 0; i < n_idx; ++i) {
            size_t pos = size_t(idx_y[i]) * W + idx_x[i];
            int c = idx_c[i], b = best_ch[i];
            const float *cv = coast.data() + size_t(i) * 3;
            float *row = X_extra.data() + size_t(i) * 163 + 71;
            row[0] = log2_1e4(cv[0]);
            row[1] = log2_1e4(cv[1]);
            row[2] = log2_1e4(cv[2]);
            row[3] = log2_1e4(cv[c]);
            row[4] = log2_1e4(cv[b]);
            row[5] = log2_1e4(1.f + sh_d[i]);
            row[6] = clampf(log2_1e4(a_pl[b][pos]) + log2_1e4(cv[c]) - log2_1e4(cv[b]), 0.f, 8.f);
        }
    }
    // Five neighborhood scales [3, 7, 15, 41, 91] -> cols 78..146 + proposals mean/std 147..148
    {
        const int f15_scales[5] = {3, 7, 15, 41, 91};
        std::array<std::vector<float>, 3> w_usable, wa_usable;
        for (int k = 0; k < 3; ++k) {
            w_usable[k].resize(HW);
            wa_usable[k].resize(HW);
            for (size_t p = 0; p < HW; ++p) {
                float u = risk_u8[k][p] ? 0.f : 1.f;
                float wt = u * a2_pl[k][p];
                w_usable[k][p] = wt;
                wa_usable[k][p] = wt * a_pl[k][p];
            }
        }
        std::array<std::vector<float>, 3> avg_b, frac_b, sd_b;
        for (int k = 0; k < 3; ++k) {
            avg_b[k].resize(HW); frac_b[k].resize(HW); sd_b[k].resize(HW);
        }
        std::vector<float> prop_vals(size_t(n_idx) * 3, 0.f);
        std::vector<float> wg_buf(HW), wga_buf(HW), b_num(HW), b_den(HW);
        int col = 78;
        int prop_i = 0;
        for (int si = 0; si < 5; ++si) {
            int ks = f15_scales[si];
            for (int k = 0; k < 3; ++k) {
                box_filter_plane(a_pl[k].data(), avg_b[k].data(), H, W, ks, tmp_box);
                box_filter_plane(sat_pl[k].data(), frac_b[k].data(), H, W, ks, tmp_box);
                box_filter_plane(a2_pl[k].data(), buf_u2.data(), H, W, ks, tmp_box);
                for (size_t p = 0; p < HW; ++p) {
                    sd_b[k][p] = std::sqrt(std::max(buf_u2[p] - avg_b[k][p] * avg_b[k][p], 0.f));
                }
            }
            for (int i = 0; i < n_idx; ++i) {
                size_t pos = size_t(idx_y[i]) * W + idx_x[i];
                int c = idx_c[i], b = best_ch[i];
                float *row = X_extra.data() + size_t(i) * 163 + col;
                row[0] = frac_b[0][pos]; row[1] = frac_b[1][pos]; row[2] = frac_b[2][pos];
                row[3] = log2_1e4(avg_b[0][pos]); row[4] = log2_1e4(avg_b[1][pos]); row[5] = log2_1e4(avg_b[2][pos]);
                float f = frac_b[c][pos];
                float av = avg_b[c][pos];
                row[6] = f;
                row[7] = log2_1e4(av);
                row[8] = sd_b[c][pos];
                row[9] = (av - f) / std::max(1.f - f, 1.e-5f);
                row[10] = log2_1e4(avg_b[b][pos]);
                row[11] = sd_b[b][pos];
            }
            col += 12;
            if (ks == 7 || ks == 15 || ks == 41) {
                std::array<std::vector<float>, 3> num1_b, den1_b;
                for (int k = 0; k < 3; ++k) {
                    num1_b[k].resize(HW); den1_b[k].resize(HW);
                    box_filter_plane(wa_usable[k].data(), num1_b[k].data(), H, W, ks, tmp_box);
                    box_filter_plane(w_usable[k].data(), den1_b[k].data(), H, W, ks, tmp_box);
                }
                std::vector<float> num2_v(size_t(n_idx), 0.f), den2_v(size_t(n_idx), 0.f);
                for (int k = 0; k < 3; ++k) {
                    bool any_t = false;
                    for (int i = 0; i < n_idx; ++i) if (idx_c[i] == k) { any_t = true; break; }
                    if (!any_t) continue;
                    std::array<std::vector<float>, 3> numer_k, denom_k;
                    for (int m = 0; m < 3; ++m) {
                        numer_k[m].resize(HW); denom_k[m].resize(HW);
                        for (size_t p = 0; p < HW; ++p) {
                            float wg = risk_u8[m][p] ? 0.f : w_usable[k][p];
                            wg_buf[p] = wg;
                            wga_buf[p] = wg * a_pl[m][p];
                        }
                        box_filter_plane(wga_buf.data(), numer_k[m].data(), H, W, ks, tmp_box);
                        box_filter_plane(wg_buf.data(), denom_k[m].data(), H, W, ks, tmp_box);
                    }
                    for (int i = 0; i < n_idx; ++i) {
                        if (idx_c[i] != k) continue;
                        size_t pos = size_t(idx_y[i]) * W + idx_x[i];
                        int b = best_ch[i];
                        num2_v[i] = numer_k[b][pos];
                        den2_v[i] = denom_k[b][pos];
                    }
                }
                for (int i = 0; i < n_idx; ++i) {
                    size_t pos = size_t(idx_y[i]) * W + idx_x[i];
                    int c = idx_c[i], b = best_ch[i];
                    float n1 = num1_b[c][pos], d1 = den1_b[c][pos];
                    float n2 = num2_v[i], d2 = den2_v[i];
                    float rr = 0.f;
                    if (d2 > 1.e-6f && !is_full[i]) {
                        rr = clampf(log2_1e4(a_pl[b][pos]) + log2_1e4(n1 / std::max(d1, 1.e-8f)) -
                                    log2_1e4(n2 / std::max(d2, 1.e-8f)), 0.f, 8.f);
                    }
                    prop_vals[size_t(i) * 3 + prop_i] = rr;
                    float *row = X_extra.data() + size_t(i) * 163 + col;
                    row[0] = rr;
                    row[1] = log2_1e4(d1);
                    row[2] = log2_1e4(d2);
                }
                ++prop_i;
                col += 3;
            }
        }
        // mean & std of 3 proposals -> cols 147, 148 (local = 149)
        for (int i = 0; i < n_idx; ++i) {
            const float *pv = prop_vals.data() + size_t(i) * 3;
            float mn = (pv[0] + pv[1] + pv[2]) / 3.f;
            float vr = ((pv[0] - mn) * (pv[0] - mn) + (pv[1] - mn) * (pv[1] - mn) +
                        (pv[2] - mn) * (pv[2] - mn)) / 3.f;
            X_extra[size_t(i) * 163 + 147] = mn;
            X_extra[size_t(i) * 163 + 148] = std::sqrt(std::max(0.f, vr));
        }
        // Global scene stats -> cols 149..162
        float stats[14]{};
        double inv_hw = 1.0 / double(HW);
        double s_sat[3]{}, s_all = 0.0, s_risk[3]{}, s_a[3]{};
        for (size_t p = 0; p < HW; ++p) {
            s_all += sat_all_u8[p];
            for (int k = 0; k < 3; ++k) {
                s_sat[k] += sat_u8[k][p];
                s_risk[k] += risk_u8[k][p];
                s_a[k] += a_pl[k][p];
            }
        }
        for (int k = 0; k < 3; ++k) {
            stats[k] = float(s_sat[k] * inv_hw);
            stats[4 + k] = float(s_risk[k] * inv_hw);
            stats[11 + k] = float(s_a[k] * inv_hw);
        }
        stats[3] = float(s_all * inv_hw);
        std::vector<float> sub_g;
        sub_g.reserve(size_t((H + 3) / 4) * ((W + 3) / 4));
        for (int y = 0; y < H; y += 4)
            for (int x = 0; x < W; x += 4)
                sub_g.push_back(a_pl[1][size_t(y) * W + x]);
        stats[7] = float(percentile_linear(sub_g, 0.10));
        stats[8] = float(percentile_linear(sub_g, 0.50));
        stats[9] = float(percentile_linear(sub_g, 0.90));
        stats[10] = float(percentile_linear(sub_g, 0.99));
        for (int i = 0; i < n_idx; ++i) {
            std::memcpy(X_extra.data() + size_t(i) * 163 + 149, stats, sizeof(stats));
        }
    }

    // =========================================================================
    // 3. native15.tight(L) -> Q_native (n_idx x 110)
    // =========================================================================
    std::vector<float> Q_native(size_t(n_idx) * 110, 0.f);
    {
        std::array<std::vector<float>, 3> L_pl, L2_pl;
        for (int k = 0; k < 3; ++k) {
            L_pl[k].resize(HW4);
            L2_pl[k].resize(HW4);
        }
        for (size_t p = 0; p < HW4; ++p) {
            for (int k = 0; k < 3; ++k) {
                float v = L[3 * p + k];
                L_pl[k][p] = v;
                L2_pl[k][p] = v * v;
            }
        }
        // Pool L and L^2 from 4H x 4W -> H x W
        std::array<std::vector<float>, 3> here_pl, std_pl;
        for (int k = 0; k < 3; ++k) {
            here_pl[k].resize(HW);
            std_pl[k].resize(HW);
            pool4x4(L_pl[k].data(), here_pl[k].data(), H, W);
            pool4x4(L2_pl[k].data(), buf_u2.data(), H, W);
            for (size_t p = 0; p < HW; ++p) {
                std_pl[k][p] = std::sqrt(std::max(buf_u2[p] - here_pl[k][p] * here_pl[k][p], 0.f));
            }
        }
        for (int i = 0; i < n_idx; ++i) {
            size_t pos = size_t(idx_y[i]) * W + idx_x[i];
            int b = best_ch[i];
            float *q = Q_native.data() + size_t(i) * 110;
            q[0] = log2_3e5(std_pl[0][pos]);
            q[1] = log2_3e5(std_pl[1][pos]);
            q[2] = log2_3e5(std_pl[2][pos]);
            q[3] = log2_3e5(std_pl[b][pos] / std::max(0.001f, here_pl[b][pos]));
        }

        // 4 thresholds [.995, .75, .35, .12] -> cols 4..28
        const float n_thresh[4] = {0.995f, 0.75f, 0.35f, 0.12f};
        std::vector<uint8_t> hard4(HW4);
        std::vector<float> dd4(HW4), er4(HW4), pooled(HW), tmp4;
        std::vector<float> sat_rad(size_t(n_idx), 0.f);
        int qcol = 4;
        for (int ti = 0; ti < 4; ++ti) {
            float th = n_thresh[ti];
            float neg_log_th = -std::log2(th);
            std::vector<float> Wv(size_t(n_idx) * 3), Vv(size_t(n_idx) * 3), Hv(size_t(n_idx) * 3);
            for (int k = 0; k < 3; ++k) {
                for (size_t p = 0; p < HW4; ++p) hard4[p] = (L_pl[k][p] >= th) ? 1 : 0;
                dist_l2_mask5(hard4.data(), dd4.data(), H4, W4, 512.f);
                pool4x4(dd4.data(), pooled.data(), H, W);
                if (ti == 0) erode_4x4(dd4.data(), er4.data(), H4, W4, tmp4);
                for (int i = 0; i < n_idx; ++i) {
                    int cy = idx_y[i] * 4 + 2, cx = idx_x[i] * 4 + 2;
                    size_t p4 = size_t(cy) * W4 + cx;
                    size_t p1 = size_t(idx_y[i]) * W + idx_x[i];
                    Wv[size_t(i) * 3 + k] = dd4[p4];
                    Vv[size_t(i) * 3 + k] = pooled[p1];
                    if (ti == 0) Hv[size_t(i) * 3 + k] = er4[p4];
                }
            }
            for (int i = 0; i < n_idx; ++i) {
                int c = idx_c[i];
                float *q = Q_native.data() + size_t(i) * 110 + qcol;
                const float *V = Vv.data() + size_t(i) * 3;
                const float *Wm = Wv.data() + size_t(i) * 3;
                q[0] = log2_3e5(1.f + V[0]);
                q[1] = log2_3e5(1.f + V[1]);
                q[2] = log2_3e5(1.f + V[2]);
                q[3] = log2_3e5(1.f + Wm[c]);
                if (ti == 0) {
                    sat_rad[i] = V[c];
                    const float *Hm = Hv.data() + size_t(i) * 3;
                    q[4] = log2_3e5(1.f + Hm[0]);
                    q[5] = log2_3e5(1.f + Hm[1]);
                    q[6] = log2_3e5(1.f + Hm[2]);
                } else {
                    float sr = sat_rad[i];
                    float gap = std::max(V[c] - sr, 0.f);
                    float approx = clampf(neg_log_th * sr * sr / std::max(0.2f, gap * (V[c] + sr)), 0.f, 8.f);
                    q[4] = log2_3e5(1.f + gap);
                    q[5] = approx;
                }
            }
            qcol += (ti == 0 ? 7 : 6);
        }

        // 3 sizes [8, 16, 32] -> cols 29..109 (each 27 cols)
        const int n_sizes[3] = {8, 16, 32};
        const float sub_th[3] = {0.75f, 0.35f, 0.12f};
        std::array<std::vector<float>, 3> M4, q995_4, out4, bin4;
        for (int k = 0; k < 3; ++k) {
            M4[k].resize(HW4); q995_4[k].resize(HW4); out4[k].resize(HW4); bin4[k].resize(HW4);
        }
        std::vector<float> wt4(HW4), wtz4(HW4), b_s(HW4), b_t(HW4), b_v(HW4);
        for (int si = 0; si < 3; ++si) {
            int sz = n_sizes[si];
            for (int k = 0; k < 3; ++k) {
                box_filter_plane(L_pl[k].data(), M4[k].data(), H4, W4, sz, tmp4);
                box_filter_plane(L2_pl[k].data(), out4[k].data(), H4, W4, sz, tmp4);
                for (size_t p = 0; p < HW4; ++p) {
                    out4[k][p] = std::sqrt(std::max(out4[k][p] - M4[k][p] * M4[k][p], 0.f));
                    bin4[k][p] = (L_pl[k][p] >= 0.995f) ? 1.f : 0.f;
                }
                box_filter_plane(bin4[k].data(), q995_4[k].data(), H4, W4, sz, tmp4);
            }
            for (int i = 0; i < n_idx; ++i) {
                size_t p4 = size_t(idx_y[i] * 4 + 2) * W4 + (idx_x[i] * 4 + 2);
                int c = idx_c[i], b = best_ch[i];
                float *q = Q_native.data() + size_t(i) * 110 + qcol;
                q[0] = q995_4[0][p4]; q[1] = q995_4[1][p4]; q[2] = q995_4[2][p4];
                q[3] = log2_3e5(M4[0][p4]); q[4] = log2_3e5(M4[1][p4]); q[5] = log2_3e5(M4[2][p4]);
                q[6] = log2_3e5(out4[0][p4]); q[7] = log2_3e5(out4[1][p4]); q[8] = log2_3e5(out4[2][p4]);
                float av = q995_4[c][p4];
                float bv = M4[c][p4];
                q[9] = bv;
                q[10] = M4[b][p4];
                q[11] = (bv - av) / (1.00001f - av);
                q[12] = av;
                q[13] = q995_4[b][p4];
            }
            for (int ti = 0; ti < 3; ++ti) {
                float th = sub_th[ti];
                float neg_log_th = -std::log2(th);
                for (int k = 0; k < 3; ++k) {
                    for (size_t p = 0; p < HW4; ++p) bin4[k][p] = (L_pl[k][p] >= th) ? 1.f : 0.f;
                    box_filter_plane(bin4[k].data(), out4[k].data(), H4, W4, sz, tmp4);
                }
                int off = qcol + 14 + ti * 3;
                for (int i = 0; i < n_idx; ++i) {
                    size_t p4 = size_t(idx_y[i] * 4 + 2) * W4 + (idx_x[i] * 4 + 2);
                    int c = idx_c[i], b = best_ch[i];
                    float a = q995_4[c][p4];
                    float a2c = out4[c][p4];
                    float *q = Q_native.data() + size_t(i) * 110 + off;
                    q[0] = a2c - a;
                    q[1] = out4[b][p4];
                    q[2] = clampf(neg_log_th * a / std::max(0.015f, a2c - a), 0.f, 8.f);
                }
            }
            // Bright shoulder ratio p, ex, height, width -> cols qcol + 23..26
            int off_s = qcol + 23;
            for (int k = 0; k < 3; ++k) {
                bool any_m = false;
                for (int i = 0; i < n_idx; ++i) if (idx_c[i] == k && !is_full[i]) { any_m = true; break; }
                if (!any_m) continue;
                for (size_t p = 0; p < HW4; ++p) {
                    float z = L_pl[k][p];
                    float wt = (z < 0.94f && z >= 0.02f) ? (z * z) : 0.f;
                    wt4[p] = wt;
                    wtz4[p] = wt * z;
                }
                box_filter_plane(wt4.data(), b_s.data(), H4, W4, sz, tmp4);
                box_filter_plane(wtz4.data(), b_t.data(), H4, W4, sz, tmp4);
                std::array<std::vector<float>, 3> vv_pl;
                for (int m = 0; m < 3; ++m) {
                    vv_pl[m].resize(HW4);
                    for (size_t p = 0; p < HW4; ++p) b_v[p] = wt4[p] * L_pl[m][p];
                    box_filter_plane(b_v.data(), vv_pl[m].data(), H4, W4, sz, tmp4);
                }
                for (int i = 0; i < n_idx; ++i) {
                    if (idx_c[i] != k || is_full[i]) continue;
                    size_t p4 = size_t(idx_y[i] * 4 + 2) * W4 + (idx_x[i] * 4 + 2);
                    size_t p1 = size_t(idx_y[i]) * W + idx_x[i];
                    int b = best_ch[i];
                    float s = b_s[p4], t = b_t[p4], vv = vv_pl[b][p4];
                    float *q = Q_native.data() + size_t(i) * 110 + off_s;
                    q[0] = clampf(log2_3e5(t) - log2_3e5(vv) + log2_3e5(here_pl[b][p1]), 0.f, 8.f);
                    q[1] = log2_3e5((s + 0.001f) / float(1 + sz));
                    q[2] = log2_3e5(t / std::max(s, 0.0001f));
                    q[3] = log2_3e5(vv / std::max(s, 0.0001f));
                }
            }
            qcol += 27;
        }
    }

    // =========================================================================
    // 4. Stage A inference (`locked15.predict`) -> A_pred
    // =========================================================================
    std::vector<float> A_pred(N);
    parallel_for(n_idx, 128, [&](int i0, int i1) {
        float buf[240];
        for (int i = i0; i < i1; ++i) {
            const float *xo = X_orig.data() + size_t(i) * 79;
            const float *xe = X_extra.data() + size_t(i) * 163;
            const float *qn = Q_native.data() + size_t(i) * 110;
            const int f = is_full[i] ? 1 : 0;
            const float base_v = f14_base[i];

            // old: [orig(79), base(1)] -> 80
            std::memcpy(buf, xo, 79 * sizeof(float));
            buf[79] = base_v;
            float prev = clampf(base_v + float(model.hgb[H_OLD_0 + f].predict_row(buf)), 0.f, 7.f);

            // pre.shape: X[:, :71]
            float g_shape = clampf(float(model.hgb[H_PRE_SHAPE_0 + f].predict_row(xe)), 0.f, 8.f);
            // pre.near: X[:, :149]
            float g_near = clampf(float(model.hgb[H_PRE_NEAR_0 + f].predict_row(xe)), 0.f, 8.f);
            // pre.broad: X[:, :163]
            float g_broad = clampf(float(model.hgb[H_PRE_BROAD_0 + f].predict_row(xe)), 0.f, 8.f);
            // pre.slope (ET): X[:, :149]
            float g_slope = clampf(float(model.et[E_PRE_SLOPE_0 + f].predict_scalar(xe)), 0.f, 8.f);
            // pre.power: X[:, :149], mode='power' -> log2(max(p, 1)) / 0.55
            float raw_pow = float(model.hgb[H_PRE_POWER_0 + f].predict_row(xe));
            float g_power = clampf(std::log2(std::max(raw_pow, 1.f)) / 0.55f, 0.f, 8.f);
            // pre.adapt: [X(163), base, near, prior, local] -> 167, mode='residual'
            std::memcpy(buf, xe, 163 * sizeof(float));
            buf[163] = base_v; buf[164] = f14_near[i]; buf[165] = f14_prior[i]; buf[166] = f14_loc[i];
            float g_adapt = clampf(float(model.hgb[H_PRE_ADAPT_0 + f].predict_row(buf)) + base_v, 0.f, 8.f);
            // pre.ratio: X[:, :149], mode='relative' -> log2(max(p, 1))
            float raw_rat = float(model.hgb[H_PRE_RATIO_0 + f].predict_row(xe));
            float g_ratio = clampf(std::log2(std::max(raw_rat, 1.f)), 0.f, 8.f);

            // phys.cell: [X[:71], q(110)] -> 181
            std::memcpy(buf, xe, 71 * sizeof(float));
            std::memcpy(buf + 71, qn, 110 * sizeof(float));
            float g_cell = clampf(float(model.hgb[H_PHYS_CELL_0 + f].predict_row(buf)), 0.f, 7.f);

            // phys.context: [X[:71], q[:35], base, near, local] -> 109
            std::memcpy(buf, xe, 71 * sizeof(float));
            std::memcpy(buf + 71, qn, 35 * sizeof(float));
            buf[106] = base_v; buf[107] = f14_near[i]; buf[108] = f14_loc[i];
            float g_context = clampf(float(model.hgb[H_PHYS_CTX_0 + f].predict_row(buf)), 0.f, 7.f);

            // phys.tree & signs.native-*: [X[:18], q(110)] -> 128
            std::memcpy(buf, xe, 18 * sizeof(float));
            std::memcpy(buf + 18, qn, 110 * sizeof(float));
            float g_tree = clampf(float(model.et[E_PHYS_TREE_0 + f].predict_scalar(buf)), 0.f, 7.f);

            float generic = (prev + g_tree + g_context) / 3.f;
            float anchor = 0.25f * (g_shape + g_near + g_slope + g_ratio);
            float two = 0.25f * (g_cell + g_tree + g_slope + g_shape);

            // signs.native-opt (power=0.6, base=None)
            float nopt_raw = float(model.hgb[H_SIGN_NOPT_0 + f].predict_row(buf));
            float v0 = clampf(std::log2(std::max(0.015f, nopt_raw)) / 0.6f, 0.f, 7.f);
            // signs.native-ratios (power=0.5, base='two')
            float nrat_raw = float(model.hgb[H_SIGN_NRAT_0 + f].predict_row(buf));
            float v1 = clampf(std::log2(std::max(0.015f, nrat_raw)) / 0.5f + two, 0.f, 7.f);

            // signs.cal: [X[:149], orig(79), cols(8)] -> 236, method='light' -> log2(max(p, 1)) / 0.6
            std::memcpy(buf, xe, 149 * sizeof(float));
            std::memcpy(buf + 149, xo, 79 * sizeof(float));
            buf[228] = g_shape; buf[229] = g_near; buf[230] = g_broad; buf[231] = g_slope;
            buf[232] = g_power; buf[233] = g_adapt; buf[234] = g_ratio; buf[235] = base_v;
            float cal_raw = float(model.hgb[H_SIGN_CAL_0 + f].predict_row(buf));
            float p_cal = clampf(std::log2(std::max(cal_raw, 1.f)) / 0.6f, 0.f, 7.f);

            // signs.pat (method='partial'): e = full ? 0 : pat[tag]; clip(e + anchor, 0, 7)
            float e_pat = f ? 0.f : model.signs_pat[tags[i]];
            float pp = clampf(e_pat + anchor, 0.f, 7.f);

            float special = f ? (0.5f * (p_cal + v0)) : (0.5f * (pp + v1));
            A_pred[i] = special * sky_expert + generic * (1.f - sky_expert);
        }
    });

    // Free X_orig now to reduce peak RAM on iPad
    X_orig.clear(); X_orig.shrink_to_fit();

    const double ev = ev100(aperture, seconds, iso);
    const float w6 = ev_weight(ev, 6.0);
    const float w4 = ev_weight(ev, 4.0);

    if (w6 == 0.f || (sky_night == 0.f && !(w4 > 0.f && any_full))) {
        for (int i = 0; i < n_idx; ++i) out_pred_ev[i] = clampf(A_pred[i], 0.f, 7.f);
        return true;
    }

    // =========================================================================
    // 5. Stage B (`edgeB15.derive` + `learnB15.inferB` + `resolveB15.reconcile`)
    // =========================================================================
    // Unique (y, x) coordinates
    std::vector<int64_t> keys(N);
    for (int i = 0; i < n_idx; ++i) keys[i] = int64_t(idx_y[i]) * W + idx_x[i];
    std::vector<int64_t> uniq = keys;
    std::sort(uniq.begin(), uniq.end());
    uniq.erase(std::unique(uniq.begin(), uniq.end()), uniq.end());
    const int n_uniq = int(uniq.size());
    const size_t NU = static_cast<size_t>(n_uniq);
    std::vector<int32_t> rev(N);
    for (int i = 0; i < n_idx; ++i) {
        rev[i] = int32_t(std::lower_bound(uniq.begin(), uniq.end(), keys[i]) - uniq.begin());
    }
    std::vector<int32_t> uy(NU), ux(NU);
    for (int i = 0; i < n_uniq; ++i) {
        uy[i] = int32_t(uniq[i] / W);
        ux[i] = int32_t(uniq[i] - int64_t(uy[i]) * W);
    }

    // estimateratio: P_ratio[n_uniq][3][3][6]
    std::vector<float> P_ratio(size_t(n_uniq) * 54, 0.f);
    const int pairs_uv[3][2] = {{0, 1}, {0, 2}, {1, 2}};
    for (int pi = 0; pi < 3; ++pi) {
        int u = pairs_uv[pi][0], v = pairs_uv[pi][1];
        std::vector<KDTree2D::Point> pts;
        auto collect = [&](bool strict) {
            pts.clear();
            for (int y = 0; y < H; ++y) {
                for (int x = 0; x < W; ++x) {
                    size_t p = size_t(y) * W + x;
                    float a = a_pl[u][p], b = a_pl[v][p];
                    float mx = std::max(a, b), mn = std::min(a, b);
                    bool ok = strict
                        ? (!(anysat_u8[u][p] | anysat_u8[v][p]) && mx > 0.12f && mx < 0.93f && mn > 0.00045f)
                        : (!(risk_u8[u][p] | risk_u8[v][p]) && mx > 0.015f && mn > 0.00045f);
                    if (ok) {
                        pts.push_back({float(y), float(x), log2_5e4(a) - log2_5e4(b), std::pow(mx, 1.5f)});
                    }
                }
            }
        };
        collect(true);
        if (pts.size() < 5) collect(false);
        if (pts.empty()) continue;
        int k_cnt = std::min(int(pts.size()), 48);
        KDTree2D tree;
        tree.build(std::move(pts));
        parallel_for(n_uniq, 128, [&](int q0, int q1) {
            std::vector<KDTree2D::Neighbor> heap;
            heap.reserve(48);
            struct RW { float r, w; };
            RW arr[48];
            for (int qi = q0; qi < q1; ++qi) {
                tree.query_knn(float(uy[qi]), float(ux[qi]), k_cnt, heap);
                float min_d = std::numeric_limits<float>::infinity();
                double wsum = 0.0;
                for (int j = 0; j < k_cnt; ++j) {
                    float d = std::sqrt(heap[j].d2);
                    if (d < min_d) min_d = d;
                    const auto &pt = tree.pts[heap[j].idx];
                    float wt = pt.bright / std::pow(d + 1.f, 1.25f);
                    arr[j] = {pt.r, wt};
                    wsum += double(wt);
                }
                std::sort(arr, arr + k_cnt, [](const RW &a, const RW &b) { return a.r < b.r; });
                double cum = 0.0;
                float q50 = arr[k_cnt - 1].r, q85 = arr[k_cnt - 1].r, q15 = arr[k_cnt - 1].r;
                bool g15 = false, g50 = false, g85 = false;
                double mean_num = 0.0;
                for (int j = 0; j < k_cnt; ++j) {
                    cum += double(arr[j].w);
                    mean_num += double(arr[j].r) * double(arr[j].w);
                    if (!g15 && cum >= 0.15 * wsum) { q15 = arr[j].r; g15 = true; }
                    if (!g50 && cum >= 0.50 * wsum) { q50 = arr[j].r; g50 = true; }
                    if (!g85 && cum >= 0.85 * wsum) { q85 = arr[j].r; g85 = true; }
                }
                double av = mean_num / wsum;
                double var_num = 0.0;
                for (int j = 0; j < k_cnt; ++j) {
                    double df = double(arr[j].r) - av;
                    var_num += df * df * double(arr[j].w);
                }
                float sd = float(std::sqrt(std::max(0.0, var_num / wsum)));
                float ld = log2_5e4(1.f + min_d);
                float *dst_uv = P_ratio.data() + size_t(qi) * 54 + (u * 3 + v) * 6;
                float *dst_vu = P_ratio.data() + size_t(qi) * 54 + (v * 3 + u) * 6;
                dst_uv[0] = q50; dst_uv[1] = q85; dst_uv[2] = q15; dst_uv[3] = float(av); dst_uv[4] = sd; dst_uv[5] = ld;
                dst_vu[0] = -q50; dst_vu[1] = -q15; dst_vu[2] = -q85; dst_vu[3] = float(-av); dst_vu[4] = sd; dst_vu[5] = ld;
            }
        });
    }

    // shapeprofile -> shape_u (n_uniq x 27)
    std::vector<float> shape_u(size_t(n_uniq) * 27, 0.f);
    {
        auto measure_shape = [&](const uint8_t *m, int off) {
            CompStats cs = connected_components_8(m, H, W);
            dist_l2_mask5(m, buf_plane.data(), H, W, 0.f);
            std::vector<float> peak(size_t(cs.num), 0.f);
            std::vector<double> cov0(size_t(cs.num), 0.0), cov1(size_t(cs.num), 0.0), cov2(size_t(cs.num), 0.0);
            for (size_t p = 0; p < HW; ++p) {
                int32_t l = cs.labels[p];
                if (buf_plane[p] > peak[l]) peak[l] = buf_plane[p];
                cov0[l] += sat_u8[0][p];
                cov1[l] += sat_u8[1][p];
                cov2[l] += sat_u8[2][p];
            }
            for (int qi = 0; qi < n_uniq; ++qi) {
                size_t p = size_t(uy[qi]) * W + ux[qi];
                int32_t l = cs.labels[p];
                float *o = shape_u.data() + size_t(qi) * 27 + off;
                if (l == 0) {
                    for (int j = 0; j < 8; ++j) o[j] = 0.f;
                } else {
                    float cnt = float(std::max(1, cs.area[l]));
                    float ww = float(std::max(1, cs.width[l]));
                    float hh = float(std::max(1, cs.height[l]));
                    o[0] = log2_5e4(cnt);
                    o[1] = log2_5e4(std::min(ww, hh));
                    o[2] = cnt / (ww * hh);
                    o[3] = std::min(ww, hh) / std::max(ww, hh);
                    o[4] = log2_5e4(1.f + peak[l]);
                    o[5] = float(cov0[l] / double(cnt));
                    o[6] = float(cov1[l] / double(cnt));
                    o[7] = float(cov2[l] / double(cnt));
                }
                o[8] = buf_plane[p] / std::max(1.f, peak[l]);
            }
        };
        std::vector<uint8_t> m82(HW);
        for (size_t p = 0; p < HW; ++p) m82[p] = (std::max({a_pl[0][p], a_pl[1][p], a_pl[2][p]}) > 0.82f) ? 1 : 0;
        measure_shape(m82.data(), 0);
        measure_shape(sat_any_u8.data(), 9);
        measure_shape(sat_all_u8.data(), 18);
    }

    // Build wing (n_idx x 70), direct, least
    std::vector<float> wing(size_t(n_idx) * 70, 0.f);
    std::vector<float> b_direct(size_t(n_idx), 0.f), b_least(size_t(n_idx), 0.f);
    for (int i = 0; i < n_idx; ++i) {
        size_t pos = size_t(idx_y[i]) * W + idx_x[i];
        int qi = rev[i];
        int c = idx_c[i], mate = best_ch[i];
        bool full = is_full[i] != 0;
        const float *P = P_ratio.data() + size_t(qi) * 54;
        const float *R_c = P + c * 18;
        const float *sub = R_c + mate * 6;
        int other = full ? 0 : std::clamp(3 - c - mate, 0, 2);
        float detour = R_c[other * 6 + 0] + P[(other * 3 + mate) * 6 + 0];
        float lm = log2_5e4(a_pl[mate][pos]);
        float ratio = std::max(lm + sub[0], 0.f);
        float smooth = std::max(lm + sub[3], 0.f);
        float upper = std::max(lm + sub[1], 0.f);
        float via = std::max(lm + detour, 0.f);
        float bound = std::max({R_c[0], R_c[6], R_c[12]});
        float color = full ? bound : ratio;
        float tri = full ? bound : (0.5f * (ratio + via));
        float ctr[3];
        for (int u = 0; u < 3; ++u) {
            ctr[u] = (P[(u * 3 + 0) * 6] + P[(u * 3 + 1) * 6] + P[(u * 3 + 2) * 6]) / 3.f;
        }
        float least = full ? (ctr[c] - std::min({ctr[0], ctr[1], ctr[2]}))
                           : std::max(0.f, lm + (ctr[c] - ctr[mate]));

        float *w = wing.data() + size_t(i) * 70;
        std::memcpy(w, shape_u.data() + size_t(qi) * 27, 27 * sizeof(float));
        std::memcpy(w + 27, P + (0 * 3 + 1) * 6, 6 * sizeof(float));
        std::memcpy(w + 33, P + (0 * 3 + 2) * 6, 6 * sizeof(float));
        std::memcpy(w + 39, P + (1 * 3 + 2) * 6, 6 * sizeof(float));
        std::memcpy(w + 45, sub, 6 * sizeof(float));
        w[51] = float(c == 0); w[52] = float(c == 1); w[53] = float(c == 2);
        w[54] = float(sat_u8[0][pos]); w[55] = float(sat_u8[1][pos]); w[56] = float(sat_u8[2][pos]);
        w[57] = float(full);
        w[58] = log2_5e4(a_pl[0][pos]); w[59] = log2_5e4(a_pl[1][pos]); w[60] = log2_5e4(a_pl[2][pos]);
        w[61] = lm;
        w[62] = color; w[63] = tri; w[64] = least; w[65] = smooth;
        w[66] = upper; w[67] = via; w[68] = bound;
        w[69] = std::fabs(detour - sub[0]);
        b_direct[i] = clampf(color, 0.f, 7.f);
        b_least[i] = clampf(least, 0.f, 7.f);
    }

    // Reconcile Stage B (if sky_night > 0)
    std::vector<float> B_pred = A_pred;
    if (sky_night > 0.f) {
        parallel_for(n_idx, 128, [&](int i0, int i1) {
            float buf[112];
            for (int i = i0; i < i1; ++i) {
                const float *xe = X_extra.data() + size_t(i) * 163;
                const float *w = wing.data() + size_t(i) * 70;
                const int f = is_full[i] ? 1 : 0;

                // B.resid (geometry: near[:19] + wing(70) = 89, residual=True)
                std::memcpy(buf, xe, 19 * sizeof(float));
                std::memcpy(buf + 19, w, 70 * sizeof(float));
                float q_resid = clampf(float(model.hgb[H_B_RESID_0 + f].predict_row(buf)) + b_direct[i], 0.f, 7.f);

                // B.forest & B.cap (compact: near[:42] + wing(70) = 112)
                std::memcpy(buf, xe, 42 * sizeof(float));
                std::memcpy(buf + 42, w, 70 * sizeof(float));
                float q_forest = clampf(float(model.et[E_B_FOREST_0 + f].predict_scalar(buf)), 0.f, 7.f);
                float q_cap = clampf(float(model.hgb[H_B_CAP_0 + f].predict_row(buf)), 0.f, 7.f);

                // props(d) & reconcile
                float closure = std::fabs(w[27] + w[39] - w[33]);
                float sp2 = (w[31] * w[31] + w[37] * w[37] + w[43] * w[43]) / 3.f;
                float var = sp2 + closure * closure;
                float color_dir = 0.5f * (b_direct[i] + b_least[i]);
                float ratio_var = var / (0.60f * 0.60f);
                float trust = 1.f / (1.f + ratio_var * ratio_var);
                float est = A_pred[i];
                float plateau = f ? std::max(color_dir, est) : color_dir;
                float z = lightblend(est, plateau, trust * sky_night);
                float logavg = (q_resid + q_forest + q_cap) / 3.f;
                float amount = 0.5f * std::max(0.f, sky_night - sky_expert) * float(f);
                B_pred[i] = clampf(lightblend(z, logavg, amount), 0.f, 7.f);
            }
        });
    }

    // Blend A and B using w6 = ev_weight(ev, 6.0)
    std::vector<float> Z_pred(N);
    if (w6 == 1.f) Z_pred = B_pred;
    else if (w6 == 0.f) Z_pred = A_pred;
    else {
        for (int i = 0; i < n_idx; ++i) Z_pred[i] = lightblend(A_pred[i], B_pred[i], w6);
    }

    // =========================================================================
    // 6. Stage D (`rings15.ring_profile` + `coreD15` + `single15.combine`)
    // =========================================================================
    if (w4 > 0.f && any_full) {
        // Build index triplets (r0, r1, r2) for fully-clipped tiles
        // Note: idx is ordered lexicographically by (y, x, c) in standard calls,
        // so full & c==0 has c==1 at idx+1 and c==2 at idx+2. Handle general order too!
        std::vector<std::array<int32_t, 3>> triplets;
        {
            std::vector<std::array<int32_t, 3>> by_uniq(size_t(n_uniq), {-1, -1, -1});
            for (int i = 0; i < n_idx; ++i) {
                if (is_full[i]) by_uniq[rev[i]][idx_c[i]] = i;
            }
            for (int i = 0; i < n_idx; ++i) {
                if (is_full[i] && idx_c[i] == 0) {
                    auto t = by_uniq[rev[i]];
                    if (t[0] >= 0 && t[1] >= 0 && t[2] >= 0) triplets.push_back(t);
                }
            }
        }
        if (!triplets.empty()) {
            // rings15.ring_profile
            std::vector<uint8_t> m85(HW);
            for (size_t p = 0; p < HW; ++p) {
                m85[p] = (std::max({a_pl[0][p], a_pl[1][p], a_pl[2][p]}) > 0.85f) ? 1 : 0;
            }
            CompStats rcs = connected_components_8(m85.data(), H, W);
            const int num = rcs.num;
            std::vector<float> depth85(HW);
            dist_l2_mask5(m85.data(), depth85.data(), H, W, 0.f);
            std::vector<float> thick(size_t(num), 0.f);
            for (size_t p = 0; p < HW; ++p) {
                int32_t l = rcs.labels[p];
                if (depth85[p] > thick[l]) thick[l] = depth85[p];
            }

            // Native 4H x 4W site mask & nearest-component EDT
            std::vector<uint8_t> nat_gt97(HW4), site_u8(HW4);
            bool any_site = false;
            for (int y4 = 0; y4 < H4; ++y4) {
                int y = y4 >> 2;
                for (int x4 = 0; x4 < W4; ++x4) {
                    size_t p4 = size_t(y4) * W4 + x4;
                    float mx = std::max({L[3 * p4], L[3 * p4 + 1], L[3 * p4 + 2]});
                    uint8_t gt = mx > 0.97f ? 1 : 0;
                    nat_gt97[p4] = gt;
                    uint8_t st = (gt && rcs.labels[size_t(y) * W + (x4 >> 2)] != 0) ? 1 : 0;
                    site_u8[p4] = st;
                    if (st) any_site = true;
                }
            }
            if (!any_site) {
                for (int y4 = 0; y4 < H4; ++y4) {
                    int y = y4 >> 2;
                    for (int x4 = 0; x4 < W4; ++x4) {
                        site_u8[size_t(y4) * W4 + x4] = rcs.labels[size_t(y) * W + (x4 >> 2)] != 0 ? 1 : 0;
                    }
                }
            }
            std::vector<float> dist4(HW4);
            std::vector<int32_t> ny4(HW4), nx4(HW4);
            exact_edt_2d(site_u8.data(), H4, W4, dist4.data(), ny4.data(), nx4.data());

            // Accumulate 6 radial zones [0..5] per component & channel
            const float bounds[7] = {0.f, 1.5f, 3.5f, 7.5f, 15.5f, 31.5f, 63.5f};
            const size_t ZN = size_t(6) * size_t(num);
            std::vector<double> z_cnt(ZN, 0.0);
            std::array<std::vector<double>, 3> z_sum, z_logsum, z_log2sum;
            for (int j = 0; j < 3; ++j) {
                z_sum[j].assign(ZN, 0.0);
                z_logsum[j].assign(ZN, 0.0);
                z_log2sum[j].assign(ZN, 0.0);
            }
            for (size_t p4 = 0; p4 < HW4; ++p4) {
                if (nat_gt97[p4]) continue;
                float dv = dist4[p4];
                if (dv <= 0.f || dv > 63.5f) continue;
                // np.searchsorted(boundaries, dist)
                int z = 0;
                while (z < 7 && bounds[z] < dv) ++z;
                if (z <= 0 || z >= 7) continue;
                int sup = rcs.labels[size_t(ny4[p4] >> 2) * W + (nx4[p4] >> 2)];
                if (sup <= 0) continue;
                size_t bin = size_t(z - 1) * size_t(num) + size_t(sup);
                z_cnt[bin] += 1.0;
                for (int j = 0; j < 3; ++j) {
                    float v = L[3 * p4 + j];
                    double lv = double(log2_5e4(v));
                    z_sum[j][bin] += double(v);
                    z_logsum[j][bin] += lv;
                    z_log2sum[j][bin] += lv * lv;
                }
            }
            dist4.clear(); dist4.shrink_to_fit();
            ny4.clear(); ny4.shrink_to_fit();
            nx4.clear(); nx4.shrink_to_fit();

            // Component sums over 8x8 grid
            std::array<std::vector<double>, 3> c_sat, c_any, c_a, c_a2;
            for (int j = 0; j < 3; ++j) {
                c_sat[j].assign(size_t(num), 0.0);
                c_any[j].assign(size_t(num), 0.0);
                c_a[j].assign(size_t(num), 0.0);
                c_a2[j].assign(size_t(num), 0.0);
            }
            for (size_t p = 0; p < HW; ++p) {
                int l = rcs.labels[p];
                for (int j = 0; j < 3; ++j) {
                    c_sat[j][l] += sat_u8[j][p];
                    c_any[j][l] += anysat_u8[j][p];
                    c_a[j][l] += a_pl[j][p];
                    c_a2[j][l] += a2_pl[j][p];
                }
            }

            // Build component descriptor matrix P_ring (num x 91)
            std::vector<float> P_ring(size_t(num) * 91, 0.f);
            std::vector<float> med_ring(ZN * 3, 0.f);
            for (int l = 0; l < num; ++l) {
                float area = float(std::max(1, rcs.area[l]));
                float rad = 4.f * std::sqrt(area / 3.14159265358979323846f);
                float ww = float(rcs.width[l]), hh = float(rcs.height[l]);
                float ecc = std::min(ww, hh) / std::max(1.f, std::max(ww, hh));
                float fill = area / std::max(1.f, ww * hh);
                float *pr = P_ring.data() + size_t(l) * 91;
                int col = 0;
                pr[col++] = log2_5e4(rad);
                pr[col++] = log2_5e4(thick[l] + 1.f);
                pr[col++] = ecc;
                pr[col++] = fill;
                for (int j = 0; j < 3; ++j) {
                    float sa = float(c_a[j][l] / double(area));
                    float sa2 = float(c_a2[j][l] / double(area));
                    pr[col++] = float(c_sat[j][l] / double(area));
                    pr[col++] = float(c_any[j][l] / double(area));
                    pr[col++] = sa;
                    pr[col++] = std::sqrt(std::max(0.f, sa2 - sa * sa));
                }
                float mj[3][6];
                for (int j = 0; j < 3; ++j) {
                    for (int k = 0; k < 6; ++k) {
                        size_t bin = size_t(k) * num + l;
                        double safe = std::max(1.0, z_cnt[bin]);
                        float m = float(z_sum[j][bin] / safe);
                        double zz = z_logsum[j][bin] / safe;
                        float dv = float(std::sqrt(std::max(0.0, z_log2sum[j][bin] / safe - zz * zz)));
                        mj[j][k] = m;
                        med_ring[bin * 3 + j] = m;
                        pr[col++] = log2_5e4(m);
                        pr[col++] = dv;
                    }
                    pr[col++] = log2_5e4(mj[j][0]) - log2_5e4(mj[j][2]);
                    pr[col++] = log2_5e4(mj[j][1]) - log2_5e4(mj[j][4]);
                    pr[col++] = log2_5e4(mj[j][2]) - log2_5e4(mj[j][5]);
                    float c0 = std::max(0.f, mj[j][0] - mj[j][5]);
                    float c1 = std::max(0.f, mj[j][1] - mj[j][5]);
                    float c2 = std::max(0.f, mj[j][2] - mj[j][5]);
                    float c3 = std::max(0.f, mj[j][3] - mj[j][5]);
                    pr[col++] = log2_5e4(c0);
                    pr[col++] = log2_5e4(c1);
                    pr[col++] = log2_5e4(c2);
                    pr[col++] = log2_5e4(c3);
                    pr[col++] = log2_5e4(c0) - log2_5e4(c2);
                    pr[col++] = log2_5e4(c1) - log2_5e4(c3);
                }
                const int z_sel[3] = {0, 2, 4};
                for (int zi = 0; zi < 3; ++zi) {
                    int k = z_sel[zi];
                    double cnt_k = z_cnt[size_t(k) * num + l];
                    pr[col++] = log2_5e4(mj[0][k]) - log2_5e4(mj[1][k]);
                    pr[col++] = log2_5e4(mj[2][k]) - log2_5e4(mj[1][k]);
                    pr[col++] = log2_5e4(1.f + float(cnt_k) / std::max(1.f, rad));
                    pr[col++] = log2_5e4(1.f + float(cnt_k) / std::max(1.f, area));
                }
            }

            // Connected components of sat_all for single15.combine trust weight
            CompStats sat_all_cc = connected_components_8(sat_all_u8.data(), H, W);
            const int n_trip = int(triplets.size());
            const int edges_at[8] = {4, 6, 10, 14, 19, 24, 29, 34};

            parallel_for(n_trip, 128, [&](int t0, int t1) {
                float x_compact[139];
                float x_near[106];
                for (int ti = t0; ti < t1; ++ti) {
                    int i0 = triplets[ti][0], i1 = triplets[ti][1], i2 = triplets[ti][2];
                    size_t pos = size_t(idx_y[i0]) * W + idx_x[i0];
                    int l = rcs.labels[pos];

                    // D.shrink: compact = [R(91), geo(27), hue(18), color(3)] = 139
                    std::memcpy(x_compact, P_ring.data() + size_t(l) * 91, 91 * sizeof(float));
                    std::memcpy(x_compact + 91, wing.data() + size_t(i0) * 70, 27 * sizeof(float));
                    std::memcpy(x_compact + 118, wing.data() + size_t(i0) * 70 + 27, 18 * sizeof(float));
                    float col3[3] = {b_direct[i0], b_direct[i1], b_direct[i2]};
                    x_compact[136] = col3[0]; x_compact[137] = col3[1]; x_compact[138] = col3[2];

                    float d_shrink[3];
                    model.ridge.predict_rgb(x_compact, d_shrink);
                    for (int k = 0; k < 3; ++k) d_shrink[k] = clampf(d_shrink[k] + col3[k], 0.f, 7.f);

                    // D.native: near = [native(35), edges(24), broad(26), hue(18), color(3)] = 106
                    std::memcpy(x_near, Q_native.data() + size_t(i0) * 110, 35 * sizeof(float));
                    int off = 35;
                    int ids[3] = {i0, i1, i2};
                    for (int k = 0; k < 3; ++k) {
                        const float *qk = Q_native.data() + size_t(ids[k]) * 110;
                        for (int e = 0; e < 8; ++e) x_near[off++] = qk[edges_at[e]];
                    }
                    std::memcpy(x_near + 59, X_extra.data() + size_t(i0) * 163 + 19, 26 * sizeof(float));
                    std::memcpy(x_near + 85, wing.data() + size_t(i0) * 70 + 27, 18 * sizeof(float));
                    x_near[103] = col3[0]; x_near[104] = col3[1]; x_near[105] = col3[2];

                    float d_native[3];
                    model.et[E_D_NATIVE].predict_rgb(x_near, d_native);
                    for (int k = 0; k < 3; ++k) d_native[k] = clampf(d_native[k] + col3[k], 0.f, 7.f);

                    float cnt_all = float(sat_all_cc.area[sat_all_cc.labels[pos]]);
                    float trust = 0.5f * w4 * (cnt_all / (cnt_all + 16.f));
                    for (int k = 0; k < 3; ++k) {
                        float avg_d = 0.5f * (d_shrink[k] + d_native[k]);
                        Z_pred[ids[k]] = lightblend(Z_pred[ids[k]], avg_d, trust);
                    }
                }
            });
        }
    }

    for (int i = 0; i < n_idx; ++i) {
        out_pred_ev[i] = clampf(Z_pred[i], 0.f, 7.f);
    }
    return true;
}

// Compact highlight excess map produced once per RAW, reused across preview, zoom tiles, and export.
struct RecoveryMap {
    int raw_h = 0, raw_w = 0;
    int H = 0, W = 0;
    int bin = 1;                 // 1 for <=7000px edge, 2 for ultra-high-res sensors (e.g. 102 MP)
    int flip = 0;
    bool active = false;
    float cam_to_rec2020[9]{};   // row-major 3x3: rec2020_rgb * rgb_cam * diag(wb / dmax)
    std::vector<float> delta_cam; // H * W * 3: max(0, exp2(pred_ev) - 1) on clipped channels
    std::vector<int32_t> mask_tile_idx; // H * W: -1 if inactive, else index into clip_mask_tiles
    std::vector<uint8_t> clip_mask_tiles; // K * 16 * 3: 4x4 sub-tile smoothstep clip weights [0..255]
};

// Analyze a single RAW sensor mosaic (Bayer 2x2 or X-Trans 6x6) and produce a compact RecoveryMap.
inline bool analyze_raw(const Model &model,
                        const uint16_t *raw_vis, int vis_h, int vis_w, int raw_stride,
                        const uint8_t *pattern, int pat_h, int pat_w,
                        const float black[4], float white, const float nom_white[4],
                        const float cam_to_rec2020[9], int flip,
                        double aperture, double seconds, double iso,
                        RecoveryMap &out) {
    using namespace detail;
    out = RecoveryMap{};
    if (!model.valid || !raw_vis || vis_h < 16 || vis_w < 16 || raw_stride < vis_w) return false;
    if (!((pat_h == 2 && pat_w == 2) || (pat_h == 6 && pat_w == 6))) return false;

    const bool is_bayer = (pat_h == 2 && pat_w == 2);
    const int bin = (is_bayer && std::max(vis_h, vis_w) > 7000) ? 2 : 1;
    const int cell = 8 * bin;
    const int H = vis_h / cell;
    const int W = vis_w / cell;
    if (H < 2 || W < 2) return false;

    out.raw_h = vis_h;
    out.raw_w = vis_w;
    out.H = H;
    out.W = W;
    out.bin = bin;
    out.flip = flip;
    std::memcpy(out.cam_to_rec2020, cam_to_rec2020, sizeof(out.cam_to_rec2020));

    float base[4], span[4], pin[4], risk_thr[4];
    for (int k = 0; k < 4; ++k) {
        base[k] = black[k];
        float top = white > base[k] + 1.f ? white : base[k] + 1.f;
        float nom = (nom_white && nom_white[k] > base[k] + 1.f && nom_white[k] < top) ? nom_white[k] : top;
        span[k] = top - base[k];
        pin[k] = base[k] + 0.990f * span[k];
        risk_thr[k] = base[k] + 0.85f * (nom - base[k]);
    }

    const size_t HW = size_t(H) * W;
    std::vector<float> inc(HW * 3, 0.f);
    std::vector<uint8_t> sat(HW * 3, 0), anysat(HW * 3, 0), risk(HW * 3, 0);

    // 1. Build 8x8 (or 16x16 for bin=2) tile statistics directly from raw mosaic
    parallel_for(H, 16, [&](int ty0, int ty1) {
        for (int ty = ty0; ty < ty1; ++ty) {
            for (int tx = 0; tx < W; ++tx) {
                double sum4[4]{};
                int cnt4[4]{};
                int sat4[4]{};
                int rsk4[4]{};
                int y_start = ty * cell;
                int x_start = tx * cell;
                for (int dy = 0; dy < cell; ++dy) {
                    const uint16_t *row = raw_vis + size_t(y_start + dy) * raw_stride + x_start;
                    int py = (y_start + dy) % pat_h;
                    for (int dx = 0; dx < cell; ++dx) {
                        int c4 = pattern[py * pat_w + ((x_start + dx) % pat_w)] & 3;
                        float val = float(row[dx]);
                        sum4[c4] += double(val);
                        ++cnt4[c4];
                        if (val >= pin[c4]) ++sat4[c4];
                        if (val >= risk_thr[c4]) ++rsk4[c4];
                    }
                }
                size_t pos = size_t(ty) * W + tx;
                auto ch_mean = [&](int c4) -> float {
                    return cnt4[c4] > 0 ? float((sum4[c4] / double(cnt4[c4]) - base[c4]) / span[c4]) : 0.f;
                };
                // R=0, G=(1 and 3 if present), B=2
                inc[3 * pos + 0] = ch_mean(0);
                if (cnt4[3] > 0) {
                    inc[3 * pos + 1] = 0.5f * (ch_mean(1) + ch_mean(3));
                    sat[3 * pos + 1] = (sat4[1] == cnt4[1] && sat4[3] == cnt4[3]) ? 1 : 0;
                    anysat[3 * pos + 1] = (sat4[1] > 0 || sat4[3] > 0) ? 1 : 0;
                    risk[3 * pos + 1] = (rsk4[1] > 0 || rsk4[3] > 0) ? 1 : 0;
                } else {
                    inc[3 * pos + 1] = ch_mean(1);
                    sat[3 * pos + 1] = (cnt4[1] > 0 && sat4[1] == cnt4[1]) ? 1 : 0;
                    anysat[3 * pos + 1] = (sat4[1] > 0) ? 1 : 0;
                    risk[3 * pos + 1] = (rsk4[1] > 0) ? 1 : 0;
                }
                inc[3 * pos + 2] = ch_mean(2);
                sat[3 * pos + 0] = (cnt4[0] > 0 && sat4[0] == cnt4[0]) ? 1 : 0;
                sat[3 * pos + 2] = (cnt4[2] > 0 && sat4[2] == cnt4[2]) ? 1 : 0;
                anysat[3 * pos + 0] = (sat4[0] > 0) ? 1 : 0;
                anysat[3 * pos + 2] = (sat4[2] > 0) ? 1 : 0;
                risk[3 * pos + 0] = (rsk4[0] > 0) ? 1 : 0;
                risk[3 * pos + 2] = (rsk4[2] > 0) ? 1 : 0;
            }
        }
    });

    // 2. Collect ALL eligible clipped (y, x, c) tiles (NO 1/7th calibration reserve holes!)
    std::vector<int32_t> idx_y, idx_x, idx_c;
    for (int ty = 0; ty < H; ++ty) {
        for (int tx = 0; tx < W; ++tx) {
            size_t pos = size_t(ty) * W + tx;
            bool s0 = sat[3 * pos], s1 = sat[3 * pos + 1], s2 = sat[3 * pos + 2];
            bool r0 = risk[3 * pos], r1 = risk[3 * pos + 1], r2 = risk[3 * pos + 2];
            bool any_s = s0 || s1 || s2;
            bool all_s = s0 && s1 && s2;
            bool any_safe = (!r0) || (!r1) || (!r2);
            if ((any_s && any_safe) || all_s) {
                for (int c = 0; c < 3; ++c) {
                    if (sat[3 * pos + c]) {
                        idx_y.push_back(ty);
                        idx_x.push_back(tx);
                        idx_c.push_back(c);
                    }
                }
            }
        }
    }
    if (idx_y.empty()) {
        out.active = false;
        return true;
    }

    // 3. Build 2-site native linear camera RGB L (4H x 4W x 3)
    const int H4 = 4 * H, W4 = 4 * W;
    const int step2 = 2 * bin;
    std::vector<float> L(size_t(H4) * W4 * 3, 0.f);
    if (is_bayer) {
        parallel_for(H4, 64, [&](int y0, int y1) {
            for (int y4 = y0; y4 < y1; ++y4) {
                for (int x4 = 0; x4 < W4; ++x4) {
                    float sum4[4]{};
                    int cnt4[4]{};
                    int any_pin[4]{};
                    int ys = y4 * step2, xs = x4 * step2;
                    for (int dy = 0; dy < step2; ++dy) {
                        const uint16_t *row = raw_vis + size_t(ys + dy) * raw_stride + xs;
                        int py = (ys + dy) & 1;
                        for (int dx = 0; dx < step2; ++dx) {
                            int c4 = pattern[py * 2 + ((xs + dx) & 1)] & 3;
                            float v = float(row[dx]);
                            sum4[c4] += v;
                            ++cnt4[c4];
                            if (v >= pin[c4]) ++any_pin[c4];
                        }
                    }
                    auto norm = [&](int c4) -> float {
                        if (cnt4[c4] <= 0) return 0.f;
                        if (any_pin[c4] == cnt4[c4]) return 1.f;
                        return clampf((sum4[c4] / float(cnt4[c4]) - base[c4]) / span[c4], 0.f, 1.f);
                    };
                    size_t p4 = size_t(y4) * W4 + x4;
                    L[3 * p4 + 0] = norm(0);
                    L[3 * p4 + 1] = cnt4[3] > 0 ? 0.5f * (norm(1) + norm(3)) : norm(1);
                    L[3 * p4 + 2] = norm(2);
                }
            }
        });
    } else {
        // X-Trans 6x6: 3x3 window centered at (2*y4, 2*x4) matching native15.py
        parallel_for(H4, 64, [&](int y0, int y1) {
            for (int y4 = y0; y4 < y1; ++y4) {
                int cy = y4 * 2;
                for (int x4 = 0; x4 < W4; ++x4) {
                    int cx = x4 * 2;
                    float sum3[3]{};
                    int cnt3[3]{};
                    for (int dy = -1; dy <= 1; ++dy) {
                        int sy = reflect101_index(cy + dy, vis_h);
                        const uint16_t *row = raw_vis + size_t(sy) * raw_stride;
                        int py = sy % 6;
                        for (int dx = -1; dx <= 1; ++dx) {
                            int sx = reflect101_index(cx + dx, vis_w);
                            int c4 = pattern[py * 6 + (sx % 6)] & 3;
                            int c3 = (c4 == 3) ? 1 : c4;
                            sum3[c3] += float(row[sx]);
                            ++cnt3[c3];
                        }
                    }
                    size_t p4 = size_t(y4) * W4 + x4;
                    for (int c = 0; c < 3; ++c) {
                        float mean = cnt3[c] > 0 ? (sum3[c] / float(cnt3[c])) : base[c];
                        L[3 * p4 + c] = (mean >= pin[c]) ? 1.f : clampf((mean - base[c]) / span[c], 0.f, 1.f);
                    }
                }
            }
        });
    }

    // 4. Run exact frozen 15D inference on all eligible clipped tiles
    std::vector<float> pred_ev(idx_y.size(), 0.f);
    if (!infer_indices(model, H, W, inc.data(), sat.data(), anysat.data(), risk.data(), L.data(),
                       aperture, seconds, iso, int(idx_y.size()),
                       idx_y.data(), idx_x.data(), idx_c.data(), pred_ev.data())) {
        return false;
    }

    // 5. Populate excess camera radiance delta_cam (H * W * 3) and sparse native smoothstep clip masks
    out.delta_cam.assign(HW * 3, 0.f);
    bool any_pos = false;
    for (size_t i = 0; i < idx_y.size(); ++i) {
        float excess = std::max(0.f, std::exp2(pred_ev[i]) - 1.f);
        if (excess > 1.e-4f) {
            out.delta_cam[(size_t(idx_y[i]) * W + idx_x[i]) * 3 + idx_c[i]] = excess;
            any_pos = true;
        }
    }
    if (!any_pos) {
        out.delta_cam.clear();
        out.active = false;
        return true;
    }

    // Propagate delta_cam to any edge-clipped tile (anysat & !sat) from immediate 3x3 neighbor
    // so sub-tile clipped edges smoothly receive the emitter's reconstructed radiance without seams.
    std::vector<float> delta_filled = out.delta_cam;
    for (int ty = 0; ty < H; ++ty) {
        for (int tx = 0; tx < W; ++tx) {
            size_t pos = size_t(ty) * W + tx;
            for (int c = 0; c < 3; ++c) {
                if (delta_filled[3 * pos + c] > 0.f || !anysat[3 * pos + c]) continue;
                float best = 0.f;
                for (int dy = -1; dy <= 1; ++dy) {
                    int ny = ty + dy;
                    if (ny < 0 || ny >= H) continue;
                    for (int dx = -1; dx <= 1; ++dx) {
                        int nx = tx + dx;
                        if (nx < 0 || nx >= W) continue;
                        float v = out.delta_cam[(size_t(ny) * W + nx) * 3 + c];
                        if (v > best) best = v;
                    }
                }
                if (best > 0.f) delta_filled[3 * pos + c] = best;
            }
        }
    }
    out.delta_cam.swap(delta_filled);

    // Store compact uint8 smoothstep clip masks ONLY for active tiles (and their 1-tile border)
    out.mask_tile_idx.assign(HW, -1);
    int32_t next_slot = 0;
    for (int ty = 0; ty < H; ++ty) {
        for (int tx = 0; tx < W; ++tx) {
            bool near_active = false;
            for (int dy = -1; dy <= 1 && !near_active; ++dy) {
                int ny = ty + dy;
                if (ny < 0 || ny >= H) continue;
                for (int dx = -1; dx <= 1; ++dx) {
                    int nx = tx + dx;
                    if (nx < 0 || nx >= W) continue;
                    size_t np = size_t(ny) * W + nx;
                    if (out.delta_cam[3 * np] > 0.f || out.delta_cam[3 * np + 1] > 0.f || out.delta_cam[3 * np + 2] > 0.f) {
                        near_active = true;
                        break;
                    }
                }
            }
            if (near_active) out.mask_tile_idx[size_t(ty) * W + tx] = next_slot++;
        }
    }
    out.clip_mask_tiles.assign(size_t(next_slot) * 16 * 3, 0);
    for (int ty = 0; ty < H; ++ty) {
        for (int tx = 0; tx < W; ++tx) {
            int32_t slot = out.mask_tile_idx[size_t(ty) * W + tx];
            if (slot < 0) continue;
            uint8_t *dst_m = out.clip_mask_tiles.data() + size_t(slot) * 48;
            for (int sy = 0; sy < 4; ++sy) {
                for (int sx = 0; sx < 4; ++sx) {
                    size_t p4 = size_t(ty * 4 + sy) * W4 + (tx * 4 + sx);
                    for (int c = 0; c < 3; ++c) {
                        float w = smoothstep(0.88f, 0.99f, L[3 * p4 + c]);
                        dst_m[(sy * 4 + sx) * 3 + c] = uint8_t(std::lround(w * 255.f));
                    }
                }
            }
        }
    }

    out.active = true;
    return true;
}

// Add recovered excess radiance in-place onto a display-oriented linear Rec.2020 region (x, y, w, h)
// of a full display image (full_w, full_h), scaling added excess by `gain` (= exp2(anchor)).
// Apply BEFORE CameraCurve so highlight recovery and camera curve compose identically on Mac and iPad.
inline void apply_region(const RecoveryMap &map,
                         int full_w, int full_h,
                         int x, int y, int w, int h,
                         float gain,
                         float *rgb2020) {
    using namespace detail;
    if (!map.active || !rgb2020 || w <= 0 || h <= 0 || full_w <= 0 || full_h <= 0) return;
    const int raw_w = map.raw_w, raw_h = map.raw_h;
    const int H = map.H, W = map.W;
    const int flip = map.flip;
    const float inv_cell = 1.f / float(8 * map.bin);
    const float inv_sub = 1.f / float(2 * map.bin);
    const float *M = map.cam_to_rec2020;

    // Display full dimensions (swapped if flip & 4)
    const float sx_scale = float((flip & 4) ? raw_h : raw_w) / float(full_w);
    const float sy_scale = float((flip & 4) ? raw_w : raw_h) / float(full_h);

    auto sample_mask = [&](int y4, int x4, int c) -> float {
        y4 = std::clamp(y4, 0, 4 * H - 1);
        x4 = std::clamp(x4, 0, 4 * W - 1);
        int ty = y4 >> 2, tx = x4 >> 2;
        int32_t slot = map.mask_tile_idx[size_t(ty) * W + tx];
        if (slot < 0) return 0.f;
        int sy = y4 & 3, sx = x4 & 3;
        return float(map.clip_mask_tiles[size_t(slot) * 48 + (sy * 4 + sx) * 3 + c]) * (1.f / 255.f);
    };

    parallel_for(h, 32, [&](int ry0, int ry1) {
        for (int ry = ry0; ry < ry1; ++ry) {
            float *row = rgb2020 + size_t(ry) * w * 3;
            float dy_disp = (float(y + ry) + 0.5f) * sy_scale;
            for (int rx = 0; rx < w; ++rx) {
                float dx_disp = (float(x + rx) + 0.5f) * sx_scale;
                // Invert LibRaw's RawView orientation transform back to sensor coordinates (sx, sy)
                float sx = dx_disp, sy = dy_disp;
                if (flip & 4) std::swap(sx, sy);
                if (flip & 2) sy = float(raw_h) - sy;
                if (flip & 1) sx = float(raw_w) - sx;

                int ty_near = std::clamp(int(sy * inv_cell), 0, H - 1);
                int tx_near = std::clamp(int(sx * inv_cell), 0, W - 1);
                if (map.mask_tile_idx[size_t(ty_near) * W + tx_near] < 0) continue;

                // Bilinear sample smoothstep clip mask on 2-site grid
                float fy4 = sy * inv_sub - 0.5f;
                float fx4 = sx * inv_sub - 0.5f;
                int y40 = int(std::floor(fy4)), x40 = int(std::floor(fx4));
                float wy4 = fy4 - float(y40), wx4 = fx4 - float(x40);
                float mask3[3];
                bool any_m = false;
                for (int c = 0; c < 3; ++c) {
                    float m00 = sample_mask(y40, x40, c);
                    float m01 = sample_mask(y40, x40 + 1, c);
                    float m10 = sample_mask(y40 + 1, x40, c);
                    float m11 = sample_mask(y40 + 1, x40 + 1, c);
                    float mv = (m00 * (1.f - wx4) + m01 * wx4) * (1.f - wy4) +
                               (m10 * (1.f - wx4) + m11 * wx4) * wy4;
                    mask3[c] = mv;
                    if (mv > 1.e-4f) any_m = true;
                }
                if (!any_m) continue;

                // Bilinear sample delta_cam on 8-site tile grid (ignoring zero neighbors so boundaries stay crisp)
                float fty = sy * inv_cell - 0.5f;
                float ftx = sx * inv_cell - 0.5f;
                int ty0 = int(std::floor(fty)), tx0 = int(std::floor(ftx));
                float wty = fty - float(ty0), wtx = ftx - float(tx0);
                int ty_c0 = std::clamp(ty0, 0, H - 1), ty_c1 = std::clamp(ty0 + 1, 0, H - 1);
                int tx_c0 = std::clamp(tx0, 0, W - 1), tx_c1 = std::clamp(tx0 + 1, 0, W - 1);
                float wt[4] = {(1.f - wtx) * (1.f - wty), wtx * (1.f - wty),
                               (1.f - wtx) * wty, wtx * wty};
                size_t p[4] = {size_t(ty_c0) * W + tx_c0, size_t(ty_c0) * W + tx_c1,
                               size_t(ty_c1) * W + tx_c0, size_t(ty_c1) * W + tx_c1};

                float dcam[3] = {0.f, 0.f, 0.f};
                bool any_d = false;
                for (int c = 0; c < 3; ++c) {
                    if (mask3[c] <= 1.e-4f) continue;
                    float num = 0.f, den = 0.f;
                    for (int q = 0; q < 4; ++q) {
                        float dv = map.delta_cam[3 * p[q] + c];
                        if (dv > 0.f) {
                            num += wt[q] * dv;
                            den += wt[q];
                        }
                    }
                    if (den > 0.f) {
                        dcam[c] = (num / den) * mask3[c];
                        any_d = true;
                    }
                }
                if (!any_d) continue;

                float d0 = (M[0] * dcam[0] + M[1] * dcam[1] + M[2] * dcam[2]) * gain;
                float d1 = (M[3] * dcam[0] + M[4] * dcam[1] + M[5] * dcam[2]) * gain;
                float d2 = (M[6] * dcam[0] + M[7] * dcam[1] + M[8] * dcam[2]) * gain;
                float *pix = row + size_t(rx) * 3;
                pix[0] = std::max(0.f, pix[0] + d0);
                pix[1] = std::max(0.f, pix[1] + d1);
                pix[2] = std::max(0.f, pix[2] + d2);
            }
        }
    });
}

// Compute LibRaw's exact linear camera-RGB -> Rec.2020 matrix:
//   M = LibRaw_constants::rec2020_rgb * rgb_cam * diag(wb / max(wb))
// matching LibRaw::scale_colors (highlight=2) + LibRaw::convert_to_rgb (output_color=8).
inline void build_cam_to_rec2020(const float rgb_cam[9], const float wb_in[4], float out_m[9]) {
    static constexpr double REC2020_RGB[3][3] = {
        {0.627452, 0.329249, 0.043299},
        {0.069109, 0.919531, 0.011360},
        {0.016398, 0.088030, 0.895572},
    };
    double wb[4] = {wb_in[0], wb_in[1], wb_in[2], wb_in[3]};
    if (!(wb[1] > 0.0)) wb[1] = 1.0;
    if (!(wb[0] > 0.0)) wb[0] = wb[1];
    if (!(wb[2] > 0.0)) wb[2] = wb[1];
    if (!(wb[3] > 0.0)) wb[3] = wb[1];
    double dmax = std::max({wb[0], wb[1], wb[2], wb[3]});
    double wnorm[3] = {wb[0] / dmax, wb[1] / dmax, wb[2] / dmax};
    for (int i = 0; i < 3; ++i) {
        for (int j = 0; j < 3; ++j) {
            double s = 0.0;
            for (int k = 0; k < 3; ++k) s += REC2020_RGB[i][k] * double(rgb_cam[k * 3 + j]);
            out_m[i * 3 + j] = float(s * wnorm[j]);
        }
    }
}

} // namespace fc15d
