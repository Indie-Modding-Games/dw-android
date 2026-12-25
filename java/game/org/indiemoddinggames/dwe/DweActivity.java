package org.indiemoddinggames.dwe;

import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.hardware.SensorManager;
import android.media.AudioManager;
import android.os.Bundle;
import android.os.Process;
import android.util.Log;
import android.view.HapticFeedbackConstants;

import org.libsdl.app.SDLActivity;

import java.io.IOException;

public class DweActivity extends SDLActivity {
    public static final String EXTRA_ARGS = "org.indiemoddinggames.dwe.extra.ARGS";
    private static final String GAME_LIBRARY = "dwe-game";
    private static final String MAIN_FUNCTION = "main";

    private final HingeSensor hinge = new HingeSensor(this::applyOrientation);
    private final ShakeDetector shake = new ShakeDetector();
    private GameLock lock;
    private SensorManager sensors;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        lock = new GameLock(getFilesDir());
        lock.acquire();
        try {
            new PackInstaller(this).install();
        } catch (IOException | RuntimeException error) {
            Log.e(DweConstants.LOG_TAG, "cannot copy the team's packs: " + error);
        }
        super.onCreate(savedInstanceState);
        setVolumeControlStream(AudioManager.STREAM_MUSIC);
        applyOrientation();
    }

    @Override
    protected void onDestroy() {
        lock.release();
        super.onDestroy();
        if (isFinishing()) {
            Process.killProcess(Process.myPid());
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        sensors = (SensorManager) getSystemService(SENSOR_SERVICE);
        if (sensors != null) {
            hinge.register(sensors);
            shake.register(sensors);
        }
    }

    @Override
    protected void onPause() {
        if (sensors != null) {
            hinge.unregister(sensors);
            shake.unregister(sensors);
        }
        super.onPause();
    }

    @Override
    public void onWindowFocusChanged(boolean hasFocus) {
        super.onWindowFocusChanged(hasFocus);
        if (hasFocus) {
            WindowSettings.hideSystemBars(getWindow());
        }
    }

    @Override
    public void setRequestedOrientation(int requested) {
        super.setRequestedOrientation(OrientationPolicy.orientationFor(this, hinge.halfOpen()));
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        applyOrientation();
    }

    private void applyOrientation() {
        setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
    }

    @Override
    protected String[] getLibraries() {
        return new String[] {GAME_LIBRARY};
    }

    @Override
    protected String[] getArguments() {
        final Intent intent = getIntent();
        final String[] args = intent != null ? intent.getStringArrayExtra(EXTRA_ARGS) : null;
        return args != null ? args : new String[0];
    }

    @Override
    protected String getMainFunction() {
        return MAIN_FUNCTION;
    }

    public float foldAngle() {
        return hinge.angle();
    }

    public int shakeCount() {
        return shake.count();
    }

    public int batteryState() {
        return BatteryStatus.read(this);
    }

    public void tick() {
        runOnUiThread(() -> getWindow().getDecorView()
                .performHapticFeedback(HapticFeedbackConstants.VIRTUAL_KEY));
    }

    public String setPreferredRefreshRate(String hertz) {
        return WindowSettings.setPreferredRefreshRate(this, hertz);
    }

    public String restartToLauncher() {
        try {
            RestartActivity.startFrom(this);
            return DweConstants.ANSWER_OK;
        } catch (RuntimeException error) {
            Log.e(DweConstants.LOG_TAG, "cannot go back to the launcher: " + error);
            return String.valueOf(error.getMessage());
        }
    }
}
