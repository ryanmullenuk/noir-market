import SwiftUI
import WidgetKit

// Home Screen and Lock Screen widget: the run in progress, and today's Daily Challenge.

private enum Ink {
    static let black = Color(red: 0.03, green: 0.03, blue: 0.035)
    static let green = Color(red: 0x29 / 255, green: 1, blue: 0x85 / 255)
    static let amber = Color(red: 0xF5 / 255, green: 0xBD / 255, blue: 0x4D / 255)
    static let red = Color(red: 1, green: 0x4D / 255, blue: 0x4D / 255)
    static let paper = Color(white: 0.92)
    static let dim = Color(white: 0.55)
}

struct NoirEntry: TimelineEntry {
    let date: Date
    let run: WidgetSnapshot?
    let twist: DailyTwist
    let best: Int?
    let streak: Int
    let next: Date
}

struct NoirProvider: TimelineProvider {
    func placeholder(in context: Context) -> NoirEntry {
        NoirEntry(date: .now, run: WidgetSnapshot(day: 12, maxDay: 30, city: "Manchester", worth: 84_300, cash: 12_450, heat: 34, health: 88, mode: "standard", updated: .now),
                  twist: .policeStrike, best: 182_000, streak: 3, next: Daily.next())
    }

    func getSnapshot(in context: Context, completion: @escaping (NoirEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : entry(at: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NoirEntry>) -> Void) {
        // Refresh at midnight UTC for the new Daily; the app reloads it whenever the run changes.
        let next = Daily.next()
        completion(Timeline(entries: [entry(at: .now), entry(at: next)], policy: .after(next)))
    }

    private func entry(at date: Date) -> NoirEntry {
        NoirEntry(date: date, run: WidgetSnapshot.load(), twist: DailyTwist.of(seed: Daily.seed(for: date)),
                  best: DailyLog.best(on: date), streak: DailyLog.streak(now: date), next: Daily.next(after: date))
    }
}

struct RunView: View {
    let run: WidgetSnapshot
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 2 : 4) {
            Text("DAY \(run.day)/\(run.maxDay)").font(.system(size: 11, weight: .heavy, design: .monospaced)).foregroundStyle(Ink.green)
            Text(run.city.uppercased()).font(.system(size: compact ? 12 : 14, weight: .bold)).foregroundStyle(Ink.paper).lineLimit(1).minimumScaleFactor(0.7)
            Spacer(minLength: 0)
            Text("NET WORTH").font(.system(size: 8, weight: .bold)).tracking(1).foregroundStyle(Ink.dim)
            Text(ShortMoney.format(run.worth)).font(.system(size: compact ? 22 : 26, weight: .heavy, design: .monospaced))
                .foregroundStyle(run.worth >= 0 ? Ink.green : Ink.red).lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 6) {
                Label("\(run.heat)%", systemImage: "flame.fill").foregroundStyle(run.heat >= 60 ? Ink.red : run.heat >= 30 ? Ink.amber : Ink.dim)
                Label("\(run.health)%", systemImage: "heart.fill").foregroundStyle(run.health <= 30 ? Ink.red : Ink.dim)
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct DailyView: View {
    let entry: NoirEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: "sun.max.fill")
                Text("TODAY’S DAILY")
            }
            .font(.system(size: 10, weight: .heavy)).tracking(0.8).foregroundStyle(Ink.amber)
            HStack(spacing: 6) {
                Image(systemName: entry.twist.symbol).font(.system(size: 13, weight: .semibold))
                Text(entry.twist.title).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(Ink.paper)
            Spacer(minLength: 0)
            if let best = entry.best {
                Text("BEST TODAY").font(.system(size: 8, weight: .bold)).tracking(1).foregroundStyle(Ink.dim)
                Text(ShortMoney.format(best)).font(.system(size: 20, weight: .heavy, design: .monospaced)).foregroundStyle(Ink.amber)
            } else {
                Text("Not played yet").font(.system(size: 12, weight: .semibold)).foregroundStyle(Ink.paper)
            }
            HStack(spacing: 4) {
                if entry.streak > 0 { Text("🔥\(entry.streak)") }
                Text("new in")
                Text(entry.next, style: .timer).monospacedDigit()
            }
            .font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(Ink.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct NoirWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NoirEntry

    var body: some View {
        switch family {
        case .systemMedium:
            HStack(spacing: 14) {
                if let run = entry.run { RunView(run: run) } else { idle }
                Rectangle().fill(Ink.dim.opacity(0.3)).frame(width: 1)
                DailyView(entry: entry)
            }
        case .accessoryRectangular:
            VStack(alignment: .leading, spacing: 1) {
                if let run = entry.run {
                    Text("NOIR · DAY \(run.day)/\(run.maxDay)").font(.system(size: 12, weight: .heavy))
                    Text("\(ShortMoney.format(run.worth)) · \(run.city)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text("Heat \(run.heat)%").font(.system(size: 11))
                } else {
                    Text("NOIR · DAILY").font(.system(size: 12, weight: .heavy))
                    Text(entry.twist.title).font(.system(size: 13, weight: .semibold))
                    Text(entry.best.map { "Best \(ShortMoney.format($0))" } ?? "Not played yet").font(.system(size: 11))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        case .accessoryCircular:
            if let run = entry.run {
                Gauge(value: Double(run.day), in: 1...Double(max(2, run.maxDay))) {
                    Text("DAY")
                } currentValueLabel: { Text("\(run.day)") }
                .gaugeStyle(.accessoryCircular)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 0) {
                        Image(systemName: entry.twist.symbol).font(.system(size: 14, weight: .semibold))
                        Text(entry.streak > 0 ? "🔥\(entry.streak)" : "DAILY").font(.system(size: 10, weight: .heavy))
                    }
                }
            }
        default:
            if let run = entry.run { RunView(run: run, compact: true) } else { DailyView(entry: entry) }
        }
    }

    private var idle: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("NOIR MARKET").font(.system(size: 12, weight: .heavy)).tracking(1).foregroundStyle(Ink.green)
            Spacer(minLength: 0)
            Text("No job on.").font(.system(size: 14, weight: .bold)).foregroundStyle(Ink.paper)
            Text("Tap to start one.").font(.system(size: 11)).foregroundStyle(Ink.dim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct NoirMarketWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "NoirMarketWidget", provider: NoirProvider()) { entry in
            NoirWidgetView(entry: entry)
                .containerBackground(for: .widget) {
                    ZStack {
                        Ink.black
                        RadialGradient(colors: [Ink.green.opacity(0.12), .clear], center: .topLeading, startRadius: 4, endRadius: 220)
                    }
                }
        }
        .configurationDisplayName("Noir Market")
        .description("Your run in progress, and today’s Daily Challenge.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

@main
struct NoirMarketWidgets: WidgetBundle {
    var body: some Widget { NoirMarketWidget() }
}
