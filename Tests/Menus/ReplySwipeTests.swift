import Testing
import UIKit
@testable import HermesHQNative

@Suite("Reply swipe · right on any bubble quotes, left anywhere reveals times")
struct ReplySwipeTests {
    private func quotes(x: CGFloat, y: CGFloat = 0, inside: Bool = true,
                        eligible: Bool = true, windowX: CGFloat = 200) -> Bool {
        ReplySwipe.canBegin(velocity: CGPoint(x: x, y: y), insideBubble: inside,
                            canReply: eligible, windowX: windowX)
    }

    @Test func rightDragQuotesLeftDragNeverDoes() {
        #expect(quotes(x: 200))
        #expect(!quotes(x: -200))
    }

    @Test func rowFollowsTheFingerRightwardOnly() {
        #expect(ReplySwipe.pull(translationX: 90, width: 402) == 90)
        #expect(ReplySwipe.pull(translationX: -90, width: 402) == 0)
        #expect(ReplySwipe.pull(translationX: 500, width: 402) == 402)
    }

    @Test func thresholdArmsTheReply() {
        #expect(!ReplySwipe.isArmed(pull: ReplySwipe.threshold - 1))
        #expect(ReplySwipe.isArmed(pull: ReplySwipe.threshold))
        #expect(ReplySwipe.isArmed(pull: 200))
    }

    @Test func leftDragsPeekAndNeverOverlapWithReply() {
        let left = CGPoint(x: -200, y: 0)
        #expect(ReplySwipe.canPeek(velocity: left))
        #expect(!quotes(x: left.x))
        #expect(!ReplySwipe.canPeek(velocity: CGPoint(x: 200, y: 0)))
        #expect(!ReplySwipe.canPeek(velocity: CGPoint(x: -100, y: 200)), "a diagonal flick scrolls")
        #expect(!ReplySwipe.canPeek(velocity: CGPoint(x: -20, y: 0)), "a slow nudge is not a peek")
    }

    @Test func peekRailAndProgress() {
        #expect(TimestampPeek.rail(widestLabel: 0) == TimestampPeek.minRail)
        #expect(TimestampPeek.rail(widestLabel: 50) == 50 + TimestampPeek.gap * 2)
        #expect(TimestampPeek.rail(widestLabel: 1000) == TimestampPeek.maxRail)
        #expect(TimestampPeek.progress(translationX: 0, rail: 80) == 0)
        #expect(TimestampPeek.progress(translationX: -40, rail: 80) == 0.5)
        #expect(TimestampPeek.progress(translationX: -400, rail: 80) == 1)
        #expect(TimestampPeek.progress(translationX: 60, rail: 80) == 0)
        #expect(TimestampPeek.progress(translationX: -40, rail: 0) == 0)
    }

    @Test func peekTimeIsAClockTodayAndCarriesTheDayOtherwise() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        let now = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 20, minute: 0)))
        let today = try #require(cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 18, minute: 28)))
        let yesterday = try #require(cal.date(byAdding: .day, value: -1, to: today))
        #expect(TimestampPeek.label(today, now: now, calendar: cal) == ChatRowBuilder.clock(today))
        let older = TimestampPeek.label(yesterday, now: now, calendar: cal)
        #expect(older.hasPrefix("Yesterday"))
        #expect(older.hasSuffix(ChatRowBuilder.clock(yesterday)))
    }

    @Test func everyMessageCarriesItsTimeForThePeek() throws {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        let messages = [
            ChatMessage(id: "u", role: .user, parts: [.text("Hi")], timestamp: t0),
            ChatMessage(id: "a", role: .assistant, parts: [.text("Hello")], timestamp: t0.addingTimeInterval(30)),
        ]
        let input = ChatRowBuilder.Input(messages: messages, isRunning: false, botName: "Ivy", expanded: [], scope: "demo")
        let times = ChatRowBuilder.build(input).compactMap { row -> Date? in
            if case .bubble(let b) = row.kind { return b.peekTime } else { return nil }
        }
        #expect(times == [t0, t0.addingTimeInterval(30)])
    }

    @MainActor @Test func timestampRailRevealsSlidesTheRowAndResets() throws {
        for mine in [false, true] {
            let cell = try makeCell(mine: mine)
            let label = try #require(cell.subviews.compactMap { $0 as? UILabel }.first)
            #expect(!label.isHidden)
            #expect(label.alpha == 0)
            #expect(cell.timestampPeekText != nil)
            cell.setTimestampPeek(1, rail: 80)
            #expect(label.alpha == 1)
            #expect(cell.slideLeft == 80, "the whole row slides left, both authors")
            #expect(label.frame.maxX <= cell.bounds.maxX)
            cell.setTimestampPeek(0, rail: 80)
            #expect(label.alpha == 0)
            #expect(cell.slideLeft == 0)
        }
    }

    /// Build 116 on a phone: the times read upside down. The transcript table is flipped (newest at the bottom) and
    /// each cell's contentView is flipped back; the time hangs on the cell itself, so it needs the same counter-flip.
    @MainActor @Test func revealedTimeIsUprightAndLevelWithItsMessage() throws {
        for mine in [false, true] {
            let cell = try makeCell(mine: mine)
            let label = try #require(cell.subviews.compactMap { $0 as? UILabel }.first)
            cell.setTimestampPeek(1, rail: 80)
            #expect(cell.contentView.transform == CGAffineTransform(scaleX: 1, y: -1), "cells are flipped back in the inverted table")
            #expect(label.transform == cell.contentView.transform, "the time gets the same counter-flip as the message")
            let bubble = try #require(cell.contentView.subviews.first)
            let bubbleInCell = bubble.convert(bubble.bounds, to: cell)
            #expect(label.frame.minY >= bubbleInCell.minY - 1, "level with its own message, not the next one")
            #expect(label.frame.maxY <= bubbleInCell.maxY + 1)
            #expect(label.frame.width > 0 && label.frame.height > 0)
        }
    }

    @MainActor @Test func replyFeedbackSlidesRightAndUncoversTheLeadingEdge() throws {
        for mine in [false, true] {
            let cell = try makeCell(mine: mine)
            cell.debugHoldReplySwipe(pull: 96)
            #expect(cell.slideLeft == -96)
            let arrow = try #require(cell.subviews.first { $0.accessibilityIdentifier == "chat.swipe-reply" })
            #expect(arrow.alpha == 1)
            #expect(arrow.frame.midX < cell.bounds.midX)
            cell.prepareForReuse()
            #expect(cell.slideLeft == 0)
            #expect(arrow.alpha == 0)
        }
    }

    @MainActor @Test func voiceOverReplyTimeAndBubbleHitRoutingForBothAuthors() throws {
        let delegate = ReplyDelegate()
        for mine in [false, true] {
            let cell = try makeCell(mine: mine, delegate: delegate)
            let names = cell.accessibilityActionNamesByElement
            #expect(!names.isEmpty)
            #expect(names.allSatisfy { $0.contains("Reply") })
            let bubble = try #require(cell.contentView.subviews.first)
            let point = bubble.convert(CGPoint(x: bubble.bounds.midX, y: bubble.bounds.midY), to: cell)
            #expect(cell.claimsReplySwipe(at: point, velocity: CGPoint(x: 200, y: 0)))
            #expect(!cell.claimsReplySwipe(at: point, velocity: CGPoint(x: -200, y: 0)))
            let outside = cell.contentView.convert(CGPoint(x: mine ? 30 : 380, y: bubble.frame.midY), to: cell)
            #expect(!cell.claimsReplySwipe(at: outside, velocity: CGPoint(x: 200, y: 0)))
        }
    }

    @MainActor private func makeCell(mine: Bool, delegate: ChatCellDelegate? = nil) throws -> ChatBubbleCell {
        let message = ChatMessage(id: "demo-message", role: mine ? .user : .assistant,
                                  parts: [.text("Review option A.")], timestamp: Date(timeIntervalSince1970: 1_800_000_000))
        let input = ChatRowBuilder.Input(messages: [message], isRunning: false, botName: "Ivy", expanded: [], scope: "demo")
        let row = try #require(ChatRowBuilder.build(input).first { $0.isBubble })
        let layout = TextLayout.make(row, width: 402, style: ChatStyleCache.shared.style(for: .large))
        let cell = ChatBubbleCell(style: .default, reuseIdentifier: nil)
        cell.delegate = delegate
        cell.frame = CGRect(x: 0, y: 0, width: 402, height: layout.height)
        cell.configure(row, layout: layout)
        cell.layoutIfNeeded()
        return cell
    }

    @Test func scrollingNavigationAndUnquotableMessagesKeepTheirGestures() {
        #expect(!quotes(x: 200, y: 200))
        #expect(!quotes(x: 200, inside: false))
        #expect(!quotes(x: 200, eligible: false))
        #expect(!quotes(x: 200, windowX: 20))
    }

    @Test func replyYieldsTheLeftEdgeToBackSwipe() {
        #expect(!quotes(x: 200, windowX: 10))
        #expect(!quotes(x: 200, windowX: 24))
        #expect(quotes(x: 200, windowX: 25))
        // Respects asymmetric left safe area too.
        #expect(!ReplySwipe.canBegin(velocity: CGPoint(x: 200, y: 0), insideBubble: true, canReply: true, windowX: 60, safeLeading: 40))
        #expect(ReplySwipe.canBegin(velocity: CGPoint(x: 200, y: 0), insideBubble: true, canReply: true, windowX: 65, safeLeading: 40))
    }

    @MainActor @Test func replyPanWaitsForOtherScreenEdgePansForBothAuthors() throws {
        let edgePan = UIScreenEdgePanGestureRecognizer()   // e.g. the chat-list drawer's right edge
        for mine in [false, true] {
            let cell = try makeCell(mine: mine)
            let pan = cell.replyPanGesture
            #expect(cell.contentView.gestureRecognizers?.contains { $0 === pan } == true)
            #expect(pan.delegate?.gestureRecognizer?(pan, shouldRequireFailureOf: edgePan) == true)
        }
    }

    /// Build 116 on a phone: a right swipe on a message went Back to the agent list. iOS 26's full-screen Back swipe
    /// (`interactiveContentPopGestureRecognizer`) must wait for the reply pan to fail; the edge Back swipe keeps the
    /// leading strip (the reply pan never gets those touches), and the reply pan waits on neither (no cycle).
    @MainActor @Test func contentBackSwipeWaitsForTheReplyPan() throws {
        for mine in [false, true] {
            let screen = UIViewController()
            let nav = UINavigationController(rootViewController: UIViewController())
            nav.pushViewController(screen, animated: false)
            nav.loadViewIfNeeded()
            screen.loadViewIfNeeded()
            let cell = try makeCell(mine: mine)
            screen.view.addSubview(cell)
            let pan = cell.replyPanGesture
            let gate = try #require(pan.delegate)
            let contentPop = try #require(nav.interactiveContentPopGestureRecognizer)
            #expect(gate.gestureRecognizer?(pan, shouldBeRequiredToFailBy: contentPop) == true,
                    "the full-screen Back swipe waits for Reply on a message")
            #expect(gate.gestureRecognizer?(pan, shouldRequireFailureOf: contentPop) != true)
            if let edgePop = nav.interactivePopGestureRecognizer {
                #expect(gate.gestureRecognizer?(pan, shouldRequireFailureOf: edgePop) != true)
                #expect(gate.gestureRecognizer?(pan, shouldBeRequiredToFailBy: edgePop) != true)
            }
            #expect(gate.gestureRecognizer?(pan, shouldBeRequiredToFailBy: UIPanGestureRecognizer()) != true)
        }
    }
}

@MainActor private final class ReplyDelegate: ChatCellDelegate {
    func chatCellCanReply(rowId: String) -> Bool { true }
    func chatCellToggle(rowId: String) {}
    func chatCellToggleCode(rowId: String, block: Int) {}
    func chatCellOpenStep(rowId: String, index: Int) {}
    func chatCellOpen(url: URL) {}
    func chatCellCheckDelivery(rowId: String) {}
    func chatCellDismissError(rowId: String) {}
    func chatCellErrorDetails(rowId: String, details: String) {}
    func chatCellRetry(rowId: String) {}
    func chatCellChooseModel() {}
}
