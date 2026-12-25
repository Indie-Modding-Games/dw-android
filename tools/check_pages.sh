#!/usr/bin/env bash
set -euo pipefail

# Fails when a library would not load on a phone with 16 KB memory pages: every LOAD segment of a
# 64-bit library has to be aligned to 16 KB or more. Takes libraries, programs and APKs.
#
# Usage: tools/check_pages.sh <file.so | file.apk>...
# READELF names another readelf, such as the NDK's.

readonly PAGE=16384
readonly READELF="${READELF:-readelf}"

(($# > 0)) || {
  echo "usage: tools/check_pages.sh <file.so | file.apk>..." >&2
  exit 2
}
command -v "$READELF" >/dev/null || {
  echo "check_pages: $READELF is missing (binutils)" >&2
  exit 2
}
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

bad=0
check() {
  local file="$1" name="$2" align smallest=0 seen=0
  while read -r align; do
    seen=1
    ((smallest != 0 && align >= smallest)) || smallest=$((align))
  done < <("$READELF" -lW "$file" | awk '$1 == "LOAD" { print $NF }')
  if ((seen == 0 || smallest < PAGE)); then
    echo "check_pages: $name is aligned to $smallest bytes, not to $PAGE" >&2
    bad=1
  else
    echo "$name: $smallest"
  fi
}

for file in "$@"; do
  if [[ "$file" != *.apk ]]; then
    check "$file" "${file##*/}"
    continue
  fi
  unpacked="$(mktemp -d -p "$work")"
  unzip -q "$file" 'lib/*' -d "$unpacked"
  while IFS= read -r library; do
    check "$library" "${library#"$unpacked"/}"
  done < <(find "$unpacked/lib" -path '*64*' -name '*.so' | sort)
done
exit "$bad"
