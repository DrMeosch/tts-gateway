#!/bin/sh
# Builds llama-server from the llama.cpp source in $1 into the directory $3, for the variant $2:
#   cuda  amd64: one binary for NVIDIA Maxwell GPUs (compute capability 5.0 and 5.2) with CUDA 12
#   cpu   arm64: two binaries (ARMv8.2 with dot product, and plain ARMv8) and a llama-server script that starts the
#         faster one the CPU can run
#         amd64: one binary for x86-64 CPUs with AVX2 and FMA, to test the image on a machine without a GPU
set -eu
src=$1 variant=$2 out=$3

build() { # <name> [cmake options...]
  name=$1
  shift
  # No web app, no prebuilt web app download, no HTTPS client: the server only answers the API on a private network
  cmake -S "$src" -B "/tmp/build-$name" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF \
    -DGGML_NATIVE=OFF \
    -DGGML_CCACHE=OFF \
    -DLLAMA_BUILD_TESTS=OFF \
    -DLLAMA_BUILD_EXAMPLES=OFF \
    -DLLAMA_BUILD_SERVER=ON \
    -DLLAMA_BUILD_UI=OFF \
    -DLLAMA_USE_PREBUILT_UI=OFF \
    -DLLAMA_CONNECT=OFF \
    -DLLAMA_OPENSSL=OFF \
    "$@"
  cmake --build "/tmp/build-$name" --target llama-server -j"$(nproc)"
  install -D -m 0755 "/tmp/build-$name/bin/llama-server" "$out/$name"
  rm -rf "/tmp/build-$name"
}

case "$variant-$(uname -m)" in
  cuda-x86_64)
    # GGML_CUDA_NO_VMM drops the link to the driver library, which the build container does not have.
    build llama-server -DGGML_CUDA=ON -DGGML_CUDA_NO_VMM=ON "-DCMAKE_CUDA_ARCHITECTURES=50-real;52-real"
    ;;
  cpu-aarch64)
    build llama-server-dotprod -DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod
    build llama-server-armv8
    cat > "$out/llama-server" <<'SCRIPT'
#!/bin/sh
# The dot-product build is faster; CPUs without the instructions run the plain ARMv8 build.
if grep -qw asimddp /proc/cpuinfo; then
  exec "$(dirname "$0")/llama-server-dotprod" "$@"
fi
exec "$(dirname "$0")/llama-server-armv8" "$@"
SCRIPT
    chmod 0755 "$out/llama-server"
    ;;
  cpu-x86_64)
    build llama-server -DGGML_AVX=ON -DGGML_AVX2=ON -DGGML_FMA=ON -DGGML_F16C=ON
    ;;
  *)
    echo "no $variant build for $(uname -m)" >&2
    exit 1
    ;;
esac
