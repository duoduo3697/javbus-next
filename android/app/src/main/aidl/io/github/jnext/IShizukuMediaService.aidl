package io.github.jnext;

import android.os.ParcelFileDescriptor;

interface IShizukuMediaService {
    void destroy() = 16777114;
    String folders(String path, int offset) = 1;
    String authorizeRoot(String path) = 2;
    String entries(String root, String relative, int offset) = 3;
    ParcelFileDescriptor openVideo(String root, String relative) = 4;
    void forget(String root) = 5;
    void initialize(String storage) = 6;
    void endScan() = 7;
}
