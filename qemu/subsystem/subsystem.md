# QEMU Subsystem Guide Trigger Table

This file is the single source of truth for guide trigger matching.
Use it to decide which common and subsystem guides must be loaded.
It is the authoritative reference for both Subsystem path triggers and Common
guide triggers (API/symbol-based triggers).

When analyzing a patch, scan the changed files, changed identifiers, schema
entries, properties, and docs against the triggers below. Load **all** matching
subsystem and common guides before beginning detailed analysis. If more than one
trigger matches, treat the patch as cross-subsystem work and keep every relevant
guide open while reviewing lifecycle, compatibility, locking, and guest-visible
behavior.

## Path resolution

Guide paths in this file are relative to `qemu/subsystem/`, the directory
containing this guide. For example, `qdev.md` means
`qemu/subsystem/qdev.md`; references elsewhere to `subsystem/qdev.md` name the
same guide. Trigger file patterns are QEMU source-tree paths relative to the
QEMU source root.

## Subsystem path trigger rules

| File Pattern | Guide File | Priority |
|---|---|---|
| `target/i386/**` | `x86.md` | High |
| `hw/i386/**` | `x86.md` | High |
| `include/hw/i386/**` | `x86.md` | High |
| `hw/intc/ioapic*` | `x86.md` | Medium |
| `hw/intc/apic*` | `x86.md` | Medium |
| `hw/i386/intel_iommu*` | `x86.md` | High |
| `hw/i386/amd_iommu*` | `x86.md` | High |
| `rust/**` | `rust.md` | High |
| `scripts/rust/**` | `rust.md` | High |
| `qom/**` | `qom.md` | High |
| `include/qom/**` | `qom.md` | High |
| `hw/core/qdev*` | `qdev.md` | High |
| `hw/core/bus*` | `qdev.md` | High |
| `hw/core/sysbus*` | `qdev.md` | High |
| `hw/core/reset*` | `qdev.md` | High |
| `hw/core/clock*` | `qdev.md` | Medium |
| `hw/core/gpio*` | `qdev.md` | Medium |
| `hw/core/hotplug*` | `qdev.md` | High |
| `include/hw/qdev*` | `qdev.md` | High |
| `include/hw/core/qdev*` | `qdev.md` | High |
| `include/hw/core/bus*` | `qdev.md` | Medium |
| `include/hw/core/sysbus*` | `qdev.md` | Medium |
| `include/hw/core/reset*` | `qdev.md` | Medium |
| `qapi/**` | `qapi.md` | High |
| `scripts/qapi/**` | `qapi.md` | High |
| `include/qapi/**` | `qapi.md` | High |
| `docs/devel/qapi*` | `qapi.md` | Medium |
| `include/qapi/error.h` | `qapi.md` | Medium |
| `migration/**` | `compatibility-abi.md`, `qom.md` | Medium |
| `hw/core/machine*` | `x86.md` | Medium |

## Common guide trigger rules

Common guides are cross-cutting overlays. Load every matching common guide in
addition to every matching subsystem guide; a common guide never replaces QOM,
QDev, QAPI, x86, Rust, or any other local subsystem guide.

| Trigger | Guide File | Priority |
|---|---|---|
| `bql_lock`, `bql_unlock`, `bql_locked`, `BQL_LOCK_GUARD`, `qemu_cond_wait_bql` | `bql.md` | High |
| `qemu_in_main_thread`, `GLOBAL_STATE_CODE`, `IO_CODE`, `IO_OR_GS_CODE` | `bql.md` | High |
| `IOThread`, `AioContext`, `AIO_WAIT_WHILE`, `allow-oob`, `coroutine`, `qemu_coroutine_yield` | `bql.md` | High |
| `replay_mutex_lock`, `resettable_*`, reset paths with thread-context or lock-order changes | `bql.md` | Medium |
| `BqlCell`, `BqlRefCell`, `bql::cell` | `bql.md` | High |
| `include/qemu/main-loop.h`, `docs/devel/multiple-iothreads.rst` | `bql.md` | High |
| `Error **errp`, `ERRP_GUARD`, `error_setg`, `error_setg_errno`, `error_setg_file_open` | `error-handling.md` | High |
| `error_propagate`, `error_prepend`, `error_append_hint`, `error_abort`, `error_fatal` | `error-handling.md` | High |
| `include/qapi/error.h`, `util/error.c` | `error-handling.md` | High |
| `VMSTATE`, `VMStateDescription`, `vmstate_*`, `.needed` | `compatibility-abi.md` | High |
| `hw_compat_*`, machine type defaults | `compatibility-abi.md` | High |
| QAPI command/event/member/enum changes, `features: ['deprecated']`, `unstable` | `compatibility-abi.md` | High |
| `docs/about/deprecated.rst`, `docs/about/removed-features.rst`, `removed-features.rst` | `compatibility-abi.md` | High |
| property default/type/name changes | `compatibility-abi.md` | High |
| ACPI/firmware-visible table changes | `compatibility-abi.md` | High |
| allocation/free ownership changes | `lifecycle-ownership.md` | High |
| `object_ref`, `object_unref`, `object_property_add_child`, `object_unparent` | `lifecycle-ownership.md` | High |
| `realize`, `unrealize`, `instance_finalize` | `lifecycle-ownership.md` | High |
| `g_autofree`, `g_autoptr`, `g_steal_pointer` | `lifecycle-ownership.md` | High |
| Rust `Owned<T>`, `Opaque<T>`, `from_raw`, `into_raw` | `lifecycle-ownership.md` | High |

## Cross-cutting triggers

- Always load all matching common guides plus all matching subsystem guides.
  Common guides do not replace subsystem guides; they add review rules for
  locking, error handling, ABI compatibility, and ownership.
- If BQL, IOThread, AioContext, coroutine, OOB QMP, replay, reset locking, or
  Rust BQL-cell triggers appear -> load `bql.md` along with the relevant
  subsystem guide.
- If `Error **errp`, `ERRP_GUARD`, `error_setg*()`, `error_propagate*()`,
  diagnostics, or error unwind changes appear -> load `error-handling.md` along
  with the relevant subsystem guide.
- If migration state, `VMState*`, `vmstate_*`, `.needed`, `hw_compat_*`,
  machine defaults, QAPI wire shape, QOM/QDev property ABI, deprecation, removal,
  ACPI, or firmware-visible behavior changes appear -> load
  `compatibility-abi.md` along with the relevant subsystem guide.
- If allocation/free, reference ownership, QOM child ownership, realize,
  unrealize, finalize, GLib auto-cleanup, Rust raw-pointer conversion, or error
  unwind after side effects changes appear -> load `lifecycle-ownership.md` along
  with the relevant subsystem guide.
- If patch changes `OBJECT_DECLARE_*` or `OBJECT_DEFINE_*` macros -> load
  `qom.md`.
- If patch changes `Resettable` or `device_cold_reset` -> load `qdev.md`.
- If patch touches `device_class_set_props` or property arrays -> load
  `qdev.md`; also load `compatibility-abi.md` when property names, types,
  defaults, or user-visible behavior change.

## Priority guidance

- **High**: load the guide immediately and use it as a primary correctness
  reference.
- **Medium**: load when the patch changes behavior, lifecycle, migration,
  locking, or management-visible interfaces in the matched area.
- When in doubt, prefer loading an extra guide over missing a relevant one.
