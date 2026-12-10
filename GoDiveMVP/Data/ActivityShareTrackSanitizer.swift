import Foundation

/// Copies a depth or swim track for a buddy who did not record, without air or heart-rate samples.
enum ActivityShareTrackSanitizer: Sendable {
    nonisolated static func sanitizedDiveTrack(_ data: Data?, diveStartTime: Date) -> Data? {
        guard let data, !data.isEmpty else { return nil }
        guard let samples = try? DiveProfileTrackCodec.decode(data, diveStartTime: diveStartTime),
              !samples.isEmpty
        else { return nil }
        let stripped = samples.map { sample in
            DiveProfileTrackSample(
                timestamp: sample.timestamp,
                depthMeters: sample.depthMeters,
                temperatureCelsius: sample.temperatureCelsius,
                ascentRateMetersPerSecond: sample.ascentRateMetersPerSecond,
                ndlSeconds: sample.ndlSeconds,
                timeToSurfaceSeconds: sample.timeToSurfaceSeconds,
                tankPressurePSI: nil,
                heartRateBPM: nil,
                po2Bars: nil,
                n2Load: nil,
                cnsLoad: nil
            )
        }
        return try? DiveProfileTrackCodec.encode(samples: stripped, diveStartTime: diveStartTime)
    }

    nonisolated static func sanitizedSnorkelTrack(_ data: Data?, activityStartTime: Date) -> Data? {
        guard let data, !data.isEmpty else { return nil }
        guard let samples = try? SnorkelSwimTrackCodec.decode(data, activityStartTime: activityStartTime),
              !samples.isEmpty
        else { return nil }
        let stripped = samples.map { sample in
            SnorkelSwimTrackSample(
                timestamp: sample.timestamp,
                latitude: sample.latitude,
                longitude: sample.longitude,
                heartRateBPM: nil
            )
        }
        return try? SnorkelSwimTrackCodec.encode(samples: stripped, activityStartTime: activityStartTime)
    }
}
