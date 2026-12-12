package androidx.core.os;

/** Stand-in (see compat/README.md). */
public final class ConfigurationCompat {
    private ConfigurationCompat() {}
    public static LocaleListCompat getLocales(android.content.res.Configuration c) { return new LocaleListCompat(c.getLocales()); }
}
