import Foundation
import SwiftUI

/// 抖音扫码登录会话（v234）。
///
/// 边界：WebView 只用于登录——显示抖音网页二维码，用户手机扫码确认；
/// 登录后收割 WKWebView cookie 罐（含 HttpOnly 的 sessionid），持久化到本地，
/// 再注入到 App 自己的 HTTPCookieStorage / DYProfileClient 罐，让后续原生请求带登录态。
/// 不做 WebView UI 刷视频，遵守项目“绝对不使用 WebView 作为 UI”的铁律。
final class DYLoginSession: ObservableObject {
    static let shared = DYLoginSession()

    private let storeKey = "dy_login_cookie_header"
    /// v235：登录保存时间（用于粗略过期提示；抖音 sessionid 没有可靠本地过期时间字段）
    private let dateKey = "dy_login_saved_at"
    /// v235：超过 7 天提示可能过期（保守值，实际以服务端为准）
    private let suggestExpiryDays: TimeInterval = 7 * 24 * 3600
    /// 登录页是否显示（RootView 据此叠加 DYLoginView）
    @Published var isPresented = false
    /// 是否已保存登录态（设置面板显示“已登录”）
    @Published private(set) var isLoggedIn = false
    /// v235：保存时间过久或旧版本升级无时间记录 → 提示重新扫码
    @Published private(set) var needsRelogin = false

    private var pollTimer: Timer?
    private var cookieHeader: String?

    private init() {
        if let saved = UserDefaults.standard.string(forKey: storeKey), Self.hasSession(saved) {
            cookieHeader = saved
            isLoggedIn = true
            let savedAt = UserDefaults.standard.double(forKey: dateKey)
            if savedAt <= 0 || Date().timeIntervalSince1970 - savedAt > suggestExpiryDays {
                needsRelogin = true
            }
        }
    }

    /// 供视频源拼 Cookie 头用（nil=未登录）
    var savedCookieHeader: String? { cookieHeader }

    /// v235：设置面板登录行文案（把三元判断收在会话内，SwiftUI 侧保持简单）
    var statusSubtitle: String {
        if needsRelogin { return "可能已过期（按 OK 重新扫码）" }
        if isLoggedIn { return "已登录（按 OK 退出）" }
        return "扫码登录（手机抖音扫一扫）"
    }

    var statusBadge: String? {
        if needsRelogin { return "需重登" }
        return isLoggedIn ? "已登录" : nil
    }

    /// 启动时把持久化的登录 cookie 注入各请求链；过久则提示重新扫码。
    func restore() {
        guard let cookieHeader, Self.hasSession(cookieHeader) else { return }
        apply(cookieHeader)
        if needsRelogin {
            DYQuickPanelModel.shared.showToast("抖音登录可能已过期，建议在设置中重新扫码")
            DYLog.shared.event("LOGIN restored but age suspicious -> suggest relogin")
        } else {
            DYLog.shared.event("LOGIN restored from local store")
        }
    }

    func open() {
        DYLog.shared.event("LOGIN open QR panel")
        isPresented = true
        startWatching()
    }

    func close() {
        isPresented = false
        stopWatching()
    }

    /// 退出登录：清本地持久化的登录 cookie（WebView 自己的会话不动，下次扫码可重新登录）
    func logout() {
        UserDefaults.standard.removeObject(forKey: storeKey)
        UserDefaults.standard.removeObject(forKey: dateKey)
        cookieHeader = nil
        isLoggedIn = false
        needsRelogin = false
        stopWatching()
        isPresented = false

        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies
            where cookie.domain.contains("douyin") || cookie.domain.contains("snssdk") {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        DYProfileClient.shared.clearLoginCookies()
        DYQuickPanelModel.shared.showToast("已退出抖音登录")
        DYLog.shared.event("LOGIN logout")
    }

    /// v235：登录可能过期 → 先清理旧 Cookie，再打开扫码面板（分开事务防 tvOS 焦点异常）。
    func relogin() {
        logout()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.open()
        }
    }

    // MARK: - 登录检测

    private func startWatching() {
        stopWatching()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkForLogin()
        }
        RunLoop.main.add(pollTimer!, forMode: .common)
    }

    private func stopWatching() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    /// DYWebKitCookieHeader 内部用信号量等异步 getAllCookies —— 必须在后台队列调用
    private func checkForLogin() {
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let header = DYWebKitCookieHeader(), Self.hasSession(header) else { return }
            DispatchQueue.main.async { self?.accept(header) }
        }
    }

    private func accept(_ header: String) {
        UserDefaults.standard.set(header, forKey: storeKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: dateKey)
        cookieHeader = header
        isLoggedIn = true
        needsRelogin = false
        apply(header)
        stopWatching()
        isPresented = false
        DYQuickPanelModel.shared.showToast("抖音登录成功")
        DYLog.shared.event("LOGIN success cookie_count=\(header.components(separatedBy: "; ").count)")
    }

    private static func hasSession(_ header: String) -> Bool {
        for pair in header.components(separatedBy: "; ") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            if kv.count == 2,
               (kv[0] == "sessionid" || kv[0] == "sessionid_ss"),
               !kv[1].isEmpty {
                return true
            }
        }
        return false
    }

    /// 把 cookie 串注入三个位置：
    /// ①HTTPCookieStorage（移动端 feed / 播放头从这儿读）
    /// ②DYProfileClient 私有罐（作品/资料链）
    /// ③UserDefaults（已持久化，上面两步在 restore 时重放）
    private func apply(_ header: String) {
        var pairs: [String: String] = [:]
        for pair in header.components(separatedBy: "; ") {
            let kv = pair.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            pairs[String(kv[0])] = String(kv[1])
        }
        for (name, value) in pairs {
            DYProfileClient.shared.absorbCookie(name: name, value: value)
            for domain in [".douyin.com", ".snssdk.com"] {
                guard let cookie = HTTPCookie(properties: [
                    .name: name,
                    .value: value,
                    .domain: domain,
                    .path: "/",
                ]) else { continue }
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        }
        DYLog.shared.log("LOGIN inject cookies n=\(pairs.count)")
    }
}
