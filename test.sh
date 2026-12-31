#!/bin/sh
# Freeze the current tree in a disposable repository before mutating it.
set -eu
cd "$(dirname "$0")"
repo=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
unset GITHUB_OUTPUT GITHUB_STEP_SUMMARY GITHUB_ACTIONS GITHUB_RUN_ID PR_NUMBER PR_TITLE
cp -R src tools web go.mod review ./*.cue package.blood "$tmp/"
cd "$tmp"
cue export tools/results.cue tools/testdata/results.cue -e checks >/dev/null
git init -q
baseline() {
    git add src tools ./*.cue package.blood
    git -c core.hooksPath=/dev/null -c user.name=Fixture -c user.email=fixture@example.org commit -qm baseline --no-gpg-sign
}
baseline
cp src/policy.blood original.txt

reject() {
    if sh review "$@" > report.json 2> log; then
        echo 'Expected a failed review' >&2
        exit 1
    fi
}

expect() {
    test "$(cue export report.json -e "$1")" = true
}

# Exercise the same compiler and review projection without the proxy model.
(
    mkdir -p library/src
    cp -R tools review go.mod tools/testdata/loans.cue library/
    cd library
    git init -q
    echo 'Package { name: "library", caps: [] }' > package.blood
    cp tools/testdata/loans.blood src/
    # Compare the old spelling in Git with a local #Humanize block.
    sed 's/#Humanize: capability:/why:/; s/#Humanize:/#humanize:/' tools/testdata/loans.cue > loans.cue
    baseline
    echo 'package bloodirection
change: {#Humanize: intent: "Limit loans.", scenarios: ["LOAN_LIMIT"]}' > change.cue
    sed 's/The reader requests another book./The reader asks for one more book./' tools/testdata/loans.cue > loans.cue
    sh review --web > report.json
    test "$(cue export report.json -e 'change.scenarios[0].status == "unchanged" && scenarios[0].when == "The reader asks for one more book." && len(brief.changes) == 0')" = true
    expect 'entries.LOAN_LIMIT == "library.can_borrow" && symbols[entries.LOAN_LIMIT].file == "src/loans.blood"'
    expect 'change.intent == "Limit loans." && features.loans.why == "Limit the number of books on loan."'
    sed 's/borrowed: 3/borrowed: 4/' tools/testdata/loans.cue > loans.cue
    sh review --web > first.json
    sh review --web > report.json
    cmp first.json report.json
    test "$(cue export report.json -e 'change.scenarios[0].status == "modified" && scenarios[0].changedFields == ["given"] && scenarios[0].before.given == scenarios[0].given')" = true
    ! grep -q 'internal-reader-id' report.json || exit 1
    sed 's/The library refuses the loan./ /' tools/testdata/loans.cue > loans.cue
    reject --catalog
    grep -q 'then' log
    # A library without a catalog or constraints can still be observed.
    rm loans.cue change.cue
    echo 'package bloodirection
_bindings: extend: {type: "CopyState", inputs: [{reserved: true}, {reserved: false}]}' > bindings.cue
    sh review --observe > rows.json
    test "$(cue export -l 'rows:' rows.json -e '[for r in rows {[r.subject, r.values.reserved, r.result]}] == [["extend",true,false],["extend",false,true]]')" = true
)

sh review --trace NO_DUPLICATE | grep -q 'bloodirection.can_replay'
sh review --trace can_replay | grep -q 'bloodirection.NO_DUPLICATE'
sh review --web HEAD HEAD > report.json
expect 'scenarios == [] && checks.head_with_base && checks.head_with_head && len(coverage) == 2'
sed 's/(a.idempotent || !a.possibly_sent)/true/' original.txt > src/policy.blood
reject --web
expect 'resultChanges[0].violates == ["NO_DUPLICATE"] && !checks.head_with_base'

sed 's/ && !backend.draining//' original.txt > src/policy.blood
reject
expect 'resultChanges[0].violates == ["DRAIN"]'
test "$(cue export report.json -e 'len(affected)')" = 1
cp original.txt src/policy.blood

cp decisions.cue original-rules.txt
sed '/#humanize/d' original-rules.txt > decisions.cue
sh review > report.json
test "$(cue export report.json -e 'len(changed)')" = 0

sed '/DRAIN: {/,/}/d' original-rules.txt > decisions.cue
reject
test "$(cue export report.json -e 'removed[0]' --out text)" = bloodirection.DRAIN

sed 's/when: draining: true/when: draining: false/' original-rules.txt > decisions.cue
reject
expect '!checks.head_with_head && checks.head_with_base'
test "$(cue export report.json -e 'changed[0]' --out text)" = bloodirection.DRAIN

sed 's/possibly_sent:/unknown_field:/' original-rules.txt > decisions.cue
reject --catalog
node --test tools/report.test.mjs
echo 'All review checks passed.'
