import type { McpTransport, JsonRpcId, JsonRpcMessage } from "@earendil-works/pi-mcp"

export type ElicitationResult = {
  action: "accept" | "decline" | "cancel"
  content?: Record<string, unknown>
}

export type Elicit = (parameters: unknown, signal: AbortSignal) => Promise<ElicitationResult>

// Decorate in place so Pi still recognizes StdioTransport for stderr diagnostics.
export function withElicitation(transport: McpTransport, elicit: Elicit): McpTransport {
  const send = transport.send.bind(transport)
  const close = transport.close.bind(transport)
  const onMessage = transport.onMessage.bind(transport)
  const lifetime = new AbortController()
  const questions = new Map<JsonRpcId, AbortController>()
  const requests = new Map<JsonRpcId, { signal: AbortSignal; dispose(): void }>()
  const listeners = new Set<(message: JsonRpcMessage) => void>()
  const forgetRequest = (id: JsonRpcId) => {
    requests.get(id)?.dispose()
    requests.delete(id)
  }
  const stop = () => {
    lifetime.abort()
    for (const id of requests.keys()) forgetRequest(id)
  }

  transport.onClose(stop)
  onMessage((message) => {
    if ("method" in message && message.method === "elicitation/create" && "id" in message) {
      if (questions.has(message.id)) return
      if (questions.size >= 32) {
        void send({ jsonrpc: "2.0", id: message.id, error: { code: -32603, message: "Too many pending questions" } }).catch(() => {})
        return
      }
      const cancellation = new AbortController()
      questions.set(message.id, cancellation)
      // MCP does not identify the parent call. Cancelling any overlapping call
      // on this connection cancels its questions rather than risking a late approval.
      const signal = AbortSignal.any([
        lifetime.signal, cancellation.signal, AbortSignal.timeout(300_000),
        ...[...requests.values()].map((request) => request.signal),
      ])
      void Promise.resolve().then(() => elicit(message.params, signal)).then(
        (result) => ({ jsonrpc: "2.0" as const, id: message.id, result }),
        () => ({ jsonrpc: "2.0" as const, id: message.id, error: { code: -32602, message: "Unsupported or invalid elicitation form" } }),
      ).then(async (response) => {
        if (!lifetime.signal.aborted) await send(response)
      }).catch(() => {}).finally(() => questions.delete(message.id))
      return
    }
    if ("method" in message && message.method === "notifications/cancelled") {
      const parameters = message.params as { requestId?: JsonRpcId } | undefined
      if (parameters?.requestId !== undefined) questions.get(parameters.requestId)?.abort()
    }
    if (!("method" in message)) forgetRequest(message.id)
    for (const listener of listeners) listener(message)
  })

  transport.onMessage = (listener) => {
    listeners.add(listener)
    return () => { listeners.delete(listener) }
  }
  transport.send = (message, options) => {
    const requestId = "method" in message && "id" in message ? message.id : undefined
    if (requestId !== undefined && options?.signal && !options.signal.aborted) {
      const signal = options.signal
      const aborted = () => forgetRequest(requestId)
      forgetRequest(requestId)
      requests.set(requestId, { signal, dispose: () => signal.removeEventListener("abort", aborted) })
      signal.addEventListener("abort", aborted, { once: true })
    }
    if ("method" in message && message.method === "initialize") {
      const parameters = message.params as Record<string, unknown>
      const capabilities = parameters.capabilities as Record<string, unknown> | undefined
      message = { ...message, params: { ...parameters, capabilities: { ...capabilities, elicitation: { form: {} } } } }
    }
    return send(message, options).catch((error) => {
      if (requestId !== undefined) forgetRequest(requestId)
      throw error
    })
  }
  transport.close = async () => {
    stop()
    await close()
  }
  return transport
}
