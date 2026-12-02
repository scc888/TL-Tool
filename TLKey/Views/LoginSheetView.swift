import SwiftUI

struct LoginSheetView: View {
    @EnvironmentObject private var container: AppContainer
    @Environment(\.dismiss) private var dismiss

    @State private var phone: String = KeychainStore.shared.string(for: .authPhone) ?? ""
    @State private var smsCode: String = ""
    @State private var showCaptchaSheet = false
    @State private var isSendingSms = false
    @State private var isLoggingIn = false
    @State private var countdownSeconds = 0
    @State private var statusMessage: String?
    @State private var isError = false
    @State private var countdownTask: Task<Void, Never>?

    private var cleanPhone: String {
        phone.filter(\.isNumber)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("请输入《台铃智能》注册手机号", text: $phone)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)

                    HStack {
                        TextField("短信验证码", text: $smsCode)
                            .keyboardType(.numberPad)
                            .textContentType(.oneTimeCode)

                        Button {
                            guard cleanPhone.count == 11, cleanPhone.hasPrefix("1") else {
                                showStatus("请输入有效的 11 位大陆手机号", error: true)
                                return
                            }
                            showCaptchaSheet = true
                        } label: {
                            if isSendingSms {
                                ProgressView()
                            } else if countdownSeconds > 0 {
                                Text("\(countdownSeconds)s")
                            } else {
                                Text("获取验证码")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSendingSms || countdownSeconds > 0)
                    }
                } header: {
                    Text("台铃官方账号登录")
                } footer: {
                    Text("登录仅用于从台铃官方接口同步您名下车辆与蓝牙控车密码，Token 保存在本机苹果安全钥匙串中。提示：如已在官方《台铃智能》App 点过发送短信，也可直接将收到的验证码填入上方登录。")
                }

                if let statusMessage {
                    Section {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(isError ? .red : .green)
                    }
                }

                Section {
                    Button {
                        performLogin()
                    } label: {
                        HStack {
                            Spacer()
                            if isLoggingIn {
                                ProgressView()
                                    .padding(.trailing, 6)
                            }
                            Text(isLoggingIn ? "正在登录并同步车辆…" : "登录并拉取妙恋车辆信息")
                                .font(.headline)
                            Spacer()
                        }
                    }
                    .disabled(cleanPhone.count != 11 || smsCode.trimmingCharacters(in: .whitespaces).count < 4 || isLoggingIn)
                }
            }
            .navigationTitle("登录台铃账号")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        countdownTask?.cancel()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showCaptchaSheet) {
                NavigationStack {
                    CaptchaWebView { ticket, randstr in
                        showCaptchaSheet = false
                        sendSmsAfterCaptcha(ticket: ticket, randstr: randstr)
                    } onError: { err in
                        showCaptchaSheet = false
                        showStatus(err, error: true)
                    }
                    .navigationTitle("完成安全滑块验证")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("关闭") { showCaptchaSheet = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .onDisappear {
                countdownTask?.cancel()
            }
        }
    }

    private func sendSmsAfterCaptcha(ticket: String, randstr: String) {
        isSendingSms = true
        showStatus("正在校验滑块并下发短信…", error: false)
        Task {
            defer { isSendingSms = false }
            do {
                let verify = try await container.authAPI.verifySlider(ticket: ticket, randstr: randstr)
                try await container.authAPI.sendLoginSms(phone: cleanPhone, captchaPassToken: verify.passToken)
                showStatus("验证码已发送至 \(AppContainer.maskPhone(cleanPhone))，请查收短信", error: false)
                startCountdown()
            } catch {
                showStatus(error.localizedDescription, error: true)
            }
        }
    }

    private func performLogin() {
        isLoggingIn = true
        showStatus("正在登录并同步名下车辆…", error: false)
        Task {
            defer { isLoggingIn = false }
            do {
                let code = smsCode.trimmingCharacters(in: .whitespacesAndNewlines)
                let res = try await container.authAPI.login(phone: cleanPhone, smsCode: code)
                try await container.completeLogin(phone: cleanPhone, result: res)
                dismiss()
            } catch {
                showStatus(error.localizedDescription, error: true)
            }
        }
    }

    private func startCountdown() {
        countdownTask?.cancel()
        countdownSeconds = 60
        countdownTask = Task {
            while countdownSeconds > 0 && !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if !Task.isCancelled {
                    countdownSeconds -= 1
                }
            }
        }
    }

    private func showStatus(_ msg: String, error: Bool) {
        statusMessage = msg
        isError = error
    }
}
