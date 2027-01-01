import SwiftUI

struct ThemePanel: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var query = ""
    @State private var filter = Filter.all
    @FocusState private var searching: Bool

    enum Filter: String, CaseIterable {
        case all = "All", dark = "Dark", light = "Light", saved = "Favorites"

        func matches(_ query: String, favorites: Set<String>) -> [Theme] {
            let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
            return Theme.catalog.filter { item in
                switch self {
                case .dark where !item.dark, .light where item.dark: return false
                case .saved where !favorites.contains(item.name): return false
                default: break
                }
                return text.isEmpty || item.name.localizedStandardContains(text)
            }
        }
    }

    @ViewBuilder private var themeGrid: some View {
        let results = filter.matches(query, favorites: app.appearance.favorites)
        if results.isEmpty {
            if filter == .saved && query.isEmpty {
                ContentUnavailableView("No favorites yet", systemImage: "star",
                                       description: Text("Tap the star on any theme to save it here."))
            } else {
                ContentUnavailableView.search(text: query)
            }
        } else {
            let column = GridItem(.adaptive(minimum: typeSize.isAccessibilitySize ? 300 : 150), spacing: 12)
            LazyVGrid(columns: [column], spacing: 12) {
                ForEach(results) { item in card(item) }
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                        if !searching && query.isEmpty {
                            preview.padding(.bottom, 16)
                            automatic
                        }
                        Section {
                            themeGrid
                        } header: {
                            VStack(spacing: 12) {
                                searchField
                                Picker("Show themes", selection: $filter) {
                                    ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                                }.pickerStyle(.segmented)
                            }.padding(.vertical, 16).background(app.theme.base).id("filters")
                        }
                    }.padding(.horizontal, 18).padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: query) { _, _ in proxy.scrollTo("filters", anchor: .top) }
                .onChange(of: filter) { _, _ in proxy.scrollTo("filters", anchor: .top) }
            }
            .background(app.theme.base)
            .navigationTitle("Themes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .tint(app.theme.accent)
        .preferredColorScheme(app.theme.scheme)
    }

    private var preview: some View {
        let theme = app.theme
        return VStack(spacing: 0) {
            HStack {
                Image(systemName: "terminal").foregroundStyle(theme.accent)
                Text(theme.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Spacer()
                favoriteButton(theme)
            }.padding(.leading, 15).background(theme.surface)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    Text("~/kaku").foregroundStyle(theme.accent)
                    Text("❯").foregroundStyle(theme.positive)
                    Text("git status -sb").foregroundStyle(theme.text)
                }
                HStack(spacing: 8) {
                    Text("## main").foregroundStyle(theme.color(2))
                    Text("...origin/main").foregroundStyle(theme.color(6))
                }
                HStack(spacing: 8) {
                    Text(" M").foregroundStyle(theme.color(1))
                    Text("Sources/App.swift").foregroundStyle(theme.text)
                }
                HStack(spacing: 9) {
                    Text("~/kaku").foregroundStyle(theme.accent)
                    Text("❯").foregroundStyle(theme.positive)
                    Rectangle().fill(theme.accent).frame(width: 8, height: 15)
                }
            }
            .font(.custom("JetBrainsMono-Regular", size: 13, relativeTo: .footnote))
            .frame(maxWidth: .infinity, alignment: .leading).padding(15)
            .accessibilityElement(children: .ignore).accessibilityLabel("Terminal color preview")
        }
        .clipShape(RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).strokeBorder(Ink.primary.opacity(0.13)))
    }

    @ViewBuilder private var systemThemes: some View {
        Label(app.appearance.light, systemImage: "sun.max")
        Label(app.appearance.dark, systemImage: "moon")
    }

    private var automatic: some View {
        Toggle(isOn: Binding(get: { app.appearance.followSystem }, set: { enabled in
            app.changeAppearance {
                if !enabled { $0.fixed = app.theme.name }
                $0.followSystem = enabled
            }
        })) {
            VStack(alignment: .leading, spacing: 6) {
                Label("Follow system", setting: .systemAppearance).font(.subheadline.weight(.semibold))
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) { systemThemes }.fixedSize()
                    VStack(alignment: .leading, spacing: 4) { systemThemes }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
        }
        .tint(app.theme.accent)
        .accessibilityIdentifier("themes.followSystem")
        .accessibilityHint("Use your last light and dark themes. Picking a theme switches back to a fixed appearance.")
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search \(Theme.catalog.count.formatted()) themes", text: $query)
                .focused($searching).autocorrectionDisabled().textInputAutocapitalization(.never)
                .submitLabel(.search).onSubmit { searching = false }
            if !query.isEmpty {
                Button { query = ""; searching = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.accessibilityLabel("Clear search")
            }
        }.font(.subheadline).padding(.horizontal, 13).frame(minHeight: 44)
            .background(app.theme.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    private func favoriteButton(_ item: Theme) -> some View {
        let saved = app.appearance.favorites.contains(item.name)
        return Button {
            app.changeAppearance { prefs in
                if saved { prefs.favorites.remove(item.name) }
                else { prefs.favorites.insert(item.name) }
            }
        } label: {
            Image(systemName: saved ? "star.fill" : "star")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(saved ? item.accent : item.text.opacity(0.75))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel((saved ? "Remove from favorites, " : "Add to favorites, ") + item.name)
    }

    private func card(_ item: Theme) -> some View {
        let active = app.theme.name == item.name
        return Button {
            searching = false
            app.changeAppearance { $0.choose(item) }
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(item.accent) }
                    Text(item.name).font(.subheadline.weight(.semibold)).foregroundStyle(item.text)
                        .lineLimit(2).minimumScaleFactor(0.83)
                    Spacer(minLength: 26)
                }.frame(minHeight: 32, alignment: .leading)
                HStack(spacing: 4) {
                    ForEach(1...6, id: \.self) { index in
                        RoundedRectangle(cornerRadius: 3).fill(item.color(index)).frame(height: 15)
                    }
                }
            }
            .padding(.horizontal, 13).padding(.top, 7).padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(item.base, in: RoundedRectangle(cornerRadius: 13))
            .overlay(RoundedRectangle(cornerRadius: 13)
                .strokeBorder(active ? app.theme.accent : Ink.primary.opacity(0.16), lineWidth: active ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
        .accessibilityValue([item.dark ? "Dark" : "Light", item.author].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(active ? .isSelected : [])
        .overlay(alignment: .topTrailing) { favoriteButton(item) }
    }
}
