import UIKit
import AVFoundation

@objc public class HNCameraHook: NSObject {
    static var proxyKey: UInt8 = 0
    private static var stampButtonKey: UInt8 = 0
    private static var requiredPhotoCountKey: UInt8 = 0
    private static var capturedPhotoCountKey: UInt8 = 0
    private static var uploadedPhotoCountKey: UInt8 = 0
    private static var saveBlockerKey: UInt8 = 0
    private static var saveTargetTrackingKey: UInt8 = 0
    private static var autoSaveAttemptScheduledKey: UInt8 = 0
    private static var autoShutterTapPendingKey: UInt8 = 0
    private static var autoCaptureSequenceStartedKey: UInt8 = 0
    public static var mockedImageData: Data? = nil
    private static var didSwizzlePhoto = false

    @objc public static func setup() {
        HNLog.write("HNCameraHook: Setting up...")
        swizzleAVCapturePhotoOutput()
    }

    static func capturePendingPhotoImmediately(in viewController: UIViewController) {
        guard Thread.isMainThread,
              String(describing: type(of: viewController)).contains("SignCapture"),
              HNCompactWorkflow.shared.autoCapturePhotoPending else { return }
        guard let rootView = viewController.viewIfLoaded,
              objc_getAssociatedObject(rootView, &autoCaptureSequenceStartedKey) == nil else { return }
        objc_setAssociatedObject(rootView, &autoCaptureSequenceStartedKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        captureNextPhoto(in: viewController)
    }

    private static func captureNextPhoto(in viewController: UIViewController) {
        guard Thread.isMainThread,
              HNCompactWorkflow.shared.autoCapturePhotoPending,
              let rootView = viewController.viewIfLoaded,
              capturedPhotoCount(in: rootView) < requiredPhotoCount(in: rootView),
              objc_getAssociatedObject(rootView, &autoShutterTapPendingKey) == nil else { return }
        objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        waitForShutter(in: viewController, attemptsRemaining: 10)
    }

    private static func waitForShutter(in viewController: UIViewController, attemptsRemaining: Int) {
        let workflow = HNCompactWorkflow.shared
        guard let rootView = viewController.viewIfLoaded,
              rootView.window != nil,
              UIApplication.shared.topViewController() === viewController,
              workflow.autoCapturePhotoPending else {
            if let rootView = viewController.viewIfLoaded {
                objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            workflow.autoCapturePhotoPending = false
            workflow.autoSavePhotoPending = false
            return
        }

        guard let shutterButton = findShutterButton(in: rootView) else {
            guard attemptsRemaining > 0 else {
                objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
                workflow.autoCapturePhotoPending = false
                workflow.autoSavePhotoPending = false
                showStampAlert(
                    title: "Không tìm thấy nút chụp",
                    message: "Không thể tự chụp đủ ảnh; Zalo chưa được mở.",
                    from: viewController
                )
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                waitForShutter(in: viewController, attemptsRemaining: attemptsRemaining - 1)
            }
            return
        }

        shutterButton.sendActions(for: .touchUpInside)
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) {
            guard objc_getAssociatedObject(rootView, &autoShutterTapPendingKey) != nil else { return }
            objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            workflow.autoCapturePhotoPending = false
            workflow.autoSavePhotoPending = false
            showStampAlert(
                title: "Không nhận được ảnh",
                message: "Camera không hoàn tất lần chụp này. Zalo chưa được mở.",
                from: viewController
            )
        }
    }

    static func autoSaveCapturedPhotoIfRequested() {
        let workflow = HNCompactWorkflow.shared
        guard workflow.autoSavePhotoPending else { return }
        DispatchQueue.main.async {
            guard workflow.autoSavePhotoPending,
                  let topViewController = UIApplication.shared.topViewController(),
                  isSignCaptureFlow(topViewController),
                  let rootView = topViewController.viewIfLoaded,
                  capturedPhotoCount(in: rootView) >= requiredPhotoCount(in: rootView),
                  uploadedPhotoCount(in: rootView) >= requiredPhotoCount(in: rootView),
                  objc_getAssociatedObject(rootView, &autoSaveAttemptScheduledKey) == nil else { return }
            objc_setAssociatedObject(rootView, &autoSaveAttemptScheduledKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                attemptAutoSavePhoto(retriesRemaining: 120, readySince: nil)
            }
        }
    }

    static func automaticPhotoCaptureFailed() {
        let workflow = HNCompactWorkflow.shared
        guard workflow.autoSavePhotoPending else { return }
        workflow.autoCapturePhotoPending = false
        workflow.autoSavePhotoPending = false
        workflow.autoPhotoSaveActionTriggered = false
        workflow.photoSaveActionTriggered = false
        if let rootView = UIApplication.shared.topViewController()?.viewIfLoaded {
            objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
        guard let presenter = UIApplication.shared.topViewController() else { return }
        showStampAlert(
            title: "Chưa nhận được ảnh",
            message: "Hãy chụp lại ảnh. Khi đủ ảnh, ứng dụng sẽ tự lưu rồi chuyển sang Zalo.",
            from: presenter
        )
    }

    private static func attemptAutoSavePhoto(retriesRemaining: Int, readySince: Date?) {
        let workflow = HNCompactWorkflow.shared
        guard workflow.autoSavePhotoPending else { return }

        if let topViewController = UIApplication.shared.topViewController(),
           let rootView = topViewController.viewIfLoaded,
           rootView.window != nil,
           let saveButton = findSaveButton(in: rootView),
           saveButton.isEnabled,
           !photoUploadInProgress(in: rootView) {
            let requiredCount = requiredPhotoCount(in: rootView)
            let capturedCount = capturedPhotoCount(in: rootView)
            let uploadedCount = uploadedPhotoCount(in: rootView)
            guard capturedCount >= requiredCount, uploadedCount >= requiredCount else {
                guard retriesRemaining > 0 else {
                    workflow.autoSavePhotoPending = false
                    showStampAlert(
                        title: "Ảnh chưa tải lên đủ",
                        message: "Đã chụp \(capturedCount)/\(requiredCount), tải lên \(uploadedCount)/\(requiredCount) ảnh.",
                        from: topViewController
                    )
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    attemptAutoSavePhoto(retriesRemaining: retriesRemaining - 1, readySince: nil)
                }
                return
            }
            let readyTime = readySince ?? Date()
            if Date().timeIntervalSince(readyTime) >= 0.8 {
                workflow.autoSavePhotoPending = false
                workflow.autoPhotoSaveActionTriggered = true
                workflow.photoSaveActionTriggered = true
                saveButton.sendActions(for: .touchUpInside)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                attemptAutoSavePhoto(retriesRemaining: retriesRemaining - 1, readySince: readyTime)
            }
            return
        }

        guard retriesRemaining > 0 else {
            workflow.autoSavePhotoPending = false
            workflow.autoCapturePhotoPending = false
            if let topViewController = UIApplication.shared.topViewController(),
               isSignCaptureFlow(topViewController) {
                showStampAlert(
                    title: "Không thể tự lưu ảnh",
                    message: "Không tìm thấy nút Lưu. Hãy lưu ảnh thủ công; Zalo chưa được mở.",
                    from: topViewController
                )
            }
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            attemptAutoSavePhoto(retriesRemaining: retriesRemaining - 1, readySince: nil)
        }
    }

    private static func photoUploadInProgress(in rootView: UIView) -> Bool {
        let progressTerms = ["uploading", "đang tải", "đang upload", "loading", "đang xử lý", "processing"]
        var inProgress = false

        func inspect(_ view: UIView) {
            guard !inProgress else { return }
            if let activity = view as? UIActivityIndicatorView,
               !activity.isHidden, activity.alpha > 0.01, activity.isAnimating {
                inProgress = true
                return
            }
            if let progress = view as? UIProgressView,
               !progress.isHidden, progress.alpha > 0.01,
               progress.bounds.width > 0, progress.progress < 0.999 {
                inProgress = true
                return
            }
            if let label = view as? UILabel,
               !label.isHidden, label.alpha > 0.01,
               let text = label.text?.lowercased(),
               progressTerms.contains(where: { text.contains($0) }) {
                inProgress = true
                return
            }
            view.subviews.forEach(inspect)
        }

        inspect(rootView)
        return inProgress
    }

    private static func isSignCaptureFlow(_ viewController: UIViewController) -> Bool {
        var current: UIViewController? = viewController
        while let controller = current {
            if String(describing: type(of: controller)).contains("SignCapture") {
                return true
            }
            current = controller.presentingViewController ?? controller.parent
        }
        return false
    }

    private static func findShutterButton(in rootView: UIView) -> UIButton? {
        func search(_ view: UIView) -> UIButton? {
            if let button = view as? UIButton,
               !button.isHidden,
               button.alpha > 0.01,
               button.isEnabled,
               button.bounds.width > 0,
               button.bounds.height > 0 {
                for target in button.allTargets {
                    let actions = button.actions(forTarget: target, forControlEvent: .touchUpInside) ?? []
                    if actions.contains("handleShutterTap") {
                        return button
                    }
                }
            }
            for subview in view.subviews {
                if let button = search(subview) { return button }
            }
            return nil
        }
        return search(rootView)
    }

    static func installStampButton(in viewController: UIViewController) {
        guard Thread.isMainThread,
              String(describing: type(of: viewController)).contains("SignCapture"),
              viewController.isViewLoaded else { return }
        let rootView = viewController.view!
        guard objc_getAssociatedObject(rootView, &stampButtonKey) == nil else { return }

        let waybillNo = HNCompactWorkflow.shared.currentWaybillNo
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let requiredCount = HNCompactWorkflow.shared.recentBatchGroupOrders(containing: waybillNo)?.count ?? 1
        objc_setAssociatedObject(
            rootView,
            &requiredPhotoCountKey,
            NSNumber(value: max(1, requiredCount)),
            .OBJC_ASSOCIATION_RETAIN_NONATOMIC
        )
        objc_setAssociatedObject(rootView, &capturedPhotoCountKey, NSNumber(value: 0), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        objc_setAssociatedObject(rootView, &uploadedPhotoCountKey, NSNumber(value: 0), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        let button = UIButton(type: .system)
        button.setTitle("📷", for: .normal)
        button.setTitleColor(.white, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 24)
        button.accessibilityLabel = "Ghi ảnh"
        button.backgroundColor = UIColor.systemBlue.withAlphaComponent(0.94)
        button.layer.cornerRadius = 22
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.25
        button.layer.shadowRadius = 4
        button.layer.shadowOffset = CGSize(width: 0, height: 2)
        button.addTarget(self, action: #selector(handleStampButton(_:)), for: .touchUpInside)
        rootView.addSubview(button)
        objc_setAssociatedObject(rootView, &stampButtonKey, button, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)

        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.trailingAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.trailingAnchor, constant: -12),
            button.topAnchor.constraint(equalTo: rootView.safeAreaLayoutGuide.topAnchor, constant: 56),
            button.widthAnchor.constraint(equalToConstant: 44),
            button.heightAnchor.constraint(equalToConstant: 44)
        ])
        rootView.layoutIfNeeded()
        updateSaveBlocker(in: rootView)
    }

    static func noteSuccessfulPhotoCapture(in viewController: UIViewController) {
        guard isSignCaptureFlow(viewController),
              let rootView = viewController.viewIfLoaded,
              let requiredValue = objc_getAssociatedObject(rootView, &requiredPhotoCountKey) as? NSNumber else {
            return
        }

        let updateCount = {
            let requiredCount = max(1, requiredValue.intValue)
            let currentCount = capturedPhotoCount(in: rootView)
            objc_setAssociatedObject(
                rootView,
                &capturedPhotoCountKey,
                NSNumber(value: min(requiredCount, currentCount + 1)),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
            objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            if currentCount + 1 >= requiredCount {
                HNCompactWorkflow.shared.autoCapturePhotoPending = false
            }
            updateSaveBlocker(in: rootView)
        }
        if Thread.isMainThread {
            updateCount()
        } else {
            DispatchQueue.main.async(execute: updateCount)
        }
    }

    private static func requiredPhotoCount(in rootView: UIView) -> Int {
        max(1, (objc_getAssociatedObject(rootView, &requiredPhotoCountKey) as? NSNumber)?.intValue ?? 1)
    }

    private static func capturedPhotoCount(in rootView: UIView) -> Int {
        max(0, (objc_getAssociatedObject(rootView, &capturedPhotoCountKey) as? NSNumber)?.intValue ?? 0)
    }

    private static func uploadedPhotoCount(in rootView: UIView) -> Int {
        max(0, (objc_getAssociatedObject(rootView, &uploadedPhotoCountKey) as? NSNumber)?.intValue ?? 0)
    }

    static func photoUploadDidComplete() {
        DispatchQueue.main.async {
            guard let viewController = UIApplication.shared.topViewController(),
                  isSignCaptureFlow(viewController),
                  let rootView = viewController.viewIfLoaded else { return }
            let requiredCount = requiredPhotoCount(in: rootView)
            let uploadedCount = uploadedPhotoCount(in: rootView)
            let nextUploadedCount = min(requiredCount, uploadedCount + 1)
            objc_setAssociatedObject(
                rootView,
                &uploadedPhotoCountKey,
                NSNumber(value: nextUploadedCount),
                .OBJC_ASSOCIATION_RETAIN_NONATOMIC
            )
            updateSaveBlocker(in: rootView)

            let capturedCount = capturedPhotoCount(in: rootView)
            if HNCompactWorkflow.shared.autoCapturePhotoPending,
               capturedCount > uploadedCount {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    captureNextPhoto(in: viewController)
                }
            } else if capturedCount >= requiredCount, nextUploadedCount >= requiredCount {
                HNCompactWorkflow.shared.autoCapturePhotoPending = false
                autoSaveCapturedPhotoIfRequested()
            }
        }
    }

    static func photoUploadDidFail(statusCode: Int?) {
        DispatchQueue.main.async {
            let workflow = HNCompactWorkflow.shared
            guard workflow.autoSavePhotoPending,
                  let presenter = UIApplication.shared.topViewController(),
                  isSignCaptureFlow(presenter) else { return }
            workflow.autoCapturePhotoPending = false
            workflow.autoSavePhotoPending = false
            workflow.photoSaveActionTriggered = false
            if let rootView = presenter.viewIfLoaded {
                objc_setAssociatedObject(rootView, &autoShutterTapPendingKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
            let status = statusCode.map { " (HTTP \($0))" } ?? ""
            showStampAlert(
                title: "Tải ảnh thất bại",
                message: "Không tải ảnh lên được\(status). Zalo chưa được mở.",
                from: presenter
            )
        }
    }

    private static func updateSaveBlocker(in rootView: UIView) {
        trackSaveButton(in: rootView)
        let blocker = objc_getAssociatedObject(rootView, &saveBlockerKey) as? UIButton
        guard requiredPhotoCount(in: rootView) > capturedPhotoCount(in: rootView)
                || requiredPhotoCount(in: rootView) > uploadedPhotoCount(in: rootView) else {
            blocker?.removeFromSuperview()
            objc_setAssociatedObject(rootView, &saveBlockerKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            return
        }
        guard let saveButton = findSaveButton(in: rootView) else { return }

        let frame = saveButton.convert(saveButton.bounds, to: rootView)
        if let blocker = blocker {
            blocker.frame = frame
            rootView.bringSubviewToFront(blocker)
            return
        }

        let newBlocker = UIButton(type: .custom)
        newBlocker.frame = frame
        newBlocker.backgroundColor = .clear
        newBlocker.accessibilityLabel = "Chụp đủ ảnh trước khi lưu"
        newBlocker.addTarget(self, action: #selector(handleBlockedSaveButton(_:)), for: .touchUpInside)
        objc_setAssociatedObject(newBlocker, &saveBlockerKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        objc_setAssociatedObject(rootView, &saveBlockerKey, newBlocker, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        rootView.addSubview(newBlocker)
    }

    private static func trackSaveButton(in rootView: UIView) {
        guard let saveButton = findSaveButton(in: rootView),
              objc_getAssociatedObject(saveButton, &saveTargetTrackingKey) == nil else { return }
        saveButton.addTarget(self, action: #selector(handlePhotoSaveButton(_:)), for: .touchUpInside)
        objc_setAssociatedObject(saveButton, &saveTargetTrackingKey, NSNumber(value: true), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    @objc private static func handlePhotoSaveButton(_ sender: UIControl) {
        HNCompactWorkflow.shared.photoSaveActionTriggered = true
    }

    @objc private static func handleBlockedSaveButton(_ sender: UIButton) {
        guard let rootView = sender.superview,
              let presenter = UIApplication.shared.topViewController() else { return }
        let requiredCount = requiredPhotoCount(in: rootView)
        let capturedCount = capturedPhotoCount(in: rootView)
        let uploadedCount = uploadedPhotoCount(in: rootView)
        showStampAlert(
            title: "Cần chụp thêm ảnh",
            message: "Nhóm có \(requiredCount) đơn; đã chụp \(capturedCount)/\(requiredCount), tải lên \(uploadedCount)/\(requiredCount) ảnh.",
            from: presenter
        )
    }

    private static func findSaveButton(in rootView: UIView) -> UIControl? {
        var controls: [UIControl] = []

        func collect(_ current: UIView) {
            if let control = current as? UIControl,
               (objc_getAssociatedObject(control, &saveBlockerKey) as? NSNumber)?.boolValue != true,
               !control.isHidden, control.alpha > 0.01,
               control.isUserInteractionEnabled,
               control.bounds.width >= 28, control.bounds.height >= 28 {
                controls.append(control)
            }
            current.subviews.forEach(collect)
        }
        collect(rootView)

        let namedSaveControl = controls.first { control in
            let button = control as? UIButton
            let labels = [button?.currentTitle, button?.titleLabel?.text, control.accessibilityLabel, control.accessibilityIdentifier]
                .compactMap { $0?.lowercased() }
            let hasSaveLabel = labels.contains { $0.contains("save") || $0.contains("lưu") }
            let hasSaveAction = control.allTargets.contains { target in
                let actions = control.actions(forTarget: target, forControlEvent: .touchUpInside) ?? []
                return actions.contains { $0.localizedCaseInsensitiveContains("save") }
            }
            return hasSaveLabel || hasSaveAction
        }
        if let namedSaveControl = namedSaveControl { return namedSaveControl }

        let bounds = rootView.bounds
        let bottomRightControls = controls.filter { control in
            let frame = control.convert(control.bounds, to: rootView)
            return frame.width <= 150 && frame.height <= 150
                && frame.midX >= bounds.width * 0.72
                && frame.midY >= bounds.height * 0.78
                && frame.maxX <= bounds.maxX + 1
                && frame.maxY <= bounds.maxY + 1
        }
        return bottomRightControls.max {
            let leftFrame = $0.convert($0.bounds, to: rootView)
            let rightFrame = $1.convert($1.bounds, to: rootView)
            return leftFrame.midX + leftFrame.midY < rightFrame.midX + rightFrame.midY
        }
    }

    @objc private static func handleStampButton(_ sender: UIButton) {
        guard let presenter = UIApplication.shared.topViewController() else { return }
        let prompt = UIAlertController(
            title: "Tạo ảnh POD",
            message: "Nhập số nhà để ghi lên ảnh.",
            preferredStyle: .alert
        )
        prompt.addTextField { field in
            field.placeholder = "Số nhà"
            field.keyboardType = .numbersAndPunctuation
        }
        prompt.addAction(UIAlertAction(title: "Hủy", style: .cancel))
        prompt.addAction(UIAlertAction(title: "Tạo ảnh", style: .default) { _ in
            let houseNumber = prompt.textFields?.first?.text?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            createAndSaveStampedImage(houseNumber: houseNumber, from: presenter)
        })
        presenter.present(prompt, animated: true)
    }

    private static func createAndSaveStampedImage(houseNumber: String, from presenter: UIViewController) {
        let order = HNCompactWorkflow.shared
        guard !order.currentWaybillNo.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showStampAlert(title: "Thiếu thông tin", message: "Không lấy được mã vận đơn đang mở.", from: presenter)
            return
        }
        guard let imageURL = Bundle.main.url(forResource: "pod", withExtension: "png") else {
            showStampAlert(title: "Không tạo được ảnh", message: "Không tìm thấy pod.png trong app.", from: presenter)
            return
        }
        let imageData: Data
        do {
            imageData = try Data(contentsOf: imageURL)
        } catch {
            showStampAlert(title: "Không đọc được ảnh", message: error.localizedDescription, from: presenter)
            return
        }
        guard let image = UIImage(data: imageData) else {
            showStampAlert(title: "Ảnh không hợp lệ", message: "Không thể mở pod.png trong app.", from: presenter)
            return
        }

        let rendererFormat = UIGraphicsImageRendererFormat()
        rendererFormat.scale = image.scale
        let renderer = UIGraphicsImageRenderer(size: image.size, format: rendererFormat)
        let stampedImage = renderer.image { context in
            image.draw(in: CGRect(origin: .zero, size: image.size))

            func drawText(
                _ text: String,
                in rect: CGRect,
                fontSize: CGFloat,
                alignment: NSTextAlignment = .left,
                color: UIColor = UIColor(white: 0.25, alpha: 1),
                weight: UIFont.Weight = .medium,
                fontName: String? = nil,
                wraps: Bool = false,
                strokeWidth: CGFloat = 0
            ) {
                let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !value.isEmpty else { return }

                let paragraph = NSMutableParagraphStyle()
                paragraph.alignment = alignment
                paragraph.lineBreakMode = wraps ? .byWordWrapping : .byTruncatingTail
                var size = fontSize
                var attributes: [NSAttributedString.Key: Any] = [:]
                repeat {
                    let font = fontName.flatMap { UIFont(name: $0, size: size) }
                        ?? UIFont.systemFont(ofSize: size, weight: weight)
                    attributes = [
                        .font: font,
                        .foregroundColor: color,
                        .paragraphStyle: paragraph
                    ]
                    if strokeWidth != 0 {
                        attributes[.strokeColor] = color
                        attributes[.strokeWidth] = strokeWidth
                    }
                    let measured = (value as NSString).boundingRect(
                        with: CGSize(width: rect.width, height: rect.height),
                        options: [.usesLineFragmentOrigin, .usesFontLeading],
                        attributes: attributes,
                        context: nil
                    )
                    if measured.width <= rect.width && measured.height <= rect.height { break }
                    size -= 0.5
                } while size >= 6
                (value as NSString).draw(in: rect.insetBy(dx: 2, dy: 1), withAttributes: attributes)
            }

            drawText(
                houseNumber,
                in: CGRect(x: 260, y: 217, width: 190, height: 150),
                fontSize: 120,
                alignment: .center,
                color: .white,
                weight: .bold,
                fontName: "TimesNewRomanPS-BoldMT",
                strokeWidth: -1
            )
            drawText(order.currentSenderName, in: CGRect(x: 390, y: 746, width: 133, height: 20), fontSize: 12)
            drawText(order.currentReceiverName, in: CGRect(x: 390, y: 773, width: 133, height: 20), fontSize: 12)
            drawText(order.currentAddress, in: CGRect(x: 316, y: 810, width: 190, height: 55), fontSize: 11, wraps: true)
            drawText(order.currentOrderId.isEmpty ? order.currentWaybillNo : order.currentOrderId,
                    in: CGRect(x: 558, y: 957, width: 82, height: 18), fontSize: 8)
            drawText(order.currentOrderDate, in: CGRect(x: 558, y: 980, width: 82, height: 18), fontSize: 8)
            drawText(order.currentGoodsName, in: CGRect(x: 298, y: 1050, width: 151, height: 48), fontSize: 10, wraps: true)
            drawText(order.currentSku, in: CGRect(x: 450, y: 1050, width: 67, height: 48), fontSize: 10, wraps: true)
            drawText(order.currentSellerSku, in: CGRect(x: 518, y: 1050, width: 103, height: 48), fontSize: 10, wraps: true)
            drawText(order.currentQuantity, in: CGRect(x: 622, y: 1050, width: 42, height: 48), fontSize: 10, alignment: .center)
        }

        UIImageWriteToSavedPhotosAlbum(stampedImage, HNPhotoStampSaver.shared,
                                       #selector(HNPhotoStampSaver.image(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    fileprivate static func showStampAlert(title: String, message: String, from presenter: UIViewController) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Đóng", style: .default))
        presenter.present(alert, animated: true)
    }

    private static func swizzleAVCapturePhotoOutput() {
        guard let originalMethod = class_getInstanceMethod(AVCapturePhotoOutput.self, #selector(AVCapturePhotoOutput.capturePhoto(with:delegate:))),
              let swizzledMethod = class_getInstanceMethod(AVCapturePhotoOutput.self, #selector(AVCapturePhotoOutput.hn_capturePhoto(with:delegate:))) else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }

    public static func swizzleFileDataRepIfNeeded() {
        guard !didSwizzlePhoto else { return }
        didSwizzlePhoto = true
        guard let originalMethod = class_getInstanceMethod(AVCapturePhoto.self, NSSelectorFromString("fileDataRepresentation")),
              let swizzledMethod = class_getInstanceMethod(AVCapturePhoto.self, #selector(AVCapturePhoto.hn_fileDataRepresentation)) else {
            return
        }
        method_exchangeImplementations(originalMethod, swizzledMethod)
    }
}

private final class HNPhotoStampSaver: NSObject {
    static let shared = HNPhotoStampSaver()

    @objc func image(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeMutableRawPointer?) {
        DispatchQueue.main.async {
            guard let presenter = UIApplication.shared.topViewController() else { return }
            let title: String
            let message: String
            if let error = error {
                title = "Không lưu được ảnh"
                message = error.localizedDescription
            } else {
                title = "Đã lưu ảnh"
                message = "Ảnh đã ghi thông tin được lưu vào Photos."
            }
            HNCameraHook.showStampAlert(title: title, message: message, from: presenter)
        }
    }
}

extension AVCapturePhotoOutput {
    @objc dynamic func hn_capturePhoto(with settings: AVCapturePhotoSettings, delegate: AVCapturePhotoCaptureDelegate) {
        HNLog.write("📸 AVCapturePhotoOutput capturePhoto called! Delegate is: \(String(describing: type(of: delegate)))")

        let proxy = HNCaptureDelegateProxy(original: delegate)
        objc_setAssociatedObject(delegate, &HNCameraHook.proxyKey, proxy, .OBJC_ASSOCIATION_RETAIN)

        self.hn_capturePhoto(with: settings, delegate: proxy)
    }
}

extension AVCapturePhoto {
    @objc dynamic func hn_fileDataRepresentation() -> Data? {
        if let mocked = HNCameraHook.mockedImageData {
            return mocked
        }
        return self.hn_fileDataRepresentation()
    }
}

extension UIImage {
    func hn_normalized() -> UIImage {
        if imageOrientation == .up { return self }
        UIGraphicsBeginImageContextWithOptions(size, false, scale)
        draw(in: CGRect(origin: .zero, size: size))
        let normalizedImage = UIGraphicsGetImageFromCurrentImageContext()
        UIGraphicsEndImageContext()
        return normalizedImage ?? self
    }
}

class HNCaptureDelegateProxy: NSObject, AVCapturePhotoCaptureDelegate {
    weak var originalDelegate: AVCapturePhotoCaptureDelegate?

    init(original: AVCapturePhotoCaptureDelegate) {
        self.originalDelegate = original
        super.init()
    }

    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(photoOutput(_:didFinishProcessingPhoto:error:)) {
            return true
        }
        return originalDelegate?.responds(to: aSelector) ?? false
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        return originalDelegate
    }

    @available(iOS 11.0, *)
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        HNLog.write("📸 HNCaptureDelegateProxy intercepted photoOutput!")
        guard let delegate = originalDelegate else { return }

        guard let data = photo.perform(NSSelectorFromString("fileDataRepresentation"))?.takeUnretainedValue() as? Data, let image = UIImage(data: data) else {
            HNCameraHook.automaticPhotoCaptureFailed()
            delegate.photoOutput?(output, didFinishProcessingPhoto: photo, error: error)
            return
        }

        let normalizedImage = image.hn_normalized()
        if let topVC = UIApplication.shared.topViewController() {
            HNCameraHook.noteSuccessfulPhotoCapture(in: topVC)
        }
        HNCameraHook.autoSaveCapturedPhotoIfRequested()
        let topVC = UIApplication.shared.topViewController()
        let dashedRects = findDashedBoxes(in: topVC?.view)

        let imgSize = normalizedImage.size
        var houseRect = CGRect(x: imgSize.width * 0.04, y: imgSize.height * 0.243, width: imgSize.width * 0.92, height: imgSize.height * 0.105)
        var barcodeRect = CGRect(x: imgSize.width * 0.04, y: imgSize.height * 0.486, width: imgSize.width * 0.92, height: imgSize.height * 0.110)

        if dashedRects.count >= 2 {
            let sorted = dashedRects.sorted { $0.minY < $1.minY }
            let screenSize = UIScreen.main.bounds.size
            let scaleX = imgSize.width / screenSize.width
            let scaleY = imgSize.height / screenSize.height
            let scale = max(scaleX, scaleY)

            let offsetX = (screenSize.width * scale - imgSize.width) / 2
            let offsetY = (screenSize.height * scale - imgSize.height) / 2

            func convert(_ r: CGRect) -> CGRect {
                return CGRect(
                    x: r.minX * scale - offsetX,
                    y: r.minY * scale - offsetY,
                    width: r.width * scale,
                    height: r.height * scale
                )
            }
            houseRect = convert(sorted[0])
            barcodeRect = convert(sorted[1])
        } else {
            HNLog.write("⚠️ Không tìm thấy đủ 2 khung đứt nét, dùng tỉ lệ fallback.")
        }

        func padAndClamp(_ r: CGRect) -> CGRect {
            let dx = r.width * 0.08
            let dy = r.height * 0.08
            var padded = r.insetBy(dx: -dx, dy: -dy)
            padded.origin.x = max(0, padded.origin.x)
            padded.origin.y = max(0, padded.origin.y)
            if padded.maxX > imgSize.width { padded.size.width = imgSize.width - padded.origin.x }
            if padded.maxY > imgSize.height { padded.size.height = imgSize.height - padded.origin.y }
            return padded
        }

        houseRect = padAndClamp(houseRect)
        barcodeRect = padAndClamp(barcodeRect)

        HNLog.write("📸 Gốc: \(imgSize), Crop Nhà: \(houseRect), Crop Barcode: \(barcodeRect)")

        guard let cgImage = normalizedImage.cgImage,
              let houseCg = cgImage.cropping(to: houseRect),
              let barcodeCg = cgImage.cropping(to: barcodeRect) else {
            delegate.photoOutput?(output, didFinishProcessingPhoto: photo, error: error)
            return
        }

        let fullData = normalizedImage.jpegData(compressionQuality: 0.9)
        let houseData = fullData
        let barcodeData = fullData

        HNCameraHook.swizzleFileDataRepIfNeeded()

        // Gửi ảnh 1 lần. Chỉ gửi lại nếu app báo "Không nhận diện được mã vận đơn"
        HNCameraHook.mockedImageData = barcodeData
        delegate.photoOutput?(output, didFinishProcessingPhoto: photo, error: error)

        func poll(_ tick: Int, retries: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                if tick >= 12 {
                    HNCameraHook.mockedImageData = nil
                    return
                }
                let topView = UIApplication.shared.topViewController()?.view
                if retries > 0 && self.hasOCRError(in: topView) {
                    HNLog.write("⚠️ OCR báo lỗi, gửi lại ảnh")
                    delegate.photoOutput?(output, didFinishProcessingPhoto: photo, error: error)
                    poll(tick + 4, retries: retries - 1) // chờ ~2s cho app xử lý lại
                } else {
                    poll(tick + 1, retries: retries)
                }
            }
        }
        poll(0, retries: 2)
    }

    private func hasOCRError(in view: UIView?) -> Bool {
        guard let view = view else { return false }
        if let label = view as? UILabel, !label.isHidden, label.alpha > 0.1,
           let text = label.text, text.contains("Không nhận diện được mã vận đơn") {
            return true
        }
        for sub in view.subviews where hasOCRError(in: sub) { return true }
        return false
    }

    private func findDashedBoxes(in view: UIView?) -> [CGRect] {
        guard let view = view else { return [] }
        var results = [CGRect]()

        func traverse(_ v: UIView) {
            if let shapeLayers = v.layer.sublayers?.compactMap({ $0 as? CAShapeLayer }) {
                for layer in shapeLayers {
                    if layer.lineDashPattern != nil {
                        let rect = v.convert(v.bounds, to: nil)
                        if rect.width > 100 && rect.height > 50 {
                            results.append(rect)
                        }
                    }
                }
            }
            if let layer = v.layer as? CAShapeLayer, layer.lineDashPattern != nil {
                let rect = v.convert(v.bounds, to: nil)
                if rect.width > 100 && rect.height > 50 {
                    results.append(rect)
                }
            }
            for sub in v.subviews { traverse(sub) }
        }
        traverse(view)
        return results
    }
}