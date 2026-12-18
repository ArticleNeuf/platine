import SwiftUI

extension Account: @MainActor PlaybackProfile {
    var profileName: String { name }
}

/// Avant tout accès à la discothèque, y compris les raccourcis de débogage.
struct ListeningStart: View {
    @Environment(Session.self) private var session

    var body: some View {
        ProfileStart(.listen, access: session.access, accounts: session.accounts, preferred: session.startID,
                     select: { account, gate in session.select(account, gate: gate) },
                     login: { session.showLogin() }) { account, side in
            ProfileInitials(name: account.name, side: side)
        }
        .id(session.revision)
    }
}

/// Cette branche remplace toute la navigation adulte, y compris le lecteur plein écran.
struct ChildListening: View {
    let account: Account
    let client: DroppedNeedle
    @Environment(Session.self) private var session
    @Environment(Player.self) private var player
    @State private var gate = ProfileGate()

    var body: some View {
        let multiple = session.accounts.count > 1
        ChildSpace(access: session.access, id: account.id, name: account.name, multiple: multiple,
                   switchProfile: { session.lock() }, changed: { session.accessChanged() }) { change, manage in
            ChildLibrary(switchProfile: {
                if multiple { change() }
                else { gate.authorize(session.access, parent: true) { session.addAccount() } }
            }, manage: manage)
        }
        .profilePrompts(gate)
        .environment(\.client, client)
        .id(session.revision)
        .task(id: session.revision) {
            player.connect(client)
            await session.refreshUser()
        }
    }
}

struct ListeningProfiles: View {
    @Environment(Session.self) private var session
    @State private var gate = ProfileGate()
    var add: (() -> Void)?
    var done: (() -> Void)?

    var body: some View {
        ProfilePage(.listen, access: session.access, accounts: session.accounts, current: session.current,
                    companions: session.companions, add: add, select: { lead, others in
            session.select(lead, companions: others, gate: gate, done: done)
        }) { account, side in
            AccountFace(account: account, side: side)
        }
        .profilePrompts(gate)
    }
}
