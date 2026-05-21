# BQL Subsystem Guide

## Scope and Triggers

Load when patch changes:
- `bql_lock()`, `bql_unlock()`, `bql_locked()`, `BQL_LOCK_GUARD()`,
  `qemu_cond_wait_bql()`, or code formerly using iothread lock
- `qemu_in_main_thread()`, `GLOBAL_STATE_CODE()`, `IO_CODE()`,
  `IO_OR_GS_CODE()`, block global-state APIs, graph-lock annotations
- Main-loop APIs: `qemu_bh_new()`, `qemu_set_fd_handler()`, timers,
  `AIO_WAIT_WHILE()`, waits that may drop/require BQL
- `IOThread`, `AioContext`, `aio_bh_new()`, `aio_poll()`, data-plane code
  outside BQL
- QMP `allow-oob`, QMP `coroutine`, monitor threading, HMP callers of QMP
- TCG helpers, MMIO/PIO memory regions, lockless memory-region flags,
  interrupt delivery, cross-vCPU emulated hardware state
- Resettable control, replay locking, migration setup/teardown, COLO,
  postcopy, dirty logging, RCU with BQL held
- Rust `BqlCell`, `BqlRefCell`, `Opaque<T>`, `unsafe impl Send/Sync`, Rust
  QOM/device code relying on BQL-protected interior mutability

Also load:
- `compatibility-abi.md`: when same patch changes migration/QMP/machine compat
- `lifecycle-ownership.md`: when lock changes cross refs/callbacks/ownership
- `error-handling.md`: when locked setup path changes `Error **errp`

**Report:** using "BQL is held" as only concurrency argument while adding
IOThread, OOB QMP, coroutine, block graph, RCU, replay, or Rust aliasing
paths with separate rules.

## BQL Mental Model and API Map

BQL is QEMU's coarse legacy serialization lock for main-loop, vCPU, shared
device-model code. Useful evidence, not universal correctness proof. Must
identify thread, shared state, and every other lock/context rule.

Key rules:
- BQL is coarsest QEMU lock; normally acquired outside other locks
- Do NOT add paths acquiring BQL after device mutex, graph lock, AioContext
  lock, subsystem lock unless existing documented order permits
- `bql_locked()`: only answers if current thread holds BQL; does NOT establish
  block global-state ownership, coroutine atomicity, RCU safety, OOB QMP
  safety, or Rust aliasing safety
- Do NOT use `bql_locked()` in block layer; use `qemu_in_main_thread()` and
  GS/IO annotations
- `qemu_in_main_thread()`: "safe to access block global state"; in system
  emulators BQL-holding thread satisfies it; in tools/tests designated
  default-`AioContext` thread satisfies it
- `GLOBAL_STATE_CODE()`: marks block global-state API, asserts
  `qemu_in_main_thread()`
- `IO_CODE()`: marks thread-safe block I/O API
- These annotations are review contracts, not decorative
- `BQL_LOCK_GUARD()`: when code conditionally needs BQL and must release on
  every exit; avoid hand-rolled lock/unlock with non-obvious error paths
- `qemu_cond_wait_bql()`, `qemu_cond_timedwait_bql()`: atomically release BQL
  while waiting; after wakeup re-check condition and state that could change
- `bql_unlock()`: asserts BQL held; for Rust BQL borrows, unlock not blocked;
  dropping BQL inside active BQL-protected Rust borrow is memory-safety bug

**Report:** new BQL acquisitions inside lower-level locks, block code testing
`bql_locked()`, manual lock/unlock with missing error exits, comments treating
BQL as proof for APIs requiring different lock/thread context.

## Main Loop, vCPU, Waits/Yields

Main loop normally runs with BQL held but drops BQL while polling external
events. vCPU threads may acquire BQL before entering legacy shared
device-model code. Changed BQL scope is concurrency change, not formatting.

- Keep BQL-held sections short; holding BQL while blocking I/O, unbounded
  guest work, long migration receive loop, nested event loop can starve
  timers, bottom halves, QMP, vCPU progress
- When dropping BQL before wait/callback: name ref, parent ownership, RCU read
  section, AioContext ownership, graph lock, device mutex, atomic protecting
  every pointer/field used after wait; if requires ownership analysis, load
  `lifecycle-ownership.md`
- After `qemu_cond_wait_bql()`, `AIO_WAIT_WHILE()`, coroutine yield, or call
  that may run callbacks: re-read shared state instead of assuming pre-wait
  values still true
- Do NOT move `bql_unlock()` earlier unless later code protected by
  ref/RCU/AioContext/graph lock/device mutex
- Do NOT expand `bql_lock()` around helper just to silence assert; check if
  helper should be invoked from main loop, moved to AioContext API, or split
  into GS/I/O paths
- If vCPU thread takes BQL to update shared device state, keep locked section
  at state boundary, not around whole TCG execution

**Report:** holding BQL across blocking operations without clear necessity,
dropping BQL without documented protection for accessed state, expanding BQL
scope to silence asserts without justification.

## IOThread, AioContext, Coroutines

IOThreads run data-plane code outside BQL. AioContext manages event loop per
IOThread. Coroutines may yield, allowing interleaving.

- IOThread code: do NOT assume BQL held; device must provide own mutex for
  shared state
- AioContext operations (`aio_bh_new()`, `aio_poll()`, AioContext-attached
  timers): execute in IOThread; do not access BQL-protected state without
  acquiring BQL
- Coroutines: may yield (explicit `qemu_coroutine_yield()` or implicit in
  `co_` APIs); after yield re-validate all state
- `AIO_WAIT_WHILE()`: drops BQL during wait, runs AioContext callbacks; after
  return re-check condition
- Device switching to IOThread data-plane: add device mutex for all shared
  fields accessed from both main loop and IOThread; document lock order
- When adding coroutine support to command/operation: mark QMP command with
  `coroutine: true`, ensure all helpers are coroutine-safe or yield-safe

**Report:** IOThread code accessing BQL-protected state without lock, adding
coroutine yield without re-validating state, missing device mutex when
switching to data-plane.

## QMP OOB and Monitor Threading

OOB (out-of-band) QMP commands run in dedicated monitor thread outside BQL;
coroutine QMP commands yield.

- QMP `allow-oob`: executes without BQL; must only access state protected by
  device mutex or atomic; do NOT touch BQL-protected device model state
- QMP `coroutine: true`: may yield; callers must handle yield points
- HMP calling QMP handler: often assumes BQL held; if converting to OOB or
  coroutine, verify HMP path still safe
- Monitor commands: do NOT call functions with side effects (device creation,
  hotplug, reset) from OOB context; OOB for query/status only
- When adding `allow-oob`: audit entire command call tree for BQL-protected
  state; if any found, either keep in-band or protect with device mutex

**Report:** OOB command accessing BQL-protected state, side-effect operation
marked OOB, coroutine command with unhandled yield points.

## TCG, MMIO, Interrupt Delivery

TCG vCPU threads may access device state via MMIO/PIO handlers. Interrupt
delivery crosses vCPU/device boundaries.

- MMIO/PIO memory-region handlers: assume BQL held (legacy contract) unless
  memory region marked with lockless flag
- `memory_region_init_io(..., DEVICE_NATIVE_ENDIAN)`: handlers execute under
  BQL
- `memory_region_add_subregion_overlap(..., priority)`: higher priority wins;
  overlapping regions can interleave accesses
- Interrupt delivery (`qemu_irq_raise()`, `qemu_irq_lower()`): caller usually
  holds BQL; interrupt controller and device must agree on locking
- TCG helpers touching device model: must hold BQL or device mutex
- Removing BQL from MMIO path: add memory-region lockless flag, audit all
  handlers for shared state, add device mutex

**Report:** MMIO handler accessing shared state without lock when marked
lockless, interrupt delivery with inconsistent locking between device and
interrupt controller, TCG helper touching device state without lock.

## Migration, Reset, Replay

Migration, reset, replay involve coordination across threads and serialization
of device state.

- Migration save/load: executed in migration thread; for most devices BQL
  held, but postcopy/COLO may have different threading
- VMState `.needed()` predicates: evaluated during migration; if access device
  state, must hold BQL or device mutex
- Reset (`device_cold_reset()`, `resettable_*`): usually with BQL; if reset
  ordering changes, verify locking at each reset phase
- Replay (`replay_mutex_lock()`, replay mode): separate lock from BQL; replay
  mode serializes non-deterministic events; changing event ordering may break
  replay
- Dirty logging, dirty page tracking: coordinated between vCPU threads and
  migration; BQL often held at tracking points

**Report:** migration VMState accessing device state without lock, reset phase
reordering without lock audit, replay ordering changes without verification.

## RCU with BQL

RCU grace periods and BQL interaction.

- RCU read sections: can be held while acquiring/releasing BQL
- `call_rcu()` callbacks: may run in any thread; if callback needs to modify
  BQL-protected state, must acquire BQL in callback
- `synchronize_rcu()`: blocks; if called with BQL held, other threads trying
  to acquire BQL can deadlock if they hold resources RCU readers need
- Prefer `call_rcu()` over `synchronize_rcu()` when holding BQL to avoid
  blocking other BQL users
- RCU-protected pointers accessed under BQL: still need `rcu_dereference()` /
  `rcu_assign_pointer()` for memory ordering, but BQL provides mutual
  exclusion for writers

**Report:** `call_rcu()` callback modifying BQL-protected state without
acquiring BQL, `synchronize_rcu()` under BQL causing potential deadlock,
missing RCU access macros for RCU-protected pointers.

## Rust BQL Cells

Rust interior mutability with BQL protection.

- `BqlCell<T>`: interior mutability assuming BQL held; `get()` and `set()`
  assert BQL held
- `BqlRefCell<T>`: RefCell-like with BQL assertion; `borrow()`, `borrow_mut()`
  check BQL and enforce Rust borrowing rules
- Dropping BQL during active `BqlRefCell` borrow: memory-safety violation;
  asserted at runtime, but must not introduce code paths allowing it
- `Opaque<T>`: marks type as opaque to Rust; often used with BQL-protected C
  types; `unsafe impl Send/Sync` requires manual proof of safety
- Rust QOM/device `impl DeviceImpl`: methods run under BQL unless device uses
  IOThread; if switching to IOThread, replace `BqlCell` with `Mutex`/`RwLock`

**Report:** dropping BQL during active `BqlRefCell` borrow, `BqlCell` use in
IOThread context, `unsafe impl Send/Sync` without documented locking
justification.

## Quick Checks

- Every BQL scope change: justified by thread/concurrency analysis?
- Dropping BQL: is accessed state protected by ref/RCU/device mutex/atomic?
- After wait/yield: re-checked shared state?
- IOThread code: uses device mutex instead of assuming BQL?
- OOB QMP: only accesses state protected by device mutex/atomic?
- Coroutine QMP: re-validates state after yield points?
- MMIO lockless flag: all handlers audited for locking?
- Migration VMState: `.needed()` predicates safe for threading?
- Reset reordering: locking at each phase verified?
- Replay changes: event ordering preserved?
- `call_rcu()` callback: acquires BQL if modifying BQL-protected state?
- Rust `BqlCell`/`BqlRefCell`: no BQL drop during active borrow?
- Block layer: uses `qemu_in_main_thread()` not `bql_locked()`?
- GS/IO annotations: match actual thread context?
