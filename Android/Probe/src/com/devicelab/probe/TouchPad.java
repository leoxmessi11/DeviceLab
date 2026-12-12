package com.devicelab.probe;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.InputDevice;
import android.view.MotionEvent;
import android.view.View;
import org.json.JSONArray;
import org.json.JSONObject;
import java.util.ArrayList;
import java.util.List;

/**
 * A pad that records every touch with what Android says about where it came from.
 *
 * What the app can and cannot tell: Android gives each touch the input device it came from. Touches sent by
 * software (adb "input", instrumentation) come from a virtual device or none, so they are marked "injected".
 * Touches that come through a touchscreen driver are marked "touchscreen". A person's finger and an event
 * written straight into the touchscreen driver look the same to an app, so "touchscreen" never means
 * "human": the app says "origin not proven". Only the lab, which knows what it sent, labels scripted and
 * replayed gestures; genuine human input needs a person on a physical phone.
 */
public class TouchPad extends View {
    private final List<Path> paths = new ArrayList<>();
    private final List<Integer> colors = new ArrayList<>();
    private final Paint line = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private Path current;
    private JSONObject gesture;
    private JSONArray points;
    private float pathLength;
    private float lastX, lastY;
    private int count;

    public TouchPad(Context c) {
        super(c);
        line.setStyle(Paint.Style.STROKE);
        line.setStrokeWidth(6f);
        text.setTextSize(34f);
        text.setColor(Color.DKGRAY);
        setBackgroundColor(Color.rgb(240, 244, 250));
    }

    static String origin(MotionEvent e) {
        InputDevice d = e.getDevice();
        if (d == null) return "injected";
        if (d.isVirtual()) return "injected";
        return "touchscreen";
    }

    static String originText(MotionEvent e) {
        InputDevice d = e.getDevice();
        if (d == null) return "sent by software: the touch has no input device (adb input, instrumentation)";
        if (d.isVirtual()) return "sent by software through the virtual input device '" + d.getName() + "'";
        return "came through the input device '" + d.getName() + "' (a touchscreen driver). A person's finger and an event "
                + "written into the driver look the same to an app, so the origin is not proven";
    }

    @Override
    protected void onSizeChanged(int w, int h, int ow, int oh) {
        super.onSizeChanged(w, h, ow, oh);
        post(() -> {
            int[] at = new int[2];
            getLocationOnScreen(at);
            J.write(getContext(), "pad.json", J.o("x", at[0], "y", at[1], "width", getWidth(), "height", getHeight()).toString());
        });
    }

    private void addPoint(float x, float y, long t, float pressure, float size) {
        JSONArray p = new JSONArray();
        try {
            p.put(Math.round(x)).put(Math.round(y)).put(t).put(Math.round(pressure * 1000) / 1000.0).put(Math.round(size * 1000) / 1000.0);
        } catch (Exception ignored) { }
        points.put(p);
        if (points.length() > 1) pathLength += (float) Math.hypot(x - lastX, y - lastY);
        lastX = x;
        lastY = y;
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        int a = e.getActionMasked();
        if (a == MotionEvent.ACTION_DOWN) {
            count++;
            pathLength = 0;
            points = new JSONArray();
            InputDevice d = e.getDevice();
            gesture = J.o("n", count, "down_time", e.getDownTime(), "wall_time", System.currentTimeMillis(),
                    "device_id", e.getDeviceId(), "device_name", d == null ? null : d.getName(),
                    "device_virtual", d == null ? null : d.isVirtual(), "device_external", d == null ? null : d.isExternal(),
                    "source", e.getSource(), "tool_type", e.getToolType(0), "flags", e.getFlags(),
                    "origin", origin(e), "origin_text", originText(e));
            current = new Path();
            current.moveTo(e.getX(), e.getY());
            paths.add(current);
            colors.add("injected".equals(origin(e)) ? Color.rgb(220, 90, 40) : Color.rgb(30, 110, 220));
        }
        if (gesture == null) return true;
        for (int h = 0; h < e.getHistorySize(); h++) {
            addPoint(e.getHistoricalX(h), e.getHistoricalY(h), e.getHistoricalEventTime(h), e.getHistoricalPressure(h), e.getHistoricalSize(h));
            current.lineTo(e.getHistoricalX(h), e.getHistoricalY(h));
        }
        addPoint(e.getX(), e.getY(), e.getEventTime(), e.getPressure(), e.getSize());
        if (a != MotionEvent.ACTION_DOWN) current.lineTo(e.getX(), e.getY());
        if (a == MotionEvent.ACTION_POINTER_DOWN) J.put(gesture, "fingers", e.getPointerCount());
        if (a == MotionEvent.ACTION_UP || a == MotionEvent.ACTION_CANCEL) finish(e, a == MotionEvent.ACTION_CANCEL);
        invalidate();
        return true;
    }

    private void finish(MotionEvent e, boolean cancelled) {
        long duration = e.getEventTime() - e.getDownTime();
        try {
            JSONArray first = points.getJSONArray(0);
            float dx = (float) (e.getX() - first.getDouble(0));
            float dy = (float) (e.getY() - first.getDouble(1));
            float straight = (float) Math.hypot(dx, dy);
            String kind;
            if (straight < 24 && duration < 400) kind = "tap";
            else if (straight < 24) kind = "long press";
            else if (Math.abs(dx) > Math.abs(dy)) kind = dx > 0 ? "swipe right" : "swipe left";
            else kind = dy > 0 ? "swipe down" : "swipe up";
            J.put(gesture, "kind", kind);
            J.put(gesture, "cancelled", cancelled);
            J.put(gesture, "duration_ms", duration);
            J.put(gesture, "path_px", Math.round(pathLength));
            J.put(gesture, "straight_px", Math.round(straight));
            J.put(gesture, "speed_px_per_s", duration > 0 ? Math.round(pathLength * 1000f / duration) : null);
            J.put(gesture, "point_count", points.length());
        } catch (Exception ignored) { }
        J.put(gesture, "points", points);
        J.append(getContext(), "touch.jsonl", gesture);
        gesture = null;
    }

    void clear() {
        paths.clear();
        colors.clear();
        count = 0;
        J.write(getContext(), "touch.jsonl", "");
        invalidate();
    }

    @Override
    protected void onDraw(Canvas c) {
        super.onDraw(c);
        c.drawText("Touch pad: " + count + " gesture(s). Blue = touchscreen driver, orange = sent by software.", 20, 44, text);
        for (int i = 0; i < paths.size(); i++) {
            line.setColor(colors.get(i));
            c.drawPath(paths.get(i), line);
        }
    }
}
