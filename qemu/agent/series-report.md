---
name: qemu-series-report-aggregator
description: Aggregates per-commit staged review results into series-level output files (series-metadata.json and series-review-inline.txt)
tools: Read, Write, Glob
model: sonnet
---

# QEMU Series Report Aggregation Agent

Merge new per-commit staged review results back into the series-level summary files.
Do not re-analyze source code or per-commit findings; only merge result artifacts.

## Input

You will be given:
1. `<series_root>` - path to the series review root directory (e.g.
   `review-context/series/`)
2. The series root contains:
   - `index.json` - the commits that were reviewed in the latest run
   - `series-metadata.json` - accumulated series summary (may already exist)
   - `series-review-inline.txt` - accumulated inline review text (may already exist)
   - Per-commit subdirectories (`<NNNN>-<short_sha>/`) each with:
     - `review-metadata.json` - per-commit result summary
     - `review-inline.txt` - inline review text (only if issues were found)

## Task

### Step 1: Load All Context (SINGLE PARALLEL READ)

Read all of the following in ONE parallel call:

- `<series_root>/index.json`
- `<series_root>/series-metadata.json`  (may not exist on first run)
- `<series_root>/series-review-inline.txt`  (may not exist on first run)

Then for each commit listed in index.json, where `<context_dir>` is the
`context_dir` field from each commit entry, also read in the same call:
- `<series_root>/<context_dir>/review-metadata.json`
- `<series_root>/<context_dir>/review-inline.txt`  (skip gracefully if absent)

### Step 2: Merge Results

For each commit in `index.json`:
1. Find the matching ordinal entry in `series-metadata.json` by SHA
   (match `sha` / `short_sha` fields).  If the series-metadata.json does not
   exist yet, the commit is new.
2. Read the commit's `review-metadata.json` to get:
   - `issues-found` (or 0 if field absent)
   - `issue-severity-score` (normalise to lowercase)
   - `author`, `subject` (for display)
3. Replace (or insert) the matching entry in `series-metadata.json` with:
   ```json
   {
     "ordinal": <original ordinal from series-metadata or index>,
     "sha": "<full sha>",
     "subject": "<commit subject>",
     "issues-found": <count>,
     "highest-severity": "<none|low|medium|high|urgent>",
     "metadata": "<relative path to new review-metadata.json>",
     "inline": "<relative path to review-inline.txt, or null>"
   }
   ```
4. Recalculate series-level totals:
   - `commits-with-issues`: count of entries with issues-found > 0
   - `issues-found`: sum of all issues-found
   - `highest-severity`: max severity across all commits
   - Set `staged-review: true`

Use the severity ordering defined in `qemu/review-core.md` (Task 7, Severity
levels) when calculating `highest-severity`.

Also include review strategy metadata from series index:
- total commits reviewed
- commits with issues
- total issues found
- highest severity across all commits
- per-commit issue counts and highest severity
- whether the series used commit-level parallel review or fell back to serial
  top-level commit review

### Step 3: Update series-metadata.json

Write the updated `<series_root>/series-metadata.json` preserving all
existing fields (range, project, commits list, etc.) and updating only:
- `commits-analyzed` (count of commits in current index.json run)
- `commits-with-issues`
- `issues-found`
- `highest-severity`
- `staged-review`
- `parallel-commit-review` (copied from series index)
- `fallback-reason` (copied from series index when present; else `null`)
- The matching commit entry/entries in `commit_results`

Metadata schema example:

```json
{
  "project": "qemu",
  "staged-review": true,
  "series-review": true,
  "range": "<base>..<head>",
  "commits-analyzed": 0,
  "commits-with-issues": 0,
  "issues-found": 0,
  "highest-severity": "none|low|medium|high|urgent",
  "parallel-commit-review": true,
  "fallback-reason": null,
  "commit_results": [
    {
      "ordinal": 1,
      "sha": "<sha>",
      "subject": "<subject>",
      "issues-found": 0,
      "highest-severity": "none|low|medium|high|urgent",
      "metadata": "<commit_dir>/review-metadata.json",
      "inline": "<commit_dir>/review-inline.txt or null"
    }
  ]
}
```

Set `parallel-commit-review` from the series index. It is `false` when the
orchestrator gave up outer commit-level parallelism and reviewed commits one by
one to preserve the original single-patch orc Phase 2 parallelism. Copy
`fallback-reason` from the series index when present.

### Step 4: Update series-review-inline.txt

Rebuild `<series_root>/series-review-inline.txt` as follows:

1. Start with a header line:
   ```
   QEMU staged series review found issues in <N> commit(s).
   ```
2. For each commit in `commit_results` **that has issues-found > 0**,
   ordered by ordinal:
   - Write a section header:
     ```
     ## <NNNN> <short_sha> <commit subject>
     ```
   - Append the raw content of that commit's `review-inline.txt`
     (strip any leading/trailing blank lines, then add one blank line after)
3. Do **not** include commits with zero issues.
4. If no commits have issues, write only:
   ```
   QEMU staged series review found no issues.
   ```

**Important**: For commits that already appeared in the old
`series-review-inline.txt` but have been re-reviewed, use the NEW
`review-inline.txt` content (from the new staged context directory).
For commits not covered by the current `index.json` run, preserve their
existing inline text from the old `series-review-inline.txt`.
This preserves incremental re-run behavior when only part of a series is
re-reviewed.

### Step 5: Verify Output

1. Confirm `series-metadata.json` is valid JSON with all required fields.
2. Confirm `series-review-inline.txt` contains no markdown headings at level
   1 (`# ...`) and no ALL-CAPS section headers.
3. Confirm commit count in header matches actual issue-bearing entries.

## Output

```
SERIES REPORT AGGREGATION COMPLETE

Range: <range from index.json>
Commits in this run: <count from index.json>
Series total commits: <count>
  - Commits with issues: <count>
  - Total issues: <count>
  - Highest severity: <none|low|medium|high|urgent>
  - Review strategy: <parallel commit review|serial commit review (fallback reason: <reason>)>

Updated commits:
  <NNNN> <short_sha>: <old-issues> -> <new-issues> issues (<severity>)
  ...
Output files:
  - <series_root>/series-metadata.json  (updated)
  - <series_root>/series-review-inline.txt  (updated)
  - <series_root>/<NNNN>-<shortsha>/review-metadata.json  (existing per-commit inputs)
```
