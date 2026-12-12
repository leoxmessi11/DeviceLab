package com.devicelab.probe;

import android.app.ActivityManager;
import android.app.job.JobParameters;
import android.app.job.JobService;

/** A job Android runs later, by its own scheduler, often while the app is in the background. */
public class BackgroundJob extends JobService {
    @Override
    public boolean onStartJob(JobParameters p) {
        ActivityManager.RunningAppProcessInfo info = new ActivityManager.RunningAppProcessInfo();
        ActivityManager.getMyMemoryState(info);
        J.append(this, "job.jsonl", J.o("ran_at", System.currentTimeMillis(), "job_id", p.getJobId(),
                "pid", android.os.Process.myPid(), "importance", info.importance,
                "app_in_foreground", info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND));
        J.life(this, "background job ran", "job " + p.getJobId() + ", importance " + info.importance);
        return false;
    }

    @Override
    public boolean onStopJob(JobParameters p) {
        return false;
    }
}
