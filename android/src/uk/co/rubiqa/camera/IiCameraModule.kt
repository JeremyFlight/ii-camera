/**
 * ii-camera (Android): video recording in a view of the app's own, with the same JavaScript API as the iOS module.
 *
 *   isFrameRateSupported(fps) → Boolean     whether the back camera can record at this frame rate. Android: 30 for now
 *   frameRateOf(path) → Number              a video file's frame rate (0 if it can't be read)
 *   seekExactly(videoPlayer, ms) → Boolean  moves a Ti.Media.VideoPlayer to exactly this time (its own seek goes to
 *                                           the keyframe before it). false if it can't be done
 *   createCameraView({...})                 the preview and recorder (CameraViewProxy.kt)
 */
package uk.co.rubiqa.camera

import android.content.pm.PackageManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.os.Build
import android.view.View
import android.view.ViewGroup
import org.appcelerator.titanium.proxy.TiViewProxy
import org.appcelerator.kroll.KrollModule
import org.appcelerator.kroll.annotations.Kroll
import org.appcelerator.kroll.common.Log
import org.appcelerator.titanium.TiApplication

@Kroll.module(name = "IiCamera", id = "uk.co.rubiqa.camera")
class IiCameraModule : KrollModule() {

	companion object {
		private const val LCAT = "RubiqaCamera"
	}

	//High (120) needs CameraX's high-speed recording, still experimental and on few phones: to follow
	@Kroll.method
	fun isFrameRateSupported(fps: Int): Boolean {

		if (fps > 30) {
			return false
		}//if

		return TiApplication.getInstance().packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)

	}//function

	//The frame count over the length, both from the file's metadata
	@Kroll.method
	fun frameRateOf(path: String): Double {

		val retriever = MediaMetadataRetriever()
		var fps = 0.0

		try {

			retriever.setDataSource(path.removePrefix("file://"))

			val durationMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
			val frames = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toLongOrNull() ?: 0L

			if (durationMs > 0 && frames > 0) {
				fps = frames / (durationMs / 1000.0)
			}//if

		} catch (e: Exception) {
			Log.e(LCAT, "frameRateOf: " + e.message)
		} finally {
			retriever.release()
		}//try

		return fps

	}//function

	//Titanium's player is a VideoView of its own holding a MediaPlayer in a private field, which seeks to the keyframe
	//before the time asked for. Found here through the view (by its type, whatever the field is called) and asked to
	//seek to the closest frame instead (Android 8 and later)
	@Kroll.method
	fun seekExactly(player: Any?, ms: Any?): Boolean {

		val proxy = player as? TiViewProxy ?: return false
		val time = (ms as? Number)?.toLong() ?: return false

		if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
			return false
		}//if

		val nativeView = proxy.peekView()?.nativeView ?: return false
		val mediaPlayer = findMediaPlayer(nativeView) ?: return false

		return try {
			mediaPlayer.seekTo(time, MediaPlayer.SEEK_CLOSEST)
			true
		} catch (e: Exception) {
			Log.e(LCAT, "seekExactly: " + e.message)
			false
		}//try

	}//function

	//The first MediaPlayer held in a field of this view or a view inside it
	private fun findMediaPlayer(view: View): MediaPlayer? {

		var type: Class<*>? = view.javaClass

		while (null != type && View::class.java != type) {

			for (field in type.declaredFields) {
				if (MediaPlayer::class.java.isAssignableFrom(field.type)) {
					try {
						field.isAccessible = true
						val value = field.get(view) as? MediaPlayer
						if (null != value) {
							return value
						}//if
					} catch (e: Exception) {
						//Not readable: keep looking
					}//try
				}//if
			}//for

			type = type.superclass

		}//while

		if (view is ViewGroup) {
			for (i in 0 until view.childCount) {
				val found = findMediaPlayer(view.getChildAt(i))
				if (null != found) {
					return found
				}//if
			}//for
		}//if

		return null

	}//function

}//class
