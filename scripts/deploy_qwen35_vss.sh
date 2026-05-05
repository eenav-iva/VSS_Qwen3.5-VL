#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/deploy_qwen35_vss.sh /path/to/video-search-and-summarization [hardware-profile]

Applies the overlay and starts VSS base profile with Qwen/Qwen3.5-4B as the VLM.
Default hardware profile: RTXPRO6000BW

Required environment:
  NGC_CLI_API_KEY or existing NGC Docker login for nvcr.io
Optional environment:
  HF_TOKEN or HUGGING_FACE_HUB_TOKEN if your model access requires it
USAGE
}

if [[ $# -lt 1 || $# -gt 2 || "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
  usage
  exit $([[ $# -ge 1 ]] && echo 0 || echo 2)
fi

VSS_DIR="$1"
HARDWARE_PROFILE="${2:-RTXPRO6000BW}"
OVERLAY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

"$OVERLAY_DIR/scripts/apply_to_vss.sh" "$VSS_DIR"
cd "$VSS_DIR"
./scripts/dev-profile.sh --profile base --hardware-profile "$HARDWARE_PROFILE" --vlm Qwen/Qwen3.5-4B up
