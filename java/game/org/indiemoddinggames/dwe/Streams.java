package org.indiemoddinggames.dwe;

import java.io.ByteArrayInputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

final class Streams {
    private static final int BUFFER_BYTES = 1 << 16;

    private Streams() {
    }

    static void copy(InputStream in, File target) throws IOException {
        try (FileOutputStream out = new FileOutputStream(target)) {
            final byte[] buffer = new byte[BUFFER_BYTES];
            for (int read = in.read(buffer); read > 0; read = in.read(buffer)) {
                out.write(buffer, 0, read);
            }
            out.getFD().sync();
        }
    }

    static void writeText(File target, String text) throws IOException {
        copy(new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8)), target);
    }

    static String readText(File source) throws IOException {
        try (InputStream in = new FileInputStream(source)) {
            return new String(in.readAllBytes(), StandardCharsets.UTF_8).trim();
        }
    }
}
