# Workflow pack: Data and Integration

Status: design, not scheduled; proposed as the third pack
([engine, section 11](workflow_engine.md#11-which-pack-first)). Rewritten
from Matthew's draft of 2026-12-07. Built on the
[workflow engine](workflow_engine.md).

## 1. What it is for

Understanding, designing, building, checking and running the movement of
information between systems -- whether the ends exist already, need
changing, or must be created. Recurring integrations, one-time conversions,
synchronisation, analytical pipelines and API or event exchange are
PROFILES over one lifecycle. Where real systems and data exist, the agent
inspects and profiles them; where they do not, it designs contracts,
examples and test fixtures instead of pretending to discover them.

The centre of it is a **living data-flow graph**: sources,
transformations, destinations, and the control paths that decide when work
runs and what happens when it fails -- carrying what the data means, who
owns it, which source is authoritative, how fields and concepts map, how
quality is measured and how correctness is reconciled. Generated SQL,
gBASIC, schemas and reports stay ordinary files linked to that model.

**Goals:** start from the current situation, including "none of it exists
yet"; model many-to-many flows; keep meaning, ownership, lineage, quality,
privacy and source-of-truth decisions beside the technical mappings; build
a thin end-to-end path early; profile, build, test and reconcile on its own
within limits; careful change management for production data, cutover,
rollback and destructive cleanup; operate recurring flows, and let one-time
conversions close cleanly.

**Not:** replacing source-system administration, schedulers, monitoring or
master-data products; treating a column-to-column mapping as enough when
the meaning differs; one ending for conversions and recurring flows alike;
autonomous production writes without explicit authority, checks and audit.

## 2. The graph

Nodes are endpoints or transformations; edges are data movements, calls,
events or dependencies. It may be sketchy during discovery and sharpens as
evidence comes in.

| Element | Meaning | Examples |
|---|---|---|
| Source | Where information starts | Database, file, API, queue, user entry, sensor, application |
| Transformation | What changes, filters, enriches, validates, routes or aggregates | Mapping, lookup, rule, de-duplication, calculation, format change |
| Destination | Where it is delivered or kept | Application, database, warehouse, API, file, archive, report |
| Control path | What triggers and governs a run | Schedule, event, dependency, retry, approval, timeout, failure route |
| Meaning | What it represents and who owns it | Definitions, owners, source of truth, sensitivity, quality |
| Operation | How it behaves in service | Volume, latency, monitoring, recovery, reconciliation, support |

Not just a diagram: selecting a node or edge reaches its contract,
samples, mappings, rules, files, questions, tests, history and the agent's
current work on it.

**How it is drawn, with what gBASIC has.** The pack generates SVG from the
graph's records and Studio shows it in a `picture` part; nodes and edges
are listed and edited in tables, and an inspector shows the selected one.
Filters (status, environment, sensitivity, owner, profile) and the
current/target overlay change what the SVG draws. Selecting is done in the
tables, since a picture takes no clicks; making the picture itself
clickable would be a gBASIC ask, and is not needed to start.

## 3. Profiles

| Profile | What it adds | Usual ending |
|---|---|---|
| Recurring integration | Schedules or events, retries, idempotency, latency, alerts, support | Deployed and operated |
| One-time conversion | Freeze windows, rehearsals, cutover, rollback, final reconciliation, retiring the old system | Accepted and closed |
| Synchronisation | Direction, conflict resolution, authoritative fields, loops, convergence | Monitored alignment |
| Analytical pipeline | Batch windows, lineage, history loads, aggregates, reproducibility, consumers | Scheduled delivery |
| API or event integration | Contracts, authentication, versions, idempotency, ordering, failure semantics | A published, operated contract |

Profiles change questions, gates, artifacts and the later phases, and may
combine -- a historical conversion followed by a recurring incremental
feed.

## 4. Does each end exist?

For every source, transformation and destination the instance records
whether it exists, needs changing, or must be created, so the process never
demands artifacts that cannot exist yet.

| Situation | Discovery | Design |
|---|---|---|
| Existing to existing | Inspect both ends and the real flow history | Gaps, mappings, compatibility, operational change |
| Existing to new | Profile the source and its real meaning | Design the target's contract, storage and consumers |
| New to existing | Inspect the destination's rules and limits | Design the producer around its contract |
| New to new | Find the people's and the domain's needs | Design both contracts, examples and fixtures |

## 5. The phases

| Phase | Purpose | Outputs | Gate |
|---|---|---|---|
| 1. Discovery | Current and desired reality | Inventory, current flow, people, constraints | Baseline accepted |
| 2. Flow design | Target shape and behaviour | Target graph, contracts, owners, controls | Target approved |
| 3. Profiling and gaps | Measure real data, or design examples | Profiles, quality findings, gaps, fixtures | Gaps addressed or accepted |
| 4. Mapping and rules | Translate meaning and structure | Mappings, rules, exceptions, conflict policy | Rules approved |
| 5. Thin slice | One representative path end to end | A working slice, tests, reconciliation | Slice accepted |
| 6. Expansion | Full coverage and operational behaviour | The whole flow, security, performance, recovery | Candidate ready |
| 7. Validation | Prove completeness and correctness | Evidence, exceptions, business acceptance | Accepted |
| 8a. Cutover | Carry out a conversion safely | Rehearsal, cutover, rollback, closure report | Conversion accepted |
| 8b. Operation | Run a recurring flow reliably | Schedule, monitoring, runbook, support | Stable service |

- **Discovery** answers: what exists now, what must exist after, what
  moves between them and what it means, and what constrains it. Endpoints,
  people, schemas, interfaces, schedules, credentials, samples, documents,
  owners, downstream consumers, current failures and history, where they
  can be had. It may reveal hidden consumers or undocumented
  transformations that change the profile.
- **Flow design** sets endpoint boundaries, contracts, transformations,
  triggers, frequency, latency, volume, authoritative sources, direction,
  security zones and owners. New parts get proposed contracts and examples;
  existing ones get proposed changes linked to the evidence.
- **Profiling and gaps.** On real data: nulls, duplicates, bad formats,
  distributions, value sets, referential integrity, drift, volume patterns,
  and where documentation and behaviour disagree. Without data: examples,
  edge cases, contract tests and fixtures. Every finding links to a node,
  edge, mapping, rule or risk.
- **Mapping and rules** maps CONCEPTS, not only columns: transformations,
  defaults, lookups, code translations, units, validation, privacy
  handling, rejection, conflict policy, effective dates and open business
  questions.
- **Thin slice** is this pack's scarecrow: one path from source through
  transformation to destination, with enough real data and behaviour to
  expose wrong assumptions early. Built, run, inspected, repaired and
  reconciled before review.
- **Expansion** adds the remaining entities, fields, branches, consumers,
  edge cases, volume, security, restart behaviour, concurrency,
  idempotency, monitoring, alerting and performance, in increments with
  their own definitions of done.
- **Validation** proves technical correctness and business completeness:
  counts, control totals, balances, relationships, hashes, distributions,
  samples, classified exceptions, contract tests, performance, restart
  tests, acceptance. Differences are explained, not just reported.
- **Cutover** (conversions): rehearsals, timings, freeze rules, final
  extraction, backups, rollback conditions, communications, checkpoints,
  exception handling, sign-off, retirement -- under explicit change
  management.
- **Operation** (recurring): triggers, credentials, monitoring, alert
  routing, retry and replay, rejection handling, runbooks, service
  expectations, owners. Tickets and alerts are events (engine, section 9)
  that can propose corrective iterations.

## 6. What Studio already has for it

- **The data view** (`studio_data`): large delimited and fixed-width files
  read a window at a time, problems found in one pass, edits as an overlay,
  find over the whole file. That is profiling's first tool and the
  fixed-width layout guesser.
- **`.sql` documents** with stable sections, runs against SQLite,
  PostgreSQL, ODBC and G-SQL, and results under each statement.
- **The schema browser**: tables, columns, keys and defaults, and the exact
  question asked.
- **Credentials** kept out of project files (the secret store,
  environment variables), never written into generated programs.

## 7. The tab

The graph (current and target), the lifecycle, the endpoint and
transformation inspector, the mapping and rule editor, profiles and
quality findings, reconciliation and exceptions, agent activity and Needs
You, and the instance's authority and workers.

## 8. Authority and production

| Activity | Default | Typical gate |
|---|---|---|
| Discovery and read-only inspection | Delegated where access is allowed | Access to sensitive sources |
| Profiling and analysis | Delegated in approved environments | Production extracts or personal data |
| Mapping and code generation | Delegated, assumptions recorded | Business rules and contracts |
| Non-production runs | Delegated within limits | Thin-slice acceptance |
| Production reads | By policy, audited | Change or access approval where required |
| Production writes, cutover, clean-up | Approval required | Checklist, evidence, rollback, an agreed window |
| Monitoring and safe retry | Act and report within limits | Escalation when limits or invariants break |

A production-affecting action carries a change record: scope, systems and
data affected, evidence, dependencies, plan, checks, rollback, approvals,
schedule, outcome and review. Settings can make this stricter, never
weaker.

## 9. Workers

Deterministic tools for schema extraction, profiling, checksums, counts,
tests and scheduled runs; agents for discovery, semantic mapping, rule
analysis, building, diagnosis, classifying exceptions and documents; an
independent review or a stronger model for risky mappings, unclear rules,
cutover plans and unexplained differences. Credentials stay the person's,
scoped, encrypted and apart from workflow content.

## 10. Documents

Rendered from the graph's records: an overview; current and target
architecture; the data and interface specification; the source-to-target
mapping; the quality and gap assessment; the validation and reconciliation
plan and report; the cutover, rollback or deployment plan; the operations
runbook; change, acceptance and closure records.

## 11. Version one

**In:** instances from conversation with the profile inferred; the graph
with its four kinds of element; all phases with the profile's ending;
endpoint, mapping, rule, question, assumption, risk, test and artifact
records; basic database, file, API and scheduled endpoints; per-instance
authority and workers; production approval gates, audit, restart recovery;
a complete thin-slice and reconciliation demonstration.

**Later:** vendor connector catalogues; lineage harvested across unrelated
platforms; automatic production cutover; master-data management;
multi-organisation execution.

## 12. Acceptance scenarios

- **Existing to existing.** Studio finds a source database, a job, a
  target table and downstream reports; profiles the real data; finds
  undocumented values; updates the mappings; builds a thin slice; checks
  counts and totals; produces a change record and a deployment gate.
- **Existing to new.** Studio profiles the source, helps define the new
  target's contract, maps representatively, rehearses, classifies the
  reconciliation differences, plans cutover and rollback, and waits for
  production approval.
- **New to new.** Nothing exists. Studio develops both contracts, example
  payloads, edge cases, contract tests and a thin implementation -- and
  never claims to have profiled data that does not exist.
- **A recurring failure.** A monitored flow exceeds its retry or
  reconciliation threshold. The instance records the evidence, links the
  alert or ticket, proposes a correction, holds unsafe replay, and resumes
  after an authorised fix.

## 13. Open

- The smallest endpoint and contract schema shared by databases, files,
  APIs, queues and applications.
- Mappings for nested, repeating, temporal and event structures, without
  becoming tied to tables.
- The first database, file, API, scheduler and messaging endpoints.
- How much profiling may run on production automatically, and how samples
  are redacted or kept.
- How a conversion's closure and a recurring flow's operation appear in one
  lifecycle tab.

## 14. Order of work

1. Graph, endpoint, edge, contract, mapping, rule and evidence records on
   the engine.
2. The graph tab -- SVG, tables, inspector -- edited by hand.
3. Read-only discovery for one database source and one file destination.
4. Profiling (through the data view), mapping, and deterministic
   reconciliation.
5. The thin-slice demonstration.
6. Conversion rehearsal and production change control.
7. Scheduling, monitoring, retries, and alerts or tickets routed in.
