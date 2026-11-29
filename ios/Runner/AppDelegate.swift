import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // flutter_local_notifications（P5-1，v22.3.3 README iOS setup 要求）：
    // 前台展示与点击/动作回调依赖 UNUserNotificationCenter delegate；插件经
    // addApplicationDelegate 注册生命周期回调，但 center.delegate 须由宿主
    // 显式指派（FlutterAppDelegate 已实现 UNUserNotificationCenterDelegate，
    // 交回 self 即可）。
    UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  // iOS 26/27 SDK 起必须采用 UIScene 生命周期（否则启动即被 UIKit 拒绝）。
  // 场景模式下引擎隐式创建，插件注册随之从 didFinishLaunching 移到这里，
  // 与 Flutter 3.35+ 官方迁移口径一致。
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
  }
}

class SceneDelegate: FlutterSceneDelegate {
}
