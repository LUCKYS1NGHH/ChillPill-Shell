import QtQuick

Item {
  id: root
  signal toggleWeather()

  implicitWidth: row.implicitWidth
  implicitHeight: row.implicitHeight

  property string fg: Theme.fg
  property bool clickable: false

  Row {
    id: row
    anchors.centerIn: parent
    spacing: 5

    Text {
      text: WeatherModule.iconGlyph
      color: clickable ? fg : WeatherModule.iconColor
      font { family: Config.nerdFontFamily; pixelSize: clickable ? 13 : 13 * Config.pillScale }
      anchors.verticalCenter: parent.verticalCenter
    }
    Text {
      text: WeatherModule.loading ? "--"
          : WeatherModule.isError ? "!"
          : Math.round(WeatherModule.temp) + WeatherModule.tempUnit
      color: WeatherModule.isError ? Theme.warning : fg
      font { family: WeatherModule.isError ? Config.nerdFontFamily : Theme.fontFamily; pixelSize: clickable ? 11 : 11 * Config.pillScale; weight: 400 }
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  MouseArea {
    anchors.fill: clickable ? parent : null
    cursorShape: Qt.PointingHandCursor
    onClicked: { console.log("weather clicked"); root.toggleWeather() }
  }
}
