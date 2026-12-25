package org.indiemoddinggames.dwe;

import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorManager;
import android.util.Log;

final class HingeSensor extends SensorSubscription {
    private static final float NO_HINGE = -1.0F;
    private static final float HALF_OPEN_MIN = 30.0F;
    private static final float HALF_OPEN_MAX = 147.5F;

    private final Runnable onPostureChange;
    private volatile float angle = NO_HINGE;

    HingeSensor(Runnable onPostureChange) {
        super(Sensor.TYPE_HINGE_ANGLE, SensorManager.SENSOR_DELAY_UI);
        this.onPostureChange = onPostureChange;
    }

    float angle() {
        return angle;
    }

    boolean halfOpen() {
        return angle >= HALF_OPEN_MIN && angle <= HALF_OPEN_MAX;
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        final boolean wasHalfOpen = halfOpen();
        angle = event.values[0];
        Log.i(DweConstants.LOG_TAG, "hinge angle " + angle);
        if (halfOpen() != wasHalfOpen) {
            onPostureChange.run();
        }
    }
}
