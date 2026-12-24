"""Opens the files that tests/gltf.lua wrote in a real Blender and compares.
Not part of run.sh (needs Blender, some seconds):
Blender -b --factory-startup --python tests/blender_import.py -- tests/out"""
import bpy, sys, os
from mathutils import Vector
out = sys.argv[sys.argv.index("--") + 1]
bad = 0
def need(c, m):
    global bad
    print(("ok   " if c else "FAIL ") + m)
    if not c: bad += 1
def fresh(): bpy.ops.wm.read_factory_settings(use_empty=True)
def images(what, packed):
    im = [i for i in bpy.data.images if i.size[0] > 0]
    need(len(im) == 1 and im[0].size[0] >= 64, "%s: texture is there, %s" % (what, [tuple(i.size) for i in im]))
    if im and packed: need(im[0].packed_file is not None, what + ": texture is inside the file")
    if im:
        px = im[0].pixels[:]; cols = {px[k:k + 4] for k in range(0, len(px), 4) if px[k + 3] > 0}
        need(len(cols) >= 5, "%s: painted pixels, %d colors" % (what, len(cols)))
    return [n for m in bpy.data.materials if m.node_tree for n in m.node_tree.nodes if n.type == "TEX_IMAGE"]
# (y up in the file, z up in Blender)
def up(p): return Vector((p[0], -p[2], p[1]))
for name in ("g_walk", "g_tags"):
    fresh()
    bpy.ops.import_scene.gltf(filepath=os.path.join(out, name + ".gltf"))
    need(all(n.interpolation == "Closest" and n.extension == "EXTEND" for n in images(name, True)), name + ": crisp pixels")
    obs = {o.name: o for o in bpy.data.objects}
    need(obs["Head"].parent is obs["Body"] and obs["Leg.L"].parent is obs["Body"], name + ": parts hang on the body")
    lines = [l.split() for l in open(os.path.join(out, name + ".txt"))]
    clips = sorted({l[0] for l in lines})
    tracks = {}
    for o in obs.values():
        if o.animation_data:
            o.animation_data.action = None
            for t in o.animation_data.nla_tracks: t.mute = True; tracks.setdefault(t.name, []).append(t)
    need(set(clips) <= set(tracks), "%s: clips %s" % (name, sorted(tracks)))
    fps = bpy.context.scene.render.fps / bpy.context.scene.render.fps_base
    worst, n = 0, 0
    for c in clips:
        for ts in tracks.values():
            for t in ts: t.mute = t.name != c
        start = min(s.frame_start for t in tracks[c] for s in t.strips)
        for l in lines:
            if l[0] != c: continue
            f = float(l[1]) * fps + start
            bpy.context.scene.frame_set(int(f), subframe=f - int(f))
            v = [float(x) for x in l[3:]]
            worst = max(worst, (obs[l[2]].matrix_world @ up(v[:3]) - up(v[3:])).length); n += 1
    need(n > 0 and worst < 2e-3, "%s: %d points where the panel shows them (off by %.5f)" % (name, n, worst))
def size():
    bpy.context.scene.frame_set(0); bpy.context.view_layer.update()
    ps = [o.matrix_world @ v.co for o in bpy.data.objects if o.type == "MESH" for v in o.data.vertices]
    return [round(max(p[k] for p in ps) - min(p[k] for p in ps), 3) for k in range(3)], min(p.z for p in ps)
fresh(); bpy.ops.import_scene.gltf(filepath=os.path.join(out, "g_rest.gltf"))
need(size()[0][2] == 1.75 and abs(size()[1]) < 1e-5, "28 px high at 16 px per unit = 1.75, feet on the floor: %s %s" % size())
fresh(); bpy.ops.wm.obj_import(filepath=os.path.join(out, "g_obj.obj"))
images("OBJ", False)
need(len([o for o in bpy.data.objects if o.type == "MESH"]) == 6, "OBJ: six parts")
need(1.5 < size()[0][2] < 2, "OBJ: size and up axis %s" % size()[0])
print("BLENDER " + ("FAILED %d" % bad if bad else "ALL OK"))
