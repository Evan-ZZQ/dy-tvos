import Foundation

/// 版本号唯一来源 —— 复用飞牛流水线约定。
/// 每次交付 version 必须 +1，禁止重复版本号（一个版本号 = 一个唯一构建产物）。
/// 用户可在设置面板核对当前版本。
enum DYBuild {
    static let version = "v235"
    static let changes = "v235: 低风险体验优化四连。①播放预取:驱逐窗口对称±3、装载前向优先(+1..+3,-1..-3)、idle容忍2s→4s;②评论触底加载更多:拆单页fetchPage,cursor驱动,LazyVStack滚动到底自动加载+加载更多按钮,登录Cookie一并带;③登录态过期提示:记录保存时间,超7天或旧版升级提示需重登,设置行一键重新扫码;④快捷面板新增暂停/播放按钮。登录Cookie仍只存本机。"
}
