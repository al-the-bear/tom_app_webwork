#!/usr/bin/env node
/**
 * The standalone Webwork AI server — the no-VS-Code half of the D13 transport
 * (spec_ai_integration §2.3, "Standalone").
 *
 * It speaks the **CLI server's existing wire**, unchanged: JSON-RPC 2.0
 * messages in 4-byte-big-endian-length-prefixed frames over a loopback TCP
 * socket. Speaking the existing protocol rather than inventing a narrow one is
 * what makes the hosted path testable without touching the VS Code extension,
 * and what makes "the same interface" literal.
 *
 * It implements only the three methods the Anthropic binding needs:
 *
 *   - `agentSdk.queryVce`  {streamId, prompt, options} -> {success, streamId}
 *   - `agentSdk.cancelVce` {streamId}                  -> {success}
 *   - `agentSdk.chunk`     (notification, server->client)
 *
 * and nothing else. There is no `workspace.*`, no `tom_todo.*`, no
 * `executeExpressionVcb`, and no reverse RPC. A document editor's AI button has
 * no business reaching any of them, and a surface that does not exist cannot be
 * misused.
 *
 * ## Lifecycle
 *
 * Started by `StandaloneNodeAiTransport`, never by a user. It binds an
 * ephemeral loopback port, announces it on stdout as
 * `WEBWORK_AI_SERVER_READY {"port":NNNNN}`, and exits when its stdin closes —
 * so if the app dies, this dies with it rather than lingering with a
 * credential in memory.
 *
 * ## Security posture
 *
 * The socket is loopback-only and, unlike the VS Code CLI server, it accepts
 * **one client**: once the app connects, further connections are refused.
 * The window in which another local process could reach it is therefore the
 * few milliseconds between bind and the app's own connect. That is a real
 * boundary but a modest one, and it is stated rather than implied: any process
 * running as this user could in principle race for it.
 *
 * The Anthropic credential arrives in `process.env.ANTHROPIC_API_KEY`, is
 * passed to the Agent SDK, and is never logged, never echoed, and never sent
 * to a client.
 */

'use strict';

const net = require('net');

/** The notification method every chunk is sent under (mirrors the extension). */
const CHUNK_METHOD = 'agentSdk.chunk';

/** The stdout line the Dart side waits for. */
const READY_PREFIX = 'WEBWORK_AI_SERVER_READY ';

/** Live queries by streamId, so `agentSdk.cancelVce` can abort them. */
const controllers = new Map();

/** Lazily-loaded, ESM-only Agent SDK. */
let sdkPromise = null;
function loadSdk() {
    if (!sdkPromise) {
        sdkPromise = import('@anthropic-ai/claude-agent-sdk');
    }
    return sdkPromise;
}

// ---------------------------------------------------------------------------
// Framing: 4-byte big-endian length prefix + UTF-8 JSON payload.
// ---------------------------------------------------------------------------

function writeMessage(socket, message) {
    const payload = Buffer.from(JSON.stringify(message), 'utf8');
    const header = Buffer.allocUnsafe(4);
    header.writeUInt32BE(payload.length, 0);
    socket.write(Buffer.concat([header, payload]));
}

/**
 * Accumulates socket data and yields whole frames. Kept as a closure over one
 * buffer rather than a class: there is exactly one client, and one buffer.
 */
function createFrameReader(onMessage, onProtocolError) {
    let buffer = Buffer.alloc(0);
    return (chunk) => {
        buffer = Buffer.concat([buffer, chunk]);
        for (;;) {
            if (buffer.length < 4) return;
            const length = buffer.readUInt32BE(0);
            if (buffer.length < 4 + length) return;
            const payload = buffer.subarray(4, 4 + length);
            buffer = buffer.subarray(4 + length);
            try {
                onMessage(JSON.parse(payload.toString('utf8')));
            } catch (err) {
                onProtocolError(err);
            }
        }
    };
}

// ---------------------------------------------------------------------------
// The three methods.
// ---------------------------------------------------------------------------

function sendChunk(socket, params) {
    writeMessage(socket, { jsonrpc: '2.0', method: CHUNK_METHOD, params });
}

async function startQuery(socket, params) {
    const { streamId, prompt } = params;
    const callerOptions = params.options || {};

    const abortController = new AbortController();
    controllers.set(streamId, abortController);

    let sdk;
    try {
        sdk = await loadSdk();
    } catch (err) {
        // A missing SDK is the single most likely deployment failure, so it
        // gets a message that says what to do rather than a module trace.
        sendChunk(socket, {
            streamId,
            error:
                'The Claude Agent SDK is not installed for the standalone AI ' +
                'server. Run `npm install` in the server directory. (' +
                String(err && err.message ? err.message : err) +
                ')',
        });
        controllers.delete(streamId);
        return { success: true, streamId };
    }

    let stream;
    try {
        stream = sdk.query({ prompt, options: { ...callerOptions, abortController } });
    } catch (err) {
        sendChunk(socket, { streamId, error: errorMessage(err) });
        controllers.delete(streamId);
        return { success: true, streamId };
    }

    // Detached pump, mirroring the extension bridge: the start request is
    // answered immediately and the messages arrive as notifications.
    void pump(socket, streamId, stream);
    return { success: true, streamId };
}

async function pump(socket, streamId, stream) {
    try {
        for await (const message of stream) {
            sendChunk(socket, { streamId, message });
        }
        sendChunk(socket, { streamId, done: true });
    } catch (err) {
        if (err && err.name === 'AbortError') {
            sendChunk(socket, { streamId, done: true });
        } else {
            sendChunk(socket, { streamId, error: errorMessage(err) });
        }
    } finally {
        controllers.delete(streamId);
    }
}

function cancelQuery(params) {
    const controller = controllers.get(params.streamId);
    if (controller) {
        controller.abort();
        controllers.delete(params.streamId);
    }
    return { success: true };
}

function errorMessage(err) {
    return err instanceof Error ? err.message : String(err);
}

// ---------------------------------------------------------------------------
// Server.
// ---------------------------------------------------------------------------

function handleConnection(socket) {
    socket.on(
        'data',
        createFrameReader(
            async (message) => {
                const { id, method, params } = message;
                if (id === undefined) return; // a notification; we expect none
                try {
                    let result;
                    switch (method) {
                        case 'agentSdk.queryVce':
                            result = await startQuery(socket, params || {});
                            break;
                        case 'agentSdk.cancelVce':
                            result = cancelQuery(params || {});
                            break;
                        default:
                            writeMessage(socket, {
                                jsonrpc: '2.0',
                                id,
                                error: {
                                    code: -32601,
                                    message: `Method not found: ${method}`,
                                },
                            });
                            return;
                    }
                    writeMessage(socket, { jsonrpc: '2.0', id, result });
                } catch (err) {
                    writeMessage(socket, {
                        jsonrpc: '2.0',
                        id,
                        error: { code: -32000, message: errorMessage(err) },
                    });
                }
            },
            (err) => {
                process.stderr.write(`frame error: ${errorMessage(err)}\n`);
            },
        ),
    );

    socket.on('error', (err) => {
        process.stderr.write(`socket error: ${errorMessage(err)}\n`);
    });

    socket.on('close', () => {
        for (const controller of controllers.values()) controller.abort();
        controllers.clear();
    });
}

function main() {
    let clientConnected = false;

    const server = net.createServer((socket) => {
        if (clientConnected) {
            // One client only — see the security note at the top of the file.
            socket.destroy();
            return;
        }
        clientConnected = true;
        socket.on('close', () => {
            clientConnected = false;
        });
        handleConnection(socket);
    });

    server.on('error', (err) => {
        process.stderr.write(`server error: ${errorMessage(err)}\n`);
        process.exit(1);
    });

    // Port 0 = an ephemeral loopback port, so this never collides with the VS
    // Code CLI server's 19900–19909 range and both can run at once.
    server.listen(0, '127.0.0.1', () => {
        const { port } = server.address();
        process.stdout.write(`${READY_PREFIX}${JSON.stringify({ port })}\n`);
    });

    // The app's liveness channel: when Webwork exits, our stdin closes and we
    // go with it rather than lingering with a credential in memory.
    process.stdin.on('end', () => process.exit(0));
    process.stdin.on('close', () => process.exit(0));
    process.stdin.resume();
}

main();
