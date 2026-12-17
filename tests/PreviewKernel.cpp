// Execute exactly the shader's pixel math without a device. This catches drift
// in the CPU/GPU ABI, kernels and pass ordering. Metal compilation is separate.
#include <algorithm>
#include <cmath>
#include <vector>
using namespace std;
using uint = unsigned int;
using ulong = unsigned long;
using float4 = float __attribute__((ext_vector_type(4)));
inline float4 mix(float4 a, float4 b, float x) { return a + (b-a)*x; }
#define device
#define constant const
#include "../filmcomputer/preview.metal"
static_assert(sizeof(Params) == 128 && sizeof(Pass) == 128 && sizeof(ulong) == 8);

extern "C" int fc_run(const Params *config, const Pass *ops, uint steps, const float *image,
                      float *out, const void **tables, const size_t *) {
    const Params &p = *config;
    uint n = p.w*p.h;
    vector<float4> a(n), b(n), hbuf(n), sbuf(n);
    copy(image, image+3*n, out);
    for (uint j=0; j<steps; j++)
        for (uint i=0; i<n; i++)
            pixel(i, out, a.data(), b.data(), p, (const float4 *)tables[0],
                  (const float *)tables[1], (const float4 *)tables[2], (const float *)tables[3],
                  (const float4 *)tables[4], ops[j], hbuf.data(), sbuf.data());
    return 1;
}
