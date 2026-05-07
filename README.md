# VSS Qwen 3.5 VL Overlay

Separate Git repo for adding `Qwen/Qwen3.5-4B` VL support to NVIDIA Video Search and Summarization (VSS).

This repo is intentionally an overlay, not a full VSS fork. Use it together with a normal VSS checkout:

```bash
git clone https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization.git
git clone <this-repo-url> vss-qwen35-vl-overlay
./vss-qwen35-vl-overlay/scripts/apply_to_vss.sh ./video-search-and-summarization
cd video-search-and-summarization
./scripts/dev-profile.sh --profile base --hardware-profile RTXPRO6000BW --vlm Qwen/Qwen3.5-4B up
```

Or apply and launch in one step:

```bash
./vss-qwen35-vl-overlay/scripts/deploy_qwen35_vss.sh ./video-search-and-summarization RTXPRO6000BW
```

For a concrete sizing and deployment example, see
[`examples/deployment-details.md`](examples/deployment-details.md).

For the exact validated VSS commit and runtime pins, see
[`VERSION_LOCK.md`](VERSION_LOCK.md).

## What This Adds

- Local/shared GPU compose profile for `Qwen/Qwen3.5-4B` using `nvcr.io/nvidia/vllm:26.04-py3`.
- `Qwen/Qwen3.5-4B` slug mapping in `scripts/dev-profile.sh`.
- `VLM_MODEL_TYPE=vllm` selection for Qwen VLMs.
- VSS base-profile `video_understanding` wired to `vst_video_clip_internal`, so local Qwen receives internal VST URLs instead of browser/Cloudflare/Slack URLs.
- `filter_thinking: true` for VSS video understanding.
- Qwen output parser fix for responses that include `</think>` without an opening `<think>`.
- Runtime ignore rules for generated env files, VST data, notebook checkpoints, and backup files.

## Files Included

- `deployments/nim/qwen3-5-4b/` - Qwen 3.5 VL vLLM compose profile and profile README.
- `deployments/nim/compose.yml` - includes the Qwen profile.
- `scripts/dev-profile.sh` - Qwen slug and `vllm` VLM backend mapping.
- `deployments/developer-workflow/dev-profile-base/vss-agent/configs/config.yml` - internal VST URL wiring and Qwen output filtering.
- `agent/src/vss_agents/tools/video_understanding.py` - Qwen thinking-output parser fix.
- `scripts/apply_to_vss.sh` - copy overlay files into a full VSS checkout.
- `scripts/deploy_qwen35_vss.sh` - apply overlay and start VSS with Qwen.
- `scripts/brev_launchable_qwen35_vss.sh` - Brev-friendly wrapper for the
  official VSS 3.1 launchable checkout and `dev-profile.sh` path, with this
  Qwen overlay applied before launch.
- `scripts/install_brev_autostart.sh` - installs a Brev/systemd boot service
  so VSS with Qwen starts automatically after Docker and network are ready.
- `scripts/vss_upload_summarize.py` - Linux/macOS/Windows Python client for
  uploading a video to VSS and requesting a summary through the API.
- `scripts/Send-VssVideo.ps1` - Windows PowerShell wrapper around the Python
  upload/summarize client.
- `patches/qwen35-vl-vss.patch` - complete patch against upstream VSS commit `a7f614e`.
- `validation/` - VSS five-video validation results.

## Expected VSS Settings

```bash
VLM_NAME=Qwen/Qwen3.5-4B
VLM_NAME_SLUG=qwen3-5-4b
VLM_MODEL_TYPE=vllm
VLM_PORT=30082
QWEN35_VLLM_IMAGE=nvcr.io/nvidia/vllm:26.04-py3
```

## Brev Launchable Script

On a fresh Brev GPU host:

```bash
git clone https://github.com/eenav-iva/VSS_Qwen3.5-VL.git
cd VSS_Qwen3.5-VL
export NGC_CLI_API_KEY=<your-ngc-key>
bash scripts/brev_launchable_qwen35_vss.sh
```

The script leverages the existing VSS 3.1 Brev launchable flow. It uses the
official VSS 3.1 launchable checkout and notebook location
`video-search-and-summarization/scripts/deploy_vss_launchable.ipynb`, applies
this overlay, then runs the same `dev-profile.sh` Docker Compose deployment path
with `Qwen/Qwen3.5-4B` selected as the local VLM.

By default it pins VSS to commit
`a7f614e3aef578cbda0fc00a78315d51b5fb220e`, the current `3.1.0` branch commit
used for validation, launches the `RTXPRO6000BW` base profile, and writes launch
metadata to
`$HOME/vss-qwen35-launchable/launch.env`.

For reruns after a reboot, the wrapper reuses an already-overlaid VSS checkout
only when it is still on the pinned VSS commit.

To make the same deployment come back automatically after a Brev reboot:

```bash
cd /home/ubuntu/vss-qwen35-vl-git
sudo bash scripts/install_brev_autostart.sh
sudo systemctl start vss-qwen35.service
```

The service also installs small Docker preflights. These repair the known Brev
boot case where `/var/lib/containerd` points at a missing ephemeral NVMe
directory before Docker starts, wait for `/opt/dlami/nvme` to be mounted, and
fix the Qwen vLLM Hugging Face cache volume ownership before the launchable
wrapper runs.
The Qwen vLLM container itself runs as `0:0`, which keeps Hugging Face cache
writes working even when Docker recreates the named volume as `root:root`.
After the Docker Compose launch finishes successfully, `vss-qwen35.service`
remains `active (exited)` and the VSS containers keep running under Docker.

## Remote API Summary Client

From a remote Linux machine that can SSH into the Brev host, open tunnels to
VSS, VST, and Qwen:

```bash
ssh -i ~/.ssh/brev_codex_ed25519 \
  -o ExitOnForwardFailure=yes \
  -N \
  -L 18000:127.0.0.1:8000 \
  -L 13088:127.0.0.1:30888 \
  -L 13082:127.0.0.1:30082 \
  ubuntu@3.15.151.25
```

Then run the upload and summary client from another terminal:

```bash
python3 scripts/vss_upload_summarize.py \
  --agent-url http://127.0.0.1:18000 \
  --vst-base-url http://127.0.0.1:13088 \
  --video /path/to/video.mp4 \
  --out-dir runs/vss_remote_upload \
  --timeout 2400
```

The client writes the upload request/response, summary request/response, and
`summary.md` under the selected output directory.

## Validation

Validated on a Brev GPU host:

- `qwen3-5-4b` healthy on port `30082`.
- `vss-agent` healthy and using `vllm_vlm`.
- VSS generated internal VST URLs like `http://<host-ip>:30888/vst/storage/temp_files/...mp4`.
- Qwen served VSS requests through `/v1/chat/completions` with HTTP 200.
- Five real videos were processed through VSS `video_understanding`; see `validation/vss-five-video-summary.md`.

## License

This overlay repository is licensed under the Apache License, Version 2.0. See
[`LICENSE`](LICENSE).

Some files are copied from or derived from
[`NVIDIA-AI-Blueprints/video-search-and-summarization`](https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization),
whose relevant source code is Apache-2.0 licensed. See [`NOTICE`](NOTICE) and
[`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).

This repository does not redistribute NVIDIA NIM containers, NVIDIA vLLM
containers, Qwen model weights, upstream VSS data assets, or validation videos.
Those artifacts are governed by their own applicable licenses and terms.
