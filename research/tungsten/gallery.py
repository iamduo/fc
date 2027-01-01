"""Package local, offline study pages. No embedded private identifiers or source pixels."""
import argparse
import json
from pathlib import Path
import re

from filmcomputer import photo

TEMPLATE = Path(__file__).with_name("viewer.html")
MODES = {
    "off": "Return off",
    "on": "Return on",
    "ceiling": "RAW ceiling",
    "stress": "Clipped cores +2 EV",
}


def label(row):
    key = row["id"]
    if not re.fullmatch(r"[A-Za-z0-9_-]+", key):
        raise ValueError("Use a local identifier")
    return key


def package(folder, data):
    payload = json.dumps(data, ensure_ascii=False, allow_nan=False).replace("<", "\\u003c")
    page = TEMPLATE.read_text().replace("/*DATA*/null", payload)
    with (folder / "index.html").open("x") as output:
        output.write(page)


def halos(folder, items, earlier=None):
    samples = []
    modes = dict(MODES)
    revision = None
    if earlier:
        modes["old"] = "R3 broad return"
    for row in items:
        key = label(row)
        root = folder / key
        report = json.loads((root / "study.json").read_text())
        if report["stock"] not in {f"cinestill800t-independent-r{i}" for i in (3, 5, 6)}:
            raise ValueError("Unknown backing study")
        current = report["stock"].rsplit("-", 1)[1].upper()
        if revision and current != revision:
            raise ValueError("Choose one stock for the study")
        revision = current
        modes["on"] = revision + " return"
        if earlier:
            old = json.loads((earlier / key / "study.json").read_text())
            if (old["stock"] != "cinestill800t-independent-r3"
                    or old["source_sha256"] != report["source_sha256"] or earlier.parent != folder.parent):
                raise ValueError("The reference must be the matching adjacent R3 study")
        if not (root / "overview.jpg").is_file():
            raise ValueError("Missing local overview")
        height, width = report["shape"][:2]
        views = []
        if len(report["crops"]) != len(row["views"]):
            raise ValueError("Name each crop")
        for j, crop in enumerate(report["crops"]):
            images = {}
            for mode in MODES:
                name = f"{j}-{mode}.png"
                if photo.sha256(root / name) != report["files"][name]:
                    raise ValueError("The reference window changed")
                images[mode] = f"{key}/{name}"
            if earlier:
                name = f"{j}-on.png"
                if (old["crops"][j]["box"] != crop["box"]
                        or old["files"][f"{j}-off.png"] != report["files"][f"{j}-off.png"]
                        or old["files"][name] != photo.sha256(earlier / key / name)):
                    raise ValueError("The control changed between studies")
                images["old"] = f"../{earlier.name}/{key}/{name}"
            x, y, w, h = crop["box"]
            views.append(dict(name=row["views"][j], images=images,
                              marker=[x/width, y/height, w/width, h/height],
                              rings=crop["rings"], near=crop["near_ceiling"]))
        samples.append(dict(name=row["name"], overview=f"{key}/overview.jpg", views=views,
                            near=report["near_ceiling"], note=row.get("note", ""),
                            pitch=float(report["pitch_um"]), gate=float(report["gate_mm"]),
                            megapixels=round(height*width/1.e6), camera=row.get("camera", "Bayer RAW"),
                            tolerance=sorted({int(v)//8192 for v in report["ceiling"]})))
    package(folder, dict(type="halos", modes=modes, revision=revision,
                         samples=samples, start=["off", "on"]))


FRAME_MODES = {"v5": "Released v5", "r6": "Independent R6", "dry": "R6 · Grain off", "day": "R6 + 85 filter",
               "r5": "R5 · Earlier grain", "r4": "R4 · 8× print", "r3": "R3 · Broad return",
               "r2": "R2 · No inhibition"}

METHOD = [
    "These are simulations from the same digital exposure. The released and independent versions "
    "use the same daylight RAW conversion, 36 mm gate, metering and default finish strengths. "
    "Standard printer timing is 40%. Automatic adjustments are off. The new model has its own dyes and grain, "
    "so the same seed does not put identical grain in both photographs.",
    "For the independent proof we estimate the light that reached each film layer, send some "
    "through the clear film base and back, and develop the three dye records. A virtual enlarger "
    "exposes the color paper through that negative. An sRGB display shows the resulting print.",
    "R2 follows the neutral curves. R3 adds interaction between color layers. R4 reprints exactly "
    "the same negative through an f/8 enlarger at 8×. R5 returns to the ideal print and changes "
    "the way light travels through the base. R6 changes only the grain. The 85 option adds a "
    "daylight conversion filter before exposure and compensates by two thirds of a stop.",
    "Full frames are 2400-pixel JPEG previews. The labeled detail views are PNG windows from the "
    "16-bit sRGB TIFFs with no resizing or sharpening. Use 1:1 on those windows for grain. In "
    "1:1 mode one proof pixel spans one CSS pixel. TIFF A and TIFF B open the complete prints.",
    "On native windows, Grain off re-develops the same archived exposure. The two bars show "
    "how much fine color variation survives in that print and how much changes with grain on. "
    "They measure RMS variation in the two Lab color channels after subtracting a 25 µm Gaussian "
    "average. Fine edges and genuine detail count in the first bar. The two numbers do not add.",
    "The pictures are for visual judgment. We also compare density readings, red fringes and "
    "paired film scans. Different lenses, exposures, chemistry, scanners and lab color decisions "
    "can all change those comparisons."
]


PRINT_MODES = {
    "v5": "Released v5", "r7": "R7 · 8× print", "r8": "R8 · Coupled scattering",
    "local": "R8 · Reflections off",
    "r6": "R6 · Ideal print",
    "fixed": "R6 · One-light", "soft": "R7 · Grain off", "dry": "R6 · Grain off",
    **{k: v for k, v in FRAME_MODES.items() if k not in {"v5", "r6", "dry"}},
}

PRINT_METHOD = [
    "Choose R6 and R7 to see the same developed negative projected two ways. R6 uses an ideal "
    "lens. R7 passes light through an f/8 pupil and models how it spreads in the paper. An 8× "
    "enlargement makes a 36 mm frame about 29 cm wide. This is one plausible set of optics.",
    "Printer balance compares R6 under standard 40% timing and a single fixed 3200 K reference. "
    "The same developed dyes, grain and ideal lens are used. Only the color of the light "
    "through the negative changes. This differs from shooting with the 85 filter.",
    "The grain-off views use the same exposure without the random dye fluctuations. The bars "
    "measure how much fine color variation those fluctuations add to each print. Both use Lab "
    "opponent channels with a 25 µm Gaussian average subtracted. The bars keep comparing R6 "
    "and R7 when you change the menus.",
]

INPUT_MODES = {"r6": "R6 · Untreated", "clean": "R6 · Less noise",
               "dry": "Untreated · No grain", "quiet": "Less noise · No grain", "v5": "Released v5"}

INPUT_METHOD = [
    "Both independent prints use exactly the same R6 negative and paper model. The second input "
    "uses the optional Bayer noise reduction. The two settings share the original exposure, "
    "daylight balance, printer timing and random seed. The original files never change.",
    "Before demosaicing, we estimate noise from differences between neighboring sites of the "
    "same color. At each scale we separate variation common to the four sites in a Bayer block "
    "from variation in their colors. We reduce fluctuations near the estimated noise floor. "
    "The brightest sites above 97% of sensor white keep their original values.",
    "Use the detail windows to compare the two No grain options. Both bars measure fine color "
    "variation in those windows, including real scene detail. The units are RMS in the two Lab "
    "color channels after subtracting a local average at a 25 µm film scale. A lower number can "
    "reflect lost detail as well as less digital noise.",
    "This estimate can mistake a dim object for a sensor artifact, soften colored edges or "
    "affect dark tones. It cannot restore missing highlight values. The main stock comparison "
    "keeps this treatment off."
]


def reduced_source(path, meta):
    from . import sensor
    frame = photo.load(path, edge=0, daylight_gate=True, expected=meta["source_sha256"],
                       bayer_chroma_clean_enabled=False)
    processed, params = sensor.preprocess(frame)
    if (params != meta["preprocessing"] or frame.anchor != meta["anchor_ev"]
            or list(processed.rgb.shape) != meta["shape"]):
        raise ValueError("Different RAW preprocessing")
    return processed


def reduced_window(frame, box, meta):
    from . import identity, negative, transport
    opts = negative.Settings(**{**meta["settings"], "grain": 0.})
    args = identity.rendering(6, meta["scene_wb"], meta["timing"])
    return transport.crop(frame.rgb, box, opts, **args)


def original_source(path, meta):
    """Only reopen the matching native input for a reflection-off comparison."""
    frame = photo.load(path, edge=0, daylight_gate=True, expected=meta["source_sha256"],
                       bayer_chroma_clean_enabled=False)
    if (list(frame.rgb.shape) != meta["shape"] or frame.anchor != meta["anchor_ev"]
            or frame.info.get("scene_wb") != meta["scene_wb"]
            or frame.info["profile"] != meta["input"]["gate"]):
        raise ValueError("The original does not match the R8 exposure")
    return frame


def without_return(frame, box, meta):
    """Keep all settings, including the native grain coordinates and printer light."""
    from . import coupled, identity, negative
    settings = negative.Settings(**{**meta["settings"], "halation": 0.})
    args = identity.rendering(8, meta["scene_wb"], meta["timing"])
    return coupled.crop(frame.rgb, box, settings, **args)


def proof_paths(folder, name):
    if not re.fullmatch(r"[A-Za-z0-9_-]+/[A-Za-z0-9_-]+", name):
        raise ValueError("Expected a proof folder and stem adjacent to the gallery")
    stem = folder.parent / name
    return stem, json.loads(stem.with_suffix(".json").read_text())


def verify_proofs(folder, paths):
    """Require the same original, exposure, geometry and comparison settings."""
    from .identity import registered
    from .proof import signature
    proofs = {k: proof_paths(folder, v) for k, v in paths.items()}
    allowed = ({"v5", "r6", "clean"} if "clean" in proofs else set(PRINT_MODES) - {"dry", "soft", "local"})
    if not {"r6", "v5"}.issubset(proofs) or not set(proofs).issubset(allowed):
        raise ValueError("Choose matching v5 and R6 proofs")
    shared = proofs["r6"][1]
    control = proofs["v5"][1]["recipe"]
    options = control["settings"]
    if (control["stock_revision"] != "cinestill800t-v5" or options["assist"]
            or any(control["resolved"].values()) or not control["evidence"]["input"]["daylight_gate"]):
        raise ValueError("Use the released unassisted daylight control")
    for key, (stem, meta) in proofs.items():
        for item in ("shape", "source_sha256", "anchor_ev", "scene_wb"):
            if meta[item] != shared[item]:
                raise ValueError(f"Different {item} in proof {key}")
        if key == "v5":
            tif = meta["tif_sha256"]
        else:
            version = 6 if key in ("day", "clean", "fixed") else int(key[1:])
            if "metadata_sha256" in meta and signature(meta) != meta["metadata_sha256"]:
                raise ValueError("Altered proof manifest")
            if ("preprocessing" in meta) != (key == "clean"):
                raise ValueError("Unexpected RAW treatment")
            entry = registered(version)
            settings = meta["settings"]
            if (entry["reference_sha256"] != meta["renderer_sha256"]
                    or meta["profiles"] != entry["profiles"] or meta["revision"] != entry["revision"]
                    or meta["version"] != version or meta["input_version"] != control["input_version"]
                    or meta["input"]["kind"] != "shared" or meta["timing"] != (0. if key == "fixed" else .4)
                    or settings["ev"] != 0. or settings["filter_code"] != ("85" if key == "day" else None)
                    or any(settings[k] != v for k, v in options["finish"].items())):
                raise ValueError(f"Different proof conditions for {key}")
            if photo.sha256(stem.with_suffix(".jpg")) != meta["files"][".jpg"]:
                raise ValueError("Changed preview")
            tif = meta["files"][".tif"]
        if photo.sha256(stem.with_suffix(".tif")) != tif:
            raise ValueError("Changed TIFF")
    if "r8" in proofs:
        controls = ("settings", "input", "pitch_um", "print_reference")
        if "r7" not in proofs or any(proofs["r8"][1][k] != proofs["r7"][1][k] for k in controls):
            raise ValueError("Match R7 and R8 exposure, gate, grain and print conditions")
    for a, b in (("r2", "r3"), ("r5", "r6")):
        if (a in proofs and b in proofs
                and proofs[a][1]["files"][".field.npy"] != proofs[b][1]["files"][".field.npy"]):
            raise ValueError("Exposure fields should be identical")
    for lens, ideal in (("r4", "r3"), ("r7", "r6"), ("fixed", "r6")):
        if lens in proofs:
            meta = proofs[lens][1]
            if (ideal not in proofs or meta["action"] != "print"
                    or photo.sha256(proofs[ideal][0].with_suffix(".json")) != meta["original_manifest_sha256"]):
                raise ValueError(f"{lens} should be a reprint of the {ideal} negative")
    return proofs


def frames(folder, items, earlier=None, *, sensor_page=None, film_page=None):
    import numpy as np
    import OpenImageIO as oiio
    import tifffile
    from . import grain_window

    if earlier and (earlier.parent != folder.parent or not (earlier / "index.html").is_file()):
        raise ValueError("Choose a neighboring halation gallery")
    if not items:
        raise ValueError("Provide at least one frame")
    inputs = "clean" in items[0]["proofs"]
    prints = "r7" in items[0]["proofs"]
    coupled = "r8" in items[0]["proofs"]
    if coupled and not prints:
        raise ValueError("R8 comparisons require the R7 optical control")
    for page in (film_page, sensor_page):
        if page and (not prints or page.parent != folder.parent or not (page / "index.html").is_file()):
            raise ValueError("Choose a neighboring study for the print gallery")
    folder.mkdir(mode=0o700, exist_ok=False)
    samples = []
    # Keep the full TIFF code values when making native windows.
    for row in items:
        key = label(row)
        proofs = verify_proofs(folder, row["proofs"])
        if "fixed" in proofs and not prints:
            raise ValueError("Include the R7 proof to use the printer balance comparison")
        if (inputs != ("clean" in proofs) or prints != ("r7" in proofs)
                or coupled != ("r8" in proofs)):
            raise ValueError("Use one kind of study throughout")
        if inputs:
            reduced = reduced_source(row["raw"], proofs["clean"][1])
        original = original_source(row["raw"], proofs["r8"][1]) if coupled and "raw" in row else None
        meta = proofs["r6"][1]
        field = grain_window.latent(proofs["r6"][0], meta)
        height, width, _ = meta["shape"]
        full = {k: f"../{v}.tif" for k, v in row["proofs"].items()}
        previews = {k: f"../{v}.jpg" for k, v in row["proofs"].items()}
        views = [dict(name="Full frame", images=previews, full=full)]
        for index, (name, box) in enumerate(row["views"]):
            x, y, w, h = box
            if min(x, y) < 0 or min(w, h) < 1 or x+w > width or y+h > height:
                raise ValueError("Window exceeds the frame")
            images = {}
            for arm, (stem, _) in proofs.items():
                data = tifffile.memmap(stem.with_suffix(".tif"), mode="r")
                if data.dtype != np.uint16 or data.shape != (height, width, 3):
                    raise ValueError("Expected 16-bit sRGB channels")
                crop = np.ascontiguousarray(data[y:y+h, x:x+w])
                path = folder / f"{key}-{index}-{arm}.png"
                spec = oiio.ImageSpec(w, h, 3, oiio.UINT16)
                spec.attribute("oiio:ColorSpace", "sRGB")
                spec.attribute("png:compressionLevel", 2)
                out = oiio.ImageOutput.create(str(path))
                if path.exists() or not out or not out.open(str(path), spec):
                    raise OSError("Could not create a fresh PNG")
                try:
                    if not out.write_image(crop):
                        raise OSError(out.geterror())
                finally:
                    if not out.close():
                        raise OSError(out.geterror())
                images[arm] = path.name
                if arm == "r6":
                    printed = photo.decode_srgb(crop.astype("f") / 65535.)
                if arm == "r7":
                    optical = photo.decode_srgb(crop.astype("f") / 65535.)
            if original is not None:
                path = folder / f"{key}-{index}-local.png"
                photo.write_image(path, without_return(original, box, proofs["r8"][1]))
                images["local"] = path.name
            dry = grain_window.without_grain(field, meta, box)
            extra = folder / f"{key}-{index}-dry.png"
            photo.write_image(extra, dry)
            images["dry"] = extra.name
            if inputs:
                quiet = reduced_window(reduced, box, meta)
                clean = folder / f"{key}-{index}-quiet.png"
                photo.write_image(clean, quiet)
                images["quiet"] = clean.name
                grain = dict(existing=grain_window.variation(dry, meta["pitch_um"]),
                             added=grain_window.variation(quiet, meta["pitch_um"]))
            elif prints:
                soft = grain_window.without_grain(field, meta, box, optical=True)
                path = folder / f"{key}-{index}-soft.png"
                photo.write_image(path, soft)
                images["soft"] = path.name
                a = grain_window.statistics(dry, printed, meta["pitch_um"])
                b = grain_window.statistics(soft, optical, meta["pitch_um"])
                grain = dict(existing=a["added"], added=b["added"])
            else:
                grain = grain_window.statistics(dry, printed, meta["pitch_um"])
            views.append(dict(name=name, images=images, full=full, grain=grain,
                              marker=[x/width, y/height, w/width, h/height]))
        sample = dict(name=row["name"], overview=previews["r6"], note=row["note"], views=views,
                      meta=f"{row['camera']} · {width:,} × {height:,} · 35 mm · sRGB")
        if "credit" in row:
            if not row["source"].startswith("https://"):
                raise ValueError("Supply the public source for credit")
            sample.update(credit=row["credit"], source=row["source"])
        if earlier and "halo" in row:
            sample["halo"] = f"../{earlier.name}/index.html#{int(row['halo'])}"
        if sensor_page and "sensor" in row:
            sample["sensor"] = f"../{sensor_page.name}/index.html#{int(row['sensor'])}"
        samples.append(sample)
        print("Verified", key, flush=True)
    if inputs:
        study, modes, start, method = "inputs", INPUT_MODES, ["r6", "clean"], INPUT_METHOD + METHOD[3:4]
    elif prints:
        study, modes, start = "prints", PRINT_MODES, ["v5", "r7"]
        method = PRINT_METHOD + METHOD[:4] + METHOD[5:]
        if coupled:
            start = ["r7", "r8"]
            method.insert(0, "R8 links the ray direction to the displacement inside the coating. "
                          "Both prints use the same reflected exposure, grain model and 8× projection. "
                          "The brightness above a clipped sensor reading remains unknown.")
            if any("raw" in row for row in items):
                method.insert(1, "In detail views with the original RAW, Reflections off keeps the light "
                              "at its point of entry. Compare it with R8 to isolate the effect of film "
                              "reflections at the same exposure, grain settings and printer balance.")
    else:
        study, modes, start, method = "frames", FRAME_MODES, ["v5", "r6"], METHOD
    package(folder, dict(type=study, modes=modes, start=start, samples=samples, method=method,
                         film=f"../{film_page.name}/index.html" if film_page else None))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("folder", type=Path)
    parser.add_argument("captions", type=Path, help="Local JSON list of scene labels and crop names")
    parser.add_argument("--frames", action="store_true", help="Compare full TIFFs with native windows")
    parser.add_argument("--earlier", type=Path, help="Adjacent halation study")
    parser.add_argument("--sensor-page", type=Path, help="Adjacent sensor study to link from print proofs")
    parser.add_argument("--film-page", type=Path, help="Adjacent real-film comparison to link from print proofs")
    args = parser.parse_args()
    rows = json.loads(args.captions.read_text())
    if args.frames:
        frames(args.folder, rows, args.earlier, sensor_page=args.sensor_page, film_page=args.film_page)
    elif args.sensor_page or args.film_page:
        parser.error("Linked studies require --frames")
    else:
        halos(args.folder, rows, args.earlier)
