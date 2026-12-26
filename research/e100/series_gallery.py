"""Assemble a private offline E100 comparison. No installed stock pack required.

The historical controls come from the R10 study. Camera exposure is checked
against a separate run of the released app's engine on the identical input.
Only the explicitly named supplementary set may contain different photographs.
"""
import argparse
import hashlib
import json
import os
import re
from pathlib import Path
import shutil

import numpy as np
from PIL import Image
import tifffile

from filmcomputer import photo
from research.e100 import gallery, r5, r10_gallery, series

CAMERAS = ("x2d", "q1")
MODES = ("assets", "plain", "camera", "extra")
RELEASE = dict(material="reversal", slide_stock="ektachrome100", assist=False, slide_view="lightbox")


def read(path):
    return json.loads(path.read_text())


def copy(source, destination):
    destination.parent.mkdir(exist_ok=True, parents=True, mode=0o700)
    if not destination.exists():
        shutil.copyfile(source, destination)
    if photo.sha256(source) != photo.sha256(destination):
        raise ValueError(f"Different existing proof at {destination.name}")


def locate(folder, previous, mode, camera, revision):
    name = f"{camera}-{revision}" + ("off" if mode == "plain" else "")
    if revision in r10_gallery.COLUMNS and mode != "camera":
        return previous / ("extra" if mode == "extra" else "assets") / name
    stem = folder / mode / name
    if revision == "r5" and mode in ("assets", "plain") and not stem.with_suffix(".json").exists():
        old = previous.parent / "E100-R5"
        return old / f"{camera}-camera" if mode == "assets" else old / "smooth" / f"{camera}-project"
    if mode == "assets" and not stem.with_suffix(".tif").is_file():
        # A compact trial can be replayed. Require exactly the same native codes.
        trial = read(stem.with_suffix(".json"))
        stem = folder / "replica" / name
        replay = read(stem.with_suffix(".json"))
        for key in ("native_srgb16le", "renderer_sha256", "source_sha256", "anchor_ev", "grain"):
            if trial[key] != replay[key]:
                raise ValueError("The replay differs from the original trial")
    return stem


def verify(stem, camera, mode, revision, model):
    data = read(stem.with_suffix(".json"))
    if mode == "extra" and (revision in r10_gallery.COLUMNS or revision == "r5"):
        h, w, c = data["dimensions"]
        if (data["key"] != revision or c != 3 or data["renderer"] != model["renderer_sha256"]
                or photo.sha256(stem.with_suffix(".jpg")) != data["preview_sha256"]):
            raise ValueError("Different supplementary control")
        return data["sha256"], data["anchor"], w, h
    if data["camera"] != camera or data["renderer_sha256"] != model["renderer_sha256"]:
        raise ValueError("Camera or renderer mismatch")
    if revision == "fc" and mode == "camera":
        if data["controls"] != RELEASE or data["metered"]:
            raise ValueError("Expected the released camera exposure control")
    else:
        if (data["revision"] != model["revision"] or data["grain"] != float(mode != "plain")
                or data["ev"] != (2 if mode == "bracket" else 0) or data["view"] != "lightbox" or data["gate_mm"] != 36
                or data["input_version"] != photo.INPUT_VERSION):
            raise ValueError("Mismatched stock, input, exposure or finish")
        if revision != "fc" and data["profiles"] != model["profiles"]:
            raise ValueError("Different independent input tables")
        if revision == "r5":
            if (data["seed"] != 137 or data["diffusion"] != 1 or data["halation"] != 0
                    or data["backlight"]["source"] != "D50"):
                raise ValueError("Mismatched R5 finish")
        if mode == "camera" and data.get("metered") is not False:
            raise ValueError("Unexpected metering on camera comparison")
        if revision in series.MODELS or revision == "r17-rgb":
            if data.get("method") != ("rgb" if revision == "r17-rgb" else "camera"):
                raise ValueError("Conflicting RAW reconstruction")
            if (data["metered"] != (mode != "camera") or data["backlight"]["source"] != "D50"
                    or data["diffusion"] != 1 or data["seed"] != 137 or data["halation"] != 0):
                raise ValueError("Wrong viewing condition or finish")
    for extension in ((".jpg",) if mode == "extra" else (".jpg", ".tif")):
        if photo.sha256(stem.with_suffix(extension)) != data["files"][extension]:
            raise ValueError(f"Invalid {stem.name}{extension}")
    if "native_srgb16le" in data and mode != "extra":
        pixels = tifffile.memmap(stem.with_suffix(".tif"), mode="r")
        if pixels.dtype != np.dtype("<u2") or hashlib.sha256(pixels).hexdigest() != data["native_srgb16le"]:
            raise ValueError("Different native samples")
    return data["source_sha256"], data["anchor_ev"], data["width"], data["height"]


def inspect(folder, previous, camera, models):
    groups = {}
    original = None
    commit = None
    for mode in MODES:
        sources = set()
        masters = {}
        for name, model in models.items():
            stem = locate(folder, previous, mode, camera, name)
            digest, anchor, width, height = verify(stem, camera, mode, name, model)
            sources.add((digest, anchor, width, height))
            with Image.open(stem.with_suffix(".jpg")) as image:
                if abs(image.width/width-image.height/height) > 1/min(width, height):
                    raise ValueError("Different proof aspect ratio")
            code = f"{camera}-{name}"
            copy(stem.with_suffix(".jpg"), folder / "proofs" / mode / (code+".jpg"))
            if mode != "extra":
                gallery.native_tiles(stem, folder / "tiles" / mode / code, (width, height))
                masters[name] = os.path.relpath(stem.with_suffix(".tif"), folder)
        if len(sources) != 1:
            raise ValueError("Different inputs or anchors within a group")
        row, = sources
        digest, anchor, width, height = row
        if mode == "assets":
            original = row
        elif mode == "plain" and row != original:
            raise ValueError("A grain-free comparison changed the input")
        elif mode == "camera":
            live = read((folder/"main-check"/f"{camera}-fc.json"))
            control = read((folder/"camera"/f"{camera}-fc.json"))
            commit = control["commit"]
            if (digest != original[0] or row[2:] != original[2:] or live["commit"] != commit
                    or live["source_sha256"] != digest or live["anchor_ev"] != original[1]
                    or live["renderer_sha256"] != models["fc"]["renderer_sha256"]
                    or live["controls"] != RELEASE or not live["metered"] or not live["metermatch_tiff_pixels"]):
                raise ValueError("Release check differs from the historical control")
            old = tifffile.memmap(previous/"assets"/f"{camera}-fc.tif", mode="r")
            new = tifffile.memmap(folder/"main-check"/f"{camera}-fc.tif", mode="r")
            if old.shape != new.shape or not all(np.array_equal(old[i:i+128], new[i:i+128])
                                                for i in range(0, height, 128)):
                raise ValueError("The released metered output changed")
        elif mode == "extra" and digest == original[0]:
            raise ValueError("Duplicate supplementary photograph")
        groups[mode] = dict(anchor=anchor, width=width, height=height, masters=masters)
    return dict(groups=groups, commit=commit)


def report_table(folder, names):
    """Read measured values directly, keeping incompatible instruments separate."""
    rows = []
    changes = []
    if {"response", "check", "control"} <= set(names):
        def audit(name):
            return read(folder / "measurements" / (name+".json"))

        chart = audit("response")["chart"]
        kodak = audit("check")["kodak"]["curves"]
        control = audit("control")
        if control["renderer"] != r10_gallery.models()["fc"]["renderer_sha256"]:
            raise ValueError("Release mismatch in control report")

        highlights = audit("highlight") if "highlight" in names else None
        if highlights and (highlights["identity"] != series.MODELS["r17"].identity()
                           or highlights["checks"]["neutral_maximum"] > 1.e-10):
            raise ValueError("Unexpected highlight revision or gray ladder")
        gamut = audit("gamut") if "gamut" in names else {}

        def row(name, digits, release, prior, a, b=None, *, r5_value=None, extended=None):
            values = [release, r5_value, prior, a, a if b is None else b, extended]
            rows.append([name, *["—" if v is None else f"{v:.{digits}f}" for v in values]])

        def gray(title, item, band=None):
            def value(k):
                c = item[k]
                return (c["by_lightness"][band] if band else c["delta_e00"])["median"]
            # R17 has the same response everywhere on this restricted interval.
            current = value("r11_r16")
            row(title, 2, value("fc"), value("r8_r10a"), current, r5_value=value("r5"),
                extended=current if highlights else None)

        row("Kodak · 77 sensitivity points, stops RMS", 3, None,
            *[chart[k]["rms_ev"] for k in ("r8", "r14", "r16")],
            extended=highlights["checks"]["weights"]["rms_ev"] if highlights else None)
        row("Kodak · 72 physical exposures, density RMS", 4, None,
            kodak["r8_r10a"]["pooled"], kodak["r11_r16"]["pooled"], r5_value=kodak["r5"]["pooled"],
            extended=kodak["r11_r16"]["pooled"] if highlights else None)
        row("Kodak · assumed meter placement, density RMS", 4,
            *[control["registered_meter"][k]["rms_d"] for k in ("fc", "r10a", "r11_r16")],
            extended=control["registered_meter"]["r11_r16"]["rms_d"] if highlights else None)
        row("Kodak · combined dye at equal brightness, ΔE00", 3, None,
            kodak["r8_r10a"]["combined_delta_e00"], kodak["r11_r16"]["combined_delta_e00"],
            r5_value=kodak["r5"]["combined_delta_e00"],
            extended=kodak["r11_r16"]["combined_delta_e00"] if highlights else None)
        gray("Newer K3 · 138 grays", control["recent"])
        gray("Newer K3 · 18 bright grays", control["recent"], "70_and_above")
        gray("Newer K3 · 59 dark grays", control["recent"], "below_30")
        for date, stats in sorted(control["production"].items()):
            gray(f"K3 · production {date} · {stats['measured']} grays", stats)
        gray("Older K3 · 230 grays", control["historic"])
        if "e3" in control:
            gray("Earlier Kodak E3 · 345 grays", control["e3"])
            gray("Earlier Kodak E3 · dark grays", control["e3"], "below_30")
            gray("Earlier Kodak E1 · 1,450 grays", control["e1"])
        if highlights and "grays" in highlights:
            for group, label in (("recent", "Newer K3"), ("historic", "Older K3")):
                white = highlights["grays"][group]["labeled"]
                for metric, title in (("all", "all grays"), ("dmin", "clearest step only")):
                    row(f"{label} · {title} · endpoints included", 2, None, None,
                        white["r16"][metric]["median"], extended=white["r17"][metric]["median"])
        if "optics" in names:
            comparison = audit("optics")
            if comparison["renderer"] != control["renderer"]:
                raise ValueError("Color and neutral checks used different releases")
            for group, label in (("recent", "Newer K3"), ("historic", "Older K3")):
                values = comparison[group]["colors"]
                for quantile in ("median", "p95"):
                    def optical(method):
                        return values["scores"][method]["delta_e00"][quantile]
                    extra = gamut[group]["r17_box"]["colors"]["delta_e00"][quantile] if gamut else None
                    row(f"{label} · {values['count']:,} colors · within neutral limits · {quantile}",
                        2, optical("fc"), optical("kodak_1nm"), optical("kodak_1nm"),
                        r5_value=optical("r5"), extended=extra)
                if gamut:
                    a, b = [gamut[group][k]["colors"] for k in ("r16", "r17")]
                    row(f"{label} · fit layer exposures · misses over 0.005 D", 0, None, None, None,
                        a["misses"], extended=b["misses"])
                    row(f"{label} · fit layer exposures · p95", 2, None, None, None,
                        a["delta_e00"]["p95"], extended=b["delta_e00"]["p95"])
        if "arcgray" in names:
            arc = audit("arcgray")
            gray("Early K3 · 483 grays with density data", arc["primary"]["matched"])
            gray("Early K3 · 253 grays without densities", arc["without_density"]["matched"])
        if "archive" in names:
            primary = audit("archive")["conditional"]
            a, b = [primary[k]["colors"] for k in ("r16", "r17")]
            row("Early K3 · fit layer exposures · misses over 0.005 D", 0, None, None, None,
                a["misses"], extended=b["misses"])
            row("Early K3 · fit layer exposures · p95", 2, None, None, None,
                a["delta_e00"]["p95"], extended=b["delta_e00"]["p95"])
        if "changes" in names:
            for camera, rec in audit("changes")["cameras"].items():
                values = [rec["assets"][k+"_to_r17"]["frame"]["median"] for k in ("fc", "r10a", "r16")]
                values.append(rec["metered_to_camera"]["r17"]["frame"]["median"])
                changes.append([camera.upper(), *[f"{x:.3f}" for x in values]])
    return dict(rows=rows, changes=changes)


def build(folder, previous, points, audits=None, *, include_r5=False, shared=False):
    models = {**r10_gallery.models(), **{k: m.identity() for k, m in series.MODELS.items()}}
    if include_r5:
        models["r5"] = r5.identity()
    if shared:
        models["r17-rgb"] = models["r17"]
    if set(points) != {"sky", "detail", "shadow"}:
        raise ValueError("Missing inspection points")
    for camera in CAMERAS:
        series.crops(points, camera, 1024, 1024)
    info = {k: inspect(folder, previous, k, models) for k in CAMERAS}
    if info["x2d"]["commit"] != info["q1"]["commit"]:
        raise ValueError("Inconsistent Film Computer comparison")
    reference = previous/"blind"/"01"/"R.jpg"
    if reference.exists() and (previous/"review.html").exists():
        copy(reference, folder/"references.jpg")
        credits = os.path.relpath(previous/"review.html", folder)+"#sources"
    else:
        credits = None
    reports = []
    if audits:
        required = ("check", "response", "light", "camera", "external")
        extras = ("control", "optics", "clear", "process", "motion", "texture", "photos", "white", "maps",
                  "changes", "highlight", "gamut", "headroom", "transfer", "bracket",
                  "archive", "arcgray", "violet", "live", "routes", "agreement", "adapter_x2d", "adapter_q1", "profile")
        for name in required + extras:
            path = audits / f"series_{name}.json"
            if name in extras and not path.is_file():
                continue
            read(path)
            copy(path, folder / "measurements" / (name+".json"))
            reports.append(name)
    data = dict(cameras=info, tile=gallery.TILE, points=points, versions=list(models),
                credits=credits, reports=reports)
    (folder/"study.json").write_text(json.dumps(data, indent=2, allow_nan=False)+"\n")
    publish(folder)


def split_page(folder, name, payload):
    template = Path(__file__).with_name("series_"+name+".html").read_text()
    for ext in ("css", "js"):
        shared = Path(__file__).with_name("series_wipe."+ext).read_text()
        template = template.replace("/*WIPE_"+ext.upper()+"*/", shared)
    encoded = json.dumps(payload, allow_nan=False).replace("<", "\\u003c")
    (folder/(name+".html")).write_text(template.replace("/*DATA*/{}", encoded))


def publish(folder):
    data = read(folder/"study.json")
    data.update(report_table(folder, data["reports"]))
    data["bracket"] = {"bracket", "headroom"} <= set(data["reports"])
    if data["bracket"]:
        payload = {k: read(folder/"measurements"/(k+".json")) for k in ("bracket", "headroom")}
        for camera in CAMERAS:
            source = data["cameras"][camera]["groups"]["assets"]
            if payload["headroom"][camera]["pixels"] != source["height"]*source["width"]:
                raise ValueError("Mismatched exposure report")
            for key in ("r16", "r17"):
                find = folder/"bracket"/f"{camera}-{key}"
                verify(find, camera, "bracket", key, series.MODELS[key].identity())
                a = read(find.with_suffix(".json"))
                b = read(folder/"assets"/f"{camera}-{key}.json")
                if any(a[name] != b[name] for name in ("source_sha256", "anchor_ev", "width", "height")):
                    raise ValueError("Inconsistent bracket controls")
        split_page(folder, "bracket", payload)
    if "profile" in data["reports"]:
        from research.e100 import series_profile
        actual = series_profile.audit(folder/"profile-v2", data["points"])
        if actual != read(folder/"measurements"/"profile.json"):
            raise ValueError("Mismatched camera profiles")
        split_page(folder, "profile", actual)
        data["v2"] = actual["commit"]
    if "live" in data["reports"]:
        check = read(folder/"measurements"/"live.json")
        expected = {}
        for camera in CAMERAS:
            groups = data["cameras"][camera]["groups"]
            for group, mode in (("main-check", "assets"), ("camera", "camera")):
                expected[camera+"-"+group] = 3 * groups[mode]["width"] * groups[mode]["height"]
        if (not re.fullmatch("[0-9a-f]{40}", check["commit"])
                or check["channel_samples"] != expected):
            raise ValueError("Incomplete release recheck")
        data["live"] = check["commit"]
    data["pairs"] = (folder/"pairs"/"index.html").exists()
    data["agreement"] = ("r17-rgb" in data["versions"] and
                         {"routes", "agreement", "adapter_x2d", "adapter_q1", "gamut", "archive"}
                         <= set(data["reports"]))
    if data["agreement"]:
        def measurement(k):
            return read(folder/"measurements"/(k+".json"))

        control = r10_gallery.models()["fc"]["renderer_sha256"]
        report = measurement("agreement")
        if report["renderer"] != control or report["independent"] != series.MODELS["r17"].identity()["renderer_sha256"]:
            raise ValueError("Unexpected model in agreement study")
        for camera in CAMERAS:
            check = measurement("adapter_"+camera)
            sizes = data["cameras"][camera]["groups"]
            counts = {k: 3*sizes[k]["width"]*sizes[k]["height"] for k in ("assets", "plain", "camera")}
            if check["renderer"] != control or check["camera"] != camera or check["channel_samples"] != counts:
                raise ValueError("Incomplete profile replacement control")
        gamut = measurement("gamut")
        sets = [gamut["recent"], gamut["historic"], measurement("archive")["conditional"]]
        counts = {}
        for limit in ("0.001", "0.0025", "0.005", "0.01", "0.02"):
            counts[limit] = [sum(s[k]["colors"]["matched"][limit] for s in sets) for k in ("r16", "r17")]
        payload = dict(report=report, paths=measurement("routes"), counts=counts, pairs=data["pairs"],
                       n=sum(s["r17"]["colors"]["count"] for s in sets))
        template = Path(__file__).with_name("series_agreement.html").read_text()
        encoded = json.dumps(payload, allow_nan=False).replace("<", "\\u003c")
        (folder/"agreement.html").write_text(template.replace("/*DATA*/{}", encoded))
    data["patches"] = (folder/"patches.html").exists()
    data["panel"] = (folder/"panel"/"index.html").exists()
    data["plates"] = [f for f in ("highlights.jpg", "bracket.jpg", "unmetered17.jpg",
                                 "grain.png", "x2d-detail.png", "q1-detail.png",
                                 "x2d-inputs.jpg", "q1-inputs.jpg", "grays.jpg",
                                 "x2d-timeline.jpg", "q1-timeline.jpg") if (folder/f).is_file()]
    template = Path(__file__).with_suffix(".html").read_text()
    for page in ("index", "blind"):
        settings = json.dumps(dict(data, blind=page=="blind"), allow_nan=False).replace("<", "\\u003c")
        (folder/(page+".html")).write_text(template.replace("/*DATA*/{}", settings))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--folder", type=Path, default=series.FOLDER.parent)
    parser.add_argument("--previous", type=Path, default=Path("output/E100-R10"))
    parser.add_argument("--points", type=Path)
    parser.add_argument("--audits", type=Path)
    parser.add_argument("--refresh-page", action="store_true")
    parser.add_argument("--include-r5", action="store_true")
    parser.add_argument("--shared", action="store_true", help="Include equivalent R17 runs on shared RGB")
    args = parser.parse_args()
    if args.refresh_page:
        publish(args.folder)
    elif args.points:
        build(args.folder, args.previous, read(args.points), args.audits, include_r5=args.include_r5, shared=args.shared)
    else:
        parser.error("Provide --points for a new study")
