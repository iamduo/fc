"""Photographer-directed alternatives. Nothing on this sheet is applied automatically."""
from dataclasses import replace
import numpy as np
from .darkroom import Recipe

# The strip is relative to the photographer's offset, not the Lab contribution.
_SCALES = {
    'film_ev': (3., .5), 'print_ev': (2., .5),
    'warmth': (.6, .1), 'tint': (.45, .05),
}

def scale_choices(room, recipe, axis, stops=None):
    """Five real edits, sliding the window at a limit instead of duplicating tiles."""
    cfg = recipe.settings
    if axis not in _SCALES or (axis == 'print_ev' and cfg.material != 'negative'):
        raise ValueError('Select an available scale control.')
    bound, step = _SCALES[axis]
    base = getattr(cfg.manual, axis)
    # A pin or imported recipe can exceed the usual manual slider travel.
    lo, hi = min(-bound, base), max(bound, base)
    if stops is not None:
        if (len(stops) != 5 or any(not lo <= x <= hi for x in stops)
                or any(b <= a for a,b in zip(stops,stops[1:]))):
            raise ValueError('Select five ascending stops within the adjustment limits.')
        for value in stops:
            if value == base:
                yield 0., recipe
            else:
                manual = replace(cfg.manual, **{axis: value})
                yield value - base, room.resolve(replace(cfg, manual=manual))
        return
    lower_steps = int((base - lo) / step + 1e-8)
    upper_steps = int((hi - base) / step + 1e-8)
    center = max(4 - upper_steps, min(2, lower_steps))
    for i in range(5):
        delta = (i - center) * step
        if i == center:
            yield 0., recipe
        else:
            manual = replace(cfg.manual, **{axis: base + delta})
            # A pinned value participates in metering. Resolve just like committing it.
            yield delta, room.resolve(replace(cfg, manual=manual))

def exposure_choices(scene,recipe:Recipe,limited=False,interval=None):
    """Return three manual offsets from the current result with one unchanged control.

    A backlit subject earns a wider *choice*, never a silent exposure change.
    The other axes and the accepted Lab Tech suggestion stay fixed.
    """
    cfg=recipe.settings
    if 'film_ev' in cfg.locks:
        raise ValueError('Unlock film exposure to compare test strips.')
    mid=[]
    for mask in scene.subject_masks:
        cells=mask>.4*mask.max()
        if cells.any():mid.append(float(np.median(scene.ev[cells])))
    level=float(np.median(mid)) if mid else 0.
    span={'negative':2.,'reversal':1.,'original':1.5,'neutral':2.}[cfg.material]
    if limited:span=min(span,.5)
    if scene.source in ('face','user') and level<-1.9:
        limit=min(span,max(.5,round((-level-1.)*.75*4.)/4.))
        steps=(0.,limit/2.,limit)
    elif scene.source in ('face','user') and level>1.3:
        limit=min(span,max(.5,round((level-.3)*.75*4.)/4.))
        steps=(-limit,-limit/2.,0.)
    else:
        limit=min(span,.75)
        steps=(-limit,0.,limit)
    base=cfg.manual.film_ev
    if interval is not None:
        if interval not in (1/3, .5, 1.):
            raise ValueError('Select a test strip interval.')
        limit=2*interval
        steps=(-interval,0.,interval)
    # Keep three distinct choices, even with the manual control near its limit.
    if base+max(steps)>3:steps=(-limit,-limit/2.,0.)
    if base+min(steps)<-3:steps=(0.,limit/2.,limit)
    if not -3<=base<=3:raise ValueError('Return film exposure to ±3 EV before bracketing.')
    for delta in steps:
        cfg2=replace(cfg,manual=replace(cfg.manual,film_ev=base+delta))
        yield delta,replace(recipe,settings=cfg2)

def warning(rgb):
    """Report excursions near screen white and black as visible tradeoffs, not RAW clipping."""
    y=rgb[::3,::3]@np.array([.2126,.7152,.0722])
    return {'near_white':float((y>.965).mean()),'near_black':float((y<.004).mean())}
