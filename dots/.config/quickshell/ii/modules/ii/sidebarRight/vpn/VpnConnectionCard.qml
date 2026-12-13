pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services

Rectangle {
    id: root

    property bool compact: false
    readonly property bool connected: Vpn.status === "active"
    readonly property bool loading: Vpn.status === "connecting" || Vpn.status === "disconnecting"
    readonly property bool warning: Vpn.blocking || Vpn.status === "failed" || Vpn.status === "offline"
    readonly property color accent: warning ? Appearance.colors.colError : Appearance.colors.colPrimary

    Layout.fillWidth: true
    implicitHeight: content.implicitHeight + content.anchors.margins * 2
    radius: Appearance.rounding.large
    color: warning ? Appearance.colors.colErrorContainer : connected ? Appearance.colors.colPrimaryContainer : Appearance.m3colors.m3surfaceContainer
    Behavior on color {
        animation: Appearance.animation.elementMoveFast.colorAnimation.createObject(this)
    }

    GridLayout {
        id: content
        anchors.fill: parent
        anchors.margins: root.compact ? 16 : 20
        columns: root.compact ? 1 : 2
        columnSpacing: 24
        rowSpacing: 8

        StyledButton {
            id: power
            Layout.alignment: Qt.AlignCenter
            implicitWidth: root.compact ? 124 : 136
            implicitHeight: implicitWidth
            padding: 0
            colBackground: "transparent"
            text: Vpn.status === "unavailable" ? Vpn.statusText : Vpn.on ? Translation.tr("Disconnect") : Translation.tr("Connect")
            onClicked: Vpn.toggle()

            StyledToolTip {
                delay: 500
                text: power.text
            }

            contentItem: Item {
                scale: power.down ? 0.94 : power.hovered ? 1.04 : 1
                Behavior on scale {
                    animation: Appearance.animation.elementMoveFast.numberAnimation.createObject(this)
                }

                Rectangle {
                    anchors.fill: parent
                    radius: width / 2
                    color: "transparent"
                    border.color: root.accent
                    opacity: 0.25
                }

                MaterialLoadingIndicator {
                    anchors.centerIn: parent
                    implicitSize: power.width - 16
                    colBg: Qt.alpha(root.accent, 0.14)
                    colShape: root.accent
                    baseShapeSize: implicitSize * 0.86
                    loading: root.loading && visible
                    shapes: [MaterialShape.Shape.Circle, MaterialShape.Shape.Cookie9Sided, MaterialShape.Shape.Pentagon, MaterialShape.Shape.SoftBurst, MaterialShape.Shape.Cookie4Sided]
                    Binding on shapeIndex {
                        when: !root.loading
                        value: root.connected ? 1 : 0
                        restoreMode: Binding.RestoreNone
                    }
                }

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: Vpn.blocking ? "gpp_bad" : "power_settings_new"
                    iconSize: 38
                    color: root.warning ? Appearance.colors.colOnError : Appearance.colors.colOnPrimary
                }
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 12

            StyledText {
                Layout.fillWidth: true
                horizontalAlignment: root.compact ? Text.AlignHCenter : Text.AlignLeft
                wrapMode: Text.Wrap
                text: Vpn.statusText
                font.pixelSize: Vpn.status === "unavailable" ? Appearance.font.pixelSize.normal : root.compact ? Appearance.font.pixelSize.huge : Appearance.font.pixelSize.headline
                font.weight: Font.DemiBold
                color: root.warning ? Appearance.colors.colOnErrorContainer : root.connected ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnSurface
            }

            StyledComboBox {
                id: selector
                visible: Vpn.profiles.length > 0
                implicitHeight: 44
                buttonIcon: "hub"
                model: ScriptModel {
                    values: Vpn.profiles
                }
                displayText: Vpn.profiles[currentIndex]?.name ?? Translation.tr("Select profile")
                currentIndex: Vpn.profiles.findIndex(item => item.isActive)
                onActivated: index => {
                    const profile = Vpn.profiles[index];
                    if (profile && !profile.isActive)
                        Vpn.selectProfile(profile.tag);
                }

                delegate: ItemDelegate {
                    id: profile
                    required property int index
                    required property var modelData
                    width: ListView.view ? ListView.view.width : selector.width
                    implicitHeight: 44
                    horizontalPadding: 12
                    highlighted: selector.highlightedIndex === index
                    PointingHandInteraction {}

                    background: Rectangle {
                        radius: Appearance.rounding.small
                        color: profile.modelData.isActive ? Appearance.colors.colSecondaryContainer : profile.highlighted || profile.hovered ? Appearance.colors.colLayer3Hover : "transparent"
                    }

                    contentItem: RowLayout {
                        spacing: 8
                        StyledText {
                            Layout.fillWidth: true
                            text: profile.modelData.name
                            elide: Text.ElideRight
                            color: profile.modelData.isActive ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
                        }
                        StyledText {
                            text: profile.modelData.type ?? ""
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: profile.modelData.isActive ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                        }
                        MaterialSymbol {
                            visible: profile.modelData.isActive
                            text: "check"
                            iconSize: 18
                            color: Appearance.colors.colOnSecondaryContainer
                        }
                    }
                }
            }

            StyledText {
                visible: Vpn.lastError !== "" && Vpn.lastError !== Vpn.statusText
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                text: Vpn.lastError
                color: root.warning ? Appearance.colors.colOnErrorContainer : Appearance.colors.colError
                font.pixelSize: Appearance.font.pixelSize.smallie
            }
        }
    }
}
