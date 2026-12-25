#!/usr/bin/env python3
"""Strict structural check of the exported glTF (no dependencies).
gltf_check.py file.gltf [expected.txt]
expected.txt: lines "clip time node x y z  X Y Z": the node-local rest point
x y z must be at X Y Z in the world at that time of that clip."""
import base64, json, math, struct, sys

def fail(m): raise SystemExit("FAIL: " + m)
def need(c, m):
    if not c: fail(m)

blob = None
if sys.argv[1].endswith(".glb"):
    d = open(sys.argv[1], "rb").read()
    magic, ver, total = struct.unpack("<4sII", d[:12])
    need(magic == b"glTF" and ver == 2 and total == len(d), "glb header")
    n, kind = struct.unpack("<I4s", d[12:20]); need(kind == b"JSON" and n % 4 == 0, "glb JSON chunk")
    g = json.loads(d[20:20 + n].decode("utf-8")); at = 20 + n
    n2, kind = struct.unpack("<I4s", d[at:at + 8]); need(kind == b"BIN\0" and n2 % 4 == 0, "glb BIN chunk")
    blob = d[at + 8:at + 8 + n2]; need(at + 8 + n2 == len(d) and len(blob) == n2, "glb length")
else: g = json.load(open(sys.argv[1], encoding="utf-8"))
need(g["asset"]["version"] == "2.0", "version")
KNOWN = {"asset","scene","scenes","nodes","meshes","materials","textures","samplers","images","animations","accessors","bufferViews","buffers"}
need(set(g) <= KNOWN, "unknown top level keys %s" % (set(g) - KNOWN))
for k, v in g.items():
    if isinstance(v, list): need(len(v) > 0, "empty list " + k)
bufs = []
for b in g.get("buffers", []):
    if blob is not None:
        need("uri" not in b and 0 <= len(blob) - b["byteLength"] < 4, "glb buffer"); bufs.append(blob[:b["byteLength"]]); continue
    head, data = b["uri"].split(",", 1)
    need(head == "data:application/octet-stream;base64", "buffer uri")
    raw = base64.b64decode(data, validate=True)
    need(len(raw) == b["byteLength"], "buffer length"); bufs.append(raw)
used = [0] * len(g.get("bufferViews", []))
end = 0
for v in g.get("bufferViews", []):
    need(v["byteOffset"] % 4 == 0 and v["byteLength"] > 0, "view alignment")
    need(v["byteOffset"] == end, "views overlap or leave gaps"); end = v["byteOffset"] + v["byteLength"]
    need(end <= len(bufs[v["buffer"]]), "view past the buffer")
need(not bufs or end == len(bufs[0]), "unused bytes")
SIZE = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4}
def read(i):
    a = g["accessors"][i]; v = g["bufferViews"][a["bufferView"]]; n = SIZE[a["type"]]
    need(a["componentType"] == 5126 and a["count"] >= 1, "accessor type")
    need(a["count"] * n * 4 == v["byteLength"], "accessor does not fit its view")
    raw = bufs[0][v["byteOffset"]:v["byteOffset"] + v["byteLength"]]
    f = struct.unpack("<%df" % (a["count"] * n), raw)
    need(all(math.isfinite(x) for x in f), "NaN / inf")
    rows = [f[k:k + n] for k in range(0, len(f), n)]
    if "min" in a:
        for c in range(n):
            lo, hi = min(r[c] for r in rows), max(r[c] for r in rows)
            f32 = lambda x: struct.unpack("<f", struct.pack("<f", x))[0]
            need(f32(a["min"][c]) == lo and f32(a["max"][c]) == hi, "min/max of accessor %d" % i)
    used[a["bufferView"]] += 1
    return rows, a
for m in g.get("meshes", []):
    for p in m["primitives"]:
        need(p["material"] < len(g["materials"]), "material")
        at = p["attributes"]
        pos, pa = read(at["POSITION"]); nrm, _ = read(at["NORMAL"]); uv, ta = read(at["TEXCOORD_0"])
        need("min" in pa and "max" in pa, "POSITION needs min / max")
        need(len(pos) == len(nrm) == len(uv) and len(pos) % 3 == 0, "attribute counts")
        need(pa["type"] == "VEC3" and ta["type"] == "VEC2", "attribute types")
        for k in range(0, len(pos), 3):
            a, b, c = pos[k:k + 3]
            u = [b[i] - a[i] for i in range(3)]; w = [c[i] - a[i] for i in range(3)]
            x = (u[1]*w[2]-u[2]*w[1], u[2]*w[0]-u[0]*w[2], u[0]*w[1]-u[1]*w[0])
            need(abs(sum(t * t for t in nrm[k]) - 1) < 1e-3, "normal length")
            need(sum(x[i] * nrm[k][i] for i in range(3)) >= -1e-9, "winding against the normal")
        need(all(-1e-6 <= c <= 1 + 1e-6 for r in uv for c in r), "UV outside the texture")
nodes = g.get("nodes", [])
parent = {}
for i, n in enumerate(nodes):
    if "mesh" in n: need(n["mesh"] < len(g["meshes"]), "node mesh")
    if "rotation" in n: need(abs(sum(x * x for x in n["rotation"]) - 1) < 1e-5, "rotation length")
    need("children" not in n or len(n["children"]) == len(set(n["children"])) > 0, "children")
    for c in n.get("children", []):
        need(c < len(nodes) and c not in parent, "node with two parents"); parent[c] = i
for i in range(len(nodes)):
    j, k = i, 0
    while j in parent: j = parent[j]; k += 1; need(k <= len(nodes), "loop in the nodes")
roots = g["scenes"][g["scene"]].get("nodes", [])
need(sorted(roots) == [i for i in range(len(nodes)) if i not in parent], "scene roots")
clips = {}
for a in g.get("animations", []):
    seen, tracks = set(), {}
    for ch in a["channels"]:
        t = (ch["target"]["node"], ch["target"]["path"]); need(t not in seen, "double channel"); seen.add(t)
        s = a["samplers"][ch["sampler"]]
        need(s["interpolation"] in ("LINEAR", "STEP"), "interpolation")
        ti, ia = read(s["input"]); out, oa = read(s["output"])
        ti = [x[0] for x in ti]
        need("min" in ia and "max" in ia and ia["type"] == "SCALAR", "input accessor")
        need(ti[0] >= 0 and all(x < y for x, y in zip(ti, ti[1:])), "times must grow")
        need(len(ti) == len(out), "keyframe count")
        need(oa["type"] == {"translation": "VEC3", "rotation": "VEC4", "scale": "VEC3"}[t[1]], "output type")
        if t[1] == "rotation":
            for q, r in zip(out, out[1:]): need(sum(x * y for x, y in zip(q, r)) >= -1e-6, "rotation takes the long way")
            for q in out: need(abs(sum(x * x for x in q) - 1) < 1e-4, "key rotation length")
        tracks[t] = (ti, out)
    clips[a["name"]] = tracks
for im in g["images"]:
    if blob is not None:
        v = g["bufferViews"][im["bufferView"]]; used[im["bufferView"]] += 1
        need("uri" not in im and "target" not in v and im["mimeType"] == "image/png", "glb image")
        p = bufs[0][v["byteOffset"]:v["byteOffset"] + v["byteLength"]]
        need(p[:8] == b"\x89PNG\r\n\x1a\n" and p[-8:-4] == b"IEND", "glb: not a PNG"); continue
    head, data = im["uri"].split(",", 1); need(head == "data:image/png;base64", "image uri")
    need(base64.b64decode(data, validate=True)[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG")
need(all(used), "a buffer view nobody uses")
need(g["samplers"][0]["magFilter"] == 9728, "nearest filter")

def world(clip, time, i, p):
    while True:
        n = nodes[i]; v = {}
        for path, dflt in (("translation", (0, 0, 0)), ("rotation", (0, 0, 0, 1)), ("scale", (1, 1, 1))):
            v[path] = n.get(path, dflt); tr = clips.get(clip, {}).get((i, path))
            if tr: v[path] = tr[1][min(range(len(tr[0])), key=lambda k: abs(tr[0][k] - time))]
        p = [a * b for a, b in zip(p, v["scale"])]
        x, y, z, w = v["rotation"]; t = [2*(y*p[2]-z*p[1]), 2*(z*p[0]-x*p[2]), 2*(x*p[1]-y*p[0])]
        p = [p[0]+w*t[0]+y*t[2]-z*t[1], p[1]+w*t[1]+z*t[0]-x*t[2], p[2]+w*t[2]+x*t[1]-y*t[0]]
        p = [a + b for a, b in zip(p, v["translation"])]
        if i not in parent: return p
        i = parent[i]
n = 0
if len(sys.argv) > 2:
    names = {x["name"]: i for i, x in enumerate(nodes)}
    for line in open(sys.argv[2]):
        c, t, name, *f = line.split(); f = [float(x) for x in f]
        got = world(c, float(t), names[name], f[:3])
        need(max(abs(a - b) for a, b in zip(got, f[3:])) < 1e-3, "%s in %s at %s: %s, wanted %s" % (name, c, t, got, f[3:])); n += 1
print("glTF ok: %d nodes, %d meshes, %d animations, %d points match" % (len(nodes), len(g.get("meshes", [])), len(clips), n))
