import PhotosUI
import SwiftUI

/// Lives under AIChatView's synchronized Xcode group, but is mounted in
/// Settings > Appearance. PhotosPicker grants access only to the chosen photo.
struct ChatWallpaperSettingsSection: View {
    @ObservedObject private var wallpaper = ChatWallpaperStore.shared
    @State private var selectedPhoto: PhotosPickerItem?

    var body: some View {
        Section {
            PhotosPicker(selection: $selectedPhoto, matching: .images,
                         preferredItemEncoding: .current) {
                Label("Choose Wallpaper Photo", systemImage: "photo.on.rectangle")
            }
            // Keep the picker enabled while loading: a new choice replaces the
            // pending request; cancellation alone is not our correctness gate.
            .onChange(of: selectedPhoto) { item in
                guard let item else { return }
                wallpaper.select(item)
                selectedPhoto = nil // selecting the same photo can retry
            }

            if wallpaper.isLoading {
                HStack {
                    ProgressView()
                    Text("Loading Wallpaper…")
                }
                .accessibilityElement(children: .combine)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Wallpaper Opacity")
                    Spacer()
                    Text(wallpaper.opacity, format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $wallpaper.opacity, in: 0...1, step: 0.01) {
                    Text("Wallpaper Opacity")
                }
                .accessibilityValue(Text(wallpaper.opacity, format: .percent.precision(.fractionLength(0))))
            }
            .disabled(!wallpaper.hasWallpaper)

            Text("Lower opacity reveals the chat color. The original photo is preserved without recompression; only the display preview is downsampled.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            Text("Wallpaper Preview")
                .font(.footnote)
                .foregroundStyle(.secondary)
            originalPhotoPreview
            preview

            Button("Restore Default Background", role: .destructive) {
                selectedPhoto = nil
                wallpaper.restoreDefault()
            }
        } header: {
            Text("Custom Conversation Background")
        } footer: {
            Text("Applies to all conversations. Lower opacity reveals the chat color. Only backgrounds become transparent, never text or buttons. The original photo stays on this device and is not uploaded or added to chats.")
        }
        .alert("Wallpaper Unavailable", isPresented: Binding(
            get: { wallpaper.errorMessage != nil },
            set: { if !$0 { wallpaper.errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { wallpaper.errorMessage = nil }
        } message: {
            Text(wallpaper.errorMessage ?? "")
        }

        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Composer Background")
                Picker("Composer Background", selection: $wallpaper.transparentComposer) {
                    Text("Native Background").tag(false)
                    Text("Follow Wallpaper").tag(true)
                }
                .pickerStyle(.segmented)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Header Background")
                Picker("Header Background", selection: $wallpaper.transparentHeader) {
                    Text("Native Background").tag(false)
                    Text("Follow Wallpaper").tag(true)
                }
                .pickerStyle(.segmented)
            }
        } header: {
            Text("Chat Background Surfaces")
        } footer: {
            Text("Follow Wallpaper makes only the background transparent. Text, buttons and live status stay unchanged.")
        }
        .disabled(!wallpaper.hasWallpaper)
    }

    private var originalPhotoPreview: some View {
        GeometryReader { geometry in
            ZStack {
                ChatColors.secondaryBg
                if let image = wallpaper.image {
                    // This is the bounded display copy, at full opacity, not a
                    // recompressed replacement for the persisted original.
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    Image(systemName: "photo")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 160)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityLabel("Original Photo Preview")
    }

    private var preview: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "chevron.left")
                Spacer()
                Text("Preview").font(.headline)
                Spacer()
                Image(systemName: "ellipsis")
            }
            .padding(12)
            .background(wallpaper.hasWallpaper && wallpaper.transparentHeader ? Color.clear : ChatColors.background)
            Spacer(minLength: 16)
            Text("Your conversations, your background.")
                .font(.callout)
                .padding(12)
                .background(ChatColors.background, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
            Spacer(minLength: 16)
            HStack {
                Text("Message").foregroundStyle(.secondary)
                Spacer()
                Image(systemName: "arrow.up.circle.fill")
            }
            .padding(12)
            .background(wallpaper.hasWallpaper && wallpaper.transparentComposer ? Color.clear : ChatColors.inputBg,
                        in: RoundedRectangle(cornerRadius: 16))
            .padding(10)
        }
        .frame(height: 220)
        .background { ChatWallpaperBackground() }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Color.primary.opacity(0.12)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Wallpaper Preview")
    }
}
