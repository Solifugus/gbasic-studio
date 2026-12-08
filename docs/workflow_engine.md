# Workflows in gBASIC Studio: the engine and its packs

Status: design; **a first slice is built** (2026-12-08, Matthew: "why not
begin"): the Application Development pack's first three phases, as the
test of the idea -- see CLAUDE.md, "Workflows: the first slice".
Rewritten 2026-12-08 from Matthew's drafts of 2026-12-07/08, with his
decisions of 2026-12-08. The packs:

- [Application Development](workflow_pack_application.md) -- first
- [Research](workflow_pack_research.md)
- [Data and Integration](workflow_pack_data.md)
- [AI Assembler](workflow_pack_ai_assembler.md)

## 1. The decision

Studio gets a built-in **workflow engine**: durable, provider-neutral
machinery for work that runs in phases, waits on people and events, and is
carried out partly by AI workers. What a particular kind of work MEANS --
a scarecrow, a hypothesis, a source-to-target mapping, a release gate -- is
not the engine's. It comes from a **workflow pack**.

- **Everything is free and Apache-2.0**, the engine and every pack, like the
  rest of Studio and gBASIC. There are no paid packs, no entitlements and no
  licence checks. A pack is a unit of design, testing, versioning and
  update, not of sale.
- **First-party packs live in Studio's repository** (`share/packs/<id>/`)
  and ship with it. They use the same contract a later third-party pack
  would, from the first version.
- **People bring their own workers**: Claude Code, Codex, an API provider,
  Ollama, or plain commands. Studio orchestrates; it never resells a
  provider.
- **Support is not a pack.** Tickets, email and alerts are events that
  arrive through connectors and are routed into the workspace that owns
  them (section 9).

## 2. How it sits on Studio

| Layer | Responsibility | In Studio |
|---|---|---|
| Shell | Workspace tree, tabs, settings, Needs You | The workspace is already the unit of work and the agent's arena; a workflow is an item under a **Workflows** heading in the Files pane, and opens as a centre tab, as the Assistant does |
| Engine | Instances, phases, gates, events, records, authority, audit | New: `lib/studio_workflow*.bas`, toolkit-free, decisions in plain functions like `studio_ui` |
| Pack | A domain's process, records, guidance, views, templates | Declarative files under `share/packs/<id>/` |
| Pack logic | Validators, transformations, generators | gBASIC, run in a child process (section 5) |
| Connectors | Outside systems, data and their events | MCP, which Studio already speaks both ways |
| Workers | Whoever does the work | The Assistant's CLI backends with Studio's tools, the API provider, Ollama, deterministic commands |

## 3. What the engine does

- Create, save, pause, resume, complete, cancel, archive and link
  workflow instances. Several per workspace, of any pack.
- Interpret a pack's phases, transitions, loops, entry conditions, exit
  gates and completion rules.
- Take events (section 8) and decide which actions they make eligible.
- Choose a worker by capability and the instance's settings, and fall back
  when one is unavailable.
- Enforce the instance's authority (section 6) before every action, and ask
  the person when it says so.
- Keep typed records -- requirements, findings, mappings, decisions,
  assumptions, risks, evidence -- with their links, provenance and history.
- Write an audit entry for every consequential action.
- Host the common workflow tab and each pack's own views.

## 4. The pack contract

A pack is a directory with a manifest. Everything in it except pack logic
is DATA: read, validated, never run -- the rule Studio's templates and
viewer files already follow, for the same reason (a file you were sent must
not be code with Studio's privileges).

| Element | Purpose |
|---|---|
| Manifest | Id, version, publisher, the engine version it needs, the packs it links to |
| Settings schema | Pack, workspace, instance and phase settings, with defaults |
| Workflow definition | Phases, transitions, loops, gates, completion rules |
| Record schemas | The pack's record types, in the engine's common envelope |
| Agent guidance | Roles, instructions, which Studio tools each role may use, when to escalate |
| Validators | Checks a gate runs: declared (counts, presence, links) or pack logic |
| Views | The pack's centre-tab screens, as `ui.` records (section 5) |
| Templates | Deliverables: documents, reports, notebooks, runbooks -- `{{holes}}`, as `studio_templates` reads |
| Migrations | Moving an instance from one pack version to the next |
| Help | Terminology, explanations, examples |

## 5. Pack logic and pack views, with what gBASIC has today

Matthew's direction: do what can be done without asking gBASIC for
something. Two of the drafts' tiers changed for that.

**Pack logic runs in a child process.** gBASIC has no sandbox, so pack code
loaded into Studio would have all of Studio's access. Instead a pack's
gBASIC runs as a child -- the way a section run, a schema read and the MCP
bridge already do -- and talks to the engine over a line protocol whose
calls the manifest declares: read these records, propose those records,
report this check. The engine applies what it receives under the
instance's authority; the child cannot reach Studio's state any other way.

Stated honestly: this is a boundary around STUDIO, not a sandbox around the
machine. The child runs as the user, as any program the user runs does.
Installing a pack means trusting its code the way loading a library does.
That is acceptable because first-party packs are reviewed source in
Studio's repository; a third-party pack, when there are any, shows its
declared calls and its source before it is enabled.

**Views are `ui.` records, not native modules.** Studio's own window is a
pure function from the model to a record, so a pack's screens are too:
tables, forms, trees, markdown, and a `picture` part for anything drawn --
a pack generates SVG from its records and Studio shows it (gBASIC's
`picture` takes SVG text). The Data and Integration graph is drawn that way,
with its nodes and edges edited in tables and an inspector beside the
picture. No Qt code, so the Whisker direction (another backend drawing the
same records) stays open.

**Connectors are MCP.** Outside systems come in through MCP servers,
Studio's existing client and bridge.

## 6. Authority

| Question | Decided by | Example |
|---|---|---|
| Is this pack trusted here? | Its presence (first-party) or the person enabling it | The Research pack shipped with Studio |
| May this instance do this? | The instance's authority, which starts from the pack's defaults | Code edits allowed; a production deploy needs approval |
| May the outside service do it? | That service's own authorization | A mail scope that permits sending |
| May this workspace allow it? | Workspace and Studio settings | External messages always reviewed |

Settings can only NARROW a pack's defaults, never widen them -- the rule
`studio_permissions` already enforces (scopes narrow; an unset scope has no
opinion). A pack cannot grant itself authority or skip a gate.

Studio's tiers carry over: **read**, **local** (changes in the workspace,
undoable) and **external** (anything that leaves the machine or cannot be
taken back), each **auto**, **confirm** or **deny**. *Confirm* is the
**Needs You** list: every question waiting on the person, across the
workspace's instances -- the general form of the Allow / Don't Allow window
Studio shows today when an AI session asks to change a workspace.

A worker's own permissions still apply. Claude Code and Codex enforce
theirs, and run by Studio nobody is at their prompt, so what would ask is
refused. An instance's authority is therefore also translated into each
run's allowed tools and permission mode, phase by phase.

## 7. Workers

The engine asks for a capability -- write code, summarise, review, profile,
run a check -- and the instance's settings say who provides it:

- **Claude Code or Codex**, through the Assistant's existing path: a CLI
  session per workspace, Studio's tools reaching it through the bridge, and
  the person's own sign-in.
- **An API provider** or **Ollama**, through `llm`.
- **A deterministic command**: a build, a test suite, a profiler, a
  section run.

The instance's state lives in the engine's records, never in a provider's
session. A worker can be replaced mid-workflow -- Claude Code for Codex,
either for a local model -- and the new one reads what it needs from the
records and artifacts, as the Assistant's per-backend sessions already
allow.

## 8. Events -- while Studio is open

Version one runs **only while Studio is open** (Matthew, 2026-12-08: no
hosted or always-on service). Events that wake a waiting instance:

- the person (a press, a message, an answer in Needs You);
- a time (gBASIC timers, as the run poller uses);
- a file changed in the workspace;
- a run, a test or a check finished;
- a worker replied;
- a child instance completed;
- an MCP connector's notification, or a poll of it.

When Studio starts, each instance **catches up**: a scheduled action that
came due while Studio was closed is offered once, files are compared with
what the instance last saw, and connectors are polled. Nothing is lost
while closed; it simply waits.

## 9. Requests from outside are events, not a pack

Ticket systems, email, chat and monitoring stay authoritative for their own
queues and status. A connector brings an item in; Studio routes it by
explicit identifiers first (a workspace, repository, component or customer
mapping) and only then by AI classification. A confident match is routed; a
doubtful one asks; anything else stays unassigned.

A routed item can be answered from the workspace's approved evidence (when
the communication policy allows), answered with a request for more
information, added as a proposed iteration of the owning workflow, opened as
a linked instance, or escalated into the owning pack's change path. Status
goes back to the outside system; Studio never becomes a ticket system. An
agent may explain what is established; it may not invent commitments,
prices, deadlines or security claims.

## 10. Persistence, versions and migration

An instance is a file under the home, `<home>/workflows/<id>.json` through
`persist` (versioned, atomic), with its records beside it. It records its
pack id and version, the engine version and its migration history. Every
consequential action also goes to the audit log: what triggered it, which
worker, what went in, what came out, which check, which authority allowed
it.

Updating a pack never silently reinterprets work in progress:

- wording, help and template changes apply at once;
- changes to phases, records, authority or automation need a migration,
  previewed (changed phases, defaults, records, deliverables) and
  reversible until the person accepts it;
- two versions of a pack may be installed while instances still use the
  old one.

## 11. Which pack first

Matthew (2026-12-08): **Application Development first**; the order after it
is open. Proposed:

1. **Application Development** -- the scarecrow is the clearest
   demonstration, and it exercises workers, gates and Needs You hardest.
2. **Research** -- next because it is almost entirely declarative and
   reuses what Studio has: section runs, results under their sections,
   exports, lesson checks. It tests the contract without a new kind of
   view.
3. **Data and Integration** -- needs the graph view (SVG plus tables) and
   builds on the data view, the schema browser and `.sql` notebooks.
4. **AI Assembler** -- last, because it leans on all three: Application
   Development's release, Research's evaluation method, Data and
   Integration's datasets.

## 12. Version one

**In:** the local engine; the pack manifest and loader; declarative phases,
gates, records, agent guidance, templates and views; pack logic in a child
process; per-instance authority and Needs You; audit; explicit migrations;
the Application Development pack, then the others in order; routing of
outside requests once connectors exist.

**Not in version one:** a third-party pack catalogue; signed packages
(first-party packs are Studio's own source); anything always-on while
Studio is closed; native extensions of any kind; a guarantee that every
domain fits without engine changes.

**A thought for later, not a plan:** Studio working with Python as an
optional language beside gBASIC (Matthew, 2026-12-08).

## 13. Acceptance scenarios

- **Authority.** A Data and Integration instance profiles approved data but
  cannot write production: its authority asks first, and Needs You shows
  the question.
- **Independent update.** The Research pack gets a new report template
  without a change to Studio's own code.
- **Safe migration.** A running Application Development instance previews
  a new phase definition, accepts it, and can roll back until confirmed.
- **Routing.** A ticket routes to the right workspace, is answered from
  approved evidence, and its status goes back to the ticket system.
- **Worker replacement.** An instance started with Claude Code continues
  with Codex or Ollama, because its state is the engine's.
- **Closed and reopened.** Studio closes while an instance waits on a
  scheduled check; on the next launch the instance catches up and says
  what came due.

## 14. Order of work

1. The engine's instance, phase, gate, record, authority and audit model,
   headless, with tiers like the rest of Studio.
2. The manifest, the declarative workflow schema and the record envelope.
3. The common workflow tab, the Workflows heading and Needs You.
4. Application Development through that contract, as far as the
   scarecrow and its review gate.
5. Pack logic in a child process, and the first validators.
6. The next packs, removing any special case the first one needed.
7. Versions and migrations.
8. Connectors and routing of outside requests.
