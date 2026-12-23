package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.graphics.RectF
import android.os.Bundle
import android.os.SystemClock
import android.view.HapticFeedbackConstants
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityNodeInfo
import android.widget.FrameLayout
import kotlin.math.abs
import kotlin.math.roundToInt

@SuppressLint("ViewConstructor")
internal class PetView(context: Context, private val listener: Listener) : FrameLayout(context) {

    init {
        setWillNotDraw(false)
        descendantFocusability = FOCUS_BLOCK_DESCENDANTS
    }

    interface Listener {
        fun onDragStart()
        fun onDrag(dx: Int, dy: Int)
        fun onDragEnd(velocityX: Float)
        fun onDragCancel()
        fun onPoke(leftHalf: Boolean, x: Float, y: Float)

        fun onTap(leftHalf: Boolean)
        fun onLongPress(rawX: Float?, rawY: Float?)
        fun onMenuMove(rawX: Float, rawY: Float)
        fun onMenuEnd(rawX: Float, rawY: Float, cancelled: Boolean)

        fun onShownChanged(shown: Boolean)

        fun onBlendEnd()
    }

    private val paint = Paint().apply { isFilterBitmap = false; isAntiAlias = false; isDither = false }
    private val src = Rect()
    private val dst = RectF()
    private var sprites: PetSprites.Loaded? = null
    private var anim: PetAnimation? = null
    private var cell = -1

    var blends = true
        set(value) {
            field = value
            if (!value && fromAnim != null) {
                fromAnim = null
                post { listener.onBlendEnd() }
                invalidate()
            }
        }

    private var fromAnim: PetAnimation? = null
    private var fromCell = -1
    private var fadeStart = 0L
    private val fadeOut = Paint()
    private val fadeIn = Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.ADD) }
    var frame = FramePx(0, 0, 0, 0)
        private set

    val shown: PetAnimation? get() = anim

    val fadingFrom: PetAnimation? get() = fromAnim

    var lean = 0f
        set(value) {
            if (value == field) return
            field = value
            invalidate()
        }

    fun setSprites(loaded: PetSprites.Loaded?) {
        sprites = loaded
        paint.isFilterBitmap = loaded?.pack?.crisp == false
        anim = null
        cell = -1
        fromAnim = null
        frame = loaded?.frames?.rest ?: FramePx(0, 0, 0, 0)
        requestLayout()
        invalidate()
    }

    fun setFrame(next: FramePx): Boolean {
        if (next == frame) return false
        frame = next
        requestLayout()
        invalidate()
        return true
    }

    fun show(animation: PetAnimation, frameIndex: Int): Boolean {
        val s = sprites ?: return false
        if (s.sheet(animation) == null) return false
        val c = animation.frames.getOrNull(frameIndex)?.cell ?: return false
        if (animation === anim && c == cell) return true
        val previous = anim
        if (blends && previous != null && previous !== animation && cell >= 0 && !s.pack.pixelArt) {
            fromAnim = previous
            fromCell = cell
            fadeStart = SystemClock.uptimeMillis()
        }
        anim = animation
        cell = c
        invalidate()
        return true
    }

    val pixelWidth: Int get() = sprites?.frames?.rest?.width ?: 0
    val pixelHeight: Int get() = sprites?.frames?.rest?.height ?: 0

    val reach: FramePx get() = sprites?.frames?.reach ?: frame

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(frame.width, frame.height)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
    }

    override fun onInterceptTouchEvent(event: MotionEvent) = true

    override fun onDraw(canvas: Canvas) {
        val s = sprites ?: return
        val a = anim ?: return
        if (cell < 0) return
        val from = fromAnim
        val t = (SystemClock.uptimeMillis() - fadeStart).toFloat() / BLEND_MS
        val leaning = lean != 0f
        if (leaning) {
            val rest = s.frames.rest
            canvas.save()
            canvas.rotate(lean, (rest.left + rest.right) / 2f - frame.left, (rest.bottom - frame.top).toFloat())
        }
        if (from != null && t < 1f && s.sheet(from) != null) {
            val layer = canvas.saveLayer(null, null)
            fadeOut.set(paint)
            fadeOut.alpha = ((1f - t) * 255).roundToInt()
            drawCell(canvas, s, from, fromCell, fadeOut)
            fadeIn.isFilterBitmap = paint.isFilterBitmap
            fadeIn.alpha = (t * 255).roundToInt()
            drawCell(canvas, s, a, cell, fadeIn)
            canvas.restoreToCount(layer)
            postInvalidateOnAnimation()
        } else {
            if (from != null) {
                fromAnim = null
                post { listener.onBlendEnd() }
            }
            drawCell(canvas, s, a, cell, paint)
        }
        if (leaning) canvas.restore()
    }

    private fun drawCell(canvas: Canvas, s: PetSprites.Loaded, a: PetAnimation, cell: Int, paint: Paint) {
        val sheet = s.sheet(a) ?: return
        val r = sheet.perLogical
        val cw = (a.box.w * r).toInt()
        val ch = (a.box.h * r).toInt()
        val col = cell % a.cols
        val row = cell / a.cols
        src.set(col * cw, row * ch, (col + 1) * cw, (row + 1) * ch)
        if (src.right > sheet.bitmap.width || src.bottom > sheet.bitmap.height) return
        val at = s.frames.cell(a)
        dst.set(
            (at.left - frame.left).toFloat(), (at.top - frame.top).toFloat(),
            (at.right - frame.left).toFloat(), (at.bottom - frame.top).toFloat(),
        )
        canvas.drawBitmap(sheet.bitmap, src, dst, paint)
    }

    override fun onWindowVisibilityChanged(visibility: Int) {
        super.onWindowVisibilityChanged(visibility)
        listener.onShownChanged(visibility == VISIBLE)
    }


    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val longPressMs = ViewConfiguration.getLongPressTimeout().toLong()
    private var downX = 0f
    private var downY = 0f
    private var dragging = false
    private var longPressed = false
    private var touching = false
    private var lastX = 0f
    private var lastY = 0f
    private var tracker: VelocityTracker? = null
    private val taps = PetTaps(
        ViewConfiguration.getDoubleTapTimeout().toLong(),
        ViewConfiguration.get(context).scaledDoubleTapSlop.toFloat(),
    )
    private val longPress = Runnable {
        if (touching && !dragging) {
            longPressed = true
            taps.clear()
            performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            listener.onLongPress(lastX, lastY)
        }
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                if (!onBody(event.x, event.y)) return false
                downX = event.rawX
                downY = event.rawY
                lastX = downX
                lastY = downY
                touching = true
                dragging = false
                longPressed = false
                tracker?.recycle()
                tracker = VelocityTracker.obtain().also { it.addMovement(event) }
                postDelayed(longPress, longPressMs)
            }
            MotionEvent.ACTION_MOVE -> {
                if (!touching) return true
                lastX = event.rawX
                lastY = event.rawY
                tracker?.addMovement(event)
                val dx = event.rawX - downX
                val dy = event.rawY - downY
                if (!dragging && !longPressed && (abs(dx) > slop || abs(dy) > slop)) {
                    dragging = true
                    taps.clear()
                    removeCallbacks(longPress)
                    listener.onDragStart()
                }
                if (longPressed) listener.onMenuMove(event.rawX, event.rawY)
                else if (dragging) listener.onDrag(dx.roundToInt(), dy.roundToInt())
            }
            MotionEvent.ACTION_UP -> {
                if (!touching) return true
                removeCallbacks(longPress)
                tracker?.addMovement(event)
                when {
                    longPressed -> listener.onMenuEnd(event.rawX, event.rawY, false)
                    dragging -> listener.onDragEnd(velocity())
                    else -> {
                        val left = event.x + frame.left <
                            (sprites?.let { (it.pack.anchorX - it.window.x) * it.screenScale } ?: (width / 2f))
                        if (taps.second(event.downTime, event.eventTime, event.rawX, event.rawY)) listener.onTap(left)
                        else listener.onPoke(left, 0.5f, 0.5f)
                    }
                }
                reset()
            }
            MotionEvent.ACTION_CANCEL, MotionEvent.ACTION_POINTER_DOWN -> cancelGesture()
        }
        return true
    }

    private fun onBody(x: Float, y: Float): Boolean {
        val f = sprites?.frames ?: return true
        return f.hit(anim).contains(x + frame.left, y + frame.top)
    }

    private fun velocity(): Float {
        val t = tracker ?: return 0f
        t.computeCurrentVelocity(1000)
        return t.xVelocity
    }

    fun cancelInteraction() = cancelGesture()

    private fun cancelGesture() {
        taps.clear()
        val held = touching && longPressed
        val dragged = touching && dragging
        reset()
        if (held) listener.onMenuEnd(lastX, lastY, true)
        else if (dragged) listener.onDragCancel()
    }

    private fun reset() {
        removeCallbacks(longPress)
        touching = false
        longPressed = false
        dragging = false
        tracker?.recycle()
        tracker = null
    }

    override fun onDetachedFromWindow() {
        cancelGesture()
        super.onDetachedFromWindow()
    }


    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.className = "android.widget.Button"
        info.isClickable = true
        info.isLongClickable = true
        info.addAction(AccessibilityNodeInfo.AccessibilityAction(AccessibilityNodeInfo.ACTION_CLICK, AppStrings.get(context, R.string.pet_open_chat)))
        info.addAction(AccessibilityNodeInfo.AccessibilityAction(AccessibilityNodeInfo.ACTION_LONG_CLICK, AppStrings.get(context, R.string.pet_more)))
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean = when (action) {
        AccessibilityNodeInfo.ACTION_CLICK -> { listener.onTap(false); true }
        AccessibilityNodeInfo.ACTION_LONG_CLICK -> { listener.onLongPress(null, null); true }
        else -> super.performAccessibilityAction(action, arguments)
    }

    private companion object {
        const val BLEND_MS = 180f
    }
}
