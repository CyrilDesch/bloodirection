#!/bin/sh
# Mutate a disposable copy. Use the original Git history as the baseline.
set -eu
cd "$(dirname "$0")"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export GIT_DIR="$(git rev-parse --absolute-git-dir)"
cp -R src tools review decisions.cue probes.cue package.blood "$tmp/"
cd "$tmp"
cp decisions.cue original.cue
cp src/policy.blood original.txt

reject() {
    if sh review "$@" > report.json 2> log; then
        echo 'Expected a failed review' >&2
        exit 1
    fi
}

sh review --trace NO_DUPLICATE | grep -q 'bloodirection.can_replay'
sh review --trace can_replay | grep -q 'bloodirection.NO_DUPLICATE'
reject --demo
grep -q 'assertion_failed .*bloodirection.NO_DUPLICATE' log
test "$(cue export report.json -e 'len(changed)')" = 1
test "$(cue export report.json -e 'len(affected)')" = 5
! grep -q DRAIN report.json || exit 1

sed 's/ && !backend.draining//' original.txt > src/policy.blood
reject
grep -q 'assertion_failed .*bloodirection.DRAIN' log
test "$(cue export report.json -e 'len(affected)')" = 1
cp original.txt src/policy.blood

sed '/#humanize/d' original.cue > decisions.cue
sh review > report.json
test "$(cue export report.json -e 'len(changed)')" = 0

sed '/DRAIN: {/,/}/d' original.cue > decisions.cue
reject
test "$(cue export report.json -e 'removed[0]' --out text)" = bloodirection.DRAIN

sed 's/when: draining: true/when: draining: false/' original.cue > decisions.cue
reject
grep -q 'assertion_failed .*bloodirection.DRAIN' log
test "$(cue export report.json -e 'changed[0]' --out text)" = bloodirection.DRAIN

sed 's/possibly_sent:/unknown_field:/' original.cue > decisions.cue
if cue export decisions.cue probes.cue -e probes >/dev/null 2>&1; then
    echo 'A rule without matching inputs must fail' >&2
    exit 1
fi
echo 'All review checks passed.'
