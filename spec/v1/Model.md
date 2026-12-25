# Film Computer · Slide 1

**Develop once.** The stock defines how light forms an image. A slide holds that image as three dye amounts per pixel. Change the white reference without developing the photograph again.

This document, [Spatial](Spatial.md), [Slide](Slide.md), [Checks](Checks.md) and the two JSON files form edition 1. The equations and data define the behavior. Film Computer supplies the reference results. An independent implementation needs no program code, upstream profile, color library or network connection.

## 1 · Read a stock

[E100.json](E100.json) contains the complete numerical input. Arrays are nested in the order shown, indexed from zero. All spectra have **81** equally weighted samples at **380 + 5k nm**, k = 0…80. Layer order is red, green, blue sensitive. These layers form cyan, magenta, yellow dye respectively. Density is base-10 optical density. Each dye coefficient multiplies one density spectrum.

Use UTF-8 JSON, no BOM or lone surrogates, unique case-sensitive keys after escape decoding, finite binary64 numbers and exactly the fields below. Reject unsupported models, wrong shapes, mismatched bindings or invalid ranges. Arrays and strings are data only. Object member order has no meaning. Use binary64 arithmetic except for [specified spatial rounding](Spatial.md) and persisted pixels. Round binary conversions to nearest, ties to even.

| Field | Meaning |
|---|---|
| `model` | Literal `fc/slide-1` |
| `id`, `revision`, `credit` | Identifier, positive uint32 revision and source attribution as in [Slide](Slide.md) |
| `name`, `iso`, `balance` | Nonempty name, positive nominal speed and nonempty balance label. Metadata only. No automatic exposure shift. |
| `sensitivity[3][81]` | Linear nonnegative relative responses. Each layer must respond at one or more wavelengths. |
| `process` | Bound development record below |
| `optic` | Physical constants in [Spatial](Spatial.md) |
| `base[81]`, `dye[3][81]`, `views` | Optical data copied into each slide, with [these shapes and bounds](Slide.md) |
| `adapter` | D55 and filter data below |

The process has its own `id` and `revision`, plus `stock` and `stock_revision` equal to the stock’s id and revision. Its `knots[K]` increase strictly, K ≥ 3. The three nonincreasing rows of `curves[3][K]` contain dye coefficients in [0,16] with positive first values. `offsets[3]`, `correction[3][2]` and `strength` are the fixed calibration in §3.

The adapter contains positive normalized `d55[81]`, signed `observer[81][3]` mapping a relative spectrum to linear Rec.2020 under D55, and `filters` with seven arrays of 81 nonnegative gains named in [Slide](Slide.md). D55 sums to one. Each observer column sums to one. Allow 10⁻⁹ absolute error on these sums. Each observer row must have a strictly positive sum. Use the supplied tables directly, including exposure compensation in the filters.

**Version rule.** Freeze a published stock and its default process together. A new formulation requires a new stock identity or revision. A different process can be supplied explicitly with its own identity and the same stock binding. Never infer missing curves or re-fit the stock to a new scene. Record the chosen process on the slide. E100 ships one fixed E-6 response. It models the result of development, with no adjustable chemistry.

## 2 · Expose

Use the settings and frame coordinates in [Slide](Slide.md). Require finite numerical samples on both paths. Reject nonfinite results at any stage. Start with scene-linear Rec.2020 after the camera’s white balance and meter. Neutral gray is (0.18, 0.18, 0.18). Keep highlights above 1. Alternatively start with 81 nonnegative spectral exposure samples per pixel, expressed relative to the supplied D55 at each wavelength. A flat 0.18 spectrum is neutral gray.

For layer c, set `W[c,k] = d55[k] × sensitivity[c,k]`. For relative spectrum S, the effective exposure is

```text
H[c] = sum_k(S[k] × F[k] × W[c,k]) / sum_k(W[c,k])
```

F is all ones for null, otherwise the selected filter. Never filter the denominator. The common 5 nm factor cancels. Continue at §3 for spectral input. For RGB, first calculate H as follows.

### Reconstructing RGB

RGB has many possible spectra. Slide 1 fixes Film Computer’s D55 prior 0. Precompute 703 nodes once. Integrating each node before interpolation is equivalent and much faster.

1. For every integer pair i,j ≥ 0 with i+j ≤ 36, target `t=(i,j)/36`. For **(0,0), (35,1), (36,0)** only, replace each component by `0.99 t + 0.01/3`. Keep the original grid locations.
2. Let `s[k]` be the row sum of observer. Divide the first two columns by s to form pairs `q[k]`. Find two numbers a such that the weighted mean of q is t. At each iteration recompute

    ```text
    z[k] = dot(a,q[k])
    p[k] = s[k] × exp(z[k] − max(z))
    p = p / sum(p)
    m = sum_k(p[k] × q[k])
    ```

3. Start a at (0,0). Stop when both components of t−m have magnitude below 10⁻¹². Otherwise form the 2×2 covariance `C = sum_k p[k] (q[k]−m)(q[k]−m)ᵀ`. Solve `C d = t−m`. Update `a += d / max(1, max(abs(d))/5)`. Allow 60 evaluations. If unsolved, report an invalid adapter. The node spectrum is `S[k]=p[k]/s[k]`. Integrate it to get node triple A[i,j] as above. Set out-of-triangle neighbors to zero.
4. For a pixel clamp each RGB component below zero to zero. Let P be their sum. Set `(u,v)=36 (R,G)/max(P,10⁻³⁰)`. Let i,j be the floors and x,y the fractional parts. With `a=A[i,j]`, `b=A[i+1,j]`, `c=A[i,j+1]`, `d=A[i+1,j+1]`, use

```text
H = P × (a + x(b−a) + y(c−a) − min(0,1−x−y) × (d+a−b−c))
```

## 3 · Develop

The spatial amounts are diffusion, halation and grain. If any is positive, use the [exposure pass](Spatial.md) on the full H image. Otherwise skip both spatial passes. At each pixel compute all three h values before taking their arithmetic mean. The two color controls act on the exposure of a slide.

```text
h[c] = log10(max(H[c] / 0.18, 10⁻¹²)) + film_ev × log10(2)
u[c] = h[c] + offsets[c] + 0.7 × strength × tanh((h[c] − mean(h))/0.7)
       + correction[c,0] × warmth + correction[c,1] × tint
```

For each layer interpolate **dye coefficient against u**. Knots, offsets and u are in log₁₀ relative exposure units. The two columns of the correction matrix convert warmth and tint from stops into those units. Clamp u to the first and last knots. Evaluate the following shape-preserving cubic with knot array X and the layer’s curve Y.

- Write `w[i]=X[i+1]−X[i]`, `m[i]=(Y[i+1]−Y[i])/w[i]`.
- Interior derivative b[i] is zero when neighboring slopes have opposite signs or either is zero. Otherwise let `a=2w[i]+w[i−1]`, `c=w[i]+2w[i−1]` and set `b[i]=(a+c)/(a/m[i−1]+c/m[i])`.
- At the left endpoint use the first two widths W,V and their slopes M,N. At the right use the last then penultimate widths and slopes, keeping slope signs. Set `b=((2W+V)M−WN)/(W+V)`. If b and M differ in sign, including a zero, set b to zero. Otherwise if M and N differ in sign and |b| > 3|M|, use 3M.
- Return Y exactly at knots. In interval i with `t=(u−X[i])/w[i]`, the dye coefficient is

```text
(2t³−3t²+1)Y[i] + (t³−2t²+t)w[i]b[i]
+ (3t²−2t³)Y[i+1] + (t³−t²)w[i]b[i+1]
```

Finish the [dye pass](Spatial.md) if enabled. The three final coefficients d are the developed slide. Save them before any viewing transform.

## 4 · View

Calculate the transmittance of the developed film, including its base, at any sampled wavelength.

```text
D[k] = sum_c(d[c] × dye[c,k])
T[k] = 10^(−base[k] − D[k])
```

For **Lightbox** the uncovered D50 lamp sets white. For **Lab Scan** light through the clear base sets white. Select `views.lightbox` or `views.lab_scan` as V. Each matrix already includes the base, lamp, observer and adaptation. Integrate dye transmission alone with V. Apply the following gamut mapping **even to in-gamut values**.

```text
r = sum_k(10^(−D[k]) × V[k,:])
Y = clamp(dot(r, (0.2126390059, 0.7151686788, 0.0721923154)), 0, 1)
c = r − Y
e = max(max(c)/max(1−Y,10⁻¹²), −min(c)/max(Y,10⁻¹²))
a = max(e−0.85,0)
linearRGB = clamp(Y + c × (1 − a²/max((0.15+a)e,10⁻²⁴)), 0, 1)
```

Compare linear sRGB. For an optional display preview, encode each component v as `12.92v` at or below 0.0031308, otherwise `1.055 v^(1/2.4) − 0.055`. An 8-bit preview uses floor(255 × encoded + 0.5). A different view may recompute display values only. Never redevelop, remeter, add grain or reapply the exposure controls.
