package androidx.core.content;

/** Stand-in (see compat/README.md). */
public class ContextCompat {
    protected ContextCompat() {}
    public static int checkSelfPermission(android.content.Context c, String permission) { return c.checkSelfPermission(permission); }
}
