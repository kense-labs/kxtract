#!/usr/bin/env bash
set -euo pipefail

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

case "${PLATFORM:-linux-x64}" in
  macos-arm64)
    target=macos-arm64-core
    digest=a5f6520a0a7b632710cbf24269aa861618ad2ee3dd96ff7da4af0e20e16a1ded
    ;;
  linux-x64)
    target=linux-x64
    digest=24896a7236b79b36f4057c403b727989a39152d675a0a26289f5a1866cb8e264
    ;;
  linux-arm64)
    target=linux-arm64-cloud
    digest=b22d88987ba652363268f08ac37eca05b755223fa61106c260dd3b473ee80fd1
    ;;
  *)
    echo "Unsupported PLATFORM: ${PLATFORM:-}" >&2
    exit 1
    ;;
esac

compiler="klang-v0.9.3-${target}"
curl -fsSL --retry 3 \
  "https://github.com/kense-labs/klang/releases/download/v0.9.3/${compiler}.tar.gz" \
  -o "$work/k.tar.gz"

if command -v sha256sum >/dev/null 2>&1; then
  echo "$digest  $work/k.tar.gz" | sha256sum -c -
else
  echo "$digest  $work/k.tar.gz" | shasum -a 256 -c -
fi

tar xzf "$work/k.tar.gz" -C "$work"
export K="$work/$compiler/k"
export K_STDLIB="$work/$compiler/stdlib"

mkdir -p build dist
"$K" --version

# Gate 1: Native K formal verification (fail-closed)
"$K" verify kxtract.k --solver builtin --stats

# Gate 2: Full Pure-K test suite
"$K" test

# Gate 3: Optimized native binary build (-O3)
"$K" build src/cli.k -O3 -o build/kxtract

# Gate 4: CLI end-to-end smoke checks (--version, --json, --markdown, --jsonl)
ver=$(./build/kxtract --version)
echo "Built: $ver"
printf '<html><head><title>Hello</title></head><body><article><h1>Hello</h1><p>Pure K web extraction verified in CI.</p></article></body></html>' \
  | ./build/kxtract - --url https://example.org/hello --formats text,markdown,html --json \
  | grep -q '"extractorType":"article"'
printf '{"html":"<article><h1>Stream</h1><p>JSONL batch OK.</p></article>","url":"https://example.org/"}\n' \
  | ./build/kxtract --jsonl --formats text,markdown \
  | grep -q '"markdown":"JSONL batch OK."'

TAG="${RELEASE_TAG:-v0.1.0}"
bundle="kxtract-${TAG}-${PLATFORM}"
mkdir -p "$work/$bundle"
cp build/kxtract README.md README.zh-CN.md LICENSE THIRD_PARTY_LICENSES.txt "$work/$bundle/"
for notice in LICENSE LICENSE-APACHE NOTICE; do
  if [ -f "$work/$compiler/$notice" ]; then
    cp "$work/$compiler/$notice" "$work/$bundle/K-$notice"
  fi
done

tar czf "dist/${bundle}.tar.gz" -C "$work" "$bundle"
ls -lh "dist/${bundle}.tar.gz"
