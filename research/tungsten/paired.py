"""Evaluation only. Read thirteen CS-413 chart pairs locally, without fitting the stock.

See research/Independent-800T.md for the source, exclusions and limitations.
This module emits aggregate scores. It never writes images or patch tables.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import colour
import numpy as np
from PIL import Image

from filmcomputer import photo, spectra
from . import negative
from .identity import projection, rendering

# Anonymous file ordinals, followed by chart center coordinates on a 600 px
# wide scan and 405 px tall RAW. Clockwise TL,TR,BR,BL. Rotate strip RAWs CCW.
CHARTS = {
    "TE226": (20, 18, [(89, 103), (488, 97), (488, 296), (94, 300)],
              [(112, 141), (422, 135), (422, 290), (117, 293)]),
    "strip_1": (31, 7, [(153, 106), (451, 113), (452, 197), (153, 197)],
                [(180, 144), (407, 149), (407, 212), (180, 212)]),
    "strip_2": (35, 1, [(143, 112), (452, 115), (452, 203), (142, 198)],
                [(172, 148), (408, 149), (408, 218), (171, 215)]),
    "strip_3": (33, 2, [(135, 113), (441, 120), (440, 207), (133, 201)],
                [(183, 147), (416, 153), (415, 218), (182, 215)]),
    "strip_4": (32, 6, [(103, 110), (400, 117), (399, 200), (103, 199)],
                [(184, 139), (416, 142), (416, 207), (184, 208)]),
    "lamp_a_green": (26, 12, [(236, 128), (549, 125), (550, 215), (237, 217)],
                     [(170, 156), (412, 158), (412, 226), (170, 226)]),
    "lamp_a_yellow": (27, 11, [(228, 127), (541, 128), (541, 217), (228, 218)],
                      [(176, 160), (411, 165), (410, 230), (176, 230)]),
    "lamp_a_blue": (28, 10, [(187, 126), (494, 129), (493, 216), (187, 215)],
                    [(182, 155), (415, 158), (414, 224), (182, 224)]),
    "lamp_a_red": (30, 9, [(186, 135), (493, 136), (493, 223), (186, 224)],
                   [(179, 169), (412, 170), (412, 237), (179, 237)]),
    "lamp_b_red": (25, 14, [(135, 168), (443, 169), (443, 255), (135, 259)],
                   [(168, 187), (411, 189), (411, 258), (168, 258)]),
    "lamp_b_yellow": (23, 15, [(139, 172), (447, 174), (447, 261), (139, 263)],
                      [(176, 192), (418, 195), (418, 263), (175, 263)]),
    "lamp_b_green": (22, 16, [(159, 159), (465, 164), (464, 250), (158, 251)],
                     [(172, 182), (414, 186), (413, 254), (171, 254)]),
    "lamp_b_blue": (21, 17, [(163, 149), (469, 150), (469, 236), (163, 240)],
                    [(175, 167), (416, 167), (416, 236), (175, 238)]),
}
# SHA-256 of the public downloads. Do not redistribute the files.
HASHES = {
    "film26.tif": "cbd104bca885bfab227d72fdf0cbbd18a19d48a1f8be3e84a8c348664116fa4b",
    "film27.tif": "5e698f976f874176ab91932a3a4ddbc583ad6729013723243910e93b5d1b61c8",
    "film28.tif": "de678642779a4e7c722803651dcf374815b9aba4e7180f6d7ab486756a94b381",
    "film30.tif": "c1ec1886d4fec03dd3733596fb26c0600db50da02b2ef8f4fbf8c60d6105ba28",
    "film25.tif": "bca626ad7ac5b623ec75de44cb7210456224ee707796887046ebe92dcd027195",
    "film23.tif": "ff873eb743fccab23e76733016dee4de1bd61f92070e496b6c0e0df6e95b57b1",
    "film22.tif": "921646367cf5ee04dd7198023c4aa9a0f975f9b400282d545e29f61080f2d6c1",
    "film21.tif": "7a5d36fc432cba720b3993e98b0540f704fb3483500049fea6403a4408052d4e",
    "raw12.rw2": "62d9e274290c15f257b0dbe78bd54974577bead754673b2ef75a49f154872f53",
    "raw11.rw2": "e458550f34fedee9a6308c99c594be582ec6ba63fbfe3dd79d34ea78a59c28cf",
    "raw10.rw2": "b61d8e7b1f20d58d13f4518b2d2f9aac3a4fe2d24449edbe7e1bd3a8ddf3d46d",
    "raw9.rw2": "6f94edac426f4382d8b34ed122de0ee48df005f1c00105546fa1bfd0ec4065cb",
    "raw14.rw2": "a3fb99a54add6a7ec5eef30ce19e6817c0459618b4895e8a1c3168ff835390fe",
    "raw15.rw2": "62ac84bd0128085fa1fb9ab19b7206225e922d696e0ddca0ad4ae14aa8721fe3",
    "raw16.rw2": "5a4a105dd436d32474886a84187a926b880bf73ff281bd27187cc691ec25d297",
    "raw17.rw2": "ac4c72c38e1eccb175db9859bc115fe9852dc51a9053e814c3836d0b7f888cb9",
    "raw1.rw2": "9de5aca2306dd50a11b06cc4913b5420b17b8e4a540797990e46f9ec5c75414d",
    "raw18.rw2": "13317fe24f9051a12867ae03f07710d5fb208e62aa5a5156cf7ecfaaf9c1c9ea",
    "raw2.rw2": "9e0f253bf2282bfaf803a4a14077ad451ea5ef8124efe9bc0d144f42045e458f",
    "raw6.rw2": "ca695c9d05b11d26860a80115bcd50e3fb5a27d90ab86fcdcc38ffc20087bab4",
    "raw7.rw2": "b0d35b73f8083ae1970580b1b7ac74daa6b9fc711f2f2d80c7c1b972b3b70403",
    "film20.tif": "ad0233344185976c4458d989482787eca944d80ae4a0fab10c3784b7c1b9a052",
    "film31.tif": "84bd6025c1581e60cfc8a14901b6492ca9d8fe99cee0616fe10d794a7b093a19",
    "film32.tif": "616a457c977979ce6bd430d62a0179b324702fdda5b14037e34f08899a40dbd4",
    "film33.tif": "6d3a27be8d98f655854f64aeda9629f678c208de0ea646d366a3d0a4cf8197bf",
    "film35.tif": "1ec69a9f0970703b500f547233cefdc72a7b276f5de2dcd67da76844ea2cb6c9",
}


def positions(name, raw):
    corners = CHARTS[name][3 if raw else 2]
    x, y = np.meshgrid(np.linspace(0, 1, 9 if name == "TE226" else 8),
                       np.linspace(0, 1, 5 if name == "TE226" else 3))
    weights = np.stack([(1-x)*(1-y), x*(1-y), x*y, (1-x)*y], -1)
    return weights.reshape(-1, 4) @ corners


def samples(image, name, raw, half):
    factor = image.shape[0]/405 if raw else image.shape[1]/600
    centers = np.rint(positions(name, raw) * factor).astype(int)
    r = max(1, round(half * factor))
    for x, y in centers:
        yield image[y-r:y+r+1, x-r:x+r+1]


def medians(image, name, raw, half=6):
    return np.asarray([np.median(p, axis=(0, 1)) for p in samples(image, name, raw, half)])


def lab(linear):
    return colour.XYZ_to_Lab(linear.clip(0., 1.) @ spectra.SRGB_TO_XYZ.T)


def delta(test, target):
    return colour.delta_E(lab(test), lab(target), method="CIE 2000")


def summary(values):
    return dict(count=len(values), median=float(np.median(values)), mean=float(values.mean()),
                p95=float(np.percentile(values, 95)))


def chart_pair(root, name, edge=1800):
    n, i, *_ = CHARTS[name]
    f = root / f"film{n}.tif"
    d = root / f"raw{i}.rw2"
    if photo.sha256(f) != HASHES[f.name]:
        raise ValueError(f"Different reference scan for {name}")
    with Image.open(f) as image:
        if image.size != (5456, 3649) or image.mode != "RGB":
            raise ValueError("Unexpected scan")
        scan = np.asarray(image)
    return scan, photo.load(d, edge=edge, daylight_gate=True, expected=HASHES[d.name])


def crops(image, name, half):
    pixels = image if name == "TE226" else np.rot90(image)
    return medians(pixels, name, True, half)


def margin_white(image, name, raw):
    """Sample the unprinted strip between the two black borders.

    Sixteen regions outside the scored colors. Locate the narrow paper gap
    by maximum strip brightness in a fixed window at each column. Use the
    median across all sixteen offsets in Lab only as a nuisance diagnostic.
    """
    corners = positions(name, raw).reshape(3, 8, 2)
    scale = image.shape[0]/405 if raw else image.shape[1]/600
    margins = []
    for i in (0, 2):
        for p, step in zip(corners[i], corners[i] - corners[1], strict=True):
            rows = []
            for gap in np.linspace(.61, .86, 9):
                x, y = np.rint(scale * (p + gap * step)).astype(int)
                w, h = round(scale * 6), max(1, round(scale * 1.5))
                rows.append(np.median(image[y-h:y+h+1, x-w:x+w+1], axis=(0, 1)))
            margins.append(max(rows, key=lambda a: np.sum(a)))
    return np.asarray(margins)


def pointwise(raw, balance, arm, one_light=False):
    if arm == "v5":
        from filmcomputer import catalog
        from filmcomputer.types import Controls
        return catalog.balance_forward(raw[None, ...], "cinestill800t", Controls(),
                                        scene_wb=balance, one_light=one_light)[0]
    cfg = negative.Settings(grain=0., diffusion=0., halation=0.)
    revision = int(arm[1:])
    params = rendering(revision, balance, timing=0. if one_light else .4)
    return projection(revision).render(raw[None, ...], cfg, **params)[0]


def spatial(frame, name, half, arm, one_light=False):
    if arm == "v5":
        from filmcomputer.darkroom import Darkroom, Settings, Finish
        options = Settings(negative_stock="cinestill800t", assist=False, one_light=one_light, finish=Finish(grain=0.))
        image = Darkroom(frame).resolve(options).render(frame, accelerated=True)
    else:
        cfg = negative.Settings(grain=0.)
        revision = int(arm[1:])
        params = rendering(revision, frame.info.get("scene_wb"), timing=0. if one_light else .4)
        image = projection(revision).render(frame.rgb, cfg, **params)
    return crops(image, name, half)


def compare(root, *, released=False, optics=False, half=6, one_light=False):
    results = {}
    arms = ("r2", "r3", "r6") + (("r7", "r8") if optics else ()) + (("v5",) if released else ())
    all_cases = {}
    if not 2 <= half <= 10:
        raise ValueError("Chart sampling half-width must be 2–10")
    for name in CHARTS:
        scan, frame = chart_pair(root, name)
        target = photo.decode_srgb(medians(scan, name, False, half) / 255.)
        raw = crops(frame.rgb, name, half)
        wb = frame.info.get("scene_wb")
        scores = {}
        all_cases[name] = {}
        white = name != "TE226" and not optics and not one_light
        if white:
            scan_white = photo.decode_srgb(margin_white(scan, name, False) / 255.)
            raw_white = margin_white(np.rot90(frame.rgb), name, True)
            luminance = np.median(raw_white @ photo.REC2020_Y)
            # Same exposure for all arms, independent of all scan pixels.
            # White card reflectance is unknown. Report a sensitivity sweep.
            card_wb = np.median(raw_white / (raw_white @ photo.REC2020_Y)[:, None], axis=0)
        for arm in arms:
            estimate = (spatial(frame, name, half, arm, one_light) if optics else
                        pointwise(raw, wb, arm, one_light))
            diff = delta(estimate, target)
            all_cases[name][arm] = diff
            scores[arm] = summary(diff)
            scores[arm]["bias_lab"] = np.median(lab(estimate) - lab(target), 0).tolist()
            if white:
                proof_white = pointwise(raw_white, wb, arm)
                offset = np.median(lab(scan_white) - lab(proof_white), 0)
                adjusted = colour.delta_E(lab(estimate) + offset, lab(target))
                results_card = {}
                for value in (.7, .8, .9):
                    metered = pointwise(raw * (value/luminance), wb, arm)
                    results_card[str(value)] = summary(delta(metered, target))
                metered = pointwise(raw * (.8/luminance), card_wb.clip(.05, 10.), arm)
                scores[arm].update(margin_offset=offset.tolist(), margin_diagnostic=summary(adjusted),
                                   card_ev=float(np.log2(.8/luminance)), card_meter=results_card,
                                   card_and_balance=summary(delta(metered, target)))
            if name == "TE226":
                # One constant Lab offset from nine neutral patches. No hue
                # coefficients or tuning on the remaining 36 colored patches.
                offset = np.median(lab(target[-9:]) - lab(estimate[-9:]), 0)
                adjusted = colour.delta_E(lab(estimate[:-9]) + offset, lab(target[:-9]))
                scores[arm].update(neutral_on_9=offset.tolist(), colors=summary(diff[:-9]),
                                   neutral_adjusted_colors=summary(adjusted))
        results[name] = scores
    for group, names in (("original", [n for n in CHARTS if not n.startswith("lamp_")]),
                         ("reserved", [n for n in CHARTS if n.startswith("lamp_")]),
                         ("pooled", list(CHARTS))):
        data = {key: np.concatenate([all_cases[n][key] for n in names]) for key in arms}
        combined = {k: summary(v) for k, v in data.items()}
        for test in (("r3", "r6", "r7", "r8") if optics else ("r3", "r6")):
            for key in arms:
                if key != test:
                    combined[test]["closer_than_" + key] = int(np.sum(data[test] < data[key]))
                    combined[test]["charts_closer_than_" + key] = sum(
                        results[n][test]["median"] < results[n][key]["median"] for n in names)
        results[group] = combined
    return results


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("folder", type=Path)
    p.add_argument("--released", action="store_true", help="Requires the full released environment")
    p.add_argument("--optics", action="store_true", help="Retain off-chart lights and backing spread")
    p.add_argument("--one-light", action="store_true", help="Fixed 3200 K printer for every arm")
    p.add_argument("--half", type=int, default=6)
    opts = p.parse_args()
    result = compare(opts.folder, released=opts.released, optics=opts.optics, half=opts.half,
                     one_light=opts.one_light)
    print(json.dumps(result, indent=2, allow_nan=False))
