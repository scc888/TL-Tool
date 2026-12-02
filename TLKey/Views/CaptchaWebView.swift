import SwiftUI
import WebKit

private final class WeakScriptMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(target: WKScriptMessageHandler) {
        self.target = target
    }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.userContentController(userContentController, didReceive: message)
    }
}

/// 加载台铃官方腾讯滑块验证页，带加载状态指示与原生 iOS `setSmsInfo` / `setError` 回调通道
struct CaptchaWebView: View {
    let onTicket: (String, String) -> Void
    let onError: (String) -> Void

    @State private var isLoading = true

    var body: some View {
        ZStack {
            CaptchaInnerWebView(
                isLoading: $isLoading,
                onTicket: onTicket,
                onError: onError
            )

            if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.large)
                    Text("正在加载安全验证滑块…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
}

private struct CaptchaInnerWebView: UIViewRepresentable {
    @Binding var isLoading: Bool
    let onTicket: (String, String) -> Void
    let onError: (String) -> Void

    private static let captchaURL = URL(string: "https://www.tailgdd.com/document/appCode.html")!
    private static let iphoneUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148"
    private static let trustedHostSuffixes = [
        "tailgdd.com",
        "253.com",
        "qq.com",
        "qcloud.com",
        "gtimg.com",
        "tencentcs.com",
        "tencentrio.com",
        "tencent.com"
    ]

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading, onTicket: onTicket, onError: onError)
    }

    func makeUIView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        let weakHandler = WeakScriptMessageHandler(target: context.coordinator)

        // 台铃官方 appCode.html 在 iOS UA 下直接调用 window.webkit.messageHandlers.setSmsInfo / setError
        contentController.add(weakHandler, name: "setSmsInfo")
        contentController.add(weakHandler, name: "setError")

        let config = WKWebViewConfiguration()
        config.userContentController = contentController
        config.preferences.javaScriptCanOpenWindowsAutomatically = false

        let webView = WKWebView(frame: .zero, configuration: config)
        webView.customUserAgent = Self.iphoneUserAgent
        webView.navigationDelegate = context.coordinator
        webView.scrollView.bounces = false
        webView.load(URLRequest(url: Self.captchaURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    static func isTrustedHost(_ host: String?) -> Bool {
        guard let host = host?.lowercased(), !host.isEmpty else { return false }
        return trustedHostSuffixes.contains { suffix in
            host == suffix || host.hasSuffix(".\(suffix)")
        }
    }

    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        @Binding private var isLoading: Bool
        private let onTicket: (String, String) -> Void
        private let onError: (String) -> Void
        private var delivered = false

        init(
            isLoading: Binding<Bool>,
            onTicket: @escaping (String, String) -> Void,
            onError: @escaping (String) -> Void
        ) {
            self._isLoading = isLoading
            self.onTicket = onTicket
            self.onError = onError
        }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            switch message.name {
            case "setSmsInfo":
                guard !delivered else { return }
                guard let (ticket, randstr) = Self.extractTicketAndRand(from: message.body),
                      !ticket.isEmpty, !randstr.isEmpty else {
                    DispatchQueue.main.async { [onError] in
                        onError("滑块返回票据解析失败，请重试")
                    }
                    return
                }
                delivered = true
                DispatchQueue.main.async { [onTicket] in
                    onTicket(ticket, randstr)
                }

            case "setError":
                let errText = "\(message.body)".trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { [onError] in
                    onError(errText.isEmpty ? "滑块验证失败，请重试" : "验证失败（\(errText)）")
                }

            default:
                break
            }
        }

        private static func extractTicketAndRand(from body: Any) -> (String, String)? {
            if let str = body as? String,
               let data = str.data(using: .utf8),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                return (dict.stringValue("ticket"), dict.stringValue("randstr"))
            }
            if let dict = body as? [String: Any] {
                return (dict.stringValue("ticket"), dict.stringValue("randstr"))
            }
            return nil
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }
            if url.scheme == "about" || CaptchaInnerWebView.isTrustedHost(url.host) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.isLoading = false
            }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async { [onError] in
                self.isLoading = false
                onError("加载滑块验证页失败：\(error.localizedDescription)")
            }
        }
    }
}
