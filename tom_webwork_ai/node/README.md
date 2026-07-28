# Standalone Webwork AI server

The no-VS-Code half of the D13 transport (`spec_ai_integration` §2.3,
"Standalone"). `StandaloneNodeAiTransport` starts it; you do not run it by
hand.

## What it is

A ~200-line Node process that speaks the **VS Code CLI server's existing wire**
— JSON-RPC 2.0 in 4-byte-big-endian-length-prefixed frames over a loopback TCP
socket — and implements exactly three of its methods:

| Direction | Method | Purpose |
| --- | --- | --- |
| client → server | `agentSdk.queryVce` | start a streaming completion |
| client → server | `agentSdk.cancelVce` | abort a running completion |
| server → client | `agentSdk.chunk` | stream `SDKMessage`s back |

Nothing else exists here: no `workspace.*`, no `tom_todo.*`, no
`executeExpressionVcb`, no reverse RPC. That is the point — Webwork's AI button
needs a completion, not an editor.

Speaking the *existing* protocol rather than a new one is deliberate. It means
the hosted path (a running VS Code) works with no extension change at all, and
it means "the same interface" is literal rather than approximate.

## Setup

```bash
cd tom_webwork_ai/node
npm install
```

Node ≥ 20 is required (the SDK is ESM-only and the server uses `AbortController`).

## Running

The Dart side does this for you. Started by hand, for debugging:

```bash
ANTHROPIC_API_KEY=sk-ant-… node webwork_ai_server.js
# WEBWORK_AI_SERVER_READY {"port":54321}
```

It binds an **ephemeral** loopback port — never the 19900–19909 range the VS
Code CLI server uses, so both can run at once — and prints it on stdout.

## Lifecycle and security

- **Loopback only.** `listen(0, '127.0.0.1')`. Nothing is reachable off-box.
- **One client.** After the first connection, further connections are refused.
  The window in which another local process could reach it is the few
  milliseconds between bind and Webwork's own connect. Stated plainly: any
  process running as this user could in principle race for that window.
- **Stdin is the liveness channel.** When Webwork exits, our stdin closes and
  the server exits — it does not linger holding a credential.
- **The credential arrives in the environment** (`ANTHROPIC_API_KEY`), never on
  a command line, never through a shell. It is passed to the Agent SDK and is
  never logged, echoed, or sent to a client.
- **Tools are disabled by the caller.** The Dart side sends `tools: []`,
  `allowedTools: []`, `maxTurns: 1`. This is the plain-completion path; the D35
  document tools are a separate surface with their own gating.

## Packaging

`resolveDefaultServerScript()` looks for `webwork_ai_server.js` in this order:

1. `$WEBWORK_AI_SERVER_SCRIPT`
2. `<app-executable-dir>/ai/webwork_ai_server.js`
3. `<app-executable-dir>/webwork_ai_server.js`
4. this `node/` folder, found by walking up from the running script (source
   checkouts)

A packaged app ships this file plus its `node_modules` next to the binary.
