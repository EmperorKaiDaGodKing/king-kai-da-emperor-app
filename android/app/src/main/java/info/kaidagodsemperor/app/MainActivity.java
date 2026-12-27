package info.kaidagodsemperor.app;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ContentValues;
import android.content.Intent;
import android.content.res.AssetManager;
import android.graphics.Color;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Environment;
import android.os.Message;
import android.provider.MediaStore;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.JsResult;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Toast;

import java.io.BufferedReader;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.URLDecoder;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public class MainActivity extends Activity {
    private static final int FILE_CHOOSER_REQ = 4701;
    private static final int PREFERRED_PORT = 47821;

    private WebView webView;
    private ValueCallback<Uri[]> filePathCallback;
    private LocalAssetServer server;
    private int boundPort = PREFERRED_PORT;

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        server = new LocalAssetServer(getAssets());
        boundPort = server.start(PREFERRED_PORT);

        webView = new WebView(this);
        webView.setBackgroundColor(Color.parseColor("#0b0a0d"));
        setContentView(webView);

        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(true);
        settings.setDatabaseEnabled(true);
        settings.setAllowFileAccess(true);
        settings.setAllowContentAccess(true);
        settings.setMediaPlaybackRequiresUserGesture(false);
        settings.setSupportMultipleWindows(true);
        settings.setJavaScriptCanOpenWindowsAutomatically(true);
        settings.setLoadWithOverviewMode(true);
        settings.setUseWideViewPort(true);

        webView.addJavascriptInterface(new DownloadBridge(), "KaiAndroidBridge");

        webView.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                Uri uri = request.getUrl();
                if (uri == null) return false;
                String scheme = uri.getScheme() == null ? "" : uri.getScheme().toLowerCase();
                if ("blob".equals(scheme) || "data".equals(scheme) || "about".equals(scheme)) {
                    return false;
                }
                String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase();
                if ("127.0.0.1".equals(host) || "localhost".equals(host)
                        || host.contains("accounts.google.com") || host.contains("googleapis.com")) {
                    return false;
                }
                openExternal(uri);
                return true;
            }
        });

        webView.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
                if (filePathCallback != null) {
                    filePathCallback.onReceiveValue(null);
                }
                filePathCallback = callback;
                Intent intent = new Intent(Intent.ACTION_GET_CONTENT);
                intent.addCategory(Intent.CATEGORY_OPENABLE);
                String[] types = params != null ? params.getAcceptTypes() : null;
                if (types != null && types.length == 1 && types[0] != null && !types[0].isEmpty()) {
                    intent.setType(types[0].contains("/") ? types[0] : "*/*");
                } else {
                    intent.setType("*/*");
                }
                if (params != null && params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE) {
                    intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
                }
                try {
                    startActivityForResult(Intent.createChooser(intent, "Select media or backup file"), FILE_CHOOSER_REQ);
                    return true;
                } catch (Exception e) {
                    filePathCallback = null;
                    return false;
                }
            }

            @Override
            public boolean onCreateWindow(WebView view, boolean isDialog, boolean isUserGesture, Message resultMsg) {
                WebView.HitTestResult hit = view.getHitTestResult();
                if (hit != null && hit.getExtra() != null && hit.getExtra().startsWith("http")) {
                    Uri u = Uri.parse(hit.getExtra());
                    String h = u.getHost() == null ? "" : u.getHost().toLowerCase();
                    if (!h.contains("accounts.google.com") && !"127.0.0.1".equals(h)) {
                        openExternal(u);
                        return false;
                    }
                }
                WebView temp = new WebView(MainActivity.this);
                temp.setWebViewClient(new WebViewClient() {
                    @Override
                    public boolean shouldOverrideUrlLoading(WebView v, WebResourceRequest req) {
                        if (req != null && req.getUrl() != null) {
                            openExternal(req.getUrl());
                        }
                        v.destroy();
                        return true;
                    }
                });
                WebView.WebViewTransport transport = (WebView.WebViewTransport) resultMsg.obj;
                transport.setWebView(temp);
                resultMsg.sendToTarget();
                return true;
            }

            @Override
            public boolean onJsAlert(WebView view, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this)
                        .setTitle("King Kai Da Emperor")
                        .setMessage(message)
                        .setPositiveButton("OK", (d, w) -> result.confirm())
                        .setOnCancelListener(d -> result.cancel())
                        .show();
                return true;
            }

            @Override
            public boolean onJsConfirm(WebView view, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this)
                        .setTitle("King Kai Da Emperor")
                        .setMessage(message)
                        .setPositiveButton("OK", (d, w) -> result.confirm())
                        .setNegativeButton("Cancel", (d, w) -> result.cancel())
                        .setOnCancelListener(d -> result.cancel())
                        .show();
                return true;
            }
        });

        webView.setDownloadListener((url, userAgent, contentDisposition, mimeType, contentLength) -> {
            if (url != null && url.startsWith("blob:")) {
                String safeUrl = url.replace("\\", "\\\\").replace("'", "\\'");
                String safeMime = (mimeType == null ? "application/octet-stream" : mimeType).replace("'", "");
                String js = "(function(){fetch('" + safeUrl + "').then(function(r){return r.blob();}).then(function(b){var fr=new FileReader();fr.onloadend=function(){var res=String(fr.result||'');var idx=res.indexOf(',');if(idx>=0)window.KaiAndroidBridge.saveBase64('vault-export', '" + safeMime + "', res.slice(idx+1));};fr.readAsDataURL(b);});})();";
                webView.evaluateJavascript(js, null);
            } else if (url != null) {
                openExternal(Uri.parse(url));
            }
        });

        webView.loadUrl("http://127.0.0.1:" + boundPort + "/");
    }

    private void openExternal(Uri uri) {
        try {
            Intent i = new Intent(Intent.ACTION_VIEW, uri);
            startActivity(i);
        } catch (Exception ignored) {
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != FILE_CHOOSER_REQ || filePathCallback == null) return;
        Uri[] results = null;
        if (resultCode == RESULT_OK && data != null) {
            ClipData clip = data.getClipData();
            if (clip != null && clip.getItemCount() > 0) {
                results = new Uri[clip.getItemCount()];
                for (int i = 0; i < clip.getItemCount(); i++) {
                    results[i] = clip.getItemAt(i).getUri();
                }
            } else if (data.getData() != null) {
                results = new Uri[]{data.getData()};
            }
        }
        filePathCallback.onReceiveValue(results);
        filePathCallback = null;
    }

    @Override
    public void onBackPressed() {
        if (webView != null && webView.canGoBack()) {
            webView.goBack();
        } else {
            super.onBackPressed();
        }
    }

    @Override
    protected void onDestroy() {
        if (server != null) server.stop();
        super.onDestroy();
    }

    private final class DownloadBridge {
        @JavascriptInterface
        public void saveBase64(String baseName, String mimeType, String b64) {
            try {
                byte[] bytes = Base64.decode(b64, Base64.DEFAULT);
                String ext = mimeType != null && mimeType.contains("json") ? ".json"
                        : (mimeType != null && mimeType.contains("video") ? ".mp4"
                        : (mimeType != null && mimeType.contains("image") ? ".jpg" : ""));
                String fileName = baseName + "-" + System.currentTimeMillis() + ext;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    ContentValues cv = new ContentValues();
                    cv.put(MediaStore.Downloads.DISPLAY_NAME, fileName);
                    cv.put(MediaStore.Downloads.MIME_TYPE, mimeType != null ? mimeType : "application/octet-stream");
                    cv.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS);
                    Uri uri = getContentResolver().insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, cv);
                    if (uri != null) {
                        try (OutputStream os = getContentResolver().openOutputStream(uri)) {
                            if (os != null) os.write(bytes);
                        }
                    }
                } else {
                    File dir = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS);
                    if (dir != null) {
                        try (FileOutputStream fos = new FileOutputStream(new File(dir, fileName))) {
                            fos.write(bytes);
                        }
                    }
                }
                runOnUiThread(() -> Toast.makeText(MainActivity.this, "Saved to Downloads: " + fileName, Toast.LENGTH_SHORT).show());
            } catch (Exception e) {
                runOnUiThread(() -> Toast.makeText(MainActivity.this, "Save failed: " + e.getMessage(), Toast.LENGTH_SHORT).show());
            }
        }
    }

    private static final class LocalAssetServer {
        private final AssetManager assets;
        private final ExecutorService pool = Executors.newCachedThreadPool();
        private volatile boolean running;
        private ServerSocket socket;

        LocalAssetServer(AssetManager assets) {
            this.assets = assets;
        }

        int start(int preferredPort) {
            try {
                socket = new ServerSocket(preferredPort, 32, InetAddress.getByName("127.0.0.1"));
            } catch (IOException e) {
                try {
                    socket = new ServerSocket(0, 32, InetAddress.getByName("127.0.0.1"));
                } catch (IOException ex) {
                    return preferredPort;
                }
            }
            running = true;
            pool.execute(() -> {
                while (running) {
                    try {
                        Socket client = socket.accept();
                        pool.execute(() -> handleClient(client));
                    } catch (IOException ignored) {
                        if (!running) break;
                    }
                }
            });
            return socket.getLocalPort();
        }

        void stop() {
            running = false;
            if (socket != null) {
                try { socket.close(); } catch (IOException ignored) {}
            }
            pool.shutdownNow();
        }

        private void handleClient(Socket client) {
            try (Socket s = client;
                 BufferedReader br = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.UTF_8));
                 OutputStream out = s.getOutputStream()) {
                String line = br.readLine();
                if (line == null || line.isEmpty()) return;
                String[] parts = line.split(" ");
                String method = parts.length > 0 ? parts[0] : "GET";
                String rawPath = parts.length > 1 ? parts[1] : "/";
                int q = rawPath.indexOf('?');
                if (q >= 0) rawPath = rawPath.substring(0, q);
                String decoded = URLDecoder.decode(rawPath, "UTF-8");
                if (decoded.contains("..")) {
                    writeStatus(out, "403 Forbidden", "text/plain", new byte[0], false);
                    return;
                }
                String rel = (decoded.equals("/") || decoded.isEmpty()) ? "index.html" : decoded.substring(1);
                byte[] body = readAsset("web/" + rel);
                if (body == null) {
                    writeStatus(out, "404 Not Found", "text/plain", "Not Found".getBytes(StandardCharsets.UTF_8), "HEAD".equals(method));
                    return;
                }
                writeStatus(out, "200 OK", mimeFor(rel), body, "HEAD".equals(method));
            } catch (Exception ignored) {
            }
        }

        private byte[] readAsset(String path) {
            try (InputStream is = assets.open(path); ByteArrayOutputStream bos = new ByteArrayOutputStream()) {
                byte[] buf = new byte[16384];
                int n;
                while ((n = is.read(buf)) >= 0) bos.write(buf, 0, n);
                return bos.toByteArray();
            } catch (IOException e) {
                return null;
            }
        }

        private void writeStatus(OutputStream out, String status, String mime, byte[] body, boolean headOnly) throws IOException {
            String header = "HTTP/1.1 " + status + "\r\n"
                    + "Content-Type: " + mime + "\r\n"
                    + "Content-Length: " + body.length + "\r\n"
                    + "Cache-Control: no-cache\r\n"
                    + "Connection: close\r\n\r\n";
            out.write(header.getBytes(StandardCharsets.UTF_8));
            if (!headOnly && body.length > 0) out.write(body);
            out.flush();
        }

        private String mimeFor(String path) {
            String p = path.toLowerCase();
            if (p.endsWith(".html") || p.endsWith(".htm")) return "text/html; charset=utf-8";
            if (p.endsWith(".css")) return "text/css; charset=utf-8";
            if (p.endsWith(".js")) return "application/javascript; charset=utf-8";
            if (p.endsWith(".json")) return "application/json; charset=utf-8";
            if (p.endsWith(".png")) return "image/png";
            if (p.endsWith(".jpg") || p.endsWith(".jpeg")) return "image/jpeg";
            if (p.endsWith(".gif")) return "image/gif";
            if (p.endsWith(".webp")) return "image/webp";
            if (p.endsWith(".svg")) return "image/svg+xml";
            if (p.endsWith(".ico")) return "image/x-icon";
            return "application/octet-stream";
        }
    }
}
