package androidx.collection;

/** Stand-in (see compat/README.md): a plain HashMap with the methods Play services calls (put, get, remove, clear). */
public class SimpleArrayMap<K, V> extends java.util.HashMap<K, V> {
    public SimpleArrayMap() { super(); }
    public SimpleArrayMap(int capacity) { super(Math.max(capacity, 1)); }
}
