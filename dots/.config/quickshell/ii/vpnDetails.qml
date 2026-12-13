//@ pragma UseQApplication
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.ii.sidebarRight.vpn

ApplicationWindow {
    id: root

    property real contentPadding: 8
    property int currentPage: 0
    property var pages: [
        {
            name: Translation.tr("Overview"),
            icon: "vpn_key",
            component: overviewPage
        },
        {
            name: Translation.tr("Nodes"),
            icon: "account_tree",
            component: nodesPage
        },
        {
            name: Translation.tr("Routing"),
            icon: "alt_route",
            component: routingPage
        }
    ]

    visible: true
    onClosing: Qt.quit()
    title: "illogical-impulse VPN Details"

    minimumWidth: 750
    minimumHeight: 500
    width: 1000
    height: 680
    color: Appearance.m3colors.m3background

    Component.onCompleted: {
        MaterialThemeLoader.reapplyTheme();
        Vpn.refresh();
    }

    ColumnLayout {
        anchors {
            fill: parent
            margins: root.contentPadding
        }

        Keys.onPressed: event => {
            if (event.modifiers === Qt.ControlModifier) {
                if (event.key === Qt.Key_PageDown) {
                    root.currentPage = Math.min(root.currentPage + 1, root.pages.length - 1);
                    event.accepted = true;
                } else if (event.key === Qt.Key_PageUp) {
                    root.currentPage = Math.max(root.currentPage - 1, 0);
                    event.accepted = true;
                } else if (event.key === Qt.Key_Tab) {
                    root.currentPage = (root.currentPage + 1) % root.pages.length;
                    event.accepted = true;
                } else if (event.key === Qt.Key_Backtab) {
                    root.currentPage = (root.currentPage - 1 + root.pages.length) % root.pages.length;
                    event.accepted = true;
                }
            }
        }

        Item {
            visible: Config.options?.windows.showTitlebar
            Layout.fillWidth: true
            implicitHeight: Math.max(titleText.implicitHeight, windowControlsRow.implicitHeight)

            StyledText {
                id: titleText
                anchors {
                    left: Config.options.windows.centerTitle ? undefined : parent.left
                    horizontalCenter: Config.options.windows.centerTitle ? parent.horizontalCenter : undefined
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12
                }
                color: Appearance.colors.colOnLayer0
                text: Translation.tr("VPN")
                font {
                    family: Appearance.font.family.title
                    pixelSize: Appearance.font.pixelSize.title
                    variableAxes: Appearance.font.variableAxes.title
                }
            }

            RowLayout {
                id: windowControlsRow
                anchors.verticalCenter: parent.verticalCenter
                anchors.right: parent.right
                RippleButton {
                    buttonRadius: Appearance.rounding.full
                    implicitWidth: 35
                    implicitHeight: 35
                    onClicked: root.close()
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: "close"
                        iconSize: 20
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            color: Appearance.m3colors.m3surfaceContainerLow
            radius: Appearance.rounding.windowRounding - root.contentPadding

            Loader {
                id: pageLoader
                anchors.fill: parent
                opacity: 1.0

                Component.onCompleted: {
                    sourceComponent = root.pages[0].component;
                }

                Connections {
                    target: root
                    function onCurrentPageChanged() {
                        switchAnim.complete();
                        switchAnim.start();
                    }
                }

                SequentialAnimation {
                    id: switchAnim

                    NumberAnimation {
                        target: pageLoader
                        properties: "opacity"
                        from: 1
                        to: 0
                        duration: 100
                        easing.type: Appearance.animation.elementMoveExit.type
                        easing.bezierCurve: Appearance.animationCurves.emphasizedFirstHalf
                    }
                    ParallelAnimation {
                        PropertyAction {
                            target: pageLoader
                            property: "sourceComponent"
                            value: root.pages[root.currentPage].component
                        }
                        PropertyAction {
                            target: pageLoader
                            property: "anchors.topMargin"
                            value: 20
                        }
                    }
                    ParallelAnimation {
                        NumberAnimation {
                            target: pageLoader
                            properties: "opacity"
                            from: 0
                            to: 1
                            duration: 200
                            easing.type: Appearance.animation.elementMoveEnter.type
                            easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                        }
                        NumberAnimation {
                            target: pageLoader
                            properties: "anchors.topMargin"
                            to: 0
                            duration: 200
                            easing.type: Appearance.animation.elementMoveEnter.type
                            easing.bezierCurve: Appearance.animationCurves.emphasizedLastHalf
                        }
                    }
                }
            }
        }

        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: false
            Layout.fillHeight: false
            Layout.margins: 6
            spacing: 8

            Repeater {
                model: root.pages

                StyledButton {
                    id: tab
                    required property int index
                    required property var modelData
                    implicitHeight: 44
                    horizontalPadding: 20
                    checked: root.currentPage === index
                    colBackgroundChecked: Appearance.colors.colSecondaryContainer
                    colForegroundChecked: Appearance.colors.colOnSecondaryContainer
                    colForegroundUnchecked: Appearance.colors.colOnSurfaceVariant
                    text: modelData.name
                    onClicked: root.currentPage = index

                    contentItem: RowLayout {
                        spacing: 8
                        MaterialSymbol {
                            text: tab.modelData.icon
                            fill: tab.checked ? 1 : 0
                            color: tab.colForeground
                            iconSize: 22
                        }
                        StyledText {
                            text: tab.text
                            color: tab.colForeground
                        }
                    }
                }
            }
        }
    }

    component OverviewPage: ContentPage {
        forceWidth: true
        baseWidth: 620

        ColumnLayout {
            Layout.fillWidth: true
            spacing: 8

            VpnConnectionCard {}

            NoticeBox {
                visible: Vpn.blocking
                Layout.fillWidth: true
                materialIcon: "gpp_bad"
                text: Translation.tr("The VPN is down and the kill switch blocks all traffic. Turn the VPN on again, or release the block.")

                StyledButton {
                    text: Translation.tr("Release block")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.release()
                }
            }

            VpnDiagnostics {}
        }

        ContentSection {
            icon: "shield_lock"
            title: Translation.tr("Connection")

            ConfigSwitch {
                id: autostartSwitch
                buttonIcon: "start"
                text: Vpn.busy === "autostart" ? Translation.tr("Applying...") : Translation.tr("Start at boot")
                enabled: Vpn.busy === "" && Vpn.managed && Vpn.profiles.length > 0
                checked: Vpn.enabled
                onCheckedChanged: {
                    if (checked !== Vpn.enabled)
                        Vpn.setAutostart(checked);
                }
                Connections {
                    target: Vpn
                    // A dismissed password prompt: back to the truth
                    function onBusyChanged() {
                        if (Vpn.busy === "")
                            autostartSwitch.checked = Qt.binding(() => Vpn.enabled);
                    }
                }
            }

            ConfigSwitch {
                id: killswitchSwitch
                buttonIcon: "gpp_maybe"
                text: Vpn.busy === "killswitch" ? Translation.tr("Applying...") : Translation.tr("Kill switch")
                enabled: Vpn.busy === "" && Vpn.managed
                checked: Vpn.killswitch
                onCheckedChanged: {
                    if (checked !== Vpn.killswitch)
                        Vpn.setKillswitch(checked);
                }
                Connections {
                    target: Vpn
                    function onBusyChanged() {
                        if (Vpn.busy === "")
                            killswitchSwitch.checked = Qt.binding(() => Vpn.killswitch);
                    }
                }
            }

            NoticeBox {
                Layout.fillWidth: true
                text: Translation.tr("The kill switch blocks non-local traffic outside the Xray tunnel until you turn the VPN off or release the block.")
            }

            ConfigRow {
                uniform: true
                ActionButton {
                    text: Vpn.busy === "restart" ? Translation.tr("Restarting...") : Translation.tr("Restart")
                    enabled: Vpn.busy === "" && Vpn.on
                    onClicked: Vpn.restart()
                }
                ActionButton {
                    text: Translation.tr("Logs")
                    onClicked: Vpn.openLogs()
                }
            }

            ConfigRow {
                visible: Vpn.installed && Vpn.managed && !Vpn.passwordless
                uniform: true
                ActionButton {
                    text: Translation.tr("Turn on/off without password")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.setupPasswordless()
                }
            }
        }

        ContentSection {
            visible: Vpn.hasSubscription && (Vpn.providerTitle !== "" || Vpn.traffic !== null || Vpn.expire > 0 || (Vpn.provider?.announce ?? "") !== "" || Vpn.provider?.banner || Vpn.updateAvailable)
            icon: "storefront"
            title: Translation.tr("Provider")

            ProviderCard {}

            // The provider's announcement / banner / expiry banner
            NoticeBox {
                visible: (Vpn.provider?.announce ?? "") !== ""
                Layout.fillWidth: true
                materialIcon: "campaign"
                text: Vpn.provider?.announce ?? ""

                StyledButton {
                    visible: (Vpn.provider?.announceUrl ?? "") !== ""
                    text: Translation.tr("Open")
                    onClicked: Vpn.openProviderLink(Vpn.provider.announceUrl)
                }
            }

            ProviderBanner {
                banner: Vpn.provider?.banner ?? null
            }

            ProviderBanner {
                visible: Vpn.expiringSoon
                banner: Vpn.provider?.expiryBanner ?? {
                    "text": Vpn.expired ? Translation.tr("The subscription has expired. Renew it with the provider to keep the VPN working.") : Translation.tr("The subscription expires soon: %1").arg(Vpn.expiryText),
                    "url": Vpn.provider?.webPageUrl || Vpn.provider?.supportUrl || ""
                }
                alert: true
            }

            NoticeBox {
                visible: Vpn.updateAvailable
                Layout.fillWidth: true
                materialIcon: "update"
                text: Translation.tr("The provider has changed the node list.")

                StyledButton {
                    text: Vpn.busy === "update" ? Translation.tr("Updating...") : Translation.tr("Update subscription")
                    enabled: Vpn.busy === ""
                    onClicked: Vpn.updateSubscription()
                }
            }
        }

        ContentSection {
            icon: "settings_backup_restore"
            title: Translation.tr("Subscription")

            StyledText {
                visible: Vpn.needsSubscription || Vpn.subscriptionStatus.length > 0
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Vpn.subscriptionStatus.length > 0 ? Vpn.subscriptionStatus : Translation.tr("Enter subscription URL to continue.")
            }

            MaterialTextField {
                id: detailsSubscriptionField
                Layout.fillWidth: true
                placeholderText: Vpn.hasSubscription ? Translation.tr("New subscription URL") : Translation.tr("Subscription URL")
                text: Vpn.subscriptionUrl
                onAccepted: Vpn.subscribe(text)
            }

            ConfigRow {
                uniform: true
                ActionButton {
                    text: Vpn.busy === "subscribe" ? Translation.tr("Loading...") : Translation.tr("Load subscription")
                    enabled: Vpn.busy === "" && Vpn.installed && detailsSubscriptionField.text.trim().length > 0
                    onClicked: Vpn.subscribe(detailsSubscriptionField.text)
                }
                ActionButton {
                    text: Vpn.busy === "update" ? Translation.tr("Updating...") : Translation.tr("Update subscription")
                    enabled: Vpn.busy === "" && Vpn.installed && Vpn.hasSubscription
                    onClicked: Vpn.updateSubscription()
                }
            }

            ConfigSwitch {
                buttonIcon: "fingerprint"
                text: Translation.tr("Send device ID")
                checked: Config.options.vpn.sendHwid
                onCheckedChanged: Config.options.vpn.sendHwid = checked
            }

            NoticeBox {
                Layout.fillWidth: true
                text: Translation.tr("Some providers limit the number of devices and refuse a subscription request without a device ID (x-hwid). The ID is derived from the machine ID and is the same for every request. The info from the provider (traffic, expiry, its routing) is refreshed by itself at the interval it asks for.")
            }
        }

        ContentSection {
            icon: "brightness_alert"
            title: Translation.tr("Danger Zone")
            color: Appearance.colors.colError
            iconColor: Appearance.colors.colError

            ConfigRow {
                uniform: true
                ActionButton {
                    id: deleteSubscriptionButton
                    property bool oneClicked: false
                    property string originalText: Vpn.busy === "unsubscribe" ? Translation.tr("Loading...") : Translation.tr("Delete subscription")
                    text: deleteSubscriptionButton.oneClicked ? Translation.tr("Click again to confirm") : deleteSubscriptionButton.originalText
                    enabled: Vpn.busy === "" && Vpn.managed && Vpn.profiles.length > 0
                    onClicked: {
                        if (deleteSubscriptionButton.oneClicked === false) {
                            deleteSubscriptionButton.oneClicked = true;
                        } else {
                            Vpn.deleteSubscription();
                            deleteSubscriptionButton.oneClicked = false;
                        }
                    }
                    colBackgroundUnchecked: Appearance.colors.colErrorContainer
                }
            }
        }
    }

    component NodesPage: ContentPage {
        forceWidth: true
        baseWidth: 620

        ContentSection {
            icon: "account_tree"
            title: Translation.tr("Nodes")

            StyledText {
                visible: Vpn.profiles.length === 0
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Translation.tr("No nodes yet: load a subscription on the Overview page.")
            }

            NoticeBox {
                visible: Vpn.profiles.some(p => p.insecure)
                Layout.fillWidth: true
                text: Translation.tr("Some nodes request insecure TLS. Xray still verifies their certificates.")
            }

            Repeater {
                model: Vpn.profiles
                delegate: StyledButton {
                    id: nodeDelegate
                    required property var modelData
                    readonly property bool switching: Vpn.busy === "select" && Vpn.selecting === modelData.tag
                    readonly property bool selected: modelData.isActive
                    Layout.fillWidth: true
                    implicitHeight: 60
                    horizontalPadding: 16
                    radius: Appearance.rounding.normal
                    colBackground: selected ? Appearance.colors.colSecondaryContainer : Appearance.m3colors.m3surfaceContainerHigh
                    colForeground: selected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
                    enabled: Vpn.busy === ""
                    text: modelData.name
                    onClicked: if (!selected) Vpn.selectProfile(modelData.tag)

                    contentItem: RowLayout {
                        spacing: 12
                        MaterialSymbol {
                            text: nodeDelegate.selected ? "check_circle" : "dns"
                            fill: nodeDelegate.selected ? 1 : 0
                            iconSize: 24
                            color: nodeDelegate.colForeground
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: nodeDelegate.text
                            elide: Text.ElideRight
                            color: nodeDelegate.colForeground
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: nodeDelegate.selected ? Font.DemiBold : Font.Normal
                        }

                        StyledText {
                            text: nodeDelegate.switching ? Translation.tr("Switching node...") : nodeDelegate.modelData.type
                            color: nodeDelegate.selected ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                            font.pixelSize: Appearance.font.pixelSize.smallie
                        }
                    }
                }
            }
        }
    }

    component RoutingPage: ContentPage {
        id: routingRoot
        forceWidth: true
        baseWidth: 620

        property string action: "direct"
        property string kind: "domain"
        property string jsonError: ""
        // The routing as saved in Config (what the editor shows unless edited)
        readonly property string savedJson: {
            Vpn.routing;
            return Vpn.routingJson();
        }
        readonly property var kinds: [
            {
                displayName: Translation.tr("Domain"),
                value: "domain",
                hint: "example.com"
            },
            {
                displayName: Translation.tr("Exact domain"),
                value: "full",
                hint: "www.example.com"
            },
            {
                displayName: Translation.tr("Keyword"),
                value: "keyword",
                hint: "google"
            },
            {
                displayName: "Regex",
                value: "regexp",
                hint: "^.+\\.example\\.com$"
            },
            {
                displayName: "IP CIDR",
                value: "ip",
                hint: "10.0.0.0/8"
            },
            {
                displayName: "Geosite",
                value: "geosite",
                hint: "youtube\ncategory-ru"
            },
            {
                displayName: "GeoIP",
                value: "geoip",
                hint: "ru\ntelegram"
            },
            {
                displayName: Translation.tr("Protocol"),
                value: "protocol",
                hint: "bittorrent\nquic"
            }
        ]

        function valuesFromText(text) {
            return text.split(/[\n,]+/).map(value => value.trim()).filter(value => value.length > 0);
        }

        NoticeBox {
            visible: Vpn.pending
            Layout.fillWidth: true
            materialIcon: "alt_route"
            text: Translation.tr("Routing changes are not applied yet. Applying restarts Xray; if it fails to start, the previous config is restored.")

            StyledButton {
                text: Vpn.isRoutingBusy ? Translation.tr("Applying...") : Translation.tr("Apply")
                enabled: Vpn.busy === ""
                onClicked: Vpn.applyRouting()
            }
        }

        ContentSection {
            icon: "call_split"
            title: Translation.tr("Unmatched traffic")

            ConfigSelectionArray {
                currentValue: Config.options.vpn.routing.defaultRoute
                onSelected: newValue => Config.options.vpn.routing.defaultRoute = newValue
                options: [
                    {
                        displayName: Translation.tr("Through VPN"),
                        icon: "vpn_lock",
                        value: "proxy"
                    },
                    {
                        displayName: Translation.tr("Direct"),
                        icon: "public",
                        value: "direct"
                    },
                    {
                        displayName: Translation.tr("As the provider says"),
                        icon: "storefront",
                        value: "provider"
                    }
                ]
            }

            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Translation.tr("Where traffic no rule matches goes. The local network always goes direct; DNS follows the route (direct names resolve directly, so CDNs answer with nearby servers).")
            }
        }

        ContentSection {
            icon: "alt_route"
            title: Translation.tr("Create routing rule")

            ContentSubsectionLabel {
                text: Translation.tr("Action")
            }

            ConfigSelectionArray {
                currentValue: routingRoot.action
                onSelected: newValue => routingRoot.action = newValue
                options: [
                    {
                        displayName: Translation.tr("Proxy"),
                        icon: "vpn_lock",
                        value: "proxy"
                    },
                    {
                        displayName: Translation.tr("Direct"),
                        icon: "public",
                        value: "direct"
                    },
                    {
                        displayName: Translation.tr("Block"),
                        icon: "block",
                        value: "block"
                    }
                ]
            }

            ContentSubsectionLabel {
                text: Translation.tr("Match by")
            }

            ConfigSelectionArray {
                currentValue: routingRoot.kind
                onSelected: newValue => routingRoot.kind = newValue
                options: routingRoot.kinds
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 120
                radius: Appearance.rounding.small
                color: Appearance.m3colors.m3surface
                border.width: 1
                border.color: ruleValuesField.activeFocus ? Appearance.m3colors.m3primary : Appearance.m3colors.m3outlineVariant
                clip: true

                StyledTextArea {
                    id: ruleValuesField
                    anchors {
                        fill: parent
                        margins: 12
                    }
                    background: null
                    clip: true
                    placeholderText: Translation.tr("Values, one per line or comma-separated") + "\n" + (routingRoot.kinds.find(k => k.value === routingRoot.kind)?.hint ?? "")
                    wrapMode: TextArea.Wrap
                }
            }

            StyledText {
                visible: routingRoot.kind === "geosite" || routingRoot.kind === "geoip"
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Translation.tr("GeoSite and GeoIP use Xray's installed .dat files. Legacy @source suffixes and app/path matches must be removed or disabled.")
            }

            ConfigRow {
                uniform: true
                ActionButton {
                    text: Translation.tr("Add rule")
                    enabled: ruleValuesField.text.trim().length > 0
                    onClicked: {
                        if (Vpn.addRule(routingRoot.action, routingRoot.kind, routingRoot.valuesFromText(ruleValuesField.text)))
                            ruleValuesField.text = "";
                    }
                }
            }
        }

        ContentSection {
            icon: "rule"
            title: Translation.tr("Current rules")

            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Config.options.vpn.routing.rules.length === 0 ? Translation.tr("No custom routing rules yet.") : Translation.tr("Checked top to bottom, the first match wins.")
            }

            Repeater {
                model: Config.options.vpn.routing.rules
                delegate: Rectangle {
                    id: ruleDelegate
                    required property var modelData
                    required property int index
                    readonly property bool ruleEnabled: modelData.enabled !== false
                    Layout.fillWidth: true
                    implicitHeight: ruleRow.implicitHeight + 22
                    radius: Appearance.rounding.normal
                    color: Appearance.colors.colLayer1
                    opacity: ruleEnabled ? 1 : 0.6

                    RowLayout {
                        id: ruleRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 14
                            rightMargin: 8
                        }
                        spacing: 8

                        MaterialSymbol {
                            text: ruleDelegate.modelData.action === "block" ? "block" : ruleDelegate.modelData.action === "direct" ? "public" : "vpn_lock"
                            iconSize: 22
                            color: Appearance.colors.colOnLayer1
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                text: (ruleDelegate.index + 1) + ". " + (ruleDelegate.modelData.action === "block" ? Translation.tr("Block") : ruleDelegate.modelData.action === "direct" ? Translation.tr("Direct") : Translation.tr("Proxy"))
                                elide: Text.ElideRight
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.normal
                                font.weight: Font.Medium
                            }

                            StyledText {
                                Layout.fillWidth: true
                                // Without match: a hand-written Xray rule
                                text: ruleDelegate.modelData.match !== undefined ? Array.from(ruleDelegate.modelData.match).join(", ") : JSON.stringify(Object.assign({}, ruleDelegate.modelData, {
                                    "action": undefined,
                                    "enabled": undefined
                                }))
                                wrapMode: Text.Wrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                        }

                        StyledSwitch {
                            checked: ruleDelegate.ruleEnabled
                            onClicked: Vpn.setRuleEnabled(ruleDelegate.index, checked)
                        }
                        RuleButton {
                            glyph: "arrow_upward"
                            enabled: ruleDelegate.index > 0
                            onClicked: Vpn.moveRule(ruleDelegate.index, -1)
                        }
                        RuleButton {
                            glyph: "arrow_downward"
                            enabled: ruleDelegate.index < Config.options.vpn.routing.rules.length - 1
                            onClicked: Vpn.moveRule(ruleDelegate.index, 1)
                        }
                        RuleButton {
                            glyph: "delete"
                            onClicked: Vpn.removeRule(ruleDelegate.index)
                        }
                    }
                }
            }

            ConfigRow {
                uniform: true
                ActionButton {
                    text: Vpn.isRoutingBusy ? Translation.tr("Applying...") : Translation.tr("Apply")
                    enabled: Vpn.busy === "" && Vpn.pending
                    onClicked: Vpn.applyRouting()
                }
                ActionButton {
                    text: Translation.tr("Clear")
                    enabled: Config.options.vpn.routing.rules.length > 0
                    onClicked: Vpn.clearRules()
                }
            }
        }

        ContentSection {
            icon: "storefront"
            title: Translation.tr("From the provider")

            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: {
                    const info = Vpn.provider?.routingInfo ?? {};
                    const r = Vpn.providerRouting;
                    if (!Vpn.hasSubscription)
                        return Translation.tr("Load a subscription first.");
                    let parts = [];
                    if (Vpn.providerRuleCount > 0)
                        parts.push(Translation.tr("Routing profile %1: %2 rules").arg(info.name ? `«${info.name}»` : "").arg(Vpn.providerRuleCount));
                    if (r.dns)
                        parts.push(Translation.tr("DNS servers"));
                    if (r.fakeip)
                        parts.push("FakeDNS");
                    if (r.fragment)
                        parts.push(Translation.tr("TLS fragmentation"));
                    if (r.sort === "name")
                        parts.push(Translation.tr("nodes sorted by name"));
                    if (info.final)
                        parts.push(Translation.tr("unmatched traffic: %1").arg(info.final === "direct" ? Translation.tr("Direct") : Translation.tr("Through VPN")));
                    let t = parts.length > 0 ? Translation.tr("The provider sends: %1.").arg(parts.join(", ")) : Translation.tr("The provider sends no routing of its own.");
                    if ((info.dropped ?? 0) > 0)
                        t += " " + Translation.tr("Unsupported provider entries skipped: %1.").arg(info.dropped);
                    return t + " " + Translation.tr("It is merged in by itself and refreshed with the subscription: its rules go after yours, so yours win.");
                }
            }

            ConfigSwitch {
                buttonIcon: "alt_route"
                text: Translation.tr("Provider's routing rules")
                checked: Config.options.vpn.routing.useProviderRules
                onCheckedChanged: Config.options.vpn.routing.useProviderRules = checked
            }

            ConfigSwitch {
                buttonIcon: "dns"
                text: Translation.tr("Provider's DNS")
                checked: Config.options.vpn.routing.useProviderDns
                onCheckedChanged: Config.options.vpn.routing.useProviderDns = checked
            }

            ConfigSwitch {
                buttonIcon: "splitscreen"
                text: Translation.tr("TLS fragmentation (if the provider asks)")
                checked: Config.options.vpn.routing.useProviderFragment
                onCheckedChanged: Config.options.vpn.routing.useProviderFragment = checked
            }

            Repeater {
                model: Config.options.vpn.routing.useProviderRules ? (Vpn.providerRouting.rules ?? []) : []
                delegate: Rectangle {
                    id: providerRuleDelegate
                    required property var modelData
                    Layout.fillWidth: true
                    implicitHeight: providerRuleRow.implicitHeight + 18
                    radius: Appearance.rounding.normal
                    color: Appearance.colors.colLayer1
                    opacity: 0.85

                    RowLayout {
                        id: providerRuleRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 14
                            rightMargin: 14
                        }
                        spacing: 8

                        MaterialSymbol {
                            text: providerRuleDelegate.modelData.action === "block" ? "block" : providerRuleDelegate.modelData.action === "direct" ? "public" : "vpn_lock"
                            iconSize: 20
                            color: Appearance.colors.colOnLayer1
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: (providerRuleDelegate.modelData.match ?? []).join(", ")
                            wrapMode: Text.Wrap
                            maximumLineCount: 2
                            elide: Text.ElideRight
                            color: Appearance.colors.colSubtext
                            font.pixelSize: Appearance.font.pixelSize.smaller
                        }
                    }
                }
            }
        }

        ContentSection {
            icon: "dns"
            title: Translation.tr("DNS")

            ConfigSwitch {
                buttonIcon: "frame_inspect"
                text: Translation.tr("Enable FakeIP")
                checked: Config.options.vpn.routing.fakeip
                onCheckedChanged: Config.options.vpn.routing.fakeip = checked
            }

            NoticeBox {
                Layout.fillWidth: true
                text: Translation.tr("FakeIP speeds up DNS resolution and prevents leaks, but may break some apps (Spotify, Discord, games). Disabled by default.")
            }

            StyledText {
                visible: Config.options.vpn.routing.useProviderDns && Vpn.providerRouting.dns?.remote !== undefined
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Translation.tr("The provider's remote DNS server (%1) is used instead of this one; turn off \"Provider's DNS\" to use yours.").arg(Vpn.providerRouting.dns?.remote?.server ?? "")
            }

            MaterialTextField {
                Layout.fillWidth: true
                placeholderText: Translation.tr("Remote DNS server (DoH, through the VPN)")
                text: Config.options.vpn.routing.remoteDns
                onEditingFinished: Config.options.vpn.routing.remoteDns = text.trim()
            }
        }

        ContentSection {
            icon: "speed"
            title: "Hysteria2"

            ConfigSpinBox {
                icon: "upload"
                text: Translation.tr("Upload, Mbps (0 = from the subscription)")
                from: 0
                to: 10000
                stepSize: 10
                value: Config.options.vpn.routing.hysteria2UpMbps
                onValueChanged: Config.options.vpn.routing.hysteria2UpMbps = value
            }

            ConfigSpinBox {
                icon: "download"
                text: Translation.tr("Download, Mbps (0 = from the subscription)")
                from: 0
                to: 10000
                stepSize: 10
                value: Config.options.vpn.routing.hysteria2DownMbps
                onValueChanged: Config.options.vpn.routing.hysteria2DownMbps = value
            }
        }

        ContentSection {
            icon: "data_object"
            title: Translation.tr("Advanced JSON")

            StyledText {
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                text: Translation.tr("A rule has an action (proxy, direct, block) and a match list, or native Xray conditions such as network and port. Takes effect on Apply.")
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 320
                radius: Appearance.rounding.small
                color: Appearance.m3colors.m3surface
                border.width: 1
                border.color: routingEditor.activeFocus ? Appearance.m3colors.m3primary : Appearance.m3colors.m3outlineVariant
                clip: true

                ScrollView {
                    id: routingScroll
                    anchors {
                        fill: parent
                        margins: 8
                    }
                    clip: true
                    ScrollBar.vertical.policy: ScrollBar.AsNeeded
                    ScrollBar.horizontal.policy: ScrollBar.AsNeeded

                    StyledTextArea {
                        id: routingEditor
                        readonly property bool dirty: text !== routingRoot.savedJson
                        width: routingScroll.availableWidth
                        background: null
                        clip: true
                        text: routingRoot.savedJson
                        font.family: Appearance.font.family.monospace
                        wrapMode: TextArea.Wrap

                        // The settings above changed: follow them unless edited here
                        Connections {
                            target: routingRoot
                            function onSavedJsonChanged() {
                                if (!routingEditor.activeFocus)
                                    routingEditor.text = routingRoot.savedJson;
                            }
                        }
                    }
                }
            }

            StyledText {
                visible: routingRoot.jsonError.length > 0
                Layout.fillWidth: true
                wrapMode: Text.Wrap
                color: Appearance.colors.colError
                text: routingRoot.jsonError
            }

            ConfigRow {
                uniform: true
                ActionButton {
                    text: Translation.tr("Reset")
                    enabled: routingEditor.dirty
                    onClicked: {
                        routingEditor.text = routingRoot.savedJson;
                        routingRoot.jsonError = "";
                    }
                }
                ActionButton {
                    text: Translation.tr("Save JSON")
                    enabled: routingEditor.dirty
                    onClicked: {
                        routingRoot.jsonError = Vpn.saveRoutingJson(routingEditor.text);
                        if (routingRoot.jsonError === "")
                            routingEditor.text = routingRoot.savedJson;
                    }
                }
            }

            NoticeBox {
                Layout.fillWidth: true
                materialIcon: "merge"
                text: Translation.tr("Local Xray overlay: %1").arg(Vpn.overlayPath)

                StyledButton {
                    text: Translation.tr("Edit")
                    onClicked: Vpn.editOverlay()
                }
            }
        }
    }

    Component {
        id: overviewPage
        OverviewPage {}
    }

    Component {
        id: nodesPage
        NodesPage {}
    }

    Component {
        id: routingPage
        RoutingPage {}
    }

    // Title, traffic and expiry from the provider, its links
    component ProviderCard: Rectangle {
        Layout.fillWidth: true
        implicitHeight: providerColumn.implicitHeight + 28
        radius: Appearance.rounding.large
        color: Appearance.colors.colLayer1

        ColumnLayout {
            id: providerColumn
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 18
                rightMargin: 18
            }
            spacing: 8

            StyledText {
                Layout.fillWidth: true
                text: Vpn.providerTitle !== "" ? Vpn.providerTitle : Translation.tr("Subscription")
                elide: Text.ElideRight
                font.pixelSize: Appearance.font.pixelSize.larger
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer1
            }

            StyledText {
                visible: Vpn.providerDescription !== ""
                Layout.fillWidth: true
                text: Vpn.providerDescription
                wrapMode: Text.Wrap
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
            }

            RowLayout {
                visible: Vpn.trafficText !== ""
                Layout.fillWidth: true
                spacing: 10
                MaterialSymbol {
                    text: "data_usage"
                    iconSize: 20
                    color: Appearance.colors.colOnLayer1
                }
                StyledText {
                    Layout.fillWidth: true
                    text: Translation.tr("Traffic") + ": " + Vpn.trafficText
                    color: Appearance.colors.colOnLayer1
                }
            }

            StyledProgressBar {
                visible: Vpn.trafficTotal > 0
                Layout.fillWidth: true
                value: Math.min(1, Vpn.trafficUsed / Math.max(1, Vpn.trafficTotal))
                highlightColor: value > 0.9 ? Appearance.colors.colError : Appearance.colors.colPrimary
            }

            RowLayout {
                visible: Vpn.expiryText !== ""
                Layout.fillWidth: true
                spacing: 10
                MaterialSymbol {
                    text: Vpn.expiringSoon ? "event_busy" : "event"
                    iconSize: 20
                    color: Vpn.expiringSoon ? Appearance.colors.colError : Appearance.colors.colOnLayer1
                }
                StyledText {
                    Layout.fillWidth: true
                    text: Vpn.expiryText
                    color: Vpn.expiringSoon ? Appearance.colors.colError : Appearance.colors.colOnLayer1
                }
            }

            RowLayout {
                visible: (Vpn.provider?.supportUrl ?? "") !== "" || (Vpn.provider?.webPageUrl ?? "") !== ""
                Layout.fillWidth: true
                spacing: 8
                StyledButton {
                    visible: (Vpn.provider?.supportUrl ?? "") !== ""
                    text: Translation.tr("Support")
                    onClicked: Vpn.openProviderLink(Vpn.provider.supportUrl)
                }
                StyledButton {
                    visible: (Vpn.provider?.webPageUrl ?? "") !== ""
                    text: Translation.tr("Website")
                    onClicked: Vpn.openProviderLink(Vpn.provider.webPageUrl)
                }
                Item {
                    Layout.fillWidth: true
                }
                StyledText {
                    text: Vpn.isChecking ? Translation.tr("Checking...") : (Vpn.provider?.fetched ? Translation.tr("Updated %1").arg(new Date(Vpn.provider.fetched * 1000).toLocaleString(Qt.locale(), Locale.ShortFormat)) : "")
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                }
            }
        }
    }

    // A provider's banner { text, buttonText, url, color, buttonColor }
    component ProviderBanner: NoticeBox {
        id: bannerBox
        property var banner: null
        property bool alert: false
        visible: banner !== null && (banner?.text ?? "") !== ""
        Layout.fillWidth: true
        materialIcon: alert ? "event_busy" : "sell"
        text: banner?.text ?? ""
        color: (banner?.color ?? "") !== "" ? banner.color : alert ? Appearance.colors.colErrorContainer : Appearance.colors.colPrimaryContainer

        StyledButton {
            visible: (bannerBox.banner?.url ?? "") !== ""
            text: (bannerBox.banner?.buttonText ?? "") !== "" ? bannerBox.banner.buttonText : Translation.tr("Open")
            colBackgroundUnchecked: (bannerBox.banner?.buttonColor ?? "") !== "" ? bannerBox.banner.buttonColor : Appearance.colors.colLayer2
            onClicked: Vpn.openProviderLink(bannerBox.banner.url)
        }
    }

    component ActionButton: StyledButton {
        Layout.fillWidth: true
        implicitHeight: 44
        radius: Appearance.rounding.full
        colBackgroundUnchecked: Appearance.colors.colLayer2
        colForegroundUnchecked: Appearance.colors.colOnLayer2
    }

    component RuleButton: RippleButton {
        required property string glyph
        Layout.fillWidth: false
        implicitWidth: 36
        implicitHeight: 36
        buttonRadius: Appearance.rounding.full
        contentItem: MaterialSymbol {
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            text: parent.glyph
            iconSize: 20
            color: Appearance.colors.colOnLayer1
            opacity: parent.enabled ? 1 : 0.4
        }
    }

    component InfoCard: Rectangle {
        required property string icon
        required property string title
        required property string value

        Layout.fillWidth: true
        implicitHeight: infoRow.implicitHeight + 22
        radius: Appearance.rounding.normal
        color: Appearance.colors.colLayer1

        RowLayout {
            id: infoRow
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 14
                rightMargin: 14
            }
            spacing: 12

            MaterialSymbol {
                text: icon
                iconSize: 24
                color: Appearance.colors.colOnLayer1
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 2

                StyledText {
                    text: title
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                }

                StyledText {
                    Layout.fillWidth: true
                    text: value
                    elide: Text.ElideRight
                    color: Appearance.colors.colOnLayer1
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.Medium
                }
            }
        }
    }
}
