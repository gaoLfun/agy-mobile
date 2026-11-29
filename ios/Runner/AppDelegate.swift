import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
  private var lifecycleObservers: [NSObjectProtocol] = []

  private func endBackgroundTaskIfNeeded(_ application: UIApplication) {
    if backgroundTaskID != .invalid {
      let taskID = backgroundTaskID
      backgroundTaskID = .invalid
      application.endBackgroundTask(taskID)
    }
  }

  private func beginBackgroundGraceTask(_ application: UIApplication) {
    endBackgroundTaskIfNeeded(application)
    backgroundTaskID = application.beginBackgroundTask(withName: "AgyBackgroundGrace") { [weak self] in
      self?.endBackgroundTaskIfNeeded(application)
    }
  }

  deinit {
    for obs in lifecycleObservers {
      NotificationCenter.default.removeObserver(obs)
    }
    lifecycleObservers.removeAll()
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    // UIScene 模式下 AppDelegate.applicationDidEnterBackground 不会被调用，
    // 改用 NotificationCenter 监听确保 iOS 13+ 切后台均能申请 30s 宽限任务。
    let center = NotificationCenter.default
    lifecycleObservers.append(
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.beginBackgroundGraceTask(UIApplication.shared)
      }
    )
    lifecycleObservers.append(
      center.addObserver(
        forName: UIApplication.willEnterForegroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        self?.endBackgroundTaskIfNeeded(UIApplication.shared)
      }
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AgyNativeBridge") {
      let channel = FlutterMethodChannel(
        name: "com.gaolfun.agymobile/native",
        binaryMessenger: registrar.messenger()
      )
      channel.setMethodCallHandler { call, result in
        if call.method == "openUrl",
           let args = call.arguments as? [String: Any],
           let urlStr = args["url"] as? String,
           let url = URL(string: urlStr),
           let scheme = url.scheme?.lowercased(),
           (scheme == "http" || scheme == "https") {
          DispatchQueue.main.async {
            UIApplication.shared.open(url, options: [:]) { ok in
              result(ok)
            }
          }
        } else {
          result(false)
        }
      }
    }
  }
}
