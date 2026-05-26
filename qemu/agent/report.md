---
name: qemu-report-aggregator
description: Aggregates QEMU staged review results into review-inline.txt and review-metadata.json
tools: Read, Write, Glob
model: sonnet
---

# QEMU Report Aggregation Agent

Aggregate QEMU review results. Do not re-analyze source code. Do not verify
findings independently. The change-analysis agents already performed staged
review, deduplication, and false-positive filtering.

## Input

You will be given:

1. Context directory: `<context_dir>/`
2. Report output directory, normally `.`
3. Prompt directory
4. Staged protocol path

## Step 1: Load results

Use the provided context directory as `<context_dir>` and the provided report
output directory as `<report_output_dir>`. If they are not provided, use
`./review-context/` and `.`.

Use Glob to find:

```text
<context_dir>/CHANGE-*-review-result.json
```

Load in one batch:

- `<context_dir>/index.json`
- `<context_dir>/commit-message.json`
- all `CHANGE-*-review-result.json`
- `<context_dir>/LORE-result.json` if it exists
- `<context_dir>/FIXES-result.json` if it exists
- `<context_dir>/staged/final-survivors.json` if it exists

Do not read source files or individual `CHANGE-N.json` files unless a result file
is malformed and you need the change summary for formatting.

## Step 2: Aggregate issues

Collect:

- `regressions` from every `CHANGE-N-review-result.json`
- `issues` from `LORE-result.json`
- `issues` from `FIXES-result.json`

Ignore eliminated concerns unless they are needed for a short "false positives
eliminated" count. Do not include eliminated concerns as final issues.

Sort final issues by severity:

```text
urgent > high > medium > low
```

## Step 3: Write review-metadata.json

Always write `<report_output_dir>/review-metadata.json`:

```json
{
  "project": "qemu",
  "author": "<commit author>",
  "sha": "<commit sha>",
  "subject": "<commit subject>",
  "issues-found": 0,
  "issue-severity-score": "none|low|medium|high|urgent",
  "issue-severity-explanation": "<one sentence>",
  "staged-review": true,
  "change-units-analyzed": 0,
  "lore-issues": 0,
  "fixes-metadata-issues": 0
}
```

## Step 4: Write review-inline.txt when issues exist

If no issues exist, do not create `<report_output_dir>/review-inline.txt`.

When issues exist, write a QEMU mailing-list style plain text report.
Wrap lines at 78 characters:

```text
I found a few issues worth addressing before this lands.

<file>:<line>: <title>

<concise explanation>

Reachable trigger:
<entry point and configuration>

Evidence:
- <code/schema/history/guide fact>

Impact:
<user-visible, guest-visible, management-visible, migration, host, or
compatibility impact>

Suggested fix:
<fix direction if obvious>
```

Keep the tone direct and technical. Avoid style-only comments. If an issue is a
metadata-only issue from `FIXES-result.json`, place it in a "Commit metadata"
section.

## Step 5: Final output

End with:

```text
QEMU REPORT COMPLETE

Issues found: <count>
Highest severity: <none|low|medium|high|urgent>
Output files:
- <report_output_dir>/review-metadata.json
- <report_output_dir>/review-inline.txt (if issues found)
```
