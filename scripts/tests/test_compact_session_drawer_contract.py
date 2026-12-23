#!/usr/bin/env python3
"""Static source contract for the compact chat session drawer."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
IOS = ROOT / "src/ios/Views/ContentView"

class CompactSessionDrawerContract(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.layout = (IOS / "ContentView+Layout.swift").read_text()
        cls.rows = (IOS / "ContentView+SessionList.swift").read_text()
        cls.menu = (IOS / "ContentView+SessionMenu.swift").read_text()
        cls.view = (IOS / "ContentView.swift").read_text()

    def test_only_stack_chat_hosts_drawer(self):
        self.assertIn("CompactSessionDrawer(isOpen: $stackSessionDrawerOpen, chat:", self.layout)
        self.assertIn("panel: sessionDrawerList)", self.layout)
        self.assertIn("NavigationSplitView", self.layout)
        self.assertNotIn("CompactSessionDrawer", self.layout.split("var splitLayout: some View", 1)[1].split("// MARK: - Stack Layout", 1)[0])

    def test_panel_reuses_sessions_and_existing_row_action_channel(self):
        self.assertIn("ForEach(filteredSessions, id: \\.id)", self.rows)
        self.assertIn("SessionStackRow(", self.rows)
        self.assertIn("menuActions: menuActions", self.rows)
        self.assertIn("switchToSession(sid, animated: true)", self.menu)
        navigation = (IOS / "ContentView+Navigation.swift").read_text()
        self.assertIn("stackSessionDrawerOpen = false", navigation)

    def test_swipes_are_horizontal_and_leave_edges_composer_and_vertical_scroll(self):
        drawer = self.layout.split("private struct CompactSessionDrawer", 1)[1]
        self.assertIn("DragGesture(minimumDistance: 22)", drawer)
        self.assertIn("abs(value.translation.height) < abs(value.translation.width) * 0.58", drawer)
        self.assertIn("value.startLocation.x < proxy.size.width - 28", drawer)
        self.assertIn("proxy.size.height - 112", drawer)
        self.assertIn("simultaneousGesture", drawer)

    def test_drawer_footer_opens_new_chat_and_closes_drawer(self):
        drawer = self.rows.split("var sessionDrawerList: some View", 1)[1]
        self.assertRegex(drawer, r"stackSessionDrawerOpen = false\s+handleNewChatRequest\(\)")
        self.assertIn('accessibilityIdentifier("drawerNewChatButton")', drawer)

    def test_drawer_does_not_clip_chat_wallpaper_under_navigation_bar(self):
        drawer = self.layout.split("private struct CompactSessionDrawer", 1)[1]
        self.assertNotIn(".clipped()", drawer)

    def test_split_edge_swipe_implementation_is_untouched(self):
        self.assertIn("SidebarEdgeSwipe(stored: $storedColumnVisibility)", self.layout)

if __name__ == "__main__":
    unittest.main()
