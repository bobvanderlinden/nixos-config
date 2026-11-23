import { readFileSync, readdirSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, resolve, sep } from "node:path";

function unquote(value) {
  const trimmed = value.trim();
  if (trimmed.length >= 2 && (trimmed[0] === '"' || trimmed[0] === "'") && trimmed.at(-1) === trimmed[0]) {
    return trimmed.slice(1, -1);
  }
  return trimmed;
}

// Agent files only use flat keys, inline lists ("[read, bash]"), and block lists
// ("- read"). Anything else is ignored rather than failing discovery.
export function parseFrontmatter(content) {
  const match = /^---\r?\n([\s\S]*?)\r?\n---\r?\n?/.exec(content);
  if (!match) return { frontmatter: {}, body: content };
  const frontmatter = {};
  let listKey;
  for (const line of match[1].split(/\r?\n/)) {
    const item = /^\s+-\s*(.*)$/.exec(line);
    if (item && listKey) {
      frontmatter[listKey].push(unquote(item[1]));
      continue;
    }
    listKey = undefined;
    const field = /^([A-Za-z0-9_-]+):\s*(.*)$/.exec(line);
    if (!field) continue;
    const [, key, value] = field;
    if (value === "") {
      frontmatter[key] = [];
      listKey = key;
    } else if (/^\[.*\]$/.test(value.trim())) {
      frontmatter[key] = value.trim().slice(1, -1).split(",").map(unquote).filter(Boolean);
    } else {
      frontmatter[key] = unquote(value);
    }
  }
  return { frontmatter, body: content.slice(match[0].length) };
}

function toolList(value) {
  const tools = (Array.isArray(value) ? value : typeof value === "string" ? value.split(",") : [])
    .filter(tool => typeof tool === "string").map(tool => tool.trim()).filter(Boolean);
  return tools.length ? tools : undefined;
}

function isDirectory(path) {
  try { return statSync(path).isDirectory(); } catch { return false; }
}

export function loadAgentDirectory(directory, source) {
  if (!isDirectory(directory)) return [];
  const agents = [];
  for (const entry of readdirSync(directory, { withFileTypes: true })) {
    if (!entry.name.endsWith(".md") || !(entry.isFile() || entry.isSymbolicLink())) continue;
    const filePath = join(directory, entry.name);
    let content;
    try { content = readFileSync(filePath, "utf8"); } catch { continue; }
    const { frontmatter, body } = parseFrontmatter(content);
    if (typeof frontmatter.name !== "string" || typeof frontmatter.description !== "string") continue;
    agents.push({
      name: frontmatter.name,
      description: frontmatter.description,
      tools: toolList(frontmatter.tools),
      model: typeof frontmatter.model === "string" && frontmatter.model ? frontmatter.model : undefined,
      thinking: typeof frontmatter.thinking === "string" && frontmatter.thinking ? frontmatter.thinking : undefined,
      systemPrompt: body,
      source,
      filePath,
    });
  }
  return agents;
}

// Walks path strings rather than the filesystem, so a working directory that
// does not exist yet still finds agent directories in its existing parents.
// The walk includes the home directory and stops there. Outside the home
// directory only the working directory itself is read. Returned nearest first.
export function projectAgentDirectories(cwd, home = homedir()) {
  const directories = [];
  const stop = resolve(home);
  let current = resolve(cwd);
  const insideHome = current === stop || current.startsWith(`${stop}${sep}`);
  while (true) {
    const candidate = join(current, ".pi", "agents");
    if (isDirectory(candidate)) directories.push(candidate);
    const parent = dirname(current);
    if (!insideHome || current === stop || parent === current) return directories;
    current = parent;
  }
}

// User agents have the lowest precedence. Project agents from a nearer
// directory override agents with the same name from further up.
export function discoverAgents({ cwd, userDirectory, home = homedir() }) {
  const agents = new Map();
  for (const agent of loadAgentDirectory(userDirectory, "user")) agents.set(agent.name, agent);
  const projectDirectories = projectAgentDirectories(cwd, home);
  for (const directory of [...projectDirectories].reverse()) {
    for (const agent of loadAgentDirectory(directory, "project")) agents.set(agent.name, agent);
  }
  return { agents: [...agents.values()], projectDirectories };
}
