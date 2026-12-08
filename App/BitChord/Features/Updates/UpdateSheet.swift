import SwiftUI

/// The update prompt: what is new, and one button that hands the install to SideStore.
///
/// SideStore is what signed this copy of the app, so it is also what replaces it: opening SideStore
/// lands on the source's own update row, where one tap installs this build over the running one.
/// Without SideStore the release page opens instead, with the same .ipa on it.
struct UpdateSheet: View {
    let update: AppUpdate
    var onLater: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private static let sideStoreURL = URL(string: "sidestore://")!

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 46, weight: .semibold))
                        .foregroundStyle(.tint)
                        .padding(.top, 28)

                    VStack(spacing: 6) {
                        Text("Arise \(update.version)")
                            .font(.title2.weight(.bold))
                        Text("A new version is ready")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    Text(update.notes)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .padding(.horizontal, 4)

                    Text("You have \(UpdateChecker.shared.currentVersion) (\(UpdateChecker.shared.currentBuild))")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)

            VStack(spacing: 8) {
                Button(action: startUpdate) {
                    Text("Update now")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Button("Later") {
                    onLater()
                    dismiss()
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .accessibilityIdentifier("sheet.update")
        .inAppLayoutDirection()
    }

    private func startUpdate() {
        openURL(Self.sideStoreURL) { accepted in
            if !accepted { openURL(update.pageURL) }
        }
        dismiss()
    }
}
