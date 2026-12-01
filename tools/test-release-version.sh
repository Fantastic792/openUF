#!/bin/sh
# tools/release-version.sh: what a push to main releases. Walks the branch
# flow (fix branch -> beta -> beta tag -> fast-forward main, hotfix) in a
# throwaway repo and checks the picker at each step.
# Usage: sh tools/test-release-version.sh   (exit 0 = all pass)
set -u
pick="$(cd "$(dirname "$0")" && pwd)/release-version.sh"
r=$(mktemp -d); trap 'rm -rf "$r"' EXIT
cd "$r" || exit 1
git init -q -b main
git config user.email t@t; git config user.name t; git config core.autocrlf false
c() { echo "$1" >> f; git add f; git commit -qm "$1"; }
pass=0; fail=0
want() { # want <expected substring> <label>
	out=$(sh "$pick" 2>&1); rc=$?
	case "$out" in
	*"$1"*) pass=$((pass + 1)) ;;
	*) fail=$((fail + 1)); echo "FAIL $2: got '$out' rc=$rc, want '$1'" ;;
	esac
}
c base; git tag v1.0.8
git checkout -qb beta
want "skip=no beta/rc tag" "0 beta head without a tag"
git checkout -qb fix/a; c fixA; git checkout -q beta; git merge -q --no-ff fix/a -m "merge fix/a"
c fixB; git tag -a -m beta8 v1.0.9_beta8   # annotated, as the push scripts make them
git checkout -q main
want "skip=no beta/rc tag" "1 main untouched"
git merge -q --ff-only beta
want "tag=v1.0.9" "2 fast-forward main onto beta8"
git tag -a -m final v1.0.9
want "skip=v1.0.9 already released" "3 rerun after the release"
git checkout -q beta; c fixC; git checkout -q main; git merge -q --ff-only beta
want "skip=no beta/rc tag" "4 untested commit on main"
git checkout -q beta; git tag v1.0.10_rc1; git checkout -q main; git merge -q --ff-only beta
want "tag=v1.0.10" "5 rc tag"
git checkout -q beta; c x; git tag v1.0.11_beta1; git tag v1.0.12_beta1; git checkout -q main; git merge -q --ff-only beta
want "two versions" "6 two versions on one commit"
git tag -d v1.0.11_beta1 v1.0.12_beta1 >/dev/null; git tag v1.0.7_beta9
want "older than released" "7 version older than the newest final"
git tag -d v1.0.7_beta9 >/dev/null; git tag 1.0.13_beta1
want "tag=v1.0.13" "8 tag without the v"
git checkout -q beta; c y; git checkout -q main; git merge -q --no-ff beta -m "no-ff"; git tag v1.0.14_beta1 HEAD^2
want "skip=no beta/rc tag" "9 merge commit on main (only a fast-forward releases)"
git checkout -q -b hotfix/z v1.0.10_rc1; echo hot > h; git add h; git commit -qm hot; git tag v1.0.15_rc1
git checkout -q main; git reset -q --hard hotfix/z
want "tag=v1.0.15" "10 hotfix rc onto main"
git checkout -q beta
if git merge -q main -m "main back into beta" >/dev/null 2>&1; then pass=$((pass + 1)); else fail=$((fail + 1)); echo "FAIL 11 main back into beta"; fi
echo "release-version: $pass pass, $fail fail"
[ "$fail" = 0 ]
