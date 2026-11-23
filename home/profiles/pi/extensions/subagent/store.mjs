import { createHash, randomUUID } from "node:crypto";
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, renameSync, rmSync, statSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

export function readJson(path) {
  return JSON.parse(readFileSync(path, "utf8"));
}

export function writeJson(path, value) {
  const temporary = `${path}.${randomUUID()}.tmp`;
  writeFileSync(temporary, JSON.stringify(value, null, 2), { mode: 0o600 });
  renameSync(temporary, path);
}

export function sessionDirectory(sessionId, environment = process.env) {
  const root = environment.XDG_STATE_HOME || join(homedir(), ".local", "state");
  return join(root, "pi", "subagent", createHash("sha256").update(sessionId).digest("hex"));
}

export function initializeTask(directory, launch) {
  mkdirSync(directory, { recursive: true, mode: 0o700 });
  for (const name of ["inbox", "notifications", "delivered", "sessions"]) {
    mkdirSync(join(directory, name), { mode: 0o700 });
  }
  writeJson(join(directory, "launch.json"), launch);
  writeJson(join(directory, "state.json"), {
    id: launch.id, name: launch.name, agent: launch.agent?.name, status: "starting", cwd: launch.cwd,
    provider: launch.provider, model: launch.model, thinking: launch.thinking,
    createdAt: new Date().toISOString(),
  });
}

export function enqueue(directory, command) {
  const id = `${Date.now()}-${randomUUID()}`;
  writeJson(join(directory, "inbox", `${id}.json`), { ...command, id });
  return id;
}

export function notify(directory, kind, text) {
  const id = `${Date.now()}-${randomUUID()}`;
  writeJson(join(directory, "notifications", `${id}.json`), { id, kind, text });
  return id;
}

export function rejectInbox(directory, error) {
  for (const name of readdirSync(join(directory, "inbox")).filter(name => name.endsWith(".json"))) {
    const path = join(directory, "inbox", name);
    const message = readJson(path);
    recordMessage(directory, { sender: "parent", id: message.id, text: message.text, error, disposition: "not_delivered" });
    renameSync(path, join(directory, "delivered", name));
  }
}

export function recordMessage(directory, message) {
  appendFileSync(join(directory, "messages.jsonl"), `${JSON.stringify({ timestamp: new Date().toISOString(), ...message })}\n`, { mode: 0o600 });
}

// Start time distinguishes a live worker from an unrelated process reusing its PID.
export function processIdentity(processId) {
  try {
    const fields = readFileSync(`/proc/${processId}/stat`, "utf8").split(") ").slice(1).join(") ").split(" ");
    if (fields[0] === "Z") return null;
    return fields[19];
  } catch { return null; }
}

export function workerAlive(directory) {
  try {
    const owner = readJson(join(directory, "worker.lock", "owner.json"));
    return Boolean(owner.identity && processIdentity(owner.pid) === owner.identity);
  } catch { return false; }
}

export function acquireWorker(directory) {
  const lock = join(directory, "worker.lock");
  if (existsSync(lock)) {
    // A newly spawned worker may not have written its identity yet.
    if (workerAlive(directory)) return false;
    if (!existsSync(join(lock, "owner.json")) && Date.now() - statSync(lock).mtimeMs < 10000) return false;
    rmSync(lock, { recursive: true, force: true });
  }
  try { mkdirSync(lock, { mode: 0o700 }); } catch (error) {
    if (error.code === "EEXIST") return false;
    throw error;
  }
  return true;
}

export function taskDirectories(root) {
  if (!existsSync(root)) return [];
  return readdirSync(root, { withFileTypes: true })
    .filter(entry => entry.isDirectory() && existsSync(join(root, entry.name, "state.json")))
    .map(entry => join(root, entry.name));
}

export function taskState(directory) {
  const state = readJson(join(directory, "state.json"));
  if (["starting", "running"].includes(state.status) && !workerAlive(directory)) {
    const timestamp = statSync(join(directory, "state.json")).mtimeMs;
    if (Date.now() - timestamp > 10000) {
      return { ...state, status: "interrupted", error: "Worker stopped unexpectedly. Worktree and session are preserved." };
    }
  }
  return state;
}

export function childEnvironment(launch, inherited = process.env) {
  const environment = launch.inheritEnvironment === false ? {} : { ...inherited };
  for (const [name, value] of Object.entries(launch.environment || {})) {
    if (value === null) delete environment[name];
    else environment[name] = value;
  }
  return environment;
}
