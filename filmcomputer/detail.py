"""Native-resolution proof from bounded regions of the same computational reference.

Local optical support accumulates along the full chain. The noise counter stays
in the original image coordinate system, independent of which detail is viewed.
"""
from dataclasses import replace
import math
import numpy as np
from . import balance,bw_stocks,catalog,display_output,drum_scan,enlarger_burn,filters,halation,natural,negative_fidelity,optical_lab,optics,material,slide_view,spectra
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
    use_chem_acut=bool(cfg.chemical_acutance)
    glass_mode=cfg.lens_glass
    dev_mode=cfg.dev_process
    light_mode=cfg.scene_light
    out_space=display_output.normalize_space(cfg.output_space)
    spatial=bool(f.grain or f.diffusion or f.halation or glass_mode is not None)
    one_light=bool(cfg.use_one_light)
    scene_wb=balance.canonical_wb(recipe.scene_wb) if (not one_light and catalog.uses_lab_timing(film)) else None
    paper_code=cfg.active_paper
    use_asym=cfg.use_asymmetric_dir
    use_twopop=cfg.use_two_pop_grain
    custom_lamp=one_light or scene_wb is not None or bool(paper_code)
    if film=='neutral':
        res=catalog.balance_forward(a[y:y+height,x:x+width],film,ctl,filter_81c=cfg.filtered,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
        if out_space is not None:
            res=res @ display_output.P3_FROM_SRGB.T
            res=display_output.gamut_p3_edr(res,1.0) if out_space!='display_p3' else display_output.gamut_p3(res)
        return res
    if film=='natural':
        return natural.render(a[y:y+height,x:x+width],ctl,profile='natural_standard',output_space=out_space)
    is_bw = (cfg.material == 'bw')
    has_burn=bool(cfg.enlarger_burn is not None and cfg.enlarger_burn.is_active)
    if not is_bw and not spatial and not cfg.virtual and not cfg.extra_filter and not cfg.lightbox and dev_mode is None and light_mode is None and out_space is None and not has_burn and not drum_scan.is_drum_scan(paper_code):
        if use_asym:
            return negative_fidelity.forward_asym(a[y:y+height,x:x+width],film,ctl,filter_81c=cfg.filtered,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
        return catalog.balance_forward(a[y:y+height,x:x+width],film,ctl,filter_81c=cfg.filtered,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
    pitch=f.gate_mm*1000/max(h,w)
    optic=optical_lab.transform_optic(bw_stocks.optic(film) if is_bw else catalog.optic(film), dev_mode)
    if use_chem_acut:
        pad=optical_lab.margin(pitch,chemical_acutance=True,diffusion=f.diffusion,lens_glass=glass_mode,full_width_px=w)
        if f.halation:
            pad+=_margin(optic,pitch,replace(f,diffusion=0.),None if is_bw else film)
    else:
        pad=_margin(optic,pitch,f,None if is_bw else film)
        if glass_mode is not None:
            pad+=optical_lab.margin(pitch,chemical_acutance=False,diffusion=0.,lens_glass=glass_mode,full_width_px=w)
    top,left=max(y-pad,0),max(x-pad,0)
    bottom,right=min(h,y+height+pad),min(w,x+width+pad)
    tile=a[top:bottom,left:right]
    if glass_mode is not None:
        tile=optical_lab.apply_mf_glass_linear(tile,glass_mode,full_width_px=w)
    if is_bw:
        bw_grade = cfg.bw_grade if cfg.bw_grade is not None else bw_stocks.DEFAULT_GRADE
        bw_tone = cfg.bw_tone
        bw_flt = cfg.bw_filter or cfg.active_filter
        process = bw_stocks.process(film, grade=bw_grade, tone=bw_tone,
                                    split_soft=cfg.bw_split_soft, split_hard=cfg.bw_split_hard)
        exposure = bw_stocks.exposure_table(film, bw_flt, light_mode)
        if dev_mode is not None:
            new_film, new_off = optical_lab.transform_film_layer(process.film, process.offsets, dev_mode, True)
            d_mid_base = float(process.film.develop(np.zeros((1, 3)))[0, 0])
            d_mid_new = float(new_film.develop(new_off[None, :])[0, 0])
            lamp_gain = 10.0 ** (d_mid_new - d_mid_base)
            process = replace(process, film=new_film, offsets=new_off, lamp=process.lamp * lamp_gain)
    elif drum_scan.is_drum_scan(paper_code):
        base_proc=drum_scan.process(film,one_light=one_light,scene_wb=scene_wb,asym_dir=use_asym)
    else:
        base_proc=(negative_fidelity.process_asym(film,one_light=one_light,scene_wb=scene_wb,paper=paper_code)
                   if use_asym else catalog.balance_process(film,one_light=one_light,scene_wb=scene_wb,paper=paper_code))
    if not is_bw:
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
        if light_mode is not None:
            filt_t=filters.transmission(cfg.active_filter) if cfg.active_filter else None
            exposure=optical_lab.exposure_table_for_light(process.film.sensitivity,light_mode,filt_t)
        if dev_mode is not None:
            new_film,new_off=optical_lab.transform_film_layer(process.film,process.offsets,dev_mode,process.paper is not None)
            if process.paper is not None and not catalog.uses_scanner(film,paper_code):
                process=optical_lab.retime_negative_process(process,new_film,new_off)
            else:
                process=replace(process,film=new_film,offsets=new_off)
    if cfg.lightbox:
        process=slide_view.for_view(process,cfg.slide_view)
    out_headroom=1.0
    if out_space is not None:
        process,out_headroom=display_output.for_output_space(process,out_space,lightbox=cfg.lightbox)
    burn_cfg=cfg.enlarger_burn if (process.paper is not None and cfg.enlarger_burn is not None and cfg.enlarger_burn.is_active) else None
    burn_map_full=enlarger_burn.mask_ev(burn_cfg,height,width,origin_x=x,origin_y=y,full_w=w,full_h=h) if burn_cfg is not None else None
    dir_k=negative_fidelity.dir_matrix(film,scale=negative_fidelity.dir_scale_for_process(film,process)) if (use_asym and not is_bw) else None
    bias=np.array([ctl.warmth,ctl.tint])
    def _finish_block(dens, burn_flat=None):
        if is_bw:
            return bw_stocks.finish_bw(dens,process,ctl.print_ev,tone=cfg.bw_tone,burn_ev_map=burn_flat,output_space=out_space)
        if out_space is None and burn_flat is None and not drum_scan.is_drum_scan(paper_code):
            return (negative_fidelity.finish_asym(dens,process,ctl,bias,film,paper_code)
                    if use_asym else catalog.paper_finish(dens,process,ctl,bias,film,paper_code))
        if process.paper is not None and catalog.uses_scanner(film,paper_code):
            lamp=process.lamp*10.**(process.filters@bias)[:,None]
            paper_x=material._transmit(dens,process.film.dye,lamp)
            e=np.log10(np.maximum(paper_x,1e-15))+material._LOG2*ctl.print_ev
            if burn_flat is not None:
                e=e+material._LOG2*burn_flat[:,None]
            spec=(negative_fidelity.scan_spec_asym(film,'lab_scan_m') if use_asym else catalog.scan_spec(film,'lab_scan_m'))
            from . import papers
            raw_srgb=(drum_scan.scan_eval(e,spec) if drum_scan.is_drum_scan(paper_code) else papers.scan_eval(e,spec))
            if out_space is None:
                return material._gamut(raw_srgb)
            raw_rgb=raw_srgb @ display_output.P3_FROM_SRGB.T
        elif process.paper is not None:
            lamp=process.lamp*10.**(process.filters@bias)[:,None]
            paper_x=material._transmit(dens,process.film.dye,lamp)
            log_h=np.log10(np.maximum(paper_x,1e-15))+material._LOG2*ctl.print_ev
            if burn_flat is not None:
                log_h=log_h+material._LOG2*burn_flat[:,None]
            pd=process.paper.develop(log_h)
            raw_rgb=material._transmit(pd,process.paper.dye,process.view)
            if out_space is None:
                return material._gamut(raw_rgb)
        else:
            raw_rgb=material._transmit(dens,process.film.dye,process.view)
            if out_space is None:
                return material._gamut(raw_rgb)
        return (display_output.gamut_p3(raw_rgb) if out_space=='display_p3'
                else display_output.gamut_p3_edr(raw_rgb,out_headroom))
    step=max(1,material._TILE//tile.shape[1])
    if not spatial:
        # Match the pointwise reference without a float32 density intermediate.
        result=np.empty(tile.shape,dtype=np.float64 if tile.dtype==np.float64 else np.float32)
        for start in range(0,len(tile),step):
            block=tile[start:start+step].reshape(-1,3)
            incident=spectra.expose(np.maximum(block.astype(float),0.),exposure)
            density=(negative_fidelity.density_asym(incident,process,ctl,dir_k)
                     if dir_k is not None else material._density(incident,process,ctl,bias))
            bf=burn_map_full[start:start+step].reshape(-1) if burn_map_full is not None else None
            result[start:start+step].reshape(-1,3)[:]=_finish_block(density,bf)
        return result
    field=np.empty(tile.shape,'f')
    for start in range(0,len(tile),step):
        block=tile[start:start+step].reshape(-1,3)
        field[start:start+step].reshape(-1,3)[:]=spectra.expose(np.maximum(block.astype(float),0.),exposure)
    temp=np.empty(field.shape[:2],'f')
    eff_opt_diff=0. if use_chem_acut else f.diffusion
    if f.halation and not is_bw and halation.has_spectral(film):
        if eff_opt_diff:
            optics._optical(field,pitch,optic,0.,eff_opt_diff,temp)
        ht,hp=halation.exposure_tables(film,process.film.sensitivity if cfg.virtual else None,cfg.active_filter)
        halation.apply_reference(field,tile,ht,hp,pitch,f.halation,halation.reference_ratios(film),temp)
    else:
        optics._optical(field,pitch,optic,f.halation,eff_opt_diff,temp)
    for start in range(0,len(tile),step):
        cell=field[start:start+step].reshape(-1,3)
        cell[:]=(negative_fidelity.density_asym(cell.astype(float),process,ctl,dir_k)
                 if dir_k is not None else material._density(cell.astype(float),process,ctl,bias))
    if f.diffusion:
        if use_chem_acut:
            optical_lab.apply_chemical_acutance_inplace(field,pitch,f.diffusion,process.paper is not None)
        else:
            optics._adjacency(field,pitch,optic,f.diffusion,temp)
    del temp
    central=field if field.shape[:2]==(height,width) else field[y-top:y-top+height,x-left:x-left+width].copy()
    maximum=process.film.develop(np.full((1,3),process.film.hi if process.paper else process.film.lo))[0]
    if f.grain and use_twopop:
        tp=(negative_fidelity.compute_two_pop_params(process.film,process.offsets,optic)
            if (cfg.virtual or dev_mode is not None) else negative_fidelity.two_pop_params(film))
        negative_fidelity.add_noise_two_pop(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum,tp)
    elif f.grain and cfg.use_area_grain and not is_bw:
        if catalog.is_custom(film):
            catalog.add_noise(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum)
        else:
            cfg.grain_renderer.add_noise(central,(y,x),(h,w),film,f.seed,f.grain,pitch,maximum)
    elif f.grain and is_bw:
        bw_stocks.add_noise(central,(y,x),(h,w),optic,f.seed,f.grain,pitch,maximum)
    elif f.grain:
        _add_noise(central,(y,x),(h,w),optic,f,pitch,maximum)
    pixels=central.reshape(-1,3)
    burn_flat_all=burn_map_full.reshape(-1) if burn_map_full is not None else None
    for start in range(0,len(pixels),material._TILE):
        block=pixels[start:start+material._TILE]
        bf=burn_flat_all[start:start+len(block)] if burn_flat_all is not None else None
        block[:]=_finish_block(np.clip(block.astype(float),0.,maximum),bf)
    return central
