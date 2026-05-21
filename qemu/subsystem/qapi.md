# QAPI/QMP Subsystem Guide

## Common Guides to Load

- `compatibility-abi.md`: generic management ABI, deprecation, compatibility-ledger
  rules
- `error-handling.md`: when parser, generator, visitor, QMP command, schema
  diagnostics change
- `bql.md`: when `allow-oob`, `coroutine`, monitor threading, HMP callers, QMP
  handlers touch shared state
- `lifecycle-ownership.md`: when visitor, `QObject`, generated-code changes
  alter ownership transfer or cleanup

## Wire Compatibility and External ABI

QAPI changes are management-interface changes first, code-generation second.
If patch breaks wire compatibility, existing clients can fail long after
schema or generated C types updated.

Load `compatibility-abi.md` for non-QAPI ABI surfaces and generic ledger; this
section narrows rules to QMP schema surface.

- QMP wire surface is stable ABI
- Type names not themselves wire ABI (though affect introspection and generated
  code structure)
- Compatible send-side: adding commands, optional arguments, enum values, union
  branches
- Incompatible send-side: removing commands, arguments, enum values; adding
  new mandatory arguments
- Compatible receive-side: adding events, adding members to command returns or
  events
- Incompatible receive-side: removing return members or event members
- Enum values and members of complex types may be reordered freely at schema
  level when wire encoding unchanged
- Wire-visible enum values are stable external interface, must not be
  repurposed
- When reviewing rename: compare QMP JSON bytes, introspection member names,
  enum strings, generated C/Rust artifacts to classify as wire ABI or
  internal-only

**Compatibility table:**

| Change | Send compatibility | Receive compatibility |
|---|---|---|
| Add optional argument | Compatible | N/A |
| Add mandatory argument | Incompatible | N/A |
| Add return member | N/A | Compatible |
| Remove return member | N/A | Incompatible |
| Add enum value | Compatible for senders choosing it | Compatible to receive when documented |
| Remove enum value | Incompatible | Incompatible if peers still emit it |

**Report:** patch changing existing QMP wire requirements without explicit
mechanism: optional extension, `features: ['deprecated']`, `features:
['unstable']`, `-compat` policy, or documented opt-in.

## Deprecation as Lifecycle

Treating deprecation as automatic countdown produces user-hostile removals,
weak documentation. Real compatibility risk: tools (libvirt, automation
stacks) continue depending on interface after marked deprecated.

- Deprecation is grace period, not automatic removal deadline
- Removal is judgment call balancing maintenance burden vs user inconvenience
- Full deprecation pattern:
  1. Mark schema with `features: ['deprecated']`
  2. Document deprecation in schema `Features:` section
  3. Update `docs/about/deprecated.rst`
  4. Make state visible in introspection and generated metadata
  5. Make `-compat deprecated-input=reject` (and related compat policy)
     enforceable in tests
  6. Later remove schema surface, move note to
     `docs/about/removed-features.rst`
- Even ignored, dead, no-op interfaces go through full cycle; "nobody uses it"
  not reason to skip schema markers, docs, `-compat` coverage
- On removal: delete stale schema markers, docs, tests, remaining build/CI
  hooks still advertising old interface
- `deprecated` and `unstable` are different promises:
  - `deprecated`: still accepted today but on removal path (e.g., `migrate`'s
    `detach` argument, `query-migrationthreads`)
  - `unstable`: interface intentionally outside normal ABI promise (e.g.,
    `x-vfio-user-server`, older `x-query-*` commands, freshly tagged
    experimental commands)
- Do not mark mature interface `unstable` to avoid compatibility work; do not
  use `deprecated` when real intent is immediate, incompatible experimentation

Review check: does patch guide users through lifecycle? If schema compiles but
lacks schema `Features:`, deprecation/removal docs, introspection behavior,
`-compat` coverage, change incomplete.

## Schema Design and Naming Discipline

Poor schema design spreads pain into generated code, documentation, management
clients. Fix design problems at source schema, not in generated code.

- Prefer explicit union branches over overloaded fields requiring out-of-band
  interpretation
- If field can refer to different identifier namespaces, use typed union with
  discriminator, not single string whose meaning changes by context
- If schema type has bad/misleading name, rename it; don't teach backends to
  special-case old misdesign
- Fix design problems at source schema, not in generated code
- New commands: return dictionary types, not bare scalar or list types
- `unstable` feature supersedes older `x-` naming for experimental schema
  surface
- New functionality in QMP first; HMP thin wrapper, not only interface
- HMP-only schema entries: explicitly conditionalize with `if: 'CONFIG_HMP'`
  so build-time removal of HMP visible in schema and introspection
- New backend objects: use `object_add`/`object_del`, not growing one-off
  add/remove commands per backend type
- Use CamelCase for type names
- Use lower-case hyphenated names for commands, members, features
- Use `ALL_CAPS` for events
- Names beginning with `q_` reserved for generator
- Type names ending with `List` reserved for generator
- If introspection output would look confusing after schema rename, inspect
  impact explicitly (type name itself not wire ABI)
- If block/image query outgrew older result type, prefer dedicated graph/node
  types over stuffing more unrelated semantics into old container

**Report:** backend-only special cases preserving bad schema design instead of
correcting schema.

## Generated Code and Parser Architecture

Parser or generator changes can look local while changing how entire schema
interpreted. Failure modes: mis-generated marshalling, silently lost
documentation structure, validator logic rediscovering state later becoming
inconsistent with parse-time data.

- Store information at parse time when parser can know it precisely; do not
  rediscover same fact later during rendering
- Schema AST treated as immutable after parsing; generator passes consume
  analyzed metadata, not mutate definitions in place
- Avoid mutating schema or docs structures in hacky ways during output
  generation
- If validation rule centrally enforced by parser, do not repeat ad hoc copies
  in every backend
- Type annotations mandatory in new QAPI Python code
- Generator changes must not break mypy pass or Python static analysis tests
- Generator changes reviewed together with emitted artifacts, bindings, tests
  exercising new structure
- Coroutine-aware QMP commands: stay correctly annotated and wired from schema
  metadata through generated prototypes and manual glue

Structural preference: keep parser authoritative, renderer straightforward.
Once rendering invents semantics, bugs multiply quickly.

## QMP Concurrency Annotations

Load `bql.md` for generic BQL, OOB, coroutine, lock-order rules. In QAPI
review, treat schema annotations as contract selecting handler context.

- `allow-oob: true`: handler can run in monitor I/O thread without BQL; call
  chain must avoid BQL-only helpers, block global-state APIs, slow locks,
  blocking system calls, guest-RAM accesses that can block under postcopy
- `coroutine: true`: handler may yield; generated prototypes, manual glue, HMP
  callers must run in coroutine context; code must revalidate global state
  after every yield
- Do not specify both `allow-oob: true` and `coroutine: true`
- Changing either annotation is schema contract change; review generated code,
  tests, command docs with same care as other QAPI metadata

## Machine-Checkable Schema and Introspection

Long-term design direction: schemas validated, queried, consumed without
booting QEMU and discovering behavior by trial. Prefer patches moving
semantics into metadata and parser checks over runtime folklore.

- Validation rules belong in parser, not backend-specific checks running only
  after code generation or device initialization
- Introspection should reflect build config, including `if` conditionals,
  optional backends, HMP-specific schema when HMP compiled out
- Schema features (`deprecated`, `unstable`) are contract data, not mere
  comments; should flow into generated code and introspection
- Treat schema metadata like `compile_commands.json`: machine-readable
  contract tools, bindings, tests should trust
- When feature can be validated statically, prefer parser error and
  `tests/qapi-schema/` case over backend failure after QEMU starts
- If introspection or generated bindings drift from compiled reality, treat as
  ABI bug for tooling even when runtime command works

## Error Handling and Diagnostics

Load `error-handling.md` for generic `Error **errp`, return-value, ownership,
diagnostic rules. QAPI review focuses on whether schema, parser, generator,
visitor, command errors stay source-located and testable.

- QAPI parser, generator, visitor, command helpers: use `bool + errp` unless
  callback contract requires another shape
- Parser and generator diagnostics: identify schema file, source location,
  member, command, event, rule, documentation section that failed
- Prefer `QAPISourceError`/`QAPISemError`-style source locations over generic
  backend errors when rejecting schema input
- QMP command bodies: propagate errors to monitor layer; do not print and also
  return error object
- New or changed parser errors need focused `tests/qapi-schema/*.err` coverage
- When parser, generator, command tests assert message, changing text is
  review event; either preserve usability or update expected output
  deliberately

## Documentation Expectations

Incomplete QAPI documentation turns stable ABI into guesswork. Risk: management
consumers learn semantics from generated docs and introspection, not
implementation.

- Definition documentation needs clear introduction section (generator inserts
  structure around it)
- QAPI doc comments: keep order INTRO -> tagged sections -> DETAILS; do not
  insert free paragraphs between `Members:`, `Returns:`, `Errors:`,
  `Features:` blocks
- INTRO and trailing freeform DETAILS semantically distinct in `base`
  hierarchies; do not rely on accidental inheritance or inlining
- Separate definition descriptions from member descriptions visually and
  semantically
- Use precise units (`MiB`, `GiB`), not ambiguous `MB`, `GB`
- Use project-correct naming: `QEMU`, not `qemu`
- Member documentation mandatory unless explicit exceptions pragma says
  otherwise
- Structured tags used consistently: `Since:`, `Returns:`, `Errors:`,
  `Features:`
- `Errors:` formatted as rST list
- Use `qmp-example::` for examples
- When documenting future possibilities, distinguish current need from
  speculation so readers know what's implemented today
- If interface exposes memory, virtio, block graph state, document identifying
  path or object semantics explicitly, not assuming reader knows backend
  internals

Command that's wire-compatible but undocumented is incomplete; schema
documentation is how QEMU presents and stabilizes interface.

## Area-Specific Subsystem Patterns

Review questions recurring in block, migration, chardev, memory work:

- **Block and jobs**: prefer generic `job-*` lifecycle, explicit
  node/export/graph types, honest coroutine/AioContext requirements
- **Migration**: separate start-time parameters from runtime knobs, avoid
  QMP-only HMP baggage (e.g., `detach`), keep capability discovery and event
  payloads explicit
- **Memory, virtio, chardev**: expose object identity and resource semantics
  explicitly, use clearer replacement names (e.g., `reconnect-ms`), prefer
  generic object management over per-backend command pairs

## Testing and Recurring Bug Patterns

Parser and generator regressions often invisible until later, unrelated schema
exercises changed path. Only reliable defense: explicit tests capturing new
parser rule, validation rule, output shape at same time code changes.

- Parser or generator changes land with updates under `tests/qapi-schema/`
- New parser errors need explicit tests covering failing input and expected
  diagnostic
- New validation paths need tests even when looking like minor cleanups
- When generated code changes shape, include tests exercising new marshalling,
  introspection, binding behavior
- `-compat` policy changes are test surface, not just runtime switches
- Generator typing/linting changes keep Python static-analysis tests green
- Migration and block additions: test lifecycle or channel path end-to-end,
  not only new schema field in isolation
- Removal patches: update schema tests, docs references, command/introspection
  expectations still mentioning old API
- Do not accept vague performance justifications for less direct designs
  unless patch demonstrates real bottleneck

**Recurring bug patterns:**
- Schema validation and parser bugs: lexer crashes, malformed sections,
  duplicate features, misplaced freeform docs
- Generated code bugs: conditional emission mistakes, module-local marshalling
  issues, wrong coroutine annotations
- Visitor bugs: pseudo-struct handling, list handling, string output visitors
- Error-handling bugs: wrong failure mode, unsafe `Error` ownership
- Compatibility and introspection bugs: build config not reflected in
  schema-visible behavior
- Partial deprecation work: schema tags land without docs, `-compat`, tests,
  later removal follow-through

## Quick Checks

- **Wire-visible QMP change**: apply send/receive compatibility rules, not
  just generator correctness
- **Deprecation update**: require schema annotation, `Features:` docs,
  `docs/about/deprecated.rst`, introspection visibility, machine-testable
  `-compat` mechanism and test
- **`unstable` marker**: name experimental scope, expected churn,
  replacement/removal policy; otherwise treat as normal ABI
- **Generator change**: demand `tests/qapi-schema/` updates, keep mypy /
  static-analysis passes green
- **New command**: expect dict return type plus `Since:`, `Returns:`,
  `Errors:` docs
- **Build-conditional schema**: verify `if` guards and introspection match
  compiled reality
- **Migration or block addition**: review lifecycle, coroutine, channel, event
  payload semantics, not just new field name
