//
//  AntigravityBackgroundNotifier.swift
//  Antigravity Remote
//
//  Created for background keep-alive and task completion notifications on iOS.
//

import AVFoundation
import GeckoView
import UIKit

final class AntigravityBackgroundNotifier: NSObject, AddonMessageDelegate {
    static let shared = AntigravityBackgroundNotifier()
    
    private static let extensionID = "antigravity-monitor@antigravity.remote"
    private static let extensionLocation = "resource://app/extensions/antigravitymonitor/"
    private static let nativeAppName = "antigravityMonitor"
    private static let maxContinuousBackgroundDuration: TimeInterval = 2 * 60 * 60
    private static let notificationDeduplicationWindow: TimeInterval = 4.5
    
    var selectedSessionProvider: (() -> GeckoSession?)?
    
    private(set) var isMonitorConnected = false
    private(set) var extensionStatusText = "Đang khởi tạo..."
    
    private var isRuntimeConfigured = false
    private var isExtensionInstalled = false
    private var observers: [NSObjectProtocol] = []
    private var audioPlayer: AVAudioPlayer?
    private var isKeepAliveActive = false
    private var backgroundGuardTask: UIBackgroundTaskIdentifier = .invalid
    private var maxDurationWorkItem: DispatchWorkItem?
    private var lastFallbackNotificationAt: Date = .distantPast
    
    private lazy var silentWAVData: Data = Self.makeSilentWAVData()
    
    private override init() {
        super.init()
    }
    
    // MARK: - Runtime Setup
    
    func configureRuntimeSupport() {
        pregrantAntigravityNotificationPermission()
        syncGeckoPreferences()
        
        guard !isRuntimeConfigured else {
            return
        }
        isRuntimeConfigured = true
        
        installObservers()
        
        if AntigravityRemoteConfig.isBackgroundKeepAliveEnabled {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                WebNotificationController.shared.requestAuthorizationIfNeeded()
            }
        }
    }
    
    func syncGeckoPreferences() {
        GeckoRuntime.setDefaultPrefs([
            "dom.webnotifications.enabled": true,
            "dom.webnotifications.serviceworker.enabled": true,
            "dom.push.enabled": true,
            "dom.push.connection.enabled": true,
            "dom.suspend_inactive.enabled": !AntigravityRemoteConfig.isBackgroundKeepAliveEnabled,
        ])
    }
    
    func ensureBuiltInExtensionInstalled() async {
        guard !isExtensionInstalled else {
            return
        }
        do {
            _ = try await AddonRuntime.shared.ensureBuiltIn(
                location: Self.extensionLocation,
                id: Self.extensionID
            )
            isExtensionInstalled = true
            if !isMonitorConnected {
                extensionStatusText = "Extension sẵn sàng"
            }
            NotificationCenter.default.post(name: AntigravityRemoteConfig.keepAliveDidChangeNotification, object: nil)
        } catch {
            extensionStatusText = "Lỗi cài extension: \(String("\(error)".prefix(48)))"
            NotificationCenter.default.post(name: AntigravityRemoteConfig.keepAliveDidChangeNotification, object: nil)
            NSLog("Failed to install Antigravity monitor extension: %@", "\(error)")
        }
    }
    
    func registerMessageHandlers(for session: GeckoSession) {
        session.setAddonMessageDelegate(
            self,
            extensionID: Self.extensionID,
            nativeApp: Self.nativeAppName
        )
    }
    
    private func pregrantAntigravityNotificationPermission() {
        SitePermissionStore.shared.ensureDefaultAllowed(.notification, host: "antigravity.google.com")
        PermissionDelegate.setPermission(
            uri: "https://antigravity.google.com",
            permissionKey: SitePermission.notification.rawValue,
            rawValue: ContentPermission.Value.allow.rawValue,
            privateMode: false
        )
    }
    
    private func installObservers() {
        let center = NotificationCenter.default
        
        observers.append(
            center.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.startBackgroundAudioKeepAliveIfNeeded()
            }
        )
        
        observers.append(
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.stopBackgroundAudioKeepAlive(deactivateAudioSession: true)
            }
        )
        
        observers.append(
            center.addObserver(
                forName: AVAudioSession.interruptionNotification,
                object: AVAudioSession.sharedInstance(),
                queue: .main
            ) { [weak self] notification in
                self?.handleAudioInterruption(notification)
            }
        )
        
        observers.append(
            center.addObserver(
                forName: AVAudioSession.mediaServicesWereResetNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.isKeepAliveActive = false
                self.maxDurationWorkItem?.cancel()
                self.maxDurationWorkItem = nil
                self.audioPlayer = nil
                if UIApplication.shared.applicationState == .background {
                    self.startBackgroundAudioKeepAliveIfNeeded()
                }
            }
        )
        
        observers.append(
            center.addObserver(
                forName: AntigravityRemoteConfig.keepAliveDidChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                guard let self else { return }
                self.syncGeckoPreferences()
                if AntigravityRemoteConfig.isBackgroundKeepAliveEnabled {
                    WebNotificationController.shared.requestAuthorizationIfNeeded()
                    if UIApplication.shared.applicationState == .background {
                        self.startBackgroundAudioKeepAliveIfNeeded()
                    }
                } else {
                    self.stopBackgroundAudioKeepAlive(deactivateAudioSession: true)
                }
            }
        )
    }
    
    // MARK: - Silent Mixable Audio Keep-Alive
    
    func startBackgroundAudioKeepAliveIfNeeded() {
        guard AntigravityRemoteConfig.isBackgroundKeepAliveEnabled else {
            stopBackgroundAudioKeepAlive(deactivateAudioSession: false)
            return
        }
        
        if backgroundGuardTask == .invalid {
            backgroundGuardTask = UIApplication.shared.beginBackgroundTask(
                withName: "Antigravity Keep-Alive Transition"
            ) { [weak self] in
                self?.endBackgroundGuardTask()
            }
        }
        
        defer {
            endBackgroundGuardTask()
        }
        
        do {
            let session = AVAudioSession.sharedInstance()
            if !(session.category == .playAndRecord && !session.currentRoute.inputs.isEmpty) {
                try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            }
            try session.setActive(true)
            
            if audioPlayer == nil {
                let player = try AVAudioPlayer(data: silentWAVData, fileTypeHint: AVFileType.wav.rawValue)
                player.numberOfLoops = -1
                player.volume = 0.0
                player.prepareToPlay()
                audioPlayer = player
            }
            
            let isPlaying: Bool
            if let player = audioPlayer {
                isPlaying = player.isPlaying || player.play()
            } else {
                isPlaying = false
            }
            
            isKeepAliveActive = isPlaying
            if isPlaying {
                scheduleMaxDurationSafetyStop()
            } else {
                maxDurationWorkItem?.cancel()
                maxDurationWorkItem = nil
            }
        } catch {
            isKeepAliveActive = false
            maxDurationWorkItem?.cancel()
            maxDurationWorkItem = nil
            NSLog("Failed to start background keep-alive audio session: %@", "\(error)")
        }
    }
    
    func stopBackgroundAudioKeepAlive(deactivateAudioSession: Bool) {
        let wasKeepAliveActive = isKeepAliveActive
        isKeepAliveActive = false
        
        maxDurationWorkItem?.cancel()
        maxDurationWorkItem = nil
        
        audioPlayer?.stop()
        endBackgroundGuardTask()
        
        let session = AVAudioSession.sharedInstance()
        if deactivateAudioSession,
           wasKeepAliveActive,
           session.currentRoute.inputs.isEmpty,
           SystemMediaSession.shared.selectedSnapshot?.playbackState != .playing {
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        }
    }
    
    private func scheduleMaxDurationSafetyStop() {
        maxDurationWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.stopBackgroundAudioKeepAlive(deactivateAudioSession: true)
        }
        maxDurationWorkItem = workItem
        DispatchQueue.main.asyncAfter(
            deadline: .now() + Self.maxContinuousBackgroundDuration,
            execute: workItem
        )
    }
    
    private func endBackgroundGuardTask() {
        guard backgroundGuardTask != .invalid else {
            return
        }
        UIApplication.shared.endBackgroundTask(backgroundGuardTask)
        backgroundGuardTask = .invalid
    }
    
    private func handleAudioInterruption(_ notification: Notification) {
        guard let typeValue = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        
        switch type {
        case .began:
            isKeepAliveActive = false
            maxDurationWorkItem?.cancel()
            maxDurationWorkItem = nil
        case .ended:
            let session = AVAudioSession.sharedInstance()
            if AntigravityRemoteConfig.isBackgroundKeepAliveEnabled,
               UIApplication.shared.applicationState == .background,
               !(session.category == .playAndRecord && !session.currentRoute.inputs.isEmpty) {
                startBackgroundAudioKeepAliveIfNeeded()
            }
        @unknown default:
            break
        }
    }
    
    // MARK: - AddonMessageDelegate
    
    @MainActor
    func addonMessage(
        _ message: Any,
        nativeApp: String,
        sender: AddonMessageSender
    ) async throws -> Any? {
        guard nativeApp == Self.nativeAppName,
              sender.extensionID == Self.extensionID,
              sender.isTopLevel else {
            return nil
        }
        
        let payload: [String: Any]
        if let dict = message as? [String: Any] {
            payload = dict
        } else if let rawDict = message as? [AnyHashable: Any] {
            var converted: [String: Any] = [:]
            for (key, value) in rawDict {
                if let keyString = key as? String {
                    converted[keyString] = value
                }
            }
            payload = converted
        } else {
            return nil
        }
        
        let eventName = payload["event"] as? String
        if eventName == "monitorReady" {
            if !isMonitorConnected {
                isMonitorConnected = true
                extensionStatusText = "Đã kết nối Antigravity ✓"
                NotificationCenter.default.post(name: AntigravityRemoteConfig.keepAliveDidChangeNotification, object: nil)
            }
            return ["ok": true]
        }
        
        guard eventName == "turnFinished" else {
            return ["ignored": true]
        }
        
        if !isMonitorConnected {
            isMonitorConnected = true
            extensionStatusText = "Đã kết nối Antigravity ✓"
            NotificationCenter.default.post(name: AntigravityRemoteConfig.keepAliveDidChangeNotification, object: nil)
        }
        
        guard AntigravityRemoteConfig.isBackgroundKeepAliveEnabled else {
            return ["ignored": "disabled"]
        }
        
        let now = Date()
        if now.timeIntervalSince(WebNotificationController.shared.lastWebNotificationAt) < Self.notificationDeduplicationWindow ||
           now.timeIntervalSince(lastFallbackNotificationAt) < Self.notificationDeduplicationWindow {
            return ["deduplicated": true]
        }
        
        lastFallbackNotificationAt = now
        
        let kind = (payload["kind"] as? String) ?? "completed"
        let rawTitle = (payload["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? "Antigravity Remote" : rawTitle
        let body = kind == "needs_input"
            ? "Agent đang chờ bạn duyệt quyền hoặc phản hồi."
            : "Agent đã hoàn thành task!"
        let urlString = (payload["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        
        var userInfo: [AnyHashable: Any] = [:]
        if let urlString, !urlString.isEmpty {
            userInfo["antigravitySessionURL"] = urlString
        }
        
        WebNotificationController.shared.postLocalNotification(
            title: title,
            subtitle: "antigravity.google.com",
            body: body,
            userInfo: userInfo
        )
        
        return ["ok": true]
    }
    
    // MARK: - Self-Test
    
    func sendTestNotification(completion: ((Bool) -> Void)? = nil) {
        WebNotificationController.shared.postLocalNotification(
            title: "Antigravity Remote",
            subtitle: "Kiểm tra chạy nền",
            body: "Thông báo chạy nền hoạt động tốt! Khi Agent xong task sẽ báo như thế này.",
            delaySeconds: 3,
            identifier: "antigravity.test.\(UUID().uuidString)",
            completion: completion
        )
    }
    
    // MARK: - PCM Silent WAV Generator
    
    private static func makeSilentWAVData() -> Data {
        let sampleRate: UInt32 = 8000
        let channels: UInt16 = 1
        let bitsPerSample: UInt16 = 16
        let sampleCount: UInt32 = sampleRate // 1 second
        let pcmByteCount: UInt32 = sampleCount * UInt32(channels) * UInt32(bitsPerSample / 8)
        let riffChunkSize: UInt32 = 36 + pcmByteCount
        let byteRate: UInt32 = sampleRate * UInt32(channels) * UInt32(bitsPerSample / 8)
        let blockAlign: UInt16 = channels * (bitsPerSample / 8)
        
        var data = Data(capacity: Int(44 + pcmByteCount))
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46]) // "RIFF"
        appendLittleEndian(riffChunkSize, to: &data)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45]) // "WAVE"
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20]) // "fmt "
        appendLittleEndian(UInt32(16), to: &data)          // PCM subchunk size
        appendLittleEndian(UInt16(1), to: &data)           // PCM format
        appendLittleEndian(channels, to: &data)
        appendLittleEndian(sampleRate, to: &data)
        appendLittleEndian(byteRate, to: &data)
        appendLittleEndian(blockAlign, to: &data)
        appendLittleEndian(bitsPerSample, to: &data)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61]) // "data"
        appendLittleEndian(pcmByteCount, to: &data)
        data.append(Data(count: Int(pcmByteCount)))
        return data
    }
    
    private static func appendLittleEndian<T: FixedWidthInteger>(_ value: T, to data: inout Data) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { bytes in
            data.append(contentsOf: bytes)
        }
    }
}
