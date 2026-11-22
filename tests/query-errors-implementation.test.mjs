import assert from "node:assert/strict";
import { readFile, mkdtemp, copyFile, writeFile, mkdir, rm } from "node:fs/promises";
import { spawnSync } from "node:child_process";
import { tmpdir } from "node:os";
import path from "node:path";
import vm from "node:vm";

const directory = path.resolve("home/profiles/quickshell");
const names = ["Docker", "Systemd", "Session", "Todo", "Network", "Privacy"];
const sources = Object.fromEntries(await Promise.all(names.map(async name => [name, await readFile(path.join(directory, `Shared${name}Provider.qml`), "utf8")])));
function backend(name, properties) {
    const context = vm.createContext({ console: { warn() {} }, ...properties });
    // Read the actual provider methods, not a second implementation of parsing.
    const methods = sources[name].match(/^    function [^\n]+\{\n[\s\S]*?^    }/gm);
    vm.runInContext(methods.join("\n"), context);
    return context;
}
function snapshotChecks(context, method, valid, empty, malformed, data, hasSnapshot = "hasSnapshot", failed = "failed") {
    const call = (output, code = 0, status = 0) => context[method](output, code, status);
    call(valid, 1);
    assert.equal(context[hasSnapshot], false, "initial nonzero status is unavailable");
    call(malformed);
    assert.equal(context[hasSnapshot], false, "initial malformed output is unavailable");
    call(valid);
    assert.equal(context[failed], false);
    assert.equal(context[hasSnapshot], true);
    const previous = JSON.stringify(context[data]);
    for (const [output, code, status] of [[malformed, 0, 0], [empty, 1, 0], [empty, 0, 1]]) {
        call(output, code, status);
        assert.equal(context[failed], true);
        assert.equal(JSON.stringify(context[data]), previous, "failure preserves last successful state");
    }
    if (empty !== null) {
        call(empty);
        assert.equal(context[failed], false, "successful empty result is ready");
        const emptyState = JSON.stringify(context[data]);
        call(malformed);
        assert.equal(context[failed], true, "an empty last snapshot still becomes stale");
        assert.equal(JSON.stringify(context[data]), emptyState);
    }
    call(valid);
    assert.equal(context[failed], false, "recovery clears query failure");
}
const docker = '{"ID":"abc","Names":"test","Image":"image","Status":"Up"}';
const unit = '[{"unit":"test.service","active":"failed"}]';
snapshotChecks(backend("Docker", { hasSnapshot: false, containers: [] }), "acceptSnapshot", docker, "", '{"ID":"abc"}', "containers");
snapshotChecks(backend("Systemd", { hasSnapshot: false, failedCount: 0 }), "acceptSnapshot", unit, "[]", "[{}]", "failedCount");
snapshotChecks(backend("Session", { hasSnapshot: false, sessionTime: "--:--" }), "acceptSnapshot", "01:23", null, "12:99", "sessionTime");
const session = backend("Session", { hasSnapshot: false, sessionTime: "--:--" });
session.acceptSnapshot("", 0);
assert.equal(session.failed, true, "an empty session time is not a valid duration");
snapshotChecks(backend("Todo", { hasSnapshot: false, tasks: [] }), "acceptSnapshot", "1 (A) test task\n--\nTODO: 1 of 1 tasks shown\n", "--\nTODO: 0 of 0 tasks shown\n", "warning: cannot read tasks", "tasks");
const network = backend("Network", { nmHasSnapshot: false, nmVpnConnections: [], nmWiredConnections: [], nmWifiConnected: false, openvpnHasSnapshot: false, openvpn3Profiles: [], configList: [] });
snapshotChecks(network, "acceptNmSnapshot", "test\\:vpn:uuid:vpn:tun0", "", "garbage:row", "nmVpnConnections", "nmHasSnapshot", "nmFailed");
assert.equal(network.nmVpnConnections[0].name, "test:vpn");
const configs = '{"/config/test":{"name":"test-vpn"}}';
assert.equal(network.acceptConfigs(configs, 1), false);
assert.equal(network.acceptConfigs('{"/config/test":{}}', 0), false);
assert.equal(network.acceptConfigs(configs, 0), true);
snapshotChecks(network, "acceptSessions", "Path: /net/openvpn/v3/sessions/test\nConfig name: test-vpn\n", "No sessions available", "Warning: sessions unavailable", "openvpn3Profiles", "openvpnHasSnapshot", "openvpnFailed");
const lastProfiles = JSON.stringify(network.openvpn3Profiles);
assert.equal(network.acceptConfigs("{}", 0), true);
network.acceptSessions("malformed", 0);
assert.equal(JSON.stringify(network.openvpn3Profiles), lastProfiles, "configs cannot partially replace a VPN snapshot");
network.acceptSessions("No sessions available", 0);
assert.equal(network.openvpn3Profiles.length, 0);
assert.equal(network.openvpnFailed, false);
const privacy = backend("Privacy", { cameraPowered: false, cameraPowerFailed: false });
assert.equal(privacy.cameraPowerPath("/sys/class/video4linux/video0"), "/sys/class/video4linux/video0/device/../power/runtime_status");
privacy.acceptCameraPowerStates(["suspended", "active"]);
assert.equal(privacy.cameraPowered, true, "an active USB camera is in use");
privacy.acceptCameraPowerStates(["garbage"]);
assert.equal(privacy.cameraPowerFailed, true);
assert.equal(privacy.cameraPowered, true, "unexpected states preserve the last known power state");
privacy.acceptCameraPowerStates(["resuming", ""]);
assert.equal(privacy.cameraPowered, false, "brief resumes for device queries do not count as use");
assert.equal(privacy.cameraPowerFailed, false, "devices without a readable power state are skipped");
privacy.Pipewire = { ready: true };
privacy.observedMicApps = ["microphone-app"];
privacy.observedScreenApps = ["screen-app"];
privacy.observedCameraApps = ["camera-app"];
privacy.updateCaptureSnapshots();
privacy.Pipewire.ready = false;
privacy.observedMicApps = [];
privacy.observedScreenApps = [];
privacy.observedCameraApps = [];
privacy.updateCaptureSnapshots();
assert.equal(privacy.micApps[0], "microphone-app", "PipeWire outages preserve last known capture state");
assert.equal(privacy.scrApps[0], "screen-app");
assert.equal(privacy.camApps[0], "camera-app");
privacy.Pipewire.ready = true;
privacy.updateCaptureSnapshots();
assert.equal(privacy.micApps.length, 0, "successful empty capture state replaces stale activity");

// Real QML subprocess handlers, all commands mocked. No host actions or scans.
const temporary = await mkdtemp(path.join(tmpdir(), "query-errors-implementation-"));
try {
    const binaries = path.join(temporary, "bin");
    await mkdir(binaries);
    for (const name of names) {
        // Suppress periodic timers in this isolated copy so each test phase has
        // exactly one explicit refresh. Startup snapshots still run normally.
        await writeFile(path.join(temporary, `Shared${name}Provider.qml`), sources[name].replace(/running: true/g, "running: false")
            .replaceAll("/sys/class/video4linux", path.join(temporary, "video4linux")).replaceAll("/dev/v4l/by-path", path.join(temporary, "v4l")));
    }
    for (const name of ["PrivacyWidget", "DockerWidget", "NetworkWidget", "TodoWidget", "SystemdFailedUnits", "SessionTimeWidget", "BarPill", "BarTooltip", "PopupWidget", "BarState"])
        await copyFile(path.join(directory, `${name}.qml`), path.join(temporary, `${name}.qml`));
    const script = `#!/bin/sh
mode=$(head --lines 1 "$QUERY_ERROR_DIRECTORY/mode")
name=\${0##*/}
case "$name $1" in
 'docker events'|'nmcli monitor') sleep 20; exit 0;;
 'docker stop'|'todo.sh add'|'nmcli connection'|'openvpn3 session-start') exit 9;;
esac
if [ "$mode" = nonzero ]; then exit 7; fi
if [ "$mode" = malformed ]; then printf 'garbage\\n'; exit 0; fi
case "$name $1" in
 'docker ps') [ "$mode" = empty ] || printf '%s\\n' '${docker}' ;;
 'systemctl --user') if [ "$mode" = empty ]; then printf '[]\\n'; else printf '%s\\n' '${unit}'; fi ;;
 'session-time ') printf '01:23\\n' ;;
 'todo.sh ls') [ "$mode" = empty ] || printf '1 (A) test task\\n' ;;
 'nmcli --terse') [ "$mode" = empty ] || printf 'test-vpn:uuid:vpn:tun0\\n' ;;
 'openvpn3 configs-list') if [ "$mode" = empty ]; then printf '{}\\n'; else printf '%s\\n' '${configs}'; fi ;;
 'openvpn3 sessions-list') if [ "$mode" = empty ]; then printf 'No sessions available\\n'; else printf 'Path: /net/openvpn/v3/sessions/test\\nConfig name: test-vpn\\n'; fi ;;
esac
exit 0
`;
    for (const name of ["docker", "systemctl", "session-time", "todo.sh", "nmcli", "openvpn3"])
        await writeFile(path.join(binaries, name), script, { mode: 0o755 });
    await writeFile(path.join(temporary, "mode"), "nonzero\n");
    await writeFile(path.join(binaries, "query-error-mode"), '#!/bin/sh\nprintf "%s\\n" "$1" > "$QUERY_ERROR_DIRECTORY/mode"\n', { mode: 0o755 });
    await writeFile(path.join(temporary, "shell.qml"), `import Quickshell
import Quickshell.Io
import QtQuick
ShellRoot {
    id: root
    property int phase: 0
    property var providers: [SharedDockerProvider, SharedSystemdProvider, SharedSessionProvider, SharedTodoProvider, SharedNetworkProvider, SharedPrivacyProvider]
    Component { PrivacyWidget { barWindow: null } }
    Component { DockerWidget { barWindow: null } }
    Component { NetworkWidget { barWindow: null } }
    Component { TodoWidget { barWindow: null } }
    Component { SystemdFailedUnits {} }
    Component { SessionTimeWidget {} }
    function check(condition, message) { if (!condition) { console.error("QUERY_ERROR_FAILED", phase, message); Qt.quit(); } }
    function refresh() {
        SharedDockerProvider.refresh(); SharedSystemdProvider.refresh(); SharedSessionProvider.refresh();
        SharedTodoProvider.refresh(); SharedNetworkProvider.refreshNm(); SharedNetworkProvider.refreshOpenvpn(); SharedPrivacyProvider.refresh();
    }
    Process {
        id: mode
        onExited: root.refresh()
    }
    Component.onCompleted: refresh()
    Timer {
        interval: 800; running: true; repeat: true
        onTriggered: {
            const expected = ["unavailable", "ready", "stale", "stale", "ready", "stale", "ready"][root.phase];
            const statuses = [SharedDockerProvider.status, SharedSystemdProvider.status, SharedTodoProvider.status, SharedNetworkProvider.nmStatus, SharedNetworkProvider.openvpnStatus];
            for (const status of statuses) root.check(status === expected, "status " + status + " expected " + expected);
            if (root.phase === 2 || root.phase === 3) root.check(SharedDockerProvider.containers.length === 1, "last known activity");
            if (root.phase === 4 || root.phase === 5) root.check(SharedDockerProvider.containers.length === 0 && SharedTodoProvider.tasks.length === 0 && SharedNetworkProvider.openvpn3Profiles.length === 0, "successful empty/stale empty");
            if (root.phase === 6) {
                root.check(SharedDockerProvider.actionFailed && SharedTodoProvider.actionFailed && SharedNetworkProvider.nmActionFailed && SharedNetworkProvider.openvpnActionFailed, "action failures retained across successful queries");
                console.log("QUERY_ERROR_PASSED"); Qt.quit(); return;
            }
            root.phase++;
            mode.command = ["query-error-mode", ["nonzero", "valid", "malformed", "nonzero", "empty", "nonzero", "valid"][root.phase]];
            mode.running = true;
            if (root.phase === 2) {
                SharedDockerProvider.stopContainer("abc"); SharedTodoProvider.addTask("draft");
                SharedNetworkProvider.nmVpnConnect("uuid"); SharedNetworkProvider.openvpn3Connect("/config/test");
            }
        }
    }
}
`);
    const result = spawnSync("quickshell", ["--path", path.join(temporary, "shell.qml"), "--no-color"], {
        encoding: "utf8", timeout: 10000,
        env: { ...process.env, QT_QPA_PLATFORM: "offscreen", PATH: `${binaries}:${process.env.PATH}`, QUERY_ERROR_DIRECTORY: temporary },
    });
    const output = result.stdout + result.stderr;
    assert.equal(result.error, undefined, output);
    assert.match(output, /QUERY_ERROR_PASSED/, output);
    assert.doesNotMatch(output, /QUERY_ERROR_FAILED|Failed to load configuration|ReferenceError|TypeError|Binding loop/, output);
    console.log("Query error tests passed: parsing, unavailable/stale/empty/recovery, mocked QML subprocess/action failures, and camera power states.");
} finally {
    await rm(temporary, { recursive: true, force: true });
}
