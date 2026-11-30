package org.indiemoddinggames.dwe;

import android.os.Process;
import android.util.Log;

import java.io.File;
import java.io.IOException;

final class GameLock {
    private final File file;

    GameLock(File filesDir) {
        file = new File(filesDir, DweConstants.GAME_LOCK_FILE);
    }

    void acquire() {
        try {
            Streams.writeText(file, Integer.toString(Process.myPid()));
        } catch (IOException | RuntimeException error) {
            Log.e(DweConstants.LOG_TAG, "cannot write the game's lock file: " + error);
        }
    }

    void release() {
        try {
            if (!file.delete() && file.exists()) {
                Log.w(DweConstants.LOG_TAG, "cannot remove " + file);
            }
        } catch (RuntimeException error) {
            Log.e(DweConstants.LOG_TAG, "cannot remove the game's lock file: " + error);
        }
    }
}
