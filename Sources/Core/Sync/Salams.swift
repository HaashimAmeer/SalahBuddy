import Foundation
import Supabase

/// "Say salam" (2026-11-27) — a circle-mate's one-time welcome to someone who
/// just joined. Backend: 20261127000400_salams.sql + `notify` kind "salam".
///
/// Replaces the demo's "+5 XP welcome", which sent nothing. No XP is involved:
/// XP only comes from praying, so the circle's race stays fair.
///
/// Received salams show as one card on Today ("Amira and Harun welcomed you
/// 💛") until dismissed; sent ones let the popup say "Sent".
@MainActor
final class Salams: ObservableObject {
    static let shared = Salams()

    struct Received: Equatable, Decodable {
        let sender_id: UUID
        let created_at: Date
    }

    @Published private(set) var received: [Received] = []
    /// Newest salam the person has dismissed the card for.
    @Published private(set) var dismissedThrough: Date
    private static let dismissedKey = "salamsDismissedThrough"

    init() {
        let t = UserDefaults.standard.double(forKey: Self.dismissedKey)
        dismissedThrough = Date(timeIntervalSince1970: t)
    }

    /// Ones not yet dismissed, newest first.
    var unseen: [Received] { received.filter { $0.created_at > dismissedThrough } }

    func dismiss() {
        guard let newest = received.map(\.created_at).max() else { return }
        dismissedThrough = newest
        UserDefaults.standard.set(newest.timeIntervalSince1970, forKey: Self.dismissedKey)
    }

    /// Launch, foreground, and when a salam push lands.
    func refresh() async {
        guard let me = CircleService.sessionUserID() else { received = []; return }
        do {
            let rows: [Received] = try await Supa.client.from("salams")
                .select("sender_id,created_at")
                .eq("recipient_id", value: me.uuidString)
                .order("created_at", ascending: false)
                .limit(20)
                .execute().value
            received = rows
        } catch {
            // Offline or table not deployed yet: keep what we had.
        }
    }

    /// Send a salam. True when it reached the server (or was already sent);
    /// in demo mode nothing leaves the phone and this is simply true.
    @discardableResult
    func send(to member: CircleMember) async -> Bool {
        let outcome = await PushRegistrar.shared.salam(member: member)
        switch outcome {
        case .failed: return false
        default: return true
        }
    }

    /// "Amira", "Amira and Harun", "Amira, Harun and 2 others".
    static func names(_ list: [String]) -> String {
        switch list.count {
        case 0: return ""
        case 1: return list[0]
        case 2: return "\(list[0]) and \(list[1])"
        case 3: return "\(list[0]), \(list[1]) and \(list[2])"
        default: return "\(list[0]), \(list[1]) and \(list.count - 2) others"
        }
    }
}
