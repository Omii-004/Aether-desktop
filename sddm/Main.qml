import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "theme"
import "components"

Item {
    id: root

    width: Screen.width
    height: Screen.height

    readonly property real scaleFactor: Screen.height / 1080

    // Interface layout positioning: "center", "left", "right", or "auto"
    readonly property string layoutPosition: {
        if (typeof config !== "undefined" && config.LayoutPosition) {
            return config.LayoutPosition.toLowerCase()
        }
        return "center"
    }

    readonly property string effectiveLayoutPosition: {
        if (root.layoutPosition === "auto") {
            var bg = (typeof config !== "undefined" && config.BackgroundImage) ? config.BackgroundImage.toLowerCase() : ""
            if (bg.indexOf(".left.") !== -1 || bg.indexOf("_left.") !== -1) return "left"
            if (bg.indexOf(".right.") !== -1 || bg.indexOf("_right.") !== -1) return "right"
            if (root.width / Math.max(1, root.height) > 1.85) return "left"
            return "center"
        }
        if (root.layoutPosition === "left" || root.layoutPosition === "right") {
            return root.layoutPosition
        }
        return "center"
    }

    // Escape key safety: quits only in standalone test harness; resets fields in SDDM
    Shortcut {
        sequence: "Escape"
        onActivated: {
            if (typeof sddm === "undefined") {
                Qt.quit()
            } else {
                passwordInput.text = ""
                errorToast.message = ""
                passwordInput.forceActiveFocus()
            }
        }
    }

    // SDDM Authentication signals
    Connections {
        target: (typeof sddm !== "undefined") ? sddm : null

        function onLoginSucceeded() {
            loginBtn.busy = false
            errorToast.isError = false
            errorToast.message = "Welcome back!"
            musicPlayer.fadeOutAndStop()
            fadeOutAnim.start()
        }

        function onLoginFailed() {
            loginBtn.busy = false
            passwordInput.text = ""
            errorToast.isError = true
            errorToast.message = "Authentication failed. Please try again."
            passwordInput.forceActiveFocus()
        }

        function onInformationMessage(message) {
            errorToast.isError = false
            errorToast.message = message
        }
    }

    // Session entry fade-out animation
    NumberAnimation {
        id: fadeOutAnim
        target: root
        property: "opacity"
        to: 0.0
        duration: AetherTheme.animSlow
    }

    function handleLogin() {
        errorToast.message = ""
        if (usernameInput.text.trim().length === 0) {
            errorToast.isError = true
            errorToast.message = "Please enter your username"
            usernameInput.forceActiveFocus()
            return
        }
        if (passwordInput.text.length === 0) {
            errorToast.isError = true
            errorToast.message = "Please enter your password"
            passwordInput.forceActiveFocus()
            return
        }

        loginBtn.busy = true

        if (typeof sddm !== "undefined") {
            sddm.login(usernameInput.text.trim(), passwordInput.text, sessionSelector.selectedIndex)
        } else {
            // Simulated response in test mode
            testTimer.restart()
        }
    }

    Timer {
        id: testTimer
        interval: 600
        onTriggered: {
            loginBtn.busy = false
            errorToast.isError = false
            errorToast.message = "Test Mode: Authentication triggered for " + usernameInput.text
        }
    }

    // Multi-mode background engine (gradient, image, or video with breathing ambient glow)
    Background {
        id: bgEngine
        scaleFactor: root.scaleFactor
        layoutPosition: root.effectiveLayoutPosition
    }

    // Central Interface
        // Main Interface Container (Configurable position: Center, Left, Right, Auto)
    ColumnLayout {
        id: mainInterface
        width: AetherTheme.responsiveCardWidth(root.scaleFactor)
        spacing: Math.round(12 * root.scaleFactor)
        anchors.verticalCenter: parent.verticalCenter

        anchors.horizontalCenter: (root.effectiveLayoutPosition === "center") ? parent.horizontalCenter : undefined
        anchors.left: (root.effectiveLayoutPosition === "left") ? parent.left : undefined
        anchors.leftMargin: (root.effectiveLayoutPosition === "left") ? AetherTheme.responsiveSideMargin(root.scaleFactor) : 0
        anchors.right: (root.effectiveLayoutPosition === "right") ? parent.right : undefined
        anchors.rightMargin: (root.effectiveLayoutPosition === "right") ? AetherTheme.responsiveSideMargin(root.scaleFactor) : 0

        Clock {
            scaleFactor: root.scaleFactor
            timeFormat: (typeof config !== "undefined" && config.TimeFormat) ? config.TimeFormat : "hh:mm"
            dateFormat: (typeof config !== "undefined" && config.DateFormat) ? config.DateFormat : "dddd, dd MMMM yyyy"
            Layout.alignment: Qt.AlignHCenter
        }

        ErrorToast {
            id: errorToast
            scaleFactor: root.scaleFactor
            Layout.fillWidth: true
        }

        // Login Glass Card
        Rectangle {
            id: loginCard
            Layout.fillWidth: true
            Layout.preferredHeight: cardContent.implicitHeight + Math.round(AetherTheme.panelPadding * 1.5 * root.scaleFactor)
            radius: Math.round(AetherTheme.radiusGlass * root.scaleFactor)
            color: AetherTheme.glassSurface
            border.color: AetherTheme.glassBorder
            border.width: 1

            // Subtle inner rim highlight for glassmorphism
            Rectangle {
                anchors.fill: parent
                anchors.margins: 1
                radius: Math.max(0, parent.radius - 1)
                color: "transparent"
                border.color: Qt.rgba(1, 1, 1, 0.04)
                border.width: 1
            }

            ColumnLayout {
                id: cardContent
                anchors.fill: parent
                anchors.margins: Math.round(AetherTheme.panelPadding * root.scaleFactor)
                spacing: Math.round(12 * root.scaleFactor)

                Text {
                    text: (typeof config !== "undefined" && config.Greeting) ? config.Greeting : "Welcome back"
                    color: AetherTheme.textPrimary
                    font.family: AetherTheme.fontFamily
                    font.pixelSize: Math.round(AetherTheme.fontSizeHeader * root.scaleFactor)
                    font.weight: AetherTheme.weightHeader
                    Layout.alignment: Qt.AlignHCenter
                }

                Text {
                    text: (typeof config !== "undefined" && config.Subtitle) ? config.Subtitle : "Enter your credentials to continue"
                    color: AetherTheme.textSecondary
                    font.family: AetherTheme.fontFamily
                    font.pixelSize: Math.round(AetherTheme.fontSizeCaption * root.scaleFactor)
                    Layout.alignment: Qt.AlignHCenter
                }

                UsernameField {
                    id: usernameInput
                    scaleFactor: root.scaleFactor
                    Layout.fillWidth: true
                    text: (typeof userModel !== "undefined" && userModel && userModel.lastUser) ? userModel.lastUser : ""
                    onAccepted: passwordInput.forceActiveFocus()
                }

                PasswordField {
                    id: passwordInput
                    scaleFactor: root.scaleFactor
                    Layout.fillWidth: true
                    onAccepted: root.handleLogin()
                }

                LoginButton {
                    id: loginBtn
                    scaleFactor: root.scaleFactor
                    Layout.fillWidth: true
                    onClicked: root.handleLogin()
                }
            }
        }

        Text {
            text: (typeof config !== "undefined" && config.Tagline) ? config.Tagline : "A quiet space between worlds"
            color: AetherTheme.textMuted
            font.family: AetherTheme.fontFamily
            font.pixelSize: Math.round(AetherTheme.fontSizeFootnote * root.scaleFactor)
            font.letterSpacing: AetherTheme.letterSpacingSubtle * root.scaleFactor
            Layout.alignment: Qt.AlignHCenter
            Layout.topMargin: Math.round(4 * root.scaleFactor)
        }
    }

        // Bottom Navigation Bar
    Item {
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.margins: Math.round(28 * root.scaleFactor)
        height: Math.round(42 * root.scaleFactor)

        SessionSelector {
            id: sessionSelector
            scaleFactor: root.scaleFactor
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
        }

        MusicPlayer {
            id: musicPlayer
            scaleFactor: root.scaleFactor
            anchors.centerIn: parent
        }

        PowerMenu {
            id: powerMenu
            scaleFactor: root.scaleFactor
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
        }
    }

    Component.onCompleted: {
        if (usernameInput.text.length > 0) {
            passwordInput.forceActiveFocus()
        } else {
            usernameInput.forceActiveFocus()
        }
    }
}