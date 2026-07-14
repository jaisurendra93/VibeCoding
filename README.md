# Duplicate Contact Merge Assistant (Salesforce)

A Salesforce tool that automatically detects likely duplicate Contact records using
fuzzy matching (name, email, phone), surfaces them in a review UI, and lets a user
safely merge or dismiss each match — with a full audit trail.

Built using an AI-assisted ("Vibe Coding") workflow with Claude AI in VS Code,
with every piece manually reviewed, tested, and verified against real org data
before being considered done.

## What it does

1. A scheduled batch job scans Contacts nightly, compares them pairwise, and scores
   similarity using a weighted algorithm (name, email, phone).
2. Any pair scoring above a threshold is saved as a "pending match" record.
3. A Lightning Web Component displays pending matches side-by-side, with a
   similarity badge, so a user can review them.
4. The user clicks **Keep Contact A**, **Keep Contact B**, or **Not a Duplicate** —
   the first two trigger a real Salesforce merge (`Database.merge()`), the third
   just dismisses the match without touching any data.

## Architecture

| Component | Type | Purpose |
|---|---|---|
| `FuzzyMatchService` | Apex class | Calculates a 0–100 similarity score between two Contacts using Levenshtein distance (name), normalized email comparison, and country-code-aware phone matching |
| `Duplicate_Match__c` | Custom object | Stores each detected pair, its score, and review status (Pending / Merged / Dismissed) |
| `DuplicateContactFinderBatch` | Batch Apex | Scans Contacts in scoped batches, calls `FuzzyMatchService`, and creates `Duplicate_Match__c` records for matches above threshold |
| `DuplicateContactFinderScheduler` | Schedulable Apex | Runs the batch job automatically once daily |
| `ContactMergeService` | Apex class | Safely wraps `Database.merge()` with existence checks and error handling; also handles dismissals |
| `duplicateReviewList` | LWC | Displays pending matches and lets a user merge or dismiss each one |

## Engineering decisions worth noting

A few real issues were found and fixed during development — not just "it worked the first time":

- **Phone matching originally had a false-positive bug**: `800-555-1234` and
  `555-1234` were scoring as an exact match purely because the shorter number
  was a digit-suffix of the longer one — with no evidence either number was
  actually international. Fixed by requiring an explicit `+` or `00` prefix as
  real evidence of a country code, rather than inferring it from digit-count alone.
- **Name-order swaps** (e.g. "John Smith" vs "Smith John," a common data-entry
  mistake) are checked by comparing both orderings and keeping the higher score.
- **`Database.merge()` re-parents related records to the survivor** rather than
  cascading deletes to anything referencing the removed Contact — confirmed by
  testing a real merge and observing the `Duplicate_Match__c` record survived
  and updated its status correctly, rather than being deleted.
- **Threshold (60) was validated against real org data**, including 21
  pre-existing sample Contacts, not just synthetic test cases — zero false
  positives observed in that run.
- **Known limitation, documented rather than silently ignored**: the `00`
  international-trunk-prefix path in phone matching is detected but not fully
  functional (digit-length comparison still rejects it) — `+`-prefixed numbers
  are the verified, working path.

## Tech stack

Apex (Batch, Schedulable, Service classes), Lightning Web Components, Salesforce
Lightning Design System (SLDS), custom object metadata.

## Test coverage

12 test methods across `FuzzyMatchServiceTest`, `DuplicateContactFinderBatchTest`,
`ContactMergeServiceTest`, and `DuplicateContactFinderSchedulerTest` — covering
happy paths, bulk data (50+ records), duplicate-run idempotency, and deliberate
edge cases (null fields, already-deleted records, false-positive phone collisions).

## Demo

[Add screen recording link here]

## Built with

This project was built using Claude AI (Anthropic) as an AI pair-programmer inside
VS Code via Agentforce Vibes — every generated class was reviewed, tested against
real data, and iterated on before being deployed, including catching and fixing
a false-positive matching bug found through deliberate adversarial testing.
