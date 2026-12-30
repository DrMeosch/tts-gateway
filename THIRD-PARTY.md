# Third-party software and models in the image

The files of this repository are under the [MIT licence](LICENSE). The published images also contain the
third-party software and model weights below, each under its own licence. This list covers what the image adds and
the base images it is built on; the build stages (compilers, CUDA development kit) are not part of the published
images.

## llama.cpp (`llama-server`)

- Source: [ggml-org/llama.cpp](https://github.com/ggml-org/llama.cpp), release `b12494`
  (commit `307e3f1551c2c3c6c0560c454ab46bb64baeb2df`), built from source into `/opt/llama/bin`
  with the changes in [`patches/`](patches).
- Licence: [MIT](https://github.com/ggml-org/llama.cpp/blob/b12494/LICENSE), Copyright (c) 2023-2026 The ggml
  authors.
- Code that llama.cpp vendors and that is compiled into `llama-server`, each under its own licence (see the files in
  [`vendor/`](https://github.com/ggml-org/llama.cpp/tree/b12494/vendor) and
  [`licenses/`](https://github.com/ggml-org/llama.cpp/tree/b12494/licenses)):
  - [cpp-httplib](https://github.com/yhirose/cpp-httplib): MIT, Copyright (c) 2017 yhirose.
  - [nlohmann/json](https://github.com/nlohmann/json): MIT, Copyright (c) 2013-2025 Niels Lohmann.
  - [miniaudio](https://github.com/mackron/miniaudio): public domain or MIT No Attribution, at your choice.
  - [stb_image](https://github.com/nothings/stb): MIT or public domain, at your choice.
  - [subprocess.h](https://github.com/sheredom/subprocess.h): public domain (The Unlicense).
  - Hash functions in `vendor/hash`: xxHash (BSD 2-Clause, Copyright (c) 2012-2021 Yann Collet), rotate-bits (MIT,
    Copyright (c) 2021 William Casarin), SHA-1 and SHA-256 (public domain).

## Kokoro-82M and its GGUF conversion

- Model: [hexgrad/Kokoro-82M](https://huggingface.co/hexgrad/Kokoro-82M), licence
  [Apache-2.0](https://www.apache.org/licenses/LICENSE-2.0). The voice `af_heart` and the other voices of the model are
  part of the same release.
- Conversion for llama.cpp: [ggml-org/Kokoro-82M-GGUF](https://huggingface.co/ggml-org/Kokoro-82M-GGUF), revision
  `ed4a98eab16351c7d803ff011e88267a5b036666`, licence Apache-2.0. The image contains its files
  `Kokoro-82M-F32.gguf` and `mmproj-Kokoro-82M-F16.gguf` unchanged, in `/opt/models`.
- The conversion stores the data of the English text-to-phonemes step in the model file:
  - the pronunciation dictionaries of [misaki](https://github.com/hexgrad/misaki) 0.9.4, licence Apache-2.0;
  - the English part-of-speech tagger `averaged_perceptron_tagger_eng` of the [NLTK data](https://www.nltk.org/nltk_data/),
    from [textblob-aptagger](https://github.com/sloria/textblob-aptagger), licence MIT.

## NVIDIA CUDA runtime (`cuda` variant only)

- Base image: `nvidia/cuda:12.9.2-runtime-ubuntu24.04` (pinned by digest in the [Dockerfile](Dockerfile)), from
  [NVIDIA's CUDA container images](https://gitlab.com/nvidia/container-images/cuda).
- It contains the CUDA 12.9 runtime libraries (among them cudart, cuBLAS and cuBLASLt, which `llama-server` uses) and
  NCCL, NVIDIA proprietary software.
- The base image and its contents are governed by the NVIDIA Deep Learning Container License, kept in the image at
  `/NGC-DL-CONTAINER-LICENSE` (also in
  [NVIDIA's repository](https://gitlab.com/nvidia/container-images/cuda/-/blob/master/NGC-DL-CONTAINER-LICENSE)). The
  `cuda` image is a derived container that includes the entire base image plus `llama-server` and the model, as that
  licence allows, and it is distributed subject to the same terms: by using the `cuda` image you accept that licence
  for the NVIDIA software in it. The CUDA components are also covered by the
  [CUDA Toolkit End User License Agreement](https://docs.nvidia.com/cuda/eula/index.html).
- NVIDIA, CUDA and NCCL are trademarks of NVIDIA Corporation. This project is not affiliated with or endorsed by
  NVIDIA.

## Ubuntu 24.04 (both variants)

- The `cpu` variant is built on `ubuntu:24.04`, the `cuda` variant on NVIDIA's image, which is itself based on
  Ubuntu 24.04. Both are pinned by digest in the [Dockerfile](Dockerfile).
- The Ubuntu packages are under their own free and open-source licences (among them GPL, LGPL, MIT and BSD
  licences). The image adds `libgomp1` (GCC runtime library, GPL-3.0 or later with the GCC Runtime Library Exception)
  and `curl` (for the health check; [curl licence](https://curl.se/docs/copyright.html)) with their dependencies.
  `llama-server` links to the GCC runtime libraries `libstdc++` and `libgcc` (GPL-3.0 or later with the GCC Runtime
  Library Exception).
- The licence of every Ubuntu package in an image is in `/usr/share/doc/<package>/copyright` inside that image; the
  source of every package is available from Ubuntu.
