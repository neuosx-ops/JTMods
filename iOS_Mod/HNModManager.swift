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

enum HNLog {
    @inline(__always)
    static func write(_ message: @autoclosure () -> String) {}
}