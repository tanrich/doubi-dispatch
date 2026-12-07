import Foundation

enum Conversion: Equatable {
    case encode(String)
    case decode(String)

    init?(selection: String) {
        let text = selection.trimmingCharacters(in: .whitespacesAndNewlines)
        if Self.containsDocumentHostKeyword(text),
           Self.isHTTPURL(text) {
            self = .encode(text)
            return
        }

        guard let data = Data(base64Encoded: text),
              data.base64EncodedString() == text,
              let decoded = String(data: data, encoding: .utf8),
              !decoded.isEmpty else {
            return nil
        }
        self = .decode(decoded)
    }

    private static let documentHostKeywords = ["feishu", "larkoffice"]

    private static func containsDocumentHostKeyword(_ text: String) -> Bool {
        documentHostKeywords.contains { keyword in
            text.range(of: keyword, options: [.caseInsensitive, .literal]) != nil
        }
    }

    var result: String {
        switch self {
        case .encode(let url):
            return Data(url.utf8).base64EncodedString()
        case .decode(let text):
            return text
        }
    }

    var title: String {
        switch self {
        case .encode:
            return "转 Base64"
        case .decode:
            return "解 Base64"
        }
    }

    static func isHTTPURL(_ text: String) -> Bool {
        guard text.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URL(string: text, encodingInvalidCharacters: false),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let encodedHost = components.encodedHost,
              !encodedHost.isEmpty else {
            return false
        }

        if components.rangeOfPort != nil {
            guard let port = components.port, (0...65535).contains(port) else {
                return false
            }
        }

        if encodedHost.hasPrefix("[") {
            return isIPLiteral(encodedHost)
        }

        guard let host = components.host, !host.isEmpty else {
            return false
        }
        let forbidden = CharacterSet.whitespacesAndNewlines
            .union(.controlCharacters)
            .union(CharacterSet(charactersIn: "#%/:<>?@[\\]^|"))
        return host.rangeOfCharacter(from: forbidden) == nil
    }

    private static func isIPLiteral(_ host: String) -> Bool {
        let literal = host.dropFirst().dropLast()
        if literal.range(
            of: #"\A[vV][0-9A-Fa-f]+\.[A-Za-z0-9._~!$&'()*+,;=:-]+\z"#,
            options: .regularExpression
        ) != nil {
            return true
        }

        let address = literal.prefix { $0 != "%" }
        let zone = literal.dropFirst(address.count)
        guard zone.isEmpty || zone.range(
            of: #"\A%25(?:[A-Za-z0-9._~-]|%[0-9A-Fa-f]{2})+\z"#,
            options: .regularExpression
        ) != nil else {
            return false
        }

        var ipv6 = in6_addr()
        return inet_pton(AF_INET6, String(address), &ipv6) == 1
    }
}
