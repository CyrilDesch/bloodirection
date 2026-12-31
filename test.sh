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
# The first fixture covers the core without optional external observers.
mv evidence.cue observer.txt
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
sh review --trace LOST_PAYMENT | grep -q 'bloodirection.should_retry'
sh review --trace eligible | grep -q 'bloodirection.DRAIN_STANDBY'
sh review --examples > report.json
expect 'LOST_PAYMENT == {action:"BadGateway",result:"BadGateway",sends:1} && UNSENT_PAYMENT.sends == 12'
sh review --observe > observed.json
test "$(cue export -l 'rows:' observed.json -e 'len(rows) == 36 && len([for row in rows if row.subject == "should_retry" && row.result {row}]) == 3')" = true
sh review --plan HEAD HEAD > plan.txt
grep -q '2/14 scenarios' plan.txt
grep -q LOST_PAYMENT plan.txt
grep -q PREFER_PRIMARY plan.txt
! grep -q '^Intent:' plan.txt || exit 1

# The same function can produce different results for two scenarios.
sh review --web HEAD HEAD > report.json
expect 'behavior.before == [] && behavior.now == []'
expect 'len(contextChanges) + len(alerts) == 0'
! grep -q '"localSources":' report.json || exit 1
test "$(cue export report.json -e 'len(brief.changes)')" = 0
test "$(cue export report.json -e 'resultChanges == [] && coverage == [{subject:"eligible",observed:4,covered:4},{subject:"should_retry",observed:32,covered:32}]')" = true
! grep -q '"change":' report.json || exit 1
test "$(cue export report.json -e '[for s in scenarios if s.name == "LOST_PAYMENT" {s.matches}][0] == ["NO_DUPLICATE"]')" = true
test "$(cue export report.json -e '[for s in scenarios if s.name == "UNSENT_PAYMENT" {s.matches}][0] == ["RECOVER"]')" = true
test "$(cue export report.json -e '[for s in scenarios if s.name == "PREFER_PRIMARY" {s.then}] == ["The proxy sends the request only to the primary server."]')" = true
test "$(cue export report.json -e '[for s in scenarios if s.name == "LOST_PAYMENT" {s.when}] == ["The connection to the primary fails temporarily. The request may already have reached the primary."]')" = true
expect '[for s in scenarios if s.name == "LOST_PAYMENT" {s.effects}] == [[context.constraints.NO_DUPLICATE.effect]]'
expect 'entries.LOST_PAYMENT == "bloodirection.after_failure" && entries.NO_DUPLICATE == "bloodirection.should_retry"'
expect 'len([for name in symbols[entries.LOST_PAYMENT].calls if name == entries.NO_DUPLICATE {name}]) == 1'
sh review --project HEAD > project.json
test "$(cue export project.json -e 'len(rules) == 8 && len(groups) == 2 && len(context.constraints) == 8')" = true

cp transport.cue transport.txt
cp constraints.cue constraints.txt
# Change only the implementation. Both policies still pass. Repeating the
# projection must produce identical bytes, including order and provenance.
cp src/limits.blood limits.txt
sed 's/= 250$/= 375/' limits.txt > src/limits.blood
sh review --web > first.json
sh review --web > report.json
cmp first.json report.json
expect 'checks.head_with_head && checks.head_with_base && len(brief.changes) == 1 && brief.changes[0].text == "Connection timeout: 250 ms → 375 ms" && parameterChanges[0].from.file == "src/limits.blood" && parameterChanges[0].to.value == 375 && brief.changes[0].feature == "replay"'
expect 'localSources[entries.NO_DUPLICATE] =~ "can_replay" && localSources[brief.changes[0].symbol] =~ "375"'
expect 'brief.changes[0].group == "Parameters" && brief.changes[0].related == [{text:"Shared request budget: 1000 ms (unchanged)", source:"src/limits.blood · bloodirection.REQUEST_BUDGET_MS"}]'
sh review --plan > plan.txt
grep -q 'Connection timeout: 250 ms → 375 ms' plan.txt
grep -q 'Shared request budget: 1000 ms (unchanged)' plan.txt
baseline
sh review --web HEAD~1 HEAD > report.json
expect 'parameterChanges[0].from.value == 250 && parameterChanges[0].to.value == 375 && !evidence.executed'
sed 's/= 250$/= 200 + 50/' limits.txt > src/limits.blood
reject --plan
grep -q 'FindSubmatch' log
cp limits.txt src/limits.blood
baseline
sed '/CONNECT_LIMIT_MS:/d' transport.txt > transport.cue
reject --plan
grep -q 'BLOCK: removed parameter binding for bloodirection.CONNECT_LIMIT_MS' report.json
cp transport.txt transport.cue
echo 'namespace extra' > other.blood
sh review --web > report.json
test "$(cue export report.json -e 'brief.unknownFiles == ["other.blood"] && len([for s in scenarios if !s.selected {s}]) == 0')" = true
rm other.blood

sed 's/complete the operation/finish the operation/' constraints.txt > constraints.cue
sh review --web > report.json
expect 'len(changed) == 0 && len(contextChanges) == 1 && contextChanges[0].changes[0].field == "effect" && contextChanges[0].name == "NO_DUPLICATE"'
cp constraints.txt constraints.cue
sed 's/no request bytes/no bytes/' transport.txt > transport.cue
sh review --web > report.json
expect 'len(changed) == 0 && len(contextChanges) == 1 && contextChanges[0].name == "delivery" && context.constraints.NO_DUPLICATE.assumes == ["delivery"] && context.constraints.RECOVER.assumes[0] == "delivery"'
cp transport.txt transport.cue
sed '/effect:.*complete the operation/d' constraints.txt > constraints.cue
reject --catalog
grep -q effect log
sed 's/\["delivery"\]/["missing"]/' constraints.txt > constraints.cue
reject --catalog
grep -q missing log
cp constraints.txt constraints.cue
echo 'package bloodirection
objectives: unused: #Humanize: {beneficiary: "Clients", outcome: "No duplicate request"}' > extra.cue
reject --catalog
grep -q unused log
rm extra.cue

# A revised intent can cite an unchanged scenario and select it for review.
cp change.cue proposal.txt
echo 'package bloodirection
change: {#Humanize: intent: "Retry an unsent request.", scenarios: ["UNSENT_PAYMENT"]}' > change.cue
sh review --web > report.json
test "$(cue export report.json -e 'change.intent == "Retry an unsent request." && change.scenarios[0].status == "unchanged" && change.otherScenarios == [] && len(brief.changes) == 0')" = true
expect '[for s in scenarios if s.name == "UNSENT_PAYMENT" {s.selected}] == [true] && change.scenarios[0].effects == [context.constraints.RECOVER.effect]'
sh review --plan > plan.txt
grep -q '^Intent: Retry an unsent request.' plan.txt
grep -q '^UNSENT_PAYMENT \[unchanged\] · Given .* · When .*The proxy has sent no request bytes. · Then The proxy retries the request once on the standby server.' plan.txt

sed 's/UNSENT_PAYMENT/UNKNOWN_CASE/' proposal.txt > change.cue
reject --web
grep -q 'change.scenarios' log
sed 's/UNSENT_PAYMENT/LOST_PAYMENT/' proposal.txt > change.cue
reject --web
grep -q 'UniqueItems' log

# A new scenario in a separate CUE file must reach the test runner and the plan.
cat > extra.cue <<'CUE'
package bloodirection
features: replay: scenarios: PARTIAL_PERMANENT: {
    when: {response_started: true, transient: false}
    then: "Abort"
}
CUE
echo 'package bloodirection
change: {#Humanize: intent: "Stop after a partial reply.", scenarios: ["PARTIAL_PERMANENT", "PARTIAL_REPLY"]}' > change.cue
cp behaviors.cue catalog.txt
sed '/PARTIAL_REPLY:/s/when:/always: true, when:/; /LOST_READ:/s/when:/always: true, when:/' catalog.txt > behaviors.cue
sh review --examples > report.json
expect 'PARTIAL_PERMANENT.action == "Abort"'
sh review --web HEAD > report.json
test "$(cue export report.json -e 'len([for s in scenarios if s.name == "PARTIAL_PERMANENT" && s.added && s.selected {s}])')" = 1
test "$(cue export report.json -e '[for s in change.scenarios {[s.name, s.status]}] == [["PARTIAL_PERMANENT", "added"], ["PARTIAL_REPLY", "modified"]] && change.otherScenarios == ["LOST_READ"]')" = true
test "$(cue export report.json -e '[for c in brief.changes if c.group == "Other scenario changes" {c.source}] == ["examples.LOST_READ"]')" = true
cp catalog.txt behaviors.cue
cp proposal.txt change.cue
rm extra.cue

sed 's/(a.idempotent || !a.possibly_sent)/true/' original.txt > src/policy.blood
reject
expect 'len(resultChanges) == 1 && resultChanges[0].subject == "should_retry" && resultChanges[0].from == false && resultChanges[0].to == true'
expect 'resultChanges[0].violates == ["NO_DUPLICATE"] && resultChanges[0].values == {idempotent:false,possibly_sent:true,body_available:true,response_started:false,budget_left:true}'
test "$(cue export report.json -e 'len(changed)')" = 1
test "$(cue export report.json -e 'len(affected)')" = 15
grep -q LOST_PAYMENT report.json
! grep -q PREFER_PRIMARY report.json || exit 1
reject --web
expect 'resultChanges[0].reasons == [context.constraints.NO_DUPLICATE.effect]'
reject --report HEAD retry.html
grep -q 'Review blocked' report.json

# Reordering the same checks changes the implementation, not the result.
sed 's/a.budget_left && !a.response_started/!a.response_started \&\& a.budget_left/' original.txt > src/policy.blood
sh review --plan > plan.txt
grep -q '11/14 scenarios' plan.txt
grep -q UNSENT_PAYMENT plan.txt
! grep -q DOWN_PRIMARY plan.txt || exit 1
cp original.txt src/policy.blood

# The policy still computes Primary. A broken caller actually sends to Standby.
cp src/dispatch.blood dispatch.txt
sed 's/\.Primary => Target.Primary/\.Primary => Target.Standby/' dispatch.txt > src/dispatch.blood
reject
grep -q 'PREFER_PRIMARY' log
test "$(cue export report.json -e checks.head_with_head)" = false
cp dispatch.txt src/dispatch.blood

sed 's/UNSENT_PAYMENT/PARTIAL_REPLY/' proposal.txt > change.cue
sed '/LOST_PAYMENT:/d; /LOST_READ:/d' catalog.txt > behaviors.cue
reject --web
grep -q 'bloodirection.LOST_PAYMENT' report.json
grep -q 'BLOCK: removed bloodirection.LOST_PAYMENT' report.json
test "$(cue export report.json -e 'change.scenarios[0].name == "LOST_PAYMENT" && change.scenarios[0].status == "removed" && change.scenarios[0].title == "The primary may have received the request"')" = true
test "$(cue export report.json -e 'change.otherScenarios == ["LOST_READ"] && change.removedScenarios[0].feature == "replay" && change.removedScenarios[0].title == "A read request gets no reply" && change.removedScenarios[0].then == "The proxy retries the request once on the standby server."')" = true
cp proposal.txt change.cue
sed '/LOST_PAYMENT:/s/BadGateway/Standby/' catalog.txt > behaviors.cue
reject
grep -q 'bloodirection.LOST_PAYMENT: expected .*observed' log
sed '/LOST_PAYMENT:/s/idempotent/typo/' catalog.txt > behaviors.cue
reject
grep -q typo log

# Isolate eligible from the dispatcher so only DRAIN observes this function.
# The original dispatcher and its full BDD catalog still run in the fixture.
cp catalog.txt behaviors.cue
sed 's/eligible(/accepts(/g' dispatch.txt > src/dispatch.blood
echo 'pub fn accepts(b: Backend) -> bool { b.healthy && !b.draining }' >> src/dispatch.blood
sed '/HEALTH: {/,/^[[:space:]]*}/d; /READY: {/,/^[[:space:]]*}/d' constraints.cue > rules.txt
cp rules.txt constraints.cue
sh review --observe > reduced.json
cmp observed.json reduced.json
baseline

sed 's/ && !backend.draining//' original.txt > src/policy.blood
reject
expect '!checks.head_with_head && !checks.head_with_base && resultChanges[0].violates == ["DRAIN"]'
test "$(cue export report.json -e 'len(affected)')" = 1

# Both revisions pass their own checks. Only the old constraint catches the regression.
sed 's/when: draining: true/when: {draining: true, healthy: false}/' rules.txt > constraints.cue
reject --web
test "$(cue export report.json -e 'checks.head_with_head && checks.base_with_head && !checks.head_with_base')" = true
test "$(cue export report.json -e 'constraintChanges[0].name == "DRAIN" && constraintChanges[0].removedInputs == [{healthy:true,draining:true}] && constraintChanges[0].addedInputs == []')" = true
expect 'brief.changes[0].constraint == "DRAIN" && brief.changes[0].effect == context.constraints.DRAIN.effect'
grep -q 'BLOCK: candidate failed previous checks' report.json
expect 'resultChanges[0].violatesPrevious == ["DRAIN"] && resultChanges[0].matches == []'

# A stronger constraint can reject the old implementation without breaking a promise.
sed 's/when: draining: true/when: {}/' rules.txt > constraints.cue
sed 's/backend.healthy && !backend.draining/false/' original.txt > src/policy.blood
sh review > report.json 2> log
test "$(cue export report.json -e 'checks.head_with_head && !checks.base_with_head && checks.head_with_base')" = true
cp original.txt src/policy.blood

cp rules.txt constraints.cue
sh review > report.json
test "$(cue export report.json -e 'len(changed)')" = 0
test "$(cue export report.json -e 'checks.head_with_head && checks.base_with_head && checks.head_with_base')" = true

sed '/BODY: {/,/^[[:space:]]*}/d' rules.txt > constraints.cue
reject --web
test "$(cue export report.json -e 'removed[0]' --out text)" = bloodirection.BODY
test "$(cue export report.json -e 'len([for e in contextChanges if e.name == "BODY" && e.changes[0].to == null {e}])')" = 1

sed 's/when: draining: true/when: draining: false/' rules.txt > constraints.cue
reject
expect '!checks.head_with_head && checks.head_with_base && resultChanges[0].violates == ["DRAIN"] && resultChanges[0].from == resultChanges[0].to'
test "$(cue export report.json -e 'changed[0]' --out text)" = bloodirection.DRAIN

sed 's/possibly_sent:/unknown_field:/' rules.txt > constraints.cue
if sh review --catalog >/dev/null 2>&1; then
    echo 'A rule without matching inputs must fail' >&2
    exit 1
fi

# Same structural hash and callees, opposite routing on the uncovered inputs.
cp rules.txt constraints.cue
sed '/^pub fn eligible/,$d' original.txt > src/policy.blood
cat >> src/policy.blood <<'BLOOD'
pub fn online(d: bool) -> bool { !d }
pub fn offline(d: bool) -> bool { false }
pub fn eligible(backend: Backend) -> bool {
    if backend.healthy { online(backend.draining) } else { offline(backend.draining) }
}
BLOOD
baseline
sed '/if backend.healthy/s/online(backend.draining) } else { offline/offline(backend.draining) } else { online/' src/policy.blood > swapped.txt
cp swapped.txt src/policy.blood
sh review > report.json
test "$(cue export report.json -e 'changed == ["bloodirection.eligible"] && affected == ["bloodirection.DRAIN"]')" = true
expect 'checks.head_with_head && checks.head_with_base && coverage[0].covered == 2 && len(resultChanges) == 2'
expect '[for r in resultChanges {[r.subject,r.values.healthy,r.from,r.to,r.matches]}] == [["eligible",false,false,true,[]],["eligible",true,true,false,[]]]'
sh review --plan > plan.txt
grep -q 'Unhealthy backend, not draining.*Backend excluded → Backend eligible.*No current constraint' plan.txt

# A service bound needs no sample inputs or proxy-specific binding.
git show HEAD:src/policy.blood > src/policy.blood
cat > src/time.blood <<'BLOOD'
namespace bloodirection
pub service Clock { fn now() -> u64 }
pub fn delay(x: u64) -> u64 needs { Clock } { x + Clock.now() }
BLOOD
echo 'constraints: DELAY: {feature: "replay", #Humanize: effect: "The caller supplies the clock.", subject: "delay", input: "u64", output: "u64", needs: ["Clock"]}' >> constraints.cue
sh review --trace DELAY > report.json
grep -q 'bloodirection.delay' report.json
sh review --trace delay > report.json
grep -q 'bloodirection.DELAY' report.json
sed 's/needs: \["Clock"\]/needs: []/' constraints.cue > strict.txt
cp strict.txt constraints.cue
reject --trace DELAY
grep -q 'bloodirection.DELAY: unexpected service Clock' log || { cat log >&2; exit 1; }

# A transport can lie about delivery while every policy check still passes.
# Keep the two backends local and mutate only a fresh copy of the relay.
mkdir tcp-review
cd tcp-review
cp -R "$repo"/src "$repo"/tools "$repo"/go.mod "$repo"/review "$repo"/*.cue "$repo"/package.blood .
git init -q
baseline
cp -R "$repo"/tcp "$repo"/workspace.blood .
# A single edit must update the intent, the example and the TCP request.
sed 's|/test-idempotence|/other-path|; s/code: 502/code: 504/' "$repo/scenarios.cue" > scenarios.cue
cue export ./*.cue tcp/cases.cue -e '{intent: change.#Humanize.intent, given: examples.LOST_PAYMENT.#Humanize.given, result: examples.LOST_PAYMENT.#Humanize.then, cases: [for tc in tcpCases if tc.name == "LOST_PAYMENT" || tc.name == "UNSENT_PAYMENT" {tc}]}' > report.json
expect 'intent =~ "POST /other-path" && given =~ "POST /other-path" && len(cases) == 2 && len([for tc in cases if tc.request =~ "^POST /other-path HTTP/1.1" {tc}]) == 2'
expect 'result =~ "HTTP 504" && [for tc in cases if tc.name == "LOST_PAYMENT" {tc.response =~ "^HTTP/1.1 504"}] == [true]'
cp "$repo/scenarios.cue" scenarios.cue
sh review --plan > plan.txt
grep -q '14/14 scenarios' plan.txt
grep -q 'Loopback TCP' plan.txt
git add tcp workspace.blood go.mod
baseline
# Change one bound with the real observer enabled. Keep the project untouched.
cp -R "$repo/web" .
sed 's/= 250$/= 375/' "$repo/src/limits.blood" > src/limits.blood
PR_NUMBER=7 PR_TITLE='Increase the connection timeout' sh review --report HEAD passing.html > status.txt
grep -q 'Local checks passed' status.txt
cp "$repo/src/limits.blood" src/limits.blood
sed 's/attempt.possibly_sent = true/attempt.possibly_sent = request.idempotent/' "$repo/tcp/src/main.blood" > tcp/src/main.blood
reject --web
test "$(cue export report.json -e 'checks.head_with_head && checks.head_with_base && !checks.evidence')" = true
test "$(cue export report.json -e 'evidence.measurements[brief.issueIndex].status == "mismatch"')" = true
test "$(cue export report.json -e '[for m in evidence.measurements if m.status == "mismatch" && m.field == "recipients" {scenario:m.scenario, want:m.want, observed:m.observed}] == [{scenario:"LOST_PAYMENT", want:"Primary only", observed:"Primary → standby"}]')" = true
grep -q 'backend requests: "12"; want "1"' log
reject --report HEAD blocked.html
grep -q 'backend requests: "12"; want "1"' log
grep -q 'Review blocked' report.json
PASSING_REPORT="$PWD/passing.html" BLOCKED_REPORT="$PWD/blocked.html" RETRY_REPORT="$PWD/../retry.html" node --test tools/report.test.mjs
cp "$repo/tcp/src/main.blood" tcp/src/main.blood

# A passing test with a missing measurement cannot satisfy an obligation.
sed 's/"recipients": received, //' "$repo/tcp/relay_test.go" > tcp/relay_test.go
reject --web
test "$(cue export report.json -e 'len([for m in evidence.measurements if m.status == "missing" {m}]) == 13 && !checks.evidence')" = true
cp "$repo/tcp/relay_test.go" tcp/relay_test.go
# A producer can pass its test and still publish an incorrect value. The
# report must reject it and keep raw, unrecognized data out of the viewer.
sed 's/"recipients": received,/"recipients": "private-test-value",/' "$repo/tcp/relay_test.go" > tcp/relay_test.go
reject --web
test "$(cue export report.json -e 'len([for m in evidence.measurements if m.status == "mismatch" && m.observed == "Unrecognized value" {m}]) == 13 && !checks.evidence')" = true
! grep -q private-test-value report.json || exit 1
cp "$repo/tcp/relay_test.go" tcp/relay_test.go
sed '/delivery: requires:/d' "$repo/evidence.cue" > evidence.cue
reject --plan
grep -q 'removed or changed evidence for delivery in LOST_PAYMENT' report.json
sed 's/fact: "reply"/fact: "unknown"/' "$repo/evidence.cue" > evidence.cue
reject --catalog
grep -q unknown log
cp "$repo/evidence.cue" evidence.cue
echo 'All review checks passed.'
