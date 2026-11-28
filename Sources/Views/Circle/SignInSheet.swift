import AuthenticationServices
import SwiftUI

/// The one moment v4 asks for an account (SPEC-V4 §1).
///
/// The ask arrives after the app has already been completely useful with no
/// account at all, so the copy carries its whole justification in one honest
/// sentence: a circle lives on other people's phones, so it has to know who
/// you are — and nothing about your prayers leaves this phone until you join
/// one. Everything else on this screen is that promise, spelled out.
struct SignInSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                VStack(spacing: 6) {
                    Text("👋")
                        .font(.system(size: 34))
                    Text("One quick sign-in")
                        .font(Theme.sans(24, .bold))
                        .foregroundStyle(Theme.inkDeep)
                    Text("Back up your journey and pray with real friends.")
                        .font(Theme.sans(16, .medium))
                        .foregroundStyle(Theme.inkMuted)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                SignInPanel(skipTitle: "Skip for now", onSkip: { dismiss() },
                            onSignedIn: { _ in dismiss() })
            }
            .padding(.horizontal, 24)
            // Clear the floating tab bar, so "Skip for now" is never under it.
            .padding(.bottom, 96)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxWidth: .infinity)
        .background(Theme.bg)
    }
}

/// The promises + the two provider buttons + a skip, shared by the sign-in
/// sheet and onboarding's "Save your progress" step (2026-11-27), so there is
/// one sign-in everywhere.
///
/// `onSignedIn` runs after the session is adopted and the circle looked up,
/// and is told whether this account already had a circle.
struct SignInPanel: View {
    var skipTitle: String
    /// One line under the skip button saying what skipping costs; nil hides it.
    var skipNote: String? = "You can sign in any time from Settings."
    /// Onboarding puts the skip in its own footer, where Continue sits on
    /// every other step, so it can hide it here.
    var showsSkip: Bool = true
    /// Onboarding draws the promises in its content and the buttons in its
    /// footer, so one panel can show either half.
    enum Parts { case all, promises, buttons }
    var parts: Parts = .all
    var onSkip: () -> Void
    var onSignedIn: (_ hadCircle: Bool) -> Void

    @EnvironmentObject private var auth: AuthService
    @EnvironmentObject private var circleService: CircleService

    /// Apple's request is stamped with the HASHED nonce and hands back the RAW
    /// one; it is held here between `onRequest` and `onCompletion` because
    /// those are two separate callbacks of the same button.
    @State private var rawNonce: String = ""
    @State private var notice: CircleNotice?

    var body: some View {
        VStack(spacing: 16) {
            if parts != .buttons { promises }
            if parts != .promises {
                if let notice {
                    CircleNoticeCard(notice: notice)
                }
                VStack(spacing: 12) {
                    appleButton
                    googleButton
                }
            }
            // The way out, said plainly once (2026-11-27): a real button,
            // and one line on what skipping costs — instead of a grey "Not
            // now" and a footnote floating under it.
            if showsSkip { VStack(spacing: 6) {
                Button(action: onSkip) {
                    Text(skipTitle)
                        .font(Theme.sans(16, .bold))
                        .foregroundStyle(Theme.inkDeep)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.pressable)
                if let skipNote {
                    Label(skipNote, systemImage: "lock.fill")
                        .font(Theme.sans(13, .medium))
                        .foregroundStyle(Theme.inkMuted)
                        .labelStyle(.titleAndIcon)
                }
            } }
        }
    }

    // MARK: - Copy

    private struct Promise: Identifiable {
        let icon: String
        let title: String
        let detail: String
        var id: String { title }
    }

    /// Deliberately specific: what travels, where, and how to stop it.
    private static let promiseItems: [Promise] = [
        Promise(icon: "arrow.triangle.2.circlepath.icloud",
                title: "Never lose your progress",
                detail: "Prayers, XP, streak and badges come back on any phone."),
        Promise(icon: "photo.on.rectangle",
                title: "Your photos stay yours",
                detail: "Backed up to your own iCloud, not our servers."),
        Promise(icon: "person.2",
                title: "Pray with real friends",
                detail: "Your circle sees your name and what you post."),
    ]

    private var promises: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(Self.promiseItems) { promise in
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: promise.icon)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.green)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Theme.greenSoft))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(promise.title)
                            .font(Theme.sans(17, .bold))
                            .foregroundStyle(Theme.inkDeep)
                        Text(promise.detail)
                            .font(Theme.sans(14.5, .medium))
                            .foregroundStyle(Theme.inkMuted)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    // MARK: - Buttons

    private var appleButton: some View {
        SignInWithAppleButton(.continue) { request in
            // Hashed nonce to the provider, raw nonce back to us — stamped
            // together so the two halves cannot be swapped by a call site.
            rawNonce = AuthService.prepareAppleRequest(request)
        } onCompletion: { result in
            handleApple(result)
        }
        .signInWithAppleButtonStyle(.black)
        .frame(height: 48)
        .clipShape(Capsule())
        .disabled(auth.isWorking)
        .opacity(auth.isWorking ? 0.55 : 1)
    }

    /// Google's own light button (2026-11-27): white, a #747775 hairline,
    /// #1F1F1F label and the four-colour "G" — the branding guidelines'
    /// standard look, in the same pill and size as Apple's (Apple requires
    /// its button be at least as prominent as any other).
    private var googleButton: some View {
        Button {
            Task { await runGoogleSignIn() }
        } label: {
            HStack(spacing: 10) {
                Image("GoogleG")
                    .resizable()
                    .frame(width: 20, height: 20)
                Text("Continue with Google")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color(hex: 0x1F1F1F))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 48)
            .background(Capsule().fill(.white))
            .overlay(Capsule().strokeBorder(Color(hex: 0x747775), lineWidth: 1))
        }
        .buttonStyle(.pressable)
        .disabled(auth.isWorking)
        .opacity(auth.isWorking ? 0.55 : 1)
        .accessibilityLabel("Continue with Google")
    }

    // MARK: - Sign-in

    private func handleApple(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            notice = CircleNotice.forSignIn(error)
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                notice = CircleNotice(CircleError.from(SignInError.missingIdentityToken))
                return
            }
            let nonce: String = rawNonce
            Task { await runAppleSignIn(credential: credential, rawNonce: nonce) }
        }
    }

    @MainActor
    private func runAppleSignIn(credential: ASAuthorizationAppleIDCredential,
                                rawNonce: String) async {
        notice = nil
        do {
            try await auth.signInWithApple(credential: credential, rawNonce: rawNonce)
            await finishSignIn()
        } catch {
            notice = CircleNotice.forSignIn(error)
        }
    }

    @MainActor
    private func runGoogleSignIn() async {
        notice = nil
        do {
            try await auth.signInWithGoogle()
            await finishSignIn()
        } catch {
            notice = CircleNotice.forSignIn(error)
        }
    }

    /// Sign-in changes who `CircleService` thinks we are, and only the service
    /// can turn that into a phase. `bootstrap()` adopts the session; the extra
    /// `refresh()` is what finds a circle this device has never mirrored —
    /// signing in on a NEW phone, where the membership exists only server-side.
    @MainActor
    private func finishSignIn() async {
        await circleService.bootstrap()
        if circleService.phase == .noCircle {
            await circleService.refresh()
        }
        // v4 Phase C FIX: "drains on successful sign-in" is one of the brief's
        // four drain triggers and it had no caller.
        await circleService.sync?.signedIn()
        onSignedIn(circleService.phase == .inCircle)
    }
}

// MARK: - Shared sheet furniture

/// The little grey handle every SalahBuddy sheet wears.

/// Something the app needs to say, said gently. Amber, never red — a full
/// circle or a mistyped code is a fact about the world, not a scolding.
///
/// Shared by all four circle sheets: each one keeps its OWN notice in `@State`
/// rather than reading `CircleService.lastError`, so a complaint can't outlive
/// the screen that caused it.
struct CircleNotice: Identifiable, Equatable {
    var title: String
    var message: String

    var id: String { title + "|" + message }

    init(title: String, message: String) {
        self.title = title
        self.message = message
    }

    init(_ error: CircleError) {
        self.title = error.title
        self.message = error.message
    }

    /// nil when the person simply backed out of a provider sheet — a cancelled
    /// sign-in is not news, and a banner about it reads as an accusation.
    static func forSignIn(_ error: any Error) -> CircleNotice? {
        if let signIn = error as? SignInError, signIn == .cancelled { return nil }
        // ASAuthorizationError.canceled is 1001. Spelled as literals for the
        // same reason AuthService spells Google's: the Clang importer renames
        // NS_ERROR_ENUM types, and a wrong guess only fails on CI.
        let nsError = error as NSError
        if nsError.domain == "com.apple.AuthenticationServices.AuthorizationError",
           nsError.code == 1001 {
            return nil
        }
        return CircleNotice(CircleError.from(error))
    }
}

struct CircleNoticeCard: View {
    let notice: CircleNotice

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Theme.amber)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title)
                    .font(Theme.sans(14, .bold))
                    .foregroundStyle(Theme.inkDeep)
                Text(notice.message)
                    .font(Theme.sans(12.5, .medium))
                    .foregroundStyle(Theme.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Theme.amber.opacity(0.12))
        )
    }
}
