/// iOS 原生宿主代理：处理生命周期宽限任务、DeepLink、文件选择、端侧语音听写与 TTS 语音朗读桥接。
import AVFoundation
import Flutter
import Photos
import Speech
import UIKit
import UniformTypeIdentifiers
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate,
  FlutterImplicitEngineDelegate,
  UIDocumentPickerDelegate,
  UIAdaptivePresentationControllerDelegate,
  AVSpeechSynthesizerDelegate
{
  static weak var shared: AppDelegate?

  private var backgroundTaskID: UIBackgroundTaskIdentifier = .invalid
  private var lifecycleObservers: [NSObjectProtocol] = []
  private var nativeChannel: FlutterMethodChannel?
  private var pendingFilePickResult: FlutterResult?
  private var pendingDeepLinkUrl: String?
  private var hasConsumedInitialDeepLink = false
  private let maxUploadBytes = 10 * 1024 * 1024
  private let maxUploadFiles = 5

  // 原生端侧语音听写引擎（0 第三方依赖，0 云端音频中转）
  private var audioEngine: AVAudioEngine?
  private var speechRequest: SFSpeechAudioBufferRecognitionRequest?
  private var speechTask: SFSpeechRecognitionTask?
  private var voiceSessionSeq: Int = 0

  // 原生端侧语音朗读引擎（AVSpeechSynthesizer，0 第三方依赖）
  private var speechSynthesizer: AVSpeechSynthesizer?
  private var activeTtsUtterance: AVSpeechUtterance?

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
      let notifyAndEnd: () -> Void = { [weak self] in
        guard let self = self else { return }
        self.nativeChannel?.invokeMethod("onBackgroundGraceExpiring", arguments: nil)
        self.endBackgroundTaskIfNeeded(application)
      }
      if Thread.isMainThread {
        notifyAndEnd()
      } else {
        DispatchQueue.main.async(execute: notifyAndEnd)
      }
    }
  }

  deinit {
    stopVoiceEngine(notifyFlutter: false)
    activeTtsUtterance = nil
    speechSynthesizer?.delegate = nil
    _ = speechSynthesizer?.stopSpeaking(at: .immediate)
    for obs in lifecycleObservers {
      NotificationCenter.default.removeObserver(obs)
    }
    lifecycleObservers.removeAll()
  }

  override func applicationWillResignActive(_ application: UIApplication) {
    super.applicationWillResignActive(application)
    if Thread.isMainThread {
      application.isIdleTimerDisabled = false
    } else {
      DispatchQueue.main.async {
        application.isIdleTimerDisabled = false
      }
    }
  }

  override func applicationDidEnterBackground(_ application: UIApplication) {
    super.applicationDidEnterBackground(application)
    if Thread.isMainThread {
      application.isIdleTimerDisabled = false
    } else {
      DispatchQueue.main.async {
        application.isIdleTimerDisabled = false
      }
    }
  }

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    AppDelegate.shared = self
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as? UNUserNotificationCenterDelegate
    }
    if let launchUrl = launchOptions?[.url] as? URL {
      handleIncomingDeepLink(launchUrl)
    }
    // UIScene 模式下 AppDelegate.applicationDidEnterBackground 不会被调用，
    // 改用 NotificationCenter 监听确保 iOS 13+ 切后台均能申请 30s 宽限任务并复位语音态。
    let center = NotificationCenter.default
    lifecycleObservers.append(
      center.addObserver(
        forName: UIApplication.willResignActiveNotification,
        object: nil,
        queue: .main
      ) { _ in
        UIApplication.shared.isIdleTimerDisabled = false
      }
    )
    lifecycleObservers.append(
      center.addObserver(
        forName: UIApplication.didEnterBackgroundNotification,
        object: nil,
        queue: .main
      ) { [weak self] _ in
        UIApplication.shared.isIdleTimerDisabled = false
        self?.stopVoiceEngine(notifyFlutter: true)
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
    lifecycleObservers.append(
      center.addObserver(
        forName: AVAudioSession.interruptionNotification,
        object: nil,
        queue: .main
      ) { [weak self] note in
        guard let self = self,
              let rawType = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType),
              type == .began else { return }
        self.stopVoiceEngine(notifyFlutter: true)
        if self.speechSynthesizer?.isSpeaking == true {
          _ = self.speechSynthesizer?.pauseSpeaking(at: .immediate)
        }
      }
    )
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  override func application(
    _ app: UIApplication,
    open url: URL,
    options: [UIApplication.OpenURLOptionsKey: Any] = [:]
  ) -> Bool {
    if url.scheme?.lowercased() == "agy" {
      handleIncomingDeepLink(url)
      return true
    }
    return super.application(app, open: url, options: options)
  }

  func handleIncomingDeepLink(_ url: URL) {
    guard url.scheme?.lowercased() == "agy" else { return }
    let raw = url.absoluteString
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if self.hasConsumedInitialDeepLink, let channel = self.nativeChannel {
        // 仅当 Dart 侧已完成冷启动消费后才走热投递，并清空暂存防重复弹窗
        self.pendingDeepLinkUrl = nil
        channel.invokeMethod("onDeepLink", arguments: raw)
      } else {
        self.pendingDeepLinkUrl = raw
      }
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "AgyNativeBridge") {
      let channel = FlutterMethodChannel(
        name: "com.gaolfun.agymobile/native",
        binaryMessenger: registrar.messenger()
      )
      nativeChannel = channel
      channel.setMethodCallHandler { [weak self] call, result in
        switch call.method {
        case "openUrl":
          if let args = call.arguments as? [String: Any],
             let rawStr = args["url"] as? String {
            let trimmed = rawStr.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedUrl = URL(string: trimmed)
              ?? trimmed.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed)
                .flatMap { URL(string: $0) }
            if let url = resolvedUrl,
               let scheme = url.scheme?.lowercased(),
               (scheme == "http" || scheme == "https" || scheme == "mailto" || scheme == "tel") {
              DispatchQueue.main.async {
                UIApplication.shared.open(url, options: [:]) { ok in
                  result(ok)
                }
              }
            } else {
              result(false)
            }
          } else {
            result(false)
          }
        case "pickFile":
          DispatchQueue.main.async {
            self?.presentDocumentPicker(result: result)
          }
        case "startVoiceInput":
          DispatchQueue.main.async {
            self?.startVoiceInput(result: result)
          }
        case "stopVoiceInput":
          DispatchQueue.main.async {
            self?.finishVoiceInputGracefully()
            result(true)
          }
        case "getInitialDeepLink":
          DispatchQueue.main.async {
            self?.hasConsumedInitialDeepLink = true
            let link = self?.pendingDeepLinkUrl
            self?.pendingDeepLinkUrl = nil
            result(link)
          }
        case "shareText":
          if let args = call.arguments as? [String: Any],
             let text = args["text"] as? String,
             !text.isEmpty {
            let subject = (args["subject"] as? String)?
              .trimmingCharacters(in: .whitespacesAndNewlines)
            DispatchQueue.main.async {
              self?.presentTextShareSheet(
                text: text,
                subject: subject,
                result: result
              )
            }
          } else {
            result(false)
          }
        case "saveImageBytes":
          if let args = call.arguments as? [String: Any],
             let typedData = args["bytes"] as? FlutterStandardTypedData {
            self?.saveImageBytesToPhotos(data: typedData.data, result: result)
          } else {
            result(["ok": false, "error": "图片数据无效"])
          }
        case "setKeepScreenAwake":
          let enabled = (call.arguments as? [String: Any])?["enabled"] as? Bool ?? false
          DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = enabled
            result(true)
          }
        case "speakText":
          if let args = call.arguments as? [String: Any],
             let text = args["text"] as? String,
             !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let rate = (args["rate"] as? NSNumber)?.doubleValue ?? 1.0
            DispatchQueue.main.async {
              self?.speakTtsText(text: text, rateMultiplier: rate, result: result)
            }
          } else {
            result(false)
          }
        case "stopSpeaking":
          DispatchQueue.main.async {
            self?.stopTtsSpeaking()
            result(true)
          }
        case "pauseOrResumeSpeaking":
          DispatchQueue.main.async {
            self?.pauseOrResumeTtsSpeaking()
            result(true)
          }
        default:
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

  /// 调起系统原生文本分享面板（兼容 iPhone 与 iPad popoverPresentationController 锚点）。
  private func presentTextShareSheet(
    text: String,
    subject: String?,
    result: @escaping FlutterResult
  ) {
    guard let presenter = topViewController() else {
      result(false)
      return
    }
    let activityVC = UIActivityViewController(
      activityItems: [text],
      applicationActivities: nil
    )
    if let subject = subject, !subject.isEmpty {
      activityVC.setValue(subject, forKey: "subject")
    }
    if let popover = activityVC.popoverPresentationController {
      popover.sourceView = presenter.view
      popover.sourceRect = CGRect(
        x: presenter.view.bounds.midX,
        y: presenter.view.bounds.midY,
        width: 0,
        height: 0
      )
      popover.permittedArrowDirections = []
    }
    presenter.present(activityVC, animated: true) {
      result(true)
    }
  }

  /// 解码图片字节并申请相册写入权限后保存至系统相册。
  private func saveImageBytesToPhotos(
    data: Data,
    result: @escaping FlutterResult
  ) {
    guard let image = UIImage(data: data) else {
      DispatchQueue.main.async {
        result(["ok": false, "error": "无法解码图片数据"])
      }
      return
    }
    let handleStatus: (PHAuthorizationStatus) -> Void = { status in
      let allowed: Bool
      if #available(iOS 14, *) {
        allowed = (status == .authorized || status == .limited)
      } else {
        allowed = (status == .authorized)
      }
      guard allowed else {
        DispatchQueue.main.async {
          result([
            "ok": false,
            "error": "未获得相册写入权限，请在系统设置中允许保存图片",
          ])
        }
        return
      }
      PHPhotoLibrary.shared().performChanges({
        PHAssetChangeRequest.creationRequestForAsset(from: image)
      }) { success, error in
        DispatchQueue.main.async {
          if success {
            result(["ok": true])
          } else {
            let reason = error?.localizedDescription ?? "保存失败"
            result(["ok": false, "error": "保存到相册失败：\(reason)"])
          }
        }
      }
    }
    if #available(iOS 14, *) {
      PHPhotoLibrary.requestAuthorization(for: .addOnly, handler: handleStatus)
    } else {
      PHPhotoLibrary.requestAuthorization(handleStatus)
    }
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
    picker.allowsMultipleSelection = true
    picker.delegate = self
    picker.presentationController?.delegate = self
    presenter.present(picker, animated: true)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
    pendingFilePickResult?(nil)
    pendingFilePickResult = nil
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    pendingFilePickResult?(nil)
    pendingFilePickResult = nil
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    guard let callback = pendingFilePickResult else {
      for u in urls { try? FileManager.default.removeItem(at: u) }
      return
    }
    pendingFilePickResult = nil
    guard !urls.isEmpty else {
      callback(nil)
      return
    }
    let limitFiles = maxUploadFiles
    let limitBytes = maxUploadBytes
    // 后台线程读盘与 Base64 编码，避免大文件阻塞主线程 UI；无论成功或提前报错均清光全部临时副本。
    DispatchQueue.global(qos: .userInitiated).async {
      defer {
        for u in urls {
          try? FileManager.default.removeItem(at: u)
        }
      }
      let selected = Array(urls.prefix(limitFiles))
      var payloads: [[String: Any]] = []
      var totalBytes = 0
      for url in selected {
        do {
          let data = try Data(contentsOf: url)
          totalBytes += data.count
          if data.count > limitBytes || totalBytes > limitBytes {
            DispatchQueue.main.async {
              callback(
                FlutterError(
                  code: "FILE_TOO_LARGE",
                  message: "单次上传文件总大小超过 10MB 限制，请压缩或分批上传",
                  details: nil
                )
              )
            }
            return
          }
          let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType
            ?? "application/octet-stream"
          payloads.append([
            "name": url.lastPathComponent,
            "mimeType": mime,
            "size": data.count,
            "base64": data.base64EncodedString(),
          ])
        } catch {
          DispatchQueue.main.async {
            callback(
              FlutterError(
                code: "READ_FAILED",
                message: "读取文件失败：\(error.localizedDescription)",
                details: nil
              )
            )
          }
          return
        }
      }
      DispatchQueue.main.async {
        callback(payloads)
      }
    }
  }

  private func finishVoiceInputGracefully() {
    let seq = voiceSessionSeq
    if let engine = audioEngine {
      if engine.isRunning {
        engine.stop()
      }
      engine.inputNode.removeTap(onBus: 0)
      audioEngine = nil
    }
    speechRequest?.endAudio()
    speechTask?.finish()
    if speechTask == nil {
      stopVoiceEngine(notifyFlutter: true)
      return
    }
    // 给系统端侧识别 350ms 吐出最后半句终态，超时强制清理并同步复位 Flutter 态
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
      guard let self = self, self.voiceSessionSeq == seq else { return }
      self.stopVoiceEngine(notifyFlutter: true)
    }
  }

  private func stopVoiceEngine(notifyFlutter: Bool) {
    let wasActive = audioEngine != nil || speechTask != nil || speechRequest != nil
    voiceSessionSeq &+= 1
    speechRequest?.endAudio()
    speechTask?.cancel()
    speechTask = nil
    speechRequest = nil
    if let engine = audioEngine {
      if engine.isRunning {
        engine.stop()
      }
      engine.inputNode.removeTap(onBus: 0)
      audioEngine = nil
    }
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    if notifyFlutter && wasActive {
      nativeChannel?.invokeMethod("onVoiceStopped", arguments: nil)
    }
  }

  private func startVoiceInput(result: @escaping FlutterResult) {
    stopVoiceEngine(notifyFlutter: false)
    if speechSynthesizer?.isSpeaking == true || speechSynthesizer?.isPaused == true {
      stopTtsSpeaking()
    }
    let seq = voiceSessionSeq
    SFSpeechRecognizer.requestAuthorization { [weak self] authStatus in
      DispatchQueue.main.async {
        guard let self = self, self.voiceSessionSeq == seq else {
          result(false)
          return
        }
        guard authStatus == .authorized else {
          result(FlutterError(code: "SPEECH_DENIED", message: "请在系统设置中允许语音识别权限", details: nil))
          return
        }
        AVAudioSession.sharedInstance().requestRecordPermission { granted in
          DispatchQueue.main.async {
            guard self.voiceSessionSeq == seq else {
              result(false)
              return
            }
            guard granted else {
              result(FlutterError(code: "MIC_DENIED", message: "请在系统设置中允许麦克风权限", details: nil))
              return
            }
            self.beginSpeechSession(seq: seq, result: result)
          }
        }
      }
    }
  }

  private func beginSpeechSession(seq: Int, result: @escaping FlutterResult) {
    guard voiceSessionSeq == seq else {
      result(false)
      return
    }
    guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN"))
            ?? SFSpeechRecognizer(),
          recognizer.isAvailable else {
      result(FlutterError(code: "SPEECH_UNAVAILABLE", message: "当前设备暂不可用系统语音识别", details: nil))
      return
    }
    do {
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.record, mode: .measurement, options: .duckOthers)
      try session.setActive(true, options: .notifyOthersOnDeactivation)

      let request = SFSpeechAudioBufferRecognitionRequest()
      request.shouldReportPartialResults = true
      if #available(iOS 13.0, *), recognizer.supportsOnDeviceRecognition {
        request.requiresOnDeviceRecognition = true
      }
      speechRequest = request

      let engine = AVAudioEngine()
      let inputNode = engine.inputNode
      let format = inputNode.outputFormat(forBus: 0)
      guard format.sampleRate > 0 else {
        stopVoiceEngine(notifyFlutter: false)
        result(FlutterError(code: "AUDIO_FORMAT", message: "无法初始化麦克风音频格式", details: nil))
        return
      }
      inputNode.removeTap(onBus: 0)
      inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak request] buffer, _ in
        request?.append(buffer)
      }
      engine.prepare()
      try engine.start()
      audioEngine = engine

      speechTask = recognizer.recognitionTask(with: request) { [weak self] speechRes, err in
        DispatchQueue.main.async {
          guard let self = self, self.voiceSessionSeq == seq else { return }
          if let res = speechRes {
            self.nativeChannel?.invokeMethod("onVoiceResult", arguments: [
              "text": res.bestTranscription.formattedString,
              "isFinal": res.isFinal,
            ])
            if res.isFinal {
              self.stopVoiceEngine(notifyFlutter: true)
            }
          } else if let err = err {
            let nsErr = err as NSError
            // 主动 cancel (code 216/203) 不弹错误提示
            if nsErr.code != 216 && nsErr.code != 203 {
              self.nativeChannel?.invokeMethod("onVoiceError", arguments: err.localizedDescription)
            }
            self.stopVoiceEngine(notifyFlutter: true)
          }
        }
      }
      result(true)
    } catch {
      stopVoiceEngine(notifyFlutter: false)
      result(FlutterError(code: "SPEECH_START_FAILED", message: "启动语音听写失败：\(error.localizedDescription)", details: nil))
    }
  }

  // MARK: - 端侧语音朗读（AVSpeechSynthesizer）

  private func ensureSpeechSynthesizer() -> AVSpeechSynthesizer {
    if let existing = speechSynthesizer {
      return existing
    }
    let synth = AVSpeechSynthesizer()
    synth.delegate = self
    speechSynthesizer = synth
    return synth
  }

  private func mapTtsRate(_ multiplier: Double) -> Float {
    let base = Double(AVSpeechUtteranceDefaultSpeechRate)
    let raw: Double
    if multiplier >= 1.0 {
      raw = base + (multiplier - 1.0) * 0.24
    } else {
      raw = base * max(0.5, multiplier)
    }
    return min(
      max(Float(raw), AVSpeechUtteranceMinimumSpeechRate),
      AVSpeechUtteranceMaximumSpeechRate
    )
  }

  private func resolveTtsVoice(for text: String) -> AVSpeechSynthesisVoice? {
    let hasHan = text.range(of: "\\p{Han}", options: .regularExpression) != nil
    if hasHan {
      return AVSpeechSynthesisVoice(language: "zh-CN")
        ?? AVSpeechSynthesisVoice(language: "zh-TW")
        ?? AVSpeechSynthesisVoice(language: nil)
    }
    return AVSpeechSynthesisVoice(language: "en-US")
      ?? AVSpeechSynthesisVoice(language: "zh-CN")
      ?? AVSpeechSynthesisVoice(language: nil)
  }

  private func emitTtsState(_ state: String) {
    let send: () -> Void = { [weak self] in
      self?.nativeChannel?.invokeMethod("onTtsStateChanged", arguments: ["state": state])
    }
    if Thread.isMainThread {
      send()
    } else {
      DispatchQueue.main.async(execute: send)
    }
  }

  private func speakTtsText(
    text: String,
    rateMultiplier: Double,
    result: @escaping FlutterResult
  ) {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      result(false)
      return
    }
    if audioEngine != nil || speechTask != nil {
      stopVoiceEngine(notifyFlutter: true)
    }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
    try? session.setActive(true, options: .notifyOthersOnDeactivation)

    let synth = ensureSpeechSynthesizer()
    let utterance = AVSpeechUtterance(string: trimmed)
    utterance.voice = resolveTtsVoice(for: trimmed)
    utterance.rate = mapTtsRate(rateMultiplier)
    activeTtsUtterance = utterance
    if synth.isSpeaking || synth.isPaused {
      _ = synth.stopSpeaking(at: .immediate)
    }
    synth.speak(utterance)
    result(true)
  }

  private func stopTtsSpeaking() {
    activeTtsUtterance = nil
    _ = speechSynthesizer?.stopSpeaking(at: .immediate)
    if audioEngine == nil {
      try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    emitTtsState("idle")
  }

  private func pauseOrResumeTtsSpeaking() {
    guard let synth = speechSynthesizer else { return }
    if synth.isPaused {
      _ = synth.continueSpeaking()
    } else if synth.isSpeaking {
      _ = synth.pauseSpeaking(at: .immediate)
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, utterance === self.activeTtsUtterance else { return }
      self.emitTtsState("speaking")
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, utterance === self.activeTtsUtterance else { return }
      self.emitTtsState("paused")
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, utterance === self.activeTtsUtterance else { return }
      self.emitTtsState("speaking")
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, utterance === self.activeTtsUtterance else { return }
      self.activeTtsUtterance = nil
      if self.audioEngine == nil {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      }
      self.emitTtsState("idle")
    }
  }

  func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self, utterance === self.activeTtsUtterance else { return }
      self.activeTtsUtterance = nil
      if self.audioEngine == nil {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
      }
      self.emitTtsState("idle")
    }
  }
}
