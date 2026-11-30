package org.indiemoddinggames.dwe;

import android.app.Activity;
import android.content.pm.ActivityInfo;
import android.graphics.Rect;

final class OrientationPolicy {
    private static final int TABLET_MIN_SIDE_DP = 600;

    private OrientationPolicy() {
    }

    static int orientationFor(Activity activity) {
        return isSmallScreen(activity) ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                                       : ActivityInfo.SCREEN_ORIENTATION_FULL_SENSOR;
    }

    private static boolean isSmallScreen(Activity activity) {
        final Rect display = activity.getWindowManager().getMaximumWindowMetrics().getBounds();
        final float density = activity.getResources().getDisplayMetrics().density;
        return Math.min(display.width(), display.height()) / density < TABLET_MIN_SIDE_DP;
    }
}
