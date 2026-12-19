"""Reel's headless Blender tool. Only data crosses the agent boundary."""
import json
import math
from pathlib import Path
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree


def vector(values):
    if not isinstance(values, list) or len(values) != 3 or not all(
        type(n) in (float, int) and abs(n) <= 1e6 for n in values
    ):
        raise ValueError("Expected three finite numbers")
    return Vector(values)


def mesh_points(obj, graph):
    meshes = [child for child in [obj, *obj.children_recursive] if child.type == "MESH"]
    for child in meshes:
        current = child.evaluated_get(graph)
        vertices = current.data.vertices
        if not vertices:
            continue
        coords = np.empty(len(vertices) * 3, np.float32)
        vertices.foreach_get("co", coords)
        yield current, coords.reshape(-1, 3)


def bounds(obj, reference, graph):
    low, high = [], []
    for child, coords in mesh_points(obj, graph):
        matrix = np.asarray(reference @ child.matrix_world)
        points = coords @ matrix[:3, :3].T + matrix[:3, 3]
        low.append(points.min(axis=0))
        high.append(points.max(axis=0))
    return [np.min(low, axis=0).tolist(), np.max(high, axis=0).tolist()] if low else None


def run(root, request):
    scene = bpy.context.scene
    frames = request.get("frames", [])
    if not isinstance(frames, list) or len(frames) > 360 or any(
        type(n) != int or n < scene.frame_start or n > scene.frame_end for n in frames
    ):
        raise ValueError("Use up to 360 valid integer frames")
    objects = scene.objects
    report = dict(start=scene.frame_start, end=scene.frame_end, fps=scene.render.fps/scene.render.fps_base,
                  size=[scene.render.resolution_x, scene.render.resolution_y],
                  objects=[(o.name, o.type, o.parent.name if o.parent else None) for o in list(objects)[:5000]],
                  samples={})
    names = request.get("inspect", [])
    edits = request.get("edits", [])
    if len(names) > 32 or len(edits) > 10000:
        raise ValueError("Too many objects or edits")
    # Sample the original curves before inserting any keys.
    updates = []
    for edit in edits:
        obj = objects[edit["object"]]
        frame = edit["frame"]
        if type(frame) != int or frame not in frames:
            raise ValueError("Include every edited frame in frames")
        scene.frame_set(frame)
        for key, prop in [("offset", "location"), ("rotate", "rotation_euler"), ("scale", "scale")]:
            if key not in edit:
                continue
            if key == "rotate" and obj.rotation_mode in ("QUATERNION", "AXIS_ANGLE"):
                raise ValueError("rotate needs an Euler object")
            value = vector(edit[key])
            original = Vector(getattr(obj, prop))
            updates.append((obj, frame, prop, original * value if key == "scale" else original + value))
    for obj, frame, prop, value in updates:
        setattr(obj, prop, value)
        obj.keyframe_insert(data_path=prop, frame=frame)
    if updates:
        scene.frame_set(scene.frame_start)
        scene.render.filepath = "//render/"
        bpy.ops.wm.save_as_mainfile(filepath=str(root / "Updated.blend"), copy=True, relative_remap=False)
    for frame in sorted(set(frames)):
        scene.frame_set(frame)
        graph = bpy.context.evaluated_depsgraph_get()
        reference = objects[request["relativeTo"]].matrix_world.inverted() if request.get("relativeTo") else None
        sample = {}
        for name in names:
            obj = objects[name]
            space = reference if reference is not None else Matrix.Identity(4)
            sample[name] = dict(bounds=bounds(obj, space, graph), world=[list(row) for row in obj.matrix_world])
        rays = request.get("rays", {}).get(str(frame), [])
        if rays:
            if len(rays) > 100:
                raise ValueError("Too many rays")
            obj = objects[request["rayObject"]]
            meshes = [child for child in [obj, *obj.children_recursive] if child.type == "MESH"]
            trees = [(o.matrix_world, o.matrix_world.inverted(), BVHTree.FromObject(o, graph)) for o in meshes]
            points = []
            for origin, direction in rays:
                o, d = vector(origin), vector(direction)
                candidates = []
                for mat, inv, tree in trees:
                    p = tree.ray_cast(inv @ o, inv.to_3x3() @ d)[0]
                    if p is not None:
                        candidates.append(mat @ p)
                points.append(list(min(candidates, key=lambda p: (p-o).length)) if candidates else None)
            sample["hits"] = points
        report["samples"][frame] = sample
    if request.get("render") is True:
        r = scene.render
        if r.resolution_x * r.resolution_y > 16777216 or r.resolution_percentage > 100:
            raise ValueError("Unsupported resolution")
        r.use_compositing = False
        r.use_sequencer = False
        r.use_persistent_data = True
        r.threads_mode = "FIXED"
        r.threads = 7
        r.image_settings.file_format = "PNG"
        r.image_settings.color_mode = "RGBA"
        r.use_overwrite = True
        if r.engine == "CYCLES":
            prefs = bpy.context.preferences.addons["cycles"].preferences
            prefs.compute_device_type = "METAL"
            prefs.refresh_devices()
            for device in prefs.devices:
                device.use = device.type == "METAL"
            scene.cycles.device = "GPU" if any(d.use for d in prefs.devices) else "CPU"
            scene.cycles.samples = min(64, max(1, int(request.get("samples", 11))))
            report["device"] = scene.cycles.device
        for frame in sorted(set(frames)):
            scene.frame_set(frame)
            r.filepath = str(root / f"{frame:04d}.png")
            bpy.ops.render.render(write_still=True)
    return report


root = Path(sys.argv[sys.argv.index("--") + 1])
try:
    result = run(root, json.loads((root / "input.json").read_text()))
except Exception as error:
    result = {"error": str(error)[:800]}
(root / "result.json").write_text(json.dumps(result, allow_nan=False))
