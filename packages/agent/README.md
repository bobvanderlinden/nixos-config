# Project-defined agent sandbox

## Launch

- `nixos-config` provides the generic `agent` command and a patched `iron-proxy` package. Projects use that package by default and can override it with `ironProxy`. No project paths, prebuilt project VMs, or service definitions in the system configuration.
- `agent` walks up from the resolved working directory to the nearest `.agents/environment/default.nix`, builds its executable on demand, and runs it. Pi starts in the matching guest directory with the original arguments.
- If no definition matches, `agent` stops. Use `agent --host` to run Pi directly, or provide a host launcher in `~/.agents/environment/default.nix` as the default under your home directory. A project definition still takes precedence. Only sandbox sessions require a terminal.
- `default.nix` defines the guest, Pi, and iron-proxy policy together. It returns a host launcher derivation, not just configuration data. It can import a reusable Nix helper, much like it imports microvm.nix. Start with one local implementation; extract a shared helper when another project needs it.

## Sandbox and credentials

- Each launch starts one QEMU microVM and one host iron-proxy instance. Requires x86_64 Linux with access to `/dev/kvm` and `/dev/vhost-vsock`. The VM has no network interface. A vsock relay serves only that VM, and Pi and guest Nix builds cannot open vsock sockets directly. The proxy also listens on host loopback, so this assumes trusted local host users. Both processes stop when the session ends.
- The guest gets a disposable copy of tracked working files, or an empty workspace if started outside Git. It does not get `.git` metadata or untracked files. Changes are not copied back. Do not track credentials or other files you want to keep out of the guest.
- The project declares each service's HTTPS host, optional port, and GNOME Keyring lookup attributes. The launcher adds the lowercase `host` attribute to each lookup automatically. The proxy allows all HTTP methods and paths on the configured hosts and injects credentials only for the matching HTTPS host and port. Other hosts are blocked. Scope keys, tokens, and Kubernetes RBAC at the upstream: the proxy does not make a credential read-only. No separate service configuration, registry, or approval prompts.
- The generated executable retrieves the selected credentials from GNOME Keyring at runtime and supplies them only to the host proxy. Fail if a required credential is missing. Keep secret values, the keyring socket, and the proxy CA private key out of the guest. Keep secret values and the populated proxy config out of the Nix store.
- Share the host `/nix/store` read-only with a writable guest overlay. Host Nix daemon forwarding is not implemented. If added, use a dedicated untrusted host identity and account for build network access outside the guest proxy rules.
- Keep `.agents/environment` out of the guest or make it read-only so the agent cannot change the launcher for a later run. A writable parent must not let it replace that directory on the host.
- Only run `agent` in checkouts you trust. The selected Nix file produces an executable that runs on the host and decides which credentials to use and where to send them.

## Adding a credential

Store the credential with the attributes declared by the project and its service hostname. For example:

```sh
secret-tool store --label='Example API token' \
  application agent profile example service api host api.example.com
```

The command prompts for the value. If `secret-tool` is missing, run `nix shell nixpkgs#libsecret` first.

A credential can instead declare `source = { type = "exec"; command = ...; args = [...]; ttl = "30s"; };` when using a proxy build that supports `exec`. The proxy runs the command on the host and uses its stdout as the secret. Pass a trusted executable and literal arguments. The command should only read or renew an existing login and must not require a terminal.
