import Foundation
import Testing
import UIKit
@testable import HermesHQNative

@MainActor
@Suite("Verification code AutoFill across chat, clarify, vault, and browser")
struct VerificationCodeAutoFillTests {
    @Test func detectsEmailSmsAndAuthenticatorVerificationPrompts() {
        let positives = [
            "Acme sent a 6-digit verification code to your email. Please enter it so I can finish signing in.",
            "I'm trying to log in to Example Shop — what's the SMS code they just sent?",
            "They texted a one-time code to your phone. Reply with the code to continue.",
            "Enter the 2FA code from your authenticator app.",
            "Please share the security code sent to your inbox.",
            "The site is asking for a login code (emailed to you).",
            "Can you send me the sign-in code?",
            "Waiting for the OTP sent to your email address.",
            "What is the 4-digit passcode sent via SMS?",
            "They emailed a code to verify your account — drop it here when it arrives.",
            "Please paste the authentication code so I can complete login.",
            "I need the confirmation code from your messages.",
            "What's the 6 digit code from your text?",
            "I'm logged in to the portal, but billing now asks for a verification code — can you share it?",
            // Asks directed at the user now, including a final paragraph after an explanation.
            "I've been sent a 6-digit code to your email, what is it?",
            "Enter the verification code Apple texted you",
            "Enter the 6-digit verification code sent to your email",
            "Apple just texted a 6-digit code to your phone.",
            "I opened the store dashboard and signed in with your password.\n\nApple just sent a 6-digit code to your iPhone. What's the code?",
            "Example Shop sent a verification code to your email.\n\nSend it over when it arrives and I'll finish.",
            "**Almost done:** the site is asking for the **6-digit code** sent to your phone. Paste it here.",
        ]
        for text in positives {
            #expect(VerificationCodePrompt.asksForCode(text), "Expected match for: \(text)")
        }
    }

    @Test func ignoresNonOtpCodeDiscussionsAndCompletedLogins() {
        let negatives = [
            "Can you send me the source code for that file?",
            "The server returned HTTP status code 502. Should I retry?",
            "What's the zip code for the delivery address?",
            "Do you have a promo code or discount code to apply at checkout?",
            "Please share the error code from the terminal output.",
            "Scan the QR code on the receipt?",
            "Here is the hex color code: #FFAA00. Want me to change it?",
            "The process exited with exit code 1. Want me to inspect the logs?",
            "Can you review this code snippet before I push?",
            "What's the country code for that phone number?",
            "I entered the verification code and I'm logged in now. Here are your recent orders.",
            "Verification succeeded and I signed in successfully to Example Shop.",
            "Good morning! How can I help you today?",
            "",
            // Explaining a future or hypothetical code step is not asking for one.
            "Heads up: Apple will send a verification code to your phone when I sign in tomorrow. Nothing to do yet.",
            "A 6-digit code might come up when I open the page. I'll tell you when it does.",
            "If Apple asks for a verification code later, it'll go to your iPhone.",
            "Next time you sign in you'll need to enter the verification code Apple sends.",
            "Apple sends a one-time code to your trusted devices whenever someone signs in.",
            "Here's how it works: Apple texts a verification code to your iPhone.\n\nWant me to start the sign-in now?",
            "Step 1: I open the site. Step 2: it sends a verification code to your email. Step 3: you paste it here.\n\nShould I go ahead?",
            "I sent the verification code you gave me. You're all set. Anything else?",
        ]
        for text in negatives {
            #expect(!VerificationCodePrompt.asksForCode(text), "Unexpected match for: \(text)")
        }
    }

    @Test func activeMessageIdTracksOnlyUnansweredAssistantCodePrompts() {
        let userAsk = ChatMessage(id: "u1", role: .user, parts: [.text("Log into Example Shop")], timestamp: nil, rowId: 1)
        let botCode = ChatMessage(id: "a1", role: .assistant,
                                  parts: [.text("Example Shop sent a verification code to your email. Please reply with the code.")],
                                  timestamp: nil, rowId: 2)
        let userReply = ChatMessage(id: "u2", role: .user, parts: [.text("482910")], timestamp: nil, rowId: 3)
        let botDone = ChatMessage(id: "a2", role: .assistant,
                                  parts: [.text("Thanks, I entered the verification code and I'm logged in now.")],
                                  timestamp: nil, rowId: 4)

        #expect(VerificationCodePrompt.activeMessageId(in: [userAsk]) == nil)
        #expect(VerificationCodePrompt.activeMessageId(in: [userAsk, botCode]) == "a1")
        #expect(VerificationCodePrompt.activeMessageId(in: [userAsk, botCode, userReply]) == nil)
        #expect(VerificationCodePrompt.activeMessageId(in: [userAsk, botCode, userReply, botDone]) == nil)
    }

    /// A tester's report: an explanation of a future 2FA step showed the bar, and it kept coming back.
    static let explainedTwoFactorStep =
        "Apple asks for your Apple ID password. After that, it sends a 6-digit code to your iPhone. That's the only code involved, and you don't have one yet."

    /// The same explanation inside a long reply whose final paragraphs are about something else (details invented).
    static let longExplanatoryReply = """
        No code yet, that was me getting ahead of myself. Here's what it's for.

        **What's left:** one form on the store website, the **App Privacy** label. It has to be done on the website, \
        signed in as your account.

        **Why a code might come up:** when I open the dashboard in the browser on my computer, Apple asks for \
        **your Apple ID password**. After that, it sends a **6-digit code to your iPhone**. That's the only code \
        involved, and you don't have one yet.

        **Easiest way to do it:** sign in yourself on any device and go to **Otto → App Privacy**. I'll give you the \
        exact answers to tap. Or tell me when you're free, and I'll open the page for you to sign in.

        **Tester:** no problem, it can wait. The beta link will be ready once Apple approves it, likely within a day.
        """

    @Test func explanatoryMentionOfAFutureCodeNeverShowsTheBar() {
        #expect(!VerificationCodePrompt.asksForCode(Self.explainedTwoFactorStep))
        #expect(!VerificationCodePrompt.asksForCode(Self.longExplanatoryReply))
        // Paragraphs joined by single line breaks, and the explanation as the last paragraph, still don't count.
        #expect(!VerificationCodePrompt.asksForCode(Self.longExplanatoryReply.replacingOccurrences(of: "\n\n", with: "\n")))
        #expect(!VerificationCodePrompt.asksForCode("Here's the plan.\n\n" + Self.explainedTwoFactorStep))

        let user = ChatMessage(id: "u1", role: .user, parts: [.text("Is there a code I need to send you?")], timestamp: nil, rowId: 1)
        let reply = ChatMessage(id: "a1", role: .assistant, parts: [.text(Self.longExplanatoryReply)], timestamp: nil, rowId: 2)
        #expect(VerificationCodePrompt.activeMessage(in: [user, reply]) == nil)
    }

    @Test func codeMentionedOnlyBeforeTheFinalAskDoesNotCount() {
        let reply = "Example Shop sent a verification code to your email earlier.\n\nI've finished the export. Want the CSV too?"
        #expect(!VerificationCodePrompt.asksForCode(reply))
    }

    @Test func dismissalsPersistByMessageIdAndByWords() throws {
        let suite = "VerificationCodeDismissalsTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let ask = "Example Shop sent a verification code to your email. Please reply with the code."
        let store = VerificationCodeDismissals(defaults: defaults)
        #expect(!store.isDismissed(scope: "acct|default|s1", messageId: "stream-1", text: ask))
        store.dismiss(scope: "acct|default|s1", messageId: "stream-1", text: ask)

        // A fresh store (the chat reopened, the app relaunched) still knows it.
        let reopened = VerificationCodeDismissals(defaults: defaults)
        #expect(reopened.isDismissed(scope: "acct|default|s1", messageId: "stream-1", text: ask))
        // The streamed reply was persisted under a new id: its words still match, spacing aside.
        #expect(reopened.isDismissed(scope: "acct|default|s1", messageId: "row-42", text: ask.replacingOccurrences(of: ". ", with: ".\n")))
        // A different ask in another chat is not dismissed.
        #expect(!reopened.isDismissed(scope: "acct|default|s2", messageId: "row-7", text: "What's the SMS code they just sent?"))
        #expect(VerificationCodeDismissals.fingerprint(ask) == VerificationCodeDismissals.fingerprint("  " + ask + "\n"))

        // Capped: the oldest entries go first.
        for i in 0..<(VerificationCodeDismissals.cap) {
            reopened.dismiss(scope: "acct|default|s3", messageId: "m\(i)", text: "Enter the verification code \(i)")
        }
        #expect(reopened.entries.count == VerificationCodeDismissals.cap)
        #expect(!reopened.isDismissed(scope: "acct|default|s1", messageId: "stream-1", text: ask))
        #expect(reopened.isDismissed(scope: "acct|default|s3", messageId: "m\(VerificationCodeDismissals.cap - 1)", text: "x"))
    }

    @Test func verificationCodeBannerDismissButtonTakesTrailingTouches() throws {
        let banner = VerificationCodeBanner(messageId: "a1")
        banner.frame = CGRect(x: 0, y: 0, width: 360, height: 44)
        banner.layoutIfNeeded()
        var dismissed = 0
        banner.onDismiss = { dismissed += 1 }

        let hit = try #require(banner.hitTest(CGPoint(x: 352, y: 22), with: nil))
        #expect(hit.accessibilityIdentifier == "\(VerificationCodeBanner.identifier).dismiss")
        // Edges of the bar's height reach it too.
        #expect(banner.hitTest(CGPoint(x: 340, y: 1), with: nil)?.accessibilityIdentifier == "\(VerificationCodeBanner.identifier).dismiss")
        #expect(banner.hitTest(CGPoint(x: 120, y: 22), with: nil)?.accessibilityIdentifier != "\(VerificationCodeBanner.identifier).dismiss")

        banner.dismiss()
        #expect(dismissed == 1)
    }

    @Test func browserKeyFieldCodeSlotKeepsQuickTypeAutofillEnabled() {
        let codeField = BrowserKeyField(slot: .code, name: "Ivy")
        #expect(codeField.textContentType == .oneTimeCode)
        #expect(codeField.autocorrectionType == .default)
        #expect(codeField.keyboardType == .asciiCapable)
    }

    @Test func questionDockUsesOneTimeCodeTextFieldForVerificationQuestions() throws {
        let otpQuestion = ClarifyQuestion(qid: "q0", question: "Enter the 6-digit verification code sent to your email",
                                          choices: nil, multiSelect: false)
        let otpPage = QuestionPageView(question: otpQuestion, stage: ClarifyStage(), last: true)
        let otpField = try #require(otpPage.answerField)
        let nativeField = try #require(otpField.codeField)
        #expect(otpField.oneTimeCode)
        #expect(nativeField.textContentType == .oneTimeCode)
        #expect(nativeField.autocorrectionType == .default)
        #expect(nativeField.keyboardType == .asciiCapable)
        #expect(otpField.textView.isHidden)

        var updated: ClarifyStage?
        var returned = false
        otpPage.onStage = { updated = $0 }
        otpPage.onReturn = { returned = true }
        nativeField.text = "842910"
        nativeField.sendActions(for: .editingChanged)
        #expect(updated?.draft == "842910")
        #expect(otpField.text == "842910")
        _ = otpPage.textFieldShouldReturn(nativeField)
        #expect(returned)

        let normalQuestion = ClarifyQuestion(qid: "q1", question: "Which branch should I deploy?", choices: nil, multiSelect: false)
        let normalPage = QuestionPageView(question: normalQuestion, stage: ClarifyStage(), last: true)
        let normalField = try #require(normalPage.answerField)
        #expect(!normalField.oneTimeCode)
        #expect(normalField.codeField == nil)
        #expect(!normalField.textView.isHidden)
        #expect(normalField.textView.textContentType == nil)
    }

    @Test func verificationCodeBannerConfiguresOneTimeCodeFieldAndSubmits() {
        let banner = VerificationCodeBanner(messageId: "a1")
        #expect(banner.codeField.textContentType == .oneTimeCode)
        #expect(banner.codeField.autocorrectionType == .default)
        #expect(banner.codeField.keyboardType == .asciiCapable)
        #expect(banner.codeField.returnKeyType == .send)
        #expect(!banner.isSendEnabled)

        var sent: [String] = []
        var dismissed = false
        banner.onSend = { sent.append($0) }
        banner.onDismiss = { dismissed = true }

        banner.codeField.text = "  482910 \n"
        banner.codeField.sendActions(for: .editingChanged)
        #expect(banner.isSendEnabled)

        _ = banner.textFieldShouldReturn(banner.codeField)
        #expect(sent == ["482910"])
        #expect(banner.codeField.text?.isEmpty == true)
        #expect(!banner.isSendEnabled)
        #expect(!dismissed)
    }

    @Test func composerOneTimeCodeHintAppliesOnlyWhileEmpty() {
        let composer = ComposerView(frame: CGRect(x: 0, y: 0, width: 390, height: 100))
        #expect(composer.textView.textContentType == nil)
        composer.setOneTimeCodeHint(true)
        #expect(composer.textView.textContentType == UITextContentType.oneTimeCode)
        composer.text = "Use my other email"
        #expect(composer.textView.textContentType == nil)
        composer.text = ""
        #expect(composer.textView.textContentType == UITextContentType.oneTimeCode)
        composer.setOneTimeCodeHint(false)
        #expect(composer.textView.textContentType == nil)
    }
}
