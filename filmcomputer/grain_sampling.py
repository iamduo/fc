"""Area-averaged grain with the released, unscaled dye noise amplitudes."""
from dataclasses import replace
from functools import lru_cache
import hashlib
from pathlib import Path

from . import grain_v2


@lru_cache(maxsize=None)
def fingerprint(stock, accelerated=False):
    # Include the frozen area filter, v1 base implementation and the choice
    # of amplitude. Historical experimental recipes still use their own hash.
    base = grain_v2.fingerprint(stock, accelerated)
    return hashlib.sha256(base.encode() + Path(__file__).read_bytes()).hexdigest()


def add_noise(region, origin, shape, stock, seed, amount, pitch, maximum):
    grain_v2.add_noise(region, origin, shape, stock, seed, amount, pitch, maximum, scale=1.)


def accelerated(rgb, recipe):
    # The archived compiled path includes its slide multiplier internally.
    # Cancel it on a temporary copy so the native kernel receives the original
    # amount. The four frozen factors are all >= 1. Keep the saved edit intact.
    cfg = recipe.settings
    factor = grain_v2.SCALE.get(cfg.stock, 1.)
    if factor != 1.:
        finish = replace(cfg.finish, grain=cfg.finish.grain / factor)
        recipe = replace(recipe, settings=replace(cfg, finish=finish))
    return grain_v2.accelerated(rgb, recipe)
