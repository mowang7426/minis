//
//  ContentView+Layout.swift
//  Minis - home screen (session list, navigation, settings entry)
//
//  ContentView, layout: `splitLayout` (NavigationSplitView for iPad / wide
//  windows), `stackLayout` (NavigationStack for iPhone / narrow windows) and
//  the split view's `detailView`. `body` picks one by width.
//
//  Map of the ContentView files: ContentView/ContentView.swift.
//

import SwiftUI

private let shareLog = AppLogger(category: "Share")
private let draftLog = AppLogger(category: "DraftSession")

extension ContentView {
    // MARK: - Layout swap held while a screen is presented [FIX-261107-20]

    /// The layout to show for a size class that asks for `target` (two
    /// columns or not). The split view and the stack each host their own
    /// AIChatView, so swapping them tears down the chat's presentation state
    /// and dismisses whatever it presented - a rotation on an iPhone Plus /
    /// Pro Max (compact in portrait, regular in landscape) closed an open PDF
    /// preview. While the window has a presented screen, the current layout
    /// is kept; `waitForPresentationThenRecheckLayout` applies the swap when
    /// that screen is closed.
    func wideLayoutHeldForPresentation(_ target: Bool) -> Bool {
        Self.resolveWideLayout(
            target: target,
            current: isWideLayout,
            screenPresented: target != isWideLayout && Self.windowHasPresentedScreen()
        )
    }

    /// Pure decision behind `wideLayoutHeldForPresentation` (unit-tested).
    static func resolveWideLayout(target: Bool, current: Bool, screenPresented: Bool) -> Bool {
        guard target != current, screenPresented else { return target }
        return current
    }

    /// True when a sheet / full-screen cover / Quick Look is presented over
    /// the window's root.
    @MainActor
    static func windowHasPresentedScreen() -> Bool {
        guard let scene = SceneMetrics.activeWindowScene() else { return false }
        return scene.windows.contains { window in
            window.isKeyWindow && window.rootViewController.map(presentsScreen) == true
        }
    }

    /// A controller, or one of its children, has presented another one (a
    /// child that defines its own presentation context presents for itself).
    @MainActor
    private static func presentsScreen(_ controller: UIViewController) -> Bool {
        if controller.presentedViewController != nil { return true }
        return controller.children.contains(where: presentsScreen)
    }

    /// Runs whenever the size class changes. If the swap it asks for was
    /// held for a presented screen, wait until that screen is gone, then make
    /// `body` evaluate the layout again. Polls at a low rate only while a
    /// swap is pending; cancelled when the size class changes again.
    @MainActor
    func waitForPresentationThenRecheckLayout(target: Bool) async {
        guard target != isWideLayout else { return }
        while !Task.isCancelled && Self.windowHasPresentedScreen() {
            try? await Task.sleep(nanoseconds: 400_000_000)
        }
        guard !Task.isCancelled, target != isWideLayout else { return }
        presentationLayoutRecheck &+= 1
    }

    // MARK: - Split Layout (iPad / wide window)

    var splitLayout: some View {
        // [T-ios-gh29-font-scale-split-column] App-base font scale for the iPad
        // split view. `appFontScale()` is environment-based (`.dynamicTypeSize`),
        // and SwiftUI environment does NOT bridge across NavigationSplitView's
        // per-column UIHostingController boundaries — applying it on the
        // container (the previous GH#29 fix) left the column contents unscaled,
        // which is why the font slider still didn't take effect on iPad/Mac.
        // Apply it INSIDE each column instead so the modifier lands on the
        // hosting boundary's inner side and reaches the content. The earlier
        // session-switch / tap lag is a separate issue (ChatSession Array `==`
        // in SwiftUI's transaction flush; an A/B test confirmed the font
        // injection is not its cause), so per-column injection is safe here.
        NavigationSplitView(columnVisibility: Self.columnVisibilityBinding($storedColumnVisibility)) {
            sessionList(useNavigationLinks: false)
                .appFontScale()
        } detail: {
            detailView
                .appFontScale()
                // [FIX-261025-20] Leading-edge swipe to show the hidden list
                // column where the split view's own swipe does not respond.
                .background(SidebarEdgeSwipe(stored: $storedColumnVisibility))
                // [UI-261029-01] The chat asks it before focusing by itself.
                .environment(\.listDrawerPresence, listDrawerPresence)
        }
    }

    /// [UI-261025-04] The split view's column visibility over its stored
    /// form. Only writes made while the app is active are kept: the user
    /// tapping the sidebar button. What the system sets while laying the
    /// window out in the background (snapshots) is not remembered. Static,
    /// capturing only the storage binding (the stale ContentView copy crash
    /// family).
    static func columnVisibilityBinding(_ stored: Binding<String>) -> Binding<NavigationSplitViewVisibility> {
        Binding(
            get: {
                switch stored.wrappedValue {
                case "detailOnly": return .detailOnly
                case "doubleColumn": return .doubleColumn
                default: return .all
                }
            },
            set: { visibility in
                guard UIApplication.shared.applicationState == .active else { return }
                switch visibility {
                case .detailOnly: stored.wrappedValue = "detailOnly"
                case .doubleColumn: stored.wrappedValue = "doubleColumn"
                default: stored.wrappedValue = "all"
                }
            })
    }

    // MARK: - Stack Layout (iPhone / narrow window)

    var stackLayout: some View {
        NavigationStack(path: $navigationPath) {
            sessionList(useNavigationLinks: true)
                .navigationDestination(for: String.self) { id in
                    // `.id(id)` mirrors detailView (iPad): navigationDestination
                    // views are identified by stack depth, not path value, so
                    // replacing the top element in place (menu "New Chat" swaps
                    // [current] → [draft]) would otherwise reuse the old view's
                    // @StateObject vm and nothing visibly changes.
                    if id.hasPrefix("remote:") {
                        let parts = id.split(separator: ":", maxSplits: 2)
                        if parts.count == 3 {
                            AIChatView(sessionId: String(parts[2]), remoteDeviceId: String(parts[1]))
                                .id(id)
                        }
                    } else {
                        CompactSessionDrawer(isOpen: $stackSessionDrawerOpen, chat: {
                            AIChatView(sessionId: Self.isNewSessionId(id) ? nil : id, draftId: Self.isNewSessionId(id) ? id : nil, initialGroupId: Self.extractGroupId(from: id))
                        }, panel: sessionDrawerList)
                            .id(id)
                            .onAppear {
                                if currentStackSessionId != id {
                                    currentStackSessionId = id
                                    // [T-ios-stacknav-transition-attributegraph-race]
                                    // Keep the outgoing-id tracker in lockstep.
                                    // This branch fires exactly when the two
                                    // have DIVERGED — the "swallowed push left
                                    // currentStackSessionId set to a target
                                    // that never appeared" case documented on
                                    // the .moveInputToSession handler — and it
                                    // mounts a chat WITHOUT a navigationPath
                                    // change, so the observer that normally
                                    // maintains previousStackSessionId does not
                                    // run. Left unsynced, the next real
                                    // transition would suspend whichever id the
                                    // last observer pass recorded instead of
                                    // the vm actually on screen: the wrong vm
                                    // stalls and the real outgoing one keeps
                                    // publishing into its teardown.
                                    previousStackSessionId = id
                                }
                                SessionBadgeStore.shared.remove(.unread, for: id)
                                shareLog.info("🔄SESSION stackNav APPEAR id=\(id)")
                                HangDetector.mark("chat appear")  // [T-main-stall-marks]
                            }
                            .onDisappear {
                                shareLog.info("🔄SESSION stackNav DISAPPEAR id=\(id)")
                                HangDetector.mark("chat disappear")  // [T-main-stall-marks]
                            }
                    }
                }
        }
    }

    // MARK: - Detail View

    @ViewBuilder
    private var detailView: some View {
        if let id = selectedSessionId {
            // Draft sessions always pass nil — the VM creates a real session internally
            // on first send. The .id() ensures each draft gets its own View lifecycle.
            let isDraft = Self.isNewSessionId(id)
            let effectiveId: String? = isDraft ? nil : id
            AIChatView(sessionId: effectiveId, draftId: isDraft ? id : nil, initialGroupId: Self.extractGroupId(from: id))
                .id(id)
                .onAppear {
                    draftLog.info("🔑DRAFT detailView APPEAR id=\(id) effectiveId=\(effectiveId ?? "nil") isDraft=\(isDraft)")
                }
                .onDisappear {
                    draftLog.info("🔑DRAFT detailView DISAPPEAR id=\(id)")
                }
        } else {
            SplitDetailPlaceholder(kind: detailPlaceholderKind)
        }
    }

    /// [UI-261025-10] Which empty detail to show. `didInitialLoad` is set at
    /// the end of the launch task, after the launch screen's restore of a
    /// chat (`openSession`) has already run - so "loading" hands over to the
    /// restored chat directly, without "No Conversation Selected" between.
    private var detailPlaceholderKind: SplitDetailPlaceholder.Kind {
        if !didInitialLoad { return .loading }
        return sessions.isEmpty ? .nothingToSelect : .notSelected
    }
}


/// Compact-only underlay: the existing chat remains alive and slides with the
/// drawer. Body drags deliberately leave the system back-edge and composer area
/// alone; vertical gestures never change drawer state.
private struct CompactSessionDrawer<Chat: View, Panel: View>: View {
    @Binding var isOpen: Bool
    @Environment(\.layoutDirection) private var layoutDirection
    @ViewBuilder let chat: () -> Chat
    let panel: Panel
    @State private var dragOffset: CGFloat = 0

    private var sign: CGFloat { layoutDirection == .rightToLeft ? -1 : 1 }
    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width * 0.84, 340)
            ZStack(alignment: layoutDirection == .rightToLeft ? .trailing : .leading) {
                panel.frame(width: width).frame(maxHeight: .infinity)
                    .overlay {
                        if isOpen { Color.black.opacity(0.08).allowsHitTesting(false) }
                    }
                    .offset(x: isOpen ? 0 : -sign * width)
                    .allowsHitTesting(isOpen)
                    .accessibilityHidden(!isOpen)
                chat()
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .offset(x: sign * (isOpen ? width : 0) + dragOffset)
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 22)
                            .onChanged { value in
                                let dx = value.translation.width * sign
                                guard abs(value.translation.height) < abs(value.translation.width) * 0.58 else { return }
                                // Preserve the native NavigationStack edge-back and composer gestures.
                                guard (layoutDirection == .leftToRight ? value.startLocation.x > 28 : value.startLocation.x < proxy.size.width - 28),
                                      value.startLocation.y < proxy.size.height - 112 else { return }
                                if isOpen { dragOffset = max(-width, min(0, dx)) }
                                else { dragOffset = max(0, min(width, dx)) }
                            }
                            .onEnded { value in
                                let dx = value.translation.width * sign
                                guard abs(value.translation.height) < abs(value.translation.width) * 0.58,
                                      (layoutDirection == .leftToRight ? value.startLocation.x > 28 : value.startLocation.x < proxy.size.width - 28),
                                      value.startLocation.y < proxy.size.height - 112 else { dragOffset = 0; return }
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                    isOpen = isOpen ? dx < -width * 0.28 : dx > width * 0.22
                                    dragOffset = 0
                                }
                            }
                    )
            }
            // Let the chat wallpaper extend behind the status and navigation bars.
            // The compact window already bounds horizontal drawing during the slide.
            .onChange(of: isOpen) { _ in dragOffset = 0 }
            .onDisappear { isOpen = false; dragOffset = 0 }
        }
    }
}
