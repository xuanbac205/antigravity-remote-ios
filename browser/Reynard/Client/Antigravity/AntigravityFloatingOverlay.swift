//
//  AntigravityFloatingOverlay.swift
//  Antigravity Remote
//

import GeckoView
import UIKit
import UserNotifications

// MARK: - Draggable Floating Control Button

final class AntigravityFloatingButton: UIView {
    private enum UX {
        static let buttonSize: CGFloat = 46
        static let edgeMargin: CGFloat = 12
        static let idleAlpha: CGFloat = 0.45
        static let activeAlpha: CGFloat = 0.96
        static let idleDelay: TimeInterval = 3.2
    }
    
    var onTap: (() -> Void)?
    
    private let blurView: UIVisualEffectView = {
        let effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
        let view = UIVisualEffectView(effect: effect)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.isUserInteractionEnabled = false
        return view
    }()
    
    private let iconView: UIImageView = {
        let imageView = UIImageView(image: UIImage(systemName: "sparkles"))
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        imageView.tintColor = UIColor(red: 0.45, green: 0.88, blue: 1.0, alpha: 1.0)
        imageView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 19, weight: .semibold)
        return imageView
    }()
    
    private let badgeLabel: UILabel = {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.backgroundColor = UIColor(red: 0.56, green: 0.38, blue: 0.98, alpha: 1.0)
        label.textColor = .white
        label.font = .systemFont(ofSize: 10, weight: .bold)
        label.textAlignment = .center
        label.layer.cornerRadius = 8
        label.layer.masksToBounds = true
        label.isHidden = true
        return label
    }()
    
    private let keepAliveDot: UIView = {
        let dot = UIView()
        dot.translatesAutoresizingMaskIntoConstraints = false
        dot.backgroundColor = .systemGreen
        dot.layer.cornerRadius = 4.5
        dot.layer.borderWidth = 1.5
        dot.layer.borderColor = UIColor(red: 0.06, green: 0.09, blue: 0.18, alpha: 1.0).cgColor
        dot.isHidden = true
        dot.isUserInteractionEnabled = false
        return dot
    }()
    
    private var idleWorkItem: DispatchWorkItem?
    private var isDragging = false
    private var panStartCenter: CGPoint = .zero
    
    override init(frame: CGRect) {
        super.init(frame: CGRect(x: 0, y: 0, width: UX.buttonSize, height: UX.buttonSize))
        configureUI()
        configureGestures()
        updateKeepAliveActive(AntigravityRemoteConfig.isBackgroundKeepAliveEnabled)
        scheduleIdleFade()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func configureUI() {
        backgroundColor = UIColor(red: 0.06, green: 0.09, blue: 0.18, alpha: 0.82)
        layer.cornerRadius = UX.buttonSize / 2
        layer.borderWidth = 1.0
        layer.borderColor = UIColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.42).cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.32
        layer.shadowRadius = 8
        layer.shadowOffset = CGSize(width: 0, height: 3)
        
        blurView.layer.cornerRadius = UX.buttonSize / 2
        blurView.clipsToBounds = true
        addSubview(blurView)
        addSubview(iconView)
        addSubview(badgeLabel)
        addSubview(keepAliveDot)
        
        NSLayoutConstraint.activate([
            blurView.topAnchor.constraint(equalTo: topAnchor),
            blurView.leadingAnchor.constraint(equalTo: leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: trailingAnchor),
            blurView.bottomAnchor.constraint(equalTo: bottomAnchor),
            
            iconView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            badgeLabel.topAnchor.constraint(equalTo: topAnchor, constant: -2),
            badgeLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 2),
            badgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 16),
            badgeLabel.heightAnchor.constraint(equalToConstant: 16),
            
            keepAliveDot.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1),
            keepAliveDot.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -1),
            keepAliveDot.widthAnchor.constraint(equalToConstant: 9),
            keepAliveDot.heightAnchor.constraint(equalToConstant: 9),
        ])
        
        accessibilityLabel = "Antigravity Remote Controls"
        accessibilityTraits = .button
    }
    
    private func configureGestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
        
        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        addGestureRecognizer(pan)
    }
    
    func updateSessionCount(_ count: Int) {
        if count > 1 {
            badgeLabel.text = " \(count) "
            badgeLabel.isHidden = false
        } else {
            badgeLabel.isHidden = true
        }
    }
    
    func updateKeepAliveActive(_ active: Bool) {
        keepAliveDot.isHidden = !active
    }
    
    func updateLayout(in containerView: UIView) {
        guard !isDragging,
              containerView.bounds.width > UX.buttonSize,
              containerView.bounds.height > UX.buttonSize else {
            return
        }
        
        let area = safeAreaBounds(in: containerView)
        let half = UX.buttonSize / 2
        let centerX = AntigravityRemoteConfig.floatingButtonOnRight
            ? area.maxX - UX.edgeMargin - half
            : area.minX + UX.edgeMargin + half
        let rawY = area.minY + area.height * AntigravityRemoteConfig.floatingButtonYRatio
        let clampedY = min(max(rawY, area.minY + UX.edgeMargin + half), area.maxY - UX.edgeMargin - half)
        
        bounds = CGRect(origin: .zero, size: CGSize(width: UX.buttonSize, height: UX.buttonSize))
        center = CGPoint(x: centerX, y: clampedY)
    }
    
    private func safeAreaBounds(in containerView: UIView) -> CGRect {
        let insets = containerView.safeAreaInsets
        let rect = containerView.bounds.inset(by: insets)
        return rect.width > UX.buttonSize ? rect : containerView.bounds
    }
    
    private func wakeUp() {
        idleWorkItem?.cancel()
        UIView.animate(withDuration: 0.16) {
            self.alpha = UX.activeAlpha
        }
    }
    
    private func scheduleIdleFade() {
        idleWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.isDragging else {
                return
            }
            UIView.animate(withDuration: 0.35) {
                self.alpha = UX.idleAlpha
            }
        }
        idleWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + UX.idleDelay, execute: workItem)
    }
    
    @objc private func handleTap() {
        wakeUp()
        scheduleIdleFade()
        onTap?()
    }
    
    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let containerView = superview else {
            return
        }
        
        let area = safeAreaBounds(in: containerView)
        let half = UX.buttonSize / 2
        
        switch gesture.state {
        case .began:
            isDragging = true
            panStartCenter = center
            wakeUp()
        case .changed:
            let translation = gesture.translation(in: containerView)
            let minX = area.minX + UX.edgeMargin + half
            let maxX = area.maxX - UX.edgeMargin - half
            let minY = area.minY + UX.edgeMargin + half
            let maxY = area.maxY - UX.edgeMargin - half
            center = CGPoint(
                x: min(max(panStartCenter.x + translation.x, minX), maxX),
                y: min(max(panStartCenter.y + translation.y, minY), maxY)
            )
        case .ended, .cancelled, .failed:
            isDragging = false
            let snapRight = center.x >= area.midX
            let targetX = snapRight
                ? area.maxX - UX.edgeMargin - half
                : area.minX + UX.edgeMargin + half
            let minY = area.minY + UX.edgeMargin + half
            let maxY = area.maxY - UX.edgeMargin - half
            let targetY = min(max(center.y, minY), maxY)
            
            AntigravityRemoteConfig.floatingButtonOnRight = snapRight
            if area.height > 0 {
                AntigravityRemoteConfig.floatingButtonYRatio = (targetY - area.minY) / area.height
            }
            
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.78,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.center = CGPoint(x: targetX, y: targetY)
            } completion: { _ in
                self.scheduleIdleFade()
            }
        default:
            break
        }
    }
}

// MARK: - Control Sheet View Controller

final class AntigravityControlSheetViewController: UIViewController, UITextFieldDelegate {
    private weak var browser: BrowserViewController?
    
    private let scrollView: UIScrollView = {
        let view = UIScrollView()
        view.translatesAutoresizingMaskIntoConstraints = false
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        return view
    }()
    
    private let contentStack: UIStackView = {
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        return stack
    }()
    
    private let urlTextField: UITextField = {
        let field = UITextField()
        field.translatesAutoresizingMaskIntoConstraints = false
        field.placeholder = "Dán link /r/... hoặc URL tunnel..."
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        field.keyboardType = .URL
        field.returnKeyType = .go
        field.clearButtonMode = .whileEditing
        field.font = .systemFont(ofSize: 15)
        field.textColor = .label
        field.backgroundColor = .tertiarySystemGroupedBackground
        field.layer.cornerRadius = 10
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        return field
    }()
    
    private let sessionStack: UIStackView = {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 8
        return stack
    }()
    
    private let sessionsHeaderLabel: UILabel = {
        let label = UILabel()
        label.font = .systemFont(ofSize: 13, weight: .semibold)
        label.textColor = .secondaryLabel
        return label
    }()
    
    private let desktopToggleSubtitle = UILabel()
    private let desktopToggleBadge = UILabel()
    private let modeToggleSubtitle = UILabel()
    private let modeToggleBadge = UILabel()
    private let keepAliveToggleSubtitle = UILabel()
    private let keepAliveToggleBadge = UILabel()
    private let testNotificationButton = UIButton(type: .system)
    
    init(browser: BrowserViewController) {
        self.browser = browser
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *),
           let sheet = sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
            sheet.preferredCornerRadius = 22
        }
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        urlTextField.delegate = self
        
        configureLayout()
        buildContent()
        reloadDynamicState()
    }
    
    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadDynamicState()
    }
    
    private func configureLayout() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentStack)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            
            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 18),
            contentStack.leadingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.leadingAnchor, constant: 16),
            contentStack.trailingAnchor.constraint(equalTo: scrollView.frameLayoutGuide.trailingAnchor, constant: -16),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -24),
        ])
    }
    
    private func buildContent() {
        contentStack.addArrangedSubview(makeHeaderView())
        contentStack.addArrangedSubview(makeNavigationRow())
        contentStack.addArrangedSubview(makeQuickConnectCard())
        contentStack.addArrangedSubview(makeBackgroundNotificationCard())
        contentStack.addArrangedSubview(makeModeTogglesCard())
        contentStack.addArrangedSubview(makeSessionsCard())
        contentStack.addArrangedSubview(makeEngineSettingsCard())
    }
    
    private func makeHeaderView() -> UIView {
        let container = UIView()
        
        let badge = UIView()
        badge.translatesAutoresizingMaskIntoConstraints = false
        badge.backgroundColor = UIColor(red: 0.08, green: 0.12, blue: 0.24, alpha: 1.0)
        badge.layer.cornerRadius = 12
        
        let icon = UIImageView(image: UIImage(systemName: "sparkles"))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = UIColor(red: 0.42, green: 0.88, blue: 1.0, alpha: 1.0)
        icon.contentMode = .scaleAspectFit
        badge.addSubview(icon)
        
        let titleLabel = UILabel()
        titleLabel.text = "Antigravity Remote"
        titleLabel.font = .systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = .label
        
        let subtitleLabel = UILabel()
        let selectedURL = browser?.tabManager.selectedTab?.url ?? AntigravityRemoteConfig.homeURL
        subtitleLabel.text = URL(string: selectedURL)?.host ?? "antigravity.google.com"
        subtitleLabel.font = .systemFont(ofSize: 13)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.lineBreakMode = .byTruncatingMiddle
        
        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        
        let closeButton = UIButton(type: .system)
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal)
        closeButton.tintColor = .secondaryLabel
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        
        let row = UIStackView(arrangedSubviews: [badge, textStack, closeButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        
        container.addSubview(row)
        NSLayoutConstraint.activate([
            badge.widthAnchor.constraint(equalToConstant: 42),
            badge.heightAnchor.constraint(equalToConstant: 42),
            icon.centerXAnchor.constraint(equalTo: badge.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: badge.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 22),
            icon.heightAnchor.constraint(equalToConstant: 22),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),
            row.topAnchor.constraint(equalTo: container.topAnchor),
            row.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: container.bottomAnchor),
        ])
        return container
    }
    
    private func makeNavigationRow() -> UIView {
        let backButton = makePillButton(title: "Lùi", symbol: "chevron.left", action: #selector(backTapped))
        backButton.isEnabled = browser?.tabManager.canGoBack == true
        
        let forwardButton = makePillButton(title: "Tiến", symbol: "chevron.right", action: #selector(forwardTapped))
        forwardButton.isEnabled = browser?.tabManager.selectedTab?.state.navigationState.canGoForward == true
        
        let reloadButton = makePillButton(title: "Tải lại", symbol: "arrow.clockwise", action: #selector(reloadTapped))
        let homeButton = makePillButton(title: "Trang chủ", symbol: "house.fill", action: #selector(homeTapped))
        
        let stack = UIStackView(arrangedSubviews: [backButton, forwardButton, reloadButton, homeButton])
        stack.axis = .horizontal
        stack.distribution = .fillEqually
        stack.spacing = 8
        return stack
    }
    
    private func makeQuickConnectCard() -> UIView {
        let card = makeCardContainer()
        
        let title = UILabel()
        title.text = "Kết nối nhanh /remote-control"
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.textColor = .secondaryLabel
        
        urlTextField.heightAnchor.constraint(equalToConstant: 40).isActive = true
        
        let pasteGoButton = UIButton(type: .system)
        pasteGoButton.setTitle("Dán & Mở link", for: .normal)
        pasteGoButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .semibold)
        pasteGoButton.backgroundColor = UIColor.systemBlue
        pasteGoButton.setTitleColor(.white, for: .normal)
        pasteGoButton.layer.cornerRadius = 10
        pasteGoButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        pasteGoButton.addTarget(self, action: #selector(pasteAndGoTapped), for: .touchUpInside)
        
        let openInputButton = UIButton(type: .system)
        openInputButton.setTitle("Mở URL đã nhập", for: .normal)
        openInputButton.titleLabel?.font = .systemFont(ofSize: 14, weight: .medium)
        openInputButton.backgroundColor = .tertiarySystemGroupedBackground
        openInputButton.setTitleColor(.label, for: .normal)
        openInputButton.layer.cornerRadius = 10
        openInputButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        openInputButton.addTarget(self, action: #selector(openEnteredURLTapped), for: .touchUpInside)
        
        let buttonRow = UIStackView(arrangedSubviews: [pasteGoButton, openInputButton])
        buttonRow.axis = .horizontal
        buttonRow.distribution = .fillEqually
        buttonRow.spacing = 8
        
        let stack = UIStackView(arrangedSubviews: [title, urlTextField, buttonRow])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        
        card.addSubview(stack)
        pinStack(stack, inside: card)
        return card
    }
    
    private func makeBackgroundNotificationCard() -> UIView {
        let card = makeCardContainer()
        
        let keepAliveRow = makeToggleRow(
            title: "Chạy nền & Thông báo xong task",
            subtitleLabel: keepAliveToggleSubtitle,
            badgeLabel: keepAliveToggleBadge,
            symbol: "bell.badge.fill",
            action: #selector(toggleKeepAliveTapped)
        )
        
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        
        testNotificationButton.setImage(UIImage(systemName: "bell.and.waves.left.and.right"), for: .normal)
        testNotificationButton.setTitle("  Gửi thử thông báo (khóa màn chờ 3s)", for: .normal)
        testNotificationButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        testNotificationButton.backgroundColor = .tertiarySystemGroupedBackground
        testNotificationButton.tintColor = .systemBlue
        testNotificationButton.layer.cornerRadius = 10
        testNotificationButton.heightAnchor.constraint(equalToConstant: 36).isActive = true
        testNotificationButton.addTarget(self, action: #selector(sendTestNotificationTapped), for: .touchUpInside)
        
        let stack = UIStackView(arrangedSubviews: [keepAliveRow, separator, testNotificationButton])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        
        card.addSubview(stack)
        pinStack(stack, inside: card)
        return card
    }
    
    private func makeModeTogglesCard() -> UIView {
        let card = makeCardContainer()
        
        let desktopRow = makeToggleRow(
            title: "Chế độ Web (Mobile / Desktop UI)",
            subtitleLabel: desktopToggleSubtitle,
            badgeLabel: desktopToggleBadge,
            symbol: "desktopcomputer",
            action: #selector(toggleDesktopModeTapped)
        )
        
        let separator = UIView()
        separator.backgroundColor = .separator
        separator.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        
        let chromeRow = makeToggleRow(
            title: "Khung hiển thị ứng dụng",
            subtitleLabel: modeToggleSubtitle,
            badgeLabel: modeToggleBadge,
            symbol: "arrow.up.left.and.arrow.down.right",
            action: #selector(toggleImmersedModeTapped)
        )
        
        let stack = UIStackView(arrangedSubviews: [desktopRow, separator, chromeRow])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        
        card.addSubview(stack)
        pinStack(stack, inside: card)
        return card
    }
    
    private func makeSessionsCard() -> UIView {
        let card = makeCardContainer()
        
        let newSessionButton = UIButton(type: .system)
        newSessionButton.setTitle("+ Phiên mới", for: .normal)
        newSessionButton.titleLabel?.font = .systemFont(ofSize: 13, weight: .semibold)
        newSessionButton.addTarget(self, action: #selector(newSessionTapped), for: .touchUpInside)
        
        let headerRow = UIStackView(arrangedSubviews: [sessionsHeaderLabel, UIView(), newSessionButton])
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        
        let stack = UIStackView(arrangedSubviews: [headerRow, sessionStack])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        
        card.addSubview(stack)
        pinStack(stack, inside: card)
        return card
    }
    
    private func makeEngineSettingsCard() -> UIView {
        let card = makeCardContainer()
        
        let button = UIButton(type: .system)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.contentHorizontalAlignment = .leading
        button.setImage(UIImage(systemName: "gear"), for: .normal)
        button.setTitle("  Cài đặt Engine Gecko, JIT & Dữ liệu", for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
        button.tintColor = .label
        button.addTarget(self, action: #selector(openEngineSettingsTapped), for: .touchUpInside)
        
        let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
        chevron.translatesAutoresizingMaskIntoConstraints = false
        chevron.tintColor = .tertiaryLabel
        chevron.contentMode = .scaleAspectFit
        
        card.addSubview(button)
        card.addSubview(chevron)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            button.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            button.trailingAnchor.constraint(equalTo: chevron.leadingAnchor, constant: -8),
            button.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            chevron.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            chevron.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14),
            chevron.widthAnchor.constraint(equalToConstant: 12),
        ])
        return card
    }
    
    private func makeCardContainer() -> UIView {
        let view = UIView()
        view.backgroundColor = .secondarySystemGroupedBackground
        view.layer.cornerRadius = 14
        return view
    }
    
    private func pinStack(_ stack: UIStackView, inside container: UIView) {
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -14),
        ])
    }
    
    private func makePillButton(title: String, symbol: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.backgroundColor = .secondarySystemGroupedBackground
        button.layer.cornerRadius = 12
        button.tintColor = .label
        button.titleLabel?.font = .systemFont(ofSize: 12, weight: .medium)
        button.setImage(UIImage(systemName: symbol), for: .normal)
        button.setTitle(" \(title)", for: .normal)
        button.heightAnchor.constraint(equalToConstant: 42).isActive = true
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }
    
    private func makeToggleRow(
        title: String,
        subtitleLabel: UILabel,
        badgeLabel: UILabel,
        symbol: String,
        action: Selector
    ) -> UIView {
        let control = UIControl()
        control.addTarget(self, action: action, for: .touchUpInside)
        
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.tintColor = .systemBlue
        icon.contentMode = .scaleAspectFit
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = .systemFont(ofSize: 15, weight: .semibold)
        titleLabel.textColor = .label
        
        subtitleLabel.font = .systemFont(ofSize: 12)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.numberOfLines = 2
        
        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.isUserInteractionEnabled = false
        
        badgeLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = .systemBlue
        badgeLabel.textAlignment = .center
        badgeLabel.layer.cornerRadius = 8
        badgeLabel.layer.masksToBounds = true
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        
        let row = UIStackView(arrangedSubviews: [icon, textStack, badgeLabel])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        row.isUserInteractionEnabled = false
        
        control.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: control.topAnchor, constant: 4),
            row.leadingAnchor.constraint(equalTo: control.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: control.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: control.bottomAnchor, constant: -4),
            badgeLabel.heightAnchor.constraint(equalToConstant: 26),
        ])
        return control
    }
    
    private func reloadDynamicState() {
        guard let browser else {
            return
        }
        
        let selectedTab = browser.tabManager.selectedTab
        let isDesktop: Bool
        if let selectedTab,
           let url = selectedTab.url,
           let modeValue = browser.sessionManager.isDesktopMode(for: url, tabID: selectedTab.id) {
            isDesktop = modeValue
        } else {
            isDesktop = Prefs.BrowsingSettings.requestDesktopWebsite
        }
        
        desktopToggleSubtitle.text = isDesktop
            ? "Hiện Terminal, Review Changes & Live Preview"
            : "Giao diện gọn cho màn hình điện thoại"
        desktopToggleBadge.text = isDesktop ? "  Desktop  " : "  Mobile  "
        desktopToggleBadge.backgroundColor = isDesktop ? .systemIndigo : .systemBlue
        
        let isImmersed = AntigravityRemoteConfig.isImmersedAppMode
        modeToggleSubtitle.text = isImmersed
            ? "Ẩn thanh trình duyệt để tối đa không gian"
            : "Đang hiện thanh địa chỉ & tab trình duyệt"
        modeToggleBadge.text = isImmersed ? "  Fullscreen  " : "  Toolbar  "
        modeToggleBadge.backgroundColor = isImmersed ? .systemTeal : .systemGray
        
        if WebNotificationController.shared.authorizationStatus == .denied {
            keepAliveToggleSubtitle.text = "Quyền thông báo iOS đang tắt — chạm để mở Cài đặt"
            keepAliveToggleBadge.text = "  Chưa cấp quyền  "
            keepAliveToggleBadge.backgroundColor = .systemOrange
        } else if AntigravityRemoteConfig.isBackgroundKeepAliveEnabled {
            let monitorStatus = AntigravityBackgroundNotifier.shared.isMonitorConnected
                ? "Đã kết nối trang ✓"
                : AntigravityBackgroundNotifier.shared.extensionStatusText
            keepAliveToggleSubtitle.text = "\(monitorStatus) • Báo khi khóa màn & mở app (nền 2h)"
            keepAliveToggleBadge.text = "  Đang bật  "
            keepAliveToggleBadge.backgroundColor = .systemGreen
        } else {
            keepAliveToggleSubtitle.text = "Đang tắt — iOS sẽ tạm dừng web khi ẩn app"
            keepAliveToggleBadge.text = "  Đang tắt  "
            keepAliveToggleBadge.backgroundColor = .systemGray
        }
        
        rebuildSessionsList()
    }
    
    private func rebuildSessionsList() {
        sessionStack.arrangedSubviews.forEach {
            sessionStack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        
        guard let browser else {
            return
        }
        
        let tabs = browser.tabManager.activeTabs
        let selectedTab = browser.tabManager.selectedTab
        sessionsHeaderLabel.text = "Phiên đang mở (\(tabs.count))"
        
        for (index, tab) in tabs.enumerated() {
            let isSelected = tab === selectedTab
            let row = UIView()
            row.backgroundColor = isSelected
                ? UIColor.systemBlue.withAlphaComponent(0.14)
                : .tertiarySystemGroupedBackground
            row.layer.cornerRadius = 10
            row.layer.borderWidth = isSelected ? 1 : 0
            row.layer.borderColor = UIColor.systemBlue.withAlphaComponent(0.45).cgColor
            
            let selectButton = UIButton(type: .system)
            selectButton.translatesAutoresizingMaskIntoConstraints = false
            selectButton.tag = index
            selectButton.addTarget(self, action: #selector(selectSessionTapped(_:)), for: .touchUpInside)
            
            let titleLabel = UILabel()
            let cleanTitle = tab.title.trimmingCharacters(in: .whitespacesAndNewlines)
            titleLabel.text = cleanTitle.isEmpty ? "Antigravity Session" : cleanTitle
            titleLabel.font = .systemFont(ofSize: 14, weight: isSelected ? .semibold : .medium)
            titleLabel.textColor = .label
            titleLabel.lineBreakMode = .byTruncatingTail
            
            let urlLabel = UILabel()
            urlLabel.text = tab.url ?? AntigravityRemoteConfig.homeURL
            urlLabel.font = .systemFont(ofSize: 11)
            urlLabel.textColor = .secondaryLabel
            urlLabel.lineBreakMode = .byTruncatingMiddle
            
            let labelStack = UIStackView(arrangedSubviews: [titleLabel, urlLabel])
            labelStack.translatesAutoresizingMaskIntoConstraints = false
            labelStack.axis = .vertical
            labelStack.spacing = 2
            labelStack.isUserInteractionEnabled = false
            
            let closeBtn = UIButton(type: .system)
            closeBtn.translatesAutoresizingMaskIntoConstraints = false
            closeBtn.tag = index
            closeBtn.setImage(UIImage(systemName: "xmark"), for: .normal)
            closeBtn.tintColor = .secondaryLabel
            closeBtn.addTarget(self, action: #selector(closeSessionTapped(_:)), for: .touchUpInside)
            
            row.addSubview(selectButton)
            row.addSubview(labelStack)
            row.addSubview(closeBtn)
            
            NSLayoutConstraint.activate([
                selectButton.topAnchor.constraint(equalTo: row.topAnchor),
                selectButton.leadingAnchor.constraint(equalTo: row.leadingAnchor),
                selectButton.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor),
                selectButton.bottomAnchor.constraint(equalTo: row.bottomAnchor),
                
                labelStack.topAnchor.constraint(equalTo: row.topAnchor, constant: 9),
                labelStack.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 12),
                labelStack.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8),
                labelStack.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -9),
                
                closeBtn.centerYAnchor.constraint(equalTo: row.centerYAnchor),
                closeBtn.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -6),
                closeBtn.widthAnchor.constraint(equalToConstant: 34),
                closeBtn.heightAnchor.constraint(equalToConstant: 34),
            ])
            
            sessionStack.addArrangedSubview(row)
        }
    }
    
    // MARK: - Actions
    
    @objc private func closeTapped() {
        dismiss(animated: true)
    }
    
    @objc private func backTapped() {
        browser?.tabManager.goBack()
        dismiss(animated: true)
    }
    
    @objc private func forwardTapped() {
        browser?.tabManager.goForward()
        dismiss(animated: true)
    }
    
    @objc private func reloadTapped() {
        if browser?.tabManager.selectedTab?.session.isOpen() == false {
            browser?.reloadTerminatedTab()
        } else {
            browser?.tabManager.selectedTab?.session.reload()
        }
        dismiss(animated: true)
    }
    
    @objc private func homeTapped() {
        browser?.tabManager.browse(to: AntigravityRemoteConfig.homeURL)
        dismiss(animated: true)
    }
    
    @objc private func pasteAndGoTapped() {
        guard let pasted = UIPasteboard.general.string,
              let target = AntigravityRemoteConfig.normalizedURLString(from: pasted) else {
            return
        }
        urlTextField.text = target
        browser?.tabManager.browse(to: target)
        dismiss(animated: true)
    }
    
    @objc private func openEnteredURLTapped() {
        guard let raw = urlTextField.text,
              let target = AntigravityRemoteConfig.normalizedURLString(from: raw) else {
            return
        }
        browser?.tabManager.browse(to: target)
        dismiss(animated: true)
    }
    
    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        openEnteredURLTapped()
        return true
    }
    
    @objc private func toggleDesktopModeTapped() {
        guard let browser else {
            return
        }
        if !browser.tabManager.changeWebsiteModeForSelectedTab() {
            Prefs.BrowsingSettings.requestDesktopWebsite.toggle()
            browser.tabManager.browse(to: AntigravityRemoteConfig.homeURL)
        }
        browser.refreshAddressBar()
        dismiss(animated: true)
    }
    
    @objc private func toggleImmersedModeTapped() {
        AntigravityRemoteConfig.isImmersedAppMode.toggle()
        reloadDynamicState()
    }
    
    @objc private func toggleKeepAliveTapped() {
        if WebNotificationController.shared.authorizationStatus == .denied {
            presentNotificationDeniedAlert()
            return
        }
        
        let newValue = !AntigravityRemoteConfig.isBackgroundKeepAliveEnabled
        AntigravityRemoteConfig.isBackgroundKeepAliveEnabled = newValue
        if newValue {
            WebNotificationController.shared.requestAuthorizationIfNeeded { [weak self] _ in
                self?.reloadDynamicState()
            }
        }
        reloadDynamicState()
    }
    
    @objc private func sendTestNotificationTapped() {
        if WebNotificationController.shared.authorizationStatus == .denied {
            presentNotificationDeniedAlert()
            return
        }
        
        testNotificationButton.isEnabled = false
        AntigravityBackgroundNotifier.shared.sendTestNotification { [weak self] ok in
            guard let self else {
                return
            }
            self.reloadDynamicState()
            self.testNotificationButton.isEnabled = true
            let originalTitle = "  Gửi thử thông báo (khóa màn chờ 3s)"
            self.testNotificationButton.setTitle(
                ok ? "  Đã hẹn! Khóa màn hình chờ 3s..." : "  Chưa cấp quyền thông báo iOS",
                for: .normal
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
                self?.testNotificationButton.setTitle(originalTitle, for: .normal)
            }
        }
    }
    
    private func presentNotificationDeniedAlert() {
        let alert = UIAlertController(
            title: "Thông báo iOS đang bị tắt",
            message: "Hãy vào Cài đặt > Antigravity > Thông báo và bật Cho phép thông báo để nhận cảnh báo khi Agent chạy xong.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Mở Cài đặt", style: .default) { _ in
            SiteSettingsUtils.openAppSettings()
        })
        alert.addAction(UIAlertAction(title: "Đóng", style: .cancel))
        present(alert, animated: true)
    }
    
    @objc private func newSessionTapped() {
        browser?.tabManager.createTab(
            selecting: true,
            mode: .regular,
            url: AntigravityRemoteConfig.homeURL,
            loadImmediately: true
        )
        dismiss(animated: true)
    }
    
    @objc private func selectSessionTapped(_ sender: UIButton) {
        guard let browser,
              let tab = browser.tabManager.activeTabs[safe: sender.tag] else {
            return
        }
        browser.tabManager.selectTab(tab)
        dismiss(animated: true)
    }
    
    @objc private func closeSessionTapped(_ sender: UIButton) {
        guard let browser else {
            return
        }
        let tabs = browser.tabManager.activeTabs
        guard let tab = tabs[safe: sender.tag] else {
            return
        }
        let mode = tab.mode
        browser.tabManager.removeTab(tab, behavior: .recent)
        if mode == .regular && browser.tabManager.regularTabs.isEmpty {
            browser.tabManager.createTab(
                selecting: true,
                mode: .regular,
                url: AntigravityRemoteConfig.homeURL,
                loadImmediately: true
            )
        }
        reloadDynamicState()
    }
    
    @objc private func openEngineSettingsTapped() {
        guard let browser else {
            dismiss(animated: true)
            return
        }
        dismiss(animated: true) {
            browser.presentLibrary(initialSection: .settings)
        }
    }
}
