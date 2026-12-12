package kotlin.text;

/** Stand-in (see compat/README.md): String.startsWith(prefix, ignoreCase = false) as Kotlin compiles it. */
public final class StringsKt {
    private StringsKt() {}
    public static boolean startsWith$default(String s, String prefix, boolean ignoreCase, int mask, Object unused) {
        if ((mask & 2) != 0) ignoreCase = false;
        return ignoreCase ? s.regionMatches(true, 0, prefix, 0, prefix.length()) : s.startsWith(prefix);
    }
}
