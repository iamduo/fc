"""Typed interface between scene, material, and metering. Linear Rec.2020 in, linear sRGB out."""
from dataclasses import dataclass, asdict
import math

MATERIALS = ('neutral','negative','reversal','original')
FAMILIES = ('neutral','negative','reversal','instant','original')
# Stable recipe families. The original 'negative' means Portra 400 and
# 'reversal' means Ektachrome 100.
NEGATIVES = {'portra400':'negative','cinestill800t':'cinestill800t',
             'pro400h':'pro400h','ektar100':'ektar100',
             'vision3_250d':'vision3_250d','aerocolor125':'aerocolor125'}
SLIDES = {'ektachrome100':'reversal','provia100f':'provia100f',
          'velvia100':'velvia100','kodachrome64':'kodachrome64'}
INSTANTS = {'fp100c':'fp100c'}
STOCKS = frozenset(MATERIALS).union(SLIDES.values()).union(NEGATIVES.values()).union(INSTANTS.values())
INTENTS = ('auto','preserve','portrait','low-key','high-key','silhouette')
FIELDS = ('film_ev','print_ev','warmth','tint')

@dataclass(frozen=True)
class Controls:
    """Absolute increments relative to an as-shot, baseline-normalized input.
    film_ev = film stops, print_ev = paper stops (more => darker, negative only).
    warmth and tint are desired viewing biases in equivalent stops (+warm, +magenta).
    """
    film_ev: float = 0.
    print_ev: float = 0.
    warmth: float = 0.
    tint: float = 0.

    def __post_init__(self):
        if not all(math.isfinite(v) for v in self.vector()):
            raise ValueError('Non-finite adjustments')

    def vector(self):
        return (self.film_ev, self.print_ev, self.warmth, self.tint)

    def as_dict(self):
        return {k:float(v) for k,v in asdict(self).items()}

    def __add__(self, other):
        return Controls(*(x+y for x,y in zip(self.vector(),other.vector())))
