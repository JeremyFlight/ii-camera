/**
 * The camera view (Android): a live preview from the back camera, filling the view (cropped to fill), that records
 * 1080p video with sound. The same JavaScript API as the iOS module, so the app's recording screen works on both:
 *
 *   createCameraView({...view properties})
 *   startCamera({frameRate})               starts the preview. Android records at 30 for now (High, 120, to follow)
 *   stopCamera()                           stops it (and any recording). Call when the window closes
 *   setFrameRate(fps)                      the frame rate to record at (30 only for now: ready says which)
 *   startRecording({maximumDuration})      maximumDuration in ms (0 for no limit): recording stops by itself then
 *   stopRecording()                        the file follows in recordingfinish
 *   setZoom(factor)                        1 = no zoom, up to maxZoom
 *   maxZoom                                property: the most zoom offered (the camera's own limit, at most 6)
 *   isRecording                            property
 *
 * Events:
 *   ready            {frameRate}
 *   recordingstart
 *   recordingfinish  {path, duration, frameRate, maximumReached}   path: an .mp4 in the app's cache, for the app to move
 *   error            {message}
 *
 * Uses CameraX. The video is recorded the way up the phone is held when recording starts, so the recording window can
 * stay in portrait. The app asks for camera and microphone permission first (without the microphone, no sound).
 */
package uk.co.rubiqa.camera

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.view.OrientationEventListener
import android.view.Surface
import androidx.camera.core.Camera
import androidx.camera.core.CameraSelector
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.video.FallbackStrategy
import androidx.camera.video.FileOutputOptions
import androidx.camera.video.Quality
import androidx.camera.video.QualitySelector
import androidx.camera.video.Recorder
import androidx.camera.video.Recording
import androidx.camera.video.VideoCapture
import androidx.camera.video.VideoRecordEvent
import androidx.camera.view.PreviewView
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import java.io.File
import java.util.UUID
import org.appcelerator.kroll.KrollDict
import org.appcelerator.kroll.annotations.Kroll
import org.appcelerator.kroll.common.Log
import org.appcelerator.titanium.proxy.TiViewProxy
import org.appcelerator.titanium.view.TiUIView

@Kroll.proxy(creatableInModule = IiCameraModule::class)
class CameraViewProxy : TiViewProxy() {

	companion object {
		private const val LCAT = "RubiqaCamera"
		private const val MAXIMUM_ZOOM = 6f
	}

	private var previewView: PreviewView? = null
	private var cameraProvider: ProcessCameraProvider? = null
	private var camera: Camera? = null
	private var videoCapture: VideoCapture<Recorder>? = null
	private var recording: Recording? = null
	private var recordingFile: File? = null
	private var frameRate = 30

	//The way up the phone is held, as the video should be recorded (the window itself stays in portrait)
	private var targetRotation = Surface.ROTATION_0
	private var orientationListener: OrientationEventListener? = null

	private inner class CameraView(proxy: TiViewProxy) : TiUIView(proxy) {

		init {
			val view = PreviewView(proxy.getActivity())
			view.scaleType = PreviewView.ScaleType.FILL_CENTER
			//A TextureView rather than a SurfaceView: it takes part in the view hierarchy like any other view, so the
			//app's buttons over it are drawn and animated normally
			view.implementationMode = PreviewView.ImplementationMode.COMPATIBLE
			previewView = view
			setNativeView(view)
		}//init

	}//class

	override fun createView(activity: Activity): TiUIView {

		val view = CameraView(this)
		view.layoutParams.autoFillsHeight = true
		view.layoutParams.autoFillsWidth = true
		return view

	}//function

	// ---- JavaScript API ----

	@Kroll.method
	fun startCamera(@Kroll.argument(optional = true) options: KrollDict?) {

		onMain {

			val currentActivity = getActivity()

			if (null == currentActivity) {
				fireError("The camera couldn't be opened")
				return@onMain
			}//if

			//The preview is the view's: make sure it exists
			getOrCreateView()

			val future = ProcessCameraProvider.getInstance(currentActivity)

			future.addListener({
				try {
					cameraProvider = future.get()
					bindCamera()
				} catch (e: Exception) {
					Log.e(LCAT, "The camera couldn't be opened: " + e.message)
					fireError("The camera couldn't be opened")
				}//try
			}, ContextCompat.getMainExecutor(currentActivity))

			startOrientationListener(currentActivity)

		}

	}//function

	@Kroll.method
	fun stopCamera() {

		onMain {
			recording?.stop()
			cameraProvider?.unbindAll()
			camera = null
			videoCapture = null
			orientationListener?.disable()
			orientationListener = null
		}

	}//function

	//Only 30 for now: the ready event says what the camera is running at
	@Kroll.method
	fun setFrameRate(value: Any?) {

		onMain {
			fire("ready", KrollDict().apply { put("frameRate", frameRate) })
		}

	}//function

	@SuppressLint("MissingPermission")
	@Kroll.method
	fun startRecording(@Kroll.argument(optional = true) options: KrollDict?) {

		val maximumMs = ((options?.get("maximumDuration") as? Number)?.toLong() ?: 0L)

		onMain {

			val capture = videoCapture
			val currentActivity = getActivity()

			if (null == capture || null == currentActivity || null != recording) {
				return@onMain
			}//if

			capture.targetRotation = targetRotation

			val file = File(currentActivity.cacheDir, UUID.randomUUID().toString() + ".mp4")
			val outputBuilder = FileOutputOptions.Builder(file)

			if (maximumMs > 0) {
				outputBuilder.setDurationLimitMillis(maximumMs)
			}//if

			var pending = capture.output.prepareRecording(currentActivity, outputBuilder.build())

			//Sound only if the microphone is allowed: a video without sound is better than none
			if (PackageManager.PERMISSION_GRANTED == ContextCompat.checkSelfPermission(currentActivity, Manifest.permission.RECORD_AUDIO)) {
				pending = pending.withAudioEnabled()
			}//if

			recordingFile = file
			recording = pending.start(ContextCompat.getMainExecutor(currentActivity)) { event ->
				onRecordEvent(event)
			}

		}

	}//function

	@Kroll.method
	fun stopRecording() {

		onMain {
			recording?.stop()
		}

	}//function

	//A method, not a property setter, as on iOS
	@Kroll.method
	fun setZoom(value: Any?) {

		val factor = ((value as? Number)?.toFloat() ?: 1f)

		onMain {
			camera?.cameraControl?.setZoomRatio(factor.coerceIn(1f, zoomCeiling()))
		}

	}//function

	@Kroll.getProperty
	fun getMaxZoom(): Float {
		return zoomCeiling()
	}//function

	@Kroll.getProperty
	fun getIsRecording(): Boolean {
		return (null != recording)
	}//function

	// ---- The camera ----

	//The preview and the recorder (1080p, or the nearest the camera has), on the back camera, for as long as the
	//activity is running
	private fun bindCamera() {

		val provider = cameraProvider ?: return
		val owner = getActivity() as? LifecycleOwner
		val view = previewView

		if (null == owner || null == view) {
			fireError("The camera couldn't be opened")
			return
		}//if

		provider.unbindAll()

		val preview = Preview.Builder().build()
		preview.setSurfaceProvider(view.surfaceProvider)

		val recorder = Recorder.Builder()
			.setQualitySelector(QualitySelector.from(Quality.FHD, FallbackStrategy.lowerQualityOrHigherThan(Quality.FHD)))
			.build()
		val capture = VideoCapture.withOutput(recorder)

		try {
			camera = provider.bindToLifecycle(owner, CameraSelector.DEFAULT_BACK_CAMERA, preview, capture)
		} catch (e: Exception) {
			Log.e(LCAT, "The camera couldn't be started: " + e.message)
			fireError("The camera couldn't be opened")
			return
		}//try

		videoCapture = capture
		frameRate = 30

		fire("ready", KrollDict().apply { put("frameRate", frameRate) })

	}//function

	private fun onRecordEvent(event: VideoRecordEvent) {

		when (event) {

			is VideoRecordEvent.Start -> fire("recordingstart", KrollDict())

			is VideoRecordEvent.Finalize -> {

				recording = null
				val file = recordingFile
				recordingFile = null

				//Stopping at the maximum length is reported as an error, but the recording is complete
				val maximumReached = (VideoRecordEvent.Finalize.ERROR_DURATION_LIMIT_REACHED == event.error)
				val success = (VideoRecordEvent.Finalize.ERROR_NONE == event.error || maximumReached)

				if (success && null != file && file.exists() && file.length() > 0) {

					fire("recordingfinish", KrollDict().apply {
						put("path", file.absolutePath)
						put("duration", event.recordingStats.recordedDurationNanos / 1000000L)
						put("frameRate", frameRate)
						put("maximumReached", maximumReached)
					})

				} else {

					Log.e(LCAT, "Recording failed: error " + event.error + " " + (event.cause?.message ?: ""))
					file?.delete()
					fireError("The video couldn't be recorded")

				}//if

			}

			else -> {
				//Status and pause events: nothing to do
			}

		}//when

	}//function

	private fun zoomCeiling(): Float {

		val maximum = camera?.cameraInfo?.zoomState?.value?.maxZoomRatio ?: 1f
		return minOf(maximum, MAXIMUM_ZOOM)

	}//function

	private fun startOrientationListener(context: Context) {

		if (null != orientationListener) {
			return
		}//if

		orientationListener = object : OrientationEventListener(context) {
			override fun onOrientationChanged(degrees: Int) {

				//Lying flat says nothing: the last real one is kept
				if (ORIENTATION_UNKNOWN == degrees) {
					return
				}//if

				targetRotation = when (degrees) {
					in 45..134 -> Surface.ROTATION_270
					in 135..224 -> Surface.ROTATION_180
					in 225..314 -> Surface.ROTATION_90
					else -> Surface.ROTATION_0
				}//when

			}//function
		}

		orientationListener?.enable()

	}//function

	// ---- Helpers ----

	private fun fire(name: String, data: KrollDict) {
		fireEvent(name, data)
	}//function

	private fun fireError(message: String) {
		fire("error", KrollDict().apply { put("message", message) })
	}//function

	private fun onMain(work: () -> Unit) {

		val currentActivity = getActivity()

		if (null == currentActivity) {
			work()
		} else {
			currentActivity.runOnUiThread { work() }
		}//if

	}//function

	override fun release() {

		recording?.stop()
		cameraProvider?.unbindAll()
		orientationListener?.disable()
		super.release()

	}//function

}//class
