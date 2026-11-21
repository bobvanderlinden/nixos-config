import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent"
import { Type } from "typebox"
import { spawn } from "node:child_process"
import { existsSync } from "node:fs"
import { dirname, join } from "node:path"

type EnvDiff = Record<string, string | null>

type CommandResult = {
  code: number | null
  stdout: string
  stderr: string
}

type ExportResult = {
  envDiff: EnvDiff | null
  envrcPath: string | null
  autoAllowed: boolean
  failed: boolean
}

function isEnvDiff(value: unknown): value is EnvDiff {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return false
  }

  return Object.values(value).every(
    (entry) => typeof entry === "string" || entry === null,
  )
}

function applyEnvDiff(
  envDiff: EnvDiff,
  originalEnvironment: Map<string, string | undefined>,
) {
  for (const [key, value] of Object.entries(envDiff)) {
    if (!originalEnvironment.has(key)) {
      originalEnvironment.set(key, process.env[key])
    }

    if (value === null) {
      delete process.env[key]
      continue
    }

    // Project shells can replace PATH, including a cached direnv export.
    // Keep the sandbox's compatible Nix ahead of the host's unpatched Nix.
    const sandboxNixBin = process.env.PI_NONO_NIX_BIN
    process.env[key] = key === "PATH" && sandboxNixBin
      ? [sandboxNixBin, ...value.split(":").filter((directory) => directory !== sandboxNixBin)].join(":")
      : value
  }
}

function restoreEnvironment(originalEnvironment: Map<string, string | undefined>) {
  for (const [key, value] of originalEnvironment) {
    if (value === undefined) {
      delete process.env[key]
      continue
    }

    process.env[key] = value
  }
}

function runCommand(
  command: string,
  argumentsList: string[],
  cwd: string,
  signal?: AbortSignal,
): Promise<CommandResult> {
  const environment = { ...process.env }
  const direnvDir = environment.DIRENV_DIR?.replace(/^-/, "")

  if (direnvDir !== cwd) {
    delete environment.DIRENV_DIR
    delete environment.DIRENV_FILE
  }

  return new Promise((resolve) => {
    const childProcess = spawn(command, argumentsList, {
      cwd,
      env: environment,
      stdio: ["ignore", "pipe", "pipe"],
      signal,
    })

    let stdout = ""
    let stderr = ""

    childProcess.stdout.setEncoding("utf8")
    childProcess.stderr.setEncoding("utf8")

    childProcess.stdout.on("data", (chunk) => {
      stdout += chunk
    })

    childProcess.stderr.on("data", (chunk) => {
      stderr += chunk
    })

    childProcess.on("error", () => {
      resolve({ code: 1, stdout, stderr })
    })

    childProcess.on("close", (code) => {
      resolve({ code, stdout, stderr })
    })
  })
}

async function findGitRoot(cwd: string, signal?: AbortSignal): Promise<string | null> {
  const result = await runCommand("git", ["rev-parse", "--show-toplevel"], cwd, signal)
  if (result.code !== 0) return null
  return result.stdout.trim() || null
}

function findEnvrc(startDir: string, stopAt: string | null): string | null {
  let currentDir = startDir
  const boundary = stopAt || "/"

  while (true) {
    const envrcPath = join(currentDir, ".envrc")
    if (existsSync(envrcPath)) {
      return envrcPath
    }

    if (currentDir === boundary || currentDir === "/") {
      break
    }

    const parentDir = dirname(currentDir)
    if (parentDir === currentDir) {
      break
    }

    currentDir = parentDir
  }

  return null
}

async function exportDirenv(envrcPath: string | null, signal?: AbortSignal, cwd = process.cwd()): Promise<ExportResult> {
  const envrcDir = envrcPath ? dirname(envrcPath) : cwd
  let autoAllowed = false

  while (true) {
    const exportResult = await runCommand("direnv", ["export", "json"], envrcDir, signal)
    const stdout = exportResult.stdout.trim()

    if (exportResult.code === 0) {
      if (!stdout) {
        return { envDiff: null, envrcPath, autoAllowed, failed: false }
      }

      let parsed: unknown
      try {
        parsed = JSON.parse(stdout)
      } catch {
        return { envDiff: null, envrcPath, autoAllowed, failed: true }
      }
      if (!isEnvDiff(parsed)) {
        return { envDiff: null, envrcPath, autoAllowed, failed: true }
      }

      return { envDiff: parsed, envrcPath, autoAllowed, failed: false }
    }

    if (!envrcPath || autoAllowed || !exportResult.stderr.includes("is blocked")) {
      return { envDiff: null, envrcPath, autoAllowed, failed: true }
    }

    const allowResult = await runCommand("direnv", ["allow"], envrcDir, signal)
    if (allowResult.code !== 0) {
      return { envDiff: null, envrcPath, autoAllowed, failed: true }
    }

    autoAllowed = true
  }
}

async function syncDirenv(
  cwd: string,
  getSyncPromise: () => Promise<ExportResult> | null,
  setSyncPromise: (promise: Promise<ExportResult> | null) => void,
  originalEnvironment: Map<string, string | undefined>,
  signal?: AbortSignal,
): Promise<ExportResult> {
  const existingSyncPromise = getSyncPromise()
  if (existingSyncPromise) {
    return existingSyncPromise
  }

  const nextSyncPromise = (async () => {
    try {
      const gitRoot = await findGitRoot(cwd, signal)
      const envrcPath = findEnvrc(cwd, gitRoot)

      if (!envrcPath && !process.env.DIRENV_DIFF) {
        return { envDiff: null, envrcPath: null, autoAllowed: false, failed: false }
      }

      // Even without a child .envrc, direnv must undo an inherited parent shell.
      const result = await exportDirenv(envrcPath, signal, cwd)
      if (result.envDiff) {
        applyEnvDiff(result.envDiff, originalEnvironment)
      }

      return result
    } catch {
      return { envDiff: null, envrcPath: null, autoAllowed: false, failed: true }
    } finally {
      setSyncPromise(null)
    }
  })()

  setSyncPromise(nextSyncPromise)
  return nextSyncPromise
}

async function loadDirenv(
  context: ExtensionContext,
  isLoaded: () => boolean,
  setLoaded: (loaded: boolean) => void,
  getSyncPromise: () => Promise<ExportResult> | null,
  setSyncPromise: (promise: Promise<ExportResult> | null) => void,
  originalEnvironment: Map<string, string | undefined>,
  force = false,
): Promise<ExportResult | null> {
  if (isLoaded() && !force) {
    return null
  }

  setLoaded(true)

  if (context.hasUI) {
    context.ui.setStatus("direnv", "direnv: loading environment...")
  }

  let result: ExportResult
  try {
    result = await syncDirenv(
      context.cwd,
      getSyncPromise,
      setSyncPromise,
      originalEnvironment,
      context.signal,
    )
  } finally {
    if (context.hasUI) {
      context.ui.setStatus("direnv", undefined)
    }
  }

  if (result.failed) {
    if (result.envrcPath && context.hasUI) {
      context.ui.notify("direnv: failed to load environment", "error")
    }
    return result
  }

  if (result.autoAllowed) {
    if (context.hasUI) {
      context.ui.notify("direnv: allowed and reloaded environment", "info")
    }
    return result
  }

  if (result.envDiff && context.hasUI) {
    context.ui.notify("direnv: environment loaded", "info")
  }

  return result
}

export default function (pi: ExtensionAPI) {
  let loaded = false
  let syncPromise: Promise<ExportResult> | null = null
  const originalEnvironment = new Map<string, string | undefined>()
  let latestResult: ExportResult | null = null

  const isLoaded = () => loaded
  const setLoaded = (nextLoaded: boolean) => {
    loaded = nextLoaded
  }
  const getSyncPromise = () => syncPromise
  const setSyncPromise = (nextSyncPromise: Promise<ExportResult> | null) => {
    syncPromise = nextSyncPromise
  }

  async function load(context: ExtensionContext, force = false) {
    const result = await loadDirenv(
      context,
      isLoaded,
      setLoaded,
      getSyncPromise,
      setSyncPromise,
      originalEnvironment,
      force,
    )
    if (result) latestResult = result
    return result
  }

  pi.on("before_agent_start", async (event, context) => {
    await load(context)
    if (!latestResult?.envrcPath && !latestResult?.failed) return

    const status = latestResult?.failed
      ? "The direnv extension failed to load the environment. Do not assume project tools are available. Diagnose the .envrc failure before running project commands."
      : `The direnv extension automatically loaded ${latestResult?.envrcPath} into this Pi session before tools run. Do not source .envrc or wrap commands in direnv exec or nix develop. After changing .envrc or watched files, reload the environment with direnv_reload if available, otherwise ask the parent to reload it.`

    return { systemPrompt: `${event.systemPrompt}\n\n${status}` }
  })

  pi.registerTool({
    name: "direnv_reload",
    label: "Reload direnv",
    description: "Reload the current directory's .envrc and apply its environment to this Pi session.",
    promptSnippet: "Reload the current directory's direnv environment",
    promptGuidelines: [
      "Use direnv_reload after changing .envrc or a file it watches, before commands need the updated environment.",
    ],
    parameters: Type.Object({}),
    async execute(_toolCallId, _params, _signal, _onUpdate, context) {
      const result = await load(context, true)

      if (!result || result.failed) {
        throw new Error("direnv failed to reload the environment")
      }

      const location = result.envrcPath ?? "the current directory"
      const action = result.autoAllowed ? "Allowed and reloaded" : "Reloaded"
      return {
        content: [{ type: "text", text: `${action} direnv environment from ${location}.` }],
        details: { envrcPath: result.envrcPath, autoAllowed: result.autoAllowed },
      }
    },
  })

  pi.on("session_start", async (_event, context) => {
    await load(context)
  })

  pi.on("tool_call", async (_event, context) => {
    await load(context)
  })

  pi.on("user_bash", async (_event, context) => {
    await load(context)
  })

  pi.on("agent_settled", async (_event, context) => {
    // direnv checks its recorded watch list when `direnv export` runs, normally
    // at a shell prompt. Re-run that check only after Pi is idle, so changes to
    // watched files become available before the next user prompt.
    await load(context, true)
  })

  pi.on("session_shutdown", () => {
    restoreEnvironment(originalEnvironment)
  })
}
