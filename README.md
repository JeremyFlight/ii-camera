# ii-camera

Video recording for Titanium with a choice of frame rate: a live camera preview in a view of the app's own, recording 1080p video with sound at **30 or 120 frames a second**.

Titanium's own camera (`Ti.Media.showCamera`) can't choose the frame rate. At 30 frames a second fast movement, such as a bat swing, falls between frames; at 120 there are four times as many to step through. Because the preview is an ordinary Titanium view, the app's own buttons (record, countdown, frame rate) sit over it.

- Module id: `uk.co.rubiqa.camera`
- Platforms: iOS (AVFoundation) and Android (CameraX). Android records at 30 fps for now: its 120 (CameraX's high-speed recording, still experimental and on few phones) is to follow, so `isFrameRateSupported(120)` is false there.
- Licence: MIT

## Install

Unzip the built modules into the app (giving `modules/iphone/uk.co.rubiqa.camera/1.0.0` and `modules/android/uk.co.rubiqa.camera/1.0.0`) and add it to `tiapp.xml`:

```xml
<module version="1.0.0">uk.co.rubiqa.camera</module>
```

The app needs `NSCameraUsageDescription` and `NSMicrophoneUsageDescription` in its `tiapp.xml` plist, and should ask for camera and microphone permission (`Ti.Media.requestCameraPermissions`, `Ti.Media.requestAudioRecorderPermissions`) before starting the camera.

## Use

```js
const camera = require("uk.co.rubiqa.camera");

const fps = (camera.isFrameRateSupported(120) ? 120 : 30);

const view = camera.createCameraView({width: Ti.UI.FILL, height: Ti.UI.FILL});
win.add(view);

view.addEventListener("ready", (e) => Ti.API.info("Camera running at " + e.frameRate + " fps"));
view.addEventListener("recordingfinish", (e) => {
    //e.path is in the app's temporary folder: move it somewhere of the app's own
    Ti.API.info(e.path + ", " + e.duration + " ms at " + e.frameRate + " fps");
});
view.addEventListener("error", (e) => Ti.API.error(e.message));

win.addEventListener("open", () => view.startCamera({frameRate: fps}));
win.addEventListener("close", () => view.stopCamera());

recordButton.addEventListener("click", () => view.startRecording({maximumDuration: 60000}));
stopButton.addEventListener("click", () => view.stopRecording());
```

## API

### Module

| | |
|---|---|
| `isFrameRateSupported(fps)` → Boolean | whether the back camera can record 1080p at this frame rate |
| `frameRateOf(path)` → Number | a video file's frame rate, e.g. 30 or 120 (0 if it can't be read) |
| `seekExactly(videoPlayer, ms)` → Boolean | moves a `Ti.Media.VideoPlayer` to exactly this time: its own `currentPlaybackTime` goes to the nearest keyframe (iOS: through its AVPlayer; Android 8+: its MediaPlayer, `SEEK_CLOSEST`). false if it can't |
| `createCameraView(properties)` | the camera view |

### Camera view

| | |
|---|---|
| `startCamera({frameRate})` | starts the preview: 30 (the default) or 120 |
| `stopCamera()` | stops the camera, and any recording. Call it when the window closes |
| `setFrameRate(fps)` | switches frame rate while the camera runs (not while recording) |
| `startRecording({maximumDuration})` | ms, 0 for no limit: recording stops by itself at the limit |
| `stopRecording()` | the file follows in `recordingfinish` |
| `setZoom(factor)` | 1 = no zoom, up to `maxZoom` |
| `maxZoom` | the most zoom offered: the camera's own limit, at most 6 |
| `isRecording` | Boolean |

### Events

| | |
|---|---|
| `ready` | `{frameRate}`: the preview is running, at this frame rate (30 if the camera couldn't do the one asked for) |
| `recordingstart` | |
| `recordingfinish` | `{path, duration, frameRate, maximumReached}`: a `.mov` in the app's temporary folder; duration in ms |
| `error` | `{message}` |

## Notes

- The video is H.264, not HEVC: an HEVC video cut and copied into an MP4 (as trimming does) won't play in Apple's own player.
- The video is recorded the way up the phone is held when recording starts, as in the Camera app, so the recording window itself can stay in portrait.
- The preview fills the view, cropped at the edges where its shape differs from the video's (16:9).
- Only the back camera's wide lens is used.

## Build

```
cd ios
ti build -p ios --build-only

cd ../android
ti build -p android --build-only
```

The module zips are written to `ios/dist/` and `android/dist/`.
