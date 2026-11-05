package com.cleanframe.tv;

import android.app.Activity;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ActivityInfo;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.Drawable;
import android.media.tv.TvContract;
import android.media.tv.TvInputInfo;
import android.media.tv.TvInputManager;
import android.net.Uri;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.webkit.JavascriptInterface;
import android.webkit.WebResourceResponse;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/** Full-screen WebView host for the CleanFrame home screen on Android TV / Google TV. */
public class MainActivity extends Activity {
    /* The web app is served from a virtual https origin so fonts, SVG icons and
       localStorage behave exactly as they do in a browser (file:// blocks them). */
    private static final String HOST = "cleanframe.local";
    private static final String ORIGIN = "https://" + HOST;
    private static final String START_URL = ORIGIN + "/index.html";
    private static final String ICON_PATH = "/cleanframe-icon/";
    private static final String[] STOCK_HOMES = {
        "com.google.android.apps.tv.launcherx",   // Google TV
        "com.google.android.tvlauncher",          // Android TV
        "com.google.android.leanbacklauncher"     // older Android TV
    };

    private WebView web;
    private final Handler ui = new Handler(Looper.getMainLooper());

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);

        web = new WebView(this);
        web.setBackgroundColor(Color.BLACK);
        web.setFocusable(true);
        web.setFocusableInTouchMode(true);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setAllowFileAccess(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setSupportZoom(false);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        web.setWebViewClient(new WebViewClient() {
            @Override
            public WebResourceResponse shouldInterceptRequest(WebView view, String url) {
                Uri uri = Uri.parse(url);
                if (!HOST.equals(uri.getHost())) return null;
                String path = uri.getPath() == null ? "/" : uri.getPath();
                if (path.startsWith(ICON_PATH)) return iconResponse(path.substring(ICON_PATH.length()));
                return assetResponse(path);
            }
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, String url) {
                return !url.startsWith(ORIGIN + "/");
            }
        });
        web.addJavascriptInterface(new Bridge(), "CleanFrameAndroid");
        setContentView(web);
        hideSystemUi();
        if (state != null) web.restoreState(state); else web.loadUrl(START_URL);
        web.requestFocus();
    }

    @Override
    protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        web.saveState(out);
    }

    @Override
    protected void onResume() {
        super.onResume();
        hideSystemUi();
        web.onResume();
        web.requestFocus();
    }

    @Override
    protected void onPause() {
        web.onPause();
        super.onPause();
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        // Pressing Home while CleanFrame is already showing: nothing to do, just keep focus.
        web.requestFocus();
    }

    private void hideSystemUi() {
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
            | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
    }

    /** The WebView never sees the Back key, so forward it to the page as Escape (27). */
    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        if (event.getKeyCode() == KeyEvent.KEYCODE_BACK) {
            String type = event.getAction() == KeyEvent.ACTION_DOWN ? "keydown" : "keyup";
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() > 0) return true;
            web.evaluateJavascript("window.__cfKey&&window.__cfKey(27,'" + type + "')", null);
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    @Override
    public void onBackPressed() { /* A home screen has nowhere to go back to. */ }

    private void reply(final String token, final String json) {
        final String safeToken = JSONObject.quote(token);
        final String safeJson = JSONObject.quote(json);
        ui.post(new Runnable() {
            @Override public void run() {
                web.evaluateJavascript("window.__cfReply&&window.__cfReply(" + safeToken + "," + safeJson + ")", null);
            }
        });
    }

    private static String error(String message) {
        try { return new JSONObject().put("error", message).toString(); }
        catch (Exception e) { return "{\"error\":\"failed\"}"; }
    }

    private String start(Intent intent) {
        try {
            intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
            startActivity(intent);
            return "";
        } catch (Exception e) {
            return e.getMessage() == null ? e.getClass().getSimpleName() : e.getMessage();
        }
    }

    private WebResourceResponse assetResponse(String path) {
        if (path.endsWith("/")) path += "index.html";
        if (path.contains("..")) return notFound();
        String ext = path.substring(path.lastIndexOf('.') + 1).toLowerCase();
        String mime = "application/octet-stream";
        if (ext.equals("html")) mime = "text/html";
        else if (ext.equals("js")) mime = "application/javascript";
        else if (ext.equals("css")) mime = "text/css";
        else if (ext.equals("svg")) mime = "image/svg+xml";
        else if (ext.equals("png")) mime = "image/png";
        else if (ext.equals("jpg") || ext.equals("jpeg")) mime = "image/jpeg";
        else if (ext.equals("webp")) mime = "image/webp";
        else if (ext.equals("woff2")) mime = "font/woff2";
        else if (ext.equals("woff")) mime = "font/woff";
        else if (ext.equals("ttf")) mime = "font/ttf";
        else if (ext.equals("json")) mime = "application/json";
        String enc = mime.startsWith("text/") || mime.endsWith("javascript") || mime.endsWith("json") || mime.endsWith("xml") ? "utf-8" : null;
        try {
            return new WebResourceResponse(mime, enc, getAssets().open("web" + path));
        } catch (Exception e) {
            return notFound();
        }
    }

    private static WebResourceResponse notFound() {
        WebResourceResponse r = new WebResourceResponse("text/plain", "utf-8", new ByteArrayInputStream(new byte[0]));
        r.setStatusCodeAndReasonPhrase(404, "Not Found");
        return r;
    }

    private WebResourceResponse iconResponse(String pkg) {
        try {
            PackageManager pm = getPackageManager();
            Drawable d = null;
            Intent i = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (i == null) i = pm.getLaunchIntentForPackage(pkg);
            if (i != null && i.getComponent() != null) d = pm.getActivityIcon(i.getComponent());
            if (d == null) d = pm.getApplicationIcon(pkg);
            int size = 192;
            Bitmap bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
            Canvas c = new Canvas(bmp);
            d.setBounds(0, 0, size, size);
            d.draw(c);
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            bmp.compress(Bitmap.CompressFormat.PNG, 100, out);
            return new WebResourceResponse("image/png", null, new ByteArrayInputStream(out.toByteArray()));
        } catch (Exception e) {
            return notFound();
        }
    }

    /** Methods callable from device.js as window.CleanFrameAndroid.*. */
    private class Bridge {
        @JavascriptInterface
        public String launch(String pkg) {
            PackageManager pm = getPackageManager();
            Intent i = pm.getLeanbackLaunchIntentForPackage(pkg);
            if (i == null) i = pm.getLaunchIntentForPackage(pkg);
            if (i == null) return "not-installed";
            return start(i);
        }

        @JavascriptInterface
        public String openSettings() {
            return start(new Intent(Settings.ACTION_SETTINGS));
        }

        @JavascriptInterface
        public String openHome() {
            PackageManager pm = getPackageManager();
            for (String pkg : STOCK_HOMES) {
                Intent i = new Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME).setPackage(pkg);
                if (pm.resolveActivity(i, 0) != null) return start(i);
                Intent l = pm.getLeanbackLaunchIntentForPackage(pkg);
                if (l == null) l = pm.getLaunchIntentForPackage(pkg);
                if (l != null) return start(l);
            }
            return "The standard home screen is turned off on this TV.";
        }

        @JavascriptInterface
        public String screensaver() {
            Intent dream = new Intent(Intent.ACTION_MAIN)
                .setComponent(new ComponentName("com.android.systemui", "com.android.systemui.Somnambulator"));
            if (start(dream).isEmpty()) return "";
            return start(new Intent(Settings.ACTION_DREAM_SETTINGS));
        }

        @JavascriptInterface
        public void apps(final String token, String unused) {
            new Thread(new Runnable() {
                @Override public void run() {
                    try {
                        PackageManager pm = getPackageManager();
                        JSONArray arr = new JSONArray();
                        Set<String> seen = new HashSet<String>();
                        seen.add(getPackageName());
                        String[] categories = { Intent.CATEGORY_LEANBACK_LAUNCHER, Intent.CATEGORY_LAUNCHER };
                        for (String cat : categories) {
                            List<ResolveInfo> list = pm.queryIntentActivities(new Intent(Intent.ACTION_MAIN).addCategory(cat), 0);
                            for (ResolveInfo r : list) {
                                ActivityInfo a = r.activityInfo;
                                if (a == null || !seen.add(a.packageName)) continue;
                                CharSequence label = r.loadLabel(pm);
                                arr.put(new JSONObject().put("pkg", a.packageName).put("name", label == null ? a.packageName : label.toString()));
                            }
                        }
                        reply(token, arr.toString());
                    } catch (Exception e) {
                        reply(token, error(String.valueOf(e.getMessage())));
                    }
                }
            }).start();
        }

        @JavascriptInterface
        public void inputs(final String token, String unused) {
            try {
                TvInputManager tim = (TvInputManager) getSystemService(Context.TV_INPUT_SERVICE);
                JSONArray arr = new JSONArray();
                if (tim != null) {
                    for (TvInputInfo info : tim.getTvInputList()) {
                        if (info.getType() != TvInputInfo.TYPE_HDMI || info.getParentId() != null) continue;
                        CharSequence label = info.loadLabel(MainActivity.this);
                        arr.put(new JSONObject().put("id", info.getId()).put("name", label == null ? "" : label.toString()));
                    }
                }
                reply(token, arr.toString());
            } catch (Exception e) {
                reply(token, error(String.valueOf(e.getMessage())));
            }
        }

        @JavascriptInterface
        public String setInput(String inputId) {
            Uri uri = TvContract.buildChannelUriForPassthroughInput(inputId);
            return start(new Intent(Intent.ACTION_VIEW, uri));
        }
    }
}
