# Rust Subsystem Guide

## Common Guides to Load

- `error-handling.md`: generic `Error **errp` contracts
- `bql.md`: BQL lock ordering, main-loop context, shared-state rules
- `compatibility-abi.md`: migration, wire format, guest-visible ABI rules
- `lifecycle-ownership.md`: ownership tracing

## Crate Topology and Subsystem Boundaries

Rust tree no longer revolves around one giant bindings crate. Since September
2025 reorganization (`d58fcd05ffc6`), each Rust crate maps cleanly onto one C
subsystem.

- Review current subsystem crates: `rust/qom/`, `rust/hw/core/`,
  `rust/system/`, `rust/migration/`, `rust/util/`, `rust/bql/`,
  `rust/chardev/`, `rust/common/`
- Key anchor files: `rust/qom/src/qom.rs`, `rust/hw/core/src/qdev.rs`,
  `rust/system/src/sysbus.rs`, `rust/bql/src/cell.rs`,
  `rust/common/src/opaque.rs`
- If helper belongs to several subsystems, keep in narrow shared crate
  (`bql`, `common`, `util`), not recreating monolithic API layer
- Procedural macros live in `rust/qemu-macros/`
- Cargo dependency edges should mirror Meson layering and underlying C
  subsystem structure
- Review crate placement as architecture, not cosmetics; misplaced wrapper
  often hides wrong ownership or lock boundary

Mental model: `qom` owns object-model glue, `hw/core` owns QDev-facing APIs,
`system` owns SysBus and system-device plumbing, `migration` owns wire-visible
state helpers, `bql` owns BQL-aware cells, `common` owns low-level
cross-cutting wrappers.

## FFI Boundaries and Wrapper Layers

Rust device code fragile when raw C bindings leak across FFI boundary.
Ownership, aliasing, lifetime assumptions from C become hard to audit; small
bindgen change can silently invalidate multiple call sites.

- Wrap C APIs before exposing to device or subsystem code
- Avoid direct `bindings` use outside low-level boundary layer
- Model C ownership and refcount transfer explicitly with types:  `Owned<T>`,
  `from_raw`, `into_raw`
- Use `Opaque<T>` at aliasing boundaries so bindgen-generated storage doesn't
  pretend to follow ordinary Rust aliasing rules
- Bindings simply mirroring C ABI should stay private to lowest layer that can
  state safety invariant precisely
- QAPI bindings: use native Rust data types, not C ABI layout structs; convert
  through `QObject` and `serde`, not teaching upper layers about generated C
  representation
- Keep public `QObject` API minimal; most data flow through typed conversions,
  not open-coded object walks
- Use `addr_of!()` and raw pointers instead of manufacturing references to
  `extern` statics or C-owned storage
- Safe wrapper should describe ownership transfer in type signature, not
  comment callers can forget

**Boundary invariants:**
- Low-level FFI code owns representation details
- Mid-level wrappers own safety contracts and ownership transfer
- Device code mostly sees Rust-native APIs, not generated C names

## Error Handling at FFI Boundaries

Load `error-handling.md` for generic QEMU error ownership, return-value,
diagnostic rules. In Rust changes, review wrapper boundary mapping Rust
failure into C conventions.

- `rust/util/src/error.rs`: anchor for mapping Rust `Result<T>` and error
  values to C `Error **errp` conventions
- Rust wrapper must consume each Rust error exactly once when propagating into
  `Error **`; no second status channel, no lost QEMU error object
- `DeviceImpl::REALIZE -> Result<()>`: reported by C wrapper; device code
  returns Rust error, wrapper sets/propagates `errp`
- FFI callbacks accepting `Error **errp` need `SAFETY:` text explaining why
  incoming pointer valid for call, how ownership transfers back to C
- Reusable Rust helpers: return errors to caller, not print from wrapper and
  also return error object

## Safety Documentation and Aliasing Rules

Unsafe Rust without explicit invariants quickly unreviewable. Actual failure
mode: undefined behavior surviving testing, especially once callbacks,
refcounted QOM objects, cross-language data structures create overlapping
mutable access compiler cannot see.

- Every `unsafe` trait, function, impl, block needs `SAFETY:` or `INVARIANT:`
  explanation stating ownership, aliasing, lifetime, BQL/mutex assumptions
- Prefer `unsafe trait` over `unsafe fn` when safety obligation is property of
  implementers, not each call site
- Overlapping `&mut` across callbacks is undefined behavior; use interior
  mutability, not casting or borrowing tricks
- Remove helper APIs manufacturing `&mut` from raw C or QOM provenance unless
  API holds exclusive owner, BQL-checked cell borrow, or another named
  exclusivity guard
- If wrapper sound only because C won't reenter callback or will hold BQL, say
  so in `SAFETY:` comment
- Prefer compile-time guarantees, builder validation, trait-state splits over
  comments merely asking callers to "be careful"
- If arithmetic, decode, layout helpers are correctness-critical, encode
  constraint in helper type or assertion, not duplicating ad hoc integer
  manipulations

## BQL, Interior Mutability, Lock Ordering

Generic BQL model, waits, OOB/coroutine constraints, lock-order rules:
see `bql.md`. Rust-specific focus: do wrapper types make BQL invariant
statically checkable rather than comment-level?

- QOM-facing Rust objects: use `&self`, not `&mut self`; keep mutation behind
  `BqlCell` or `BqlRefCell`
- Prefer `BqlCell` or `BqlRefCell` over ad hoc interior-mutable wrappers
  re-explaining same BQL invariant locally; treat as replacement for manual
  BQL tracking, not optional polish
- `Opaque<T>` useful for raw C storage, but doesn't replace BQL validation;
  use tighter primitive when invariant is "BQL must be held"
- If device also introduces Rust mutex, audit BQL -> device-mutex and
  device-mutex -> BQL paths for AB-BA deadlocks
- Every `unsafe impl Send` or `unsafe impl Sync` must state ownership,
  aliasing, lifetime, synchronization invariant: BQL, AioContext
  serialization, device-local lock, atomics, or immutable shared data

## QOM Integration and Object Construction

Rust QOM integration breaks subtly when object lifecycle mapped onto ordinary
Rust construction patterns. Usual bug: writing fields before parent object
initialized, or performing side effects during `instance_init` that should
wait until realization.

- `instance_init` for field initialization only
- `instance_post_init` where MMIO regions, IRQ wiring, other setup depending
  on fully initialized object should happen
- Use `ParentInit`, `MaybeUninit`, equivalent staged construction so parent
  and child fields initialized in defined order
- Start with leaf classes when adding Rust-defined QOM types; inheritance and
  virtual method layering easier after basic object pattern stable
- Trait hierarchy should carry object model: `ObjectType` for type identity,
  `ObjectImpl` for lifecycle hooks, `DeviceImpl` for device-specific behavior
- Rust-defined QOM classes generally use wrapper struct containing superclass
  representation plus Rust-owned inner state
- Keep private Rust state separate in `BqlRefCell<Inner>`, not mixing every
  field into C-visible wrapper struct
- Type-safe upcast and downcast support through `IsA<>`, cast traits,
  `qom_isa!()`, not raw pointer arithmetic
- Properties currently expressed through manual registration or current
  derive-macro machinery

**Construction invariants:**
- Parent layout must stay at offset zero for prefix-cast helpers
- Initialization order must not assume fully realized device state
- Mutable Rust state should remain separate from C-facing header so aliasing
  rules stay local and reviewable

## Naming, Docs, Generated API Surface

Rust wrappers succeed when feel native without severing connection to QEMU's
established C and QAPI naming. Reviewers care whether wrapper, trait,
generated binding still obviously tied to underlying QEMU concept.

- Keep public Rust names close to underlying C or QAPI concept when reducing
  ambiguity for reviewers cross-checking both sides
- In `*Methods` traits, keep class prefix when unqualified method name would
  collide elsewhere in inheritance hierarchy
- When method name unique in visible hierarchy, shorter name usually fine
- Wrapper methods returning pointer-like handles: use `///` comments spelling
  out semantic lifetime: how long value valid, what actions invalidate it
- Organize exports so Rust modules line up with subsystem ownership and
  corresponding C header and subsystem owner, not flattening everything into
  one convenience prelude
- New proc macros or derives need design justification beyond syntax sugar;
  should remove real ambiguity or encode real invariant
- QAPI-generated Rust names: use raw identifiers for reserved words, not
  inventing unrelated spelling changes
- Prefer `serde`-driven conversions and typed QAPI structs over ad hoc JSON or
  `QObject` field walking in subsystem code

## Migration, Wire-Format Compatibility, Compile-Time Guarantees

Migration bugs especially dangerous because Rust type system can make
in-memory layout change look harmless even when wire format must remain
byte-for-byte compatible with existing C machinery.

Load `compatibility-abi.md` for producer/consumer and old-machine ABI method;
keep Rust-specific checks on generated or wrapped C-visible stream.

- Use `VMStateDescriptionBuilder`, `ToMigrationState`, `Migratable<>` when
  accurately encoding migration contract
- Prefer builder patterns and typed helper layers rejecting incomplete state
  early over partially initialized migration descriptors assembled by hand
- Preserve C migration wire format where compatibility requires it
- Mark runtime-only fields with `#[migration_state(omit)]`
- Do not assume derived migration description sufficient; many device states
  still need hand-written `VMState` description
- If Rust wrapper reorders fields for ergonomic reasons, compare exported
  migration field names, order, versions, `.needed()` gates, restore callbacks
  against C-visible legacy stream
- C signature changes visible to Rust bindings: update in same series or
  interface drifts immediately
- Prefer compile-time legality for CPU-feature, device-state, descriptor
  combinations when type, enum, const assertion can rule out impossible cases
  before runtime
- Translation, decode, arithmetic helpers: preserve exact operand ordering and
  decoding intent
- For `#[repr(C)]` or `#[repr(C, packed)]` structs with explicit padding or
  externally fixed size, add compile-time size assertions
- For on-disk or migration-visible integers, keep endianness explicit, not
  relying on host-native interpretation

## Build System and Ecosystem Alignment

Rust subsystem diverging too far from normal Rust tooling becomes hard to
build, audit, reproduce. Each QEMU-specific deviation increases cost of every
dependency update, clippy change, CI fix.

- Stay close to ordinary Rust workflows (Cargo workspaces, standard dependency
  resolution)
- Pin dependency resolution with `--locked`, keep MSRV expectations explicit
  (current: preserve compatibility with Rust 1.83.0)
- Clippy configuration should also respect declared MSRV
- Use `c_str!()`-style compatibility helpers, not newer language features when
  newer syntax exceeds MSRV
- If MSRV workaround temporary, use established comment pattern: `// TODO Use
  X when MSRV is updated to at least Y.Z`
- Keep `Cargo.toml` dependency relationships aligned with `meson.build`
- Update `Cargo.lock` only after verifying corrected dependency graph builds
  cleanly
- Meson-side Rust options gated carefully when depending on newer Meson
  behavior
- Keep Rust optional until platform and toolchain coverage truly broad enough
  for mandatory use
- Use standard `rustfmt` output, keep lint suppressions narrow and justified
- Rust memory-region APIs should require explicit endianness

## Design Evolution and Reviewer Context

Current Rust APIs only make sense if reviewers remember how quickly subsystem
evolved.

- Early monolithic approach gave way to subsystem crates so each Rust layer
  maps to one C subsystem
- Ownership helpers evolved toward explicit `Owned<T>` transfer patterns at
  FFI boundary
- Manual BQL bookkeeping gave way to `BqlCell` and `BqlRefCell` for common
  BQL-guarded interior mutability
- Trait design moved toward `ObjectType`, `ObjectImpl`, `DeviceImpl` layering
  so object identity, lifecycle hooks, device behavior stay separated
- Project still follows "leaf classes first" principle: establish sound simple
  device before growing inheritance depth or complex virtual layering
- MSRV now explicitly enforced at Rust 1.83.0

## Testing Strategy and Bug Patterns

Rust safety claims not backed by targeted tests often collapse at first
callback-heavy refactor.

- Add both proc-macro unit tests and higher-level integration tests when
  change affects macros, generated code, public wrapper ergonomics
- Prefer single dedicated Rust integration-test crate over many tiny test
  binaries with duplicated harness code
- Use MIRI when validating aliasing, provenance, undefined behavior concerns
  normal execution may not expose
- Test safe wrappers at API they present, not only at underlying raw binding
  they call
- When adding new unsafe abstraction, include at least one test that would
  fail if documented invariant violated
- Keep Rust trace coverage aligned with C side when subsystem already has
  established trace vocabulary
- Compile-time assertions are part of test strategy for fixed-layout or
  size-sensitive Rust wrappers

**Common bug patterns:**
- Raw bindings escaping low-level layer
- `&mut self` on QOM objects that can be reentered through callbacks
- Missing `SAFETY:` comments hiding soundness assumptions
- New dependencies quietly exceeding MSRV or breaking `--locked` builds
- Migration derives omitting required compatibility shims
- Stale prompt text still assuming pre-split crate layout or obsolete design
  assumptions

## Quick Checks

- **Wrapper API changed**: confirm ownership flows through `Owned<T>`,
  `from_raw`, `into_raw`, or another explicit transfer type
- **QOM object changed**: prefer `&self` plus `BqlCell`/`BqlRefCell`; keep
  `instance_init` side-effect free
- **Crate path cited**: make sure path points into current subsystem crates
- **New `unsafe` code**: require `SAFETY:` or `INVARIANT:` text for ownership,
  aliasing, lifetime, BQL/mutex assumptions
- **Migration or wire-visible state changed**: verify compatibility with C
  contract, not just Rust-side correctness
- **Async or polling helper added**: document coroutine/BQL requirements,
  justify any blocking behavior
- **Generated API renamed**: check C/QAPI correspondence and hierarchy
  prefixes still obvious
- **New dependency or syntax**: confirm Rust 1.83.0 and `--locked` still work
