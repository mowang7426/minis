#!/usr/bin/env python3
"""Source-level contracts for chat-local settings and session actions."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def read(rel: str) -> str:
    return (ROOT / rel).read_text()

chat = read("src/ios/Views/Chat/AIChatView/AIChatView.swift")
messages = read("src/ios/Views/Chat/AIChatView/AIChatView+MessagesArea.swift")
toolbar = read("src/ios/Views/Chat/AIChatView/Toolbar/ChatToolbarHost.swift")
modifier = read("src/ios/Views/ContentView/SettingsRequestModifier.swift")
notifications = read("src/ios/Shared/Notifications+App.swift")

assert '.navigationBarBackButtonHidden(true)' in chat
assert 'ChatSettingsToolbarItem().equatable()' in chat
assert 'chatSettingsButton' in toolbar and '.settingsRequested' in toolbar
assert 'SettingsRequestModifier(activeToolSheet: $activeToolSheet)' in read("src/ios/Views/ContentView/ContentView.swift")
assert '.settingsRequested' in modifier and 'activeToolSheet = .settings' in modifier
assert 'chatNewSessionButton' in messages
assert 'NotificationCenter.default.post(name: .newChatRequested, object: nil)' in messages
assert 'static let settingsRequested = Notification.Name("settingsRequested")' in notifications

print("chat navigation/action contracts: OK")
