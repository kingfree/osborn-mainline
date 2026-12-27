# osborn-ripple

Native replacement for the Quickshell ripple overlay (`../shell.qml`) and the
Python `osborn-touchd` daemon. One small Rust binary:

- reads the touchscreen evdev devices (`Synaptics OSBORN`, `osborn-test-touch`)
  and maps raw coordinates with `hyprctl monitors -j` (focused monitor
  width/height/scale/transform, inverse matrix `(4-transform)%4`);
- creates a click-through `wlr-layer-shell` overlay surface (wl_shm
  ARGB8888, `set_buffer_scale` = output scale, empty input region);
- draws the same ring (scale 0.45->1.6, opacity 0.95->0, 420 ms, OutCubic) +
  centre dot (0.85->0, 280 ms) in the current theme's `accent` (fallback
  `blue`) from `~/.local/state/omarchy/current/theme/colors.toml`;
- only touches the dirty rect in the shm buffer (typically < 1 MB resident,
  ~10 MB for the full 1080x2160 buffer once every region has been drawn).

Build (WSL cross compile):

```sh
export PATH=$HOME/.cargo/bin:$PATH
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
  cargo build --release --target aarch64-unknown-linux-gnu
install -m755 target/aarch64-unknown-linux-gnu/release/osborn-ripple /usr/local/bin/osborn-ripple
```

Dependencies (crates): `wayland-client 0.31`, `wayland-protocols-wlr 0.3`,
`libc 0.2`. Runtime: libwayland-client.so.0 (already used by Hyprland/Quickshell).

Test without a finger: `kernel-fix` style uinput helper (`osborn-test-touch`)
or the old `tap.py`; check `osborn-ripple` log lines (`tap logical X,Y`,
`buffer WxH`).
