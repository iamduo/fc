"""Private, append-only stock comparisons using the same pinned photograph every time."""
import argparse
from dataclasses import asdict
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import shutil
import tempfile

from filmcomputer import bayer_chroma_clean, catalog as stock_catalog, material, photo
from filmcomputer.darkroom import Darkroom, Finish, PLAIN, Settings
from filmcomputer.detail import native_crop
from filmcomputer.types import FAMILIES, INSTANTS, NEGATIVES, RELEASED_SLIDES, SLIDES
from filmcomputer.versions import history
from research.stock_versions import ROOT, git

PRIVATE = Path(os.environ['FC_VISUAL_LOG']) if 'FC_VISUAL_LOG' in os.environ else (ROOT / 'calibration-private')
TEMPLATE = Path(__file__).with_name('visual_log.html')


def save(path, data):
    path.write_text(json.dumps(data, indent=2, allow_nan=False) + '\n', encoding='utf-8')


def pixels(image):
    return hashlib.sha256(memoryview(image.rgb).cast('B')).hexdigest()


def pin(root, path, crops):
    """Keep a verified private copy so moving the original cannot break comparisons."""
    if (root / 'anchor').exists() or (root / 'runs').exists():
        raise FileExistsError('This log already has a photograph. Use record for the next comparison.')
    root.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        source = folder / ('source' + path.suffix.lower())
        digest = photo.sha256(path)
        shutil.copyfile(path, source)
        source.chmod(0o400)
        edge = 1920
        preview, native = photo.load(source, expected=digest, edge=edge, with_native=True)
        h, w = native.rgb.shape[:2]
        regions = []
        for name, x, y, width, height in crops:
            x, y, width, height = map(int, (x, y, width, height))
            if not name.strip() or not (0 <= x < x+width <= w and 0 <= y < y+height <= h):
                raise ValueError('Each crop needs a name and an area inside the decoded frame')
            regions.append(dict(name=name, box=[x, y, width, height]))
        plan = dict(source=preview.summary(), edge=edge, overview=pixels(preview),
                    native=pixels(native), crops=regions, finishes={
                        'plain': asdict(PLAIN),
                        '56': asdict(Finish(.7, .7, 1., 56., 137)),
                        '90': asdict(Finish(.7, .7, 1., 90., 137))})
        save(folder / 'plan.json', plan)
        (folder / 'plan.json').chmod(0o400)
        folder.rename(root / 'anchor')


def catalog(root, verify=False):
    plan_path = root / 'anchor' / 'plan.json'
    plan = json.loads(plan_path.read_text())
    digest = photo.sha256(plan_path)
    if verify and photo.sha256(plan_path.parent / plan['source']['name']) != plan['source']['sha256']:
        raise ValueError('Pinned photograph changed')
    runs = []
    for directory in sorted((root / 'runs').glob('*')):
        if not directory.is_dir():
            continue
        manifest = directory / 'manifest.json'
        entry = json.loads(manifest.read_text())
        if entry['plan_sha256'] != digest or directory.name != entry['id']:
            raise ValueError('Comparison protocol changed. Preserve the original plan and captures.')
        if verify:
            for name, expected in entry['files'].items():
                if photo.sha256(directory / name) != expected:
                    raise ValueError(f'Changed proof in {directory.name} / {name}')
        extra = root / 'experiments' / entry['id']
        if extra.exists():
            sweep = json.loads((extra / 'sweep.json').read_text())
            if sweep['manifest'] != photo.sha256(manifest):
                raise ValueError('Exposure experiment belongs to another capture')
            if verify:
                for frame in sweep['frames']:
                    for image in frame['images']:
                        if photo.sha256(extra / image['file']) != image['sha256']:
                            raise ValueError('Changed experiment proof')
            entry.update(experiment=True, sweep=sweep)
        runs.append(entry)
    return plan, runs


def attach_sweep(root, run_id, study):
    """Archive just the pin from a completed E100 / Provia sweep. Preserve the run."""
    from research.slide_character import STEPS, STOCKS
    plan, runs = catalog(root, verify=True)
    run = next((r for r in runs if r['id'] == run_id), None)
    if run is None:
        raise ValueError('Unknown run')
    target = root / 'experiments' / run_id
    if target.exists():
        raise FileExistsError('This run already has an exposure experiment')
    data = json.loads((study / 'measurements.json').read_text())
    pins = [row for row in data['rows'] if row['id'] == 'pin']
    if (len(pins) != 1 or pins[0]['source'] != plan['source']['sha256']
            or pins[0]['pixels'] != plan['overview'] or pins[0]['anchor'] != plan['source']['anchor_ev']):
        raise ValueError('Exposure study uses a different pinned input')
    for key in STOCKS:
        item = run['stocks'][SLIDES[key]]
        if data['stocks'][key] != dict(revision=item['revision'],
                                       renderer=item['recipes']['plain']['renderer_sha256']):
            raise ValueError('Exposure experiment does not match this stock revision')
    frames = []
    target.parent.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        for mode in ('manual', 'assisted'):
            for ev, pair in zip(STEPS, pins[0][mode], strict=True):
                if pair['ev'] != ev or len(pair['images']) != len(STOCKS):
                    raise ValueError('Incomplete exposure pair')
                images = []
                for key, image in zip(STOCKS, pair['images']):
                    src = Path(image['file'])
                    if src.name != str(src) or src.suffix != '.png':
                        raise ValueError('Expected a local PNG')
                    name = f'{key}-{mode}-{ev:+d}.png'
                    shutil.copyfile(study / src, folder / name)
                    if photo.sha256(folder / name) != image['sha256']:
                        raise ValueError('Changed experiment proof')
                    images.append(dict(image, file=name, stock=SLIDES[key]))
                frames.append(dict(mode=mode, ev=ev, images=images))
        save(folder / 'sweep.json', dict(frames=frames, edge=data['edge'],
             created=datetime.now(timezone.utc).isoformat(),
             manifest=photo.sha256(root / 'runs' / run_id / 'manifest.json')))
        for path in folder.iterdir():
            path.chmod(0o400)
        folder.rename(target)
    return rebuild(root, verify=True)


def rebuild(root, verify=False):
    plan, runs = catalog(root, verify)
    if not runs:
        raise ValueError('Record a baseline first')
    # Embedded data keeps file:// viewing offline. Never insert notes as HTML.
    data = json.dumps(dict(plan=plan, runs=runs), allow_nan=False).replace('<', r'\u003c')
    html = TEMPLATE.read_text(encoding='utf-8').replace('<!--DATA-->', data)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        page = Path(tmp) / 'index.html'
        page.write_text(html, encoding='utf-8')
        page.replace(root / 'index.html')
    return root / 'index.html'


def materials():
    for name in FAMILIES:
        if name == 'negative':
            for negative in NEGATIVES:
                yield dict(material=name, negative_stock=negative)
        elif name == 'reversal':
            for slide in SLIDES:
                yield dict(material=name, slide_stock=slide)
        elif name == 'instant':
            for instant in INSTANTS:
                yield dict(material=name, instant_stock=instant)
        else:
            yield dict(material=name)


def capture(folder, room, native, plan, params, *, isolate=False, grain_trial=None, stock_grain=False, legacy=False):
    def proof(key, rgb):
        filename = f'{stock}-{key}.png'
        photo.write_image(folder / filename, rgb)
        return filename

    stock = Settings(**params).stock
    if legacy or grain_trial:
        params = dict(params, area_grain=False)
    if stock_grain and stock != 'neutral':
        params = dict(params, stock_grain=True)
    recipes, views = {}, {}
    finishes = dict(plan['finishes'])
    if grain_trial and stock in grain_trial:
        for gate in ('56', '90'):
            finishes[f'{gate}-trial'] = dict(finishes[gate], grain=grain_trial[stock])
    if isolate and stock != 'neutral':
        effects = ('grain', 'diffusion', 'halation')
        for gate in ('56', '90'):
            for effect in effects:
                finishes[f'{gate}-{effect}'] = dict(finishes[gate], **{
                    other: 0. for other in effects if other != effect})
    for mode, finish in finishes.items():
        if stock == 'neutral' and mode != 'plain':
            continue  # Neutral has no spatial model.
        recipe = room.resolve(Settings(**params, assist=False, finish=Finish(**finish)))
        recipes[mode] = recipe.as_dict()
        if mode == 'plain':
            views['frame'] = proof('frame', recipe.render(room.photo))
        for i, crop in enumerate(plan['crops']):
            key = f'{i}-{mode}'
            views[key] = proof(key, native_crop(native, recipe, *crop['box']))
    revision = recipes['plain']['stock_revision']
    entries = history().get(stock, [])
    entry = next((e for e in entries if e['revision'] == revision), None)
    name = entry['name'] if entry else (entries[-1]['name'] if entries else stock)
    profiles = {k: photo.sha256(p) for k, p in stock_catalog.profile_paths(stock).items()}
    return stock, dict(name=name, revision=revision, views=views, recipes=recipes,
                       profiles=profiles, register=entry)


def pinned(root, plan):
    """Replay the recorded RAW mode. Pre-profile pins used a scalar meter."""
    source = plan['source']
    options = dict(raw_exposure=source.get('raw_exposure', 'linear'),
                   auto_exposure=source.get('auto_exposure', True),
                   raw_profile_version=source.get('raw_profile_version', 1),
                   raw_bradford=source.get("raw_bradford", False),
                   raw_noise_version=bayer_chroma_clean.mode_from_info(source))
    preview, native = photo.load(root / 'anchor' / source['name'], edge=plan['edge'], with_native=True,
                                 expected=source['sha256'], anchor=source['anchor_ev'], **options)
    summary = preview.summary()
    for field in options:
        if field not in source:
            summary.pop(field, None)
    if (summary != source or pixels(preview) != plan['overview'] or pixels(native) != plan['native']):
        raise ValueError('Decoded input changed. Check the decoder before comparing stock versions.')
    return preview, native


def record(root, label, note, *, experiment=False, isolate=False, grain_trial=None, stock_grain=False,
           legacy=False, slide_view='lab_scan'):
    if not label.strip() or not note.strip():
        raise ValueError('Supply a label and a change note')
    if slide_view not in ('lab_scan', 'lightbox'):
        raise ValueError('Unknown slide view')
    plan, previous = catalog(root)
    anchor = root / 'anchor'
    preview, native = pinned(root, plan)
    room = Darkroom(preview)
    number = int(previous[-1]['id']) + 1 if previous else 1
    run_id = f'{number:06d}'
    run = dict(id=run_id, label=label, note=note, created=datetime.now(timezone.utc).isoformat(),
               head=git('rev-parse', 'HEAD'), modified=bool(git('status', '--porcelain', '--', 'filmcomputer')),
               plan_sha256=photo.sha256(anchor / 'plan.json'), stocks={})
    if stock_grain:
        if grain_trial or legacy:
            raise ValueError('Keep the legacy slider experiment separate from stock grain')
        run['stock_grain'] = True
    if experiment or isolate or grain_trial or stock_grain:
        run.update(experiment=True, isolated=isolate)
    if grain_trial:
        if set(grain_trial) != set(RELEASED_SLIDES.values()) or isolate:
            raise ValueError('Record the four slide Grain settings as a separate experiment')
        run['grain_trial'] = grain_trial
    runs = root / 'runs'
    runs.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        folder = Path(tmp)
        raw_pairs = {}
        for params in materials():
            if params['material'] == 'reversal' and slide_view == 'lightbox':
                params['slide_view'] = slide_view
            stock_room, stock_native = room, native
            probe_params = dict(params)
            if legacy or grain_trial:
                probe_params['area_grain'] = False
            if stock_grain and Settings(**params).stock != 'neutral':
                probe_params['stock_grain'] = True
            probe_cfg = Settings(raw_noise_version=plan['source'].get('raw_noise_version', 1), **probe_params)
            if plan['source'].get('latitude') == 'raw' and (
                    probe_cfg.use_highlight_recovery or probe_cfg.raw_noise_mode != bayer_chroma_clean.mode_from_info(plan['source'])):
                pair_key = (probe_cfg.use_highlight_recovery, probe_cfg.raw_noise_mode)
                if pair_key not in raw_pairs:
                    src = plan['source']
                    opts = dict(raw_exposure=src.get('raw_exposure', 'linear'),
                                auto_exposure=src.get('auto_exposure', True),
                                raw_profile_version=src.get('raw_profile_version', 1),
                                highlight_recovery=pair_key[0],
                                raw_bradford=src.get("raw_bradford", False),
                                raw_noise_version=pair_key[1])
                    hr_prev, hr_nat = photo.load(anchor / src['name'], edge=plan['edge'], with_native=True,
                                                 expected=src['sha256'], anchor=src['anchor_ev'], **opts)
                    raw_pairs[pair_key] = (Darkroom(hr_prev), hr_nat)
                stock_room, stock_native = raw_pairs[pair_key]
            stock, item = capture(folder, stock_room, stock_native, plan, params,
                                  isolate=isolate, grain_trial=grain_trial, stock_grain=stock_grain, legacy=legacy)
            run['stocks'][stock] = item
            print(run_id, item['revision'], flush=True)
        run['files'] = {p.name: photo.sha256(p) for p in sorted(folder.glob('*.png'))}
        save(folder / 'manifest.json', run)
        for path in folder.iterdir():
            path.chmod(0o400)
        folder.rename(runs / run_id)
    return rebuild(root)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest='command', required=True)
    init = commands.add_parser('pin', help='Copy and lock the local comparison photograph once')
    init.add_argument('file', type=Path)
    init.add_argument('--crop', nargs=5, action='append', required=True,
                      metavar=('NAME', 'X', 'Y', 'WIDTH', 'HEIGHT'))
    add = commands.add_parser('record', help='Append all current materials using the pinned original')
    add.add_argument('--label', required=True)
    add.add_argument('--note', required=True)
    add.add_argument('--experiment', action='store_true', help='Label an unreleased comparison')
    add.add_argument('--stock-grain', action='store_true', help='Compare experimental stock grain at the pinned settings')
    add.add_argument('--slide-view', choices=('lab_scan', 'lightbox'), default='lab_scan',
                     help='Choose the white reference for the four slides (default: lab_scan)')
    add.add_argument('--isolate', action='store_true', help='Include separate effect crops as an experiment')
    sweep = commands.add_parser('attach-sweep', help='Archive pinned exposure pairs on a previous run')
    sweep.add_argument('run_id')
    sweep.add_argument('study', type=Path)
    commands.add_parser('verify', help='Check the pinned file and proofs, then rebuild the viewer')
    args = parser.parse_args()
    if args.command == 'pin':
        pin(PRIVATE, args.file, args.crop)
    elif args.command == 'record':
        print(record(PRIVATE, args.label, args.note, experiment=args.experiment, isolate=args.isolate,
                     stock_grain=args.stock_grain, slide_view=args.slide_view))
    elif args.command == 'attach-sweep':
        print(attach_sweep(PRIVATE, args.run_id, args.study))
    else:
        print(rebuild(PRIVATE, verify=True))


if __name__ == '__main__':
    main()
