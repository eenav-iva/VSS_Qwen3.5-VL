#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/apply_to_vss.sh /path/to/video-search-and-summarization

Applies this Qwen 3.5 VL overlay to a full NVIDIA VSS checkout.
It copies only the files required for Qwen 3.5 VL support.
USAGE
}

if [[ $# -ne 1 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit $([[ $# -eq 1 ]] && echo 0 || echo 2)
fi

VSS_DIR="$1"
OVERLAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

if [[ ! -d "$VSS_DIR/.git" ]]; then
  echo "ERROR: $VSS_DIR is not a git checkout" >&2
  exit 2
fi

copy_path() {
  local rel="$1"
  mkdir -p "$VSS_DIR/$(dirname "$rel")"
  cp -a "$OVERLAY_DIR/$rel" "$VSS_DIR/$rel"
}

copy_path ".gitignore"
copy_path "agent/src/vss_agents/tools/video_understanding.py"
copy_path "deployments/developer-workflow/dev-profile-base/vss-agent/configs/config.yml"
copy_path "deployments/nim/compose.yml"
mkdir -p "$VSS_DIR/deployments/nim"
rm -rf "$VSS_DIR/deployments/nim/qwen3-5-4b"
cp -a "$OVERLAY_DIR/deployments/nim/qwen3-5-4b" "$VSS_DIR/deployments/nim/qwen3-5-4b"
copy_path "scripts/dev-profile.sh"
chmod +x "$VSS_DIR/scripts/dev-profile.sh"

echo "Applied Qwen 3.5 VL overlay to $VSS_DIR"
echo "Next: cd $VSS_DIR && ./scripts/dev-profile.sh --profile base --hardware-profile RTXPRO6000BW --vlm Qwen/Qwen3.5-4B up"
