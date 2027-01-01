import SwiftUI

// Match the terminal header's outline symbols and the sidebar's icon column.
enum SettingsIcon: String, CaseIterable, View {
    case themes = "paintpalette"
    case appIcon = "terminal"
    case systemAppearance = "circle.lefthalf.filled"
    case font = "textformat"
    case fontSize = "textformat.size"
    case spacing = "arrow.up.and.down.text.horizontal"
    case cursor = "character.cursor.ibeam"
    case scrollback = "clock.arrow.circlepath"
    case link = "link"
    case copy = "doc.on.doc"
    case mouse = "computermouse"
    case keyboard = "keyboard"
    case pinch = "arrow.up.left.and.arrow.down.right"
    case swipe = "arrow.left.arrow.right"
    case haptics = "waveform"
    case notifications = "bell"
    case settings = "gearshape"
    case ssh = "key"
    case autoConnect = "bolt"
    case reset = "arrow.counterclockwise"
    case layout = "rectangle.3.group"
    case customize = "slider.horizontal.3"
    case label = "tag"
    case insert = "text.insert"
    case snippet = "chevron.left.forwardslash.chevron.right"
    case pin = "pin"
    case add = "plus"
    case retries = "arrow.triangle.2.circlepath"
    case server = "server.rack"
    case device = "desktopcomputer"
    case connect = "power"
    case signIn = "person"
    case disconnect = "xmark"
    case warning = "exclamationmark.triangle"
    case upload = "arrow.up.doc"
    case folder = "folder"
    case container = "shippingbox"
    case favorite = "star"

    var body: some View {
        Image(systemName: rawValue)
            .font(.body)
            // Form labels otherwise enlarge the same glyph used in the header.
            .imageScale(.medium)
            .symbolRenderingMode(.monochrome)
            .symbolVariant(.none)
            .foregroundStyle(.tint)
            .frame(width: 24)
            .accessibilityHidden(true)
    }
}

extension Label where Title == Text, Icon == SettingsIcon {
    init(_ title: String, setting icon: SettingsIcon) {
        self.init { Text(title) } icon: { icon }
    }
}
