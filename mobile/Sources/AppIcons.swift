import SwiftUI
import UIKit

private enum HomeIcon: String, CaseIterable {
    case kaku = "Kaku", frost = "Frost", tide = "Tide", sunset = "Sunset", iris = "Iris", classic = "Classic"

    var alternateName: String? { self == .kaku ? nil : "AppIcon-" + rawValue }

    // SpringBoard owns this preference, including changes from earlier installs.
    @MainActor static var current: Self {
        let name = UIApplication.shared.alternateIconName
        return allCases.first { $0.alternateName == name } ?? .kaku
    }

    var wallpaper: Color {
        switch self {
        case .kaku: return .teal
        case .frost: return .indigo
        case .tide: return .cyan
        case .sunset: return .orange
        case .iris: return .purple
        case .classic: return .gray
        }
    }

    func image(_ preview: IconPreview = .standard) -> Image {
        Image("Preview" + rawValue + preview.rawValue).renderingMode(.original).resizable()
    }
}

private enum IconPreview: String, CaseIterable {
    case standard = "Default", dark = "Dark", clear = "Clear", tinted = "Tinted"
}

struct AppIconLink: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var current = HomeIcon.current

    var body: some View {
        NavigationLink {
            AppIconPicker(current: $current)
        } label: {
            HStack {
                Label {
                    Text("App Icon")
                } icon: {
                    current.image().frame(width: 28, height: 28).accessibilityHidden(true)
                }
                Spacer()
                Text(current.rawValue).foregroundStyle(.secondary)
            }
        }
        .accessibilityLabel("App Icon")
        .accessibilityValue(current.rawValue)
        .accessibilityIdentifier("settings.appIcon")
        .onAppear { current = .current }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { current = .current }
        }
    }
}

private struct AppIconPicker: View {
    @EnvironmentObject private var app: Workspace
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var current: HomeIcon
    @State private var preview = IconPreview.standard
    @State private var pending: HomeIcon?
    @State private var failure: String?
    private var supported: Bool { UIApplication.shared.supportsAlternateIcons }

    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                VStack(spacing: 12) {
                    homeScreen
                    Picker("Preview appearance", selection: $preview) {
                        ForEach(IconPreview.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }.pickerStyle(.segmented)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: typeSize.isAccessibilitySize ? 2 : 3),
                          spacing: 22) {
                    ForEach(HomeIcon.allCases, id: \.self) { icon in
                        choice(icon)
                    }
                }
                Text(supported
                     ? "Choose an icon to use on your Home Screen. The appearance controls above only change the preview."
                     : "This device doesn’t allow app icon changes.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .padding(20).frame(maxWidth: 540).frame(maxWidth: .infinity)
        }
        .background(app.theme.base)
        .navigationTitle("App Icon").navigationBarTitleDisplayMode(.inline)
        .alert("Couldn’t change app icon", isPresented: Binding(
            get: { failure != nil }, set: { if !$0 { failure = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: { Text(failure ?? "") }
    }

    private var homeScreen: some View {
        let tint = current.wallpaper
        return ZStack {
            LinearGradient(colors: [tint, .indigo, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
            Canvas { context, size in
                let w = size.width, h = size.height
                for (index, color) in [Color.white.opacity(0.32), tint, .black.opacity(0.28)].enumerated() {
                    let y = h * (0.24 + 0.22 * CGFloat(index))
                    var ribbon = Path()
                    ribbon.move(to: CGPoint(x: 0, y: y))
                    ribbon.addCurve(to: CGPoint(x: w, y: y - h * 0.44),
                                    control1: CGPoint(x: w * 0.48, y: y + h * 0.8),
                                    control2: CGPoint(x: w * 0.69, y: y - h * 0.42))
                    ribbon.addLine(to: CGPoint(x: w, y: h))
                    ribbon.addLine(to: CGPoint(x: 0, y: h))
                    ribbon.closeSubpath()
                    context.fill(ribbon, with: .linearGradient(Gradient(colors: [color, .black.opacity(0.45)]),
                                                               startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
                }
            }
            VStack(spacing: 7) {
                current.image(preview).frame(width: 88, height: 88)
                    .shadow(color: .black.opacity(0.16), radius: 6, y: 4)
                Text("Kaku").font(.subheadline.weight(.medium)).foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
            }.padding(.vertical, 28)
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Home Screen preview")
        .accessibilityValue("\(current.rawValue), \(preview.rawValue)")
    }

    private func choice(_ icon: HomeIcon) -> some View {
        let selected = current == icon
        return Button {
            choose(icon)
        } label: {
            VStack(spacing: 10) {
                icon.image().scaledToFit().frame(maxWidth: 72)
                    .padding(5)
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(app.theme.accent, lineWidth: 2)
                        } else if pending == icon {
                            ProgressView().padding(8).background(.regularMaterial, in: Circle())
                        }
                    }
                Text(icon.rawValue)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? app.theme.accent : app.theme.text)
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!supported || pending != nil)
        .accessibilityIdentifier("icon." + icon.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ icon: HomeIcon) {
        guard supported, pending == nil, icon != current else { return }
        pending = icon
        Task { @MainActor in
            defer {
                current = .current
                pending = nil
            }
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}
