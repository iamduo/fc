"""Assemble the offline design study without touching the native app."""
import argparse
import base64
from hashlib import sha256
from itertools import product
import json
from pathlib import Path
import shutil


here = Path(__file__).resolve().parent
root = here.parents[1]
renders = root / '.work/render'
out = root / 'output/Film Computer'


def store(photo, *payloads):
    # Loading local script tags on demand also works with file:// and no server.
    rel = photo.relative_to(renders).as_posix()
    data = [rel, *(base64.b64encode(b).decode('ascii') for b in payloads)]
    asset = out / 'media' / (rel + '.js')
    asset.parent.mkdir(parents=True, exist_ok=True)
    asset.write_text('registerProof(...' + json.dumps(data) + ');\n')


def pack_roll():
    if not (renders / '0.png').is_file():
        raise SystemExit('Run the renderer first. See experiments/proof-standard/README.md.')
    for index in range(10):
        source = renders / f'{index}.png'
        source_bytes = source.read_bytes()
        source_hash = sha256(source_bytes).hexdigest()
        store(source, source_bytes)
        folder = renders / str(index) if index else renders
        for stock, ev, paper, finish in product(range(3), range(5), range(4), range(3)):
            photo = folder / f'{stock}-{ev}-{paper}-{finish}.jpg'
            jpeg = photo.read_bytes()
            recipe = photo.with_suffix('.jpg.film.json').read_bytes()
            settings = json.loads(recipe)
            if (settings['source_sha256'] != source_hash or
                    settings['export']['sha256'] != sha256(jpeg).hexdigest()):
                raise SystemExit(f'Recipe does not match the input and output of {photo}')
            store(photo, jpeg, recipe)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--interface-only', action='store_true', help='reuse previously packed proofs')
    args = parser.parse_args()
    out.mkdir(parents=True, exist_ok=True)
    if not args.interface_only:
        pack_roll()
    for filename in ('assets.js', 'studio.js', 'index.html', 'film.css', 'standard.html',
                     'standard.css', 'artwork.md', 'roll.jpg'):
        shutil.copyfile(here / filename, out / filename)
    shutil.copytree(here / 'plates', out / 'plates', dirs_exist_ok=True)
    print(out / 'index.html')
