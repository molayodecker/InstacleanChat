import Foundation
import SentrySwift

enum SentryMonitor {
    static func start() {
        guard let dsn = Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String,
              !dsn.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }

        SentrySDK.start { options in
            options.dsn = dsn
            options.sendDefaultPii = false
            options.enableUncaughtNSExceptionReporting = true
            options.releaseName = releaseName
            #if DEBUG
            options.debug = true
            options.environment = "development"
            options.tracesSampleRate = 1.0
            #else
            options.debug = false
            options.environment = "production"
            options.tracesSampleRate = 0.2
            #endif
            options.beforeSend = { event in
                event.user = nil
                return event
            }
        }
    }

    static func capture(_ error: Error, operation: String) {
        SentrySDK.capture(error: error) { scope in
            scope.setTag(value: operation, key: "operation")
        }
    }

    private static var releaseName: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        return "com.tryinstaclean.chat@\(version)+\(build)"
    }
}
