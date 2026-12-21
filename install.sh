#!/usr/bin/env bash
set -eu
umask 077
version="${1:-latest}"
base=https://github.com/bormaxi8080/fcc-model-check/releases
if [[ "$version" == latest ]]; then
    url="$base/latest/download"
elif [[ "$version" =~ ^v[0-9]+[.][0-9]+[.][0-9]+$ ]]; then
    url="$base/download/$version"
else
    exit 1
fi
tmp=$(mktemp -d)
trap 'rm -f "$tmp/fcc-model-check.sh" "$tmp/SHA256SUMS"; rmdir "$tmp"' EXIT
for name in fcc-model-check.sh SHA256SUMS; do
    curl -q -fsSL --proto '=https' --proto-redir '=https' --max-time 60 "$url/$name" -o "$tmp/$name"
done
expected=$(awk '$2=="fcc-model-check.sh"{print $1}' "$tmp/SHA256SUMS")
actual=$(shasum -a 256 "$tmp/fcc-model-check.sh" | awk '{print $1}')
[[ "$actual" == "$expected" ]] || { echo "Checksum mismatch" >&2; exit 1; }
dest="${PREFIX:-$HOME/.local}/bin"
mkdir -p "$dest"
[[ ! -e "$dest/fcc-model-check" && ! -L "$dest/fcc-model-check" ]] || { echo "Destination exists" >&2; exit 1; }
install -m 755 "$tmp/fcc-model-check.sh" "$dest/fcc-model-check"
"$dest/fcc-model-check" --version
