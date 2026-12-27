# Slide 1 · Spatial development

Spatial processing runs on the **whole frame** in this order.

1. Expose each pixel. Store the three linear layer exposures in binary32 and apply the exposure pass.
2. Apply the pointwise development equations once to the modified exposures.
3. Store the three developed dye coefficients in binary32 and apply the dye pass. Save these values. Every observer sees the same grain.

The two passes modify interleaved, row-major binary32 triples in place. The origin is the upper left. Channel order is red, green, blue for exposure and cyan, magenta, yellow for dyes. Skip both passes and both conversions when all three amounts are zero and use the pointwise precision throughout. Cropping or changing the observer after development must preserve the samples and their positions.

## Scale and stock

For positive integer dimensions (W,H), pixel pitch in µm is `p = 1000 × gate_mm / max(W,H)`. Use the full frame to set pitch, even for tiles. The gate spans 8–200 mm, default 36. `diffusion`, `halation` and `grain` each span 0–2, default 1. `seed` is an unsigned 32-bit integer, default 137.

The stock’s `optic` object contains exactly these fields. Comma-separated entries are arrays of three in layer order. Others are scalars. Require positive values for all lengths in µm. The tail fraction, inhibition and correlation lie in [0, 1]. The return fraction lies in [0, 0.5]. The concentration RMS is nonnegative.

| Stock field | E100 value |
| --- | --- |
| `scatter_um` | 3.45, 2.85, 2.60 |
| `tail_um` | 8.10, 6.70, 6.11 |
| `tail_fraction` | 0.14, 0.14, 0.14 |
| `return_fraction` | 0.010, 0.002, 0.001 |
| `return_um` | 58 |
| `inhibition_um` | 12 |
| `inhibition` | 0.056, 0.056, 0.056 |
| `grain_um` | 2.6 |
| `concentration_rms` | 0.035 |
| `correlation` | 0.64 |

Use binary64 for kernel construction and convolution sums. Round each axis output and each updated field to binary32, nearest with ties to even. Use the same rounding for binary32 operations below.

## Blur and exposure

Reflect every out-of-range index at the outer pixel faces. For length `L`, reduce the index modulo `2L` to a nonnegative `j`, then read `min(j, 2L−1−j)`. This repeats edge pixels and works for a one-pixel axis.

For a standard deviation `s` in pixels, blur a plane with the same normalized weights on both axes.

| Range | Filter |
| --- | --- |
| `s < 0.65` | Horizontal then vertical, weights `[s²/2, 1−s², s²/2]`. |
| `0.65 ≤ s ≤ 6` | Vertical then horizontal, weights proportional to `exp(−k²/(2s²))` for `abs(k) ≤ floor(4s + 0.5)`. |
| `s > 6` | Four successive centered box blurs, each horizontal then vertical. |

For the boxes set `w = sqrt(3s² + 1)` and `a = 2 floor((w−1)/2) + 1`. Use width `a+2` for the first `roundEven((w²−a²)/(a+1))` boxes, then width `a` for the rest. Each sample in a box has weight reciprocal to its width.

For each channel, mix its **current** plane X with its blur B in the following sequence. Each mix replaces X with `(1−f) X + f B`. Round each coefficient and product to binary32 before adding. Skip mixes with `f = 0` or `s ≤ 0.001`. Use `d = sqrt(diffusion)` and `e = return_fraction[channel] × halation`.

| Step | s | f |
| --- | --- | --- |
| Scatter | `scatter_um[channel] × d / p` | 1 |
| Tail | `tail_um[channel] × d / p` | `tail_fraction[channel]` |
| First return | `return_um / p` | `0.76e` |
| Second return | `2.6 × return_um / p` | `0.24e / (1−0.76e)` |

Preserve highlight exposure without clipping. Develop the result before proceeding.

## Dye pass · adjacency and grain

For each developed plane D, let `M` be its binary64 developed value at the first curve knot. If diffusion is positive, blur D with `s = inhibition_um / p`. In binary32 add `inhibition[channel] × diffusion × 0.08 × tanh((D−B)/0.08)` to D. Form the coefficient before tanh in binary64 and round it once to binary32.

If grain is positive, generate four independent normal planes as below. Apply the same symmetric area filter to each, vertically then horizontally. Compute `u = clamp(D/M, 0, 1)` in binary64. With filtered samples Z, combine the noise in binary32.

```text
z = sqrt(correlation) × Z[3] + sqrt(1−correlation) × Z[channel]
D = D + grain × concentration_rms × sqrt(4u(1−u)) × z
```

Round both square roots in z from binary64 to binary32. Evaluate the D update in binary64, then store binary32. Finally clamp D to `[0,M]` and store binary32 even when grain is zero. The released stock has no extra grain multiplier.

### Deterministic samples

Use the following single-seed expansion. All words and products here wrap modulo 2³². Shifts are logical. The eight- and sixteen-digit constants in the pseudocode are hexadecimal. Each call to `S` updates K.

```text
S(x, m):
    x = x XOR K
    K = K × m
    x = x × K
    return x XOR (x >> 16)

K = 43b0d7e5
P = [seed, 0, 0, 0]
for i = 0…3: P[i] = S(P[i], 931e8875)
for i = 0…3:
    for j = 0…3 with j ≠ i:
        x = ca01f9dd × P[j] − 4973f715 × S(P[i], 931e8875)
        P[j] = x XOR (x >> 16)
K = 8b51f9dd
for i = 0…3: P[i] = S(P[i], 58f38ded)
```

Pair words low first into 64-bit keys `K0 = P[0] + 2³² P[1]`, `K1 = P[2] + 2³² P[3]`. At pixel `(x,y)` start with the original keys and `(a,b,c,d) = (yW+x+1,0,0,0)`. Run ten Philox4×64 rounds. Each product has high and low 64-bit halves. Key addition wraps modulo 2⁶⁴.

```text
A = a × d2e7470ee14c6c93
C = c × ca5a826395121157
(a,b,c,d) = (high(C) XOR b XOR K0, low(C), high(A) XOR d XOR K1, low(A))
K0 = K0 + 9e3779b97f4a7c15
K1 = K1 + bb67ae8584caa73b
```

In the conversion from words to normal samples, use binary32 for each operation and function result, including the constant 2π. Convert each word v to `U(v) = ((v >> 40) + 0.5) / 2²⁴`. For pairs `(a,b)`, `(c,d)` in order, compute `R = sqrt(−2 ln U(first))` and `θ = 2π U(second)`. Emit `R cos θ` then `R sin θ`. At seed 137 the first pixel should give approximately `[−0.07284158, 0.08517048, −1.3497959, 0.3992866]` before filtering.

### Pixel-area filter

Construct the kernel in binary64. Apply the same reflected edges as in the exposure pass. Let `r = grain_um / p`, `t = 1/(2r)`, `E = max(12, ceil(10r)+2)`, `N = 8E`. Construct an even, length-N covariance array, initially zero. For `j = 0…E+1` evaluate the primitive with `x = jt`.

```text
P[j] = 2r² (exp(−x²) − sqrt(π) x erfc(x))
C[0] = sqrt(π) erf(t)/t + expm1(−t²)/t²
C[k] = C[N−k] = P[k+1] − 2P[k] + P[k−1]     for k = 1…E
```

Take the unscaled DFT of C. Clamp each real part at zero and take its square root. The inverse DFT, scaled by `1/N`, gives symmetric taps T. Retain through the largest index in `0…2E` satisfying `abs(T[k]) > T[0] × 10⁻⁷`, with radius at least one. Mirror every retained tap at a positive index, keeping its sign. Multiply every tap by `sqrt(C[0] / sum(T²))`, counting both sides. This normalization includes the reduction of grain with increasing pixel area.
