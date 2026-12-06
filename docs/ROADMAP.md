# Roadmap: Studio's major release, bundled with gBASIC 1.0

Matthew, 2026-12-06: gBASIC 1.0 is the cue to push for a major release of
Studio, shipped with it. This is the list for that release. Studio 0.1.0
(CLAUDE.md, "Releasing") comes first, on the gBASIC release after 0.12.0.

## Planned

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
- **Acting on Studio:** the CLI is given Studio's own MCP server
  (`./studio mcp`, route 1, which works today), so it reads and changes
  Studio through the same tools and permission tiers as the built-in
  assistant. `external` acts stay denied unless the user allows them.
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
