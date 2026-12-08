import BitChordCore
import SwiftUI
import Theming

// The furniture the three sheets share (ui/components/SongActionsSheet.kt's ActionRow,
// SheetTrackHeader, SheetHeading and TintedSheet; PlaylistPickerSheet.kt's RenamePlaylistForm), so
// the song menu, the release menu and the playlist picker read as one control.

/// One line of a sheet's menu (SongActionsSheet.kt's ActionRow). `tint` is for an icon that
/// carries state (a filled heart); `value` is a trailing word in the accent ("Cancel", "42%").
struct SheetActionRow: View {
    let symbol: String
    let label: String
    var value: String?
    var tint: Color?
    var accent: Color = .accentColor
    var enabled = true
    var identifier: String?
    var trailing: AnyView?
    /// A drawn glyph in place of the SF Symbol, for the icons neither SF Symbols nor the row's
    /// tint can give us (the AI Mix headphone-and-record mark).
    var glyph: AnyView?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SheetActionRowLabel(symbol: symbol, label: label, value: value, tint: tint,
                                accent: accent, enabled: enabled, trailing: trailing, glyph: glyph)
        }
        .buttonStyle(SheetRowButtonStyle())
        .disabled(!enabled)
        .accessibilityIdentifier(identifier ?? "")
    }
}

/// The little switch Dial puts at the end of its AI Mix row: Material's switch shrunk to menu
/// scale, a capsule with a knob that slides over when the setting is on.
struct SheetMiniSwitch: View {
    let isOn: Bool
    var accent: Color = .accentColor

    var body: some View {
        Capsule()
            .fill(isOn ? accent : Color.primary.opacity(0.16))
            .frame(width: 40, height: 24)
            .overlay(alignment: isOn ? .trailing : .leading) {
                Circle()
                    .fill(isOn ? Color.white : Color.primary.opacity(0.55))
                    .frame(width: 18, height: 18)
                    .padding(.horizontal, 3)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
            }
            .animation(.spring(response: 0.26, dampingFraction: 0.82), value: isOn)
            .accessibilityHidden(true)
    }
}

/// Dial's AI Mix mark: a headphone band with a vinyl record sitting between its legs. Drawn here
/// because no SF Symbol pairs the two, and the row's tint has to follow the switch.
struct SheetAIMixGlyph: View {
    var body: some View {
        Canvas { context, size in
            let width = min(size.width, size.height)
            let center = CGPoint(x: size.width / 2, y: size.height * 0.60)
            let band = width * 0.30
            let line = width * 0.093

            func point(_ degrees: Double) -> CGPoint {
                let angle = degrees * .pi / 180
                return CGPoint(x: center.x + band * cos(angle), y: center.y + band * sin(angle))
            }

            // The band runs over the top, ends just below the record's centre line, then turns
            // into the two little legs the cups would hang from.
            let start = 160.0
            let sweep = 220.0
            let steps = 48
            var head = Path()
            head.move(to: point(start))
            for index in 1...steps {
                head.addLine(to: point(start + sweep * Double(index) / Double(steps)))
            }
            let leg = width * 0.155
            for end in [start, start + sweep] {
                let from = point(end)
                head.move(to: from)
                head.addLine(to: CGPoint(x: from.x, y: from.y + leg))
            }
            context.stroke(head, with: .foreground,
                           style: StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round))

            // The record, with its hole punched out so the row's own background reads through.
            let disc = width * 0.235
            let discCenter = CGPoint(x: center.x, y: center.y + width * 0.045)
            var record = Path()
            record.addEllipse(in: CGRect(x: discCenter.x - disc, y: discCenter.y - disc,
                                         width: disc * 2, height: disc * 2))
            let hole = width * 0.052
            record.addEllipse(in: CGRect(x: discCenter.x - hole, y: discCenter.y - hole,
                                         width: hole * 2, height: hole * 2))
            context.fill(record, with: .foreground, style: FillStyle(eoFill: true))
        }
        .frame(width: 22, height: 22)
        .accessibilityHidden(true)
    }
}

/// The row's look, shared with rows that aren't plain buttons (the Share link).
struct SheetActionRowLabel: View {
    let symbol: String
    let label: String
    var value: String?
    var tint: Color?
    var accent: Color = .accentColor
    var enabled = true
    var trailing: AnyView?
    var glyph: AnyView?

    var body: some View {
        HStack(spacing: 18) {
            Group {
                if let glyph {
                    glyph
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 19, weight: .regular))
                }
            }
            .foregroundStyle((tint ?? .primary).opacity(enabled ? 1 : 0.4))
            .frame(width: 24, height: 24)
            .accessibilityHidden(true)
            Text(label)
                .font(CollectionsType.body)
                .foregroundStyle(Color.primary.opacity(enabled ? 1 : 0.4))
                .frame(maxWidth: .infinity, alignment: .leading)
            if let value {
                Text(value)
                    .font(CollectionsType.body)
                    .foregroundStyle(accent.opacity(enabled ? 1 : 0.4))
                    .lineLimit(1)
            }
            if let trailing { trailing }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }
}

/// A highlight while pressed, the way a menu row answers a touch.
struct SheetRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
    }
}

/// The track a sheet is about, at its head (SongActionsSheet.kt's SheetTrackHeader).
struct SheetTrackHeader: View {
    let song: Song
    var subtitleColor: Color = .secondary

    var body: some View {
        HStack(spacing: 14) {
            ArtworkImage(song: song, pixels: ArtworkSize.row, cornerRadius: AppTheme.artCorner)
                .artworkFrame(52, cornerRadius: AppTheme.artCorner)
            VStack(alignment: .leading, spacing: 2) {
                ExplicitSongTitle(song: song, font: CollectionsType.title)
                Text(song.artist)
                    .font(CollectionsType.bodySmall)
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// The heading over a sheet's second half — "ADD TO PLAYLIST" (SongActionsSheet.kt's SheetHeading).
struct SheetHeading: View {
    let text: String

    var body: some View {
        // As given: only "Who can see it" is set in capitals, by its caller (PlaylistPickerSheet.kt).
        Text(text)
            .font(CollectionsType.label)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 22)
            .padding(.top, 16)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A hairline between a sheet's groups.
struct SheetDivider: View {
    var color: Color = Color(.separator)
    var vertical: CGFloat = 0

    var body: some View {
        Rectangle().fill(color).frame(height: 0.5).padding(.vertical, vertical).accessibilityHidden(true)
    }
}

/// A panel's title row with a back button (the sleep-timer, new-playlist and rename panels).
struct SheetPanelHeader: View {
    let title: String
    var subtitle: String?
    var onBack: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 18, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.back)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(CollectionsType.titleLarge)
                    .accessibilityAddTraits(.isHeader)
                if let subtitle {
                    Text(subtitle)
                        .font(CollectionsType.bodySmall)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, onBack == nil ? 22 : 8)
        .padding(.trailing, 22)
        .padding(.bottom, 8)
        .padding(.top, 8)
    }
}

/// The sheet wearing the artwork's colours (SongActionsSheet.kt's TintedSheet): the page tint with
/// the sleeve blurred into it.
struct TintedSheetBackground: View {
    let artwork: String?
    let palette: ArtworkPalette

    var body: some View {
        ZStack {
            palette.backgroundColor
            GeometryReader { proxy in
                ArtworkImage(artwork, pixels: ArtworkSize.row, cornerRadius: 0)
                    .frame(width: proxy.size.width, height: proxy.size.width)
                    .blur(radius: 50, opaque: true)
                    .opacity(0.55)
                    .mask(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom))
            }
            LinearGradient(stops: [
                .init(color: palette.wash.withAlpha(0.35).color, location: 0),
                .init(color: palette.background.color, location: 0.75),
            ], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// A rounded name field (Common.kt's PillTextField as the playlist forms use it).
struct PillNameField: View {
    let placeholder: String
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    var showsClear = true
    let onSubmit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            TextField(placeholder, text: $text)
                .font(CollectionsType.body)
                .focused(focused)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                .accessibilityIdentifier("playlist.nameField")
            if showsClear && !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.clearName)
            }
        }
        .padding(12)
        .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
    }
}

/// The rename panel of the release menu, which swaps itself in rather than opening a dialog over
/// the sheet (PlaylistPickerSheet.kt's RenamePlaylistForm).
struct RenamePlaylistForm: View {
    let playlist: UserPlaylist
    let onBack: () -> Void
    let onRename: (String) -> Void

    @State private var name: String
    @FocusState private var focused: Bool

    init(playlist: UserPlaylist, onBack: @escaping () -> Void, onRename: @escaping (String) -> Void) {
        self.playlist = playlist
        self.onBack = onBack
        self.onRename = onRename
        _name = State(initialValue: playlist.title)
    }

    private var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && name != playlist.title
    }

    var body: some View {
        VStack(spacing: 0) {
            SheetPanelHeader(title: L10n.renamePlaylist, onBack: onBack)
            SheetDivider()
            PillNameField(placeholder: L10n.playlistName, text: $name, focused: $focused, showsClear: false, onSubmit: submit)
            Button(action: submit) {
                Text(L10n.saveName).font(CollectionsType.title).frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .disabled(!canSave)
            .padding(.horizontal, 22)
            .accessibilityIdentifier("playlist.saveName")
            Spacer(minLength: 28)
        }
        // The form exists to be typed into.
        .onAppear { focused = true }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("sheet.renamePlaylist")
    }

    private func submit() {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        focused = false
        onRename(name)
    }
}

extension View {
    /// The app language's reading direction. A sheet is presented outside the root view that sets
    /// it, so without this a Hebrew menu over a mirrored page reads left to right.
    func inAppLayoutDirection() -> some View {
        environment(\.layoutDirection, LanguageBundle.layoutDirection)
    }
}
