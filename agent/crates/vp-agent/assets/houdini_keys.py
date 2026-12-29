"""Publish the active scene transform shortcuts from Houdini's UI."""
import json
import os
import time

import hou

_last_scan = 0


def publish_shortcuts():
    global _last_scan
    if time.monotonic() - _last_scan < 5:
        return
    _last_scan = time.monotonic()
    context = "h.pane.gview.state"
    bindings = {}
    modifiers = {"Ctrl": 17, "Shift": 16, "Alt": 18}
    try:
        for index, name in enumerate(("volatile_select", "new_move", "new_rotate", "new_scale")):
            assignments = hou.hotkeys.assignments(context, context + "." + name)
            for shortcut in assignments:
                parts = shortcut.split("+")
                key = parts.pop().upper()
                if len(key) == 1 and "A" <= key <= "Z" and set(parts) <= modifiers.keys():
                    keys = [code for mod, code in modifiers.items() if mod in parts]
                    bindings["houdini.scene.%d" % index] = keys + [ord(key)]
                    break
        folder = os.path.join(os.environ["APPDATA"], "Vision-Pro", "bridge")
        os.makedirs(folder, exist_ok=True)
        path = os.path.join(folder, "houdini-keys.json")
        with open(path + ".tmp", "w", encoding="utf-8") as output:
            json.dump({"version": hou.applicationVersionString(), "bindings": bindings}, output)
        os.replace(path + ".tmp", path)
    except (OSError, hou.Error, TypeError) as error:
        print("Vision Pro:", error)


if hou.isUIAvailable():
    hou.ui.addEventLoopCallback(publish_shortcuts)
