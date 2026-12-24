import SwiftUI

/// The General tab of Settings: language and theme. Like in other Mac apps these take
/// effect when chosen, without Save.
struct GeneralSettingsTab: View {
    var onThemeChange: (AppTheme) -> Void = { _ in }

    @State private var language = AppLanguage.load()
    @State private var theme = AppTheme.load()
    @State private var languageChanged = false

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 10) {
            GridRow {
                Text("Language:")
                    .gridColumnAlignment(.trailing)
                    .foregroundColor(.secondary)
                Picker("Language:", selection: $language) {
                    ForEach(AppLanguage.allCases, id: \.self) { language in
                        if let name = language.nativeName {
                            Text(verbatim: name).tag(language)
                        } else {
                            Text("System default").tag(language)
                        }
                    }
                }
                .labelsHidden()
                .fixedSize()
            }
            GridRow {
                Text("Theme:")
                    .foregroundColor(.secondary)
                Picker("Theme:", selection: $theme) {
                    Text("System").tag(AppTheme.system)
                    Text("Light").tag(AppTheme.light)
                    Text("Dark").tag(AppTheme.dark)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            if languageChanged {
                GridRow {
                    Color.clear.frame(width: 1, height: 1)
                    Text("Quit and reopen ZWUAL to use the new language.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .onChange(of: language) { _, language in
            language.save()
            languageChanged = true
        }
        .onChange(of: theme) { _, theme in
            theme.save()
            onThemeChange(theme)
        }
    }
}
