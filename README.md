# screenshot.nix

Run an application on a headless Xvfb display and save a screenshot, either in
one shot or as a persistent session you can interact with.

## One-shot mode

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

## Sessions

Session mode keeps `Xvfb` and the application running so you can drive it with
`xdotool` and take screenshots whenever you want.

```sh
# start the app in the background on a virtual display
screenshot open --session app --width 800 --height 600 --wait 5 -- my-app --flag

# interact with it (`do` passes its arguments to xdotool with DISPLAY set)
screenshot do --session app click 58 144
screenshot do --session app sleep 0.5
screenshot do --session app type 'hello'
screenshot do --session app key ctrl+s

# capture the current display
screenshot save --session app -o out.png

# stop the app and Xvfb and clean up the session
screenshot close --session app

# list active sessions
screenshot sessions
```

All session commands accept `--session <name>` (default `$SCREENSHOT_SESSION`
or `default`).

- `open` accepts `--width`, `--height` (same defaults as one-shot) and
  `--wait <seconds>` (default `0`) to wait after launching the command.
- `do` is an `xdotool` passthrough with `DISPLAY` configured; use `--` to pass
  arguments that begin with options.
- `save` accepts `-o`, `--output <file>` (default `screenshot.png`).
- `close` kills the application process group and `Xvfb`; closing a session
  that is not open is a no-op.
- Session state lives under `${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/screenshot-$(id -u)/<name>/`
  (display, pids, and `app.log` / `xvfb.log`).

Requires Linux (Xvfb).
