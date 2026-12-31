# bloodirection

Bloodirection is a reverse proxy core in Blood. It routes one request to a primary backend or a standby. The core has no network access. A separate [relay](tcp/src/main.blood) runs the same dispatcher over TCP on `127.0.0.1`.

If the primary server closes the connection without a reply, the proxy cannot tell whether the server completed the operation. Each delivery of `POST /test-idempotence` can apply a change. A retry can apply that change twice.

| Situation | Expected action |
| --- | --- |
| The primary possibly received `POST /test-idempotence` | Stop after one send. Return 502. |
| The connection failed before the first write | Retry once on an available standby if the body and budget permit it. |
| The client received part of the response | Close the response. |
| Neither backend accepts new traffic | Return 503 without a send. |

## Run the examples

Install Git, tar, Go 1.24 or later, [CUE 0.18.1](https://cuelang.org/) and [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). Put the tools on `PATH`. Run these commands from the repository root.

`sh review` starts `go run ./tools` with the same arguments.

```sh
sh review --observe
sh review --examples
sh review --plan
sh review --trace LOST_PAYMENT
sh review --trace can_replay
sh review
```

`sh review --observe` prints the actual results of `should_retry` and `eligible` as JSON. To observe a Git revision, use `sh review --observe HEAD`.

The [catalog](behaviors.cue) groups 14 scenarios under routing and replay. `sh review --catalog` shows the inputs and expectations. `sh review --examples` reports what the proxy did. CUE compares the two.

The [dispatcher](src/dispatch.blood) calls a transport function for each attempt. The [example observer](tools/adapters/bloodirection/examples/src/main.blood) records the selected action, final result and destinations in order. A [separate test](src/dispatch_tests.blood) checks that the dispatcher stops after two failures.

## Test when the proxy retries a request

Two tests send the same `POST /test-idempotence` request. In `LOST_PAYMENT`, the primary reads the request and closes the connection without a reply. In `UNSENT_PAYMENT`, the primary refuses the connection before the proxy can send any bytes.

Run the local tests on macOS or Linux:

```sh
go test -count=1 -v ./tcp
go test -count=1 -v -run 'TestTCP/(LOST_PAYMENT|UNSENT_PAYMENT)$' ./tcp
```

The [CUE fixtures](tcp/cases.cue) assign a network fault to each example. The catalog supplies the expected facts and actions. The [Go test](tcp/relay_test.go) compares the Blood trace with the bytes at each backend and at the client.

`1` identifies the primary and `2` identifies the standby. `attempts=12` means that the relay tried the primary first, then the standby.

| Scenario | Attempts | Backends that received the request | Client result |
| --- | --- | --- | --- |
| `LOST_PAYMENT` | `1` | Primary | 502 |
| `UNSENT_PAYMENT` | `12` | Standby | 200 |
| `PARTIAL_REPLY` | `1` | Primary | A truncated response, then EOF |
| `SPENT_BUDGET` | `1` | Primary | 502 |

The relay accepts one request per process. The [HTTP parser](tcp/src/http.blood) accepts only the exact header formats for `GET /`, `POST /test-idempotence` and a 200 response. The header limit is 1 KiB. The body limit is 64 KiB. The relay retains the entire request, so `MISSING_BODY` runs only in memory.

Both attempts share one second from client acceptance. Each connection has a 250 ms limit within that budget. A connection timeout can leave time for a retry. A stalled response can consume the entire budget. These limits belong to the local experiment.

The test supplies the initial backend states and the standby state after failure. It records which servers received the request. It cannot establish live backend health or whether a server completed the operation.

## Require an independent observation

The proxy reports whether it sent a request. The test can also count the requests that each backend received. A successful test alone cannot replace that measurement.

1. In [evidence.cue](evidence.cue), add a `requires` entry to the assumption. Select the observer, the fact and the scenarios.
2. Declare the observer's Go test, its directory and any extra inputs. The review copies the core, the root CUE files and `go.mod` automatically.
3. For each fact, derive `expect` from the scenario. Map each known value to a public description in `values`.
4. In the Go test, run a subtest with the scenario ID. Measure the outcome outside the code under test.
5. If `REVIEW_OBSERVATIONS` is set, write `<scenario>.json` in that directory. Use one JSON object with string values, for example `{"recipients":"1"}`.

The [collector](tools/evidence.go) runs each observer in a fresh copy. The [CUE comparison](tools/evidence.cue) checks the values and the subtest results. A missing, extra or incorrect observation blocks the review. So does a change to the expected value of a previously required observation. The test results use the public descriptions of these values.

The observer code is part of the trusted test suite. Reviewers must check that it measures the stated outcome independently. A local result applies only to the tested input.

## Review a pull request

Open the review link in the PR comment. For a PR from a fork, use the Actions summary.

The review compares the candidate with the common ancestor of both branches. The first page explains what changed for the client and why it matters. For example, a lost reply can hide a completed operation. A retry can apply the same change twice.

**Before** and **Now** compare results for the same input. For a new capability, the review uses the feature description. It can also describe existing checks that the new code reuses. A new test alone does not establish a change in behavior.

The review opens on **Conversation**. Expand a test to see the result and the command to repeat it. In **Checks**, open **Test details** to see the inputs and results for each function. In **Files changed**, filter by path and expand a file to see its Git diff.

GitHub Actions supplies the PR title. For a local review, set `PR_TITLE` and `PR_NUMBER` to include the same metadata. Without a PR title, the review uses the optional `change.#Humanize.title` or a summary of the changes.

To include local edits in a review against `origin/main`, run:

```sh
go run ./tools --report "$(git merge-base origin/main HEAD)"
```

Open `review.html`. Before you share the report, check the diff for private data. The HTML includes tracked changes, even in closed sections. Local reports also include new Blood files under `src/` and the observer directories.

## Compare releases

Run `sh review --plan BASE TARGET` with two trusted Git revisions. The target must include constraints or examples. Omit `TARGET` to use the working tree. The default baseline is `HEAD`.

The plan includes the mandatory examples and the examples that depend on changed code. A change to an invariant selects its feature. If a change has no known link, the plan includes every example. The review runs all local examples regardless of this selection. The plan cannot certify a staging deployment.

The compiler graph covers `src/`. Each comparison runs the predicates on both revisions. For a working tree, `sh review`, `--web` and `--report` also run the external observers. `--plan` and comparisons with an explicit Git target omit external observers.

## Example regression

`sh test.sh` removes a guard in a temporary copy. The modified policy permits a second attempt after a lost POST response. The review blocks the change.

Five constraints and ten replay scenarios depend on `can_replay` through `should_retry`. Only one of the 32 results changes. In `resultChanges`, `from` is `false`, `to` is `true`, and `violates` contains `NO_DUPLICATE`.

## What does the adapter observe?

[Bindings](bindings.cue) specify the functions, record types and input values. The [runner](tools/observe.go) copies the original library and a [fixed adapter](tools/adapters/bloodirection) into a temporary workspace. The adapter receives JSON inputs and returns observations. It receives no expected results. The review creates no Blood code or tests.

The [comparison](tools/results.cue) matches each result by function and field values. CUE checks the result against every applicable [constraint](constraints.cue). A missing or incorrect result for a required input blocks the review. An uncovered change remains visible and can pass.

The current bindings enumerate all 32 `Attempt` values and all four `Backend` values. Coverage counts inputs with at least one constraint. It does not establish that the transport supplied accurate inputs. The TCP observations address that separate question for specific requests.

## Where to describe a change

In [change.cue](change.cue), list the scenario IDs in `change.scenarios` in the order for review. Describe the intent in `change.#Humanize.intent`. For an optional title, use `change.#Humanize.title`.

If both revisions declare the same title, intent and scenario list, the review omits the declaration. This keeps the previous PR's intent out of the next review.

The review looks up each ID in both versions of the [catalog](behaviors.cue). An unknown or duplicate ID stops the comparison. A removed scenario keeps its previous expectation visible and blocks the review. The review shows failures even if the intent omits them.

The [model](model.cue) describes each behavior:

| Question | Declaration | Example |
| --- | --- | --- |
| Who needs which outcome? | [Objective](behaviors.cue) | Clients need the proxy to avoid duplicate operations. |
| What can the proxy do? | [Feature](behaviors.cue) | Retry a request on the standby. |
| What happens in one case? | [Scenario](behaviors.cue) | `LOST_PAYMENT` ends with a 502 after one send. |
| What is the effect of a retry? | [Constraint effect](constraints.cue) | A retry can apply the same change twice. |
| Which external fact do we rely on? | [Assumption](transport.cue) | The transport can identify a request that it never sent. |
| What must hold for all matching inputs? | [Constraint](constraints.cue) | `NO_DUPLICATE` prevents a retry after uncertain delivery of a non-idempotent request. |

Each constraint names its feature, describes its effect and lists any assumptions. Each feature lists its objectives and contains its scenarios. The [context projection](context.cue) checks these links and rejects unused objectives and assumptions.

`LOST_PAYMENT` and `UNSENT_PAYMENT` differ in one fact: `possibly_sent`. The first scenario matches `NO_DUPLICATE`. The second matches `RECOVER`. These matches describe the inputs to a constraint. They cannot establish which calls ran or whether the transport supplied correct data.

## How the review compares scenarios

Each domain supplies two representations of the same example:

- `facts` contains the values for `given`, `when` and `then`. The comparison also checks the feature and the `always` flag.
- `#Humanize` describes those three values. The [projection](tools/project.cue) requires a nonempty description for each value.

Use the fact directly where possible. Keep any explanation in a `#Humanize` block next to the facts in the same file. Define each explanation once. Refer to it from other blocks.

For example, the [proxy examples](scenarios.cue) and the [TCP test](tcp/cases.cue) use the same request. The [NO_DUPLICATE rule](constraints.cue) explains the risk of a second delivery. The [loan example](tools/testdata/loans.cue) uses the same projection with a different vocabulary.

A wording change alone leaves the scenario status unchanged. If a value changes but the sentence stays the same, the review identifies the changed field. The `--web` projection omits the raw scenario values. The HTML diff can contain those values in the source files.

## How it works

Each revision supplies its own CUE files at the repository root. The review uses the CUE projections in the local `tools/` directory for both revisions.

1. The [model](model.cue) requires an effect for each constraint. The review compares these effects even if no code changes.
2. [project.cue](tools/project.cue) resolves the inputs for each constraint. Each result constraint must match at least one input.
3. The [Go command](tools/review.go) reads Git revisions and runs the same observers against both copies.
4. [snapshot.cue](tools/snapshot.cue) links each entry point to its dependencies. [verify.cue](tools/verify.cue) compares scenario results and function signatures with the catalog.
5. [diff.cue](tools/diff.cue) compares both graphs and decides whether the review passes. [plan.cue](tools/plan.cue) selects scenarios and explains the links to changes.
6. [report.go](tools/report.go) packages the CUE results and Git metadata for the [viewer](web/index.html).

`sh review` writes JSON to stdout and diagnostics to stderr. If a change removes a constraint or a scenario, the review fails. `sh review --web` includes the context and the changes to each field.

## Which services must a caller supply?

A constraint can limit the services that a function requires from its caller. For example, add this constraint to `constraints.cue`:

```cue
constraints: LOCAL_REPLAY: {
    feature: "replay"
    #Humanize: effect: "The caller can check replay without access to a clock."
    subject: "can_replay"
    input:   "Attempt"
    output:  "bool"
    needs:   []
}
```

The adapter reads the signature from the compiler outline. CUE compares its argument, result and required services with the constraint. If `can_replay` requires a clock, `LOCAL_REPLAY` fails. A function can still supply a service internally.

The signature check accepts one argument and simple type names. [test.sh](test.sh) also checks a `u64` function with `needs: ["Clock"]` and with `needs: []`.

## What happens when both code and constraints change?

One test isolates the original `DRAIN` constraint. The code starts to accept healthy backends during a drain. The same change restricts `DRAIN` to unhealthy backends. Each revision passes its own checks. The old constraint still catches the regression in the new code.

The baseline must satisfy its own constraints and examples. The report then shows three results:

| `checks` field | Code | Constraints and examples | Required to pass |
| --- | --- | --- | --- |
| `head_with_head` | Working tree | Working tree | Yes |
| `head_with_base` | Working tree | Baseline | Yes |
| `base_with_head` | Baseline | Working tree | No |

The review runs the handwritten Blood tests on the candidate. The cross-checks use predicate results, scenario observations and function signatures. If a new scenario requires a function that the baseline lacks, `base_with_head` is false.

## What can the hash tell us?

In Blood 0.0.26, `blood show` can return the same hash after two calls exchange places in an `if` expression. The set of direct dependencies also stays the same. The review also compares the source text of each definition. A comment or a formatting change can therefore add a definition to `changed`.

## Verify the experiment

Install Node.js 22 or later for the viewer tests. `test.sh` runs the passing and blocked cases in a temporary directory.

```sh
cue vet -c=false ./*.cue
sh review --catalog
sh review --examples
go test ./...
blood lint
sh test.sh
```

The `RECOVER` condition permits alternatives. The export resolves them against concrete inputs. `blood check` alone checks only the implementation. Use `sh review` to include the CUE constraints.

To test the JavaScript viewer, use Node.js 22 or later. Run `node --test tools/report.test.mjs`.

Only transient failures permit a retry. `possibly_sent` includes uncertain delivery. `body_available` means the proxy can reproduce the complete body. The transport must report the current standby state after a failure. The relay marks delivery as uncertain before the first upstream write. It marks the response as started before the first client write. A failed write can still transmit bytes.
