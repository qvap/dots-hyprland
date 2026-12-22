pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtWayland.Compositor
import QtWayland.Compositor.XdgShell
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.widgets
import qs.services

ColumnLayout {
    id: root
    spacing: 8

    readonly property string address: Config.options.sidebar.wled.address

    function validAddress(value: string): bool {
        const match = /^(?:https?:\/\/)?[\w.-]+(?::(\d{1,5}))?\/?$/i.exec(value);
        return !!match && (!match[1] || (Number(match[1]) > 0 && Number(match[1]) <= 65535));
    }

    function connectDevice() {
        if (!addressField.valid)
            return;
        browser.active = false;
        Config.options.sidebar.wled.address = addressField.text.trim().replace(/\/$/, "");
        browser.active = Qt.binding(() => !!root.Window.window && root.validAddress(root.address));
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.margins: 8
        Layout.bottomMargin: 0
        spacing: 8

        MaterialTextField {
            id: addressField
            readonly property bool valid: !text.trim() || root.validAddress(text.trim())
            Layout.fillWidth: true
            wrapMode: TextInput.NoWrap
            placeholderText: Translation.tr("IP address or hostname")
            text: root.address
            onAccepted: root.connectDevice()
        }
        StyledButton {
            implicitHeight: 40
            horizontalPadding: 16
            colBackground: Appearance.colors.colPrimary
            colForeground: Appearance.colors.colOnPrimary
            text: !addressField.text.trim() && root.address ? Translation.tr("Save")
                : root.address && addressField.text.trim() === root.address ? Translation.tr("Refresh") : Translation.tr("Connect")
            enabled: addressField.valid && (addressField.text.trim() !== "" || root.address !== "")
            onClicked: root.connectDevice()
        }
    }

    StyledText {
        Layout.leftMargin: 12
        visible: !addressField.valid
        color: Appearance.colors.colError
        text: Translation.tr("Invalid address")
    }

    // Quickshell 0.3.2 passes argc=0 to Qt, which aborts WebEngine in-process.
    // Embed the qml6 client's surface here and close it with the tab.
    Loader {
        id: browser
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        active: !!root.Window.window && root.validAddress(root.address)

        sourceComponent: Item {
            id: host
            readonly property string displayName: "wled-" + Date.now()
            property XdgToplevel client

            function resizeClient() {
                if (client && width > 0 && height > 0)
                    client.sendConfigure(Qt.size(width, height), []);
            }
            onWidthChanged: resizeClient()
            onHeightChanged: resizeClient()

            WaylandCompositor {
                socketName: host.displayName
                WaylandOutput {
                    id: webOutput
                    window: root.Window.window
                    sizeFollowsWindow: true
                }
                XdgShell {
                    onToplevelCreated: (toplevel, xdgSurface) => {
                        host.client = toplevel;
                        view.shellSurface = xdgSurface;
                        host.resizeClient();
                        view.takeFocus();
                    }
                }
            }

            ShellSurfaceItem {
                id: view
                output: webOutput
                autoCreatePopupItems: true
            }

            Process {
                environment: ({
                    WAYLAND_DISPLAY: host.displayName,
                    QT_QPA_PLATFORM: "wayland",
                    QT_QUICK_BACKEND: "software"
                })
                command: ["qml6", Quickshell.shellPath("scripts/wled.qml"), "--",
                    /^https?:\/\//i.test(root.address) ? root.address : "http://" + root.address]
                Component.onCompleted: running = true
            }
        }
    }
}
