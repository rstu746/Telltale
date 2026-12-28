import Flutter
import Speech
import StoreKit
import UIKit
import UniformTypeIdentifiers
import UserNotifications

/// Uses the scene life cycle (FlutterSceneDelegate in Info.plist): iOS 27
/// doesn't launch apps built with its SDK without it. Plugins are
/// registered once the implicit engine exists.
@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// Kept while the folder picker is open (its delegate is weak).
  private var folderPickerDelegate: FolderPickerDelegate?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // Lets reminders show and be tapped (flutter_local_notifications).
    UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    registerBackupExclusion(engineBridge.pluginRegistry)
    registerBackupFolder(engineBridge.pluginRegistry)
    registerSpeechCheck(engineBridge.pluginRegistry)
    registerTestBuildCheck(engineBridge.pluginRegistry)
  }

  /// Whether this copy came from TestFlight or Xcode, not the App Store:
  /// only then the Plus page offers testers a switch to turn Plus on.
  /// Apple signs the app transaction with the environment it was installed
  /// from; on iOS 15, or when that is not available, the receipt's name
  /// tells TestFlight ("sandboxReceipt") apart from the App Store.
  private func registerTestBuildCheck(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "HealthLogTestBuild") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "healthlog/test_build",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "isTestBuild" else {
        result(FlutterMethodNotImplemented)
        return
      }
      if #available(iOS 16.0, *) {
        Task {
          var test = AppDelegate.sandboxReceipt()
          if case .verified(let transaction)? = try? await AppTransaction.shared {
            test = transaction.environment != .production
          }
          let answer = test
          await MainActor.run { result(answer) }
        }
      } else {
        result(AppDelegate.sandboxReceipt())
      }
    }
  }

  private static func sandboxReceipt() -> Bool {
    Bundle.main.appStoreReceiptURL?.lastPathComponent == "sandboxReceipt"
  }

  /// Whether this iPhone can recognise speech in a language by itself.
  /// The app offers the microphone only then: audio is never sent to a
  /// server for recognition.
  private func registerSpeechCheck(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "HealthLogSpeechCheck") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "healthlog/speech",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "onDeviceSupported", let id = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      let recognizer = SFSpeechRecognizer(locale: Locale(identifier: id))
      result(recognizer?.supportsOnDeviceRecognition ?? false)
    }
  }

  /// Keeps data imported from Apple Health out of iCloud backups (App
  /// Review guideline 5.1.3): Dart asks for the folder to be excluded.
  private func registerBackupExclusion(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "HealthLogBackupExclusion") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "healthlog/backup_exclusion",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { call, result in
      guard call.method == "exclude", let path = call.arguments as? String else {
        result(FlutterMethodNotImplemented)
        return
      }
      var url = URL(fileURLWithPath: path, isDirectory: true)
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      do {
        try url.setResourceValues(values)
        result(true)
      } catch {
        result(FlutterError(code: "exclude_failed", message: error.localizedDescription, details: nil))
      }
    }
  }

  /// Automatic backup: the user picks a folder once (iCloud Drive, Google
  /// Drive or any other place in Files) and the app keeps a security-scoped
  /// bookmark to write its encrypted copies there.
  private func registerBackupFolder(_ registry: FlutterPluginRegistry) {
    guard let registrar = registry.registrar(forPlugin: "HealthLogBackupFolder") else {
      return
    }
    let channel = FlutterMethodChannel(
      name: "healthlog/backup_folder",
      binaryMessenger: registrar.messenger()
    )
    channel.setMethodCallHandler { [weak self] call, result in
      if call.method == "pickFolder" {
        self?.pickFolder(result)
        return
      }
      guard ["listFiles", "writeFile", "deleteFile"].contains(call.method) else {
        result(FlutterMethodNotImplemented)
        return
      }
      guard let args = call.arguments as? [String: Any],
        let folder = args["folder"] as? String
      else {
        result(FlutterError(code: "bad_args", message: nil, details: nil))
        return
      }
      // iCloud Drive may have to download or upload: off the main thread.
      DispatchQueue.global(qos: .utility).async {
        let answer: Any?
        do {
          answer = try BackupFolderAccess.run(call.method, folder: folder, args: args)
        } catch let error as BackupFolderError {
          answer = FlutterError(code: error.code, message: nil, details: nil)
        } catch {
          answer = FlutterError(
            code: "write_failed", message: error.localizedDescription, details: nil)
        }
        DispatchQueue.main.async { result(answer) }
      }
    }
  }

  private func pickFolder(_ result: @escaping FlutterResult) {
    guard folderPickerDelegate == nil else {
      result(FlutterError(code: "busy", message: nil, details: nil))
      return
    }
    guard let presenter = AppDelegate.topViewController() else {
      result(FlutterError(code: "unavailable", message: nil, details: nil))
      return
    }
    // The app targets iOS 15, so the iOS 14 folder picker is always there.
    let picker = UIDocumentPickerViewController(forOpeningContentTypes: [UTType.folder])
    let delegate = FolderPickerDelegate { [weak self] url in
      self?.folderPickerDelegate = nil
      guard let url = url else {
        result(nil)
        return
      }
      let access = url.startAccessingSecurityScopedResource()
      defer { if access { url.stopAccessingSecurityScopedResource() } }
      do {
        let bookmark = try url.bookmarkData(
          options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        result(["id": bookmark.base64EncodedString(), "name": url.lastPathComponent])
      } catch {
        result(FlutterError(code: "access_lost", message: error.localizedDescription, details: nil))
      }
    }
    folderPickerDelegate = delegate
    picker.delegate = delegate
    picker.allowsMultipleSelection = false
    presenter.present(picker, animated: true)
  }

  private static func topViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let windows = scenes.flatMap { $0.windows }
    var top = (windows.first { $0.isKeyWindow } ?? windows.first)?.rootViewController
    while let presented = top?.presentedViewController {
      top = presented
    }
    return top
  }
}

final class FolderPickerDelegate: NSObject, UIDocumentPickerDelegate {
  private let done: (URL?) -> Void

  init(done: @escaping (URL?) -> Void) {
    self.done = done
  }

  func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
    done(urls.first)
  }

  func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
    done(nil)
  }
}

struct BackupFolderError: Error {
  let code: String
}

/// Lists, writes and deletes files in the folder a bookmark points to.
enum BackupFolderAccess {
  static func run(_ method: String, folder: String, args: [String: Any]) throws -> Any? {
    guard let bookmark = Data(base64Encoded: folder) else {
      throw BackupFolderError(code: "access_lost")
    }
    // Only plain file names inside the chosen folder.
    if let name = args["name"] as? String,
      name.isEmpty || name.contains("/") || name == "." || name == ".."
    {
      throw BackupFolderError(code: "bad_args")
    }
    var stale = false
    let url: URL
    do {
      url = try URL(
        resolvingBookmarkData: bookmark, options: [], relativeTo: nil,
        bookmarkDataIsStale: &stale)
    } catch {
      throw BackupFolderError(code: "access_lost")
    }
    let access = url.startAccessingSecurityScopedResource()
    defer { if access { url.stopAccessingSecurityScopedResource() } }

    let coordinator = NSFileCoordinator()
    var coordinationError: NSError?
    var failure: Error?
    var answer: Any?
    switch method {
    case "listFiles":
      coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { dir in
        do {
          // Files not downloaded from iCloud show as ".name.icloud".
          answer = try FileManager.default.contentsOfDirectory(atPath: dir.path).map {
            name -> String in
            guard name.hasPrefix("."), name.hasSuffix(".icloud") else { return name }
            return String(name.dropFirst().dropLast(".icloud".count))
          }
        } catch {
          failure = error
        }
      }
    case "writeFile":
      guard let name = args["name"] as? String,
        let bytes = args["bytes"] as? FlutterStandardTypedData
      else {
        throw BackupFolderError(code: "bad_args")
      }
      let file = url.appendingPathComponent(name)
      coordinator.coordinate(
        writingItemAt: file, options: .forReplacing, error: &coordinationError
      ) { target in
        do {
          try bytes.data.write(to: target, options: .atomic)
        } catch {
          failure = error
        }
      }
    case "deleteFile":
      guard let name = args["name"] as? String else {
        throw BackupFolderError(code: "bad_args")
      }
      var file = url.appendingPathComponent(name)
      if !FileManager.default.fileExists(atPath: file.path) {
        file = url.appendingPathComponent(".\(name).icloud")
      }
      coordinator.coordinate(
        writingItemAt: file, options: .forDeleting, error: &coordinationError
      ) { target in
        do {
          try FileManager.default.removeItem(at: target)
        } catch {
          failure = error
        }
      }
    default:
      throw BackupFolderError(code: "bad_args")
    }
    if let error = coordinationError ?? failure {
      let ns = error as NSError
      let noAccess: Set<Int> = [
        NSFileReadNoPermissionError, NSFileWriteNoPermissionError,
        NSFileReadNoSuchFileError, NSFileNoSuchFileError,
      ]
      if ns.domain == NSCocoaErrorDomain && noAccess.contains(ns.code) {
        throw BackupFolderError(code: "access_lost")
      }
      throw BackupFolderError(code: "write_failed")
    }
    return answer
  }
}
