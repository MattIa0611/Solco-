import AVFoundation
import MediaPlayer
import Observation
import UIKit

/// Riproduce i file importati, anche a schermo spento, con i comandi nella schermata di blocco.
@MainActor
@Observable
final class Player: NSObject, AVAudioPlayerDelegate {
    private(set) var record: Record?
    private(set) var track: Track?
    private(set) var isPlaying = false
    private(set) var problem: String?

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var artwork: MPMediaItemArtwork?

    override init() {
        super.init()
        configureCommands()
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let began = raw == AVAudioSession.InterruptionType.began.rawValue
            MainActor.assumeIsolated { if began { self?.pause() } }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main
        ) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let unplugged = raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            MainActor.assumeIsolated { if unplugged { self?.pause() } }
        }
    }

    var currentTime: TimeInterval { audio?.currentTime ?? 0 }
    var duration: TimeInterval { audio?.duration ?? 0 }

    func play(_ track: Track, of record: Record) {
        guard let file = track.audioFile else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let next = try AVAudioPlayer(contentsOf: Folders.audio(record.id, file))
            next.delegate = self
            next.prepareToPlay()
            audio?.stop()
            audio = next
            if self.record?.id != record.id { artwork = Self.makeArtwork(record.id) }
            self.record = record
            self.track = track
            problem = nil
            isPlaying = next.play()
        } catch {
            problem = "Non riesco a riprodurre \"\(track.title)\". Il file potrebbe essere protetto o danneggiato."
            isPlaying = false
        }
        publish()
    }

    /// Tasto play di un disco: riprende il brano in corso o parte dal lato visibile.
    func toggle(_ record: Record, side: String) {
        if self.record?.id == record.id, audio != nil {
            isPlaying ? pause() : resume()
            return
        }
        guard let first = record.playableTracks.first(where: { $0.side == side }) ?? record.playableTracks.first
        else { return }
        play(first, of: record)
    }

    func resume() {
        guard let audio else { return }
        try? AVAudioSession.sharedInstance().setActive(true)
        isPlaying = audio.play()
        publish()
    }

    func pause() {
        audio?.pause()
        isPlaying = false
        publish()
    }

    func stop() {
        audio?.stop()
        audio = nil
        record = nil
        track = nil
        artwork = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    func seek(to time: TimeInterval) {
        audio?.currentTime = min(max(0, time), duration)
        publish()
    }

    func skip(_ step: Int) {
        guard let record, let track else { return }
        if step < 0, currentTime > 3 {
            seek(to: 0)
            return
        }
        let list = record.playableTracks
        guard let index = list.firstIndex(where: { $0.id == track.id }) else { return }
        let target = index + step
        if list.indices.contains(target) {
            play(list[target], of: record)
        } else if step > 0 {
            stop()
        } else {
            seek(to: 0)
        }
    }

    /// Tiene aggiornato il disco quando cambiano i suoi file.
    func refresh(_ updated: Record) {
        guard record?.id == updated.id else { return }
        record = updated
        if let track, updated.playableTracks.contains(where: { $0.id == track.id }) == false { stop() }
    }

    // MARK: - Sistema

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.skip(1) }
    }

    private func configureCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.resume() }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.pause() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(1) }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.skip(-1) }
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let time = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: time) }
            return .success
        }
    }

    private func publish() {
        guard let record, let track else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyArtist: record.artist,
            MPMediaItemPropertyAlbumTitle: record.title,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: currentTime,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        if let artwork { info[MPMediaItemPropertyArtwork] = artwork }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private nonisolated static func makeArtwork(_ id: UUID) -> MPMediaItemArtwork? {
        guard let image = ImageStore.decode(Folders.front(id), maxPixels: 900).map({ UIImage(cgImage: $0) })
        else { return nil }
        return MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
}
