"""Render the public-RAW comparison showcase for spectral layered-transport halation.

Mirrors the exact 7 contact sheets of ``cinestill800t_raw_examples.md`` using
the spectral layered-transport candidate on CineStill 800T tiles, plus direct
side-by-side ablation sheets (Zero / Current v1 / TIR-only / Spectral+2-Gauss /
Spectral+TIR) on Reno Arch (p36), Concert Hall (p18), and Rain at Night (p05).
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import numpy as np
from PIL import Image, ImageDraw, ImageFont

from filmcomputer import balance, darkroom, photo
from filmcomputer.types import Controls
from research import spectral_halation as sh

MAIN_REPO = Path('/Users/duo/Documents/ChatGPT/filmcomputer')


def get_font(size: int):
    for p in ('/System/Library/Fonts/SFNSMono.ttf', '/System/Library/Fonts/Menlo.ttc',
              '/System/Library/Fonts/Helvetica.ttc'):
        if Path(p).is_file():
            try:
                return ImageFont.truetype(p, size)
            except Exception:
                pass
    return ImageFont.load_default()


def load_metadata():
    for base in (Path('.'), MAIN_REPO):
        src_p = base / '.work/cache/sources.json'
        if src_p.is_file():
            sources = json.loads(src_p.read_text())
            break
    else:
        raise FileNotFoundError('Could not locate .work/cache/sources.json')

    credits = {}
    for base in (Path('.'), MAIN_REPO):
        cred_p = base / 'results/credits.json'
        if cred_p.is_file():
            items = json.loads(cred_p.read_text())
            credits = {item['id']: item for item in items if isinstance(item, dict) and 'id' in item}
            break
    return sources, credits


def save_grid(out_path: Path, title: str, tiles: list[tuple[str, str, Image.Image]], cols: int = 2,
              tw_max: int = 760, th_max: int = 620, quality: int = 92) -> None:
    font_title = get_font(22)
    font_label = get_font(16)
    font_sub = get_font(13)
    w0, h0 = tiles[0][2].size
    tw = tw_max
    th = int(tw * h0 / w0)
    if th > th_max:
        th = th_max
        tw = int(th * w0 / h0)
    pad, label_h, header_h = 16, 44, 54
    rows = (len(tiles) + cols - 1) // cols
    W = pad + cols * (tw + pad)
    H = header_h + rows * (th + label_h + pad) + pad
    canvas = Image.new('RGB', (W, H), (17, 18, 20))
    draw = ImageDraw.Draw(canvas)
    draw.text((pad, 15), title, fill=(230, 232, 236), font=font_title)
    for i, (label, sub, im) in enumerate(tiles):
        r, col = divmod(i, cols)
        x = pad + col * (tw + pad)
        y = header_h + r * (th + label_h + pad)
        canvas.paste(im.resize((tw, th), Image.Resampling.LANCZOS), (x, y))
        draw.rectangle([x, y, x + tw - 1, y + th - 1], outline=(48, 50, 56), width=1)
        draw.text((x + 2, y + th + 6), label, fill=(245, 245, 247), font=font_label)
        draw.text((x + 2, y + th + 25), sub, fill=(158, 162, 170), font=font_sub)
    canvas.save(out_path, quality=quality, subsampling=0)
    print('Saved', out_path.name, canvas.size, flush=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--out-dir', type=Path, required=True)
    ap.add_argument('--mode', default='v3', choices=('v3', 'v2', *sh.MODES))
    args = ap.parse_args()
    out_dir: Path = args.out_dir
    out_dir.mkdir(parents=True, exist_ok=True)
    sources, credits = load_metadata()

    raw_cache: dict[tuple[str, bool, int], photo.Photo] = {}

    def load_raw(key: str, one_light: bool = False, edge: int = 1100) -> photo.Photo:
        ck = (key, one_light, edge)
        if ck not in raw_cache:
            raw_cache[ck] = photo.load(Path(sources[key]['path']), edge=edge, one_light=one_light)
        return raw_cache[ck]

    def render_tile(
        key: str,
        *,
        material: str = 'negative',
        neg: str = 'portra400',
        one_light: bool = False,
        filt: str | None = None,
        halation: float = 0.7,
        grain: float = 0.7,
        diffusion: float = 1.0,
        gate: float = 36.0,
        warmth: float = 0.0,
        edge: int = 1100,
        crop_box: tuple[float, float, float, float] | None = None,
        halo_mode: str | None = None,
    ) -> Image.Image:
        m = halo_mode or args.mode
        daylight_gate = one_light or (material == 'negative' and neg == 'cinestill800t' and m == 'v3')
        ph = load_raw(key, one_light=daylight_gate, edge=edge)
        if material == 'negative' and neg == 'cinestill800t' and m not in ('v2', 'v3'):
            lin = sh.render(
                ph.rgb,
                mode=m,
                controls=Controls(warmth=warmth),
                halation=halation,
                diffusion=diffusion,
                grain=grain,
                gate_mm=gate,
                seed=137,
                one_light=one_light,
                filter_code=filt,
            )
        else:
            s = darkroom.Settings(
                material=material, negative_stock=neg, assist=False, one_light=one_light,
                filter_81c=(filt == '81C'), lens_filter=None if filt == '81C' else filt,
                manual=Controls(warmth=warmth),
                finish=darkroom.Finish(grain=grain, halation=halation, diffusion=diffusion, gate_mm=gate, seed=137),
            )
            r = darkroom.Darkroom(ph).resolve(s)
            lin = r.full_frame(ph, accelerated=True)
        if crop_box is not None:
            h, w = lin.shape[:2]
            x0, y0, x1, y1 = crop_box
            lin = lin[int(y0 * h):int(y1 * h), int(x0 * w):int(x1 * w)]
        srgb = np.rint(photo.encode_srgb(np.clip(lin, 0, 1)) * 255).astype(np.uint8)
        return Image.fromarray(srgb)

    def make_sheet(filename: str, title: str, key: str, panels: list[tuple[str, str, dict]], cols: int = 2):
        c = credits.get(key, {})
        author = c.get('author') or c.get('photographer') or ''
        lic = c.get('license') or 'CC BY-SA 4.0'
        src_name = Path(sources[key]['path']).name
        subtitle = f'{title}  ·  {src_name}' + (f'  ·  {author} ({lic})' if author else '')
        tiles = [(lbl, sub, render_tile(key, **kw)) for lbl, sub, kw in panels]
        save_grid(out_dir / filename, subtitle, tiles, cols=cols)

    # Matching sheets 1–6 (exact mirror of cinestill800t_raw_examples.md)
    make_sheet('01_night_rain_p05.jpg', '1. Rain at Night (Mixed Streetlight · Spectral TIR)', 'p05', [
        ('Neutral (sRGB)', 'Camera WB · No film', dict(material='neutral', grain=0, halation=0, diffusion=0)),
        ('Portra 400 · Balanced', 'Camera WB · Daylight negative', dict(neg='portra400')),
        ('CineStill 800T · Balanced (Spectral TIR)', 'Camera WB · 4600 K lab enlarger · Halation 0.7', dict(neg='cinestill800t')),
        ('CineStill 800T · One-light (Spectral TIR)', 'Daylight RAW gate · Strict 3200 K · Halation 0.7', dict(neg='cinestill800t', one_light=True)),
    ])

    make_sheet('02_night_athens_p24.jpg', '2. Athens at Night (Warm Tungsten · Spectral TIR)', 'p24', [
        ('Portra 400 · Balanced', 'Camera WB · Neutralized', dict(neg='portra400')),
        ('Portra 400 · One-light', 'Raw daylight gate → warm tungsten cast', dict(neg='portra400', one_light=True)),
        ('CineStill 800T · Balanced (Spectral TIR)', 'Camera WB · 4600 K lab enlarger · Halation 0.7', dict(neg='cinestill800t')),
        ('CineStill 800T · One-light (Spectral TIR)', 'Raw daylight gate · Strict 3200 K · Halation 0.7', dict(neg='cinestill800t', one_light=True)),
    ])

    make_sheet('03_halation_reno_p36.jpg', '3. Reno Arch (Neon & Halation Sweep · Spectral TIR)', 'p36', [
        ('CineStill 800T · Halation 0.0', 'Balanced · Bare emulsion MTF only', dict(neg='cinestill800t', halation=0.0, halo_mode='zero')),
        ('CineStill 800T · Halation 0.7 (Spectral TIR)', 'Balanced · Spectral stack + TIR ring · 36 mm', dict(neg='cinestill800t', halation=0.7)),
        ('CineStill 800T · Halation 1.4 (Spectral TIR)', 'Balanced · Strong halo return · 36 mm', dict(neg='cinestill800t', halation=1.4)),
        ('CineStill 800T · Halation 2.0 (Spectral TIR)', 'Balanced · Max halo (2.0×) · 16 mm gate', dict(neg='cinestill800t', halation=2.0, gate=16.0)),
    ])

    make_sheet('04_mixed_portrait_p02.jpg', '4. Lamplit Portrait (Mixed Light · Spectral TIR)', 'p02', [
        ('Portra 400 · Balanced', 'Camera WB · Reference portrait stock', dict(neg='portra400')),
        ('CineStill 800T · Balanced (Spectral TIR)', 'Camera WB · 4600 K lab enlarger', dict(neg='cinestill800t')),
        ('CineStill 800T · One-light (Spectral TIR)', 'Raw daylight gate · Strict 3200 K enlarger', dict(neg='cinestill800t', one_light=True)),
        ('CineStill 800T · One-light + 85B (Spectral TIR)', 'Raw daylight gate + 85B amber lens filter', dict(neg='cinestill800t', one_light=True, filt='85B')),
    ])

    make_sheet('05_tungsten_hall_p18.jpg', '5. Concert Hall (Deep Tungsten · Spectral TIR)', 'p18', [
        ('Portra 400 · Balanced', 'Camera WB (acts like built-in filter)', dict(neg='portra400')),
        ('Portra 400 · One-light', 'Raw tungsten light on daylight film → orange', dict(neg='portra400', one_light=True)),
        ('Portra 400 · One-light + 80A', 'Blue 80A glass filter rescues tungsten (+2 stops)', dict(neg='portra400', one_light=True, filt='80A')),
        ('CineStill 800T · One-light (Spectral TIR)', '3200 K tungsten film · Natively balanced', dict(neg='cinestill800t', one_light=True)),
    ])

    make_sheet('06_daylight_85b_p17.jpg', '6. Greek Fishing Boats (Daylight · 85B · Spectral TIR)', 'p17', [
        ('Portra 400 · Balanced', 'Daylight reference stock', dict(neg='portra400')),
        ('CineStill 800T · Balanced (Spectral TIR)', '4600 K lab enlarger (subtle cool lean)', dict(neg='cinestill800t')),
        ('CineStill 800T · One-light (Spectral TIR)', 'Unfiltered 3200 K film in daylight → cyan-blue', dict(neg='cinestill800t', one_light=True)),
        ('CineStill 800T · One-light + 85B (Spectral TIR)', 'Amber 85B glass filter rescues daylight (+⅔ stop)', dict(neg='cinestill800t', one_light=True, filt='85B')),
    ])

    # Matching sheet 7 (exact same crop boxes at edge=1600)
    p36_box = (0.14, 0.14, 0.56, 0.44)
    p18_box = (0.18, 0.62, 0.58, 0.90)
    tiles7 = [
        ('p36 · Portra 400 (Halation 0.7)', 'Anti-halation backing (2.2% R return)',
         render_tile('p36', neg='portra400', halation=0.7, gate=36, edge=1600, crop_box=p36_box)),
        ('p36 · 800T Spectral TIR (Halation 0.7)', 'Default remjet-free · TIR ring + plate',
         render_tile('p36', neg='cinestill800t', halation=0.7, gate=36, edge=1600, crop_box=p36_box)),
        ('p36 · 800T Spectral TIR (Halation 1.5)', 'Strong halo · 36 mm gate',
         render_tile('p36', neg='cinestill800t', halation=1.5, gate=36, edge=1600, crop_box=p36_box)),
        ('p18 · 800T One-light · Spectral TIR (1.4)', 'White globe lamps · TIR ring on dark wall',
         render_tile('p18', neg='cinestill800t', halation=1.4, gate=36, edge=1600, crop_box=p18_box, one_light=True)),
    ]
    save_grid(out_dir / '07_halation_detail.jpg', '7. Halation & Grain Close-Up Crops (Spectral TIR)  ·  36 mm gate',
              tiles7, cols=2, tw_max=760, th_max=500, quality=93)

    # Extra A/B ablation sheet 9: Reno Arch (p36) — Current v1 vs TIR-only vs Spectral+2-Gauss vs Spectral+TIR
    tiles9 = [
        ('Current v1 (2-Gaussian RGB)', 'Halation 1.2 · σ=105/273 µm · (34%, 3.2%, 0.2%)',
         render_tile('p36', neg='cinestill800t', halation=1.2, gate=16, edge=1600, crop_box=p36_box, halo_mode='current')),
        ('TIR PSF only (RGB)', 'Halation 1.2 · Same v1 RGB ratios · TIR ring + plate',
         render_tile('p36', neg='cinestill800t', halation=1.2, gate=16, edge=1600, crop_box=p36_box, halo_mode='tir_rgb')),
        ('Spectral + 2-Gaussian', 'Halation 1.2 · 81-band stack LUT · v1 Gaussian PSF',
         render_tile('p36', neg='cinestill800t', halation=1.2, gate=16, edge=1600, crop_box=p36_box, halo_mode='spectral_gauss')),
        ('Spectral + TIR (cinestill800t-v2)', 'Halation 1.2 · 81-band stack LUT · 5-Gauss TIR + plate',
         render_tile('p36', neg='cinestill800t', halation=1.2, gate=16, edge=1600, crop_box=p36_box, halo_mode='v2')),
    ]
    save_grid(out_dir / '09_ablation_reno_p36.jpg', 'A/B Ablation: Reno Arch Marquee (p36.cr2 · 16 mm gate · Halation 1.2)',
              tiles9, cols=2, tw_max=760, th_max=500, quality=93)

    # Extra A/B ablation sheet 10: Concert Hall (p18) & Rain at Night (p05) — Current v1 vs Spectral TIR
    p05_box = (0.30, 0.20, 0.72, 0.56)
    tiles10 = [
        ('p18 · Current v1 (2-Gaussian RGB)', 'One-light · Halation 1.4 · 16 mm gate',
         render_tile('p18', neg='cinestill800t', halation=1.4, gate=16, edge=1600, crop_box=p18_box, one_light=True, halo_mode='current')),
        ('p18 · cinestill800t-v2 (Spectral TIR)', 'One-light · Halation 1.4 · 16 mm gate',
         render_tile('p18', neg='cinestill800t', halation=1.4, gate=16, edge=1600, crop_box=p18_box, one_light=True, halo_mode='v2')),
        ('p05 · Current v1 (2-Gaussian RGB)', 'One-light · Halation 1.4 · 16 mm gate',
         render_tile('p05', neg='cinestill800t', halation=1.4, gate=16, edge=1600, crop_box=p05_box, one_light=True, halo_mode='current')),
        ('p05 · cinestill800t-v2 (Spectral TIR)', 'One-light · Halation 1.4 · 16 mm gate',
         render_tile('p05', neg='cinestill800t', halation=1.4, gate=16, edge=1600, crop_box=p05_box, one_light=True, halo_mode='v2')),
    ]
    save_grid(out_dir / '10_ablation_p18_p05.jpg', 'Direct A/B: Current v1 vs. Spectral TIR (p18.arw & p05.cr2 · 16 mm gate)',
              tiles10, cols=2, tw_max=760, th_max=500, quality=93)

    print('ALL DONE', flush=True)


if __name__ == '__main__':
    main()
