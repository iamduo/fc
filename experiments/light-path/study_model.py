"""Render the neutral carrier and three blank records for the exposure viewer.

Blender 5.3, Cycles. The orthographic camera also defines the transforms used
for compositing the three live images. One scene unit represents a millimetre.
"""
import json
import math
from pathlib import Path
import sys

import bpy
from bpy_extras.object_utils import world_to_camera_view
from mathutils import Vector


args = sys.argv[sys.argv.index('--')+1:]
target = Path(args[0]).resolve()
width = int(args[1]) if len(args)>1 else 3600
samples = int(args[2]) if len(args)>2 else 64
target.mkdir(parents=True, exist_ok=True)
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'CYCLES'
scene.cycles.samples = samples
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 8
scene.cycles.transmission_bounces = 6
scene.cycles.transparent_max_bounces = 12
scene.cycles.sample_clamp_indirect = 3.0
scene.render.resolution_x = width
scene.render.resolution_y = width//2
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = 'PNG'
scene.render.image_settings.color_mode = 'RGB'
scene.view_settings.view_transform = 'AgX'
scene.view_settings.exposure = .47
scene.view_settings.look = 'AgX - Medium High Contrast'
world = bpy.data.worlds.new('Studio')
scene.world = world
world.color = (2.24, 2.24, 2.22)

focus = Vector((0, 0, 16.0))
angle = math.radians(26)
yaw = math.radians(-22)
eye = Vector((math.sin(yaw)*math.cos(angle), -math.cos(yaw)*math.cos(angle), math.sin(angle)))
bpy.ops.object.camera_add(location=focus+eye*180)
camera = bpy.context.object
camera.data.type = 'ORTHO'
camera.data.ortho_scale = 112  # include room for the cast shadow
camera.rotation_euler = (-eye).to_track_quat('-Z','Y').to_euler()
camera.data.clip_end = 600
scene.camera = camera


def area(name, location, size, energy, color=(1,1,1)):
    bpy.ops.object.light_add(type='AREA', location=location)
    obj = bpy.context.object
    obj.name = name
    obj.rotation_euler = (focus-obj.location).to_track_quat('-Z','Y').to_euler()
    lamp = obj.data
    lamp.shape = 'RECTANGLE'
    lamp.size, lamp.size_y = size
    lamp.energy = energy
    lamp.color = color


area('Window', (-62, 8, 119), (35, 54), 149000, (1, .968, .93))
area('Rim', (35, 92, 52), (12, 58), 15000, (.95, .98, 1))
area('Fill', (55, -40, 60), (54, 54), 14000)
area('Card', (-4, -52, 35), (60, 4), 1850)


def material(name, color, rough, metal=0, transparent=0, glass=0):
    mat = bpy.data.materials.new(name)
    if not mat.node_tree:
        mat.use_nodes = True
    tree = mat.node_tree
    bsdf = tree.nodes['Principled BSDF']
    bsdf.inputs['Base Color'].default_value = (*color, 1)
    bsdf.inputs['Roughness'].default_value = rough
    bsdf.inputs['Metallic'].default_value = metal
    bsdf.inputs['Transmission Weight'].default_value = glass
    bsdf.inputs['IOR'].default_value = 1.48
    if transparent:
        mix = tree.nodes.new('ShaderNodeMixShader')
        clear = tree.nodes.new('ShaderNodeBsdfTransparent')
        mix.inputs[0].default_value = transparent
        tree.links.new(bsdf.outputs[0], mix.inputs[1])
        tree.links.new(clear.outputs[0], mix.inputs[2])
        tree.links.new(mix.outputs[0], tree.nodes['Material Output'].inputs['Surface'])
    return mat


def slab(name, xyz, sizes, mat, radius=0, rim=None):
    bpy.ops.mesh.primitive_cube_add(size=1, location=xyz)
    obj = bpy.context.object
    obj.name = name
    obj.dimensions = sizes
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    obj.data.materials.append(mat)
    if rim:
        obj.data.materials.append(rim)
        for face in obj.data.polygons:
            if abs(face.normal.z)<.5:
                face.material_index = 1
    if radius:
        bevel(obj, radius)
    return obj


def bevel(obj, radius):
    cut = obj.modifiers.new('Edge', 'BEVEL')
    cut.width, cut.segments = radius, 5
    cut.harden_normals = True
    obj.modifiers.new('Weighted normals', 'WEIGHTED_NORMAL')


paper = material('Sweep', (.93,.925,.89), .89)
slab('Sweep', (0, 0, -1), (2400, 2400, 2), paper)
base = material('Mask', (.32,.079,.014), .24, .035, .22, .48)
stock = slab('35 mm support', (0, 0, .44), (38, 35, .38), base)
for sign in [-1,1]:
    for k in range(8):
        hole = slab('Punch', ((k-3.5)*4.75, 14.9*sign, .44), (2.78, 1.91, 2), base, .28)
        mod = stock.modifiers.new('Perforation', 'BOOLEAN')
        mod.object = hole
        mod.operation = 'DIFFERENCE'
        bpy.context.view_layer.objects.active = stock
        bpy.ops.object.modifier_apply(modifier=mod.name)
        bpy.data.objects.remove(hole, do_unlink=True)
bevel(stock, .063)

ink = material('Edge print', (.88,.43,.125), .47)
for text, x, y, size in [('FILM COMPUTER  400', -17.1,-16.67,1.27),
                         ('12  >', 12,-16.67,1.17), ('12A', -.4,-16.67,1.03),
                         ('35 MM', -17,16.6,1.0), ('FILM COMPUTER', 5.2,16.6,1.05)]:
    bpy.ops.object.text_add(location=(x,y,.636))
    font = bpy.context.object.data
    font.body, font.size, font.align_y = text, size, 'CENTER'
    font.space_character = 1.22
    font.materials.append(ink)
for i in range(68):
    if (i*37)%11<3:
        continue
    slab('Edge code', (-10+.194*i, 16.63, .64), (.062+.038*(i%3),.73,.01), ink)

wall = material('Edge', (.043,.05,.05), .103, .68, .018, .18)
skin = material('Gelatin', (.085,.108,.108), .31, .13, .58, .37)
frames = []
for index, z in enumerate([33.7,19.2,4.7]):
    slab(('Blue','Green','Red')[index], (0,0,z-.18), (36.9,24.9,.36), skin, .114, wall)
    frames.append([(x,y,z) for x,y in [(-18,12),(18,12),(-18,-12),(18,-12)]])

bpy.context.view_layer.update()


def projected(point):
    p = world_to_camera_view(scene, camera, Vector(point))
    return [round((p.x-.5)*104,6), round((.5-p.y)*52,6)]


transforms = [[projected(p) for p in frame] for frame in frames]
(target/'section.json').write_text(json.dumps(transforms)+'\n')
scene.render.filepath = str(target/'section.png')
bpy.ops.render.render(write_still=True)
