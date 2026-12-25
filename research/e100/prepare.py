"""Prepare local, verified E100 inputs. Offline unless --fetch is requested.

Use a virtual environment with requirements.txt. R2–R4 need seven public
archives. R5 also uses the relative 5294 grain curve. Other audit inputs
never enter a render.
"""
import argparse
import csv
import hashlib
import io
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile

from research import camera_fidelity, e100_chart, e100_density_chart, e100_mtf_chart, e100_status
from research.e100 import charts, natural, optics, r3, r4, spectral as spec, targets

ROOT = camera_fidelity.LOCAL
ICCP = "e9958089605676c27437ea98665490d40f104d5d"
ICCP_SHA = "bb5ec74e1f7793ff9c7c841da16386e6991271803aa1d3ac2199f08843d4b697"
KODAK = "https://www.kodak.com/content/products-brochures/"
JAPAN = "https://zenodo.org/records/5217752/files/"


def sources(audit=False, *, r5=False):
    result = {
        "E4000.pdf": (e100_chart.PDF_SHA256, "https://kodakprofessional.com/sites/default/files/"
                      "wysiwyg/pro/resources/e4000_ektachrome_100.pdf"),
        "iccp.zip": (ICCP_SHA, f"https://codeload.github.com/COLOR-Lab-Eilat/"
                     f"Spectral-sensitivity-estimation/zip/{ICCP}"),
        "westland.xls": (natural.SHA, "https://stephenwestland.co.uk/spectra/spectra.xls"),
        "status-source.txt": ("15b685a1a4b144dea0765148b20cd2160ece92fbdf363b4d206194f374b8c538",
                              "https://raw.githubusercontent.com/JanLohse/spectral_film_lut/"
                              "9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/"
                              "src/spectral_film_lut/core/densiometry.py"),
    }
    for name in (targets.HASHES if audit else optics.CALIBRATION):
        result[name + ".zip"] = (targets.HASHES[name], f"https://www.colorreference.de/targets/{name}.zip")
    if audit:
        from research.e100 import evidence, filters, skin_check

        urls = {
            "japan.csv": JAPAN + "Reflectance_v1-2.csv?download=1",
            "daylights.csv": JAPAN + "Daylight_DifferentLocations_v1-2.csv?download=1",
            "skin.txt": "https://opendata.nist.gov/1832_Data_JResNIST_skinrefl%20v3.txt",
            "plants.csv": "https://ndownloader.figshare.com/files/51761975",
            "animals.csv": "https://ndownloader.figshare.com/files/51761978",
            "stones.csv": "https://ndownloader.figshare.com/files/51761981",
        }
        result.update({name: (evidence.REFERENCES[name], url) for name, url in urls.items()})
        result["cieskin.xlsx"] = (skin_check.SOURCE,
                                  "https://files.cie.co.at/HumanSkinColourDatabase_TR_CIE_256_2025.xlsx")
        result["W80.pdf"] = (filters.SOURCE, KODAK + "Film/Color-Conversion-Filters-W2-80-series.pdf")
    if r5 or audit:
        from research.e100 import secondary
        result["5294.pdf"] = (secondary.SOURCE, KODAK +
                              "motion-picture/KODAK-EKTACHROME-100D-5294-7294-technical-information.pdf")
    return result


def keep(name, digest, content):
    """Fail closed on changed editions or a conflicting previous local table."""
    if hashlib.sha256(content).hexdigest() != digest:
        raise ValueError(f"Unexpected edition or extraction of {name}")
    path = ROOT / name
    if path.exists():
        if path.read_bytes() != content:
            raise ValueError(f"Preserving different existing file at {path}")
        return
    with path.open("xb") as stream:
        stream.write(content)


def collect(fetch, audit, *, r5=False):
    ROOT.mkdir(parents=True, exist_ok=True, mode=0o700)
    for name, (sha, url) in sources(audit, r5=r5).items():
        path = ROOT / name
        if not path.exists():
            if not fetch:
                raise FileNotFoundError(f"Obtain {name} from {url} or run with --fetch")
            print("Reading", url, flush=True)
            content = subprocess.check_output(["curl", "-fsSL", "--proto", "=https", "--retry", "2",
                                               "--max-time", "120", "--max-filesize", "32000000", url])
        else:
            content = path.read_bytes()
        keep(name, sha, content)


def prepare(audit=False, *, r5=False):
    pdf = ROOT / "E4000.pdf"
    data = {charts.PATH.name: charts.extract(pdf), "westland.csv": natural.extract()}
    data.update(e100_density_chart.tables(pdf))
    # Read the Status A numeric literal only. No import or execution of source.
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        destination = Path(temp) / "status_a.json"
        e100_status.prepare(ROOT/"status-source.txt", destination)
        data[destination.name] = destination.read_bytes()
    buf = io.StringIO()
    writer = csv.writer(buf, lineterminator="\n")
    writer.writerow(("cycles_per_mm", "red", "green", "blue"))
    writer.writerows([[f"{v:.9g}" for v in row] for row in e100_mtf_chart.extract(pdf)])
    data["e100_mtf.csv"] = buf.getvalue().encode("ascii")
    prefix = f"Spectral-sensitivity-estimation-{ICCP}/data/predictions/predicted-"
    with ZipFile(ROOT/"iccp.zip") as z:
        data["x2d.csv"] = z.read(prefix + "Hasselblad-100-20-Coated6.csv")
        data["q1.csv"] = z.read(prefix + "LEICA-Q-(Typ-116).csv")
    hashes = {**e100_density_chart.HASHES, **spec.INPUTS}
    if audit:
        from research.e100 import checks, evidence, filters, skin_check

        # R1 is a comparison only. Sample its separate coarse sensitivity table.
        paths = e100_chart.read_paths(pdf)
        buf = io.StringIO()
        writer = csv.writer(buf, lineterminator="\n")
        writer.writerow(("wavelength_nm", "red", "green", "blue"))
        for nm in range(380, 781, 5):
            writer.writerow([nm, *(f"{e100_chart.sensitivity(path, nm):.10g}" for path in paths)])
        data.update({"e100.csv": buf.getvalue().encode("ascii"), "w80.csv": filters.extract(),
                     "cieskin.csv": skin_check.extract()})
        hashes.update({**checks.OTHER_TABLES, "cieskin.csv": evidence.REFERENCES["cieskin.csv"],
                       "e100.csv": camera_fidelity.HASHES["e100.csv"]})
    if r5 or audit:
        from research.e100 import emulsion, secondary
        data[emulsion.TREND.name] = secondary.extract()
        hashes[emulsion.TREND.name] = emulsion.DIGEST
    for name, content in data.items():
        keep(name, hashes[name], content)
    models = [r3, r4]
    if r5 or audit:
        from research.e100 import r5 as version
        models.append(version)
    for model in models:
        verified = model.identity()
        print("Verified", verified["revision"], verified["renderer_sha256"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--audit", action="store_true", help="Also prepare test and comparison files")
    parser.add_argument("--fetch", action="store_true", help="Download missing public sources using curl")
    parser.add_argument("--r5", action="store_true", help="Include the R5 grain reference")
    args = parser.parse_args()
    collect(args.fetch, args.audit, r5=args.r5)
    prepare(args.audit, r5=args.r5)
