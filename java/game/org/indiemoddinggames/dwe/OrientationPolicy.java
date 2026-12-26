package org.indiemoddinggames.dwe;

import android.app.Activity;
import android.content.pm.ActivityInfo;
import android.graphics.Rect;

final class OrientationPolicy {
    private static final float SQUARE_MAX_ASPECT = 1.25f;

    private OrientationPolicy() {
    }

    static int orientationFor(Activity activity, boolean halfOpen) {
        return halfOpen && isNearlySquare(activity) ? ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR
                                                    : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
    }

    private static boolean isNearlySquare(Activity activity) {
        final Rect display = activity.getWindowManager().getMaximumWindowMetrics().getBounds();
        final int longSide = Math.max(display.width(), display.height());
        final int shortSide = Math.min(display.width(), display.height());
        return longSide <= shortSide * SQUARE_MAX_ASPECT;
    }
}
