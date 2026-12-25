"""Populate .work/800t with verified local sources. Network access is opt-in."""
import argparse
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import subprocess
from zipfile import ZipFile

import numpy as np

from .source import ROOT, CORE, checked

W85 = {"W85.pdf": ("f02612c4293561c2a7798db9ec69a5ac260405623aabf44759809176e2262889",
                   "https://www.kodak.com/content/products-brochures/Film/"
                   "Color-Conversion-Filters-85-Series-Spectral-Transmittance.pdf")}
ICCP = "e9958089605676c27437ea98665490d40f104d5d"
PREDICTIONS = {
    "iccp.zip": ("bb5ec74e1f7793ff9c7c841da16386e6991271803aa1d3ac2199f08843d4b697",
                 "https://codeload.github.com/COLOR-Lab-Eilat/Spectral-sensitivity-estimation/zip/" + ICCP),
}
SENSORS = {
    "x2d.csv": ("a9619778da8d4febba8cda3035839d8d37bf9833f376c442cce78329b4c181ed",
                "Hasselblad-100-20-Coated6"),
    "q1.csv": ("9787250c992b0b93884748d0c6ce714b49a39c16613099db3d289db0a75d1a98",
               "LEICA-Q-(Typ-116)"),
}
LICA = "https://guaix.fis.ucm.es/sites/default/files/lamps_spectra/"
LAMPS = {
    "MH.txt": ("0f2b2af589964faa7f5f0e9e5fbf1e2f142d3ba59b26afdc815fbca9d5f3f22d",
                LICA + "MH_Metal_Halide_3723K_SFH_Stadium_cor.txt"),
    "MV.txt": ("be65d5ad0dd9ba69894178164130c1b8341cc0ce33a86875af46ca86ea05934c",
                LICA + "MV_Mercury_Vapor_4075K_Riba_Roja_cor.txt"),
    "HPS.txt": ("6f7ea057b9b212fbd814097f6c3c9af8cc8431aa9159da8e4d329383858c673e",
                 LICA + "HPS_High_Pressure_Sodium_2005K_F_Fisicas_cor.txt"),
    "LED.txt": ("6c12c83cb98fdb29cec4ae3437a441cad9c6d2a9fc034995d7739711e1b6a5e5",
                 LICA + "LED_streetlamp_3107K_on_axis_LICA_Philips_cor.txt"),
    "CFL.txt": ("0be7ed8081ad98e67930898cc4609089e49349f51531676416a5068ac4a65c4c",
                 LICA + "CFL_Compact_Fluorescent_Lamp_2776K_LICA_Philips_Master_PL_2700K_cor.txt"),
    "CMH.txt": ("25870e1dcc2aeafa3845de7b2ba34b14af45ac139cef2815d341d2183a5497b8",
                 LICA + "CMH_Ceramic_Metal_Halide_2378K_SFH_1_Mayo_cor.txt"),
    "LPS.txt": ("f28efc1d1777d9b99866fb1c2a2ef56938d85b6ac204e35642ab067c40c26380",
                 LICA + "LPS_Low_Pressure_Sodium_1701K_LICA_cor.txt"),
    "I.txt": ("7685590307eab90a420a4062ddc493f21777782e413f013abda02f13f7320a75",
               LICA + "I_Incandescent_Tungsten_2805K_LICA_Philips_cor.txt"),
}
AUDIT = {
    **LAMPS,
    "e4021.pdf": ("dd55cff68cb3098dae4276ce3789ea5598c7a9a8ed0188625c99609e7a9ba73e",
                  "https://125px.com/docs/paper/kodak/e4021-200909.pdf"),
    "led.csv": ("f3c64613faf32e44ab6801d197b4e03909f2255e661d67c3554d3cfcf1a58b60",
                "https://zenodo.org/records/4051012/files/led_spd_350_700.csv?download=1"),
    "5219.pdf": ("6d037d8090373ee50d10bedfff3df14777a575dd107c50edcafc7ec5862d0972",
                 "https://www.kodak.com/content/products-brochures/motion-picture/"
                 "KODAK-VISION3-5219-7219-technical-information.pdf"),
    "night.jpg": ("687bab33edb5c689f5d05c8bf86d1ce476c5156db8d540511f22fe8fee6bab30",
                  "https://upload.wikimedia.org/wikipedia/commons/c/c4/"
                  "Long_Exposure_at_Night_of_a_Road_on_Cinestill_800T.jpg"),
    "skin.txt": ("ce9aac735d9d83b4b874b98d45f1ebda682cdc0e652f804efe00ab2fce0c25d9",
                 "https://opendata.nist.gov/1832_Data_JResNIST_skinrefl%20v3.txt"),
    "plants.csv": ("bdadfd60623f60983f85fc23bc01e8c7901266ba2b7a6df5782ec7711da963d3",
                   "https://ndownloader.figshare.com/files/51761975"),
    "animals.csv": ("aabb1d4eea382f23758766105aa6f9bf89f46e6c59d25cb7fa27ad79c820ae40",
                    "https://ndownloader.figshare.com/files/51761978"),
    "stones.csv": ("e7a369164cf02d92d547a028af121ed2e1959f6c4ded17751716d6117e9a7691",
                   "https://ndownloader.figshare.com/files/51761981"),
    "japan.csv": ("dfd491cb7357c462bf55d66a60f15c9d27ae18e56a8b5c1203d735b2d2cc34f2",
                  "https://zenodo.org/records/5217752/files/Reflectance_v1-2.csv?download=1"),
}

GRAIN_REFERENCES = {
    "gate.jpg": ("3c3e064d020c415513cefdff2035a60a1850621b87187af799c746da9be44006",
                  "https://upload.wikimedia.org/wikipedia/commons/b/b5/Paleis_Noordeinde_Gate.jpg"),
    "terminal.jpg": ("e44f0564926d5f99f677f569cbf4d38df9ddc3ca325c0dc061c11fb78d3f852a",
                      "https://upload.wikimedia.org/wikipedia/commons/7/7b/Intrigue_at_the_Terminal_Market_-_Flickr_-_incidencematrix.jpg"),
    "wharf.jpg": ("250720df95c84223a3a969f9bf47e079043841ac192f35561ce8de09f17732e7",
                   "https://upload.wikimedia.org/wikipedia/commons/3/3e/Canary_Wharf_tube_station_2026-05-14.jpg"),
    "pair.jpg": ("5faf354183b8b03fd235906831a33c9e19a1b00f305665fb2467c5bb97f1d1e0",
                  "https://upload.wikimedia.org/wikipedia/commons/7/74/-i---i-_%2846770612764%29.jpg"),
    "cobi.jpg": ("3821cd081b1f6c269adb40de6914fbcc8b7eb5457b346958011c64b188961269",
                  "https://upload.wikimedia.org/wikipedia/commons/a/a9/Cobi_mascota_barcelona_92.jpg"),
    "chance.jpg": ("5332d9bd4902b6d0e56d934d3e68a2fe411de3d141bd6c983e9e7f35bd9e19b0",
                    "https://upload.wikimedia.org/wikipedia/commons/2/26/2-4_Chance_Street_2026-05-21.jpg"),
    "buxton.jpg": ("88ddd26fe219cb272638972393a3016323072b697a4bdab64054769f601ddded",
                    "https://upload.wikimedia.org/wikipedia/commons/e/ea/The_Buxton_42_Osborn_Street_2026-05-21.jpg"),
    "leonard.jpg": ("c022805b652817f78f5d8cde72c36258677b493cd705ed15ff54cb22a04670c8",
                     "https://upload.wikimedia.org/wikipedia/commons/3/3f/St_Leonard%27s_Church%2C_Shoreditch_2026-05-21.jpg"),
}


def keep(name, data, digest):
    if sha256(data).hexdigest() != digest:
        raise ValueError(f"Unexpected bytes in {name}. Check source or extraction.")
    path = ROOT / name
    if path.exists():
        if path.read_bytes() != data:
            raise FileExistsError(f"Preserving a different existing {name}")
        return
    with path.open("xb") as out:
        out.write(data)


def filters():
    """Trace Kodak's black (85) and dotted blue (85B) paths at all 31 original vertices."""
    import pdfplumber

    with pdfplumber.open(BytesIO(checked("W85.pdf", W85))) as doc:
        curves = doc.pages[0].curves
        xy = np.array([[point[1] for point in c["path"]] for c in curves[:2]])
    if xy.shape != (2, 31, 2) or np.max(abs(xy[..., 0] - np.linspace(117.91, 682.01, 31))) > .13:
        raise ValueError("Filter chart geometry changed")
    table = np.column_stack((np.arange(400, 701, 10), (475.57 - xy[..., 1].T) * 3 / (475.57 - 132.40)))
    buf = BytesIO()
    np.savetxt(buf, table, delimiter=",", fmt="%.8f", header="nm,85,85B")
    return buf.getvalue()


def prepare(*, fetch=False, audit=False, sensors=False, glass=False, local=None, scans=False):
    ROOT.mkdir(mode=0o700, exist_ok=True, parents=True)
    sources = dict(CORE)
    if glass or audit:
        sources.update(W85)
    if sensors or audit:
        sources.update(PREDICTIONS)
    if audit:
        sources.update(AUDIT)
    if scans:
        sources.update(GRAIN_REFERENCES)
    for name, (digest, url) in sources.items():
        if (ROOT / name).exists():
            checked(name, sources)
            continue
        if local is not None and (local / name).is_file():
            data = (local / name).read_bytes()
        elif fetch:
            print(f"Reading {name}", flush=True)
            data = subprocess.check_output([
                "curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https",
                "--retry", "2", "--max-time", "90", "--max-filesize", "33554432", url])
        else:
            raise FileNotFoundError(f"Supply {name} from {url} or run with --fetch")
        keep(name, data, digest)
    if sensors or audit:
        with ZipFile(BytesIO(checked("iccp.zip", PREDICTIONS))) as z:
            prefix = f"Spectral-sensitivity-estimation-{ICCP}/data/predictions/predicted-"
            for name, (sha, sensor) in SENSORS.items():
                keep(name, z.read(prefix + sensor + ".csv"), sha)
    if glass or audit:
        keep("glass.csv", filters(), "a8d25fd2f8fe2e242d0b9c40f973d7dc8f36c05c6e3eada42f2834c9e6678655")
    print(f"Verified {len(sources)} local sources")


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--local", type=Path, help="Read source files by their local name from this directory")
    p.add_argument("--fetch", action="store_true", help="Retrieve missing files over HTTPS")
    p.add_argument("--sensors", action="store_true", help="Optional ICCP camera estimates for private study")
    p.add_argument("--glass", action="store_true", help="Optional Kodak 85 and 85B filter chart")
    p.add_argument("--audit", action="store_true", help="Also include sensor, filter and evaluation sources")
    p.add_argument("--scans", action="store_true", help="Additional Commons sources for texture checks")
    prepare(**vars(p.parse_args()))
