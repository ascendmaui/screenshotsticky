import SwiftUI
import AppKit
import AVFoundation
import AVKit

/// AppKit-backed video player. Avoids SwiftUI `VideoPlayer` / `_AVKit_SwiftUI`,
/// which can fatalError during metadata init on some macOS versions (e.g. 26.x).
struct SafeVideoPlayerView: NSViewRepresentable {
    let player: AVPlayer
    var showsControls: Bool = true

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = showsControls ? .inline : .none
        view.videoGravity = .resizeAspect
        view.allowsPictureInPicturePlayback = false
        return view
    }

    func updateNSView(_ nsView: AVPlayerView, context: Context) {
        if nsView.player !== player {
            nsView.player = player
        }
        nsView.controlsStyle = showsControls ? .inline : .none
    }

    static func dismantleNSView(_ nsView: AVPlayerView, coordinator: ()) {
        nsView.player?.pause()
        nsView.player = nil
    }
}
