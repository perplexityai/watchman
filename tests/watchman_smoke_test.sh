#!/usr/bin/env bash

set -euo pipefail

watchman="${1:?watchman binary path is required}"
tmp_dir="$(mktemp -d /tmp/wm.XXXXXX)"
root="$tmp_dir/root"
socket="$tmp_dir/watchman.sock"
statefile="$tmp_dir/state"
pidfile="$tmp_dir/pid"
logfile="$tmp_dir/watchman.log"
server_pid=""

mkdir "$root"
root="$(cd "$root" && pwd -P)"

client=(
  "$watchman"
  "--unix-listener-path=$socket"
  "--statefile=$statefile"
  "--pidfile=$pidfile"
  "--logfile=$logfile"
  --no-spawn
  --no-pretty
)

cleanup() {
  local status=$?
  trap - EXIT INT TERM

  if [[ -n "$server_pid" ]] && kill -0 "$server_pid" 2>/dev/null; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi

  if [[ $status -ne 0 && -f "$logfile" ]]; then
    cat "$logfile" >&2
  fi

  rm -rf "$tmp_dir"
  exit "$status"
}
trap cleanup EXIT INT TERM

"$watchman" --version >/dev/null

xdg_state_home="$tmp_dir/xdg-state"
default_sock="$(
  XDG_STATE_HOME="$xdg_state_home" "$watchman" get-sockname |
    grep -F "$xdg_state_home/watchman/$(id -un)-state/sock"
)"
[[ -n "$default_sock" ]]
XDG_STATE_HOME="$xdg_state_home" "$watchman" shutdown-server >/dev/null

"$watchman" \
  --foreground \
  "--unix-listener-path=$socket" \
  "--statefile=$statefile" \
  "--pidfile=$pidfile" \
  "--logfile=$logfile" &
server_pid=$!

for _ in {1..100}; do
  [[ -S "$socket" ]] && break
  if ! kill -0 "$server_pid" 2>/dev/null; then
    wait "$server_pid" 2>/dev/null || true
    echo "watchman server exited before creating its socket" >&2
    exit 1
  fi
  sleep 0.1
done
[[ -S "$socket" ]]

run_client_with_timeout() {
  local timeout_tenths="$1"
  shift
  local out_file="$tmp_dir/client.out"
  local err_file="$tmp_dir/client.err"
  : >"$out_file"
  : >"$err_file"

  "${client[@]}" "$@" >"$out_file" 2>"$err_file" &
  local cmd_pid=$!
  local i
  for ((i = 0; i < timeout_tenths; i++)); do
    if ! kill -0 "$cmd_pid" 2>/dev/null; then
      local rc=0
      wait "$cmd_pid" || rc=$?
      cat "$out_file"
      cat "$err_file" >&2
      return "$rc"
    fi
    sleep 0.1
  done

  kill "$cmd_pid" 2>/dev/null || true
  wait "$cmd_pid" 2>/dev/null || true
  echo "watchman client timed out running: $*" >&2
  return 124
}

# Regression check: exceptions/unwinds during watch-project (e.g. missing root
# markers) must not close the daemon's listener socket or wedge later clients.
no_root="$tmp_dir/no-root"
mkdir "$no_root"
run_client_with_timeout 50 watch-project "$no_root" >/dev/null 2>&1 || true

version_response="$(run_client_with_timeout 50 version)"
[[ "$version_response" == *'"version":'* ]]

watch_response="$(run_client_with_timeout 50 watch "$root")"
[[ "$watch_response" == *'"watcher":'* ]]

version_after_watch="$(run_client_with_timeout 50 version)"
[[ "$version_after_watch" == *'"version":'* ]]

kill "$server_pid"
wait "$server_pid" 2>/dev/null || true
server_pid=""

printf 'watchman started its filesystem watcher with %s\n' "$watch_response"
