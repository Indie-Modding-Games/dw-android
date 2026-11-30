package org.indiemoddinggames.dwe;

import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorManager;
import android.util.Log;

final class HingeSensor extends SensorSubscription {
    private static final float NO_HINGE = -1.0F;

    private volatile float angle = NO_HINGE;

    HingeSensor() {
        super(Sensor.TYPE_HINGE_ANGLE, SensorManager.SENSOR_DELAY_UI);
    }

    float angle() {
        return angle;
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        angle = event.values[0];
        Log.i(DweConstants.LOG_TAG, "hinge angle " + angle);
    }
}
