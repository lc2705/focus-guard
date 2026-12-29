import Foundation

/// Tracks the currently open `ActivitySegment` in memory and guards against
/// stretching segments across sleep, screen lock, tracking pauses, or sampling stalls.
public final class ActivitySegmentTracker {
    public private(set) var activeSegmentId: Int64?
    public private(set) var activeSegmentKey: String?
    public private(set) var activeSegmentCategory: ActivityCategory?
    public private(set) var lastSampleTime: Date?

    public let defaultSegmentDuration: TimeInterval
    public let maxContinuousGapSeconds: TimeInterval

    public init(
        defaultSegmentDuration: TimeInterval = 2,
        maxContinuousGapSeconds: TimeInterval = 15
    ) {
        self.defaultSegmentDuration = defaultSegmentDuration
        self.maxContinuousGapSeconds = maxContinuousGapSeconds
    }

    @discardableResult
    public func recordSample(
        snapshot: ActivitySnapshot,
        classification: ClassificationResult,
        sessionId: Int64?,
        now: Date = Date(),
        db: DatabaseManager
    ) -> Int64 {
        let segKey = "\(snapshot.isIdle ? "idle" : snapshot.contextKey)|\(sessionId ?? -1)"

        // If a sleep/lock/pause/clock-jump gap occurred since the last sample,
        // never stretch the previous segment across the discontinuity.
        if let last = lastSampleTime {
            let gap = now.timeIntervalSince(last)
            if gap < 0 || gap > maxContinuousGapSeconds {
                reset()
            }
        }

        if let id = activeSegmentId,
           activeSegmentKey == segKey,
           activeSegmentCategory == classification.category {
            db.updateSegmentEnd(id: id, endTime: now)
            lastSampleTime = now
            return id
        }

        if let prevId = activeSegmentId {
            db.updateSegmentEnd(id: prevId, endTime: now)
        }

        let seg = ActivitySegment(
            startTime: now,
            endTime: now.addingTimeInterval(defaultSegmentDuration),
            appName: snapshot.appName,
            bundleId: snapshot.bundleId,
            windowTitle: snapshot.windowTitle,
            url: snapshot.url,
            domain: snapshot.domain,
            category: classification.category,
            source: classification.source,
            reason: classification.reason,
            sessionId: sessionId
        )
        let newId = db.insertSegment(seg)
        if newId > 0 {
            activeSegmentId = newId
            activeSegmentKey = segKey
            activeSegmentCategory = classification.category
            lastSampleTime = now
        } else {
            reset()
        }
        return newId
    }

    /// Closes the currently open segment cleanly (e.g. before sleep, lock, tracking pause, or app exit).
    /// Pass `endTime: nil` on wake/unlock to detach without extending the previous segment's end time.
    public func closeActiveSegment(at endTime: Date? = nil, db: DatabaseManager) {
        if let id = activeSegmentId,
           let endTime,
           let last = lastSampleTime {
            let gap = endTime.timeIntervalSince(last)
            if gap > 0 && gap <= maxContinuousGapSeconds {
                db.updateSegmentEnd(id: id, endTime: endTime)
            }
        }
        reset()
    }

    public func updateActiveClassification(segmentId: Int64, category: ActivityCategory) {
        if activeSegmentId == segmentId {
            activeSegmentCategory = category
        }
    }

    public func reset() {
        activeSegmentId = nil
        activeSegmentKey = nil
        activeSegmentCategory = nil
        lastSampleTime = nil
    }
}
