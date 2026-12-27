"""Extract only the Status A instrument weights for the independent E100 proof.

Jan Lohse, spectral_film_lut, MIT, commit 9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d.
Read the numeric literal as data without importing any external renderer or stock.
"""
import ast
import hashlib
import json
import os
from pathlib import Path

SOURCE = "spectral_film_lut-9245e7fb83e3fdf01a755369e55f25dfc1cd0e5d/src/spectral_film_lut/core/densiometry.py"
DIGEST = "da654eb0fbd7d14b9dc21e2ebb88c7974f575e0515a64b005cc556aa2225fa29"
LOCAL = Path(".work/cameras/status_a.json")


def prepare(source, destination):
    nodes = ast.parse(source.read_bytes()).body
    table = next(ast.literal_eval(n.value) for n in nodes if isinstance(n, ast.Assign)
                 and isinstance(n.targets[0], ast.Name) and n.targets[0].id == "STATUS_A")
    data = json.dumps(table, separators=(",", ":")).encode("ascii")
    if hashlib.sha256(data).hexdigest() != DIGEST:
        raise ValueError("Unexpected Status A reference")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_bytes(data)


if __name__ == "__main__":
    prepare(Path(os.environ["FC_DATA"]) / SOURCE, LOCAL)
    print(DIGEST, LOCAL)
