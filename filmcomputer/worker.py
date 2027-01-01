"""Private, local, newline-delimited JSON channel between the desktop window and the renderer."""
from collections import OrderedDict
from dataclasses import dataclass, field, replace
from contextlib import closing
from threading import Lock
import json
import os
import subprocess
from pathlib import Path
import sys
import tempfile
import time
import traceback

import numpy as np
from .darkroom import Darkroom,Recipe,Settings,export,freeze
from .detail import native_crop
from .framing import bounds, camera_metadata, frame as framed, source_bounds_for_region, transform_region
from .preview_jobs import PreviewJobs
from . import camera_exposure, catalog, preview as renderer, scan as scan_mod, scan_render, scan_tools
from .strips import exposure_choices, scale_choices, warning
from .photo import RAWS,Photo,load,write_image,resize
from . import stock_lab

@dataclass
class NativeSource:
    # Independent preview jobs for the same sample share one lazy RAW decode.
    # A new photograph gets its own lock and buffer.
    photo: Photo | None = None
    lock: Lock = field(default_factory=Lock)
    exposure: renderer.ExposureCache = field(default_factory=renderer.ExposureCache)


@dataclass
class _OpenedPhoto:
    room: Darkroom
    native: NativeSource
    sizes: dict = field(default_factory=dict)


class Workspace:
    def __init__(self,root):
        self.root=Path(root)
        self.key=None
        self.room=None
        self.last=None
        self._native=NativeSource()
        self.preview_accelerated=True
        self.sizes={}
        self._cache=OrderedDict()
        self._cache_lock=Lock()
        try:
            ram=os.sysconf('SC_PHYS_PAGES')*os.sysconf('SC_PAGE_SIZE')
        except (AttributeError,ValueError,OSError):
            ram=0
        self._native_budget=min(1536<<20,ram//16) if ram else (256<<20)

    @property
    def full(self):
        return self._native.photo

    @staticmethod
    def _sample_or_decode(p,wide_tiff,with_native=True,daylight_gate=False,auto_exposure=False,raw_exposure='camera',
                          raw_profile_version=camera_exposure.CURRENT_VERSION,highlight_variant=None,
                          highlight_recovery=False,raw_noise_mode=0,raw_bradford=True,lens_shading=0.0):
        # Only the publicly credited included sample can use a disk preview.
        # User photos stay in memory except for the temporary display surfaces.
        from .photo import sha256
        if (auto_exposure and not daylight_gate and not highlight_variant and not highlight_recovery
                and not raw_noise_mode and lens_shading <= 0.0
                and p.name=='p02.raf' and p.parent.name=='FilmComputerPublicRAWs'):
            from research.library import HOME, cached
            path=HOME/'.work/cache/sources.json'
            if path.is_file():
                entry=json.loads(path.read_text())['p02']
                if Path(entry['path']).resolve()==p and entry['sha256']==sha256(p):
                    sample=cached(entry,1440)
                    # The pixels are metered in either mode. The saved choice
                    # determines what to restore when Auto is turned off.
                    extra = {'auto_exposure':True,'raw_profile_version':raw_profile_version,'raw_exposure':raw_exposure}
                    if raw_bradford: extra['raw_bradford'] = True
                    return replace(sample,info={**sample.info,**extra}),None
        decoded=load(p,with_native=with_native,wide_tiff=wide_tiff,
                     raw_profile_version=raw_profile_version,
                     daylight_gate=daylight_gate,auto_exposure=auto_exposure,raw_exposure=raw_exposure,
                     highlight_variant=highlight_variant,highlight_recovery=highlight_recovery,
                     raw_noise_version=raw_noise_mode,
                     raw_bradford=raw_bradford,lens_shading_strength=lens_shading)
        return decoded if with_native else (decoded,None)

    @staticmethod
    def _drop_native(item):
        item.native.photo=None
        item.native.exposure.entry=None

    def _trim_native(self):
        total=0
        for item in reversed(self._cache.values()):
            photo=item.native.photo
            if photo is None:
                item.native.exposure.entry=None
            elif photo is not item.room.photo:
                nbytes=photo.rgb.nbytes
                if total+nbytes>self._native_budget:
                    self._drop_native(item)
                else:
                    total+=nbytes

    def _evict_other_natives(self,keep_key=None):
        with self._cache_lock:
            for k,item in self._cache.items():
                if k!=keep_key and item.native.photo is not item.room.photo:
                    self._drop_native(item)
        if keep_key is None or self.key!=keep_key:
            from . import metal
            metal.trim()

    def _open(self,source,wide_tiff=True,*,with_native=True,daylight_gate=False,auto_exposure=False,raw_exposure='camera',
              raw_profile_version=camera_exposure.CURRENT_VERSION,highlight_variant=None,highlight_recovery=False,
              raw_noise_mode=0,raw_bradford=True,lens_shading=0.0):
        p=Path(source).expanduser().resolve(strict=True)
        stat=p.stat()
        is_raw=p.suffix.lower()[1:] in RAWS
        tiff_flag=bool(wide_tiff) and p.suffix.lower() in ('.tif','.tiff')
        raw_flag=bool(daylight_gate) and is_raw
        hl_flag=highlight_variant if is_raw else None
        hr_flag=bool(highlight_recovery) and is_raw and hl_flag is None
        noise_mode=raw_noise_mode if is_raw else 0
        rb_flag=bool(raw_bradford) and is_raw
        ls_val=round(float(lens_shading), 4) if is_raw and lens_shading > 0.0 else 0.0
        meter=auto_exposure and is_raw
        key=(p,stat.st_mtime_ns,stat.st_size,tiff_flag,raw_flag,hr_flag,noise_mode,rb_flag,ls_val,meter,
             raw_exposure if is_raw else None,raw_profile_version if is_raw else None,hl_flag)
        if key!=self.key:
            with self._cache_lock:
                entry=self._cache.get(key)
                if entry is not None:
                    self._cache.move_to_end(key)
            if entry is None:
                if is_raw and stat.st_size>(30<<20):
                    self._evict_other_natives(keep_key=key)
                working,full=self._sample_or_decode(p,wide_tiff,with_native=with_native,
                                                    raw_profile_version=raw_profile_version,
                                                    daylight_gate=raw_flag,auto_exposure=meter,raw_exposure=raw_exposure,
                                                    highlight_variant=hl_flag,highlight_recovery=hr_flag,
                                                    raw_noise_mode=noise_mode,raw_bradford=rb_flag,lens_shading=ls_val)
                entry=_OpenedPhoto(Darkroom(working),NativeSource(full))
                with self._cache_lock:
                    self._cache[key]=entry
                    while len(self._cache)>12:
                        _,evicted=self._cache.popitem(last=False)
                        self._drop_native(evicted)
                        evicted.room.scene.cache_clear()
                        evicted.room._meter.cache_clear()
                    self._trim_native()
            self._native=entry.native
            self.sizes=entry.sizes
            self.room=entry.room
            self.key=key
            self.last=None
        return self.room

    def execute(self,request,*,checkpoint=lambda: None):
        checkpoint()
        start=time.monotonic()
        mode=request.get('mode','current')
        if mode=='trim':
            self._evict_other_natives(keep_key=None)
            self.last=None
            return dict(ok=True,mode='trim',seconds=time.monotonic()-start)
        if mode=='warmup':
            from . import metal, material, spectra
            metal.available()
            for k in (0, 1, 2):
                spectra.reconstruction(k)
            material._process('negative')
            return dict(ok=True,mode='warmup',seconds=time.monotonic()-start)
        if mode=='framing':
            # Inspect headers only. A roll can contain many large negatives.
            crops={}
            for name in request['sources']:
                path=Path(name)
                if path.suffix.lower()[1:] in RAWS:
                    metadata=camera_metadata(path)
                    if metadata is not None:crops[name]=metadata
            return dict(ok=True,framing=crops)
        if mode=='lighting_groups':
            from . import lighting_groups
            items=request.get('frames') or []
            evidence_rows=[]
            for item in items:
                ev=lighting_groups.measure_frame_evidence(
                    frame_id=str(item['id']),
                    title=str(item.get('title') or Path(item['source']).name),
                    source_path=str(item['source']),
                    settings_dict=dict(item.get('settings') or {}),
                    frozen=item.get('frozen'),
                    is_protected=bool(item.get('protected', False)),
                    is_individual_override=bool(item.get('individual', False)),
                    edge=int(request.get('edge', 320)),
                )
                evidence_rows.append(ev.as_dict())
            return dict(ok=True,mode='lighting_groups',evidence=evidence_rows,seconds=time.monotonic()-start)
        if mode not in ('current','unassisted','compare','proof','export','detail','load','strips','scale','lab','films','scan_scale','scan_sample_neutral','scan_suggest_balance','scan_outputs','scan_scopes'):
            raise ValueError('Unknown workbench command')
        is_raw=Path(request['source']).suffix.lower()[1:] in RAWS
        settings=request.get('settings',{})
        cfg=Settings.for_source(settings, is_raw)
        replay=request.get('recipe')
        if mode=='load' or 'frozen' in request:
            saved = json.loads(Path(replay).read_text()) if mode=='load' else request['frozen']
            recipe=Recipe.parse(saved)
            if mode=='load':
                cfg=recipe.settings
            else:
                cfg=replace(cfg,**{key:getattr(recipe.settings,key)
                                   for key in ('wide_tiff','one_light','auto_exposure','raw_exposure','raw_profile_version','assist','highlight_recovery','asymmetric_dir','two_pop_grain','bayer_chroma_clean','raw_chroma_clean','raw_noise_version','raw_bradford','lens_shading')
                                   if key not in settings})
        if cfg.one_light and not is_raw:
            raise ValueError('One-light mode requires a RAW photograph')
        if cfg.highlight_variant and not is_raw:
            raise ValueError('15D highlight recovery requires a RAW photograph')
        if not is_raw:
            # Desktop edits can carry RAW-only defaults on rendered images.
            # Keep a prior sidecar's inactive values when comparing a frozen
            # decision, and keep new Stock Lab drafts free of those switches.
            saved_input = recipe.settings if mode == 'load' or 'frozen' in request else None
            cfg = replace(cfg, raw_chroma_clean=saved_input.raw_chroma_clean if saved_input else False,
                          raw_noise_version=saved_input.raw_noise_version if saved_input else 1,
                          raw_bradford=saved_input.raw_bradford if saved_input else False)
        daylight_gate=catalog.needs_daylight_gate(cfg.stock,cfg.one_light,is_raw)
        if (mode=='load' or 'frozen' in request) and recipe.scene_wb is not None:
            daylight_gate=True
        use_hr=cfg.use_highlight_recovery and is_raw
        noise_mode=cfg.raw_noise_mode if is_raw else 0
        def open_source(daylight,with_native=False,highlight_variant=None,highlight_recovery=False,raw_noise_mode=0):
            return self._open(request['source'],cfg.wide_tiff,with_native=with_native,
                              raw_profile_version=cfg.raw_profile_version,
                              daylight_gate=daylight,auto_exposure=cfg.auto_exposure,raw_exposure=cfg.raw_exposure,
                              highlight_variant=highlight_variant,highlight_recovery=highlight_recovery,
                              raw_noise_mode=raw_noise_mode,
                              raw_bradford=cfg.raw_bradford,lens_shading=cfg.lens_shading)
        room=open_source(daylight_gate,with_native=not request.get('contact'),
                         highlight_variant=cfg.highlight_variant,highlight_recovery=use_hr,raw_noise_mode=noise_mode)
        photo=room.photo
        if mode=='load' or 'frozen' in request:
            if 'area_grain' not in saved['settings'] and 'area_grain' not in request.get('settings',{}):
                # Frozen pre-v2 edits have no sampling field on either side.
                cfg=replace(cfg,area_grain=recipe.settings.area_grain)
            # The iPad's independent Rec.2020 dot products can differ by
            # a few float32 rounding bits. Use the local anchor for replay
            # only on the same original and within a sub-microstop.
            if (saved.get('platform')=='ipad' and photo.info['latitude']=='raw'
                    and recipe.source==photo.digest and abs(recipe.anchor-photo.anchor)<=1e-7):
                recipe=replace(recipe,anchor=photo.anchor)
            if recipe.source!=photo.digest or recipe.anchor!=photo.anchor or not recipe.matches_profile(photo):
                raise ValueError('Open the photo that belongs to this recipe first.')
            if mode!='load' and recipe.settings != cfg:
                # Glass and observer changes retain the saved metering decision.
                # Older E100 edits can also advance to the matching corrected
                # filter tables. Never reuse a decision across unrelated stocks.
                expected = recipe.settings
                if expected.stock_variant and cfg.stock_variant != expected.stock_variant:
                    from . import variants
                    if any(e["revision"] == cfg.stock_variant and e.get("supersedes") == expected.stock_variant
                           for e in variants.records()):
                        expected = replace(expected, stock_variant=cfg.stock_variant)
                if replace(expected, filter_81c=cfg.filter_81c, lens_filter=cfg.lens_filter,
                           slide_view=cfg.slide_view, scan=cfg.scan) != cfg:
                    raise ValueError('Settings differ from the saved decision.')
                recipe=replace(recipe,settings=cfg,model=cfg.renderer_for(recipe.scene_wb))
            cfg=recipe.settings
        elif (self.last is not None and not request.get('resolve') and
              replace(self.last.settings,slide_view=cfg.slide_view,scan=cfg.scan)==cfg):
            recipe=self.last
            if recipe.settings != cfg:
                recipe=replace(recipe,settings=cfg,model=cfg.renderer_for(recipe.scene_wb))
        else:
            recipe=room.resolve(cfg)
        # A Scan preview starts with the validated entry recipe. Change the
        # viewing stage only after resolving it, exactly as the four-up grid
        # does. Normal requests and recipe replay retain their strict checks.
        if 'scan_paper' in request:
            from . import papers
            code = request['scan_paper']
            if (cfg.material != 'negative' or code not in papers.CODES or
                    mode not in ('current', 'detail', 'scan_scale', 'scan_sample_neutral', 'scan_suggest_balance')):
                raise ValueError('Invalid Scan preview output')
            cfg = replace(cfg, paper=catalog.override_paper(cfg.stock, code))
            recipe = replace(recipe, settings=cfg, model=cfg.renderer_for(recipe.scene_wb))
        if mode not in ('scale','lab','films','scan_scale','scan_sample_neutral','scan_suggest_balance','scan_outputs','scan_scopes') and 'scan_paper' not in request:
            self.last=recipe
        state=recipe.as_dict()
        evidence=state['evidence']
        reply=dict(ok=True,mode=mode,photo=photo.summary(),settings=state['settings'],
                   decision=evidence['decision'],scene=evidence.get('scene'),resolved=recipe.final.as_dict(),
                   scan_active=cfg.active_scan is not None,
                   scan_supported=scan_mod.supports_scan(cfg.material, cfg.slide_view),
                   scan_output=cfg.scan_output)
        if cfg.scan is not None:
            reply['settings']=dict(reply['settings'], scan=cfg.scan.as_flat_dict())
        if mode=='load' and 'auto_exposure' not in saved['settings']:
            # Swift uses absence to preserve legacy secondary-family Lab Tech defaults.
            reply['settings']={k:v for k,v in state['settings'].items() if k!='auto_exposure'}
        if not is_raw:
            reply['settings']={k:v for k,v in reply['settings'].items() if k not in ('raw_exposure','raw_profile_version','raw_bradford','lens_shading')}
        if request.get('uncropped') and photo.info['latitude']=='raw':
            reply['camera_metadata']=camera_metadata(photo.path)
        # The editor can keep this exact decision across a viewer switch
        # even if another photo or contact sheet has since displaced last.
        if mode=='load' or request.get('freeze_decision') or (cfg.material=='reversal' and mode in ('current','unassisted','proof','strips','compare','scan_scale')):
            reply['frozen']=state
        if request.get('freeze_scan_outputs') and cfg.material == 'negative':
            from . import papers
            # Keep a valid source-bound decision for each paper, independent
            # of the editable Scan finish. Apply and proof saving need no wait.
            decisions = {}
            for code in papers.CODES:
                target = replace(cfg, paper=catalog.override_paper(cfg.stock, code), scan=None)
                decisions[code] = replace(recipe, settings=target, model=target.renderer_for(recipe.scene_wb)).as_dict()
            reply['scan_decisions'] = decisions
        def emit(frames):
            paths=[]
            for i,img in enumerate(frames):
                if request.get('linear_surface') and mode!='proof':
                    # Swift reads a 16-bit linear sRGB surface, without JPEG or
                    # PNG compression on each slider event.
                    h,w=img.shape[:2]
                    path=self.root/f'proof-{i}.rgba16'
                    surface=np.empty((h,w,4),dtype='<u2')
                    surface[:,:,:3]=np.rint(np.clip(img,0.,1.)*65535)
                    surface[:,:,3]=65535
                    surface.tofile(path)
                    reply.setdefault('surface_sizes',[]).append([w,h])
                else:
                    path=self.root/f'proof-{i}.png'
                    write_image(path,img)
                paths.append(str(path))
            reply['paths']=paths
        def original():
            if self.full is None:
                with self._native.lock:
                    if self.full is None:
                        if (photo.info.get('native_width'), photo.info.get('native_height')) == (photo.rgb.shape[1], photo.rgb.shape[0]):
                            self._native.photo=photo
                            return photo
                        self._evict_other_natives(keep_key=self.key)
                        loaded=load(photo.path,edge=0,anchor=recipe.anchor,expected=photo.digest,
                                    raw_exposure=cfg.raw_exposure,auto_exposure=cfg.auto_exposure,
                                    raw_profile_version=cfg.raw_profile_version,
                                    wide_tiff=cfg.wide_tiff,one_light=cfg.one_light,daylight_gate=daylight_gate,
                                    highlight_variant=cfg.highlight_variant,highlight_recovery=use_hr,
                                    raw_noise_version=noise_mode,
                                    raw_bradford=cfg.raw_bradford,lens_shading_strength=cfg.lens_shading)
                        self._native.photo=loaded
                        with self._cache_lock:
                            self._trim_native()
                        return loaded
            return self.full
        backends=set()
        def preview(item,edge,*,settled=False):
            checkpoint()
            if settled:
                display=original()
            else:
                if edge not in self.sizes:
                    if len(self.sizes)>=4:self.sizes.pop(next(iter(self.sizes)))
                    self.sizes[edge]=replace(photo,rgb=resize(photo.rgb,edge))
                display=self.sizes[edge]
                if item.settings.use_area_grain:
                    from .grain_preview import for_display
                    item=for_display(item,display)
            checkpoint()
            frame=None
            backend='reference'
            crop=None if request.get('uncropped') else item.settings.crop
            geom=None if request.get('uncropped') else item.settings.geometry
            gpu_final=False
            if self.preview_accelerated:
                try:
                    frame,backend=renderer.render(
                        item,display,settled,checkpoint,self._native.exposure,
                        crop=crop if geom is None else None,
                        target_edge=edge if (settled and geom is None) else None)
                    gpu_final=settled and backend=='metal' and geom is None
                except (OSError,RuntimeError,ImportError,subprocess.SubprocessError):
                    self.preview_accelerated=False
            if frame is None:frame=item.full_frame(display)
            backends.add(backend)
            checkpoint()
            if gpu_final:
                return frame
            if crop is not None or geom is not None:
                frame=framed(frame,crop,geom)
            return resize(frame,edge) if settled else frame
        if mode=='export':
            target=Path(request['target']).expanduser().absolute()
            sidecar=bool(request.get('sidecar',True))
            output_edge=int(request.get('output_edge',0) or 0)
            jpeg_quality=int(request.get('jpeg_quality',96) or 96)
            preserve_metadata=bool(request.get('preserve_metadata',True))
            expected_sha=request.get('expected_sha256')
            if request.get('atomic'):
                from . import batch_export
                pub_img, pub_side = batch_export.atomic_export_single(
                    source_path=Path(request['source']),
                    target_path=target,
                    settings=cfg,
                    frozen_recipe=request.get('frozen'),
                    expected_sha256=expected_sha,
                    accelerated=bool(request.get('accelerated',False)) and cfg.virtual is None,
                    include_recipe=sidecar,
                    output_edge=output_edge,
                    jpeg_quality=jpeg_quality,
                    preserve_metadata=preserve_metadata,
                )
                reply['export']={'image': str(pub_img), 'sidecar': str(pub_side) if pub_side else None}
            else:
                side=target.with_name(target.name+'.film.json')
                source_photo=self.full or photo
                if (self.full is None and target.suffix.lower() in ('.png','.jpg','.jpeg','.tiff','.tif')
                        and not target.exists() and (not sidecar or not side.exists())):
                    source_photo=original()
                reply['export']=export(recipe,source_photo,request['target'],
                                       output_edge=output_edge,jpeg_quality=jpeg_quality,
                                       preserve_metadata=preserve_metadata,
                                       accelerated=bool(request.get('accelerated',False)),
                                       sidecar=sidecar)
        elif mode=='films':
            images=[]
            for stock in request['stocks']:
                checkpoint()
                candidate=replace(cfg, **{'paper': None, 'stock_variant': None, 'highlight_recovery': None, 'asymmetric_dir': None, 'two_pop_grain': None, 'bayer_chroma_clean': None, **stock}, virtual=None)
                need_dg=catalog.needs_daylight_gate(candidate.stock,candidate.one_light,is_raw)
                cand_hl=candidate.highlight_variant
                need_hr=candidate.use_highlight_recovery and is_raw
                need_noise=candidate.raw_noise_mode if is_raw else 0
                # Returning to the base stock must also restore its resize cache.
                cand_room=open_source(need_dg,highlight_variant=cand_hl,highlight_recovery=need_hr,
                                      raw_noise_mode=need_noise)
                cand_photo=cand_room.photo
                result=recipe if (candidate==cfg and cand_room is room) else cand_room.resolve(candidate)
                if cand_room is room:
                    images.append(preview(result,560))
                else:
                    disp=replace(cand_photo,rgb=resize(cand_photo.rgb,560))
                    if result.settings.use_area_grain:
                        from .grain_preview import for_display
                        result=for_display(result,disp)
                    img=None
                    if self.preview_accelerated:
                        try:
                            img,_=renderer.render(result,disp,False,checkpoint,None)
                        except (OSError,RuntimeError,ImportError,subprocess.SubprocessError):
                            pass
                    if img is None:img=result.full_frame(disp)
                    if result.settings.crop is not None or result.settings.geometry is not None:
                        img=framed(img,result.settings.crop,result.settings.geometry)
                    images.append(img)
            if self.room is not room:
                open_source(daylight_gate,highlight_variant=cfg.highlight_variant,highlight_recovery=use_hr,raw_noise_mode=noise_mode)
            emit(images)
        elif mode=='lab':
            if cfg.stock_variant:
                raise ValueError('Choose a released version to use Stock Lab.')
            # Never remeter a candidate. Every frame inherits this photo's accepted
            # decision, print, filter, effect settings and grain seed.
            base=cfg.virtual or stock_lab.VirtualStock.draft(cfg.stock,{})
            draft=replace(base,name='Draft',changes=request['changes'])
            def variation(stock):
                settings=replace(cfg,virtual=stock)
                return replace(recipe,settings=settings,model=settings.renderer_for(recipe.scene_wb))
            reply.update(frozen=variation(draft).as_dict(),axes=stock_lab.axes(cfg.stock),
                         profiles=[],baseline=stock_lab.profile(base))
            frames=[]
            values=[]
            for value,stock in stock_lab.scale(draft,request['axis']):
                values.append(value)
                reply['profiles'].append(stock_lab.profile(stock))
                frames.append(preview(variation(stock),680))
            reply['values']=values
            if request.get('include_source'):
                frames.append(preview(variation(base),680))
            emit(frames)
        elif mode=='scan_outputs':
            if cfg.material != 'negative':
                raise ValueError('Four-output comparison applies to color negatives.')
            from . import papers
            edge=max(240,min(960,int(request.get('edge',640))))
            compare_mode=request.get('compare_mode','same')
            saved_map=request.get('saved_scans') or {}
            native_paper=catalog.default_paper(cfg.stock)
            active_paper=catalog.effective_paper(cfg.stock, cfg.paper)
            outputs_meta=[]
            images=[]
            titles={'endura':'Endura','crystal_archive':'Crystal Archive',
                    'kodak_2383':'Kodak 2383','lab_scan_m':'Lab Scan M'}
            for code in papers.CODES:
                checkpoint()
                paper_override=None if code == native_paper else code
                if compare_mode == 'saved':
                    raw_scan=saved_map.get(code)
                    tile_scan=scan_mod.ScanFinish.parse_flat(raw_scan) if raw_scan else None
                else:
                    tile_scan=cfg.scan
                cand_cfg=replace(cfg, paper=paper_override, scan=tile_scan)
                # Freeze the developed negative, grain seed, crop, Lab Tech totals, and locks
                # across all four output tiles without re-metering!
                cand_rec=replace(recipe, settings=cand_cfg, model=cand_cfg.renderer_for(recipe.scene_wb))
                images.append(preview(cand_rec, edge))
                outputs_meta.append({
                    'code': code,
                    'title': titles.get(code, code),
                    'is_native': code == native_paper,
                    'is_active': code == active_paper,
                    'has_saved': bool(saved_map.get(code)),
                    'print_ev': float(recipe.final.print_ev),
                })
            reply['outputs']=outputs_meta
            reply['compare_mode']=compare_mode
            emit(images)
        elif mode=='scan_sample_neutral':
            edge=max(240,min(960,int(request.get('edge',640))))
            disp=self.sizes.get(edge) or replace(photo,rgb=resize(photo.rgb,edge))
            base_rec=replace(recipe, settings=replace(cfg, scan=None))
            if cfg.independent_variant:
                pre_rgb=scan_render.pregamut_variant(disp.rgb, base_rec, None, checkpoint)
            else:
                t_pre=renderer.prepare(base_rec)
                pre_rgb=scan_render.pregamut_accelerated(disp.rgb, base_rec.settings, t_pre, checkpoint)
            if (cfg.crop is not None or cfg.geometry is not None) and not request.get('uncropped'):
                pre_rgb=framed(pre_rgb, cfg.crop, cfg.geometry)
            pt=request.get('point',[0.5,0.5])
            radius=float(request.get('radius',0.025))
            reply['sample']=scan_tools.sample_neutral(pre_rgb, float(pt[0]), float(pt[1]), radius)
        elif mode=='scan_suggest_balance':
            edge=max(240,min(800,int(request.get('edge',560))))
            disp=self.sizes.get(edge) or replace(photo,rgb=resize(photo.rgb,edge))
            base_rec=replace(recipe, settings=replace(cfg, scan=None))
            if cfg.independent_variant:
                pre_rgb=scan_render.pregamut_variant(disp.rgb, base_rec, None, checkpoint)
            else:
                t_pre=renderer.prepare(base_rec)
                pre_rgb=scan_render.pregamut_accelerated(disp.rgb, base_rec.settings, t_pre, checkpoint)
            if (cfg.crop is not None or cfg.geometry is not None) and not request.get('uncropped'):
                pre_rgb=framed(pre_rgb, cfg.crop, cfg.geometry)
            suggestion=scan_tools.suggest_balance(pre_rgb)
            reply['suggestion']=suggestion
            base_scan=cfg.scan or scan_mod.IDENTITY
            frames=[]
            for cand in suggestion['candidates']:
                checkpoint()
                cand_scan=replace(base_scan, warmth=float(cand['warmth']), tint=float(cand['tint']))
                frames.append(scan_render.apply_scan_cpu(pre_rgb, cand_scan, apply_gamut=True))
            emit(frames)
        elif mode=='scan_scale':
            axis=request.get('axis')
            if axis not in scan_mod.ALL_FIELDS:
                raise ValueError(f'Unknown scan control: {axis}')
            stops=request.get('stops')
            if not isinstance(stops,list) or not stops:
                raise ValueError('Missing scan scale stops')
            base_scan=cfg.scan or scan_mod.IDENTITY
            base_val=getattr(base_scan, axis)
            images=[]
            reply['scale']=[]
            edge=max(240,min(1160,int(request.get('edge',960))))
            for val in stops:
                checkpoint()
                cand_scan=replace(base_scan, **{axis: float(val)})
                cand_cfg=replace(cfg, scan=cand_scan)
                cand_rec=replace(recipe, settings=cand_cfg)
                images.append(preview(cand_rec, edge))
                reply['scale'].append(dict(delta=float(val)-float(base_val), value=float(val)))
            emit(images)
        elif mode=='scale':
            axis=request.get('axis')
            images=[]
            reply['scale']=[]
            for delta,item in scale_choices(room,recipe,axis,request.get('stops')):
                images.append(preview(item,1160))
                reply['scale'].append(dict(delta=delta,value=getattr(item.settings.manual,axis)))
            emit(images)
        elif mode=='strips':
            choices=exposure_choices(room.scene(cfg.subject),recipe,photo.info['latitude']!='raw',request.get('interval'))
            images=[]
            reply['strips']=[]
            for step,item in choices:
                frame=preview(item,880)
                images.append(frame)
                reply['strips'].append(dict(delta=step,value=item.settings.manual.film_ev,**warning(frame)))
            emit(images)
        elif mode=='compare':
            if cfg.highlight_variant or use_hr or (noise_mode and not cfg.raw_chroma_clean):
                plain_room=open_source(daylight_gate,raw_noise_mode=noise_mode if cfg.raw_chroma_clean else 0)
                plain_photo=plain_room.photo
                plain_disp=replace(plain_photo,rgb=resize(plain_photo.rgb,760))
                frames=[]
                for label,film,assist in (('A','natural',False),('B',cfg.material,False),
                                          ('C','natural',True),('D',cfg.material,True)):
                    if film=='natural':
                        r=plain_room.resolve(replace(cfg,material='natural',assist=assist,stock_variant=None,virtual=None))
                        img=r.full_frame(plain_disp,accelerated=True)
                        if not request.get('uncropped') and (r.settings.crop is not None or r.settings.geometry is not None):
                            img=framed(img,r.settings.crop,r.settings.geometry)
                        frames.append(img)
                    else:
                        open_source(daylight_gate,highlight_variant=cfg.highlight_variant,highlight_recovery=use_hr,raw_noise_mode=noise_mode)
                        r=recipe if (assist and cfg.assist) else room.resolve(replace(cfg,assist=assist))
                        frames.append(preview(r,760))
                if self.room is not room:
                    open_source(daylight_gate,highlight_variant=cfg.highlight_variant,highlight_recovery=use_hr,raw_noise_mode=noise_mode)
                emit(frames)
            else:
                pairs=dict(room.comparisons(cfg))
                if cfg.assist:pairs['D']=recipe
                emit([preview(r,760) for r in pairs.values()])
        elif mode in ('detail','proof'):
            native_photo=original()
            src_h,src_w=native_photo.rgb.shape[:2]
            if mode=='detail':
                left,top,w,h=bounds(cfg.crop,src_w,src_h,cfg.geometry)
                x,y=request.get('point',[.5,.5])
                vw,vh=request.get('viewport',[1024,768])
                if not all(type(v) is int and 1<=v<=4096 for v in (vw,vh)):
                    raise ValueError('Invalid inspection size')
                cw,ch=min(w,vw),min(h,vh)
                x0=int(np.clip(round(w*x-cw/2),0,w-cw))
                y0=int(np.clip(round(h*y-ch/2),0,h-ch))
                reply['region']=[x0,y0,cw,ch]
                sx,sy,sw,sh=source_bounds_for_region(src_w,src_h,cfg.crop,cfg.geometry,x0,y0,cw,ch)
                # Inspect the same version as the fitted view. Keep the active
                # recipe intact so inspecting Without assist never alters export.
                inspected=room.resolve(replace(cfg,assist=False)) if request.get('unassisted') else recipe
                if request.get('bypass_scan'):
                    inspected=replace(inspected, settings=replace(inspected.settings, scan=None))
                frame=None
                if self.preview_accelerated:
                    try:
                        frame=renderer.detail(inspected,native_photo,sx,sy,sw,sh,checkpoint)
                        if frame is not None:backends.add('cpu' if inspected.settings.independent_variant else 'metal')
                    except (OSError,RuntimeError,ImportError,subprocess.SubprocessError):
                        self.preview_accelerated=False
                if frame is None:
                    if inspected.settings.active_scan is not None:
                        frame=scan_render.render_native_crop(native_photo,inspected,sx,sy,sw,sh,checkpoint=checkpoint)
                    else:
                        frame=native_crop(native_photo,inspected,sx,sy,sw,sh)
                    backends.add('reference')
                if cfg.geometry is not None:
                    frame=transform_region(frame,sx,sy,src_w,src_h,cfg.crop,cfg.geometry,x0,y0,cw,ch)
                emit([frame])
            else:emit([resize(recipe.render(native_photo),2000)])
        else:
            edge=max(240,min(1440,int(request.get('edge',1160))))
            if mode=='unassisted':
                recipe=room.resolve(replace(cfg,assist=False))
            bypass=bool(request.get('bypass_scan'))
            shown=replace(recipe, settings=replace(recipe.settings, scan=None)) if bypass else recipe
            reply['settled']=bool(request.get('settled'))
            img=preview(shown,edge,settled=reply['settled'])
            if request.get('scan_clipping') or request.get('clipping_overlay') or request.get('scan_scopes'):
                clip_disp=self.sizes.get(edge) or replace(photo,rgb=resize(photo.rgb,edge))
                active_f=None if bypass else cfg.active_scan
                pre_rgb=None
                if cfg.stock not in ('neutral', 'natural') and not cfg.independent_variant:
                    t_pre=renderer.prepare(shown)
                    pre_rgb=scan_render.pregamut_accelerated(clip_disp.rgb, shown.settings, t_pre, checkpoint)
                    if (shown.settings.crop is not None or shown.settings.geometry is not None) and not request.get('uncropped'):
                        pre_rgb=framed(pre_rgb, shown.settings.crop, shown.settings.geometry)
                reply['clipping']=scan_tools.clipping_stats(pre_rgb if pre_rgb is not None else img, active_f, final_rgb=img)
                if request.get('scan_scopes'):
                    reply['scopes']=scan_tools.compute_scopes(
                        img, pre_rgb, active_f,
                        cropped=bool((shown.settings.crop is not None or shown.settings.geometry is not None) and not request.get('uncropped')),
                        settled=bool(reply['settled']),
                    )
                if request.get('clipping_overlay'):
                    img=scan_tools.paint_clipping_overlay(img, pre_rgb, active_f)
            if request.get('tonal_mask') and not bypass:
                img=scan_tools.paint_tonal_mask(img, cfg.scan or scan_mod.IDENTITY, str(request['tonal_mask']))
            emit([img])
        reply['preview_accelerated']=self.preview_accelerated
        if backends:
            reply['preview_backends']=sorted(backends)
        reply['seconds']=time.monotonic()-start
        return reply

def main():
    with tempfile.TemporaryDirectory(prefix='FilmComputer-') as root, closing(PreviewJobs(Workspace(root))) as worker:
        for line in sys.stdin:
            try:
                req=json.loads(line)
                response=freeze(worker.execute(req))
            except Exception as e:
                print(traceback.format_exc(),file=sys.stderr,flush=True)
                response=freeze(dict(ok=False,error=str(e) or type(e).__name__))
            try:
                print(response,flush=True)
            except BrokenPipeError:
                break

if __name__=='__main__':main()
