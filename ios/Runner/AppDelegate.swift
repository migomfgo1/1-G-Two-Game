import AppsFlyerLib
import FirebaseCore
import FirebaseMessaging
import Flutter
import UIKit
import UserNotifications

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, MessagingDelegate {
  static let pushInfoDidChange = Notification.Name("AppDelegate.pushInfoDidChange")
  private(set) var fcmToken: String?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    configureAppsFlyer()
    configurePushNotifications(application)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func configurePushNotifications(_ application: UIApplication) {
    FirebaseApp.configure()
    Messaging.messaging().delegate = self

    let center = UNUserNotificationCenter.current()
    center.delegate = self
    center.requestAuthorization(options: [.alert, .badge, .sound]) { _, error in
      if let error {
        NSLog("Notification authorization failed (code %ld)", (error as NSError).code)
      }
      DispatchQueue.main.async {
        NotificationCenter.default.post(name: AppDelegate.pushInfoDidChange, object: nil)
      }
    }
    application.registerForRemoteNotifications()
  }

  override func application(
    _ application: UIApplication,
    didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data
  ) {
    Messaging.messaging().apnsToken = deviceToken
    super.application(application, didRegisterForRemoteNotificationsWithDeviceToken: deviceToken)
  }

  override func application(
    _ application: UIApplication,
    didFailToRegisterForRemoteNotificationsWithError error: Error
  ) {
    NSLog("APNs registration failed (code %ld)", (error as NSError).code)
    super.application(application, didFailToRegisterForRemoteNotificationsWithError: error)
  }

  // FCM token mode delivers both the initial token and subsequent rotations here.
  func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
    guard self.fcmToken != fcmToken else { return }
    self.fcmToken = fcmToken
    NotificationCenter.default.post(name: Self.pushInfoDidChange, object: nil)
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    completionHandler([.banner, .list, .badge, .sound])
  }

  override func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    completionHandler()
  }

  private func configureAppsFlyer() {
    guard let devKey = Bundle.main.object(forInfoDictionaryKey: "AppsFlyerDevKey") as? String,
          !devKey.isEmpty else { return }

    let sdk = AppsFlyerLib.shared()
    sdk.initialize(devKey: devKey, appId: "6848734690")
    sdk.disableAdvertisingIdentifier = true
    // SDK 7 signals readiness once per foreground cycle. No ATT wait or timer.
    sdk.registerSessionReadyListener {
      AppsFlyerLib.shared().start()
    }
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "WwvvWebView") {
      registrar.register(BrowserWebViewFactory(messenger: registrar.messenger()), withId: "wwvv/webview")
    }
  }
}
