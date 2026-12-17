#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage: screenshot [options] -- <command> [args...]

Runs <command> on a headless Xvfb display, waits, then saves a screenshot.

Options:
  --width <px>         Virtual display width (default: 1280)
  --height <px>        Virtual display height (default: 720)
  --wait <seconds>     Seconds to wait before taking the screenshot (default: 2)
  -o, --output <file>  Output image path (default: screenshot.png)
  -h, --help           Show this help

Example:
  screenshot --width 800 --height 600 --wait 2 -o out.png -- my-app --flag
EOF
}

width=1280
height=720
wait=2
output="screenshot.png"

while (($# > 0)); do
  case "$1" in
    --width)
      [[ $# -ge 2 ]] || { echo "screenshot: --width requires a value" >&2; exit 2; }
      width="$2"
      shift 2
      ;;
    --width=*) width="${1#*=}"; shift ;;
    --height)
      [[ $# -ge 2 ]] || { echo "screenshot: --height requires a value" >&2; exit 2; }
      height="$2"
      shift 2
      ;;
    --height=*) height="${1#*=}"; shift ;;
    --wait)
      [[ $# -ge 2 ]] || { echo "screenshot: --wait requires a value" >&2; exit 2; }
      wait="$2"
      shift 2
      ;;
    --wait=*) wait="${1#*=}"; shift ;;
    -o|--output)
      [[ $# -ge 2 ]] || { echo "screenshot: $1 requires a value" >&2; exit 2; }
      output="$2"
      shift 2
      ;;
    --output=*) output="${1#*=}"; shift ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "screenshot: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
    *)
      break
      ;;
  esac
done

if (($# == 0)); then
  echo "screenshot: missing command" >&2
  usage >&2
  exit 2
fi

if ! [[ "$width" =~ ^[0-9]+$ ]] || ((width <= 0)); then
  echo "screenshot: --width must be a positive integer" >&2
  exit 2
fi
if ! [[ "$height" =~ ^[0-9]+$ ]] || ((height <= 0)); then
  echo "screenshot: --height must be a positive integer" >&2
  exit 2
fi
if ! [[ "$wait" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
  echo "screenshot: --wait must be a non-negative number of seconds" >&2
  exit 2
fi
if [[ -z "$output" ]]; then
  echo "screenshot: --output must not be empty" >&2
  exit 2
fi

command -v Xvfb >/dev/null 2>&1 || {
  echo "screenshot: Xvfb not found on PATH" >&2
  exit 127
}
if ! command -v import >/dev/null 2>&1 && ! command -v magick >/dev/null 2>&1; then
  echo "screenshot: ImageMagick (import) not found on PATH" >&2
  exit 127
fi

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/screenshot.XXXXXX")"
display_file="$tmpdir/display"
xvfb_log="$tmpdir/xvfb.log"
app_pid=""
xvfb_pid=""

cleanup() {
  local status=$?
  trap - EXIT INT TERM
  if [[ -n "$app_pid" ]]; then
    kill -TERM -- "-$app_pid" 2>/dev/null || kill -TERM "$app_pid" 2>/dev/null || true
    for _ in 1 2 3 4 5; do
      kill -0 "$app_pid" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL -- "-$app_pid" 2>/dev/null || kill -KILL "$app_pid" 2>/dev/null || true
  fi
  if [[ -n "$xvfb_pid" ]]; then
    kill -TERM "$xvfb_pid" 2>/dev/null || true
    for _ in 1 2 3 4 5; do
      kill -0 "$xvfb_pid" 2>/dev/null || break
      sleep 0.1
    done
    kill -KILL "$xvfb_pid" 2>/dev/null || true
  fi
  wait 2>/dev/null || true
  rm -rf "$tmpdir"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

Xvfb -displayfd 3 -screen 0 "${width}x${height}x24" -nolisten tcp -noreset \
  3>"$display_file" >"$xvfb_log" 2>&1 &
xvfb_pid=$!

display=""
for _ in $(seq 1 100); do
  if ! kill -0 "$xvfb_pid" 2>/dev/null; then
    echo "screenshot: Xvfb exited before it was ready" >&2
    cat "$xvfb_log" >&2 || true
    exit 1
  fi
  if [[ -s "$display_file" ]]; then
    display="$(head -n 1 "$display_file" | tr -d '[:space:]')"
    [[ -n "$display" ]] && break
  fi
  sleep 0.05
done
if [[ -z "$display" ]]; then
  echo "screenshot: timed out waiting for Xvfb" >&2
  cat "$xvfb_log" >&2 || true
  exit 1
fi
export DISPLAY=":$display"

if command -v setsid >/dev/null 2>&1; then
  setsid env -u WAYLAND_DISPLAY DISPLAY="$DISPLAY" "$@" &
else
  env -u WAYLAND_DISPLAY DISPLAY="$DISPLAY" "$@" &
fi
app_pid=$!

sleep "$wait"

if command -v import >/dev/null 2>&1; then
  DISPLAY="$DISPLAY" import -window root "$output"
else
  DISPLAY="$DISPLAY" magick import -window root "$output"
fi
