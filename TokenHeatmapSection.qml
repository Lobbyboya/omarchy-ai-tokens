import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons

Item {
  id: section
  property bool expanded: false
  property bool panelOpen: false
  property color foreground: Commons.Color.popups.text
  property color dimColor: Util.alpha(Commons.Color.popups.text, 0.56)
  property string fontFamily: Style.font.family

  signal toggleRequested()

  implicitHeight: outerCol.implicitHeight

  property bool loading: false
  property int selectedIndex: 0
  property var payload: null
  property double lastRefreshMs: 0
  property string hoveredDate: ""
  property real hoveredTokens: -1

  readonly property var providers: (payload && payload.providers && payload.providers.length > 0) ? payload.providers : []
  readonly property var currentProvider: (providers.length > 0)
    ? providers[Math.max(0, Math.min(selectedIndex, providers.length - 1))]
    : null

  readonly property color subtleFg: Util.alpha(foreground, 0.36)
  readonly property color warmColor: Commons.Color.warning

  readonly property string scriptPath: {
    var u = String(Qt.resolvedUrl("collect_tokens.py"))
    return u.indexOf("file://") === 0 ? u.slice(7) : u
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
      return Qt.locale(Commons.I18n.formatLocale).monthName(m - 1, Locale.ShortFormat)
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

  onExpandedChanged: {
    if (expanded) {
      refresh(false)
      heatmapCanvas.requestPaint()
    }
  }

  onPanelOpenChanged: {
    if (panelOpen && !payload) {
      refresh(false)
    } else if (panelOpen && expanded) {
      refresh(false)
      heatmapCanvas.requestPaint()
    }
  }

  onSelectedIndexChanged: {
    hoveredDate = ""
    hoveredTokens = -1
    heatmapCanvas.requestPaint()
  }

  onWidthChanged: {
    if (expanded) heatmapCanvas.requestPaint()
  }

  Commons.Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  Process {
    id: collector
    running: false
    command: ["python3", section.scriptPath]

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: section.applyPayload(text)
    }

    onExited: function(code) {
      if (code !== 0) section.loading = false
    }
  }

  Column {
    id: outerCol
    width: parent.width
    spacing: Style.space(10)

    // ---- Toggle Row
    Rectangle {
      id: toggleBar
      width: parent.width
      height: Style.space(32)
      radius: Style.space(6)
      color: toggleArea.containsMouse
        ? Util.alpha(section.foreground, 0.12)
        : (section.expanded ? Util.alpha(section.foreground, 0.08) : Util.alpha(section.foreground, 0.04))
      border.width: section.expanded ? 1 : 0
      border.color: Util.alpha(section.foreground, 0.18)
      Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

      Row {
        anchors.fill: parent
        anchors.leftMargin: Style.space(10)
        anchors.rightMargin: Style.space(10)
        spacing: Style.space(8)

        PlainText {
          id: toggleIcon
          anchors.verticalCenter: parent.verticalCenter
          text: "\u{F052A}"
          font.family: section.fontFamily
          font.pixelSize: Style.font.body
          color: section.expanded ? section.warmColor : section.dimColor
        }

        PlainText {
          id: toggleTitle
          anchors.verticalCenter: parent.verticalCenter
          text: strings.t("toggle.title")
          font.family: section.fontFamily
          font.pixelSize: Style.font.body
          font.bold: section.expanded
          color: section.foreground
        }

        PlainText {
          anchors.verticalCenter: parent.verticalCenter
          width: Math.max(0, parent.width - toggleIcon.implicitWidth - toggleTitle.implicitWidth - toggleChevron.implicitWidth - Style.space(24))
          horizontalAlignment: Text.AlignRight
          font.family: section.fontFamily
          font.pixelSize: Style.font.caption
          color: section.dimColor
          elide: Text.ElideLeft
          text: {
            if (section.loading && !section.payload) return strings.t("footer.loading")
            if (!section.payload) return ""
            return strings.t("toggle.summary")
              .arg(section.formatTokens(section.payload.todayTotalTokens))
              .arg(section.formatTokens(section.payload.lifetimeTotalTokens))
          }
        }

        PlainText {
          id: toggleChevron
          anchors.verticalCenter: parent.verticalCenter
          text: section.expanded ? "\u{F0143}" : "\u{F0140}"
          font.family: section.fontFamily
          font.pixelSize: Style.font.body
          color: section.dimColor
        }
      }

      MouseArea {
        id: toggleArea
        anchors.fill: parent
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        onClicked: section.toggleRequested()
      }
    }

    // ---- Expanded Heatmap Dashboard
    Column {
      id: expandedContent
      visible: section.expanded
      width: parent.width
      spacing: Style.space(12)

      Row {
        width: parent.width
        spacing: Style.space(6)

        Flow {
          width: parent.width - refreshBtn.width - Style.space(6)
          spacing: Style.space(5)

          Repeater {
            model: section.providers
            delegate: Rectangle {
              required property var modelData
              required property int index
              readonly property bool selected: index === section.selectedIndex

              width: tabText.implicitWidth + Style.space(12)
              height: Style.space(22)
              radius: Style.space(4)
              color: selected
                ? Util.alpha(section.foreground, 0.18)
                : (tabMouse.containsMouse ? Util.alpha(section.foreground, 0.09) : "transparent")
              border.width: selected ? 1 : 0
              border.color: Util.alpha(section.foreground, 0.24)
              Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

              PlainText {
                id: tabText
                anchors.centerIn: parent
                text: String(index + 1) + " " + String(modelData.id === "all" ? strings.t("tab.all") : (modelData.name || modelData.id || ""))
                font.family: section.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: selected
                color: selected ? section.foreground : section.dimColor
              }

              MouseArea {
                id: tabMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: section.selectedIndex = index
              }
            }
          }
        }

        Rectangle {
          id: refreshBtn
          width: Style.space(24)
          height: Style.space(22)
          radius: Style.space(4)
          color: refreshArea.containsMouse ? Util.alpha(section.foreground, 0.14) : Util.alpha(section.foreground, 0.06)
          Behavior on color { ColorAnimation { duration: Style.duration(140); easing.type: Easing.OutCubic } }

          PlainText {
            anchors.centerIn: parent
            text: "\u{F0450}"
            font.family: section.fontFamily
            font.pixelSize: Style.font.caption
            color: section.loading ? section.warmColor : section.dimColor
          }

          MouseArea {
            id: refreshArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: section.refresh(true)
          }
        }
      }

      PlainText {
        visible: !section.currentProvider
        width: parent.width
        text: section.loading ? strings.t("footer.loading") : strings.t("empty")
        font.family: section.fontFamily
        font.pixelSize: Style.font.caption
        color: section.dimColor
        horizontalAlignment: Text.AlignHCenter
      }

      // KPI Strip
      Row {
        id: kpiRow
        visible: !!section.currentProvider
        width: parent.width
        spacing: Style.space(4)

        Repeater {
          model: section.currentProvider ? [
            { value: section.formatTokens(section.currentProvider.lifetimeTokens), label: strings.t("kpi.lifetime") },
            { value: section.formatTokens(section.currentProvider.peakTokens), label: strings.t("kpi.peak") },
            { value: section.formatTokens(section.currentProvider.todayTokens), label: strings.t("kpi.today") },
            { value: strings.tn("days", section.currentProvider.currentStreak || 0).arg(Commons.I18n.formatNumber(section.currentProvider.currentStreak || 0, 0)), label: strings.t("kpi.currentStreak") },
            { value: strings.tn("days", section.currentProvider.longestStreak || 0).arg(Commons.I18n.formatNumber(section.currentProvider.longestStreak || 0, 0)), label: strings.t("kpi.longestStreak") }
          ] : []

          delegate: Column {
            required property var modelData
            width: Math.floor((kpiRow.width - Style.space(16)) / 5)
            spacing: Style.space(2)

            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: modelData.value
              font.family: section.fontFamily
              font.pixelSize: Style.font.subtitle
              font.bold: true
              color: section.foreground
              elide: Text.ElideRight
            }

            PlainText {
              width: parent.width
              horizontalAlignment: Text.AlignHCenter
              text: modelData.label
              font.family: section.fontFamily
              font.pixelSize: Style.font.caption
              color: section.dimColor
              elide: Text.ElideRight
            }
          }
        }
      }

      // 12-Month Heatmap
      Column {
        visible: !!section.currentProvider
        width: parent.width
        spacing: Style.space(5)

        Item {
          id: heatmapBox
          width: parent.width
          readonly property int dayLabelWidth: Style.space(22)
          readonly property int weeksCount: (section.currentProvider && section.currentProvider.heatmap) ? (section.currentProvider.heatmap.weeks || 52) : 52
          readonly property real cellStep: Math.max(7, Math.floor((width - dayLabelWidth) / weeksCount))
          readonly property real cellSize: Math.max(5, cellStep - 2)
          readonly property int monthHeaderHeight: Style.space(15)
          height: monthHeaderHeight + cellStep * 7 + Style.space(2)

          Item {
            x: heatmapBox.dayLabelWidth
            y: 0
            width: heatmapBox.width - heatmapBox.dayLabelWidth
            height: heatmapBox.monthHeaderHeight

            Repeater {
              model: (section.currentProvider && section.currentProvider.heatmap && section.currentProvider.heatmap.months)
                ? section.currentProvider.heatmap.months
                : []
              delegate: PlainText {
                required property var modelData
                x: (modelData.col || 0) * heatmapBox.cellStep
                y: 0
                text: section.formatMonthLabel(modelData.month, modelData.label)
                font.family: section.fontFamily
                font.pixelSize: Math.max(9, Style.font.caption - 1)
                color: section.dimColor
              }
            }
          }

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
                  font.family: section.fontFamily
                  font.pixelSize: Math.max(8, Style.font.caption - 1)
                  color: section.dimColor
                }
              }
            }
          }

          Canvas {
            id: heatmapCanvas
            x: heatmapBox.dayLabelWidth
            y: heatmapBox.monthHeaderHeight
            width: heatmapBox.weeksCount * heatmapBox.cellStep
            height: 7 * heatmapBox.cellStep

            function colorForLevel(lvl) {
              if (lvl < 0) return "transparent"
              if (lvl === 0) return Util.alpha(section.foreground, 0.08)
              if (lvl === 1) return Util.alpha(section.warmColor, 0.30)
              if (lvl === 2) return Util.alpha(section.warmColor, 0.55)
              if (lvl === 3) return Util.alpha(section.warmColor, 0.78)
              return section.warmColor
            }

            onPaint: {
              var ctx = getContext("2d")
              ctx.clearRect(0, 0, width, height)
              var hm = section.currentProvider ? section.currentProvider.heatmap : null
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
                ctx.fillStyle = colorForLevel(c.l)
                ctx.beginPath()
                ctx.roundedRect(col * step, row * step, sz, sz, r, r)
                ctx.fill()
              }
            }

            Connections {
              target: Commons.Color
              function onWarningChanged() { heatmapCanvas.requestPaint() }
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              onPositionChanged: function(mouse) {
                var hm = section.currentProvider ? section.currentProvider.heatmap : null
                if (!hm || !hm.cells) return
                var col = Math.floor(mouse.x / heatmapBox.cellStep)
                var row = Math.floor(mouse.y / heatmapBox.cellStep)
                if (col < 0 || col >= heatmapBox.weeksCount || row < 0 || row >= 7) {
                  section.hoveredDate = ""
                  section.hoveredTokens = -1
                  return
                }
                var idx = col * 7 + row
                if (idx >= 0 && idx < hm.cells.length && hm.cells[idx].l >= 0) {
                  section.hoveredDate = String(hm.cells[idx].d || "")
                  section.hoveredTokens = Number(hm.cells[idx].t) || 0
                } else {
                  section.hoveredDate = ""
                  section.hoveredTokens = -1
                }
              }
              onExited: {
                section.hoveredDate = ""
                section.hoveredTokens = -1
              }
            }
          }
        }

        Row {
          width: parent.width
          spacing: Style.space(6)

          Row {
            id: legendRow
            spacing: Style.space(4)

            PlainText {
              text: strings.t("activity.less")
              font.family: section.fontFamily
              font.pixelSize: Style.font.caption
              color: section.dimColor
            }

            Repeater {
              model: [0, 1, 2, 3, 4]
              delegate: Rectangle {
                required property int modelData
                width: Style.space(8)
                height: Style.space(8)
                anchors.verticalCenter: parent.verticalCenter
                radius: 2
                color: heatmapCanvas.colorForLevel(modelData)
              }
            }

            PlainText {
              text: strings.t("activity.more")
              font.family: section.fontFamily
              font.pixelSize: Style.font.caption
              color: section.dimColor
            }
          }

          PlainText {
            width: Math.max(0, parent.width - legendRow.implicitWidth - Style.space(6))
            horizontalAlignment: Text.AlignRight
            font.family: section.fontFamily
            font.pixelSize: Style.font.caption
            color: section.hoveredDate.length > 0 ? section.foreground : section.subtleFg
            elide: Text.ElideLeft
            text: {
              if (section.hoveredDate.length === 0) return ""
              var label = section.formatIsoDate(section.hoveredDate, section.hoveredDate)
              if (section.hoveredTokens > 0) {
                return strings.t("activity.hover").arg(label).arg(section.formatTokens(section.hoveredTokens))
              }
              return strings.t("activity.hoverZero").arg(label)
            }
          }
        }
      }

      // Insights + Breakdown
      Row {
        id: detailRow
        visible: !!section.currentProvider
        width: parent.width
        spacing: Style.space(16)
        readonly property real colWidth: Math.floor((width - spacing) / 2)

        Column {
          width: detailRow.colWidth
          spacing: Style.space(4)

          PlainText {
            text: strings.t("insights.title")
            font.family: section.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            color: section.foreground
          }

          Repeater {
            model: section.currentProvider ? [
              { label: strings.t("insights.chats"), value: Commons.I18n.formatNumber(section.currentProvider.totalSessions || 0, 0) },
              { label: strings.t("insights.prompts"), value: Commons.I18n.formatNumber(section.currentProvider.totalPrompts || 0, 0) },
              { label: strings.t("insights.activeDays"), value: Commons.I18n.formatNumber(section.currentProvider.activeDays || 0, 0) },
              { label: strings.t("insights.cacheHit"), value: Commons.I18n.formatNumber(section.currentProvider.cacheHitPct || 0, 1) + "%" },
              { label: strings.t("insights.output"), value: section.formatTokens(section.currentProvider.outputTokens || 0) }
            ] : []

            delegate: Row {
              required property var modelData
              width: detailRow.colWidth

              PlainText {
                width: parent.width * 0.60
                text: modelData.label
                font.family: section.fontFamily
                font.pixelSize: Style.font.caption
                color: section.dimColor
                elide: Text.ElideRight
              }

              PlainText {
                width: parent.width * 0.40
                horizontalAlignment: Text.AlignRight
                text: modelData.value
                font.family: section.fontFamily
                font.pixelSize: Style.font.caption
                color: section.foreground
              }
            }
          }
        }

        Column {
          width: detailRow.colWidth
          spacing: Style.space(4)

          PlainText {
            text: (section.currentProvider && section.currentProvider.id === "all")
              ? strings.t("breakdown.providers")
              : strings.t("breakdown.models")
            font.family: section.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            color: section.foreground
          }

          Repeater {
            model: {
              if (!section.currentProvider) return []
              if (section.currentProvider.id === "all" && section.currentProvider.providerBreakdown) {
                return section.currentProvider.providerBreakdown.slice(0, 5).map(function(p) {
                  return { id: p.id, name: p.name, tokens: p.tokens, clickable: true }
                })
              }
              return (section.currentProvider.topModels || []).slice(0, 5).map(function(m) {
                return { id: "", name: m.name, tokens: m.tokens, clickable: false }
              })
            }

            delegate: Item {
              required property var modelData
              readonly property real share: (section.currentProvider && section.currentProvider.lifetimeTokens > 0)
                ? Math.max(0.03, Math.min(1, (Number(modelData.tokens) || 0) / section.currentProvider.lifetimeTokens))
                : 0
              width: detailRow.colWidth
              height: rowCol.implicitHeight + Style.space(2)

              Column {
                id: rowCol
                width: parent.width
                spacing: Style.space(2)

                Row {
                  width: parent.width
                  PlainText {
                    width: parent.width * 0.66
                    text: String(modelData.name || "")
                    font.family: section.fontFamily
                    font.pixelSize: Style.font.caption
                    color: (modelData.clickable && rowMouse.containsMouse) ? section.foreground : section.dimColor
                    elide: Text.ElideRight
                  }
                  PlainText {
                    width: parent.width * 0.34
                    horizontalAlignment: Text.AlignRight
                    text: section.formatTokens(modelData.tokens)
                    font.family: section.fontFamily
                    font.pixelSize: Style.font.caption
                    color: section.foreground
                  }
                }

                Rectangle {
                  width: parent.width
                  height: Style.space(2)
                  radius: 1
                  color: Util.alpha(section.foreground, 0.08)

                  Rectangle {
                    width: parent.width * share
                    height: parent.height
                    radius: parent.radius
                    color: section.warmColor
                    Behavior on width { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
                  }
                }
              }

              MouseArea {
                id: rowMouse
                anchors.fill: parent
                enabled: modelData.clickable
                hoverEnabled: modelData.clickable
                cursorShape: modelData.clickable ? Qt.PointingHandCursor : Qt.ArrowCursor
                onClicked: {
                  for (var i = 0; i < section.providers.length; i++) {
                    if (section.providers[i].id === modelData.id) {
                      section.selectedIndex = i
                      break
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  }
}
