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
npm ci --omit=optional
```

`npm ci` rather than `npm install`, because the payload a release ships has to
be reproducible from the committed `package-lock.json` rather than from
whatever the registry served that afternoon. `--omit=optional` drops `sharp`'s
per-platform native image binaries (`@img`, ~15 MB), which nothing on the
completion path calls — measured rather than assumed: a payload built from an
`--omit=optional` tree starts, announces its port, accepts a framed request and
reaches the SDK, failing only on the (deliberately invalid) credential.

Install this way even for development. The alternative shapes still *work*, but
they are not what a release ships, and the packaging suite's end-to-end group
runs against whatever tree is present — so a differently-installed tree quietly
turns that group into a test of a configuration nobody will ever download.
Measured on macOS/arm64, the bundled payload is **29.6 MiB** from this install
and 44.8 MiB from a plain `npm install`.

**Node ≥ 20 is a prerequisite the user supplies; the app bundles no runtime.**
The SDK is ESM-only and the server uses `AbortController`, so the floor is real
— but the reason it is a *prerequisite* rather than a payload is that this
transport's other prerequisite is an Anthropic credential, and there is no
population of users who hold one of those and no Node. When Node is absent —
**or present but below the floor**, which the Dart-side probe checks rather than
merely resolving a binary — the transport simply never becomes available (§8): a
shut gate, not an error and never an install prompt. The floor is enforced
because the Agent SDK spawns the Claude Code CLI as a *grandchild* under the bare
name `node`, so the grandchild inherits the version; a probe that accepted any
runtime answering `--version` would report available and then fail with an
unreadable child error.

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

A packaged app ships this file, its `package.json` and its **expanded**
`node_modules` in `<app-executable-dir>/ai/`. Produce that payload as a release
build step:

```bash
dart run tom_webwork_ai:bundle_ai_server \
  --dest <app-executable-dir>/ai
```

The step runs `npm ci --omit=optional` here, then copies the three things the
server needs — deliberately not `package-lock.json` (a build input) and not
this README — into a destination it **replaces** rather than merges, so a stale
tree from a previous SDK version cannot survive an upgrade. It prunes the
vendored `ripgrep` builds down to the host's platform triple (`--all-platforms`
keeps them all); that takes the payload from ~90 MB to ~30 MB, which is the
difference between a shippable download and an unshippable one. Because the
install happens on the **build** machine, the end user's machine never needs a
network or an `npm`.

`node_modules` ships expanded because the alternatives do not exist. It cannot
be flattened into one file: the SDK's `cli.js` is a *separate program* spawned
as a grandchild process, its two `.wasm` assets are loaded by path, and
`vendor/ripgrep/<triple>` is a native executable — a bundler flattens an import
graph, and none of those three is an import. Installing on first run is ruled
out by the offline-first constraint.
