#if os(iOS)
import AVFoundation
import Foundation

/// Ignore app-requested deactivation and leave audio paused when iOS
/// doesn't recommend automatic resumption. The call can still accept text.
enum CallAudioInterruptions {
    static func observe(
        _ session: AVAudioSession,
        pause: @escaping @Sendable () -> Void,
        resume: @escaping @Sendable () -> Void
    ) -> [NSObjectProtocol] {
        let center = NotificationCenter.default
        #if compiler(>=6.4)
        if #available(iOS 27, *) {
            let inactive = center.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification, object: session, queue: nil
            ) { note in
                let context = note.userInfo?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
                if context?.source == .system { pause() }
            }
            let recommendation = center.addObserver(
                forName: AVAudioSession.resumptionRecommendationNotification, object: session, queue: nil
            ) { note in
                let context = note.userInfo?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
                if context?.recommendation == .shouldResume { resume() }
            }
            return [inactive, recommendation]
        }
        #endif

        let observer = center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: session, queue: nil
        ) { note in
            guard let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            switch AVAudioSession.InterruptionType(rawValue: type) {
            case .began:
                pause()
            case .ended:
                let raw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
                if AVAudioSession.InterruptionOptions(rawValue: raw).contains(.shouldResume) { resume() }
            default:
                break
            }
        }
        return [observer]
    }
}
#endif
