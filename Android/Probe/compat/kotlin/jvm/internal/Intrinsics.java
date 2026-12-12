package kotlin.jvm.internal;

/** Stand-in (see compat/README.md): the Kotlin null and equality checks Play services calls. */
public class Intrinsics {
    private Intrinsics() {}
    public static boolean areEqual(Object a, Object b) { return a == null ? b == null : a.equals(b); }
    public static void checkNotNullParameter(Object value, String name) {
        if (value == null) throw new NullPointerException("Parameter specified as non-null is null: " + name);
    }
    public static void checkNotNullExpressionValue(Object value, String expression) {
        if (value == null) throw new NullPointerException(expression + " must not be null");
    }
}
