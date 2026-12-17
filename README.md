# screenshot.nix

Run an application on a headless Xvfb display, wait, and save a PNG/JPEG
screenshot.

```sh
nix run github:n-at-han-k/screenshot.nix -- \
  --width 800 --height 600 --wait 2 -o out.png -- my-app --flag
```

Options:

- `--width <px>` — virtual display width (default `1280`)
- `--height <px>` — virtual display height (default `720`)
- `--wait <seconds>` — seconds to wait before capture (default `2`, decimals allowed)
- `-o`, `--output <file>` — output image path (default `screenshot.png`)
- `--` — separates options from the application command

The script starts a private `Xvfb` display, runs the command with `DISPLAY` set
(Wayland unset), captures the root window with ImageMagick `import`, then kills
the application and `Xvfb`.

Requires Linux (Xvfb).
