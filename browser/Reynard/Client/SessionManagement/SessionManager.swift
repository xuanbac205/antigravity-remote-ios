//
//  SessionManager.swift
//  Reynard
//
//  Created by Minh Ton on 18/6/26.
//

import Foundation
import GeckoView
import UIKit

final class SessionManager {
    struct SessionHandoff {
        let pageBackgroundColor: UIColor?
        let websiteModeOverrides: [String: Bool]?
    }
    
    private let sessionSettings: SessionSettingsManager
    private let tabStore: TabManagementStore
    private let permissionStore: SitePermissionStore
    let universalLinkManager = UniversalLinkManager()
    let trackingProtection: TrackingProtectionManager
    
    private var allOpenSessions: [ObjectIdentifier: GeckoSession] = [:]
    private var sessionsRequestedActive: [ObjectIdentifier: GeckoSession] = [:]
    private var formDataPriorityTasks: [ObjectIdentifier: Task<Void, Never>] = [:]
    private var pageBackgroundColors: [ObjectIdentifier: UIColor] = [:]
    private var isApplicationForeground = true
    private(set) var isApplicationActive = true
    private var sessionStateBackgroundTask = UIBackgroundTaskIdentifier.invalid
    private var keepAliveObserver: NSObjectProtocol?
    
    var isForeground: Bool {
        return isApplicationForeground
    }
    
    init(
        sessionSettings: SessionSettingsManager = SessionSettingsManager(),
        tabStore: TabManagementStore = .shared,
        permissionStore: SitePermissionStore = .shared,
        trackingProtection: TrackingProtectionManager = TrackingProtectionManager()
    ) {
        self.sessionSettings = sessionSettings
        self.tabStore = tabStore
        self.permissionStore = permissionStore
        self.trackingProtection = trackingProtection
        
        keepAliveObserver = NotificationCenter.default.addObserver(
            forName: AntigravityRemoteConfig.keepAliveDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshBackgroundSessionStates()
        }
    }
    
    deinit {
        if let keepAliveObserver {
            NotificationCenter.default.removeObserver(keepAliveObserver)
        }
    }
    
    // MARK: - Session Creation
    
    func createSession(
        url: String?,
        tabID: UUID?,
        isPrivate: Bool,
        isAddonPopup: Bool = false,
        opening: SessionOpening,
        delegates: SessionDelegates
    ) -> GeckoSession {
        let session = GeckoSession(
            settings: sessionSettings.settings(for: url, tabID: tabID),
            isPrivateMode: isPrivate,
            isAddonPopup: isAddonPopup
        )
        bindDelegates(to: session, delegates: delegates)
        
        if case let .immediate(windowID) = opening {
            session.open(windowId: windowID)
            allOpenSessions[ObjectIdentifier(session)] = session
            deactivate(session)
        }
        return session
    }
    
    func bindDelegates(to session: GeckoSession, delegates: SessionDelegates) {
        session.contentDelegate = delegates.content
        session.contentBlockingDelegate = trackingProtection
        session.navigationDelegate = delegates.navigation
        session.historyDelegate = delegates.history
        session.permissionDelegate = delegates.permission
        session.progressDelegate = delegates.progress
        session.scrollDelegate = delegates.scroll
        session.promptDelegate = delegates.prompt
        session.printDelegate = delegates.print
        session.selectionActionDelegate = delegates.selectionAction
        session.mediaSessionDelegate = delegates.mediaSession
        AntigravityBackgroundNotifier.shared.registerMessageHandlers(for: session)
    }
    
    func adopt(
        _ session: GeckoSession,
        asTab tabID: UUID,
        url: String,
        delegates: SessionDelegates
    ) {
        if session.isOpen() {
            allOpenSessions[ObjectIdentifier(session)] = session
        }
        deactivate(session)
        bindDelegates(to: session, delegates: delegates)
        updateSettings(of: session, for: url, tabID: tabID)
    }
    
    // MARK: - Session Lifecycle
    
    func open(_ session: GeckoSession, windowID: String? = nil) {
        session.open(windowId: windowID)
        allOpenSessions[ObjectIdentifier(session)] = session
    }
    
    func activate(_ session: GeckoSession) {
        guard session.isOpen() else {
            return
        }
        allOpenSessions[ObjectIdentifier(session)] = session
        formDataPriorityTasks.removeValue(forKey: ObjectIdentifier(session))?.cancel()
        sessionsRequestedActive[ObjectIdentifier(session)] = session
        let keepAlive = AntigravityRemoteConfig.isBackgroundKeepAliveEnabled
        session.setActive(isApplicationForeground || keepAlive)
        session.setFocused(true)
        session.setPriorityHint(!isApplicationForeground && keepAlive)
    }
    
    func deactivate(_ session: GeckoSession) {
        let wasActive = sessionsRequestedActive.removeValue(forKey: ObjectIdentifier(session)) != nil
        guard session.isOpen() else {
            return
        }
        let keepAlive = AntigravityRemoteConfig.isBackgroundKeepAliveEnabled
        session.setFocused(false)
        session.setActive(false)
        
        if keepAlive {
            formDataPriorityTasks.removeValue(forKey: ObjectIdentifier(session))?.cancel()
            session.setPriorityHint(true)
        } else if wasActive {
            prioritizeIfContainsFormData(session)
        } else {
            session.setPriorityHint(false)
        }
    }
    
    private func prioritizeIfContainsFormData(_ session: GeckoSession) {
        let identifier = ObjectIdentifier(session)
        formDataPriorityTasks[identifier]?.cancel()
        formDataPriorityTasks[identifier] = Task { @MainActor [weak self, weak session] in
            guard let session,
                  !Task.isCancelled,
                  let containsFormData = try? await session.containsFormData(),
                  !Task.isCancelled else {
                return
            }
            
            session.setPriorityHint(containsFormData)
            if containsFormData {
                try? await Task.sleep(nanoseconds: 180_000_000_000)
                guard !Task.isCancelled else {
                    return
                }
                session.setPriorityHint(false)
            }
            self?.formDataPriorityTasks.removeValue(forKey: identifier)
        }
    }
    
    func detach(_ session: GeckoSession, forTab tabID: UUID) -> SessionHandoff {
        let identifier = ObjectIdentifier(session)
        deactivate(session)
        trackingProtection.removeSession(session)
        
        return SessionHandoff(
            pageBackgroundColor: pageBackgroundColors.removeValue(forKey: identifier),
            websiteModeOverrides: sessionSettings.websiteMode.takeWebsiteOverrides(for: tabID)
        )
    }
    
    func attach(
        _ session: GeckoSession,
        asTab tabID: UUID,
        handoff: SessionHandoff,
        delegates: SessionDelegates
    ) {
        let identifier = ObjectIdentifier(session)
        if session.isOpen() {
            allOpenSessions[identifier] = session
        }
        pageBackgroundColors[identifier] = handoff.pageBackgroundColor
        sessionSettings.websiteMode.restoreWebsiteOverrides(handoff.websiteModeOverrides, for: tabID)
        bindDelegates(to: session, delegates: delegates)
        
        Task { @MainActor [weak self] in
            await self?.trackingProtection.refreshBlockedTrackers(for: session)
        }
    }
    
    // MARK: - Application Lifecycle
    
    func setApplicationForeground(_ isForeground: Bool) {
        guard isApplicationForeground != isForeground else {
            return
        }
        isApplicationForeground = isForeground
        refreshBackgroundSessionStates()
    }
    
    private func refreshBackgroundSessionStates() {
        let keepAlive = AntigravityRemoteConfig.isBackgroundKeepAliveEnabled
        for session in sessionsRequestedActive.values where session.isOpen() {
            session.setActive(isApplicationForeground || keepAlive)
            session.setPriorityHint(!isApplicationForeground && keepAlive)
        }
        for (identifier, session) in allOpenSessions where sessionsRequestedActive[identifier] == nil && session.isOpen() {
            session.setPriorityHint(keepAlive)
        }
    }
    
    func applicationWillResignActive() {
        isApplicationActive = false
        persistSessionState()
    }
    
    func applicationDidBecomeActive() {
        isApplicationActive = true
    }
    
    // MARK: - Session State Persistence
    
    private func persistSessionState() {
        guard sessionStateBackgroundTask == .invalid else {
            return
        }
        let sessions = Array(sessionsRequestedActive.values)
        sessionStateBackgroundTask = UIApplication.shared.beginBackgroundTask(
            withName: "Session State Persistence"
        ) { [weak self] in
            self?.endSessionStateBackgroundTask()
        }
        Task { @MainActor [weak self] in
            guard let self else {
                return
            }
            defer {
                endSessionStateBackgroundTask()
            }
            do {
                for session in sessions where session.isOpen() {
                    try await session.flushSessionState()
                }
                tabStore.flushPendingWrites()
            } catch {
                NSLog("Failed to persist session state before suspension: %@", "\(error)")
            }
        }
    }
    
    private func endSessionStateBackgroundTask() {
        guard sessionStateBackgroundTask != .invalid else {
            return
        }
        UIApplication.shared.endBackgroundTask(sessionStateBackgroundTask)
        sessionStateBackgroundTask = .invalid
    }
    
    // MARK: - Session Cleanup
    
    func close(_ session: GeckoSession) {
        let identifier = ObjectIdentifier(session)
        deactivate(session)
        allOpenSessions.removeValue(forKey: identifier)
        formDataPriorityTasks.removeValue(forKey: identifier)?.cancel()
        trackingProtection.removeSession(session)
        permissionStore.removePrivateActions(for: session)
        pageBackgroundColors.removeValue(forKey: identifier)
        if session.isOpen() {
            session.setPriorityHint(false)
        }
        session.close()
    }
    
    func discard(_ session: GeckoSession, forTab tabID: UUID, keepingHistory: Bool = false) {
        sessionSettings.websiteMode.clearWebsiteOverrides(for: tabID)
        if !keepingHistory {
            NavigationHistoryStore.shared.removeThumbnails(for: tabID)
        }
        close(session)
    }
    
    // MARK: - Page Background Color
    
    func pageBackgroundColor(for session: GeckoSession) -> UIColor {
        return pageBackgroundColors[ObjectIdentifier(session)] ?? .systemBackground
    }
    
    func setPageBackgroundColor(_ color: UIColor, for session: GeckoSession) {
        pageBackgroundColors[ObjectIdentifier(session)] = color
    }
    
    // MARK: - Website Settings
    
    func updateSettings(of session: GeckoSession, for url: String, tabID: UUID?) {
        session.updateSettings(sessionSettings.settings(for: url, tabID: tabID))
    }
    
    func setPageZoom(_ level: Int, of session: GeckoSession, for url: String, tabID: UUID?) {
        sessionSettings.pageZoom.save(level, for: url)
        updateSettings(of: session, for: url, tabID: tabID)
    }
    
    func isDesktopMode(for url: String, tabID: UUID) -> Bool? {
        return sessionSettings.websiteMode.isDesktopMode(for: url, tabID: tabID)
    }
    
    func toggleWebsiteMode(for url: String, tabID: UUID) -> WebsiteModeAction? {
        return sessionSettings.websiteMode.toggleWebsiteMode(for: url, tabID: tabID)
    }
    
    func needsSettingsUpdate(
        to session: GeckoSession,
        currentURL: String?,
        requestedURL: String,
        tabID: UUID
    ) -> Bool {
        sessionSettings.needsUpdate(
            for: session,
            currentURL: currentURL,
            requestedURL: requestedURL,
            tabID: tabID
        )
    }
}
