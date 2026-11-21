import type { ExtensionContext } from "@earendil-works/pi-coding-agent"
import type { ElicitationResult } from "./transport.ts"

export type Choice = { label: string; value: unknown }
export type Notification = { answer: Promise<string | undefined>; close(): Promise<void> }
export type Notify = (title: string, body: string, choices: { key: string; label: string }[]) => Notification

type Schema = Record<string, unknown>
type Validator = { Check(value: unknown): boolean }
export type Compile = (schema: Schema) => Validator

type Selection = { action: "value"; value: unknown } | { action: "decline" | "cancel" }
const cancelled: ElicitationResult = { action: "cancel" }

function isObject(value: unknown): value is Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
}

function text(value: unknown): string {
  // Server-supplied text must not inject terminal control sequences.
  return typeof value === "string" ? value.replace(/[\u0000-\u0008\u000b-\u001f\u007f-\u009f]/g, "").slice(0, 4000) : ""
}

function enumChoices(schema: Schema): Choice[] | undefined {
  if (Array.isArray(schema.enum) && schema.enum.every((value) => typeof value === "string")) {
    const names = Array.isArray(schema.enumNames) ? schema.enumNames : []
    return schema.enum.map((value, index) => ({ label: text(names[index]) || text(value), value }))
  }
  if (Array.isArray(schema.oneOf) && schema.oneOf.every((item) => isObject(item) && typeof item.const === "string")) {
    return schema.oneOf.map((item) => ({ label: text(item.title) || text(item.const), value: item.const }))
  }
  return undefined
}

function supportedField(schema: unknown): schema is Schema {
  if (!isObject(schema)) return false
  if (["string", "boolean", "number", "integer"].includes(String(schema.type))) return true
  return schema.type === "array" && isObject(schema.items) && schema.items.type === "string" && !!enumChoices(schema.items)
}

// Each interaction owns its terminal dialog and notification. Aborting the loser
// also closes notifications whose Notify reply arrives after the answer.
export async function ask(
  context: ExtensionContext,
  notify: Notify,
  title: string,
  body: string,
  choices: Choice[] | undefined,
  signal: AbortSignal,
): Promise<Selection> {
  if (signal.aborted) return { action: "cancel" }
  const interaction = new AbortController()
  const combined = AbortSignal.any([signal, interaction.signal])
  const decisions: Selection[] = [
    ...(choices ?? []).map((choice) => ({ action: "value" as const, value: choice.value })),
    { action: "decline" }, { action: "cancel" },
  ]
  const labels = [...(choices ?? []).map((choice) => choice.label), "Decline request", "Cancel"]
  const numberedLabels = labels.map((label, index) => `${index + 1}. ${label}`)
  const notification = context.mode === "tui" && process.env.PI_SUBAGENT_CHILD !== "1"
    ? notify(title, body, labels.map((label, index) => ({ key: String(index), label })))
    : undefined
  let removeAbort = () => {}
  const aborted = new Promise<Selection>((resolve) => {
    const cancel = () => resolve({ action: "cancel" })
    combined.addEventListener("abort", cancel, { once: true })
    removeAbort = () => combined.removeEventListener("abort", cancel)
    if (combined.aborted) cancel()
  })
  let result: Selection = { action: "cancel" }
  try {
    const terminal = choices
      ? context.ui.select(`${title}\n${body}`, numberedLabels, { signal: combined }).then((selected): Selection => {
          const index = selected === undefined ? -1 : numberedLabels.indexOf(selected)
          return decisions[index] ?? { action: "cancel" }
        })
      : context.ui.input(`${title}\n${body}`, "Enter your answer", { signal: combined }).then((value): Selection =>
          value === undefined ? { action: "cancel" } : { action: "value", value })
    const desktop = notification?.answer.then((key): Selection | Promise<never> => {
      // Closing a desktop popup only dismisses that popup, not the terminal question.
      if (key === undefined || !/^\d+$/.test(key) || !decisions[Number(key)]) return new Promise(() => {})
      return decisions[Number(key)]
    })
    result = await Promise.race(desktop ? [terminal, desktop, aborted] : [terminal, aborted])
  } finally {
    interaction.abort()
    removeAbort()
    await notification?.close()
  }
  return signal.aborted ? { action: "cancel" } : result
}

export function createElicitationHandler(
  getContext: () => ExtensionContext | undefined,
  notify: Notify,
  compile: Compile,
) {
  // Pi's standard dialogs share one input area, even across different servers.
  let queue: Promise<unknown> = Promise.resolve()
  return (server: string, parameters: unknown, signal: AbortSignal): Promise<ElicitationResult> => {
    const run = async (): Promise<ElicitationResult> => {
      if (signal.aborted) return cancelled
      const context = getContext()
      if (!context?.hasUI) return cancelled
      if (!isObject(parameters) || (parameters.mode !== undefined && parameters.mode !== "form") ||
          typeof parameters.message !== "string" || !isObject(parameters.requestedSchema)) throw new Error("Invalid form")
      const schema = parameters.requestedSchema
      if (schema.type !== "object" || !isObject(schema.properties) ||
          Object.values(schema.properties).some((field) => !supportedField(field))) throw new Error("Unsupported fields")
      const validator = compile(schema)
      const title = `MCP: ${text(server)}`
      const message = text(parameters.message)
      const required = new Set(Array.isArray(schema.required) ? schema.required : [])
      const fields = Object.entries(schema.properties) as [string, Schema][]
      const content: Record<string, unknown> = {}
      if (fields.length === 0) {
        const answer = await ask(context, notify, title, message, [{ label: "Approve", value: true }], signal)
        if (answer.action !== "value") return answer
        if (!validator.Check(content)) throw new Error("Invalid form")
        return { action: "accept", content }
      }
      for (const [name, field] of fields) {
        const body = `${message}\n\n${text(field.title) || text(name)}${field.description ? `\n${text(field.description)}` : ""}`
        if (!required.has(name)) {
          const answer = await ask(context, notify, title, body, [
            { label: "Provide a value", value: true }, { label: "Skip field", value: false },
          ], signal)
          if (answer.action !== "value") return answer
          if (answer.value === false) continue
        }
        const fieldValidator = compile(field)
        for (;;) {
          let answer: Selection
          if (field.type === "array") {
            const options = enumChoices(field.items as Schema)!
            const selected: unknown[] = []
            for (;;) {
              const selection = await ask(context, notify, title, `${body}\nSelected: ${selected.join(", ") || "none"}`, [
                { label: "Done selecting", value: "done" },
                ...options.map((option) => ({ label: `${selected.includes(option.value) ? "[x]" : "[ ]"} ${option.label}`, value: option })),
              ], signal)
              if (selection.action !== "value") return selection
              if (selection.value === "done") break
              const value = (selection.value as Choice).value
              const index = selected.indexOf(value)
              if (index === -1) selected.push(value)
              else selected.splice(index, 1)
            }
            answer = { action: "value", value: selected }
          } else {
            const options = field.type === "boolean"
              ? [{ label: "Yes", value: true }, { label: "No", value: false }]
              : enumChoices(field)
            answer = await ask(context, notify, title, body, options, signal)
            if (answer.action !== "value") return answer
            if (field.type === "number" || field.type === "integer") {
              answer.value = typeof answer.value === "string" && answer.value.trim() !== "" ? Number(answer.value) : NaN
            }
          }
          if (answer.action !== "value") return answer
          if (fieldValidator.Check(answer.value)) {
            // Server-chosen names such as __proto__ are data, not setters.
            Object.defineProperty(content, name, { value: answer.value, enumerable: true })
            break
          }
          context.ui.notify(`The answer for "${text(name)}" does not meet the server's constraints.`, "warning")
        }
      }
      if (signal.aborted) return cancelled
      if (!validator.Check(content)) throw new Error("Answers do not match schema")
      if (fields.length > 1) {
        const answer = await ask(context, notify, title, `${message}\n\n${JSON.stringify(content, null, 2)}`, [
          { label: "Send answers", value: true },
        ], signal)
        if (answer.action !== "value") return answer
      }
      return signal.aborted ? cancelled : { action: "accept", content }
    }
    const result = queue.then(run)
    queue = result.catch(() => {})
    return result
  }
}
