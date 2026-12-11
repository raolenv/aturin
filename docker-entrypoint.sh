#!/usr/bin/env bash
set -Eeuo pipefail

log()  { printf '[railway-ssh] %s\n' "$*"; }
die()  { printf '[railway-ssh] ERROR: %s\n' "$*" >&2; exit 1; }

# -------------------------------------------------------------------
# Config
# -------------------------------------------------------------------
SSH_PORT="${SSH_PORT:-22}"
TAILSCALE_KEY_AUTH="${TAILSCALE_KEY_AUTH:-${TS_AUTHKEY:-}}"
TAILSCALE_HOSTNAME="${TAILSCALE_HOSTNAME:-${RAILWAY_SERVICE_NAME:-railway-ssh}}"
TAILSCALE_ACCEPT_DNS="${TAILSCALE_ACCEPT_DNS:-false}"
ENABLE_TAILSCALE_SSH="${ENABLE_TAILSCALE_SSH:-false}"
TAILSCALE_STATE_DIR="${TAILSCALE_STATE_DIR:-/var/lib/tailscale}"
TAILSCALE_SOCKET="${TAILSCALE_SOCKET:-/var/run/tailscale/tailscaled.sock}"

# Tailscale hostname must be a valid DNS label.
TAILSCALE_HOSTNAME="$(printf '%s' "$TAILSCALE_HOSTNAME" \
  | tr '[:upper:]' '[:lower:]' \
  | tr -c 'a-z0-9-' '-' \
  | sed 's/^-*//; s/-*$//' \
  | cut -c1-63)"
[ -n "$TAILSCALE_HOSTNAME" ] || TAILSCALE_HOSTNAME="railway-ssh"

[ -n "$TAILSCALE_KEY_AUTH" ] || die "TAILSCALE_KEY_AUTH is required (Tailscale auth key)."

# -------------------------------------------------------------------
# Root account + random password
# -------------------------------------------------------------------
if [ -n "${SSH_PASSWORD:-}" ]; then
  ROOT_PASSWORD="$SSH_PASSWORD"
  log "Using root password from SSH_PASSWORD env."
else
  if command -v openssl >/dev/null 2>&1; then
    ROOT_PASSWORD="$(openssl rand -hex 12)"
  else
    ROOT_PASSWORD="$(tr -dc 'A-Za-z0-9' </dev/urandom | head -c 20 || true)"
  fi
  log "Generated a random root password."
fi

[ -n "$ROOT_PASSWORD" ] || die "Could not generate a root password."

printf 'root:%s\n' "$ROOT_PASSWORD" | chpasswd
printf '%s\n' "$ROOT_PASSWORD" > /root/.ssh_password
chmod 600 /root/.ssh_password

if [ -n "${SSH_AUTHORIZED_KEY:-}" ]; then
  mkdir -p /root/.ssh
  chmod 700 /root/.ssh
  printf '%s\n' "$SSH_AUTHORIZED_KEY" >> /root/.ssh/authorized_keys
  chmod 600 /root/.ssh/authorized_keys
  log "Installed SSH_AUTHORIZED_KEY for root."
fi

# -------------------------------------------------------------------
# OpenSSH server: root only
# -------------------------------------------------------------------
mkdir -p /run/sshd /etc/ssh/sshd_config.d
rm -f /etc/ssh/sshd_config.d/*.conf
cat > /etc/ssh/sshd_config.d/99-railway.conf <<EOF
Port ${SSH_PORT}
AddressFamily any
ListenAddress 0.0.0.0
PermitRootLogin yes
PasswordAuthentication yes
PubkeyAuthentication yes
PermitEmptyPasswords no
UsePAM yes
AllowUsers root
X11Forwarding no
AllowTcpForwarding yes
ClientAliveInterval 30
ClientAliveCountMax 3
PrintMotd no
EOF

ssh-keygen -A
/usr/sbin/sshd -t

# -------------------------------------------------------------------
# Tailscale daemon (userspace networking = works on Railway)
# Incoming Tailnet traffic is forwarded to localhost on the same port.
# -------------------------------------------------------------------
mkdir -p "$TAILSCALE_STATE_DIR" "$(dirname "$TAILSCALE_SOCKET")"
chmod 700 "$TAILSCALE_STATE_DIR"

log "Starting tailscaled in userspace-networking mode..."
tailscaled \
  --tun=userspace-networking \
  --state="${TAILSCALE_STATE_DIR}/tailscaled.state" \
  --socket="$TAILSCALE_SOCKET" \
  --socks5-server=localhost:1055 \
  --outbound-http-proxy-listen=localhost:1055 \
  --netfilter-mode=off \
  >/var/log/tailscaled.log 2>&1 &

TAILSCALED_PID=$!

for _ in $(seq 1 30); do
  [ -S "$TAILSCALE_SOCKET" ] && break
  kill -0 "$TAILSCALED_PID" 2>/dev/null \
    || { tail -n 100 /var/log/tailscaled.log; die "tailscaled exited during startup."; }
  sleep 1
done
[ -S "$TAILSCALE_SOCKET" ] \
  || { tail -n 100 /var/log/tailscaled.log; die "tailscaled socket was not created."; }

TS_ARGS=(
  --hostname="$TAILSCALE_HOSTNAME"
  --netfilter-mode=off
  --accept-dns="$TAILSCALE_ACCEPT_DNS"
)

[ "$ENABLE_TAILSCALE_SSH" = "true" ] && TS_ARGS+=(--ssh)

if [ -n "${TAILSCALE_EXTRA_ARGS:-}" ]; then
  read -r -a _extra <<<"$TAILSCALE_EXTRA_ARGS"
  TS_ARGS+=("${_extra[@]}")
fi

# If the node is already logged in, do not send the auth key again
# (an expired key must not break an already-authenticated node).
STATE="$(tailscale --socket="$TAILSCALE_SOCKET" status --json 2>/dev/null \
  | jq -r '.BackendState // empty' 2>/dev/null || true)"

if [ "$STATE" != "Running" ]; then
  TS_ARGS+=(--auth-key="$TAILSCALE_KEY_AUTH")
else
  log "Tailscale is already authenticated; applying configuration only."
fi

OK=false
for attempt in 1 2 3; do
  if tailscale --socket="$TAILSCALE_SOCKET" up "${TS_ARGS[@]}"; then
    OK=true
    break
  fi
  log "tailscale up failed (attempt ${attempt}/3), retrying in 5s..."
  sleep 5
done

if [ "$OK" != "true" ]; then
  tail -n 100 /var/log/tailscaled.log || true
  die "tailscale up failed. Check TAILSCALE_KEY_AUTH and tailscaled logs."
fi

TS_IP=""
for _ in $(seq 1 15); do
  TS_IP="$(tailscale --socket="$TAILSCALE_SOCKET" ip -4 2>/dev/null | head -n1 || true)"
  [ -n "$TS_IP" ] && break
  sleep 1
done
log "Tailscale IPv4: ${TS_IP:-unknown}"
tailscale --socket="$TAILSCALE_SOCKET" status || true

# -------------------------------------------------------------------
# Ready banner
# -------------------------------------------------------------------
cat <<EOF

============================================================
  RAILWAY DEBIAN SSH - READY
============================================================
  User       : root
  Password   : ${ROOT_PASSWORD}
  SSH port   : ${SSH_PORT}
  Tailscale  : ${TS_IP:-unknown}
  Command    : ssh -p ${SSH_PORT} root@${TS_IP:-<tailscale-ip>}
============================================================
  Password is also stored at /root/.ssh_password
  Password changes on every container restart unless
  SSH_PASSWORD is set.
============================================================

EOF

exec /usr/sbin/sshd -D -e
