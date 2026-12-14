# syntax=docker/dockerfile:1.7
#
# Text to speech: llama.cpp's llama-server with Kokoro-82M and the voice af_heart. One image per variant, both from
# this file (README "Build locally"):
#   CUDA 12, NVIDIA Maxwell GPUs (linux/amd64):    docker build --build-arg VARIANT=cuda .
#   CPU (linux/arm64; linux/amd64 for tests):      docker build --build-arg VARIANT=cpu .
# The workflow .github/workflows/image.yml builds, tests and publishes both.
#
# The model files are part of the image (checked against their SHA-256), so a container needs no download and no
# volume. The server answers the OpenAI-compatible POST /v1/audio/speech on port 8880 with WAV by default.

ARG VARIANT=cpu

FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS build-cpu
FROM nvidia/cuda:12.9.2-devel-ubuntu24.04@sha256:16656a1ef115bca9e1f820c6349876f1486d2b3c9a0e615773799fe402960dc5 AS build-cuda
FROM ubuntu:24.04@sha256:168a88cc61bdd95c8f871e3903d4e0a525e340c2b28a70dadd6d1503ecc7c391 AS base-cpu
FROM nvidia/cuda:12.9.2-runtime-ubuntu24.04@sha256:6d2a0dabc50c3bf14d27fc66822b6b1f94a325807ace17bd1997762307790587 AS base-cuda
# All layers on the GPU, and llama.cpp's automatic fit (which would move layers to the CPU when the GPU is nearly
# full) off: on a GPU that is too full the load fails and the container turns unhealthy, instead of Kokoro silently
# running on the CPU. llama-server reads these variables before its command line, so arguments still override them.
ENV LLAMA_ARG_N_GPU_LAYERS=all \
    LLAMA_ARG_FIT=off

# llama-server from llama.cpp release b12494, the first release with Kokoro (and /v1/audio/speech), by its commit.
FROM build-${VARIANT} AS llama
ARG VARIANT
ARG LLAMA_CPP_RELEASE=b12494
ARG LLAMA_CPP_COMMIT=307e3f1551c2c3c6c0560c454ab46bb64baeb2df
RUN apt-get update \
    && apt-get install -y --no-install-recommends build-essential cmake git ca-certificates \
    && rm -rf /var/lib/apt/lists/*
RUN git init -q /src \
    && git -C /src fetch -q --depth 1 https://github.com/ggml-org/llama.cpp "refs/tags/$LLAMA_CPP_RELEASE" \
    && [ "$(git -C /src rev-parse FETCH_HEAD^{commit})" = "$LLAMA_CPP_COMMIT" ] \
    && git -C /src checkout -q FETCH_HEAD
COPY build-llama-server.sh /usr/local/bin/
RUN build-llama-server.sh /src "$VARIANT" /opt/llama/bin

FROM base-${VARIANT} AS runtime
LABEL org.opencontainers.image.title="tts-gateway" \
      org.opencontainers.image.description="Kokoro-82M text to speech (voice af_heart) with llama.cpp's llama-server, OpenAI-compatible POST /v1/audio/speech on port 8880. Bundled third-party licences: THIRD-PARTY.md in the source repository."
RUN apt-get update \
    && apt-get install -y --no-install-recommends libgomp1 curl \
    && rm -rf /var/lib/apt/lists/*
# Kokoro-82M (Apache-2.0), converted for llama.cpp: the model and the projector that holds the vocoder and the voices.
ADD --checksum=sha256:be19298184f1a2577eb20e4689f1e2b315cbf474c39e113f192991fef3c85c6e \
    https://huggingface.co/ggml-org/Kokoro-82M-GGUF/resolve/ed4a98eab16351c7d803ff011e88267a5b036666/Kokoro-82M-F32.gguf \
    /opt/models/Kokoro-82M-F32.gguf
ADD --checksum=sha256:071d20f53b7c5d64b08a24bff5dfb77c2ea0df843a7c6c2356998a735ec6929d \
    https://huggingface.co/ggml-org/Kokoro-82M-GGUF/resolve/ed4a98eab16351c7d803ff011e88267a5b036666/mmproj-Kokoro-82M-F16.gguf \
    /opt/models/mmproj-Kokoro-82M-F16.gguf
RUN chmod 0644 /opt/models/*
COPY --from=llama /opt/llama/bin/ /opt/llama/bin/
RUN useradd --system --uid 10001 --no-create-home --home-dir /nonexistent kokoro
ENV PATH=/opt/llama/bin:$PATH
USER kokoro
WORKDIR /tmp
EXPOSE 8880
HEALTHCHECK --interval=30s --timeout=5s --start-period=60s \
    CMD curl -fsS -o /dev/null --max-time 4 http://127.0.0.1:8880/health
# --offline: never download anything. --no-webui: the API only. The voice af_heart is the default; callers name it.
# -ub 128: a long reply is spoken in short segments (cut at sentence ends, commas if needed), so the vocoder's graph
# and memory pool stay small; that is what lets Kokoro fit on a 2 GB GPU next to another model. The audio gets short
# pauses at the cuts. --sleep-idle-seconds 300: after 5 idle minutes the server frees the model, the graph and the
# pool (on the GPU only the CUDA context stays); the next reply reloads them first.
ENTRYPOINT ["llama-server", "--offline", "--no-webui", "--host", "0.0.0.0", "--port", "8880", \
    "--model", "/opt/models/Kokoro-82M-F32.gguf", "--mmproj", "/opt/models/mmproj-Kokoro-82M-F16.gguf", \
    "--alias", "kokoro", "--tts-voice", "af_heart", "-ub", "128", "--sleep-idle-seconds", "300"]
