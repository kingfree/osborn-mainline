# fcitx5 config changes that made pinyin work

In `~/.config/fcitx5/config`:

```ini
[Behavior]
ActiveByDefault=True
```

Omarchy's input-method seed writes `ActiveByDefault=False`, so fcitx5 starts but stays
inactive and keys go straight to the app (no candidates). After setting it to `True` and
restarting fcitx5 (or rebooting), `CurrentInputMethod` is `pinyin` and State is `2`.

`~/.config/fcitx5/conf/classicui.conf`: `Theme=omarchy`, `DarkTheme=omarchy` (from Omarchy).
`~/.config/fcitx5/profile`: see `fcitx5-profile` beside this file.
