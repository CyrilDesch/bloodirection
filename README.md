# bloodirection

Which decisions need review after a change to a reverse proxy? This experiment checks a retry policy and a backend selection policy without network traffic.

```text
decisions.cue ──► probes.cue ──► temporary compile-time checks
                                          │
src/policy.blood ───────────────────► Blood compiler
                                          │
                                hashes and callers
                                          │
                         CUE compares two Git snapshots
```

## Try the regression

Use Git, a POSIX shell, [CUE 0.18.1](https://cuelang.org/) and [Blood 0.0.26](https://github.com/anomalyco/blood/releases/tag/v0.0.26). Put both compilers on `PATH`. Run these commands from the repository root.

```sh
sh review
sh review --trace NO_DUPLICATE
sh review --trace can_replay
sh review --demo
```

The demo removes a guard in a temporary copy. A backend can process a payment and lose its reply. The modified policy permits a second attempt. Blood rejects `NO_DUPLICATE` at compile time. The demo exits with status 1 and leaves your files intact.

The review shows one changed function, `can_replay`. Five decisions depend on it through `should_retry`. The independent `DRAIN` decision stays outside the report. A dependency identifies a potential impact. The compiler diagnostic identifies the failed decision.

## How it works

1. [decisions.cue](decisions.cue) contains the conditions and expected results. The optional `#humanize` field has no effect on verification.
2. [probes.cue](probes.cue) enumerates all 32 retry inputs and four backend states. CUE selects the inputs that match each condition. An empty selection fails generation.
3. Each temporary Blood constant calls the [actual policy](src/policy.blood) for the selected inputs. Its refined type accepts only `true`.
4. [snapshot.cue](tools/snapshot.cue) connects the constants to the definitions in the compiler graph. [diff.cue](tools/diff.cue) compares hashes and direct dependencies. It follows the links in both versions.

`sh review` compares the working tree with `HEAD`. For another trusted baseline, use `sh review main`. The command writes JSON to stdout and compiler diagnostics to stderr. A removed decision also fails the review.

## Verify the experiment

```sh
cue vet -c=false decisions.cue probes.cue
cue export decisions.cue probes.cue -e probes --out text
blood lint
sh test.sh
```

The `RECOVER` condition permits alternatives. The export resolves them against concrete inputs. `blood check` alone checks only the implementation. Use `sh review` to include the CUE decisions.

The model assumes a transient failure. `possibly_sent` includes uncertain delivery. `body_available` means the proxy can reproduce the complete body. The experiment cannot establish whether a real transport supplies correct inputs or obeys the result.
