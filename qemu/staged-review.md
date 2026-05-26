# Staged QEMU Review Protocol

This protocol refines the normal `review-core.md` QEMU review with a finer
review-stage discipline inspired by sashiko. It is the staged A/B variant of
`/qreview`: keep the normal QEMU review output contract, but separate concerns
by review perspective before producing final regressions.

## Integration with review-core.md

When `--staged` is active, do NOT run both task and stage flows independently.
The staged protocol replaces specific tasks from `review-core.md`. Follow this
execution order:

1. **Run from review-core.md** (unchanged):
   - Pattern Detection (before Task 0)
   - Task 0: Context Management
   - Task 1: Historical Context
   - Task 2: Change Categorization -> produces `CHANGE-N` units

2. **Switch to staged protocol** - the following review-core.md tasks are
   replaced by staged stages and must NOT be run separately:
  - Task 3 (Reachability Gate) -> replaced by Stage 1
  - Task 4 (Deep Analysis) -> replaced by Stages 2-7
  - Task 5 (Integration) -> distributed across Stages 3 and 7
   - Task 6 (Verification) -> replaced by Stages 8-9
   - Task 7 (Reporting) -> replaced by Stage 10

3. **Stage 0** extends Task 0+2 with explicit guide-matching audit. Run it
   after Task 2 to refine `CHANGE-N` granularity and record guide coverage.

  In the orchestrated workflow (`agent/orc.md`), Stage 0 is intentionally
  split across agents: `agent/context.md` performs Task 2 and creates
  `CHANGE-N` units, then each `agent/review.md` instance completes Stage 0 by
  running guide matching and writing `CHANGE-N-stage-0.json`.

4. **Stage execution order per `CHANGE-N`**:
  - Stage 0 (guide/change selection)
  - Stage 1 (execution-flow/configuration reachability gate)
  - If Stage 1 reports `REACHABILITY: blocked`:
    - Do NOT run Stages 2-9 for this `CHANGE-N`
    - Write `CHANGE-N-stage-1.json` with the blocked reason
    - Write `CHANGE-N-concerns.json` with an empty `concerns` array
    - Skip to the next `CHANGE-N`
  - Stage 2 (intent/architecture - only after Stage 1 confirms reachability)
  - Stage 3 (implementation - requires Stage 1 and Stage 2 outputs)
  - Stages 4-10

5. **Stages 0-10** define the staged JSON artifact flow. Reachable `CHANGE-N`
  units run through Stage 10; blocked `CHANGE-N` units stop at Stage 1. The
  final report uses the same output contract as Task 7.

6. **Owner rule for final survivors**: Stage 10 is the owner of
  `./review-context/staged/final-survivors.json`. It must always write this
  file after collecting Stage 9 survivors from all reachable `CHANGE-N` units,
  even when the result is empty. Blocked `CHANGE-N` units produce no Stage 9
  output and are excluded from the collection.

Do not mix: once Stage 0 begins, all analysis and verification flows through
stages, not tasks.

## Scope

Apply this protocol to every behavior-affecting `CHANGE-N` unit identified by
`review-core.md`. If a patch affects multiple files, schemas, devices, machine
types, or generated-code paths, split it into enough `CHANGE-N` units that each
stage can reason about one coherent behavior or contract change.

## Mandatory artifact layout

Create the staged directory before analysis:

```text
./review-context/staged/
```

For each reachable change, write one JSON file per stage:

```text
./review-context/staged/CHANGE-N-stage-0.json
./review-context/staged/CHANGE-N-stage-1.json
...
./review-context/staged/CHANGE-N-stage-10.json
./review-context/staged/CHANGE-N-concerns.json
```

For each blocked change, write only:

```text
./review-context/staged/CHANGE-N-stage-0.json
./review-context/staged/CHANGE-N-stage-1.json
./review-context/staged/CHANGE-N-concerns.json
```

After all changes are processed, Stage 10 must write:

```text
./review-context/staged/final-survivors.json
```

If a stage finds no concerns, write an empty `concerns` array. Do not omit the
stage artifact.

`final-survivors.json` requirements:

- Always create the file (never "if it exists").
- Include only Stage 9 survivors (`status: "survivor"`) from reachable
  `CHANGE-N` units.
- Write `[]` when there are no survivors.

## Concern schema

Use this shape for every concern carried between stages:

```json
{
  "id": "CHANGE-1-S1-001",
  "source_stage": 1,
  "status": "candidate",
  "category": "execution-flow|lifecycle|locking|compatibility|qapi|qom|x86|rust|security|other",
  "file": "path/to/file.c",
  "line": 123,
  "symbol": "function_or_schema_or_property",
  "claim": "Short statement of the possible regression",
  "evidence": [
    "Concrete code, schema, or history fact"
  ],
  "entry_point": "CLI|QMP|device-realize|hotplug|migration|guest-io|reset|vCPU|IOThread|other",
  "configuration": "target/machine/accelerator/property/build option required",
  "reachability": "Why this path can execute after the patch",
  "compatibility_impact": "old machine, migration peer, QAPI client, guest, or none",
  "counterevidence": [
    "Facts that may rule this out"
  ],
  "confidence": "low|medium|high",
  "severity": "unknown|low|medium|high|urgent",
  "dedup_key": "stable-key-for-overlap",
  "eliminated_by": null
}
```

Rules:

- A concern is not a final regression until it survives Stage 9.
- Every concern must cite concrete code, schema, generated-code, history, or
  guide evidence.
- Every reportable concern must include a reachable entry point and required
  configuration.
- Do not delete eliminated concerns. Mark `status` as `eliminated` and set
  `eliminated_by`.

## Stage 0: Guide and change selection

Inputs:

- full diff
- commit message
- `technical-patterns.md`
- `subsystem/subsystem.md`
- `review-core.md` change categorization rules

Tasks:

1. Split the patch into `CHANGE-N` units before deep analysis.
2. Scan every row in `subsystem/subsystem.md`, covering both "Subsystem path
  trigger rules" and "Common guide trigger rules" tables.
3. Match triggers against file paths, functions, QOM types, QDev properties,
   QAPI schema names, VMState fields, machine types, accelerators, build guards,
   Rust wrappers, and documentation claims.
4. Load all matching subsystem and common guides.
5. Record every guide row as matched or not matched. Do not silently skip rows.

Always consider common guide triggers:

- `error-handling.md` for `Error **errp`, diagnostics, and return contracts
- `lifecycle-ownership.md` for ownership, QOM refs, callbacks, realize/unrealize
- `compatibility-abi.md` for migration, QAPI/QMP, property, firmware, and machine
  compatibility
- `bql.md` for BQL, IOThreads, AioContext, QMP OOB, coroutines, replay, RCU, and
  reset locking

## Stage 1: Execution-flow and configuration tracing

This is the staged replacement of the review-core reachability gate and is
mandatory before Stages 2-10.

For every `CHANGE-N`:

1. Identify a concrete entry point: CLI, board creation, device realize, hotplug,
  QMP/HMP, guest I/O, migration, reset, timer, bottom half, coroutine, IOThread,
  vCPU, accelerator callback, qtest, or test harness.
2. Identify required configuration: target, machine type, accelerator, device
  property, feature flag, meson/Kconfig option, old migration peer, or old
  management client.
3. Trace before and after control flow through callers, callees, generated code,
  schema consumers, or callback registration as needed.
4. Check return-value handling, error paths, state transitions, `.needed()`
  predicates, reset paths, and teardown paths.

Do not report an execution-flow issue unless the changed path is reachable.

## Stage 2: Intent, architecture, and compatibility surface

Precondition: run only after Stage 1 reports reachability confirmed for this
`CHANGE-N`.

Focus on the high-level intent of the patch:

- What QEMU behavior or contract is the patch trying to change?
- Does the implementation match the commit message and docs?
- Does it alter guest-visible behavior, management-visible QAPI/QMP behavior,
  migration streams, old machine types, firmware tables, properties, or device
  defaults?
- Does it split target-specific and common code correctly?
- Does it preserve compatibility handling in the patch that needs it?

Output candidate concerns for conceptual regressions, missing compatibility
guards, partial conversions, layering mistakes, and architecture breaks.

## Stage 3: Implementation and integration verification

Preconditions:
- Run only after Stage 1 reports reachability confirmed for this `CHANGE-N`.
- Requires Stage 2 output to understand the stated goals and compatibility
  surface.

Check whether the actual code implements the stated goal completely:

- missing updates to callers, generated code, schema users, property defaults,
  VMState descriptions, stubs, tests, docs, or compatibility tables
- incomplete error propagation or return contract conversions
- missing accelerator, target, or build-option paths
- mismatch between QOM/QDev lifecycle expectations and implementation
- mismatch between QAPI schema changes and generated/runtime consumers

Prefer proof by tracing concrete changed symbols and their direct users.

## Stage 4: Lifecycle, ownership, and unwind

Review ownership and lifetime of resources affected by the patch:

- heap allocations and GLib auto-cleanup
- QOM object refs, child ownership, and `object_unparent`
- QDev realize/unrealize/finalize/reset/hotplug paths
- MemoryRegion, IRQ, GPIO, clock, notifier, timer, bottom half, callback, and
  bus registrations
- migration state, file descriptors, sockets, block graph references, and Rust
  `Owned<T>`/`Opaque<T>` raw-pointer transitions

Every lifecycle concern must describe acquire, owner, transfer, release, error
unwind, teardown, and any post-release use.

## Stage 5: Locking, BQL, event-loop, and concurrency

Load `subsystem/bql.md` whenever the patch touches BQL, shared state, IOThreads,
AioContext, coroutines, QMP OOB, replay, reset, RCU, migration threads, TCG/MMIO
state, or Rust BQL-aware cells.

Check:

- missing BQL or wrong thread-context assumptions
- lock ordering changes
- AioContext or graph-lock changes
- coroutine yield points that drop assumptions
- OOB QMP access to non-OOB-safe state
- reset/replay/migration/vCPU/main-loop interleavings
- Rust interior mutability and BQL cell constraints

Race findings must include a concrete interleaving and the lockset intersection.

## Stage 6: Security and input-trust audit

Look for security-relevant regressions:

- guest-controlled or management-controlled out-of-bounds access
- integer overflow, truncation, or signedness bugs
- migration-stream validation gaps
- QAPI/QMP input validation gaps
- TOCTOU between validation and side effects
- host resource leaks or stale callbacks reachable by guest or management input
- information leaks through uninitialized or stale fields

Security concerns still require concrete reachability, input control, and impact.

## Stage 7: Domain-specific guide application

Apply selected subsystem guides only for QEMU domain rules that were not already
owned by Stages 4-6. Do not repeat generic lifecycle, BQL/locking, or security
checks from those stages.

Use this routing rule:

- ownership, realize/unrealize, callback, notifier, and unwind evidence
  strengthens Stage 4 concerns
- BQL, AioContext, coroutine, replay, reset-locking, RCU, and thread-affinity
  evidence strengthens Stage 5 concerns
- input validation, migration-stream trust, bounds, TOCTOU, and information-leak
  evidence strengthens Stage 6 concerns
- remaining QEMU object-model, schema, migration-compatibility, target,
  accelerator, generated-code, and user-visible contract rules belong in Stage 7

For Stage 7 domain rules, apply selected guides bidirectionally:

1. Forward: does the new code satisfy every selected guide rule?
2. Reverse: does the patch invalidate an invariant that other code relies on?

Use selected guides as the authority for non-duplicative domain contracts:

- `qom.md` and `qdev.md` for type hierarchy, property semantics, reset/hotplug
  protocol, and device-model contracts not already covered as lifecycle issues
- `qapi.md` for QAPI/QMP schema, generator, introspection, and wire behavior
- `compatibility-abi.md` for migration, machine types, properties, firmware, and
  guest/management-visible compatibility
- `x86.md` for x86 CPU, KVM/TCG, CPUID/MSR/reset/migration behavior
- `rust.md` for Rust FFI shape, QOM integration, build integration, and safety
  contracts not already covered as lifecycle or locking issues
- `error-handling.md` for user-visible diagnostic and caller-contract issues not
  already covered as implementation completeness
- `lifecycle-ownership.md` and `bql.md` only as source evidence for Stage 4 or
  Stage 5 concerns, not as separate Stage 7 duplicates

Subsystem guide directives marked as reportable must become candidate concerns
unless Stage 9 proves they are hallucinated or inapplicable.

## Stage 8: Deduplication

Merge overlapping concerns across Stages 1-7:

- same root cause
- same reachable trigger
- same missing compatibility guard
- same missing unwind or ownership break
- same lockset/interleaving
- same schema/property/VMState contract break

Preserve all evidence from merged concerns. The surviving concern should cite
the strongest stage source and include references to merged concern ids.

## Stage 9: False-positive verification and severity

For every deduplicated concern:

1. Prove the changed code is reachable.
2. Prove the required target, machine, accelerator, device property, build
   option, management client, migration peer, or guest input can exist.
3. Check whether existing validation, compatibility properties, machine type
   defaults, `.needed()` predicates, locks, ownership, or error handling rule out
   the issue.
4. Check whether later commits in the provided range fix the issue.
5. Assign severity only after the concern survives verification.

Severity mapping:

- `urgent`: host crash, security impact, guest corruption, migration
  incompatibility, management-wire breakage for existing clients, or severe state
  corruption
- `high`: guest-visible malfunction, broken accelerator behavior, persistent
  leak, failed realize with live side effects, cleanup failure, or major API
  contract break
- `medium`: limited functional regression, compat gap, incorrect error
  propagation with real impact, incomplete deprecation handling, or reachable
  race with limited blast radius
- `low`: substantiated correctness concern with narrow impact or future breakage
  risk

If the concern fails verification, mark it eliminated and state the exact reason
in `eliminated_by`.

## Stage 10: Report-ready regression generation

Stage 10 is also responsible for producing
`./review-context/staged/final-survivors.json`. Collection procedure:

1. Enumerate all reachable `CHANGE-N` units (those whose Stage 1 reported
   `REACHABILITY: confirmed`).
2. For each reachable `CHANGE-N`, load `CHANGE-N-concerns.json`.
3. Select concerns where `status == "survivor"` (set by Stage 9).
4. Collect them into a single array and write `final-survivors.json`.
5. If no survivors exist across any `CHANGE-N`, write `[]`.

Blocked `CHANGE-N` units are excluded - they have no Stage 9 output.

Only Stage 9 survivors can become final regressions.

For every survivor, produce:

- title
- severity and confidence
- affected area, file, line, and symbol
- reachable trigger and required configuration
- exact behavior change
- code, schema, guide, or history evidence
- old behavior and new behavior
- user-visible, guest-visible, management-visible, migration, or compatibility
  impact
- suggested fix direction when obvious

Then produce the normal `review-core.md` required report structure. Do not
include eliminated concerns in the regression list.

## Final checks

Before finishing staged analysis:

1. Verify every reachable `CHANGE-N` has Stage 0-10 artifacts.
2. Verify every blocked `CHANGE-N` has only Stage 0, Stage 1, and an empty
   `CHANGE-N-concerns.json`.
3. Verify `CHANGE-N-concerns.json` for reachable units includes both surviving
   and eliminated concerns.
4. Verify `final-survivors.json` contains only concerns with
   `status == "survivor"` from reachable `CHANGE-N` units.
5. Verify Stage 10 wrote `final-survivors.json` even when no survivors exist.
6. Verify no eliminated concerns appear in `final-survivors.json`.
7. Verify the final regression list includes only report-ready survivors.
8. End with the normal QEMU review summary:
   - `FINAL REGRESSIONS FOUND: <number>`
   - `FINAL SEVERITY: <none/low/medium/high/urgent>`
   - `FINAL CONFIDENCE: <high/medium/low>`
