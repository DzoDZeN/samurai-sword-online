#!/usr/bin/env bash
# Installs Samurai Sword Online dedicated server on a fresh Linux VPS (systemd).
#
# Run as root from the repository (after building export/server/):
#
#   sudo ./deployment/scripts/install_server.sh
#   sudo ./deployment/scripts/install_server.sh --from /tmp/ss-release --port 24500
#
# What it does:
#   - creates the system user/group "samurai" and state directory /var/lib/samurai-sword;
#   - installs /opt/samurai-sword/bin/run_server.sh and the systemd unit;
#   - creates /etc/samurai-sword/server.env (root:samurai 0640) and, if missing,
#     a random invite password in /etc/samurai-sword/invite_password (never printed);
#   - installs the journald size/retention drop-in;
#   - deploys the release with update_server.sh --from <dir> and starts the service.
#
# Options:
#   --from DIR       directory with SamuraiSwordServer.x86_64 and .pck
#                    (default: <repo>/export/server)
#   --port PORT      UDP port written into a newly created server.env (default 24500)
#   --no-password    do not generate an invite password (join without password)
#   --no-start       install files only; do not deploy/start the service
#   --env-dir DIR    config directory (default /etc/samurai-sword)
#   --app-dir DIR    application directory (default /opt/samurai-sword)
#   -h, --help       show this help
#
# Firewall rules are NOT changed by this script. See docs/deployment.md.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"

SS_USER="${SS_USER:-samurai}"
SS_GROUP="${SS_GROUP:-samurai}"
SS_SERVICE="${SS_SERVICE:-samurai-sword}"
APP_DIR="${SS_APP_DIR:-/opt/samurai-sword}"
ENV_DIR="${SS_ENV_DIR:-/etc/samurai-sword}"
STATE_DIR="${SS_STATE_DIR:-/var/lib/samurai-sword}"
FROM_DIR="$REPO_ROOT/export/server"
PORT="24500"
GENERATE_PASSWORD=1
DO_START=1

log() { echo "[install] $*"; }
die() { echo "[install] ERROR: $*" >&2; exit 1; }

usage() {
  sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from) FROM_DIR="${2:?--from needs a directory}"; shift 2 ;;
    --from=*) FROM_DIR="${1#*=}"; shift ;;
    --port) PORT="${2:?--port needs a value}"; shift 2 ;;
    --port=*) PORT="${1#*=}"; shift ;;
    --env-dir) ENV_DIR="${2:?--env-dir needs a directory}"; shift 2 ;;
    --env-dir=*) ENV_DIR="${1#*=}"; shift ;;
    --app-dir) APP_DIR="${2:?--app-dir needs a directory}"; shift 2 ;;
    --app-dir=*) APP_DIR="${1#*=}"; shift ;;
    --no-password) GENERATE_PASSWORD=0; shift ;;
    --no-start) DO_START=0; shift ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
done

[[ "$(id -u)" -eq 0 ]] || die "run as root (sudo)"
[[ "$PORT" =~ ^[0-9]+$ ]] && (( PORT >= 1 && PORT <= 65535 )) || die "invalid port: $PORT"
command -v systemctl >/dev/null 2>&1 || die "systemd (systemctl) is required"
[[ -f "$SCRIPT_DIR/update_server.sh" ]] || die "update_server.sh not found next to install_server.sh"

if (( DO_START )); then
  [[ -f "$FROM_DIR/SamuraiSwordServer.x86_64" ]] || die "server binary not found: $FROM_DIR/SamuraiSwordServer.x86_64 (build export/server first or pass --from DIR)"
  [[ -f "$FROM_DIR/SamuraiSwordServer.pck" ]] || die "server pack not found: $FROM_DIR/SamuraiSwordServer.pck"
fi

# --- User / group -----------------------------------------------------------
if ! getent group "$SS_GROUP" >/dev/null 2>&1; then
  log "creating group $SS_GROUP"
  groupadd --system "$SS_GROUP"
fi
if ! id -u "$SS_USER" >/dev/null 2>&1; then
  log "creating system user $SS_USER"
  useradd --system --gid "$SS_GROUP" --home-dir "$STATE_DIR" --no-create-home \
    --shell /usr/sbin/nologin "$SS_USER"
fi

# --- Directories ------------------------------------------------------------
install -d -m 0755 -o root -g root "$APP_DIR" "$APP_DIR/bin" "$APP_DIR/releases"
install -d -m 0750 -o root -g "$SS_GROUP" "$ENV_DIR"
install -d -m 0750 -o "$SS_USER" -g "$SS_GROUP" "$STATE_DIR"

# --- run_server.sh ----------------------------------------------------------
install -m 0755 -o root -g root "$SCRIPT_DIR/run_server.sh" "$APP_DIR/bin/run_server.sh.tmp"
mv -f "$APP_DIR/bin/run_server.sh.tmp" "$APP_DIR/bin/run_server.sh"
log "installed $APP_DIR/bin/run_server.sh"

# --- Configuration ----------------------------------------------------------
ENV_FILE="$ENV_DIR/server.env"
PASSWORD_FILE="$ENV_DIR/invite_password"
if [[ ! -f "$ENV_FILE" ]]; then
  umask 027
  cat > "$ENV_FILE" <<EOF
# Samurai Sword Online — конфигурация сервера (создано install_server.sh).
# Формат KEY=VALUE; файл читается systemd и run_server.sh. Не коммитьте в Git.
SS_PORT=$PORT
EOF
  if (( GENERATE_PASSWORD )); then
    # 24 bytes -> 48 hex chars; the password itself is never printed.
    if command -v openssl >/dev/null 2>&1; then
      ( umask 027; openssl rand -hex 24 > "$PASSWORD_FILE" )
    else
      ( umask 027; head -c 24 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$PASSWORD_FILE"; echo >> "$PASSWORD_FILE" )
    fi
    chown root:"$SS_GROUP" "$PASSWORD_FILE"
    chmod 0640 "$PASSWORD_FILE"
    cat >> "$ENV_FILE" <<EOF
SS_INVITE_PASSWORD_FILE=$PASSWORD_FILE
SS_GRACE_SECONDS=120
# SS_SEED=12345
# SS_VERBOSE=0
# SS_JOIN_RATE_MAX=5
# SS_JOIN_RATE_WINDOW=60
# SS_JOIN_TIMEOUT=10
EOF
    log "invite password generated in $PASSWORD_FILE (root:$SS_GROUP 0640; not printed)"
  else
    cat >> "$ENV_FILE" <<EOF
SS_INVITE_PASSWORD=
SS_GRACE_SECONDS=120
EOF
    log "no invite password generated (--no-password)"
  fi
  chown root:"$SS_GROUP" "$ENV_FILE"
  chmod 0640 "$ENV_FILE"
  umask 022
  log "created $ENV_FILE"
else
  log "keeping existing $ENV_FILE"
fi

# --- systemd unit / journald drop-in ----------------------------------------
UNIT_DST="/etc/systemd/system/$SS_SERVICE.service"
# The unit defaults to /opt/samurai-sword and /etc/samurai-sword; substitute
# custom --app-dir/--env-dir values when they differ.
sed -e "s#/opt/samurai-sword#$APP_DIR#g" -e "s#/etc/samurai-sword#$ENV_DIR#g" \
  "$REPO_ROOT/deployment/systemd/samurai-sword.service" > "$UNIT_DST.install.tmp"
install -m 0644 -o root -g root "$UNIT_DST.install.tmp" "$UNIT_DST"
rm -f "$UNIT_DST.install.tmp"
log "installed $UNIT_DST"

if [[ -d /etc/systemd/journald.conf.d || -d /etc/systemd ]]; then
  install -d -m 0755 /etc/systemd/journald.conf.d
  install -m 0644 -o root -g root "$REPO_ROOT/deployment/systemd/journald-samurai-sword.conf" \
    /etc/systemd/journald.conf.d/10-samurai-sword.conf
  log "installed /etc/systemd/journald.conf.d/10-samurai-sword.conf"
fi

systemctl daemon-reload
systemctl enable "$SS_SERVICE.service" >/dev/null
systemctl restart systemd-journald 2>/dev/null || true

if (( ! DO_START )); then
  log "files installed; --no-start given, service not started"
  log "next: sudo $SCRIPT_DIR/update_server.sh --from <release-dir>"
  exit 0
fi

# --- Deploy first release through update_server.sh --------------------------
SS_APP_DIR="$APP_DIR" SS_ENV_DIR="$ENV_DIR" SS_SERVICE="$SS_SERVICE" \
  SS_USER="$SS_USER" SS_GROUP="$SS_GROUP" \
  "$SCRIPT_DIR/update_server.sh" --from "$FROM_DIR"

log "done. Check status: systemctl status $SS_SERVICE"
log "Invite password: sudo cat $PASSWORD_FILE  (do not paste into public chats)"
