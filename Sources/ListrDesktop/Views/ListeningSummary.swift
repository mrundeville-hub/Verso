import SwiftUI

// Sidebar block of the library: five weeks of listening as a dot a day, bigger the longer you
// listened, and the month, year and streak under it.
struct ListeningSummary: View {
    @Environment(ListeningStatsStore.self) private var stats

    var body: some View {
        let now = Date()
        let streak = stats.streak(endingOn: now)

        VStack(alignment: .leading, spacing: 0) {
            BracketHeading(title: "Five weeks of listening")

            ActivityDots(today: now)
                .padding(.top, 18)

            VStack(spacing: 6) {
                row(now.formatted(.dateTime.month(.wide)), stats.secondsThisMonth(now).listrSpoken)
                row(now.formatted(.dateTime.year()), stats.secondsThisYear(now).listrSpoken)
                row("Streak", streak == 1 ? "1 day" : "\(streak) days")
                HStack {
                    Text("A dot a day, bigger when you listened longer")
                    Spacer()
                }
                .foregroundStyle(ListrTheme.secondary)
            }
            .font(.listr(11))
            .padding(.top, 14)
        }
        .accessibilityElement(children: .combine)
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(ListrTheme.secondary)
            Spacer()
            Text(value).foregroundStyle(ListrTheme.text).monospacedDigit()
        }
    }
}

// Five weeks of days, oldest first, in a ruled box.
private struct ActivityDots: View {
    @Environment(ListeningStatsStore.self) private var stats

    let today: Date

    var body: some View {
        Grid(horizontalSpacing: 0, verticalSpacing: 0) {
            ForEach(0..<5, id: \.self) { week in
                GridRow {
                    ForEach(0..<7, id: \.self) { weekday in
                        dot(daysAgo: 34 - (week * 7 + weekday))
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity)
        .overlay(Rectangle().strokeBorder(ListrTheme.rule, lineWidth: 1))
    }

    private func dot(daysAgo: Int) -> some View {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: today) ?? today
        let seconds = stats.seconds(on: day)
        let listened = seconds >= 60
        // An hour or more is the biggest dot.
        let size = listened ? 6 + 18 * min(seconds / 3600, 1) : 3

        return Circle()
            .fill(listened ? ListrTheme.text : ListrTheme.faint)
            .frame(width: size, height: size)
            .frame(width: 38, height: 38)
            .help("\(day.formatted(.dateTime.day().month(.wide))): \(seconds.listrSpoken)")
    }
}
