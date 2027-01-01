import SwiftUI

// Keep the symbol decorative so VoiceOver reads each control's label and value once.
enum SettingsIcon: String, CaseIterable, View {
    case themes = "paintpalette.fill"
    case systemAppearance = "circle.lefthalf.filled"
    case font = "textformat"
    case fontSize = "textformat.size"
    case spacing = "arrow.up.and.down.text.horizontal"
    case cursor = "character.cursor.ibeam"
    case scrollback = "clock.arrow.circlepath"
    case link = "link"
    case copy = "doc.on.doc.fill"
    case mouse = "computermouse.fill"
    case keyboard = "keyboard.fill"
    case pinch = "arrow.up.left.and.arrow.down.right"
    case swipe = "arrow.left.arrow.right"
    case haptics = "waveform"
    case notifications = "bell.fill"
    case settings = "gearshape.fill"
    case ssh = "key.fill"
    case autoConnect = "bolt.fill"
    case reset = "arrow.counterclockwise"
    case layout = "rectangle.3.group.fill"
    case customize = "slider.horizontal.3"
    case label = "tag.fill"
    case text = "text.alignleft"
    case snippet = "text.quote"
    case add = "plus"
    case retries = "arrow.triangle.2.circlepath"
    case server = "server.rack"
    case connect = "power"
    case signIn = "person.fill"
    case disconnect = "xmark"
    case warning = "exclamationmark.triangle.fill"
    case upload = "arrow.up.doc.fill"
    case folder = "folder.fill"
    case container = "shippingbox.fill"
    case favorite = "star.fill"

    private var color: Color {
        switch self {
        case .themes, .copy, .layout, .container: return .purple
        case .systemAppearance, .mouse, .keyboard, .settings, .server: return .gray
        case .font, .fontSize, .link, .swipe, .text, .folder, .signIn: return .blue
        case .spacing, .scrollback, .customize, .autoConnect, .snippet: return .indigo
        case .cursor, .pinch, .retries, .upload: return .teal
        case .haptics, .label: return .pink
        case .notifications, .disconnect, .reset: return .red
        case .ssh, .warning, .favorite: return .orange
        case .add, .connect: return .green
        }
    }

    var body: some View {
        Image(systemName: rawValue)
            .resizable()
            .scaledToFit()
            .symbolRenderingMode(.monochrome)
            .fontWeight(.semibold)
            .frame(width: 18, height: 17)
            .settingsTile(color)
    }
}

extension View {
    func settingsTile(_ color: Color) -> some View {
        foregroundStyle(.white)
            .frame(width: 28, height: 28)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension Label where Title == Text, Icon == SettingsIcon {
    init(_ title: String, setting icon: SettingsIcon) {
        self.init { Text(title) } icon: { icon }
    }
}
