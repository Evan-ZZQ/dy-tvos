import Foundation

/// 版本号唯一来源 —— 复用飞牛流水线约定。
/// 每次交付 version 必须 +1，禁止重复版本号（一个版本号 = 一个唯一构建产物）。
/// 用户可在设置面板核对当前版本。
enum DYBuild {
    static let version = "v234"
    static let changes = "v234: 新增扫码登录。设置→登录 打开抖音网页二维码(私有WKWebView仅用于登录),手机扫码确认后收割cookie罐(含HttpOnly sessionid),持久化并注入HTTPCookieStorage/DYProfileClient/web源Cookie头;支持已登录态显示与退出登录。"
}
