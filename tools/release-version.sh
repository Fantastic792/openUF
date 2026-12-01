#!/bin/sh
# What a push to main releases (the Release workflow's version job).
# main only moves by fast-forward onto a tested commit, which carries its
# beta/rc tag (vX.Y.Z_betaN, vX.Y.Z_rcN): that commit is released as vX.Y.Z.
# Prints one line and exits 0:
#   tag=vX.Y.Z      release it
#   skip=<reason>   nothing to release (no beta/rc tag on HEAD, or already released)
# Exits 1 when HEAD carries two versions, or one older than the newest final.
# Tested by tools/test-release-version.sh.
set -eu
semver='[0-9]+\.[0-9]+\.[0-9]+'
pre=$(git tag --points-at HEAD | sed 's/^v//' | grep -E "^${semver}_(beta|rc)[0-9]+\$" || true)
[ -n "$pre" ] || { echo "skip=no beta/rc tag on main's head"; exit 0; }
base=$(printf '%s\n' "$pre" | sed 's/_.*//' | sort -u)
[ "$(printf '%s\n' "$base" | wc -l)" -eq 1 ] || {
	echo "two versions tagged on one commit: $(echo $base)" >&2; exit 1; }
tag="v$base"
if git rev-parse -q --verify "refs/tags/$tag" >/dev/null || git rev-parse -q --verify "refs/tags/$base" >/dev/null; then
	echo "skip=$tag already released"; exit 0
fi
newest=$(git tag -l | sed 's/^v//' | grep -E "^${semver}\$" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
if [ -n "$newest" ]; then
	top=$(printf '%s\n%s\n' "$newest" "$base" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)
	[ "$top" = "$base" ] || { echo "$tag is older than released v$newest" >&2; exit 1; }
fi
echo "tag=$tag"
