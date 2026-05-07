#!/usr/bin/env bash
set -euo pipefail

SERVICE_NAME="${SERVICE_NAME:-vss-qwen35}"
BREV_USER="${BREV_USER:-ubuntu}"
BREV_HOME="${BREV_HOME:-/home/$BREV_USER}"
OVERLAY_DIR="${OVERLAY_DIR:-$BREV_HOME/vss-qwen35-vl-git}"
VSS_DIR="${VSS_DIR:-$BREV_HOME/video-search-and-summarization}"
WORKDIR="${WORKDIR:-$BREV_HOME/vss-qwen35-launchable}"
PROFILE="${PROFILE:-base}"
HARDWARE_PROFILE="${HARDWARE_PROFILE:-RTXPRO6000BW}"
VLM_MODEL="${VLM_MODEL:-Qwen/Qwen3.5-4B}"
QWEN_CACHE_VOLUME="${QWEN_CACHE_VOLUME:-mdx_qwen3_5_4b_cache}"
QWEN_CACHE_UID="${QWEN_CACHE_UID:-0}"
QWEN_CACHE_GID="${QWEN_CACHE_GID:-0}"
ENV_FILE="${ENV_FILE:-/etc/$SERVICE_NAME.env}"
LOG_FILE="${LOG_FILE:-/var/log/$SERVICE_NAME-autostart.log}"
if [[ -d "$VSS_DIR/.git" ]]; then
  VSS_REF="${VSS_REF:-$(git -C "$VSS_DIR" rev-parse HEAD)}"
else
  VSS_REF="${VSS_REF:-a7f614e3aef578cbda0fc00a78315d51b5fb220e}"
fi

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Run with sudo: sudo bash scripts/install_brev_autostart.sh" >&2
  exit 1
fi

if [[ ! -d "$OVERLAY_DIR" ]]; then
  echo "Overlay checkout not found: $OVERLAY_DIR" >&2
  exit 1
fi

if [[ ! -f "$OVERLAY_DIR/scripts/brev_launchable_qwen35_vss.sh" ]]; then
  echo "Launchable wrapper not found in overlay checkout: $OVERLAY_DIR" >&2
  exit 1
fi

install -d -m 0755 /usr/local/sbin
cat > /usr/local/sbin/vss-qwen35-prepare-docker.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

wait_for_mount() {
  local mount_path="$1"
  if command -v mountpoint >/dev/null 2>&1; then
    for _ in $(seq 1 30); do
      if mountpoint -q "$mount_path"; then
        return 0
      fi
      sleep 1
    done
    echo "Timed out waiting for mount: $mount_path" >&2
    return 1
  fi
}

fix_broken_symlink_dir() {
  local link_path="$1"
  if [[ -L "$link_path" && ! -e "$link_path" ]]; then
    local target
    target="$(readlink "$link_path")"
    if [[ -n "$target" ]]; then
      mkdir -p "$target"
      chmod 0711 "$target" || true
    fi
  fi
}

wait_for_mount /opt/dlami/nvme || true
fix_broken_symlink_dir /var/lib/containerd

if [[ -f /etc/docker/daemon.json ]]; then
  data_root="$(sed -nE 's/.*"data-root"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' /etc/docker/daemon.json | tail -1)"
  if [[ -n "${data_root:-}" ]]; then
    mkdir -p "$data_root"
    chmod 0711 "$data_root" || true
  fi
fi

systemctl reset-failed docker.service || true
EOF
chmod 0755 /usr/local/sbin/vss-qwen35-prepare-docker.sh

cat > /usr/local/sbin/vss-qwen35-prepare-qwen-cache.sh <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

cache_volume="${QWEN_CACHE_VOLUME:-mdx_qwen3_5_4b_cache}"
cache_uid="${QWEN_CACHE_UID:-1000}"
cache_gid="${QWEN_CACHE_GID:-1000}"

docker volume create "$cache_volume" >/dev/null
cache_path="$(docker volume inspect "$cache_volume" --format '{{ .Mountpoint }}')"
if [[ -z "$cache_path" || "$cache_path" == "<no value>" ]]; then
  echo "Unable to resolve Docker volume mountpoint for $cache_volume" >&2
  exit 1
fi

mkdir -p "$cache_path/huggingface"
chown -R "$cache_uid:$cache_gid" "$cache_path"
chmod -R u+rwX,g+rwX "$cache_path"
EOF
chmod 0755 /usr/local/sbin/vss-qwen35-prepare-qwen-cache.sh

cat > /etc/systemd/system/vss-qwen35-docker-prepare.service <<EOF
[Unit]
Description=Prepare Docker storage for VSS Qwen autostart
DefaultDependencies=no
After=local-fs.target
Before=containerd.service docker.service
RequiresMountsFor=/opt/dlami/nvme

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/vss-qwen35-prepare-docker.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

install -d -m 0755 /etc/systemd/system/docker.service.d
cat > /etc/systemd/system/docker.service.d/10-vss-qwen35-prepare.conf <<'EOF'
[Unit]
Requires=vss-qwen35-docker-prepare.service
After=vss-qwen35-docker-prepare.service
EOF

install -d -m 0755 /etc/systemd/system/containerd.service.d
cat > /etc/systemd/system/containerd.service.d/10-vss-qwen35-prepare.conf <<'EOF'
[Unit]
Requires=vss-qwen35-docker-prepare.service
After=vss-qwen35-docker-prepare.service
EOF

cat > "$ENV_FILE" <<EOF
HOME=$BREV_HOME
WORKDIR=$WORKDIR
DEPLOY_SOURCE_PATH=$VSS_DIR
VSS_DIR=$VSS_DIR
VSS_REF=$VSS_REF
OVERLAY_DIR=$OVERLAY_DIR
SKIP_OVERLAY_UPDATE=1
PROFILE=$PROFILE
HARDWARE_PROFILE=$HARDWARE_PROFILE
VLM_MODEL=$VLM_MODEL
QWEN_CACHE_VOLUME=$QWEN_CACHE_VOLUME
QWEN_CACHE_UID=$QWEN_CACHE_UID
QWEN_CACHE_GID=$QWEN_CACHE_GID
LOG_FILE=$BREV_HOME/deploy_vss_qwen35.log
EOF
chmod 0644 "$ENV_FILE"

touch "$LOG_FILE"
chown "$BREV_USER:$BREV_USER" "$LOG_FILE" || true
chmod 0644 "$LOG_FILE"

cat > "/etc/systemd/system/$SERVICE_NAME.service" <<EOF
[Unit]
Description=NVIDIA VSS with Qwen 3.5 VL
Wants=network-online.target docker.service
After=network-online.target docker.service
Requires=docker.service
StartLimitIntervalSec=1800
StartLimitBurst=3

[Service]
Type=oneshot
RemainAfterExit=yes
User=$BREV_USER
Group=$BREV_USER
WorkingDirectory=$OVERLAY_DIR
EnvironmentFile=-$ENV_FILE
ExecStartPre=+/usr/local/sbin/vss-qwen35-prepare-qwen-cache.sh
ExecStart=/bin/bash $OVERLAY_DIR/scripts/brev_launchable_qwen35_vss.sh
Restart=on-failure
RestartSec=120
TimeoutStartSec=0
StandardOutput=append:$LOG_FILE
StandardError=append:$LOG_FILE

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable vss-qwen35-docker-prepare.service
systemctl enable "$SERVICE_NAME.service"

echo "Installed $SERVICE_NAME.service"
echo "Environment: $ENV_FILE"
echo "Log: $LOG_FILE"
echo
echo "Start now:"
echo "  sudo systemctl start $SERVICE_NAME.service"
echo
echo "Check status:"
echo "  sudo systemctl status $SERVICE_NAME.service --no-pager -l"
echo "  sudo journalctl -u $SERVICE_NAME.service -f"
