# Workflow pack: Application Development

Status: design, the FIRST pack. Its first three phases are built as
`share/packs/appdev/pack.json` (2026-12-08). Rewritten
from his draft of 2026-12-07. Built on the
[workflow engine](workflow_engine.md), which supplies persistence, phases,
gates, events, workers, authority, Needs You and audit; this pack supplies
the phases, records, checks, defaults and screens of building an
application.

## 1. What it is for

Turning a rough idea into a running application and keeping it alive. It
starts from an incomplete human idea, not a specification. It builds a
deliberately rough working prototype -- the **scarecrow** -- to make
assumptions visible and give people something concrete to react to before
requirements harden. Then it develops in small tested increments, gates
the release, watches the deployment, and stays on as the application's
maintenance anchor. Features, defects, integrations and research become
iterations or linked instances without losing the original history.

**Goals**

- Start from a problem or an idea, not a project plan.
- Find stakeholders, goals, constraints and existing systems from
  conversation and from what is in the workspace.
- Produce a scarecrow fast enough that reacting to it improves the
  requirements.
- Run on its own between the decisions that need a person.
- Keep the backlog, acceptance criteria, tests and demonstrations visible.
- Keep the reasons: needs to decisions to requirements to code to tests to
  releases to support.
- Treat Claude Code, Codex, an API model, Ollama and plain commands as
  interchangeable workers.

**Not in version one:** replacing project-management, repository,
deployment or monitoring systems; any methodology beyond a practical agile
default; promising that an autonomous prototype is production-ready;
letting a provider own the workflow's state; any automatic production,
contractual, financial or destructive authority.

## 2. How a person meets it

Usually through conversation: the Assistant recognises that the talk is
about a new or substantially changed application, says how it understands
it, and proposes an Application Development instance. The person confirms
or corrects that before anything starts. (Today's `new_project` tool, which
the agent uses with the person's permission, is the first small piece of
this.)

The instance appears under **Workflows** in the workspace's Files pane and
opens as a centre tab. The current phase is open: its objective, what the
agent is doing now, assumptions, open questions, artifacts, progress, how
autonomous it is, and its exit gate. Source files, requirements, previews
and test reports open in ordinary tabs from there. Needs You collects what
waits on the person across all the workspace's instances.

## 3. The phases

| Phase | Purpose | What it produces | Gate |
|---|---|---|---|
| 1. Discovery | Understand the problem and its setting | Problem statement, discovery record | Shared understanding |
| 2. Scarecrow | Make the idea concrete quickly | Working prototype, assumptions, smoke tests | Ready for review |
| 3. Evaluation | Learn from people using it | Refined requirements, prioritised backlog | Direction approved |
| 4. Development | Deliver small tested increments | Increments, tests, demonstrations, decisions | Release candidate meets scope |
| 5. Release readiness | Prove it can be released safely | Readiness report, deployment and rollback plan | Release approved |
| 6. Deployment | Release it and verify it really works | Deployment record, verification, release notes | Stable operation |
| 7. Maintenance | Keep it and evolve it | Iterations and linked instances | Ongoing |

### Discovery

Why should this exist, and what must it live alongside? Conversational and
evidence-seeking, not a form. With permission the agent reads the
workspace's files, existing systems, schemas, tickets and documents.
Concerns: users and stakeholders, desired outcomes, current ways of
working, pain points, constraints, existing systems, sensitive information,
integration boundaries, how success is measured, known risks. Anything
inferred from email, documents or talk stays a *proposed* finding until
confirmed, where it would change scope or behaviour.

Default: collaborative. The agent gathers and organises on its own, and
comes back to confirm the framing and the scarecrow's objective.

### Scarecrow

A provisional end-to-end application, built to reveal the shape of the
solution and expose false assumptions, not to meet production standards.
The agent records assumptions instead of interrupting for every unknown,
and builds the smallest coherent thing people can evaluate: the essential
path, representative data, enough interface to show behaviour, and smoke
tests. Stubs, simple storage, synthetic data and temporary architecture are
fine when they are disclosed.

The loop: plan the smallest demonstration; build; run; read the failures;
repair; repeat until it runs and passes its smoke checks; write a short
review package; stop at the evaluation gate.

Default: delegated, within the workspace and outside production. Messages
to outside people, purchases, production access and destructive actions
stay separately governed.

### Evaluation

People use the scarecrow and react to real behaviour. Studio records what
to keep, remove, change or explore. The agent keeps requests apart from
approved requirements and names conflicts, dependencies and open
decisions. Outputs: an updated problem statement, workflows, functional and
quality requirements, acceptance criteria, a decision log, a risk register
and a prioritised backlog. Fundamental uncertainty sends it back to
Scarecrow.

Default: the person decides. The agent facilitates, drafts and traces; it
never decides the product's direction quietly.

### Development

Repeated increments: pick a bounded backlog item, refine its requirement,
design, build, check, demonstrate, update the backlog and documents. An
increment is done when its definition of done holds -- by default the
behaviour works, targeted and regression tests pass, acceptance evidence
and documents are updated, and decisions and assumptions are recorded. A
backlog item that needs its own people, waiting, permissions or audit trail
may become a linked child instance; routine work stays in the parent.

Default: per instance and per activity. Building and testing may run on
their own; changes to public contracts, architecture, sensitive data or
commitments may need review.

### Release readiness

The whole candidate, not just the latest feature: functional acceptance,
regressions, packaging, install or upgrade, data migration, security,
privacy, performance, accessibility where it applies, documentation,
support, deployment and rollback. The report lists passed and failed
checks, accepted risks, open issues, prerequisites, rollback conditions and
the proposed decision. Release needs explicit approval unless the
instance's authority says otherwise.

### Deployment

Carry out or coordinate the approved deployment, verify the deployed
version, watch its health, smoke-test it where it runs, and record exactly
what was released. A command that returned 0 is not success: observed
behaviour is. Failures follow the configured rollback, retry or escalation
path; a production defect becomes a proposed bug iteration.

### Maintenance

The application's living context: requirements, decisions, code, tests,
releases, messages and operational history stay linked. Outside tickets and
messages are routed in (engine, section 9) and answered from approved
evidence, or turned into proposed iterations; the ticket system stays the
system of record. The original instance stays the anchor: maintenance
continues its agile loop rather than starting a new workflow.

## 4. The increment loop

1. Pick the most valuable eligible backlog item within scope and authority.
2. Confirm or refine its requirement, acceptance criteria, dependencies and
   risks.
3. Choose a plan and a worker.
4. Make the change so it can be undone (a branch, a checkpoint).
5. Run the targeted tests, the regression suite and the pack's checks.
6. Repair, or escalate when the retry allowance runs out.
7. Prepare a demonstration and the acceptance evidence.
8. Record feedback, decisions and newly found work.
9. Mark it done, or return it to the backlog with a reason.

It runs without interruption while the item, permissions, checks and exit
criteria are clear, and comes back at gates, authority limits, real
ambiguity, or when done.

## 5. Settings per instance

| Area | Examples |
|---|---|
| Kind of work | New application, modernisation, extension, proof of concept |
| Audience | Internal users, customers, the public, an embedded system |
| Scarecrow depth | Interface mock, one working vertical slice, representative end to end |
| Method | Default agile, light Kanban, sprints, custom |
| Quality | Prototype, internal tool, production, regulated or safety-sensitive |
| Release target | Desktop package, server, web, mobile, library, service, embedded |
| Workers | Claude Code, Codex, API, Ollama, commands -- per phase or activity |
| Authority | Watch, prepare for approval, act and report, act within limits |
| Communication | Draft only, internal send, approved outside send, scheduled status |

Settings inherit the pack's and the workspace's defaults and can differ per
instance; phases and one-off exceptions refine them further, only ever
narrowing (engine, section 6).

## 6. Records and traceability

Problem statement and outcomes; stakeholders and users; current and
proposed workflows; assumptions and questions; the scarecrow's source,
build, preview and smoke-test report; requirements, quality attributes and
acceptance criteria; backlog and increment history; architecture and
decision records; code, schemas, interfaces and configuration; test plans,
results and acceptance evidence; security, privacy, accessibility and
performance findings; packaging, migration, deployment and rollback plans;
release notes, deployment reports and observations; linked support, bug,
feature, integration and research work.

Traceability is by LINKS, not folders: a requirement points to the evidence
that motivated it, the decision that shaped it, the code that satisfies it,
the tests that verify it and the releases that contain it. Requirements,
criteria, backlog items, decisions, assumptions and risks share the
engine's record envelope and keep their own fields and lifecycles.
Artifacts may live elsewhere; Studio keeps references and provenance.

## 7. Documents

Agile governs how work moves; it does not abolish documentation. Studio
keeps one source of truth as records and renders documents from them with
templates:

- **Product specification**: purpose, stakeholders, roles, workflows,
  requirements, business rules, quality requirements, assumptions,
  acceptance criteria.
- **Technical design**: architecture, components, interfaces, data model,
  technology choices, security, error handling, performance, deployment,
  significant decisions.
- **Data and interface specification**, when big enough to stand alone.
- **Verification and acceptance plan**: requirements to tests, evidence and
  acceptance.
- **Deployment and operations guide**: packaging, configuration, migration,
  monitoring, backup, recovery, rollback, ownership, troubleshooting.
- **User documentation**: tasks, administration, quick start, release
  notes.

A scarecrow may produce only a concept-and-assumptions brief; a small
internal tool one combined specification; a customer-facing or regulated
application separate versioned documents under change control.

## 8. The tab

A compact lifecycle navigator, the current phase open, and a details area
for what is selected. Always present: name, objective, state, phase and
autonomy; the phases and gates; current activity and recent agent actions;
Needs You; assumptions, questions, risks and blockers; artifacts;
stakeholders and messages; workers and their usage; pause, resume, stop,
archive and settings. Each phase leans on its own part of that:
conversation and evidence (Discovery); the running prototype, build state,
smoke tests and known limits (Scarecrow); feedback, conflicts and the
backlog (Evaluation); the active increment, changes and tests
(Development); the check matrix and plans (Release readiness); execution
and verification (Deployment); health and linked work (Maintenance).

## 9. Authority and gates

| Phase | Default | Typical gate |
|---|---|---|
| Discovery | Collaborative | Problem framing; how a stakeholder was understood |
| Scarecrow | Delegated | Prototype review; outside or risky actions stay governed |
| Evaluation | The person decides | Requirements and direction |
| Development | Per instance | Scope, architecture, contracts, risk |
| Release readiness | Checks delegated | Release approval, accepted risks |
| Deployment | By policy | Production changes and rollback |
| Maintenance | Watched autonomy | Escalations, public messages, significant changes |

The tab shows the authority in force before an action. Every outside or
consequential action records the authority and settings version that
allowed it. A refusal pauses or redirects that action and keeps unrelated
progress.

## 10. Checks and failures

**Checks:** the scarecrow starts and completes its representative path;
acceptance criteria link to observable evidence; tests pass at the
configured scope; packaging or installation succeeds in a clean
environment where required; migration and rollback are exercised or
explicitly waived; deployment is verified by the application's behaviour.

**On failure:** retry within limits; fall back to another worker where
allowed; restore a checkpoint or undo the change; open a linked bug
instance when the failure needs its own life; escalate ambiguity,
exhausted limits, conflicting requirements, unsafe actions and failed
gates; keep partial work and a clear account of what is blocked.

## 11. Linked instances

Substantial features, data integrations and research may become linked
child instances; routine bugs and enhancements stay as iterations. A parent
can wait for a child, take its results and resume. A child completing does
not authorise the parent's next consequential step: the parent checks its
own gates.

## 12. Version one

**In:** instances created from conversation; all seven phases; the
increment loop; per-instance settings and authority; Claude Code, Codex,
API and Ollama workers; saving, restart recovery and audit; basic linked
instances; manual and scheduled runs and resumption on events while Studio
is open; the lifecycle tab and Needs You; a complete scarecrow-to-
evaluation demonstration.

**Later:** a broad connector catalogue; portfolio planning; automatic
contractual, financial or production authority; methodology variants and
regulated-industry templates.

**First connectors:** git (and GitHub), local files and schedules, Microsoft
365 and Google Workspace for mail and calendar, and a generic webhook or
standards-based path for self-hosted systems (Postfix).

## 13. Acceptance scenarios

- **The scarecrow.** Someone describes a half-formed application. Studio
  recognises it, proposes the workflow, confirms a small objective and
  enters Scarecrow. The worker builds, runs, tests and repairs a
  representative prototype without being prompted again, and Studio
  returns a runnable demonstration, its assumptions and limits, the test
  evidence and a review gate.
- **An increment.** After evaluation the agent turns feedback into
  acceptance criteria and a backlog, takes one authorised item, builds and
  tests it, demonstrates it, records decisions, and completes it or says
  why it is blocked.
- **Changing worker.** An instance started with Claude Code is paused and
  resumed with Codex; nothing about its decisions, authority or phase is
  lost.
- **The release gate.** Checks pass and plans are written, but the instance
  needs approval to deploy, so Needs You asks. After approval it deploys,
  verifies behaviour, and records who allowed it and what happened.
- **Maintenance.** A ticket routes to the workspace. A question is answered
  from approved evidence and noted; a defect becomes a proposed bug
  iteration, and its fix and release go back to the ticket.

## 14. Decided

- *Scarecrow* is the phase's name in Studio, introduced as a rough working
  prototype built for learning; outside reports may say *exploratory
  prototype*.
- The original instance stays the anchor after release; maintenance
  continues its loop rather than becoming a new workflow.
- Large features or subprojects become linked instances when the person
  chooses. Studio recommends it when separate people, permissions, waiting
  or a substantial backlog justify it, and never splits work on its own.
- Requirements, criteria, backlog items, decisions, assumptions and risks
  share the record envelope.
- Anything touching production gets careful change management by default:
  an approval gate, evidence, a checklist, a rollback plan, and recorded
  authorisation.

## 15. Open

- How much of the scarecrow loop one worker session should do before the
  engine checkpoints it.
- Which checks are declared data and which need pack logic.
- The first capabilities of each first connector, and their order.

## 16. Order of work

1. On the engine's model: an Application Development definition with
   Discovery, Scarecrow and Evaluation only.
2. The end-to-end scarecrow demonstration.
3. The increment loop and backlog traceability.
4. Release readiness and a non-production deployment step.
5. Linked instances and maintenance.
6. Outside messages and event resumption, once the local loop is reliable.
