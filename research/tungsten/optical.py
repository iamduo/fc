"""R7. Project the R6 dye field with the unmodified R4 lens and paper."""
import numpy as np

from . import detail, enlargement, halation, negative, transport


def render(rgb, settings, *, reference, texture, table=None):
    pitch = 1000. * settings.gate_mm / max(rgb.shape[:2])
    field = transport.expose(rgb, pitch, settings, table)
    dye = negative.develop(field, pitch, settings, texture=texture)
    return enlargement.print_negative(dye, reference, pitch)


def crop(rgb, box, settings, *, reference, texture, table=None):
    """Retain the full optical surround during each of three consecutive steps."""
    h, w = rgb.shape[:2]
    x, y, width, height = box
    if not (width > 0 and height > 0 and 0 <= x <= w-width and 0 <= y <= h-height):
        raise ValueError("Invalid native crop")
    pitch = 1000. * settings.gate_mm / max(h, w)
    printer = enlargement.support(pitch)
    adjacency = detail.support(pitch, settings.diffusion)
    step = halation.grid_step(pitch) if settings.halation else 1
    backing = (int(np.ceil(transport.EXTENT/(pitch*step))) + 2)*step if settings.halation else 0
    surround = printer + adjacency
    pad = surround + max(adjacency, backing)
    top, left = max(0, (y-pad)//step*step), max(0, (x-pad)//step*step)
    field = transport.expose(rgb[top:y+height+pad, left:x+width+pad], pitch, settings, table)

    def trim(image, margin):
        i, j = max(0, y-top-margin), max(0, x-left-margin)
        return image[i:y-top+height+margin, j:x-left+width+margin], top+i, left+j

    light, top, left = trim(field, surround)
    dye = negative.develop(light, pitch, settings, origin=(top, left), texture=texture)
    sub, top, left = trim(dye, printer)
    print_rgb = enlargement.print_negative(sub, reference, pitch)
    return trim(print_rgb, 0)[0]
