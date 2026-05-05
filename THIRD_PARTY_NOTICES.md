# Third-Party Notices

This repository is a source-code overlay for NVIDIA Video Search and
Summarization (VSS). It does not redistribute model weights, NIM containers,
Docker images, or video files.

## Upstream VSS

- Project: NVIDIA-AI-Blueprints/video-search-and-summarization
- URL: https://github.com/NVIDIA-AI-Blueprints/video-search-and-summarization
- Code license used by this overlay: Apache License 2.0
- Note: The upstream repository also includes separate terms for NVIDIA data
  assets. This overlay does not redistribute those upstream data assets.

## Qwen 3.5 VL

- Model reference: Qwen/Qwen3.5-4B
- URL: https://huggingface.co/Qwen/Qwen3.5-4B
- Model card license: Apache License 2.0
- Note: This repository references the model ID and deployment settings only.
  It does not redistribute Qwen model weights or tokenizer artifacts.

## NVIDIA vLLM Container

- Container reference: `nvcr.io/nvidia/vllm:26.04-py3`
- Registry: NVIDIA NGC
- Note: Pulling and running this container is governed by the applicable NVIDIA
  NGC/container terms. This repository does not redistribute the image.

## NVIDIA NIM Models And Containers

- Referenced runtime services include NVIDIA Nemotron Nano and other NVIDIA NIM
  microservices used by VSS.
- Note: Pulling and running NIM containers and model artifacts is governed by
  the applicable NVIDIA NGC, NVIDIA AI Enterprise, model, and API catalog terms.
  This repository only contains source-code configuration for deployment.

## Validation Outputs

The `validation/` directory contains text and JSON summaries from local VSS
test runs. It does not contain the source video files used for those tests.
