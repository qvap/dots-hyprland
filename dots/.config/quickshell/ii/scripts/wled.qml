import QtQuick
import QtWebEngine

Window {
    visible: true
    flags: Qt.FramelessWindowHint

    WebEngineView {
        anchors.fill: parent
        url: Qt.application.arguments.slice(-1)[0]
    }
}
