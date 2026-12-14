#!/usr/bin/env bash
# Smoke test of a tts-gateway image (the CPU variant; the CUDA one needs a GPU), run the way a deployment runs it: the
# container read-only, without capabilities and with a memory limit, on an internal Docker network. A throwaway
# client container (a pinned Python image) on the same network calls llama-server's OpenAI-compatible
# POST /v1/audio/speech directly with the voice af_heart.
#
# One English reply of about 600 characters (9 sentences, several segments at the server's -ub 128) must come back as
# a WAV file. Its length is compared with the sum of the lengths of the same sentences spoken one request each (every
# sentence is shorter than one segment, so none can be cut): the ratio must be 0.95 to 1.10, so a dropped sentence or
# segment (about 0.93 or less) fails. The server is then left idle until it sleeps (--sleep-idle-seconds 2 appended
# here, the last value wins) and the same reply must come back after the reload with a length within 5 percent of
# the first one. Prints the synthesis times, the audio lengths and the server's memory, then removes everything it
# created (by name). Nothing is published on the host.
#
# Usage: tests/smoke-test.sh <image>   (from anywhere; needs only docker)
#   SMOKE_NAME   prefix of the names of the containers and the network (default tts-gateway-smoke)
set -euo pipefail

image=${1:?usage: smoke-test.sh <image>}
name=${SMOKE_NAME:-tts-gateway-smoke}
net=$name-net tts=$name-tts client=$name-client
# python:3.14-slim, the multi-platform index (amd64 and arm64)
client_image=python:3.14-slim@sha256:03d49e06b761277805c529646a538515c22d7b1e2240fc62b704b0e027a2ae2e

cleanup() {
  docker rm -f "$tts" "$client" >/dev/null 2>&1 || true
  docker network rm "$net" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker network create --internal "$net" >/dev/null
docker run -d --name "$tts" --network "$net" --network-alias tts \
  --read-only --tmpfs /tmp:size=64m --memory 3g --memory-swap 3g --pids-limit 256 \
  --cap-drop ALL --security-opt no-new-privileges:true --health-start-interval 2s \
  "$image" --sleep-idle-seconds 2 >/dev/null
docker run -d --name "$client" --network "$net" --read-only --cap-drop ALL --security-opt no-new-privileges:true \
  --user 65534:65534 "$client_image" sleep infinity >/dev/null

status=
for _ in $(seq 120); do
  status=$(docker inspect -f '{{.State.Status}} {{.State.Health.Status}}' "$tts")
  case "$status" in
    "running healthy") break ;;
    running*) sleep 2 ;;
    *) break ;;
  esac
done
if [ "$status" != "running healthy" ]; then
  docker logs "$tts" 2>&1 | tail -50
  echo "the server did not become healthy: $status" >&2
  exit 1
fi

speak=$(cat <<'PY'
import io, json, os, time, urllib.request, wave

base = "http://tts:8880"
headers = {"Content-Type": "application/json"}

sentences = [
    "This is a synthetic test of the speech service.",
    "The server reads this paragraph aloud with one English voice.",
    "The proxy passes the audio back to the caller as a single file.",
    "If you can hear every sentence clearly, the model and the voice work as intended.",
    "A longer reply is cut into short pieces at the ends of its sentences.",
    "Every piece must be spoken in order, so nothing may be missing at the end.",
    "The last sentence of this message is as important as the first one.",
    "The path between the gateway and the speech server stays on an internal network.",
    "Thank you for listening to this test, and have a pleasant day.",
]


def speak(text):
    body = json.dumps({"model": "kokoro", "input": text, "voice": "af_heart", "response_format": "wav"}).encode()
    start = time.monotonic()
    response = urllib.request.urlopen(urllib.request.Request(base + "/v1/audio/speech", data=body, headers=headers),
                                      timeout=300)
    audio = response.read()
    took = time.monotonic() - start
    assert audio[:4] == b"RIFF" and audio[8:12] == b"WAVE", f"not a WAV file: {audio[:16]!r}"
    with wave.open(io.BytesIO(audio)) as w:
        seconds = w.getnframes() / w.getframerate()
        print(f"speech of {len(text)} characters: HTTP {response.status}, {response.headers.get('Content-Type')}, "
              f"{len(audio)} bytes, WAV {w.getframerate()} Hz {w.getnchannels()} channel(s) "
              f"{8 * w.getsampwidth()} bit, {seconds:.1f} s of audio in {took:.1f} s")
    return seconds


whole = speak(" ".join(sentences))
reference = os.environ.get("REFERENCE_SECONDS")
if reference is None:
    total = sum(speak(sentence) for sentence in sentences)
    ratio = whole / total
    print(f"whole reply {whole:.1f} s, sentences one by one {total:.1f} s, ratio {ratio:.3f}")
    assert 0.95 <= ratio <= 1.10, "the reply is not as long as its sentences spoken one by one"
else:
    ratio = whole / float(reference)
    print(f"reply after the sleep {whole:.1f} s, before {float(reference):.1f} s, ratio {ratio:.3f}")
    assert 0.95 <= ratio <= 1.05, "the reply after the sleep differs from the one before"
print(f"WHOLE_SECONDS={whole}")
PY
)

first=$(docker exec -i "$client" python3 - <<<"$speak")
echo "$first"
whole=$(sed -n 's/^WHOLE_SECONDS=//p' <<<"$first")
# The last sleep-state line of the server's log says "entering"
asleep() { [[ $(docker logs "$tts" 2>&1 | grep 'sleeping state' | tail -1) == *entering* ]]; }
for _ in $(seq 60); do
  asleep && break
  sleep 1
done
asleep || { echo "the server did not enter the sleeping state" >&2; exit 1; }
echo "the server is asleep, speaking again"
docker exec -i -e REFERENCE_SECONDS="$whole" "$client" python3 - <<<"$speak"
echo "server memory: $(docker stats --no-stream --format '{{.MemUsage}}' "$tts")"
