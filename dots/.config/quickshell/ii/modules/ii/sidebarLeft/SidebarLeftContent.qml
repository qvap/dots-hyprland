import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import Quickshell
import QtQuick.Controls
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Qt.labs.synchronizer

Item {
    id: root
    required property var scopeRoot
    property int sidebarPadding: 10
    anchors.fill: parent
    property bool aiChatEnabled: Config.options.policies.ai !== 0
    property bool aiFlowEnabled: Config.options.effects.aiFlowEnabled
    property bool effectsEnabled: Config.options.effects.enabled
    property bool translatorEnabled: Config.options.sidebar.translator.enable
    property bool animeEnabled: Config.options.policies.weeb !== 0
    property bool animeCloset: Config.options.policies.weeb === 2
    property var tabButtonList: [...(root.aiChatEnabled ? [
                {
                    "icon": "neurology",
                    "name": Translation.tr("Intelligence")
                }
            ] : []), ...(root.translatorEnabled ? [
                {
                    "icon": "translate",
                    "name": Translation.tr("Translator")
                }
            ] : []), ...((root.animeEnabled && !root.animeCloset) ? [
                {
                    "icon": "bookmark_heart",
                    "name": Translation.tr("Anime")
                }
            ] : []), {
                "icon": "lightbulb",
                "name": Translation.tr("WLED")
            }]
    property int tabCount: swipeView.count

    function focusActiveItem() {
        swipeView.currentItem.forceActiveFocus();
    }

    Keys.onPressed: event => {
        if (event.modifiers === Qt.ControlModifier) {
            if (event.key === Qt.Key_PageDown) {
                swipeView.incrementCurrentIndex();
                event.accepted = true;
            } else if (event.key === Qt.Key_PageUp) {
                swipeView.decrementCurrentIndex();
                event.accepted = true;
            }
        }
    }

    QtObject {
        id: flow

        function splash() {
            const item = flowLoader.item;
            if (item && item["splash"])
                item["splash"]();
        }
    }

    Loader {
        id: flowLoader
        anchors.fill: parent
        active: root.effectsEnabled && root.aiFlowEnabled
        sourceComponent: flowComponent

        Binding {
            target: flowLoader.item
            property: "isAiTabActive"
            value: tabBar.isAiTabActive
            when: flowLoader.item !== null
        }

        Binding {
            target: flowLoader.item
            property: "isAiChatEmpty"
            value: {
                /* connects to current view and asks for isChatEmpty
                    IMPLIES that isChatEmpty property is EXCLUSIVE */
                var item = swipeView.currentItem;
                return (item && item.isChatEmpty !== undefined) ? item.isChatEmpty : true;
            }
            when: flowLoader.item !== null
        }
    }

    Component {
        id: flowComponent

        AiFlow {
            anchors.fill: parent
        }
    }

    ColumnLayout {
        anchors {
            fill: parent
            margins: sidebarPadding
        }
        spacing: sidebarPadding

        Toolbar {
            visible: tabButtonList.length > 0
            Layout.alignment: Qt.AlignHCenter
            scale: Math.min(1, Math.max(0, root.width - 2 * root.sidebarPadding) / implicitWidth)
            enableShadow: false
            ToolbarTabBar {
                id: tabBar
                Layout.alignment: Qt.AlignHCenter
                tabButtonList: root.tabButtonList
                currentIndex: swipeView.currentIndex
            }
        }

        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            implicitWidth: swipeView.implicitWidth
            implicitHeight: swipeView.implicitHeight
            radius: Appearance.rounding.normal
            color: Appearance.colors.colLayer1

            SwipeView { // Content pages
                id: swipeView
                anchors.fill: parent
                spacing: 10
                currentIndex: tabBar.currentIndex

                clip: true
                layer.enabled: true
                layer.effect: OpacityMask {
                    maskSource: Rectangle {
                        width: swipeView.width
                        height: swipeView.height
                        radius: Appearance.rounding.small
                    }
                }

                contentChildren: [
                    ...(root.aiChatEnabled ? [aiChat.createObject()] : []),
                    ...(root.translatorEnabled ? [translator.createObject()] : []),
                    ...(root.animeEnabled && !root.animeCloset ? [anime.createObject()] : []),
                    wled.createObject(),
                    ...(root.animeCloset ? [anime.createObject()] : [])
                ]
            }
        }

        Component {
            id: aiChat
            AiChat {
                onFirstMessageSent: {
                    flow.splash();
                }
            }
        }
        Component {
            id: translator
            Translator {}
        }
        Component {
            id: anime
            Anime {}
        }
        Component {
            id: wled
            Loader {
                active: SwipeView.isCurrentItem && GlobalStates.sidebarLeftOpen
                sourceComponent: WledPanel {}
            }
        }
    }
}
