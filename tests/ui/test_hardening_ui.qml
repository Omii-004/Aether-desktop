import QtQuick
import QtQuick.Layouts
import "../../sddm/theme" as Theme
import "../../sddm/components" as Comp

Item {
    id: root
    width: 1920
    height: 1080

    property int passed: 0
    property int failed: 0
    property var geoPairs: []
    property var resolutions: [
        { name: "1920x1080", w: 1920, h: 1080 },
        { name: "1366x768",  w: 1366, h: 768  },
        { name: "1280x720",  w: 1280, h: 720  },
        { name: "2560x1080", w: 2560, h: 1080 },
        { name: "3440x1440", w: 3440, h: 1440 }
    ]

    function check(cond, label) {
        if (cond) {
            passed++
            console.log("[PASS] " + label)
        } else {
            failed++
            console.log("[FAIL] " + label)
        }
    }

    function buildCard(sf) {
        var qmlStr = '
            import QtQuick
            import QtQuick.Layouts
            import "../../sddm/theme" as Theme
            import "../../sddm/components" as Comp
            ColumnLayout {
                id: outerCol
                property real sf: ' + sf + '
                width: Theme.AetherTheme.responsiveCardWidth(sf)
                property alias card: loginCard
                property alias content: cardContent
                property alias btn: loginBtn
                Rectangle {
                    id: loginCard
                    Layout.fillWidth: true
                    Layout.preferredHeight: cardContent.implicitHeight + (2 * Math.round(Theme.AetherTheme.panelPadding * outerCol.sf))
                    ColumnLayout {
                        id: cardContent
                        anchors.fill: parent
                        anchors.margins: Math.round(Theme.AetherTheme.panelPadding * outerCol.sf)
                        spacing: Math.round(12 * outerCol.sf)
                        Text { text: "Welcome back"; font.pixelSize: Math.round(Theme.AetherTheme.fontSizeHeader * outerCol.sf) }
                        Text { text: "Enter your credentials to continue"; font.pixelSize: Math.round(Theme.AetherTheme.fontSizeCaption * outerCol.sf) }
                        Comp.UsernameField { scaleFactor: outerCol.sf; Layout.fillWidth: true }
                        Comp.PasswordField { scaleFactor: outerCol.sf; Layout.fillWidth: true }
                        Comp.LoginButton { id: loginBtn; scaleFactor: outerCol.sf; Layout.fillWidth: true }
                    }
                }
            }
        '
        return Qt.createQmlObject(qmlStr, root)
    }

    Component.onCompleted: {
        // 1. Test Main.qml effectiveLayoutPosition
        var layoutCases = [
            { label: "auto ultrawide no hint -> center", cfg: { LayoutPosition: "auto", BackgroundImage: "/a/sky.png" }, w: 2560, h: 1080, exp: "center" },
            { label: "auto .left. hint -> left", cfg: { LayoutPosition: "auto", BackgroundImage: "/a/hero.left.png" }, w: 1920, h: 1080, exp: "left" },
            { label: "auto _right. hint -> right", cfg: { LayoutPosition: "auto", BackgroundImage: "/a/hero_right.png" }, w: 1920, h: 1080, exp: "right" },
            { label: "explicit left", cfg: { LayoutPosition: "left" }, w: 1920, h: 1080, exp: "left" },
            { label: "explicit right", cfg: { LayoutPosition: "right" }, w: 1920, h: 1080, exp: "right" },
            { label: "explicit center", cfg: { LayoutPosition: "Center" }, w: 1920, h: 1080, exp: "center" }
        ]
        for (var i = 0; i < layoutCases.length; ++i) {
            var lc = layoutCases[i]
            var mqml = 'import QtQuick; Item { width: ' + lc.w + '; height: ' + lc.h + '; property var config: (' + JSON.stringify(lc.cfg) + '); Loader { source: "../../sddm/Main.qml" } }'
            var mobj = Qt.createQmlObject(mqml, root)
            var gotPos = mobj.children[0].item ? mobj.children[0].item.effectiveLayoutPosition : ""
            check(gotPos === lc.exp, "Layout " + lc.label + " (" + gotPos + ")")
            mobj.destroy()
        }

        // 2. Test MusicPlayer volume validation & clamping
        var volCases = [
            { label: "missing", cfg: {}, exp: 0.5 },
            { label: "invalid 'abc'", cfg: { Volume: "abc" }, exp: 0.5 },
            { label: "whitespace '   '", cfg: { Volume: "   " }, exp: 0.5 },
            { label: "Infinity", cfg: { Volume: "Infinity" }, exp: 0.5 },
            { label: "numeric 0", cfg: { Volume: 0 }, exp: 0.0 },
            { label: "negative '-0.5'", cfg: { Volume: "-0.5" }, exp: 0.0 },
            { label: "above 1.0 '2.4'", cfg: { Volume: "2.4" }, exp: 1.0 },
            { label: "valid '0.35'", cfg: { Volume: "0.35" }, exp: 0.35 }
        ]
        for (var k = 0; k < volCases.length; ++k) {
            var vc = volCases[k]
            var vqml = 'import QtQuick; import "../../sddm/components" as C; Item { property var config: (' + JSON.stringify(vc.cfg) + '); C.MusicPlayer { id: m } function v() { return m.defaultVolume } }'
            var vobj = Qt.createQmlObject(vqml, root)
            var gotVol = vobj.v()
            check(Math.abs(gotVol - vc.exp) < 0.001, "MusicPlayer volume " + vc.label + " -> " + gotVol)
            vobj.destroy()
        }

        // 3. Stage loginCard height tests across resolutions
        for (var r = 0; r < resolutions.length; ++r) {
            geoPairs.push({ res: resolutions[r], col: buildCard(resolutions[r].h / 1080.0) })
        }
    }

    Timer {
        interval: 200
        running: true
        onTriggered: {
            for (var i = 0; i < geoPairs.length; ++i) {
                var gp = geoPairs[i]
                var c = gp.col
                var deficit = c.content.implicitHeight - c.content.height
                var overflow = (c.btn.y + c.btn.height) - c.content.height
                check(deficit === 0 && overflow === 0, "Card geometry " + gp.res.name + " (deficit=" + deficit + ", overflow=" + overflow + ")")
            }
            console.log("UI Summary: " + passed + " passed, " + failed + " failed.")
            Qt.exit(failed === 0 ? 0 : 1)
        }
    }
}