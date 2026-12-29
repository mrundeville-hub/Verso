import SwiftUI

/// Five weeks of listening as a dot a day, bigger the longer you listened, and the totals.
struct StatsView: View {
    @Environment(ListeningStatsStore.self) private var stats
    @Environment(\.palette) private var palette

    var body: some View {
        let now = Date()
        let streak = stats.streak(endingOn: now)

        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                Text("Five weeks of listening")
                    .font(.listr(34, .bold))
                    .tracking(-1)
                    .foregroundStyle(palette.text)
                    .accessibilityAddTraits(.isHeader)
                HStack(alignment: .top, spacing: 64) {
                    ActivityDots(today: now)
                        .frame(maxWidth: 560)
                    VStack(alignment: .leading, spacing: 18) {
                        total(stats.secondsThisMonth(now).listrSpoken, now.formatted(.dateTime.month(.wide)))
                        total(stats.secondsThisYear(now).listrSpoken, now.formatted(.dateTime.year()))
                        total(streak == 1 ? "1 day" : "\(streak) days", "In a row")
                    }
                    .fixedSize()
                }
            }
            .padding(.horizontal, 28)
            .padding(.top, TopBar.height + 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func total(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.listr(26, .medium)).tracking(-0.5).monospacedDigit().foregroundStyle(palette.text)
            Text(label).font(.listr(13)).foregroundStyle(palette.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// Whole weeks under the names of their days; the last row holds today.
private struct ActivityDots: View {
    @Environment(ListeningStatsStore.self) private var stats
    @Environment(\.palette) private var palette

    let today: Date

    var body: some View {
        let calendar = Calendar.current
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        Grid(horizontalSpacing: 0, verticalSpacing: 6) {
            GridRow {
                ForEach(0..<7, id: \.self) { weekday in
                    Text((calendar.date(byAdding: .day, value: weekday, to: thisWeek) ?? today).formatted(.dateTime.weekday(.abbreviated)))
                        .font(.listr(12))
                        .foregroundStyle(palette.secondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                }
            }
            ForEach(0..<5, id: \.self) { week in
                GridRow {
                    ForEach(0..<7, id: \.self) { weekday in
                        dot(calendar.date(byAdding: .day, value: (week - 4) * 7 + weekday, to: thisWeek) ?? today)
                    }
                }
            }
        }
    }

    private func dot(_ day: Date) -> some View {
        let isAhead = day > today
        let seconds = stats.seconds(on: day)
        let listened = seconds >= 60
        // An hour or more is the biggest dot.
        let size = listened ? 9 + 25 * min(seconds / 3600, 1) : 5
        let label = "\(day.formatted(.dateTime.day().month(.wide))): \(listened ? seconds.listrSpoken : "nothing")"

        return Circle()
            .fill(listened ? palette.text : palette.text.opacity(0.18))
            .frame(width: size, height: size)
            .opacity(isAhead ? 0 : 1)
            .frame(maxWidth: .infinity)
            .frame(height: 58)
            .overlay {
                if Calendar.current.isDate(day, inSameDayAs: today) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(palette.rule)
                }
            }
            .help(isAhead ? "" : label)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityHidden(isAhead)
    }
}
