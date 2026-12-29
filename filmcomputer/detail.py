"""Native-resolution proof from bounded regions of the same computational reference.

Local optical support accumulates along the full chain. The noise counter stays
in the original image coordinate system, independent of which detail is viewed.
"""
from dataclasses import replace
import math
import numpy as np
from . import balance,catalog,halation,negative_fidelity,optics,material,slide_view,spectra
from .darkroom import Recipe

def _margin(optic,pitch,finish,stock=None):
    # Finite support of either truncated Gaussian, three taps, or four odd boxes.
    def radius(sigma):
        return max(1,math.ceil(4*sigma+4))
    radius_sum=0
    if finish.diffusion:
        f=math.sqrt(finish.diffusion)/pitch
        radius_sum+=radius(max(optic.scatter_um)*f)+radius(max(optic.tail_um)*f)
        radius_sum+=radius(optic.inhibition_um/pitch)
    if finish.halation:
        if stock and halation.has_spectral(stock):
            radius_sum+=halation.support_radius(pitch)
        else:
            sigma=optic.return_um/pitch
            radius_sum+=radius(sigma)+radius(2.6*sigma)
    return radius_sum

def _add_noise(region,origin,shape,optic,finish,pitch,maximum):
    # Keep the full row indexing of Philox and crop after filtering. At most
    # a bounded strip of the four original-resolution fields is resident.
    y,x=origin
    height,width=shape
    sigma=math.sqrt((optic.grain_um/pitch)**2+1./12.)
    pad=int(4*sigma+.5)
    amp=finish.grain*optic.concentration_rms*optics._integrated_rms(optic.grain_um,pitch)
    step=max(1,262144//width)
    for start in range(0,len(region),step):
        end=min(start+step,len(region))
        y0=max(0,y+start-pad)
        y1=min(height,y+end+pad)
        noise=optics._random_field(finish.seed,width,y0,y1-y0,sigma)[y+start-y0:y+end-y0,x:x+region.shape[1]]
        shared=math.sqrt(optic.correlation)*noise[:,:,3]
        for c in range(3):
            layer=region[start:end,:,c]
            combined=shared+math.sqrt(1.-optic.correlation)*noise[:,:,c]
            p=np.clip(layer/maximum[c],0.,1.)
            layer+=amp*np.sqrt(4*p*(1-p))*combined

def native_crop(photo,recipe:Recipe,x,y,width,height):
    cfg=recipe.settings
    film=cfg.stock
    f=cfg.finish
    a=photo.rgb
    h,w=a.shape[:2]
    if photo.digest!=recipe.source or photo.anchor!=recipe.anchor or cfg.renderer_for(recipe.scene_wb)!=recipe.model:
        raise ValueError('The source and material must match the recipe')
    if not (0<=x<x+width<=w and 0<=y<y+height<=h):
        raise ValueError('A crop must be inside the frame')
    if cfg.independent_variant:
        from . import variants
        return variants.render(a,recipe,(x,y,width,height))
    ctl=recipe.final
    spatial=bool(f.grain or f.diffusion or f.halation)
    one_light=bool(cfg.use_one_light)
    scene_wb=balance.canonical_wb(recipe.scene_wb) if (not one_light and catalog.uses_lab_timing(film)) else None
    paper_code=cfg.active_paper
    use_asym=cfg.use_asymmetric_dir
    use_twopop=cfg.use_two_pop_grain
    custom_lamp=one_light or scene_wb is not None or bool(paper_code)
    if film=='neutral' or (not spatial and not cfg.virtual and not cfg.extra_filter and not cfg.lightbox):
        if use_asym:
            return negative_fidelity.forward_asym(a[y:y+height,x:x+width],film,ctl,filter_81c=cfg.filtered,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
        return catalog.balance_forward(a[y:y+height,x:x+width],film,ctl,filter_81c=cfg.filtered,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
    pitch=f.gate_mm*1000/max(h,w)
    optic=catalog.optic(film)
    pad=_margin(optic,pitch,f,film)
    top,left=max(y-pad,0),max(x-pad,0)
    bottom,right=min(h,y+height+pad),min(w,x+width+pad)
    tile=a[top:bottom,left:right]
    base_proc=(negative_fidelity.process_asym(film,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
               if use_asym else catalog.balance_process(film,one_light=one_light,scene_wb=scene_wb,paper=paper_code))
    if cfg.extra_filter:
        from . import stock_lab
        if cfg.virtual:
            vp=stock_lab.process(cfg.virtual)
            process=replace(base_proc,film=vp.film,strength=vp.strength) if (custom_lamp or use_asym) else vp
        else:
            process=base_proc
        exposure=catalog.balance_exposure(film,process.film.sensitivity,cfg.extra_filter)
    elif cfg.virtual:
        from . import stock_lab
        vp=stock_lab.process(cfg.virtual)
        process=replace(base_proc,film=vp.film,strength=vp.strength) if (custom_lamp or use_asym) else vp
        exposure=catalog.exposure_table(film,process.film.sensitivity,0,cfg.filtered)
    else:
        exposure=catalog.table(film,0,cfg.filtered)
        process=base_proc
    if cfg.lightbox:
        process=slide_view.for_view(process,cfg.slide_view)
    dir_k=negative_fidelity.dir_matrix(film,scale=negative_fidelity.dir_scale_for_process(film,process)) if use_asym else None
    bias=np.array([ctl.warmth,ctl.tint])
    step=max(1,material._TILE//tile.shape[1])
    if not spatial:
        # Match the pointwise reference without a float32 density intermediate.
        result=np.empty(tile.shape,dtype=np.float64 if tile.dtype==np.float64 else np.float32)
        for start in range(0,len(tile),step):
            block=tile[start:start+step].reshape(-1,3)
            incident=spectra.expose(np.maximum(block.astype(float),0.),exposure)
            density=(negative_fidelity.density_asym(incident,process,ctl,dir_k)
                     if dir_k is not None else material._density(incident,process,ctl,bias))
            result[start:start+step].reshape(-1,3)[:]= (
                negative_fidelity.finish_asym(density,process,ctl,bias,film,paper_code)
                if use_asym else catalog.paper_finish(density,process,ctl,bias,film,paper_code)
            )
        return result
    field=np.empty(tile.shape,'f')
    for start in range(0,len(tile),step):
        block=tile[start:start+step].reshape(-1,3)
        field[start:start+step].reshape(-1,3)[:]=spectra.expose(np.maximum(block.astype(float),0.),exposure)
    temp=np.empty(field.shape[:2],'f')
    if f.halation and halation.has_spectral(film):
        if f.diffusion:
            optics._optical(field,pitch,optic,0.,f.diffusion,temp)
        ht,hp=halation.exposure_tables(film,process.film.sensitivity if cfg.virtual else None,cfg.active_filter)
        halation.apply_reference(field,tile,ht,hp,pitch,f.halation,halation.reference_ratios(film),temp)
    else:
        optics._optical(field,pitch,optic,f.halation,f.diffusion,temp)
    for start in range(0,len(tile),step):
        cell=field[start:start+step].reshape(-1,3)
        cell[:]=(negative_fidelity.density_asym(cell.astype(float),process,ctl,dir_k)
                 if dir_k is not None else material._density(cell.astype(float),process,ctl,bias))
    if f.diffusion:optics._adjacency(field,pitch,optic,f.diffusion,temp)
    del temp
    central=field if field.shape[:2]==(height,width) else field[y-top:y-top+height,x-left:x-left+width].copy()
    maximum=process.film.develop(np.full((1,3),process.film.hi if process.paper else process.film.lo))[0]
    if f.grain and use_twopop:
        tp=(negative_fidelity.compute_two_pop_params(process.film,process.offsets,optic)
            if cfg.virtual else negative_fidelity.two_pop_params(film))
        negative_fidelity.add_noise_two_pop(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum,tp)
    elif f.grain and cfg.use_area_grain:
        if catalog.is_custom(film):
            catalog.add_noise(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum)
        else:
            cfg.grain_renderer.add_noise(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum)
    elif f.grain:
        _add_noise(central,(y,x),(h,w),optic,f,pitch,maximum)
    pixels=central.reshape(-1,3)
    for start in range(0,len(pixels),material._TILE):
        block=pixels[start:start+material._TILE]
        block[:]=(negative_fidelity.finish_asym(np.clip(block.astype(float),0.,maximum),process,ctl,bias,film,paper_code)
                  if use_asym else catalog.paper_finish(np.clip(block.astype(float),0.,maximum),process,ctl,bias,film,paper_code))
    return central
