import Foundation

struct TailgAPIError: LocalizedError {
    let message: String
    let code: String
    let httpStatus: Int?

    init(_ message: String, code: String = "", httpStatus: Int? = nil) {
        self.message = message
        self.code = code
        self.httpStatus = httpStatus
    }

    var isTokenExpired: Bool {
        httpStatus == 401 || code == "401" || code == "10002" || message.contains("登录")
    }

    var errorDescription: String? {
        code.isEmpty ? message : "\(message)（\(code)）"
    }
}

struct TailgAPIResponse {
    let httpStatus: Int
    let authorization: String?
    let json: [String: Any]

    func dataDictionary() throws -> [String: Any] {
        guard let dict = json["data"] as? [String: Any] else {
            throw TailgAPIError("服务器返回数据为空")
        }
        return dict
    }
}

/// 只访问台铃官方 v1 API，使用苹果系统默认 TLS 校验。
/// 关键细节：
/// 1. 必须携带 `okhttp/4.12.0` User-Agent，否则台铃网关对短信接口返回假成功但不真正发码。
/// 2. 查询参数必须将 `+`、`/`、`=` 等符号严格转义为 `%2B` 等（iOS URLComponents.queryItems 默认不转义 `+`，会导致后端把 captchaPassToken 中的 `+` 当空格解码失败）。
final class TailgHTTPClient {
    static let baseURL = "https://www.tailgdd.com/v1/api/"

    /// 严格对齐 OkHttp HttpUrl 查询参数编码的安全字符集（排除 + & = / ? % 空格等）
    private static let strictQueryAllowed: CharacterSet = {
        var cs = CharacterSet.urlQueryAllowed
        cs.remove(charactersIn: "+&=/#%?;:@$,[] ")
        return cs
    }()

    private let session: URLSession

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 18
        config.timeoutIntervalForResource = 25
        config.httpAdditionalHeaders = [
            "User-Agent": "okhttp/4.12.0",
            "Forward-Service-Ip": "localhost",
            "language": "zh_CN"
        ]
        self.session = URLSession(configuration: config)
    }

    func post(path: String, body: [String: Any], token: String? = nil) async throws -> TailgAPIResponse {
        let data = try JSONSerialization.data(withJSONObject: body, options: [])
        return try await execute(urlString: Self.baseURL + path, body: data, includeContentType: true, token: token)
    }

    func postQuery(path: String, query: [String: String], token: String? = nil) async throws -> TailgAPIResponse {
        guard var components = URLComponents(string: Self.baseURL + path) else {
            throw TailgAPIError("请求地址格式错误")
        }
        let encodedPairs = query
            .sorted { $0.key < $1.key }
            .map { key, value -> String in
                let k = Self.percentEncodeQueryComponent(key)
                let v = Self.percentEncodeQueryComponent(value)
                return "\(k)=\(v)"
            }
        components.percentEncodedQuery = encodedPairs.joined(separator: "&")
        guard let url = components.url else {
            throw TailgAPIError("查询参数编码失败")
        }
        // 官方查询型 POST 无 body 且不带 Content-Type
        return try await execute(urlString: url.absoluteString, body: Data(), includeContentType: false, token: token)
    }

    static func percentEncodeQueryComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: strictQueryAllowed) ?? raw
    }

    private func execute(
        urlString: String,
        body: Data,
        includeContentType: Bool,
        token: String?
    ) async throws -> TailgAPIResponse {
        guard let url = URL(string: urlString) else {
            throw TailgAPIError("无效的接口地址")
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(token ?? "", forHTTPHeaderField: "Authorization")
        request.setValue("localhost", forHTTPHeaderField: "Forward-Service-Ip")
        request.setValue("zh_CN", forHTTPHeaderField: "language")
        request.setValue("okhttp/4.12.0", forHTTPHeaderField: "User-Agent")
        if includeContentType {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
        }

        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw TailgAPIError("网络响应无效")
        }

        let jsonObj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if !(200...299).contains(httpResponse.statusCode) {
            let msg = jsonObj?.nonEmptyString("msg") ?? "HTTP \(httpResponse.statusCode)"
            throw TailgAPIError(msg, code: "\(httpResponse.statusCode)", httpStatus: httpResponse.statusCode)
        }

        guard let json = jsonObj else {
            throw TailgAPIError("服务器返回格式异常")
        }

        let code = json.stringValue("code")
        if code != "0" {
            let fallback = code.isEmpty ? "服务器返回格式异常" : "请求失败（\(code)）"
            let msg = json.nonEmptyString("msg") ?? fallback
            throw TailgAPIError(msg, code: code.isEmpty ? "MISSING_CODE" : code, httpStatus: httpResponse.statusCode)
        }

        let authHeader = httpResponse.value(forHTTPHeaderField: "Authorization")
        return TailgAPIResponse(
            httpStatus: httpResponse.statusCode,
            authorization: authHeader,
            json: json
        )
    }
}
