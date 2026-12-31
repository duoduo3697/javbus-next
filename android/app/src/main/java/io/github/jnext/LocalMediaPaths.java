package io.github.jnext;

import java.io.File;
import java.io.IOException;

/** Canonical paths are checked again in the privileged process for every operation. */
public final class LocalMediaPaths {
    public static final java.util.Set<String> MEDIA_EXTENSIONS = java.util.Collections.unmodifiableSet(
        new java.util.HashSet<>(java.util.Arrays.asList(
            "mp4", "mkv", "avi", "mov", "m4v", "wmv", "ts", "m2ts", "webm",
            "jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif"
        ))
    );
    private final File storage;

    /** Some document providers omit the extension. Only infer it for known image types. */
    public static String documentName(String name, String mime) {
        if (name == null || name.isEmpty()) return null;
        int dot = name.lastIndexOf('.');
        if (dot >= 0) {
            String extension = name.substring(dot + 1).toLowerCase(java.util.Locale.ROOT);
            return MEDIA_EXTENSIONS.contains(extension) ? name : null;
        }
        if (mime == null) return null;
        switch (mime.toLowerCase(java.util.Locale.ROOT)) {
            case "image/jpeg": return name + ".jpg";
            case "image/png": return name + ".png";
            case "image/webp": return name + ".webp";
            case "image/bmp": return name + ".bmp";
            case "image/gif": return name + ".gif";
            case "image/heic": return name + ".heic";
            case "image/heif": return name + ".heif";
            default: return null;
        }
    }

    public LocalMediaPaths(String storage) throws IOException {
        this.storage = new File(storage).getCanonicalFile();
    }

    public File browse(String path) throws IOException {
        if (!new File(path).isAbsolute()) throw new SecurityException("Absolute path required");
        File file = new File(path).getCanonicalFile();
        if (!file.equals(storage) && !inside(storage, file)) throw new SecurityException("Outside shared storage");
        if (!file.isDirectory()) throw new IOException("Directory unavailable");
        return file;
    }

    public File root(String path) throws IOException {
        File root = browse(path);
        String relative = storage.toURI().relativize(root.toURI()).getPath();
        if (root.equals(storage) || relative.equals("Android/") || relative.equals("Android/data/") || relative.equals("Android/obb/")) {
            throw new SecurityException("Select a specific directory");
        }
        return root;
    }

    public File child(File root, String relative) throws IOException {
        if (relative.indexOf('\0') >= 0 || new File(relative).isAbsolute()) throw new SecurityException("Invalid relative path");
        File file = relative.isEmpty() ? root : new File(root, relative).getCanonicalFile();
        if (!file.equals(root) && !inside(root, file)) throw new SecurityException("Outside selected directory");
        return file;
    }

    private static boolean inside(File root, File file) {
        return file.getPath().startsWith(root.getPath() + File.separator);
    }
}
