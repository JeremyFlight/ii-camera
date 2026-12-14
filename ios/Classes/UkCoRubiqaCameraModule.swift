//
//  UkCoRubiqaCameraModule.swift
//  uk.co.rubiqa.camera
//
//  Video recording for Titanium with a choice of frame rate: a live camera preview in a view of the app's own, so
//  the app's own buttons sit over it, recording 1080p video at 30 or 120 frames a second. Titanium's own camera
//  (Ti.Media.showCamera) can't choose the frame rate, and a high frame rate is what shows fast movement frame by frame.
//
//  Module:
//    isFrameRateSupported(fps) → Bool       whether the back camera can record 1080p at this frame rate
//    frameRateOf(path) → Number             a video file's frame rate (0 if it can't be read): 30, 120, 240...
//    seekExactly(videoPlayer, ms) → Bool    moves a Ti.Media.VideoPlayer to exactly this time. Its own
//                                           currentPlaybackTime goes to the nearest keyframe, often a second or more off
//                                           (playback then started from somewhere else). false if it can't be done
//    createCameraView({...})                the preview and recorder (UkCoRubiqaCameraCameraViewProxy.swift)
//
//  The app asks for camera and microphone permission (Ti.Media.requestCameraPermissions,
//  Ti.Media.requestAudioRecorderPermissions) before starting the camera.
//

import AVFoundation
import TitaniumKit
import UIKit

@objc(UkCoRubiqaCameraModule)
class UkCoRubiqaCameraModule: TiModule {

    func moduleGUID() -> String {
        return "d6ad5528-0871-4c60-89df-23238031b787"
    }//func

    override func moduleId() -> String! {
        return "uk.co.rubiqa.camera"
    }//func

    override func startup() {
        super.startup()
        debugPrint("[DEBUG] \(self) loaded")
    }//func

    // MARK: - JavaScript API

    @objc(isFrameRateSupported:)
    func isFrameRateSupported(arguments: [Any]?) -> Bool {

        let fps = UkCoRubiqaCameraCameraViewProxy.number(arguments?.first, 30)

        if fps <= 30 {
            return (nil != AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back))
        }//if

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
            return false
        }//guard

        return (nil != UkCoRubiqaCameraCameraViewProxy.format(for: camera, fps: fps))

    }//func

    //The player's AVPlayer is found through its view: an AVPlayerLayer somewhere in it (Titanium shows the video with
    //Apple's player view controller), asked to seek with no tolerance either side
    @objc(seekExactly:)
    func seekExactly(arguments: [Any]?) -> Bool {

        guard let playerProxy = arguments?.first as? TiViewProxy else {
            return false
        }//guard

        let ms = UkCoRubiqaCameraCameraViewProxy.number(((arguments?.count ?? 0) > 1) ? arguments?[1] : nil, 0)
        var blnSeeking = false

        let work = {

            guard let player = UkCoRubiqaCameraModule.findPlayerLayer(in: playerProxy.view.layer)?.player else {
                return
            }//guard

            player.seek(to: CMTime(value: CMTimeValue(ms), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
            blnSeeking = true

        }

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }//if

        return blnSeeking

    }//func

    private static func findPlayerLayer(in layer: CALayer) -> AVPlayerLayer? {

        if let playerLayer = layer as? AVPlayerLayer, nil != playerLayer.player {
            return playerLayer
        }//if

        for sublayer in layer.sublayers ?? [] {
            if let found = findPlayerLayer(in: sublayer) {
                return found
            }//if
        }//for

        return nil

    }//func

    //Named so Titanium doesn't take it for a property getter (as a getFrameRate would be)
    @objc(frameRateOf:)
    func frameRateOf(arguments: [Any]?) -> NSNumber {

        guard let path = arguments?.first as? String, !path.isEmpty else {
            return NSNumber(value: 0)
        }//guard

        let url = (path.hasPrefix("file://") ? URL(string: path) : URL(fileURLWithPath: path))

        guard let videoUrl = url, let track = AVURLAsset(url: videoUrl).tracks(withMediaType: .video).first else {
            return NSNumber(value: 0)
        }//guard

        return NSNumber(value: Double(track.nominalFrameRate))

    }//func

}//class
