pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import Quickshell.Wayland

// Thin wrapper over Hyprland IPC. Hyprland >= 0.55 takes Lua dispatcher
// expressions (hl.dsp.*), so every call here is a Lua snippet.
Singleton {
    id: root

    // The Wayland toplevel is always current; Hyprland's IPC object can lag.
    readonly property var activeToplevel: ToplevelManager.activeToplevel
    readonly property string activeClass: activeToplevel?.appId ?? ""
    readonly property string activeTitle: activeToplevel?.title ?? ""

    function dispatch(lua) {
        Hyprland.dispatch(lua);
    }

    function closeActive() { dispatch("hl.dsp.window.close()"); }

    // ---- minimize (windows live on the hidden "special:minimized" workspace) ----
    readonly property var minimized: Hyprland.toplevels.values
        .filter(t => t.workspace?.name === "special:minimized")

    // The yellow button in apps asks the compositor to minimize; Hyprland
    // only reports the request, so the shell does the minimizing.
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (event.name !== "minimized") return;
            const [addr, on] = event.data.split(",");
            if (on === "1")
                root.dispatch(`hl.dsp.window.move({ workspace = "special:minimized", follow = false, window = "address:0x${addr.replace(/^0x/, "")}" })`);
        }
    }

    function minimizeActive() {
        dispatch("hl.dsp.window.move({ workspace = \"special:minimized\", follow = false })");
    }

    // Lua helpers defined in hypr/foxtail.lua (window tiling, hide).
    function lua(code) {
        Quickshell.execDetached(["hyprctl", "eval", code]);
    }

    // ---- hide (⌘H): the app's windows wait on "special:hidden" until the app
    // is activated again (Dock, ⌘Tab, Spotlight) or Show All ----
    readonly property var hidden: Hyprland.toplevels.values
        .filter(t => t.workspace?.name === "special:hidden" || t.workspace?.name === "special:desktop")

    // Show Desktop (hot corner, F11): windows step aside; again brings them back.
    function showDesktop() { lua("foxtail_show_desktop()"); }
    function isHidden(wayland) {
        return hidden.some(t => t.wayland === wayland);
    }
    function hideActiveApp() { lua("foxtail_hide(false)"); }
    function hideOthers() { lua("foxtail_hide(true)"); }
    function hideApp(appId) { lua(`foxtail_hide_class(${JSON.stringify(appId)})`); }
    function showAll() {
        for (const t of hidden.slice()) {
            const a = "address:" + (t.address.startsWith("0x") ? "" : "0x") + t.address;
            dispatch(`hl.dsp.window.move({ workspace = "e+0", window = "${a}" })`);
        }
    }
    function minimizeApp() { lua("foxtail_minimize_app()"); }

    // Window ▸ Move & Resize: fill, center, left, right, top, bottom,
    // top_left, top_right, bottom_left, bottom_right, restore.
    function tile(where) { lua(`foxtail_tile("${where}")`); }
    function zoom() { dispatch("hl.dsp.window.fullscreen({ mode = \"maximized\" })"); }
    function restore(t) {
        const a = "address:" + (t.address.startsWith("0x") ? "" : "0x") + t.address;
        dispatch(`hl.dsp.window.move({ workspace = "e+0", window = "${a}" })`);
        dispatch(`hl.dsp.focus({ window = "${a}" })`);
    }
    function restoreAll() {
        for (const t of minimized.slice()) restore(t);
    }
    function isMinimized(wayland) {
        return minimized.some(t => t.wayland === wayland);
    }
    function hyprFor(wayland) {
        return Hyprland.toplevels.values.find(t => t.wayland === wayland) ?? null;
    }
    function toggleFullscreen() { dispatch("hl.dsp.window.fullscreen()"); }
    function toggleFloat() { dispatch("hl.dsp.window.float({ action = \"toggle\" })"); }
    function workspace(n) { dispatch(`hl.dsp.focus({ workspace = ${n} })`); }
    function exit() { dispatch("hl.dsp.exit()"); }

    // Send a key chord to the focused app (used by the global menu bar items).
    // Terminals take Ctrl+Shift for copy/paste/tabs; plain Ctrl+C would
    // interrupt the running program. The app list and the key mapping come
    // from shell/data/terminals.conf, the same file hypr/foxtail.lua reads.
    property var terminals: []
    property var terminalKeys: ({})
    FileView {
        path: Qt.resolvedUrl("../data/terminals.conf").toString().replace("file://", "")
        blockLoading: true
        printErrors: false
        onLoaded: root.parseTerminals(text())
    }
    function parseTerminals(text) {
        const classes = [];
        const keys = {};
        for (const line of text.split("\n")) {
            const f = line.split("\t");
            if (f[0] === "class" && f[1]) classes.push(f[1]);
            else if (f[0] === "key" && f[1] && f[2] && f[3])
                keys[f[1]] = [f[2].toLowerCase().split(" "), f[3]];
        }
        terminals = classes;
        terminalKeys = keys;
    }

    // ⌘Q: close every window of the focused app, like macOS's Quit.
    function quitActiveApp() {
        const cls = Hyprland.activeToplevel?.lastIpcObject?.class;
        if (!cls) { closeActive(); return; }
        for (const t of Hyprland.toplevels.values)
            if (t.lastIpcObject?.class === cls)
                dispatch(`hl.dsp.window.close({ window = "address:${t.address.startsWith("0x") ? "" : "0x"}${t.address}" })`);
    }

    // Same terminal mapping as TERMINAL_KEYS in hypr/foxtail.lua.

    function sendKeys(mods, key) {
        if (terminals.indexOf(activeClass) >= 0) {
            const t = mods.length === 1 && mods[0] === "ctrl" ? terminalKeys[key] : null;
            if (!t) return;          // e.g. Undo would send ^Z (suspend) to the shell
            mods = t[0];
            key = t[1];
        }
        const args = ["wtype"];
        for (const m of mods) args.push("-M", m);
        args.push("-k", key);
        for (const m of mods) args.push("-m", m);
        // After the menu closes, give the keyboard back to the app (Hyprland
        // doesn't when the app's window was active all along), then type.
        const a = Hyprland.activeToplevel?.address ?? "";
        const refocus = a ? `hyprctl dispatch 'hl.dsp.focus({ window = "address:${a.startsWith("0x") ? "" : "0x"}${a}" })' >/dev/null; ` : "";
        Quickshell.execDetached(["sh", "-c", "sleep 0.08; " + refocus + "sleep 0.05; exec \"$@\"", "wtype"].concat(args));
    }
}
