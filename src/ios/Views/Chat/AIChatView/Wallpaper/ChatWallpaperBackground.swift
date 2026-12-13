import SwiftUI
import UIKit

/// One fixed, aspect-fill image behind the real transparent UIKit message list.
/// Only the image layer gets opacity; text, controls and live status never do.
struct ChatWallpaperBackground: View {
    @ObservedObject private var wallpaper = ChatWallpaperStore.shared

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                ChatColors.background
                if let image = wallpaper.image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .opacity(wallpaper.opacity)
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Background-only navigation treatment. System toolbar labels and buttons
/// remain untouched. Scoped to the chat, never UINavigationBar.appearance().
struct ChatWallpaperNavigationSurface: ViewModifier {
    let transparent: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        // These platform branches do not change during the view's lifetime.
        // Wallpaper changes only values, never the identity of chat content.
        if #available(iOS 26, *), MacOS27GlassWorkaround.isActive {
            content
                .scrollEdgeEffectHidden(true, for: .top)
                .toolbarBackground(transparent ? Color.clear : ChatColors.background, for: .navigationBar)
                .toolbarBackground(transparent ? .hidden : .visible, for: .navigationBar)
        } else {
            content
        }
    }
}
