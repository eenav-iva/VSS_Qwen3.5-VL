# Deployment Details Example

This example documents the validated Brev deployment used for the Qwen 3.5 VL VSS overlay.

## Tested Host

- Instance: Brev GPU host
- GPUs: 2x NVIDIA RTX PRO 6000 Blackwell Server Edition
- GPU memory: 97,887 MiB per GPU
- Driver: 580.126.09
- System RAM: 499 GiB
- Docker image storage: about 76 GB
- Model cache storage: about 26 GB for Nemotron plus Qwen

## Live GPU Layout

The validated deployment runs the text LLM and visual VLM on separate GPUs.

| GPU | Service | Model | Port | Observed VRAM |
| --- | --- | --- | --- | --- |
| GPU 0 | `nvidia-nemotron-nano-9b-v2` | `nvidia/nvidia-nemotron-nano-9b-v2` | `30081` | about 86.9 GiB |
| GPU 0 | VST streamprocessing | VST process | internal | about 0.6 GiB |
| GPU 1 | `qwen3-5-4b` | `Qwen/Qwen3.5-4B` via vLLM | `30082` | about 83.6 GiB |

The rest of VSS is CPU-side in this setup:

- `vss-agent`
- `metropolis-vss-ui`
- `vss-proxy`
- Redis/Postgres/Phoenix
- VST ingress/MCP/sensor containers

## Generated VSS Settings

The working deployment used these generated values:

```bash
HARDWARE_PROFILE=RTXPRO6000BW
LLM_DEVICE_ID=0
VLM_DEVICE_ID=1
LLM_NAME=nvidia/nvidia-nemotron-nano-9b-v2
VLM_NAME=Qwen/Qwen3.5-4B
VLM_MODEL_TYPE=vllm
LLM_PORT=30081
VLM_PORT=30082
QWEN35_VLLM_IMAGE=nvcr.io/nvidia/vllm:26.04-py3
```

The Qwen service starts vLLM with:

```bash
python3 -m vllm.entrypoints.openai.api_server \
  --model Qwen/Qwen3.5-4B \
  --trust-remote-code \
  --tensor-parallel-size 1 \
  --gpu-memory-utilization 0.85 \
  --port 8000 \
  --max-model-len 65536
```

## Minimum Requirements

For the exact validated deployment:

- Recommended minimum GPU: 2x GPUs with about 96 GB VRAM each.
- Recommended system RAM: 128 GB minimum, 256 GB preferred.
- Recommended disk: 250 GB minimum, 500 GB preferred if retaining VST videos/results.
- Docker/NVIDIA runtime: NVIDIA Container Toolkit with a driver new enough for `nvcr.io/nvidia/vllm:26.04-py3`.

Why two GPUs: in the validated configuration, the Nemotron LLM and Qwen VLM each reserve more than 80 GiB VRAM. They do not comfortably fit together on one 96 GB GPU.

For a smaller or cheaper deployment, tune Qwen down first:

```bash
export QWEN35_VLLM_MAX_MODEL_LEN=32768
export QWEN35_VLLM_GPU_MEMORY_UTILIZATION=0.65
```

For shared-GPU experiments, use the shared profile knobs:

```bash
export QWEN35_VLLM_SHARED_MAX_MODEL_LEN=32768
export QWEN35_VLLM_SHARED_GPU_MEMORY_UTILIZATION=0.4
```

Shared-GPU mode was not the validated production path for this run.

## Deployment Flow With VSS

Clone VSS and this overlay side by side:

```bash
git clone https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization.git
git clone <this-repo-url> vss-qwen35-vl-overlay
```

Apply the overlay:

```bash
./vss-qwen35-vl-overlay/scripts/apply_to_vss.sh ./video-search-and-summarization
```

Launch VSS base profile with Qwen 3.5 VL:

```bash
cd video-search-and-summarization
./scripts/dev-profile.sh --profile base --hardware-profile RTXPRO6000BW --vlm Qwen/Qwen3.5-4B up
```

Or apply and launch in one command:

```bash
./vss-qwen35-vl-overlay/scripts/deploy_qwen35_vss.sh ./video-search-and-summarization RTXPRO6000BW
```

## Expected Runtime Checks

Confirm containers:

```bash
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Ports}}'
```

Expected key services:

- `qwen3-5-4b` healthy on `0.0.0.0:30082->8000`
- `nvidia-nemotron-nano-9b-v2` healthy on `0.0.0.0:30081->8000`
- `vss-agent` healthy on `8000`
- `metropolis-vss-ui` on `3000`

Confirm Qwen:

```bash
curl http://127.0.0.1:30082/v1/models
```

Expected model id:

```text
Qwen/Qwen3.5-4B
```

Confirm VSS is handing Qwen internal VST URLs by checking `vss-agent` logs for:

```text
[Video Understanding] VIDEO URL FOR VLM ANALYSIS: http://<host-ip>:30888/vst/storage/temp_files/...mp4
```

Confirm Qwen served the VSS request by checking `qwen3-5-4b` logs for:

```text
POST /v1/chat/completions HTTP/1.1" 200 OK
```

## Validated VSS Results

Five videos were processed through VSS `video_understanding` using this path:

```text
VSS UI / VSS agent -> internal VST clip URL -> Qwen 3.5 VL vLLM endpoint
```

See:

- `validation/vss-five-video-summary.md`
- `validation/vss-five-results.json`
