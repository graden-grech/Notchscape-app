import SwiftUI
import AppKit
import Defaults

@MainActor
final class SettingsTourWindowController {
    static let shared = SettingsTourWindowController()

    func show() {
        guard WorkspaceAccess.unlocked else { return }
        SettingsWindowController.shared.showPanel(.tour)
    }
}

struct SettingsTourView: View {
    @Default(.privacyProtectionEnabled) private var privacyProtectionEnabled
    @State private var progress = SettingsTourProgress()
    let onFinish: () -> Void
    let onSkip: () -> Void
    let onOpenSection: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Settings Tour").font(.headline)
                Spacer()
                Button("Skip Tour") { progress.skip(); onSkip() }
                    .help("Close the tour without changing any settings")
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 24).padding(.top, 24).padding(.bottom, 16)

            ProgressView(value: Double(progress.index + 1), total: Double(SettingsTourChapter.allCases.count))
                .accessibilityLabel("Step \(progress.index + 1) of \(SettingsTourChapter.allCases.count)")
                .padding(.horizontal, 24)

            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: progress.chapter.symbol)
                                .font(.system(size: 30, weight: .medium)).foregroundStyle(Color.effectiveAccent)
                                .accessibilityHidden(true)
                            Text(progress.chapter.title).font(.title2.bold())
                                .accessibilityAddTraits(.isHeader)
                            Text(progress.chapter.subtitle).font(.callout).foregroundStyle(.secondary)
                        }

                        ForEach(progress.chapter.topics(accountsEnabled: AccountFeaturePolicy.enabled)
                            .filter { $0.sectionID != "FaceUnlock" || FaceUnlockManager.featureEnabled }, id: \.sectionID) { topic in
                            if let destination = NotchSettingsDestination.all.first(where: { $0.id == topic.sectionID }) {
                                topicCard(topic, destination: destination)
                            }
                        }

                        Text("Nothing changes while you tour. Open a page only when you're ready to choose a setting.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .id("chapterTop")
                }
                .onChange(of: progress.index) { _, _ in reader.scrollTo("chapterTop", anchor: .top) }
            }

            Divider()
            HStack {
                Button("Back") { progress.back() }.disabled(progress.isFirst)
                Spacer()
                Text("\(progress.index + 1) of \(SettingsTourChapter.allCases.count)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(progress.isLast ? "Done" : "Next") {
                    progress.next()
                    if progress.isFinished { onFinish() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(.effectiveAccent)
        .controlSize(.regular)
        .respectsNotchscapeMotionPreference()
    }

    private func topicCard(_ topic: SettingsTourTopic, destination: NotchSettingsDestination) -> some View {
        let target = destination.id == "PrivacyProtection" && !privacyProtectionEnabled ? "Store" : destination.id
        let title = target == destination.id ? "Open \(destination.title) Settings" : "Browse Add-ons"
        return VStack(alignment: .leading, spacing: 8) {
            Label(destination.title, systemImage: destination.symbol).font(.headline)
            Text(topic.summary).font(.callout).foregroundStyle(.primary)
            Text(topic.suggestion).font(.caption).foregroundStyle(.secondary)
            Button(title, systemImage: "arrow.up.forward") {
                onOpenSection(target)
            }
            .buttonStyle(.link).font(.callout)
            .accessibilityHint("Leaves the tour and opens this settings page")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .standardMaterialPanel(tint: .clear, cornerRadius: 14)
    }
}
