# Roadmap: Studio's major release, bundled with gBASIC 1.0

Matthew, 2026-12-06: gBASIC 1.0 is the cue to push for a major release of
Studio, shipped with it. This is the list for that release. Studio 0.1.0
(CLAUDE.md, "Releasing") comes first, on the gBASIC release after 0.12.0.

## Where it stands (2026-12-08)

**Built:** several workspaces (roots, loose files, their own tabs, carets
and pane sizes, the drop-down, Remove keeping unsaved typing); every root
on show at once, with Git following the focus; the Assistant as a centre
tab, one conversation per workspace, answered by an API provider, Claude
Code or Codex, with steps, a busy clock, Stop, attachments and links that
open code; the MCP bridge to the open window, with `show_code`,
`new_project` / `add_folder` (asked in the window unless allowed) and the
workflow tools; Starting a project (the Default Project Folder, "Open in");
Section, Open Table on a block's header, hovering for a value; Shift+Enter
as run-and-advance; the first workflow slice; Byte Beaver's look; the
window's text size (Settings, on gBASIC's theme `font_size`).

**Open, for the major release:**
- Dropping one AI session from the window.
- When Claude Code or Codex says it is not signed in, offering to open a
  terminal running its login (today the Assistant says what to run).
- From "Carried" below: the data view's XML, the second half -- a grid of
  repeating records (choose `order`, each one a row, its children the
  columns). (Built 2026-12-08: the XML view's first half -- raw lines, the
  element path at the caret, what is not well-formed; a fixed-width view
  of one record type; a vendor's specification imported. Measured the
  same day and not taken: the fixed-width index on the regex JIT.)
- Matthew's walk-through, and his comparison of a workflow with plain chat.
- Studio 0.1.0 itself, on the gBASIC release after 0.12.0 (CLAUDE.md,
  "Releasing"), before this major release.

## Planned

### Workspaces: the work you come back to

Matthew, 2026-12-06: *"I tend to work on multiple projects simultaneously
and often there are synergies I am trying to develop between them ... I did
not want studio to be project-focused, per se, but rather concern focused
... so when I jump off to work on something else I can return and have all
related work together in one place--whether or not they are in one folder
somewhere."*

A **workspace** is the work you want to return to. It can be one project, a
task spanning several projects, or a mix of source folders, reference
folders and single files. Example: a "Rich Text Editor" workspace holding
the Whisker checkout, the gBASIC Studio checkout, a folder of Qt examples
and a design note kept somewhere else. (This section first said "concern";
the word is **workspace**.)

**Where Studio was (history; built 2026-12-06/07).** There was ONE workspace (inside `session.json`)
holding several projects, and the browser showed ONE project at a time:
switching projects swapped the tree and hid the other project's tabs
(`studio_ui.doc_in_view`). "The active project" decided the browser, the
tabs, Git, where New File lands and what a tool's relative path means.

#### Decisions (Matthew, 2026-12-06)

**The window.**

- **A workspace drop-down sits above the work area.** Its list is limited to
  the screen's height and scrolls, by mouse and by keyboard. It replaces the
  browser's "Workspace: ..." heading row.
- **The left pane (resizable) shows the workspace's tree.** Every folder
  added is an independently expandable ROOT, and loose files sit beside the
  roots. Several folders can be browsed at once. A folder may be in several
  workspaces, pointing at the same files on disk.
- **The browser offers Add Folder and Add File.** New Project stays, because
  it really creates a project with its own configuration. A folder with a
  `.gstudio.json` keeps its interpreter, databases, ignores and project
  state (`studio_projects`). A plain reference folder is added as it is, and
  nothing is written into it.
- **The centre tabs belong to the workspace.** A switch restores the tabs,
  the active file, where you were in each file, the pane widths and the
  expanded folders.
- **The right pane (resizable) is for tools** kept beside the editor. A
  console may take a centre tab when it needs room; the bottom console
  stays for ordinary section runs.

**Documents across workspaces.**

- **One live buffer per file.** A file open in two workspaces shows the same
  unsaved edits in both. (`app.dm` already reuses one buffer per path:
  `studio_docs.open` / `find_open`.)
- **Caret and scroll are remembered PER WORKSPACE.** Each workspace keeps
  its own place in a shared file. They move from the document to the
  workspace's tab entry.
- **A buffer is closed only when no workspace still has it open.**
- **Removing a workspace never loses edits.** If it is the last workspace
  with a dirty file open, the edits are kept as a recoverable DRAFT
  (`studio_drafts`), and Studio says where to find it again. If the draft
  cannot be saved, the removal STOPS and says why.

**What belongs to a file stays with the file.** Section anchors, results,
branches and overlays are keyed by the document's path and its project's
identity (`studio_ui.doc_key`, `studio_projects`, `studio_results`), so a
file in two workspaces has one history. This needs no change.

**A workspace is personal state in Studio's home**, never written into a
folder it holds (the rule that Studio writes nothing uninvited into a folder
stands). Exporting one to share is a later option.

#### Replacing "the active project"

There is no stored active project any more. Each consumer follows what it
is about:

| Consumer | Follows |
|---|---|
| Git | the most recent file activation OR tree selection, whichever came last; the repository is found from that file's or folder's own directory (a root may hold several repositories), and the pane names the repository it acts on |
| Branches | the active document (they are Studio's section branches and overlays, not git's) |
| Section | the active document and the caret |
| New File / New Folder | the selected folder, else the active file's directory |
| A running agent's relative paths | the working directory it STARTED with (see the Assistant below) |

The last row is the point: browsing another checkout moves Git's focus and
where New File lands, but never where a running agent resolves a path.

What changes in code: `ws.active_project` goes, and with it
`studio_model.set_active_project` and the browser's `●`/`○` project
glyphs. These change: `studio_ui.doc_in_view` and `focus_visible_doc` (the
workspace's tab list instead of the project filter), `target_dir`,
`active_project_path`, `git_root` and its one-path cache (a cache per
directory), `nav_rows` (every root, plus loose files), and Close Project and
Add Project File (now about a root). `project_state` already follows the
active DOCUMENT and needs no change.

#### Migration

- **The current workspace becomes the first workspace**, holding every
  project it has now as a root. The old record is read and never deleted
  (the rule `stu1_migrate` already follows).
- **Every open document and every draft is preserved, including tabs the
  old active-project filter was HIDING.** Those become tabs of the migrated
  workspace. Each document's caret and scroll become that workspace's.

#### Build order

1. **The workspace model and its migration**, headless: several
   workspaces in the session, roots and loose files, a tab list per
   workspace with its own caret and scroll, and the derived focus that
   replaces the active project.
2. **The multi-root browser** (Add Folder, Add File, every root
   expandable).
3. **Per-workspace tabs**, and switching (the drop-down, then a key).

**The first acceptance test:** open the same file in two workspaces, edit
it in one, and switch back and forth. Both show the same unsaved text, and
each restores its own caret position. Headless first (`tests/drivers/ui.bas`),
then a window tier that switches through the drop-down and reads both
editors back.

Then, on a tested workspace model: pane widths per workspace (a saved
`ui.layout` per workspace), Git following the focus, the Assistant, and the
MCP bridge.

### The right pane, Section and tables

- **Done 2026-12-06:** the rename, Open Table (the table's bar, which says
  so; the grid window on that block's result, wherever the caret is; Fetch
  all rows in the grid window) and the Tables dock removed. **Done
  2026-12-08:** an Open Table button on the block's header, and hovering
  over a variable for its value (gBASIC 9ca13063, 8b618550).
- **"For the section at the cursor" is renamed "Section".** It stays: it
  follows the active document and the caret, and shows several values
  together and lets a record or array be opened.
- **The tinted result under the section that ran stays.**
- **Hovering over a variable shows its value from the last run**, where the
  run captured it. This needs an editor hover event from gBASIC
  (`docs/gbasic_asks.md`, "hovering in an editor"). Once it works, Matthew
  will judge how much the Section pane is still needed.
- **An inline table gets a visible Open Table action**, opening that result
  in the existing resizable grid window (today only a click on the table's
  title does that, `studio_ui.open_block_table`). Then the Tables dock is
  removed.

### The Assistant: a conversation per workspace

**Built 2026-12-06** (CLAUDE.md, "The Assistant: a centre tab"): the centre
tab, a conversation per workspace kept across launches, requests run as
children in their own working directory and filed where they were asked,
"Where was I?" inside it, and Attach to Assistant (a file, a file from
anywhere, or a section's result) shown in the composer before sending. Next:
the MCP bridge, which is also how the Assistant gets its tools.

- **The Assistant is a CENTRE TAB**, because a substantive conversation with
  a coding agent needs the editor's width. Today it is a side pane with one
  read-only question ("Where was I?") whose answer is not saved.
- **Each workspace has one continuing conversation**, restored when you come
  back to the workspace.
- **By default, Studio supplies context from that workspace**: its roots,
  its tabs, what was run.
- **Sharing across workspaces starts with an explicit "Attach to
  Assistant"** on a file or a result: it brings that one reference into the
  current conversation. Each workspace keeps its own conversation history.
  Broader discovery across workspaces may become an optional setting later.
- **A running agent stays attached to the workspace and working directory
  it started with**, even after a switch to another workspace or a click
  into another folder. So the agent runs in the BACKGROUND (a child process
  or a polled request), not as today's blocking call, and its transcript is
  saved per workspace.
- **With a CLI agent (route 2 below), two things are kept distinct and
  shown as distinct:** the context Studio SUPPLIES (what Studio sends: the
  workspace, attached references), and the FILESYSTEM ACCESS the CLI itself
  controls (what its own permissions let it read and change). Studio
  governs the first and must not suggest it governs the second.

### The AI connects to the Studio you have open (the MCP bridge)

**Built 2026-12-06, read-only** (CLAUDE.md, "The MCP bridge"): the window
listens when Settings > Let AI Sessions Connect is on; `./studio bridge` is
the server Claude Code runs; each session is bound to a workspace when it
connects and keeps it while the visible one changes; with Studio closed the
bridge says so and opens nothing. **Since:** tools that act on the
session's own workspace (`new_project`, `add_folder`, asked in the window
unless allowed; `show_code`; the workflow tools), and the Assistant tab
delegates to a CLI agent (Claude Code, Codex) given the bridge. Open:
dropping a session from the window.

Today `./studio mcp <home>` starts its OWN Studio. Registered with Claude
Code, every session would open a Studio window, several sessions would each
run one over the same home, and the last to close would write it. So it is
not registered yet (Matthew, 2026-12-06, who works on several projects in
parallel and wants the AI to have the whole user scope). How the bridge
attaches to a Studio window that is already open is still an open
implementation question.

- **The running Studio listens** on a local socket in Studio's home, and
  `./studio mcp` becomes a thin bridge from Claude Code's stdio to it.
  Several sessions share the one Studio, and nothing else writes the home.
- **A setting, "Let AI sessions connect", off by default.** That is what
  makes it optional. Registered once at user scope, every Claude Code
  session has the tools, but they answer "Studio is not running" or
  "connections are off" rather than opening a window.
- **The tools act on the active workspace**, through the same `invoke`
  gate, permission tiers and policy as now; `external` acts stay denied
  unless the user allows them.
- **The window shows who is connected**, and a connection can be dropped
  from it.
- `shoot` and a fresh-home `mcp` (the book's figures) keep running their
  own sealed Studio, as they do now.
- **First, measure:** whether gBASIC's `net` module can listen on a local
  socket inside the window's event loop (`ui.run()` with a watched
  source). If it cannot, that is an ask for gBASIC.

### The assistant on your own subscription (route 2)

**Claude Code prototyped 2026-12-06** (CLAUDE.md, "The Assistant on Claude
Code"): a CLI conversation per workspace, resumed after a relaunch in the
folder it started in, Studio's read-only tools through the bridge, the
CLI's own permissions untouched; a live run passed. Codex as a second
backend is the next decision. **Codex added 2026-12-07**, sessions kept
apart per backend; a live smoke test passed on both sign-ins.

Use a Claude or ChatGPT subscription in Studio's Assistant, as Matthew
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
  says it is not signed in, the Assistant says so, names the command, and
  offers to open a terminal running it (Konsole on KDE). Studio does not
  script the browser flow.
- **Acting on Studio:** the CLI is given Studio's MCP bridge (above), so it
  reads and changes the active workspace through the same tools and
  permission tiers as the built-in assistant. `external` acts stay denied
  unless the user allows them.
- **The CLI's own filesystem access is the CLI's**, and is shown as such
  (see "The Assistant" above).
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

### Starting a project (Matthew, 2026-12-07)

*Built 2026-12-07/08:* the Default Project Folder setting, New Project's
"Open in" (a new workspace by default), no Project menu (the workspace is
the one unit; folders are File's), and the agent's `new_project` /
`add_folder` on its own workspace behind Let AI Change the Workspace. See
CLAUDE.md.

Reported: Project > New Project… offered `~/.gbasic-studio/projects`, a hidden
folder; and a project the Assistant made (under `~/development`) never showed
on the left, because the agent wrote it to disk and the bridge can only read.

- **The default location is `~/projects`, and it is a setting** (Settings >
  Default Project Folder…, a folder chooser). Matthew sets his to
  `~/development`. New Project's Location starts there, editable as now;
  `~/projects` is made at Create if it is not there. Nothing defaults into
  Studio's own home.
- **New Project asks where it goes in Studio**: "Open in a new workspace"
  (the DEFAULT -- "not always but usually") or "Add to this workspace". A new
  workspace is named after the project (made unique), holds the project
  folder as its root, and opens `main.bas` when one was made.
- **An agent lives in ONE workspace** -- "that is the arena for one agent
  session", which may hold more than one project. Through the bridge it
  gets two acting tools, on ITS bound workspace only, never another:
  `new_project` (the same plan, defaults, templates and refusals as the
  menu; the folder lands on the left of that workspace) and `add_folder`
  (an existing folder into that workspace). Neither deletes or overwrites.
  The bridge's instructions tell the agent to use them; the status line says
  what was added. Behind a setting of their own, Let AI Change the
  Workspace, off by default, separate from Let AI Sessions Connect (reading).
- Studio does not watch the disk for folders an agent made: guessing which
  new folder is "the project" would sometimes add the wrong one.

### Carried from earlier work

- A person's walk-through of the released Studio (Matthew).
- The data view: XML records as a grid. *Done 2026-12-08:* XML's raw
  view (the path at the caret, well-formedness problems); fixed-width
  filtered to one record type; a vendor's layout specification imported.
- *Done 2026-12-08:* Shift+Enter for run-and-advance (gBASIC 28d47cdb),
  and the console or Search results checked in front by a tier
  (`ui.dock(...).front`).
- *Done 2026-12-08:* the older-gBASIC guards (the Ctrl+wheel `dy`
  fallback, `platform()`, the shape and `ui.blocks` suite skips). What
  stays is about a BUILD or a backend, not a version: a gBASIC without Qt,
  SQLite, G-SQL or libcrypto, git not installed, and `ui.can`.
- After gBASIC 1.0: the stdlib `fixedwidth` library, Studio moving to it
  once a tier shows the two agree (docs/fixedwidth_handoff.md).

## After the major release

### Workflows: an engine and its packs (Matthew, 2026-12-07/08)

A workflow engine built into Studio, and packs that give it a domain:
[the engine](workflow_engine.md), then
[Application Development](workflow_pack_application.md) (first),
[Research](workflow_pack_research.md),
[Data and Integration](workflow_pack_data.md) and
[AI Assembler](workflow_pack_ai_assembler.md) (the order after the first is
proposed). Decided 2026-12-08: everything free and Apache-2.0; pack logic in
a child process and views as `ui.` records, so nothing is asked of gBASIC to
start; version one runs only while Studio is open.
