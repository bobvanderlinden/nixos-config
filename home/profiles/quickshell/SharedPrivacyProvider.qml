pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import QtQuick
import Qt.labs.folderlistmodel

Singleton {
    id: root

    PwObjectTracker {
        objects: Pipewire.ready ? [...Pipewire.nodes.values, ...Pipewire.links.values] : []
    }

    // These bindings observe node properties and link states, not a polling timer.
    readonly property var observedMicApps: captureApps(false)
    readonly property var observedScreenApps: captureApps(true)
    readonly property var observedCameraApps: cameraApps()
    property var micApps: []
    property var scrApps: []
    property var camApps: []
    onObservedMicAppsChanged: updateCaptureSnapshots()
    onObservedScreenAppsChanged: updateCaptureSnapshots()
    onObservedCameraAppsChanged: updateCaptureSnapshots()
    function updateCaptureSnapshots() {
        if (!Pipewire.ready) return;
        micApps = observedMicApps;
        scrApps = observedScreenApps;
        camApps = observedCameraApps;
    }
    Connections {
        target: Pipewire
        function onReadyChanged() { root.updateCaptureSnapshots(); }
    }
    Component.onCompleted: updateCaptureSnapshots()
    readonly property bool micActive: micApps.length > 0
    readonly property bool scrActive: scrApps.length > 0
    // The USB power state shows whether a camera streams, including for apps
    // that bypass PipeWire. PipeWire only adds the names of its own clients.
    property bool cameraPowered: false
    property bool cameraPowerFailed: false
    property var cameraPowerPaths: []
    property bool cameraClassesReloading: false
    readonly property bool camActive: cameraPowered || camApps.length > 0
    readonly property bool pipewireUnavailable: !Pipewire.ready
    readonly property string cameraClassDirectory: "/sys/class/video4linux"
    readonly property string cameraLinksDirectory: "/dev/v4l/by-path"

    // "device" links to the USB interface, so ".." is the USB device that holds
    // the power state. FileView resolves ".." after following the link, like
    // the kernel does. Several video nodes can share one USB device.
    function cameraPowerPath(videoDevicePath) {
        return videoDevicePath + "/device/../power/runtime_status";
    }

    // Metadata queries pass through "resuming" for a moment and never reach
    // "active", so only "active" counts as use. Empty states come from devices
    // without a USB parent or that disappeared, and are skipped. Unexpected
    // states keep the last known power state and report it as unavailable.
    function acceptCameraPowerStates(states) {
        const known = states.filter(state => state !== "");
        if (known.some(state => !/^(active|resuming|suspended|suspending|error|unsupported)$/.test(state))) {
            cameraPowerFailed = true;
            return;
        }
        cameraPowered = known.indexOf("active") >= 0;
        cameraPowerFailed = false;
    }

    function appName(node) {
        const properties = node.properties || {};
        return properties["application.name"] || node.nickname || node.name || "";
    }

    // Apps that open /dev/video* directly bypass PipeWire and are not listed.
    function cameraApps() {
        if (!Pipewire.ready) return [];
        const apps = [];
        for (const link of Pipewire.links.values) {
            if (!link || link.state !== PwLinkState.Active || !link.source || !link.target) continue;
            const properties = link.source.properties || {};
            if (properties["media.class"] !== "Video/Source") continue;
            const api = properties["device.api"];
            if (api !== "v4l2" && api !== "libcamera") continue;
            const name = appName(link.target);
            if (name && apps.indexOf(name) === -1) apps.push(name);
        }
        return apps;
    }

    function captureApps(screenCapture) {
        if (!Pipewire.ready) return [];
        const nodes = Pipewire.nodes.values;
        const links = Pipewire.links.values;
        const apps = [];
        for (const node of nodes) {
            if (!node || !node.properties) continue;
            const linked = links.some(link => link && link.state === PwLinkState.Active
                && (link.source === node || link.target === node));
            if (!linked) continue;
            const properties = node.properties;
            const mediaClass = properties["media.class"] || "";
            if (screenCapture) {
                if (mediaClass.indexOf("Video") === -1 || mediaClass.indexOf("Audio") >= 0) continue;
                const mediaName = (properties["media.name"] || "").toLowerCase();
                if (!/^(xdph-streaming|gsr-default|game capture|screen|desktop|display|cast|webrtc)/.test(mediaName)
                    && !/screen-cast|screen-capture|desktop-capture|monitor-capture|window-capture|game-capture/.test(mediaName)) continue;
            } else {
                if (!node.isStream || !node.audio || node.isSink || mediaClass !== "Stream/Input/Audio") continue;
                if (properties["stream.capture.sink"] === "true") continue;
            }
            const name = appName(node);
            if (name && apps.indexOf(name) === -1) apps.push(name);
        }
        return apps;
    }

    function refresh() { readCameraPower(); }

    // Skip the empty list that a reload shows before it finishes, so a camera
    // in use does not disappear for a moment when another one is plugged in.
    function updateCameraPowerPaths() {
        if (cameraClassesReloading || cameraClasses.status !== FolderListModel.Ready) return;
        const paths = [];
        for (let index = 0; index < cameraClasses.count; index++) {
            if (cameraClasses.get(index, "fileName").startsWith("video"))
                paths.push(cameraPowerPath(cameraClasses.get(index, "filePath")));
        }
        if (JSON.stringify(paths) !== JSON.stringify(cameraPowerPaths)) cameraPowerPaths = paths;
        readCameraPower();
    }

    function readCameraPower() {
        const states = [];
        for (const view of cameraPowerViews.instances) {
            view.reload();
            states.push(view.text().trim());
        }
        acceptCameraPowerStates(states);
    }

    // sysfs does not notify about new entries, so the class directory is only
    // listed again when udev changes the device links in /dev, which inotify
    // reports. Clearing the folder forces FolderListModel to list it again.
    FolderListModel {
        id: cameraClasses
        folder: "file://" + root.cameraClassDirectory
        showDirs: true
        showFiles: false
        showDotAndDotDot: false
        onCountChanged: root.updateCameraPowerPaths()
        onStatusChanged: {
            if (status === FolderListModel.Ready) root.cameraClassesReloading = false;
            root.updateCameraPowerPaths();
        }
    }
    FolderListModel {
        folder: "file://" + root.cameraLinksDirectory
        showDirs: false
        onCountChanged: {
            // The count drops to 0 while the status still reads Ready.
            root.cameraClassesReloading = true;
            cameraClasses.folder = "";
            cameraClasses.folder = "file://" + root.cameraClassDirectory;
        }
    }

    // sysfs power files do not emit change notifications, so poll them. The
    // reads block, which takes microseconds for sysfs and keeps them in order.
    Variants {
        id: cameraPowerViews
        model: root.cameraPowerPaths
        FileView {
            required property string modelData
            path: modelData
            blockAllReads: true
            printErrors: false
        }
    }
    Timer {
        interval: 2000
        repeat: true
        running: true
        onTriggered: root.readCameraPower()
    }
}
