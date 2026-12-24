#!/usr/bin/env bash
# Deploys a new Samurai Sword Online server release or rolls back to the
# previous one. Releases live in /opt/samurai-sword/releases/<name>; the
# "current" and "previous" symlinks are switched atomically.
#
# Usage (as root):
#   sudo ./deployment/scripts/update_server.sh --from /tmp/ss-release
#   sudo ./deployment/scripts/update_server.sh --from export/server --release 2026-12-24
#   sudo ./deployment/scripts/update_server.sh --rollback
#   sudo ./deployment/scripts/update_server.sh --rollback --no-restart
#
# Options:
#   --from DIR        directory with SamuraiSwordServer.x86_64 and .pck
#   --release NAME    release directory name (default: UTC timestamp)
#   --rollback        switch "current" back to "previous" (swap)
#   --no-restart      do not restart/check the service
#   --keep N          keep at most N newest releases (default 5, min 2)
#   -h, --help        show this help
#
# After switching, the service is restarted and checked with
# `systemctl is-active` (up to 15 s). If it does not become active, the script
# automatically switches back to the previous release and restarts it.
set -euo pipefail

APP_DIR="${SS_APP_DIR:-/opt/samurai-sword}"
ENV_DIR="${SS_ENV_DIR:-/etc/samurai-sword}"
SERVICE="${SS_SERVICE:-samurai-sword}"
SS_USER="${SS_USER:-samurai}"
SS_GROUP="${SS_GROUP:-samurai}"

FROM_DIR=""
RELEASE_NAME=""
ROLLBACK=0
NO_RESTART=0
KEEP="${SS_KEEP_RELEASES:-5}"
ACTION=""

log() { echo "[update] $*"; }
die() { echo "[update] ERROR: $*" >&2; exit 1; }

usage() {
  sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM_DIR="${2:?--from needs a directory}"; shift 2 ;;
    --from=*) FROM_DIR="${1#*=}"; shift ;;
    --release) RELEASE_NAME="${2:?--release needs a name}"; shift 2 ;;
    --release=*) RELEASE_NAME="${1#*=}"; shift ;;
    --rollback) ROLLBACK=1; shift ;;
    --no-restart) NO_RESTART=1; shift ;;
    --keep) KEEP="${2:?--keep needs a number}"; shift 2 ;;
    --keep=*) KEEP="${1#*=}"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
done

[[ "$(id -u)" -eq 0 ]] || die "run as root (sudo)"
[[ "$KEEP" =~ ^[0-9]+$ ]] && (( KEEP >= 2 )) || die "--keep must be an integer >= 2"
[[ -x "$APP_DIR/bin/run_server.sh" ]] || die "$APP_DIR/bin/run_server.sh not found; run install_server.sh first"
install -d -m 0755 "$APP_DIR/releases"

if [[ "$ROLLBACK" -eq 1 && -n "$FROM_DIR" ]]; then
  die "use either --from or --rollback, not both"
fi
if [[ "$ROLLBACK" -eq 0 ]]; then
  [[ -n "$FROM_DIR" ]] || die "--from DIR or --rollback is required"
  [[ -d "$FROM_DIR" ]] || die "release directory not found: $FROM_DIR"
  [[ -f "$FROM_DIR/SamuraiSwordServer.x86_64" ]] || die "missing $FROM_DIR/SamuraiSwordServer.x86_64"
  [[ -f "$FROM_DIR/SamuraiSwordServer.pck" ]] || die "missing $FROM_DIR/SamuraiSwordServer.pck"
  if [[ -z "$RELEASE_NAME" ]]; then
    RELEASE_NAME="$(date -u +%Y%m%d-%H%M%S)"
  fi
  [[ "$RELEASE_NAME" =~ ^[A-Za-z0-9._-]+$ ]] || die "invalid release name: $RELEASE_NAME"
  [[ "$RELEASE_NAME" != "." && "$RELEASE_NAME" != ".." ]] || die "invalid release name"
fi

point_link() { # point_link <link-name> <release-dir-name>
  # -n: do not dereference a "current -> directory" symlink; -f: replace it.
  ln -sfn "releases/$2" "$APP_DIR/$1"
}

current_release() {
  local c
  c="$(readlink "$APP_DIR/current" 2>/dev/null || true)"
  if [[ "$c" == releases/* ]]; then
    basename "$c"
  fi
}

# YYYY-MM-DDTHH:MM:SSZ (UTC) as written into the release metadata
stamp() { date -u +%Y-%m-%dT%H:%M:%SZ; }

deploy_new() {
  local name="$RELEASE_NAME"
  local dst="$APP_DIR/releases/$name"
  local prev
  prev="$(current_release)"

  if [[ -e "$dst" ]]; then
    if [[ "$name" != "$(date -u +%Y%m%d-%H%M%S)" ]]; then
      die "release '$name' already exists; pass another --release name"
    fi
    name="${name}-$$"
    dst="$APP_DIR/releases/$name"
  fi

  install -d -m 0755 "$dst"
  install -m 0755 -o root -g root "$FROM_DIR/SamuraiSwordServer.x86_64" "$dst/SamuraiSwordServer.x86_64"
  install -m 0644 -o root -g root "$FROM_DIR/SamuraiSwordServer.pck" "$dst/SamuraiSwordServer.pck"
  {
    echo "release=$name"
    echo "deployed_at=$(stamp)"
    echo "source=$FROM_DIR"
  } > "$dst/release.txt"
  chmod 0644 "$dst/release.txt"
  log "release copied: $dst"

  ACTIVE_NAME="$name"
  ACTIVE_PREV="$prev"
  ACTIVE_OLD=""
  point_link current "$name"
  if [[ -n "$prev" && "$prev" != "$name" ]]; then
    point_link previous "$prev"
    ACTIVE_OLD="$prev"
  fi
  log "current -> releases/$name${prev:+ (previous -> releases/$prev)}"
  prune_releases
}

prune_releases() {
  local keep="$KEEP" cur prev dir name count=0
  cur="$(current_release)"
  prev="$(readlink "$APP_DIR/previous" 2>/dev/null || true)"; prev="${prev#releases/}"
  # Newest first by mtime; never remove current/previous; keep at least 2.
  while IFS= read -r dir; do
    [[ -n "$dir" ]] || continue
    name="$(basename "$dir")"
    count=$((count + 1))
    if (( count > keep )) && [[ "$name" != "$cur" && "$name" != "$prev" ]] && (( count > 2 )); then
      log "pruning old release: $name"
      rm -rf -- "$APP_DIR/releases/$name"
    fi
  done < <(find "$APP_DIR/releases" -mindepth 1 -maxdepth 1 -type d -printf '%T@ %p\n' 2>/dev/null | sort -rn | cut -d' ' -f2-)
}

restart_and_check() {
  if (( NO_RESTART )); then
    log "--no-restart: service not touched"
    return 0
  fi
  if [[ ! -f "/etc/systemd/system/$SERVICE.service" ]] && ! systemctl cat "$SERVICE.service" >/dev/null 2>&1; then
    die "systemd unit $SERVICE.service not installed"
  fi
  systemctl daemon-reload
  systemctl restart "$SERVICE.service" || true
  local i
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
    if systemctl is-active --quiet "$SERVICE.service"; then
      log "service $SERVICE is active"
      return 0
    fi
    sleep 1
  done
  return 1
}

do_rollback() {
  local cur prev
  cur="$(readlink "$APP_DIR/current" 2>/dev/null || true)"
  prev="$(readlink "$APP_DIR/previous" 2>/dev/null || true)"
  [[ -n "$prev" && -d "$APP_DIR/$prev" ]] || die "no previous release to roll back to"
  ACTIVE_NAME="${prev#releases/}"
  ACTIVE_OLD="${cur#releases/}"
  # Swap: current -> prev, previous -> cur (if cur existed)
  point_link current "${prev#releases/}"
  if [[ -n "$cur" && -d "$APP_DIR/$cur" ]]; then
    point_link previous "${cur#releases/}"
  fi
  log "rollback: current -> releases/${prev#releases/}"
}

if [[ "$ROLLBACK" -eq 1 ]]; then
  do_rollback
else
  deploy_new
fi

if ! restart_and_check; then
  log "service $SERVICE did not become active after deploy"
  if [[ -n "${ACTIVE_OLD:-}" && -d "$APP_DIR/releases/$ACTIVE_OLD" ]]; then
    log "auto-rollback: current -> releases/$ACTIVE_OLD"
    point_link current "$ACTIVE_OLD"
    point_link previous "$ACTIVE_NAME"
    if (( ! NO_RESTART )); then
      systemctl restart "$SERVICE.service" || true
      sleep 2
      if systemctl is-active --quiet "$SERVICE.service"; then
        log "rollback active; check logs: journalctl -u $SERVICE -n 100 --no-pager"
      else
        log "ERROR: service still not active after rollback"
      fi
    fi
  fi
  exit 1
fi

log "deployed release: $(current_release)"
log "logs: journalctl -u $SERVICE -n 50 --no-pager"
