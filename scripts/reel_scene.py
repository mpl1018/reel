"""Reel's bundled Blender renderer. Input is validated geometry and timed scene events."""
import bpy
import json
import shutil
import math
import sys
from pathlib import Path
from mathutils import Vector

folder = Path(sys.argv[-1])
parts = json.loads((folder / "object.json").read_text())
scene = bpy.context.scene
pivot = bpy.data.objects["Tabla"]
if parts:
    for child in list(pivot.children):
        bpy.data.objects.remove(child, do_unlink=True)

    # Retain the saved camera, lights, typography and turntable animation.
    pivot.parent.rotation_euler = (0.10, 0, 0)
    pivot.name = "Objeto"
    objects = []
    for part in parts:
        shape = part["shape"]
        if shape == "sphere":
            bpy.ops.mesh.primitive_uv_sphere_add(segments=48, ring_count=32)
        elif shape == "box":
            bpy.ops.mesh.primitive_cube_add()
        elif shape == "cylinder":
            bpy.ops.mesh.primitive_cylinder_add(vertices=48)
        elif shape == "cone":
            bpy.ops.mesh.primitive_cone_add(vertices=48)
        else:
            raise ValueError("Invalid shape")
        obj = bpy.context.object
        obj.parent = pivot
        obj.location = part["center"]
        obj.scale = part["radii"]
        obj.rotation_euler = [math.radians(a) for a in part.get("angles", [0, 0, 0])]
        color = part["color"].lstrip("#")
        mat = bpy.data.materials.new("Material")
        mat.use_nodes = True
        shader = mat.node_tree.nodes.get("Principled BSDF")
        rgb = [(int(color[i:i+2],16)/255)**2.2 for i in [0, 2, 4]]
        shader.inputs['Base Color'].default_value = (*rgb, 1)
        shader.inputs['Roughness'].default_value = .35
        shader.inputs['Coat Weight'].default_value = .20
        obj.data.materials.append(mat)
        if shape == "sphere":
            for polygon in obj.data.polygons:
                polygon.use_smooth = True
        else:
            bevel = obj.modifiers.new("Borde", "BEVEL")
            bevel.width = .06
            bevel.segments = 3
        objects.append(obj)

    bpy.context.view_layer.update()
    points = [obj.matrix_local @ Vector(point) for obj in objects for point in obj.bound_box]
    mid = Vector([(min(p[i] for p in points) + max(p[i] for p in points))*.5 for i in range(3)])
    size = max(max(math.hypot(*(p-mid)[:2])/1.88,abs(p.z-mid.z)/2.2) for p in points)
    for obj in objects:
        obj.location = (obj.location-mid)/size
        obj.scale /= size

# Convert timeline frames to camera/object samples before adding timed effects.
import random
import array
import wave

motion = json.loads((folder / "motion.json").read_text())
frames = motion["frames"]
events = motion["events"]
scene.frame_end = len(frames)
scene.render.fps = 24
scene.render.fps_base = 1
scene.render.filepath = "//frames/"
scene.render.image_settings.file_format = "PNG"
scene.cycles.samples = 3
if (folder / 'draft').exists():
    scene.render.resolution_percentage = max(1, scene.render.resolution_percentage // 2)
poses = []
for f in frames:
    scene.frame_set(f)
    poses.append(pivot.rotation_euler.copy())
pivot.animation_data_clear()
for i, pose in enumerate(poses, 1):
    pivot.rotation_euler = pose
    pivot.keyframe_insert(data_path="rotation_euler", frame=i)
origin = Vector((1.92, 0, 0.06))
rng = random.Random(901)
sound = array.array('f', [0]) * (2000 * len(frames))


def key(obj, attr, frame, val):
    setattr(obj, attr, val)
    obj.keyframe_insert(data_path=attr, frame=frame)


def visible(obj, start, end=None):
    key(obj, "hide_render", start - 1, True)
    key(obj, "hide_render", start, False)
    if end:
        key(obj, "hide_render", end, True)


def material(name, color, glow=0, metallic=0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (*color, 1)
    b.inputs["Emission Color"].default_value = (*color, 1)
    b.inputs["Emission Strength"].default_value = glow
    b.inputs["Metallic"].default_value = metallic
    b.inputs["Roughness"].default_value = 0.25
    return m


def light(name, pos, color, size, keys):
    data = bpy.data.lights.new(name, 'POINT')
    data.color = color
    data.shadow_soft_size = size
    obj = bpy.data.objects.new(name, data)
    scene.collection.objects.link(obj)
    obj.location = pos
    for frame, energy in keys:
        key(data, "energy", frame, energy)


def thunder(frame):
    # A short crack and a band-limited rolling tail, aligned to the impact.
    start = (frame - 1) * 2000
    noise = random.Random(1107)
    low = slow = 0
    for i in range(min(105600, len(sound) - start)):
        t = i / 48000
        n = noise.uniform(-1, 1)
        low += .027 * (n - low)
        slow += .006 * (n - slow)
        crack = (n*.52 + low*1.1) * math.exp(-t*27)
        rumble = (slow*4.8 + low*.54 + .23*math.sin(330*t + 9*math.sin(7*t))) * math.exp(-t*2.7)
        sound[start+i] += (crack + rumble) * min(1, (len(sound)-start-i)/2400)


def bolt(f):
    mat = material("Arco eléctrico", (.28, .72, 1.0), 28)
    for k in range(3):
        curve = bpy.data.curves.new("Descarga", 'CURVE')
        curve.dimensions = '3D'
        curve.bevel_depth = [.027, .015, .009][k]
        curve.bevel_resolution = 2
        obj = bpy.data.objects.new("Rayo", curve)
        scene.collection.objects.link(obj)
        curve.materials.append(mat)
        visible(obj, f+k*2, f+k*2+2)
        def branch(points, width):
            line = curve.splines.new('POLY')
            line.points.add(len(points)-1)
            for i, (p, point) in enumerate(zip(line.points, points)):
                p.co = (*point, 1)
                p.radius = width * (1 - .86*i/len(points))
        nodes = [Vector((.45, -1.65, 3.2)), Vector((1.80, -1.65, 2.12)),
                 Vector((1.41, -1.65, 1.30)), Vector((2.22, -1.65, 1.49)),
                 Vector((1.92, -1.65, .0)), Vector((2.18, -1.65, -.78))]
        path = []
        for a,b in zip(nodes, nodes[1:]):
            for j in range(6):
                path.append(a.lerp(b, j/6) + Vector((rng.uniform(-.11,.11),0,rng.uniform(-.08,.08))))
        branch(path, 1.5)
        for j in [3, 5, 8, 15, 20, 25]:
            side = [path[j]]
            for _ in range(7):
                side.append(side[-1] + Vector(((-1)**j*rng.uniform(-.08,.27),0,rng.uniform(-.24,.08))))
            branch(side, .45)
    light("Destello", (1.87,-2,1.3), (.38,.74,1), 1.8,
          [(f-1,0),(f,1400),(f+2,300),(f+3,520),(f+7,0)])
    thunder(f)


def burst(f):
    # Tear the actual surface into cells, preserving the original materials.
    scene.frame_set(f)
    deps = bpy.context.evaluated_depsgraph_get()
    seeds = [Vector((rng.uniform(-1.25,1.25),rng.uniform(-1.25,1.25),rng.uniform(-2.2,2.2))) for _ in range(92)]
    cells = [[] for _ in seeds]
    objects = [o for o in pivot.children_recursive if o.type == 'MESH']
    for obj in objects:
        evaluated = obj.evaluated_get(deps)
        mesh = evaluated.to_mesh()
        transform = evaluated.matrix_world
        verts = [transform @ v.co for v in mesh.vertices]
        for poly in mesh.polygons:
            point = transform @ poly.center - origin
            cell = min(range(len(seeds)), key=lambda i:(seeds[i]-point).length_squared)
            cells[cell].append(([verts[i] for i in poly.vertices],
                                mesh.materials[poly.material_index] if mesh.materials else None))
        evaluated.to_mesh_clear()
    for obj in objects:
        key(obj, "hide_render", f, False)
        key(obj, "hide_render", f+1, True)
    shards = []
    for group in cells:
        if not group:
            continue
        coords = [p for face, _ in group for p in face]
        center = sum(coords, Vector()) / len(coords)
        mesh = bpy.data.meshes.new("Fragmento")
        faces = []
        j = 0
        for face, _ in group:
            faces.append(list(range(j, j+len(face))))
            j += len(face)
        mesh.from_pydata([p-center for p in coords], [], faces)
        materials = []
        for face, (_, mat) in zip(mesh.polygons, group):
            if mat:
                if mat not in materials:
                    materials.append(mat)
                    mesh.materials.append(mat)
                face.material_index = materials.index(mat)
        obj = bpy.data.objects.new("Fragmento", mesh)
        scene.collection.objects.link(obj)
        shards.append((obj,center))
    water = material("Gotas", (.04,.48,.87), .25, .48)
    bpy.ops.mesh.primitive_ico_sphere_add(subdivisions=2)
    droplet = bpy.context.object
    droplet.data.materials.append(water)
    for i in range(85):
        obj = droplet if i==0 else droplet.copy()
        if i: scene.collection.objects.link(obj)
        size = rng.uniform(.018,.09)
        obj.scale = (size,size,size*1.5)
        shards.append((obj,origin+Vector((rng.uniform(-.6,.6),0,rng.uniform(-1,1)))))
    for obj, center in shards:
        visible(obj, f+1, f+39)
        direction = center-origin
        direction.y *= .55
        speed = direction.normalized()*rng.uniform(2.4,6.6) + Vector((rng.uniform(-1.2,1.2),0,3.8))
        spin = Vector([rng.uniform(-8,8) for _ in range(3)])
        scale = obj.scale.copy()
        for i in range(40):
            t = i/24
            p = center + speed*t + Vector((0,0,-8.5*t*t))
            p.y = min(2.35,p.y)
            key(obj, "location", f+i, p)
            key(obj, "rotation_euler", f+i, spin*t)
            key(obj, "scale", f+i, scale*max(.001, 1-(i/39)**2))


def sunrise(f, x, z):
    gold = material("Ámbar", (1,.40,.018), .87, .12)
    rim = material("Corona", (1,.64,.06), 1.8)
    root = bpy.data.objects.new("Amanecer", None)
    scene.collection.objects.link(root)
    bpy.ops.mesh.primitive_uv_sphere_add(segments=64,ring_count=32)
    ball = bpy.context.object
    ball.parent = root
    ball.scale = (1.06,.58,1.06)
    ball.data.materials.append(gold)
    for poly in ball.data.polygons: poly.use_smooth = True
    for i in range(14):
        a = i*math.tau/14
        bpy.ops.mesh.primitive_uv_sphere_add(segments=16,ring_count=12)
        ray = bpy.context.object
        ray.parent = root
        ray.location = (1.48*math.sin(a),0,1.48*math.cos(a))
        ray.scale = (.066,.066,.235 if i%2 else .33)
        ray.rotation_euler.y = a
        ray.data.materials.append(rim)
    for obj in root.children: visible(obj,f)
    for i in range(len(frames)-f+2):
        t = min(1,i/18)
        r = .1 + .9*(1+(t-1)**2*(2.5*(t-1)+1.5))
        key(root, "location", f+i, (x,-1.7,z-1.6*(1-t)**3))
        key(root, "scale", f+i, (r,r,r))
        key(root, "rotation_euler", f+i, (0,i*.012,0))
    light("Luz de atardecer", (x,-.55,z), (1,.48,.08), 1.9, [(f-1,0),(f+14,540)])


for event in events:
    f = event["frame"] + 1
    kind = event["kind"]
    if kind in ["strike", "lightning"]: bolt(f)
    if kind in ["strike", "burst"]: burst(f)
    if kind == "sun": sunrise(f, event.get("x", 1.92), event.get("z", .06))

if any(sound):
    with wave.open(str(folder / "sound.wav"), "wb") as track:
        track.setparams((1,2,48000,0,'NONE',''))
        track.writeframes(array.array('h', (int(29000 * math.tanh(v)) for v in sound)).tobytes())

scene.frame_set(1)
bpy.ops.wm.save_as_mainfile(filepath=str(folder / "scene.blend"), compress=True)
# Keep final output ordered. Skip previously decoded frames and reuse identical poses.
first_effect = min((e["frame"] for e in events), default=len(frames))
cache = {}
for f, pose in enumerate(frames, 1):
    target = folder / f"{f:03d}.png"
    if target.exists():
        continue
    if f <= first_effect and pose in cache:
        shutil.copyfile(cache[pose], target)
    else:
        scene.frame_set(f)
        scene.render.filepath = str(target)
        bpy.ops.render.render(write_still=True)
        cache[pose] = target
    (folder / "progress").write_text(str(f))
