#!/usr/bin/env python3
"""Check Slide 1 using only Python's standard library and the two published JSON files.

Run python3 independent.py [directory]. The default is this script's directory.
All development, file exchange and negative tests take place in memory.
"""
import argparse
import bisect
import json
import math
import re
import struct
from pathlib import Path

BANDS = range(81)
LAYERS = range(3)
FILTERS = '81C 81A 85B 82A 82B 80A 81B'.split()
UINT32 = 2**32 - 1
UINT64 = 2**64 - 1
FLOAT = struct.Struct('<f')
PIXEL = struct.Struct('<fff')
COMMON = 'model id revision credit base dye views'


def f32(v):
    return FLOAT.unpack(FLOAT.pack(v))[0]


def check(condition, why='invalid input'):
    if not condition:
        raise ValueError(why)


def parse(data):
    # Compare decoded member names. Read integers through binary64 as Slide.md requires.
    def unique(items):
        obj = dict(items)
        check(len(items) == len(obj), 'duplicate key')
        return obj

    def number(s):
        x = float(s)
        check(math.isfinite(x), 'nonfinite number')
        return int(x) if x.is_integer() and abs(x) <= 2**53 else x

    obj = json.loads(data.decode('utf-8'), object_pairs_hook=unique, parse_int=number,
                     parse_float=number, parse_constant=number)
    json.dumps(obj, ensure_ascii=False).encode('utf-8')  # reject unpaired surrogates
    return obj


def fields(obj, keys):
    check(type(obj) == dict and set(obj) == set(keys.split()), keys)


def numeric(v, bounds=(-math.inf, math.inf), shape=()):
    if shape:
        check(type(v) == list and len(v) == shape[0])
        for row in v:
            numeric(row, bounds, shape[1:])
    else:
        check(type(v) in (float, int) and math.isfinite(v) and bounds[0] <= v <= bounds[1])


def uint(n, minimum=1):
    check(type(n) == int and minimum <= n <= UINT32)


def identity(obj):
    check(type(obj['id']) == str and re.fullmatch(r'[A-Za-z0-9][A-Za-z0-9_.-]{0,63}', obj['id']))
    uint(obj['revision'])


def optics(obj):
    check(obj['model'] == 'fc/slide-1')
    identity(obj)
    identity(obj['process'])
    text = obj['credit']
    check(type(text) == str and text.strip(' ') and not re.search(r'[\x00-\x1f\x7f-\x9f\u2028\u2029]', text))
    numeric(obj['base'], (0, 16), (81,))
    numeric(obj['dye'], (0, 16), (3, 81))
    fields(obj['views'], 'lightbox lab_scan')
    for view in obj['views'].values():
        numeric(view, (-1, 1), (81, 3))


def validate_stock(stock):
    """Validate the stock and its bound process before solving the D55 prior."""
    fields(stock, COMMON + ' name iso balance process sensitivity optic adapter')
    optics(stock)
    for key in ('name', 'balance'):
        check(type(stock[key]) == str and stock[key])
    numeric(stock['iso'])
    check(stock['iso'] > 0)
    numeric(stock['sensitivity'], (0, math.inf), (3, 81))
    check(all(max(row) > 0 for row in stock['sensitivity']))
    proc = stock['process']
    fields(proc, 'id revision stock stock_revision knots curves offsets correction strength')
    uint(proc['stock_revision'])
    check((stock['id'], stock['revision']) == (proc['stock'], proc['stock_revision']))
    knots = proc['knots']
    check(type(knots) == list and len(knots) >= 3)
    numeric(knots, shape=(len(knots),))
    check(all(x < y for x, y in zip(knots, knots[1:])))
    numeric(proc['curves'], (0, 16), (3, len(knots)))
    for curve in proc['curves']:
        check(curve[0] > 0 and all(x >= y for x, y in zip(curve, curve[1:])))
    numeric(proc['offsets'], shape=(3,))
    numeric(proc['correction'], shape=(3, 2))
    numeric(proc['strength'])
    op = stock['optic']
    triples = 'scatter_um tail_um tail_fraction return_fraction inhibition'
    fields(op, triples + ' return_um inhibition_um grain_um concentration_rms correlation')
    limits = {'tail_fraction': 1, 'inhibition': 1, 'correlation': 1, 'return_fraction': .5}
    for k, v in op.items():
        shape = (3,) if k in triples.split() else ()
        numeric(v, (0, limits.get(k, math.inf)), shape)
        if k.endswith('_um'):
            check((min(v) if shape else v) > 0, k)
    ada = stock['adapter']
    fields(ada, 'd55 observer filters')
    numeric(ada['d55'], shape=(81,))
    numeric(ada['observer'], shape=(81, 3))
    check(min(ada['d55']) > 0 and min(map(sum, ada['observer'])) > 0)
    for col in [ada['d55'], *zip(*ada['observer'])]:
        check(abs(sum(col) - 1) <= 1e-9)
    fields(ada['filters'], ' '.join(FILTERS))
    for values in ada['filters'].values():
        numeric(values, (0, math.inf), (81,))


def validate_header(head):
    fields(head, COMMON + ' process width height settings')
    fields(head['process'], 'id revision')
    optics(head)
    uint(head['width'])
    uint(head['height'])
    length = 12 * head['width'] * head['height']
    check(length <= 2**53 - 1)
    s = head['settings']
    fields(s, 'gate_mm film_ev warmth tint filter diffusion halation grain seed')
    uint(s['seed'], 0)
    check(s['filter'] is None or s['filter'] in FILTERS)
    for key, bounds in [('gate_mm', (8, 200)), ('film_ev', (-3, 3)), ('warmth', (-.6, .6)),
                        ('tint', (-.45, .45)), ('diffusion', (0, 2)), ('halation', (0, 2)),
                        ('grain', (0, 2))]:
        numeric(s[key], bounds)
    return length


def decode(data):
    """Validate the entire header and byte count before allocating the pixel list."""
    end = data.find(b'\n', 0, 65537)
    check(1 <= end <= 65536 and b'\r' not in data[:end])
    head = parse(data[:end])
    check(len(data) == end + 1 + validate_header(head))
    pixels = list(PIXEL.iter_unpack(memoryview(data)[end + 1:]))
    check(all(0 <= value <= 16 for pixel in pixels for value in pixel))
    return head, pixels


def encode(header, pixels):
    check(len(pixels) * PIXEL.size == validate_header(header))
    check(all(0 <= value <= 16 for pixel in pixels for value in pixel))
    raw = json.dumps(header, ensure_ascii=False, separators=(',', ':'), allow_nan=False).encode()
    check(1 <= len(raw) <= 65536)
    return raw + b'\n' + b''.join(PIXEL.pack(*p) for p in pixels)


def dot(a, b):
    return sum(x*y for x, y in zip(a, b))


def clip(v, hi=1):
    return min(max(v, 0), hi)


def reconstruct(observer):
    """Solve for a spectrum at each triangular lattice node. No lens filter here."""
    s = list(map(sum, observer))
    q, r = ([row[c] / w for row, w in zip(observer, s)] for c in (0, 1))

    def solve(i, j):
        tx, ty = i/36, j/36
        if (i, j) in ((0, 0), (35, 1), (36, 0)):
            tx, ty = .99*tx + .01/3, .99*ty + .01/3
        a = b = 0
        for _ in range(60):
            z = [a*x + b*y for x, y in zip(q, r)]
            top = max(z)
            p = [w * math.exp(v - top) for w, v in zip(s, z)]
            norm = sum(p)
            p = [v/norm for v in p]
            x, y = dot(p, q), dot(p, r)
            dx, dy = tx - x, ty - y
            if max(abs(dx), abs(dy)) < 1e-12:
                return [v/w for v, w in zip(p, s)]
            xx = xy = yy = 0
            for w, u, v in zip(p, q, r):
                xx += w*(u-x)*(u-x)
                xy += w*(u-x)*(v-y)
                yy += w*(v-y)*(v-y)
            det = xx*yy - xy*xy
            check(det > 0, 'invalid adapter covariance')
            da, db = (dx*yy - dy*xy)/det, (dy*xx - dx*xy)/det
            scale = max(1, abs(da)/5, abs(db)/5)
            a, b = a+da/scale, b+db/scale
        raise ValueError('invalid adapter')

    return {(i, j): solve(i, j) for i in range(37) for j in range(37-i)}


def spectral_response(stock, filt=None):
    """Share one layer integral between direct spectra and RGB reconstruction."""
    ada = stock['adapter']
    gains = [1]*81 if filt is None else ada['filters'][filt]
    weights = [[a*b for a, b in zip(row, ada['d55'])] for row in stock['sensitivity']]
    # The lens changes the numerator only.
    norms = list(map(sum, weights))

    def integrate(spectrum):
        numeric(spectrum, (0, math.inf), (81,))
        filtered = [x*y for x, y in zip(spectrum, gains)]
        return [dot(filtered, layer)/norm for layer, norm in zip(weights, norms)]

    return integrate


def check_spectra(stock):
    integrate = spectral_response(stock)
    flat = integrate([.18]*81)
    red = integrate([1 if k == 54 else 0 for k in BANDS])
    expected = [.135920796403, .000001094000, .000008903486]
    check(all(abs(h-.18) <= 1e-7 for h in flat), 'flat spectrum')
    check(all(abs(h-v) <= 1e-7 for h, v in zip(red, expected)), '650 nm spectrum')


def expose(tables, rgb):
    # Interpolate integrated layer exposures across the lower or upper triangle.
    red, green, blue = (max(0, v) for v in rgb)
    p = red + green + blue
    u, v = (36*x/max(p, 1e-30) for x in (red, green))
    i, j = int(u), int(v)
    x, y = u-i, v-j
    corners = [tables.get(ij, (0, 0, 0)) for ij in [(i,j), (i+1,j), (i,j+1), (i+1,j+1)]]
    return tuple(p*(a + x*(b-a) + y*(c-a) - min(0, 1-x-y)*(d+a-b-c))
                 for a, b, c, d in zip(*corners))


def spline(X, Y):
    """Compute the shape-preserving derivatives once for one dye curve."""
    w = [b-a for a, b in zip(X, X[1:])]
    m = [(b-a)/n for a, b, n in zip(Y, Y[1:], w)]

    def end(i, j):
        d = ((2*w[i]+w[j])*m[i] - w[i]*m[j])/(w[i]+w[j])
        if d*m[i] <= 0:
            return 0
        if m[i]*m[j] <= 0 and abs(d) > 3*abs(m[i]):
            return 3*m[i]
        return d

    b = [end(0, 1)]
    for i in range(1, len(m)):
        a, c = 2*w[i] + w[i-1], w[i] + 2*w[i-1]
        b.append((a+c)/(a/m[i-1]+c/m[i]) if m[i-1]*m[i] > 0 else 0)
    b.append(end(-1, -2))

    def evaluate(x):
        if x <= X[0]:
            return Y[0]
        if x >= X[-1]:
            return Y[-1]
        i = bisect.bisect_right(X, x) - 1
        t = (x-X[i])/w[i]
        return ((2*t**3-3*t*t+1)*Y[i] + (t**3-2*t*t+t)*w[i]*b[i]
                + (3*t*t-2*t**3)*Y[i+1] + (t**3-t*t)*w[i]*b[i+1])
    return evaluate


def develop(H, s, proc, curves):
    h = [math.log10(max(x/.18, 1e-12)) + s['film_ev']*math.log10(2) for x in H]
    mid = sum(h)/3
    result = []
    for i in LAYERS:
        u = h[i] + proc['offsets'][i] + .7*proc['strength']*math.tanh((h[i]-mid)/.7)
        a, b = proc['correction'][i]
        result.append(curves[i](u + a*s['warmth'] + b*s['tint']))
    return tuple(result)


def observe(head, dyes):
    # Physical transmission includes the base. Each view already embeds it.
    D = [dot(dyes, band) for band in zip(*head['dye'])]
    trans = [10**(-d) for d in D]
    out = {'transmission': [10**(-head['base'][k]-D[k]) for k in (14, 34, 54)]}
    for mode, matrix in head['views'].items():
        rgb = [dot(trans, col) for col in zip(*matrix)]
        y = clip(dot(rgb, (.2126390059, .7151686788, .0721923154)))
        chroma = [v-y for v in rgb]
        edge = max(max(chroma)/max(1-y, 1e-12), -min(chroma)/max(y, 1e-12))
        a = max(edge-.85, 0)
        scale = 1-a*a/max((.15+a)*edge, 1e-24)
        out[mode] = [clip(y + c*scale) for c in chroma]
    return out


def convolve(image, width, height, taps, vertical_first):
    """Reflect at the outer faces and round after each complete axis."""
    radius = len(taps)//2
    for vertical in (vertical_first, not vertical_first):
        length, count = (height, width) if vertical else (width, height)
        stride = width if vertical else 1
        output = [0.0] * len(image)
        mirrored = [min(j, 2*length-1-j) for j in
                    (k % (length*2) for k in range(-radius, length+radius))]
        for line in range(count):
            base = line if vertical else line*width
            samples = [image[base + stride*k] for k in mirrored]
            for k in range(length):
                output[base+k*stride] = f32(dot(samples[k:k+len(taps)], taps))
        image = output
    return image


def blur(plane, w, h, sigma):
    if sigma < .65:
        d = sigma*sigma
        return convolve(plane, w, h, [d/2, 1-d, d/2], False)
    if sigma <= 6:
        n = math.floor(4*sigma + .5)
        taps = [math.exp(-k*k/(2*sigma*sigma)) for k in range(-n, n+1)]
        norm = sum(taps)
        return convolve(plane, w, h, [t/norm for t in taps], True)
    size = math.sqrt(3*sigma**2 + 1)
    lo = 2*math.floor((size-1)/2)+1
    count = round((size**2-lo**2)/(lo+1))
    for j in range(4):
        n = lo + 2*(j < count)
        plane = convolve(plane, w, h, [1/n]*n, False)
    return plane


def keys(seed):
    # Seed expansion uses unsigned 32-bit words, paired low first.
    K = 0x43b0d7e5

    def S(x, m=0x931e8875):
        nonlocal K
        x ^= K
        K = K*m & UINT32
        x = x*K & UINT32
        return x ^ (x >> 16)

    P = list(map(S, (seed, 0, 0, 0)))
    for i in range(4):
        for j in range(4):
            if i != j:
                x = (0xca01f9dd*P[j] - 0x4973f715*S(P[i])) & UINT32
                P[j] = x ^ (x >> 16)
    K = 0x8b51f9dd
    P = [S(v, 0x58f38ded) for v in P]
    return P[0] + (P[1] << 32), P[2] + (P[3] << 32)


def noise(pixel, key):
    """Ten Philox rounds per pixel, followed by two binary32 Box-Muller pairs."""
    k0, k1 = key
    a, b, c, d = pixel+1, 0, 0, 0
    for _ in range(10):
        A = a * 0xd2e7470ee14c6c93
        C = c * 0xca5a826395121157
        a, b, c, d = (C >> 64)^b^k0, C & UINT64, (A >> 64)^d^k1, A & UINT64
        k0 = (k0 + 0x9e3779b97f4a7c15) & UINT64
        k1 = (k1 + 0xbb67ae8584caa73b) & UINT64
    out = []
    for first, second in ((a,b), (c,d)):
        u, v = (f32(((word >> 40)+.5)/2**24) for word in (first, second))
        radius = f32(math.sqrt(-2*f32(math.log(u))))
        theta = f32(f32(2*math.pi)*v)
        out.extend(f32(radius*f32(fn(theta))) for fn in (math.cos, math.sin))
    return out


def area_kernel(r):
    t = 1/(2*r)
    extent = max(12, math.ceil(10*r)+2)
    n = 8*extent
    cov = [0.0]*n
    root_pi = math.sqrt(math.pi)
    cov[0] = root_pi * math.erf(t)/t + math.expm1(-t*t)/(t*t)
    P = [2*r*r*(math.exp(-x*x)-root_pi*x*math.erfc(x))
         for x in (j*t for j in range(extent+2))]
    for k in range(1, extent+1):
        cov[k] = cov[-k] = P[k+1]-2*P[k]+P[k-1]

    # Even real inputs give real transforms in both directions.
    def transform(values, k):
        return sum(v*math.cos(2*math.pi*j*k/n) for j, v in enumerate(values))
    root = [math.sqrt(max(transform(cov, k), 0)) for k in range(n)]
    taps = [transform(root, k)/n for k in range(2*extent+1)]
    radius = max([1] + [j for j, t in enumerate(taps) if abs(t) > taps[0]*1e-7])
    full = [taps[abs(k)] for k in range(-radius, radius+1)]
    scale = math.sqrt(cov[0]/dot(full, full))
    return [v*scale for v in full]


def scatter(exposures, w, h, pitch, s, op):
    # Each blur acts on the result of the preceding mix.
    planes = []
    for i, values in enumerate(zip(*exposures)):
        plane = list(map(f32, values))
        d = math.sqrt(s['diffusion'])
        e = op['return_fraction'][i] * s['halation']
        for sigma, f in [(op['scatter_um'][i]*d/pitch, 1),
                         (op['tail_um'][i]*d/pitch, op['tail_fraction'][i]),
                         (op['return_um']/pitch, .76*e),
                         (2.6*op['return_um']/pitch, .24*e/(1-.76*e))]:
            if sigma <= .001 or not f:
                continue
            filtered = blur(plane, w, h, sigma)
            a, b = f32(1-f), f32(f)
            plane = [f32(f32(a*x)+f32(b*y)) for x, y in zip(plane, filtered)]
        planes.append(plane)
    return list(zip(*planes))


def finish(dyes, w, h, pitch, s, op, maxima):
    """Apply adjacency and grain to the developed planes before either view."""
    if s['grain']:
        seed = keys(s['seed'])
        normals = [noise(index, seed) for index in range(w*h)]
        taps = area_kernel(op['grain_um']/pitch)
        z = [convolve(plane, w, h, taps, True) for plane in zip(*normals)]
        common = f32(math.sqrt(op['correlation']))
        layer = f32(math.sqrt(1-op['correlation']))
    planes = []
    for i, values in enumerate(zip(*dyes)):
        plane = list(map(f32, values))
        if s['diffusion']:
            b = blur(plane, w, h, op['inhibition_um']/pitch)
            f = f32(op['inhibition'][i]*s['diffusion']*.08)
            for j, d in enumerate(plane):
                contrast = f32(f32(d-b[j])/f32(.08))
                plane[j] = f32(d + f32(f*f32(math.tanh(contrast))))
        if s['grain']:
            for j, d in enumerate(plane):
                u = clip(d/maxima[i])
                sample = f32(f32(common*z[3][j]) + f32(layer*z[i][j]))
                amplitude = s['grain'] * op['concentration_rms'] * math.sqrt(4*u*(1-u))
                plane[j] = f32(d + amplitude*sample)
        planes.append([f32(clip(d, maxima[i])) for d in plane])
    return list(zip(*planes))


def chart(w, h):
    for y in range(h):
        for x in range(w):
            if (x,y) == (0,0):
                yield 4, 1, .2
            elif (x,y) == (w//2,h//2):
                yield 32, 9, 2
            else:
                factor = .125 if x >= w//2 else 1
                yield factor*(x%17)/32, factor*(y%13)/16, factor*((x+y)%11)/16


def run_frame(stock, table, case):
    proc = stock['process']
    curves = [spline(proc['knots'], y) for y in proc['curves']]
    w, h, s = case['width'], case['height'], case['settings']
    frame = chart(w,h) if case['input'] == 'chart' else [case['input']]
    exposed = [expose(table, pixel) for pixel in frame]
    check(len(exposed) == w*h)
    spatial = any(s[key] > 0 for key in ('diffusion', 'halation', 'grain'))
    pitch = 1000*s['gate_mm']/max(w,h)
    op = stock['optic']
    scattered = scatter(exposed, w, h, pitch, s, op) if spatial else exposed
    dyes = [develop(H, s, proc, curves) for H in scattered]
    if spatial:
        dyes = finish(dyes, w, h, pitch, s, op, [y[0] for y in proc['curves']])
    return exposed, scattered, dyes


def negative_tests(data):
    head, pixels = data.split(b'\n', 1)
    for corrupt in (data[:-1], data + b'\0', data.replace(b'fc/slide-1', b'fc/slide-2'),
                    b'{"id":"dup",' + data[1:], head + b'\r\n' + pixels,
                    head + b'\n' + FLOAT.pack(math.nan) + pixels[4:],
                    head + b'\n' + FLOAT.pack(math.inf) + pixels[4:]):
        try:
            decode(corrupt)
        except ValueError:
            continue
        raise ValueError('invalid slide accepted')


def run(folder):
    stock = parse((folder/'E100.json').read_bytes())
    validate_stock(stock)
    proc = stock['process']
    check((stock['id'], stock['revision'], proc['id'], proc['revision']) == ('E100', 1, 'E-6', 1),
          'expected E100 revision 1 with E-6 revision 1')
    check_spectra(stock)
    nodes = reconstruct(stock['adapter']['observer'])
    check(len(nodes) == 703)
    vectors = parse((folder/'vectors.json').read_bytes())
    check(vectors['model'] == stock['model'] and vectors['stock'] == stock['id']
          and vectors['revision'] == stock['revision'])
    cases = vectors['cases']
    check(len(cases) == 29 and len({c['name'] for c in cases}) == 29, 'expected 29 distinct cases')
    check(sum(len(c['probes']) for c in cases) == 65, 'expected 65 probes')
    normal = noise(0, keys(137))
    expected = [-.07284158, .08517048, -1.3497959, .3992866]
    check(all(abs(a-b) <= 3e-6 for a, b in zip(normal, expected)), 'seed 137')
    tables = {}
    errors = {'point': 0, 'chart': 0, 'reopen': 0}
    probes = pixels = 0
    for case in cases:
        w, h = case['width'], case['height']
        header = {k: stock[k] for k in COMMON.split()}
        header.update(width=w, height=h, settings=case['settings'],
                      process={k: proc[k] for k in ('id','revision')})
        validate_header(header)
        group = 'chart' if case['input'] == 'chart' else 'point'
        if group == 'point':
            check(w == h == 1)
            numeric(case['input'], shape=(3,))
        coords = {(p['x'], p['y']) for p in case['probes']}
        check(len(coords) == len(case['probes']) == (7 if group == 'chart' else 1),
              f"wrong or duplicate probes in {case['name']}")
        filt = case['settings']['filter']
        if filt not in tables:
            integrate = spectral_response(stock, filt)
            tables[filt] = {k: integrate(spectrum) for k, spectrum in nodes.items()}
        exposure, scattered, dyes = run_frame(stock, tables[filt], case)

        # The decoder and both reopened views receive only the serialized slide.
        data = encode(header, dyes)
        reopened, stored = decode(data)
        check(reopened == header and stored == [tuple(map(f32, pixel)) for pixel in dyes])
        check(encode(header, run_frame(stock, tables[filt], case)[2]) == data, 'seed replay')
        if not probes:
            negative_tests(data)
        pixels += len(stored)
        for probe in case['probes']:
            probes += 1
            x, y = probe['x'], probe['y']
            uint(x, 0)
            uint(y, 0)
            check(0 <= x < w and 0 <= y < h)
            j = y*w+x
            actual = dict(exposure=exposure[j], scattered=scattered[j], dyes=dyes[j],
                          **observe(stock, dyes[j]))
            check(set(probe) == set(actual) | {'x', 'y'})
            for test, outputs in ((group, actual), ('reopen', observe(reopened, stored[j]))):
                for stage, values in outputs.items():
                    numeric(probe[stage], shape=(3,))
                    check(len(values) == 3 and all(math.isfinite(v) for v in values))
                    err = max(abs(a-b) for a,b in zip(values, probe[stage]))
                    errors[test] = max(errors[test], err)
                    check(err <= (1e-7 if test == 'point' else 3e-6),
                          f"{case['name']} ({x},{y}) {test} {stage} error {err:.9g}")
        check(encode(reopened, stored) == data, 'slide bytes changed')
    print(f"Passed 2 direct spectra, {len(cases)} cases, {probes} probes and {pixels} round-trip pixels.")
    print("Maximum absolute error by test  " +
          "  ".join(f"{group} {error:.6g}" for group, error in errors.items()))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description='Check Slide 1 development and file exchange.')
    parser.add_argument('directory', type=Path, nargs='?', default=Path(__file__).parent,
                        help='directory containing E100.json and vectors.json')
    try:
        run(parser.parse_args().directory)
    except (ValueError, KeyError, TypeError, OSError, ArithmeticError) as exc:
        raise SystemExit(f'Conformance check failed ({exc})') from exc
