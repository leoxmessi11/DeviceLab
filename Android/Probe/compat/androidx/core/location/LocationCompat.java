package androidx.core.location;

/** Stand-in (see compat/README.md). */
public final class LocationCompat {
    private LocationCompat() {}
    public static boolean isMock(android.location.Location l) { return l.isMock(); }
    public static boolean hasVerticalAccuracy(android.location.Location l) { return l.hasVerticalAccuracy(); }
}
