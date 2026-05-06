#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/brev_launchable_qwen35_vss.sh [workdir]

Qwen overlay wrapper for the official VSS 3.1 Brev Launchable flow.

The official VSS 3.1 launchable uses:
  video-search-and-summarization/scripts/deploy_vss_launchable.ipynb

This script deliberately reuses that VSS 3.1 checkout and its Docker Compose /
dev-profile deployment path. It only adds the Qwen 3.5 VL overlay step and
selects Qwen/Qwen3.5-4B as the local VLM.

Default workdir:
  $HOME/vss-qwen35-launchable

Important environment variables:
  NGC_CLI_API_KEY      Required for VSS/NIM/NVCR access.
  VSS_REF              VSS ref to checkout.
                       Default: a7f614e3aef578cbda0fc00a78315d51b5fb220e
                       This is the VSS 3.1.0 branch commit validated here.
  VSS_BRANCH           Official VSS branch to fetch before checking out VSS_REF.
                       Default: 3.1.0
  DEPLOY_SOURCE_PATH   Optional existing VSS launchable checkout. If set, this
                       path is used instead of cloning.
  OVERLAY_BRANCH       Overlay branch to fetch before checking out OVERLAY_REF.
                       Default: main
  OVERLAY_REF          Overlay ref to checkout when cloning this repo.
                       Default: main
  SKIP_OVERLAY_UPDATE  Reuse OVERLAY_DIR as-is instead of git updating it.
                       Useful when running from a systemd service installed
                       from the same checkout.
  HARDWARE_PROFILE     Default: RTXPRO6000BW
  HOST_IP_OVERRIDE     Optional internal IP override.
  EXTERNAL_IP_OVERRIDE Optional external IP override.

Examples:
  export NGC_CLI_API_KEY=...
  bash scripts/brev_launchable_qwen35_vss.sh

  DEPLOY_SOURCE_PATH=/home/ubuntu/video-search-and-summarization \
    bash scripts/brev_launchable_qwen35_vss.sh
USAGE
}

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit 0
fi

WORKDIR="${1:-${WORKDIR:-$HOME/vss-qwen35-launchable}}"
VSS_REPO_URL="${VSS_REPO_URL:-https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization.git}"
OVERLAY_REPO_URL="${OVERLAY_REPO_URL:-https://github.com/eenav-iva/VSS_Qwen3.5-VL.git}"
VSS_BRANCH="${VSS_BRANCH:-3.1.0}"
VSS_REF="${VSS_REF:-a7f614e3aef578cbda0fc00a78315d51b5fb220e}"
OVERLAY_BRANCH="${OVERLAY_BRANCH:-main}"
OVERLAY_REF="${OVERLAY_REF:-main}"
PROFILE="${PROFILE:-base}"
HARDWARE_PROFILE="${HARDWARE_PROFILE:-RTXPRO6000BW}"
VLM_MODEL="${VLM_MODEL:-Qwen/Qwen3.5-4B}"
VSS_DIR="${DEPLOY_SOURCE_PATH:-${VSS_DIR:-}}"
OVERLAY_DIR="${OVERLAY_DIR:-$WORKDIR/VSS_Qwen3.5-VL}"
LOG_FILE="${LOG_FILE:-$HOME/deploy_vss_qwen35.log}"

log() {
  printf '\n[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"
}

require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Missing required command: $1" >&2
    exit 1
  fi
}

read_etc_environment_value() {
  local key="$1"
  if [[ -f /etc/environment ]]; then
    awk -F= -v k="$key" '$1 == k {gsub(/^"|"$/, "", $2); print $2}' /etc/environment | tail -1
  fi
}

read_ngc_config_key() {
  local config_path="${NGC_CONFIG_PATH:-$HOME/.ngc/config}"
  if [[ -f "$config_path" ]]; then
    awk -F= 'tolower($1) ~ /^[[:space:]]*apikey[[:space:]]*$/ {
      value=$2
      sub(/^[[:space:]]*/, "", value)
      sub(/[[:space:]]*$/, "", value)
      if (value != "") print value
    }' "$config_path" | tail -1
  fi
}

detect_internal_ip() {
  ip route get 1.1.1.1 2>/dev/null | awk '/src/ {for (i=1;i<=NF;i++) if ($i=="src") print $(i+1)}' | head -1
}

detect_external_ip() {
  curl -s --max-time 5 ifconfig.me 2>/dev/null || curl -s --max-time 5 icanhazip.com 2>/dev/null || true
}

find_existing_vss_checkout() {
  local candidates=()
  [[ -n "${DEPLOY_SOURCE_PATH:-}" ]] && candidates+=("$DEPLOY_SOURCE_PATH")
  candidates+=("$HOME/video-search-and-summarization")
  candidates+=("$HOME/deployments/video-search-and-summarization")
  candidates+=("$WORKDIR/video-search-and-summarization")

  local candidate
  for candidate in "${candidates[@]}"; do
    if [[ -f "$candidate/scripts/deploy_vss_launchable.ipynb" && -f "$candidate/scripts/dev-profile.sh" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  return 1
}

checkout_or_update_repo() {
  local repo_url="$1"
  local branch="$2"
  local ref="$3"
  local dir="$4"
  local allow_dirty_at_ref="${5:-0}"

  if [[ -d "$dir/.git" ]]; then
    if [[ -n "$(git -C "$dir" status --porcelain)" ]]; then
      local current_ref
      current_ref="$(git -C "$dir" rev-parse HEAD)"
      if [[ "$allow_dirty_at_ref" == "1" && "$current_ref" == "$ref" ]]; then
        log "Reusing dirty repo at pinned ref: $dir"
        return 0
      fi
      echo "Refusing to update dirty repo: $dir" >&2
      echo "Commit, stash, or clean local changes first." >&2
      exit 1
    fi
    log "Updating existing repo: $dir"
    git -C "$dir" fetch origin "$branch" --tags --prune
  else
    log "Cloning $repo_url branch $branch -> $dir"
    git clone --branch "$branch" --single-branch "$repo_url" "$dir"
  fi

  git -C "$dir" checkout "$ref"
}

require_cmd git
require_cmd docker
require_cmd curl

if [[ -z "${NGC_CLI_API_KEY:-}" ]]; then
  NGC_CLI_API_KEY="$(read_ngc_config_key || true)"
  export NGC_CLI_API_KEY
fi

if [[ -z "${NGC_CLI_API_KEY:-}" ]]; then
  echo "NGC_CLI_API_KEY is required. Export it or configure ~/.ngc/config before running this script." >&2
  exit 1
fi

if [[ "$PROFILE" != "base" ]]; then
  echo "This Qwen overlay launchable currently supports PROFILE=base only." >&2
  exit 1
fi

if ! docker compose version >/dev/null 2>&1; then
  echo "Docker Compose plugin is required: docker compose version failed." >&2
  exit 1
fi

mkdir -p "$WORKDIR"

if [[ -z "$VSS_DIR" ]]; then
  if VSS_DIR="$(find_existing_vss_checkout)"; then
    log "Using existing official VSS 3.1 launchable checkout: $VSS_DIR"
  else
    VSS_DIR="$WORKDIR/video-search-and-summarization"
  fi
fi

checkout_or_update_repo "$VSS_REPO_URL" "$VSS_BRANCH" "$VSS_REF" "$VSS_DIR" "1"
if [[ "${SKIP_OVERLAY_UPDATE:-0}" == "1" && -f "$OVERLAY_DIR/scripts/apply_to_vss.sh" ]]; then
  log "Using existing overlay checkout without git update: $OVERLAY_DIR"
else
  checkout_or_update_repo "$OVERLAY_REPO_URL" "$OVERLAY_BRANCH" "$OVERLAY_REF" "$OVERLAY_DIR"
fi

VSS_NOTEBOOK="$VSS_DIR/scripts/deploy_vss_launchable.ipynb"
if [[ ! -f "$VSS_NOTEBOOK" ]]; then
  echo "Expected VSS 3.1 launchable notebook not found: $VSS_NOTEBOOK" >&2
  exit 1
fi

SCRIPT_DIR="$VSS_DIR/scripts"
if [[ ! -x "$SCRIPT_DIR/dev-profile.sh" ]]; then
  chmod +x "$SCRIPT_DIR/dev-profile.sh" || true
fi

HOST_IP="${HOST_IP_OVERRIDE:-$(detect_internal_ip)}"
EXTERNAL_IP="${EXTERNAL_IP_OVERRIDE:-$(detect_external_ip)}"

BREV_ENV_ID="${BREV_ENV_ID:-$(read_etc_environment_value BREV_ENV_ID || true)}"
if [[ -n "$BREV_ENV_ID" ]]; then
  export BREV_ENV_ID
  export BREV_LINK_PREFIX="${BREV_LINK_PREFIX:-77770}"
fi

if command -v nvidia-smi >/dev/null 2>&1; then
  log "GPU inventory"
  nvidia-smi --query-gpu=index,name,memory.total,driver_version --format=csv
fi

log "Version pins"
printf 'VSS launchable notebook: %s\n' "$VSS_NOTEBOOK"
printf 'VSS_REF: %s\n' "$(git -C "$VSS_DIR" rev-parse HEAD)"
printf 'OVERLAY_REF: %s\n' "$(git -C "$OVERLAY_DIR" rev-parse HEAD)"
printf 'PROFILE: %s\n' "$PROFILE"
printf 'HARDWARE_PROFILE: %s\n' "$HARDWARE_PROFILE"
printf 'VLM_MODEL: %s\n' "$VLM_MODEL"
printf 'HOST_IP: %s\n' "${HOST_IP:-<not detected>}"
printf 'EXTERNAL_IP: %s\n' "${EXTERNAL_IP:-<not detected>}"
if [[ -n "$BREV_ENV_ID" ]]; then
  printf 'BREV UI URL: https://%s-%s.brevlab.com\n' "$BREV_LINK_PREFIX" "$BREV_ENV_ID"
fi

log "Logging in to nvcr.io"
printf '%s' "$NGC_CLI_API_KEY" | docker login nvcr.io -u '$oauthtoken' --password-stdin

log "Applying Qwen overlay to the official VSS 3.1 launchable checkout"
bash "$OVERLAY_DIR/scripts/apply_to_vss.sh" "$VSS_DIR"

cat > "$WORKDIR/launch.env" <<EOF
VSS_REPO_URL=$VSS_REPO_URL
VSS_BRANCH=$VSS_BRANCH
VSS_REF=$(git -C "$VSS_DIR" rev-parse HEAD)
VSS_LAUNCHABLE_NOTEBOOK=$VSS_NOTEBOOK
OVERLAY_REPO_URL=$OVERLAY_REPO_URL
OVERLAY_REF=$(git -C "$OVERLAY_DIR" rev-parse HEAD)
PROFILE=$PROFILE
HARDWARE_PROFILE=$HARDWARE_PROFILE
VLM_NAME=$VLM_MODEL
VLM_MODEL_TYPE=vllm
VLM_PORT=30082
QWEN35_VLLM_IMAGE=${QWEN35_VLLM_IMAGE:-nvcr.io/nvidia/vllm:26.04-py3}
QWEN35_VLLM_GPU_MEMORY_UTILIZATION=${QWEN35_VLLM_GPU_MEMORY_UTILIZATION:-0.85}
QWEN35_VLLM_MAX_MODEL_LEN=${QWEN35_VLLM_MAX_MODEL_LEN:-65536}
HOST_IP=$HOST_IP
EXTERNAL_IP=$EXTERNAL_IP
EOF

cmd=(
  bash "$SCRIPT_DIR/dev-profile.sh" up
  --profile "$PROFILE"
  --hardware-profile "$HARDWARE_PROFILE"
  --vlm "$VLM_MODEL"
)

if [[ -n "$HOST_IP" ]]; then
  cmd+=(--host-ip "$HOST_IP")
fi

if [[ -n "$EXTERNAL_IP" && "$EXTERNAL_IP" != "$HOST_IP" ]]; then
  cmd+=(--external-ip "$EXTERNAL_IP")
fi

log "Launching through VSS 3.1 dev-profile path"
printf 'Command: %q ' "${cmd[@]}"
printf '\nFull log: %s\n' "$LOG_FILE"

(
  cd "$SCRIPT_DIR"
  "${cmd[@]}"
) 2>&1 | tee "$LOG_FILE"

log "Post-launch service status"
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}' | grep -E 'qwen3-5-4b|nvidia-nemotron-nano-9b-v2|vss-agent|metropolis-vss-ui|NAMES' || true

log "Qwen model endpoint"
curl --retry 60 --retry-delay 10 --retry-connrefused --retry-all-errors --max-time 15 -fsS http://127.0.0.1:30082/v1/models

log "Done"
printf 'Launch metadata saved to %s\n' "$WORKDIR/launch.env"
