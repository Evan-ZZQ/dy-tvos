import SwiftUI
import UIKit

/// 扫码登录页（v234）。
/// WebView 只承担“登录”这一件事：显示抖音网页二维码，用户手机扫码确认；
/// 登录态由 DYLoginSession 从 WebView cookie 罐收割，App 本体仍是原生播放器。
struct DYLoginView: View {
    @ObservedObject private var session = DYLoginSession.shared
    @State private var reloadToken = 0

    var body: some View {
        ZStack {
            DYLoginWebView(reloadToken: reloadToken)
                .ignoresSafeArea()

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("抖音扫码登录")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundColor(.white)
                    Text("用手机抖音 App 的「扫一扫」对准屏幕上的二维码，在手机上确认登录。")
                        .font(.system(size: 22))
                        .foregroundColor(.white.opacity(0.85))
                    Text("如果二维码没出现或已过期，按「刷新二维码」。登录成功后会自动返回。")
                        .font(.system(size: 19))
                        .foregroundColor(.white.opacity(0.6))
                }
                .padding(24)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color.black.opacity(0.72))
                )

                Spacer(minLength: 0)

                HStack(spacing: 28) {
                    Button {
                        reloadToken += 1
                    } label: {
                        Text("刷新二维码")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 14)
                            .background(Capsule().fill(Color.white.opacity(0.20)))
                    }
                    Button {
                        session.close()
                    } label: {
                        Text("返回")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 26)
                            .padding(.vertical, 14)
                            .background(Capsule().fill(Color.white.opacity(0.20)))
                    }
                }
                .padding(.bottom, 40)
            }
            .padding(.leading, 40)
            .padding(.top, 40)
        }
        .background(Color.white)
        .onExitCommand { session.close() }
    }
}

// MARK: - 私有 WKWebView 包装（tvOS 无公开 WebKit 模块，走 DYWebViewShim）

struct DYLoginWebView: UIViewRepresentable {
    let reloadToken: Int

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = UIView(frame: .zero)
        container.backgroundColor = .white

        guard let webView = DYCreateWebViewWithFrame(
            CGRect(x: 0, y: 0, width: 1920, height: 1080),
            DYProfileClient.webUA
        ) as? UIView else {
            DYLog.shared.event("LOGIN FAIL: 私有 WKWebView 创建失败")
            return container
        }
        webView.backgroundColor = .white
        webView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(webView)
        NSLayoutConstraint.activate([
            webView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            webView.topAnchor.constraint(equalTo: container.topAnchor),
            webView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])

        context.coordinator.webView = webView
        context.coordinator.token = reloadToken
        context.coordinator.loadLoginPage()
        context.coordinator.startPoll()
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        guard context.coordinator.token != reloadToken else { return }
        context.coordinator.token = reloadToken
        context.coordinator.clickedLogin = false
        context.coordinator.clickedQR = false
        context.coordinator.loadLoginPage()
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.stopPoll()
    }

    final class Coordinator {
        weak var webView: UIView?
        var token = 0
        var clickedLogin = false
        var clickedQR = false
        private var pollTimer: Timer?
        private var settleCount = 0

        func loadLoginPage() {
            guard let url = URL(string: "https://www.douyin.com/") else { return }
            webView?.perform(NSSelectorFromString("loadRequest:"), with: NSURLRequest(url: url))
            DYLog.shared.log("LOGIN webview load douyin home")
        }

        func startPoll() {
            stopPoll()
            pollTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                guard let self, let wv = self.webView else { return }
                let loading = (wv.value(forKey: "isLoading") as? Bool) ?? true
                if loading {
                    self.settleCount = 0
                    return
                }
                self.settleCount += 1
                guard self.settleCount >= 2 else { return }
                self.settleCount = 0
                if !self.clickedLogin {
                    self.clickLogin()
                } else if !self.clickedQR {
                    self.clickQRLogin()
                }
            }
            RunLoop.main.add(pollTimer!, forMode: .common)
        }

        func stopPoll() {
            pollTimer?.invalidate()
            pollTimer = nil
        }

        /// 桌面版首页登录按钮：按文字找「登录」，避开脆弱的 class 选择器
        private func clickLogin() {
            let js = """
            (function(){
              var els = Array.prototype.slice.call(document.querySelectorAll('button,div,span,a,[role="button"]'));
              var t = els.find(function(e){
                var s = ((e.textContent||'')+'').trim();
                return s === '登录' || s === '登录/注册' || s === '登陆';
              });
              if (t) { t.click(); return 'clicked'; }
              return 'not-found';
            })()
            """
            evaluate(js) { [weak self] result in
                guard result == "clicked" else { return }
                self?.clickedLogin = true
                DYLog.shared.log("LOGIN auto-click 登录 ok")
            }
        }

        /// 登录弹层里的「扫码登录」标签（若页面默认不是扫码）
        private func clickQRLogin() {
            let js = """
            (function(){
              var els = Array.prototype.slice.call(document.querySelectorAll('button,div,span,a,[role="button"]'));
              var t = els.find(function(e){
                var s = ((e.textContent||'')+'').trim();
                return s === '扫码登录' || s === '二维码登录';
              });
              if (t) { t.click(); return 'clicked'; }
              return 'not-found';
            })()
            """
            evaluate(js) { [weak self] result in
                guard result == "clicked" else { return }
                self?.clickedQR = true
                DYLog.shared.log("LOGIN auto-click 扫码登录 ok")
            }
        }

        private func evaluate(_ code: String, done: ((String?) -> Void)? = nil) {
            guard let webView else { done?(nil); return }
            let handler: @convention(block) (NSObject?, NSObject?) -> Void = { result, error in
                if let error = error as? NSError {
                    DYLog.shared.log("LOGIN js err: \(error.localizedDescription)")
                    done?(nil)
                } else {
                    done?(result as? String)
                }
            }
            let block = unsafeBitCast(handler, to: AnyObject.self)
            webView.perform(NSSelectorFromString("evaluateJavaScript:completionHandler:"),
                            with: code,
                            with: block)
        }
    }
}
