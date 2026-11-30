package org.indiemoddinggames.dwe;

import android.content.Context;
import android.content.pm.PackageManager;
import android.util.Log;

import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.util.Arrays;
import java.util.HashSet;
import java.util.Set;

final class PackInstaller {
    private static final String STAMP = ".installed";
    private static final String PARTIAL_SUFFIX = ".partial";

    private final Context context;
    private final File folder;
    private final File stamp;

    PackInstaller(Context context) {
        this.context = context;
        folder = new File(context.getFilesDir(), DweConstants.PACKS_FOLDER);
        stamp = new File(folder, STAMP);
    }

    void install() throws IOException {
        final String version = apkVersion();
        if (!needsCopy(version)) {
            return;
        }
        final String[] names = context.getAssets().list(DweConstants.PACKS_FOLDER);
        if (names == null || names.length == 0) {
            return;
        }
        if (!folder.isDirectory() && !folder.mkdirs()) {
            throw new IOException("cannot create " + folder);
        }
        prune(names);
        for (String name : names) {
            copy(name);
        }
        Streams.writeText(stamp, version);
        Log.i(DweConstants.LOG_TAG, "copied " + names.length + " packs to " + folder);
    }

    private String apkVersion() throws IOException {
        try {
            final String name = context.getPackageName();
            final long updated = context.getPackageManager().getPackageInfo(name, 0).lastUpdateTime;
            return Long.toString(updated);
        } catch (PackageManager.NameNotFoundException error) {
            throw new IOException(error);
        }
    }

    private boolean needsCopy(String version) throws IOException {
        return !stamp.isFile() || !version.equals(Streams.readText(stamp));
    }

    private void prune(String[] wantedNames) {
        final Set<String> wanted = new HashSet<>(Arrays.asList(wantedNames));
        final String[] present = folder.list();
        if (present == null) {
            return;
        }
        for (String name : present) {
            if (!wanted.contains(name) && !name.equals(STAMP)) {
                new File(folder, name).delete();
            }
        }
    }

    private void copy(String name) throws IOException {
        final File target = new File(folder, name);
        final File partial = new File(folder, name + PARTIAL_SUFFIX);
        try (InputStream in = context.getAssets().open(DweConstants.PACKS_FOLDER + "/" + name)) {
            Streams.copy(in, partial);
        }
        if (!partial.renameTo(target)) {
            throw new IOException("cannot move " + partial + " to " + target);
        }
    }
}
