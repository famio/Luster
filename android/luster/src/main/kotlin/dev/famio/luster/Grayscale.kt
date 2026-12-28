package dev.famio.luster

import androidx.annotation.RestrictTo

/**
 * The colour matrix that takes [amount] of the colour out of a finished
 * picture, 0 to 1, weighing sRGB as shown: the same on every platform. Null
 * when there is none to take out. Public for luster-compose only.
 */
@RestrictTo(RestrictTo.Scope.LIBRARY_GROUP)
fun grayscaleMatrix(amount: Float): FloatArray? {
    // Not a number is none, too.
    if (!(amount > 0f)) return null
    val taken = amount.coerceAtMost(1f)
    val kept = 1 - taken
    val (r, g, b) = Triple(0.2126f * taken, 0.7152f * taken, 0.0722f * taken)
    return floatArrayOf(
        r + kept, g, b, 0f, 0f,
        r, g + kept, b, 0f, 0f,
        r, g, b + kept, 0f, 0f,
        0f, 0f, 0f, 1f, 0f,
    )
}
