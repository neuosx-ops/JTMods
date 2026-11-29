//
//  HNModManager.swift
//  Central startup and feature registration
//

import UIKit
import CoreText

@objc(HNModManager)
public final class HNModManager: NSObject {
    private static var hasStarted = false

    @objc public static func start() {
        DispatchQueue.main.async {
            guard !hasStarted else { return }
            hasStarted = true
            HNFontManager.install()
            HNLocationHook.install()
            HNURLProtocol.startIntercepting()
            HNPresentHook.install()
            HNAlertHook.install()
            HNMessageHook.install()
            HNMoneyHook.install()
            HNSMSOpenHook.install()
            HNThemeManager.install()
            HNWatermarkOverlayManager.install()
            HNJTSheetHook.installJTSheetHook()
            HNDeliveryDetailHook.install()
            HNCameraHook.setup()
            HNFloatingMenu.shared.attachToWindow()
        }
    }
}

@objc(HNFontManager)
public class HNFontManager: NSObject {
    @objc public static func install() {
        let bundle = Bundle(for: HNFontManager.self)
        let fontExtensions = ["ttf", "OTF", "otf", "TTF"]
        var fontURLs: [URL] = []

        for ext in fontExtensions {
            if let urls = bundle.urls(forResourcesWithExtension: ext, subdirectory: nil) {
                fontURLs.append(contentsOf: urls)
            }
        }

        if let fontsDir = bundle.url(forResource: "Fonts", withExtension: nil),
           let urls = try? FileManager.default.contentsOfDirectory(at: fontsDir, includingPropertiesForKeys: nil) {
            fontURLs.append(contentsOf: urls)
        }

        for url in fontURLs {
            var error: Unmanaged<CFError>?
            if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error),
               let error = error?.takeRetainedValue() {
                print("HNFontManager: Failed to register font \(url.lastPathComponent): \(error)")
            }
        }
    }
}

enum HNThemeMode: String, CaseIterable {
    case system
    case light
    case dark

    var title: String {
        switch self {
        case .system: return "Theo hệ thống"
        case .light: return "Sáng"
        case .dark: return "Tối"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum HNThemeManager {
    private static let modeKey = "hnmod_theme_mode"
    private static var observers: [NSObjectProtocol] = []

    static var mode: HNThemeMode {
        get {
            guard let rawValue = UserDefaults.standard.string(forKey: modeKey),
                  let mode = HNThemeMode(rawValue: rawValue) else {
                return .system
            }
            return mode
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: modeKey)
            apply()
        }
    }

    static func install() {
        DispatchQueue.main.async {
            apply()
            guard observers.isEmpty else { return }

            let center = NotificationCenter.default
            observers.append(
                center.addObserver(
                    forName: UIWindow.didBecomeVisibleNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    apply()
                }
            )
            observers.append(
                center.addObserver(
                    forName: UIApplication.didBecomeActiveNotification,
                    object: nil,
                    queue: .main
                ) { _ in
                    apply()
                }
            )
        }
    }

    private static func apply() {
        let style = mode.interfaceStyle
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }

        for window in windows where window.overrideUserInterfaceStyle != style {
            window.overrideUserInterfaceStyle = style
        }
    }
}

enum HNWatermarkOverlayManager {
    private static let enabledKey = "hnmod_watermark_overlay_enabled"
    private static var observers: [NSObjectProtocol] = []

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        apply()
    }

    static func install() {
        DispatchQueue.main.async {
            guard observers.isEmpty else { return }

            let center = NotificationCenter.default
            for name in [UIWindow.didBecomeVisibleNotification, UIApplication.didBecomeActiveNotification] {
                observers.append(
                    center.addObserver(forName: name, object: nil, queue: .main) { _ in
                        guard !isEnabled else { return }
                        DispatchQueue.main.async { apply() }
                    }
                )
            }

            if !isEnabled {
                apply()
            }
        }
    }

    private static func apply() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { apply() }
            return
        }

        let sceneWindows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
        let windows = sceneWindows.isEmpty ? UIApplication.shared.windows : sceneWindows
        let visible = isEnabled

        for window in windows {
            if String(describing: type(of: window)).contains("JTWatermarkWindow"),
               window.isHidden == visible {
                window.isHidden = !visible
            }
            if let watermarkView = findWatermarkView(in: window),
               watermarkView.isHidden == visible {
                watermarkView.isHidden = !visible
            }
        }
    }

    private static func findWatermarkView(in view: UIView) -> UIView? {
        if String(describing: type(of: view)).contains("JTWatermarkOverlayView") {
            return view
        }
        for subview in view.subviews {
            if let watermarkView = findWatermarkView(in: subview) {
                return watermarkView
            }
        }
        return nil
    }
}

enum HNLog {
    @inline(__always)
    static func write(_ message: @autoclosure () -> String) {}
}