"""Pack the frozen 15D single-RAW highlight recovery ensemble into a compact local .fcv file.

Run offline with an environment that has scikit-learn installed (the shipping Mac and iPad
apps never import scikit-learn or cv2; they load the packed binary via Highlight15D.hpp).
Keep the generated .fcv pack under the gitignored .work/stock-variants directory.
"""
from __future__ import annotations

import argparse
from hashlib import sha256
import math
import os
from pathlib import Path
import struct
import sys

import numpy as np

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT = ROOT / ".work" / "stock-variants" / "cinestill800t-15d-v1.fcv"
DEFAULT_SOURCE = Path(
    os.environ.get("FC_15D_SOURCE") or (ROOT / ".work" / "800t-independent")
)

MAGIC = b"FC15D\x00\x00\x01"
VERSION = 1


def _exact_f32_le_threshold(t: float) -> float:
    """Return float32 tf such that (x <= tf) == (float64(x) <= t) for every finite float32 x."""
    if not math.isfinite(t):
        return float(np.float32(t))
    tf = np.float32(t)
    if float(tf) > t:
        tf = np.nextafter(tf, np.float32(-np.inf))
    return float(tf)


def _pack_hgb(buf: bytearray, model) -> tuple[int, int]:
    predictors = model._predictors
    n_features = int(model.n_features_in_)
    n_trees = len(predictors)
    baseline = float(np.asarray(model._baseline_prediction).reshape(-1)[0])

    offsets = [0]
    node_chunks = []
    for t in predictors:
        nodes = t[0].nodes
        if int(nodes["is_categorical"].any()):
            raise ValueError("Categorical HGB nodes are not supported")
        n_nodes = len(nodes)
        if n_nodes > 65535:
            raise ValueError(f"HGB tree has {n_nodes} nodes (> 65535)")
        offsets.append(offsets[-1] + n_nodes)
        for nd in nodes:
            is_leaf = bool(nd["is_leaf"])
            if is_leaf:
                feat = -1
                left = 0
                right = 0
                missing_left = 0
                val = float(nd["value"])
            else:
                feat = int(nd["feature_idx"])
                left = int(nd["left"])
                right = int(nd["right"])
                missing_left = int(nd["missing_go_to_left"])
                val = float(nd["num_threshold"])
            node_chunks.append(struct.pack("<hHHHd", feat, left, right, missing_left, val))

    total_nodes = offsets[-1]
    buf.extend(struct.pack("<IIId", n_features, n_trees, total_nodes, baseline))
    buf.extend(struct.pack(f"<{len(offsets)}I", *offsets))
    for chunk in node_chunks:
        buf.extend(chunk)
    return n_trees, total_nodes


def _pack_et(buf: bytearray, model) -> tuple[int, int, int]:
    n_features = int(model.n_features_in_)
    n_outputs = int(model.n_outputs_)
    if n_outputs not in (1, 3):
        raise ValueError(f"Unsupported ExtraTrees n_outputs={n_outputs}")
    estimators = model.estimators_
    n_trees = len(estimators)

    tree_offsets = [0]
    leaf_offsets = [0]
    node_bytes = bytearray()
    leaf_values = []

    for est in estimators:
        tr = est.tree_
        n_nodes = int(tr.node_count)
        if n_nodes > 65535:
            raise ValueError(f"ET tree has {n_nodes} nodes (> 65535)")
        tree_offsets.append(tree_offsets[-1] + n_nodes)
        ch_l = tr.children_left
        ch_r = tr.children_right
        feats = tr.feature
        thresh = tr.threshold
        vals = tr.value  # shape (n_nodes, n_outputs, 1)

        local_leaf = 0
        for idx in range(n_nodes):
            l = int(ch_l[idx])
            if l == -1:  # leaf
                if n_outputs == 1:
                    node_bytes.extend(struct.pack("<hHHHf", -1, 0, 0, 0, float(vals[idx, 0, 0])))
                else:
                    if local_leaf > 65535:
                        raise ValueError("ET tree has > 65535 leaves")
                    node_bytes.extend(struct.pack("<hHHHf", -1, local_leaf, 0, 0, 0.0))
                    leaf_values.append(vals[idx, :, 0].astype("<f4"))
                    local_leaf += 1
            else:
                r = int(ch_r[idx])
                f = int(feats[idx])
                tf = _exact_f32_le_threshold(float(thresh[idx]))
                node_bytes.extend(struct.pack("<hHHHf", f, l, r, 0, tf))
        leaf_offsets.append(leaf_offsets[-1] + local_leaf)

    total_nodes = tree_offsets[-1]
    total_leaves = leaf_offsets[-1] if n_outputs > 1 else 0
    buf.extend(struct.pack("<IIIII", n_features, n_outputs, n_trees, total_nodes, total_leaves))
    buf.extend(struct.pack(f"<{len(tree_offsets)}I", *tree_offsets))
    buf.extend(node_bytes)
    if n_outputs > 1:
        buf.extend(struct.pack(f"<{len(leaf_offsets)}I", *leaf_offsets))
        arr = np.concatenate(leaf_values).astype("<f4", copy=False)
        assert arr.size == total_leaves * n_outputs
        buf.extend(arr.tobytes())
    return n_trees, total_nodes, total_leaves


def _pack_ridge(buf: bytearray, pipeline) -> None:
    scaler = pipeline.steps[0][1]
    ridge = pipeline.steps[1][1]
    mean = np.asarray(scaler.mean_, dtype="<f8")
    scale = np.asarray(scaler.scale_, dtype="<f8")
    coef = np.asarray(ridge.coef_, dtype="<f8")
    intercept = np.asarray(ridge.intercept_, dtype="<f8")
    n_outputs, n_features = coef.shape
    assert mean.shape == (n_features,) and scale.shape == (n_features,) and intercept.shape == (n_outputs,)
    buf.extend(struct.pack("<II", n_features, n_outputs))
    buf.extend(mean.tobytes())
    buf.extend(scale.tobytes())
    buf.extend(coef.tobytes())
    buf.extend(intercept.tobytes())


def pack(source: Path, output: Path) -> str:
    for p in (
        source / ".work" / "800t-bracket-15",
        source / ".work" / "bracket-transfer-14" / "deps",
        source / ".work" / "bracket-transfer-14",
        source,
    ):
        if str(p) not in sys.path:
            sys.path.insert(0, str(p))

    import features15
    import single15

    # Verify every locked research hash before exporting weights.
    single15.fastcheck()
    A = single15.profile(0)
    B = single15.initB()
    D = single15.coreweights()
    f14 = features15.frozen14()

    f14_by_label = {item["label"]: item["pair"] for item in f14["predictors"]}
    for item in f14["predictors"]:
        if item["columns"] is not None:
            raise ValueError(f"Unexpected column subset in frozen14 {item['label']}")

    hgb_models = [
        ("f14.small[0]", f14_by_label["small"][0]),
        ("f14.small[1]", f14_by_label["small"][1]),
        ("f14.context[0]", f14_by_label["context"][0]),
        ("f14.context[1]", f14_by_label["context"][1]),
        ("f14.rich[0]", f14_by_label["rich"][0]),
        ("f14.rich[1]", f14_by_label["rich"][1]),
        ("A.old[0]", A["old"][0]),
        ("A.old[1]", A["old"][1]),
        ("A.pre.shape[0]", A["pre"]["shape"]["nets"][0]),
        ("A.pre.shape[1]", A["pre"]["shape"]["nets"][1]),
        ("A.pre.near[0]", A["pre"]["near"]["nets"][0]),
        ("A.pre.near[1]", A["pre"]["near"]["nets"][1]),
        ("A.pre.broad[0]", A["pre"]["broad"]["nets"][0]),
        ("A.pre.broad[1]", A["pre"]["broad"]["nets"][1]),
        ("A.pre.power[0]", A["pre"]["power"]["nets"][0]),
        ("A.pre.power[1]", A["pre"]["power"]["nets"][1]),
        ("A.pre.adapt[0]", A["pre"]["adapt"]["nets"][0]),
        ("A.pre.adapt[1]", A["pre"]["adapt"]["nets"][1]),
        ("A.pre.ratio[0]", A["pre"]["ratio"]["nets"][0]),
        ("A.pre.ratio[1]", A["pre"]["ratio"]["nets"][1]),
        ("A.phys.cell[0]", A["phys"]["cell"]["nets"][0]),
        ("A.phys.cell[1]", A["phys"]["cell"]["nets"][1]),
        ("A.phys.context[0]", A["phys"]["context"]["nets"][0]),
        ("A.phys.context[1]", A["phys"]["context"]["nets"][1]),
        ("A.signs.cal[0]", A["signs"]["cal"][0]),
        ("A.signs.cal[1]", A["signs"]["cal"][1]),
        ("A.signs.native-opt[0]", A["signs"]["native-opt"]["nets"][0]),
        ("A.signs.native-opt[1]", A["signs"]["native-opt"]["nets"][1]),
        ("A.signs.native-ratios[0]", A["signs"]["native-ratios"]["nets"][0]),
        ("A.signs.native-ratios[1]", A["signs"]["native-ratios"]["nets"][1]),
        ("B.resid[0]", B["resid"]["nets"][0]),
        ("B.resid[1]", B["resid"]["nets"][1]),
        ("B.cap[0]", B["cap"]["nets"][0]),
        ("B.cap[1]", B["cap"]["nets"][1]),
    ]
    et_models = [
        ("A.pre.slope[0]", A["pre"]["slope"]["nets"][0]),
        ("A.pre.slope[1]", A["pre"]["slope"]["nets"][1]),
        ("A.phys.tree[0]", A["phys"]["tree"]["nets"][0]),
        ("A.phys.tree[1]", A["phys"]["tree"]["nets"][1]),
        ("B.forest[0]", B["forest"]["nets"][0]),
        ("B.forest[1]", B["forest"]["nets"][1]),
        ("D.native", D["native"]["model"]),
    ]

    buf = bytearray()
    buf.extend(MAGIC)
    buf.extend(struct.pack("<IIIIIII", VERSION, len(hgb_models), len(et_models), 1, 0, 0, 0))

    priors = np.asarray(f14["priors"], dtype="<f4")
    pat = np.asarray(A["signs"]["pat"], dtype="<f4")
    assert priors.shape == (24,) and pat.shape == (24,)
    buf.extend(priors.tobytes())
    buf.extend(pat.tobytes())

    hgb_total = 0
    for _, m in hgb_models:
        _, n = _pack_hgb(buf, m)
        hgb_total += n

    et_total = 0
    et_leaves = 0
    for _, m in et_models:
        _, n, l = _pack_et(buf, m)
        et_total += n
        et_leaves += l

    _pack_ridge(buf, D["shrink"]["model"])

    output.parent.mkdir(parents=True, exist_ok=True)
    tmp = output.with_suffix(".fcv.tmp")
    tmp.write_bytes(buf)
    os.chmod(tmp, 0o600)
    os.replace(tmp, output)

    digest = sha256(buf).hexdigest()
    print(
        f"Packed {output.name}: {len(buf):,} bytes ({len(buf)/1048576:.2f} MiB) | "
        f"HGB={len(hgb_models)} ({hgb_total:,} nodes) ET={len(et_models)} ({et_total:,} nodes, {et_leaves:,} 3ch leaves) | "
        f"sha256={digest}"
    )
    return digest


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=DEFAULT_SOURCE)
    parser.add_argument("--output", type=Path, default=DEFAULT_OUT)
    args = parser.parse_args()
    pack(args.source, args.output)


if __name__ == "__main__":
    main()
