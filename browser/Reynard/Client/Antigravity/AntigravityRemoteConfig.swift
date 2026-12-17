//
//  AntigravityRemoteConfig.swift
//  Antigravity Remote
//

import CoreGraphics
import Foundation

enum AntigravityRemoteConfig {
    static let homeURL = "https://antigravity.google.com/"
    static let modeDidChangeNotification = Notification.Name("AntigravityRemote.ModeDidChange")
    static let keepAliveDidChangeNotification = Notification.Name("AntigravityRemote.KeepAliveDidChange")
    static let focusSessionURLNotification = Notification.Name("AntigravityRemote.FocusSessionURL")
    
    private enum DefaultsKey {
        static let immersedAppMode = "antigravity.remote.immersedAppMode"
        static let backgroundKeepAliveEnabled = "antigravity.remote.backgroundKeepAlive"
        static let floatingButtonYRatio = "antigravity.remote.floatingButtonYRatio"
        static let floatingButtonOnRight = "antigravity.remote.floatingButtonOnRight"
    }
    
    static var isImmersedAppMode: Bool {
        get {
            guard UserDefaults.standard.object(forKey: DefaultsKey.immersedAppMode) != nil else {
                return true
            }
            return UserDefaults.standard.bool(forKey: DefaultsKey.immersedAppMode)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.immersedAppMode)
            NotificationCenter.default.post(name: modeDidChangeNotification, object: nil)
        }
    }
    
    static var isBackgroundKeepAliveEnabled: Bool {
        get {
            guard UserDefaults.standard.object(forKey: DefaultsKey.backgroundKeepAliveEnabled) != nil else {
                return true
            }
            return UserDefaults.standard.bool(forKey: DefaultsKey.backgroundKeepAliveEnabled)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.backgroundKeepAliveEnabled)
            NotificationCenter.default.post(name: keepAliveDidChangeNotification, object: nil)
        }
    }
    
    static var floatingButtonYRatio: CGFloat {
        get {
            guard let number = UserDefaults.standard.object(forKey: DefaultsKey.floatingButtonYRatio) as? NSNumber else {
                return 0.78
            }
            return min(max(CGFloat(number.doubleValue), 0.08), 0.92)
        }
        set {
            let clamped = min(max(newValue, 0.08), 0.92)
            UserDefaults.standard.set(Double(clamped), forKey: DefaultsKey.floatingButtonYRatio)
        }
    }
    
    static var floatingButtonOnRight: Bool {
        get {
            guard UserDefaults.standard.object(forKey: DefaultsKey.floatingButtonOnRight) != nil else {
                return true
            }
            return UserDefaults.standard.bool(forKey: DefaultsKey.floatingButtonOnRight)
        }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.floatingButtonOnRight)
        }
    }
    
    static func normalizedURLString(from rawInput: String) -> String? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        
        if trimmed.hasPrefix("/r/") {
            return "https://antigravity.google.com\(trimmed)"
        }
        
        if trimmed.hasPrefix("r/") {
            return "https://antigravity.google.com/\(trimmed)"
        }
        
        if trimmed.lowercased().hasPrefix("antigravity-remote://r/") {
            let suffix = String(trimmed.dropFirst("antigravity-remote://r".count))
            return "https://antigravity.google.com/r\(suffix)"
        }
        
        if let url = URL(string: trimmed),
           let scheme = url.scheme?.lowercased(),
           !scheme.isEmpty {
            return trimmed
        }
        
        let lowered = trimmed.lowercased()
        if lowered.hasPrefix("localhost") || lowered.hasPrefix("127.0.0.1") {
            return "http://\(trimmed)"
        }
        
        if !trimmed.contains(" "), trimmed.contains(".") {
            return "https://\(trimmed)"
        }
        
        return trimmed
    }
}
