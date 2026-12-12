package com.devicelab.probe;

import android.Manifest;
import android.app.Activity;
import android.app.ActivityManager;
import android.app.LocaleManager;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.job.JobInfo;
import android.app.job.JobScheduler;
import android.bluetooth.BluetoothAdapter;
import android.bluetooth.BluetoothManager;
import android.bluetooth.le.BluetoothLeScanner;
import android.bluetooth.le.ScanCallback;
import android.bluetooth.le.ScanResult;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.ComponentName;
import android.content.ContentProviderOperation;
import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.ImageFormat;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.hardware.biometrics.BiometricManager;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.hardware.camera2.params.StreamConfigurationMap;
import android.health.connect.HealthConnectException;
import android.health.connect.HealthConnectManager;
import android.health.connect.InsertRecordsResponse;
import android.health.connect.ReadRecordsRequestUsingFilters;
import android.health.connect.ReadRecordsResponse;
import android.health.connect.TimeInstantRangeFilter;
import android.health.connect.datatypes.ExerciseSessionRecord;
import android.health.connect.datatypes.ExerciseSessionType;
import android.health.connect.datatypes.HeartRateRecord;
import android.health.connect.datatypes.Metadata;
import android.health.connect.datatypes.Record;
import android.health.connect.datatypes.SleepSessionRecord;
import android.health.connect.datatypes.StepsRecord;
import android.location.Location;
import android.location.LocationManager;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.Image;
import android.media.ImageReader;
import android.media.MediaRecorder;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;
import android.net.Uri;
import android.net.wifi.WifiManager;
import android.opengl.EGL14;
import android.opengl.EGLConfig;
import android.opengl.EGLContext;
import android.opengl.EGLDisplay;
import android.opengl.EGLSurface;
import android.opengl.GLES20;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.OutcomeReceiver;
import android.os.StatFs;
import android.provider.ContactsContract;
import android.provider.MediaStore;
import android.service.notification.StatusBarNotification;
import android.telephony.TelephonyManager;
import android.util.DisplayMetrics;
import android.util.Size;
import android.view.Display;
import android.view.WindowMetrics;
import org.json.JSONArray;
import org.json.JSONObject;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.URL;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.time.Instant;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;
import java.util.TimeZone;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.Executor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/**
 * Every test the app runs. Each returns what Android really returned, with a verdict:
 * PASS (the function was used and returned real data), PARTIAL (it works only in part, with the reason),
 * FAIL (it did not work, with the error) or NOT TESTED (it could not be tried here, with the reason).
 * Nothing is invented: when Android returns nothing, the report says so.
 */
final class Probes {
    private Probes() {}

    interface Probe { JSONObject run() throws Exception; }

    static JSONObject section(JSONObject report, String name, Consumer<String> say, Probe p) {
        long t = System.currentTimeMillis();
        JSONObject o;
        try {
            o = p.run();
        } catch (Throwable e) {
            o = J.o("result", "FAIL", "error", e.toString());
        }
        J.put(o, "ms", System.currentTimeMillis() - t);
        J.put(report, name, o);
        say.accept(name + ": " + o.optString("result", "info") + (o.has("why") ? " (" + o.optString("why") + ")" : ""));
        return o;
    }

    static boolean granted(Context c, String p) {
        return c.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED;
    }

    static JSONObject perms(Context c, String... ps) {
        JSONObject o = new JSONObject();
        for (String p : ps) J.put(o, p, granted(c, p) ? "granted" : "denied");
        return o;
    }

    static boolean allGranted(Context c, String... ps) {
        for (String p : ps) if (!granted(c, p)) return false;
        return true;
    }

    static JSONObject verdict(JSONObject o, String result, String why) {
        J.put(o, "result", result);
        if (why != null) J.put(o, "why", why);
        return o;
    }

    // ---------------------------------------------------------------- the whole run

    static JSONObject runAll(Activity a, String device, String label, String server, Consumer<String> say) throws Exception {
        JSONObject r = J.o("device", device, "profile", label, "started", System.currentTimeMillis(),
                "app", "DeviceLab Probe 1.0 (native Android app)", "pid", android.os.Process.myPid());
        section(r, "environment", say, () -> environment(a));
        section(r, "device", say, () -> deviceInfo(a));
        section(r, "display", say, () -> display(a));
        section(r, "memory_storage_battery", say, () -> memoryStorageBattery(a));
        section(r, "gpu", say, Probes::gpu);
        section(r, "locale", say, () -> locale(a));
        section(r, "session", say, () -> session(a, device));
        section(r, "network", say, () -> network(a, server, device));
        section(r, "sensors", say, () -> sensors(a));
        JSONObject perm = new JSONObject();
        J.put(r, "permissions", perm);
        section(perm, "camera", say, () -> camera(a));
        section(perm, "microphone", say, () -> microphone(a));
        section(perm, "location", say, () -> location(a));
        section(perm, "photos_media", say, () -> photos(a));
        section(perm, "contacts", say, () -> contacts(a, device));
        section(perm, "notifications", say, () -> notifications(a, device));
        section(perm, "bluetooth", say, () -> bluetooth(a));
        section(perm, "nearby_devices", say, () -> nearbyWifi(a));
        section(perm, "files_storage", say, () -> files(a, device));
        section(perm, "motion_sensors", say, () -> motion(a, r.optJSONObject("sensors")));
        section(perm, "health_data", say, () -> health(a));
        section(perm, "background_activity", say, () -> background(a));
        section(perm, "biometric", say, () -> biometric(a));
        section(perm, "clipboard", say, () -> clipboard(a, device));
        JSONObject summary = new JSONObject();
        for (java.util.Iterator<String> it = perm.keys(); it.hasNext(); ) {
            String k = it.next();
            String v = perm.optJSONObject(k).optString("result", "?");
            J.put(summary, v, summary.optInt(v) + 1);
        }
        J.put(r, "summary", summary);
        J.put(r, "finished", System.currentTimeMillis());
        J.write(a, "report.json", r.toString(2));
        section(r, "report_upload", say, () -> post(server + "/native/report?d=" + device, r.toString()));
        J.write(a, "report.json", r.toString(2));
        return r;
    }

    // ---------------------------------------------------------------- what kind of device this is

    static JSONObject environment(Context c) {
        List<String> signs = new ArrayList<>();
        if ("ranchu".equals(Build.HARDWARE) || "goldfish".equals(Build.HARDWARE)) signs.add("hardware is '" + Build.HARDWARE + "' (the Android Emulator's virtual board)");
        if (Build.PRODUCT.contains("sdk_gphone") || Build.MODEL.contains("sdk_gphone")) signs.add("product '" + Build.PRODUCT + "' is Google's emulator system image");
        if (Build.FINGERPRINT.contains("generic") || Build.FINGERPRINT.contains("emulator")) signs.add("build fingerprint names a generic/emulator build");
        boolean emu = !signs.isEmpty();
        return J.o("kind", emu ? "Android emulator (virtual phone)" : "physical Android device (no emulator signs found)",
                "is_emulator", emu, "emulator_signs", J.arr(signs), "native_app", true,
                "runtime", "native Android app (Java on ART)", "browser", false,
                "note", "Read from Android's own Build values; the app does not change them.");
    }

    static JSONObject deviceInfo(Context c) {
        return J.o("manufacturer", Build.MANUFACTURER, "brand", Build.BRAND, "model", Build.MODEL, "device", Build.DEVICE,
                "product", Build.PRODUCT, "hardware", Build.HARDWARE, "board", Build.BOARD, "fingerprint", Build.FINGERPRINT,
                "android_version", Build.VERSION.RELEASE, "sdk", Build.VERSION.SDK_INT, "security_patch", Build.VERSION.SECURITY_PATCH,
                "abis", J.arr(Arrays.asList(Build.SUPPORTED_ABIS)), "cpu_cores", Runtime.getRuntime().availableProcessors(),
                "kernel", System.getProperty("os.version"), "vm", System.getProperty("java.vm.version"),
                "soc", Build.SOC_MANUFACTURER + " " + Build.SOC_MODEL,
                "features", features(c));
    }

    static JSONArray features(Context c) {
        String[] fs = {PackageManager.FEATURE_TOUCHSCREEN_MULTITOUCH, PackageManager.FEATURE_CAMERA_ANY, PackageManager.FEATURE_MICROPHONE,
                PackageManager.FEATURE_LOCATION_GPS, PackageManager.FEATURE_BLUETOOTH, PackageManager.FEATURE_BLUETOOTH_LE,
                PackageManager.FEATURE_WIFI, PackageManager.FEATURE_TELEPHONY, PackageManager.FEATURE_FINGERPRINT, PackageManager.FEATURE_FACE,
                PackageManager.FEATURE_NFC, PackageManager.FEATURE_SENSOR_ACCELEROMETER, PackageManager.FEATURE_SENSOR_GYROSCOPE,
                PackageManager.FEATURE_SENSOR_COMPASS, PackageManager.FEATURE_SENSOR_LIGHT, PackageManager.FEATURE_SENSOR_PROXIMITY,
                PackageManager.FEATURE_SENSOR_STEP_COUNTER, PackageManager.FEATURE_SENSOR_HEART_RATE};
        JSONArray a = new JSONArray();
        PackageManager pm = c.getPackageManager();
        for (String f : fs) a.put(f.replace("android.hardware.", "") + "=" + pm.hasSystemFeature(f));
        return a;
    }

    static JSONObject display(Activity a) {
        WindowMetrics wm = a.getWindowManager().getCurrentWindowMetrics();
        DisplayMetrics dm = a.getResources().getDisplayMetrics();
        Display d = a.getDisplay();
        Display.Mode m = d == null ? null : d.getMode();
        return J.o("window_px", wm.getBounds().width() + "x" + wm.getBounds().height(),
                "panel_px", m == null ? null : m.getPhysicalWidth() + "x" + m.getPhysicalHeight(),
                "density_dpi", dm.densityDpi, "scale", dm.density, "xdpi", dm.xdpi, "ydpi", dm.ydpi,
                "dp", Math.round(wm.getBounds().width() / dm.density) + "x" + Math.round(wm.getBounds().height() / dm.density),
                "refresh_hz", m == null ? null : m.getRefreshRate(),
                "orientation", a.getResources().getConfiguration().orientation == 2 ? "landscape" : "portrait");
    }

    static JSONObject memoryStorageBattery(Context c) {
        ActivityManager am = c.getSystemService(ActivityManager.class);
        ActivityManager.MemoryInfo mi = new ActivityManager.MemoryInfo();
        am.getMemoryInfo(mi);
        StatFs fs = new StatFs(c.getFilesDir().getAbsolutePath());
        BatteryManager bm = c.getSystemService(BatteryManager.class);
        Intent b = c.registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        return J.o("memory_total_mb", mi.totalMem / 1048576, "memory_available_mb", mi.availMem / 1048576, "low_ram", am.isLowRamDevice(),
                "memory_class_mb", am.getMemoryClass(),
                "storage_total_mb", fs.getTotalBytes() / 1048576, "storage_free_mb", fs.getAvailableBytes() / 1048576,
                "battery_percent", bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY),
                "battery_status", b == null ? null : b.getIntExtra(BatteryManager.EXTRA_STATUS, -1),
                "battery_plugged", b == null ? null : b.getIntExtra(BatteryManager.EXTRA_PLUGGED, -1),
                "battery_temperature_c", b == null ? null : b.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 0) / 10.0,
                "battery_technology", b == null ? null : b.getStringExtra(BatteryManager.EXTRA_TECHNOLOGY));
    }

    static JSONObject gpu() {
        EGLDisplay d = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY);
        int[] v = new int[2];
        if (!EGL14.eglInitialize(d, v, 0, v, 1)) return verdict(new JSONObject(), "FAIL", "EGL did not start");
        int[] attr = {EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT, EGL14.EGL_SURFACE_TYPE, EGL14.EGL_PBUFFER_BIT, EGL14.EGL_NONE};
        EGLConfig[] cf = new EGLConfig[1];
        int[] n = new int[1];
        EGL14.eglChooseConfig(d, attr, 0, cf, 0, 1, n, 0);
        EGLContext ctx = EGL14.eglCreateContext(d, cf[0], EGL14.EGL_NO_CONTEXT, new int[]{EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE}, 0);
        EGLSurface s = EGL14.eglCreatePbufferSurface(d, cf[0], new int[]{EGL14.EGL_WIDTH, 1, EGL14.EGL_HEIGHT, 1, EGL14.EGL_NONE}, 0);
        EGL14.eglMakeCurrent(d, s, s, ctx);
        JSONObject o = J.o("egl", v[0] + "." + v[1], "vendor", GLES20.glGetString(GLES20.GL_VENDOR),
                "renderer", GLES20.glGetString(GLES20.GL_RENDERER), "version", GLES20.glGetString(GLES20.GL_VERSION));
        EGL14.eglMakeCurrent(d, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT);
        EGL14.eglDestroySurface(d, s);
        EGL14.eglDestroyContext(d, ctx);
        EGL14.eglTerminate(d);
        return o;
    }

    static JSONObject locale(Context c) {
        LocaleManager lm = c.getSystemService(LocaleManager.class);
        TimeZone tz = TimeZone.getDefault();
        return J.o("locale", Locale.getDefault().toLanguageTag(),
                "app_locales", lm == null ? null : lm.getApplicationLocales().toLanguageTags(),
                "system_locales", lm == null ? null : lm.getSystemLocales().toLanguageTags(),
                "time_zone", tz.getID(), "utc_offset_min", tz.getOffset(System.currentTimeMillis()) / 60000);
    }

    // ---------------------------------------------------------------- session and storage of this app copy

    static JSONObject session(Context c, String device) {
        SharedPreferences p = c.getSharedPreferences("session", Context.MODE_PRIVATE);
        String id = p.getString("id", null);
        boolean fresh = id == null;
        if (fresh) id = UUID.randomUUID().toString();
        int runs = p.getInt("runs", 0) + 1;
        long first = p.getLong("first", System.currentTimeMillis());
        p.edit().putString("id", id).putInt("runs", runs).putLong("first", first).putString("device", device).commit();
        SQLiteDatabase db = c.openOrCreateDatabase("lab.db", Context.MODE_PRIVATE, null);
        db.execSQL("CREATE TABLE IF NOT EXISTS runs (t INTEGER, pid INTEGER, device TEXT)");
        db.execSQL("INSERT INTO runs VALUES (?, ?, ?)", new Object[]{System.currentTimeMillis(), android.os.Process.myPid(), device});
        Cursor cur = db.rawQuery("SELECT COUNT(*) FROM runs", null);
        cur.moveToFirst();
        long rows = cur.getLong(0);
        cur.close();
        db.close();
        return J.o("session_id", id, "new_session", fresh, "runs_with_this_session", runs, "first_seen", first,
                "database_rows", rows, "stored_in", "this app's private storage on this device only");
    }

    // ---------------------------------------------------------------- network

    static JSONObject network(Context c, String server, String device) throws Exception {
        ConnectivityManager cm = c.getSystemService(ConnectivityManager.class);
        Network n = cm.getActiveNetwork();
        JSONObject o = new JSONObject();
        if (n != null) {
            NetworkCapabilities nc = cm.getNetworkCapabilities(n);
            LinkProperties lp = cm.getLinkProperties(n);
            List<String> t = new ArrayList<>();
            if (nc != null) {
                if (nc.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) t.add("wifi");
                if (nc.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR)) t.add("cellular");
                if (nc.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) t.add("ethernet");
                if (nc.hasTransport(NetworkCapabilities.TRANSPORT_VPN)) t.add("vpn");
                J.put(o, "internet", nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET));
                J.put(o, "validated", nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED));
                J.put(o, "not_metered", nc.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED));
                J.put(o, "down_kbps", nc.getLinkDownstreamBandwidthKbps());
                J.put(o, "up_kbps", nc.getLinkUpstreamBandwidthKbps());
            }
            J.put(o, "transports", J.arr(t));
            if (lp != null) {
                List<String> addrs = new ArrayList<>();
                for (LinkAddress la : lp.getLinkAddresses()) addrs.add(la.toString());
                List<String> dns = new ArrayList<>();
                for (InetAddress d : lp.getDnsServers()) dns.add(d.getHostAddress());
                J.put(o, "interface", lp.getInterfaceName());
                J.put(o, "device_addresses", J.arr(addrs));
                J.put(o, "dns_servers", J.arr(dns));
                J.put(o, "private_dns", lp.isPrivateDnsActive());
            }
        }
        TelephonyManager tm = c.getSystemService(TelephonyManager.class);
        if (tm != null) J.put(o, "mobile_network_name", tm.getNetworkOperatorName());
        JSONArray pings = new JSONArray();
        JSONObject seen = null;
        for (int i = 0; i < 5; i++) {
            long t0 = System.nanoTime();
            JSONObject res = get(server + "/native/hello?d=" + device + "&n=" + i);
            pings.put((System.nanoTime() - t0) / 1_000_000);
            if (seen == null) seen = res;
        }
        J.put(o, "server_round_trips_ms", pings);
        J.put(o, "server_saw", seen);
        boolean ok = seen != null && seen.optBoolean("ok");
        return verdict(o, ok ? "PASS" : "FAIL", ok ? null : "the test website did not answer");
    }

    static JSONObject get(String url) throws Exception {
        HttpURLConnection h = (HttpURLConnection) new URL(url).openConnection();
        h.setConnectTimeout(8000);
        h.setReadTimeout(8000);
        h.setRequestProperty("X-DeviceLab-Test", "native-probe");
        try (InputStream in = h.getInputStream()) {
            return new JSONObject(new String(J.readAll(in), StandardCharsets.UTF_8));
        } finally {
            h.disconnect();
        }
    }

    static JSONObject post(String url, String body) throws Exception {
        HttpURLConnection h = (HttpURLConnection) new URL(url).openConnection();
        h.setConnectTimeout(8000);
        h.setReadTimeout(15000);
        h.setDoOutput(true);
        h.setRequestMethod("POST");
        h.setRequestProperty("Content-Type", "application/json");
        h.setRequestProperty("X-DeviceLab-Test", "native-probe");
        try (OutputStream out = h.getOutputStream()) { out.write(body.getBytes(StandardCharsets.UTF_8)); }
        int code = h.getResponseCode();
        h.disconnect();
        return verdict(J.o("http_status", code, "bytes", body.length()), code == 200 ? "PASS" : "FAIL", code == 200 ? null : "HTTP " + code);
    }

    // ---------------------------------------------------------------- sensors

    static JSONObject sensors(Context c) throws Exception {
        SensorManager sm = c.getSystemService(SensorManager.class);
        JSONArray list = new JSONArray();
        for (Sensor s : sm.getSensorList(Sensor.TYPE_ALL)) {
            list.put(J.o("name", s.getName(), "vendor", s.getVendor(), "type", s.getStringType(), "max_range", s.getMaximumRange(),
                    "resolution", s.getResolution(), "power_ma", s.getPower(), "wake_up", s.isWakeUpSensor()));
        }
        int[] want = {Sensor.TYPE_ACCELEROMETER, Sensor.TYPE_GYROSCOPE, Sensor.TYPE_MAGNETIC_FIELD, Sensor.TYPE_LIGHT,
                Sensor.TYPE_PROXIMITY, Sensor.TYPE_PRESSURE, Sensor.TYPE_AMBIENT_TEMPERATURE, Sensor.TYPE_RELATIVE_HUMIDITY,
                Sensor.TYPE_GRAVITY, Sensor.TYPE_LINEAR_ACCELERATION, Sensor.TYPE_ROTATION_VECTOR, Sensor.TYPE_STEP_COUNTER,
                Sensor.TYPE_HEART_RATE};
        HandlerThread ht = new HandlerThread("sensors");
        ht.start();
        Handler h = new Handler(ht.getLooper());
        JSONObject readings = new JSONObject();
        List<String> missing = new ArrayList<>();
        List<Sensor> present = new ArrayList<>();
        for (int t : want) {
            Sensor s = sm.getDefaultSensor(t);
            if (s == null) missing.add(typeName(t)); else present.add(s);
        }
        CountDownLatch latch = new CountDownLatch(present.size());
        List<SensorEventListener> ls = new ArrayList<>();
        for (Sensor s : present) {
            SensorEventListener l = new SensorEventListener() {
                boolean got;
                @Override public void onSensorChanged(SensorEvent e) {
                    if (got) return;
                    got = true;
                    JSONArray vals = new JSONArray();
                    for (float f : e.values) { try { vals.put(Math.round(f * 1000) / 1000.0); } catch (Exception ignored) { } }
                    J.put(readings, typeName(s.getType()), J.o("values", vals, "accuracy", e.accuracy, "sensor", s.getName()));
                    latch.countDown();
                }
                @Override public void onAccuracyChanged(Sensor s2, int a) { }
            };
            ls.add(l);
            sm.registerListener(l, s, SensorManager.SENSOR_DELAY_NORMAL, h);
        }
        latch.await(4, TimeUnit.SECONDS);
        for (SensorEventListener l : ls) sm.unregisterListener(l);
        ht.quitSafely();
        List<String> silent = new ArrayList<>();
        for (Sensor s : present) if (!readings.has(typeName(s.getType()))) silent.add(typeName(s.getType()));
        JSONObject o = J.o("all_sensors", list, "readings", readings, "not_on_this_device", J.arr(missing), "no_value_in_4s", J.arr(silent));
        boolean core = readings.has("accelerometer") && readings.has("gyroscope") && readings.has("magnetic_field");
        return verdict(o, core ? (silent.isEmpty() ? "PASS" : "PARTIAL") : "FAIL",
                core ? (silent.isEmpty() ? null : "some sensors gave no value in 4 s: " + silent) : "motion sensors gave no values");
    }

    static String typeName(int t) {
        switch (t) {
            case Sensor.TYPE_ACCELEROMETER: return "accelerometer";
            case Sensor.TYPE_GYROSCOPE: return "gyroscope";
            case Sensor.TYPE_MAGNETIC_FIELD: return "magnetic_field";
            case Sensor.TYPE_LIGHT: return "light";
            case Sensor.TYPE_PROXIMITY: return "proximity";
            case Sensor.TYPE_PRESSURE: return "pressure";
            case Sensor.TYPE_AMBIENT_TEMPERATURE: return "temperature";
            case Sensor.TYPE_RELATIVE_HUMIDITY: return "humidity";
            case Sensor.TYPE_GRAVITY: return "gravity";
            case Sensor.TYPE_LINEAR_ACCELERATION: return "linear_acceleration";
            case Sensor.TYPE_ROTATION_VECTOR: return "rotation_vector";
            case Sensor.TYPE_STEP_COUNTER: return "step_counter";
            case Sensor.TYPE_HEART_RATE: return "heart_rate";
            default: return "type_" + t;
        }
    }

    // ---------------------------------------------------------------- permissions, each actually used

    static JSONObject camera(Context c) throws Exception {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.CAMERA),
                "available", c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY));
        CameraManager cm = c.getSystemService(CameraManager.class);
        String[] ids = cm.getCameraIdList();
        JSONArray cams = new JSONArray();
        for (String id : ids) {
            Integer facing = cm.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING);
            cams.put(id + ":" + (facing == null ? "?" : facing == CameraCharacteristics.LENS_FACING_BACK ? "back" : facing == CameraCharacteristics.LENS_FACING_FRONT ? "front" : "external"));
        }
        J.put(o, "cameras", cams);
        if (ids.length == 0) return verdict(o, "FAIL", "Android lists no camera");
        if (!granted(c, Manifest.permission.CAMERA)) return verdict(o, "FAIL", "camera permission not granted");
        String id = ids[0];
        StreamConfigurationMap map = cm.getCameraCharacteristics(id).get(CameraCharacteristics.SCALER_STREAM_CONFIGURATION_MAP);
        Size size = new Size(640, 480);
        if (map != null) {
            Size[] sizes = map.getOutputSizes(ImageFormat.JPEG);
            if (sizes != null && sizes.length > 0) {
                size = sizes[sizes.length - 1];
                for (Size s : sizes) if (s.getWidth() <= 1280 && s.getWidth() >= 320) { size = s; break; }
            }
        }
        HandlerThread ht = new HandlerThread("camera");
        ht.start();
        Handler h = new Handler(ht.getLooper());
        ImageReader ir = ImageReader.newInstance(size.getWidth(), size.getHeight(), ImageFormat.JPEG, 2);
        CountDownLatch done = new CountDownLatch(1);
        byte[][] jpeg = new byte[1][];
        String[] err = {null};
        CameraDevice[] dev = new CameraDevice[1];
        ir.setOnImageAvailableListener(r -> {
            Image img = r.acquireLatestImage();
            if (img != null) {
                ByteBuffer bb = img.getPlanes()[0].getBuffer();
                byte[] b = new byte[bb.remaining()];
                bb.get(b);
                jpeg[0] = b;
                img.close();
                done.countDown();
            }
        }, h);
        cm.openCamera(id, new CameraDevice.StateCallback() {
            @Override public void onOpened(CameraDevice d) {
                dev[0] = d;
                try {
                    d.createCaptureSession(Arrays.asList(ir.getSurface()), new CameraCaptureSession.StateCallback() {
                        @Override public void onConfigured(CameraCaptureSession s) {
                            try {
                                CaptureRequest.Builder rb = d.createCaptureRequest(CameraDevice.TEMPLATE_STILL_CAPTURE);
                                rb.addTarget(ir.getSurface());
                                s.capture(rb.build(), null, h);
                            } catch (Exception e) { err[0] = e.toString(); done.countDown(); }
                        }
                        @Override public void onConfigureFailed(CameraCaptureSession s) { err[0] = "capture session could not be set up"; done.countDown(); }
                    }, h);
                } catch (Exception e) { err[0] = e.toString(); done.countDown(); }
            }
            @Override public void onDisconnected(CameraDevice d) { err[0] = "camera disconnected"; done.countDown(); }
            @Override public void onError(CameraDevice d, int e) { err[0] = "camera error " + e; done.countDown(); }
        }, h);
        done.await(12, TimeUnit.SECONDS);
        if (dev[0] != null) dev[0].close();
        ir.close();
        ht.quitSafely();
        J.put(o, "camera_used", id);
        J.put(o, "size", size.getWidth() + "x" + size.getHeight());
        if (jpeg[0] == null) return verdict(o, "FAIL", err[0] != null ? err[0] : "no picture within 12 s");
        J.write(c, "camera-size.txt", String.valueOf(jpeg[0].length));
        try (OutputStream f = c.openFileOutput("camera.jpg", Context.MODE_PRIVATE)) { f.write(jpeg[0]); }
        BitmapFactory.Options opt = new BitmapFactory.Options();
        opt.inSampleSize = 8;
        Bitmap bmp = BitmapFactory.decodeByteArray(jpeg[0], 0, jpeg[0].length, opt);
        J.put(o, "jpeg_bytes", jpeg[0].length);
        if (bmp != null) {
            long sum = 0;
            int nPix = 0;
            for (int x = 0; x < bmp.getWidth(); x += 2) for (int y = 0; y < bmp.getHeight(); y += 2) {
                int p = bmp.getPixel(x, y);
                sum += ((p >> 16) & 255) + ((p >> 8) & 255) + (p & 255);
                nPix++;
            }
            J.put(o, "mean_brightness_0_255", nPix == 0 ? null : sum / (3 * nPix));
        }
        J.put(o, "saved_as", "files/camera.jpg (in the app's private storage)");
        return verdict(o, "PASS", null);
    }

    static JSONObject microphone(Context c) {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.RECORD_AUDIO),
                "available", c.getPackageManager().hasSystemFeature(PackageManager.FEATURE_MICROPHONE));
        if (!granted(c, Manifest.permission.RECORD_AUDIO)) return verdict(o, "FAIL", "microphone permission not granted");
        int sr = 16000;
        int min = AudioRecord.getMinBufferSize(sr, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT);
        AudioRecord ar;
        try {
            ar = new AudioRecord(MediaRecorder.AudioSource.MIC, sr, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, Math.max(min, sr));
        } catch (Exception e) {
            return verdict(o, "FAIL", "AudioRecord could not be created: " + e);
        }
        if (ar.getState() != AudioRecord.STATE_INITIALIZED) { ar.release(); return verdict(o, "FAIL", "the microphone could not be opened"); }
        short[] buf = new short[sr];
        int total = 0;
        long t0 = System.currentTimeMillis();
        ar.startRecording();
        while (total < buf.length && System.currentTimeMillis() - t0 < 3000) {
            int n = ar.read(buf, total, buf.length - total);
            if (n <= 0) break;
            total += n;
        }
        ar.stop();
        ar.release();
        double sq = 0;
        int peak = 0;
        for (int i = 0; i < total; i++) { sq += buf[i] * (double) buf[i]; peak = Math.max(peak, Math.abs(buf[i])); }
        double rms = total == 0 ? 0 : Math.sqrt(sq / total);
        J.put(o, "samples", total);
        J.put(o, "seconds", total / (double) sr);
        J.put(o, "rms", Math.round(rms * 10) / 10.0);
        J.put(o, "peak", peak);
        if (total == 0) return verdict(o, "FAIL", "the microphone returned no samples");
        if (peak == 0) return verdict(o, "PARTIAL", "recording works, but every sample is silence: this device has no sound coming in");
        return verdict(o, "PASS", null);
    }

    static JSONObject location(Context c) throws Exception {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION));
        LocationManager lm = c.getSystemService(LocationManager.class);
        J.put(o, "location_on", lm.isLocationEnabled());
        J.put(o, "providers", J.arr(lm.getProviders(true)));
        if (!granted(c, Manifest.permission.ACCESS_FINE_LOCATION) && !granted(c, Manifest.permission.ACCESS_COARSE_LOCATION))
            return verdict(o, "FAIL", "location permission not granted");
        String provider = lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ? LocationManager.GPS_PROVIDER : LocationManager.NETWORK_PROVIDER;
        CountDownLatch l = new CountDownLatch(1);
        Location[] got = new Location[1];
        lm.getCurrentLocation(provider, null, c.getMainExecutor(), loc -> { got[0] = loc; l.countDown(); });
        l.await(15, TimeUnit.SECONDS);
        Location loc = got[0] != null ? got[0] : lm.getLastKnownLocation(provider);
        J.put(o, "provider", provider);
        if (loc == null) return verdict(o, "FAIL", "Android returned no location within 15 s");
        J.put(o, "latitude", loc.getLatitude());
        J.put(o, "longitude", loc.getLongitude());
        J.put(o, "accuracy_m", loc.getAccuracy());
        J.put(o, "age_s", (System.currentTimeMillis() - loc.getTime()) / 1000);
        J.put(o, "marked_mock_by_android", loc.isMock());
        return verdict(o, "PASS", null);
    }

    static JSONObject photos(Context c) {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.READ_MEDIA_IMAGES));
        if (!granted(c, Manifest.permission.READ_MEDIA_IMAGES)) return verdict(o, "FAIL", "photos permission not granted");
        int count = 0;
        JSONObject test = null;
        try (Cursor cur = c.getContentResolver().query(MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                new String[]{MediaStore.Images.Media._ID, MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.WIDTH,
                        MediaStore.Images.Media.HEIGHT, MediaStore.Images.Media.SIZE}, null, null, null)) {
            while (cur != null && cur.moveToNext()) {
                count++;
                String name = cur.getString(1);
                if (name != null && name.startsWith("devicelab-test")) {
                    test = J.o("name", name, "width", cur.getInt(2), "height", cur.getInt(3), "bytes", cur.getLong(4));
                    Uri u = Uri.withAppendedPath(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, cur.getString(0));
                    try (InputStream in = c.getContentResolver().openInputStream(u)) {
                        J.put(test, "read_bytes", in == null ? 0 : J.readAll(in).length);
                    } catch (Exception e) { J.put(test, "read_error", e.toString()); }
                }
            }
        }
        J.put(o, "photos_visible", count);
        J.put(o, "test_photo", test);
        if (test == null) return verdict(o, count > 0 ? "PARTIAL" : "FAIL", "the lab's test photo is not visible to the app");
        return verdict(o, test.optInt("read_bytes") > 0 ? "PASS" : "PARTIAL", test.optInt("read_bytes") > 0 ? null : "listed but not readable");
    }

    static JSONObject contacts(Context c, String device) throws Exception {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.READ_CONTACTS, Manifest.permission.WRITE_CONTACTS));
        if (!allGranted(c, Manifest.permission.READ_CONTACTS, Manifest.permission.WRITE_CONTACTS)) return verdict(o, "FAIL", "contacts permission not granted");
        String name = "DeviceLab Test Contact " + device;
        ContentResolver cr = c.getContentResolver();
        if (findContact(cr, name) == 0) {
            ArrayList<ContentProviderOperation> ops = new ArrayList<>();
            ops.add(ContentProviderOperation.newInsert(ContactsContract.RawContacts.CONTENT_URI)
                    .withValue(ContactsContract.RawContacts.ACCOUNT_TYPE, null).withValue(ContactsContract.RawContacts.ACCOUNT_NAME, null).build());
            ops.add(ContentProviderOperation.newInsert(ContactsContract.Data.CONTENT_URI)
                    .withValueBackReference(ContactsContract.Data.RAW_CONTACT_ID, 0)
                    .withValue(ContactsContract.Data.MIMETYPE, ContactsContract.CommonDataKinds.StructuredName.CONTENT_ITEM_TYPE)
                    .withValue(ContactsContract.CommonDataKinds.StructuredName.DISPLAY_NAME, name).build());
            cr.applyBatch(ContactsContract.AUTHORITY, ops);
            J.put(o, "wrote_test_contact", name);
        }
        int found = findContact(cr, name);
        int all = 0;
        try (Cursor cur = cr.query(ContactsContract.Contacts.CONTENT_URI, new String[]{ContactsContract.Contacts._ID}, null, null, null)) {
            all = cur == null ? 0 : cur.getCount();
        }
        J.put(o, "test_contact_found", found);
        J.put(o, "contacts_on_device", all);
        J.put(o, "note", "Only a test contact made by this app is written and read.");
        return verdict(o, found > 0 ? "PASS" : "FAIL", found > 0 ? null : "the test contact could not be read back");
    }

    static int findContact(ContentResolver cr, String name) {
        try (Cursor cur = cr.query(ContactsContract.Contacts.CONTENT_URI, new String[]{ContactsContract.Contacts._ID},
                ContactsContract.Contacts.DISPLAY_NAME + " = ?", new String[]{name}, null)) {
            return cur == null ? 0 : cur.getCount();
        }
    }

    static JSONObject notifications(Context c, String device) throws Exception {
        NotificationManager nm = c.getSystemService(NotificationManager.class);
        JSONObject o = J.o("permission", perms(c, Manifest.permission.POST_NOTIFICATIONS), "enabled", nm.areNotificationsEnabled());
        nm.createNotificationChannel(new NotificationChannel("lab", "DeviceLab tests", NotificationManager.IMPORTANCE_DEFAULT));
        Notification n = new Notification.Builder(c, "lab").setSmallIcon(android.R.drawable.stat_notify_more)
                .setContentTitle("DeviceLab test notification").setContentText("Device " + device + ": the notification test works").build();
        nm.notify(7, n);
        Thread.sleep(1000);
        boolean shown = false;
        for (StatusBarNotification s : nm.getActiveNotifications()) if (s.getId() == 7) shown = true;
        J.put(o, "shown_by_android", shown);
        if (!granted(c, Manifest.permission.POST_NOTIFICATIONS)) return verdict(o, "FAIL", "notification permission not granted");
        return verdict(o, shown ? "PASS" : "FAIL", shown ? null : "Android did not show the notification");
    }

    static JSONObject bluetooth(Context c) throws Exception {
        PackageManager pm = c.getPackageManager();
        JSONObject o = J.o("permission", perms(c, Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN),
                "feature_bluetooth", pm.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH),
                "feature_ble", pm.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE));
        BluetoothManager bm = c.getSystemService(BluetoothManager.class);
        BluetoothAdapter ad = bm == null ? null : bm.getAdapter();
        if (ad == null) return verdict(o, "NOT TESTED", "this device has no Bluetooth adapter");
        if (!granted(c, Manifest.permission.BLUETOOTH_CONNECT)) return verdict(o, "FAIL", "Bluetooth permission not granted");
        J.put(o, "enabled", ad.isEnabled());
        J.put(o, "adapter_name", ad.getName());
        J.put(o, "paired_devices", ad.getBondedDevices().size());
        if (!ad.isEnabled()) return verdict(o, "PARTIAL", "the adapter is there but Bluetooth is off");
        return verdict(o, "PASS", null);
    }

    static JSONObject nearbyWifi(Context c) throws Exception {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.NEARBY_WIFI_DEVICES, Manifest.permission.BLUETOOTH_SCAN));
        WifiManager wm = c.getApplicationContext().getSystemService(WifiManager.class);
        List<String> found = new ArrayList<>();
        if (granted(c, Manifest.permission.NEARBY_WIFI_DEVICES) && wm != null) {
            J.put(o, "wifi_on", wm.isWifiEnabled());
            J.put(o, "wifi_scan_started", wm.startScan());
            Thread.sleep(3000);
            for (android.net.wifi.ScanResult r : wm.getScanResults()) found.add(r.SSID + " (" + r.level + " dBm)");
            J.put(o, "wifi_networks", J.arr(found));
        }
        List<String> ble = new ArrayList<>();
        BluetoothManager bm = c.getSystemService(BluetoothManager.class);
        BluetoothAdapter ad = bm == null ? null : bm.getAdapter();
        if (ad != null && ad.isEnabled() && granted(c, Manifest.permission.BLUETOOTH_SCAN)) {
            BluetoothLeScanner sc = ad.getBluetoothLeScanner();
            if (sc != null) {
                ScanCallback cb = new ScanCallback() {
                    @Override public void onScanResult(int type, ScanResult r) {
                        String a = r.getDevice().getAddress();
                        synchronized (ble) { if (!ble.contains(a)) ble.add(a); }
                    }
                };
                sc.startScan(cb);
                Thread.sleep(4000);
                sc.stopScan(cb);
                J.put(o, "bluetooth_scan", "ran 4 s");
            }
        }
        J.put(o, "bluetooth_devices_seen", ble.size());
        if (!granted(c, Manifest.permission.NEARBY_WIFI_DEVICES)) return verdict(o, "FAIL", "nearby-devices permission not granted");
        if (found.isEmpty() && ble.isEmpty()) return verdict(o, "PARTIAL", "the scans ran but found nothing nearby");
        return verdict(o, "PASS", null);
    }

    static JSONObject files(Context c, String device) throws Exception {
        JSONObject o = J.o("permission", "none needed for the app's own files and for adding to Downloads");
        String text = "DeviceLab file test on " + device + " at " + System.currentTimeMillis();
        J.write(c, "file-test.txt", text);
        J.put(o, "private_file_round_trip", text.equals(J.read(c, "file-test.txt")));
        ContentResolver cr = c.getContentResolver();
        ContentValues v = new ContentValues();
        v.put(MediaStore.MediaColumns.DISPLAY_NAME, "devicelab-" + device + "-" + System.currentTimeMillis() + ".txt");
        v.put(MediaStore.MediaColumns.MIME_TYPE, "text/plain");
        v.put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
        Uri u = cr.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, v);
        boolean shared = false;
        if (u != null) {
            try (OutputStream out = cr.openOutputStream(u)) { out.write(text.getBytes(StandardCharsets.UTF_8)); }
            try (InputStream in = cr.openInputStream(u)) { shared = text.equals(new String(J.readAll(in), StandardCharsets.UTF_8)); }
            J.put(o, "downloads_file", u.toString());
        }
        J.put(o, "downloads_round_trip", shared);
        J.put(o, "restriction", "Other apps' files open only through Android's file picker, chosen by a person.");
        boolean ok = o.optBoolean("private_file_round_trip") && shared;
        return verdict(o, ok ? "PASS" : "FAIL", ok ? null : "a file could not be written and read back");
    }

    static JSONObject motion(Context c, JSONObject sensors) {
        JSONObject o = J.o("permission", perms(c, Manifest.permission.ACTIVITY_RECOGNITION, Manifest.permission.BODY_SENSORS));
        JSONObject r = sensors == null ? null : sensors.optJSONObject("readings");
        J.put(o, "accelerometer", r == null ? null : r.opt("accelerometer"));
        J.put(o, "gyroscope", r == null ? null : r.opt("gyroscope"));
        J.put(o, "step_counter", r == null ? null : r.opt("step_counter"));
        if (!granted(c, Manifest.permission.ACTIVITY_RECOGNITION)) return verdict(o, "FAIL", "physical-activity permission not granted");
        if (r == null || !r.has("accelerometer")) return verdict(o, "FAIL", "no motion values");
        if (!r.has("step_counter")) return verdict(o, "PARTIAL", "motion values arrive, but this device has no step counter");
        return verdict(o, "PASS", null);
    }

    static JSONObject health(Context c) throws Exception {
        JSONObject o = J.o("permission", perms(c, MainActivity.HEALTH));
        HealthConnectManager hcm = c.getSystemService(HealthConnectManager.class);
        if (hcm == null) return verdict(o, "NOT TESTED", "Health Connect is not on this device");
        if (!allGranted(c, MainActivity.HEALTH)) return verdict(o, "FAIL", "health permissions not granted");
        Executor ex = c.getMainExecutor();
        Instant end = Instant.now();
        Instant start = end.minusSeconds(900);
        Metadata md = new Metadata.Builder().build();
        List<Record> recs = new ArrayList<>();
        recs.add(new StepsRecord.Builder(md, start, end, 1234).build());
        List<HeartRateRecord.HeartRateSample> samples = new ArrayList<>();
        samples.add(new HeartRateRecord.HeartRateSample(72, start.plusSeconds(60)));
        samples.add(new HeartRateRecord.HeartRateSample(75, start.plusSeconds(120)));
        recs.add(new HeartRateRecord.Builder(new Metadata.Builder().build(), start, end, samples).build());
        recs.add(new SleepSessionRecord.Builder(new Metadata.Builder().build(), end.minusSeconds(8 * 3600), end.minusSeconds(3600)).build());
        recs.add(new ExerciseSessionRecord.Builder(new Metadata.Builder().build(), start, end, ExerciseSessionType.EXERCISE_SESSION_TYPE_RUNNING).build());
        CountDownLatch l = new CountDownLatch(1);
        String[] err = {null};
        int[] inserted = {0};
        hcm.insertRecords(recs, ex, new OutcomeReceiver<InsertRecordsResponse, HealthConnectException>() {
            @Override public void onResult(InsertRecordsResponse r) { inserted[0] = r.getRecords().size(); l.countDown(); }
            @Override public void onError(HealthConnectException e) { err[0] = e.toString(); l.countDown(); }
        });
        l.await(15, TimeUnit.SECONDS);
        J.put(o, "test_records_written", inserted[0]);
        if (err[0] != null) return verdict(o, "FAIL", err[0]);
        Instant a = end.minusSeconds(9 * 3600);
        Instant b = end.plusSeconds(60);
        J.put(o, "steps_records_read", readCount(hcm, StepsRecord.class, a, b, ex));
        J.put(o, "heart_rate_records_read", readCount(hcm, HeartRateRecord.class, a, b, ex));
        J.put(o, "sleep_records_read", readCount(hcm, SleepSessionRecord.class, a, b, ex));
        J.put(o, "exercise_records_read", readCount(hcm, ExerciseSessionRecord.class, a, b, ex));
        J.put(o, "note", "Test records written by this app and read back; no other app's health data is read.");
        boolean ok = o.optInt("steps_records_read") > 0 && o.optInt("heart_rate_records_read") > 0
                && o.optInt("sleep_records_read") > 0 && o.optInt("exercise_records_read") > 0;
        return verdict(o, ok ? "PASS" : "PARTIAL", ok ? null : "some test records could not be read back");
    }

    static <T extends Record> int readCount(HealthConnectManager hcm, Class<T> k, Instant a, Instant b, Executor ex) throws Exception {
        CountDownLatch l = new CountDownLatch(1);
        int[] n = {-1};
        ReadRecordsRequestUsingFilters<T> rq = new ReadRecordsRequestUsingFilters.Builder<>(k)
                .setTimeRangeFilter(new TimeInstantRangeFilter.Builder().setStartTime(a).setEndTime(b).build()).build();
        hcm.readRecords(rq, ex, new OutcomeReceiver<ReadRecordsResponse<T>, HealthConnectException>() {
            @Override public void onResult(ReadRecordsResponse<T> r) { n[0] = r.getRecords().size(); l.countDown(); }
            @Override public void onError(HealthConnectException e) { l.countDown(); }
        });
        l.await(15, TimeUnit.SECONDS);
        return n[0];
    }

    static JSONObject background(Context c) {
        JobScheduler js = c.getSystemService(JobScheduler.class);
        JobInfo ji = new JobInfo.Builder(42, new ComponentName(c, BackgroundJob.class))
                .setMinimumLatency(15000).setOverrideDeadline(40000).build();
        int r = js.schedule(ji);
        JSONObject o = J.o("permission", "none (Android decides when the job runs)", "job_scheduled", r == JobScheduler.RESULT_SUCCESS,
                "runs_after_s", "15 to 40", "earlier_runs", J.read(c, "job.jsonl").split("\n").length - (J.read(c, "job.jsonl").isEmpty() ? 1 : 0));
        return verdict(o, "NOT TESTED", "scheduled now; the lab checks later, with the app in the background, whether Android ran it");
    }

    static JSONObject biometric(Context c) {
        BiometricManager bm = c.getSystemService(BiometricManager.class);
        PackageManager pm = c.getPackageManager();
        int strong = bm.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG);
        int cred = bm.canAuthenticate(BiometricManager.Authenticators.DEVICE_CREDENTIAL);
        JSONObject o = J.o("permission", perms(c, Manifest.permission.USE_BIOMETRIC),
                "fingerprint_hardware", pm.hasSystemFeature(PackageManager.FEATURE_FINGERPRINT),
                "face_hardware", pm.hasSystemFeature(PackageManager.FEATURE_FACE),
                "biometric_status", bioText(strong), "screen_lock_status", bioText(cred));
        if (strong == BiometricManager.BIOMETRIC_SUCCESS)
            return verdict(o, "PARTIAL", "a fingerprint is ready, but a real check needs the prompt to be answered by a finger");
        return verdict(o, "PARTIAL", "Android reports: " + bioText(strong) + ". A real check needs an enrolled finger and a person");
    }

    static String bioText(int s) {
        switch (s) {
            case BiometricManager.BIOMETRIC_SUCCESS: return "ready";
            case BiometricManager.BIOMETRIC_ERROR_NONE_ENROLLED: return "hardware present, nothing enrolled";
            case BiometricManager.BIOMETRIC_ERROR_NO_HARDWARE: return "no hardware";
            case BiometricManager.BIOMETRIC_ERROR_HW_UNAVAILABLE: return "hardware unavailable";
            case BiometricManager.BIOMETRIC_ERROR_SECURITY_UPDATE_REQUIRED: return "security update required";
            default: return "code " + s;
        }
    }

    static JSONObject clipboard(Activity a, String device) throws Exception {
        ClipboardManager cm = a.getSystemService(ClipboardManager.class);
        String text = "DeviceLab clipboard test " + device + " " + System.currentTimeMillis();
        // Android 10+ lets an app read the clipboard only while its window has the focus: wait for it (up to 15 s)
        long t0 = System.currentTimeMillis();
        while (!a.hasWindowFocus() && System.currentTimeMillis() - t0 < 15000) Thread.sleep(250);
        boolean focus = a.hasWindowFocus();
        CountDownLatch l = new CountDownLatch(1);
        String[] back = {null};
        a.runOnUiThread(() -> {
            cm.setPrimaryClip(ClipData.newPlainText("devicelab", text));
            ClipData d = cm.getPrimaryClip();
            back[0] = d == null || d.getItemCount() == 0 ? null : String.valueOf(d.getItemAt(0).getText());
            l.countDown();
        });
        l.await(5, TimeUnit.SECONDS);
        JSONObject o = J.o("permission", "none; Android shows a 'copied' notice and blocks reading in the background",
                "wrote", text, "read_back", back[0], "app_had_focus", focus);
        return verdict(o, text.equals(back[0]) ? "PASS" : "FAIL", text.equals(back[0]) ? null
                : (focus ? "the clipboard text did not come back" : "the clipboard text did not come back; the app did not have the focus (Android blocks reading then)"));
    }
}
