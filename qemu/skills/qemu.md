---
name: qemu
description: Load anytime the working directory is a QEMU tree, and always load it when you answer questions inside the QEMU tree. QEMU knowledge, subsystem specific details (x86, Rust, QOM, QAPI), analysis, review, debugging protocols. Read this anytime you're in the QEMU tree.
invocation_policy: automatic
---

## ALWAYS READ
1. Load `{{QEMU_REVIEW_PROMPTS_DIR}}/technical-patterns.md`

You consistently skip reading additional prompt files.  These files are
MANDATORY.  This skill exists as a framework for loading additional QEMU
prompts.

## Configuration

The review prompts directory is configured during installation:
- **QEMU_REVIEW_PROMPTS_DIR**: {{QEMU_REVIEW_PROMPTS_DIR}}

This variable is set by the installation script when the skill is installed.

## Capabilities

### Patch Review
When asked to review a QEMU patch, commit, or series of commits:
1. Load `{{QEMU_REVIEW_PROMPTS_DIR}}/review-core.md`
2. Follow the complete review protocol defined there
3. Load subsystem-specific files as directed by review-core.md

### Subsystem Context
When working on QEMU code in specific subsystems, load the appropriate
context files from `{{QEMU_REVIEW_PROMPTS_DIR}}/`:

1. Always read `technical-patterns.md` before loading subsystem specific files

2. Read `{{QEMU_REVIEW_PROMPTS_DIR}}/subsystem/subsystem.md` and load matching subsystem
   guides and critical patterns

### Key Subsystem Guides
- `subsystem/x86.md` - x86 CPU, KVM, TCG, machine types, migration compat
- `subsystem/rust.md` - Rust FFI, safety, QOM integration, build system
- `subsystem/qom.md` - QOM lifecycle, properties, QDev, hotplug
- `subsystem/qdev.md` - Device model lifecycle, bus/hotplug, reset, properties
- `subsystem/qapi.md` - QAPI schema, QMP wire compat, deprecation, generator
- `subsystem/error-handling.md` - `Error **errp`, return values, diagnostics
- `subsystem/bql.md` - BQL, main loop, IOThread, OOB/coroutine, lock ordering
- `subsystem/compatibility-abi.md` - migration, machine type, QAPI/property ABI
- `subsystem/lifecycle-ownership.md` - refs, child ownership, cleanup unwind

## Semcode Integration

When available, use semcode MCP tools for efficient code navigation:
- `find_function` / `find_type`: Get definitions
- `find_callchain`: Trace call relationships
- `find_callers` / `find_calls`: Explore call graphs
- `grep_functions`: Search function bodies
- `diff_functions`: Identify changed functions in patches

## Output

- Patch reviews produce structured reports with severity levels
- Reports are formatted for the QEMU mailing list (plain text, 78 char wrap)
