#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
usage:
  screenshot [options] -- <command> [args...]
  screenshot open [--session NAME] [--width N] [--height N] [--wait SECONDS] [--] <command> [args...]
  screenshot do [--session NAME] [--] <xdotool args...>
  screenshot save [--session NAME] [-o|--output FILE]
  screenshot close [--session NAME]
  screenshot sessions

One-shot mode runs <command> on a headless Xvfb display, waits, then saves a
screenshot.

Session mode keeps Xvfb and the application running so you can drive it with
`do` (xdotool passthrough) and capture with `save` when ready.

One-shot options:
  --width <px>         Virtual display width (default: 1280)
  --height <px>        Virtual display height (default: 720)
  --wait <seconds>     Seconds to wait before taking the screenshot (default: 2)
  -o, --output <file>  Output image path (default: screenshot.png)
  -h, --help           Show this help

Open options:
  --session <name>     Session name (default: $SCREENSHOT_SESSION or "default")
  --width <px>         Virtual display width (default: 1280)
  --height <px>        Virtual display height (default: 720)
  --wait <seconds>     Seconds to wait after starting the app (default: 0)
  --                   Separates options from the application command

Do options:
  --session <name>     Session name (default: $SCREENSHOT_SESSION or "default")
  --                   Pass the remaining arguments to xdotool verbatim

Save options:
  --session <name>     Session name (default: $SCREENSHOT_SESSION or "default")
  -o, --output <file>  Output image path (default: screenshot.png)

Close options:
  --session <name>     Session name (default: $SCREENSHOT_SESSION or "default")

Example:
  screenshot --width 800 --height 600 --wait 2 -o out.png -- my-app --flag

  screenshot open --session app --width 800 --height 600 --wait 5 -- my-app
  screenshot do --session app click 58 144
  screenshot do --session app sleep 0.5
  screenshot do --session app type 'hello'
  screenshot save --session app -o out.png
  screenshot close --session app
EOF
}

usage_error() {
  echo "screenshot: $*" >&2
  usage >&2
  exit 2
}

die() {
  echo "screenshot: $*" >&2
  exit 1
}

validate_session() {
  local name=$1
  if [[ "$name" == "." || "$name" == ".." || ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
    usage_error "invalid session name: '$name'"
  fi
}

validate_size() {
  local name=$1 value=$2
  if ! [[ "$value" =~ ^[1-9][0-9]*$ ]]; then
    usage_error "$name must be a positive integer"
  fi
}

validate_wait() {
  if ! [[ "$1" =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    usage_error "--wait must be a non-negative number of seconds"
  fi
}

runtime_root="${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/screenshot-$(id -u)"
default_session="${SCREENSHOT_SESSION:-default}"

session_dir=""
session_display=""

load_session() {
  local name=$1
  validate_session "$name"
  session_dir="$runtime_root/$name"
  if [[ ! -d "$session_dir" || ! -f "$session_dir/display" || ! -f "$session_dir/xvfb.pid" ]]; then
    die "session '$name' is not open"
  fi
  session_display="$(cat "$session_dir/display")"
  local xvfb_pid
  xvfb_pid="$(cat "$session_dir/xvfb.pid")"
  if [[ -z "$session_display" || -z "$xvfb_pid" ]] || ! kill -0 "$xvfb_pid" 2>/dev/null; then
    die "session '$name' is not running (stale state in $session_dir)"
  fi
}

terminate_group() {
  local pid=$1
  [[ -n "$pid" ]] || return 0
  kill -TERM -- "-$pid" 2>/dev/null || true
  kill -TERM "$pid" 2>/dev/null || true
  for _ in $(seq 1 20); do
    if ! kill -0 -- "-$pid" 2>/dev/null && ! kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
    sleep 0.1
  done
  kill -KILL -- "-$pid" 2>/dev/null || true
  kill -KILL "$pid" 2>/dev/null || true
}

terminate_pid() {
  local pid=$1
  [[ -n "$pid" ]] || return 0
  kill -TERM "$pid" 2>/dev/null || true
  for _ in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1
  done
  kill -KILL "$pid" 2>/dev/null || true
}

open_dir=""
open_xvfb_pid=""
open_app_pid=""

cleanup_open() {
  local status=$?
  trap - EXIT
  if ((status != 0)); then
    terminate_group "$open_app_pid"
    terminate_pid "$open_xvfb_pid"
    if [[ -n "$open_dir" ]]; then
      rm -rf -- "$open_dir"
    fi
  fi
  exit "$status"
}

cmd_open() {
  local width=1280 height=720 wait=0 session="$default_session"
  while (($# > 0)); do
    case "$1" in
      --session)
        [[ $# -ge 2 ]] || usage_error "--session requires a value"
        session="$2"
        shift 2
        ;;
      --session=*)
        session="${1#*=}"
        shift
        ;;
      --width)
        [[ $# -ge 2 ]] || usage_error "--width requires a value"
        width="$2"
        shift 2
        ;;
      --width=*)
        width="${1#*=}"
        shift
        ;;
      --height)
        [[ $# -ge 2 ]] || usage_error "--height requires a value"
        height="$2"
        shift 2
        ;;
      --height=*)
        height="${1#*=}"
        shift
        ;;
      --wait)
        [[ $# -ge 2 ]] || usage_error "--wait requires a value"
        wait="$2"
        shift 2
        ;;
      --wait=*)
        wait="${1#*=}"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      --)
        shift
        break
        ;;
      -*)
        usage_error "unknown option: $1"
        ;;
      *)
        break
        ;;
    esac
  done

  if (($# == 0)); then
    usage_error "open requires a command"
  fi
  validate_session "$session"
  validate_size "--width" "$width"
  validate_size "--height" "$height"
  validate_wait "$wait"

  local dir="$runtime_root/$session"
  if [[ -d "$dir" ]]; then
    local existing_pid=""
    if [[ -f "$dir/xvfb.pid" ]]; then
      existing_pid="$(cat "$dir/xvfb.pid" 2>/dev/null || true)"
    fi
    if [[ -n "$existing_pid" ]] && kill -0 "$existing_pid" 2>/dev/null; then
      die "session '$session' is already open (close it first)"
    fi
    rm -rf -- "$dir"
  fi

  mkdir -p -- "$runtime_root"
  chmod 700 -- "$runtime_root" 2>/dev/null || true
  mkdir -- "$dir"

  open_dir="$dir"
  open_xvfb_pid=""
  open_app_pid=""
  trap cleanup_open EXIT

  local display_file="$dir/displayfd"
  setsid Xvfb -displayfd 3 -screen 0 "${width}x${height}x24" -nolisten tcp -noreset \
    3>"$display_file" </dev/null >"$dir/xvfb.log" 2>&1 &
  open_xvfb_pid=$!
  printf '%s\n' "$open_xvfb_pid" >"$dir/xvfb.pid"

  local display_num=""
  for _ in $(seq 1 100); do
    if ! kill -0 "$open_xvfb_pid" 2>/dev/null; then
      echo "screenshot: Xvfb exited before it was ready" >&2
      cat "$dir/xvfb.log" >&2 || true
      exit 1
    fi
    if [[ -s "$display_file" ]]; then
      display_num="$(head -n 1 "$display_file" | tr -d '[:space:]')"
      [[ -n "$display_num" ]] && break
    fi
    sleep 0.05
  done
  if [[ -z "$display_num" ]]; then
    echo "screenshot: timed out waiting for Xvfb" >&2
    cat "$dir/xvfb.log" >&2 || true
    exit 1
  fi
  local display=":$display_num"
  printf '%s\n' "$display" >"$dir/display"
  rm -f -- "$display_file"

  setsid env -u WAYLAND_DISPLAY DISPLAY="$display" "$@" \
    </dev/null >"$dir/app.log" 2>&1 &
  open_app_pid=$!
  printf '%s\n' "$open_app_pid" >"$dir/app.pid"
  printf '%s\n' "$width" >"$dir/width"
  printf '%s\n' "$height" >"$dir/height"

  sleep "$wait"
}

cmd_do() {
  local session="$default_session"
  while (($# > 0)); do
    case "$1" in
      --session)
        [[ $# -ge 2 ]] || usage_error "--session requires a value"
        session="$2"
        shift 2
        ;;
      --session=*)
        session="${1#*=}"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      --)
        shift
        break
        ;;
      *)
        break
        ;;
    esac
  done
  if (($# == 0)); then
    usage_error "do requires an xdotool command"
  fi
  load_session "$session"
  exec env -u WAYLAND_DISPLAY DISPLAY="$session_display" xdotool "$@"
}

cmd_save() {
  local session="$default_session" output="screenshot.png"
  while (($# > 0)); do
    case "$1" in
      --session)
        [[ $# -ge 2 ]] || usage_error "--session requires a value"
        session="$2"
        shift 2
        ;;
      --session=*)
        session="${1#*=}"
        shift
        ;;
      -o|--output)
        [[ $# -ge 2 ]] || usage_error "$1 requires a value"
        output="$2"
        shift 2
        ;;
      --output=*)
        output="${1#*=}"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      -*)
        usage_error "unknown option: $1"
        ;;
      *)
        usage_error "unexpected argument: $1"
        ;;
    esac
  done
  if [[ -z "$output" ]]; then
    usage_error "--output must not be empty"
  fi
  load_session "$session"
  if command -v import >/dev/null 2>&1; then
    DISPLAY="$session_display" import -window root "$output"
  else
    DISPLAY="$session_display" magick import -window root "$output"
  fi
}

cmd_close() {
  local session="$default_session"
  while (($# > 0)); do
    case "$1" in
      --session)
        [[ $# -ge 2 ]] || usage_error "--session requires a value"
        session="$2"
        shift 2
        ;;
      --session=*)
        session="${1#*=}"
        shift
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        usage_error "unknown option: $1"
        ;;
    esac
  done
  validate_session "$session"
  local dir="$runtime_root/$session"
  if [[ ! -d "$dir" ]]; then
    return 0
  fi
  local app_pid="" xvfb_pid=""
  if [[ -f "$dir/app.pid" ]]; then
    app_pid="$(cat "$dir/app.pid" 2>/dev/null || true)"
  fi
  if [[ -f "$dir/xvfb.pid" ]]; then
    xvfb_pid="$(cat "$dir/xvfb.pid" 2>/dev/null || true)"
  fi
  terminate_group "$app_pid"
  terminate_pid "$xvfb_pid"
  rm -rf -- "$dir"
}

cmd_sessions() {
  if (($# > 0)); then
    case "$1" in
      -h|--help)
        usage
        exit 0
        ;;
      *)
        usage_error "unexpected argument: $1"
        ;;
    esac
  fi
  if [[ ! -d "$runtime_root" ]]; then
    return 0
  fi
  local dir name pid display
  for dir in "$runtime_root"/*; do
    [[ -d "$dir" ]] || continue
    name="${dir##*/}"
    pid="$(cat "$dir/xvfb.pid" 2>/dev/null || true)"
    if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
      display="$(cat "$dir/display" 2>/dev/null || true)"
      printf '%s\t%s\n' "$name" "$display"
    fi
  done
}

if (($# > 0)); then
  case "$1" in
    open)
      shift
      cmd_open "$@"
      exit 0
      ;;
    do)
      shift
      cmd_do "$@"
      exit 0
      ;;
    save)
      shift
      cmd_save "$@"
      exit 0
      ;;
    close)
      shift
      cmd_close "$@"
      exit 0
      ;;
    sessions)
      shift
      cmd_sessions "$@"
      exit 0
      ;;
    -h|--help)
      usage
      exit 0
      ;;
  esac
fi

width=1280
height=720
wait=2
output="screenshot.png"

while (($# > 0)); do
  case "$1" in
    --width)
      [[ $# -ge 2 ]] || usage_error "--width requires a value"
      width="$2"
      shift 2
      ;;
    --width=*) width="${1#*=}"; shift ;;
    --height)
      [[ $# -ge 2 ]] || usage_error "--height requires a value"
      height="$2"
      shift 2
      ;;
    --height=*) height="${1#*=}"; shift ;;
    --wait)
      [[ $# -ge 2 ]] || usage_error "--wait requires a value"
      wait="$2"
      shift 2
      ;;
    --wait=*) wait="${1#*=}"; shift ;;
    -o|--output)
      [[ $# -ge 2 ]] || usage_error "$1 requires a value"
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
      usage_error "unknown option: $1"
      ;;
    *)
      break
      ;;
  esac
done

if (($# == 0)); then
  usage_error "missing command"
fi

validate_size "--width" "$width"
validate_size "--height" "$height"
validate_wait "$wait"
if [[ -z "$output" ]]; then
  usage_error "--output must not be empty"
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
