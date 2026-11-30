package org.indiemoddinggames.dwe;

import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorManager;
import android.os.SystemClock;

final class ShakeDetector extends SensorSubscription {
    private static final int AXES = 3;
    private static final float GRAVITY_KEPT = 0.9F;
    private static final float GRAVITY_TAKEN = 0.1F;
    private static final float THRESHOLD = 7.0F;
    private static final long GAP_MS = 120L;

    private final float[] gravity = new float[AXES];
    private volatile long lastShake = 0L;
    private volatile int count = 0;

    ShakeDetector() {
        super(Sensor.TYPE_ACCELEROMETER, SensorManager.SENSOR_DELAY_GAME);
    }

    int count() {
        return count;
    }

    @Override
    public void onSensorChanged(SensorEvent event) {
        if (linearAcceleration(event.values) > THRESHOLD) {
            countJolt();
        }
    }

    private void countJolt() {
        final long now = SystemClock.uptimeMillis();
        if (now - lastShake >= GAP_MS) {
            count++;
        }
        lastShake = now;
    }

    private double linearAcceleration(float[] values) {
        float sum = 0.0F;
        for (int i = 0; i < AXES; i++) {
            gravity[i] = GRAVITY_KEPT * gravity[i] + GRAVITY_TAKEN * values[i];
            final float linear = values[i] - gravity[i];
            sum += linear * linear;
        }
        return Math.sqrt(sum);
    }
}
