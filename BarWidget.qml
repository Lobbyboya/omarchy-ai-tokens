import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "io.github.lobbyboya.ai-tokens"
  visible: !root.embeddedInAgentPriority
  implicitWidth: root.embeddedInAgentPriority ? 0 : button.implicitWidth
  implicitHeight: root.embeddedInAgentPriority ? 0 : button.implicitHeight

  property bool popupOpen: false
  property bool loading: false
  property int selectedIndex: 0
  property var payload: null
  property double lastRefreshMs: 0
  property string hoveredDate: ""
  property real hoveredTokens: -1

  // Auto-unification: if io.github.lobbyboya.agent-priority is installed and
  // active on the bar, it embeds TokenHeatmapSection.qml inside its own panel,
  // so this standalone bar button hides itself to avoid a duplicate bar icon.
  readonly property string homeDir: Quickshell.env("HOME") || ""
  readonly property string shellConfigPath: (Quickshell.env("XDG_CONFIG_HOME") || (homeDir + "/.config")) + "/omarchy/shell.json"
  readonly property string agentPriorityId: "io.github.lobbyboya.agent-priority"
  readonly property string agentPriorityManifestPath: {
    var u = String(Qt.resolvedUrl("../" + agentPriorityId + "/manifest.json"))
    return u.indexOf("file://") === 0 ? u.slice(7) : u
  }
  property bool agentPriorityInstalled: false
  property bool agentPriorityActiveInShell: false
  readonly property bool embeddedInAgentPriority: agentPriorityInstalled && agentPriorityActiveInShell

  function parseAgentPriorityActive(raw) {
    if (!raw || raw.length > 512 * 1024) return false
    try {
      var cfg = JSON.parse(raw)
      if (!cfg || typeof cfg !== "object") return false
      var disabled = Array.isArray(cfg.disabledPlugins) ? cfg.disabledPlugins : []
      if (disabled.indexOf(root.agentPriorityId) !== -1) return false
      var layout = cfg.bar && cfg.bar.layout
      if (!layout || typeof layout !== "object") return false
      var sections = Object.keys(layout)
      for (var i = 0; i < sections.length; i++) {
        var arr = layout[sections[i]]
        if (!Array.isArray(arr)) continue
        for (var j = 0; j < arr.length; j++) {
          if (arr[j] && arr[j].id === root.agentPriorityId) return true
        }
      }
    } catch (e) {
      return false
    }
    return false
  }

  onEmbeddedInAgentPriorityChanged: {
    if (embeddedInAgentPriority) {
      popupOpen = false
    } else if (!payload) {
      refresh(true)
    }
  }

  readonly property var providers: (payload && payload.providers && payload.providers.length > 0) ? payload.providers : []
  readonly property var currentProvider: (providers.length > 0)
    ? providers[Math.max(0, Math.min(selectedIndex, providers.length - 1))]
    : null

  readonly property string scriptPath: {
    var u = String(Qt.resolvedUrl("collect_tokens.py"))
    return u.indexOf("file://") === 0 ? u.slice(7) : u
  }

  function close() {
    popupOpen = false
  }

  function sanitizePlain(text) {
    return String(text || "").replace(/[<>&\x00-\x1f]/g, "")
  }

  function formatIsoDate(isoDate, fallback) {
    if (!isoDate || typeof isoDate !== "string") return String(fallback || "")
    var parts = isoDate.split("-")
    if (parts.length !== 3) return String(fallback || isoDate)
    var dt = new Date(Number(parts[0]), Number(parts[1]) - 1, Number(parts[2]))
    if (isNaN(dt.getTime())) return String(fallback || isoDate)
    return dt.toLocaleDateString(Qt.locale(Commons.I18n.formatLocale), Locale.ShortFormat)
  }

  function formatMonthLabel(monthNum, fallback) {
    var m = Number(monthNum)
    if (m >= 1 && m <= 12) {
      var loc = Qt.locale(Commons.I18n.formatLocale)
      return loc.monthName(m - 1, Locale.ShortFormat)
    }
    return String(fallback || "")
  }

  function formatTokens(n) {
    var v = Number(n) || 0
    if (v >= 1000000000) return Commons.I18n.formatNumber(v / 1000000000, 1) + "B"
    if (v >= 1000000) return Commons.I18n.formatNumber(v / 1000000, 1) + "M"
    if (v >= 1000) return Commons.I18n.formatNumber(v / 1000, 1) + "K"
    return Commons.I18n.formatNumber(v, 0)
  }

  function refresh(force) {
    if (collector.running) return
    var now = Date.now()
    if (!force && lastRefreshMs > 0 && (now - lastRefreshMs) < 15000) return
    loading = true
    collector.running = true
  }

  function applyPayload(raw) {
    loading = false
    lastRefreshMs = Date.now()
    if (!raw || raw.length > 2 * 1024 * 1024) return
    try {
      var parsed = JSON.parse(raw)
      if (!parsed || typeof parsed !== "object" || !Array.isArray(parsed.providers)) return
      payload = parsed
      if (selectedIndex >= parsed.providers.length) selectedIndex = 0
      hoveredDate = ""
      hoveredTokens = -1
      heatmapCanvas.requestPaint()
    } catch (e) {
      console.warn("io.github.lobbyboya.ai-tokens: failed to parse collector output", e)
    }
  }

  onSelectedIndexChanged: {
    hoveredDate = ""
    hoveredTokens = -1
    heatmapCanvas.requestPaint()
  }

  onPopupOpenChanged: {
    if (popupOpen) {
      refresh(false)
      heatmapCanvas.requestPaint()
    }
  }

  Component.onCompleted: {
    if (!root.embeddedInAgentPriority) refresh(true)
  }

  FileView {
    id: agentPriorityManifestFile
    path: root.agentPriorityManifestPath
    watchChanges: true
    printErrors: false
    onLoaded: root.agentPriorityInstalled = true
    onLoadFailed: root.agentPriorityInstalled = false
    onFileChanged: reload()
  }

  FileView {
    id: shellConfigFile
    path: root.shellConfigPath
    watchChanges: true
    printErrors: false
    onLoaded: root.agentPriorityActiveInShell = root.parseAgentPriorityActive(text())
    onLoadFailed: root.agentPriorityActiveInShell = false
    onFileChanged: reload()
  }

  Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: collector
    running: false
    command: ["python3", root.scriptPath]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyPayload(text)
    }

    onExited: function(code) {
      if (code !== 0) root.loading = false
    }
  }

  Timer {
    interval: 300000
    running: !root.embeddedInAgentPriority
    repeat: true
    onTriggered: root.refresh(true)
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: {
      var today = root.payload ? (Number(root.payload.todayTotalTokens) || 0) : 0
      return today > 0 ? ("\u{F06A9} " + root.formatTokens(today)) : "\u{F06A9}"
    }
    tooltipText: root.payload
      ? root.sanitizePlain(
          strings.t("tooltip")
            .arg(root.formatTokens(root.payload.todayTotalTokens))
            .arg(root.formatTokens(root.payload.lifetimeTotalTokens))
        )
      : root.sanitizePlain(strings.t("tooltip.empty"))
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.refresh(true)
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(650))
    contentHeight: popup.fittedContentHeight(mainColumn.implicitHeight)

    readonly property color fg: Commons.Color.popups.text
    readonly property color mutedFg: Util.alpha(Commons.Color.popups.text, 0.56)
    readonly property color subtleFg: Util.alpha(Commons.Color.popups.text, 0.36)
    readonly property color dividerColor: Util.alpha(Commons.Color.popups.text, 0.14)
    readonly property color accentColor: Commons.Color.accent
    readonly property color warmColor: Commons.Color.warning

    Column {
      id: mainColumn
      width: parent.width
      spacing: Style.space(12)

      // ---- Header: Title + Refresh + Provider Tabs
      Column {
        width: parent.width
        spacing: Style.space(8)

        Row {
          width: parent.width
          spacing: Style.space(8)

          PlainText {
            text: {
              var t = strings.t("title")
              var p = root.currentProvider
              if (p && p.tier && p.tier.length > 0) return t + " · " + p.tier
              return t
            }
            font.pixelSize: Style.font.subtitle
            font.bold: true
            color: popup.fg
            width: parent.width - refreshBtn.width - Style.space(8)
            elide: Text.ElideRight
          }

          Rectangle {
            id: refreshBtn
            width: refreshLabel.implicitWidth + Style.space(14)
            height: Style.space(22)
            radius: Style.space(4)
            color: refreshArea.containsMouse ? Util.alpha(popup.fg, 0.14) : Util.alpha(popup.fg, 0.06)
            Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

            PlainText {
              id: refreshLabel
              anchors.centerIn: parent
              text: root.loading ? strings.t("footer.loading") : ("\u{F0450} " + strings.t("footer.refresh"))
              font.pixelSize: Style.font.caption
              color: popup.mutedFg
            }

            MouseArea {
              id: refreshArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.refresh(true)
            }
          }
        }

        // Provider filter tabs (1 All, 2 Gemini (AGY), 3 Claude, 4 Codex, ...)
        Flow {
          width: parent.width
          spacing: Style.space(6)

          Repeater {
            model: root.providers
            delegate: Rectangle {
              required property var modelData
              required property int index
              readonly property bool selected: index === root.selectedIndex

              width: tabText.implicitWidth + Style.space(14)
              height: Style.space(24)
              radius: Style.space(4)
              color: selected
                ? Util.alpha(popup.fg, 0.18)
                : (tabMouse.containsMouse ? Util.alpha(popup.fg, 0.09) : "transparent")
              border.width: selected ? 1 : 0
              border.color: Util.alpha(popup.fg, 0.25)
              Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

              PlainText {
                id: tabText
                anchors.centerIn: parent
                text: String(index + 1) + " " + (modelData.id === "all" ? strings.t("tab.all") : String(modelData.name || modelData.id || ""))
                font.pixelSize: Style.font.caption
                font.bold: selected
                color: selected ? popup.fg : popup.mutedFg
              }

              MouseArea {
                id: tabMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.selectedIndex = index
              }
            }
          }
        }

        Rectangle {
          width: parent.width
          height: 1
          color: popup.dividerColor
        }
      }

      // ---- Empty state
      PlainText {
        visible: !root.currentProvider
        width: parent.width
        text: root.loading ? strings.t("footer.loading") : strings.t("empty")
        color: popup.mutedFg
        horizontalAlignment: Text.AlignHCenter
      }

      // ---- KPI Strip (5 columns, Codex Overview style)
      Row {
        id: kpiRow
        visible: !!root.currentProvider
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: root.currentProvider ? [
            { value: root.formatTokens(root.currentProvider.lifetimeTokens), label: strings.t("kpi.lifetime") },
            { value: root.formatTokens(root.currentProvider.peakTokens), label: strings.t("kpi.peak") },
            { value: root.formatTokens(root.currentProvider.todayTokens), label: strings.t("kpi.today") },
            { value: strings.tn("days", root.currentProvider.currentStreak || 0).arg(Commons.I18n.formatNumber(root.currentProvider.currentStreak || 0, 0)), label: strings.t("kpi.currentStreak") },
            { value: strings.tn("days", root.currentProvider.longestStreak || 0).arg(Commons.I18n.formatNumber(root.currentProvider.longestStreak || 0, 0)), label: strings.t("kpi.longestStreak") }
          ] : []

          delegate: Column {
            required property var modelData
            width: Math.floor((kpiRow.width - Style.space(24)) / 5)
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: modelData.value
              font.pixelSize: Style.font.subtitle
              font.bold: true
              color: popup.fg
              elide: Text.ElideRight
            }

            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: modelData.label
              font.pixelSize: Style.font.caption
              color: popup.mutedFg
              elide: Text.ElideRight
            }
          }
        }
      }

      // ---- Heatmap Section: Token activity (Last 12 months)
      Column {
        visible: !!root.currentProvider
        width: parent.width
        spacing: Style.space(6)

        Column {
          width: parent.width
          spacing: Style.space(1)

          PlainText {
            text: strings.t("activity.title")
            font.pixelSize: Style.font.body
            font.bold: true
            color: popup.fg
          }

          PlainText {
            text: strings.t("activity.subtitle")
            font.pixelSize: Style.font.caption
            color: popup.mutedFg
          }
        }

        // Heatmap grid container
        Item {
          id: heatmapBox
          width: parent.width
          readonly property int dayLabelWidth: Style.space(24)
          readonly property int weeksCount: (root.currentProvider && root.currentProvider.heatmap) ? (root.currentProvider.heatmap.weeks || 52) : 52
          readonly property real cellStep: Math.max(8, Math.floor((width - dayLabelWidth) / weeksCount))
          readonly property real cellSize: Math.max(6, cellStep - 2)
          readonly property int monthHeaderHeight: Style.space(16)
          height: monthHeaderHeight + cellStep * 7 + Style.space(2)

          // Month labels row
          Item {
            x: heatmapBox.dayLabelWidth
            y: 0
            width: heatmapBox.width - heatmapBox.dayLabelWidth
            height: heatmapBox.monthHeaderHeight

            Repeater {
              model: (root.currentProvider && root.currentProvider.heatmap && root.currentProvider.heatmap.months)
                ? root.currentProvider.heatmap.months
                : []
              delegate: PlainText {
                required property var modelData
                x: (modelData.col || 0) * heatmapBox.cellStep
                y: 0
                text: root.formatMonthLabel(modelData.month, modelData.label)
                font.pixelSize: Style.font.caption
                color: popup.mutedFg
              }
            }
          }

          // Weekday labels (Su..Sa)
          Column {
            x: 0
            y: heatmapBox.monthHeaderHeight
            width: heatmapBox.dayLabelWidth
            Repeater {
              model: [
                strings.t("weekday.su"),
                strings.t("weekday.mo"),
                strings.t("weekday.tu"),
                strings.t("weekday.we"),
                strings.t("weekday.th"),
                strings.t("weekday.fr"),
                strings.t("weekday.sa")
              ]
              delegate: Item {
                required property string modelData
                width: heatmapBox.dayLabelWidth
                height: heatmapBox.cellStep
                PlainText {
                  anchors.verticalCenter: parent.verticalCenter
                  text: modelData
                  font.pixelSize: Style.font.caption
                  color: popup.mutedFg
                }
              }
            }
          }

          // 52x7 Heatmap Canvas (single lightweight paint surface)
          Canvas {
            id: heatmapCanvas
            x: heatmapBox.dayLabelWidth
            y: heatmapBox.monthHeaderHeight
            width: heatmapBox.weeksCount * heatmapBox.cellStep
            height: 7 * heatmapBox.cellStep

            function colorForLevel(lvl) {
              if (lvl < 0) return "transparent"
              if (lvl === 0) return Util.alpha(popup.fg, 0.08)
              if (lvl === 1) return Util.alpha(popup.warmColor, 0.30)
              if (lvl === 2) return Util.alpha(popup.warmColor, 0.55)
              if (lvl === 3) return Util.alpha(popup.warmColor, 0.78)
              return popup.warmColor
            }

            onPaint: {
              var ctx = getContext("2d")
              ctx.clearRect(0, 0, width, height)
              var hm = root.currentProvider ? root.currentProvider.heatmap : null
              if (!hm || !hm.cells) return
              var cells = hm.cells
              var step = heatmapBox.cellStep
              var sz = heatmapBox.cellSize
              var r = Math.min(2, sz * 0.25)

              for (var i = 0; i < cells.length; i++) {
                var c = cells[i]
                if (!c || c.l < 0) continue
                var col = Math.floor(i / 7)
                var row = i % 7
                var cx = col * step
                var cy = row * step
                ctx.fillStyle = colorForLevel(c.l)
                ctx.beginPath()
                ctx.roundedRect(cx, cy, sz, sz, r, r)
                ctx.fill()
              }
            }

            Connections {
              target: Commons.Color
              function onAccentChanged() { heatmapCanvas.requestPaint() }
              function onWarningChanged() { heatmapCanvas.requestPaint() }
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              onPositionChanged: function(mouse) {
                var hm = root.currentProvider ? root.currentProvider.heatmap : null
                if (!hm || !hm.cells) return
                var col = Math.floor(mouse.x / heatmapBox.cellStep)
                var row = Math.floor(mouse.y / heatmapBox.cellStep)
                if (col < 0 || col >= heatmapBox.weeksCount || row < 0 || row >= 7) {
                  root.hoveredDate = ""
                  root.hoveredTokens = -1
                  return
                }
                var idx = col * 7 + row
                if (idx >= 0 && idx < hm.cells.length && hm.cells[idx].l >= 0) {
                  root.hoveredDate = String(hm.cells[idx].d || "")
                  root.hoveredTokens = Number(hm.cells[idx].t) || 0
                } else {
                  root.hoveredDate = ""
                  root.hoveredTokens = -1
                }
              }
              onExited: {
                root.hoveredDate = ""
                root.hoveredTokens = -1
              }
            }
          }
        }

        // Legend + Hover readout
        Row {
          width: parent.width
          spacing: Style.space(6)

          Row {
            id: legendRow
            spacing: Style.space(4)

            PlainText {
              text: strings.t("activity.less")
              font.pixelSize: Style.font.caption
              color: popup.mutedFg
            }

            Repeater {
              model: [0, 1, 2, 3, 4]
              delegate: Rectangle {
                required property int modelData
                width: Style.space(9)
                height: Style.space(9)
                anchors.verticalCenter: parent.verticalCenter
                radius: 2
                color: heatmapCanvas.colorForLevel(modelData)
              }
            }

            PlainText {
              text: strings.t("activity.more")
              font.pixelSize: Style.font.caption
              color: popup.mutedFg
            }
          }

          PlainText {
            width: parent.width - legendRow.implicitWidth - Style.space(6)
            horizontalAlignment: Text.AlignRight
            font.pixelSize: Style.font.caption
            color: root.hoveredDate.length > 0 ? popup.fg : popup.subtleFg
            elide: Text.ElideLeft
            text: {
              if (root.hoveredDate.length === 0) return ""
              if (root.hoveredTokens > 0) {
                return strings.t("activity.hover")
                  .arg(root.hoveredDate)
                  .arg(root.formatTokens(root.hoveredTokens))
              }
              return strings.t("activity.hoverZero").arg(root.hoveredDate)
            }
          }
        }
      }

      // ---- Divider
      Rectangle {
        visible: !!root.currentProvider
        width: parent.width
        height: 1
        color: popup.dividerColor
      }

      // ---- Two-column Insights & Breakdown (Codex style)
      Row {
        id: detailRow
        visible: !!root.currentProvider
        width: parent.width
        spacing: Style.space(20)
        readonly property real colWidth: Math.floor((width - spacing) / 2)

        // Left column: Activity insights + Rate limits
        Column {
          width: detailRow.colWidth
          spacing: Style.space(6)

          PlainText {
            text: strings.t("insights.title")
            font.pixelSize: Style.font.body
            font.bold: true
            color: popup.fg
          }

          Repeater {
            model: root.currentProvider ? [
              { label: strings.t("insights.chats"), value: Commons.I18n.formatNumber(root.currentProvider.totalSessions || 0, 0) },
              { label: strings.t("insights.prompts"), value: Commons.I18n.formatNumber(root.currentProvider.totalPrompts || 0, 0) },
              { label: strings.t("insights.activeDays"), value: Commons.I18n.formatNumber(root.currentProvider.activeDays || 0, 0) },
              { label: strings.t("insights.cacheHit"), value: Commons.I18n.formatNumber(root.currentProvider.cacheHitPct || 0, 1) + "%" },
              { label: strings.t("insights.output"), value: root.formatTokens(root.currentProvider.outputTokens || 0) }
            ] : []

            delegate: Row {
              required property var modelData
              width: detailRow.colWidth

              PlainText {
                width: parent.width * 0.62
                text: modelData.label
                font.pixelSize: Style.font.caption
                color: popup.mutedFg
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width * 0.38
                horizontalAlignment: Text.AlignRight
                text: modelData.value
                font.pixelSize: Style.font.caption
                color: popup.fg
                elide: Text.ElideLeft
              }
            }
          }

          // Rate limits (when available on the selected provider)
          Column {
            visible: !!(root.currentProvider && root.currentProvider.limits && root.currentProvider.limits.length > 0)
            width: parent.width
            topPadding: Style.space(4)
            spacing: Style.space(4)

            PlainText {
              text: strings.t("insights.limits")
              font.pixelSize: Style.font.caption
              font.bold: true
              color: popup.mutedFg
            }

            Repeater {
              model: (root.currentProvider && root.currentProvider.limits) ? root.currentProvider.limits : []
              delegate: Column {
                required property var modelData
                readonly property real pct: Math.max(0, Math.min(1, Number(modelData.percent) || 0))
                width: detailRow.colWidth
                spacing: Style.space(2)

                Row {
                  width: parent.width
                  PlainText {
                    width: parent.width * 0.72
                    text: String(modelData.label || "")
                    font.pixelSize: Style.font.caption
                    color: popup.mutedFg
                    elide: Text.ElideRight
                  }
                  PlainText {
                    width: parent.width * 0.28
                    horizontalAlignment: Text.AlignRight
                    text: Commons.I18n.formatNumber(pct * 100, 0) + "%"
                    font.pixelSize: Style.font.caption
                    color: pct >= 0.85 ? Commons.Color.urgent : popup.fg
                  }
                }

                Rectangle {
                  width: parent.width
                  height: Style.space(4)
                  radius: Style.space(2)
                  color: Util.alpha(popup.fg, 0.10)

                  Rectangle {
                    width: Math.max(pct > 0 ? Style.space(4) : 0, parent.width * pct)
                    height: parent.height
                    radius: parent.radius
                    color: pct >= 0.85 ? Commons.Color.urgent : popup.warmColor
                    Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                  }
                }
              }
            }
          }
        }

        // Right column: Providers (on All tab) + Most used models
        Column {
          width: detailRow.colWidth
          spacing: Style.space(8)

          // Connected providers breakdown on "All" tab
          Column {
            visible: !!(root.currentProvider && root.currentProvider.id === "all" && root.currentProvider.providerBreakdown && root.currentProvider.providerBreakdown.length > 0)
            width: parent.width
            spacing: Style.space(5)

            PlainText {
              text: strings.t("breakdown.providers")
              font.pixelSize: Style.font.body
              font.bold: true
              color: popup.fg
            }

            Repeater {
              model: (root.currentProvider && root.currentProvider.providerBreakdown) ? root.currentProvider.providerBreakdown.slice(0, 5) : []
              delegate: Item {
                required property var modelData
                required property int index
                readonly property real share: (root.currentProvider && root.currentProvider.lifetimeTokens > 0)
                  ? Math.max(0.03, Math.min(1, (Number(modelData.tokens) || 0) / root.currentProvider.lifetimeTokens))
                  : 0
                width: detailRow.colWidth
                height: provCol.implicitHeight + Style.space(2)

                Column {
                  id: provCol
                  width: parent.width
                  spacing: Style.space(2)

                  Row {
                    width: parent.width
                    PlainText {
                      width: parent.width * 0.65
                      text: String(modelData.name || modelData.id || "")
                      font.pixelSize: Style.font.caption
                      color: provArea.containsMouse ? popup.fg : popup.mutedFg
                      elide: Text.ElideRight
                    }
                    PlainText {
                      width: parent.width * 0.35
                      horizontalAlignment: Text.AlignRight
                      text: root.formatTokens(modelData.tokens)
                      font.pixelSize: Style.font.caption
                      color: popup.fg
                    }
                  }

                  Rectangle {
                    width: parent.width
                    height: Style.space(3)
                    radius: 2
                    color: Util.alpha(popup.fg, 0.08)

                    Rectangle {
                      width: parent.width * share
                      height: parent.height
                      radius: parent.radius
                      color: popup.warmColor
                      Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                    }
                  }
                }

                MouseArea {
                  id: provArea
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    for (var i = 0; i < root.providers.length; i++) {
                      if (root.providers[i].id === modelData.id) {
                        root.selectedIndex = i
                        break
                      }
                    }
                  }
                }
              }
            }
          }

          // Top models list
          Column {
            visible: !!(root.currentProvider && root.currentProvider.topModels && root.currentProvider.topModels.length > 0)
            width: parent.width
            spacing: Style.space(4)

            PlainText {
              text: strings.t("breakdown.models")
              font.pixelSize: Style.font.body
              font.bold: true
              color: popup.fg
            }

            Repeater {
              model: {
                if (!root.currentProvider || !root.currentProvider.topModels) return []
                var maxItems = (root.currentProvider.id === "all") ? 4 : 6
                return root.currentProvider.topModels.slice(0, maxItems)
              }
              delegate: Row {
                required property var modelData
                width: detailRow.colWidth

                PlainText {
                  width: parent.width * 0.68
                  text: String(modelData.name || "")
                  font.pixelSize: Style.font.caption
                  color: popup.mutedFg
                  elide: Text.ElideRight
                }

                PlainText {
                  width: parent.width * 0.32
                  horizontalAlignment: Text.AlignRight
                  text: root.formatTokens(modelData.tokens)
                  font.pixelSize: Style.font.caption
                  color: popup.fg
                }
              }
            }
          }
        }
      }

      // ---- Footer
      Row {
        visible: !!root.payload
        width: parent.width

        PlainText {
          width: parent.width
          text: root.payload ? strings.t("footer.asOf").arg(root.formatIsoDate(root.payload.generatedDate, root.payload.dateLabel)) : ""
          font.pixelSize: Style.font.caption
          color: popup.subtleFg
        }
      }
    }
  }
}
