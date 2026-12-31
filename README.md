# bloodirection

Bloodirection compares the results of a Blood program with the CUE constraints from two Git revisions. The [proxy policy](src/policy.blood) has six [constraints](decisions.cue) and no network access.

## Run the examples

Install Git, tar, Go 1.24 or later, [CUE 0.18.1](https://cuelang.org/) and [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). Put the tools on `PATH`. Run these commands from the repository root.

`sh review` starts `go run ./tools` with the same arguments.

```sh
sh review --observe
sh review --plan
sh review --trace NO_DUPLICATE
sh review --trace can_replay
sh review
```

`sh review --observe` prints the actual results of `should_retry` and `eligible` as JSON. To observe a Git revision, use `sh review --observe HEAD`.

`sh review --catalog` shows the inputs and expectations. The [library fixture](tools/testdata/loans.cue) also exercises scenarios. The proxy policy only needs predicates.

## Require an independent observation

The proxy reports whether it sent a request. The test can also count the requests that each backend received. A successful test alone cannot replace that measurement.

1. Add a `requires` entry to the assumption. Select the observer, the fact and the scenarios.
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

Five constraints depend on `can_replay` through `should_retry`. Only one of the 32 results changes. In `resultChanges`, `from` is `false`, `to` is `true`, and `violates` contains `NO_DUPLICATE`.

## What does the adapter observe?

[Bindings](bindings.cue) specify the functions, record types and input values. The [runner](tools/observe.go) copies the original library and a [fixed adapter](tools/adapters/bloodirection) into a temporary workspace. The adapter receives JSON inputs and returns observations. It receives no expected results. The review creates no Blood code or tests.

The [comparison](tools/results.cue) matches each result by function and field values. CUE checks the result against every applicable [constraint](decisions.cue). A missing or incorrect result for a required input blocks the review. An uncovered change remains visible and can pass.

The current bindings enumerate all 32 `Attempt` values and all four `Backend` values. Coverage counts inputs with at least one constraint. It does not establish that the transport supplied accurate inputs.

## Where to describe a change

For a project with scenarios, list the IDs in `change.scenarios` in the order for review. Describe the intent in `change.#Humanize.intent`. For an optional title, use `change.#Humanize.title`.

If both revisions declare the same title, intent and scenario list, the review omits the declaration. This keeps the previous PR's intent out of the next review.

The review looks up each ID in both versions of the catalog. An unknown or duplicate ID stops the comparison. A removed scenario keeps its previous expectation visible and blocks the review. The review shows failures even if the intent omits them.

Each constraint names its feature, describes its effect and lists any assumptions. Each feature lists its objectives and contains its scenarios. The [context projection](context.cue) checks these links and rejects unused objectives and assumptions.

## How the review compares scenarios

Each domain supplies two representations of the same example:

- `facts` contains the values for `given`, `when` and `then`. The comparison also checks the feature and the `always` flag.
- `#Humanize` describes those three values. The [projection](tools/project.cue) requires a nonempty description for each value.

Use the fact directly where possible. Keep any explanation in a `#Humanize` block next to the facts in the same file. Define each explanation once. Refer to it from other blocks.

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

The signature check accepts one argument and simple type names.

## What happens when both code and constraints change?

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
go test ./...
blood lint
sh test.sh
```

The `RECOVER` condition permits alternatives. The export resolves them against concrete inputs. `blood check` alone checks only the implementation. Use `sh review` to include the CUE constraints.

To test the JavaScript viewer, use Node.js 22 or later. Run `node --test tools/report.test.mjs`.

`possibly_sent` includes uncertain delivery. `body_available` means the proxy can reproduce the complete body.
