"""Vision-Pro bridge for Blender (installed by Vision-Pro, loaded from scripts/startup).

Tells Vision-Pro on this PC which mode and brush Blender is in, and applies the choices made in the
iPad's wheel. It only reads and writes two small files in the user's Vision-Pro folder; nothing goes
over the network. Deleting this file removes the integration.
"""

import json
import os
import time

import bpy

FOLDER = os.path.join(
    os.environ.get("VISION_PRO_HOME") or os.path.join(os.environ.get("APPDATA", ""), "Vision-Pro"),
    "bridge",
)
STATE = os.path.join(FOLDER, "state_%d.json" % os.getpid())
COMMAND = os.path.join(FOLDER, "command_%d.json" % os.getpid())

PAINT = {
    "SCULPT": ("sculpt", "mesh_sculpt"),
    "PAINT_VERTEX": ("vertex_paint", "mesh_vertex"),
    "PAINT_WEIGHT": ("weight_paint", "mesh_weight"),
    "PAINT_TEXTURE": ("image_paint", "mesh_texture"),
}
RECENT_LIMIT = 8
PRIMITIVES = {
    "CUBE": "primitive_cube_add",
    "UV_SPHERE": "primitive_uv_sphere_add",
    "ICO_SPHERE": "primitive_ico_sphere_add",
    "CYLINDER": "primitive_cylinder_add",
    "PLANE": "primitive_plane_add",
    "CONE": "primitive_cone_add",
    "TORUS": "primitive_torus_add",
}

_recent = {}  # mode -> brush names, newest first
_references = {}  # (mode, name) -> arguments of brush.asset_activate
_written = [None, 0.0]
_last_command = [0]


def _brush(context):
    attribute = PAINT.get(context.mode)
    paint = getattr(context.tool_settings, attribute[0], None) if attribute else None
    return paint, getattr(paint, "brush", None) if paint else None


def _remember(mode, paint, brush):
    reference = getattr(paint, "brush_asset_reference", None)
    if reference is not None and reference.relative_asset_identifier:
        _references[(mode, brush.name)] = {
            "asset_library_type": reference.asset_library_type,
            "asset_library_identifier": reference.asset_library_identifier,
            "relative_asset_identifier": reference.relative_asset_identifier,
        }
    names = _recent.setdefault(mode, [])
    if not names or names[0] != brush.name:
        if brush.name in names:
            names.remove(brush.name)
        names.insert(0, brush.name)
        del names[RECENT_LIMIT:]


def publish():
    context = bpy.context
    mode = context.mode
    paint, brush = _brush(context)
    if brush is not None:
        _remember(mode, paint, brush)
    state = {
        "mode": mode,
        "brush": brush.name if brush is not None else "",
        "recent": _recent.get(mode, []),
    }
    # Rewritten at least every second so that Vision-Pro knows Blender is still there.
    if state != _written[0] or time.monotonic() - _written[1] > 1.0:
        os.makedirs(FOLDER, exist_ok=True)
        temporary = STATE + ".tmp"
        with open(temporary, "w", encoding="utf-8") as handle:
            json.dump(state, handle)
        os.replace(temporary, STATE)
        _written[0] = state
        _written[1] = time.monotonic()


def _view_override():
    """A 3D viewport to run operators in: timers have no window of their own."""
    for window in bpy.context.window_manager.windows:
        for area in window.screen.areas:
            if area.type == "VIEW_3D":
                region = next((r for r in area.regions if r.type == "WINDOW"), None)
                if region is not None:
                    return {"window": window, "area": area, "region": region}
    return None


def _activate_brush(name):
    mode = bpy.context.mode
    if mode not in PAINT:
        return
    reference = _references.get((mode, name)) or {
        "asset_library_type": "ESSENTIALS",
        "asset_library_identifier": "",
        "relative_asset_identifier": "brushes/essentials_brushes-%s.blend/Brush/%s" % (PAINT[mode][1], name),
    }
    bpy.ops.brush.asset_activate(**reference)


def apply(command, value):
    override = _view_override()
    if override is None:
        return
    with bpy.context.temp_override(**override):
        if command == "brush":
            _activate_brush(value)
        elif command == "mode" and bpy.context.active_object is not None:
            bpy.ops.object.mode_set(mode=value)
        elif command == "select" and bpy.context.mode == "EDIT_MESH":
            bpy.ops.mesh.select_mode(type=value)
        elif command == "add" and bpy.context.mode in ("OBJECT", "EDIT_MESH"):
            if value in PRIMITIVES:
                getattr(bpy.ops.mesh, PRIMITIVES[value])()
            elif value == "EMPTY" and bpy.context.mode == "OBJECT":
                bpy.ops.object.empty_add()
            else:
                return
            # Without its own undo step the addition could not be undone on its own.
            bpy.ops.ed.undo_push(message="Vision-Pro: add")


def receive():
    try:
        with open(COMMAND, encoding="utf-8") as handle:
            message = json.load(handle)
        os.remove(COMMAND)
    except (OSError, ValueError):
        return
    identifier = message.get("id", 0)
    if identifier == _last_command[0]:
        return
    _last_command[0] = identifier
    apply(str(message.get("command", "")), str(message.get("value", "")))


_last_scan = 0


def export_shortcuts():
    global _last_scan
    if time.monotonic() - _last_scan < 5:
        return
    _last_scan = time.monotonic()
    keymaps = bpy.context.window_manager.keyconfigs.user.keymaps
    actions = {"transform.translate": 2, "transform.rotate": 4, "transform.resize": 6}
    bindings = {}
    for page, context in (("object", "Object Mode"), ("edit", "Mesh")):
        view = keymaps.get(context) or keymaps.get("3D View")
        if view is None:
            continue
        for item in view.keymap_items:
            if item.idname not in actions or not item.active or item.value != "PRESS":
                continue
            if item.any or item.oskey or item.key_modifier != "NONE" or len(item.type) != 1:
                continue
            if "A" <= item.type <= "Z":
                modifiers = [key for key, enabled in ((17, item.ctrl), (16, item.shift), (18, item.alt)) if enabled]
                seat = "blender.%s.%d" % (page, actions[item.idname])
                bindings.setdefault(seat, modifiers + [ord(item.type)])
    path = os.path.join(FOLDER, "blender-keys.json")
    with open(path + ".tmp", "w", encoding="utf-8") as output:
        json.dump({"version": bpy.app.version_string, "bindings": bindings}, output)
    os.replace(path + ".tmp", path)


def tick():
    try:
        receive()
        publish()
        export_shortcuts()
    except Exception as error:  # A failure must never stop the timer or disturb Blender.
        print("Vision-Pro bridge:", error)
    return 0.1


def register():
    if not bpy.app.background and not bpy.app.timers.is_registered(tick):
        bpy.app.timers.register(tick, first_interval=0.5, persistent=True)


def unregister():
    if bpy.app.timers.is_registered(tick):
        bpy.app.timers.unregister(tick)
    for path in (STATE, COMMAND):
        try:
            os.remove(path)
        except OSError:
            pass
