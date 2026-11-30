package org.indiemoddinggames.dwe;

import android.hardware.Sensor;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;

abstract class SensorSubscription implements SensorEventListener {
    private final int sensorType;
    private final int delay;

    SensorSubscription(int sensorType, int delay) {
        this.sensorType = sensorType;
        this.delay = delay;
    }

    final void register(SensorManager sensors) {
        final Sensor sensor = sensors.getDefaultSensor(sensorType);
        if (sensor != null) {
            sensors.registerListener(this, sensor, delay);
        }
    }

    final void unregister(SensorManager sensors) {
        sensors.unregisterListener(this);
    }

    @Override
    public final void onAccuracyChanged(Sensor sensor, int accuracy) {
    }
}
