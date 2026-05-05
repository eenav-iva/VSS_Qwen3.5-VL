# Qwen 3.5 VL for VSS

This profile runs `Qwen/Qwen3.5-4B` through the NVIDIA vLLM container and exposes an OpenAI-compatible VLM endpoint for VSS. The tested image is `nvcr.io/nvidia/vllm:26.04-py3`.

## What Changed

- Added the `qwen3-5-4b` local and shared-GPU compose services.
- Added `Qwen/Qwen3.5-4B` to `scripts/dev-profile.sh` and maps Qwen VLMs to `VLM_MODEL_TYPE=vllm`.
- Wired base-profile `video_understanding` to `vst_video_clip_internal` so local Qwen receives internal VST URLs, not external browser URLs.
- Enabled `filter_thinking` and extended Qwen thinking parsing for outputs that include `</think>` without an opening `<think>`.

## Launch Example

```bash
./scripts/dev-profile.sh --profile base --hardware-profile RTXPRO6000BW --vlm Qwen/Qwen3.5-4B up
```

Useful generated values for this profile:

```bash
VLM_NAME=Qwen/Qwen3.5-4B
VLM_NAME_SLUG=qwen3-5-4b
VLM_MODEL_TYPE=vllm
VLM_PORT=30082
QWEN35_VLLM_IMAGE=nvcr.io/nvidia/vllm:26.04-py3
```

## Validation Performed

On the Brev host, Qwen was verified behind VSS with internal VST URLs:

- `qwen3-5-4b` healthy on port `30082`.
- `vss-agent` healthy and using `vllm_vlm`.
- VSS generated URLs like `http://<host-ip>:30888/vst/storage/temp_files/...mp4` for Qwen analysis.
- Qwen served VSS calls via `POST /v1/chat/completions` with HTTP 200.
- Five videos were processed through VSS `video_understanding`; summaries are saved on the test machine under `/home/ubuntu/vss-qwen35-results/vss-five/`.
