//
//  HNFloatingMenu.swift
//  Runner - Floating Menu for iOS
//

import UIKit

@_silgen_name("hnmod_bootstrap_anchor")
private func hnmod_bootstrap_anchor()

@objc(HNFloatingMenu)
public class HNFloatingMenu: UIView {
    private static let iconBlurKey = "hnmod_floating_icon_blur"

    @objc public static let shared: HNFloatingMenu = {
        // UIView phải được tạo trên main thread
        if Thread.isMainThread {
            hnmod_bootstrap_anchor()
            return HNFloatingMenu()
        }
        return DispatchQueue.main.sync {
            hnmod_bootstrap_anchor()
            return HNFloatingMenu()
        }
    }()

    @objc public static func start() {
        HNModManager.start()
        // Đảm bảo nút luôn được tạo và gắn vào window sau khi start
        DispatchQueue.main.async {
            HNFloatingMenu.shared.attachToWindow()
        }
    }

    private var floatingButton: UIButton!
    private let iconBlurView = UIVisualEffectView(effect: nil)
    private var iconBlurAnimator: UIViewPropertyAnimator?

    /// Đã đặt vị trí mặc định lần đầu chưa (tránh reset vị trí user đã kéo)
    private var hasPlacedInitially = false
    /// Tránh tạo nhiều vòng retry song song khi chưa có window
    private var isRetryingAttach = false

    private override init(frame: CGRect) {
        super.init(frame: CGRect(x: UIScreen.main.bounds.width - 60, y: 150, width: 44, height: 44))
        setupFloatingButton()
        observeWindowChanges()
        attachToWindow()   // gắn ngay khi khởi tạo, không chờ notification
    }

    private func observeWindowChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowNotification),
            name: UIWindow.didBecomeVisibleNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowNotification),
            name: UIWindow.didBecomeKeyNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowNotification),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleWindowNotification),
            name: UIDevice.orientationDidChangeNotification,
            object: nil
        )
    }

    @objc private func handleWindowNotification() {
        attachToWindow()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupFloatingButton() {
        self.layer.cornerRadius = 22
        self.layer.shadowColor = UIColor.black.cgColor
        self.layer.shadowOpacity = 0.3
        self.layer.shadowOffset = CGSize(width: 0, height: 2)
        self.layer.shadowRadius = 4
        self.backgroundColor = .systemRed

        floatingButton = UIButton(type: .custom)
        floatingButton.frame = self.bounds
        floatingButton.setTitle("HN", for: .normal)
        floatingButton.setTitleColor(.white, for: .normal)
        floatingButton.titleLabel?.font = UIFont(name: "HarmonyOS_Sans_Bold", size: 16) ?? UIFont.boldSystemFont(ofSize: 16)
        floatingButton.addTarget(self, action: #selector(floatingButtonTapped), for: .touchUpInside)

        self.addSubview(floatingButton)

        iconBlurView.frame = bounds
        iconBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        iconBlurView.layer.cornerRadius = 22
        iconBlurView.clipsToBounds = true
        iconBlurView.isUserInteractionEnabled = false
        addSubview(iconBlurView)
        setIconBlurIntensity(
            CGFloat(UserDefaults.standard.double(forKey: Self.iconBlurKey))
        )

        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        self.addGestureRecognizer(panGesture)
    }

    private func setIconBlurIntensity(_ intensity: CGFloat) {
        let intensity = min(max(intensity, 0), 1)
        iconBlurAnimator?.stopAnimation(true)
        iconBlurAnimator = nil
        iconBlurView.effect = nil

        guard intensity > 0 else {
            return
        }

        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
            self?.iconBlurView.effect = UIBlurEffect(style: .systemMaterial)
        }
        animator.startAnimation()
        animator.pauseAnimation()
        animator.fractionComplete = intensity
        iconBlurAnimator = animator
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self.superview)
        self.center = CGPoint(x: self.center.x + translation.x, y: self.center.y + translation.y)
        gesture.setTranslation(.zero, in: self.superview)
    }

    @objc public func attachToWindow() {
        if Thread.isMainThread {
            doAttach()
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.doAttach()
            }
        }
    }

    private func findTargetWindow() -> UIWindow? {
        let sceneWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }

        if let key = sceneWindows.first(where: { $0.isKeyWindow }) { return key }
        if let visible = sceneWindows.first(where: { !$0.isHidden }) { return visible }
        if let first = sceneWindows.first { return first }

        let legacy = UIApplication.shared.windows
        if let key = legacy.first(where: { $0.isKeyWindow }) { return key }
        if let visible = legacy.first(where: { !$0.isHidden }) { return visible }
        return legacy.first
    }

    private func doAttach() {
        guard let window = findTargetWindow() else {
            // Chưa có window -> thử lại sau (chỉ một vòng retry tại một thời điểm)
            guard !isRetryingAttach else { return }
            isRetryingAttach = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self = self else { return }
                self.isRetryingAttach = false
                self.doAttach()
            }
            return
        }

        // Gắn lại nếu đang ở window khác (hoặc chưa có superview)
        if self.superview !== window {
            self.removeFromSuperview()
            window.addSubview(self)
        }

        if !hasPlacedInitially {
            self.frame.origin = CGPoint(x: window.bounds.width - 60, y: 150)
            hasPlacedInitially = true
        } else {
            clampInside(window)
        }

        window.bringSubviewToFront(self)
    }

    /// Giữ nút trong màn hình (sau khi xoay / đổi kích thước) mà không reset vị trí đã kéo
    private func clampInside(_ window: UIWindow) {
        let bounds = window.bounds
        let size = self.frame.size
        var origin = self.frame.origin
        origin.x = min(max(origin.x, 0), max(bounds.width - size.width, 0))
        origin.y = min(max(origin.y, 0), max(bounds.height - size.height, 0))
        if origin != self.frame.origin {
            self.frame.origin = origin
        }
    }

    @objc private func floatingButtonTapped() {
        showQuickMenu()
    }

    private func locationMenuTitle() -> String {
        return "Lưu Vị Trí 🎯"
    }

    private func showQuickMenu() {
        guard let topVC = getTopViewController() else { return }
        let menu = HNQuickMenuViewController()
        menu.modalPresentationStyle = .overFullScreen
        topVC.present(menu, animated: true, completion: nil)
    }

    @objc public func showManualCoordinateInputFrom(_ topVC: UIViewController) {
        let alert = UIAlertController(
            title: "Manual Coordinates",
            message: "Paste coordinates: 11°44'05.4\"N 108°21'41.0\"E",
            preferredStyle: .alert
        )

        alert.addTextField { field in
            field.placeholder = "11°44'05.4\"N 108°21'41.0\"E"
            field.keyboardType = .default
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
        }

        let cancelAction = UIAlertAction(title: "Cancel", style: .cancel)
        let saveAction = UIAlertAction(title: "Save", style: .default) { _ in
            guard let coordinateText = alert.textFields?.first?.text,
                  let coordinates = HNLocationHook.parseDMSCoordinates(coordinateText) else {
                let errorAlert = UIAlertController(
                    title: "Invalid Coordinates",
                    message: "Please use format: 11°44'05.4\"N 108°21'41.0\"E",
                    preferredStyle: .alert
                )
                errorAlert.addAction(UIAlertAction(title: "OK", style: .default))
                topVC.present(errorAlert, animated: true)
                return
            }

            HNLocationHook.savedLatitude = coordinates.latitude
            HNLocationHook.savedLongitude = coordinates.longitude

            let successAlert = UIAlertController(
                title: "Saved ✅",
                message: String(format: "Latitude: %.6f\nLongitude: %.6f", coordinates.latitude, coordinates.longitude),
                preferredStyle: .alert
            )
            successAlert.addAction(UIAlertAction(title: "OK", style: .default))
            topVC.present(successAlert, animated: true)
        }

        alert.addAction(cancelAction)
        alert.addAction(saveAction)
        topVC.present(alert, animated: true)
    }

    @objc public func showThemeMenuFrom(_ topVC: UIViewController, completion: (() -> Void)? = nil) {
        let alert = UIAlertController(title: "Theme Mode", message: nil, preferredStyle: .actionSheet)
        applyHarmonyOSFont(to: alert)

        let currentMode = HNThemeManager.mode
        for mode in HNThemeMode.allCases {
            let title = mode.title + (currentMode == mode ? " ✓" : "")
            alert.addAction(menuAction(title: title, style: .default) { _ in
                if HNThemeManager.mode != mode {
                    HNThemeManager.mode = mode
                }
                completion?()
            })
        }
        alert.addAction(menuAction(title: "Cancel", style: .cancel))

        if let popover = alert.popoverPresentationController {
            popover.sourceView = self
            popover.sourceRect = self.bounds
        }
        topVC.present(alert, animated: true)
    }

    @objc public func showIconBlurMenuFrom(_ topVC: UIViewController) {
        let alert = UIAlertController(title: "Icon Blur", message: nil, preferredStyle: .actionSheet)
        applyHarmonyOSFont(to: alert)

        let options: [(title: String, intensity: Double)] = [
            ("Off", 0),
            ("Light", 0.25),
            ("Medium", 0.5),
            ("Strong", 0.75),
            ("Maximum", 1)
        ]
        let savedIntensity = UserDefaults.standard.double(forKey: Self.iconBlurKey)
        for option in options {
            let title = option.title + (savedIntensity == option.intensity ? " ✓" : "")
            alert.addAction(menuAction(title: title, style: .default) { [weak self] _ in
                guard let self = self else { return }
                self.setIconBlurIntensity(CGFloat(option.intensity))
                UserDefaults.standard.set(option.intensity, forKey: Self.iconBlurKey)
            })
        }
        alert.addAction(menuAction(title: "Cancel", style: .cancel))

        if let popover = alert.popoverPresentationController {
            popover.sourceView = self
            popover.sourceRect = self.bounds
        }
        topVC.present(alert, animated: true)
    }

    @objc public func getTopWindowController() -> UIViewController? {
        return getTopViewController()
    }

    private func menuAction(
        title: String,
        style: UIAlertAction.Style,
        handler: ((UIAlertAction) -> Void)? = nil
    ) -> UIAlertAction {
        let action = UIAlertAction(title: title, style: style, handler: handler)
        let font = UIFont(name: "HarmonyOS_Sans_Medium", size: 17) ?? UIFont.systemFont(ofSize: 17)
        let attrTitle = NSAttributedString(string: title, attributes: [.font: font])
        if action.responds(to: NSSelectorFromString("setAttributedTitle:")) {
            action.setValue(attrTitle, forKey: "attributedTitle")
        } else if action.responds(to: NSSelectorFromString("set_titleTextFont:")) {
            action.setValue(font, forKey: "_titleTextFont")
        }
        return action
    }

    private func applyHarmonyOSFont(to alert: UIAlertController) {
        guard let title = alert.title else { return }
        let font = UIFont(name: "HarmonyOS_Sans_Bold", size: 18) ?? UIFont.boldSystemFont(ofSize: 18)
        let titleAttr = NSAttributedString(string: title, attributes: [.font: font])
        if alert.responds(to: NSSelectorFromString("setAttributedTitle:")) {
            alert.setValue(titleAttr, forKey: "attributedTitle")
        }
    }


    private func showFakeCallHistoryInputDialog() {
        guard let topVC = getTopViewController() else { return }
        HNFakeCallHistoryViewController.presentInputDialog(from: topVC)
    }

    // MARK: - Bank Config Dialog

    @objc public func showBankConfigDialog() {
        guard let topVC = getTopViewController() else { return }
        HNBankConfig.presentConfiguration(from: topVC)
    }

    private func getTopViewController() -> UIViewController? {
        guard let window = findTargetWindow(),
              var top = window.rootViewController else { return nil }
        while let presented = top.presentedViewController {
            top = presented
        }
        return top
    }
}

@objc(HNQuickMenuViewController)
public class HNQuickMenuViewController: UIViewController, UIGestureRecognizerDelegate {
    private let containerView = UIView()
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()

    public override func viewDidLoad() {
        super.viewDidLoad()
        setupUI()
    }

    private func setupUI() {
        view.backgroundColor = UIColor.black.withAlphaComponent(0.5)

        containerView.backgroundColor = UIColor.secondarySystemBackground
        containerView.layer.cornerRadius = 24
        containerView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        containerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(containerView)

        let titleLabel = UILabel()
        titleLabel.text = "NeuOSX Menu"
        titleLabel.font = UIFont(name: "HarmonyOS_Sans_Bold", size: 18) ?? UIFont.boldSystemFont(ofSize: 18)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(titleLabel)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        containerView.addSubview(scrollView)

        stackView.axis = .vertical
        stackView.spacing = 8
        stackView.alignment = .fill
        stackView.distribution = .fill
        stackView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            containerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            containerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            containerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            containerView.heightAnchor.constraint(equalToConstant: 520),

            titleLabel.topAnchor.constraint(equalTo: containerView.topAnchor, constant: 16),
            titleLabel.centerXAnchor.constraint(equalTo: containerView.centerXAnchor),

            scrollView.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor, constant: 16),
            scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor, constant: -16),
            scrollView.bottomAnchor.constraint(equalTo: containerView.safeAreaLayoutGuide.bottomAnchor, constant: -16),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor)
        ])

        populateButtons()

        let tap = UITapGestureRecognizer(target: self, action: #selector(dismissModal))
        tap.delegate = self
        view.addGestureRecognizer(tap)
    }

    private func addButton(title: String, isDestructive: Bool = false, action: @escaping () -> Void) {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont(name: "HarmonyOS_Sans_Medium", size: 16) ?? UIFont.systemFont(ofSize: 16, weight: .medium)
        btn.setTitleColor(isDestructive ? .systemRed : .label, for: .normal)
        btn.backgroundColor = UIColor.systemBackground
        btn.layer.cornerRadius = 12
        btn.contentHorizontalAlignment = .left
        btn.contentEdgeInsets = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)

        let actionWrapper = ActionWrapper(action: action)
        objc_setAssociatedObject(btn, "btnAction", actionWrapper, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        btn.addTarget(self, action: #selector(buttonTapped(_:)), for: .touchUpInside)

        stackView.addArrangedSubview(btn)
        btn.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    private func addToggle(title: String, isOn: Bool, action: @escaping (Bool) -> Void) {
        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12
        row.isLayoutMarginsRelativeArrangement = true
        row.layoutMargins = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
        row.backgroundColor = .systemBackground
        row.layer.cornerRadius = 12

        let label = UILabel()
        label.text = title
        label.font = UIFont(name: "HarmonyOS_Sans_Medium", size: 16) ?? UIFont.systemFont(ofSize: 16, weight: .medium)
        label.textColor = .label

        let toggle = UISwitch()
        toggle.isOn = isOn
        toggle.addTarget(self, action: #selector(toggleChanged(_:)), for: .valueChanged)
        objc_setAssociatedObject(
            toggle,
            "toggleAction",
            ToggleActionWrapper(action: action),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )

        row.addArrangedSubview(label)
        row.addArrangedSubview(toggle)
        stackView.addArrangedSubview(row)
        row.heightAnchor.constraint(equalToConstant: 44).isActive = true
    }

    @objc private func buttonTapped(_ sender: UIButton) {
        if let wrapper = objc_getAssociatedObject(sender, "btnAction") as? ActionWrapper {
            dismiss(animated: true) {
                wrapper.action()
            }
        }
    }

    @objc private func toggleChanged(_ sender: UISwitch) {
        let wrapper = objc_getAssociatedObject(sender, "toggleAction") as? ToggleActionWrapper
        wrapper?.action(sender.isOn)
    }

    @objc private func dismissModal() {
        dismiss(animated: true)
    }

    private func populateButtons() {
        addButton(title: "⏰ Check-In") { [weak self] in
            guard let top = self else { return }
            HNAttendanceHook.performAutomaticClock(clockType: 1) { success, msg in
                let alertResult = UIAlertController(title: success ? "Success ✅" : "Failed ❌", message: msg, preferredStyle: .alert)
                alertResult.addAction(UIAlertAction(title: "OK", style: .default))
                top.present(alertResult, animated: true)
            }
        }

        addButton(title: "⏰ Check-Out") { [weak self] in
            guard let top = self else { return }
            HNAttendanceHook.performAutomaticClock(clockType: 2) { success, msg in
                let alertResult = UIAlertController(title: success ? "Success ✅" : "Failed ❌", message: msg, preferredStyle: .alert)
                alertResult.addAction(UIAlertAction(title: "OK", style: .default))
                top.present(alertResult, animated: true)
            }
        }

        addButton(title: "👤 Face Photo") {
            if let top = HNFloatingMenu.shared.getTopWindowController() {
                HNPickerHelper.showPicker(in: top) { image in
                    if let img = image {
                        HNAttendanceHook.saveFacePhoto(img)
                        let successAlert = UIAlertController(title: "Saved ✅", message: "Face photo updated.", preferredStyle: .alert)
                        successAlert.addAction(UIAlertAction(title: "OK", style: .default))
                        top.present(successAlert, animated: true)
                    } else {
                        let errAlert = UIAlertController(title: "Error", message: "No image selected.", preferredStyle: .alert)
                        errAlert.addAction(UIAlertAction(title: "OK", style: .default))
                        top.present(errAlert, animated: true)
                    }
                }
            }
        }

        addButton(title: "🛠️ STK Config") { [weak self] in
            guard let top = self else { return }
            HNBankConfig.presentConfiguration(from: top)
        }

        addButton(title: "🕒 Call Log") { [weak self] in
            guard let top = self else { return }
            HNFakeCallHistoryViewController.presentInputDialog(from: top)
        }

        let savedLocTitle = HNLocationHook.savedLatitude != 0 ? "🎯 Save Location (Saved)" : "🎯 Save Location"
        addButton(title: savedLocTitle) { [weak self] in
            guard let top = self else { return }
            HNLocationHook.shared.captureAndSaveCurrentLocation(from: top)
        }

        addButton(title: "📍 Manual Coordinates") { [weak self] in
            guard let top = self else { return }
            HNFloatingMenu.shared.showManualCoordinateInputFrom(top)
        }

        if let googleMapsURL = HNLocationHook.googleMapsURL {
            addButton(title: "🗺️ Google Maps") {
                UIApplication.shared.open(googleMapsURL, options: [:], completionHandler: nil)
            }
        }

        let fakeLocText = HNLocationHook.isFakeLocationEnabled ? "📍 Fake Location: ON" : "📍 Fake Location: OFF"
        addButton(title: fakeLocText) { [weak self] in
            HNLocationHook.isFakeLocationEnabled.toggle()
            self?.reloadMenu()
        }

        let fakeCallText = HNURLProtocol.isFakeCallEnabled ? "📞 Fake Call: ON" : "📞 Fake Call: OFF"
        addButton(title: fakeCallText) { [weak self] in
            HNURLProtocol.isFakeCallEnabled.toggle()
            self?.reloadMenu()
        }

        addButton(title: "🎨 Theme: \(HNThemeManager.mode.title)") { [weak self] in
            guard let top = self else { return }
            HNFloatingMenu.shared.showThemeMenuFrom(top) {
                self?.reloadMenu()
            }
        }

        addToggle(title: "Watermark Overlay", isOn: HNWatermarkOverlayManager.isEnabled) {
            HNWatermarkOverlayManager.setEnabled($0)
        }

        addButton(title: "🌫️ Blur Icon") { [weak self] in
            guard let top = self else { return }
            HNFloatingMenu.shared.showIconBlurMenuFrom(top)
        }

        addButton(title: "📂 Import / Export Zalo JSON") {
            guard let top = HNFloatingMenu.shared.getTopWindowController() else { return }
            HNZaloJSONTransfer.shared.showOptions(from: top)
        }

        addButton(title: "❌ Cancel", isDestructive: true) {
            // Dismiss
        }
    }

    private func reloadMenu() {
        dismiss(animated: false) {
            if let top = HNFloatingMenu.shared.getTopWindowController() {
                let menu = HNQuickMenuViewController()
                menu.modalPresentationStyle = .overFullScreen
                top.present(menu, animated: false)
            }
        }
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return touch.view === view
    }
}

private final class ActionWrapper: NSObject {
    let action: () -> Void
    init(action: @escaping () -> Void) {
        self.action = action
        super.init()
    }
}

private final class ToggleActionWrapper: NSObject {
    let action: (Bool) -> Void

    init(action: @escaping (Bool) -> Void) {
        self.action = action
        super.init()
    }
}

private final class HNZaloJSONTransfer: NSObject, UIDocumentPickerDelegate {
    static let shared = HNZaloJSONTransfer()
    private weak var presenter: UIViewController?

    func showOptions(from presenter: UIViewController) {
        let alert = UIAlertController(title: "Danh sách khách Zalo", message: nil, preferredStyle: .actionSheet)
        alert.addAction(UIAlertAction(title: "Xuất JSON sang Tệp", style: .default) { [weak self] _ in
            self?.export(from: presenter)
        })
        alert.addAction(UIAlertAction(title: "Nhập JSON từ Tệp", style: .default) { [weak self] _ in
            self?.importJSON(from: presenter)
        })
        alert.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 0,
                height: 0
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(alert, animated: true)
    }

    private func export(from presenter: UIViewController) {
        let url = HNZaloConfig.shared.fileURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            showMessage("Không tìm thấy tệp danh sách Zalo để xuất.", from: presenter)
            return
        }
        self.presenter = presenter
        let picker = UIDocumentPickerViewController(url: url, in: .exportToService)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    private func importJSON(from presenter: UIViewController) {
        self.presenter = presenter
        let picker = UIDocumentPickerViewController(documentTypes: ["public.json"], in: .import)
        picker.delegate = self
        presenter.present(picker, animated: true)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let url = urls.first else { return }
        let confirm = UIAlertController(
            title: "Thay danh sách Zalo hiện tại?",
            message: "Tệp đã chọn sẽ thay thế toàn bộ danh sách đang lưu.",
            preferredStyle: .alert
        )
        confirm.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        confirm.addAction(UIAlertAction(title: "Thay thế", style: .destructive) { [weak self] _ in
            do {
                try HNZaloConfig.shared.importJSON(from: url)
                HNJTSheetHook.refreshZaloBadges()
                self?.showMessage("Đã nhập danh sách Zalo thành công.", from: self?.presenter)
            } catch {
                self?.showMessage("Không thể nhập JSON: \(error.localizedDescription)", from: self?.presenter)
            }
        })
        let host = UIApplication.shared.topViewController() ?? presenter
        host?.present(confirm, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        presenter = nil
    }

    private func showMessage(_ message: String, from presenter: UIViewController?) {
        self.presenter = nil
        DispatchQueue.main.async {
            guard let host = UIApplication.shared.topViewController() ?? presenter else { return }
            let alert = UIAlertController(title: "Danh sách khách Zalo", message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            host.present(alert, animated: true)
        }
    }
}
