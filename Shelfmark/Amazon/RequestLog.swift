import Foundation
import WebKit

/// Records the content requests Amazon's own page sends while you use it inside
/// the app. Amazon doesn't document how its page edits collections, so this is
/// how those requests get captured from a real account. Tokens are removed.
@Observable
final class RequestLog: NSObject, WKScriptMessageHandler {
    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let path: String
        let activity: String
        let detail: String
    }

    private(set) var entries: [Entry] = []

    static let hookScript = """
        (function () {
            if (window.__shelfmarkHooked) return;
            window.__shelfmarkHooked = true;
            function report(url, body) {
                try {
                    url = String(url || '');
                    if (url.indexOf('/hz/mycd') < 0) return;
                    var text = '';
                    if (typeof body === 'string') text = body;
                    else if (body instanceof URLSearchParams) text = body.toString();
                    window.webkit.messageHandlers.shelfmark.postMessage({ url: url, body: text });
                } catch (e) {}
            }
            var originalFetch = window.fetch;
            window.fetch = function (input, init) {
                report(typeof input === 'string' ? input : (input && input.url), init && init.body);
                return originalFetch.apply(this, arguments);
            };
            var open = XMLHttpRequest.prototype.open;
            var send = XMLHttpRequest.prototype.send;
            XMLHttpRequest.prototype.open = function (method, url) {
                this.__shelfmarkURL = url;
                return open.apply(this, arguments);
            };
            XMLHttpRequest.prototype.send = function (body) {
                report(this.__shelfmarkURL, body);
                return send.apply(this, arguments);
            };
        })();
        """

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let url = body["url"] as? String else { return }
        let form = body["body"] as? String ?? ""
        var fields: [String: String] = [:]
        for pair in form.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1).map(String.init)
            guard let key = parts.first?.removingPercentEncoding else { continue }
            let value = parts.count > 1 ? (parts[1].replacingOccurrences(of: "+", with: " ").removingPercentEncoding ?? parts[1]) : ""
            fields[key] = key.lowercased().contains("token") ? "<removed>" : value
        }
        let path = URLComponents(string: url)?.path ?? url
        let detail = fields
            .filter { $0.key != "activity" }
            .sorted { $0.key < $1.key }
            .map { "\($0.key) = \($0.value)" }
            .joined(separator: "\n")
        entries.insert(Entry(date: .now, path: path, activity: fields["activity"] ?? "(no activity)", detail: detail), at: 0)
        if entries.count > 200 { entries.removeLast(entries.count - 200) }
    }

    func clear() { entries.removeAll() }

    var exportText: String {
        entries.reversed().map { entry in
            "\(entry.date.formatted(.iso8601))  POST \(entry.path)\nactivity = \(entry.activity)\n\(entry.detail)"
        }.joined(separator: "\n\n")
    }
}
