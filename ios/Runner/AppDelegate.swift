import Flutter
import Network
import UIKit
import UserNotifications
import WebKit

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
    if let registrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "ZrWebViewProxy"
    ) {
      ZrWebViewProxy.register(messenger: registrar.messenger())
    }
  }
}

/// WebView 代理通道（设置 → 网络代理 → 设备代理）。
///
/// iOS 17+ 的 `WKWebsiteDataStore.proxyConfigurations` 是唯一可用的
/// WKWebView 代理入口，插件未暴露，故由宿主直接设置默认 data store
/// （会话 WebView 都使用它）。Android 走 flutter_inappwebview 的
/// ProxyController，Dart 侧统一封装在 `lib/services/device_proxy.dart`。
enum ZrWebViewProxy {
  private static var channel: FlutterMethodChannel?

  static func register(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "zremote/webview_proxy",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { call, result in
      MainActor.assumeIsolated {
        handle(call, result: result)
      }
    }
    Self.channel = channel
  }

  @MainActor
  private static func handle(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    switch call.method {
    case "isSupported":
      if #available(iOS 17.0, *) {
        result(true)
      } else {
        result(false)
      }
    case "apply":
      apply(call, result: result)
    case "clear":
      guard #available(iOS 17.0, *) else {
        result(unsupportedError())
        return
      }
      WKWebsiteDataStore.default().proxyConfigurations = []
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  @MainActor
  private static func apply(
    _ call: FlutterMethodCall,
    result: @escaping FlutterResult
  ) {
    guard #available(iOS 17.0, *) else {
      result(unsupportedError())
      return
    }
    guard
      let args = call.arguments as? [String: Any],
      let rawConfigs = args["configs"] as? [[String: Any]]
    else {
      result(
        FlutterError(
          code: "bad_args",
          message: "configs is required",
          details: nil
        )
      )
      return
    }
    var configs: [ProxyConfiguration] = []
    for raw in rawConfigs {
      guard
        let scheme = raw["scheme"] as? String,
        let host = raw["host"] as? String,
        !host.isEmpty,
        let portNumber = raw["port"] as? NSNumber,
        let port = NWEndpoint.Port(rawValue: portNumber.uint16Value)
      else {
        continue
      }
      let endpoint = NWEndpoint.hostPort(
        host: NWEndpoint.Host(host),
        port: port
      )
      var config: ProxyConfiguration
      switch scheme.lowercased() {
      case "socks", "socks5":
        config = ProxyConfiguration(socksv5Proxy: endpoint)
      case "https":
        config = ProxyConfiguration(
          httpCONNECTProxy: endpoint,
          tlsOptions: NWProtocolTLS.Options()
        )
      default:
        config = ProxyConfiguration(httpCONNECTProxy: endpoint, tlsOptions: nil)
      }
      if let domains = raw["domains"] as? [String] {
        config.matchDomains = domains.filter { !$0.isEmpty }
      }
      if let username = raw["username"] as? String, !username.isEmpty {
        config.applyCredential(
          username: username,
          password: raw["password"] as? String ?? ""
        )
      }
      configs.append(config)
    }
    WKWebsiteDataStore.default().proxyConfigurations = configs
    result(nil)
  }

  private static func unsupportedError() -> FlutterError {
    FlutterError(
      code: "unsupported",
      message: "WebView proxy requires iOS 17 or later",
      details: nil
    )
  }
}

class SceneDelegate: FlutterSceneDelegate {
  private var bgKeepAliveTask: UIBackgroundTaskIdentifier = .invalid

  override func sceneDidEnterBackground(_ scene: UIScene) {
    super.sceneDidEnterBackground(scene)
    beginKeepAliveTask()
  }

  override func sceneWillEnterForeground(_ scene: UIScene) {
    endKeepAliveTask()
    super.sceneWillEnterForeground(scene)
  }

  private func beginKeepAliveTask() {
    endKeepAliveTask()
    bgKeepAliveTask = UIApplication.shared.beginBackgroundTask(
      withName: "lremote.ws.keepalive"
    ) { [weak self] in
      self?.endKeepAliveTask()
    }
  }

  private func endKeepAliveTask() {
    guard bgKeepAliveTask != .invalid else { return }
    let task = bgKeepAliveTask
    bgKeepAliveTask = .invalid
    UIApplication.shared.endBackgroundTask(task)
  }
}
