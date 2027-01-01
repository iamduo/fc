"""Resolve exactly one immutable edit before making previews, exports or comparisons."""
from __future__ import annotations
from dataclasses import dataclass, replace, asdict
from functools import lru_cache
import json
import math
from pathlib import Path
import tempfile
import os
import numpy as np
from . import balance, bayer_chroma_clean, bw_stocks, camera_exposure, catalog, display_output, drum_scan, enlarger_burn, framing, material, filters, natural, negative_fidelity, optical_lab, papers, partial_highlight, raw_color, slide_view
from .types import MATERIALS, FAMILIES, NEGATIVES, SLIDES, INSTANTS, INTENTS, FIELDS, Controls
from .bayer_chroma_clean import CURRENT_VERSION as RAW_NOISE_VERSION
from .photo import load, resize, write_image, INPUT_VERSION, Photo, sha256
from .scene import analyze
from .assistant import recommend
from .versions import stock_revision
from .stock_lab import VirtualStock
from . import scan as scan_mod

SCHEMA = 'filmcomputer.photo.1'

# This release adds slide profiles and a lens filter without changing the
# old paths. Only explicitly replay-tested pairs can cross the version check.
_REPLAY_COMPATIBILITY = {
    "2f24cc18a9a41275bcab785c4c9a8dec14b45cebed5b66e697ded0a3775bdeec": "63f67cc2aef5248e8701a516a39d29b3a5df2051f9617d6a968a8c8593a86622",
    "0fe91f2efb522bbcf4bf29621388a33499354909a7bbab2f41b3bb8e9495d5b7": "8ed6107ec9a308ea7dc00d86dda57b49064fe73b9a4a39e031d0226f11bbcef1",
    "b75b3e82b4515c976ad6a569d048b0eeb767bf25ad361d4b11f2b61b4bc80566": "e76ac7a0ecd93fcfe1733b8cf3a766633177babe35652cda63b6255053b9974c",
    "bf8118b415d8cc8cf0be5318514041425679e39a0b0b23883c816763ea5f2592": "39512040b571e846d7cad7e94ad90bed561db547fdcc99b0162ead601e2a4baf",
    "a72323b5c393d323d1f0aedcaa9634fdd92654615b0c060bac2dedd17233ec04": "98a2fd5bed5072c902e82f83b539ef50a0731c231f57a432e7cac8103e2d7640",
    "f8e42a1570c91924e8e8829186261a21a1eb6608ce0f61559b79e5298919a541": "311a7cb5d555a860347f144f14a9f99f2cab9282553d6be8f565e6b6261e742e",
    "ae9efaafb294d85e8afd8fbb6f0dd24154c41ba484421bc1cca0dcae88af4fbe": "83a1c5e35bbc49854505c68e69bc06f8ed9dee298b63b923bd56943e8966d62b",
    "3e8528bcc1e3f83c2daeafd4ebadd93a861e233d9be5bab56123149e4015da7d": "4f5cc8b79d469014f63c566eecefb3f9159d270c82d9d5a225a50226585c2dad"
}

def matching_renderer(saved, current, settings):
    return (saved==current or
            (not settings.filtered and settings.stock in MATERIALS and
             _REPLAY_COMPATIBILITY.get(saved)==current))

def json_value(val):
    if isinstance(val,np.generic):return val.item()
    raise TypeError(f'Expected JSON data, got {type(val).__name__}')

def freeze(data):
    return json.dumps(data,default=json_value,allow_nan=False,separators=(',',':'),sort_keys=True)

def _check(condition,message):
    if not condition: raise ValueError(message)

@dataclass(frozen=True)
class Finish:
    grain: float = 1.
    halation: float = 1.
    diffusion: float = 1.
    gate_mm: float = 36.
    seed: int = 137

    def __post_init__(self):
        _check(all(0<=v<=2 for v in (self.grain,self.halation,self.diffusion)), 'Effects must lie between 0 and 2')
        _check(8<=self.gate_mm<=200,'Film long edge must be between 8 and 200 mm')
        _check(type(self.seed) is int and 0<=self.seed<2**32,'Invalid development seed')

PLAIN = Finish(0,0,0)

@dataclass(frozen=True)
class Settings:
    material: str='negative'
    assist: bool=True
    intent: str='auto'
    subject: tuple|None=None
    manual: Controls=Controls()
    locks: tuple=()
    finish: Finish=Finish()
    slide_stock: str='ektachrome100'
    negative_stock: str='portra400'
    instant_stock: str='fp100c'
    filter_81c: bool=False
    virtual: VirtualStock|None=None
    stock_grain: bool=False
    area_grain: bool=True
    wide_tiff: bool=True
    crop: tuple | None=None
    geometry: framing.CropGeometry | None=None
    lens_filter: str | None=None
    one_light: bool=False
    paper: str | None=None
    # An omitted view always means the original clear-film white. New
    # editors and the CLI explicitly select Lightbox for fresh slides.
    slide_view: str=slide_view.LAB_SCAN
    # Applied at RAW decode, independently of Lab Tech's film controls.
    auto_exposure: bool=False
    raw_exposure: str='camera'
    raw_profile_version: int=camera_exposure.CURRENT_VERSION
    stock_variant: str | None=None
    highlight_recovery: bool | None=None
    asymmetric_dir: bool | None=None
    two_pop_grain: bool | None=None
    bayer_chroma_clean: bool | None=None
    chemical_acutance: bool=False
    lens_glass: str | None=None
    dev_process: str | None=None
    scene_light: str | None=None
    output_space: str | None=None
    enlarger_burn: enlarger_burn.EnlargerBurn | None=None
    scan: scan_mod.ScanFinish | None=None
    bw_stock: str='acros100'
    bw_filter: str | None=None
    bw_grade: float | None=None
    bw_tone: str | None=None
    bw_split_soft: float | None=None
    bw_split_hard: float | None=None
    raw_bradford: bool=True
    lens_shading: float=0.0
    # Input setting for new RAWs. The older bayer_chroma_clean field belongs
    # to the negative stock revision and must keep its original hash semantics.
    raw_chroma_clean: bool=True
    raw_noise_version: int=RAW_NOISE_VERSION

    @property
    def active_scan(self):
        if self.scan is None or self.scan.is_identity:
            return None
        return self.scan if scan_mod.supports_scan(self.material, self.slide_view) else None

    @property
    def scan_output(self):
        eff_paper = catalog.effective_paper(self.stock, self.paper) if self.material == 'negative' else ''
        return scan_mod.output_id(self.material, self.slide_view, eff_paper)

    @property
    def lightbox(self):
        return self.material == 'reversal' and self.slide_view == slide_view.LIGHTBOX

    @property
    def active_filter(self):
        if self.material in ('neutral', 'natural'):
            return None
        return '81C' if self.filter_81c else self.lens_filter

    @property
    def extra_filter(self):
        # 81C on reversal stays on its original path and retains its recipe identity.
        if self.material == 'reversal':
            return self.lens_filter
        return self.active_filter

    @property
    def active_paper(self):
        return catalog.override_paper(self.stock, self.paper) if self.material == 'negative' else None

    @property
    def use_one_light(self):
        return self.one_light and catalog.has_one_light_enlarger(self.stock)

    @property
    def use_highlight_recovery(self):
        return (bool(self.highlight_recovery) and self.stock_variant is None
                and self.area_grain and not self.use_stock_grain
                and partial_highlight.supports_stock(self.stock))

    @property
    def use_asymmetric_dir(self):
        return (bool(self.asymmetric_dir) and self.stock_variant is None
                and self.area_grain and not self.use_stock_grain
                and negative_fidelity.supports_stock(self.stock))

    @property
    def use_two_pop_grain(self):
        return (bool(self.two_pop_grain) and self.stock_variant is None
                and self.area_grain and not self.use_stock_grain
                and negative_fidelity.supports_stock(self.stock))

    @property
    def use_bayer_chroma_clean(self):
        return (bool(self.bayer_chroma_clean) and self.stock_variant is None
                and self.area_grain and not self.use_stock_grain
                and bayer_chroma_clean.supports_stock(self.stock))

    @property
    def raw_noise_mode(self):
        # Old negative-only flags never select the new input transform.
        return self.raw_noise_version if self.raw_chroma_clean else int(self.use_bayer_chroma_clean)

    @property
    def use_raw_chroma_clean(self):
        return self.raw_noise_mode != 0

    @property
    def use_optical_lab(self):
        return (self.stock not in ('neutral', 'natural') and optical_lab.is_active(
            chemical_acutance=self.chemical_acutance,
            lens_glass=self.lens_glass,
            dev_process=self.dev_process,
            scene_light=self.scene_light,
        )) or display_output.normalize_space(self.output_space) is not None or (
            self.material in ('negative', 'bw') and self.enlarger_burn is not None and self.enlarger_burn.is_active
        ) or self.material == 'bw'

    def renderer_for(self, scene_wb=None):
        return self._output_model(self.base_renderer, scene_wb)

    def implementation_for(self, scene_wb=None):
        return self._output_model(self.base_implementation, scene_wb)

    def _output_model(self, base, scene_wb):
        base = filters.model(base, self.extra_filter)
        base = catalog.balance_model(base, self.stock, one_light=self.one_light, scene_wb=scene_wb)
        base = catalog.paper_model(base, self.stock, self.active_paper)
        if self.lightbox:
            base = slide_view.model(base, self.slide_view)
        if self.use_optical_lab:
            base = optical_lab.model(
                base,
                chemical_acutance=self.chemical_acutance,
                lens_glass=self.lens_glass,
                dev_process=self.dev_process,
                scene_light=self.scene_light,
            )
            base = display_output.model(base, self.output_space)
            if self.material in ('negative', 'bw'):
                base = enlarger_burn.model(base, self.enlarger_burn)
            if self.material == 'bw':
                base = bw_stocks.model(base, bw_filter=self.bw_filter, bw_grade=self.bw_grade, bw_tone=self.bw_tone,
                                       bw_split_soft=self.bw_split_soft, bw_split_hard=self.bw_split_hard)
        return base

    @property
    def use_area_grain(self):
        return (self.area_grain or self.use_stock_grain or catalog.is_custom(self.stock)) and self.stock not in ('neutral', 'natural')

    @property
    def use_stock_grain(self):
        return self.stock_grain and self.stock not in ('neutral', 'natural') and self.virtual is None and not catalog.is_custom(self.stock)

    @property
    def grain_renderer(self):
        from . import grain_sampling, grain_v2
        return grain_v2 if self.use_stock_grain else grain_sampling

    @property
    def implementation(self):
        return self.implementation_for(None)

    @property
    def highlight_variant(self):
        if not self.stock_variant:
            return None
        from . import variants
        return self.stock_variant if variants.is_highlight_recovery(self.stock_variant) else None

    @property
    def independent_variant(self):
        if not self.stock_variant:
            return None
        from . import variants
        return None if variants.is_highlight_recovery(self.stock_variant) else self.stock_variant

    @property
    def base_implementation(self):
        if self.material == 'bw':
            return bw_stocks.fingerprint(self.stock, accelerated=True)
        if self.material == 'natural':
            return natural.fingerprint('natural_standard')
        if self.stock_variant:
            from . import variants
            return variants.accelerated_hash(self.stock_variant)
        if catalog.is_custom(self.stock):
            base = catalog.fingerprint(self.stock, accelerated=True)
        elif self.use_area_grain:
            base = self.grain_renderer.fingerprint(self.stock, accelerated=True)
        else:
            from . import fast
            base = fast.fingerprint(self.stock)
        return negative_fidelity.model(
            base,
            asymmetric_dir=self.use_asymmetric_dir,
            two_pop_grain=self.use_two_pop_grain,
            highlight_recovery=self.use_highlight_recovery,
            bayer_chroma_clean=self.use_bayer_chroma_clean,
            accelerated=True,
        )

    @property
    def renderer(self):
        return self.renderer_for(None)

    @property
    def base_renderer(self):
        if self.material == 'bw':
            return bw_stocks.fingerprint(self.stock, accelerated=False)
        if self.material == 'natural':
            return natural.fingerprint('natural_standard')
        if self.stock_variant:
            from . import variants
            return variants.resolve(self.stock_variant)[1]
        if self.virtual:
            if not self.use_area_grain:
                return self.virtual.fingerprint
            import hashlib
            grain_id = catalog.fingerprint(self.stock) if catalog.is_custom(self.stock) else self.grain_renderer.fingerprint(self.stock)
            grain_id = negative_fidelity.model(
                grain_id,
                asymmetric_dir=self.use_asymmetric_dir,
                two_pop_grain=self.use_two_pop_grain,
                highlight_recovery=self.use_highlight_recovery,
                bayer_chroma_clean=self.use_bayer_chroma_clean,
                accelerated=False,
            )
            return hashlib.sha256((self.virtual.fingerprint+grain_id).encode()).hexdigest()
        if catalog.is_custom(self.stock):
            base = catalog.fingerprint(self.stock)
        elif self.use_area_grain:
            base = self.grain_renderer.fingerprint(self.stock)
        else:
            base = material.fingerprint(self.stock)
        return negative_fidelity.model(
            base,
            asymmetric_dir=self.use_asymmetric_dir,
            two_pop_grain=self.use_two_pop_grain,
            highlight_recovery=self.use_highlight_recovery,
            bayer_chroma_clean=self.use_bayer_chroma_clean,
            accelerated=False,
        )

    def revision(self, model, scene_wb=None):
        if self.stock_variant:
            return self.stock_variant
        if self.virtual:
            return f'{self.virtual.revision}-virtual-{model[:12]}'
        if self.lightbox:
            # Lens and grain variants retain distinct exact renderer hashes.
            return stock_revision(self.stock, catalog.slide_view_fingerprint(self.stock))
        timed = not self.one_light and catalog.uses_lab_timing(self.stock) and scene_wb is not None
        return stock_revision(self.stock, self.base_renderer if (self.extra_filter or self.use_one_light or timed or self.active_paper or self.use_optical_lab) else model)

    @property
    def stock(self):
        if self.material=='reversal':
            return SLIDES[self.slide_stock]
        if self.material=='negative':
            return NEGATIVES[self.negative_stock]
        if self.material=='instant':
            return INSTANTS[self.instant_stock]
        if self.material=='bw':
            return self.bw_stock
        return self.material

    @property
    def filtered(self):
        return self.material=='reversal' and (self.filter_81c or self.lens_filter is not None)

    def __post_init__(self):
        _check(self.material in (*FAMILIES, 'bw', 'natural') and self.intent in INTENTS,'Unknown film or intent')
        _check(self.slide_stock in SLIDES and self.negative_stock in NEGATIVES and self.instant_stock in INSTANTS and self.bw_stock in bw_stocks.BW_CODES and type(self.filter_81c) is bool,'Invalid stock or filter')
        _check(type(self.raw_bradford) is bool, 'RAW DNG Bradford must be on or off')
        _check(type(self.raw_chroma_clean) is bool, 'RAW chroma cleanup must be on or off')
        _check(type(self.raw_noise_version) is int and self.raw_noise_version in (1, 2),
               'Unsupported RAW noise reduction version')
        if not self.raw_chroma_clean:
            object.__setattr__(self, 'raw_noise_version', 1)
        _check(type(self.lens_shading) in (int, float) and 0.0 <= float(self.lens_shading) <= 1.0, 'Lens shading must be between 0 and 1')
        object.__setattr__(self, 'lens_shading', float(self.lens_shading))
        _check(self.lens_filter is None or (not self.filter_81c and self.lens_filter in filters.CODES[1:]),
               'Unknown or conflicting lens filter')
        _check(self.paper is None or catalog.valid_paper_code(self.paper), 'Unknown print paper')
        _check(self.slide_view in slide_view.VIEWS, 'Unknown slide view')
        if self.stock_variant is not None:
            from . import variants
            _check(isinstance(self.stock_variant,str) and self.virtual is None
                   and self.area_grain and not self.stock_grain, 'Incompatible stock version')
            vstock, _ = variants.entry(self.stock_variant)
            _check(vstock == self.stock, 'Incompatible stock version')
            variants.resolve(self.stock_variant)
        if self.virtual is not None:
            _check(isinstance(self.virtual,VirtualStock) and self.virtual.parent==self.stock,
                   'The virtual stock belongs to a different film.')
        _check(type(self.wide_tiff) is bool,'Invalid TIFF decoder')
        _check(type(self.one_light) is bool,'One-light balance must be on or off')
        _check(type(self.auto_exposure) is bool,'Auto exposure must be on or off')
        _check(self.raw_exposure in ('camera','linear'),'Unknown RAW exposure mode')
        camera_exposure.validate_version(self.raw_profile_version)
        _check(type(self.area_grain) is bool,'Area grain must be on or off')
        _check(type(self.stock_grain) is bool,'Stock grain must be on or off')
        _check(type(self.chemical_acutance) is bool,'Chemical acutance must be on or off')
        object.__setattr__(self, 'lens_glass', optical_lab.normalize_glass(self.lens_glass))
        object.__setattr__(self, 'dev_process', optical_lab.normalize_dev(self.dev_process))
        object.__setattr__(self, 'scene_light', optical_lab.normalize_light(self.scene_light))
        object.__setattr__(self, 'output_space', display_output.normalize_space(self.output_space))
        object.__setattr__(self, 'bw_filter', bw_stocks.normalize_filter(self.bw_filter) if self.material == 'bw' else None)
        object.__setattr__(self, 'bw_grade', bw_stocks.normalize_grade(self.bw_grade) if self.material == 'bw' else None)
        object.__setattr__(self, 'bw_tone', bw_stocks.normalize_tone(self.bw_tone) if self.material == 'bw' else None)
        if self.material == 'bw':
            s_soft, s_hard = bw_stocks.normalize_split_pair(self.bw_split_soft, self.bw_split_hard)
        else:
            s_soft, s_hard = (None, None)
        object.__setattr__(self, 'bw_split_soft', s_soft)
        object.__setattr__(self, 'bw_split_hard', s_hard)
        parsed_burn = enlarger_burn.EnlargerBurn.parse(self.enlarger_burn)
        object.__setattr__(self, 'enlarger_burn', parsed_burn if self.material in ('negative', 'bw') else None)
        default_fidelity = self.area_grain and not self.use_stock_grain and self.stock_variant is None
        for attr, mod in (
            ('highlight_recovery', partial_highlight),
            ('asymmetric_dir', negative_fidelity),
            ('two_pop_grain', negative_fidelity),
            ('bayer_chroma_clean', bayer_chroma_clean),
        ):
            val = getattr(self, attr)
            if val is None:
                object.__setattr__(self, attr, default_fidelity and mod.supports_stock(self.stock))
            else:
                _check(type(val) is bool, f'{attr} must be on or off')
                if not mod.supports_stock(self.stock) or not default_fidelity:
                    object.__setattr__(self, attr, False)
        _check(type(self.assist) is bool,'Assistance must be on or off')
        _check(not set(self.locks)-set(FIELDS),'Unknown control lock')
        _check(all(abs(x)<=limit for x,limit in zip(self.manual.vector(),(6,4,2,2))),'Control outside adjustment range')
        if self.crop is not None:
            _check(len(self.crop)==4 and all(type(v) in (float,int) for v in self.crop),'Invalid crop')
            x,y,w,h=self.crop
            _check(0<=x<x+w<=1.0000001 and 0<=y<y+h<=1.0000001,'Invalid crop')
        if self.geometry is not None:
            _check(isinstance(self.geometry, framing.CropGeometry),'Invalid crop geometry')
            if self.geometry.is_identity:
                object.__setattr__(self, 'geometry', None)
        if self.subject is not None:
            x,y,w,h=self.subject
            _check(0<=x<x+w<=1.0000001 and 0<=y<y+h<=1.0000001,'Select part of the photograph')
        _check(self.scan is None or isinstance(self.scan, scan_mod.ScanFinish), 'Invalid scan finish')

    @classmethod
    def for_source(cls, settings, is_raw):
        # A new request inherits today's RAW default. An explicit old switch
        # without a version predates adaptive denoising, including in recipes.
        defaults = {'assist': not is_raw, 'raw_bradford': is_raw}
        if 'raw_chroma_clean' not in settings:
            defaults.update(raw_chroma_clean=is_raw, raw_noise_version=RAW_NOISE_VERSION)
        return cls.parse({**defaults, **settings})

    @classmethod
    def parse(cls,data):
        src=dict(data)
        if 'raw_chroma_clean' in src:
            src.setdefault('raw_noise_version', 1)
        if src.get('virtual') is not None:src['virtual']=VirtualStock(**src['virtual'])
        if 'manual' in src:src['manual']=Controls(**src['manual'])
        if 'finish' in src:src['finish']=Finish(**src['finish'])
        if src.get('scan') is not None and not isinstance(src['scan'], scan_mod.ScanFinish):
            src['scan']=scan_mod.ScanFinish.parse_flat(src['scan'])
        if 'geometry' in src:
            src['geometry']=framing.CropGeometry.parse(src['geometry'])
        if 'enlarger_burn' in src:
            src['enlarger_burn']=enlarger_burn.EnlargerBurn.parse(src['enlarger_burn'])
        for k in ('subject','locks','crop'):
            if src.get(k) is not None:src[k]=tuple(src[k])
        return cls(**src)

    @property
    def active_manual(self):
        return self.manual if self.material in ('negative', 'bw') else replace(self.manual,print_ev=0.)

@dataclass(frozen=True)
class Recipe:
    source: str
    model: str
    anchor: float
    settings: Settings
    suggested: Controls
    evidence: str
    scene_wb: tuple | None = None

    @property
    def final(self):
        return self.settings.active_manual+self.suggested

    def matches_profile(self, photo):
        # A tone curve and Linear RAW can both have a zero anchor.
        info = photo.info
        if info.get('highlight_variant') != self.settings.highlight_variant:
            return False
        if 'raw_profile_version' not in info:
            return True
        cfg = self.settings
        if partial_highlight.supports_stock(cfg.stock) and bool(info.get('highlight_recovery')) != cfg.use_highlight_recovery:
            return False
        if bayer_chroma_clean.mode_from_info(info) != cfg.raw_noise_mode:
            return False
        if bool(info.get('raw_bradford', False)) != bool(cfg.raw_bradford):
            return False
        if abs(float(info.get('lens_shading', 0.0)) - float(cfg.lens_shading)) > 1e-4:
            return False
        camera = cfg.raw_exposure == 'camera' and not cfg.auto_exposure
        decoded = info.get('raw_exposure') == 'camera' and not info.get('auto_exposure')
        return camera == decoded and (not camera or cfg.raw_profile_version == info['raw_profile_version'])

    def as_dict(self):
        settings=asdict(self.settings)
        if self.settings.stock_variant is None:settings.pop('stock_variant')
        if not self.settings.use_highlight_recovery:settings.pop('highlight_recovery')
        if not self.settings.use_asymmetric_dir:settings.pop('asymmetric_dir')
        if not self.settings.use_two_pop_grain:settings.pop('two_pop_grain')
        if not self.settings.use_bayer_chroma_clean:settings.pop('bayer_chroma_clean')
        if not self.settings.raw_chroma_clean:settings.pop('raw_chroma_clean')
        if self.settings.raw_noise_version == 1:settings.pop('raw_noise_version')
        if not self.settings.chemical_acutance:settings.pop('chemical_acutance')
        if self.settings.lens_glass is None:settings.pop('lens_glass')
        if self.settings.dev_process is None:settings.pop('dev_process')
        if self.settings.scene_light is None:settings.pop('scene_light')
        if self.settings.output_space is None:settings.pop('output_space')
        if self.settings.enlarger_burn is None or not self.settings.enlarger_burn.is_active:
            settings.pop('enlarger_burn', None)
        else:
            settings['enlarger_burn'] = self.settings.enlarger_burn.canonical_dict()
        if not self.settings.lightbox:settings.pop('slide_view')
        if self.settings.lens_filter is None:settings.pop('lens_filter')
        if not self.settings.one_light:settings.pop('one_light')
        if self.settings.paper is None or self.settings.active_paper is None:settings.pop('paper')
        if self.settings.negative_stock=='portra400':settings.pop('negative_stock')
        if self.settings.instant_stock=='fp100c':settings.pop('instant_stock')
        if self.settings.material != 'bw' or self.settings.bw_stock == 'acros100': settings.pop('bw_stock', None)
        if self.settings.bw_filter is None: settings.pop('bw_filter', None)
        if self.settings.bw_grade is None: settings.pop('bw_grade', None)
        if self.settings.bw_tone is None: settings.pop('bw_tone', None)
        if self.settings.bw_split_soft is None: settings.pop('bw_split_soft', None)
        if self.settings.bw_split_hard is None: settings.pop('bw_split_hard', None)
        if not self.settings.raw_bradford: settings.pop('raw_bradford', None)
        if self.settings.lens_shading <= 0.0: settings.pop('lens_shading', None)
        if self.settings.crop is None:settings.pop('crop')
        if self.settings.geometry is None:settings.pop('geometry')
        if not self.settings.stock_grain:settings.pop('stock_grain')
        if self.settings.virtual is None:settings.pop('virtual')
        settings.pop('scan', None)
        active_scan = self.settings.active_scan
        out=dict(schema=scan_mod.SCHEMA_V2 if active_scan is not None else SCHEMA,
                 source_sha256=self.source,renderer_sha256=self.model,
                 stock_revision=self.settings.revision(self.model,self.scene_wb),
                 input_version=INPUT_VERSION,anchor_ev=self.anchor,
                 settings=settings,suggested=self.suggested.as_dict(),
                 resolved=self.final.as_dict(),evidence=json.loads(self.evidence))
        if self.scene_wb is not None:
            out['scene_wb']=list(self.scene_wb)
        if active_scan is not None:
            out['scan']=active_scan.as_recipe_block(self.settings.scan_output)
        return out

    @classmethod
    def parse(cls,d):
        _check(d.get('schema') in (SCHEMA, scan_mod.SCHEMA_V2) and d.get('input_version')==INPUT_VERSION,
               'Unsupported recipe version')
        if d['schema'] == SCHEMA:
            _check('scan' not in d, 'Scan finish requires filmcomputer.photo.2')
        # Fresh settings default to area sampling. Before that change only
        # the opt-in calibration used it. Preserve the original recipe path.
        saved=d['settings']
        # Before the switch, RAWs were always metered, even with Lab Tech off.
        # Recipes saved before cinestill800t-v6 omit highlight_recovery -> False.
        cfg=Settings.parse({'wide_tiff':False,'auto_exposure':True,'raw_exposure':'linear','raw_profile_version':1,
                            'highlight_recovery':False,'asymmetric_dir':False,'two_pop_grain':False,'bayer_chroma_clean':False,
                            'raw_chroma_clean':False,'raw_bradford':False,
                            'area_grain':saved.get('stock_grain',False) and not saved.get('virtual'),**saved})
        if d['schema'] == scan_mod.SCHEMA_V2:
            _check(scan_mod.supports_scan(cfg.material, cfg.slide_view),
                   'Scan finish is not supported for this material or viewing mode')
            parsed_scan = scan_mod.ScanFinish.parse_recipe_block(d.get('scan'), cfg.scan_output)
            cfg = replace(cfg, scan=parsed_scan)
        anchor=d['anchor_ev']
        camera = cfg.raw_exposure=='camera' and not cfg.auto_exposure
        # Native iPad recipes are checked against the original at load time.
        # Mac recipes also include the exact decoded anchor in their evidence.
        recorded = d.get('evidence',{}).get('input',{}).get('anchor_ev',anchor)
        _check(type(anchor) in (float,int) and -8<=anchor<=8 and
               (cfg.auto_exposure or (camera and recorded==anchor) or (not camera and anchor==0)),
               'Invalid input anchor')
        scene_wb=balance.canonical_wb(d.get('scene_wb')) if d.get('scene_wb') is not None else None
        suggestion=Controls(**d['suggested'])
        _check(not any(suggestion.as_dict()[k] for k in cfg.locks),'The recipe changes a locked control')
        _check(cfg.assist or suggestion==Controls(),'A manual recipe cannot contain automated adjustments')
        _check(cfg.material in ('negative', 'bw') or suggestion.print_ev==0,'Positive media have no paper')
        _check(all(abs(x)<=m for x,m in zip(suggestion.vector(),(1.01,.5,.13,.10))),'Unsafe recommendation')
        r=cls(d['source_sha256'],d['renderer_sha256'],anchor,cfg,suggestion,freeze(d['evidence']),scene_wb)
        _check(d['resolved']==r.final.as_dict(),'Inconsistent recipe')
        current=cfg.renderer_for(scene_wb)
        required=d.get('stock_revision')
        _check(isinstance(r.model,str) and matching_renderer(r.model,current,cfg),
               f'This recipe requires a different material version ({required or str(r.model)[:12]})')
        if 'stock_revision' in d:
            _check(required==cfg.revision(current,scene_wb),'Stock revision does not match this material')
        return replace(r,model=current)

    def render(self,photo: Photo,edge=None,*,accelerated=False):
        from .framing import frame
        return frame(self.full_frame(photo,edge,accelerated=accelerated),self.settings.crop,self.settings.geometry)

    def full_frame(self,photo,edge=None,*,accelerated=False):
        _check(photo.digest==self.source,'Recipe belongs to another original')
        _check(photo.anchor==self.anchor,'Input meter differs from this recipe')
        _check(self.matches_profile(photo),'Input profile differs from this recipe')
        _check(self.settings.renderer_for(self.scene_wb)==self.model,'Material changed since resolution')
        if self.settings.active_scan is not None:
            from . import scan_render
            return scan_render.render_full_frame(photo,self,edge,accelerated=accelerated)
        rgb=photo.rgb if edge is None else resize(photo.rgb,edge)
        if self.settings.material == 'natural':
            return natural.render(rgb, self.final, profile='natural_standard', output_space=self.settings.output_space)
        if self.settings.independent_variant:
            from . import variants
            return variants.render(rgb,self)
        timed = self.scene_wb is not None and not self.settings.one_light and catalog.uses_lab_timing(self.settings.stock)
        custom = self.settings.extra_filter or self.settings.use_one_light or timed or self.settings.active_paper or self.settings.lightbox
        if self.settings.use_optical_lab or drum_scan.is_drum_scan(self.settings.active_paper):
            from .detail import native_crop
            return native_crop(replace(photo,rgb=rgb),self,0,0,rgb.shape[1],rgb.shape[0])
        if self.settings.virtual or custom or self.settings.use_asymmetric_dir or self.settings.use_two_pop_grain:
            if accelerated and not self.settings.virtual:
                from . import preview
                return preview.cpu(rgb, self.settings, preview.prepare(self), lambda: None)
            from .detail import native_crop
            return native_crop(replace(photo,rgb=rgb),self,0,0,rgb.shape[1],rgb.shape[0])
        if catalog.is_custom(self.settings.stock):
            if accelerated:
                return catalog.accelerated(rgb, self)
            from .detail import native_crop
            return native_crop(replace(photo,rgb=rgb),self,0,0,rgb.shape[1],rgb.shape[0])
        if self.settings.use_area_grain and self.settings.finish.grain:
            if accelerated:
                return self.settings.grain_renderer.accelerated(rgb,self)
            from .detail import native_crop
            return native_crop(replace(photo,rgb=rgb),self,0,0,rgb.shape[1],rgb.shape[0])
        if accelerated:
            from .fast import render as display
        else:
            display=material.render
        return display(rgb,self.settings.stock,self.final,filter_81c=self.settings.filtered,**asdict(self.settings.finish))

class Darkroom:
    def __init__(self,photo):
        self.photo=photo
        scene=lru_cache(maxsize=5)(lambda roi:analyze(photo.rgb,subject=roi))
        self.scene=scene
        def meter(roi,material_name,intent,locks,one_light=False,scene_wb=None,paper=None,asymmetric_dir=False):
            # Manual corrections remain independent offsets. Locked values are included
            # in the assisted forward pass, all unlocked offsets are applied afterward.
            base=Controls(**dict(locks))
            return recommend(scene(roi),material_name,intent=intent,base=base,locks=tuple(k for k,_ in locks),
                             one_light=one_light,scene_wb=scene_wb,paper=paper,asymmetric_dir=asymmetric_dir)
        self._meter=lru_cache(maxsize=48)(meter)

    def resolve(self,settings=None):
        if settings is None:
            settings=Settings(assist=self.photo.info.get('latitude')!='raw')
        if self.photo.info.get('latitude')=='raw':
            # The decoded pixels are authoritative for direct callers. A fixed
            # camera baseline can be nonzero without Auto having run.
            info=self.photo.info
            automatic=bool(info.get('auto_exposure', self.photo.anchor or settings.auto_exposure))
            hr=bool(info.get('highlight_recovery', False)) if partial_highlight.supports_stock(settings.stock) else settings.highlight_recovery
            noise_mode=bayer_chroma_clean.mode_from_info(info)
            clean=bool(noise_mode)
            rb=bool(info.get('raw_bradford', False))
            ls=float(info.get('lens_shading', 0.0))
            settings=replace(settings,raw_exposure=info.get('raw_exposure',settings.raw_exposure),
                             raw_profile_version=info.get('raw_profile_version',settings.raw_profile_version),
                             auto_exposure=automatic,highlight_recovery=hr,
                             bayer_chroma_clean=clean and settings.use_bayer_chroma_clean,
                             raw_chroma_clean=clean and (noise_mode > 1 or settings.raw_chroma_clean or not settings.use_bayer_chroma_clean),
                             raw_noise_version=noise_mode or 1,
                             raw_bradford=rb,lens_shading=ls)
        elif settings.raw_chroma_clean or settings.raw_bradford:
            settings=replace(settings,raw_chroma_clean=False,raw_bradford=False)
        # Meter the selected stock before any intentional lens filter.
        # Keep the identical recommendation across a filter A/B.
        if settings.one_light and self.photo.info.get('latitude')!='raw':
            raise ValueError('One-light mode requires a RAW photograph')
        if settings.highlight_variant:
            if self.photo.info.get('latitude')!='raw':
                raise ValueError('15D highlight recovery requires a RAW photograph')
            if self.photo.info.get('highlight_variant')!=settings.highlight_variant:
                raise ValueError('Source photograph was not decoded with this highlight recovery version')
        name=settings.stock
        wb=None
        if (not settings.one_light and catalog.uses_lab_timing(name)
                and self.photo.info.get('latitude')=='raw'
                and self.photo.info.get('daylight_gate')
                and self.photo.info.get('scene_wb') is not None):
            wb=balance.canonical_wb(self.photo.info['scene_wb'])
        locks=tuple((k,v) for k,v in settings.active_manual.as_dict().items() if k in settings.locks)
        delta=Controls()
        if settings.assist and settings.material != 'natural':
            rec=self._meter(settings.subject,name,settings.intent,locks,settings.one_light,wb,settings.active_paper,settings.use_asymmetric_dir)
            decision=rec.as_dict()
            delta=rec.delta
            if self.photo.info['latitude']=='display-limited' and any(
                    abs(x)>bound for x,bound in zip(delta.vector(),(.33,.20,.07,.06))):
                # Reject the full proposal. Clipping elements would change its evaluated color.
                delta=Controls()
                decision.update(status='abstain',abstained=True,delta=delta.as_dict(),
                                reason='The rendered source has limited highlight latitude.')
            analysis=self.scene(settings.subject).summary()
        else:
            decision=dict(status='manual',reason='Only your settings are active.',delta=delta.as_dict())
            analysis=None
        evidence=freeze(dict(scene=analysis,decision=decision,input=self.photo.summary()))
        return Recipe(self.photo.digest,settings.renderer_for(wb),self.photo.anchor,settings,delta,evidence,wb)

    def comparisons(self,cfg):
        for label,film,assist in (('A','natural',False),('B',cfg.material,False),
                                  ('C','natural',True),('D',cfg.material,True)):
            yield label,self.resolve(replace(cfg,material=film,assist=assist,
                                             stock_variant=cfg.stock_variant if film!='natural' else None,
                                             virtual=cfg.virtual if film!='natural' else None))

def export(recipe, photo, path, *, edge=0, output_edge=0, jpeg_quality=96, preserve_metadata=True,
           replace_output=False, accelerated=False, sidecar=True):
    """Stage both files locally. Default to no overwrite and always protect the source."""
    dest=Path(path).expanduser().absolute()
    side=dest.with_name(dest.name+'.film.json')
    _check(dest.suffix.lower() in ('.png','.jpg','.jpeg','.tiff','.tif'),'Select PNG, JPEG or TIFF')
    _check(type(output_edge) is int and 0<=output_edge<=20000,'Invalid output long edge')
    _check(type(jpeg_quality) is int and 60<=jpeg_quality<=100,'JPEG quality must be between 60 and 100')
    for target in ((dest,side) if sidecar else (dest,)):
        _check(target.resolve()!=photo.path.resolve(),'Choose a destination separate from the original')
        if target.exists() and not replace_output:raise FileExistsError(f'{target.name} already exists')
        if target.exists() and (target.is_symlink() or not target.is_file() or target.samefile(photo.path)):
            raise ValueError('Destination must be a separate file')
    if sha256(photo.path)!=recipe.source: raise ValueError('Original changed since editing')
    is_raw=photo.info.get('latitude')=='raw'
    if ((photo.info['native_width']>0 and max(photo.rgb.shape[:2])!=min(
            edge or math.inf,max(photo.info['native_width'],photo.info['native_height'])))
            or photo.info.get('highlight_variant')!=recipe.settings.highlight_variant
            or (is_raw and partial_highlight.supports_stock(recipe.settings.stock)
                and bool(photo.info.get('highlight_recovery'))!=recipe.settings.use_highlight_recovery)
            or (is_raw and bayer_chroma_clean.mode_from_info(photo.info)!=recipe.settings.raw_noise_mode)
            or (is_raw and (bool(photo.info.get('raw_bradford', False))!=bool(recipe.settings.raw_bradford)
                            or abs(float(photo.info.get('lens_shading', 0.0))-float(recipe.settings.lens_shading))>1e-4))):
        photo=load(photo.path,edge=edge,anchor=recipe.anchor,expected=recipe.source,wide_tiff=recipe.settings.wide_tiff,
                   raw_exposure=recipe.settings.raw_exposure,auto_exposure=recipe.settings.auto_exposure,
                   raw_profile_version=recipe.settings.raw_profile_version,
                   one_light=recipe.settings.one_light,daylight_gate=recipe.settings.one_light or recipe.scene_wb is not None,
                   highlight_variant=recipe.settings.highlight_variant,
                   highlight_recovery=recipe.settings.use_highlight_recovery,
                   raw_noise_version=recipe.settings.raw_noise_mode,
                   raw_bradford=recipe.settings.raw_bradford,
                   lens_shading_strength=recipe.settings.lens_shading)
    implementation=recipe.model
    if accelerated and recipe.settings.virtual:
        raise ValueError('Use a reference export for a Stock Lab variation.')
    if accelerated:
        implementation=recipe.settings.implementation_for(recipe.scene_wb)
    out=recipe.render(photo,edge=edge or None,accelerated=accelerated)
    if output_edge>0 and max(out.shape[:2])>output_edge:
        out=resize(out,output_edge)
    dest.parent.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as d:
        staged=Path(d)/dest.name
        metadata=Path(d)/side.name
        out_cs = recipe.settings.output_space or 'srgb'
        write_image(staged,out,source_path=photo.path,quality=jpeg_quality,preserve_metadata=preserve_metadata,color_space=out_cs)
        data=recipe.as_dict()
        space_name = 'sRGB'
        if out_cs == 'display_p3': space_name = 'Display P3'
        elif out_cs in ('edr_2_5', 'edr_4_0'):
            space_name = 'Display P3' if dest.suffix.lower() in ('.jpg','.jpeg') else 'Rec.2100 PQ'
        export_meta=dict(width=out.shape[1],height=out.shape[0],space=space_name,
                         sha256=sha256(staged),edge=edge,accelerated=accelerated,
                         implementation_sha256=implementation)
        if output_edge>0:
            export_meta['output_edge']=output_edge
        if dest.suffix.lower() in ('.jpg','.jpeg') and jpeg_quality!=96:
            export_meta['jpeg_quality']=jpeg_quality
        if not preserve_metadata:
            export_meta['preserve_metadata']=False
        data['export']=export_meta
        outputs=[(dest,staged)]
        if sidecar:
            metadata.write_text(json.dumps(data,indent=2,allow_nan=False)+'\n')
            outputs.insert(0,(side,metadata))
        # If either install fails, restore any existing pair.
        backups=[]; installed=[]
        try:
            for target,src in outputs:
                if target.exists():
                    if not replace_output:raise FileExistsError(str(target))
                    backup=Path(d)/('previous-'+target.name)
                    os.replace(target,backup)
                    backups.append((target,backup))
                os.link(src,target)
                installed.append(target)
        except Exception:
            for target in installed:target.unlink(missing_ok=True)
            for target,backup in backups:os.replace(backup,target)
            raise
    return data['export']
