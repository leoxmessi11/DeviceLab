package androidx.core.os;

import android.os.Build;

/** Stand-in (see compat/README.md). */
public final class BuildCompat {
    private BuildCompat() {}
    public static boolean isAtLeastU() { return Build.VERSION.SDK_INT >= 34; }
    public static boolean isAtLeastV() { return Build.VERSION.SDK_INT >= 35; }
}
