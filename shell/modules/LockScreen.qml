import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pam
import qs.services
import qs.components

// macOS-style lock screen: date and large clock over the wallpaper, a compact
// avatar and password field at the bottom. Uses ext-session-lock, so it is a
// real lock.
Scope {
    id: lock

    property string status: ""
    property bool busy: false

    PamContext {
        id: pam
        onResponseRequiredChanged: if (responseRequired && lock.pending !== "") {
            respond(lock.pending);
            lock.pending = "";
        }
        onCompleted: result => {
            lock.busy = false;
            if (result === PamResult.Success) {
                lock.status = "";
                Lock.locked = false;
            } else {
                lock.status = "Incorrect password";
                lock.shake();
            }
        }
    }

    property string pending: ""
    signal shake()

    function submit(pw) {
        if (busy || pw === "") return;
        busy = true;
        status = "";
        pending = pw;
        pam.start();
    }

    WlSessionLock {
        locked: Lock.locked

        WlSessionLockSurface {
            id: surface
            color: "black"

            // macOS shows the wallpaper itself on the lock screen (or a frame
            // of the screen saver), softly dimmed - not the heavy iOS blur.
            Image {
                id: wall
                anchors.fill: parent
                source: "file://" + Settings.wallpaper
                fillMode: Image.PreserveAspectCrop
                sourceSize: Qt.size(surface.width, surface.height)
            }
            Rectangle {
                anchors.fill: parent
                color: Qt.rgba(0, 0, 0, 0.22)
            }

            SystemClock { id: clock; precision: SystemClock.Seconds }

            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                y: parent.height * 0.08
                spacing: 0
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: I18n.date(clock.date, I18n.english ? "dddd, MMMM d" : "dddd, d. MMMM")
                    color: Qt.rgba(1, 1, 1, 0.85)
                    font.pixelSize: Theme.px(17)
                    font.weight: Font.Medium
                }
                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: Qt.formatTime(clock.date, Settings.clock24h ? "HH:mm" : "h:mm")
                    color: Qt.rgba(1, 1, 1, 0.95)
                    font.family: Theme.fontDisplay
                    font.pixelSize: Theme.px(116)
                    // macOS draws the lock clock huge and heavy, tightly tracked.
                    font.weight: Font.Bold
                    font.letterSpacing: -2
                }
            }

            Column {
                id: login
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: parent.height * 0.08
                spacing: 10

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 48; height: 48; radius: 24
                    color: Qt.rgba(1, 1, 1, 0.25)
                    clip: true
                    Image {
                        id: face
                        anchors.fill: parent
                        source: "file://" + Quickshell.env("HOME") + "/.face"
                        fillMode: Image.PreserveAspectCrop
                    }
                    Icon {
                        visible: face.status !== Image.Ready
                        anchors.centerIn: parent
                        size: 24
                        name: "person"
                        color: "white"
                    }
                }

                Rectangle {
                    id: field
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 224
                    height: 30
                    radius: 15
                    color: Qt.rgba(1, 1, 1, 0.22)
                    border.color: Qt.rgba(1, 1, 1, 0.3)

                    SequentialAnimation {
                        id: shakeAnim
                        loops: 2
                        NumberAnimation { target: field; property: "anchors.horizontalCenterOffset"; to: -10; duration: Theme.ms(50) }
                        NumberAnimation { target: field; property: "anchors.horizontalCenterOffset"; to: 10; duration: Theme.ms(100) }
                        NumberAnimation { target: field; property: "anchors.horizontalCenterOffset"; to: 0; duration: Theme.ms(50) }
                    }
                    Connections { target: lock; function onShake() { shakeAnim.restart(); pw.text = ""; } }

                    TextInput {
                        selectionColor: Theme.accent
                        selectedTextColor: "white"
                        id: pw
                        anchors.fill: parent
                        anchors.leftMargin: 13
                        anchors.rightMargin: 30
                        verticalAlignment: TextInput.AlignVCenter
                        echoMode: TextInput.Password
                        passwordCharacter: "●"
                        color: "white"
                        font.family: Theme.font
                        font.pixelSize: Theme.px(12)
                        focus: true
                        enabled: !lock.busy
                        onAccepted: lock.submit(text)
                        Label {
                            visible: !pw.text
                            text: I18n.tr("Enter Password")
                            color: Qt.rgba(1, 1, 1, 0.6)
                            font.pixelSize: Theme.px(12)
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }

                    Icon {
                        anchors.right: parent.right
                        anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        visible: pw.text.length > 0
                        size: 16
                        name: "arrow-right-circle"
                        color: "white"
                        MouseArea { anchors.fill: parent; onClicked: lock.submit(pw.text) }
                    }
                }

                Label {
                    anchors.horizontalCenter: parent.horizontalCenter
                    // macOS shows nothing under the field unless something went wrong.
                    visible: lock.status !== ""
                    text: lock.status
                    color: "#FFB4A8"
                    font.pixelSize: Theme.px(11)
                }
            }
        }
    }
}
