-- Add to ~/.config/hypr/hyprland.lua
hl.bind("SUPER + Tab", hl.dsp.exec_cmd("~/.config/waybar/scripts/hub.py tree"))

hl.on("hyprland.start", function()
    hl.exec_cmd("awww-daemon")
    hl.exec_cmd("waybar")
end)

-- Still on hyprland.conf? Use these lines there instead:
-- bind = SUPER, Tab, exec, ~/.config/waybar/scripts/hub.py tree
-- exec-once = awww-daemon
-- exec-once = waybar
