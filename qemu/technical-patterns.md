# QEMU Technical Analysis Methods

Cross-cutting technical methods for reviewing, debugging, and verifying
changes anywhere in QEMU. Subsystem-specific rules live in their own guides.

## Core Discipline

- Read diff first, then full functions, types, schemas, tables touched by diff
- Never assume based on comments; verify implementation and reachable paths
- Check success **and** failure paths
- Report only concrete reachable regressions with code evidence
- Load subsystem guides for detailed rules; do not duplicate them here

## Change Categorization Template

Before deep analysis, split patch into `CHANGE-N` units. One unit per
behavior or contract change.

Template:
```
CHANGE-N: <category> - <affected symbols/files> - <representative line>
  Old behavior:
  New behavior:
  Entry points to trace:
  Required guides:
  Reachability:
```

Common categories:
- control flow or behavior change
- return value, `Error **errp`, or diagnostic contract change
- allocation, ownership, cleanup, or side-effect unwind
- QOM/QDev lifecycle, realize/unrealize, reset, hotplug, property
- locking, BQL, AioContext, coroutine, RCU, replay, thread affinity
- migration stream, machine compat, QAPI/QMP, property ABI, deprecation,
  guest-visible default
- target, accelerator, or build-configuration split
- cleanup, refactor, API removal, test, documentation assertion

## Reachability Verification

Do not report a bug until failing behavior is reachable. For each `CHANGE-N`:

| Dimension | Questions |
|---|---|
| **Entry point** | CLI, board creation, device realize, hotplug, QMP/HMP, guest I/O, migration, reset, timer, bottom half, coroutine, IOThread, vCPU, test? |
| **Configuration** | Which target, machine type, accelerator, device property, feature flag, meson/Kconfig option, or stub state required? |
| **Compatibility peer** | Old machine type, old QEMU migration peer, old management client, old firmware output, old CPU model? |
| **Guards** | Which feature checks, machine compat overrides, build guards, runtime predicates, or `.needed()` predicates gate execution? |
| **Proof** | Which caller/callee chain and state values show path can execute? |

Result:
- `REACHABILITY: confirmed` (at least one concrete path proven)
- `REACHABILITY: blocked - <reason>` (no path proven; do not report bugs)

## Generic Resource Lifecycle Ledger

Use for heap buffers, QOM refs, file descriptors, callbacks, notifiers, locks,
memory regions, child objects, lists. Route QOM/QDev-specific details to
`lifecycle-ownership.md`, `qom.md`, `qdev.md`.

For each resource:
1. **Acquire**: allocation, ref, registration, open, map, lock, list insertion,
   property add, helper return transferring ownership
2. **Owner**: local variable, auto-cleanup, caller, QOM tree, child property,
   bus, device, migration state, callback, external subsystem
3. **Transfer**: `g_steal_pointer()`, reference handoff, property child add,
   callback registration, list insertion, return to caller
4. **Release**: free, unref, unregister, unparent, close, unlock, unmap,
   teardown helper
5. **Error exits**: every branch after each acquire point
6. **Teardown exits**: unrealize, finalize, shutdown, hot-unplug, failed
   realize, retry, cancellation
7. **Post-release uses**: debug output, tracepoints, callbacks, locks, error
   messages after object may be gone

Report only when ledger shows reachable leak, double release, use-after-free,
missing unwind, stale callback, or ambiguous owner with real impact.

## Generic Concurrency Timeline and Lockset

Use for BQL, device mutexes, atomics, RCU, AioContext, graph locks,
coroutines, timers, bottom halves, monitor threads, migration threads, Rust
interior mutability. Route BQL-specific rules to `bql.md`.

Build timeline:
1. **Shared data**: exact field, object, graph edge, migration state, monitor
   state, interrupt state, or Rust cell being read/written
2. **Paths**: every thread or context that can touch it: main loop, vCPU,
   IOThread, OOB monitor, coroutine, worker, migration thread, RCU callback,
   reset, timer, bottom half, test
3. **Timeline**: reads, writes, waits, callbacks, yields, unlocks, re-locks,
   frees, revalidation points in order they can happen
4. **Lockset intersection**: locks or context guarantees held for all accesses;
   locks dropped by waits/yields; required lock order; paths with no common
   protection
5. **Lifetime**: reference, parent ownership, RCU grace period, callback
   unregister, thread join, or other proof object stays alive

Missing lockset intersection is not automatically a bug. Report only when
shared state is reachable from multiple paths and unprotected interleaving
can change behavior, corrupt state, race lifetime, or violate ABI.

## Accelerator and Build Configuration Matrix

When patch touches target, device, memory, interrupt, CPU, or shared common
code, compare:
- KVM, TCG, HVF, qtest, accelerator-specific stubs
- Target-specific code vs target-independent helpers
- Enabled/disabled build options, optional libraries, stubbed symbols
- Old machine types, new machine types, user overrides, migration peers
- In-band QMP, OOB QMP, coroutine QMP, HMP, CLI, board/device creation

Report accelerator issues only when changed common path runs under that
accelerator or patch changes advertised support matrix.

## Validation and Input Trust

- Identify who controls each value: guest, user, management client, migration
  stream, firmware, host backend, internal constant
- Validate user config before side effects escape (usually in setup/realize)
- Do not suggest defensive bounds checks for values that are provably internal
  constants or already validated upstream
- Do not silently truncate/clamp user-visible behavior unless API contract
  explicitly says so
- For generated code, schema-derived values, migration streams: verify both
  generator assumptions and runtime consumers

## Testing Principles

Tests are evidence for a contract. Identify which contract needs coverage.

- Guest-visible behavior: test old and new compat behavior, not only latest
- Migration: test source and destination semantics when practical
- QAPI/generated-code: update schema/generator tests, introspection expectations
- Lifecycle: cover failure after partial setup, teardown, hotplug, retry,
  callback cancellation as relevant
- Locking: cover thread/event-loop context that made change risky, or
  document deterministic reproducer
- Prefer focused regression tests demonstrating one contract clearly

## Cleanup and Patch Structure

- Cleanup must not change behavior; if behavior changes, categorize separately
- Split mechanical reshaping from API, ABI, locking, lifecycle, behavior changes
- Stage API removal through deprecation or compat mechanisms when users,
  management clients, guests, or old machine types can observe it
- Keep target-specific abstractions out of common headers unless truly
  cross-target
- Keep compatibility handling in patch that needs it
- Prefer patches easy to bisect: each intermediate commit should build and
  preserve contracts

## Common Guide Router

Use `subsystem/subsystem.md` as the authoritative trigger table for both common
and subsystem guides. This file provides method templates; trigger matching
lives in `subsystem/subsystem.md`.

When routing guides:
1. Match changed paths against "Subsystem path trigger rules"
2. Match changed symbols/APIs against "Common guide trigger rules"
3. Apply "Cross-cutting triggers" and keep all matched guides loaded
4. Respect High/Medium priority guidance

### Error Handling (`error-handling.md`)
Method: For every failing branch, record return value,
`error_setg`/`error_propagate`, local error ownership, caller check, whether
`ERRP_GUARD()` required.

### Lifecycle and Ownership (`lifecycle-ownership.md`)
Method: For each failure after side effect, list side effect and matching
unwind. Report leftover MMIO, IRQ, child object, refcount, notifier, global
registration.

### Compatibility and ABI (`compatibility-abi.md`)
Method: For each added/removed/reordered/gated `VMSTATE_*` field, list field,
version, `.needed()` predicate, old-machine behavior, new-machine behavior,
source serialization, destination restore behavior.

### BQL and Concurrency (`bql.md`)
Method: Build timeline, lockset intersection, lifetime guarantees as above.

### Subsystem-Specific Guides
Load from `subsystem/subsystem.md` trigger table: QOM, QDev, QAPI, x86, Rust,
and other path-specific guides.
