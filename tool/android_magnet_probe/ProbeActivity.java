package io.github.jnext.magnetprobe;

import android.app.Activity;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.os.Bundle;
import android.widget.TextView;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/** Test-only intent sink. Never starts a download, network request or service. */
public final class ProbeActivity extends Activity {
    private TextView text;
    @Override public void onCreate(Bundle state) {
        super.onCreate(state);
        text = new TextView(this);
        text.setTextSize(18);
        text.setPadding(24, 80, 24, 24);
        setContentView(text);
    }
    @Override public void onWindowFocusChanged(boolean focused) {
        super.onWindowFocusChanged(focused);
        if (!focused) return;
        String link = getIntent().getDataString();
        if (link == null) { text.setText("未收到链接"); return; }
        ClipboardManager clipboard = (ClipboardManager) getSystemService(CLIPBOARD_SERVICE);
        ClipData clip = clipboard.getPrimaryClip();
        String copied = clip == null ? "" : String.valueOf(clip.getItemAt(0).getText());
        String digest;
        try {
            StringBuilder hex = new StringBuilder();
            for (byte b : MessageDigest.getInstance("SHA-256").digest(link.getBytes(StandardCharsets.UTF_8))) {
                hex.append(String.format("%02x", b & 255));
            }
            digest = hex.toString();
        } catch (Exception error) { digest = "unavailable"; }
        text.setText("已接收磁力链接\n\nACTION_VIEW：" + "android.intent.action.VIEW".equals(getIntent().getAction())
            + "\n链接字符数：" + link.length() + "\n与剪贴板完全一致：" + link.equals(copied)
            + "\n\nSHA-256：\n" + digest + "\n\n验证器无网络权限，不下载内容。按系统返回回到 JNext。");
    }
}
