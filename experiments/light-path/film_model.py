"""Export two freestanding glTF 2.0 models of the light path's exploded 35 mm frame."""
from io import BytesIO
from pathlib import Path
import json
import struct

import numpy as np
from PIL import Image, ImageDraw, ImageFont
from scipy.spatial import Delaunay

SPAN = .45833       # half width across film, in units of one frame pitch
PITCH = .038        # glTF uses metres
BEVEL = .00065
LEVELS = (.129, 0, -.129, -.155)
RECORDS = ((58, 136, 253), (26, 185, 133), (239, 70, 37), (239, 138, 64))
DYES = ((251, 181, 49), (241, 48, 113), (47, 192, 221), (242, 94, 22))


def perimeter(x, y, w, h, r, hole):
    """Walk a rounded rectangle with solid on the right. Return points and outward normals."""
    corners = np.array([[1, 1], [-1, 1], [-1, -1], [1, -1]]) * [w-r, h-r]
    points, normals = [], []
    for i, center in enumerate(corners):
        a = np.linspace(i, i+1, 9) * np.pi/2
        n = np.stack([np.cos(a), np.sin(a)], axis=1)
        end = corners[(i+1) % 4] + r*n[-1]
        arc = center + r*n
        steps = int(np.ceil(np.linalg.norm(end - arc[-1]) / .009))
        points.extend([arc, np.linspace(arc[-1], end, steps+1)[1:-1]])
        normals.extend([n, np.tile(n[-1], (steps-1, 1))])
    p = np.vstack(points) + [x, y]
    n = np.vstack(normals)
    return (p, -n) if hole else (p[::-1], n[::-1])


def mesh(thickness):
    """Closed indexed shell with shared vertices from face through bevel to wall."""
    holes = [perimeter((i+.5)/8-.5, sign*(SPAN-.074), .036, .024, .006, True)
             for i in range(8) for sign in (-1, 1)]
    loops = [perimeter(0, 0, .5, SPAN, .0015, False)] + holes
    p, n = [np.vstack(group) for group in zip(*loops)]
    lengths = np.cumsum([len(loop[0]) for loop in loops])
    nxt = np.arange(len(p)) + 1
    nxt[lengths-1] = np.r_[0, lengths[:-1]]

    def distance(uv):
        u, v = uv.T
        du = np.abs((u+.5) % .125 - .0625) - .030
        dv = np.abs(np.abs(v) - (SPAN-.074)) - .018
        return np.hypot(du.clip(min=0), dv.clip(min=0)) - .006

    grid = np.mgrid[-.49:.49:95j, -.448:.448:87j].reshape(2, -1).T
    face = np.vstack((p-BEVEL*n, grid[distance(grid) > .004]))
    tris = Delaunay(face).simplices
    tris = tris[distance(face[tris].mean(axis=1)) > BEVEL]
    faces = [tris[:, ::-1], tris + len(face)]
    planes = [face, face]
    depth = [np.zeros(len(face)), np.full(len(face), -thickness)]
    normals = [np.tile([0, 0, sign], (len(face), 1)) for sign in (1, -1)]

    # Sweep a quarter circle at each lip, with the straight wall joining them.
    angles = np.linspace(0, np.pi/2, 5)[1:]
    rings = [0]
    for sign in (1, -1):
        for angle in angles[::sign]:
            rings.append(2*len(face) + (len(rings)-1)*len(p))
            a, b = np.sin(angle), np.cos(angle)
            planes.append(p + (a-1)*BEVEL*n)
            depth.append(np.full(len(p), (b-1)*BEVEL*sign - (thickness if sign < 0 else 0)))
            normals.append(np.column_stack((n*a, np.full(len(p), sign*b))))
    rings.append(len(face))
    for top, bottom in zip(rings, rings[1:]):
        i = np.arange(len(p))
        faces.extend((np.c_[top+i, bottom+i, top+nxt], np.c_[top+nxt, bottom+i, bottom+nxt]))

    # Rotate in the film plane, then curl. Apply the inverse transpose to normals.
    c, s = np.cos(.29), np.sin(.29)
    rotation = np.array([[c, -s], [s, c]])
    uv = np.vstack(planes)
    x, z = (uv @ rotation).T
    pos = np.c_[x, .127*x*x + np.concatenate(depth), z] * PITCH
    flat = np.vstack(normals)
    nx, nz = (flat[:, :2] @ rotation).T
    ny = flat[:, 2]
    normal = np.c_[nx - .254*x*ny, ny, nz]
    normal /= np.linalg.norm(normal, axis=1)[:, None]
    return pos.astype('<f4'), normal.astype('<f4'), (uv/[1, 2*SPAN]+.5).astype('<f4'), np.vstack(faces)


def verify(pos, normal, uv, triangles):
    # Every edge must have one reverse, including the exact seam of each perforation.
    edges = np.stack([triangles, np.roll(triangles, -1, axis=1)], axis=2).reshape(-1, 2)
    ordered = np.sort(edges[:, 0].astype('i8') * len(pos) + edges[:, 1])
    assert np.array_equal(ordered, np.sort(edges[:, 1].astype('i8') * len(pos) + edges[:, 0]))
    assert len(np.unique(ordered)) == len(edges) and len(pos) - len(edges)//2 + len(triangles) == 2 - 2*16
    a, b, c = pos[triangles].transpose(1, 0, 2)
    assert (np.sum(np.cross(b-a, c-a) * normal[triangles].mean(axis=1), axis=1) > 0).all()
    assert uv.min() >= 0 and uv.max() <= 1 and len(pos) <= 65536


def strip(name, rgb, plane, developed, rng):
    """Schematic tints on the engine's luminance records, with edge printing and fine grain."""
    w, h = 2000, round(4000 * SPAN)
    ink = np.array(rgb, 'f')
    rail = np.rint(ink * .57 + 7).astype(int)
    image = Image.new('RGB', (w, h), tuple(rail))
    if plane is None:
        window = Image.new('RGB', (1896, 1264), rgb)
    else:
        density = np.asarray(plane, 'f')[:, :, None] / 255
        color = 255 - (255-ink)*density if developed else ink*density + 7*(1-density)
        window = Image.fromarray(color.round().astype('u1')).resize((1896, 1264), Image.Resampling.LANCZOS)
    mask = Image.new('L', window.size)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, 1895, 1263), 10, fill=255)
    image.paste(window, (52, (h-1264)//2), mask)
    draw = ImageDraw.Draw(image)
    font = ImageFont.load_default(size=42)
    line = (255, 228, 187)
    # Supersample the five round-capped strokes of the cinema.html wordmark.
    mark = Image.new('RGBA', (192, 162))
    pen = ImageDraw.Draw(mark)
    strokes = [(1, 14, 2, '#9e89ff'), (7, 18, 5, '#5ebdff'), (13, 21, 10, '#74e7bf'),
               (19, 24, 15, '#ffcf7a'), (25, 27, 20, '#ff815d')]
    for start, end, top, color in strokes:
        points = [(start*6+4, 144), (end*6+4, top*6)]
        pen.line(points, color, width=16)
        for x, y in points:
            pen.ellipse((x-8, y-8, x+8, y+8), color)
    mark = mark.resize((48, 41), Image.Resampling.LANCZOS)
    image.paste(mark, (52, 31), mark)
    for x, y, label in [(111, 50, 'FILM COMPUTER  400'), (1760, 50, '12'),
                        (52, h-50, '12 A'), (278, h-50, name)]:
        draw.text((x, y), label, line, font, anchor='lm')
    draw.polygon([(1890, 32), (1928, 50), (1890, 68)], line)
    for i in range(48):
        x = 1260 + i*14
        draw.rectangle((x, h-66, x + (4, 8, 3, 4, 7, 2, 7)[i%7], h-34), line)
    grain = rng.normal(0, 2.4, (h, w, 1)).astype('f')
    return Image.fromarray(np.clip(np.asarray(image) + grain, 0, 255).astype('u1'))


def build(source, destination, developed=False):
    pack = bytearray()
    doc = dict(asset={'version': '2.0', 'generator': 'Film Computer'}, scene=0,
               scenes=[dict(name='Film Computer 400', nodes=list(range(4)))],
               nodes=[], meshes=[], accessors=[], bufferViews=[], materials=[], textures=[], images=[],
               samplers=[dict(wrapS=33071, wrapT=33071)],
               extensionsUsed=['KHR_materials_clearcoat', 'KHR_materials_transmission'])

    def add(table, **values):
        doc[table].append(values)
        return len(doc[table])-1

    def store(data, **options):
        pack.extend(b'\0' * (-len(pack) % 4))
        view = add('bufferViews', buffer=0, byteOffset=len(pack), byteLength=len(data), **options)
        pack.extend(data)
        return view

    def accessor(a):
        if a.ndim == 1:
            return add('accessors', bufferView=store(a.tobytes(), target=34963), componentType=5123,
                       type='SCALAR', count=len(a))
        return add('accessors', bufferView=store(a.tobytes(), target=34962), componentType=5126,
                   type=f'VEC{a.shape[1]}', count=len(a), min=a.min(0).tolist(), max=a.max(0).tolist())

    def texture(image, name):
        stream = BytesIO()
        image.save(stream, format='JPEG', quality=94, subsampling=0, optimize=True)
        src = add('images', bufferView=store(stream.getvalue()), mimeType='image/jpeg', name=name)
        return dict(index=add('textures', sampler=0, source=src))

    film, base = mesh(.0035), mesh(.009)
    for shell in (film, base):
        verify(*shell)
    assert all(np.array_equal(a, b) for a, b in zip(film[1:], base[1:]))
    normal, uv, indices = accessor(film[1]), accessor(film[2]), accessor(film[3].astype('<u2').ravel())
    emulsion, backing = accessor(film[0]), accessor(base[0])
    rng = np.random.default_rng(400)
    rough = np.clip(rng.normal(175, 16, (704, 768)), 0, 255).astype('u1')
    finish = texture(Image.fromarray(rough).convert('RGB'), 'Gelatin finish')
    mode = 'dyes' if developed else 'records'
    names = ('YELLOW', 'MAGENTA', 'CYAN', 'BASE') if developed else ('BLUE', 'GREEN', 'RED', 'BASE')
    atlas = Image.open(source / (mode + '.webp')).convert('L')
    w, h = atlas.width, atlas.height//3
    assert 2*w == 3*h and atlas.height == h*3
    for i, name in enumerate(names):
        plane = atlas.crop((0, i*h, w, (i+1)*h)) if i < 3 else None
        albedo = strip(name, (DYES if developed else RECORDS)[i], plane, developed, rng)
        pbr = dict(baseColorTexture=texture(albedo, name), metallicFactor=0,
                   metallicRoughnessTexture=finish, roughnessFactor=.42 if i < 3 else .32)
        coat = dict(KHR_materials_clearcoat=dict(clearcoatFactor=.32, clearcoatRoughnessFactor=.16))
        if i == 3:
            coat['KHR_materials_transmission'] = dict(transmissionFactor=.36)
        add('materials', name=name, pbrMetallicRoughness=pbr, extensions=coat)
        attrs = dict(POSITION=emulsion if i < 3 else backing, NORMAL=normal, TEXCOORD_0=uv)
        add('meshes', name=name, primitives=[dict(attributes=attrs, material=i, indices=indices)])
        add('nodes', name=name, mesh=i, translation=[0, LEVELS[i]*PITCH, 0])

    pack.extend(b'\0' * (-len(pack) % 4))
    doc['buffers'] = [dict(byteLength=len(pack))]
    header = json.dumps(doc, separators=(',', ':'), allow_nan=False).encode()
    header += b' ' * (-len(header) % 4)
    with destination.open('wb') as out:
        out.write(struct.pack('<4sII', b'glTF', 2, 28+len(header)+len(pack)))
        for tag, chunk in [(b'JSON', header), (b'BIN\0', pack)]:
            out.write(struct.pack('<I4s', len(chunk), tag))
            out.write(chunk)


if __name__ == '__main__':
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--source', type=Path, default=Path(__file__).resolve().parent)
    parser.add_argument('--output', type=Path, default=Path.cwd())
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    build(args.source, args.output / 'Cinema-Portra.glb')
    build(args.source, args.output / 'Cinema-Portra-Dyes.glb', developed=True)
