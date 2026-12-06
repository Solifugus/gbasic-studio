# Roadmap: Studio's major release, bundled with gBASIC 1.0

Matthew, 2026-12-06: gBASIC 1.0 is the cue to push for a major release of
Studio, shipped with it. This is the list for that release. Studio 0.1.0
(CLAUDE.md, "Releasing") comes first, on the gBASIC release after 0.12.0.

## Planned

### Concerns, not projects: the unit Studio is built around

Matthew, 2026-12-06: *"I tend to work on multiple projects simultaneously
and often there are synergies I am trying to develop between them ... I did
not want studio to be project-focused, per se, but rather concern focused
... the left side of the screen not represent a folder, such as a project
folder, but a set of inter-related things per the concern ... so when I jump
off to work on something else I can return and have all related work
together in one place--whether or not they are in one folder somewhere."*

**Where Studio is now, and how the idea got narrowed.** There is ONE
workspace holding several projects (folders), and the browser shows ONE
project at a time; switching projects swaps the tree and hides the other
project's tabs (`studio_ui.doc_in_view`). The workspace used to be a
separate concept, and it was folded into the session as "a set of size one"
(CLAUDE.md, "THE WORKSPACE IS NOT A FILE ANY MORE"). That removed the level
where concerns would live.

**The design:**

- **A concern is a named set of things being worked on together**: folders
  from anywhere, single files, and later other kinds of things (open
  question 1). The same folder or file may be in several concerns.
- **The left side shows the whole concern at once**: each folder or file
  as a top-level entry, all expanded as left. It does not show one project
  at a time.
- **Switching concerns swaps everything that is about the work**: the
  tree, the open tabs and their unsaved buffers (kept as drafts, as on
  close), the active tab and caret, the dock layout, the results panes.
  Coming back restores the concern exactly as it was left. Nothing is
  closed or lost by switching.
- **What belongs to a FILE stays with the file.** Section anchors,
  results, branches and overlays are already keyed by the document's path
  and the project's identity (`studio_ui.doc_key`, `studio_projects`), so
  a file in two concerns has one history. This needs no change.
- **"Project" stays, one level down**: a folder, with its optional
  `.gstudio.json` (databases, the interpreter pin, ignores), which is
  per folder by nature. A concern holds projects; a project does not know
  about concerns.
- **A concern is personal state in Studio's home**
  (`<home>/concerns/<id>.json`). It is not written into any project, since
  it cuts across them (the rule that Studio writes nothing uninvited into
  a folder stands). Exporting one to share is a later option.
- **The current workspace becomes the first concern** on upgrade, holding
  every project it has now, read and never deleted (the migration rule
  `stu1_migrate` already follows).
- **The AI sees the active concern** (see the bridge below): its roots,
  its tabs, what was run. That is the context worth having when coming back
  to a task.

**What is already there:** several projects in one workspace, state filed
per project and per document, drafts across a close, the saved dock
layout. **What is new:** the browser over many roots at once, the concern
level above projects, switching (a menu and a key), and the migration.

**Open questions (Matthew):**

1. What can be in a concern besides folders and files: database
   connections, URLs, notes, a terminal?
2. Do AI conversations belong to a concern, so that coming back shows the
   conversation where it was left?
3. Does a concern carry its own notes ("what I was doing, what's next"),
   or are files in it enough?
4. Is "project" kept as the word for a folder inside a concern? (Proposed:
   yes.)

### The AI connects to the Studio you have open (the MCP bridge)

Today `./studio mcp <home>` starts its OWN Studio. Registered with Claude
Code, every session would open a Studio window, several sessions would each
run one over the same home, and the last to close would write it. So it is
not registered yet (Matthew, 2026-12-06, who works on several projects in
parallel and wants the AI to have the whole user scope).

- **The running Studio listens** on a local socket in Studio's home, and
  `./studio mcp` becomes a thin bridge from Claude Code's stdio to it.
  Several sessions share the one Studio, and nothing else writes the home.
- **A setting, "Let AI sessions connect", off by default.** That is what
  makes it optional. Registered once at user scope, every Claude Code
  session has the tools, but they answer "Studio is not running" or
  "connections are off" rather than opening a window.
- **The tools act on the active concern**, through the same `invoke` gate,
  permission tiers and policy as now; `external` acts stay denied unless
  the user allows them.
- **The window shows who is connected**, and a connection can be dropped
  from it.
- `shoot` and a fresh-home `mcp` (the book's figures) keep running their
  own sealed Studio, as they do now.
- **First, measure:** whether gBASIC's `net` module can listen on a local
  socket inside the window's event loop (`ui.run()` with a watched
  source). If it cannot, that is an ask for gBASIC.

### The assistant on your own subscription (route 2)

Use a Claude or ChatGPT subscription in Studio's assistant pane, as Matthew
already does from Konsole. A subscription gives no API key, and neither
company lets another program sign in with it, so Studio does not log in
anywhere itself. It runs the vendor's own CLI as a child process, the CLI
holds the login, and Studio reads back the answer.

- **Providers:** `claude-cli` (Claude Code, `claude -p`) and `codex-cli`
  (OpenAI Codex, `codex exec`), beside `anthropic`, `openai` and `local` in
  `studio_providers`. Found with `process.which`, never by running them,
  which is git's rule.
- **Sign-in is the CLI's, through a browser** (Matthew: "that's how it works
  from the konsole, now"). Studio never touches the token. When the CLI
  says it is not signed in, the pane says so, names the command, and offers
  to open a terminal running it (Konsole on KDE). Studio does not script the
  browser flow.
- **Acting on Studio:** the CLI is given Studio's MCP bridge (above), so it
  reads and changes the active concern through the same tools and
  permission tiers as the built-in assistant. `external` acts stay denied
  unless the user allows them.
- **To measure before building:**
  - how `claude -p` and `codex exec` stream (Studio's poller reads a child
    sixteen times a second);
  - how long a first reply takes;
  - the exact words each says when not signed in;
  - whether each takes an MCP server for one run only, without changing
    the user's own config.
- **Testable offline:** a stub CLI on `PATH` in the agent suite, like the
  scripted transport the assistant tiers use now. A real subscription is
  used only by hand.
- For the user's own use on their own machine. Studio does not ship or
  proxy anybody's login.

### Carried from earlier work

- A person's walk-through of the released Studio (Matthew).
- The data view: XML (a tree path to the caret); fixed-width filtered to one
  record type; a vendor's layout specification imported.
- Shift+Enter for run-and-advance, once gBASIC lets a window's shortcut win
  over an editor's own key (docs/gbasic_asks.md).
- Raising the console or Search results checked by a tier, once gBASIC can
  say which tabbed dock is in front (docs/gbasic_asks.md).
- The remaining older-gBASIC guards removed as they are touched (inline
  blocks probe, Ctrl+wheel `dy` fallback, suite skips). Studio targets
  gBASIC 1.0 only.
- After gBASIC 1.0: the stdlib `fixedwidth` library, Studio moving to it
  once a tier shows the two agree (docs/fixedwidth_handoff.md).
