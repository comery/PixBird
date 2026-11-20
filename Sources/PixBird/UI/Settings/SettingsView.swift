import SwiftUI

/// App settings (⌘,). Currently the interface language; designed to grow without becoming a
/// second preferences window.
struct SettingsView: View {
    @EnvironmentObject private var state: AppState

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(L.t("settings.language.title"))
                .font(.system(size: 15, weight: .semibold))

            VStack(alignment: .leading, spacing: 8) {
                Picker("", selection: Binding(
                    get: { state.language },
                    set: { state.setLanguage($0) }
                )) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                Text(L.t("settings.language.description"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Text(L.t("settings.language.note"))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            Divider()

            HStack {
                Text(versionText)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .padding(24)
        .frame(width: 420, alignment: .leading)
    }

    private var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.8.0"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return L.f("settings.version", version, build)
    }
}
