#!/usr/bin/env python3
"""Waybar helper: workspaces, media controls, settings menu, workspace tree."""
import html, json, os, shutil, socket, subprocess, sys, threading, time
from pathlib import Path

WALLPAPERS = Path.home() / "Pictures/Wallpapers"
POPUP_ON_SWITCH = False   # True: switching to a workspace with media also opens controls
SIGNAL = 8                # must match "signal" in config.jsonc


def run(*cmd, stdin=None):
    try:
        return subprocess.run(cmd, input=stdin, capture_output=True, text=True).stdout.strip()
    except FileNotFoundError:
        return ""


def hypr(what):
    return json.loads(run("hyprctl", "-j", what) or "null")


def dispatch(lua, legacy):
    """Works with both hyprland.lua and the older hyprland.conf."""
    if run("hyprctl", "dispatch", lua) != "ok":
        run("hyprctl", "dispatch", *legacy)


def goto(ws):
    dispatch(f"hl.dsp.focus({{ workspace = {ws} }})", ["workspace", str(ws)])


def focus(addr):
    dispatch(f'hl.dsp.focus({{ window = "address:{addr}" }})', ["focuswindow", f"address:{addr}"])


def rofi(rows, prompt, message="", row=0, extra=(), width="34em"):
    theme = (f'window {{ width: {width}; border-radius: 0; }} '
             '* { font: "Terminus, monospace 11"; }')
    cmd = ["rofi", "-no-config", "-theme", str(Path(__file__).with_name("menu.rasi")), "-dmenu", "-i", "-no-custom", "-format", "i", "-p", prompt,
           "-selected-row", str(row), "-theme-str", theme, *extra]
    if message:
        cmd += ["-mesg", html.escape(message)]
    out = run(*cmd, stdin="\n".join(rows))
    return int(out) if out.isdigit() else None


# ---------- media ----------
def players():
    clients = hypr("clients") or []
    found = []
    for name in run("playerctl", "-l").splitlines():
        info = run("playerctl", "-p", name, "metadata", "--format",
                   "{{status}}\t{{title}}\t{{artist}}")
        status, title, artist = (info.split("\t") + ["", "", ""])[:3]
        if status not in ("Playing", "Paused"):
            continue
        reply = run("busctl", "--user", "call", "org.freedesktop.DBus", "/org/freedesktop/DBus",
                    "org.freedesktop.DBus", "GetConnectionUnixProcessID", "s",
                    f"org.mpris.MediaPlayer2.{name}").split()
        pid = int(reply[1]) if len(reply) == 2 else -1
        wins = [c for c in clients if c["pid"] == pid]
        # Browsers share one PID across windows, so prefer the window showing the track title
        win = next((c for c in wins if title and title in c["title"]), wins[0] if wins else None)
        found.append({"name": name, "status": status, "title": title or name,
                      "artist": artist, "ws": win["workspace"]["id"] if win else None})
    return found


def media_menu(ws=None):
    row = 0
    while True:
        items = players()
        if ws is not None:
            items = [p for p in items if p["ws"] == ws] or items
        if not items:
            rofi(["Close"], "Media", "Nothing is playing")
            return
        rows, actions = [], []
        for p in items:
            where = f"ws {p['ws']}" if p["ws"] else p["name"]
            label = f"{p['title'][:40]} [{where}]"
            toggle = "⏸ Pause" if p["status"] == "Playing" else "▶ Play"
            for text, act in ((toggle, "play-pause"), ("⏭ Next", "next"), ("⏮ Previous", "previous")):
                rows.append(f"{text}  ·  {label}")
                actions.append((p["name"], act))
        row = rofi(rows, "Media", row=row, width="42em")
        if row is None:
            return
        run("playerctl", "-p", actions[row][0], actions[row][1])
        time.sleep(0.3)


# ---------- bar modules ----------
def show_ws(n):
    active = (hypr("activeworkspace") or {}).get("id")
    used = {w["id"] for w in hypr("workspaces") or [] if w["windows"]}
    if n != active and n not in used:
        return print(json.dumps({"text": ""}))
    here = [p for p in players() if p["ws"] == n]
    classes = ["active"] if n == active else []
    if here:
        classes.append("media")
    tip = "\n".join(f"{p['status']}: {p['title']}" for p in here) or f"Workspace {n}"
    print(json.dumps({"text": f"{n} ♪" if here else str(n), "class": classes,
                      "tooltip": html.escape(tip)}))


def click_ws(n):
    if (hypr("activeworkspace") or {}).get("id") == n:
        return media_menu(n)
    goto(n)
    if POPUP_ON_SWITCH and any(p["ws"] == n for p in players()):
        media_menu(n)


def now_playing():
    items = sorted(players(), key=lambda p: p["status"] != "Playing")
    if not items:
        return print(json.dumps({"text": ""}))
    p = items[0]
    text = f"{'▶' if p['status'] == 'Playing' else '⏸'} {p['title'][:35]}"
    print(json.dumps({"text": html.escape(text), "class": p["status"].lower(),
                      "tooltip": html.escape(f"{p['title']}\n{p['artist']}")}))


def listen():
    """Refresh the bar when windows, workspaces or tracks change."""
    def refresh():
        run("pkill", f"-RTMIN+{SIGNAL}", "-x", "waybar")

    def media():
        proc = subprocess.Popen(["playerctl", "-a", "-F", "metadata", "--format",
                                 "{{status}} {{title}}"], stdout=subprocess.PIPE, text=True)
        for _ in proc.stdout:
            refresh()

    threading.Thread(target=media, daemon=True).start()
    path = (f"{os.environ['XDG_RUNTIME_DIR']}/hypr/"
            f"{os.environ['HYPRLAND_INSTANCE_SIGNATURE']}/.socket2.sock")
    events = ("workspace", "focusedmon", "openwindow", "closewindow",
              "movewindow", "createworkspace", "destroyworkspace")
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(path)
        for line in s.makefile(errors="replace"):
            if line.startswith(events):
                refresh()


# ---------- workspace tree (SUPER+Tab) ----------
def tree():
    if subprocess.run(["pkill", "-x", "rofi"]).returncode == 0:
        return  # second SUPER+Tab closes the menu
    clients = [c for c in hypr("clients") or [] if c["mapped"]]
    active = (hypr("activeworkspace") or {}).get("id")
    playing = {p["ws"] for p in players() if p["status"] == "Playing"}
    spaces = sorted(hypr("workspaces") or [], key=lambda w: (w["id"] < 0, w["id"]))
    rows, targets = ["Workspaces"], [None]
    for i, w in enumerate(spaces):
        last_ws = i == len(spaces) - 1
        marks = (" (active)" if w["id"] == active else "") + (" ♪" if w["id"] in playing else "")
        rows.append(f"{'└── ' if last_ws else '├── '}{w['name']}{marks}  [{w['monitor']}]")
        targets.append(("ws", w["id"]) if w["id"] > 0 else None)
        wins = [c for c in clients if c["workspace"]["id"] == w["id"]]
        for j, c in enumerate(wins):
            branch = "└── " if j == len(wins) - 1 else "├── "
            title = " ".join(c["title"].split())[:60]
            rows.append(f"{'    ' if last_ws else '│   '}{branch}{c['class']}: {title}")
            targets.append(("win", c["address"]))
    pick = rofi(rows, "Go to", width="28%", extra=("-theme-str", "window { location: east; anchor: east; x-offset: -10px; height: 100%; border-radius: 0; }"))
    if pick is None or not targets[pick]:
        return
    kind, value = targets[pick]
    goto(value) if kind == "ws" else focus(value)


# ---------- settings ----------
VIDEOS = (".mp4", ".webm", ".mkv", ".mov")
STATE = Path.home() / ".cache/current-wallpaper"


def apply_wallpaper(path):
    video = path.suffix.lower() in VIDEOS
    tool = "mpvpaper" if video else next((t for t in ("awww", "swww") if shutil.which(t)), None)
    if not tool or not shutil.which(tool):
        run("notify-send", "Wallpaper", f"Install {tool or 'swww'} first")
        return
    run("pkill", "-x", "mpvpaper")  # stop any previous video
    if video:
        subprocess.Popen(["mpvpaper", "-p", "-o", "no-audio loop-file=inf hwdec=auto panscan=1.0",
                          "*", str(path)], start_new_session=True,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    else:
        if subprocess.run([tool, "query"], capture_output=True).returncode != 0:
            subprocess.Popen([f"{tool}-daemon"], start_new_session=True,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            time.sleep(1)
        run(tool, "img", str(path), "--transition-type", "grow", "--transition-duration", "1")
    STATE.parent.mkdir(exist_ok=True)
    STATE.write_text(str(path))


def thumbnail(path):
    if path.suffix.lower() not in VIDEOS:
        return path
    thumb = Path.home() / ".cache/wallpaper-thumbs" / f"{path.name}.png"
    if not thumb.exists():
        thumb.parent.mkdir(parents=True, exist_ok=True)
        run("ffmpegthumbnailer", "-i", str(path), "-o", str(thumb), "-s", "256")
    return thumb


def wallpaper():
    WALLPAPERS.mkdir(parents=True, exist_ok=True)
    kinds = (".png", ".jpg", ".jpeg", ".webp", ".gif") + VIDEOS
    files = sorted(p for p in WALLPAPERS.rglob("*") if p.suffix.lower() in kinds)
    if not files:
        rofi(["Close"], "Wallpaper", f"Add images or videos to {WALLPAPERS}")
        return
    pick = rofi([f"{p.name}\0icon\x1f{thumbnail(p)}" for p in files], "Wallpaper",
                extra=("-show-icons", "-theme-str", "element-icon { size: 5em; }"))
    if pick is not None:
        apply_wallpaper(files[pick])


def restore_wallpaper():
    if STATE.exists() and Path(STATE.read_text()).exists():
        apply_wallpaper(Path(STATE.read_text()))


def file_manager():
    subprocess.Popen(["xdg-open", str(Path.home())], start_new_session=True)


def reload_bar():
    run("pkill", "-SIGUSR2", "-x", "waybar")


# Add new features here: ("Label", function)
SETTINGS = [
    ("Change wallpaper", wallpaper),
    ("File manager", file_manager),
    ("Reload bar", reload_bar),
]


def settings():
    pick = rofi([label for label, _ in SETTINGS], "Settings", width="20em")
    if pick is not None:
        SETTINGS[pick][1]()


if __name__ == "__main__":
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd in ("ws", "click", "media"):
        n = int(args[0]) if args else None
        {"ws": show_ws, "click": click_ws, "media": media_menu}[cmd](n)
    else:
        {"nowplaying": now_playing, "listen": listen, "tree": tree, "settings": settings, "restore": restore_wallpaper}[cmd]()
