import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import { spawn } from "node:child_process"
import { basename } from "node:path"

const NOTIFY_TIMEOUT_MS = 2_000
const FALLBACK_NOTIFY_ID = 42424242

function deriveNotifyId(text: string): number {
  let notifyId = 0
  for (const character of text) {
    notifyId = (notifyId * 31 + character.charCodeAt(0)) >>> 0
  }
  return notifyId === 0 ? FALLBACK_NOTIFY_ID : notifyId
}

function sessionKey(context: ExtensionContext): string {
  return context.sessionManager.getSessionFile() ?? `${context.cwd}:${process.pid}`
}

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

async function sendDesktopNotification(
  pi: ExtensionAPI,
  notifyId: number,
  summary: string,
  bell: boolean,
) {
  if (bell) {
    await pi.exec("coin", [], { timeout: NOTIFY_TIMEOUT_MS })
  }

  const argumentsList = ["--app-name", "Pi", "--replace-id", String(notifyId)]
  if (bell) argumentsList.push("--bell")
  argumentsList.push("--", summary)

  // hypr-notify must keep running so it can receive the D-Bus action signal
  // when the notification is clicked. pi.exec would wait for it and time out.
  const child = spawn("hypr-notify", argumentsList, {
    detached: true,
    stdio: "ignore",
  })
  child.on("error", () => {
    // The notification is best-effort. Avoid crashing pi if the helper is missing.
  })
  child.unref()
}

export default function (pi: ExtensionAPI) {
  if (process.env.PI_SUBAGENT_CHILD === "1") return

  pi.on("agent_settled", async (_event, context) => {
    if (context.mode !== "tui") return
    if (await isWindowFocused(pi)) return

    const key = sessionKey(context)
    await sendDesktopNotification(
      pi,
      deriveNotifyId(key),
      sessionTitle(pi, context),
      true,
    )
  })
}
