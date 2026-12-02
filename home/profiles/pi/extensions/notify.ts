import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import { spawn, type ChildProcessByStdio } from "node:child_process"
import { basename } from "node:path"
import type { Writable } from "node:stream"

const NOTIFY_TIMEOUT_MS = 2_000

function sessionTitle(pi: ExtensionAPI, context: ExtensionContext): string {
  return pi.getSessionName() ?? basename(context.cwd) ?? ""
}

async function isWindowFocused(pi: ExtensionAPI): Promise<boolean> {
  const windowAddress = process.env.HYPR_WINDOW_ADDRESS
  if (!windowAddress) return false

  try {
    const result = await pi.exec("hyprctl", ["activewindow", "-j"], {
      timeout: NOTIFY_TIMEOUT_MS,
    })
    if (result.code !== 0) return false

    const activeWindow = JSON.parse(result.stdout) as { address?: string }
    const activeAddress = activeWindow.address?.replace(/^0x/, "")
    return activeAddress === windowAddress
  } catch {
    return false
  }
}

export default function (pi: ExtensionAPI) {
  if (process.env.PI_SUBAGENT_CHILD === "1") return

  let helper: ChildProcessByStdio<Writable, null, null> | undefined

  pi.on("agent_settled", async (_event, context) => {
    if (context.mode !== "tui") return
    if (await isWindowFocused(pi)) return

    await pi.exec("coin", [], { timeout: NOTIFY_TIMEOUT_MS })
    const title = sessionTitle(pi, context)
    if (helper?.stdin.writable && helper.exitCode === null && helper.signalCode === null) {
      helper.stdin.write(`${JSON.stringify([title, ""])}\n`)
      return
    }

    // Keep one helper per session so it can reuse the daemon's notification ID
    // and receive the click action.
    const child = spawn("hypr-notify", ["--app-name", "Pi", "--update-on-stdin", "--", title], {
      stdio: ["pipe", "ignore", "ignore"],
    })
    helper = child
    const clearHelper = () => {
      if (helper === child) helper = undefined
    }
    child.on("error", clearHelper)
    child.stdin.on("error", clearHelper)
    child.once("exit", clearHelper)
  })

  pi.on("session_shutdown", () => {
    helper?.stdin.end()
    helper = undefined
  })
}
