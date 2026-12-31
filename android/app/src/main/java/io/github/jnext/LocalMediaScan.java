package io.github.jnext;

import java.io.File;
import java.util.Arrays;

/** One directory's names, only while the caller consumes consecutive scan pages. */
final class LocalMediaScan {
    private final File root;
    private final File parent;
    private final long modified;
    private final String[] names;
    private int nextOffset;

    LocalMediaScan(File root, File parent) {
        this.root = root;
        this.parent = parent;
        modified = parent.lastModified();
        names = parent.list();
        if (names == null) throw new IllegalStateException("目录不可读");
        if (names.length > 20000) throw new IllegalArgumentException("目录过大，请选择更小的目录");
        Arrays.sort(names);
    }

    void resume(File selected, File directory, int offset) {
        if (!root.equals(selected) || !parent.equals(directory) || offset != nextOffset || offset <= 0) {
            throw new IllegalStateException("目录扫描已中断，请重新扫描");
        }
        checkModified();
    }

    int size() { return names.length; }
    String name(int index) { return names[index]; }
    String snapshot() { return modified + ":" + names.length; }

    boolean finishPage(int next) {
        if (next > names.length || (names.length != 0 && next <= nextOffset)) {
            throw new IllegalArgumentException("目录分页无效");
        }
        // Coarse timestamps can miss a change. Confirm the entire name set once
        // before accepting a multi-page result, without sorting it a second time.
        if (nextOffset > 0 && next == names.length) {
            String[] current = parent.list();
            if (current == null || current.length != names.length) throw changed();
            for (String name : current) {
                if (Arrays.binarySearch(names, name) < 0) throw changed();
            }
        }
        checkModified();
        nextOffset = next;
        return next < names.length;
    }

    private void checkModified() {
        if (modified != parent.lastModified()) throw changed();
    }

    private static IllegalStateException changed() {
        return new IllegalStateException("扫描期间目录发生变化，请重新扫描");
    }
}
