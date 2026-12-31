package io.github.jnext;

import java.io.File;

public final class LocalMediaScanCheck {
    private static final class Directory extends File {
        final String[] names;
        int reads;
        long timestamp = 1;

        Directory(int count) {
            super("/selected/album");
            names = new String[count];
            for (int i = 0; i < count; i++) names[i] = (count - i + 10000) + ".JPG";
        }

        @Override public String[] list() { reads++; return names.clone(); }
        @Override public long lastModified() { return timestamp; }
    }

    private static void check(boolean condition) {
        if (!condition) throw new AssertionError();
    }

    private static void rejected(Runnable action) {
        try {
            action.run();
            throw new AssertionError("invalid scan accepted");
        } catch (IllegalStateException | IllegalArgumentException expected) { }
    }

    public static void main(String[] args) {
        check("a.jpg".equals(LocalMediaPaths.documentName("a", "image/jpeg")));
        check("b.png".equals(LocalMediaPaths.documentName("b", "IMAGE/PNG")));
        check("C.JpG".equals(LocalMediaPaths.documentName("C.JpG", null)));
        check("D.MKV".equals(LocalMediaPaths.documentName("D.MKV", "application/octet-stream")));
        check(LocalMediaPaths.documentName("a.jpg.part", "image/jpeg") == null);
        check(LocalMediaPaths.documentName("b", "image/svg+xml") == null);
        check(LocalMediaPaths.documentName("c", null) == null);

        File root = new File("/selected");
        Directory dir = new Directory(10000);
        LocalMediaScan scan = new LocalMediaScan(root, dir);
        int pages = 0;
        for (int start = 0; start < scan.size(); start += 64) {
            if (start != 0) scan.resume(root, dir, start);
            int next = Math.min(start + 64, scan.size());
            for (int i = start; i < next; i++) check(scan.name(i).equals((10001 + i) + ".JPG"));
            check(scan.finishPage(next) == (next < scan.size()));
            pages++;
        }
        check(pages == 157 && dir.reads == 2);
        System.out.println("10000 names: " + pages + " pages, " + dir.reads + " listings");
        check(!new LocalMediaScan(root, new Directory(0)).finishPage(0));
        rejected(() -> new LocalMediaScan(root, new Directory(20001)));

        Directory changed = new Directory(65);
        LocalMediaScan partial = new LocalMediaScan(root, changed);
        check(partial.finishPage(64));
        rejected(() -> partial.resume(root, changed, 63));
        rejected(() -> partial.resume(new File("/other"), changed, 64));
        rejected(() -> partial.resume(root, new File("/selected/other"), 64));
        changed.timestamp++;
        rejected(() -> partial.resume(root, changed, 64));
        changed.timestamp--;
        changed.names[0] = "renamed.jpg";
        rejected(() -> partial.finishPage(65));
        System.out.println("Document names, page continuity, limits and mutation checks passed");
    }
}
