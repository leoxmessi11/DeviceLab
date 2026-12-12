package androidx.core.os;

/** Stand-in (see compat/README.md). */
public final class LocaleListCompat {
    private final android.os.LocaleList list;
    LocaleListCompat(android.os.LocaleList list) { this.list = list; }
    public java.util.Locale get(int i) { return list.get(i); }
}
