"""Independent 35 mm, EI 800, Cs41 negative and optically timed RA-4 print."""
from __future__ import annotations

from dataclasses import dataclass

import numpy as np

from . import chemistry as chem, detail, exposure, grain, halation


@dataclass(frozen=True)
class Settings:
    gate_mm: float = 36.
    ev: float = 0.
    seed: int = 137
    grain: float = 1.
    diffusion: float = 1.
    halation: float = 1.
    filter_code: str | None = None

    def __post_init__(self):
        if not 8. <= self.gate_mm <= 200. or not -8. <= self.ev <= 8.:
            raise ValueError("Require an 8–200 mm gate and −8 to +8 EV")
        if type(self.seed) is not int or not 0 <= self.seed < 2**32:
            raise ValueError("Invalid grain seed")
        if not all(0 <= x <= 2 for x in (self.grain, self.diffusion, self.halation)):
            raise ValueError("Finish multipliers must lie between 0 and 2")
        if self.filter_code not in (None, "85", "85B"):
            raise ValueError("Unsupported glass")


def margin(edge, options):
    pitch = 1000. * options.gate_mm / edge
    return (detail.support(pitch, options.diffusion)
            + (halation.support(pitch) if options.halation else 0))


def expose(rgb, pitch, settings, table=None):
    """Return exposure before the EV offset, development, inhibition and grain."""
    if table is None:
        table = exposure.lookup(settings.halation, settings.filter_code)
    field, reduced = exposure.separate(rgb, table, pitch)
    detail.spread(field, pitch, settings.diffusion)
    if reduced is not None:
        halation.add(field, reduced, pitch)
    return field


def develop(field, pitch, settings, *, origin=(0, 0), texture=grain.granulate):
    """Dye amounts relative to mean D-min, in CMY order. Never clamp an RGB print here."""
    stock = chem.film()
    dye = np.empty_like(field, dtype=np.float32)
    offset = chem.REFERENCE + settings.ev * np.log10(2.) - np.log10(chem.MID)
    step = max(1, 256_000 // field.shape[1])
    for start in range(0, len(field), step):
        band = np.asarray(field[start:start+step], dtype=float)
        if not np.all(np.isfinite(band) & (band >= 0)):
            raise ValueError("Invalid layer exposure")
        dye[start:start+step] = stock.develop(np.log10(np.maximum(band, 1.e-15)) + offset)
    detail.adjacency(dye, stock.loads[-1], pitch, settings.diffusion)
    return texture(dye, pitch, settings.seed, settings.grain, origin)


def print_negative(dye, reference, *, out=None):
    """Full 401-band, 64-bit integration twice. Only the final RGB is float32."""
    lamp = chem.enlarger(reference)
    if out is None:
        out = np.empty_like(dye, dtype=np.float32)
    flat = dye.reshape(-1, 3)
    target = out.reshape(-1, 3)
    for i in range(0, len(flat), 8192):
        target[i:i+8192] = chem.print_exact(flat[i:i+8192], lamp)
    return out


def render(rgb, settings=Settings(), *, scene_wb=None, timing=.40, edge=None,
           origin=(0, 0), table=None, reference=None, texture=grain.granulate):
    if not 0 <= timing <= 1.:
        raise ValueError("Printer timing must lie in [0,1]")
    if reference is None:
        reference = exposure.timing(scene_wb, timing)
    if edge is None:
        edge = max(rgb.shape[:2])
    pitch = 1000. * settings.gate_mm / edge
    step = halation.grid_step(pitch)
    if settings.halation and any(z % step for z in origin):
        raise ValueError("Align expanded crop origins to the backing grid")
    layers = expose(rgb, pitch, settings, table)
    dye = develop(layers, pitch, settings, origin=origin, texture=texture)
    return print_negative(dye, reference)


def crop(rgb, box, settings=Settings(), *, scene_wb=None, timing=.40, table=None,
         reference=None, texture=grain.granulate):
    """Render a native crop including off-frame sources within the optical support."""
    h, w = rgb.shape[:2]
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")
    edge = max(h, w)
    pad = margin(edge, settings)
    step = halation.grid_step(1000. * settings.gate_mm / edge) if settings.halation else 1
    top = max(0, (y-pad)//step * step)
    left = max(0, (x-pad)//step * step)
    expanded = rgb[top:y+height+pad, left:x+width+pad]
    pitch = 1000. * settings.gate_mm / edge
    layers = expose(expanded, pitch, settings, table)
    # Halo and diffusion are complete. Trim before development, retaining
    # only the short adjacency support needed in the dye planes.
    guard = detail.support(pitch, settings.diffusion)
    dy, dx = max(0, y-top-guard), max(0, x-left-guard)
    sub = layers[dy:y-top+height+guard, dx:x-left+width+guard]
    left, top = left+dx, top+dy
    dye = develop(sub, pitch, settings, origin=(top, left), texture=texture)
    if reference is None:
        reference = exposure.timing(scene_wb, timing)
    return print_negative(dye[y-top:y-top+height, x-left:x-left+width], reference)
