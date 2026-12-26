"""Count native film-layer exposures beyond the observed E-4000 interval.

Measure all pixels immediately after the same optical step used for R17.
The bracket changes the projected light in stops, never the RAW conversion.
A comparison at equal input is a sensitivity check, not external validation.
"""
import argparse
import json
from pathlib import Path

import numpy as np

from filmcomputer import photo
from research import e100_spatial as spatial
from research.e100 import film, proof, r6, r17, render as optics


def coverage(raw, key, light, gate_mm=36., offsets=(-1., 0., .5, 1., 1.5, 2., 3.)):
    params = r17.meter()
    gray_h = params["h_m"] * film.GRAY / params["meter_level"]
    limit = 10.**r6.slide().log_h[-1]
    pitch = spatial.pitch_um(max(raw.shape[:2]), gate_mm)
    project = r17.predictor(key, light).predict
    n = raw.shape[0]*raw.shape[1]
    count = np.zeros((len(offsets), 2), np.int64)
    peak = np.zeros(3)
    channel = np.zeros(3, np.int64)
    seen = 0
    for _, layers in optics._strips(raw, project, pitch, 1.):
        h = film.exposures(layers, 0., gray_h).reshape(-1, 3)
        seen += len(h)
        peak = np.maximum(peak, h.max(0))
        channel += (h > limit).sum(0)
        high = h.max(1)
        for i, ev in enumerate(offsets):
            for j in range(2):
                count[i, j] += (high > limit*np.exp2(j-ev)).sum()
    if n != seen:
        raise ValueError("Incomplete native sample")
    return dict(pixels=n, beyond_rgb=channel.tolist(), peak_h=peak.tolist(), last_h=float(limit),
                first_crossing_ev=float(np.log2(limit/peak.max())),
                bracket=[dict(ev=e, beyond=int(row[0]), beyond_one_stop=int(row[1]))
                         for e, row in zip(offsets, count, strict=True)])


def measure(path, folder):
    key, neutral, matrices = proof.metadata(path)
    proof_info = json.loads((folder/f"{key}-r17.json").read_text())
    if (proof_info["source_sha256"] != photo.sha256(path) or not proof_info["metered"]
            or proof_info["renderer_sha256"] != r17.identity()["renderer_sha256"]
            or proof_info["gate_mm"] != 36. or proof_info["ev"] != 0.):
        raise ValueError("Expected the original metered R17 proof")
    raw = proof.camera_input(path, proof_info["anchor_ev"])
    light = r17.daylight(neutral, matrices)
    return key, coverage(raw, key, light)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", type=Path, nargs="+")
    parser.add_argument("--folder", type=Path, default=Path("output/E100-Next/assets"))
    args = parser.parse_args()
    report = dict(measure(p, args.folder) for p in args.paths)
    if len(report) != len(args.paths):
        raise ValueError("One source per camera per run")
    print(json.dumps(report, allow_nan=False, indent=2))
