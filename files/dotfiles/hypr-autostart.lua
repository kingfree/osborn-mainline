-- ~/.config/hypr/autostart.lua (additions on top of Omarchy/OmaMobile defaults)
-- Extra autostart processes.
-- o.launch_on_start("my-service")

-- Omamobile: on-screen keyboard (squeekboard; required for touch input)
o.launch_on_start("sh -c 'command -v omamobile-osk >/dev/null && exec omamobile-osk; exec squeekboard'")

-- Chinese input method (fcitx5; used via GTK/Qt IM modules, not the Wayland IME slot)
o.launch_on_start("fcitx5 -d")
