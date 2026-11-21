import type { ExtensionAPI, ExtensionContext, McpTransportFactory } from "@earendil-works/pi-coding-agent"
import { getAgentDir } from "@earendil-works/pi-coding-agent"
import { Compile } from "typebox/compile"
import type { TSchema } from "typebox"
import { join } from "node:path"
import { pathToFileURL } from "node:url"
import { registerAncestorServers } from "./ancestors.ts"
import { notify } from "./desktop.ts"
import { createElicitationHandler } from "./prompts.ts"
import { withElicitation } from "./transport.ts"

export default async function (pi: ExtensionAPI) {
  // The npm Pi package is pinned by this profile. Load both parts from that
  // package so transport/error classes also match when the host is Pi-Bolt.
  // createDefaultTransport is internal; keep this path checked on Pi upgrades.
  const directory = join(getAgentDir(), "npm/node_modules/@earendil-works/pi-coding-agent/dist/extensions/mcp")
  const [{ createMcpExtension }, { createDefaultTransport }] = await Promise.all([
    import(pathToFileURL(join(directory, "index.js")).href),
    import(pathToFileURL(join(directory, "runtime.js")).href),
  ])
  let context: ExtensionContext | undefined
  let session = new AbortController()
  const elicit = createElicitationHandler(() => context, notify, (schema) => Compile(schema as TSchema))
  pi.on("session_start", (_event, current) => {
    session.abort()
    session = new AbortController()
    context = current
  })
  pi.on("session_shutdown", () => {
    session.abort()
    context = undefined
  })
  // Registering /mcp through this factory replaces Pi's built-in extension.
  // Config loading, project trust, OAuth, discovery, and permission hooks stay
  // with Pi; only incoming elicitation requests take a different path.
  const createTransport: McpTransportFactory = (entry, cwd, authProvider) => {
    const sessionSignal = session.signal
    return withElicitation(createDefaultTransport(entry, cwd, authProvider), (parameters, signal) =>
      elicit(entry.name, parameters, AbortSignal.any([signal, sessionSignal])))
  }
  registerAncestorServers(pi)
  return createMcpExtension({ createTransport })(pi)
}
