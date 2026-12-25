"""Native, grain-free return-light comparisons for local RAWs. No inferred HDR."""
from __future__ import annotations

import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image
import rawpy
from scipy.ndimage import distance_transform_edt

from filmcomputer import photo, spectra
from . import detail, halation, identity, negative
from .paired import lab, delta

RINGS = (0., 50., 100., 200., 300., 500., 750., 1000., 1500.)


def near_ceiling(path):
    """Conservative 2×2 Bayer test, on visible photosites before LibRaw blending.

    A digital white plateau may be a few codes below the reported maximum.
    Count within 1/8192 of nominal range. A whole saturated block is a
    separate flag. This is a sensitivity test, not a recovery algorithm.
    """
    with rawpy.imread(str(path)) as raw:
        pixels = raw.raw_image_visible
        pattern = raw.raw_pattern
        if pattern is None or pattern.shape != (2, 2) or any(n % 2 for n in pixels.shape):
            raise ValueError("Expected a Bayer RAW with even dimensions")
        ceilings = raw.camera_white_level_per_channel
        if not ceilings or min(ceilings) <= 0:
            ceilings = [raw.white_level] * 4
        count = np.zeros((pixels.shape[0]//2, pixels.shape[1]//2), dtype=np.uint8)
        for y, x in np.ndindex(2, 2):
            c = pattern[y, x]
            limit = int(ceilings[c])
            count += pixels[y::2, x::2] >= limit - limit//8192
        rotate = {0: 0, 3: 2, 5: 1, 6: -1}
        if raw.sizes.flip not in rotate:
            raise ValueError("Unrecognized sensor orientation")
        return np.rot90(count, rotate[raw.sizes.flip]), list(map(int, ceilings))


def summary(count):
    return dict(sites=float(count.mean()/4.), some=float(np.mean(count > 0)),
                all_four=float(np.mean(count == 4)))


def region(count, box):
    x, y, w, h = box
    return count[(np.arange(y, y+h)//2)[:, None], np.arange(x, x+w)//2]


def observations(count, pitch, before, after, stressed, off, on):
    # Distances from the perimeter of any near-ceiling block in the window.
    # Censor all bins that could have a closer, unobserved source outside it.
    h, w = before.shape[:2]
    if not np.any(count):
        return []
    d = distance_transform_edt(count == 0) * pitch
    x = np.minimum(np.arange(1, w+1), np.arange(w, 0, -1))
    y = np.minimum(np.arange(1, h+1), np.arange(h, 0, -1))
    trustworthy = d <= pitch*np.minimum(x, y[:, None])
    shift = lab(after)[..., 1] - lab(before)[..., 1]
    difference = delta(after, before)
    uncertainty = delta(after, stressed)
    red = np.log2(np.maximum(on[..., 0], 1.e-6) / np.maximum(off[..., 0], 1.e-6))
    out = []
    for a, b in zip(RINGS, RINGS[1:]):
        band = (a < d) & (d <= b) & trustworthy
        if np.count_nonzero(band) < 128:
            continue
        out.append(dict(from_um=a, to_um=b, pixels=int(band.sum()),
                        median_a=float(np.median(shift[band])),
                        median_red_EV=float(np.median(red[band])),
                        median_delta_e=float(np.median(difference[band])),
                        p95_delta_e=float(np.percentile(difference[band], 95)),
                        stress_delta_e=float(np.median(uncertainty[band]))))
    return out


def compare(rgb, count, box, wb, gate_mm=36., *, revision=3):
    """Halation 0 and 1, plus a separate hypothetical +2 EV at fully clipped blocks."""
    x, y, width, height = box
    h, w = rgb.shape[:2]
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid test window")
    if (2*count.shape[0], 2*count.shape[1]) != (h, w):
        raise ValueError("Mosaic and developed image are not registered")
    if revision not in (3, 5, 6):
        raise ValueError("Choose R3, R5 or R6 to isolate the backing with identical development")
    expose = identity.capture(revision).expose
    opts = negative.Settings(grain=0., gate_mm=gate_mm)
    edge = max(h, w)
    pitch = gate_mm*1000./edge
    step = halation.grid_step(pitch)
    pad = negative.margin(edge, opts)
    top = max(0, (y-pad)//step*step)
    left = max(0, (x-pad)//step*step)
    guard = detail.support(pitch, opts.diffusion)
    light = rgb[top:y+height+pad, left:x+width+pad]
    h1, w1 = light.shape[:2]
    cut = np.s_[max(0, y-top-guard):y-top+height+guard, max(0, x-left-guard):x-left+width+guard]
    y0, x0 = min(y-top, guard), min(x-left, guard)
    keep = np.s_[y0:y0+height, x0:x0+width]
    reference = identity.rendering(revision, wb)["reference"]

    def output(layers):
        dye = negative.develop(layers, pitch, opts, texture=identity.texture(revision))
        return negative.print_negative(dye[keep], reference)

    off = expose(light[cut], pitch, negative.Settings(grain=0., halation=0., gate_mm=gate_mm))
    on = expose(light, pitch, opts)[cut].copy()
    # Scaling the clipped input changes neither its chromaticity nor its
    # interpolation weights. The film's exposure stage is linear in intensity.
    clipped = region(count, (left, top, w1, h1)) == 4
    additional = expose(light * clipped[..., None], pitch, opts)[cut].copy()
    before, after = output(off), output(on)
    stressed = output(on + 3.*additional)
    mask = region(count, box)
    stats = observations(mask, pitch, before, after, stressed, off[keep], on[keep])
    return before, after, stressed, mask, stats


def write(img, path):
    Image.fromarray(np.rint(photo.encode_srgb(img) * 255.).astype("uint8")).save(path)


def run(raw, folder, boxes, revision=3):
    if not boxes:
        raise ValueError("Choose at least one native crop")
    model = identity.registered(revision)
    source = photo.load(raw, edge=0, daylight_gate=True)
    wb = source.info.get("scene_wb")
    count, ceiling = near_ceiling(raw)
    folder.mkdir(parents=True, mode=0o700, exist_ok=False)
    doc = dict(stock=model["revision"], renderer_sha256=model["reference_sha256"],
               source_sha256=source.digest, anchor_ev=source.anchor, scene_wb=wb, gate_mm=36.,
               pitch_um=36000/max(source.rgb.shape[:2]), shape=list(source.rgb.shape),
               near_ceiling=summary(count), ceiling=ceiling, crops=[])
    overview = photo.resize(source.rgb, 1458) @ spectra.REC_TO_SCREEN
    Image.fromarray(np.rint(255 * photo.encode_srgb(overview)).astype("uint8")).save(
        folder / "overview.jpg", quality=96)
    for index, box in enumerate(boxes):
        a, b, stress, mask, stats = compare(source.rgb, count, box, wb, revision=revision)
        write(a, folder / f"{index}-off.png")
        write(b, folder / f"{index}-on.png")
        write(stress, folder / f"{index}-stress.png")
        overlay = np.rint(photo.encode_srgb(a) * 140.).astype("uint8")
        overlay[mask > 0] = (253, 187, 59)
        overlay[mask == 4] = (255, 68, 94)
        Image.fromarray(overlay).save(folder / f"{index}-ceiling.png")
        doc["crops"].append(dict(box=box, near_ceiling=summary(mask), rings=stats))
        print("Measured window", index+1, flush=True)
    doc["files"] = {p.name: photo.sha256(p) for p in sorted(folder.glob("*.png"))}
    with (folder / "study.json").open("x") as f:
        json.dump(doc, f, allow_nan=False, indent=2)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("raw", type=Path)
    parser.add_argument("folder", type=Path)
    parser.add_argument("--box", nargs=4, action="append", type=int, required=True,
                        metavar=("X", "Y", "WIDTH", "HEIGHT"))
    parser.add_argument("--revision", type=int, choices=(3, 5, 6), default=6)
    args = parser.parse_args()
    run(args.raw, args.folder, args.box, args.revision)
