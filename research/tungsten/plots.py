"""Cross-check the external numeric readings against Kodak's H-1-5219 and E-4021.

Evaluation only. Reference graphics remain in their original PDFs. Ambiguous
plot axes and finite stroke widths limit what these comparisons can resolve.
"""
from io import BytesIO
import json

import numpy as np
import pdfplumber
from scipy.ndimage import distance_transform_edt, map_coordinates

from . import chemistry as chem, design, prepare, source


def polyline(paths):
    """Sample curved portions of PDF traces. Control points do not lie on the line."""
    rows = []
    for path in paths:
        for op, *pts in path["path"]:
            if op == "c":
                p, a, b, z = np.array([rows[-1], *pts])
                t = np.arange(1, 61)[:, None] / 60.
                rows.extend((1-t)**3*p + 3*(1-t)**2*t*a + 3*(1-t)*t**2*b + t**3*z)
            elif op in ("m", "l"):
                rows.append(pts[0])
            else:
                raise ValueError("Unrecognized chart segment")
    return np.array(rows).T


def rms(x):
    return np.sqrt(np.mean(x**2, axis=0)).tolist()


def paper():
    data = source.records("paper.txt")
    with pdfplumber.open(BytesIO(source.checked("e4021.pdf", prepare.AUDIT))) as doc:
        a, b = doc.pages[-2:]
        # Page 7 upper (Portra) panel. Page 8 applies to both Portra and Supra.
        groups = [
            ("sensiometric_curve", a, [(0, 16), (16, 35), (35, 52)],
             lambda x, y: ((x-374.194)*3/184.508-3, (270.843-y)*3/184.507)),
            ("spectral_density", b, [(11, 12), (10, 11), (9, 10)],
             lambda x, y: (400+(x-81.438)*300/183.978, (297.524-y)*2.5/184.389)),
            ("log_sensitivity", b, [(12, 13), (13, 14), (14, 15)],
             lambda x, y: (250+(x-74.097)*500/200.528, (444.9415-y)*4/151.473))]
        report = {}
        charts = []
        for key, page, spans, convert in groups:
            residuals = []
            for channel, (i, j) in enumerate(spans):
                x, y = convert(*polyline(page.curves[i:j]))
                if key == "sensiometric_curve":
                    charts.append((x, y))
                u = np.linspace(x[0], x[-1], 2000)
                residuals.append(chem.trace(data[key][channel], at=u) - np.interp(u, x, y))
            report[key] = dict(rms=rms(np.stack(residuals, axis=1)),
                               max_abs=np.max(np.abs(residuals), axis=1).tolist())
    report["exposure_chart"] = gray_sensitivity(charts)
    return report


def gray_sensitivity(charts):
    """Propagate chart discrepancies through the paper's local density derivative.

    Align the reference graph at the same paper midtone. Use only the common
    graph span around it. This estimates the visible effect of reading those
    lines differently. No paper material is re-fit or used for rendering.
    """
    material = chem.paper()
    gray = chem.print_gray()
    target = material.read(material.develop(gray))
    reference = [np.interp(v, y, x) for (x, y), v in zip(charts, target, strict=True)]
    delta = np.linspace(-.64, .64, 257)[:, None]
    loads = material.develop(gray + delta)
    readings = material.read(loads)
    charts_at_gray = np.column_stack([np.interp(delta[:, 0]+g, x, y)
                                      for g, (x, y) in zip(reference, charts, strict=True)])
    error = charts_at_gray - readings
    transmission = 10.**(-loads @ material.dye)
    jac = chem.jacobian(transmission, material.dye, material.weighted)
    change = np.linalg.solve(jac, error[..., None])[..., 0]
    # This is a first-order perturbation around the original dye amounts.
    from colour import delta_E
    visible = delta_E(design.lab(chem.see(loads)), design.lab(chem.see(loads+change)))
    return dict(log_h_shift=(reference - gray).tolist(), density_rms=rms(error),
                delta_e=np.percentile(visible, [50, 95]).tolist())


def ink_distance(page, index, series, axes):
    """Distance in original image pixels from the numeric knots to plotted ink.

    Remove long axes/grid lines. Another curve or letter can still shorten a
    distance. This is a check on transcription, never independent film data.
    """
    graphic = page.images[index]
    w, h = graphic["srcsize"]
    values = np.frombuffer(graphic["stream"].get_data(), dtype=np.uint8).reshape(h, w, 3)
    mask = values.mean(axis=-1) < 138
    grid = (mask.sum(0) > h*.48)[None, :] | (mask.sum(1) > w*.48)[:, None]
    distance = distance_transform_edt(~(mask & ~grid))
    result = []
    for trace in series:
        x, y = axes(*np.asarray(sorted(trace.items())).T)
        residual = map_coordinates(distance, (y, x), order=1, mode="nearest")
        result.append(dict(knots=len(trace), within_3px=int(np.sum(residual <= 3.)),
                           median_px=float(np.median(residual)), p95_px=float(np.percentile(residual, 95))))
    return result


def negative():
    data = source.records("5219.txt")
    with pdfplumber.open(BytesIO(source.checked("5219.pdf", prepare.AUDIT))) as doc:
        a, b = doc.pages[-2:]
        panels = [
            ("mtf", a, 2, lambda x, y: (101.5+622.*np.log(x)/np.log(600.),
                                        547.5-469.*np.log(100*y)/np.log(200.))),
            ("log_sensitivity", b, 2, lambda x, y: (110.+(x-250)*641/500, 559.5-484.*y/4)),
            ("spectral_density", b, 1, lambda x, y: (96+(x-400)*566./400., 645.-(y+.2)*566./2)),
            ("rms_density", a, 0, lambda x, y: (61.+447.*x/5, 506.5-446.5*y/3)),
            ("rms_curve", a, 0, lambda x, y: (61.+447.*x/5, 506.5-140.5*np.log10(y/.001)))]
        return {name: ink_distance(page, i, data[name], convert)
                for name, page, i, convert in panels}


if __name__ == "__main__":
    print(json.dumps(dict(film=negative(), paper=paper()), indent=2, allow_nan=False))
