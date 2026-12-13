// Detects when an agent is asking for a one-time verification code (email, SMS, or authenticator app) so the chat
// composer and question dock can offer a native `.oneTimeCode` AutoFill field above the keyboard.

import Foundation

nonisolated enum VerificationCodePrompt {
    /// Non-OTP uses of the word "code" that should never trigger the verification-code AutoFill bar.
    private static let nonOTPCodeTerms: [String] = [
        "source code", "exit code", "error code", "status code", "http code", "response code",
        "zip code", "postal code", "area code", "country code", "dialing code",
        "promo code", "promotional code", "discount code", "coupon code", "referral code", "voucher code",
        "qr code", "bar code", "barcode", "color code", "colour code", "hex code", "cheat code", "dress code",
        "codebase", "code block", "code snippet", "code review", "pseudo code", "pseudocode",
        "invite code", "invitation code", "gift code", "redeem code", "airport code", "swift code", "iban code",
        "morse code", "area-code", "zip-code",
    ]

    /// Direct phrases that unambiguously name a one-time login/verification code.
    private static let directPhrases: [String] = [
        "verification code",
        "one-time code",
        "one time code",
        "one-time passcode",
        "one time passcode",
        "one-time password",
        "one time password",
        "security code",
        "login code",
        "sign-in code",
        "sign in code",
        "signin code",
        "confirmation code",
        "authentication code",
        "auth code",
        "2fa code",
        "two-factor code",
        "two factor code",
        "mfa code",
        "sms code",
        "email code",
        "text message code",
        "authenticator code",
        "otp code",
        "verification pin",
        "login pin",
        "sign-in pin",
    ]

    /// Phrases that pair a generic "code" with delivery or an explicit request for the user to supply it.
    private static let contextualCodeAsks: [String] = [
        "sent a code",
        "sent you a code",
        "sent the code",
        "emailed a code",
        "emailed you a code",
        "texted a code",
        "texted you a code",
        "code sent to",
        "code was sent",
        "code has been sent",
        "code to your email",
        "code to your phone",
        "code to your inbox",
        "code via email",
        "code via sms",
        "code via text",
        "code by email",
        "code by sms",
        "code by text",
        "code from your email",
        "code from your sms",
        "code from your text",
        "code from your phone",
        "code from your messages",
        "code from your authenticator",
        "code in your email",
        "code in your inbox",
        "code in your messages",
        "code in your texts",
        "enter the code",
        "enter your code",
        "provide the code",
        "share the code",
        "send me the code",
        "send the code",
        "reply with the code",
        "paste the code",
        "give me the code",
        "what's the code",
        "what is the code",
        "need the code",
        "needs a code",
        "needs the code",
        "asking for a code",
        "asking for the code",
        "prompted for a code",
        "prompting for a code",
        "waiting for the code",
        "waiting for a code",
        "type the code",
        "input the code",
        "read me the code",
        "tell me the code",
    ]

    /// Request cues: the sentence asks the user, now, to hand over something (imperative, a direct question, a stated need).
    private static let requestCueRegexes: [NSRegularExpression] = ([
        #"\b(?:please|enter|type|paste|share|provide|input|forward)\b"#,
        #"\bsend (?:me|it|over|us|the|that|this|your)\b"#,
        #"\b(?:reply|respond) with\b"#,
        #"\b(?:give|tell|read) me\b"#,
        #"\bdrop it\b"#,
        #"\blet me know\b"#,
        #"\bwhat(?:'s| is| was) (?:the|it|that|your)\b"#,
        #"\b(?:i|we) (?:still |just )?need\b"#,
        #"\bneeds? (?:the|that|your|it)\b"#,
        #"\bwaiting (?:for|on)\b"#,
        #"\b(?:asking|prompting) (?:for|me|you)\b"#,
        #"\bcheck your\b"#,
        #"\b(?:can|could|would|will) you\b"#,
    ] as [String]).map { try! NSRegularExpression(pattern: $0) }

    /// A follow-up sentence without a code phrase must still be about the code ("What is it?", "Paste it here").
    private static let refersToCodeRegex = try! NSRegularExpression(pattern: #"\b(?:it|code|codes|otp|pin|passcode|digits)\b"#)

    /// Future, hypothetical or habitual framing: the agent is explaining a step, not asking for a code now. These veto a
    /// sentence even when it carries a request cue ("Next time you'll need to enter the verification code").
    private static let strongHedgeRegexes: [NSRegularExpression] = ([
        #"\bmight\b"#,
        #"\bmay\b(?! i\b)"#,
        #"\bwould\b(?! you\b)"#,
        #"\bcould\b(?! you\b)"#,
        #"\bnext time\b"#,
        #"\bin the future\b"#,
        #"\blater\b"#,
        #"\b(?:you'll|you will) (?:need|have|be asked|get|receive)\b"#,
        #"\bwill (?:ask|send|text|email|prompt|need)\b"#,
        #"\b(?:it|they|apple|google|the site)'ll (?:ask|send|text|email|prompt)\b"#,
        #"\busually\b"#,
        #"\btypically\b"#,
        #"\bnormally\b"#,
        #"\bevery time\b"#,
        #"\bwhenever\b"#,
        #"\bin case\b"#,
    ] as [String]).map { try! NSRegularExpression(pattern: $0) }

    /// Conditional or step-by-step framing ("After that, it sends a 6-digit code"): explanatory unless the same sentence
    /// also asks ("drop it here when it arrives" stays an ask).
    private static let weakHedgeRegexes: [NSRegularExpression] = ([
        #"\bif\b"#,
        #"\bwhen\b"#,
        #"\bonce\b"#,
        #"\bafter (?:that|you|i)\b"#,
        #"\bthen\b"#,
        #"\b(?:sends|asks for|texts|emails|prompts for)\b"#,
    ] as [String]).map { try! NSRegularExpression(pattern: $0) }

    /// A code that has just been delivered to the user ("Apple sent a code to your iPhone") is an implicit ask...
    private static let deliveredRegex = try! NSRegularExpression(pattern: #"\b(?:sent|emailed|texted|delivered)\b"#)
    /// ...unless it is the agent saying it used one ("I sent the verification code you gave me").
    private static let agentUsedCodeRegex = try! NSRegularExpression(
        pattern: #"\b(?:i|we)(?:'ve| have)? (?:just |already )?(?:sent|entered|typed|submitted|used|tried)\b"#)

    /// The user has no code to give yet ("you don't have one yet", "No code yet"): never an ask.
    private static let noCodeYetRegexes: [NSRegularExpression] = ([
        #"\b(?:don't|do not|won't|will not) (?:have|need|get) (?:one|a code|the code|any code|a verification code|it) yet\b"#,
        #"\b(?:don't|do not|won't|will not) (?:have|need) (?:one|a code|any code|a verification code)\b"#,
        #"\bno code\b"#,
        #"\bnothing to enter\b"#,
        #"\b(?:haven't|hasn't|have not|has not) (?:sent|asked for|texted|emailed)\b"#,
        #"\bnot (?:sent|needed) yet\b"#,
    ] as [String]).map { try! NSRegularExpression(pattern: $0) }

    private static let paragraphBreakRegex = try! NSRegularExpression(pattern: #"\n\s*\n"#)
    private static let sentenceBreakRegex = try! NSRegularExpression(pattern: #"(?<=[.!?:])\s+"#)

    /// Past-tense sign-in completion phrases; if present near the end with no follow-up ask, the agent already moved on.
    private static let completedPhrases: [String] = [
        "logged in successfully",
        "signed in successfully",
        "successfully logged in",
        "successfully signed in",
        "i'm logged in",
        "i am logged in",
        "i'm signed in",
        "i am signed in",
        "now logged in",
        "now signed in",
        "we're logged in",
        "we're signed in",
        "login succeeded",
        "sign-in succeeded",
        "verification succeeded",
        "verified successfully",
        "login complete",
        "sign-in complete",
    ]

    private static let digitCodeRegex = try! NSRegularExpression(pattern: #"\b[4-8][- ]?digit\s+(?:code|pin|passcode)\b"#)
    private static let otpWordRegex = try! NSRegularExpression(pattern: #"\botp\b"#)
    private static let passcodeWordRegex = try! NSRegularExpression(pattern: #"\bpasscode\b"#)

    /// Trims surrounding whitespace from a typed or AutoFilled code.
    static func normalize(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// True when `text` (an assistant reply or clarify question) is asking the user, now, for a verification/OTP code.
    ///
    /// Only the final ask counts: the code phrase must sit in the last paragraph (or the one before it when the last is
    /// a short follow-up like "Paste it here when it arrives."), in a sentence that asks now (a request cue, a question,
    /// or a code that was just sent) rather than explaining a future or hypothetical step. A tester's report: a long
    /// reply that explained "After that, it sends a 6-digit code to your iPhone ... you don't have one yet" showed the
    /// AutoFill bar.
    static func asksForCode(_ text: String) -> Bool {
        let window = askWindow(text)
        guard !window.isEmpty else { return false }
        let joined = window.joined(separator: " ")
        if noCodeYetRegexes.contains(where: { matches($0, in: joined) }) { return false }

        var pending = false
        var asking = false
        for sentence in window.flatMap(sentences) {
            if mentionsCode(sentence) {
                let strong = strongHedgeRegexes.contains { matches($0, in: sentence) }
                if hasRequestCue(sentence, mentions: true), !strong { asking = true; continue }
                if strong || weakHedgeRegexes.contains(where: { matches($0, in: sentence) }) { continue }
                if matches(deliveredRegex, in: sentence), !matches(agentUsedCodeRegex, in: sentence) { asking = true; continue }
                pending = true
            } else if pending, hasRequestCue(sentence, mentions: false),
                      !strongHedgeRegexes.contains(where: { matches($0, in: sentence) }) {
                asking = true
            }
        }
        guard asking else { return false }

        // If the agent already reports finishing sign-in and isn't asking a follow-up question, stay out of the way.
        if let completedRange = lastMatchRange(of: completedPhrases, in: joined) {
            let afterCompleted = joined[completedRange.upperBound...]
            let stillAsking = afterCompleted.contains("?")
                || directPhrases.contains { afterCompleted.contains($0) }
                || contextualCodeAsks.contains { afterCompleted.contains($0) }
            if !stillAsking { return false }
        }

        return true
    }

    /// The newest assistant message (id and plain text) when it is the latest turn, asks for a verification code, and
    /// the user hasn't replied after it yet; nil otherwise.
    static func activeMessage(in messages: [ChatMessage]) -> (id: String, text: String)? {
        guard let latest = messages.last(where: { $0.role == .user || $0.role == .assistant }),
              latest.role == .assistant else { return nil }
        let text = latest.parts.compactMap { part -> String? in
            if case .text(let s) = part { return s }
            return nil
        }.joined(separator: "\n")
        guard asksForCode(text) else { return nil }
        return (id: latest.id, text: text)
    }

    /// The latest message's id when the newest turn is an assistant message asking for a verification code (and the
    /// user hasn't replied after it yet); nil otherwise.
    static func activeMessageId(in messages: [ChatMessage]) -> String? {
        activeMessage(in: messages)?.id
    }

    /// Whether `sentence` names a one-time verification code (not a promo, zip, error or source code).
    private static func mentionsCode(_ sentence: String) -> Bool {
        let hasDirect = directPhrases.contains { sentence.contains($0) }
            || matches(digitCodeRegex, in: sentence)
            || (matches(otpWordRegex, in: sentence) && hasAuthOrDeliveryContext(sentence))
            || (matches(passcodeWordRegex, in: sentence) && hasAuthOrDeliveryContext(sentence))
        if hasDirect { return true }
        let stripped = stripNonOTPCodeTerms(sentence)
        return contextualCodeAsks.contains { stripped.contains($0) }
    }

    /// A question or request directed at the user. A sentence without a code phrase only counts when it is about the
    /// code ("What is it?"), so "Want me to start?" after an explanation never does.
    private static func hasRequestCue(_ sentence: String, mentions: Bool) -> Bool {
        let refers = mentions || matches(refersToCodeRegex, in: sentence)
        guard refers else { return false }
        return sentence.contains("?") || requestCueRegexes.contains { matches($0, in: sentence) }
    }

    /// The paragraphs the final ask can live in: the last one, plus the one before when the last is a short follow-up
    /// about the code with no code phrase of its own.
    private static func askWindow(_ text: String) -> [String] {
        let paragraphs = split(text, by: paragraphBreakRegex).map(canonical).filter { !$0.isEmpty }
        guard let last = paragraphs.last else { return [] }
        let lastSentences = sentences(last)
        if paragraphs.count > 1, last.count <= 200, !lastSentences.contains(where: mentionsCode),
           lastSentences.contains(where: { hasRequestCue($0, mentions: false) }) {
            return [paragraphs[paragraphs.count - 2], last]
        }
        return [last]
    }

    private static func sentences(_ paragraph: String) -> [String] {
        split(paragraph, by: sentenceBreakRegex).filter { !$0.isEmpty }
    }

    private static func split(_ text: String, by regex: NSRegularExpression) -> [String] {
        let ns = text as NSString
        var pieces: [String] = []
        var location = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            pieces.append(ns.substring(with: NSRange(location: location, length: match.range.location - location)))
            location = match.range.location + match.range.length
        }
        pieces.append(ns.substring(from: location))
        return pieces
    }

    private static func canonical(_ text: String) -> String {
        let folded = text
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2013}", with: "-")
            .replacingOccurrences(of: "\u{2014}", with: "-")
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .lowercased()
        let parts = folded.split(whereSeparator: { $0.isWhitespace })
        return parts.joined(separator: " ")
    }

    private static func matches(_ regex: NSRegularExpression, in text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func hasAuthOrDeliveryContext(_ text: String) -> Bool {
        let context = [
            "email", "inbox", "sms", "text", "phone", "message", "authenticator",
            "login", "log in", "sign in", "sign-in", "signin", "verify", "verification",
            "2fa", "mfa", "two-factor", "two factor", "account", "enter", "send", "share", "sent",
        ]
        return context.contains { text.contains($0) }
    }

    private static func stripNonOTPCodeTerms(_ text: String) -> String {
        var out = text
        for term in nonOTPCodeTerms {
            out = out.replacingOccurrences(of: term, with: " ")
        }
        return out
    }

    private static func lastMatchRange(of phrases: [String], in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for phrase in phrases {
            if let range = text.range(of: phrase, options: .backwards) {
                if best == nil || range.upperBound > best!.upperBound {
                    best = range
                }
            }
        }
        return best
    }
}
/// Verification-code bars the user dismissed (✕) or answered, remembered across relaunches so a bar never comes back
/// for the same message. Keyed two ways: the chat scope plus message id, and a fingerprint of the message's words (a
/// streamed reply's id changes when the gateway persists it, and a new chat's scope gains its stored id later).
nonisolated struct VerificationCodeDismissals {
    static let defaultsKey = "omni.verificationCode.dismissed.v1"
    /// Most recent entries kept (two per dismissal).
    static let cap = 200

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isDismissed(scope: String, messageId: String, text: String) -> Bool {
        let stored = Set(entries)
        return stored.contains(Self.idEntry(scope: scope, messageId: messageId)) || stored.contains(Self.textEntry(text))
    }

    func dismiss(scope: String, messageId: String, text: String) {
        let added = [Self.idEntry(scope: scope, messageId: messageId), Self.textEntry(text)]
        var list = entries.filter { !added.contains($0) }
        list.append(contentsOf: added)
        if list.count > Self.cap { list.removeFirst(list.count - Self.cap) }
        defaults.set(list, forKey: Self.defaultsKey)
    }

    var entries: [String] { defaults.stringArray(forKey: Self.defaultsKey) ?? [] }

    private static func idEntry(scope: String, messageId: String) -> String { "id|\(scope)|\(messageId)" }
    private static func textEntry(_ text: String) -> String { "text|\(fingerprint(text))" }

    /// A stable (cross-launch) FNV-1a hash of the message's words, whitespace-normalised so a streamed and a persisted
    /// copy of the same reply match.
    static func fingerprint(_ text: String) -> String {
        let words = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in words.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return String(hash, radix: 16)
    }
}
