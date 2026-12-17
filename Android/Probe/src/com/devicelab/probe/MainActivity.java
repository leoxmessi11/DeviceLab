package com.devicelab.probe;

import android.app.Activity;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.os.Bundle;
import android.view.ViewGroup;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;

/**
 * The app's one screen: what kind of device this is, buttons to run the tests, a touch pad and a log.
 *
 * The lab starts it with: am start -n com.devicelab.probe/.MainActivity --es step perms|run|touch
 * plus --es device D2 --es label "Samsung Galaxy S25 Ultra profile" --es server http://localhost:8765.
 * A person can press the same buttons.
 */
public class MainActivity extends Activity {
    static final String[] RUNTIME = {
        "android.permission.CAMERA", "android.permission.RECORD_AUDIO",
        "android.permission.ACCESS_FINE_LOCATION", "android.permission.ACCESS_COARSE_LOCATION",
        "android.permission.READ_MEDIA_IMAGES", "android.permission.READ_CONTACTS", "android.permission.WRITE_CONTACTS",
        "android.permission.POST_NOTIFICATIONS", "android.permission.BLUETOOTH_CONNECT", "android.permission.BLUETOOTH_SCAN",
        "android.permission.NEARBY_WIFI_DEVICES", "android.permission.ACTIVITY_RECOGNITION", "android.permission.BODY_SENSORS",
    };
    static final String[] HEALTH = {
        "android.permission.health.READ_STEPS", "android.permission.health.WRITE_STEPS",
        "android.permission.health.READ_HEART_RATE", "android.permission.health.WRITE_HEART_RATE",
        "android.permission.health.READ_SLEEP", "android.permission.health.WRITE_SLEEP",
        "android.permission.health.READ_EXERCISE", "android.permission.health.WRITE_EXERCISE",
    };

    private TextView header;
    private TextView log;
    private TouchPad pad;
    private volatile boolean running;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        J.life(this, "onCreate", saved != null ? "state restored after Android recreated the screen" : "fresh start");
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(16, 16, 16, 16);
        header = new TextView(this);
        header.setTextSize(15f);
        header.setTextColor(Color.BLACK);
        root.addView(header);
        LinearLayout row = new LinearLayout(this);
        row.addView(button("Permissions", () -> askPermissions(RUNTIME)));
        row.addView(button("Health", () -> askPermissions(HEALTH)));
        row.addView(button("Run tests", this::runAll));
        row.addView(button("Clear pad", () -> pad.clear()));
        row.addView(button("Fingerprint", this::fingerprint));
        root.addView(row);
        pad = new TouchPad(this);
        root.addView(pad, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        ScrollView sv = new ScrollView(this);
        log = new TextView(this);
        log.setTextSize(11f);
        log.setTextIsSelectable(true);
        sv.addView(log);
        root.addView(sv, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));
        setContentView(root);
        showHeader();
        if (saved == null) handle(getIntent());
    }

    private Button button(String label, Runnable r) {
        Button b = new Button(this);
        b.setText(label);
        b.setAllCaps(false);
        b.setOnClickListener(v -> r.run());
        return b;
    }

    private SharedPreferences prefs() {
        return getSharedPreferences("lab", MODE_PRIVATE);
    }

    private void showHeader() {
        JSONObject env = Probes.environment(this);
        header.setText(prefs().getString("label", "No profile set") + " (" + prefs().getString("device", "?") + ")\n"
                + env.optString("kind") + " · " + android.os.Build.MANUFACTURER + " " + android.os.Build.MODEL
                + " · Android " + android.os.Build.VERSION.RELEASE + " · native app");
    }

    void say(String s) {
        J.append(this, "progress.jsonl", J.o("t", System.currentTimeMillis(), "line", s));
        runOnUiThread(() -> log.append(s + "\n"));
    }

    private void handle(Intent i) {
        if (i == null) return;
        SharedPreferences.Editor e = prefs().edit();
        for (String k : new String[]{"device", "label", "server"}) {
            String v = i.getStringExtra(k);
            if (v == null) continue;
            // This activity is exported so the lab can drive it over adb, which means any app on the phone can
            // send these extras too. The report holds location and network details, so it only ever goes to a
            // server on this phone itself (the lab's website arrives there through `adb reverse`).
            if ("server".equals(k) && !onThisPhone(v)) { refused("server", v); continue; }
            e.putString(k, v);
        }
        e.apply();
        showHeader();
        String step = i.getStringExtra("step");
        if ("perms".equals(step)) askPermissions(RUNTIME);
        else if ("health".equals(step)) askPermissions(HEALTH);
        else if ("run".equals(step)) runAll();
        else if ("clear".equals(step)) pad.clear();
        else if ("net".equals(step)) {
            String target = i.getStringExtra("target");
            if (target != null && !onThisPhone(target)) refused("target", target); else netCheck(target);
        }
        else if ("bio".equals(step)) fingerprint();
        else if ("ar".equals(step)) activityRecognition(true);
        else if ("ar-stop".equals(step)) activityRecognition(false);
        else if ("job".equals(step)) say("Background job: " + Probes.background(this));
    }

    /** True for http(s) addresses of this phone only: localhost, 127.0.0.1, ::1, and 10.0.2.2 (an emulator's host). */
    static boolean onThisPhone(String url) {
        try {
            android.net.Uri u = android.net.Uri.parse(url);
            String scheme = u.getScheme(), host = u.getHost();
            if (scheme == null || host == null || u.getUserInfo() != null) return false;
            if (!scheme.equals("http") && !scheme.equals("https")) return false;
            return host.equals("localhost") || host.equals("127.0.0.1") || host.equals("::1") || host.equals("[::1]") || host.equals("10.0.2.2");
        } catch (Throwable t) {
            return false;
        }
    }

    private void refused(String what, String value) {
        J.append(this, "refused.jsonl", J.o("t", System.currentTimeMillis(), "what", what, "value", value.length() > 200 ? value.substring(0, 200) : value));
        say("Refused " + what + " that is not on this phone");
    }

    private void askPermissions(String[] wanted) {
        List<String> missing = new ArrayList<>();
        for (String p : wanted) if (checkSelfPermission(p) != PackageManager.PERMISSION_GRANTED) missing.add(p);
        J.append(this, "permission-requests.jsonl", J.o("t", System.currentTimeMillis(), "asked", J.arr(missing)));
        if (missing.isEmpty()) { say("All asked permissions are already granted."); return; }
        say("Asking Android for " + missing.size() + " permission(s); Android shows its own prompts.");
        requestPermissions(missing.toArray(new String[0]), 1);
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] perms, int[] results) {
        super.onRequestPermissionsResult(code, perms, results);
        JSONObject answer = new JSONObject();
        for (int k = 0; k < perms.length; k++) J.put(answer, perms[k], results[k] == PackageManager.PERMISSION_GRANTED ? "granted" : "denied");
        J.append(this, "permission-requests.jsonl", J.o("t", System.currentTimeMillis(), "answers", answer));
        say("Android answered: " + answer);
    }

    /** Error handling: one network check against any address; a failure must be reported, never crash the app. */
    /**
     * Android's own fingerprint prompt (BiometricPrompt, strong biometrics only). Every answer Android gives is written
     * to biometric.jsonl: a finger that is not enrolled gives "failed", an enrolled one "succeeded". The app cannot
     * tell a real finger from the emulator's virtual sensor; the lab's report says which one was used.
     */
    void fingerprint() {
        android.hardware.biometrics.BiometricPrompt bp = new android.hardware.biometrics.BiometricPrompt.Builder(this)
                .setTitle("DeviceLab fingerprint test")
                .setSubtitle("Touch the fingerprint sensor")
                .setAllowedAuthenticators(android.hardware.biometrics.BiometricManager.Authenticators.BIOMETRIC_STRONG)
                .setNegativeButton("Cancel", getMainExecutor(), (d, w) -> bio("cancelled", 0, "Cancel pressed"))
                .build();
        bio("prompt shown", 0, null);
        bp.authenticate(new android.os.CancellationSignal(), getMainExecutor(),
                new android.hardware.biometrics.BiometricPrompt.AuthenticationCallback() {
                    @Override public void onAuthenticationError(int code, CharSequence msg) { bio("error", code, String.valueOf(msg)); }
                    @Override public void onAuthenticationHelp(int code, CharSequence msg) { bio("help", code, String.valueOf(msg)); }
                    @Override public void onAuthenticationFailed() { bio("failed", 0, "not recognised"); }
                    @Override public void onAuthenticationSucceeded(android.hardware.biometrics.BiometricPrompt.AuthenticationResult r) {
                        bio("succeeded", r.getAuthenticationType(), r.getAuthenticationType() == 2 ? "biometric" : "type " + r.getAuthenticationType());
                    }
                });
    }

    /**
     * Physical activity: asks Google Play services for activity updates (every 3 s) and activity transitions
     * (still / walking / running / on foot, enter and exit). Android only allows this with the ACTIVITY_RECOGNITION
     * permission. Every outcome, including a refusal, goes to activity-request.jsonl; answers arrive in
     * ActivityReceiver and go to activity.jsonl.
     */
    void activityRecognition(boolean start) {
        android.app.PendingIntent pi = android.app.PendingIntent.getBroadcast(this, 7, new Intent(this, ActivityReceiver.class),
                android.app.PendingIntent.FLAG_UPDATE_CURRENT | android.app.PendingIntent.FLAG_MUTABLE);
        boolean permitted = checkSelfPermission("android.permission.ACTIVITY_RECOGNITION") == PackageManager.PERMISSION_GRANTED;
        try {
            com.google.android.gms.location.ActivityRecognitionClient client = com.google.android.gms.location.ActivityRecognition.getClient(getApplicationContext());
            if (!start) {
                client.removeActivityUpdates(pi);
                client.removeActivityTransitionUpdates(pi);
                arLog("stop", permitted, true, null);
                return;
            }
            int availability = com.google.android.gms.common.GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(this);
            J.append(this, "activity-request.jsonl", J.o("t", System.currentTimeMillis(), "request", "play services check",
                    "play_services_status", availability, "play_services_ok", availability == 0));
            client.requestActivityUpdates(3000, pi)
                    .addOnSuccessListener(v -> arLog("activity updates", permitted, true, null))
                    .addOnFailureListener(e -> arLog("activity updates", permitted, false, e.toString()));
            java.util.List<com.google.android.gms.location.ActivityTransition> list = new java.util.ArrayList<>();
            int[] types = {com.google.android.gms.location.DetectedActivity.STILL, com.google.android.gms.location.DetectedActivity.WALKING,
                    com.google.android.gms.location.DetectedActivity.RUNNING, com.google.android.gms.location.DetectedActivity.ON_FOOT};
            for (int t : types) for (int k = 0; k < 2; k++)
                list.add(new com.google.android.gms.location.ActivityTransition.Builder().setActivityType(t).setActivityTransition(k).build());
            client.requestActivityTransitionUpdates(new com.google.android.gms.location.ActivityTransitionRequest(list), pi)
                    .addOnSuccessListener(v -> arLog("activity transitions", permitted, true, null))
                    .addOnFailureListener(e -> arLog("activity transitions", permitted, false, e.toString()));
        } catch (Throwable t) {
            arLog(start ? "activity updates" : "stop", permitted, false, t.toString());
        }
    }

    private void arLog(String request, boolean permitted, boolean accepted, String error) {
        J.append(this, "activity-request.jsonl", J.o("t", System.currentTimeMillis(), "request", request,
                "permission_granted", permitted, "accepted_by_play_services", accepted, "error", error));
        say("Activity recognition: " + request + (accepted ? " accepted" : " refused: " + error));
    }

    private void bio(String event, int code, String text) {
        J.append(this, "biometric.jsonl", J.o("t", System.currentTimeMillis(), "event", event, "code", code, "text", text));
        say("Fingerprint: " + event + (text == null ? "" : " (" + text + ")"));
    }

    private void netCheck(String target) {
        String server = target != null ? target : prefs().getString("server", "http://localhost:8765");
        new Thread(() -> {
            JSONObject r;
            try {
                r = Probes.network(this, server, prefs().getString("device", "?"));
            } catch (Throwable t) {
                r = J.o("result", "FAIL", "error", t.toString());
            }
            J.put(r, "target", server);
            J.put(r, "app_still_running", true);
            J.write(this, "net-check.json", r.toString());
            say("Network check of " + server + ": " + r.optString("result") + " " + r.optString("error", ""));
        }, "net-check").start();
    }

    private void runAll() {
        if (running) { say("Tests are already running."); return; }
        running = true;
        say("Running all tests…");
        new Thread(() -> {
            try {
                JSONObject r = Probes.runAll(this, prefs().getString("device", "?"), prefs().getString("label", ""),
                        prefs().getString("server", "http://localhost:8765"), this::say);
                say("Done. Summary: " + r.optJSONObject("summary"));
            } catch (Throwable t) {
                say("The test run stopped: " + t);
                J.write(this, "report-error.txt", t.toString());
            } finally {
                running = false;
            }
        }, "probe-run").start();
    }

    @Override
    protected void onNewIntent(Intent i) {
        super.onNewIntent(i);
        setIntent(i);
        J.life(this, "onNewIntent", String.valueOf(i.getStringExtra("step")));
        handle(i);
    }

    @Override protected void onStart() { super.onStart(); J.life(this, "onStart", ""); }
    @Override protected void onRestart() { super.onRestart(); J.life(this, "onRestart", ""); }
    @Override protected void onResume() { super.onResume(); J.life(this, "onResume", ""); }
    @Override protected void onPause() { J.life(this, "onPause", ""); super.onPause(); }
    @Override protected void onStop() { J.life(this, "onStop", ""); super.onStop(); }
    @Override protected void onDestroy() { J.life(this, "onDestroy", isChangingConfigurations() ? "for a configuration change" : (isFinishing() ? "finishing" : "by the system")); super.onDestroy(); }
    @Override protected void onSaveInstanceState(Bundle b) { super.onSaveInstanceState(b); J.life(this, "onSaveInstanceState", ""); }

    @Override
    public void onWindowFocusChanged(boolean focus) {
        super.onWindowFocusChanged(focus);
        J.life(this, focus ? "focus gained" : "focus lost", "");
    }

    @Override
    public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        J.life(this, "onTrimMemory", String.valueOf(level));
    }
}
