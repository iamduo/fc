"""Local darkroom CLI. Existing originals are read-only."""
from argparse import ArgumentParser
import json
from pathlib import Path
from .types import Controls,FAMILIES,NEGATIVES,SLIDES,INSTANTS,FIELDS,INTENTS
from .photo import load,RAWS
from . import bw_stocks, display_output, enlarger_burn, optical_lab, scan as scan_mod, slide_view
from .darkroom import Darkroom,Settings,Recipe,export,Finish,PLAIN,matching_renderer,RAW_NOISE_VERSION

def main():
    parser=ArgumentParser(prog='film',description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path,help='New .png, .tif or .jpg, or a folder with --compare')
    parser.add_argument('--material',choices=(*FAMILIES, 'bw', 'natural'),default='negative')
    parser.add_argument('--negative-stock',choices=tuple(NEGATIVES),default='portra400')
    parser.add_argument('--slide-stock',choices=tuple(SLIDES),default='ektachrome100')
    parser.add_argument('--slide-view',choices=slide_view.VIEWS,
                        help='Reversal viewing white (default lightbox, lab_scan for clear film)')
    parser.add_argument('--instant-stock',choices=tuple(INSTANTS),default='fp100c')
    parser.add_argument('--bw-stock',choices=bw_stocks.BW_CODES,default='acros100',
                        help='81-band Spectral B&W sheet film stock (use with --material bw)')
    parser.add_argument('--bw-filter',type=str.upper,choices=bw_stocks.WRATTEN_CODES,default=None,
                        help='Physical Kodak Wratten contrast filter for B&W (W8, W21, W25, W11)')
    parser.add_argument('--bw-grade',type=float,default=None,
                        help='Multigrade baryta paper contrast grade 0.0..5.0 (default 2.0)')
    parser.add_argument('--bw-tone',choices=bw_stocks.BW_TONES,default=None,
                        help='81-band D50 baryta fiber paper tone (neutral_fb, warmtone_fb, selenium_fb)')
    parser.add_argument('--bw-split-soft',type=float,default=None,
                        help='Split-grade Soft Grade 0 exposure (-2.0..+2.0 EV; enables split-grade mode)')
    parser.add_argument('--bw-split-hard',type=float,default=None,
                        help='Split-grade Hard Grade 5 exposure (-2.0..+2.0 EV; enables split-grade mode)')
    from .filters import CODES
    from .papers import CODES as PAPER_CODES
    glass=parser.add_mutually_exclusive_group()
    glass.add_argument('--filter',type=str.upper,choices=CODES,help='Compensated Wratten lens filter')
    glass.add_argument('--filter-81c',dest='filter',action='store_const',const='81C')
    parser.add_argument('--paper',choices=(*PAPER_CODES, 'drum_scan'),default=None,
                        help='Output paper or scanner for color negatives (endura, crystal_archive, kodak_2383, lab_scan_m, drum_scan)')
    parser.add_argument('--output-space',choices=('srgb', *display_output.OUTPUT_SPACES),default=None,
                        help='Output color space (srgb, display_p3, edr_2_5, edr_4_0)')
    parser.add_argument('--chemical-acutance',action='store_true',default=False,
                        help='Opt-in MF2A decoupled film-domain chemical acutance')
    parser.add_argument('--lens-glass',choices=optical_lab.GLASS_MODES,default=None,
                        help='Opt-in MF2B pre-emulsion classic medium-format glass character (subtle, vintage)')
    parser.add_argument('--dev-process',choices=optical_lab.DEV_MODES,default=None,
                        help='Opt-in Zone System push/pull development chemistry (pull_1, push_1, push_2)')
    parser.add_argument('--scene-light',choices=optical_lab.SCENE_LIGHTS,default=None,
                        help='Opt-in T1.1 scene illuminant spectral prior (tungsten, fluorescent, warm_led, sodium)')
    parser.add_argument('--burn-grad',type=float,default=0.0,
                        help='Opt-in enlarger-space graduated sky/edge burn/dodge EV (-2.0..+2.0)')
    parser.add_argument('--burn-grad-y',type=float,default=0.35,help='Graduated burn horizon Y (0..1)')
    parser.add_argument('--burn-grad-feather',type=float,default=0.25,help='Graduated burn feather (0.05..0.80)')
    parser.add_argument('--burn-grad-angle',type=float,default=0.0,help='Graduated burn angle in degrees (-180..180)')
    parser.add_argument('--burn-rad',type=float,default=0.0,
                        help='Opt-in enlarger-space radial dodge/burn EV (-2.0..+2.0)')
    parser.add_argument('--burn-rad-x',type=float,default=0.5,help='Radial center X (0..1)')
    parser.add_argument('--burn-rad-y',type=float,default=0.5,help='Radial center Y (0..1)')
    parser.add_argument('--burn-rad-radius',type=float,default=0.30,help='Radial radius (0.05..1.0)')
    parser.add_argument('--burn-rad-feather',type=float,default=0.25,help='Radial feather (0.05..0.80)')
    parser.add_argument('--burn-rad-invert',action='store_true',default=False,help='Apply radial burn to outer edges')
    parser.add_argument('--intent',choices=INTENTS,default='auto')
    parser.add_argument('--subject',type=float,nargs=4,metavar=('X','Y','W','H'),help='Fraction of image, origin at top left')
    assistance=parser.add_mutually_exclusive_group()
    assistance.add_argument('--manual',dest='assist',action='store_false',default=None,
                            help='Disable Lab Tech independently of RAW auto exposure')
    assistance.add_argument('--assist',action='store_true',default=None,
                            help='Enable Lab Tech (off by default for RAW or reversal)')
    parser.add_argument('--auto-exposure',action='store_true',
                        help='Meter and correct RAW exposure before film development (default off)')
    parser.add_argument('--raw-exposure',choices=('camera','linear'),
                        help='Fixed camera baseline (default) or unscaled linear RAW. Auto overrides this setting.')
    parser.add_argument('--raw-bradford',action='store_true',default=True,
                        help='Enable smart DNG ColorMatrix1/2 + Bradford chromatic adaptation on RAW inputs (default on)')
    parser.add_argument('--no-raw-bradford',dest='raw_bradford',action='store_false',
                        help='Disable DNG ColorMatrix1/2 + Bradford chromatic adaptation (use LibRaw default matrix)')
    parser.add_argument('--lens-shading',type=float,default=0.0,
                        help='Opt-in aperture-aware radial lens shading strength 0.0..1.0 (default 0.0)')
    parser.add_argument('--one-light',action='store_true',help='Decode RAWs with fixed daylight WB and strict native enlarger balance (RAW only)')
    parser.add_argument('--no-highlight-recovery',dest='highlight_recovery',action='store_false',default=True,
                        help='Disable RAW partial-clipping highlight recovery on color negatives')
    parser.add_argument('--no-asymmetric-dir',dest='asymmetric_dir',action='store_false',default=True,
                        help='Disable asymmetric 3x3 interlayer DIR on color negatives (uses symmetric scalar DIR)')
    parser.add_argument('--no-two-pop-grain',dest='two_pop_grain',action='store_false',default=True,
                        help='Disable two-population density-varying grain on color negatives (uses single-scale area grain)')
    parser.add_argument('--no-bayer-chroma-clean',dest='bayer_chroma_clean',action='store_false',default=True,
                        help='Disable pre-film Bayer noise reduction on RAW inputs')
    parser.add_argument('--raw-noise-version',type=int,choices=(1,2),default=RAW_NOISE_VERSION,
                        help='RAW noise reduction. 1 replays chroma only, 2 adapts color and luminance to measured noise')
    parser.add_argument('--legacy-negative',action='store_true',
                        help='Use the prior standard negative release. Add --no-bayer-chroma-clean for the prior RAW input too.')
    parser.add_argument('--lock',action='append',choices=FIELDS,default=[])
    parser.add_argument('--film-ev',type=float,default=0.)
    parser.add_argument('--print-ev',type=float,default=0.,help='Positive means more exposure on the paper, darkening a print')
    parser.add_argument('--warmth',type=float,default=0.)
    parser.add_argument('--tint',type=float,default=0.)
    parser.add_argument('--scan-exposure',type=float,default=0.,help='Post-development scan exposure (-3..+3 EV)')
    parser.add_argument('--scan-midtones',type=float,default=0.,help='Post-development scan midtones (-100..+100)')
    parser.add_argument('--scan-contrast',type=float,default=0.)
    parser.add_argument('--scan-shadows',type=float,default=0.)
    parser.add_argument('--scan-highlights',type=float,default=0.)
    parser.add_argument('--scan-black-clip',type=float,default=0.)
    parser.add_argument('--scan-white-clip',type=float,default=100.)
    parser.add_argument('--scan-blacks',type=float,default=0.)
    parser.add_argument('--scan-whites',type=float,default=100.)
    parser.add_argument('--scan-shadow-rolloff',type=float,default=0.)
    parser.add_argument('--scan-highlight-rolloff',type=float,default=0.)
    parser.add_argument('--scan-warmth',type=float,default=0.)
    parser.add_argument('--scan-tint',type=float,default=0.)
    parser.add_argument('--scan-saturation',type=float,default=100.)
    parser.add_argument('--scan-sharpen',type=float,default=0.)
    parser.add_argument('--scan-sharpen-radius',type=float,default=1.2)
    parser.add_argument('--scan-sharpen-threshold',type=float,default=0.02)
    parser.add_argument('--scan-grain-smooth',type=float,default=0.)
    parser.add_argument('--scan-chroma-smooth',type=float,default=0.)
    parser.add_argument('--gate',type=float,default=36.,help='Long edge of film in mm')
    parser.add_argument('--seed',type=int,default=137)
    parser.add_argument('--stock-grain',action='store_true',help='Try experimental slide-specific grain strengths. Pixel-area sampling is standard.')
    parser.add_argument('--stock-variant',default=None,help='Experimental registered stock version (e.g. cinestill800t-15d-v1)')
    parser.add_argument('--grain',type=float,default=1.)
    parser.add_argument('--halation',type=float,default=1.)
    parser.add_argument('--diffusion',type=float,default=1.)
    parser.add_argument('--accelerated',action='store_true',help='Use the validated compiled approximation for export')
    parser.add_argument('--plain',action='store_true',help='Turn off all spatial effects')
    parser.add_argument('--edge',type=int,default=None,help='Long edge limit. Default native or the replayed size')
    parser.add_argument('--output-edge',type=int,default=0,help='Post-crop output long edge in pixels (0 = original)')
    parser.add_argument('--quality',type=int,default=96,help='JPEG quality 60..100 (default 96)')
    parser.add_argument('--no-metadata',dest='preserve_metadata',action='store_false',default=True,
                        help='Strip EXIF/GPS/IPTC metadata from exported prints')
    parser.add_argument('--compare',action='store_true',help='Export four combinations to a new folder')
    parser.add_argument('--replay',type=Path,help='Reuse frozen controls without metering or analysis')
    args=parser.parse_args()
    try:
        if args.edge is not None and args.edge<0:parser.error('Use a nonnegative edge length')
        accelerated=args.accelerated
        if args.replay:
            if args.compare: parser.error('Replay takes a single destination')
            if args.slide_view or args.assist is not None or args.auto_exposure or args.raw_exposure:
                parser.error('Replay uses the saved exposure, view and Lab Tech decision')
            data=json.loads(args.replay.read_text())
            recipe=Recipe.parse(data)
            accelerated=data.get('export',{}).get('accelerated',False)
            if accelerated:
                if not matching_renderer(data['export']['implementation_sha256'],recipe.settings.implementation_for(recipe.scene_wb),recipe.settings):
                    raise ValueError('The CPU accelerator differs from this recipe')
            edge=data.get('export',{}).get('edge',0) if args.edge is None else args.edge
            photo=load(args.source,edge=edge,anchor=recipe.anchor,expected=recipe.source,wide_tiff=recipe.settings.wide_tiff,
                       raw_exposure=recipe.settings.raw_exposure,auto_exposure=recipe.settings.auto_exposure,
                       raw_profile_version=recipe.settings.raw_profile_version,
                       one_light=recipe.settings.one_light,daylight_gate=recipe.settings.one_light or recipe.scene_wb is not None,
                       highlight_variant=recipe.settings.highlight_variant,
                       highlight_recovery=recipe.settings.use_highlight_recovery,
                       raw_noise_version=recipe.settings.raw_noise_mode,
                       raw_bradford=recipe.settings.raw_bradford,
                       lens_shading_strength=recipe.settings.lens_shading)
            jobs=[(args.output,recipe)]
        else:
            if args.material!='reversal' and (args.slide_stock!='ektachrome100' or args.slide_view):
                parser.error('Use --material reversal for slide stocks')
            if args.material in ('neutral', 'natural') and args.filter:
                parser.error('Select a film stock for lens filters')
            if args.material!='negative' and args.negative_stock!='portra400':
                parser.error('Use --material negative for negative stocks')
            if args.material!='instant' and args.instant_stock!='fp100c':
                parser.error('Use --material instant for instant stocks')
            if args.material!='bw' and (args.bw_stock!='acros100' or args.bw_filter or args.bw_grade is not None or args.bw_tone or args.bw_split_soft is not None or args.bw_split_hard is not None):
                parser.error('Use --material bw for B&W sheet film stocks and paper controls')
            if args.material!='negative' and args.paper:
                parser.error('Use --material negative for alternate print papers')
            edge=args.edge or 0
            from . import catalog, partial_highlight
            is_raw=args.source.suffix.lower()[1:] in RAWS
            if args.auto_exposure and not is_raw:
                parser.error('--auto-exposure requires a RAW photograph')
            if args.raw_exposure and not is_raw:
                parser.error('--raw-exposure requires a RAW photograph')
            target_stock=(SLIDES[args.slide_stock] if args.material=='reversal'
                          else (NEGATIVES[args.negative_stock] if args.material=='negative'
                                else (INSTANTS[args.instant_stock] if args.material=='instant'
                                      else (args.bw_stock if args.material=='bw' else args.material))))
            dg=catalog.needs_daylight_gate(target_stock,args.one_light,is_raw)
            hl_var=None
            if args.stock_variant:
                from . import variants as _v
                if _v.is_highlight_recovery(args.stock_variant):
                    hl_var=args.stock_variant
            hr_opt = False if args.legacy_negative else args.highlight_recovery
            asym_opt = False if args.legacy_negative else args.asymmetric_dir
            tp_opt = False if args.legacy_negative else args.two_pop_grain
            bcc_opt = False if args.legacy_negative else args.bayer_chroma_clean
            use_hr=hr_opt and not hl_var and not args.stock_grain and partial_highlight.supports_stock(target_stock) and is_raw
            # The negative revision retains its historical fingerprint. New
            # RAW decodes also clean the input when using an older revision.
            noise_mode=args.raw_noise_version if args.bayer_chroma_clean and is_raw else 0
            decoded=load(args.source,with_native=edge==0,one_light=args.one_light,
                         daylight_gate=dg,auto_exposure=args.auto_exposure,raw_exposure=args.raw_exposure or 'camera',
                         highlight_variant=hl_var,highlight_recovery=use_hr,raw_noise_version=noise_mode,
                         raw_bradford=args.raw_bradford,lens_shading_strength=args.lens_shading)
            working,photo=decoded if edge==0 else (decoded,decoded)
            desk=Darkroom(working)
            slide=args.material=='reversal'
            assist=args.assist if args.assist is not None else not (slide or is_raw)
            scan_cfg = scan_mod.ScanFinish(
                exposure=args.scan_exposure, midtones=args.scan_midtones,
                contrast=args.scan_contrast, shadows=args.scan_shadows, highlights=args.scan_highlights,
                black_clip=args.scan_black_clip, white_clip=args.scan_white_clip,
                blacks=args.scan_blacks, whites=args.scan_whites,
                shadow_rolloff=args.scan_shadow_rolloff, highlight_rolloff=args.scan_highlight_rolloff,
                warmth=args.scan_warmth, tint=args.scan_tint, saturation=args.scan_saturation,
                sharpen_amount=args.scan_sharpen, sharpen_radius=args.scan_sharpen_radius,
                sharpen_threshold=args.scan_sharpen_threshold,
                grain_smooth=args.scan_grain_smooth, chroma_smooth=args.scan_chroma_smooth,
            )
            eff_slide_view = args.slide_view or (slide_view.LIGHTBOX if slide else slide_view.LAB_SCAN)
            if not scan_cfg.is_identity and not scan_mod.supports_scan(args.material, eff_slide_view):
                parser.error(scan_mod.unsupported_reason(args.material, eff_slide_view))
            burn_cfg = enlarger_burn.EnlargerBurn(
                grad_ev=args.burn_grad, grad_y=args.burn_grad_y, grad_feather=args.burn_grad_feather,
                grad_angle=args.burn_grad_angle, rad_ev=args.burn_rad, rad_x=args.burn_rad_x,
                rad_y=args.burn_rad_y, rad_radius=args.burn_rad_radius, rad_feather=args.burn_rad_feather,
                rad_invert=args.burn_rad_invert,
            )
            out_space = None if args.output_space in (None, 'srgb') else args.output_space
            settings=Settings(args.material,assist,args.intent,tuple(args.subject) if args.subject else None,
                Controls(args.film_ev,args.print_ev,args.warmth,args.tint),tuple(args.lock),
                PLAIN if args.plain else Finish(args.grain,args.halation,args.diffusion,args.gate,args.seed),
                args.slide_stock,args.negative_stock,args.instant_stock,args.filter=='81C',stock_grain=args.stock_grain,
                lens_filter=None if args.filter=='81C' else args.filter,one_light=args.one_light,paper=args.paper,
                slide_view=eff_slide_view,
                auto_exposure=args.auto_exposure,raw_exposure=args.raw_exposure or 'camera',
                stock_variant=args.stock_variant,
                highlight_recovery=hr_opt,
                asymmetric_dir=asym_opt,
                two_pop_grain=tp_opt,
                bayer_chroma_clean=bcc_opt,
                raw_chroma_clean=bool(noise_mode),raw_noise_version=noise_mode or 1,
                scan=None if scan_cfg.is_identity else scan_cfg,
                chemical_acutance=args.chemical_acutance,
                lens_glass=args.lens_glass,
                dev_process=args.dev_process,
                scene_light=args.scene_light,
                output_space=out_space,
                enlarger_burn=burn_cfg if burn_cfg.is_active else None,
                bw_stock=args.bw_stock,
                bw_filter=args.bw_filter,
                bw_grade=args.bw_grade,
                bw_tone=args.bw_tone,
                bw_split_soft=args.bw_split_soft,
                bw_split_hard=args.bw_split_hard,
                raw_bradford=bool(args.raw_bradford) if is_raw else False,
                lens_shading=args.lens_shading)
            if args.compare:
                if args.material=='neutral':parser.error('Select a film to compare against neutral')
                jobs=[(args.output/(label+'.png'),r) for label,r in desk.comparisons(settings)]
                if edge not in (0,1440):
                    photo=load(args.source,edge=edge,anchor=photo.anchor,expected=photo.digest,
                               raw_exposure=settings.raw_exposure,auto_exposure=settings.auto_exposure,
                               raw_profile_version=settings.raw_profile_version,one_light=args.one_light,daylight_gate=dg,
                               highlight_variant=hl_var,highlight_recovery=use_hr,raw_noise_version=noise_mode,
                               raw_bradford=args.raw_bradford,lens_shading_strength=args.lens_shading)
            else:jobs=[(args.output,desk.resolve(settings))]
        for target,recipe in jobs:
            export(recipe,photo,target,edge=edge,output_edge=args.output_edge,
                   jpeg_quality=args.quality,preserve_metadata=args.preserve_metadata,accelerated=accelerated)
            print(target,json.loads(recipe.evidence)['decision']['reason'],recipe.final.as_dict(),flush=True)
    except (ValueError,OSError,TypeError,KeyError,RuntimeError) as e:parser.error(str(e))

if __name__=='__main__':main()
