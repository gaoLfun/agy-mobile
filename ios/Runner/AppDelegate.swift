import Flutter
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
  private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
  private var lifecycleObservers: [NSObjectProtocol] = []
  private var pendingFilePickResult: FlutterResult?
  private let maxUploadBytes = 10 * 1024 * 1024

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
      channel.setMethodCallHandler { [weak self] call, result in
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
        } else if call.method == "pickFile" {
          DispatchQueue.main.async {
            self?.presentDocumentPicker(result: result)
          }
        } else {
          result(false)
        }
      }
    }
  }

  private func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let keyWindow = scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
      ?? scenes.flatMap { $0.windows }.first
    var top = keyWindow?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }

  private func presentDocumentPicker(result: @escaping FlutterResult) {
    if let prev = pendingFilePickResult {
      prev(nil)
      pendingFilePickResult = nil
    }
    guard let presenter = topViewController() else {
      result(FlutterError(code: "NO_VIEW_CONTROLLER", message: "无法打开文件选择器", details: nil))
      return
    }
    pendingFilePickResult = result
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
    picker.allowsMultipleSelection = false
    picker.delegate = self
    presenter.present(picker, animated: true)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingFilePickResult?(nil)
    pendingFilePickResult = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pendingFilePickResult else { return }
    pendingFilePickResult = nil
    guard let url = urls.first else {
      callback(nil)
      return
    }
    do {
      let data = try Data(contentsOf: url)
      if data.count > maxUploadBytes {
        callback(
          FlutterError(
            code: "FILE_TOO_LARGE",
            message: "文件超过 10MB 限制，请压缩或拆分后再上传",
            details: nil
          )
        )
        return
      }
      let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
        ?? "application/octet-stream"
      callback([
        "name": url.lastPathComponent,
        "mimeType": mime,
        "size": data.count,
        "base64": data.base64EncodedString(),
      ])
    } catch {
      callback(
        FlutterError(
          code: "READ_FAILED",
          message: "读取文件失败：\(error.localizedDescription)",
          details: nil
        )
      )
    }
  }
}
