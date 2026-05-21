# Error Handling Subsystem Guide

## Scope and Triggers

Load when patch changes:
- `Error **errp` parameters, `ERRP_GUARD()`, `error_setg*()`, `error_propagate*()`
- Return-value conversions: `void + errp` to `bool + errp`, pointer returns,
  `int`/`-errno` returns
- QDev/QOM realize paths, failure unwind
- QAPI parser/generator/visitor/QMP diagnostics
- CPU model, property, helper errors
- Rust wrappers mapping `Result<T>` to C `Error **`
- Migration hooks, VMState save/load callbacks
- Block-layer helpers combining errno with `errp`

## Core `Error **errp` Contract

`Error **errp` separates detection from handling. Callee detects failure and
leaves one error object; caller decides to ignore, propagate, report, abort,
or exit.

Essential rules:
- `errp` is last parameter (except varargs)
- Callers pass `NULL`, `&error_abort`, `&error_fatal`, or storage initialized
  to `NULL`
- Callee must not branch on which destination caller passed
- On success: do not touch `*errp`
- On failure: set new error or propagate existing one
- Each failing path: exactly one disposition (propagate, report, free, abort)
- Do not call `error_setg()` twice on same destination
- Do not call `error_setg()` or `error_propagate()` with non-NULL destination

**Report:** destination-dependent behavior, success paths touching error slot,
calling `error_setg()` with non-NULL destination.

## Return Value Conventions

Prefer ordinary success/failure return + `errp` details. Return tells control
flow; `errp` tells user/caller why.

- `bool + errp`: `true` = success, `false` = failure (preferred for new code)
- Pointer returns: non-NULL = success, `NULL` = failure (when natural)
- Integer returns: document failure value (common: non-negative / negative or
  non-negative / `-errno`)
- If API promises `errp` details: every failure must set/propagate error
- Returning success after setting error: **bug**
- Returning failure without setting `errp` when callers rely on it: **bug**
- `void + errp`: only for callbacks that cannot change return type or
  lifecycle APIs (e.g., QDev `.realize`)
- `unrealize()`: non-failing cleanup, no failure semantics

**Report:** return value doesn't match error state, stale comments describing
wrong convention.

## Creating and Enriching Errors

Create precise error at point knowing reason, add context crossing subsystem
boundaries.

- `error_setg(errp, ...)`: ordinary local failures
- `error_setg_errno(errp, saved_errno, ...)`: failures with errno reason
- `error_setg_file_open(errp, saved_errno, filename)`: file-open failures
- `error_prepend(errp, ...)`: add context (device, node, VMState, backing
  file, migration phase) after helper failed
- `error_append_hint(errp, ...)`: human-facing hints (valid values); not
  substitute for clear message; may not be visible through QMP

Error messages: single human-readable phrase, no trailing newline/punctuation
unless hint requires it. Do not hide actionable object behind internal helper
name.

**Report:** hand-rolled errno text, file-open diagnostics omitting path,
context added without `ERRP_GUARD()`, generic message where failing
object/property/schema member is known.

## Ownership and Local Error Lifetime

`Error *` ownership is move-like. Reporting and propagation consume errors.

- `error_propagate(dst, local_err)`: consumes `local_err`, do not free/reuse
- `error_report_err(err)`: reports and frees `err`, do not also propagate
- `error_free(err)`: only for uncommon case where error handled locally and
  should not be reported/propagated
- Do NOT use `g_autoptr(Error)` - turns common paths into double-free risks
- Each early return must show where local `Error *` went
- If error destroyed and execution continues, clear local pointer or ensure
  later branches bypass reads/propagation

**Report:** leaked local errors, freeing after propagation/reporting,
`g_autoptr(Error)`, cleanup depending on whether caller passed
`NULL`/`&error_abort`/`&error_fatal`/ordinary storage.

## `ERRP_GUARD()` Rules

Makes incoming `errp` safe to inspect or enrich. Without it, `errp` may be
`NULL`, and prepend/hint helpers do not work with `&error_fatal`.

Mechanical rule:
- Use at beginning of function taking `Error **errp` parameter named `errp`
  that dereferences `errp`
- Use before passing `errp` to `error_prepend()`, `error_vprepend()`,
  `error_append_hint()`
- After guard, checking `*errp` after `void + errp` helper is valid
- Not needed when function only passes `errp` downward or calls
  `error_setg(errp, ...)` and returns
- Do not add guard clutter where no dereference, prepend, or hint
- Guard rewrites `NULL` and `&error_fatal` to local storage, propagates on
  exit; deliberately leaves `&error_abort` at creation site for precise abort

**Report:** `foo(..., errp); if (*errp) ...` without guard, guarded conversion
changing ownership behavior, hints/prepends reachable with unguarded
`&error_fatal`.

## `error_abort` / `error_fatal`

Semantic choices, not ordinary sinks for awkward error handling.

- `&error_abort`: error would be internal programming error; reports source,
  aborts
- `&error_fatal`: reports and exits; appropriate for startup/config where
  process cannot continue
- Monitor commands and normal operation: must not `exit()`
- Guest-triggerable translation, device-emulation, reusable helpers: must not
  abort/exit for ordinary input failures
- Do NOT write `error_setg(&error_fatal, ...)` - report explicitly and exit
- Do NOT write `error_setg(&error_abort, ...)` - use assertions for impossible
  conditions, normal `errp` for possible failures

**Report:** using fatal/abort to avoid unwinding, converting reusable helper
into process terminator, hiding expected user error behind abort-only path.

## Diagnostics Quality

Correct error object can still be bad diagnostic. Message must identify what
user/caller can fix.

Diagnostics must include right locator:
- QDev/QOM: rejected property, link, clock, child device, bus, device path
- QAPI/QMP: schema file, source location, member, command, event, rule,
  generated visitor path
- x86/CPU: machine type, CPU model, property, feature bit, accelerator,
  backend object
- Rust wrappers: C-facing operation, enough Rust context to map failing
  `Result` to QEMU object
- Migration: VMState section, device instance, migration phase, blocker
  reason, stream side
- Block: node name, filename, backing file, format driver, permission, graph
  operation

Do NOT report to monitor/stderr and also return `errp`. Presentation may
print; reusable CPU, block, QDev, QAPI, Rust helpers should return structured
errors. Parser/generator diagnostics must include source location; message
changes pinned with golden `tests/qapi-schema/*.err` updates.

## Subsystem Entry Points

### QDev / QOM
- `.realize(DeviceState *dev, Error **errp)`: canonical `void + errp`;
  `qdev_realize()` presents `bool` result
- Validation in realize before guest-visible state escapes
- Realization failure after partial setup: unwind must reverse every side
  effect
- `unrealize()`: non-failing cleanup, tolerate partially initialized state

### QAPI / QMP
- Generated visitors, QAPI helpers: use `bool + errp` unless callback says
  otherwise
- QMP command glue: propagate to monitor layer; command bodies should not
  print and return error
- Parser/generator: use `QAPISourceError`/`QAPISemError`-style locations,
  focused `.err` tests under `tests/qapi-schema/`

### x86 / CPU
- CPU model, feature, property, realize failures: flow through `errp`
- HMP/monitor output only for presentation; reusable helpers should not write
  monitor text/stderr
- Error text: name CPU model, machine type, feature, backend, accelerator

### Rust
- `rust/util/src/error.rs` maps `Result<T>` to C; wrappers consume Rust error
  exactly once when propagating to `Error **`
- `DeviceImpl::REALIZE -> Result<()>`: propagated by C wrapper; no parallel
  status channel, no lost QEMU error object
- Unsafe boundary comments: state why incoming `errp` valid, how ownership
  transfers to C

### Migration
- New VMState hooks: prefer `_errp` variants
- Wrappers: prepend VMState/device/section/phase context with guarded
  `error_prepend()`
- Check comments beside bool-returning hooks; stale `int`/negative-return
  text can make callers handle failures incorrectly

### Block
- Often returns negative errno + `errp`; both channels must agree
- Add node/backing-file/filename/permission/graph-operation context with
  guarded `error_prepend()` when lower layer lacks it
- Do not print from reusable block helpers while also returning `errp`

## Common Bug Patterns

Report when reachable:
- `foo(..., errp); if (*errp) ...` without `ERRP_GUARD()`
- `error_prepend(errp, ...)` or `error_append_hint(errp, ...)` without guard
- `error_setg()` twice on same destination
- `error_propagate(errp, err)` followed by `error_free(err)`
- Returning success after setting error
- Returning failure without setting error when API promises `errp`
- Reporting to monitor/stderr and also returning `errp`
- Using monitor output in reusable CPU/helper paths
- Using `error_setg(&error_fatal, ...)` instead of explicit report/exit
- Using `error_abort` or `error_fatal` for guest-triggerable or normal runtime
  failures
- Using `g_autoptr(Error)`
- Converting `void + errp` to `bool + errp` but leaving stale callers
  inspecting `*errp` without guard
- Adding block/migration context by replacing original error instead of
  prepending

## Quick Checks

- Every changed fallible function: clear return-value contract?
- `errp` last (except varargs)?
- On success: can function leave `*errp` untouched?
- Each failure return: exactly one error set/propagated/reported/freed/consumed?
- `ERRP_GUARD()` before dereference/prepend/hint?
- Errno-based: uses `error_setg_errno()` or `error_setg_file_open()`?
- Fatal/abort: deliberate process-level choices?
- Message names object/property/schema member/node/file/CPU feature/migration
  phase/command?
- Reusable helpers avoid monitor/stderr output?
- QDev realize, QAPI visitor, Rust wrapper, migration, block special cases
  obey common ownership rule?
