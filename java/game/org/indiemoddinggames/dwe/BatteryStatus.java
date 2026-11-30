package org.indiemoddinggames.dwe;

import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.os.BatteryManager;

final class BatteryStatus {
    static final int UNKNOWN = -1;
    private static final int CHARGING_FLAG = 1000;
    private static final int PERCENT = 100;
    private static final int NOT_PLUGGED = 0;

    private BatteryStatus() {
    }

    static int read(Context context) {
        final IntentFilter batteryChanged = new IntentFilter(Intent.ACTION_BATTERY_CHANGED);
        final Intent status = context.registerReceiver(null, batteryChanged);
        if (status == null) {
            return UNKNOWN;
        }
        final int level = status.getIntExtra(BatteryManager.EXTRA_LEVEL, UNKNOWN);
        final int scale = status.getIntExtra(BatteryManager.EXTRA_SCALE, PERCENT);
        final int plugged = status.getIntExtra(BatteryManager.EXTRA_PLUGGED, NOT_PLUGGED);
        if (level < 0 || scale <= 0) {
            return UNKNOWN;
        }
        return level * PERCENT / scale + (plugged != NOT_PLUGGED ? CHARGING_FLAG : 0);
    }
}
