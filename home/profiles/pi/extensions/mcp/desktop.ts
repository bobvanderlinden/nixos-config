import { spawn } from "node:child_process"
import type { Notify } from "./prompts.ts"

function escapeMarkup(value: string): string {
  return value.replaceAll("&", "&amp;").replaceAll("<", "&lt;").replaceAll(">", "&gt;")
}

export const notify: Notify = (title, body, choices) => {
  // Values and server text are arguments, never commands or shell fragments.
  const child = spawn("hypr-notify", [
    "--app-name", "Pi MCP", "--close-on-stdin", "--print-action",
    ...choices.flatMap((choice) => ["--action", choice.key, choice.label]),
    "--", title, escapeMarkup(body),
  ], { stdio: ["pipe", "pipe", "ignore"] })
  let output = ""
  child.stdout.setEncoding("utf8")
  child.stdout.on("data", (chunk: string) => { output = (output + chunk).slice(0, 1024) })
  // A missing notification helper must leave the terminal prompt usable.
  child.stdin.on("error", () => {})
  let exited = false
  const finished = new Promise<void>((resolve) => {
    const finish = () => { exited = true; resolve() }
    child.once("error", finish)
    child.once("close", finish)
  })
  let closing: Promise<void> | undefined
  return {
    answer: finished.then(() => output.trim() || undefined),
    close() {
      closing ??= (async () => {
        if (exited) return
        // EOF is a cancellation request. The helper waits for a pending Notify
        // reply before closing its ID, so a fast terminal answer cannot leak a popup.
        child.stdin.end()
        const terminate = setTimeout(() => child.kill("SIGTERM"), 2000)
        const kill = setTimeout(() => child.kill("SIGKILL"), 4000)
        try { await finished } finally { clearTimeout(terminate); clearTimeout(kill) }
      })()
      return closing
    },
  }
}
