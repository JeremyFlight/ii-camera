//
//  UkCoRubiqaCameraCameraViewProxy.swift
//  uk.co.rubiqa.camera
//
//  The camera view: a live preview from the back camera, filling the view (cropped to fill, like the Camera app),
//  that records 1080p video with sound at 30 or 120 frames a second. Buttons and other Titanium views go over it.
//  The video is H.264: HEVC (the iPhone's usual choice) can't be cut and copied into an MP4 that Apple's own player
//  will play, and trimming copies the video.
//
//  createCameraView({...view properties})
//  startCamera({frameRate})               starts the preview: 30 (the default) or 120 frames a second
//  stopCamera()                           stops it (and any recording). Call when the window closes
//  setFrameRate(fps)                      switches frame rate while the camera is running, not while recording
//  startRecording({maximumDuration})      maximumDuration in ms (0 for no limit): recording stops by itself then
//  stopRecording()                        the file follows in recordingfinish
//  setZoom(factor)                        1 = no zoom, up to maxZoom
//  maxZoom                                property: the most zoom offered (the camera's own limit, at most 6)
//  isRecording                            property
//
//  Events:
//    ready            {frameRate}                       the preview is running at this frame rate
//    recordingstart
//    recordingfinish  {path, duration, frameRate, maximumReached}
//                     path: a .mov in the app's temporary folder, for the app to move; duration in ms
//    error            {message}
//
//  The video is recorded the way up the phone is held when recording starts, as the Camera app does, so the app's
//  recording window can stay in portrait.
//

import AVFoundation
import TitaniumKit
import UIKit

@objc(UkCoRubiqaCameraCameraViewProxy)
class UkCoRubiqaCameraCameraViewProxy: TiViewProxy, AVCaptureFileOutputRecordingDelegate {

    let session = AVCaptureSession()

    //Everything that changes the session runs here, in order, off the main thread (starting a session is slow)
    private let sessionQueue = DispatchQueue(label: "uk.co.rubiqa.camera.session")
    private let movieOutput = AVCaptureMovieFileOutput()
    private var videoInput: AVCaptureDeviceInput?
    private var configured = false
    private var frameRate = 30
    private var recordingFrameRate = 30

    //The way up the phone was last held: lying flat or face down says nothing, so the last real one is kept
    private var lastOrientation: AVCaptureVideoOrientation = .portrait

    private static let maximumZoom: CGFloat = 6

    deinit {
        let session = self.session
        let output = self.movieOutput
        sessionQueue.async {
            if output.isRecording {
                output.stopRecording()
            }//if
            if session.isRunning {
                session.stopRunning()
            }//if
        }
    }//func

    // MARK: - JavaScript API

    @objc(startCamera:)
    func startCamera(arguments: [Any]?) {

        let options = arguments?.first as? [String: Any]
        let fps = UkCoRubiqaCameraCameraViewProxy.number(options?["frameRate"], 30)

        onMain {
            UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        }

        sessionQueue.async {

            if !self.configured && !self.configure() {
                return
            }//if

            self.applyFrameRate(fps)

            if !self.session.isRunning {
                self.session.startRunning()
            }//if

            self.fire("ready", ["frameRate": self.frameRate])

        }

    }//func

    @objc(stopCamera:)
    func stopCamera(arguments: [Any]?) {

        sessionQueue.async {
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }//if
            if self.session.isRunning {
                self.session.stopRunning()
            }//if
        }

    }//func

    //Titanium treats a method named set... as a property setter, and passes the value itself rather than an array of
    //arguments (an array here crashed: "-[__NSCFNumber count]: unrecognized selector"), so either is accepted
    @objc(setFrameRate:)
    func setFrameRate(_ value: Any?) {

        let fps = UkCoRubiqaCameraCameraViewProxy.number(UkCoRubiqaCameraCameraViewProxy.firstArgument(value), 30)

        sessionQueue.async {

            guard self.configured, !self.movieOutput.isRecording else {
                return
            }//guard

            self.applyFrameRate(fps)
            self.fire("ready", ["frameRate": self.frameRate])

        }

    }//func

    @objc(startRecording:)
    func startRecording(arguments: [Any]?) {

        let options = arguments?.first as? [String: Any]
        let maximumMs = Double(UkCoRubiqaCameraCameraViewProxy.number(options?["maximumDuration"], 0))
        let orientation = currentVideoOrientation()

        sessionQueue.async {

            guard self.session.isRunning, !self.movieOutput.isRecording else {
                return
            }//guard

            self.movieOutput.maxRecordedDuration = (maximumMs > 0 ? CMTime(seconds: maximumMs / 1000, preferredTimescale: 600) : .invalid)

            if let connection = self.movieOutput.connection(with: .video), connection.isVideoOrientationSupported {
                connection.videoOrientation = orientation
            }//if

            let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString + ".mov")
            self.recordingFrameRate = self.frameRate
            self.movieOutput.startRecording(to: url, recordingDelegate: self)

        }

    }//func

    @objc(stopRecording:)
    func stopRecording(arguments: [Any]?) {

        sessionQueue.async {
            if self.movieOutput.isRecording {
                self.movieOutput.stopRecording()
            }//if
        }

    }//func

    //A setter too: see setFrameRate
    @objc(setZoom:)
    func setZoom(_ value: Any?) {

        let factor = CGFloat((UkCoRubiqaCameraCameraViewProxy.firstArgument(value) as? NSNumber)?.doubleValue ?? 1)

        sessionQueue.async {

            guard let camera = self.videoInput?.device else {
                return
            }//guard

            do {
                try camera.lockForConfiguration()
                camera.videoZoomFactor = max(1, min(factor, self.zoomCeiling(camera)))
                camera.unlockForConfiguration()
            } catch {
                //Zoom isn't essential: leave it as it is
            }//do

        }

    }//func

    @objc public var maxZoom: NSNumber {

        guard let camera = videoInput?.device else {
            return NSNumber(value: 1)
        }//guard

        return NSNumber(value: Double(zoomCeiling(camera)))

    }//var

    @objc public var isRecording: NSNumber {
        return NSNumber(value: movieOutput.isRecording)
    }//var

    // MARK: - The session

    //The back camera, the microphone (a recording with no sound is still better than none) and the movie file output
    private func configure() -> Bool {

        session.beginConfiguration()

        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        }//if

        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera),
              session.canAddInput(input) else {
            session.commitConfiguration()
            fire("error", ["message": "The camera couldn't be opened"])
            return false
        }//guard

        session.addInput(input)
        videoInput = input

        if let microphone = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: microphone),
           session.canAddInput(audioInput) {
            session.addInput(audioInput)
        }//if

        guard session.canAddOutput(movieOutput) else {
            session.commitConfiguration()
            fire("error", ["message": "The camera can't record video"])
            return false
        }//guard

        session.addOutput(movieOutput)

        if let connection = movieOutput.connection(with: .video) {

            if movieOutput.availableVideoCodecTypes.contains(.h264) {
                movieOutput.setOutputSettings([AVVideoCodecKey: AVVideoCodecType.h264], for: connection)
            }//if

            if connection.isVideoStabilizationSupported {
                connection.preferredVideoStabilizationMode = .auto
            }//if

        }//if

        session.commitConfiguration()
        configured = true

        return true

    }//func

    //30: the session's own 1080p setting. Higher: a 1080p camera format that can run that fast, locked to it. If the
    //camera can't, it stays at 30 (the ready event says which it's running at)
    private func applyFrameRate(_ fps: Int) {

        guard let camera = videoInput?.device else {
            return
        }//guard

        if fps > 30, let format = UkCoRubiqaCameraCameraViewProxy.format(for: camera, fps: fps) {

            do {
                try camera.lockForConfiguration()
                camera.activeFormat = format
                let duration = CMTime(value: 1, timescale: CMTimeScale(fps))
                camera.activeVideoMinFrameDuration = duration
                camera.activeVideoMaxFrameDuration = duration
                camera.videoZoomFactor = 1
                camera.unlockForConfiguration()
                frameRate = fps
                return
            } catch {
                //Falls through to 30
            }//do

        }//if

        //Back to the session's own setting, which replaces a format chosen for a higher frame rate
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        }//if
        session.commitConfiguration()

        do {
            try camera.lockForConfiguration()
            camera.activeVideoMinFrameDuration = .invalid
            camera.activeVideoMaxFrameDuration = .invalid
            camera.videoZoomFactor = 1
            camera.unlockForConfiguration()
        } catch {
            //The preset's own frame rate stands
        }//do

        frameRate = 30

    }//func

    //A 1080p format of the camera that can record at fps: full-range colour if there's one, as the Camera app uses
    static func format(for camera: AVCaptureDevice, fps: Int) -> AVCaptureDevice.Format? {

        let formats = camera.formats.filter { format in
            let dimensions = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
            return (1920 == dimensions.width && 1080 == dimensions.height
                && format.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= Double(fps) })
        }

        let fullRange = formats.first { format in
            CMFormatDescriptionGetMediaSubType(format.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        }

        return fullRange ?? formats.first

    }//func

    private func zoomCeiling(_ camera: AVCaptureDevice) -> CGFloat {

        return min(camera.activeFormat.videoMaxZoomFactor, UkCoRubiqaCameraCameraViewProxy.maximumZoom)

    }//func

    //The way up the phone is held, as the video should be recorded
    private func currentVideoOrientation() -> AVCaptureVideoOrientation {

        var deviceOrientation = UIDeviceOrientation.unknown

        onMain {
            deviceOrientation = UIDevice.current.orientation
        }

        switch deviceOrientation {
        case .portrait:
            lastOrientation = .portrait
        case .portraitUpsideDown:
            lastOrientation = .portraitUpsideDown
        case .landscapeLeft:
            //The device and the video name their landscape sides the opposite way round
            lastOrientation = .landscapeRight
        case .landscapeRight:
            lastOrientation = .landscapeLeft
        default:
            break
        }//switch

        return lastOrientation

    }//func

    // MARK: - Recording

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {

        fire("recordingstart", [:])

    }//func

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {

        //Stopping at the maximum length is reported as an error, but the recording is complete
        var success = true
        var maximumReached = false

        if let error = error as NSError? {
            success = (error.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) ?? false
            maximumReached = (AVError.Code.maximumDurationReached.rawValue == error.code)
        }//if

        guard success, FileManager.default.fileExists(atPath: outputFileURL.path) else {
            try? FileManager.default.removeItem(at: outputFileURL)
            fire("error", ["message": error?.localizedDescription ?? "The video couldn't be recorded"])
            return
        }//guard

        let seconds = AVURLAsset(url: outputFileURL).duration.seconds
        let durationMs = (seconds.isFinite ? Int((seconds * 1000).rounded()) : 0)

        fire("recordingfinish", [
            "path": outputFileURL.path,
            "duration": durationMs,
            "frameRate": recordingFrameRate,
            "maximumReached": maximumReached,
        ])

    }//func

    // MARK: - Helpers

    //The value passed from JavaScript, whether Titanium sent it on its own or as a list of arguments
    static func firstArgument(_ value: Any?) -> Any? {

        if let list = value as? [Any] {
            return list.first
        }//if

        return value

    }//func

    //A whole number from JavaScript (which sends numbers as NSNumber, or now and then as a string)
    static func number(_ value: Any?, _ fallback: Int) -> Int {

        if let number = value as? NSNumber {
            return number.intValue
        }//if

        if let string = value as? String, let parsed = Int(string) {
            return parsed
        }//if

        return fallback

    }//func

    private func fire(_ name: String, _ data: [String: Any]) {

        DispatchQueue.main.async {
            self.fireEvent(name, with: data)
        }

    }//func

    private func onMain(_ work: () -> Void) {

        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.sync(execute: work)
        }//if

    }//func

}//class

//The view itself: the camera's preview layer, kept the size of the view
@objc(UkCoRubiqaCameraCameraView)
class UkCoRubiqaCameraCameraView: TiUIView {

    private var previewLayer: AVCaptureVideoPreviewLayer?

    override func frameSizeChanged(_ frame: CGRect, bounds: CGRect) {

        super.frameSizeChanged(frame, bounds: bounds)

        if nil == previewLayer, let cameraProxy = proxy as? UkCoRubiqaCameraCameraViewProxy {
            let preview = AVCaptureVideoPreviewLayer(session: cameraProxy.session)
            preview.videoGravity = .resizeAspectFill
            layer.insertSublayer(preview, at: 0)
            previewLayer = preview
        }//if

        previewLayer?.frame = bounds

    }//func

}//class
