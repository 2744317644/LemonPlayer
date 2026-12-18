import SwiftUI
import LemonGuangya

struct LoginView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var model: LoginViewModel?
    @State private var showAccountSheet = false
    @State private var showWebLogin = false

    var body: some View {
        NavigationStack {
            Group {
                if let model {
                    LoginStatusView(
                        model: model,
                        onShowAccountLogin: { showAccountSheet = true },
                        onShowWebLogin: { showWebLogin = true }
                    )
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("登录光鸭云盘")
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            guard model == nil else { return }
            let created = LoginViewModel(auth: session.auth) { bundle in
                await session.completeLogin(bundle)
            }
            model = created
            await created.start()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // 去光鸭 App 扫码后切回：若轮询已失败/过期，自动重试而不是让用户重扫
            guard newPhase == .active, let model else { return }
            Task { await model.retryIfNeeded() }
        }
        .sheet(isPresented: $showAccountSheet) {
            AccountLoginSheet { username, password in
                await session.signin(username: username, password: password)
            }
        }
        .sheet(isPresented: $showWebLogin) {
            WebLoginView { accessToken, refreshToken in
                await session.loginWithTokens(accessToken: accessToken, refreshToken: refreshToken)
            }
        }
    }
}

private struct LoginStatusView: View {
    let model: LoginViewModel
    let onShowAccountLogin: () -> Void
    let onShowWebLogin: () -> Void

    private var isExpired: Bool { model.phase == .expired }
    /// 品牌图标的入场动画只在第一次出现时播放
    @State private var brandAppeared = false

    var body: some View {
        ZStack {
            // 背景：很淡的柠檬黄渐变，加两个模糊的色块
            LinearGradient(
                colors: [AppColors.accentText.opacity(0.10), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()
            Circle()
                .fill(AppColors.accent.opacity(0.18))
                .frame(width: 260, height: 260)
                .blur(radius: 60)
                .offset(x: -140, y: -260)
            // 第二个色块用暖色（橙色），和柠檬黄同属一族；蓝色会冲淡品牌色
            Circle()
                .fill(Color.orange.opacity(0.08))
                .frame(width: 220, height: 220)
                .blur(radius: 60)
                .offset(x: 150, y: 200)

            ScrollView {
                VStack(spacing: AppSpacing.xl) {
                    brandHeader
                        .padding(.top, AppSpacing.xl)

                    switch model.phase {
                    case .loading:
                        ProgressView("正在获取登录二维码…")

                    case .waiting, .expired:
                        qrSection

                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle")
                            .multilineTextAlignment(.center)
                            .foregroundStyle(.red)
                        Button("重试") {
                            Task { await model.start() }
                        }
                        .buttonStyle(.lemonProminent)

                    case .success:
                        ProgressView("登录成功，正在进入…")
                    }

                    Button {
                        onShowWebLogin()
                    } label: {
                        Label("网页登录", systemImage: "safari")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.lemonProminent)
                    .controlSize(.large)

                    // 账号密码登录经常被验证码拦住：作为主按钮下方的文字入口
                    Button {
                        onShowAccountLogin()
                    } label: {
                        Text("账号密码登录")
                            .font(.subheadline)
                    }
                    .accessibilityLabel("使用账号密码登录")

                    Text("扫码即表示同意光鸭云盘的服务条款。凭据仅保存在本机 Keychain。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: 420)
                .frame(maxWidth: .infinity)
                .padding(AppSpacing.l)
            }
        }
        .onAppear {
            guard !brandAppeared else { return }
            withAnimation(.spring(duration: 0.3)) { brandAppeared = true }
        }
    }

    /// 品牌区：应用图标 96pt，加名称和一句话介绍。
    private var brandHeader: some View {
        VStack(spacing: AppSpacing.m) {
            if let image = AppIcon.image {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .clipShape(RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous))
                    // 首屏入场：从 0.8 倍放大并淡入
                    .scaleEffect(brandAppeared ? 1 : 0.8)
                    .opacity(brandAppeared ? 1 : 0)
            }
            Text("LemonPlayer")
                .font(.largeTitle.bold())
            Text("挂载光鸭云盘，直接播放网盘里的视频")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var qrSection: some View {
        Button {
            // 点击二维码刷新
            Task { await model.start() }
        } label: {
            qrCard
        }
        .buttonStyle(.plain)
        .accessibilityLabel("刷新二维码")

        if case .waiting = model.phase {
            countdown
        }

        Text(isExpired ? "二维码已过期，点击刷新" : "请用光鸭云盘 App 扫码")
            .font(.headline)

        if !isExpired {
            Text("点击二维码可刷新")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// 二维码卡片：180pt，四个角是取景框。
    private var qrCard: some View {
        ZStack {
            Color(.systemBackground)

            if let image = model.qrImage {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 180, height: 180)
            } else {
                ProgressView()
                    .frame(width: 180, height: 180)
            }

            if isExpired {
                Rectangle()
                    .fill(.ultraThinMaterial)
                VStack(spacing: AppSpacing.s) {
                    Image(systemName: "arrow.clockwise.circle.fill")
                        .font(.system(size: 40))
                    Text("已过期，点击刷新")
                        .font(.subheadline.bold())
                }
            }

            QRFrameCorners(color: AppColors.accentText, length: 22, thickness: 3)
        }
        .frame(width: 208, height: 208)
        // 浅色模式下白卡和白底几乎分不开：加一层柔和的投影和一圈细描边
        .shadow(color: .black.opacity(0.08), radius: 16, y: 6)
        .overlay(Rectangle().strokeBorder(.quaternary, lineWidth: 1))
    }

    /// 二维码有效期：二维码上方的一条细进度条（设备码默认 120 秒），比一行灰色文字更直观。
    private var countdown: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let total = 120.0
            let remaining = model.codeExpiresAt.map { max(0, $0.timeIntervalSince(context.date)) } ?? 0
            VStack(spacing: AppSpacing.xs) {
                ThinProgressBar(
                    fraction: min(remaining / total, 1),
                    color: remaining <= 20 ? Color.orange : AppColors.accentText,
                    track: Color.secondary.opacity(0.2)
                )
                .frame(width: 208)
                Text(remaining > 0 ? "二维码 \(Int(remaining)) 秒后失效" : "二维码已失效，正在更换…")
                    .font(.caption)
                    .foregroundStyle(remaining <= 20 ? Color.orange : Color.secondary)
                    .monospacedDigit()
            }
        }
    }
}

/// 二维码四角的取景框。
private struct QRFrameCorners: View {
    let color: Color
    let length: CGFloat
    let thickness: CGFloat

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            Path { path in
                path.move(to: CGPoint(x: 0, y: length))
                path.addLine(to: CGPoint(x: 0, y: 0))
                path.addLine(to: CGPoint(x: length, y: 0))

                path.move(to: CGPoint(x: width - length, y: 0))
                path.addLine(to: CGPoint(x: width, y: 0))
                path.addLine(to: CGPoint(x: width, y: length))

                path.move(to: CGPoint(x: 0, y: height - length))
                path.addLine(to: CGPoint(x: 0, y: height))
                path.addLine(to: CGPoint(x: length, y: height))

                path.move(to: CGPoint(x: width - length, y: height))
                path.addLine(to: CGPoint(x: width, y: height))
                path.addLine(to: CGPoint(x: width, y: height - length))
            }
            .stroke(color, style: StrokeStyle(lineWidth: thickness, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

private struct AccountLoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var password = ""
    @State private var errorMessage: String?
    @State private var isSubmitting = false

    let onSubmit: (String, String) async -> TokenLoginResult

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("账号（手机号 / 邮箱 / 用户名）", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.emailAddress)
                    SecureField("密码", text: $password)
                } header: {
                    Text("账号密码登录")
                } footer: {
                    Text("使用你在光鸭云盘注册的账号。若提示账号或密码错误，请改用网页登录（可过验证码）。")
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage).foregroundStyle(.red).font(.footnote)
                    }
                }

                Section {
                    Button {
                        Task {
                            isSubmitting = true
                            errorMessage = nil
                            let result = await onSubmit(
                                username.trimmingCharacters(in: .whitespacesAndNewlines),
                                password
                            )
                            isSubmitting = false
                            switch result {
                            case .success:
                                dismiss()
                            case .invalidCredentials:
                                errorMessage = "账号或密码错误（若确认无误，请改用网页登录）"
                            case .invalidFormat:
                                errorMessage = "账号格式不正确"
                            case .verificationRequired:
                                errorMessage = "需要验证码或安全验证，请改用网页登录"
                            case .unauthorized:
                                errorMessage = "登录被拒绝，请稍后重试"
                            case .failed(let reason):
                                errorMessage = "登录失败：\(reason)"
                            }
                        }
                    } label: {
                        if isSubmitting {
                            ProgressView()
                        } else {
                            Text("登录")
                        }
                    }
                    .buttonStyle(.lemonProminent)
                    .disabled(
                        username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || password.isEmpty
                            || isSubmitting
                    )
                }
            }
            .navigationTitle("账号登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                Button("取消") { dismiss() }
            }
        }
    }
}
