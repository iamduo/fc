"""Build an offline, three-revision E100 comparison from private proofs."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
import tifffile

from filmcomputer import photo
from research import e100_compare as desk
from research.e100 import film, gallery, r5, r5_gallery, r6, r7, r7_gallery, r8, render, reversal

CAMERAS = r5_gallery.CAMERAS
PRIMARY = ("r5", "r7", "r8")
LABELS = {key: f"Independent {key.upper()}" for key in PRIMARY}
STEMS = {key: f"controls/{{cam}}-{key}" for key in ("r5", "r5off", "r7", "r7off")}
STEMS.update(r8="{cam}-camera", r8off="smooth/{cam}-project")


def prepare(folder, earlier, camera, models):
    """Require the same input, exposure and viewing conditions in all six views."""
    stems = {k: folder / v.format(cam=camera) for k, v in STEMS.items()}
    for key in ("r5", "r5off", "r7", "r7off"):
        source = earlier / r7_gallery.STEMS[key].format(cam=camera)
        gallery.copy_proof(source, stems[key])

    reference = r5_gallery.metadata(stems["r8"])
    if (reference["camera"] != camera or reference["view"] != "lightbox"
            or reference["scene_light"]["source"] != "daylight_estimate"
            or reference["ev"] != 0 or reference["grain"] != 1
            or reference.get("chemistry") != r8.chemistry()
            or reference.get("grain_revision") != r5.REVISION or reference["seed"] != 137
            or reference["gate_mm"] != 36 or reference["diffusion"] != 1):
        raise ValueError("Expected the original full-grain R8 daylight slide at 0 EV")
    for key in PRIMARY:
        parent = reference if key == "r8" else r5_gallery.metadata(stems[key])
        gallery.check("camera", parent, reference, models[key])
        for field in ("latent_sha256", "scene_light"):
            if parent[field] != reference[field]:
                raise ValueError(f"Different {field} for {key}")
        smooth = r5_gallery.metadata(stems[key+"off"])
        expected = dict(parent, method="project", grain=0.,
                        original_sha256=photo.sha256(stems[key].with_suffix(".json")))
        for field in (*desk.MATCH, "method", "original_sha256", "source_sha256", "input_version",
                      "gray_h", "scene_light", "halation", "master_sha256", "latent_sha256", *models[key]):
            if smooth.get(field) != expected[field]:
                raise ValueError(f"Different {field} for grain-free {key}")
        if key == "r8" and smooth.get("chemistry") != parent["chemistry"]:
            raise ValueError("Different R8 chemistry in grain-free projection")
        if smooth["backlight"]["source"] != "D50":
            raise ValueError(f"Different lightbox for grain-free {key}")
    return stems, reference


def sheet(folder, camera, stems, *, smooth):
    """Present the unmodified, tagged proof overviews at their original dimensions."""
    filename = camera + ("-color" if smooth else "")
    caption = CAMERAS[camera] + ("   /   Grain off" if smooth else "   /   0 EV")
    photos = []
    for key in PRIMARY:
        path = stems[key+"off" if smooth else key]
        with Image.open(path.with_suffix(".jpg")) as image:
            if photos and image.size != photos[0].size:
                raise ValueError("Different proof dimensions")
            photos.append(image.copy())
    w, h = photos[0].size
    pad, gap, top = 42, 20, 188
    board = Image.new("RGB", (3*w+2*(pad+gap), h+top+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for i, (key, image) in enumerate(zip(PRIMARY, photos, strict=True)):
        x = pad+i*(w+gap)
        draw.text((x, top//2), LABELS[key], "#f5f4ee", font=desk.lettering(103, 2), anchor="lm")
        board.paste(image, (x, top))
    draw.text((board.width-pad, top//2), caption, "#bbbcbf",
              font=desk.lettering(67, 5), anchor="rm")
    icc = photos[0].info.get("icc_profile")
    board.save(folder/f"{filename}-side-by-side.jpg", quality=97, subsampling=0, icc_profile=icc)
    board.thumbnail((2040, 1100), Image.Resampling.LANCZOS)
    board.save(folder/f"{filename}-preview.jpg", quality=95, subsampling=0, icc_profile=icc)


def crops(folder, points, *, name, label):
    """Unscaled 1:1 TIFF samples, rounded like the full-size tile viewer."""
    w, h = 452, 292
    pad, gap, header, caption = 18, 10, 46, 42
    board = Image.new("RGB", (3*w+2*(pad+gap), header+2*(caption+h)+pad), "#151618")
    draw = ImageDraw.Draw(board)
    for col, key in enumerate(PRIMARY):
        draw.text((pad+col*(w+gap), 29), LABELS[key], "#f8f6ef", font=desk.lettering(24, 2), anchor="lm")
    for row, (cam, title) in enumerate(CAMERAS.items()):
        top = header + row*(caption+h)
        draw.text((pad, top+caption//2), f"{title}    /    {label} at native resolution",
                  "#bbbcbf", font=desk.lettering(19, 5), anchor="lm")
        for col, key in enumerate(PRIMARY):
            path = folder/STEMS[key].format(cam=cam)
            data = tifffile.memmap(path.with_suffix(".tif"), mode="r")
            sample = data[r5_gallery.rect((data.shape[1], data.shape[0]), points[cam], w, h)].astype(np.uint32)
            tile = Image.fromarray(((sample+128)//257).astype(np.uint8))
            board.paste(tile, (pad+col*(w+gap), top+caption))
    with Image.open(path.with_suffix(".jpg")) as proof_image:
        board.save(folder/f"{name}.png", icc_profile=proof_image.info.get("icc_profile"))


def instrument():
    """Sweep a single effective record while holding the others at middle gray.

    Solve the six development balances directly for both the dye graph and
    the cross section. The photo renderer interpolates precomputed solutions.
    """
    ev = np.arange(-60, 61) / 20.
    middle = int(np.searchsorted(ev, 0.))
    slide = r6.slide()

    def colors(amounts):
        light = slide.transmittance(amounts) @ slide.observer("lightbox")
        rgb = np.rint(255 * photo.encode_srgb(render.screen(light))).astype(np.uint8)
        return ["#" + bytes(row).hex() for row in rgb]

    exposure = film.GRAY_H * np.exp2(ev)
    # Each column gives one record's drive when all three see the same H.
    drives = reversal.neutral_rates(exposure)
    peak = 0.
    sweeps = []
    for channel in range(3):
        h = np.full((len(ev), 3), film.GRAY_H)
        h[:, channel] = exposure
        free = r8.develop(h, coupled=False)
        rates = np.broadcast_to(drives[middle], drives.shape).copy()
        rates[:, channel] = drives[:, channel]
        state = reversal.process(rates, reversal.inhibition())
        linked = state.amounts
        remaining = state.remaining
        if (remaining.shape != (len(ev), 6) or not np.isfinite(remaining).all()
                or remaining.min() < 0. or remaining.max() > 1.):
            raise ValueError("Expected six bounded remaining halide fractions")
        for values in (free, linked):
            if values.shape != h.shape or not np.isfinite(values).all() or np.any(values < 0.):
                raise ValueError("Expected valid relative amounts of the three Kodak dyes")
        if (not np.allclose(free, r7.develop(h), rtol=0., atol=1.e-10)
                or not np.allclose(free[middle], linked[middle], rtol=0., atol=1.e-10)):
            raise ValueError("Expected the independent R7 control and identical neutral response")
        peak = max(peak, float(abs(linked-free).max()))
        sweeps.append([[a.tolist(), b.tolist(), c, d, s.tolist()] for a, b, c, d, s
                       in zip(free, linked, colors(free), colors(linked), remaining, strict=True)])
    # The same vertical scale applies to all three sweeps.
    return dict(mid=middle, stops=ev.tolist(), limit=max(1, int(np.ceil(peak*1000)))/1000, sweeps=sweeps)


def audit_table(report):
    """Publish only aggregate measurements, keeping the full audit local."""
    if report is None:
        return ""
    rows = []

    def add(label, values, places):
        cells = []
        for scalar in values:
            value = float(scalar)
            if not np.isfinite(value) or value < 0:
                raise ValueError("Expected finite nonnegative audit errors")
            cells.append(f"<td>{value:.{places}f}</td>")
        rows.append(f'<tr><th scope="row">{label}</th>{"".join(cells)}</tr>')

    for i, color in enumerate(("Red", "Green", "Blue")):
        add(f"{color} RMS · D", (report["kodak"][key]["knot_rms"][i] for key in PRIMARY), 4)
    for group, label in (("k3", "Newer"), ("history", "Older")):
        gray = report[group]["gray"]
        count = int(gray["in_range"])
        if count <= 0:
            raise ValueError("Expected measured grays in the common lightness range")
        add(f"{label} · {count} grays", (gray[key]["d50"]["median"] for key in PRIMARY), 2)
    response = report["flash"]["film201"]
    measured, predicted = response["2"]["observed"], response["2"]["predicted"]
    if not np.isfinite([measured, predicted]).all() or response["2"]["fit"]:
        raise ValueError("Expected a separate test at density two")
    return ('<table aria-label="Gray ramp and target checks">'
            '<thead><tr><th>Test</th><th>R5</th><th>R7</th><th>R8</th></tr></thead>'
            '<tbody>' + "".join(rows) + '</tbody></table>'
            '<p>The first three rows show typical errors in optical density for Kodak’s exposure steps. '
            'The last two show median color error (ΔE00) on ColorReference grays at matched brightness. '
            'Smaller values mean a closer match.</p>'
            '<h3>What happened when Kodak varied red alone?</h3>'
            '<p>We used one measurement from an experimental reversal film to set the interaction strength. '
            f'At a second green density, Kodak reported a change of {measured:.2f} D in the magenta record. '
            f'R8 predicted {predicted:.3f} D. This test film is a historical example. '
            'The strength for current E100 remains unknown.</p>')


def build(folder, earlier, points, audit=None):
    if audit is not None and audit["renderer"] != r8.identity()["renderer_sha256"]:
        raise ValueError("Audit belongs to a different renderer")
    table = audit_table(audit)
    chart = json.dumps(instrument(), allow_nan=False, separators=(",", ":"))
    models = {"r5": r5.identity(), "r7": r7.identity(), "r8": r8.identity()}
    records = {}
    for cam, title in CAMERAS.items():
        stems, original = prepare(folder, earlier, cam, models)
        size = original["width"], original["height"]
        marks = {}
        for name in ("sky", "detail", "shadow"):
            x, y = points[name][cam]
            marks[name] = [float(x), float(y)]
            r5_gallery.rect(size, marks[name], 452, 292)
        for key, path in stems.items():
            print(cam, key, flush=True)
            gallery.native_tiles(path, folder/"tiles"/cam/key, size)
        for smooth in (False, True):
            sheet(folder, cam, stems, smooth=smooth)
        records[cam] = dict(name=title, width=size[0], height=size[1], points=marks,
                            kelvin=original["scene_light"]["kelvin"],
                            stems={k: v.relative_to(folder).as_posix() for k, v in stems.items()})
    for name, filename, label in (("sky", "grain", "Sky"), ("detail", "detail", "Detail"),
                                  ("shadow", "shadow", "Shadows")):
        crops(folder, points[name], name=filename+"-inspection", label=label)
    source = Path(__file__).with_suffix(".html").read_text()
    data = json.dumps(records, allow_nan=False, ensure_ascii=True, separators=(",", ":"))
    page = source.replace("/*CAMERAS*/{}", data).replace("/*TILE*/768", str(gallery.TILE))
    ambiguity = ""
    if audit is not None:
        sets = [audit[key]["inverse"] for key in ("k3", "history")]
        total = sum(int(group["plausible"]) for group in sets)
        gap = sum(int(group["over_tenth"]) for group in sets)
        ambiguity = ("<h3>Can two models explain the same slide?</h3>"
                     f"<p>We found possible exposures for {total:,} patches where both models reproduced "
                     f"the same three density readings. For {gap:,} of these, the estimated exposures "
                     "differ by more than a tenth of a stop in at least one layer. The original exposure "
                     "would help us distinguish the two models.</p>")
    page = page.replace("<!--AUDIT-->", table).replace("<!--AMBIGUITY-->", ambiguity)
    (folder/"index.html").write_text(page.replace("/*CHART*/{}", chart))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=r8.FOLDER)
    parser.add_argument("--earlier", type=Path, default=r7.FOLDER)
    parser.add_argument("--points", type=Path, required=True, help="Private normalized inspection coordinates")
    parser.add_argument("--audit", type=Path, help="Optional R8 Kodak and ColorReference report")
    args = parser.parse_args()
    build(args.folder, args.earlier, json.loads(args.points.read_text()),
          json.loads(args.audit.read_text()) if args.audit else None)
