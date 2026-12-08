# Workflow pack: Research

Status: design, not scheduled; proposed as the second pack
([engine, section 11](workflow_engine.md#11-which-pack-first)). Rewritten
from Matthew's draft of 2026-12-08. The [workflow engine](workflow_engine.md)
owns state, transitions, workers, authority, approvals, audit and
migrations; this pack supplies the research records, the two paths, checks,
templates and screens. Matthew's research, teaching and publishing notes
(`docs/gbasic-studio-research-teaching-publishing-ideas.md`, kept out of the
repository) are the background to section 5.

## 1. One pack, two paths

**Fundamental research** asks what holds, why it holds, and where it stops
holding. **Applied research** asks whether an approach works for a specific
need under stated conditions. Both use the same study, evidence, analysis
and review records; the chosen path supplies the prompts, the gates and the
expected deliverables.

## 2. The common workflow

A study starts from a question or a practical problem, from the Workflows
heading or in conversation. Studio proposes a brief and a path, and the
researcher confirms them. A workspace may hold several studies; each opens
in a centre tab and keeps its own records apart from the Assistant's
conversation.

| Phase | Work, and when it is done |
|---|---|
| Frame | The question, scope, audience, and what the study will decide. Done when the researcher confirms the brief. |
| Ground | Existing work and evidence: gaps, competing explanations, prior results. |
| Design | A versioned plan: methods, measures, access constraints, analysis criteria. Reviewed before confirmatory work or consequential collection. |
| Run and analyse | Observations, inputs, outputs and deviations captured; every interpretation linked to specific runs or evidence. Findings may send it back to Design. |
| Review and deliver | Claims and limitations reviewed, then an output or handoff approved. Review comments become linked revisions with their own evidence. |

Code, notebooks, outputs and drafts open in ordinary tabs; Needs You
collects the approvals and decisions.

## 3. Records

Every record uses the engine's envelope: a stable id, workspace and
instance links, revision history, author, times, access policy and
provenance. A record reused by another study keeps its original
provenance.

| Record | What it holds |
|---|---|
| Brief | Question or problem, scope, lead, path, audience, the decision or contribution intended |
| Source and evidence | Citation or origin, locator, access conditions, a dated observation or extract; linked to the claims it supports or contradicts |
| Hypothesis or candidate | The explanation or approach, rationale, alternatives, and what would change the assessment |
| Study plan | Design, method, sampling, measures, comparisons, analysis plan, constraints, approvals; approved versions stay addressable |
| Dataset or material | Origin, version or snapshot, collection conditions, inclusion rules, sensitivity, permitted use |
| Run or observation | Plan revision, inputs, procedure or code, environment, who, when, outputs, status, deviations |
| Analysis and finding | Linked inputs and runs, methods, results, diagnostics, uncertainty; scope, limitations and counter-evidence |
| Decision and review | The decision, reviewer, rationale, cited findings, disposition, conditions, follow-up |
| Deliverable | A versioned report, manuscript, appendix or handoff, naming the findings and artifact versions it includes, and its review and release decisions |

An unknown version or missing source is recorded as such. A claim may cite
evidence gathered outside Studio, saying how it was obtained and what a
reviewer can see.

## 4. The two paths

**Fundamental.** Starts from a question, a gap in the literature, or an
observation that needs explaining. Competing explanations are recorded with
their scope. An exploratory study may end by proposing hypotheses; a
confirmatory one says, before testing, what evidence would support or
weaken its claim. Review looks at the fit between question and method, the
strength of the evidence, alternative explanations and the limits of
generalising. A weakened hypothesis, a failed replication or an open
question are all valid results. Deliverables: a manuscript or report,
figures, methods and analysis artifacts, and a replication package where
sharing is allowed.

**Applied.** Starts from a practical need with a named decision owner. It
describes the current practice (the baseline), the candidates, the
conditions they must work under, and what would justify going ahead.
Criteria are agreed before a decision-grade trial; early exploratory trials
may refine them if the revisions are recorded. Review compares the
candidate with the baseline against the thresholds, constraints, failure
cases and the cost of open risks, and ends in **proceed, revise or stop**.
Deliverables: a feasibility report, evaluation results, a research
prototype where useful, and a handoff naming what later work depends on.

| Gate | Fundamental | Applied |
|---|---|---|
| Ready to study | Question, method, scope of inference and any confirmatory tests are clear | Use case, baseline, trial conditions and decision criteria are clear |
| Ready to conclude | Claims fit the evidence; competing explanations and limits recorded | The decision follows from measured outcomes against the agreed criteria |
| Ready to deliver | The report and reproducibility materials reviewed | The recommendation, pilot plan or handoff approved with its remaining risks |

**Changing paths.** A change of emphasis is a new revision of the brief,
keeping the history. A linked instance is for new work with its own
decision, approvals or completion. Example: a fundamental Mind Splicer
study tests when a recognizer succeeds; a linked applied study reuses those
runs to compare an FPGA prototype with a software baseline for timing,
resources and accuracy.

## 5. Evidence, runs and review in Studio

**This pack leans on what Studio already does.** A study's analysis is
gBASIC sections in ordinary files, with their prose (`''` comments) and
their results shown under them. Studio's results store already ties a
result to its section's fingerprint, and **Export as Measured Program** runs
a file twice and refuses an unstable result -- most of what a run manifest
needs.

- **Working output stays working output.** When an output supports a
  finding it is captured with a run reference: the source revision, input
  versions, parameters, the interpreter and whether it was a replay or a
  live session, and seeds where they matter. A manual procedure, or input
  that cannot be had again, is recorded as such.
- **An export** combines prose, selected code, tables, figures, citations
  and the run manifest. The outputs it cites name their run, so revised
  inputs or code cannot silently replace what a manuscript cites.
- **Checks** can flag missing references, unversioned inputs and results
  newer than the report citing them; lesson checks (`print <claim>`, every
  claim reported) are a pattern for them.

**Who does what.** Workers may suggest searches, summarise sources, draft
plans, run permitted analyses, check provenance and draft interpretations.
The researcher reviews scientific claims, method changes and conclusions
before approval.

**Authority.** Collection that needs consent or ethics approval waits for
it. Sensitive sources carry their access and disclosure limits into
everything derived from them. Sending data to a model provider, sharing a
package, or submitting a manuscript needs the workspace's policy and an
explicit release approval. An export preview lists the files and outputs
it includes.

**Review.** Comments are captured against a deliverable revision, each with
its disposition and any replacement evidence. A change that affects a
conclusion reopens that gate and keeps the earlier approved revision. Peer
review, internal review and stakeholder feedback all work this way.

**Handoffs.** An applied study can open a linked Application Development
instance when a candidate is ready to build, or a Data and Integration
instance when it supports a new data flow, carrying the approved decision,
evidence, criteria, constraints and open risks. The receiving instance has
its own authority and gates.

## 6. Version one

Both paths on one declarative definition and one record schema; the
Research tab; a literature and evidence register; versioned study plans;
run capture; finding-to-evidence links; review gates; a report exported
with its evidence manifest. The first example uses Studio's existing
sections, results and exports.

**Later:** discipline-specific method libraries, journal submission,
participant recruitment. Version one links to outside tools and attaches
their results.

## 7. Acceptance scenarios

| Scenario | Expected |
|---|---|
| A fundamental study | Mixed evidence; a reviewer traces a qualified finding to its sources and the exact run, and can rerun the analysis or see why not |
| An applied study | A candidate compared with its baseline against approved criteria; proceed, revise or stop recorded with evidence; a linked handoff where appropriate |
| Reuse across paths | A fundamental finding linked into an applied assessment; both keep their own review histories, and the finding and run keep their identities |
| Versioned review | After a draft is reviewed, the protocol changes or an analysis is rerun; the earlier deliverable keeps its evidence, and the revision routes affected claims for review |
| Interrupted | Studio relaunched while a study waits on review or a run was cut short; it resumes in its recorded state and tells finished evidence from pending work |
| Restricted evidence | An export that references restricted material leaves out what the researcher may not disclose, and says what was withheld |

**Pilot:** two linked examples -- a focused question answered with a
repeatable analysis and a short report, then one of its results reused in
an applied assessment with a baseline and a handoff decision. The pilot
shows which tasks need their own views and which fit the engine's common
ones.
