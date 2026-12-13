pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.services

RowLayout {
    Layout.fillWidth: true
    spacing: 8
    uniformCellSizes: true

    component TestButton: StyledButton {
        id: test
        required property string glyph
        required property string result
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.preferredWidth: 1
        implicitHeight: labels.implicitHeight + 20
        radius: Appearance.rounding.normal
        colBackground: Appearance.m3colors.m3surfaceContainerHighest

        contentItem: ColumnLayout {
            id: labels
            spacing: 4
            MaterialSymbol {
                Layout.alignment: Qt.AlignHCenter
                text: test.glyph
                iconSize: 24
                color: Appearance.colors.colPrimary
            }
            StyledText {
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: test.text
                font.pixelSize: Appearance.font.pixelSize.smallie
                color: Appearance.colors.colOnSurfaceVariant
            }
            StyledText {
                visible: test.result !== ""
                Layout.fillWidth: true
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.Wrap
                text: test.result
                font.weight: Font.Medium
                color: Appearance.colors.colOnSurface
            }
        }
    }

    TestButton {
        glyph: "network_ping"
        text: Vpn.isPinging ? Translation.tr("Pinging...") : Translation.tr("Check Ping")
        result: Vpn.pingResult
        enabled: !Vpn.isPinging
        onClicked: Vpn.testPing()
    }

    TestButton {
        glyph: "speed"
        text: Vpn.isSpeedtesting ? Translation.tr("Testing...") : Translation.tr("Speedtest")
        result: Vpn.speedResult
        enabled: !Vpn.isSpeedtesting
        onClicked: Vpn.testSpeed()
    }
}
