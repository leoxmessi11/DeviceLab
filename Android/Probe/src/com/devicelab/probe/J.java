package com.devicelab.probe;

import android.content.Context;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;

/** Small helpers: JSON without checked exceptions, and the app's own files. */
final class J {
    private J() {}

    static JSONObject o(Object... kv) {
        JSONObject o = new JSONObject();
        for (int i = 0; i + 1 < kv.length; i += 2) put(o, String.valueOf(kv[i]), kv[i + 1]);
        return o;
    }

    static JSONObject put(JSONObject o, String k, Object v) {
        try { o.put(k, v == null ? JSONObject.NULL : v); } catch (Exception ignored) { }
        return o;
    }

    static JSONArray arr(Iterable<?> items) {
        JSONArray a = new JSONArray();
        for (Object x : items) a.put(x);
        return a;
    }

    static synchronized void append(Context c, String file, JSONObject line) {
        try (FileOutputStream f = c.openFileOutput(file, Context.MODE_APPEND)) {
            f.write((line.toString() + "\n").getBytes(StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
    }

    static synchronized void write(Context c, String file, String text) {
        try (FileOutputStream f = c.openFileOutput(file, Context.MODE_PRIVATE)) {
            f.write(text.getBytes(StandardCharsets.UTF_8));
        } catch (Exception ignored) { }
    }

    static String read(Context c, String file) {
        try (FileInputStream f = c.openFileInput(file)) {
            return new String(readAll(f), StandardCharsets.UTF_8);
        } catch (Exception e) {
            return "";
        }
    }

    static byte[] readAll(InputStream in) throws java.io.IOException {
        ByteArrayOutputStream out = new ByteArrayOutputStream();
        byte[] buf = new byte[8192];
        int n;
        while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
        return out.toByteArray();
    }

    /** One line in the app's lifecycle record (kept in the app's private files, read by the lab). */
    static void life(Context c, String event, String detail) {
        int orientation = c.getResources().getConfiguration().orientation;
        append(c, "lifecycle.jsonl", o("t", System.currentTimeMillis(), "pid", android.os.Process.myPid(),
                "event", event, "detail", detail,
                "orientation", orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE ? "landscape" : "portrait"));
    }
}
