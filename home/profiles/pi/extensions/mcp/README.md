# MCP

This extension replaces Pi's `/mcp` integration with the same implementation plus
support for ancestor configuration and MCP form elicitation. Existing `mcp.json`
files, registered servers, OAuth, tool exposure, and permission extensions keep
working. It reuses Pi's MCP factory and default transports rather than implementing
a separate MCP client.
The profile disables `builtin:mcp` so this extension owns the session's MCP
integration. Shell-level `pi-bolt mcp` commands still use the built-in implementation.

## Ancestor configuration

`ancestors.ts` loads `.pi/mcp.json` from every ancestor of the session's
working directory, up to the filesystem root. Nearer ancestors replace servers
with the same name. Entries without a transport override only `enabled`,
`exposure`, and `toolExposure` of an inherited server. Pi's built-in loader
still owns the current directory's config and user config; those file-defined
servers take precedence over extension registrations.

Installing the MCP extension trusts ancestor MCP configs, regardless of Pi's
project-trust decision. They can launch processes and evaluate command-backed
credentials. Only use it under directories whose configs you trust.

Run `/reload` after changing a config. Inherited servers appear in `/mcp` as
extension registrations. Connection settings remain in the ancestor file;
changes made through `/mcp` apply only to the session. Top-level settings such
as `autoEnableCodemode` are not inherited. `pi-bolt mcp list` does not load
extensions, so it does not list inherited servers.

Test with `node --test tests/pi-parent-mcp.test.mjs`.

## Form elicitation

Questions appear in Pi's standard dialogs. Desktop notifications are only
created for the root interactive terminal session, never for RPC clients such
as T3 Code or for subagents. Boolean and single-choice questions have answer buttons. Free text and numbers are entered
in Pi. Notifications for those fields have decline and cancel buttons; clicking
the notification body focuses the originating terminal. Multi-select fields have
toggle buttons and a "Done selecting" button. Forms with multiple fields require
confirmation before sending the collected answers.

An accepted `false` answer is different from declining a request. Escape cancels
the request. Dismissing only the desktop popup leaves the terminal question open.
Answering or dismissing the terminal question closes its notification. Answering
through a notification dismisses the terminal dialog. Notifications also close
on server cancellation, tool cancellation or timeout, disconnect, and session
shutdown or reload. Cancellation while a notification is being created still
closes it after the notification daemon returns its ID.

Questions are serialized across servers because Pi's standard dialogs share an
input area. MCP does not identify which concurrent client call triggered a
question. Cancelling any call that was pending on that connection when the
question arrived cancels the question. Unanswered questions cancel after five
minutes, or earlier if Pi's request timeout expires.

Only form elicitation is advertised. Supported fields are strings, numbers,
integers, booleans, string enums, titled string choices, and arrays of string
choices. Answers are validated against the server's schema. Unsupported forms
return a protocol error. URL elicitation is not supported. Non-interactive
sessions return cancellation without creating notifications. RPC clients can
answer through Pi's standard extension dialogs.

## Installation

The Pi Home Manager profile installs this directory automatically. After applying
changes with `nix run --impure .#switch-home -- --plain`, run `/reload` in Pi.
Both the extension and the updated `hypr-notify` helper must be installed.

The extension uses the profile's pinned npm installation of
`@earendil-works/pi-coding-agent` under the agent directory's `npm/node_modules`.
Both the MCP factory and its default transports come from that package so their
error classes agree, including when Pi-Bolt hosts the extension. Use version
1.4.0 or later: MCP discovery must recognize the host's `reachesTools` metadata
rather than compare schema objects from separate runtimes. The default
transport factory is an internal import at
`dist/extensions/mcp/runtime.js`. Check it when upgrading Pi. No MCP SDK or OAuth
implementation is duplicated here. Do not enable another `/mcp` replacement at
the same time.

Desktop notifications expose the server's question and answer labels to the
notification daemon and notification history. MCP form elicitation must not be
used to collect credentials.

## Files

- `index.ts` registers ancestor discovery before initializing Pi's MCP integration
  with the elicitation transport.
- `ancestors.ts` loads and merges ancestor MCP configurations.
- `transport.ts` handles elicitation requests and propagates cancellation.
- `prompts.ts` validates forms and collects answers through Pi's dialogs.
- `desktop.ts` connects questions to `hypr-notify` desktop notifications.

## Tests

Run the interaction and transport tests:

```sh
node --test tests/pi-mcp-elicitation.test.mjs
```

The desktop helper tests use a private D-Bus session and never display real
notifications. Run them with the Python interpreter from the installed
`hypr-notify` script's shebang, which includes `dbus-fast`:

```sh
dbus-run-session -- /path/to/hypr-notify-env/bin/python3 tests/hypr-notify-actions.test.py
```
