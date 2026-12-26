-- Extra autostart processes.
-- o.launch_on_start("my-service")

-- On-screen keyboard: omarchy-osk (aarch64 port under /opt/omarchy-osk, see
-- docs/15-omarchy-osk.md). It sends key events through zwp_virtual_keyboard_v1
-- (so fcitx5 pinyin works, and without --auto it does not take Hyprland's
-- input-method slot). Started hidden; the left-side Smart key toggles it via
-- osborn-smartkey.service (short press -> SIGRTMIN to omarchy-oskd, long press
-- -> toggle fcitx5 pinyin/keyboard-us).
o.launch_on_start("sh -c 'exec /usr/local/bin/omarchy-osk --hidden'")

-- Chinese input method (fcitx5). squeekboard is not started, so fcitx5
-- waylandim gets Hyprland's input-method slot (works for text-input-v3
-- clients such as foot); GTK/Qt apps use GTK_IM_MODULE/QT_IM_MODULE=fcitx5.
o.launch_on_start("fcitx5 -d")

-- Touch tap feedback: click-through ripple overlay. Its Process child runs
-- osborn-touchd --stream, which reads the touchscreen evdev and prints "X Y"
-- logical coordinates mapped with the current output rotation/scale.
-- See files/omarchy/touch-feedback/ and docs/15-omarchy-osk.md.
o.launch_on_start("sh -c 'exec quickshell -n -p /home/osborn/.local/share/osborn-touch/shell.qml'")
