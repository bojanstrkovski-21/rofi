#!/usr/bin/env bash
# Build rofi-categories. Syncs pkgver with meson.build and pkgrel with the
# version published in the shtrkce_repo_xl pacman repo, then runs makepkg.
set -euo pipefail

PKG=rofi-categories
DB_URL="https://gitlab.com/bojanstrkovski-21/shtrkce_repo_xl/-/raw/main/x86_64/shtrkce_repo_xl.db"
SRC_URL="https://github.com/bojanstrkovski-21/rofi.git"
MAKEPKG=${MAKEPKG:-makepkg}

here=$(dirname "$(readlink -f "$0")")
root=$(git -C "$here" rev-parse --show-toplevel)
cd "$here"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# The PKGBUILD clones GitHub next, so what is built is what is pushed.
if [[ -z ${SKIP_PUSH_CHECK:-} ]]; then
  if ! git -C "$root" diff --quiet HEAD -- source include data meson.build; then
    echo "error: uncommitted changes in source/include/data/meson.build; commit and push first" >&2
    exit 1
  fi
  local_head=$(git -C "$root" rev-parse HEAD)
  remote_head=$(git ls-remote "$SRC_URL" refs/heads/next | cut -f1)
  if [[ $local_head != "$remote_head" ]]; then
    echo "error: HEAD ($local_head) is not GitHub next (${remote_head:-unreachable}); push first" >&2
    exit 1
  fi
fi

# Version upstream/meson says we are on (drop -dev, pkgver cannot hold a hyphen).
meson_ver=$(sed -n "s/^[[:space:]]*version: '\([0-9][0-9.]*\).*/\1/p" "$root/meson.build" | head -1)
[[ -n $meson_ver ]] || { echo "error: no version found in meson.build" >&2; exit 1; }

cur_ver=$(sed -n 's/^pkgver=//p' PKGBUILD)
cur_rel=$(sed -n 's/^pkgrel=//p' PKGBUILD)

# Version currently published in the pacman repo, if any.
curl -fsSL "$DB_URL" -o "$tmp/repo.db" || { echo "error: cannot fetch $DB_URL" >&2; exit 1; }
mkdir "$tmp/db"
tar -xf "$tmp/repo.db" -C "$tmp/db" --wildcards "$PKG-[0-9]*/desc" 2>/dev/null || true
pub=""
for d in "$tmp"/db/"$PKG"-[0-9]*/desc; do
  [[ -f $d ]] && pub=$(awk '/^%VERSION%$/ {getline; print; exit}' "$d")
done
pub_ver=${pub%-*}
pub_rel=${pub##*-}

if [[ -z $pub ]]; then
  new_rel=$cur_rel
elif [[ $meson_ver == "$pub_ver" ]]; then
  base=0
  [[ $cur_ver == "$meson_ver" ]] && base=$cur_rel
  new_rel=$(( base > pub_rel + 1 ? base : pub_rel + 1 ))
else
  new_rel=1
  [[ $cur_ver == "$meson_ver" ]] && new_rel=$cur_rel
fi

if [[ -n $pub && $(vercmp "$meson_ver-$new_rel" "$pub") -le 0 ]]; then
  echo "error: $meson_ver-$new_rel is not newer than published $pub" >&2
  exit 1
fi

echo "published: ${pub:-none}   PKGBUILD: $cur_ver-$cur_rel   building: $meson_ver-$new_rel"

cp PKGBUILD "$tmp/PKGBUILD.orig"
sed -i "s/^pkgver=.*/pkgver=$meson_ver/; s/^pkgrel=.*/pkgrel=$new_rel/" PKGBUILD

rc=0
"$MAKEPKG" -s "$@" || rc=$?
if (( rc != 0 )); then
  cp "$tmp/PKGBUILD.orig" PKGBUILD
  echo "makepkg failed ($rc); PKGBUILD restored" >&2
fi
exit "$rc"
