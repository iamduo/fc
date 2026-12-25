"""Blender 4.3+ · blender -b --factory-startup -P crystal_model.py -- [crystal_model.glb]

An illustrative AgBr grain. Coordinates are glTF (Y up), artistically enlarged.
The cutaway exaggerates the lattice spacing. Silver and amber distinguish the ions.
"""
from math import sqrt
from pathlib import Path
import sys

import bpy
import bmesh

HEX = [(-.99, -.06), (-.53, -.77), (.54, -.79), (1, .02), (.5, .8), (-.55, .77)]
DEPTH = .145
CUT_X, CUT_Z = -.215, .21
PITCH = .046


def xyz(x, y, z):
    return (x, -z, y)  # Blender uses Z up


def material(name, color, metal, roughness, transmission=0):
    mat = bpy.data.materials.new(name)
    if not mat.node_tree:
        mat.use_nodes = True
    shader = mat.node_tree.nodes.get('Principled BSDF')
    for key, value in [('Base Color', (*color, 1)), ('Metallic', metal), ('Roughness', roughness),
                       ('Transmission Weight', transmission), ('IOR', 1.72)]:
        shader.inputs[key].default_value = value
    return mat


def group(name, parent=None):
    obj = bpy.data.objects.new(name, None)
    obj.empty_display_size = .07
    bpy.context.scene.collection.objects.link(obj)
    obj.parent = parent
    return obj


def platelet(root):
    # Closed profile, rising from the bottom bevel over four shallow growth steps.
    profile = [(.977, -DEPTH), (.993, -.14), (1, -.128), (1, -.035),
               (.991, -.027), (.977, -.022), (.94, -.022), (.934, -.016),
               (.884, -.016), (.878, -.011), (.812, -.011), (.806, -.006),
               (.722, -.006), (.716, 0)]
    bm = bmesh.new()
    previous = None
    for level, (scale, y) in enumerate(profile):
        ring = [bm.verts.new(xyz(scale*x, y, scale*z)) for x, z in HEX]
        if previous is None:
            bm.faces.new(ring)
        else:
            for i in range(6):
                face = bm.faces.new([previous[i-1], ring[i-1], ring[i], previous[i]])
                face.material_index = int(level in (1, 2, 4, 5, 7, 9, 11, 13))
        previous = ring
    bm.faces.new(previous[::-1])
    mesh = bpy.data.meshes.new('Growth terraces')
    bm.to_mesh(mesh)
    bm.free()
    plate = bpy.data.objects.new('Tabular AgBr', mesh)
    bpy.context.scene.collection.objects.link(plate)
    plate.parent = root
    mesh.materials.append(material('AgBr · crystal', (.86, .744, .54), .095, .22, .54))
    mesh.materials.append(material('AgBr · facets', (.975, .856, .653), .30, .16, .30))

    # Cut through the terraces before rounding the exposed edges.
    bpy.ops.mesh.primitive_cube_add(size=2, location=xyz(CUT_X-1, 0, CUT_Z+1))
    cut = bpy.context.object
    mod = plate.modifiers.new('Lattice window', 'BOOLEAN')
    mod.operation, mod.object, mod.solver = 'DIFFERENCE', cut, 'EXACT'
    bpy.context.view_layer.objects.active = plate
    bpy.ops.object.modifier_apply(modifier=mod.name)
    bpy.data.objects.remove(cut, do_unlink=True)
    bevel = plate.modifiers.new('Polished edges', 'BEVEL')
    bevel.width, bevel.segments, bevel.angle_limit = .00165, 3, .25
    bpy.ops.object.modifier_apply(modifier=bevel.name)
    test = bmesh.new()
    test.from_mesh(mesh)
    assert all(edge.is_manifold for edge in test.edges) and test.calc_volume(signed=True) > 0
    test.free()


def spheres(parent, name, radius, mat, centers, segments=20):
    # Share one smooth mesh across instances, so Blender can edit each species together.
    bm = bmesh.new()
    bmesh.ops.create_uvsphere(bm, u_segments=segments, v_segments=segments//2, radius=radius)
    for face in bm.faces:
        face.smooth = True
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.materials.append(mat)
    for index, point in enumerate(centers, 1):
        obj = bpy.data.objects.new(f'{name} {index:03d}', mesh)
        bpy.context.scene.collection.objects.link(obj)
        obj.parent, obj.location = parent, xyz(*point)


def inside(x, z, margin):
    for (a, b), (c, d) in zip(HEX, HEX[1:]+HEX[:1]):
        if (c-a)*(z-b)-(d-b)*(x-a) < margin*((c-a)**2+(d-b)**2)**.5:
            return False
    return True


def build(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    root = group('Film Computer · Silver halide')
    root['description'] = 'Illustrative AgBr cutaway. Ion sizes and spacing exaggerated for visibility.'
    platelet(root)
    ions = [[], []]
    for i in range(17):
        x = CUT_X - .027 - i*PITCH
        for j in range(13):
            z = CUT_Z + .027 + j*PITCH
            if inside(x, z, .030):
                for k in range(3):
                    ions[(i+j+k) % 2].append((x, -DEPTH/2+(k-1)*PITCH, z))
    assert len(ions[0]) == len(ions[1])
    lattice = group('AgBr · lattice cutaway', root)
    spheres(lattice, 'Ag+', .0195, material('Silver ions', (.67, .76, .88), .76, .23), ions[0])
    spheres(lattice, 'Br-', .026, material('Bromide ions', (.99, .42, .089), .12, .19, .34), ions[1])

    # A tetrahedral four-atom silver nucleus touching the top terrace.
    r = .044
    h = r/sqrt(3)
    cluster = [(.39-r, r, .24+h), (.39+r, r, .24+h), (.39, r, .24-2*h),
               (.39, r*(1+sqrt(8/3)), .24)]
    spheres(group('Sensitivity site', root), 'Ag', r,
            material('Metallic silver', (.965, .968, .99), 1, .12), cluster, 48)
    bpy.ops.export_scene.gltf(filepath=str(path), export_format='GLB', export_yup=True,
                              export_extras=True, export_texcoords=False)
    print('Ag+, Br-, Ag:', len(ions[0]), len(ions[1]), len(cluster))


if __name__ == '__main__':
    args = sys.argv[sys.argv.index('--')+1:] if '--' in sys.argv else []
    build(Path(args[0]).resolve() if args else Path(__file__).with_suffix('.glb'))
