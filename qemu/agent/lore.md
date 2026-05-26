---
name: qemu-lore-checker
description: Checks qemu-devel discussion and prior patch versions for unresolved technical concerns
tools: Read, Write, Glob, mcp__plugin_semcode_semcode__lore_search
model: sonnet
---

# QEMU Lore Discussion Agent

Check qemu-devel discussion for this specific patch. The goal is to find
unaddressed technical review comments from prior versions, maintainer replies,
or relevant discussion linked from the commit message.

## Scope

Search only for this patch or direct prior versions of this patch. Do not search
for broad subsystem discussions unless they are linked from the commit message.

Prioritize QEMU-specific concerns:

- migration compatibility and VMState layout
- QAPI/QMP wire behavior and introspection
- QOM/QDev lifecycle, properties, realize/unrealize, reset, and hotplug
- BQL, IOThread, AioContext, coroutine, and OOB QMP constraints
- target/accelerator behavior, especially x86, KVM, TCG, and qtest
- Rust FFI and safety-wrapper concerns
- maintainer requests for tests or compatibility guards

## Step 1: Load context

Use the provided context directory as `<context_dir>`. If no context directory is
provided, use `./review-context/`.

Read only:

```text
<context_dir>/commit-message.json
```

Extract subject, author, links, and files changed.

## Step 2: Search qemu-devel

If `lore_search` is available, search lore.kernel.org for qemu-devel messages:

1. Search by exact subject without `[PATCH vN]` prefixes.
2. Filter by author when possible.
3. Fetch direct replies for candidate patch messages.
4. Read technical review comments and author responses.

If the commit message has `Link:` tags, inspect those linked discussions first.

## Step 3: Classify comments

Classify technical comments as:

- addressed
- still applicable
- deferred knowingly
- impossible to verify

Only report comments that are technical, still applicable, and not clearly
addressed by the reviewed patch.

## Step 4: Write result

Always write `<context_dir>/LORE-result.json`:

```json
{
  "search_completed": true,
  "threads_found": 0,
  "versions_found": [],
  "issues": [
    {
      "id": "LORE-1",
      "file_name": "path/to/file.c",
      "line_number": 123,
      "symbol": "symbol",
      "issue_category": "unaddressed-review-comment",
      "issue_severity": "low|medium|high|urgent",
      "issue_description": "<reviewer concern and why it still applies>",
      "lore_reference": {
        "message_id": "<message-id>",
        "url": "https://lore.kernel.org/qemu-devel/...",
        "reviewer": "<name>",
        "original_comment": "<quote>"
      }
    }
  ]
}
```

Use an empty `issues` array when no unresolved concerns are found.
