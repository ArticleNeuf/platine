import SwiftUI

extension Account: @MainActor PlaybackProfile {
    var profileName: String { name }
}

struct ListeningProfiles: View {
    @Environment(Session.self) private var session
    var add: (() -> Void)?
    var done: (() -> Void)?

    var body: some View {
        ProfilePage(.listen, accounts: session.accounts, current: session.current, companions: session.companions,
                    add: add, select: { lead, others in
            if lead != session.current { session.use(lead) }
            guard session.current == lead else { return }
            session.setCompanions(others)
            done?()
        }) { account, side in
            AccountFace(account: account, side: side)
        }
    }
}
