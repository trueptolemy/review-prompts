# Lifecycle and Ownership Subsystem Guide

## Scope and Triggers

Load when patch changes allocation, release, ownership transfer, reference
counts, object parentage, cleanup ordering, or Rust/C lifetime wrappers. Keep
this guide narrow: QOM/QDev type declaration and macro-selection rules stay in
`qom.md` and `qdev.md`.

Triggers:
- Allocation/free pairs, local ownership of heap buffers
- Reference ownership: `object_ref()` / `object_unref()`
- QOM child ownership, child properties, unparenting, extra refs
- `realize()`, `unrealize()`, `finalize()`, release hooks, error unwind
- GLib auto-cleanup: `g_autofree`, `g_autoptr`, `g_steal_pointer()`
- `Error *` ownership while unwinding after partial setup
- Rust: `Owned<T>`, `Opaque<T>`, `from_raw`, `into_raw`, `Drop`, shared vs
  mutable reference safety
- Lock/ref lifetime where code releases lock/reference before later access

**Report:** ownership changes that cannot name owner at each point, new refs
without matching releases, cleanup only working on success path, Rust wrappers
turning C shared state into unsafe `&mut` without explicit invariant.

## Tracing Method

Trace ownership with ledger, not intuition. For each owned pointer/reference/object:

1. **Acquire**: allocation, `object_ref()`, constructor, property setter,
   `from_raw`, `g_strdup`, `g_new`, opened fd, registered callback, helper
   return transferring ownership
2. **Current owner**: local variable, QOM tree, child property, device, bus,
   auto-cleanup variable, Rust `Owned<T>`, C caller, external subsystem
3. **Transfer**: `object_property_add_child()`, `g_steal_pointer()`,
   `Owned::into_raw()`, callback registration, list insertion, helper call
   consuming ownership
4. **Release**: `object_unref()`, `object_unparent()`, `g_free()`, cleanup
   function, unregister call, `Owned<T>::drop`, `Box::from_raw()` recovery
5. **Every error path**: early returns, `goto fail`, failed `realize()`, failed
   child setup, failed registration, partial allocation
6. **Every teardown path**: `unrealize()`, `finalize()`, release hooks,
   hot-unplug, shutdown, failed construction, introspection-only objects, retry
7. **Post-release access**: dereference, callback, lock handoff, trace after
   ref/lock/pointer released

If one row cannot be completed, patch not reviewable yet.

## C Heap Ownership and GLib Auto-cleanup

Automatic cleanup reduces leaks only when transfer points explicit.

Check:
- `g_autofree`, `g_autoptr` variables initialized before any exit path
- Values returned/stored beyond local scope use `g_steal_pointer()` or
  equivalent explicit ownership transfer
- Manual `g_free()` does not double-free auto-cleaned variable
- `g_autoptr(Error)` NOT used; `Error *` move-owned by report/propagate,
  freed explicitly only when handled locally
- `g_new()`/`g_new0()` freed with matching GLib/QEMU cleanup, not raw `free()`
- Large guest-influenced allocations use fallible allocation or validation
  when host exit guest-triggerable

**Report:** auto-cleanup variables returned without stealing,
`g_autoptr(Error)`, error exits skipping one allocation while freeing later one.

## QOM References and Child Ownership

QOM tree membership and reference ownership related but not identical. Child
property can own one reference while constructor/bus/callback holds another.
Count both.

Check:
- Every `object_ref()` has matching `object_unref()` on success, error,
  teardown
- After `object_property_add_child()`, child property owns reference; drop
  creator's temporary reference unless separate owner required
- If separate owner keeps reference, document which lifecycle path drops it
- `object_unparent()` removes tree reference but not unrelated manual refs
- Extra refs in hotplug/unplug can suppress finalization and `DEVICE_DELETED`;
  treat as observable behavior, not just leak
- If callback/timer/plugin/IRQ/bus stores back-pointer,
  unregister/disconnect before final unref can make object unreachable

**Report:** hidden extra refs kept after adding child, child ownership split
between unrelated parents, unparent/unplug leaving callbacks pointing at
finalized state.

## Realize, Unrealize, Finalize, Error Unwind

Lifecycle cleanup must work for fully realized devices, failed `realize()`,
never-realized introspection objects, hot-unplug. Happy boot path not enough.

Check:
- `realize()` validates and acquires resources in traceable order
- If `realize()` fails after partial setup, failure path reverses every side
  effect already performed
- Failed `realize()` reverses every side effect: MMIO, IRQ/GPIO, child
  objects, refs, notifiers, global registrations; finalization/retry sees no
  live leftover state
- `unrealize()` is non-failing cleanup; do not add `Error **errp` back through
  helper APIs or ignored return codes
- `unrealize()` reverses live registrations, callbacks, memory regions, IRQs,
  child realization, external resources at same lifecycle layer that acquired
  them
- `finalize()` tolerates objects never realized or only partially initialized
- Release hooks own real cleanup when property deletion happens before
  `instance_finalize()`

**Report:** realize failure paths leaking refs/registered state, unrealize
helpers that can fail, finalizers assuming all realize-time resources
allocated.

## Error Unwind and Ownership Transfer

`Error **errp` contract, ERRP_GUARD(), and error object ownership: see
`error-handling.md`. Track here which lifecycle path holds ownership of
heap resources (allocations, refs, registered state) on the failure path -
not the error object itself, but the partial state it leaves behind.

## Lock, Ref, Callback Lifetime

Use-after-free often appears after patch "simplifies" ordering. When patch
releases reference, drops lock, removes child, or unregisters callback,
inspect remaining code in basic block and every later callback path.

Check:
- No field accessed after last owning ref dropped
- No callback can run after target unregistered or finalized
- No lock-protected pointer reused after unlocking unless another lifetime
  guarantee keeps it alive
- No trace/debug/error message/cleanup helper dereferences object after
  unparented and unrefed
- If code releases lock before calling out, hold ref across call or cite
  parent ownership, RCU read section, callback unregister rule, or other
  lifetime guarantee keeping object alive

**Report:** moving `object_unref()` or unlock earlier without proving all
later uses independent, callbacks outliving object they store.

## Rust Ownership and Aliasing Wrappers

Rust wrappers must encode QEMU's C ownership model, not hide it. Main review
question: does type signature make ownership, aliasing, BQL requirements
visible?

Check:
- `Owned<T>` used only when Rust owns QOM reference that must be unrefed on
  drop
- `Owned::from_raw()` paired only with raw pointers for which caller truly
  owns reference
- `Owned::into_raw()` leaks reference intentionally; later owner must take
  back or pass to C exactly once
- Dropping `Owned<T>` requires BQL; must not create drop paths that can run
  without it
- `Opaque<T>` stays at FFI boundaries, not substitute for higher-level
  lock/ownership abstraction when one exists
- QOM-facing Rust APIs generally use `&self` plus interior mutability, not
  manufactured `&mut` from C-owned or tree-shared pointers
- `BqlCell`/`BqlRefCell` carry BQL-guarded mutability when that is real
  invariant

`SAFETY:`/`INVARIANT:` documentation rules and unsafe aliasing checks:
see `rust.md`.

**Report:** `from_raw()` on borrowed C pointers, `into_raw()` with no new
owner, safe wrappers exposing C-owned state as `&mut`, `Opaque<T>` spread
into device logic where typed owner or BQL cell should exist.

## Quick Checks

- **New allocation**: where freed on success, failure, teardown?
- **New `object_ref()`**: which path drops it, can it suppress finalization?
- **Added child**: did `object_property_add_child()` take ref, was creator's
  extra ref dropped?
- **Changed `realize()`**: can every partially completed step unwind?
- **Changed `unrealize()`**: cleanup non-failing, symmetric with realize?
- **Changed `finalize()`**: tolerates never-realized objects?
- **Auto-cleanup**: returned values stolen, all auto variables initialized?
- **Error path**: which owned resources (allocations, refs, registered state)
  are live on failure, and which path releases them? (`Error *` object
  ownership itself: see `error-handling.md`)
- **Early unref/unlock**: later dereferences or callbacks?
- **Rust wrapper**: does `Owned<T>`/`Opaque<T>`/`&self` vs `&mut` encode real
  ownership and aliasing contract?
