pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services

/* VPN utility in sidebar content
*/

WindowDialog {
    id: root

    property string detailsQmlPath: Quickshell.shellPath("vpnDetails.qml")

    backgroundWidth: Math.min(380, width - 24)
    backgroundHeight: Math.min(height - 24, body.implicitHeight + title.implicitHeight + buttons.implicitHeight + Appearance.rounding.large * 2 + 32)

    Component.onCompleted: Vpn.refresh()
    onShowChanged: if (show)
        Vpn.refresh()

    RowLayout {
        id: title
        Layout.fillWidth: true
        spacing: 10

        MaterialSymbol {
            text: "vpn_key"
            iconSize: 24
            color: Appearance.colors.colPrimary
        }
        WindowDialogTitle {
            Layout.fillWidth: true
            text: Translation.tr("VPN Connections")
        }
    }

    StyledFlickable {
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        contentHeight: body.implicitHeight

        ColumnLayout {
            id: body
            width: parent.width
            spacing: 12

            VpnConnectionCard {
                compact: true
            }

            StyledIndeterminateProgressBar {
                visible: Vpn.isScanning || Vpn.isSpeedtesting
                Layout.fillWidth: true
            }

            // The kill switch holds traffic back (Xray died): let it out again
            NoticeBox {
                visible: Vpn.blocking
                Layout.fillWidth: true
                materialIcon: "gpp_bad"
                text: Translation.tr("The VPN is down and the kill switch blocks all traffic.")

                StyledButton {
                    text: Translation.tr("Release block")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.release()
                }
            }

            // Routing / the overlay changed since the last apply
            NoticeBox {
                visible: Vpn.pending
                Layout.fillWidth: true
                materialIcon: "alt_route"
                text: Translation.tr("Routing changes are not applied yet.")

                StyledButton {
                    text: Vpn.isRoutingBusy ? Translation.tr("Applying...") : Translation.tr("Apply")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.applyRouting()
                }
            }

            NoticeBox {
                visible: Vpn.hasSubscription && (Vpn.expiringSoon || (Vpn.provider?.announce ?? "") !== "" || Vpn.updateAvailable)
                Layout.fillWidth: true
                materialIcon: Vpn.expiringSoon ? "event_busy" : Vpn.updateAvailable ? "update" : "campaign"
                color: Vpn.expiringSoon ? Appearance.colors.colErrorContainer : Appearance.colors.colPrimaryContainer
                text: Vpn.expiringSoon ? (Vpn.provider?.expiryBanner?.text || (Vpn.expired ? Translation.tr("The VPN subscription has expired") : Translation.tr("The subscription expires soon: %1").arg(Vpn.expiryText))) : Vpn.updateAvailable ? Translation.tr("The provider has changed the node list.") : (Vpn.provider?.announce ?? "")

                StyledButton {
                    visible: Vpn.updateAvailable && !Vpn.expiringSoon
                    text: Vpn.busy === "update" ? Translation.tr("Updating...") : Translation.tr("Update subscription")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.updateSubscription()
                }
            }

            ColumnLayout {
                visible: Vpn.needsSubscription && Vpn.profiles.length === 0
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    color: Appearance.colors.colSubtext
                    text: Vpn.subscriptionStatus.length > 0 ? Vpn.subscriptionStatus : Translation.tr("Enter subscription URL to continue.")
                }

                MaterialTextField {
                    id: subscriptionField
                    Layout.fillWidth: true
                    placeholderText: Translation.tr("Subscription URL")
                    text: Vpn.subscriptionUrl
                    onAccepted: Vpn.subscribe(text)
                }

                StyledButton {
                    Layout.fillWidth: true
                    text: Vpn.isScanning ? Translation.tr("Loading...") : Translation.tr("Load subscription")
                    implicitHeight: 44
                    colBackground: Appearance.colors.colPrimary
                    colForeground: Appearance.colors.colOnPrimary
                    enabled: !Vpn.isScanning
                    onClicked: Vpn.subscribe(subscriptionField.text)
                }
            }

            VpnDiagnostics {}

            ColumnLayout {
                visible: Vpn.hasSubscription && (Vpn.providerTitle !== "" || Vpn.trafficText !== "" || Vpn.expiryText !== "")
                Layout.fillWidth: true
                Layout.leftMargin: 8
                Layout.rightMargin: 8
                spacing: 6

                RowLayout {
                    Layout.fillWidth: true
                    StyledText {
                        Layout.fillWidth: true
                        text: Vpn.providerTitle || Translation.tr("Subscription")
                        elide: Text.ElideRight
                        font.weight: Font.Medium
                    }
                    StyledText {
                        text: Vpn.trafficText
                        font.pixelSize: Appearance.font.pixelSize.smallie
                        color: Appearance.colors.colOnSurfaceVariant
                    }
                }

                StyledProgressBar {
                    visible: Vpn.trafficTotal > 0
                    Layout.fillWidth: true
                    value: Math.min(1, Vpn.trafficUsed / Math.max(1, Vpn.trafficTotal))
                    highlightColor: value > 0.9 ? Appearance.colors.colError : Appearance.colors.colPrimary
                }

                StyledText {
                    visible: Vpn.expiryText !== ""
                    Layout.fillWidth: true
                    wrapMode: Text.Wrap
                    text: Vpn.expiryText
                    font.pixelSize: Appearance.font.pixelSize.smallie
                    color: Vpn.expiringSoon ? Appearance.colors.colError : Appearance.colors.colOnSurfaceVariant
                }
            }
        }
    }

    WindowDialogButtonRow {
        id: buttons
        Layout.fillWidth: true

        DialogButton {
            buttonText: Translation.tr("Details")
            onClicked: {
                root.dismiss();
                GlobalStates.sidebarRightOpen = false;
                Quickshell.execDetached(["qs", "-p", root.detailsQmlPath]);
            }
        }

        Item {
            Layout.fillWidth: true
        }

        StyledButton {
            implicitHeight: 36
            horizontalPadding: 20
            colBackground: Appearance.colors.colPrimary
            colForeground: Appearance.colors.colOnPrimary
            text: Translation.tr("Done")
            onClicked: root.dismiss()
        }
    }
}
