package com.devicelab.probe;

import android.app.Activity;
import android.os.Bundle;
import android.widget.TextView;

/** Android 14 shows this page when a person asks why the app wants health permissions. */
public class HealthRationale extends Activity {
    @Override
    protected void onCreate(Bundle b) {
        super.onCreate(b);
        TextView t = new TextView(this);
        t.setPadding(40, 40, 40, 40);
        t.setText("DeviceLab Probe writes a few test health records (steps, heart rate, sleep, exercise) and reads "
                + "them back, to check that Health Connect permissions work on this test device. It reads only the "
                + "records it wrote itself, keeps them on the device and sends only counts to the DeviceLab test website.");
        setContentView(t);
    }
}
