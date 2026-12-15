import Cocoa
import Foundation
import Combine
import os

/// Supported pause/snooze durations for temporarily suspending DockFlow automation.
enum PauseDuration: String, CaseIterable, Identifiable {
    case minutes15
    case minutes30
    case hour1
    case hours2
    case indefinite

    var id: String { rawValue }

    var seconds: TimeInterval? {
        switch self {
        case .minutes15: return 15 * 60
        case .minutes30: return 30 * 60
        case .hour1: return 60 * 60
        case .hours2: return 120 * 60
        case .indefinite: return nil
        }
    }

    var displayName: String {
        switch self {
        case .minutes15: return L10n.pause15Min
        case .minutes30: return L10n.pause30Min
        case .hour1: return L10n.pause1Hour
        case .hours2: return L10n.pause2Hours
        case .indefinite: return L10n.pauseIndefinite
        }
    }
}

/// Manages temporary pause/snooze state with zero idle polling using a single-shot Timer and wake notifications.
final class PauseManager: ObservableObject {
    static let shared = PauseManager()

    private struct PauseState {
        var isPaused: Bool = false
        var resumeDate: Date? = nil
    }

    private let stateLock = OSAllocatedUnfairLock<PauseState>(initialState: PauseState())
    private let pausedUntilKey = "pausedUntilTimestamp"
    private var resumeTimer: Timer?

    @Published private(set) var isPaused: Bool = false
    @Published private(set) var resumeDate: Date? = nil

    static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    /// Lock-protected pause check usable from background event/file queues; auto-resumes once expired.
    var isPausedNow: Bool {
        let (paused, targetDate) = stateLock.withLock { state -> (Bool, Date?) in
            guard state.isPaused else { return (false, nil) }
            if let date = state.resumeDate, Date() >= date {
                state.isPaused = false
                state.resumeDate = nil
                return (false, date)
            }
            return (true, state.resumeDate)
        }

        if !paused, targetDate != nil {
            DispatchQueue.main.async { [weak self] in
                self?.resume(manual: false)
            }
        }
        return paused
    }

    private init() {
        applySavedPreference(notifyServices: false)
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(systemDidWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    deinit {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        resumeTimer?.invalidate()
    }

    @objc private func systemDidWake() {
        checkExpiration()
    }

    /// Synchronizes timed pause state from UserDefaults (e.g., on launch before services start).
    func reloadPreference() {
        applySavedPreference(notifyServices: true)
    }

    private func applySavedPreference(notifyServices: Bool) {
        let defaults = UserDefaults.standard
        let ts = defaults.double(forKey: pausedUntilKey)
        let now = Date().timeIntervalSince1970

        if ts > now {
            let target = Date(timeIntervalSince1970: ts)
            stateLock.withLock { state in
                state.isPaused = true
                state.resumeDate = target
            }
            publishState(paused: true, resumeDate: target)
            scheduleTimer(until: target)
            if notifyServices {
                DockMonitor.shared.setPaused(true)
                AutoQuitter.shared.disarmAll()
            }
        } else {
            if ts > 0 {
                defaults.removeObject(forKey: pausedUntilKey)
            }
            stateLock.withLock { state in
                state.isPaused = false
                state.resumeDate = nil
            }
            publishState(paused: false, resumeDate: nil)
            cancelTimer()
            if notifyServices {
                DockMonitor.shared.setPaused(false)
            }
        }
    }

    /// Pauses DockFlow automation for the chosen duration (or until manually resumed).
    func pause(for duration: PauseDuration) {
        let targetDate = duration.seconds.map { Date().addingTimeInterval($0) }

        stateLock.withLock { state in
            state.isPaused = true
            state.resumeDate = targetDate
        }

        let defaults = UserDefaults.standard
        if let targetDate {
            defaults.set(targetDate.timeIntervalSince1970, forKey: pausedUntilKey)
        } else {
            defaults.removeObject(forKey: pausedUntilKey)
        }

        publishState(paused: true, resumeDate: targetDate)
        scheduleTimer(until: targetDate)

        DockMonitor.shared.setPaused(true)
        AutoQuitter.shared.disarmAll()
        HapticFeedbackService.shared.playTap()

        if let clock = formattedResumeClock() {
            LogService.shared.log(category: "PauseManager", message: "Paused until \(clock) (\(duration.rawValue))")
        } else {
            LogService.shared.log(category: "PauseManager", message: "Paused indefinitely until manual resume")
        }
    }

    /// Resumes DockFlow automation immediately.
    func resume(manual: Bool = true) {
        cancelTimer()

        stateLock.withLock { state in
            state.isPaused = false
            state.resumeDate = nil
        }
        UserDefaults.standard.removeObject(forKey: pausedUntilKey)

        publishState(paused: false, resumeDate: nil)
        DockMonitor.shared.setPaused(false)

        if manual {
            HapticFeedbackService.shared.playTap()
        }
        LogService.shared.log(
            category: "PauseManager",
            message: manual ? "Resumed manually" : "Resumed automatically after pause timer"
        )
    }

    /// Verifies whether a scheduled pause has expired and resumes automatically if needed.
    func checkExpiration() {
        let shouldResume = stateLock.withLock { state -> Bool in
            guard state.isPaused, let target = state.resumeDate else { return false }
            return Date() >= target
        }
        if shouldResume {
            resume(manual: false)
        }
    }

    /// Returns formatted local HH:mm time for the active timed pause, or nil when active/indefinite.
    func formattedResumeClock() -> String? {
        let date = stateLock.withLock { state -> Date? in
            state.isPaused ? state.resumeDate : nil
        }
        guard let date else { return nil }
        return Self.timeFormatter.string(from: date)
    }

    /// Returns whole ceiling minutes remaining until timed resume, 0 if expired, or nil if active/indefinite.
    func remainingMinutes(now: Date = Date()) -> Int? {
        let date = stateLock.withLock { state -> Date? in
            state.isPaused ? state.resumeDate : nil
        }
        guard let date else { return nil }
        let remaining = date.timeIntervalSince(now)
        if remaining <= 0 { return 0 }
        return max(1, Int(ceil(remaining / 60.0)))
    }

    private func publishState(paused: Bool, resumeDate: Date?) {
        let apply = { [weak self] in
            guard let self else { return }
            if self.isPaused != paused {
                self.isPaused = paused
            }
            if self.resumeDate != resumeDate {
                self.resumeDate = resumeDate
            }
        }
        if Thread.isMainThread {
            apply()
        } else {
            DispatchQueue.main.async(execute: apply)
        }
    }

    private func cancelTimer() {
        let cancelBlock = { [weak self] in
            self?.resumeTimer?.invalidate()
            self?.resumeTimer = nil
        }
        if Thread.isMainThread {
            cancelBlock()
        } else {
            DispatchQueue.main.async(execute: cancelBlock)
        }
    }

    private func scheduleTimer(until targetDate: Date?) {
        let scheduleBlock = { [weak self] in
            guard let self else { return }
            self.resumeTimer?.invalidate()
            self.resumeTimer = nil

            guard let targetDate else { return }
            let timer = Timer(fire: targetDate, interval: 0, repeats: false) { [weak self] _ in
                self?.checkExpiration()
            }
            timer.tolerance = 1.0
            RunLoop.main.add(timer, forMode: .common)
            self.resumeTimer = timer
        }
        if Thread.isMainThread {
            scheduleBlock()
        } else {
            DispatchQueue.main.async(execute: scheduleBlock)
        }
    }
}
