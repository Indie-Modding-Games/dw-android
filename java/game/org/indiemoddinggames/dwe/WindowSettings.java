package org.indiemoddinggames.dwe;

import android.app.Activity;
import android.util.Log;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;

final class WindowSettings {
    private WindowSettings() {
    }

    static void hideSystemBars(Window window) {
        window.setDecorFitsSystemWindows(false);
        final WindowInsetsController controller = window.getInsetsController();
        if (controller != null) {
            controller.hide(WindowInsets.Type.systemBars());
            controller.setSystemBarsBehavior(
                    WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
        }
    }

    static String setPreferredRefreshRate(Activity activity, String hertz) {
        final float rate;
        try {
            rate = Float.parseFloat(hertz);
        } catch (NumberFormatException error) {
            return "not a rate: " + hertz;
        }
        activity.runOnUiThread(() -> {
            try {
                final Window window = activity.getWindow();
                final WindowManager.LayoutParams params = window.getAttributes();
                params.preferredRefreshRate = rate;
                window.setAttributes(params);
            } catch (RuntimeException error) {
                Log.e(DweConstants.LOG_TAG, "cannot set the refresh rate: " + error);
            }
        });
        return DweConstants.ANSWER_OK;
    }
}
