# QOM Subsystem Guide

## Common Guides to Load

- `lifecycle-ownership.md`: generic allocation, reference, child ownership,
  cleanup-order, error-unwind tracing
- `error-handling.md`: when realize callbacks, property setters, helper
  signatures change `Error **errp` behavior
- `compatibility-abi.md`: when property names, defaults, mutability, QMP
  construction, hotplug visibility, guest-visible object behavior changes
- `bql.md`: when object callbacks, reset, hotplug, teardown move across
  main-loop, vCPU, IOThread, coroutine, OOB monitor contexts

## Object Lifecycle and Realize-Time Validation

Load `lifecycle-ownership.md` for generic ownership tracing. In QOM review,
check local lifecycle shape making objects safe for introspection, realize
retry, hotplug, teardown.

- `realize` callbacks: use `void (*)(DeviceState *dev, Error **errp)` shape,
  not `bool + errp`, unless interface explicitly documented otherwise
- Validate user input in `realize()`, fail there instead of silently
  truncating/coercing values at I/O time
- Treat realize-time validation especially strict for CPU, NUMA,
  hotplug-facing objects: impossible topology/resource requests should fail
  before object becomes live
- `instance_init` should remain side-effect free apart from local field
  initialization
- `instance_init` must stay safe for introspection paths (`-device TYPE,help`,
  `qom-list-properties`); anything needing `current_machine`, host resources,
  global registrations belongs in `realize()`
- `finalize()`, `unrealize()` must tolerate objects never realized or only
  partially initialized
- If realize can fail after partial setup, list each side effect and matching
  unwind: MMIO, IRQ/GPIO, child objects, refs, notifiers, callbacks,
  migration blockers, global registrations
- Embedded child objects: normally use `qdev_realize()`
- Heap-allocated child objects: use `qdev_realize_and_unref()` when ownership
  follows QOM tree; use `qdev_realize()` only when named owner keeps creator's
  reference and drops it on error, unplug, teardown
- If `unrealize()` calls helpers outside local file, ensure APIs properly
  declared and exported; lifecycle symmetry is header and linkage contract

**Lifecycle references:** `docs/devel/qom.rst`, `docs/devel/reset.rst`,
`object_property_add_child()` in `qom/object.c`, realize helpers in
`hw/core/qdev.c`.

**Report:** realize-time validation moved to data path, `instance_init`
dereferencing machine-global state, failure paths leaving partially live
objects.

## Finalization, Cleanup Ordering, Ownership

Generic refcount tracing, `object_ref()`/`object_unref()` ledger, auto-cleanup,
post-release checks: see `lifecycle-ownership.md`. QOM-specific focus here is
tree membership vs ownership semantics, release hook ordering, and side effects
visible to finalizer.

- Finalization begins with property cleanup; release hooks and object
  finalizers then perform real resource teardown
- Refcount leaks in hotplug: correctness bugs, not harmless memory leaks; can
  suppress `device_finalize` and related events
- When child reachable through QOM tree, decide whether tree or explicit owner
  responsible for last reference; encode choice consistently
- Use typed helpers and published object APIs, not reaching through another
  object's instance struct for teardown/data access
- If plugin/TCG/callback-facing state keeps back-pointers, disconnect before
  final unref path can run

**Ownership invariants:**
- QOM tree membership ≠ temporary construction ownership
- Extra reference is behavior change (can suppress finalizer side effects)
- Delayed cleanup must be justified by concrete lifetime requirement, not
  uncertainty about current owner

**Report:** hotplug/unplug keeping extra reference, direct sub-struct access
bypassing device accessor API, cleanup only working for fully realized objects.

## Type Registration and Macro Usage

Hand-written type boilerplate drifts, often fails to encode exact inheritance
or virtual-method contract. Resulting bugs show as broken casts, missing class
storage, subtly wrong registration metadata.

- Prefer `OBJECT_DECLARE_*` and `OBJECT_DEFINE_*` macro families for new code
- Keep type name, `TYPE_*` string, cast helper prefix, declaration macros
  consistent; partial renames are type-safety bug
- `OBJECT_DECLARE_SIMPLE_TYPE`: only when type introduces no new virtual
  methods
- `OBJECT_DECLARE_TYPE`: when class grows new virtuals or other class-only
  state
- `DEFINE_TYPES()`: when one file registers several related types, grouped
  definition improves clarity
- Prefer helper macros, typed constructors over open-coded `OBJECT_CHECK`,
  `DEVICE(object_new(...))`, cast ladders in new code
- Manual `TypeInfo` common in legacy areas, but new cleanup should move toward
  macro families when it makes inheritance and override points
  machine-checkable
- New virtual methods require class struct and matching `.class_size`
- When overriding virtual, save parent method pointer before replacing if
  implementation may chain up
- QOM interfaces should remain stateless, use incomplete instance types where
  appropriate
- `TypeInfo` should be `const`, `data` argument to `class_init` treated as
  `const`

**Macro selection:**

| Situation | Preferred macro | Why |
|---|---|---|
| Leaf device, no new virtuals | `OBJECT_DECLARE_SIMPLE_TYPE` / `OBJECT_DEFINE_SIMPLE_TYPE` | Minimizes boilerplate |
| Type with new virtual methods | `OBJECT_DECLARE_TYPE` / `OBJECT_DEFINE_TYPE` | Makes class storage explicit |
| Several sibling registrations | `DEFINE_TYPES()` | Keeps registration grouped |
| Legacy type under cleanup | migrate toward `OBJECT_DECLARE_*` / `OBJECT_DEFINE_*` | Makes casts/class layout reviewable |

10-year cleanup direction: move from open-coded registration and hand-written
checkers toward declarations letting compiler and QOM core verify structure.

## Properties and User-Visible Configuration

Property API mistakes create long-lived user ABI problems; property names,
types, mutability visible through management tools. Once bad interface ships,
often must preserve for compatibility.

Property name spelling, default/type changes, management ABI impact,
deprecation text: see `compatibility-abi.md`. QOM-specific focus here is
class-installation correctness and property shape discipline at the type level.

- Property names use hyphens, not underscores
- Name prefixes not substitute for interface modeling; internal/external
  property intent not encoded only by ad hoc spelling
- If configuration mandatory for hardware model to function, make required
  property, not optional property silently doing nothing when omitted
- Represent one hardware model with properties/booleans, not near-duplicate
  types
- Prefer batch/visitor-based APIs (`object_new_with_props()`,
  `object_set_props()`) over long open-coded property setter sequences
- Property exposing finite state space: use QAPI enum or typed helper, not
  free-form strings
- New array properties: list-valued, not legacy `foo-len` plus `foo[i]`
- Post-realize property writes: only through explicitly whitelisted properties
  guarded by `realized_set_allowed`
- Class-wide property installation: belongs in `class_init`; not conditional
  on runtime state
- Prefer `device_class_set_props()` over open-coded direct field updates or
  sentinel-array plumbing
- If property migrates from per-instance to class semantics, complete
  migration, no parallel registration paths

**Report:** new property interfaces with underscores, open-coded list
emulation, silent no-op configuration, half-completed property-to-class
migrations.

## QOM Introspection and Construction Safety

QOM instantiation not only runtime path. Reviewers care about temporary
objects for help, introspection, property listing; exercise `instance_init`,
property registration, `finalize()` without normal machine lifecycle.

- `-device TYPE,help`, `qom-list-properties` should not require live machine
  context or fully wired object tree
- If object cannot survive introspection without external context, move
  context-dependent work from `instance_init` to `realize()`
- `finalize()` should null-check resources `instance_init` or failed realize
  may never have allocated
- Non-device QOM objects deserve same introspection discipline as devices;
  test gap is correctness risk
- New tests for QOM-heavy code: cover failed realize cleanup and
  introspection, not only successful realize

## Cleanup and Design Evolution

Last decade of QOM/QDev cleanup: **make lifecycle explicit and
machine-checkable**. Good cleanup patches make hidden contracts into
declarations, helpers, lifecycle phases reviewers can audit directly.

- Type boilerplate moved from manual `TypeInfo` plus hand-made checkers toward
  `OBJECT_DECLARE_*` / `OBJECT_DEFINE_*` families
- Device creation moved from `qdev_create()` plus `qdev_init_nofail()` toward
  `qdev_new()` plus `qdev_realize()` or `qdev_realize_and_unref()`
- Reset logic moved from single legacy reset hooks toward `Resettable` enter,
  hold, exit phases
- Class property installation moved from sentinel-terminated arrays wired
  through direct field assignment toward `device_class_set_props()` in
  `class_init`
- Cleanup patches should reduce ambiguous ownership, hidden side effects,
  split lifecycle state

## API Lifecycle Snapshot

Treat API age as review signal, not excuse for churn.

- **Removed APIs**: `qdev_create()`, `qdev_try_create()`,
  `qdev_init_nofail()`, `qdev_reset_all()`,
  `cannot_instantiate_with_device_add_yet` stay out of new patches
- **Canonical now**: `OBJECT_DECLARE_SIMPLE_TYPE`, `qdev_new()` plus
  `qdev_realize()`, `Resettable` phases, `device_cold_reset()`, class
  properties in `class_init`
- **Legacy still exists**: `DEFINE_TYPES()` widely used, `DO_UPCAST` in
  legacy code, many files use manual `TypeInfo`
- **Review posture**: legacy code not automatically bug, but patch deepening
  dependence on obsolete APIs or missing obvious migration while already
  refactoring deserves pushback

## QDev Topology and Hotplug Anti-Patterns

Device-tree structure mistakes create confusing hierarchies difficult to
manage, migrate, unplug. Not cosmetic: once device under
`/machine/unattached` or mixes unrelated hotplug mechanisms, management
tooling loses stable mental model.

- Do not rely on `/machine/unattached` as normal destination; wire devices
  into named children so ownership explicit
- Replacing `/machine/unattached` with another flat catch-all not automatically
  improvement; topology needs hardware or ownership rationale
- QOM parentage should describe ownership/composition, not simply mirror
  whichever qdev bus pointer easiest to reach
- `SysBusDevice` for board-connected devices, not generic reusable IP blocks
  that should attach through another bus model
- Keep different hotplug mechanisms separate; PCI and ACPI flows not merged
  into single fuzzy lifecycle
- CPU/NUMA topology as QOM objects: explain why chosen parentage matches
  modeled hardware, not just convenient flat path
- Hotplug tests: cover `DEVICE_DELETED` events, not merely success path of
  unplug initiation
- If patch adds another attach path, compare object tree, parent ownership,
  unplug semantics for both old and new paths

Core review question: does topology still communicate who owns what? If answer
requires reading multiple files and guessing side-effect order, patch likely
weakened model.

## Frequent Bug Patterns

QOM bugs recur because APIs flexible enough to permit subtly wrong lifecycles.
Same mistakes appear across devices, buses, utility objects.

- Property and visitor contract violations (wrong visit types, input visited
  multiple times)
- Realize or property-setter `Error **errp` misuse (load `error-handling.md`)
- Realize-order bugs (validation/setup after side effects escape)
- Ownership and finalization bugs (extra reference suppresses cleanup/events)
- Introspection crashes (machine-dependent work in `instance_init`, unguarded
  cleanup in `finalize()`)
- Header and signature mismatches drifting from actual override/callback
  semantics
- Direct struct reach-through where typed accessor/helper exists

**Why these survive review:**
- Object often realizes successfully in common case
- Hot-unplug and cleanup less frequently exercised than creation
- Introspection and failed realize paths less tested than happy path
- Management tooling may not notice topology oddities until later

## Quick Checks

- **New QOM type**: use appropriate `OBJECT_DECLARE_*` / `OBJECT_DEFINE_*`
  macros
- **Changed type boilerplate**: keep type strings, prefixes, cast helpers
  consistent
- **Added child in QOM tree**: ensure owning object adds it, drops temporary
  references correctly
- **Changed `realize()`**: validate input there, fail early, keep `Error **errp`
  contract
- **Touched `instance_init`**: check `-device TYPE,help`,
  `qom-list-properties`, no `current_machine` dependency
- **New property**: prefer hyphenated names, typed helpers for enums, class
  installation in `class_init`
- **Refcount changes**: list each added ref and success, error, unplug,
  finalization paths that drop it
- **Cleanup patch**: check whether change made acquire, transfer, release,
  teardown machine-checkable, not just shorter
