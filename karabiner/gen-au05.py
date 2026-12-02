#!/usr/bin/env python3
# Generates .config/karabiner/assets/complex_modifications/au05.json.
# Edit this, never the JSON:  python3 karabiner/gen-au05.py > karabiner/.config/karabiner/assets/complex_modifications/au05.json
import json, sys
DEV = {"type": "device_if", "identifiers": [{"vendor_id": 65521, "product_id": 221}]}
TAP_MS, DOUBLE_MS, HOLD_MS = 180, 200, 180
def var(n, v): return {"set_variable": {"name": n, "value": v}}
def cond(n, v): return {"type": "variable_if", "name": n, "value": v}
def k(code, *mods):
    d = {"key_code": code}
    if mods: d["modifiers"] = list(mods)
    return d
def frm(code): return {"key_code": code, "modifiers": {"optional": ["any"]}}

def gesture(name, src, single, double, conds=(), held=None, after_up=None, lazy_mod=None):
    """Two manipulators: a second tap inside the window sends `double`; otherwise a
    tap sends `single` once the window closes; `held` replaces the tap on hold."""
    pend = f"au05_{name}_pending"
    second = {"type": "basic", "from": frm(src), "to": [var(pend, 0), double],
              "conditions": [DEV, cond(pend, 1), *conds]}
    first = {"type": "basic", "from": frm(src), "conditions": [DEV, *conds],
             "to_if_alone": [var(pend, 1)],
             "to_delayed_action": {"to_if_invoked": [single, var(pend, 0)],
                                   "to_if_canceled": [var(pend, 0)]},
             "parameters": {"basic.to_if_alone_timeout_milliseconds": TAP_MS,
                            "basic.to_delayed_action_delay_milliseconds": DOUBLE_MS,
                            "basic.to_if_held_down_threshold_milliseconds": HOLD_MS}}
    if held: first["to_if_held_down"] = held
    if lazy_mod:
        first["to"] = [lazy_mod]
    if after_up: first["to_after_key_up"] = after_up
    return [second, first]

nav = [cond("au05_nav", 1)]
manips = []
# Nav layer first: while negative is held (Ctrl down), voice/knob send vim directions.
manips += gesture("nav_voice", "left_option", k("l", "left_control"), k("h", "left_control"), nav)
manips += gesture("nav_knob", "spacebar", k("j", "left_control"), k("k", "left_control"), nav)
# Base.
manips += gesture("voice", "left_option", k("return_or_enter"), k("tab", "left_shift"),
                  held=[k("f13")])
manips += gesture("select", "keypad_enter", k("spacebar"), k("tab"),
                  lazy_mod={"key_code": "left_command", "lazy": True})
manips += gesture("neg", "escape", k("escape"), k("q"),
                  lazy_mod={"key_code": "left_control", "lazy": True})
# Negative also opens the nav layer while held.
for m in manips[-2:]:
    if "to" in m and m["to"] and m["to"][0].get("lazy"):
        m["to"].insert(0, var("au05_nav", 1)); m["to_after_key_up"] = [var("au05_nav", 0)]
manips += gesture("knob", "spacebar", k("j"), k("k"))

out = {"title": "Ulanzi AU05 Vibe Key gestures",
       "rules": [{"description": "AU05: voice tap Enter / 2x Shift+Tab / hold F13 (Hex); "
                  "select Space / 2x Tab / hold Cmd; negative Esc / 2x q / hold Ctrl + "
                  "nav (voice l/h, knob j/k); knob press j / 2x k",
                  "manipulators": manips}]}
json.dump(out, sys.stdout, indent=2, ensure_ascii=False); print()
