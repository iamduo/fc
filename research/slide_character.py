"""Private E100 / Provia reference sweeps. No profile updates or study votes."""
import argparse
from dataclasses import replace
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import tempfile

import colour
import numpy as np

from filmcomputer import bayer_chroma_clean, material, photo, spectra
from filmcomputer.darkroom import Darkroom, PLAIN, Recipe, Settings
from filmcomputer.types import Controls, SLIDES
from filmcomputer.versions import stock_revision
from research import library, stock_versions, visual_log

STOCKS = ('ektachrome100', 'provia100f')
STEPS = (-2, -1, 0, 1, 2)
LIGHTS = ('D55', 'D75', '3200 K')
LEVELS = (.0225, .045, .18, .72, .90)
EDGE = 640
OUT = library.HOME / 'results' / 'slide-character'
TEMPLATE = Path(__file__).with_name('slide_character.html')


def reference():
    stock_versions.check()
    versions = {}
    for key in STOCKS:
        stock = SLIDES[key]
        model = material.fingerprint(stock)
        revision = stock_revision(stock, model)
        if revision != key + '-v1':
            raise ValueError(f'Expected revision 1 for {key}, got {revision}')
        versions[key] = dict(revision=revision, renderer=model)
    return versions


def lab(rgb):
    """CIELAB of linear sRGB display values, using the matrix's own white."""
    xyz = rgb @ spectra.SRGB_TO_XYZ.T
    t = xyz / spectra.SRGB_TO_XYZ.sum(axis=1)
    d = 6 / 29
    f = np.where(t > d**3, np.cbrt(t), t / (3 * d**2) + 4 / 29)
    x, y, z = np.moveaxis(f, -1, 0)
    return np.stack([116*y-16, 500*(x-y), 200*(y-z)], axis=-1)


def differences(a, b):
    """Compare matched display pixels. Signed values are Provia minus E100."""
    left, right = lab(a), lab(b)
    de = colour.delta_E(left, right, method='CIE 2000')
    delta = right - left
    return dict(median=float(np.median(de)), p95=float(np.percentile(de, 95)),
                dL=float(np.median(delta[..., 0])), db=float(np.median(delta[..., 2])))


def chart_inputs(light):
    # Model white-balanced RGB files. Both slides see exactly the same RGB input.
    shape = colour.SpectralShape(380, 780, 5)
    source = (colour.sd_blackbody(3200, shape) if light == '3200 K'
              else colour.SDS_ILLUMINANTS[light].copy().align(shape))
    observer = spectra.observer(source.values, spectra.RGB_TO_XYZ)
    patches = colour.SDS_COLOURCHECKERS['ColorChecker N Ohta']
    colors = np.stack([sd.copy().align(shape).values for sd in patches.values()]) @ observer
    neutrals = np.repeat(np.array(LEVELS)[:, None], 3, axis=1)
    names = [f'{100*v:g}% gray' for v in LEVELS] + list(patches)
    return names, np.vstack([neutrals, colors])


def chart():
    rows = []
    for light in LIGHTS:
        names, rgb = chart_inputs(light)
        for ev in STEPS:
            pair = [material.forward(rgb, SLIDES[key], Controls(film_ev=ev)) for key in STOCKS]
            left, right = map(lab, pair)
            de = colour.delta_E(left, right, method='CIE 2000')
            for i, name in enumerate(names):
                rows.append(dict(light=light, ev=ev, patch=name, de=float(de[i]),
                                 lab=[left[i].tolist(), right[i].tolist()],
                                 rgb=[a[i].tolist() for a in pair]))
    return rows


def scenes():
    # Only the existing development roll. Never open assessment labels or new collections.
    entries = library.roll()
    if len(entries) != 60 or len({r['sha256'] for r in entries.values()}) != 60:
        raise ValueError('Expected 60 distinct development RAWs')
    for code, entry in sorted(entries.items()):
        yield code, entry['title'] if entry['credit'] else 'Development scene', library.cached(entry)
    plan, runs = visual_log.catalog(visual_log.PRIVATE, verify=True)
    src = plan['source']
    pinned = photo.load(visual_log.PRIVATE / 'anchor' / src['name'], edge=plan['edge'],
                        expected=src['sha256'], anchor=src['anchor_ev'],
                        raw_bradford=src.get("raw_bradford", False),
                        raw_noise_version=bayer_chroma_clean.mode_from_info(src))
    if not runs or visual_log.pixels(pinned) != plan['overview']:
        raise ValueError('Pinned baseline missing or decode changed')
    yield 'pin', 'Pinned photograph', pinned


def sweep(folder, number, source):
    """Meter at the existing proxy size once. Add manual EV after each stock decision."""
    desk = Darkroom(source)
    proof = replace(source, rgb=photo.resize(source.rgb, EDGE))
    modes = {}
    for assisted in (False, True):
        pairs = []
        for ev in STEPS:
            outputs, records = [], []
            for index, key in enumerate(STOCKS):
                cfg = Settings(material='reversal', slide_stock=key, finish=PLAIN, area_grain=False,
                               assist=assisted, filter_81c=False, manual=Controls(film_ev=ev))
                recipe = desk.resolve(cfg)
                data = recipe.as_dict()
                # Exercise persisted recipe replay rather than a second path for proofs.
                restored = Recipe.parse(data)
                if restored != recipe:
                    raise ValueError('Recipe changed on replay')
                image = restored.render(proof)
                if not np.isfinite(image).all() or image.min() < 0 or image.max() > 1:
                    raise ValueError('Invalid slide output')
                filename = f'{number:02d}-{int(assisted)}-{ev+2}-{index}.png'
                path = folder / filename
                photo.write_image(path, image)
                records.append(dict(file=filename, sha256=photo.sha256(path),
                                    controls=data['resolved'], status=data['evidence']['decision']['status']))
                outputs.append(image[3::8, 3::8].astype(float))
            pairs.append(dict(ev=ev, images=records, **differences(*outputs)))
        modes['assisted' if assisted else 'manual'] = pairs
    return dict(anchor=source.anchor, source=source.digest, pixels=visual_log.pixels(source),
                **modes)


def overview(rows):
    """Every development scene has equal weight. The private pin is separate."""
    rows = [r for r in rows if r['id'] != 'pin']
    result = {}
    for mode in ('manual', 'assisted'):
        stats = []
        for i, ev in enumerate(STEPS):
            pairs = [r[mode][i] for r in rows]
            stats.append(dict(ev=ev, **{k: float(np.median([p[k] for p in pairs]))
                                         for k in ('median', 'p95', 'dL', 'db')}))
        result[mode] = stats
    return result


def document(data):
    payload = json.dumps(data, allow_nan=False, separators=(',', ':')).replace('<', r'\u003c')
    return TEMPLATE.read_text().replace('<!--DATA-->', payload)


def build(folder):
    os.environ['FC_DETECTOR'] = 'cascade'
    versions = reference()
    rows = []
    for i, (code, name, source) in enumerate(scenes(), 1):
        result = sweep(folder, i, source)
        rows.append(dict(id=code, name=name, **result))
        print(i, 'of 61', flush=True)
    return dict(stocks=versions, edge=EDGE, input_version=photo.INPUT_VERSION,
                detector='cascade', colour=colour.__version__, rows=rows,
                summary=overview(rows), chart=chart())


def verify(folder):
    data = json.loads((folder / 'measurements.json').read_text())
    rows = data['rows']
    if (len(rows) != 61 or rows[-1]['id'] != 'pin' or len({r['id'] for r in rows}) != 61
            or len({r['source'] for r in rows[:-1]}) != 60):
        raise ValueError('Incomplete development roll or missing pin')
    if data['stocks'] != reference() or data['summary'] != overview(rows):
        raise ValueError('Study baseline or aggregate changed')
    if data['chart'] != chart():
        raise ValueError('Controlled patch response changed')
    if (folder / 'index.html').read_text() != document(data):
        raise ValueError('Viewer and measurement record differ')
    count = 0
    for number, row in enumerate(rows, 1):
        for mode, label in enumerate(('manual', 'assisted')):
            for step, ev in zip(row[label], STEPS, strict=True):
                if step['ev'] != ev or len(step['images']) != 2:
                    raise ValueError('Exposure sweep changed')
                for index, image in enumerate(step['images']):
                    name = f'{number:02d}-{mode}-{ev+2}-{index}.png'
                    if image['file'] != name or photo.sha256(folder / name) != image['sha256']:
                        raise ValueError(f'Proof changed at {name}')
                    count += 1
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--verify', type=Path, help='Check a saved private comparison directory')
    args = parser.parse_args()
    if args.verify:
        print('Verified', verify(args.verify), 'proofs')
        return
    OUT.mkdir(parents=True, exist_ok=True)
    target = OUT / datetime.now(timezone.utc).strftime('v1-%Y%m%dT%H%M%SZ')
    with tempfile.TemporaryDirectory(dir=OUT) as tmp:
        folder = Path(tmp)
        data = build(folder)
        (folder / 'measurements.json').write_text(json.dumps(data, allow_nan=False))
        (folder / 'index.html').write_text(document(data))
        folder.rename(target)
    print(target / 'index.html')


if __name__ == '__main__':
    main()
