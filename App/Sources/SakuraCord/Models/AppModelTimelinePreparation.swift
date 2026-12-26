import Foundation
import SakuraCordModels

extension AppModel {
    func messagePresentationChannel(_ channelID: ChannelID) -> Channel? {
        messagePresentationChannelsByID[channelID]
            ?? visibleChannels.first { $0.id == channelID }
    }

    /// A thread or forum post the account already knows, for presenting a
    /// link or mention to it. Rendering never fetches one.
    func messagePresentationThread(_ threadID: ChannelID) -> MessageThreadSummary? {
        if let thread = sidebarThread(threadID) { return thread }
        if let post = forumCataloguePosts.first(where: { $0.id == threadID })
            ?? forumPosts.first(where: { $0.id == threadID })
        {
            return post.thread
        }
        if let thread = inbox.threads[threadID] { return thread }
        // A thread started from a loaded message carries its summary.
        return messages.lazy.compactMap(\.thread).first { $0.id == threadID }
            ?? threadMessages.lazy.compactMap(\.thread).first { $0.id == threadID }
    }

    func isForumPost(_ thread: MessageThreadSummary) -> Bool {
        thread.parentID.flatMap(messagePresentationChannel)?.kind == .forum
    }

    func restoreSelectedMessages(
        _ restoredMessages: [Message],
        preparedRows: [MessageRowPresentation]?
    ) {
        let oldMessages = messages
        messages = restoredMessages
        rebuildSelectedMessageIndexes()
        if let preparedRows,
           Self.rows(preparedRows, match: restoredMessages)
        {
            messageRows = preparedRows
        } else {
            messageRows = MessageGrouping.updating(
                existing: messageRows,
                oldMessages: oldMessages,
                newMessages: restoredMessages
            )
        }
        publishMessageRowsUpdate(invalidatesAllRows: true)
        messageRowsNonAppendRevision &+= 1
    }

    // Per-call worker checkpoints support deterministic cancellation verification
    // without global hooks; normal loads retain their existing batching.
    func prepareTimelineRows(
        for messages: [Message],
        priority: TaskPriority,
        groupingCheckpoint: (@Sendable (Int) async -> Void)? = nil,
        prewarmingCheckpoint: (@Sendable (Int) async -> Void)? = nil
    ) async -> [MessageRowPresentation] {
        guard !Task.isCancelled else { return [] }
        let sessionGeneration = accountSessionGeneration
        let isSmallColdPage = groupingCheckpoint == nil && prewarmingCheckpoint == nil && messages.count <= 35
        let rows: [MessageRowPresentation]
        if isSmallColdPage {
            rows = AppPerformanceSignposts.measureSync("TimelineRowGrouping") {
                MessageGrouping.updating(existing: [], oldMessages: [], newMessages: messages)
            }
        } else {
            rows = await AppPerformanceSignposts.measure(
                "TimelineRowGrouping"
            ) {
                let worker = Task.detached(priority: priority) {
                    await MessageGrouping.rowsCooperatively(for: messages, checkpoint: groupingCheckpoint)
                }
                return await withTaskCancellationHandler {
                    await worker.value
                } onCancel: {
                    worker.cancel()
                }
            }
        }
        var preparations: [NativeTimelineTextPresentation.Preparation] = []
        preparations.reserveCapacity(rows.count)
        var replyPreparations: [String] = []
        // Resolving a large page's mentions and replies slices main-actor time
        // to leave room for input and drawing; small initial pages (<= 35 rows)
        // finish in ~1-2 ms without adding Task.sleep frame delays before paint.
        var slice = MainActorTimeSlice()
        let baseFontSize = InterfaceScale.fontSize(InterfaceTypographyMetrics.messageTextSize)
        for row in rows {
            guard !Task.isCancelled, accountSessionGeneration == sessionGeneration else { return [] }
            if let preparation = NativeTimelineTextPresentation.preparation(
                message: row.message,
                plan: row.textPlan,
                source: self,
                baseFontSize: row.message.type.hasGeneratedContent
                    ? row.textPlan.baseFontSize
                    : baseFontSize
            ) {
                preparations.append(preparation)
            }
            if let preview = row.replyPreview,
               let preparation = MessageReplySummary.preparation(
                   content: preview.content,
                   mentionLabel: MessageMentionResolver(model: self, message: row.message).label
               ) {
                replyPreparations.append(preparation)
            }
            if !isSmallColdPage {
                guard await slice.pauseIfNeeded() else { return [] }
            }
        }
        guard !Task.isCancelled, accountSessionGeneration == sessionGeneration else { return [] }
        // The native timeline initially measures every row to establish scroll
        // geometry. Keep the visible newest tail warm before first paint and
        // finish older rows immediately in the background.
        guard !preparations.isEmpty || !replyPreparations.isEmpty else { return rows }
        let synchronousTailCount = 6
        let immediatePreparations: [NativeTimelineTextPresentation.Preparation]
        let deferredPreparations: [NativeTimelineTextPresentation.Preparation]
        if prewarmingCheckpoint == nil, preparations.count > synchronousTailCount {
            let splitIndex = preparations.count - synchronousTailCount
            deferredPreparations = Array(preparations[..<splitIndex])
            immediatePreparations = Array(preparations[splitIndex...])
        } else {
            deferredPreparations = []
            immediatePreparations = preparations
        }
        let preparedReplies = await AppPerformanceSignposts.measure(
            "TimelineResolvedTextPrewarming"
        ) {
            let worker = Task.detached(priority: priority) { [immediatePreparations, replyPreparations] in
                await Self.prewarmTimelineText(
                    immediatePreparations, replies: replyPreparations, checkpoint: prewarmingCheckpoint
                )
            }
            return await withTaskCancellationHandler {
                await worker.value
            } onCancel: {
                worker.cancel()
            }
        }
        guard !Task.isCancelled, accountSessionGeneration == sessionGeneration else { return [] }
        for prepared in preparedReplies {
            MessageReplySummary.install(prepared)
        }
        if !deferredPreparations.isEmpty {
            Task.detached(priority: .utility) {
                _ = await Self.prewarmTimelineText(
                    deferredPreparations, replies: [], checkpoint: nil
                )
            }
        }
        return rows
    }

    private nonisolated static func prewarmTimelineText(
        _ preparations: [NativeTimelineTextPresentation.Preparation],
        replies: [String],
        checkpoint: (@Sendable (Int) async -> Void)?
    ) async -> [MessageReplySummary.Prepared] {
        for (index, preparation) in preparations.enumerated() {
            guard !Task.isCancelled else { return [] }
            _ = autoreleasepool {
                NativeTimelineTextPresentation.prewarm(preparation)
            }
            if let checkpoint { await checkpoint(index + 1) }
            if (index + 1).isMultiple(of: 4),
               index + 1 < preparations.endIndex
            {
                await Task.yield()
            }
        }
        var preparedReplies: [MessageReplySummary.Prepared] = []
        for (index, source) in replies.enumerated() {
            guard !Task.isCancelled else { return [] }
            preparedReplies.append(MessageReplySummary.prepare(source))
            if let checkpoint { await checkpoint(preparations.count + index + 1) }
            if (index + 1).isMultiple(of: 4) {
                await Task.yield()
            }
        }
        return preparedReplies
    }

}
