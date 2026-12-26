"""Separate natural-scene check on all eight CS-413 location scans.

Requires scikit-image for registration. No scene colors or correspondences
modify the negative, exposure, lab timing, print or any profile.
"""
import argparse
from itertools import combinations_with_replacement
import json
import math
from pathlib import Path

import numpy as np
from PIL import Image
from scipy.ndimage import gaussian_filter, map_coordinates
from skimage.feature import SIFT, match_descriptors
from skimage.measure import ransac
from skimage.transform import ProjectiveTransform

from filmcomputer import photo
from . import identity, negative, paired

PAIRS = ((45, 46), (44,), (43,), (42,), (40, 41), (36, 37, 38, 39), (34, 35), (33,))
HASHES = {
    "film0.tif": "cbe2f2121b93879b7d2556dffaf09427ccf8c64b4a7673ef999d4f0578c5c17b",
    "film1.tif": "134d7f57ede5eed86b2ccd03822b4415a5b7e55376ba9c7fbc8b31168a5b040d",
    "film2.tif": "20e1319a5b4d4debee824d9b415c9bf4b49457ef19bf9ce1c17d2fcb11cfd1ec",
    "film3.tif": "613b25988e0825771ccf1fb34fb8fb7f18dcc2187bf83416bab56c66ad07ca5e",
    "film4.tif": "0a13cf9c6c8f7c9e882dadd5795cbb996211a54c2f669e3e11620aabb139cb69",
    "film5.tif": "21e694a74db6487b8668536cb9ea6f2f9500ee48c51a62ff3f1a990685278893",
    "film6.tif": "fe03ed0a47f09fc69c53c9c7f472ba4831c1abdd05eb92b457c0f72f28baa7d7",
    "film7.tif": "d38a15b8f9897a31f33ef5005682f4532b7ab552c50dd941bd435b0355415590",
    "raw33.rw2": "7466e8fe1b181aa67bc80c3dcef3fee4bfeccd8c0b3248883ded5a3be797496c",
    "raw34.rw2": "04db0aa060cbb8777aa32f15617d436b88a77752edf5df03dbc757a7347bc9d8",
    "raw35.rw2": "baa96e2c03c4fb5f02cf737cd9b7fe4f60f28a8a773ce5c702b304f48882aaf5",
    "raw36.rw2": "8b7799b5b2ddc07502ba25293dacd5b9ec6b9677492b87b0a9bf882f245e4383",
    "raw37.rw2": "16bef3b3645ca79d02d87375100c49e6a76ab6c4e5ac9a4df95cad12c1b59400",
    "raw38.rw2": "5218ca7765acdeae00c2c3fcedaeb2852969f0484491e49fdbf134f27ae4ed85",
    "raw39.rw2": "04fec504f0ff8b3611b5efa7e41e784cfbe33fbe603ea74e786732005bbe466a",
    "raw40.rw2": "62999d313bf0b59a6f7a155853599cdd3ac163e29000276af75b3c037b9c79b6",
    "raw41.rw2": "09bed17278d46b97929edae68b88eacfd24758bbd2a977a0b5ab7e07510683e5",
    "raw42.rw2": "60c9f1069f2c45ddac7c67c778e14abc1e34fdcf96acd1866f4e5d2fa730454e",
    "raw43.rw2": "39aa1e0b29a6a8ec822e1a0eca74a57f5485566258de31bd01840cd477f3b2bb",
    "raw44.rw2": "5b6f6a794851894cad8c5c20caa087603d2a6127039d3d4f1d20a2d5511d0082",
    "raw45.rw2": "6c31063064a4b50b44a1a9a796dadd1d93009a6353f448a95c78bc5d9579a9ff",
    "raw46.rw2": "d74633fe91b93e72a88435df7e24d7f09484c0d4ca4f4700728964378cadf2cb",
}


def features(lightness):
    # Tone normalization is used exclusively to find geometric landmarks.
    a = np.log1p(lightness/.015)
    low, high = np.percentile(a, (.5, 99.6))
    sift = SIFT(upsampling=1, c_dog=.008)
    sift.detect_and_extract(gaussian_filter((a-low)/(high-low), 1.1))
    return sift.positions[:, ::-1], sift.descriptors


def align(film, raw):
    a, b = match_descriptors(film[1], raw[1], max_ratio=.78).T
    src, dst = film[0][a], raw[0][b]
    # Use one homography to tolerate different fields of view and camera tilt.
    model, ok = ransac((src, dst), ProjectiveTransform, min_samples=4, residual_threshold=5.,
                       rng=19, max_trials=1200)
    if ok is None or ok.sum() < 60:
        raise ValueError("Unreliable correspondence")
    return model, dict(landmarks=int(ok.sum()), median_px=float(np.median(model.residuals(src[ok], dst[ok]))))


def areas(model, shape, spacing):
    offsets = np.arange(-spacing//4, spacing//4+1)
    y, x = np.mgrid[spacing//2:803:spacing, spacing//2:1200:spacing]
    patches = np.stack(np.meshgrid(offsets, offsets), axis=-1).reshape(-1, 2)
    scan = np.stack((x.ravel(), y.ravel()), 1)[:, None, :] + patches
    raw = model(scan.reshape(-1, 2)).reshape(scan.shape)
    keep = np.ones(len(scan), bool)
    for tiles, size in ((scan, (803, 1200)), (raw, shape[:2])):
        keep &= np.all((tiles >= 1.) & (tiles <= np.array(size[::-1])-2.), axis=(1, 2))
    if np.mean(keep) < .6:
        raise ValueError("Less than 60% overlap")
    return scan[keep], raw[keep]


def read(image, positions):
    yx = positions.transpose(2, 0, 1)[::-1]
    return np.stack([np.median(map_coordinates(plane, yx, order=1), axis=1)
                     for plane in image.transpose(2, 0, 1)], axis=1)


def render(frame, arm, ev=0., timing=.4):
    if arm == "v5":
        from filmcomputer.darkroom import Darkroom, Finish, Settings
        from filmcomputer.types import Controls
        if timing not in (0., .4):
            raise ValueError("Use one-light or standard timing for the control")
        s = Settings(negative_stock="cinestill800t", assist=False, finish=Finish(grain=0.),
                     one_light=timing == 0., manual=Controls(film_ev=ev))
        return Darkroom(frame).resolve(s).render(frame, accelerated=True)
    v = int(arm[1:])
    return identity.projection(v).render(frame.rgb, negative.Settings(grain=0., ev=ev),
                                         **identity.rendering(v, frame.info.get("scene_wb"), timing))


def paired_interval(candidate, control):
    """Exact scan-level paired bootstrap percentile interval for the difference of medians."""
    a, b = np.asarray(candidate), np.asarray(control)
    n = len(a)
    draws = np.asarray(list(combinations_with_replacement(range(n), n)))
    probability = [math.factorial(n)/n**n/math.prod(math.factorial(k) for k in np.bincount(row))
                   for row in draws]
    improvement = np.median(b[draws], axis=1) - np.median(a[draws], axis=1)
    interval = np.quantile(improvement, [.025, .975], weights=probability, method="inverted_cdf")
    return dict(better=int(np.sum(a < b)), change=float(np.median(b)-np.median(a)),
                resampled_interval=interval.tolist())


def display_images(folder, index, frame_id, scan, model, images):
    """Local viewing only. Warp after scoring. Transparent pixels have no counterpart."""
    h, w = scan.shape[:2]
    y, x = np.indices((h, w))
    coords = model(np.column_stack((x.ravel(), y.ravel()))).T[::-1].reshape(2, h, w)

    def png(rgb):
        return np.rint(photo.encode_srgb(rgb)*255.).astype(np.uint8)

    reference = folder / f"scan-{index}.png"
    if not reference.exists():
        Image.fromarray(png(scan)).save(reference)
    for name, rgb in images.items():
        inside = np.all((coords >= 0) & (coords < np.array(rgb.shape[:2])[:, None, None]-1), axis=0)
        aligned = np.stack([map_coordinates(c, coords, order=1) for c in rgb.transpose(2, 0, 1)], -1)
        out = np.dstack([png(aligned), np.where(inside, 255, 0).astype(np.uint8)])
        Image.fromarray(out).save(folder / f"{name}-{index}-{frame_id}.png")


def score(est, ref, bands):
    delta = paired.delta(est, ref)
    difference = paired.lab(est) - paired.lab(ref)
    groups = [paired.summary(delta[bands == i]) if np.any(bands == i) else None for i in range(3)]
    return dict(**paired.summary(delta), bias_lab=np.median(difference, axis=0).tolist(),
                bands=groups), delta


def compare(root, released=False, *, viewer=None, brackets=False):
    # Gallery images are optional local output. The default report is numeric only.
    if brackets and viewer:
        raise ValueError("The gallery uses fixed metering. Run brackets separately.")
    if viewer:
        if not released:
            raise ValueError("The comparison page requires --released")
        viewer.mkdir(mode=0o700, parents=True, exist_ok=False)
    windows = {}
    arms = ("r3", "r6", "r7", "r8") + (("v5",) if released else ())
    choices = {arm: (arm, 0., .4) for arm in arms}
    if brackets:
        # A sensitivity check, never a per-frame search for a favorable result.
        choices = {f"{arm}_{ev:+d}_{timing:.1f}": (arm, ev, timing)
                   for arm in (("r6", "v5") if released else ("r6",))
                   for ev in (-1, 0, 1, 2) for timing in (0., .4)}
        choices["r6_+0_1.0"] = ("r6", 0, 1.)
    results = {}
    # Two grid spacings. All exposures count equally within each scan.
    for n, inputs in enumerate(PAIRS):
        path = root / f"film{n}.tif"
        if photo.sha256(path) != HASHES[path.name]:
            raise ValueError("Unknown scan")
        with Image.open(path) as image:
            scan = photo.decode_srgb(np.asarray(image.resize((1200, 803), Image.Resampling.BICUBIC))/255.)
        marks = features(scan @ photo.REC709_Y)
        rows = {}
        for i in inputs:
            raw = root / f"raw{i}.rw2"
            frame = photo.load(raw, edge=1200, expected=HASHES[raw.name], daylight_gate=True)
            model, row = align(marks, features(frame.rgb @ photo.REC2020_Y))
            images = {k: render(frame, *settings).clip(0., 1.) for k, settings in choices.items()}
            for size in (24, 48):
                source, target = areas(model, frame.rgb.shape, size)
                ref = read(scan, source)
                levels = paired.lab(ref)[:, 0]
                bands = np.digitize(levels, [20., 70.])
                data, errors = {}, {}
                for arm, image in images.items():
                    data[arm], errors[arm] = score(read(image, target), ref, bands)
                row[str(size)] = data
                if viewer and size == 24:
                    samples = np.column_stack([source.mean(1), levels, errors["v5"],
                                               errors["r3"], errors["r6"], errors["r7"], errors["r8"]])
                    windows[str(i)] = samples.round(2).tolist()
            if viewer:
                display_images(viewer, n, i, scan, model, images)
            rows[str(i)] = row
        results[str(n)] = rows
    typical = {}
    for size in ("24", "48"):
        per_scene = {arm: [float(np.median([row[size][arm]["median"] for row in group.values()]))
                           for group in results.values()] for arm in choices}
        typical[size] = {arm: dict(median=float(np.median(a)), per_scan=a)
                         for arm, a in per_scene.items()}
        if not brackets:
            typical[size]["r8_vs_r7"] = paired_interval(per_scene["r8"], per_scene["r7"])
        if released and not brackets:
            for candidate in ("r6", "r7", "r8"):
                typical[size][candidate + "_vs_v5"] = paired_interval(per_scene[candidate], per_scene["v5"])
    report = dict(typical=typical, by_scan=results)
    if viewer:
        template = Path(__file__).with_name("locations.html").read_text()
        data = json.dumps(dict(**report, windows=windows), separators=(",", ":"), allow_nan=False)
        page = template.replace("/*DATA*/null", data)
        with (viewer / "index.html").open("x") as stream:
            stream.write(page)
    return report


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    p.add_argument("--released", action="store_true")
    p.add_argument("--viewer", type=Path, help="Create a new private, offline visual check with --released")
    p.add_argument("--brackets", action="store_true", help="Fixed exposure and printer balance sweep")
    args = p.parse_args()
    data = compare(args.folder, args.released, viewer=args.viewer, brackets=args.brackets)
    print(json.dumps(data, indent=2, allow_nan=False))
