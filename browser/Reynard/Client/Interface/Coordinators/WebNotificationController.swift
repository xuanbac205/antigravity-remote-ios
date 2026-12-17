//
//  WebNotificationController.swift
//  Reynard
//
//  Created by Minh Ton on 6/12/26.
//

import GeckoView
import UserNotifications

final class WebNotificationController: NSObject, GeckoWebNotificationDelegate, UNUserNotificationCenterDelegate {
    static let shared = WebNotificationController()
    
    private let notificationCenter = UNUserNotificationCenter.current()
    private var notifications: [String: WebNotification] = [:]
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined
    private(set) var lastWebNotificationAt: Date = .distantPast
    
    // MARK: - Lifecycle
    
    func start() {
        notificationCenter.delegate = self
        GeckoRuntime.webNotificationController.delegate = self
        refreshAuthorizationStatus()
    }
    
    private func refreshAuthorizationStatus() {
        notificationCenter.getNotificationSettings { settings in
            DispatchQueue.main.async {
                self.authorizationStatus = settings.authorizationStatus
            }
        }
    }
    
    func requestAuthorizationIfNeeded(completion: ((Bool) -> Void)? = nil) {
        notificationCenter.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            self.refreshAuthorizationStatus()
            DispatchQueue.main.async {
                completion?(granted)
            }
        }
    }
    
    func postLocalNotification(
        title: String,
        subtitle: String? = nil,
        body: String,
        delaySeconds: TimeInterval = 0,
        identifier: String = "antigravity.local.\(UUID().uuidString)",
        userInfo: [AnyHashable: Any] = [:],
        completion: ((Bool) -> Void)? = nil
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle, !subtitle.isEmpty {
            content.subtitle = subtitle
        }
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        
        let trigger: UNNotificationTrigger? = delaySeconds > 0
            ? UNTimeIntervalNotificationTrigger(timeInterval: delaySeconds, repeats: false)
            : nil
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)
        
        requestAuthorizationIfNeeded { granted in
            guard granted else {
                completion?(false)
                return
            }
            
            self.notificationCenter.add(request) { error in
                DispatchQueue.main.async {
                    completion?(error == nil)
                }
            }
        }
    }
    
    // MARK: - GeckoWebNotificationDelegate
    
    func showNotification(_ notification: WebNotification) {
        lastWebNotificationAt = Date()
        
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.subtitle = notification.source
        content.body = notification.text
        content.sound = notification.silent ? nil : .default
        if let host = URL(string: notification.source)?.host,
           host.contains("antigravity.google.com") {
            content.userInfo = ["antigravitySessionURL": notification.source]
        }
        let request = UNNotificationRequest(identifier: notification.tag, content: content, trigger: nil)
        
        notificationCenter.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            self.refreshAuthorizationStatus()
            
            guard granted else {
                DispatchQueue.main.async {
                    notification.dismiss()
                }
                return
            }
            
            self.notificationCenter.add(request) { error in
                DispatchQueue.main.async {
                    guard error == nil else {
                        notification.dismiss()
                        return
                    }
                    
                    self.notifications[notification.tag] = notification
                    notification.show()
                }
            }
        }
    }
    
    func closeNotification(withTag tag: String) {
        notifications.removeValue(forKey: tag)
        notificationCenter.removeDeliveredNotifications(withIdentifiers: [tag])
    }
    
    // MARK: - UNUserNotificationCenterDelegate
    
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        if #available(iOS 14.0, *) {
            completionHandler([.banner, .list, .sound])
        } else {
            completionHandler([.alert, .sound])
        }
    }
    
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let tag = response.notification.request.identifier
        let targetURLString = response.notification.request.content.userInfo["antigravitySessionURL"] as? String
        DispatchQueue.main.async {
            self.notifications.removeValue(forKey: tag)?.click()
            if let targetURLString, !targetURLString.isEmpty {
                NotificationCenter.default.post(
                    name: AntigravityRemoteConfig.focusSessionURLNotification,
                    object: nil,
                    userInfo: ["url": targetURLString]
                )
            }
            completionHandler()
        }
    }
}
