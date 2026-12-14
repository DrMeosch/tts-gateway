# tts-gateway

Text to speech with [Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M) as a container image, for self-hosting
behind an OpenAI-compatible proxy.

The image runs [llama.cpp](https://github.com/ggml-org/llama.cpp)'s `llama-server` (release `b12494`) with Kokoro-82M
in its [GGUF conversion](https://huggingface.co/ggml-org/Kokoro-82M-GGUF) and the voice `af_heart` (American English).
It answers the OpenAI-compatible `POST /v1/audio/speech` on port 8880. The model files are part of the image and are
checked against their SHA-256 at build time, so a container downloads nothing and needs no volume.

> Status: alpha. Image tags, defaults and the command line can still change between releases. Pin an image by its
> digest (see [Image tags](#image-tags)).

## Variants

| Variant | Platform | For |
| --- | --- | --- |
| `cuda` | `linux/amd64` | NVIDIA GPUs of the Maxwell generation (compute capability 5.0 and 5.2) with CUDA 12 |
| `cpu` | `linux/arm64` | 64-bit ARM CPUs. It picks the faster build for CPUs with the ARMv8.2 dot-product instructions and falls back to plain ARMv8 |

## Run

CPU variant, on an arm64 host:

```sh
docker run -d --name tts-gateway -p 127.0.0.1:8880:8880 \
  --read-only --tmpfs /tmp:size=64m --memory 3g --cap-drop ALL --security-opt no-new-privileges:true \
  ghcr.io/drmeosch/tts-gateway:cpu
```

CUDA variant, on an amd64 host with an NVIDIA driver for CUDA 12 and the
[NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/):

```sh
docker run -d --name tts-gateway --gpus all -p 127.0.0.1:8880:8880 \
  --read-only --tmpfs /tmp:size=64m --memory 3g --cap-drop ALL --security-opt no-new-privileges:true \
  ghcr.io/drmeosch/tts-gateway:cuda
```

The server has no authentication: keep the port on a private network or behind a proxy that checks keys, as above
where it is only published on the loopback address. The container runs as an unprivileged user, works with a
read-only root file system and reports its state through the Docker health check (`GET /health`).

Speak:

```sh
curl -fsS http://127.0.0.1:8880/v1/audio/speech \
  -H 'Content-Type: application/json' \
  -d '{"model": "kokoro", "input": "Hello, this is a test.", "voice": "af_heart"}' \
  -o hello.wav
```

The request follows the [OpenAI speech API](https://platform.openai.com/docs/api-reference/audio/createSpeech) with
the differences of llama-server (see its
[README](https://github.com/ggml-org/llama.cpp/blob/b12494/tools/server/README.md)):

- `voice` is `af_heart`. OpenAI voice names such as `alloy` are rejected, so a proxy that checks the model with a
  default voice must be told to use `af_heart`.
- `response_format` is `wav` (the default) or `pcm`. The sample rate is Kokoro's 24 kHz.
- `speed` changes the speaking rate, for example `1.2`.
- `model` is the alias `kokoro`.
- The input is English text. A text longer than one segment (about 510 phonemes) is spoken segment by segment.

In an OpenAI-compatible proxy, register the server as an OpenAI-compatible text-to-speech model with the base URL
`http://<host>:8880/v1`, the model `kokoro` and any API key.

## Command line and GPU memory

The image starts `llama-server` with:

| Flag | Why |
| --- | --- |
| `--offline` | Never download anything; the model files are in the image. |
| `--no-webui` | The API only. |
| `--host 0.0.0.0 --port 8880` | Listen on port 8880 inside the container. |
| `--model`, `--mmproj` | Kokoro-82M and its projector, which holds the vocoder and the voices. |
| `--alias kokoro` | The model name in requests. |
| `--tts-voice af_heart` | The default voice. |
| `-ub 128` | A long reply is spoken in short segments (cut at sentence ends, at commas if needed), so the vocoder's graph and memory pool stay small. That is what lets Kokoro fit on a 2 GB GPU next to another model. The audio gets short pauses at the cuts. |
| `--sleep-idle-seconds 300` | After 5 idle minutes the server frees the model, the graph and the memory pool; on the GPU only the CUDA context stays. The next request reloads them first, which makes it a little slower. |

The `cuda` variant also sets these environment variables:

| Variable | Why |
| --- | --- |
| `LLAMA_ARG_N_GPU_LAYERS=all` | All layers on the GPU. |
| `LLAMA_ARG_FIT=off` | llama.cpp's automatic fit would move layers to the CPU when the GPU is nearly full. Without it, a GPU that is too full makes the load fail and the container turns unhealthy, instead of Kokoro silently running on the CPU. |

Arguments after the image name are appended to the command line and override the flags above (the last value wins),
for example `--sleep-idle-seconds 900`. Command-line arguments also override the environment variables, as does
`docker run -e`.

## Image tags

Images are published to `ghcr.io/drmeosch/tts-gateway` by every push to `main` that changes the image:

| Tag | Moves | Content |
| --- | --- | --- |
| `cuda`, `cpu` | yes | The latest build of each variant. |
| `<short commit SHA>-cuda`, `<short commit SHA>-cpu` | no | The build of that commit. |

Each run prints the exact references, `ghcr.io/drmeosch/tts-gateway:<tag>@sha256:<digest>`, in its summary. For a
deployment, use such a reference with its digest: it always names the same image, even if a tag is pushed again.

## Build locally

```sh
docker build --build-arg VARIANT=cpu -t tts-gateway:cpu .     # on arm64; on amd64 a build for AVX2 CPUs, for tests
docker build --build-arg VARIANT=cuda -t tts-gateway:cuda .   # on amd64
```

The CUDA build compiles llama.cpp's CUDA kernels and takes a while (about 25 minutes on 4 cores); it needs no GPU.
The CPU variant also builds on amd64 (for CPUs with AVX2 and FMA), which is how to try the image on a machine without
a GPU or an ARM CPU.

Test a CPU build (needs only Docker):

```sh
tests/smoke-test.sh tts-gateway:cpu
```

The smoke test starts the image read-only on an internal Docker network and speaks a reply of about 600 characters.
The reply must be a WAV file about as long as its sentences spoken one by one, and it must come back the same after
the server has slept and reloaded the model.

## How it is built

- [`Dockerfile`](Dockerfile): both variants. llama.cpp is fetched by its release tag and checked against the
  expected commit; the base images are pinned by digest; the model files are pinned by revision and SHA-256.
- [`build-llama-server.sh`](build-llama-server.sh): the llama.cpp build of each variant.
- [`.github/workflows/image.yml`](.github/workflows/image.yml): builds both variants natively on GitHub-hosted
  runners (`cuda` on amd64, `cpu` on arm64), runs the smoke test on the `cpu` build, checks that the `cuda` build finds
  all its libraries, and on `main` publishes the tested images.

## Licence

The files of this repository are under the [MIT licence](LICENSE). The image bundles third-party software and model
weights under their own licences, listed in [THIRD-PARTY.md](THIRD-PARTY.md). Security issues: see
[SECURITY.md](SECURITY.md).
