"""Early K3 archives, strictly evaluation-only. Never part of the renderer.

Use --fetch once to pin public files privately, then run offline. Do not
redistribute the archives or measurements. Keep the 11 label-only tests
separate from the data with measured densities. Check for repeats across
all 52 archive names, including the three R5 calibration files.
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
import re
import subprocess
from zipfile import ZipFile

import numpy as np

from research.e100 import (r7_history, series_check, series_external, series_gamut,
                           series_highlight, targets)

ROOT = Path(".work/early-k3")
HASHES = {
    "E020429": "cca461459143af85a783a262a44636dad440c6bc98cfffbf80f8730880900fe9",
    "E040227": "c40f2fab33ba1f258cce4769b11c8edb9e46715e64ea28134a38dbde5cb6f1db",
    "E040407": "df98f033faaaa0990e1d8914aff154a679cfe2e1fac32a997ce63f8512b8eebb",
    "E040527": "3be5f9a9a8a50e67c6e9c5298e8e81bd2424d6757a4f1f1f7660ab22c8717d34",
    "E040528": "20c33e68ce6dd30c5d2d96da4fb4f599f2da71408826faa4f424f9b7b13e68e9",
    "E040629": "63c268ca1e1c86cdcbf2ea4cf17bf5eb02feb42b9a8f2adcaa167feb21c0cb04",
    "E040630": "84114b73f7d9ddb695aa3c00b5e75e13a23004580040f9ed3590741d805ddeed",
    "E040701": "79ff6a5c08a37919002f14e64fd964a180d44ba4ca279e7a8dbeb2ba8e87e186",
    "E041210": "742992bbe7b445b88f71d5d7b86eb765e81da23363295536317176491886a505",
    "E050202": "0fd7388f846cdce8ecfa6e670c3ff6d6d7043a417542701f8b97f8e8df4cf8a5",
    "E050203": "71f0cebb5bc81252fce645628566d05cd84004f2711493ecb37bf585a4403537",
    "E050925": "42092d52f15ca75ac9ca21fa8fa536d149c5ca867c13da5a9937d198e5fe5618",
    "E050926": "d1e3e9b0765a56ff8c563a08f4491003b24e2baf590853d8a5dfabeb8341683b",
    "E051025": "55e41b2c83f0ac011c431246ee167f78de5507e9876ff37ca46798e891bfa693",
    "E051026": "2be28d2ae65dc6b93b35174b6377bb696cf6864d7b5f970dc28040ca98afca1c",
    "E060110": "6e22d9a78e648d52f88078cc59d4f712688ea761c4572cce6ca388aa589d5979",
    "E060111": "7f5950a1cd22e6b4d76380b2a3c8e02df02b0def4437c985af2514b45c2d8c74",
    "E060829": "a99c91ce986042f6a664b776ecb9f82286a61c4612951ea055f67f1e0f8c97ec",
    "E070508": "741baf34042d94910c5da0a865766914eaff7d1b7d9a57b89efd6e79b31b3111",
    "E070509": "aac658329d1dd249e2fd60e9771356cfdf2a076d55d63738c7777b8225c476e0",
    "E080220": "d22dc41a88ea31176e87d5fa7f3515aa5c76ac644dc89db7c66fc7d5d755b486",
    "E080515": "ded5a7aaba5567fc168f1dffde981794fc3e584a601355a61055d011b63b1d19",
    "E090401": "9a05749634514819bbe7884a309e520a4a75e01231150107ba8487160c633a8d",
    "E091111": "6e000dd92bba706292fe307c8a7a56a67751f46ea1e5e38fdcec245ff43bccc0",
    "E100221": "e5fc9fc696536ac1bd74063c1410ae7474f6063b7cf8f04d48da8c47be3c32fa",
    "E100505": "095f294c3bd3a8dabfccc9f3e238d439c65cfbc67dbfc38990e0139800d935b8",
    "E100701": "0ca2d0a5d8edc919467f2ff8619d856e7c2e1cd7c7204910786f44b544974715",
    "E101212": "0c89157925ce92217963f8ef366d06219ac8a0cabf9d507a5f3eaf76a15ea2be",
    "E110220": "a216da804011ae9228a911560384c57e38938461ad0c4fab9a3831a2dd41bc58",
    "E110411": "279fdedd0c4d6bf491263eaf680bf4fb6cc8e9981fb92e64a4c40f95f79c70ff",
    "E120607": "bc590f4bfa8c0b25843c187fd66375ae42606ab8947e81481eb09e1b8fef6a84",
    "E121001": "a4a3293a7b5f4b8f50aae459381400c08dee5422c8f519b575e6ab04e5feb359",
}


def archive(name, folder, fetch=False):
    if name not in HASHES:
        raise ValueError("Unknown K3 reference")
    path = folder/(name+".zip")
    download = fetch and not path.exists()
    if download:
        url = f"https://www.colorreference.de/targets/{name}.zip"
        data = subprocess.check_output(["curl", "-fsSL", "--proto", "=https", "--max-filesize",
                                        "1000000", "--retry", "2", "--max-time", "120", url])
    else:
        data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[name]:
        raise ValueError(f"Unexpected archive for {name}")
    if download:
        folder.mkdir(parents=True, exist_ok=True, mode=0o700)
        with path.open("xb") as stream:
            stream.write(data)
    return ZipFile(io.BytesIO(data))


def labels(z, name):
    path = f"{name}/{name}.txt" if name != "E020429" else f"{name}.txt"
    text = z.read(path).decode("latin1").replace("\r", "")
    if ('MATERIAL "For Kodak Ektachrome Product Family"' not in text
            or "NUMBER_OF_SETS 288" not in text or "light D50, viewing angle 2" not in text
            or ('DIFFUSE_GEOMETRY "opal"' not in text and name != "E020429")):
        raise ValueError(f"Unexpected material or geometry for {name}")
    date, = re.findall(r'\bPROD_DATE\s+"(\d{4}:\d{2})"', text)
    fields = text.split("BEGIN_DATA_FORMAT")[1].split("END_DATA_FORMAT")[0].split()
    rows = np.array(text.split("BEGIN_DATA\n")[1].split("END_DATA")[0].split()).reshape(288, len(fields))
    common = "SAMPLE_ID XYZ_X XYZ_Y XYZ_Z LAB_L LAB_A LAB_B LAB_C LAB_H".split()
    if fields[:9] != common or len(set(rows[:, 0])) != 288:
        raise ValueError(f"Missing patch labels for {name}")
    ids, lab = rows[:, 0], rows[:, 4:7].astype(float)
    if fields[9:] == "STDEV_X STDEV_Y STDEV_Z STDEV_L STDEV_A STDEV_B MEAN_DE STDEV_DE".split():
        return date, ids, lab, None
    if fields[9:] != "D_RED D_GREEN D_BLUE D_VIS STDEV_X STDEV_Y STDEV_Z MEAN_DE STDEV_DE".split():
        raise ValueError(f"Unknown density fields for {name}")
    table = r7_history._table(z, f"{name}/EXTRAS/{name}.cgt",
                              common + ["SPECTRAL_NM", "SPECTRAL_PCT"]*len(targets.WAVE))
    t = table[:, 10::2].astype(float)*.01
    if (not np.array_equal(table[:, 0], ids)
            or not np.all(table[:, 9::2].astype(float) == targets.WAVE)
            or not np.all((t > 0.) & (t <= 1.))):
        raise ValueError(f"Unknown spectral data for {name}")
    batch = targets.Target(name, ids, rows[:, 9:12].astype(float), rows[:, 12].astype(float), lab, t)
    return date, ids, lab, batch


def fingerprint(ids, lab):
    # Require distinct measured color labels, even if spectral rounding differs.
    digest = hashlib.sha256()
    for idx in np.argsort(ids):
        digest.update(ids[idx].encode("ascii")+b"\0")
        digest.update(np.asarray(lab[idx], "<f8").tobytes())
    return digest.hexdigest()


def unique(folder, fetch=False):
    known = [targets.batch(n) for n in targets.HASHES]+list(r7_history.unique_batches())
    seen = {fingerprint(g.ids, g.lab): g.name for g in known}
    if len(seen) != len(known):
        raise ValueError("Duplicate in previously unique cohort")
    duplicates, dates, gray, complete = {}, {}, {}, []
    for n in HASHES:
        with archive(n, folder, fetch) as z:
            date, ids, lab, batch = labels(z, n)
        signature = fingerprint(ids, lab)
        if signature in seen:
            duplicates[n] = seen[signature]
            continue
        dates[n] = date
        seen[signature] = n
        gray[n] = lab[[list(ids).index(f"GS{i}") for i in range(24)]]
        if batch is not None:
            complete.append(batch)
    return duplicates, dates, gray, complete


def audit(folder, fetch=False, *, release=False, colors=True):
    duplicates, dates, gray, complete = unique(folder, fetch)
    keys = {b.name for b in complete}
    _, ramps = series_highlight.grays()
    comparisons = dict(series_check.grays(), r17=ramps["r17"])
    if release:
        from research.e100 import series_control, film
        _, transmit, _ = series_control.release()
        h = film.GRAY_H * np.exp2(np.linspace(-8, 6, 4097))
        comparisons["fc"] = series_check.appearance(transmit(h), "D50")

    def compare(names):
        rows = np.stack([gray[k] for k in names])
        result = series_highlight.strips(rows, ramps)
        result["matched"] = series_check.gray_test(rows.reshape(-1, 3), interval=series_external.INTERVAL,
                                                    curves=comparisons)
        return result

    files = {n: compare([n]) for n in gray}
    result = dict(archives=len(HASHES), duplicates=duplicates, dates=dates, files=files,
                  primary=compare(sorted(keys)), without_density=compare(sorted(set(gray)-keys)))
    if colors:
        if any(len(g.ids) != 288 or np.char.startswith(g.ids, "GS").sum() != 24 for g in complete):
            raise ValueError("Unexpected gray or color count")
        result["conditional"] = series_gamut.cohort(complete, per_strip=True)
    return result


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true")
    parser.add_argument("--folder", type=Path, default=ROOT)
    parser.add_argument("--release", action="store_true", help="Also run the installed v3 gray control")
    parser.add_argument("--grays-only", action="store_true")
    options = parser.parse_args()
    data = audit(options.folder, options.fetch, release=options.release, colors=not options.grays_only)
    print(json.dumps(data, allow_nan=False, indent=2))
