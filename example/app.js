//ii-camera example: a full-screen preview with Record / Stop and a 30 / 120 fps switch

const camera = require("uk.co.rubiqa.camera");

const win = Ti.UI.createWindow({backgroundColor: "#000", orientationModes: [Ti.UI.PORTRAIT]});

const view = camera.createCameraView({width: Ti.UI.FILL, height: Ti.UI.FILL});
win.add(view);

const status = Ti.UI.createLabel({top: 60, color: "#fff", text: "Starting the camera…"});
win.add(status);

const blnHigh = camera.isFrameRateSupported(120);
const fpsBar = Ti.UI.createOptionBar({bottom: 120, labels: (blnHigh ? ["30 fps", "120 fps"] : ["30 fps"]), index: 0});
win.add(fpsBar);
fpsBar.addEventListener("click", (e) => view.setFrameRate(0 === e.index ? 30 : 120));

const button = Ti.UI.createButton({bottom: 50, title: "Record", color: "#fff"});
win.add(button);

button.addEventListener("click", () => {
    if (view.isRecording) {
        view.stopRecording();
    } else {
        view.startRecording({maximumDuration: 30000});
    }
});

view.addEventListener("ready", (e) => {
    status.text = "Ready: " + e.frameRate + " fps";
});
view.addEventListener("recordingstart", () => {
    status.text = "Recording…";
    button.title = "Stop";
});
view.addEventListener("recordingfinish", (e) => {
    status.text = (e.duration / 1000).toFixed(1) + " sec at " + e.frameRate + " fps";
    button.title = "Record";
    Ti.API.info("Recorded " + e.path);
});
view.addEventListener("error", (e) => {
    status.text = e.message;
    button.title = "Record";
});

win.addEventListener("open", () => {
    Ti.Media.requestCameraPermissions((camResult) => {
        Ti.Media.requestAudioRecorderPermissions(() => {
            if (camResult.success) {
                view.startCamera({frameRate: 30});
            } else {
                status.text = "The camera isn't allowed";
            }
        });
    });
});

win.addEventListener("close", () => view.stopCamera());

win.open();
