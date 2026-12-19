"""Build an editable, transparent Blender animation from Reel's numeric samples."""
import bpy
import json
import math
import pathlib
import sys

root = pathlib.Path(sys.argv[sys.argv.index("--") + 1])
job = json.loads((root / "geometry.json").read_text())
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.engine = 'BLENDER_WORKBENCH'
scene.render.film_transparent = True
scene.display.render_aa = '8'
shade = scene.display.shading
shade.light = 'STUDIO'
shade.color_type = 'OBJECT'
shade.show_specular_highlight = True
scene.view_settings.view_transform = 'Standard'
w = job['width']
scene.render.resolution_x = job.get('renderWidth', w)
h = job['height']
scene.render.resolution_y = job.get('renderHeight', h)
scene.render.resolution_percentage = 100
scene.render.image_settings.file_format = "PNG"
scene.render.image_settings.color_mode = 'RGBA'
scene.render.image_settings.compression = 12
scene.render.fps = round(job["fps"])
scene.render.fps_base = scene.render.fps / job['fps']
scene.frame_start = 1
scene.frame_end = len(job['frames'])
unit = 10 / max(w, h)
bpy.ops.object.camera_add(location=(0, 0, 120))
scene.camera = bpy.context.object
scene.camera.data.type = 'ORTHO'
scene.camera.data.ortho_scale = 10
scene.camera.data.clip_end = 300

def create(kind):
    if kind == 'sphere':
        bpy.ops.mesh.primitive_uv_sphere_add(segments=32, ring_count=20)
    elif kind == 'box':
        bpy.ops.mesh.primitive_cube_add()
    elif kind == 'cylinder':
        bpy.ops.mesh.primitive_cylinder_add(vertices=40)
    elif kind == 'cone':
        bpy.ops.mesh.primitive_cone_add(vertices=40)
    elif kind == 'torus':
        bpy.ops.mesh.primitive_torus_add(major_radius=0.85, minor_radius=0.15,
                                        major_segments=48, minor_segments=16)
    elif kind == 'ico':
        bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=1)
    else:
        raise ValueError('unsupported solid')
    obj = bpy.context.object
    if kind in ('sphere','torus'):
        bpy.ops.object.shade_smooth()
    if kind in ('box','cylinder','cone'):
        bevel = obj.modifiers.new('Edges', 'BEVEL')
        bevel.width = 0.045
        bevel.segments = 3
    return obj

def linear(s):
    v = int(s,16)/255
    return v/12.92 if v <= 0.04045 else ((v+0.055)/1.055)**2.4

for index, first in enumerate(job["frames"][0]):
    obj = create(first["label"])
    color = first["color"]
    obj.color = (*[linear(color[i:i+2]) for i in (1,3,5)], 1)
    for frame, marks in enumerate(job["frames"],1):
        x,y,z,sx,sy,sz,rx,ry,rz = marks[index]["points"]
        obj.location = ((x-w/2)*unit,(h/2-y)*unit,z*unit)
        obj.scale = (sx*unit,sy*unit,sz*unit)
        obj.rotation_euler = (rx,ry,rz)
        for field in ("location","scale","rotation_euler"):
            obj.keyframe_insert(data_path=field,frame=frame)

scene.frame_set(1)
scene.render.filepath = "//frames/###"
bpy.ops.wm.save_as_mainfile(filepath=str(root / 'scene.blend'), copy=True)
for f in range(1,scene.frame_end+1):
    scene.frame_set(f)
    scene.render.filepath = str(root / f"{f:03d}.png")
    bpy.ops.render.render(write_still=True)
    (root/'progress').write_text(str(f))
