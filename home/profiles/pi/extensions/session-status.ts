import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import * as net from "node:net"
import { basename } from "node:path"
import { Type } from "typebox"

const RECONNECT_DELAY_MS = 2_000
const TASK_ENTRY = "session-task-repository"

type SessionStatus = "working" | "waiting" | "idle"
type BackgroundJobs = {
  sessionId: string
  jobs: { id: string; wakesAgent: boolean }[]
}

async function repositoryAtLaunch(pi: ExtensionAPI, cwd: string): Promise<string> {
  const origin = await pi.exec("git", ["config", "--get", "remote.origin.url"], { cwd }).catch(() => null)
  if (origin?.code === 0) {
    const remote = origin.stdout.trim()
    const remotePath = remote.includes("://")
      ? URL.parse(remote)?.pathname
      : /^(?:[^@/]+@)?[^:/]+:(.+)$/.exec(remote)?.[1]
    if (remotePath) {
      const repository = remotePath.replace(/\/+$/, "").replace(/\.git$/, "").split("/").filter(Boolean).slice(-2).join("/")
      if (repository) return repository
    }
  }
  return basename(cwd) || cwd
}

export default function (pi: ExtensionAPI) {
  if (process.env.PI_SUBAGENT_CHILD === "1") return

  const uid = process.getuid?.() ?? Number(process.env.UID ?? 0)
  const socketPath = `/run/user/${uid}/statebus-pub.sock`
  const windowAddress = process.env.HYPR_WINDOW_ADDRESS ?? null
  const launchDirectory = process.cwd()
  const backgroundJobs = new Map<string, BackgroundJobs>()
  let socket: net.Socket | undefined
  let reconnectTimer: NodeJS.Timeout | undefined
  let context: ExtensionContext | undefined
  let working = false
  let launchRepository = basename(launchDirectory) || launchDirectory
  let taskRepository: string | undefined
  let published: { key: string; title: string; repository: string; sessionStatus: SessionStatus; updatedAt: number } | undefined

  function publish(force = false) {
    if (!context) return
    const key = context.sessionManager.getSessionFile() ?? `${context.cwd}:${process.pid}`
    const title = pi.getSessionName() || "Untitled session"
    const repository = taskRepository ?? launchRepository
    const sessionId = context.sessionManager.getSessionId()
    const waiting = [...backgroundJobs.values()].some(snapshot =>
      snapshot.sessionId === sessionId && snapshot.jobs.some(job => job.wakesAgent))
    const sessionStatus = working ? "working" : waiting ? "waiting" : "idle"
    const changed = !published || published.key !== key || published.title !== title
      || published.repository !== repository || published.sessionStatus !== sessionStatus
    if (changed) {
      if (published && published.key !== key) write({ type: "remove", key: published.key })
      if (context.mode === "tui" && title !== published?.title) context.ui.setTitle(`pi: ${title}`)
      published = { key, title, repository, sessionStatus, updatedAt: Date.now() }
    }
    if (changed || force) {
      // The agents-idle command still reads the legacy state field.
      const agentStatus = working ? "busy" : sessionStatus
      write({
        type: "update", ...published, windowAddress, cwd: context.cwd,
        state: agentStatus, agentStatus, agentState: agentStatus, sessionState: sessionStatus,
      })
    }
  }

  function write(message: unknown) {
    if (socket?.writable && !socket.connecting) socket.write(`${JSON.stringify(message)}\n`)
  }

  function connect() {
    if (!context || socket || reconnectTimer) return
    const connection = net.createConnection(socketPath)
    socket = connection
    connection.on("connect", () => {
      if (socket === connection) publish(true)
    })
    connection.on("error", () => {
      // The close event handles reconnects.
    })
    connection.on("close", () => {
      if (socket !== connection) return
      socket = undefined
      if (!context) return
      reconnectTimer = setTimeout(() => {
        reconnectTimer = undefined
        connect()
      }, RECONNECT_DELAY_MS)
    })
  }

  for (const source of ["process", "subagent"]) {
    pi.events.on(`${source}:background-jobs`, data => {
      backgroundJobs.set(source, data as BackgroundJobs)
      publish()
    })
  }

  pi.registerTool({
    name: "set_session_task",
    label: "Set session task",
    description: "Set Pi's saved session title and optionally the task repository. No activity updates are needed.",
    promptSnippet: "Name a new session task or replace a provisional title with the actual PR or issue title.",
    parameters: Type.Object({
      title: Type.String({ minLength: 1, description: "Task title. For a new PR use its proposed title; for an existing PR or issue use its actual title." }),
      repository: Type.Optional(Type.String({ description: "Task repository, preferably owner/repo. Omit to use the repository or directory Pi started in." })),
    }),
    async execute(_toolCallId, parameters) {
      const title = parameters.title.trim()
      if (!title) throw new Error("The session title cannot be blank")
      const repository = parameters.repository?.trim() || undefined
      if (repository !== taskRepository) {
        pi.appendEntry(TASK_ENTRY, { repository: repository ?? null })
        taskRepository = repository
      }
      if (pi.getSessionName() !== title) pi.setSessionName(title)
      publish()
      return { content: [{ type: "text", text: `Session title: ${title}` }], details: undefined }
    },
  })

  pi.on("session_start", async (_event, nextContext) => {
    launchRepository = await repositoryAtLaunch(pi, launchDirectory)
    taskRepository = undefined
    for (const entry of nextContext.sessionManager.getEntries()) {
      if (entry.type === "custom" && entry.customType === TASK_ENTRY) {
        taskRepository = typeof entry.data?.repository === "string" ? entry.data.repository : undefined
      }
    }
    context = nextContext
    publish()
    connect()
  })

  pi.on("session_info_changed", () => publish())
  pi.on("agent_start", () => {
    working = true
    publish()
  })
  pi.on("agent_settled", () => {
    working = false
    publish()
  })
  pi.on("session_shutdown", () => {
    if (reconnectTimer) clearTimeout(reconnectTimer)
    reconnectTimer = undefined
    if (published) write({ type: "remove", key: published.key })
    const connection = socket
    socket = undefined
    connection?.destroy()
    context = undefined
    published = undefined
    working = false
    backgroundJobs.clear()
  })
}
