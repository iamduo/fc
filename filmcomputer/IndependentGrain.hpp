#pragma once

// R10 grain shared by the independent E100 versions. See research/e100/pack_grain.py
// for the record layout and emulsion.py for the physical lattice model.
#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <istream>
#include <new>
#include <stdexcept>
#include <vector>
#ifdef __APPLE__
#include <dispatch/dispatch.h>
#endif

namespace fcfilm {
class Grain {
    using Quad = float __attribute__((vector_size(16)));
    using U64 = std::uint64_t;
    double reference[3], response[3], widths[2][3], coupling, coarseGain;
    float envelope[27], projection[6][4][3];
    std::vector<float> normal;

    template<class Work>
    static void parallel(int count, Work work) {
#ifdef __APPLE__
        if (count > 1) {
            // Propagate failed tile allocations back to the host on this thread.
            std::atomic<bool> failed{false};
            auto run = [&](size_t i) {
                try { work(int(i)); }
                catch (const std::bad_alloc &) { failed = true; }
            };
            dispatch_apply_f(count, DISPATCH_APPLY_AUTO, &run,
                             [](void *f, size_t i) { (*static_cast<decltype(run) *>(f))(i); });
            if (failed) throw std::bad_alloc();
            return;
        }
#endif
        for (int i = 0; i < count; ++i) work(i);
    }

    // One 64-bit word per cell, four cells per NumPy Philox4x64-10 block.
    // Direct addressing lets crops and parallel tiles share the same emulsion.
    static std::array<U64, 4> draw(U64 group, U64 row, U64 seed, U64 stream) {
        U64 a = group + 1, b = row, c = 0, d = 0;
        for (int i = 0; i < 10; ++i) {
            auto ac = __uint128_t(a) * 0xD2E7470EE14C6C93ULL;
            auto cc = __uint128_t(c) * 0xCA5A826395121157ULL;
            a = U64(cc >> 64) ^ b ^ seed;
            c = U64(ac >> 64) ^ d ^ stream;
            b = U64(cc);
            d = U64(ac);
            seed += 0x9E3779B97F4A7C15ULL;
            stream += 0xBB67AE8584CAA73BULL;
        }
        return {a, b, c, d};
    }

    template<bool coarse>
    void cells(Quad *dst, int n, int x, int y, U64 seed, int stream) const {
        constexpr U64 bias = U64(1) << 31;
        U64 start = bias + x;
        float shared = std::sqrt(coupling), independent = std::sqrt(1. - coupling);
        auto value = [&](uint16_t u) {
            if constexpr (coarse) return normal[u];
            // emulsion._deviates uses three-point normal quadrature.
            constexpr int active = 10923; // round(65536 / 6)
            return float((u >= 65536-active) - (u < active)) * float(std::sqrt(32768./active));
        };
        for (int i = -int(start % 4); i < n; i += 4) {
            auto words = draw((start+i)/4, bias+y, seed, stream);
            for (int j = 0; j < 4; ++j) {
                if (i+j < 0 || i+j >= n) continue;
                U64 v = words[j];
                Quad raw{value(v), value(v >> 16), value(v >> 32), 0};
                dst[i+j] = raw * independent + value(v >> 48) * shared;
            }
        }
    }

    // Autocovariance of two Gaussian clouds integrated over square pixels.
    static double sampled(int lag, double sigma, double pitch) {
        auto residual = [&](double z) {
            double t = std::abs(z) / sigma;
            return sigma * (std::exp(-.5*t*t) / std::sqrt(2.*M_PI)
                            - .5*t*std::erfc(t/std::sqrt(2.)));
        };
        double x = lag * pitch;
        return ((lag ? 0. : pitch) + residual(x-pitch) + residual(x+pitch)
                - 2*residual(x)) / (pitch*pitch);
    }

    // R10 calibrates 0.008 RMS through a 48 µm circular aperture. Integrate
    // the separable covariance directly, avoiding a runtime FFT dependency.
    struct Aperture {
        int n;
        std::vector<double> disk;
        explicit Aperture(double pitch) : n(pitch > 12. ? 0 : 2*int(std::ceil(24./pitch)) + 1), disk(n*n) {
            double r = 24./pitch, total = 0;
            for (int i = 0; i < n*16; ++i) {
                double y = (i+.5)/16. - n*.5;
                for (int j = 0; j < n*16; ++j) {
                    double x = (j+.5)/16. - n*.5;
                    if (x*x+y*y <= r*r) {
                        ++disk[(i/16)*n+j/16];
                        ++total;
                    }
                }
            }
            for (auto &v : disk) v /= total;
        }

        double variance(double sigma, double pitch) const {
            std::vector<double> axis(n), rows(n*n);
            for (int k = 0; k < n; ++k) axis[k] = sampled(k, sigma, pitch);
            for (int y = 0; y < n; ++y)
                for (int x = 0; x < n; ++x)
                    for (int k = 0; k < n; ++k)
                        rows[y*n+x] += disk[y*n+k] * axis[std::abs(x-k)];
            double sum = 0;
            for (int y = 0; y < n; ++y)
                for (int k = 0; k < n; ++k)
                    for (int x = 0; x < n; ++x)
                        sum += disk[y*n+x] * rows[k*n+x] * axis[std::abs(y-k)];
            return sum;
        }
    };

    struct Finish {
        float gain;
        Quad correction[6][4];
    };

    Finish calibrate(double pitch, double strength) const {
        Finish finish;
        Aperture aperture(pitch);
        double meter = 0;
        int pair = 0;
        for (int i = 0; i < 3; ++i) for (int j = i; j < 3; ++j, ++pair) {
            double pixel = 0;
            double weight = i == j ? .5 : coupling;
            for (const auto &scale : widths) {
                double sigma = std::hypot(scale[i], scale[j]);
                double v = sampled(0, sigma, pitch);
                pixel += .5 * weight * v*v;
                if (pitch <= 12.)
                    meter += weight * response[i] * response[j] * aperture.variance(sigma, pitch);
            }
            for (int k = 0; k < 4; ++k) {
                auto c = projection[pair][k];
                finish.correction[pair][k] = Quad{c[0], c[1], c[2], 0} * float(pixel);
            }
        }
        finish.gain = strength * (pitch > 12. ? coarseGain : .008/std::sqrt(meter));
        return finish;
    }

    // Above 12 µm R10 switches to sampled, unresolved planes. Factor the
    // 25-point real even covariance by taking its spectral square root.
    static void coarseFilter(Quad *taps, const double *scale, double pitch) {
        constexpr int r = 12, n = 2*r + 1;
        auto cosine = [](int k, int j) { return std::cos(2.*M_PI*k*j/n); };
        for (int c = 0; c < 3; ++c) {
            double axis[r+1], root[r+1];
            for (int k = 0; k <= r; ++k)
                axis[k] = sampled(k, scale[c]*std::sqrt(2.), pitch);
            for (int k = 0; k <= r; ++k) {
                double power = axis[0];
                for (int j = 1; j <= r; ++j) power += 2*axis[j]*cosine(k,j);
                root[k] = std::sqrt(std::max(0., power));
            }
            for (int k = 0; k <= r; ++k) {
                double tap = root[0];
                for (int j = 1; j <= r; ++j) tap += 2*root[j]*cosine(k,j);
                taps[r-k][c] = taps[r+k][c] = tap/n;
            }
        }
    }

    struct Axis {
        std::vector<int> first;
        std::vector<Quad> weights;
        int count, stride;
        const Quad *taps(int i) const { return weights.data() + i*stride; }

        Axis(int origin, int size, double pitch, int cell, const double *scale) : first(size) {
            if (pitch > 12.) {
                count = 25;
                stride = 0;
                weights.resize(count);
                coarseFilter(weights.data(), scale, pitch);
                for (int i = 0; i < size; ++i) first[i] = origin+i-12;
                return;
            }
            double sigma = *std::max_element(scale, scale+3);
            int radius = int(std::ceil((.5*pitch + 5.5*sigma)/cell));
            count = stride = 2*radius + 1;
            weights.resize(size*count);
            constexpr int batch = 128;
            parallel((size+batch-1)/batch, [&](int block) {
                int end = std::min(size, (block+1)*batch);
                for (int i = block*batch; i < end; ++i) {
                    double edge = (origin+i)*pitch;
                    first[i] = int(std::floor((edge+.5*pitch)/cell)) - radius;
                    auto w = weights.data() + i*count;
                    for (int c = 0; c < 3; ++c) {
                        double sum = 0;
                        for (int j = 0; j < count; ++j) {
                            double x = edge - (first[i]+j+.5)*cell;
                            double s = scale[c]*std::sqrt(2.);
                            double mass = .5*(std::erfc(x/s) - std::erfc((x+pitch)/s));
                            sum += mass;
                            w[j][c] = mass;
                        }
                        for (int j = 0; j < count; ++j) w[j][c] /= sum;
                    }
                }
            });
        }
    };

    struct Plane {
        Axis x, y;
        int cell, stream;
        Plane(int ox, int oy, int w, int h, double pitch, int order, const double *scale)
          : x(ox,w,pitch,2<<order,scale), y(oy,h,pitch,2<<order,scale),
            cell(pitch > 12. ? 1 : 2<<order), stream(order + (pitch > 12. ? 3 : 1)) {}
    };

    // A tile stores only the rows in its current vertical footprint. The
    // absolute cell coordinates, taps and order of accumulation never change.
    template<bool coarse>
    void add(const Plane &p, U64 seed, int x, int y, int w, int h, Quad *noise) const {
        int first = p.x.first[x];
        int cols = p.x.first[x+w-1] - first + p.x.count;
        int depth = p.y.count, next = p.y.first[y];
        std::vector<Quad> raw(depth*cols), row(cols);
        auto ring = [&](int i) { return raw.data() + ((i-p.y.first[y]) % depth)*cols; };
        for (int r = y; r < y+h; ++r) {
            int top = p.y.first[r];
            for (; next < top+depth; ++next)
                cells<coarse>(ring(next), cols, first, next, seed, p.stream);
            std::fill(row.begin(), row.end(), Quad{});
            auto vertical = p.y.taps(r);
            for (int j = 0; j < depth; ++j) {
                auto src = ring(top+j);
                for (int i = 0; i < cols; ++i) row[i] += src[i]*vertical[j];
            }
            for (int c = x; c < x+w; ++c) {
                auto src = row.data() + (p.x.first[c]-first);
                auto horizontal = p.x.taps(c);
                Quad v{};
                for (int j = 0; j < p.x.count; ++j) v += src[j]*horizontal[j];
                *noise++ += v * float(1./(p.cell*std::sqrt(2.)));
            }
        }
    }

    void perturb(float *amount, Quad noise, const Finish &finish) const {
        Quad amp{}, dye{};
        for (int i = 0; i < 3; ++i) {
            float t = std::clamp(float(10*amount[i]/reference[i]), 0.f, 26.f);
            int k = std::min(int(t), 25);
            float height = envelope[k] + (t-k)*(envelope[k+1] - envelope[k]);
            amp[i] = reference[i] * height * finish.gain;
            dye[i] = std::max(0.f, amount[i] + amp[i]*noise[i]);
        }
        // First-order projection of all six log-transmission covariance
        // terms, evaluated at the perturbed dyes before the viewer LUT.
        Quad shift{};
        int pair = 0;
        for (int i = 0; i < 3; ++i) for (int j = i; j < 3; ++j) {
            auto c = finish.correction[pair++];
            shift += (c[0] + c[1]*dye[0] + c[2]*dye[1] + c[3]*dye[2]) * (amp[i]*amp[j]);
        }
        for (int i = 0; i < 3; ++i) amount[i] = std::max(0.f, dye[i]+shift[i]);
    }

public:
    explicit Grain(std::istream &input) : normal(65536) {
        auto read = [&](auto &a) { input.read(reinterpret_cast<char *>(&a), sizeof(a)); };
        read(reference);
        read(response);
        read(widths);
        read(coupling);
        read(coarseGain);
        read(envelope);
        read(projection);
        input.read(reinterpret_cast<char *>(normal.data()), normal.size()*sizeof(float));
        if (!input) throw std::runtime_error("Truncated independent grain data");
        for (const auto &scale : widths) for (double w : scale)
            if (!(w > 0. && w <= 12.)) throw std::runtime_error("Invalid grain cloud width");
        for (double r : reference)
            if (!(r > 0.)) throw std::runtime_error("Invalid grain reference");
    }

    void apply(float *amounts, int width, int height, double pitch, uint32_t seed,
               int originX, int originY, double strength) const {
        if (strength == 0. || width <= 0 || height <= 0) return;
        if (!std::isfinite(pitch) || pitch < .5)
            throw std::invalid_argument("Expected grain pitch of at least 0.5 microns");
        auto finish = calibrate(pitch, strength);
        Plane planes[] = {{originX,originY,width,height,pitch,0,widths[0]},
                          {originX,originY,width,height,pitch,1,widths[1]}};
        constexpr int tile = 128;
        int across = (width+tile-1)/tile;
        int count = across * ((height+tile-1)/tile);
        parallel(count, [&](int index) {
            int x = index%across * tile, y = index/across * tile;
            int w = std::min(width-x,tile), h = std::min(height-y,tile);
            std::vector<Quad> noise(w*h);
            for (auto &plane : planes) {
                if (pitch > 12.) add<true>(plane,seed,x,y,w,h,noise.data());
                else add<false>(plane,seed,x,y,w,h,noise.data());
            }
            for (int j = 0; j < h; ++j)
                for (int i = 0; i < w; ++i)
                    perturb(amounts + ((size_t(y+j)*width + x+i)*3), noise[j*w+i], finish);
        });
    }
};
} // namespace fcfilm
