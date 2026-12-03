# AgentCore Chat: developer guide

A map of the extension: what runs where, and which file to open for a given change.
For using the extension see the [README](../README.md); for the reply shapes agents may send see
[AGENT_REPLY_FORMAT.md](AGENT_REPLY_FORMAT.md).

## The three parts

```
 VS Code extension host (Node)          Python bridge (child process)            AWS
 ────────────────────────────           ─────────────────────────────            ───
 extension.js  ── wires everything      python/bridge.py ── dispatches by        AgentCore Runtime
 src/chatView.js ─ the panel   ◄──────► "action"; one JSON line in, events  ───► (InvokeAgentRuntime,
 src/pythonBridge.js ─ runs the bridge  out as JSON lines on stdout              GetAgentCard, ...)
        ▲                                python/agentcore/*  ── the logic          via boto3 and your
        │ postMessage                                                             AWS profile (SSO)
 media/webview/*  ── the chat UI (browser sandbox, no Node, no network)
```

- **Webview** (`media/webview/`): everything you see. It never talks to AWS; it posts
  `{action: ...}` messages to the extension and renders the events that come back.
- **Extension host** (`extension.js`, `src/`): thin. Serves the webview, forwards actions to Python
  with the current settings attached, handles editor actions (copy, open link, insert code).
- **Python bridge** (`python/`): all AgentCore logic: listing agents, invoking them, parsing
  HTTP/A2A replies, history, mock mode. Most behaviour lives here and is unit-tested.

## Where each feature lives

| Feature | Webview (`media/webview/`) | Python (`python/agentcore/`) | Other |
|---|---|---|---|
| Default agent + `@agent` routing | `main.js` (`defaultAgentArn`, `selectDefaultAgent`, `sendMessage`, `newChat`), `mentions.js` (@ list, highlight), `picker.js` (list rows only) | — | setting in `package.json` + `src/settings.js` |
| Agent list | `main.js` (`loadAgents`, `renderAgents`) | `agents.py` (filter to HTTP/A2A, cache), `aws.py` (`list_agents`) | |
| Sending a message / streaming the reply | `main.js` (`invoke`, handlers `chunk`, `status`, `done`, `error`), `chat.js` (rendering) | `invocations.py` (thread per request), `response.py` (decode body/SSE), `sse.py` | |
| HTTP agents | — | `protocols/http.py`, `text_extract.py` (reply text shapes), `tool_steps.py` (tool steps) | |
| A2A agents | — | `protocols/a2a.py` (JSON-RPC, tasks, artifacts, context), `cards.py` (Agent Card, streaming yes/no) | |
| Platform progress (`agentcore.progress/v1`: tool steps, metrics tree) | `chat.js` (`metricsBlock`), `steps.js` | `protocols/a2a.py` (`without_progress`, `progress`) | |
| Tool steps and the "working" group | `steps.js`, `chat.js` (`addTool`) | `tool_steps.py` (HTTP), `protocols/a2a.py` (A2A progress) | |
| Markdown rendering | `markdown.js` | — | |
| JSON replies as Markdown | — | `json_markdown.py` | setting `agentcore.jsonReplies` |
| Protocol toggle (HTTP/A2A) | `main.js` (`renderProtocol`, `applyProtocol`) | `protocols/__init__.py` | |
| Chat history | `history.js` | `history.py` | setting `agentcore.history` |
| Sessions (one runtime session per chat) | `main.js` (`startNewSession`) | `sessions.py`, `bridge.py` (`reset_session`, `resume_session`) | |
| Stop / cancel | `main.js` (`stopAll`) | `cancel.py` | |
| Trace ID / CloudWatch link | `chat.js` (`finishReply`) | `tracing.py` | |
| AWS profile, SSO expired banner, "signed in as" | `main.js` (`profiles`, `identity`, `sso_expired`) | `aws.py`, `bridge.py` (`list_profiles`, `whoami`) | |
| Mock AgentCore (no AWS) | — | `mock_runtime.py`, `backends.py` | setting `agentcore.mock` |
| Copy / open link / insert code | `chat.js` → `onEditor` | — | `src/editorActions.js` |
| Python environment (venv) | — | — | `src/pythonEnv.js`, `python/requirements.txt` |
| Settings | `main.js` (`settings` handler) | read from each request's `settings` | `package.json` (`contributes.configuration`), `src/settings.js` |

## Messages between the parts

Webview → Python (`action`, via the extension, which adds `settings`):
`list_profiles`, `whoami`, `list_agents`, `get_agent_card`, `invoke_agent`, `cancel`,
`reset_session`, `resume_session`, `list_history`, `get_history`, `delete_history`.
Each has one handler in `python/bridge.py` (`HANDLERS`).

Python → webview (`type`, one JSON line each, see `python/agentcore/events.py`):
`profiles`, `identity`, `agents`, `agent_card`, `chunk`, `tool`, `status`, `done` (with `meta`:
protocol, timing, task state, `metrics`, trace id), `error`, `sso_expired`, `history`,
`history_chat`. `log` goes to the Output channel, not the panel. The extension adds `bridge`
(backend up/down) and `settings`. Handlers: `media/webview/main.js` (`handlers`); the history
ones are in `history.js`.

## Common changes

| I want to… | Change |
|---|---|
| Use another default agent | Setting `agentcore.defaultAgent` (no code change). Matching is in `main.js` → `defaultAgentArn()`: exact runtime name, or name + `_<env>`. |
| Change the default region | `package.json` → `agentcore.region` default. |
| Hide or show more agent types | `python/agentcore/agents.py` → `CHAT_PROTOCOLS`. |
| Add a field to the metrics block | `media/webview/chat.js` → `metricsBlock` (the data is the agent's `agent_metrics` event). |
| Show another progress event from our agents | `python/agentcore/protocols/a2a.py` → `_Turn.progress`; send it to the panel through the `Emitter` (`events.py`). |
| Understand a new reply shape from an HTTP agent | `python/agentcore/text_extract.py` (one rule per shape) and `tool_steps.py`. |
| Add a setting | `package.json` (`contributes.configuration`), `src/settings.js` (`readSettings`), then use it from `settings` in Python or `currentSettings` in `main.js`. |
| Add a new protocol | A subclass of `protocols/base.py`'s `AgentProtocol`, listed in `protocols/__init__.py`. |
| Change what the panel looks like | `media/webview/main.css`, `index.html`. |

## Rules the code keeps

- **Untrusted text is never HTML.** Agent output, agent names and descriptions are rendered with
  `textContent`/`createElement` only (`dom.js`, `markdown.js`). Editor actions requested by the
  panel are validated in `src/editorActions.js`.
- **Settings are read fresh** on every request; nothing caches them.
- **stdout is for protocol messages only** (`events.claim_stdout()`); logs go through `events.log`
  and show in **AgentCore: Show Logs**.

## Run, test, package

```sh
cd vscode_extension
npm ci                                                   # dev tools (eslint, jsdom)
uv venv -p 3.13 .venv && VIRTUAL_ENV=.venv uv pip install -r python/requirements.txt
npm test            # lint + Python unit tests + panel tests in jsdom (real bridge, mock mode)
npx @vscode/vsce@3 package                               # -> agentcore-chat-X.Y.Z.vsix
```

- Try it in VS Code: open `vscode_extension/` and press **F5** (Extension Development Host).
  With `agentcore.mock` on there is no `supervisor`; set `agentcore.defaultAgent` to `demo-a2a`.
- Python tests: `python/tests/` (see its README); fixtures of real replies in `python/tests/fixtures/`.
- Panel tests: `test/node/webview.e2e.spec.js`. The test default agent is `demo-a2a`
  (`test/node/helpers.js`).
