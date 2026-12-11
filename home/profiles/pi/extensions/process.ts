import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import { StringEnum } from "@earendil-works/pi-ai"
import { Text } from "@earendil-works/pi-tui"
import { spawn, type ChildProcess } from "node:child_process"
import { randomUUID } from "node:crypto"
import { closeSync, mkdirSync, openSync } from "node:fs"
import { open, stat } from "node:fs/promises"
import { tmpdir } from "node:os"
import { join } from "node:path"
import { Type } from "typebox"

const NOTIFICATION_TYPE = "process-notification"
const DEFAULT_OUTPUT_LINES = 200
const MAX_OUTPUT_BYTES = 32 * 1024
const MAX_NAME_LENGTH = 40
const KILL_GRACE_MS = 3_000

type ProcessStatus = "running" | "completed" | "failed" | "stopped"
type CompletionMode = "wake" | "notify" | "silent"
type StopReason = "user" | "timeout" | "shutdown"

type BackgroundProcess = {
  id: string
  name: string
  command: string
  cwd: string
  status: ProcessStatus
  pid?: number
  exitCode?: number | null
  signal?: string | null
  error?: string
  outputPath: string
  startedAt: number
  endedAt?: number
  onCompletion: CompletionMode
  child: ChildProcess
  sessionId: string
  stopReason?: StopReason
}

type ProcessSnapshot = Omit<BackgroundProcess, "child" | "sessionId" | "stopReason">

function snapshot(entry: BackgroundProcess): ProcessSnapshot {
  const { child: _child, sessionId: _sessionId, stopReason: _stopReason, ...rest } = entry
  return rest
}

function describe(entry: ProcessSnapshot): string {
  const seconds = Math.round(((entry.endedAt ?? Date.now()) - entry.startedAt) / 1000)
  const exit =
    entry.exitCode !== undefined && entry.exitCode !== null ? ` (exit ${entry.exitCode})` : ""
  const signal = entry.signal ? ` (signal ${entry.signal})` : ""
  const lines = [
    `${entry.name} (${entry.id})`,
    `  status: ${entry.status}${exit}${signal}`,
    `  command: ${entry.command}`,
    `  runtime: ${seconds}s`,
    `  output: ${entry.outputPath}`,
  ]
  if (entry.error) lines.push(`  error: ${entry.error}`)
  return lines.join("\n")
}

function text(value: string) {
  return [{ type: "text" as const, text: value }]
}

function defaultName(command: string): string {
  const oneLine = command.replace(/\s+/g, " ").trim()
  return oneLine.length > MAX_NAME_LENGTH ? `${oneLine.slice(0, MAX_NAME_LENGTH - 1)}…` : oneLine
}

// Reads at most MAX_OUTPUT_BYTES from one end of the file, then keeps the requested lines.
async function readOutput(path: string, lines: number, from: "start" | "end") {
  const { size } = await stat(path)
  const length = Math.min(size, MAX_OUTPUT_BYTES)
  const handle = await open(path, "r")
  try {
    const buffer = Buffer.alloc(length)
    await handle.read(buffer, 0, length, from === "end" ? size - length : 0)
    const allLines = buffer.toString("utf8").split("\n")
    if (allLines.at(-1) === "") allLines.pop()
    const selected = from === "end" ? allLines.slice(-lines) : allLines.slice(0, lines)
    return {
      text: selected.join("\n"),
      truncated: size > length || selected.length < allLines.length,
      size,
    }
  } finally {
    await handle.close()
  }
}

export default function processExtension(pi: ExtensionAPI) {
  const processes = new Map<string, BackgroundProcess>()
  const outputDirectory = join(tmpdir(), `pi-process-${process.pid}-${randomUUID().slice(0, 8)}`)

  function resolveProcess(prefix: string): BackgroundProcess {
    const exact = processes.get(prefix)
    if (exact) return exact
    const matches = [...processes.values()].filter((entry) => entry.id.startsWith(prefix))
    if (matches.length === 1) return matches[0]!
    if (matches.length === 0) throw new Error(`Unknown process: ${prefix}`)
    throw new Error(`Ambiguous process prefix: ${prefix}`)
  }

  // Signals the whole process group so shells do not leave children behind.
  function signalGroup(entry: BackgroundProcess, signal: NodeJS.Signals) {
    if (entry.pid === undefined) return
    try {
      process.kill(-entry.pid, signal)
    } catch {
      // The group already exited.
    }
  }

  async function stopProcess(entry: BackgroundProcess, reason: StopReason) {
    if (entry.status !== "running") throw new Error(`Process ${entry.id} is already ${entry.status}`)
    entry.stopReason = reason
    signalGroup(entry, "SIGTERM")
    const timer = setTimeout(() => signalGroup(entry, "SIGKILL"), KILL_GRACE_MS)
    timer.unref()
    await new Promise<void>((resolve) => entry.child.once("close", () => resolve()))
    clearTimeout(timer)
  }

  function updateBackgroundJobs(context: ExtensionContext, sessionId: string) {
    const jobs = [...processes.values()]
      .filter(entry => entry.sessionId === sessionId && entry.status === "running")
      .map(entry => ({ id: entry.id, wakesAgent: entry.onCompletion === "wake" }))
    pi.events.emit("process:background-jobs", { sessionId, jobs })
    if (context.hasUI) {
      const count = jobs.length
      const label = count === 1 ? "process" : "processes"
      context.ui.setStatus("process", count ? `${count} background ${label} running` : undefined)
    }
  }

  function startProcess(
    context: ExtensionContext,
    params: {
      command: string
      name: string
      timeoutSeconds?: number
      onCompletion: CompletionMode
    },
  ): BackgroundProcess {
    const sessionId = context.sessionManager.getSessionId()
    const cwd = context.cwd
    mkdirSync(outputDirectory, { recursive: true })
    const id = randomUUID().slice(0, 8)
    const outputPath = join(outputDirectory, `${id}.log`)
    const descriptor = openSync(outputPath, "a")
    const child = spawn("bash", ["-c", params.command], {
      cwd,
      detached: true,
      stdio: ["ignore", descriptor, descriptor],
    })
    closeSync(descriptor)

    const entry: BackgroundProcess = {
      id,
      name: params.name,
      command: params.command,
      cwd,
      status: "running",
      pid: child.pid,
      outputPath,
      startedAt: Date.now(),
      onCompletion: params.onCompletion,
      sessionId,
      child,
    }
    processes.set(id, entry)

    let timeout: NodeJS.Timeout | undefined
    if (params.timeoutSeconds !== undefined) {
      timeout = setTimeout(() => {
        void stopProcess(entry, "timeout").catch(() => {})
      }, params.timeoutSeconds * 1000)
      timeout.unref()
    }

    let finished = false
    const finish = (update: Partial<BackgroundProcess>) => {
      if (finished) return
      finished = true
      if (timeout) clearTimeout(timeout)
      Object.assign(entry, update, { endedAt: Date.now() })
      try {
        if (entry.onCompletion === "silent" || entry.stopReason === "shutdown") return
        const done = snapshot(entry)
        pi.sendMessage(
          {
            customType: NOTIFICATION_TYPE,
            content: `<process-notification>\n${describe(done)}\n</process-notification>`,
            display: true,
            details: done,
          },
          { deliverAs: "followUp", triggerTurn: entry.onCompletion === "wake" },
        )
      } finally {
        updateBackgroundJobs(context, sessionId)
      }
    }

    child.once("error", (error) => finish({ status: "failed", error: error.message }))
    child.once("close", (exitCode, signal) => {
      const status: ProcessStatus = entry.stopReason
        ? "stopped"
        : exitCode === 0
          ? "completed"
          : "failed"
      const error =
        entry.stopReason === "timeout" ? `Timed out after ${params.timeoutSeconds}s` : undefined
      finish({ status, exitCode, signal, ...(error ? { error } : {}) })
    })
    updateBackgroundJobs(context, sessionId)
    return entry
  }

  pi.on("session_shutdown", async () => {
    await Promise.all(
      [...processes.values()]
        .filter((entry) => entry.status === "running")
        .map((entry) => stopProcess(entry, "shutdown").catch(() => {})),
    )
  })

  pi.registerMessageRenderer<ProcessSnapshot>(NOTIFICATION_TYPE, (message, _options, theme) => {
    const entry = message.details
    const status = entry?.status ?? "completed"
    const color = status === "completed" ? "success" : status === "failed" ? "error" : "warning"
    const label = entry ? `${entry.name} ${theme.fg("dim", `(${entry.id})`)}` : "Process"
    const command = entry?.command ? `\n${theme.fg("muted", entry.command)}` : ""
    const output = entry ? `\n${theme.fg("dim", `Output: ${entry.outputPath}`)}` : ""
    return new Text(`${theme.fg(color, `[process ${status}]`)} ${label}${command}${output}`, 0, 0)
  })

  pi.registerCommand("processes", {
    description: "List background processes",
    handler: async (_args, context) => {
      const lines = [...processes.values()].map((entry) => describe(snapshot(entry)))
      context.ui.notify(lines.length > 0 ? lines.join("\n\n") : "No background processes", "info")
    },
  })

  pi.registerCommand("process-stop", {
    description: "Stop a background process by ID",
    handler: async (args, context) => {
      try {
        const entry = resolveProcess(args.trim())
        await stopProcess(entry, "user")
        context.ui.notify(`Stopped ${entry.name} (${entry.id})`, "info")
      } catch (error) {
        context.ui.notify(error instanceof Error ? error.message : String(error), "error")
      }
    },
  })

  pi.registerTool({
    name: "process_start",
    label: "Process Start",
    description:
      "Start a shell command as a background process and return immediately with its ID and output file. By default, when the process ends a <process-notification> is delivered and starts a follow-up agent turn, so do not sleep or poll to wait.",
    promptSnippet:
      "Start a long-running shell command in the background; its completion wakes a follow-up turn, so yield instead of polling",
    promptGuidelines: [
      "Use process_start instead of bash for commands expected to run for a long time, such as test suites, dev servers, watchers, or builds.",
      "process_start returns immediately. After launching, continue only independent useful work, then end the turn. Do not call sleep, process_status, or process_output merely to wait.",
      "Treat <process-notification> as final. Call process_output only when the output is needed.",
      "Use process_status or process_output only when the user asks for an update, onCompletion was not \"wake\", or the process looks hung.",
    ],
    parameters: Type.Object({
      command: Type.String({ description: "Shell command to run in the background" }),
      name: Type.Optional(
        Type.String({
          description: `Short label of 2-6 words. Default: the first ${MAX_NAME_LENGTH} characters of the command.`,
        }),
      ),
      timeoutSeconds: Type.Optional(
        Type.Number({ description: "Stop the process when this many seconds have passed." }),
      ),
      onCompletion: Type.Optional(
        StringEnum(["wake", "notify", "silent"] as const, {
          description:
            'What happens when the process ends. "wake" shows a notification and starts a follow-up turn (default). "notify" shows it without a turn. "silent" shows nothing.',
        }),
      ),
    }),
    renderCall(args, theme) {
      const title = theme.fg("toolTitle", theme.bold("process_start"))
      const label = args.name ? ` ${theme.fg("muted", args.name)}` : ""
      const command = args.command ? `\n${theme.fg("muted", args.command)}` : ""
      return new Text(`${title}${label}${command}`, 0, 0)
    },
    async execute(_toolCallId, params, _signal, _onUpdate, context) {
      const entry = startProcess(context, {
        command: params.command,
        name: params.name ?? defaultName(params.command),
        onCompletion: params.onCompletion ?? "wake",
        ...(params.timeoutSeconds !== undefined ? { timeoutSeconds: params.timeoutSeconds } : {}),
      })
      return {
        content: text(
          `Started process ${entry.name} (${entry.id})\nPID: ${entry.pid ?? "unknown"}\nOutput: ${entry.outputPath}`,
        ),
        details: { process: snapshot(entry) },
      }
    },
  })

  pi.registerTool({
    name: "process_status",
    label: "Process Status",
    description:
      "Show one background process, or list all of them. This is a point-in-time check, not a way to wait.",
    promptSnippet: "Show status for one or all background processes; never poll it in a loop",
    parameters: Type.Object({
      id: Type.Optional(
        Type.String({ description: "Process ID or unambiguous prefix. Omit to list all." }),
      ),
    }),
    async execute(_toolCallId, params) {
      const selected = params.id ? [resolveProcess(params.id)] : [...processes.values()]
      const snapshots = selected.map(snapshot)
      return {
        content: text(
          snapshots.length > 0 ? snapshots.map(describe).join("\n\n") : "No background processes",
        ),
        details: { processes: snapshots },
      }
    },
  })

  pi.registerTool({
    name: "process_output",
    label: "Process Output",
    description: `Read stdout and stderr of a background process. At most ${MAX_OUTPUT_BYTES} bytes are returned. When output is cut, the result names the full file.`,
    promptSnippet: "Read output of a background process when needed; never tail it repeatedly to wait",
    parameters: Type.Object({
      id: Type.String({ description: "Process ID or unambiguous prefix" }),
      lines: Type.Optional(
        Type.Number({ description: `Number of lines to return. Default: ${DEFAULT_OUTPUT_LINES}.` }),
      ),
      from: Type.Optional(
        StringEnum(["end", "start"] as const, {
          description: 'Read the last lines ("end", default) or the first lines ("start").',
        }),
      ),
    }),
    async execute(_toolCallId, params) {
      const entry = resolveProcess(params.id)
      const lines = Math.max(Math.floor(params.lines ?? DEFAULT_OUTPUT_LINES), 1)
      const from = params.from ?? "end"
      const output = await readOutput(entry.outputPath, lines, from)
      const note = output.truncated
        ? `\n[truncated, ${output.size} bytes in total. Full output: ${entry.outputPath}]`
        : ""
      return {
        content: text(`${output.text}${note}` || "(no output yet)"),
        details: { process: snapshot(entry), from, truncated: output.truncated },
      }
    },
  })

  pi.registerTool({
    name: "process_stop",
    label: "Process Stop",
    description:
      "Stop a running background process. It receives SIGTERM, then SIGKILL after 3 seconds. Fails if the process is unknown or already finished.",
    promptSnippet: "Stop a running background process by ID",
    parameters: Type.Object({
      id: Type.String({ description: "Process ID or unambiguous prefix" }),
    }),
    async execute(_toolCallId, params) {
      const entry = resolveProcess(params.id)
      await stopProcess(entry, "user")
      return {
        content: text(`Stopped process ${entry.name} (${entry.id}). Output: ${entry.outputPath}`),
        details: { process: snapshot(entry) },
      }
    },
  })
}
