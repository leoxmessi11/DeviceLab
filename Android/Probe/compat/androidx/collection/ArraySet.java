package androidx.collection;

/** Stand-in (see compat/README.md). */
public final class ArraySet<E> extends java.util.LinkedHashSet<E> {
    public ArraySet() { super(); }
    public ArraySet(int capacity) { super(Math.max(capacity, 1)); }
}
