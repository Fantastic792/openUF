#!/bin/sh
# Which gh-pages apk feeds a release tag fills (the Release workflow's feed job).
#   apk/        stable: final releases only (what setup.sh installs)
#   apk-beta/   betas, rcs and finals
#   apk-alpha/  alphas (feature test builds), betas, rcs and finals, so a
#               router on alpha moves on to the next beta by itself
# Each feed holds only its newest build. `openuf channel` picks one on a router.
# usage: sh tools/feed-dirs.sh <tag>    prints the folders on one line
# Tested by tools/test-packaging.sh ("feeds:").
case "$1" in
	*_alpha*)      echo "apk-alpha" ;;   # first: 1.0.9_beta8_alpha1 contains _beta too
	*_beta*|*_rc*) echo "apk-beta apk-alpha" ;;
	*)             echo "apk apk-beta apk-alpha" ;;
esac
