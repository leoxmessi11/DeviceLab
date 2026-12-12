package com.devicelab.probe;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import com.google.android.gms.location.ActivityRecognitionResult;
import com.google.android.gms.location.ActivityTransitionEvent;
import com.google.android.gms.location.ActivityTransitionResult;
import com.google.android.gms.location.DetectedActivity;
import org.json.JSONArray;

/** Writes every activity-recognition answer Google Play services sends to activity.jsonl, as it arrives. */
public class ActivityReceiver extends BroadcastReceiver {
    static String name(int type) {
        switch (type) {
            case DetectedActivity.IN_VEHICLE: return "in vehicle";
            case DetectedActivity.ON_BICYCLE: return "on bicycle";
            case DetectedActivity.ON_FOOT: return "on foot";
            case DetectedActivity.STILL: return "still";
            case DetectedActivity.UNKNOWN: return "unknown";
            case DetectedActivity.TILTING: return "tilting";
            case DetectedActivity.WALKING: return "walking";
            case DetectedActivity.RUNNING: return "running";
            default: return "type " + type;
        }
    }

    @Override
    public void onReceive(Context c, Intent i) {
        long now = System.currentTimeMillis();
        if (ActivityRecognitionResult.hasResult(i)) {
            ActivityRecognitionResult r = ActivityRecognitionResult.extractResult(i);
            JSONArray all = new JSONArray();
            for (DetectedActivity d : r.getProbableActivities()) all.put(J.o("activity", name(d.getType()), "confidence", d.getConfidence()));
            DetectedActivity top = r.getMostProbableActivity();
            J.append(c, "activity.jsonl", J.o("t", now, "kind", "activity update", "most_probable", name(top.getType()),
                    "confidence", top.getConfidence(), "all", all, "result_time", r.getTime()));
        } else if (ActivityTransitionResult.hasResult(i)) {
            ActivityTransitionResult r = ActivityTransitionResult.extractResult(i);
            for (ActivityTransitionEvent e : r.getTransitionEvents()) {
                J.append(c, "activity.jsonl", J.o("t", now, "kind", "transition", "activity", name(e.getActivityType()),
                        "transition", e.getTransitionType() == 0 ? "enter" : "exit"));
            }
        } else {
            J.append(c, "activity.jsonl", J.o("t", now, "kind", "other broadcast", "action", String.valueOf(i.getAction())));
        }
    }
}
