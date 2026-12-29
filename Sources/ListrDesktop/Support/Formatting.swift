import Foundation

extension TimeInterval {
    var listrTimecode: String {
        guard isFinite, self > 0 else { return "00:00" }
        let totalSeconds = Int(self)
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    /// "8 min 32 s", "1 h 05 min".
    var listrSpoken: String {
        guard isFinite, self > 0 else { return "0 s" }
        let total = Int(self)
        let hours = total / 3600, minutes = (total % 3600) / 60, seconds = total % 60
        if hours > 0 { return String(format: "%d h %02d min", hours, minutes) }
        if minutes > 0 { return "\(minutes) min \(seconds) s" }
        return "\(seconds) s"
    }

    /// "4h 35m", "12m".
    var listrHours: String {
        let hours = Int(self) / 3600, minutes = (Int(self) % 3600) / 60
        return hours > 0 ? "\(hours)h \(minutes)m" : "\(minutes)m"
    }
}
