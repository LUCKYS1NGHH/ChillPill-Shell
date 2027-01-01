import QtQuick
import QtQuick.Layouts
import "../"

Rectangle {
    id: row
    property string label: ""
    property string hint: ""
    property string placeholder: "add…"
    property var value: []
    property int fieldWidth: 340
    signal edited(var v)

    Layout.fillWidth: true
    implicitHeight: Math.max(leftCol.implicitHeight, flow.implicitHeight) + 20
    color: Theme.transparent

    function add(text) {
        const v = String(text).trim()
        if (v === "" || row.value.indexOf(v) >= 0) return
        const a = row.value.slice()
        a.push(v)
        row.edited(a)
    }
    function remove(text) {
        row.edited(row.value.filter(x => x !== text))
    }

    RowLayout {
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: 16

        ColumnLayout {
            id: leftCol
            Layout.fillWidth: true
            spacing: 2
            Text {
                text: row.label
                color: Theme.fg
                font.family: Theme.fontFamily
                font.pixelSize: 12
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Text {
                visible: row.hint !== ""
                text: row.hint
                color: Theme.fg4
                font.family: Theme.fontFamily
                font.pixelSize: 10
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
        }

        Item {
            Layout.preferredWidth: row.fieldWidth
            Layout.preferredHeight: flow.implicitHeight

            Flow {
                id: flow
                width: parent.width
                spacing: 6

                Repeater {
                    model: row.value
                    Rectangle {
                        required property string modelData
                        width: chipRow.implicitWidth + 14
                        height: 28
                        radius: 7
                        color: Theme.bg3
                        border.width: 1
                        border.color: Theme.borderBg3

                        Row {
                            id: chipRow
                            anchors.centerIn: parent
                            spacing: 6
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: modelData
                                color: Theme.fg3
                                font.family: Theme.fontFamily
                                font.pixelSize: 11
                            }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "×"
                                color: removeMa.containsMouse ? Theme.deleting : Theme.fg4
                                font.family: Theme.fontFamily
                                font.pixelSize: 13
                                Behavior on color { ColorAnimation { duration: Theme.durFast } }
                                MouseArea {
                                    id: removeMa
                                    anchors.fill: parent
                                    anchors.margins: -4
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: row.remove(modelData)
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    width: 150
                    height: 28
                    radius: 7
                    color: addInput.activeFocus ? Theme.inputBgFocus : Theme.inputBg
                    border.width: 1
                    border.color: addInput.activeFocus ? Theme.accent : Theme.borderBg3
                    Behavior on color { ColorAnimation { duration: Theme.durFast } }
                    Behavior on border.color { ColorAnimation { duration: Theme.durFast } }

                    TextInput {
                        id: addInput
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: TextInput.AlignVCenter
                        color: Theme.fg
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeBase - 2
                        selectionColor: Theme.accent
                        selectedTextColor: Theme.bgD
                        selectByMouse: true
                        clip: true
                        onEditingFinished: { row.add(text); text = "" }
                        Keys.onReturnPressed: { row.add(text); text = "" }
                        Keys.onEnterPressed: { row.add(text); text = "" }
                        Keys.onEscapePressed: text = ""
                    }
                    Text {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        verticalAlignment: Text.AlignVCenter
                        visible: addInput.text === "" && !addInput.activeFocus
                        text: row.placeholder
                        color: Theme.fg5
                        font.family: Theme.fontFamily
                        font.pixelSize: Theme.fontSizeBase - 2
                        elide: Text.ElideRight
                    }
                }
            }
        }
    }

    Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: Theme.bg3 }
}
