import QtQuick
import Quickshell.Io

Process {
  id: collector
  required property string scriptPath
  signal result(string raw)

  // Bound the pipe before Quickshell buffers it. One extra byte detects
  // overflow, even if the first 2 MiB happen to be valid JSON.
  command: ["timeout", "-k", "1s", "7s", "bash", "-o", "pipefail", "-c",
            'python3 "$1" | head -c 2097153', "ai-tokens", scriptPath]
  running: false
  stdout: StdioCollector {
    waitForEnd: true
    onStreamFinished: collector.result(text)
  }
}
