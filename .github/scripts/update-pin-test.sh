#!/bin/bash
# Test of update-pin.sh against a made-up deployment checkout and a stand-in for gh.
set -euo pipefail

script=$(cd "$(dirname "$0")" && pwd)/update-pin.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

# GitHub's compare/<base>...<head> gives the status of head against base. $STATUS_<base> answers for the build <base>
# against the new build bbbbbbb; any other request gets no answer
mkdir "$work/bin"
cat > "$work/bin/gh" <<'END'
#!/bin/sh
case "$1 $2" in
  "api repos/example/example/compare/aaaaaaa...bbbbbbb") echo "$STATUS_aaaaaaa" ;;
  "api repos/example/example/compare/bbbbbbb...bbbbbbb") echo identical ;;
  "api repos/example/example/compare/ccccccc...bbbbbbb") echo "$STATUS_ccccccc" ;;
  *) exit 1 ;;
esac
END
chmod +x "$work/bin/gh"

image=ghcr.io/drmeosch/tts-gateway
ref() { # hex-letter variant
  local commit digest
  commit=$(printf '%7s' '') digest=$(printf '%64s' '')
  printf '%s:%s-%s@sha256:%s' "$image" "${commit// /$1}" "$2" "${digest// /$1}"
}
repo=$work/repo
one=$repo/one/compose.yml
two=$repo/two/compose.yml
# Another image and a mention of this one, which must never change
other=$repo/other.yml
git init -q "$repo"
mkdir "$repo/one" "$repo/two"
printf '    image: ghcr.io/example/other:1.0.0\n    # see %s\n' "$(ref a cpu)" > "$other"
untouched=$(cat "$other")

write() { # cuda-line cpu-line
  printf 'services:\n  tts:\n    image: %s\n' "$1" > "$one"
  printf 'services:\n  tts:\n    image: %s\n' "$2" > "$two"
  git -C "$repo" add -A
}
run() { # cuda-line cpu-line [pending-ref]; prints the output, keeps the exit status
  write "$1" "$2"
  PATH=$work/bin:$PATH GITHUB_REPOSITORY=example/example "$script" "$repo" "$(ref b cuda)" "$(ref b cpu)" "${3:-}" 2>&1
}
pinned() { sed -n 's/^    image: //p' "$one" "$two" | paste -sd' '; }
new="$(ref b cuda) $(ref b cpu)"
old="$(ref a cuda) $(ref a cpu)"
quiet() { [[ $1 != *.yml* ]] || fail "the output names a file of the checkout: $1"; }

export STATUS_aaaaaaa=ahead STATUS_ccccccc=behind
out=$(run "$(ref a cuda)" "$(ref a cpu)") || fail "a newer build was refused: $out"
quiet "$out"
[[ $(pinned) == "$new" ]] || fail "a newer build was not set: $(pinned)"
[[ $(cat "$other") == "$untouched" ]] || fail "another file changed"

out=$(run "$(ref b cuda)" "$(ref a cpu)") || fail "a half updated deployment is an error: $out"
[[ $(pinned) == "$new" ]] || fail "the variant left behind was not set: $(pinned)"

for status in behind identical; do
  out=$(STATUS_aaaaaaa=$status run "$(ref a cuda)" "$(ref a cpu)") || fail "$status is an error: $out"
  quiet "$out"
  [[ $(pinned) == "$old" ]] || fail "the references changed although the status is $status"
done

out=$(run "$(ref c cuda)" "$(ref a cpu)") || fail "one newer deployed variant is an error: $out"
[[ $(pinned) == "$(ref c cuda) $(ref a cpu)" ]] || fail "a newer deployed build was moved back: $(pinned)"

out=$(STATUS_aaaaaaa=diverged run "$(ref a cuda)" "$(ref a cpu)") && fail "diverged builds were accepted"
quiet "$out"

write "$(ref c cuda)" "$(ref c cpu)"
git -C "$repo" -c user.name=test -c user.email=test@example.com commit -qm pending
git -C "$repo" tag pending

out=$(run "$(ref a cuda)" "$(ref a cpu)" pending) || fail "a newer pending build is an error: $out"
quiet "$out"
[[ $(pinned) == "$old" ]] || fail "an older build replaces the pending one"

for status in ahead identical; do
  out=$(STATUS_ccccccc=$status run "$(ref a cuda)" "$(ref a cpu)" pending) || fail "pending $status is an error: $out"
  [[ $(pinned) == "$new" ]] || fail "the build was not set although the pending status is $status"
done

for lines in "$(ref a cuda) $image:latest" "$image:latest $(ref a cpu)"; do
  out=$(run "${lines% *}" "${lines#* }") && fail "a variant without a pinned line was accepted"
  quiet "$out"
done

write "$(ref a cuda)" "$(ref a cpu)"
for bad in "$(ref b cpu) $(ref b cuda)" "$(ref b cuda) $(ref c cpu)" "$(ref b cuda)"; do
  # shellcheck disable=SC2086 # two arguments, the second one missing in the last case
  PATH=$work/bin:$PATH "$script" "$repo" $bad >/dev/null 2>&1 && fail "wrong references were accepted: $bad"
done
[[ $(pinned) == "$old" ]] || fail "wrong references changed the checkout"
echo "ok: update-pin.sh"
