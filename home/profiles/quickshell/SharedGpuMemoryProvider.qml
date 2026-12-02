pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

Singleton {
    id: root

    property var lowestHeadroomGpu: null

    function acceptSnapshot(output, exitCode, exitStatus) {
        let lowestHeadroom = null;
        if (exitCode === 0 && exitStatus === 0) {
            for (const line of output.trim().split("\n")) {
                const fields = line.split(",").map(field => field.trim());
                if (fields.length !== 3 || !fields.every(field => /^\d+$/.test(field))) continue;

                const [index, freeMiB, totalMiB] = fields.map(Number);
                if (totalMiB <= 0 || freeMiB > totalMiB) continue;

                const freeFraction = freeMiB / totalMiB;
                if (!lowestHeadroom || freeFraction < lowestHeadroom.freeFraction)
                    lowestHeadroom = { index, freeMiB, totalMiB, freeFraction };
            }
        }
        lowestHeadroomGpu = lowestHeadroom;
    }

    Process {
        id: sample
        command: ["timeout", "4", "nvidia-smi", "--query-gpu=index,memory.free,memory.total", "--format=csv,noheader,nounits"]
        stdout: StdioCollector { id: sampleOutput }
        onExited: (exitCode, exitStatus) => root.acceptSnapshot(sampleOutput.text, exitCode, exitStatus)
    }

    Timer {
        interval: 5000
        repeat: true
        running: true
        triggeredOnStart: true
        onTriggered: if (!sample.running) sample.running = true
    }
}
