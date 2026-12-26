-- Extra autostart processes.
-- o.launch_on_start("my-service")

-- On-screen keyboard: wvkbd (zwp_virtual_keyboard_v1 key events -> fcitx5 works
-- for Chinese pinyin). Started hidden; the left-side Smart key toggles it
-- (osborn-smartkey.service). --margin-bottom leaves room below for the fcitx5
-- candidate bar (which fcitx5 draws at the bottom edge in fullscreen windows).
o.launch_on_start("sh -c 'exec /usr/local/bin/wvkbd-mobintl -H 210 --margin-bottom 54 --hidden'")

-- Chinese input method (fcitx5). squeekboard is no longer started, so fcitx5
-- waylandim gets Hyprland's input-method slot (works for foot / OmaMobile shell
-- text-input-v3 fields); GTK/Qt apps use GTK_IM_MODULE/QT_IM_MODULE=fcitx5.
o.launch_on_start("fcitx5 -d")
