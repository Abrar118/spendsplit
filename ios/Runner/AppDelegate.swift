import AuthenticationServices
import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    excludeSensitiveContainersFromBackup()
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    Self.registerTextChannel(engineBridge.applicationRegistrar.messenger())
    SiriBridge.shared.attachApp(engineBridge.applicationRegistrar.messenger())

    // Google sign-in for Gmail import: shows Google's page in the system
    // sheet and returns the address it redirects to, nil if closed.
    FlutterMethodChannel(
      name: "spendsplit/oauth",
      binaryMessenger: engineBridge.applicationRegistrar.messenger()
    ).setMethodCallHandler { [weak self] call, result in
      guard call.method == "signIn",
        let arguments = call.arguments as? [String: String],
        let address = arguments["url"], let url = URL(string: address),
        url.scheme == "https", let scheme = arguments["scheme"],
        let self
      else {
        result(FlutterMethodNotImplemented)
        return
      }
      self.signIn(url: url, scheme: scheme, result: result)
    }
  }

  private var signInSession: ASWebAuthenticationSession?
  private let signInAnchor = SignInAnchor()

  private func signIn(url: URL, scheme: String, result: @escaping FlutterResult) {
    signInSession?.cancel()
    let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) {
      [weak self] callback, _ in
      self?.signInSession = nil
      result(callback?.absoluteString)
    }
    session.presentationContextProvider = signInAnchor
    signInSession = session
    if !session.start() {
      signInSession = nil
      result(nil)
    }
  }

  /// SMS Inbox files from Shortcuts are often rich text (RTFD); returns their
  /// plain text (see readInboxText in Dart). Also used by the windowless
  /// engine Siri starts.
  static func registerTextChannel(_ messenger: FlutterBinaryMessenger) {
    FlutterMethodChannel(name: "spendsplit/text", binaryMessenger: messenger)
      .setMethodCallHandler { call, result in
        guard call.method == "plainText", let path = call.arguments as? String else {
          result(FlutterMethodNotImplemented)
          return
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        guard url.deletingLastPathComponent() == Self.smsInbox,
          let data = try? Data(contentsOf: url)
        else {
          result(nil)
          return
        }
        result(Self.plainText(data))
      }
  }

  private static let smsInbox = FileManager.default
    .urls(for: .documentDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SMS Inbox", isDirectory: true)
    .standardizedFileURL

  /// Explicit types only: auto-detect would also accept HTML, which imports
  /// through WebKit and can fetch remote resources. Anything else is read as
  /// UTF-8 and left to the parser to reject.
  private static func plainText(_ data: Data) -> String? {
    for type in [NSAttributedString.DocumentType.rtfd, .rtf] {
      if let text = try? NSAttributedString(
        data: data, options: [.documentType: type], documentAttributes: nil
      ).string {
        return text
      }
    }
    return String(data: data, encoding: .utf8)
  }

  private func excludeSensitiveContainersFromBackup() {
    let fileManager = FileManager.default
    let appGroupId = "group.com.abrar.spendsplit"

    do {
      if let applicationSupport = fileManager.urls(
        for: .applicationSupportDirectory,
        in: .userDomainMask
      ).first {
        if !fileManager.fileExists(atPath: applicationSupport.path) {
          try fileManager.createDirectory(
            at: applicationSupport,
            withIntermediateDirectories: true,
            attributes: nil
          )
        }
        try markExcludedFromBackup(applicationSupport)
      }

      if let libraryDirectory = fileManager.urls(
        for: .libraryDirectory,
        in: .userDomainMask
      ).first {
        let preferencesDirectory = libraryDirectory.appendingPathComponent(
          "Preferences",
          isDirectory: true
        )
        if fileManager.fileExists(atPath: preferencesDirectory.path) {
          try markExcludedFromBackup(preferencesDirectory)
        }
      }

      if let appGroupContainer = fileManager.containerURL(
        forSecurityApplicationGroupIdentifier: appGroupId
      ) {
        try markExcludedFromBackup(appGroupContainer)
      }
    } catch {
      NSLog("SpendSplit backup exclusion failed: %@", error.localizedDescription)
    }
  }

  private func markExcludedFromBackup(_ url: URL) throws {
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    var mutableUrl = url
    try mutableUrl.setResourceValues(values)
  }
}

private final class SignInAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
  func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
    UIApplication.shared.connectedScenes
      .compactMap { $0 as? UIWindowScene }
      .flatMap(\.windows)
      .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
  }
}
