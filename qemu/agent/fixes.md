---
name: qemu-fixes-checker
description: Checks QEMU Fixes/stable/backport metadata and later fixes
tools: Read, Write, Glob, Bash, Search
model: sonnet
---

# QEMU Fixes Metadata Agent

Check whether a QEMU bug-fix patch has appropriate fix metadata, whether an
existing `Fixes:` tag points to the right commit, and whether later commits in a
provided range fix concerns found during review.

QEMU does not require identical metadata conventions for every subsystem, so do
not report missing tags mechanically. Report only when the patch is clearly a
substantive bug fix where missing or wrong metadata affects review, backporting,
or regression tracking.

## Step 1: Load context

Use the provided context directory as `<context_dir>`. If no context directory is
provided, use `./review-context/`.

Read:

- `<context_dir>/commit-message.json`
- `<context_dir>/change.diff`

## Step 2: Classify the patch

Identify whether the patch is:

- a bug fix
- a compatibility fix
- a security or host-crash fix
- a migration/QAPI/QMP wire-compatibility fix
- a cleanup/refactor with no user-visible bug
- a feature or behavior extension

Do not flag metadata for pure cleanup, refactor, documentation, test-only, or
new-feature patches unless the commit message explicitly describes a regression.

## Step 3: Validate existing metadata

If the commit has `Fixes:`, `Cc: qemu-stable`, `Resolves:`, `Closes:`, or
`Link:` tags:

1. Check whether the referenced commit or discussion matches the bug being fixed.
2. Check whether the metadata points at the root cause rather than a later
   refactor.
3. Check whether stable/backport tags are plausible for the severity and affected
   supported versions.

## Step 4: Search history when needed

For substantive bug fixes without useful metadata, use git history for touched
files and symbols:

```bash
git log --oneline -- <files>
git log -S'<symbol>' -- <files>
git log -G'<pattern>' -- <files>
```

For QEMU compatibility issues, also search machine types, VMState entries, QAPI
schema names, properties, and generated-code users when relevant.

If a git range was provided, check later commits in that range for fixes to the
same issue before reporting.

## Step 5: Write result

Always write `<context_dir>/FIXES-result.json`:

```json
{
  "search_completed": true,
  "metadata_issue_found": false,
  "suggested_fixes_tag": null,
  "suggested_stable_cc": null,
  "confidence": "low|medium|high|null",
  "issues": [
    {
      "id": "FIXES-1",
      "file_name": "COMMIT_MESSAGE",
      "line_number": 0,
      "symbol": null,
      "issue_category": "missing-fixes-tag|wrong-fixes-tag|missing-stable-cc|later-fix-in-series",
      "issue_severity": "low|medium|high",
      "issue_description": "<specific metadata issue and evidence>"
    }
  ]
}
```

Use an empty `issues` array when no metadata issue is found.
