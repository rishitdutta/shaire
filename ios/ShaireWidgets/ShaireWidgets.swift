import WidgetKit
import SwiftUI

private let appGroupId = "group.com.example.shaire"

struct ShaireFriendSlot: Codable, Identifiable {
    let id: String
    let name: String
    let firstName: String
    let initials: String
    let isCustom: Bool
    let linkedUserId: String
    let formattedBalance: String
    let balanceDirection: String
}

struct ShaireWidgetEntry: TimelineEntry {
    let date: Date
    let signedIn: Bool
    let youGet: String
    let youOwe: String
    let netSummary: String
    let liveEventId: String
    let liveEventGroupId: String
    let liveEventLabel: String
    let liveEventCurrency: String
    let friends: [ShaireFriendSlot]
}

struct ShaireTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShaireWidgetEntry {
        ShaireWidgetEntry(
            date: Date(),
            signedIn: true,
            youGet: "₹450.00",
            youOwe: "₹120.00",
            netSummary: "+₹330.00",
            liveEventId: "",
            liveEventGroupId: "",
            liveEventLabel: "",
            liveEventCurrency: "",
            friends: [
                ShaireFriendSlot(id: "1", name: "Alice", firstName: "Alice", initials: "A", isCustom: false, linkedUserId: "", formattedBalance: "+₹250", balanceDirection: "positive"),
                ShaireFriendSlot(id: "2", name: "Bob", firstName: "Bob", initials: "B", isCustom: false, linkedUserId: "", formattedBalance: "-₹120", balanceDirection: "negative"),
            ]
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ShaireWidgetEntry) -> Void) {
        completion(loadEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ShaireWidgetEntry>) -> Void) {
        let entry = loadEntry()
        let nextUpdate = Calendar.current.date(byAdding: .minute, value: 30, to: Date()) ?? Date()
        completion(Timeline(entries: [entry], policy: .after(nextUpdate)))
    }

    private func loadEntry() -> ShaireWidgetEntry {
        let defaults = UserDefaults(suiteName: appGroupId)
        let signedIn = defaults?.bool(forKey: "shaire_signed_in") ?? false
        let youGet = defaults?.string(forKey: "shaire_you_get") ?? "₹0.00"
        let youOwe = defaults?.string(forKey: "shaire_you_owe") ?? "₹0.00"
        let netSummary = defaults?.string(forKey: "shaire_net_summary") ?? "All settled"
        let liveEventId = defaults?.string(forKey: "shaire_live_event_id") ?? ""
        let liveEventGroupId = defaults?.string(forKey: "shaire_live_event_group_id") ?? ""
        let liveEventLabel = defaults?.string(forKey: "shaire_live_event_label") ?? ""
        let liveEventCurrency = defaults?.string(forKey: "shaire_live_event_currency") ?? ""
        var friends: [ShaireFriendSlot] = []
        if let raw = defaults?.string(forKey: "shaire_pinned_friends_json"),
           let data = raw.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([ShaireFriendSlot].self, from: data) {
            friends = decoded
        }
        return ShaireWidgetEntry(
            date: Date(),
            signedIn: signedIn,
            youGet: youGet,
            youOwe: youOwe,
            netSummary: netSummary,
            liveEventId: liveEventId,
            liveEventGroupId: liveEventGroupId,
            liveEventLabel: liveEventLabel,
            liveEventCurrency: liveEventCurrency,
            friends: friends
        )
    }
}

struct AddExpenseWidgetView: View {
    let entry: ShaireWidgetEntry

    private var liveEventURL: URL? {
        guard entry.signedIn,
              !entry.liveEventId.isEmpty,
              !entry.liveEventGroupId.isEmpty,
              !entry.liveEventLabel.isEmpty else {
            return nil
        }
        var comps = URLComponents()
        comps.scheme = "shaire"
        comps.host = "add-expense"
        var items = [
            URLQueryItem(name: "groupId", value: entry.liveEventGroupId),
            URLQueryItem(name: "eventId", value: entry.liveEventId),
            URLQueryItem(name: "eventName", value: entry.liveEventLabel),
        ]
        if !entry.liveEventCurrency.isEmpty {
            items.append(URLQueryItem(name: "eventCurrency", value: entry.liveEventCurrency))
        }
        comps.queryItems = items
        return comps.url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Shaire")
                    .font(.headline)
                Spacer()
                Text(entry.signedIn ? entry.netSummary : "Sign in")
                    .font(.caption.bold())
                    .foregroundColor(entry.netSummary.hasPrefix("-") ? .red : Color(red: 0.28, green: 0.45, blue: 0.15))
            }

            if entry.signedIn {
                HStack {
                    VStack(alignment: .leading) {
                        Text("You get").font(.caption2).foregroundColor(.secondary)
                        Text(entry.youGet).font(.subheadline.bold())
                    }
                    Spacer()
                    VStack(alignment: .trailing) {
                        Text("You owe").font(.caption2).foregroundColor(.secondary)
                        Text(entry.youOwe).font(.subheadline.bold())
                    }
                }
                .padding(8)
                .background(Color.secondary.opacity(0.12))
                .cornerRadius(10)

                if let eventUrl = liveEventURL {
                    Link(destination: eventUrl) {
                        HStack {
                            Text("Live: \(entry.liveEventLabel)")
                                .font(.caption2.bold())
                                .lineLimit(1)
                            Spacer()
                            Text("+ Add")
                                .font(.caption2.bold())
                                .foregroundColor(Color(red: 0.28, green: 0.45, blue: 0.15))
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(8)
                    }
                }
            }

            HStack(spacing: 8) {
                Link(destination: URL(string: "shaire://add-expense")!) {
                    Label("Add Expense", systemImage: "plus")
                        .font(.caption.bold())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color(red: 0.60, green: 0.81, blue: 0.44))
                        .foregroundColor(Color(red: 0.08, green: 0.21, blue: 0.11))
                        .cornerRadius(10)
                }
                Link(destination: URL(string: "shaire://add-expense?scan=true")!) {
                    Image(systemName: "doc.text.viewfinder")
                        .padding(8)
                        .background(Color.secondary.opacity(0.15))
                        .cornerRadius(10)
                }
            }
        }
        .padding(12)
    }
}

struct QuickFriendsWidgetView: View {
    let entry: ShaireWidgetEntry

    private func friendURL(_ friend: ShaireFriendSlot) -> URL {
        var comps = URLComponents()
        comps.scheme = "shaire"
        comps.host = "quick-expense"
        var items = [
            URLQueryItem(name: "friendId", value: friend.id),
            URLQueryItem(name: "name", value: friend.name),
            URLQueryItem(name: "isCustom", value: friend.isCustom ? "true" : "false"),
        ]
        if !friend.linkedUserId.isEmpty {
            items.append(URLQueryItem(name: "linkedUserId", value: friend.linkedUserId))
        }
        comps.queryItems = items
        return comps.url ?? URL(string: "shaire://configure-widgets")!
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quick Expense")
                    .font(.subheadline.bold())
                Spacer()
                Link(destination: URL(string: "shaire://configure-widgets")!) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption)
                }
            }

            if !entry.signedIn || entry.friends.isEmpty {
                Link(destination: URL(string: "shaire://configure-widgets")!) {
                    Text(entry.signedIn ? "Tap to select friends" : "Sign in to Shaire")
                        .font(.caption)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.secondary.opacity(0.12))
                        .cornerRadius(10)
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(entry.friends.prefix(4)) { friend in
                        Link(destination: friendURL(friend)) {
                            HStack(spacing: 6) {
                                Text(friend.initials)
                                    .font(.caption2.bold())
                                    .frame(width: 24, height: 24)
                                    .background(Color(red: 0.73, green: 0.89, blue: 0.64))
                                    .foregroundColor(Color(red: 0.08, green: 0.21, blue: 0.11))
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(friend.firstName)
                                        .font(.caption.bold())
                                        .lineLimit(1)
                                    Text(friend.formattedBalance)
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .background(Color.secondary.opacity(0.12))
                            .cornerRadius(10)
                        }
                    }
                }
            }
        }
        .padding(12)
    }
}

struct ShaireAddExpenseWidget: Widget {
    let kind: String = "ShaireAddExpenseWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ShaireTimelineProvider()) { entry in
            AddExpenseWidgetView(entry: entry)
        }
        .configurationDisplayName("Add Expense")
        .description("Check balances and add or scan an expense quickly.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ShaireQuickFriendsWidget: Widget {
    let kind: String = "ShaireQuickFriendsWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ShaireTimelineProvider()) { entry in
            QuickFriendsWidgetView(entry: entry)
        }
        .configurationDisplayName("Quick Friends")
        .description("Tap a pinned friend to log a quick expense.")
        .supportedFamilies([.systemMedium])
    }
}

@main
struct ShaireWidgetsBundle: WidgetBundle {
    var body: some Widget {
        ShaireAddExpenseWidget()
        ShaireQuickFriendsWidget()
    }
}
