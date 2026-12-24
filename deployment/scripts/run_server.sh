#!/usr/bin/env bash
# Runs the installed dedicated server in the foreground.
# Used directly by the systemd unit (ExecStart) and for manual diagnostics:
#
#   sudo -u samurai /opt/samurai-sword/bin/run_server.sh
#
# Configuration: /etc/samurai-sword/server.env (or SS_ENV_FILE).
# Extra CLI arguments are passed to the server as Godot user args (after "--").
set -euo pipefail

ENV_FILE="${SS_ENV_FILE:-/etc/samurai-sword/server.env}"
if [[ -r "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  . "$ENV_FILE"
  set +a
fi

APP_DIR="${SS_APP_DIR:-/opt/samurai-sword}"
CURRENT="$APP_DIR/current"
BIN="$CURRENT/SamuraiSwordServer.x86_64"

if [[ ! -x "$BIN" ]]; then
  echo "samurai-sword: server binary not found or not executable: $BIN" >&2
  exit 78
fi

cd "$CURRENT"
# Line-buffer stdout/stderr: under systemd (and Docker) stdout is a pipe, so
# glibc otherwise keeps log lines buffered and journalctl/docker logs stay empty.
if command -v stdbuf >/dev/null 2>&1; then
  if [[ "$#" -gt 0 ]]; then
    exec stdbuf -oL -eL "$BIN" --headless -- "$@"
  else
    exec stdbuf -oL -eL "$BIN" --headless
  fi
elif [[ "$#" -gt 0 ]]; then
  exec "$BIN" --headless -- "$@"
else
  exec "$BIN" --headless
fi
