"""Build an offline, three-revision E100 comparison from private proofs."""
import argparse
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw
import tifffile

from filmcomputer import photo
from research import e100_compare as desk
from research.e100 import gallery, r5, r5_gallery, r8, r8_gallery, r9, step_flash

CAMERAS = r5_gallery.CAMERAS
PRIMARY = ("r5", "r8", "r9")
LABELS = {key: f"Independent {key.upper()}" for key in PRIMARY}
STEMS = {key: f"controls/{{cam}}-{key}" for key in ("r5", "r5off", "r8", "r8off")}
STEMS.update(r9="{cam}-camera", r9off="smooth/{cam}-project")


def prepare(folder, earlier, camera, models):
    """Require the same input, exposure and viewing conditions in all six views."""
    stems = {k: folder / v.format(cam=camera) for k, v in STEMS.items()}
    for key in ("r5", "r5off", "r8", "r8off"):
        source = earlier / r8_gallery.STEMS[key].format(cam=camera)
        gallery.copy_proof(source, stems[key])

    reference = r5_gallery.metadata(stems["r9"])
    if (reference["camera"] != camera or reference["view"] != "lightbox"
            or reference["scene_light"]["source"] != "daylight_estimate"
            or reference["ev"] != 0 or reference["grain"] != 1
            or reference.get("grain_revision") != r5.REVISION or reference["seed"] != 137
            or reference["gate_mm"] != 36 or reference["diffusion"] != 1):
        raise ValueError("Expected the original full-grain R9 daylight slide at 0 EV")
    for key in PRIMARY:
        parent = reference if key == "r9" else r5_gallery.metadata(stems[key])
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
        if key in ("r8", "r9"):
            expected_chemistry = (r8 if key == "r8" else r9).chemistry()
            for metadata in (parent, smooth):
                if (metadata.get("chemistry") != expected_chemistry
                        or metadata.get("grain_revision") != r5.REVISION):
                    raise ValueError(f"Different {key} chemistry or grain in comparison")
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


def instrument(report):
    """Validate the four green-on-blue flash readings and publish only aggregates."""
    check = report["gob"]
    starts = list(step_flash.DENSITIES)
    if check["density"] != starts or check["kodak"] != step_flash.OBSERVED[1, 2]:
        raise ValueError("Expected Kodak US6737229B2 example 2, Table 2, control 2-1")
    chart = dict(starts=starts, kodak=check["kodak"])
    values = list(chart["kodak"])

    def readings(samples):
        changes = np.asarray(samples, dtype=float)
        if changes.shape != (4,) or not np.isfinite(changes).all():
            raise ValueError("Expected four finite density changes")
        values.extend(changes)
        return changes.tolist()

    for key in ("r8", "r9"):
        chart[key] = dict(Yellow=readings(check[key]["yellow"]),
                          Blue=readings(check[key]["blue_filter"]))

    apparatus = report["apparatus"]
    lights = {"daylight": "D55 · broad bands",
              "half": "D55 · ½ green exposure",
              "double": "D55 · 2× green exposure",
              "tungsten": "3000 K · broad bands",
              "w58_opaque": "3000 K · Wratten 58 · 0%",
              "w58_ceiling": "3000 K · Wratten 58 · 0.1%",
              "w99_opaque": "3000 K · Wratten 99 · 0%",
              "w99_ceiling": "3000 K · Wratten 99 · 0.1%"}
    chart["lights"] = {}
    for name, label in lights.items():
        if name not in apparatus and name.startswith("w"):
            continue  # Optional Wratten graphs were not available in this run.
        bands = {key: readings(apparatus[name][key]["changes"]["G_to_B"]) for key in ("r8", "r9")}
        if name == "daylight" and any(bands[k] != check[k]["bands"] for k in bands):
            raise ValueError("Mismatched daylight audit")
        chart["lights"][name] = dict(label=label, **bands)
    maximum = max(abs(d) for d in values)
    # One fixed scale across both revisions makes even small shifts comparable.
    chart["limit"] = float(np.ceil(10.*maximum+.1)/10.)
    return chart


def interpretation(chart, report):
    """Use the unchanged isolated-layer test to judge the chemistry."""
    rms = {key: step_flash.rms(np.subtract(chart[key]["Yellow"], chart["kodak"]))
           for key in ("r8", "r9")}
    positive = sum(d > 0. for d in chart["r9"]["Yellow"])
    trials = report["coating"]["fine_grains"]
    base = trials["2-1"]
    changed = trials["2-3"]
    return ('<p><strong>Did R9 get closer?</strong> When we change only the green-sensitive layer, '
            f'R9 predicts more yellow dye at {positive} of 4 starting densities. '
            'Kodak’s control showed no change at the first and a decrease at the next three. '
            f'The root mean square error for this test is {rms["r8"]:.3f} D for R8 '
            f'and {rms["r9"]:.3f} D for R9. Smaller is better.</p>'
            '<p>In a separate test we used the eight imaging coats described for control 2-1. '
            f'At density 1, we predicted {base["predicted"][1]:+.2f} D. '
            f'Kodak measured {base["reported"][1]:+.2f} D. '
            'Adding fine grains to the middle magenta layer shifted Kodak’s reading to '
            f'{changed["reported"][1]:+.2f} D. Our simplified simulation shifted to '
            f'{changed["predicted"][1]:+.2f} D. The structure alone did not explain the result.</p>'
            '<p>Kodak also tested a different coating (Table 3, control 3-1). '
            f'At 2.00 D its reading changed by +{step_flash.ALTERNATE[1, 2][-1]:.2f} D. '
            'We cannot assume which behavior applies to current E100.</p>')


def audit_table(report):
    """Publish only aggregate measurements, keeping the full audit local."""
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
    inverse = [report[key]["inverse"] for key in ("k3", "history")]
    count = sum(int(d["plausible"]) for d in inverse)
    large = sum(int(d["over_tenth"]) for d in inverse)
    return ('<table aria-label="Gray ramp and target checks">'
            '<thead><tr><th>Test</th><th>R5</th><th>R8</th><th>R9</th></tr></thead>'
            '<tbody>' + "".join(rows) + '</tbody></table>'
            '<p>The first three rows show typical errors in optical density for Kodak’s exposure steps. '
            'The last two show median color error (ΔE00) on ColorReference grays at matched brightness. '
            'Smaller values mean a closer match.</p>'
            f'<p>Given unknown starting light, both R8 and R9 could reproduce {count:,} '
            f'patch density triples. For {large:,}, at least one inferred layer exposure differed '
            'by more than a tenth of a stop. This shows why we need measured input light too.</p>'
            '<h3>What happened when Kodak varied red alone?</h3>'
            '<p>We used one measurement from an experimental reversal film to set the interaction strength. '
            f'At a second green density, Kodak reported a change of {measured:.2f} D in the magenta record. '
            f'R8 predicted {float(response["2"]["r8"]):.3f} D and R9 predicted {predicted:.3f} D. This comparison uses Kodak’s experimental film 201, '
            'a different test coating from the green-on-blue experiment above.</p>')


def build(folder, earlier, points, audit):
    if audit["renderer"] != r9.identity()["renderer_sha256"] or audit["chemistry"] != r9.chemistry():
        raise ValueError("Audit belongs to a different renderer")
    table = audit_table(audit)
    readings = instrument(audit)
    chart = json.dumps(readings, allow_nan=False, separators=(",", ":"))
    models = {"r5": r5.identity(), "r8": r8.identity(), "r9": r9.identity()}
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
    options = "".join(f'<option value="{name}">{info["label"]}</option>'
                      for name, info in readings["lights"].items())
    page = page.replace("<!--LIGHTS-->", options)
    page = page.replace("<!--AUDIT-->", table).replace("<!--RESULT-->", interpretation(readings, audit))
    (folder/"index.html").write_text(page.replace("/*CHART*/{}", chart))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=r9.FOLDER)
    parser.add_argument("--earlier", type=Path, default=r8.FOLDER)
    parser.add_argument("--points", type=Path, required=True, help="Private normalized inspection coordinates")
    parser.add_argument("--audit", type=Path, required=True, help="R9 Kodak and ColorReference report")
    args = parser.parse_args()
    build(args.folder, args.earlier, json.loads(args.points.read_text()),
          json.loads(args.audit.read_text()))
