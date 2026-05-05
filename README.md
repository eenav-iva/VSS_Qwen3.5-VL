# VSS with Qwen 3.5 VL

This repository is a compact overlay for adding `Qwen/Qwen3.5-4B` as the VLM behind NVIDIA Video Search and Summarization (VSS).

It contains only the files changed or added for the Qwen 3.5 VL deployment, plus the validation artifacts from the Brev run. It is not a full fork of the upstream VSS repository.

## What Was Done

- Added a local/shared GPU compose profile for `Qwen/Qwen3.5-4B` using `nvcr.io/nvidia/vllm:26.04-py3`.
- Added Qwen 3.5 VL model slug mapping to `scripts/dev-profile.sh`.
- Allowed VLM backend type `vllm` for Qwen and automatically selected it for Qwen VLMs.
- Wired VSS base-profile `video_understanding` to use `vst_video_clip_internal`, so Qwen receives internal VST URLs.
- Enabled `filter_thinking` for VSS video understanding.
- Patched Qwen thinking-output parsing for outputs that include `</think>` without an opening `<think>`.
- Added local ignore rules for VST/VSS runtime artifacts and generated env files.
- Validated VSS -> internal VST -> Qwen 3.5 VL with five videos.

## Files

- `deployments/nim/qwen3-5-4b/` - Qwen 3.5 VL vLLM compose profile and runbook.
- `deployments/nim/compose.yml` - includes the Qwen profile.
- `scripts/dev-profile.sh` - Qwen slug and `vllm` VLM backend mapping.
- `deployments/developer-workflow/dev-profile-base/vss-agent/configs/config.yml` - internal VST video URL wiring and Qwen output filtering.
- `agent/src/vss_agents/tools/video_understanding.py` - Qwen thinking-output parser fix.
- `patches/qwen35-vl-vss.patch` - full patch against upstream VSS commit `a7f614e`.
- `validation/` - VSS five-video run summaries.

## Launch Example

From a full VSS checkout with this overlay applied:

```bash
./scripts/dev-profile.sh --profile base --hardware-profile RTXPRO6000BW --vlm Qwen/Qwen3.5-4B up
```

Expected generated values:

```bash
VLM_NAME=Qwen/Qwen3.5-4B
VLM_NAME_SLUG=qwen3-5-4b
VLM_MODEL_TYPE=vllm
VLM_PORT=30082
QWEN35_VLLM_IMAGE=nvcr.io/nvidia/vllm:26.04-py3
```

## Validation Summary

Validated on Brev host `brev-ozqrazdlt`:

- `qwen3-5-4b` healthy on port `30082`.
- `vss-agent` healthy and using `vllm_vlm`.
- VSS generated internal VST URLs such as `http://<host-ip>:30888/vst/storage/temp_files/...mp4`.
- Qwen served VSS requests through `/v1/chat/completions` with HTTP 200.
- Five videos were processed through VSS `video_understanding`; see `validation/vss-five-video-summary.md`.
