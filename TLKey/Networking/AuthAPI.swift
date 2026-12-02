import Foundation

struct LoginSessionResult {
    let token: String
    let uid: String
}

struct SliderVerifyResult {
    let passToken: String
    let captchaCode: String
    let captchaMsg: String
    let expireIn: Int
}

final class AuthAPI {
    private let http: TailgHTTPClient

    init(http: TailgHTTPClient) {
        self.http = http
    }

    func verifySlider(ticket: String, randstr: String) async throws -> SliderVerifyResult {
        let response = try await http.post(
            path: "app/captcha/slider/verify",
            body: [
                "ticket": ticket,
                "randstr": randstr
            ]
        )
        let data = try response.dataDictionary()
        let passed = data.boolValue("passed")
        let passToken = data.stringValue("captchaPassToken").trimmingCharacters(in: .whitespacesAndNewlines)
        let captchaCode = data.stringValue("captchaCode")
        let captchaMsg = data.stringValue("captchaMsg")

        guard passed, !passToken.isEmpty else {
            throw TailgAPIError(captchaMsg.isEmpty ? "滑块校验未通过" : captchaMsg, code: captchaCode)
        }
        return SliderVerifyResult(
            passToken: passToken,
            captchaCode: captchaCode,
            captchaMsg: captchaMsg,
            expireIn: data.intValue("captchaPassTokenExpireIn")
        )
    }

    func sendLoginSms(phone: String, captchaPassToken: String) async throws {
        _ = try await http.postQuery(
            path: "app/sms/loginCode",
            query: [
                "phone": phone,
                "captchaPassToken": captchaPassToken
            ]
        )
    }

    func login(phone: String, smsCode: String) async throws -> LoginSessionResult {
        let macCode = DeviceIdentifier.macCode()
        let response = try await http.post(
            path: "app/login",
            body: [
                "macCode": macCode,
                "phone": phone,
                "smsCode": smsCode,
                "autoCompleteUserDetail": "true"
            ]
        )
        guard let token = response.authorization?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            throw TailgAPIError("登录成功但服务器未返回 Authorization 令牌")
        }
        let data = response.json["data"] as? [String: Any]
        let uid = data?.stringValue("uid") ?? ""
        return LoginSessionResult(token: token, uid: uid)
    }
}
