// Foxtail glass lab: the Liquid Glass shader in isolation, over a test
// pattern designed to make refraction, dispersion and edge optics visible.
//
//   qml glasslab.qml          (Qt Quick with OpenGL; works headless with
//                              QT_QPA_PLATFORM=offscreen QSG_RHI_BACKEND=opengl)
//
// Draws several glass samples with different materials over the pattern,
// saves a PNG (glasslab.png) and quits, so it can be inspected or diffed.
import QtQuick
import QtQuick.Effects
import QtQuick.Window

Window {
    id: root
    width: 1400
    height: 900
    visible: true
    color: "#101014"
    title: "Foxtail Glass Lab"

    property string shotPath: "glasslab.png"
    property int shotDelay: 0   // > 0: grab and quit by itself; 0: stay open for an external capture

    // ---------------- the backdrop ----------------
    // A busy, high-contrast scene: gradients, hard edges, fine stripes and
    // text, so a wrong bend shows at once.
    Item {
        id: scene
        anchors.fill: parent

        Rectangle {
            anchors.fill: parent
            gradient: Gradient {
                GradientStop { position: 0.0; color: "#FF7A1A" }
                GradientStop { position: 0.35; color: "#7B2FF7" }
                GradientStop { position: 0.7; color: "#0A84FF" }
                GradientStop { position: 1.0; color: "#0B3D2E" }
            }
        }
        Rectangle { x: 60; y: 90; width: 260; height: 160; color: "#FF3B30"; radius: 8 }
        Rectangle { x: 340; y: 120; width: 180; height: 220; color: "#34C759" }
        Rectangle { x: 980; y: 80; width: 300; height: 180; color: "#FFD60A"; radius: 40 }
        Rectangle { x: 1060; y: 300; width: 220; height: 220; color: "#FFFFFF"; radius: 110 }
        Rectangle { x: 80; y: 520; width: 1240; height: 3; color: "white"; opacity: 0.9 }
        // Fine stripes across the whole glass band: reveal magnification
        // and chromatic split at every rim.
        Item {
            x: 0; y: 100; width: 1400; height: 500
            Repeater {
                model: 70
                Rectangle { x: index * 20; width: 10; height: 500; color: index % 2 ? "#FFFFFF" : "#111111" }
            }
        }
        Text {
            x: 120; y: 690
            text: "REFRACTION TEST 0123456789 · The quick brown fox jumps over the lazy dog"
            color: "white"
            font.pixelSize: 26
            font.family: "Inter"
            font.weight: Font.DemiBold
        }
        Text {
            x: 120; y: 732
            text: "Glass should bend this line, not blur it away."
            color: Qt.rgba(1, 1, 1, 0.85)
            font.pixelSize: 20
            font.family: "Inter"
        }
        Repeater {
            model: 40
            Rectangle {
                x: 120 + (index % 20) * 34; y: 790 + Math.floor(index / 20) * 26
                width: 8; height: 8; radius: 4; color: "white"
            }
        }
    }

    // ---------------- backdrop textures for the glass ----------------
    ShaderEffectSource {
        id: sharpTex
        sourceItem: scene
        hideSource: false   // keep the scene visible behind the glass, as the desktop is behind a popover
        live: true
        textureMirroring: ShaderEffectSource.NoMirror
    }
    // Frosted source: in the real shell this is a MultiEffect-blurred copy;
    // here the sharp one stands in so the lab needs no extra pipeline.
    readonly property var blurTex: sharpTex

    // ---------------- glass ----------------
    // One glass sample. Properties are named exactly like the shader's
    // uniforms (Qt's ShaderEffect maps them by name).
    component Sample: ShaderEffect {
        id: s

        property color glassTint: Qt.rgba(0.98, 0.98, 1.0, 0.30)
        property real ior: 1.5
        property real fresnel: 1.0
        property real roughness: 0.12
        property real specular: 1.0
        property real absorption: 0.18
        property real caustic: 0.5
        property real cornerSoftness: 1.0
        property real refraction: 34
        property real dispersion: 0.5
        property real bezel: 22
        property real thickness: 1.6
        property real rimLight: 1.1
        property real clarity: 0.95
        property real rimOpacity: 0.9
        property real radius: 22

        fragmentShader: Qt.resolvedUrl("../../shell/shaders/liquidglass.frag.qsb")
        property var backdrop: sharpTex
        property var blurred: blurTex
        property size itemSize: Qt.size(width, height)
        property rect screenRect: Qt.rect(x / root.width, y / root.height, width / root.width, height / root.height)
        property vector4d tint: Qt.vector4d(glassTint.r, glassTint.g, glassTint.b, glassTint.a)
        property real dark: 0.0
        property point light: Qt.point(0.15, -0.5)
        property real exposure: 1.0
        property real adapt: 1.0
        property real contrast: 0.2
        property real materialize: 1.0
        property vector3d press: Qt.vector3d(0.5, 0.5, 0.0)
    }

    Sample {
        x: 90; y: 140; width: 380; height: 240
        ior: 1.5
    }
    Sample {
        x: 510; y: 140; width: 380; height: 240
        ior: 1.9
        refraction: 30
    }
    Sample {
        x: 930; y: 140; width: 380; height: 240
        roughness: 0.8
        clarity: 0.4
    }
    Sample {
        x: 90; y: 430; width: 580; height: 190
        radius: 60
        bezel: 22
        glassTint: Qt.rgba(0.98, 0.98, 1.0, 0.35)
    }
    Sample {
        x: 710; y: 430; width: 600; height: 190
        radius: 14
        bezel: 12
        thickness: 1.2
    }


    // ---------------- capture ----------------
    Timer {
        interval: root.shotDelay
        running: root.shotDelay > 0
        onTriggered: {
            root.contentItem.grabToImage(function(result) {
                result.saveToFile(root.shotPath);
                Qt.quit();
            });
        }
    }
}
