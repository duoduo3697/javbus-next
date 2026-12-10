package io.github.jnext

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.content.res.Configuration
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.os.Build
import android.provider.Settings
import android.view.View
import android.view.ViewTreeObserver
import android.view.animation.DecelerateInterpolator
import androidx.core.graphics.ColorUtils
import androidx.core.graphics.PathParser

/** The native launch window's short handoff; no extra Flutter route or data load. */
internal class LaunchTransitionView(
    context: Context,
    private val iconFrame: RectF? = null,
    private val sourceWidth: Int = 0,
    private val sourceHeight: Int = 0,
) : View(context) {
    private val mode = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        .getString("flutter.theme", null)
        ?: context.getSharedPreferences("appearance", Context.MODE_PRIVATE).getString("theme", "system")
    private val dark = when (mode) {
        "light" -> false
        "dark" -> true
        else -> resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
    }
    private val palette = context.createConfigurationContext(Configuration(resources.configuration).apply {
        uiMode = (uiMode and Configuration.UI_MODE_NIGHT_MASK.inv()) or
            if (dark) Configuration.UI_MODE_NIGHT_YES else Configuration.UI_MODE_NIGHT_NO
    })
    private val background = palette.getColor(R.color.jnext_background)
    private val primary = palette.getColor(R.color.jnext_primary)
    private val initialInk = if (dark) primary else Color.WHITE
    private val plate = requireNotNull(palette.getDrawable(
        if (dark) R.drawable.jnext_launcher_background_dark else R.drawable.jnext_launcher_background
    )).apply { setBounds(0, 0, 108, 108) }
    private val mark = requireNotNull(PathParser.createPathFromPathData(resources.getString(R.string.jnext_mark_path)))
    private val circle = Path().apply { addCircle(54f, 54f, 54f, Path.Direction.CW) }
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private var progress = 0f
    private var animator: ValueAnimator? = null
    private var completion: (() -> Unit)? = null
    private var firstDraw: ViewTreeObserver.OnPreDrawListener? = null
    private var contentReady = false
    private var animationFinished = false

    fun contentReady() {
        contentReady = true
        if (animationFinished && completion != null) finish()
    }

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        isClickable = true
    }

    fun start(onFinished: () -> Unit) {
        if (completion != null) return
        completion = onFinished
        val enabled = if (Build.VERSION.SDK_INT >= 26) ValueAnimator.areAnimatorsEnabled()
            else Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) != 0f
        if (!enabled) {
            progress = 1f
            animationFinished = true
            invalidate()
            if (contentReady) finish()
            return
        }
        // Start the clock after the new overlay has actually been laid out and drawn.
        val listener = object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                viewTreeObserver.removeOnPreDrawListener(this)
                firstDraw = null
                postOnAnimation { if (completion != null) runAnimation() }
                return true
            }
        }
        firstDraw = listener
        viewTreeObserver.addOnPreDrawListener(listener)
        invalidate()
    }

    private fun runAnimation() {
        animator = ValueAnimator.ofFloat(0f, 1f).apply {
            duration = 400L
            interpolator = DecelerateInterpolator()
            addUpdateListener {
                // Finish the wipe before the handoff so its settled state is visible.
                val value = it.animatedValue as Float
                progress = (value / .875f).coerceAtMost(1f)
                invalidate()
            }
            addListener(object : AnimatorListenerAdapter() {
                override fun onAnimationEnd(animation: Animator) {
                    progress = 1f
                    animationFinished = true
                    invalidate()
                    if (contentReady) finish()
                }
            })
            start()
        }
    }

    fun finish() {
        firstDraw?.let { if (viewTreeObserver.isAlive) viewTreeObserver.removeOnPreDrawListener(it) }
        firstDraw = null
        animator?.removeAllListeners()
        animator?.removeAllUpdateListeners()
        animator?.cancel()
        animator = null
        val callback = completion
        completion = null
        callback?.invoke()
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        canvas.drawColor(background)
        // The platform icon view exposes masked bounds, not the 288dp artwork canvas.
        val side = minOf(288f * resources.displayMetrics.density, width.toFloat(), height.toFloat())
        val nativeCenter = width == sourceWidth && height == sourceHeight && iconFrame != null
        val centerX = if (nativeCenter) iconFrame!!.centerX() else width / 2f
        val centerY = if (nativeCenter) iconFrame!!.centerY() else height / 2f
        val frame = RectF(centerX - side / 2f, centerY - side / 2f, centerX + side / 2f, centerY + side / 2f)
        val saved = canvas.save()
        canvas.translate(frame.left, frame.top)
        canvas.scale(frame.width() / 216f, frame.height() / 216f)
        canvas.translate(54f, 54f)
        canvas.scale(10f / 9f, 10f / 9f, 54f, 54f)
        canvas.save()
        canvas.clipPath(circle)
        plate.draw(canvas)
        canvas.restore()
        paint.color = initialInk
        canvas.drawPath(mark, paint)
        // Erase beyond the antialiased plate edge so the settled J has no halo.
        canvas.clipRect(-2f, 108f - 110f * progress, 110f, 110f)
        canvas.drawColor(background)
        paint.color = if (dark) ColorUtils.blendARGB(primary, Color.WHITE, .10f * (1f - progress)) else primary
        canvas.drawPath(mark, paint)
        canvas.restoreToCount(saved)
    }

    override fun onDetachedFromWindow() {
        finish()
        super.onDetachedFromWindow()
    }
}
