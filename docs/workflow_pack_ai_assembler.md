# Workflow pack: AI Assembler

Status: design, not scheduled; proposed as the fourth pack
([engine, section 11](workflow_engine.md#11-which-pack-first)). Rewritten
from Matthew's draft of 2026-12-08. Built on the
[workflow engine](workflow_engine.md).

## 1. Direction

AI Assembler is Studio's AI-engineering pack, and the gBASIC successor to
the Python [AI Assembler](https://github.com/Solifugus/ai-assembler). It
helps engineers build, evaluate, release and operate AI systems: open an
existing project, capture a baseline, test a change, investigate failures,
record a release decision. A mentor is available throughout, but **every
engineering operation works from Studio without a conversation**.

The five stages and their executable checks come from the original
[curriculum](https://github.com/Solifugus/ai-assembler/blob/master/curriculum/stages.yaml).
In Studio the stages organise work that recurs, and gates apply to
decisions -- declaring a baseline ready, promoting a candidate -- each
naming the evidence it needs.

## 2. Who owns what

The engine owns instance state, workers, authority, approvals, audit and
migration. This pack supplies the stages, records, scaffolds, evaluators,
gates and the tab. **The AI application being built owns its own runtime.**
Studio reaches it through a gBASIC adapter, an existing command with a
structured result, or a service endpoint; Compare Runs reads the same
record shapes from each.

**Starting or adopting.** A new instance can create a minimal service and
test scaffold. An existing project registers its repository or endpoint,
working directory, test commands, evaluation datasets and trace sources.
Existing results can satisfy a gate when their provenance and configuration
match what the gate requires. Any stage can be revisited as the system
changes.

**The tab** shows the stages, the current baseline, recent runs and pending
decisions. Compare Runs opens a case-by-case comparison; plans, datasets,
traces and source open beside it. The mentor can explain a selected gate,
run or trace and suggest what to look at next.

## 3. Stages

| Stage | Work | Evidence carried forward |
|---|---|---|
| Foundation | Define the task, users, input and output contracts and target environment; run a minimal service; create representative cases | Runnable entry point, contracts, smoke test, labelled examples |
| Model consumption | Configure local or hosted providers; validate outputs, handle invalid responses, record usage and timing | Provider configuration, schema checks, a first model baseline, usage measurements |
| Orchestration and retrieval | Add the workflow, tools, retrieval or routing the task needs; evaluate retrieval and end-to-end behaviour separately | Tool contracts, labelled retrieval cases, end-to-end runs, traces of key decisions |
| Production scale | Package for the target; exercise timeouts, errors, bounded retries and recovery; cache where measured workloads justify it | Deployable configuration, failure tests, latency and cost measurements, known limits |
| Operations | Release evaluations, regressions and budgets; promote approved configurations; investigate real failures | Release decision, rollback reference, monitored metrics, new regression cases |

Examples are collected in Foundation and run as soon as a thin slice works.
Tuning cases stay apart from the held-out release suite. A reviewed
production failure becomes a regression case through a governed revision.

**With the other packs.** Application Development owns product requirements
and the wider release; Data and Integration owns source mapping, refresh
and movement; Research investigates a method whose suitability is
uncertain. AI Assembler owns the evidence that a specific AI configuration
performs acceptably. Findings, dataset versions and release decisions link
across instances.

**The mentor and the workers.** The mentor reads the evidence the engineer
selects and explains it. Claude Code or Codex can help build or revise the
system under the instance's authority. A gate uses the recorded check
results, whoever produced the implementation.

## 4. Records

All in the engine's envelope. A completed run references exact record
revisions; rerunning makes a new run.

| Record | What it holds |
|---|---|
| Project target | Repository, source revision or service target, working directory, entry point, adapters |
| System configuration | Model and provider ids, prompts, schemas, tools, retrieval or index snapshot, runtime settings, references to secrets (never the secrets); an unknown provider revision recorded as unknown |
| Evaluation suite and case | Versioned inputs, expected behaviour, scoring, case groups, held-out or tuning purpose, dataset provenance |
| Evaluator and gate | Checker or judge revision, metric definitions, required checks, thresholds, regression tolerances, approval rules |
| Run and case result | Configuration, suite and evaluator revisions, environment, status, outputs, per-case scores, timing, usage, trace links |
| Release decision | Approved configuration and baseline, evidence reviewed, approver, any exception and why, the prior release to restore |

## 5. Compare Runs

Pick a baseline and a candidate. See the configuration differences, suite
coverage, metric changes, and the cases that improved, regressed or became
inconclusive. Open a case for the expected behaviour, the output, retrieved
passages, tool activity and time per step where available.

Differences in datasets, evaluators or conditions that affect comparability
are flagged, with an offer to rerun both under the same settings. Each run
says whether it used a cache, a fixture or live calls. For variable
results a project can require repeated trials and record the spread before
concluding.

## 6. Release and operation

**Evidence for a decision.** Deterministic checks first: contracts,
citations, tool behaviour, known regressions. Then retrieval metrics where
the project retrieves. Then semantic similarity or a model judge where the
rubric benefits -- with the judge's configuration recorded, and its results
calibrated against reviewed labels before they decide a promotion.

Results are pass, fail, skipped or inconclusive per check. A skipped or
inconclusive required check leaves the gate incomplete, with the reason
visible (provider unavailable, traces missing, runs not comparable).
Critical cases can carry their own requirements, so an aggregate score
cannot hide a specific regression.

**Promotion and rollback.** A promotion records the exact configuration and
evidence approved. Choosing a new comparison baseline and deploying a
release are separate acts. The prior release's configuration and artifacts
are kept so an operator knows what to restore. Where deployment lives in
CI, its deploy and rollback events link to Studio's release record.

**After release.** An incident or reviewed output links to its release,
trace and behaviour; it becomes a regression case with an approved example
and expected outcome, and the next candidate is measured against both the
suite and the new case.

**Limits.** Local commands, provider calls and tool actions run under the
instance's authority. Expected spend or run limits are shown before a full
evaluation. Fixtures can stand in for tool effects where a live action is
unnecessary. Credentials stay out of run records; who may see inputs,
traces and exports is restricted.

## 7. In gBASIC

The pack is built in Studio in gBASIC where the libraries are ready --
`llm` for providers, validated output, and Studio's run and result
machinery -- with small adapter contracts. The pilot pins down what is
needed for provider calls, validated output, retrieval, workers and
tracing, and records gaps as they appear (Studio's usual route for asks to
gBASIC). The first comparison may use an existing command or service while
the gBASIC path catches up.

## 8. The first slice

The first project is the **data dictionary assistant**: labelled cases for
exact definitions, ambiguous terms, missing concepts, and answers that must
cite an authoritative catalogue entry. Compare a baseline retriever with one
candidate on the same suite; show where quality was gained or lost and what
it cost in response time.

The slice: adopt the project, a versioned suite, run recording, Compare
Runs, and a gate result kept with a release decision. The mentor comes once
engineers can complete that loop without it; operational telemetry and
broader scaffolds come later.

| Scenario | Expected |
|---|---|
| Adopt an existing project | Register a runnable project and its checks; capture a baseline without redoing finished setup |
| Compare a candidate | Case-level differences and why a change passed or failed; every result names its configuration and suite |
| No model evaluation available | Offline checks run; the model checks show as skipped and a gate that requires them stays incomplete |
| Investigate a regression | Open a failing case, find its trace, add a reviewed example to a new suite revision |
| Review a promotion | Which evidence supported the approved configuration, and which prior release can be restored |
| Without the mentor | The whole comparison and review done in the tab; the workspace reopened and the saved decision inspected |

**To decide in the pilot:** the first gBASIC and outside adapters; which run
artifacts live in the repository and which in Studio or CI; the first
suite's quality and latency thresholds, from the pilot's labelled cases and
measured baseline.
