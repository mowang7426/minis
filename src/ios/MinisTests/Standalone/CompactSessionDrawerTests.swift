#!/usr/bin/env swift
// Compact chat drawer source contract; run with `swift CompactSessionDrawerTests.swift`.
import Foundation

var failures = 0
func check(_ label: String, _ condition: Bool) {
    print(condition ? "  ✅ \(label)" : "  ❌ \(label)")
    if !condition { failures += 1 }
}
let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
func source(_ path: String) -> String {
    (try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)) ?? ""
}
let layout = source("Views/ContentView/ContentView+Layout.swift")
let rows = source("Views/ContentView/ContentView+SessionList.swift")
let navigation = source("Views/ContentView/ContentView+Navigation.swift")
let menu = source("Views/ContentView/ContentView+SessionMenu.swift")
let split = layout.components(separatedBy: "// MARK: - Stack Layout").first ?? ""
let drawer = layout.components(separatedBy: "private struct CompactSessionDrawer").last ?? ""

check("only compact navigation stack embeds drawer", layout.contains("CompactSessionDrawer(isOpen: $stackSessionDrawerOpen, panel: sessionDrawerList)") && !split.contains("CompactSessionDrawer"))
check("drawer uses existing filtered sessions and row", rows.contains("ForEach(filteredSessions, id: \\.id)") && rows.contains("SessionStackRow("))
check("row open uses existing session navigation channel", rows.contains("menuActions: menuActions") && menu.contains("switchToSession(sid, animated: true)"))
check("all programmatic session switches close drawer", navigation.contains("stackSessionDrawerOpen = false"))
check("body drag stays simultaneous and horizontal", drawer.contains("simultaneousGesture") && drawer.contains("DragGesture(minimumDistance: 22)") && drawer.contains("abs(value.translation.height) < abs(value.translation.width) * 0.58"))
check("system edge-back and composer start zones are preserved", drawer.contains("value.startLocation.x > 28") && drawer.contains("proxy.size.height - 112"))
check("drawer supports close swipe and outside-of-chat panel", drawer.contains("dx < -width * 0.28") && drawer.contains("dx > width * 0.22") && drawer.contains(".offset(x: isOpen ? 0 : -sign * width)"))

if failures > 0 { exit(1) }
