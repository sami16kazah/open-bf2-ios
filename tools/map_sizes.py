#!/usr/bin/env python3
"""Bots on every map size, for a copied Battlefield 2 installation (the PC twin of the app's MapSizes.java).

BF2 ships bot layers (co-op, singleplayer sp1) only at 16 players and conquest at 16/32/64. For each
level under <game>/mods/*/Levels, every conquest size with AI strategic areas is copied to
  - co-op (gpm_coop/<size>): multiplayer/LAN games with bots, and
  - singleplayer: sp2 (32 players) and sp3 (64) - the engine picks sp1/sp2/sp3 by player count,
in the level's server.zip, and Info/<level>.desc lists them with ai="1". Idempotent. Run it on a copy,
never on the original install:

v7: the generated areas name each control point by its own id (ObjectTemplate.controlPointId). Up to v6
they were numbered 601, 602, ...; the engine drops an area whose control point does not exist, so the bots
of every generated layer never spawned. A v7 run replaces what an earlier version generated (areas files
with GENERATED in them) and layouts without control points (the stubs some levels ship), rewriting
server.zip without the old entries (the engine reads the first entry of a name).

    tools/map_sizes.py out/content
"""
import re
import shutil
import sys
import zipfile
from pathlib import Path

MARK = ".mapsizes-v8"
GENERATED = b"generated from the control points (OpenBF2 Android port)"
SP = {"32": "sp2", "64": "sp3"}          # sp1 (16) ships with the game
MAPTYPE = re.compile(r"<maptype([^>]*)>(.*?)</maptype>", re.S)


def control_point_ids(text):
    """Each control point template's ObjectTemplate.controlPointId, by lower-case template name. A template
    block starts at ObjectTemplate.create/activeSafe and ends at the next one or at Object.create; spawn
    points carry setControlPointId, which the exact property name leaves out."""
    ids, current = {}, None
    for line in text.split("\n"):
        m = re.match(r"\s*ObjectTemplate\.(?:create|activeSafe)\s+(\S+)\s+(\S+)", line, re.I)
        if m:
            current = m.group(2).lower() if m.group(1).lower() == "controlpoint" else None
            continue
        if re.match(r"\s*Object\.create\s", line, re.I):
            current = None
            continue
        m = re.match(r"\s*ObjectTemplate\.controlPointId\s+(-?\d+)", line, re.I) if current else None
        if m:
            ids[current] = int(m.group(1))
    return ids


def strategic_areas(objects):
    """AI strategic areas for a layout that ships none (conquest 32/64): one per control point, named by the
    point's own id (what the engine binds an area to), on the point's layer, linked to its neighbours (a
    spanning tree plus each point's two nearest). Points without an id are left out."""
    text = objects.decode("latin-1").replace("\r", "")
    ids = control_point_ids(text)
    points, used = [], set()
    for m in re.finditer(r"Object\.create\s+(\S+)\s*\n(.*?)(?=\n\s*\n|\n\s*rem|\Z)", text, re.S):
        cp = ids.get(m.group(1).lower())
        if cp is None or cp < 0 or cp in used:     # not a control point, no id, or placed twice
            continue
        pos = re.search(r"Object\.absolutePosition\s+(\S+)/(\S+)/(\S+)", m.group(2))
        layer = re.search(r"Object\.layer\s+(\d+)", m.group(2))
        if pos:
            used.add(cp)
            points.append((m.group(1), tuple(float(v) for v in pos.groups()), layer.group(1) if layer else "1", cp))
    if len(points) < 2:
        return None
    def dist(a, b):
        return ((a[1][0] - b[1][0]) ** 2 + (a[1][2] - b[1][2]) ** 2) ** 0.5
    links = {p[0]: set() for p in points}
    inside, rest = [points[0]], points[1:]
    while rest:                                    # Prim's spanning tree: every area reachable
        a, b = min(((a, b) for a in inside for b in rest), key=lambda e: dist(*e))
        links[a[0]].add(b[0]); links[b[0]].add(a[0])
        inside.append(b); rest.remove(b)
    for p in points:                               # and the two nearest, both ways
        for q in sorted((q for q in points if q is not p), key=lambda q: dist(p, q))[:2]:
            links[p[0]].add(q[0]); links[q[0]].add(p[0])
    out = ["rem *** Create strategic areas ***", "rem generated from the control points (OpenBF2 Android port)"]
    for name, _, _layer, cp in points:
        # AIStrategicObjectManager::addNeighbour drops links between differing layers; use layer 1.
        out += [f"aiStrategicArea.createFromControlPoint {name} {cp} 50", "aiStrategicArea.layer 1", ""]
    for name, (x, y, z), _, _ in points:
        out.append(f"aiStrategicArea.setActive {name}")
        out += [f"AIStrategicArea.addNeighbour {n}" for n in sorted(links[name])]
        out += ["aiStrategicArea.addObjectTypeFlag ControlPoint",
                f"AIStrategicArea.setOrderPosition Infantry {x:g}/{y:g}/{z:g}",
                f"AIStrategicArea.setOrderPosition Vehicle {x:g}/{y:g}/{z:g}",
                "aiStrategicArea.setSide 0", "aiStrategicArea.vehicleSearchRadius 10", ""]
    return "\r\n".join(out).encode("latin-1")


def targets(size):
    return ["gpm_coop"] + ([SP[size]] if size in SP else [])


def mode_block(text, mode):
    m = re.search(r'<mode\s+type="%s"\s*>.*?</mode>' % mode, text, re.S | re.I)
    return m.group(0) if m else None


def has_control_points(objects):
    return re.search(rb"ObjectTemplate\.create\s+ControlPoint\s+\S", objects) is not None


def level(path):
    server = path / "server.zip"
    if not server.is_file():
        return []
    add, drop, sizes = {}, set(), []
    with zipfile.ZipFile(server) as z:
        names = {}
        for n in z.namelist():                     # the engine reads the first entry of a name
            names.setdefault(n.lower(), n)
        # bots need the level's navigation data (AIPathFinding/ or GTSData/); without it they cannot move
        if not any(n.startswith(("aipathfinding/", "gtsdata/")) for n in names):
            return []
        for size in ("16", "32", "64"):
            objects = names.get(f"gamemodes/gpm_cq/{size}/gameplayobjects.con")
            if not objects:
                continue
            areas = names.get(f"gamemodes/gpm_cq/{size}/ai/strategicareas.ai") or \
                objects[:-len("GamePlayObjects.con")] + "AI/StrategicAreas.ai"
            object_data = z.read(objects)
            cq_areas = z.read(areas) if areas.lower() in names else b""
            retail_areas = b"createfromcontrolpoint" in cq_areas.lower() and GENERATED not in cq_areas
            listed = False
            for mode in targets(size):
                target_objects, target_areas = (n[:n.lower().index("gpm_cq/")] + mode + "/" + n[n.lower().index("gpm_cq/") + 7:]
                                                for n in (objects, areas))
                old_objects, old_areas = names.get(target_objects.lower()), names.get(target_areas.lower())
                old_object_data = z.read(old_objects) if old_objects else None
                old_area_data = z.read(old_areas) if old_areas else None
                # a layout without control points is an empty placeholder: the conquest copy replaces it
                stub = old_object_data is not None and not has_control_points(old_object_data)
                keep_objects = old_object_data is not None and not stub
                keep_areas = old_area_data is not None and not stub and GENERATED not in old_area_data
                if keep_objects and keep_areas:   # shipped, or already right
                    listed = True
                    continue
                layout = old_object_data if keep_objects else object_data
                new_areas = old_area_data if keep_areas else \
                    cq_areas if (not keep_objects and retail_areas) else strategic_areas(layout)
                if new_areas is None:             # no usable layer of this size: left as it was
                    continue
                if not keep_objects:
                    add[target_objects] = object_data
                    if old_objects:
                        drop.add(old_objects.lower())
                if not keep_areas and new_areas != old_area_data:   # our own current output stays
                    add[target_areas] = new_areas
                    if old_areas:
                        drop.add(old_areas.lower())
                listed = True
            if listed:
                sizes.append(size)
    if add:
        rewrite(server, add, drop)
    info = path / "Info"
    descs = sorted(info.glob("*.desc")) if info.is_dir() else []
    if sizes and descs:
        desc(descs[0], info, sizes)
    return sorted(add)


def rewrite(server, add, drop):
    """server.zip without the entries named in drop (lower case), plus the new ones (stored)."""
    tmp = server.with_name(server.name + ".tmp")
    with zipfile.ZipFile(server) as src, zipfile.ZipFile(tmp, "w") as out:
        for info in src.infolist():
            if info.filename.lower() in drop:
                continue
            out.writestr(info, src.read(info), compress_type=info.compress_type)
        for name, data in add.items():
            out.writestr(name, data, compress_type=zipfile.ZIP_STORED)
    tmp.replace(server)


def desc(path, info, sizes):
    text = path.read_text(encoding="latin-1")
    cq = mode_block(text, "gpm_cq")
    if not cq:
        return
    # ai="1" on conquest's sizes too: the Singleplayer screen lists those (16 only, as shipped), and its
    # 32/64 picks are played as sp2/sp3
    flagged = cq
    for size in sizes:
        # the Singleplayer screen's picture for a size: Info/sp1_<size>_menuMap.png
        png, sp_png = info / f"gpm_cq_{size}_menuMap.png", info / f"sp1_{size}_menuMap.png"
        if png.is_file() and not sp_png.exists():
            shutil.copyfile(png, sp_png)
        flagged = re.sub(r'<maptype(?![^>]*\bai=)([^>]*players="%s")' % size, r'<maptype ai="1"\1', flagged)
    if flagged != cq:
        text = text.replace(cq, flagged)
        cq = flagged
    for mode in ("gpm_coop", "sp2", "sp3"):
        block, entries = mode_block(text, mode), ""
        for size in sizes:
            if mode not in targets(size) or (block and re.search(f'players="{size}"', block)):
                continue
            for attrs, body in MAPTYPE.findall(cq):
                if f'players="{size}"' in attrs:
                    attrs = re.sub(r'\s*ai="[^"]*"', "", attrs)
                    entries += f'\t\t\t<maptype ai="1"{attrs}>{body}</maptype>\n'
                    png, copy = info / f"gpm_cq_{size}_menuMap.png", info / f"{mode}_{size}_menuMap.png"
                    if png.is_file() and not copy.exists():
                        shutil.copyfile(png, copy)
                    break
        if not entries:
            continue
        if block:
            end = text.index("</mode>", text.index(block) + 1)
            text = text[:end] + entries + "\t\t" + text[end:]
        else:
            end = text.index("</modes>")
            text = text[:end] + f'\t\t<mode type="{mode}">\n' + entries + "\t\t</mode>\n\t" + text[end:]
    path.write_text(text, encoding="latin-1")


def main():
    game = Path(sys.argv[1])
    if (game / MARK).exists():
        print("already applied")
        return
    for lvl in sorted(game.glob("mods/*/Levels/*")):
        if lvl.is_dir():
            added = level(lvl)
            if added:
                print(f"{lvl.relative_to(game)}: {len(added)} bot-layer files")
    (game / MARK).touch()


if __name__ == "__main__":
    main()
