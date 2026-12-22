#!/usr/bin/env python3
"""Source-level contracts for chat-local settings and session actions."""
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

def read(rel: str) -> str:
    return (ROOT / rel).read_text()

chat = read("src/ios/Views/Chat/AIChatView/AIChatView.swift")
messages = read("src/ios/Views/Chat/AIChatView/AIChatView+MessagesArea.swift")
toolbar = read("src/ios/Views/Chat/AIChatView/Toolbar/ChatToolbarHost.swift")
root = read("src/ios/Views/ContentView/ContentView.swift")
notifications = read("src/ios/Shared/Notifications+App.swift")

assert '.navigationBarBackButtonHidden(true)' in chat
assert 'ChatSettingsToolbarItem().equatable()' in chat
assert 'chatSettingsButton' in toolbar and '.settingsRequested' in toolbar
assert '.onReceive(NotificationCenter.default.publisher(for: .settingsRequested))' in root
assert 'activeToolSheet = .settings' in root
assert 'chatNewSessionButton' in messages
assert 'NotificationCenter.default.post(name: .newChatRequested, object: nil)' in messages
assert 'static let settingsRequested = Notification.Name("settingsRequested")' in notifications

print("chat navigation/action contracts: OK")
