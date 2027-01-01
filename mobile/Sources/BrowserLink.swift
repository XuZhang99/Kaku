import Foundation

/// URLs from remote terminal output must always be inspected before opening.
enum BrowserLink {
    static let byteLimit = 4096

    static func hasWebScheme(_ raw: String) -> Bool {
        let prefix = raw.prefix(8).lowercased()
        return prefix == "https://" || prefix.hasPrefix("http://")
    }

    static func url(_ raw: String) -> URL? {
        guard raw.utf8.count <= byteLimit, !raw.contains("\\"),
              raw.rangeOfCharacter(from: .controlCharacters) == nil,
              raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-:[]".contains($0)) }),
              url.port.map({ (1...65535).contains($0) }) ?? true else { return nil }
        return url
    }

    static func isLoopback(_ url: URL) -> Bool {
        let host = (url.host ?? "").lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if ["localhost", "::1", "[::1]", "0.0.0.0"].contains(host) || host.hasSuffix(".localhost") { return true }
        let parts = host.split(separator: ".")
        return parts.count == 4 && parts.first == "127" && parts.allSatisfy { UInt8($0) != nil }
    }

    static func hasLoopbackCallback(_ url: URL) -> Bool {
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return query.contains { item in
            guard item.name == "redirect_uri", let value = item.value, let callback = Self.url(value) else { return false }
            return isLoopback(callback)
        }
    }
}

/// Opt-in for one SSH tab. The identifier scopes requests to launches made
/// while enabled. A match is still untrusted terminal output.
final class AgentBrowser {
    static let osc = 7502
    let id = UUID().uuidString
    private var lastRequest: ContinuousClock.Instant?

    func request(_ bytes: ArraySlice<UInt8>, now: ContinuousClock.Instant = .now) -> URL? {
        let prefix = (id + ";").utf8
        guard bytes.count <= prefix.count + BrowserLink.byteLimit, bytes.starts(with: prefix),
              lastRequest.map({ $0.duration(to: now) >= .seconds(2) }) ?? true,
              let text = String(bytes: bytes.dropFirst(prefix.count), encoding: .utf8),
              let url = BrowserLink.url(text) else { return nil }
        lastRequest = now
        return url
    }

    // Inserted only before a built-in CLI launch command. The user reviews
    // and runs it. No agent configuration, login file or tmux option changes.
    // Keep this one pasteable line even in shells without bracketed paste.
    var launchPrefix: String {
        let launch = #"""
        set -e; d=$(mktemp -d "${TMPDIR:-/tmp}/kaku.XXXXXXXX");
        trap "$1" 0; t=$(tty); test -c "$t"; ln -s "$t" "$d/tty";
        printf "%s\n" "#!/bin/sh" "$2" >"$d/xdg-open";
        chmod 700 "$d/xdg-open"; ln -s xdg-open "$d/open"; shift 2;
        PATH="$d:$PATH" BROWSER="$d/xdg-open" "$@"
        """#
        let cleanup = #"rm -f "$d/open" "$d/xdg-open" "$d/tty"; rmdir "$d""#
        // A detached opener has no /dev/tty. Use the launcher's PTY while
        // the helper exists. If tmux blocks passthrough, print a plain URL.
        let helper = #"""
        for u do :; done;
        case "$u" in *[[:cntrl:]]*|*[[:space:]]*) exit 1;; http://*|https://*) ;; *) exit 1;; esac;
        [ "${#u}" -le \#(BrowserLink.byteLimit) ] || exit 1;
        fmt="\033]\#(Self.osc);\#(id);%s\007";
        if [ -n "$TMUX" ]; then
        case "$(tmux show -Apv -t "$TMUX_PANE" allow-passthrough 2>/dev/null)" in
        on|all) fmt="\033Ptmux;\033$fmt\033\134";; *) fmt="\r\n%s\r\n";; esac; fi;
        t="${0%/*}/tty"; test -c "$t" && printf "$fmt" "$u" >>"$t"
        """#
        return "sh -c '\(launch)' kaku '\(cleanup)' '\(helper)' ".replacingOccurrences(of: "\n", with: " ")
    }
}
