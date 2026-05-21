# QDev Subsystem Guide

## Common Guides to Load

- `lifecycle-ownership.md`: generic allocation, reference, child ownership,
  cleanup-order, error-unwind tracing
- `error-handling.md`: when realize callbacks, child realization, property
  setters, helper signatures change `Error **errp` behavior
- `compatibility-abi.md`: when device properties, defaults, hotplug
  visibility, migration state, guest-visible device behavior changes
- `bql.md`: when reset, hotplug, realize/unrealize, GPIO, clock, device
  callbacks touch BQL-protected state or move across main-loop, vCPU,
  IOThread, coroutine, OOB monitor contexts

## Device Lifecycle and Two-Stage Creation

QDev is device-model layer on QOM; most bugs in transition from inert object
to live device. Review starts with creation path: which phase allocates state,
consumes configuration, makes device observable.

- Use modern two-stage: `qdev_new()` to allocate, property/link setters to
  configure, then `qdev_realize()` or `sysbus_realize()` to make live
- Creator only needs temporary construction reference: prefer
  `qdev_realize_and_unref()` or `sysbus_realize_and_unref()` so ownership
  transfers cleanly to QOM tree or bus topology
- Treat `qdev_create()`, `qdev_try_create()`, `qdev_init_nofail()` as
  eliminated APIs; new code should not revive one-shot construction
- `instance_init` for local field setup, embedded children, default object
  shape; must not depend on machine config, guest topology, anything that can
  legitimately fail
- Never call `qdev_get_machine()` from `instance_init()`; introspection paths
  (`-device foo,help`) can instantiate device before machine fully constructed
- If child creation depends on user config or machine topology, that's
  realize-time responsibility even when aesthetically nicer in `instance_init`
- Initialize memory regions, RAM blocks, VMState registrations, other global
  state only in `realize()`, never in `instance_init()`
- Device code should include `include/hw/core/qdev.h`; don't route new code
  through old `include/hw/qdev-core.h`

**Creation patterns:**

| Situation | Preferred pattern |
|---|---|
| Board creates ordinary child | `dev = qdev_new(TYPE_FOO)` then `qdev_realize_and_unref(dev, bus, errp)` |
| Board creates SysBus device | `dev = qdev_new(TYPE_FOO)` then `sysbus_realize_and_unref(SYS_BUS_DEVICE(dev), errp)` |
| Device realizes embedded child | `qdev_realize(DEVICE(&s->child), bus, errp)` |
| Device realizes heap child | `qdev_realize_and_unref(child, bus, errp)` |

**Lifecycle references:**
- Canonical helpers: `qdev_new()`, `qdev_realize()`,
  `qdev_realize_and_unref()`, `qdev_unrealize()`, `sysbus_realize()`,
  `sysbus_realize_and_unref()`
- `device_introspect-test`: high-signal regression check for init-time side
  effects and accidental machine dependencies
- If patch moves logic from `realize()` back to `instance_init()`, ask whether
  change still works for introspection and failed construction

**Report:** new code reintroducing `qdev_create()` patterns, invoking
`qdev_get_machine()` in init, mutating global state before realize.

## Realize and Unrealize Contracts

Realize callback where configuration becomes hardware. Generic ownership
tracing, partial-setup unwind ledger, `unrealize()` non-failing cleanup,
`finalize()` tolerating never-realized objects: see `lifecycle-ownership.md`.
Error contract and ERRP_GUARD(): see `error-handling.md`. QDev-specific focus
here is device-observable side effects and callback shape.

- Validate all user-visible config in `realize()`, fail there with
  `Error **errp` instead of truncating, defaulting silently, deferring check
  into register access
- Realize-time side effects: memory-region init, IRQ/GPIO endpoint setup,
  child realization, clock validation, registration changing global QEMU state
- If realize helper can fail after partial setup, list each side effect and
  matching unwind: MMIO, IRQ/GPIO, child objects, refs, notifiers, callbacks,
  migration blockers, global registrations
- `unrealize()` now non-failing: use `void (*unrealize)(DeviceState *dev)`
  style cleanup, do not add `Error **errp` back
- Old `SysBusDeviceClass.init` path gone; new SysBus devices use ordinary
  direct realize
- Error messages from realize failures: identify rejected property, link,
  clock, topology assumption, not just generic failure string

**Failure-path invariants:**
- Failed `realize()` must not leave guest-visible wiring
- Successful `unrealize()` must tolerate partially-initialized substate from
  earlier failed realize or conditional feature setup

**Report:** realize callbacks deferring validation into runtime data paths,
unrealize callbacks that can fail or assume all-or-nothing setup.

## Reset Framework (Resettable)

QDev reset review no longer about whether device filled in `DeviceClass.reset`.
Current contract is `Resettable` interface with ordered phases, making reset
sequencing explicit.

If reset touches BQL-protected state or moves into worker/coroutine/OOB/IOThread,
load `bql.md`, require main-loop handoff or named lock/context for each shared
state access.

- New reset: use `Resettable` interface and `ResettableClass.phases.enter`,
  `.hold`, `.exit` hooks
- `enter` for quiescing activity, propagating reset intent; `hold` for keeping
  state pinned in reset; `exit` for releasing device into runnable post-reset
  state
- Invoke reset through `device_cold_reset()`, `bus_cold_reset()`, not removed
  wrappers (`qdev_reset_all()`, `qbus_reset_all()`)
- Treat `device_class_set_legacy_reset()` as bridge for code not yet
  converted, not preferred shape for new devices
- Reset ordering: follow actual device relationships, not accidents of qtree
  placement or whichever hierarchy carried callback first
- Several derived devices share same reset behavior: move handler to common
  base class, not duplicating per-type assignments
- Legacy `device_legacy_reset()` wrappers gone; new review looks for direct
  `Resettable` participation
- Device only resetting correctly via inherited SysBus-specific topology is
  modelling smell; reset requirement should be explicit

**Reset review cues:**
- Does reset path separate quiesce, hold, release, or one callback trying to
  do everything?
- Would hotplugged and cold-plugged instances follow same reset contract?
- Does parent reset propagation match intended hardware composition?

**Report:** new `DeviceClass.reset` additions, revived reset-all helpers,
reset ordering depending on incidental qtree topology.

## Device Properties and Configuration

Property APIs are management ABI; QDev spent years removing ad hoc property
shapes that looked convenient but scaled badly across introspection, QAPI,
migration, compatibility. Treat property definitions as interface design, not
local plumbing.

Load `compatibility-abi.md` for generic property ABI checks; keep QDev
property shape, class installation, realize-time validation rules here.

- Device properties generally write-once before realize; if mutable after
  realize, require explicit whitelist-style justification
- Use `device_class_set_props()` with counted property arrays for new property
  tables; do not add `DEFINE_PROP_END_OF_LIST` sentinels back
- Prefer QAPI-typed helpers, enums, list-valued properties over free-form
  strings or open-coded `foo-len` plus `foo[i]` array interfaces
- Use `qdev_prop_set_array()` for array-valued config, not reintroducing
  manual counted-array plumbing in board code
- Property models finite hardware state space: make type carry restriction,
  not parsing arbitrary text later in `realize()`
- Deprecated properties: use `const char *deprecation_note` with actionable
  replacement message, not bare boolean saying "deprecated"
- Deprecation warnings on user-facing property-setting path, not every
  internal helper call touching property
- Required configuration fails explicitly in realize, not silently constructing
  non-functional device
- Property arrays and other allocated property-backed state freed on device
  release and failed realize paths

**Configuration review cues:**
- Property name stable management ABI (hyphenation, type)?
- Device rejects bad config before side effects escape?
- Management tooling knows what to do from deprecation text alone?

**Report:** boolean-only deprecation flags, revived `DEFINE_PROP_END_OF_LIST`,
open-coded list emulation, accidental post-realize mutability.

## Bus Hierarchy and SysBusDevice

Buses not just attachment points; encode ownership, reset/hotplug
reachability, which parts are reusable devices vs board-level integration. Bus
topology should tell truth about modeled hardware.

- `BusState`, `BusClass` reflect actual attachment/ownership, not whatever
  location easiest for constructor
- Treat `/machine/unattached` as smell for long-lived devices; if device has
  bus or named owner, wire into that structure explicitly
- `SysBusDevice` for board-connected devices; not generic IP block base class
  when device really belongs behind another bus model
- Reusable internal blocks: usually plain QOM/QDev children below
  board-facing wrapper, not stand-alone SysBus devices
- Board code: creates SysBus devices, configures, realizes, then performs
  external wiring (`sysbus_mmio_map()`, `sysbus_connect_irq()`)
- Device code: initializes `MemoryRegion`s, GPIO/IRQ endpoints in `realize()`;
  board code then maps and connects
- `qbus_is_hotpluggable()`: part of policy surface for whether device can
  appear on given bus; do not scatter equivalent logic elsewhere
- Topology change making reset ordering or unplug ownership harder to reason
  about: treat as design regression even if device still boots

**Topology questions:**
- Who owns device: bus, parent device, board object?
- If device disappears, which object responsible for unwiring?
- Does chosen bus type communicate reusable IP vs board integration?

**Report:** generic IP blocks turned into SysBus devices, devices left under
`/machine/unattached`, board/device responsibilities mixed.

## Hotplug Lifecycle

Hotplug correctness depends on policy, wiring, object lifetime lining up.
Patch successfully inserting device but cannot cleanly expose, unplug,
finalize is broken hotplug patch.

If hotplug/unplug touches BQL-protected state or moves to OOB/worker/coroutine/vCPU/IOThread,
load `bql.md`.

- Centralize policy: `qdev_hotplug_allowed()`, `qdev_hotunplug_allowed()`,
  `qbus_is_hotpluggable()` agree on decision, not each bus inventing partial
  check
- `hotplug_handler_plug()`: post-realize exposure step; wires already-realized
  device into machine's externally visible hotplug model
- Hot-unplug two-step: first unplug/unwire handler runs, then external caller
  performs `qdev_unrealize()`
- Do not collapse plug, wire, reset into one fuzzy callback; each stage has
  different error handling and observability requirements
- CPU hotplug and special cases obey same broad rule: do not expose device to
  guest until policy and wiring steps completed
- Keep PCI, ACPI, virtio, CPU, board-specific hotplug mechanisms separate
  enough reviewers can reason about which layer owns each decision
- Tests for hotplugged devices: cover full removal semantics, including
  `DEVICE_DELETED` emission where that event is observable API
- Hidden references in plug/unplug paths are lifecycle bugs; can suppress
  finalization, make removal appear nondeterministic

**Observable lifecycle cues:**
- Can patch explain who performs unplug, who performs unrealize, in what order?
- Would leaked reference block `DEVICE_DELETED` or other completion signals?
- Is hotplug policy now easier to audit from core helpers?

**Report:** hotplug policy duplicated across files, unplug code calling
unrealize in wrong order, tests exercising insertion without removal and
`DEVICE_DELETED` behavior.

## Clock and GPIO Framework

Clock and GPIO wiring part of device model, not optional board glue. Common
failure: treat like anonymous callbacks instead of named endpoints with
lifecycle rules and ownership implications.

- Define clock/GPIO endpoints as part of device state so lifetime follows
  device, not heap allocation hidden in board code
- Required clock inputs connected before `realize()` completes; if device
  cannot operate without clock, realize should reject config
- Board code or hotplug wiring can connect external outputs after successful
  realize, but device must expose endpoints in standard qdev shape
- Prefer embedded IRQ/GPIO state plus `qemu_init_irq_child()` over
  `qemu_allocate_irqs()` for device-owned interrupt lines
- Use named GPIO lines when device exposes multiple semantically distinct
  signals; names easier to audit than positional conventions
- Use qdev and sysbus wiring helpers (`qdev_get_gpio_in()`,
  `sysbus_connect_irq()`) instead of open-coded callback arrays
- If device supports unplug, GPIO/clock teardown path as explicit as setup;
  disconnect helpers belong in public APIs when lifecycle needs them
- Alternate frontends (Rust bindings): preserve same clock lifecycle rules as
  C qdev layer, not inventing second model

**Framework invariants:**
- Endpoint ownership visible from device struct
- Setup and teardown symmetric for hotplug-capable devices
- Wiring helpers make line meaning obvious to reviewers

**Report:** device IRQs allocated with `qemu_allocate_irqs()`, unnamed
multi-line GPIO interfaces, realize-time clock requirements enforced only by
later runtime asserts.

## Common Anti-Patterns

Most QDev cleanups not style churn; remove whole families of mistakes. When
patch revives one of these shapes, assume old bug class returning.

- `qdev_create()` + `qdev_init_nofail()` -> `qdev_new()` + `qdev_realize()` /
  `qdev_realize_and_unref()`
- `unrealize(dev, Error **errp)` -> non-failing `qdev_unrealize(dev)` and plain
  cleanup callback
- `DeviceClass.reset`, `qdev_reset_all()` -> `Resettable` phases plus
  `device_cold_reset()` / `bus_cold_reset()`
- `DEFINE_PROP_END_OF_LIST` sentinel tables -> `device_class_set_props()` with
  counted arrays
- `SysBusDeviceClass.init` or init-time global side effects -> direct realize
  path with unwindable errors
- Scattered hotplug checks -> centralized `qdev_hotplug_allowed()` /
  `qdev_hotunplug_allowed()` helpers
- `qemu_allocate_irqs()` for device-owned lines -> embedded IRQ/GPIO state and
  qdev wiring helpers
- Boolean-only property deprecation flags -> user-facing
  `const char *deprecation_note` messages
- Machine-dependent child creation in `instance_init()` -> realize-time
  creation when config available

## Quick Checks

- **New device creation**: uses `qdev_new()`, separate realize step
- **Init change**: side-effect free, does not touch machine state
- **Realize change**: validates input before wiring, unwinds fully on failure
- **Unrealize change**: non-failing, symmetric, teardown-safe
- **Reset change**: uses `Resettable` phases or documented legacy bridge
- **Property table**: counted arrays via `device_class_set_props()`, no
  sentinel
- **New array/enum property**: typed helper or QAPI shape, not ad hoc text
- **SysBus use**: really board-facing, not generic reusable IP block
- **Hotplug change**: central policy helpers own decision
- **GPIO/clock change**: endpoint lifetime tied to device, wired through qdev
  helpers
