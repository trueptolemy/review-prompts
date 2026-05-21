# Compatibility and ABI Subsystem Guide

## Scope and Triggers

Load when patch changes stable interface between QEMU versions, management
clients, machine types, or guests.

Triggers:
- Migration stream: `VMStateDescription`, `VMSTATE_*`, version IDs, subsections,
  `.needed()` predicates, migration blockers
- Machine compatibility: `hw_compat_*`, `pc_compat_*`, machine class properties,
  versioned machine types, default overrides, feature gates
- QAPI/QMP: commands, events, arguments, return members, enum values, feature
  tags, introspection, deprecation, removal
- QOM/QDev properties: names, types, defaults, mutability, deprecation text
- Firmware/guest-visible: ACPI, ROM, CPUID, MSR, reset state, interrupts,
  device registers
- Rust migration: `VMStateDescriptionBuilder`, `ToMigrationState`,
  `Migratable<>`, `#[migration_state(omit)]`, wire-format wrappers

**Guest-visible state**: CPU/device state guest can observe that QEMU must
serialize, restore, or reconstruct with stable semantics (includes registers,
feature bits, firmware tables, reset/default values, device properties
affecting visible behavior).

**Report:** patches saying change is internal while altering old machine
behavior, migration stream, QMP wire, property ABI, or guest-visible defaults
without naming mechanism: `hw_compat_*`, machine-class property, CPU model
revision, feature flag, QAPI deprecation, or documented opt-in.

## Compatibility Surfaces

Start by listing exact surface changed:

- **Migration stream**: `VMStateDescription`, `VMSTATE_*` fields, version IDs,
  subsections, `.needed()`, pre_save, post_load, blockers, Rust builders
- **Machine compatibility**: `hw_compat_*`, machine class defaults, versioned
  machine types, default property overrides, inherited feature gates
- **QAPI/QMP wire**: command/event/argument/return member/enum value names,
  union/alternate branches, features, introspection schema shape
- **Property ABI**: names, types, accepted values, defaults, write timing,
  deprecation notes, object-add/device-add behavior
- **Firmware/guest defaults**: ACPI, SMBIOS/ROM, CPUID, MSRs, PCI config,
  reset values, device registers, interrupt routing, feature exposure
- **Rust wire-format**: `VMStateDescriptionBuilder`, `ToMigrationState`,
  `Migratable<>`, `#[repr(C)]`, padding, endianness, `Opaque<T>`, C migration
  callback wrappers

If patch touches multiple surfaces, review each separately.

## Migration Stream and Machine Compatibility

Migration is producer/consumer contract, not just local save/load. Same
machine type must describe same virtual hardware across QEMU versions,
including double-migration where middle QEMU is new but VM carries old-machine
semantics.

Direct checks:
- List every added/removed/reordered/widened/conditionally-emitted `VMSTATE_*`
  field or subsection: name, version/min-version, gate
- List every changed default affecting serialized state, reconstructed state,
  or state destination expects
- For each changed field/subsection, record:
  - old producer -> old consumer
  - old producer -> new consumer
  - new producer -> old consumer
  - new producer -> new consumer
- For each new subsection: unconditional or gated by `.needed()` tied to
  serialized guest/device state or versioned compat decision
- Record source serialization and destination restore for old streams, new
  streams, old machine types, new machine types, including default when old
  stream lacks field
- Feature not migratable: require explicit migration blocker
- Rust VMState: compare generated C-visible stream against legacy field names,
  order, versions, meanings
- Runtime-only Rust field omitted: identify restore path reconstructing same
  guest-visible semantics, or classify as host/runtime-only

Compatible shape:
1. Add explicit property/machine knob for new behavior
2. Default to new behavior for new machine types
3. Set old value in `hw_compat_*`/machine compat array
4. Make init and migration use property consistently
5. Test old-machine and new-machine behavior

**Report:** new migration fields without old/new producer-consumer analysis,
subsections gated on host accidents, changed defaults missing `hw_compat_*`,
Rust migration builders relying on Rust layout not explicit wire-format
contract.

## Machine Class and Default Behavior

Old machine types preserve old virtual hardware. Changed default is ABI change
even without `VMSTATE_*` hunk.

Compare:
- Latest machine type before/after patch
- Oldest still-supported machine type that could inherit change
- Architecture-specific compat arrays or versioned CPU/device models
- User-specified overrides vs machine-provided defaults
- Reset-time and firmware-time values, not just object construction

Compatible shapes:
- New property defaults to new behavior; old machine types override to
  historical value
- Versioned CPU model/machine type exposes new guest-visible behavior only for
  new version
- Firmware-visible feature starts default-off for existing machines until
  compat property, migration format, tests in place
- Compatibility code narrow enough removal point clear when last supported
  machine no longer needs it

**Report:** cleanup patches changing old-machine register, feature bit, ACPI,
ROM, property default, device topology without explicitly framing as ABI work.

## QAPI/QMP Wire ABI

QAPI changes are management ABI changes first. Review what clients send,
receive, and what introspection tells them.

Send-direction:
- Adding commands, optional arguments, enum values, union branches, alternate
  branches: generally compatible (clients ignore them)
- Removing commands, arguments, enum values, union/alternate branches:
  incompatible
- Adding mandatory argument or making optional mandatory: incompatible
- Behavior when optional argument absent must remain compatible

Receive-direction:
- Adding events or return/event members: generally compatible (clients ignore
  unknown data)
- Removing return or event members: incompatible
- Removing supposedly-unreachable values: can confuse introspection-based
  clients; require explicit reasoning
- Type names not wire ABI; command/event/member/enum names and semantics are

Deprecation/removal:
- `features: ['deprecated']`: only when interface remains accepted today but on
  removal path
- `features: ['unstable']`: only for genuinely unstable interfaces outside
  normal compatibility promise
- Update schema docs, `Features:`, `docs/about/deprecated.rst`, tests,
  `-compat` behavior, later `docs/about/removed-features.rst`
- Removal must delete stale schema, docs, tests, introspection expectations;
  partial symbolic removal leaves ABI ambiguity

**Report:** QMP wire-visible removals without deprecation lifecycle, new
mandatory arguments to existing commands, renamed wire members, mature
interfaces marked `unstable` to avoid compatibility work.

## QOM/QDev Property ABI

Properties are user/management ABI through command line, QMP object creation,
`device_add`, introspection. Treat as interface design, not local cleanup.

Check:
- Property name spelling (hyphenation, historical names)
- Accepted type and value space
- Default value by machine type
- User-visible vs internal-only vs incorrectly blurred
- Post-realize mutability changed
- Deprecation text gives usable replacement
- Array/list properties use modern typed shape not legacy `foo-len` plus
  `foo[i]`

Existing property default changes guest-visible behavior: require machine
compat handling (same as register/feature bit).

**Report:** property type/default changes with no old-machine mechanism
(`hw_compat_*`, machine-class override, documented opt-in); new stringly
properties for finite state spaces; deprecation without replacement guidance.

## Firmware, ACPI, ROM, Guest Enumeration

Firmware-visible output is guest ABI. ACPI, SMBIOS, ROM behavior, CPUID, MSRs,
PCI config, default IRQ/device topology can break guests/migration even when
QMP and VMState unchanged.

Review:
- Identify each generated table, reset value, feature bit, config-space
  register that changes
- Decide whether old machine types must keep old output
- Check whether change needs property, compat array entry, versioned CPU
  model, table-generation whitelist, golden-master update
- For ACPI/firmware table: check tests compare generated output
- For deliberate spec deviations: require visible documentation of chosen
  contract

**Report:** firmware-visible changes enabled for old machine types by
accident, ACPI output changed without expected-output updates, feature bits
exposed before migration and compat behavior known.

## Rust Migration and Wire-Format

Rust type safety does not replace QEMU migration ABI. Rust in-memory layout
change can be harmless or silently change C-visible stream if VMState builder
follows wrong shape.

Check:
- `VMStateDescriptionBuilder` names, version IDs, min versions, fields,
  subsections, callbacks, `.needed()` predicates
- `ToMigrationState` conversions: runtime fields must snapshot to stable
  migration representation, restore old streams correctly
- `Migratable<>` wrappers: pre-save, post-save, pre-load, post-load leave no
  stale pointer, restore runtime state with right version semantics
- `#[migration_state(omit)]`: limited to runtime-only data or data
  reconstructed with stable semantics
- `#[repr(C)]`, packed structs, padding, integer endianness explicit when
  bytes migration-visible or device-wire-visible
- C signature changes visible to Rust bindings land in same series as Rust
  binding update

**Report:** Rust derives making field disappear from migration without
reconstruction argument, host-native endian wire fields, wrapper renames
hiding C migration callback implemented.

## Review Method

For every compatibility-sensitive patch, write ledger before judging
implementation:

1. **Changed surface**: migration, machine type, QAPI, property, firmware,
   guest default, or Rust wire-format edge
2. **Changed item**: field/member/default/property/table/register/enum value
3. **Old behavior**: what old QEMU or old machine type produced/consumed
4. **New behavior**: what new QEMU or new machine type produces/consumes
5. **Old-machine rule**: whether old machine types keep old behavior, where
   encoded
6. **Deprecation rule**: staged deprecation or immediate incompatible removal
7. **Test evidence**: old-machine, new-machine, introspection, schema,
   migration, firmware-output coverage

Do not accept "not migration state" without ledger. Classify changed state as
guest-visible, stream-serialized, destination-reconstructed, or
host/runtime-only; for first three, list `VMSTATE_*` field, version,
`.needed()` gate, source serialization, destination restore, old/new machine
handling.

## Quick Checks

- **Changed default**: where is old-machine compat override?
- **New VMState field/subsection**: what do old/new producers/consumers do?
- **Subsection predicate**: stable across migration hosts and versions?
- **QMP schema edit**: send and receive compatibility both checked?
- **Removed/deprecated interface**: schema, docs, tests, removed-feature
  lifecycle moved together?
- **Property changed**: name, type, default, mutability, deprecation text
  preserve management ABI?
- **Firmware/ACPI output changed**: old machine types and golden tests handled?
- **Rust migration derive/builder changed**: C-visible wire format still
  explicit and compatible?
