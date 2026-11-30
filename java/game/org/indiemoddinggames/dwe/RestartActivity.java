package org.indiemoddinggames.dwe;

import android.app.Activity;
import android.content.Intent;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.util.Log;

import java.io.File;

public class RestartActivity extends Activity {
    private static final String EXTRA_PID = "pid";
    private static final int NO_PID = -1;
    private static final String PROC_ROOT = "/proc/";
    private static final long POLL_MS = 100L;
    private static final long GRACE_MS = 4000L;

    private final Handler handler = new Handler(Looper.getMainLooper());
    private int gamePid;
    private long waited = 0L;

    static void startFrom(Activity game) {
        final Intent restart = new Intent(game, RestartActivity.class);
        restart.putExtra(EXTRA_PID, Process.myPid());
        restart.addFlags(Intent.FLAG_ACTIVITY_NO_ANIMATION);
        game.startActivity(restart);
    }

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        gamePid = getIntent().getIntExtra(EXTRA_PID, NO_PID);
        handler.post(this::waitForGame);
    }

    private void waitForGame() {
        final boolean alive = gamePid > 0 && new File(PROC_ROOT + gamePid).exists();
        if (alive && waited < GRACE_MS) {
            waited += POLL_MS;
            handler.postDelayed(this::waitForGame, POLL_MS);
            return;
        }
        if (alive) {
            Log.w(DweConstants.LOG_TAG,
                    "the game's process " + gamePid + " did not end, stopping it");
            Process.killProcess(gamePid);
        }
        bringLauncherToFront();
        finish();
        Process.killProcess(Process.myPid());
    }

    private void bringLauncherToFront() {
        final Intent launch = getPackageManager().getLaunchIntentForPackage(getPackageName());
        if (launch != null) {
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_REORDER_TO_FRONT);
            startActivity(launch);
        }
    }
}
