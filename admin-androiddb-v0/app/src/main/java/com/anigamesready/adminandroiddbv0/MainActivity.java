package com.anigamesready.adminandroiddbv0;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.ClipData;
import android.content.ClipboardManager;
import android.content.Context;
import android.content.ContentValues;
import android.content.Intent;
import android.net.Uri;
import android.graphics.Color;
import android.os.Bundle;
import android.os.Build;
import android.os.Environment;
import android.provider.Settings;
import android.provider.MediaStore;
import android.util.Base64;
import android.webkit.JavascriptInterface;
import android.webkit.JsPromptResult;
import android.webkit.JsResult;
import android.webkit.WebChromeClient;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.EditText;
import android.widget.Toast;
import android.text.InputType;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.net.Proxy;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.MessageDigest;
import java.util.zip.ZipEntry;
import java.util.zip.ZipOutputStream;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;
import javax.net.ssl.HttpsURLConnection;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;

public final class MainActivity extends Activity {
    private static final String API_BASE =
        "https://ani-games-db-android-stage-gateway.anigamesready.workers.dev/stardesk";
    private static final String KEY_ALIAS = "ani_admin_androiddb_v0_keystore_v1";
    private static final String SECURE_PREFS = "ani_admin_androiddb_v0_secure";
    private static final int MAX_RESPONSE_BYTES = 1024 * 1024;
    private static final int REQUEST_CREATE_XLSX = 4107;
    private static final int MAX_EXPORT_JSON_CHARS = 10 * 1024 * 1024;
    private WebView webView;
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private volatile String pendingExportJson;
    private volatile String pendingExportId;
    private volatile String pendingExportName;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().setStatusBarColor(Color.rgb(7,16,31));
        getWindow().setNavigationBarColor(Color.rgb(7,16,31));
        webView = new WebView(this);
        webView.setBackgroundColor(Color.rgb(7,16,31));
        WebSettings settings = webView.getSettings();
        settings.setJavaScriptEnabled(true);
        settings.setDomStorageEnabled(false);
        settings.setAllowFileAccess(true);
        settings.setAllowContentAccess(false);
        settings.setMixedContentMode(WebSettings.MIXED_CONTENT_NEVER_ALLOW);
        settings.setJavaScriptCanOpenWindowsAutomatically(false);
        settings.setSupportMultipleWindows(false);
        webView.addJavascriptInterface(new AdminBridge(), "AniAdminV0");
        webView.setWebViewClient(new WebViewClient() {
            @Override public boolean shouldOverrideUrlLoading(WebView view, String url) {
                return true;
            }
        });
        // Admin UI relies on confirm()/prompt() for destructive and financial actions.
        // Handle JavaScript dialogs natively so these actions remain usable inside WebView.
        webView.setWebChromeClient(new WebChromeClient() {
            @Override public boolean onJsAlert(WebView view, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this)
                    .setTitle("Ani Games Admin")
                    .setMessage(message == null ? "" : message)
                    .setPositiveButton("OK", (dialog, which) -> result.confirm())
                    .setOnCancelListener(dialog -> result.cancel())
                    .show();
                return true;
            }

            @Override public boolean onJsConfirm(WebView view, String url, String message, JsResult result) {
                new AlertDialog.Builder(MainActivity.this)
                    .setTitle("Konfirmasi Admin")
                    .setMessage(message == null ? "" : message)
                    .setPositiveButton("Lanjutkan", (dialog, which) -> result.confirm())
                    .setNegativeButton("Batal", (dialog, which) -> result.cancel())
                    .setOnCancelListener(dialog -> result.cancel())
                    .show();
                return true;
            }

            @Override public boolean onJsPrompt(WebView view, String url, String message,
                                                String defaultValue, JsPromptResult result) {
                EditText input = new EditText(MainActivity.this);
                input.setSingleLine(true);
                boolean passwordPrompt = message != null &&
                    message.toLowerCase(java.util.Locale.ROOT).contains("password");
                input.setInputType(passwordPrompt
                    ? (InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD)
                    : (InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES));
                if (defaultValue != null) input.setText(defaultValue);
                new AlertDialog.Builder(MainActivity.this)
                    .setTitle("Input Admin")
                    .setMessage(message == null ? "" : message)
                    .setView(input)
                    .setPositiveButton("Simpan", (dialog, which) -> result.confirm(input.getText().toString()))
                    .setNegativeButton("Batal", (dialog, which) -> result.cancel())
                    .setOnCancelListener(dialog -> result.cancel())
                    .show();
                return true;
            }
        });
        setContentView(webView);
        webView.loadUrl("file:///android_asset/index.html");
    }

    private SecretKey getOrCreateKey() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        if (store.containsAlias(KEY_ALIAS)) return (SecretKey) store.getKey(KEY_ALIAS, null);
        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .build());
        return generator.generateKey();
    }

    private android.content.SharedPreferences securePrefs() {
        return getSharedPreferences(SECURE_PREFS, MODE_PRIVATE);
    }

    private void saveSecret(String name, String value) throws Exception {
        if (name == null || !name.matches("[a-zA-Z0-9_.-]{1,80}"))
            throw new IllegalArgumentException("SECURE_KEY_INVALID");
        if (value == null || value.length() > 4096)
            throw new IllegalArgumentException("SECURE_VALUE_INVALID");
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey());
        byte[] iv = cipher.getIV();
        byte[] encrypted = cipher.doFinal(value.getBytes(StandardCharsets.UTF_8));
        byte[] all = new byte[iv.length + encrypted.length];
        System.arraycopy(iv, 0, all, 0, iv.length);
        System.arraycopy(encrypted, 0, all, iv.length, encrypted.length);
        securePrefs().edit().putString(name, Base64.encodeToString(all, Base64.NO_WRAP)).apply();
    }

    private String readSecret(String name) {
        try {
            if (name == null || !name.matches("[a-zA-Z0-9_.-]{1,80}")) return "";
            String value = securePrefs().getString(name, "");
            if (value.isEmpty()) return "";
            byte[] all = Base64.decode(value, Base64.NO_WRAP);
            if (all.length <= 12) throw new IllegalArgumentException("SECURE_VALUE_CORRUPT");
            byte[] iv = new byte[12];
            byte[] encrypted = new byte[all.length - 12];
            System.arraycopy(all, 0, iv, 0, 12);
            System.arraycopy(all, 12, encrypted, 0, encrypted.length);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), new GCMParameterSpec(128, iv));
            return new String(cipher.doFinal(encrypted), StandardCharsets.UTF_8);
        } catch (Exception ex) {
            if (name != null) securePrefs().edit().remove(name).apply();
            return "";
        }
    }

    private JSONObject parseResponse(String text) throws JSONException {
        String raw = text == null ? "" : text.trim();
        if (raw.isEmpty()) return new JSONObject();
        try {
            Object value = new JSONTokener(raw).nextValue();
            if (value instanceof JSONObject) return (JSONObject) value;
            if (value instanceof JSONArray) return new JSONObject().put("data", value);
            return new JSONObject().put("data", value);
        } catch (JSONException malformedJson) {
            // Gateways and proxies may return plain text/HTML for HTTP 429/5xx.
            // Preserve a bounded message so the WebView can show a useful retry prompt.
            String message = raw.replaceAll("\\s+", " ");
            if (message.length() > 400) message = message.substring(0, 400);
            return new JSONObject().put("message", message.isEmpty() ? "EMPTY_HTTP_RESPONSE" : message);
        }
    }

    private JSONObject error(String code, String message) {
        JSONObject result = new JSONObject();
        try {
            result.put("ok", false);
            result.put("error", code);
            result.put("message", message == null ? code : message);
        } catch (JSONException ignored) {}
        return result;
    }

    private String readBounded(InputStream input) throws Exception {
        if (input == null) return "{}";
        try (InputStream in = input; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int total = 0, count;
            while ((count = in.read(buffer)) != -1) {
                total += count;
                if (total > MAX_RESPONSE_BYTES) throw new IllegalStateException("API_RESPONSE_TOO_LARGE");
                out.write(buffer, 0, count);
            }
            return out.toString(StandardCharsets.UTF_8.name());
        }
    }

    private void deliver(String requestId, JSONObject response) {
        if (webView == null) return;
        final String script = "window.__adminV0Result&&window.__adminV0Result("
            + JSONObject.quote(requestId) + "," + response.toString() + ");";
        runOnUiThread(() -> {
            if (webView != null) webView.evaluateJavascript(script, null);
        });
    }

    private void executeRequest(String route, String body, String token, String requestId) {
        executor.execute(() -> {
            HttpsURLConnection connection = null;
            try {
                if (route == null || route.length() > 100) throw new IllegalArgumentException("API_ROUTE_INVALID");
                final String path;
                if ("__admin_login".equals(route)) {
                    path = "/auth/v1/token?grant_type=password";
                } else if ("__admin_refresh".equals(route)) {
                    path = "/auth/v1/token?grant_type=refresh_token";
                } else if ("__admin_logout".equals(route)) {
                    path = "/auth/v1/logout";
                } else if ("__iot_status".equals(route)) {
                    path = "/iot/status";
                } else if ("__iot_power".equals(route)) {
                    path = "/iot/power";
                } else if ("__gateway_health".equals(route)) {
                    path = "/_ani_gateway/health";
                } else {
                    if (!route.matches("[a-z0-9_]{1,80}")) throw new IllegalArgumentException("RPC_NAME_INVALID");
                    path = "/rest/v1/rpc/" + route;
                }
                if (body == null || body.length() > 32768) throw new IllegalArgumentException("API_BODY_TOO_LARGE");
                final String method = ("__iot_status".equals(route) || "__gateway_health".equals(route)) ? "GET" : "POST";
                connection = (HttpsURLConnection) new URL(API_BASE + path).openConnection(Proxy.NO_PROXY);
                connection.setSSLSocketFactory(new GatewayPinnedSocketFactory());
                connection.setHostnameVerifier((hostname, session) ->
                    GatewayPinnedSocketFactory.isGatewayHost(hostname)
                        && HttpsURLConnection.getDefaultHostnameVerifier().verify(
                            GatewayPinnedSocketFactory.GATEWAY_HOST, session));
                connection.setRequestMethod(method);
                connection.setConnectTimeout(10000);
                connection.setReadTimeout("__gateway_health".equals(route) ? 15000 : 40000);
                connection.setInstanceFollowRedirects(false);
                connection.setDoOutput(!"GET".equals(method));
                connection.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                connection.setRequestProperty("Accept", "application/json");
                if (token != null && !token.trim().isEmpty()) {
                    if (token.length() > 512) throw new IllegalArgumentException("ACCESS_TOKEN_INVALID");
                    connection.setRequestProperty("Authorization", "Bearer " + token.trim());
                }
                if (!"GET".equals(method)) {
                    byte[] bytes = body.getBytes(StandardCharsets.UTF_8);
                    connection.setFixedLengthStreamingMode(bytes.length);
                    try (OutputStream output = connection.getOutputStream()) { output.write(bytes); }
                }
                int status = connection.getResponseCode();
                InputStream stream = status >= 200 && status < 400
                    ? connection.getInputStream() : connection.getErrorStream();
                JSONObject result = parseResponse(readBounded(stream));
                result.put("http_status", status);
                String retryAfterHeader = connection.getHeaderField("Retry-After");
                int retryAfterSeconds = 0;
                if (retryAfterHeader != null) {
                    try {
                        retryAfterSeconds = Integer.parseInt(retryAfterHeader.trim());
                    } catch (NumberFormatException ignored) {
                        long retryAt = connection.getHeaderFieldDate("Retry-After", -1L);
                        if (retryAt > 0L) retryAfterSeconds = (int) Math.ceil((retryAt - System.currentTimeMillis()) / 1000.0);
                    }
                }
                if (retryAfterSeconds > 0) result.put("retry_after_seconds", Math.max(1, Math.min(900, retryAfterSeconds)));
                if (status == 429 && !result.has("error")) result.put("error", "GATEWAY_RATE_LIMITED");
                if (status == 429 && (!result.has("message") || result.optString("message").trim().isEmpty()))
                    result.put("message", "Gateway membatasi permintaan sementara. Perhatikan waktu tunggu sebelum mencoba lagi.");
                if (status < 200 || status >= 300) result.put("ok", false);
                deliver(requestId, result);
            } catch (Exception ex) {
                String message = ex instanceof java.net.SocketTimeoutException
                    ? "GATEWAY_TIMEOUT: Gateway/Relay tidak memberi jawaban dalam batas waktu."
                    : (ex.getMessage() == null ? "ANDROID_DB_API_ERROR" : ex.getMessage());
                deliver(requestId, error(message, message));
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }


    private static String xml(String value) {
        if (value == null) return "";
        return value.replace("&", "&amp;").replace("<", "&lt;")
            .replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;");
    }

    private static String safeFileName(String name) {
        String value = name == null ? "Ani-Games-Ready-Report.xlsx" : name.trim();
        value = value.replaceAll("[^A-Za-z0-9._-]", "-");
        if (value.isEmpty()) value = "Ani-Games-Ready-Report.xlsx";
        if (!value.toLowerCase(java.util.Locale.ROOT).endsWith(".xlsx")) value += ".xlsx";
        return value.length() > 120 ? value.substring(0, 115) + ".xlsx" : value;
    }

    private static String excelColumn(int oneBased) {
        StringBuilder out = new StringBuilder();
        int n = oneBased;
        while (n > 0) {
            int r = (n - 1) % 26;
            out.insert(0, (char) ('A' + r));
            n = (n - 1) / 26;
        }
        return out.toString();
    }

    private static void zipText(ZipOutputStream zip, String path, String value) throws Exception {
        zip.putNextEntry(new ZipEntry(path));
        zip.write(value.getBytes(StandardCharsets.UTF_8));
        zip.closeEntry();
    }

    private static String cellXml(String ref, Object value, boolean header) {
        if (value == null || JSONObject.NULL.equals(value)) return "<c r=\"" + ref + "\"/>";
        String style = header ? " s=\"1\"" : "";
        if (value instanceof Number) {
            return "<c r=\"" + ref + "\"" + style + "><v>" + xml(String.valueOf(value)) + "</v></c>";
        }
        if (value instanceof Boolean) {
            return "<c r=\"" + ref + "\" t=\"b\"" + style + "><v>" + (((Boolean) value) ? "1" : "0") + "</v></c>";
        }
        String text = String.valueOf(value);
        return "<c r=\"" + ref + "\" t=\"inlineStr\"" + style + "><is><t xml:space=\"preserve\">"
            + xml(text) + "</t></is></c>";
    }

    private static String worksheetXml(JSONArray headers, JSONArray rows) throws Exception {
        int maxCols = Math.max(1, headers.length());
        int lastRow = rows.length() + 1;
        String lastCol = excelColumn(maxCols);
        StringBuilder out = new StringBuilder(8192);
        out.append("<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>");
        out.append("<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">");
        out.append("<dimension ref=\"A1:").append(lastCol).append(lastRow).append("\"/>");
        out.append("<sheetViews><sheetView workbookViewId=\"0\"><pane ySplit=\"1\" topLeftCell=\"A2\" activePane=\"bottomLeft\" state=\"frozen\"/></sheetView></sheetViews>");
        out.append("<sheetFormatPr defaultRowHeight=\"16\"/><sheetData>");
        out.append("<row r=\"1\">");
        for (int c = 0; c < headers.length(); c++) {
            out.append(cellXml(excelColumn(c + 1) + "1", headers.opt(c), true));
        }
        out.append("</row>");
        for (int i = 0; i < rows.length(); i++) {
            JSONArray row = rows.optJSONArray(i);
            if (row == null) continue;
            int rowNumber = i + 2;
            out.append("<row r=\"").append(rowNumber).append("\">");
            int width = Math.min(maxCols, row.length());
            for (int c = 0; c < width; c++) {
                out.append(cellXml(excelColumn(c + 1) + rowNumber, row.opt(c), false));
            }
            out.append("</row>");
        }
        out.append("</sheetData><autoFilter ref=\"A1:").append(lastCol).append(lastRow).append("\"/>");
        out.append("<pageMargins left=\"0.25\" right=\"0.25\" top=\"0.5\" bottom=\"0.5\" header=\"0.2\" footer=\"0.2\"/>");
        out.append("</worksheet>");
        return out.toString();
    }

    private byte[] buildXlsx(String workbookJson) throws Exception {
        JSONObject workbook = new JSONObject(workbookJson);
        JSONArray sheets = workbook.optJSONArray("sheets");
        if (sheets == null || sheets.length() == 0 || sheets.length() > 20)
            throw new IllegalArgumentException("XLSX_SHEETS_INVALID");

        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ZipOutputStream zip = new ZipOutputStream(bytes, StandardCharsets.UTF_8)) {
            StringBuilder contentTypes = new StringBuilder(
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">" +
                "<Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>" +
                "<Default Extension=\"xml\" ContentType=\"application/xml\"/>" +
                "<Override PartName=\"/xl/workbook.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml\"/>" +
                "<Override PartName=\"/xl/styles.xml\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml\"/>");
            StringBuilder workbookXml = new StringBuilder(
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<workbook xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\" " +
                "xmlns:r=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships\">" +
                "<bookViews><workbookView/></bookViews><sheets>");
            StringBuilder rels = new StringBuilder(
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rIdStyles\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles\" Target=\"styles.xml\"/>");

            for (int i = 0; i < sheets.length(); i++) {
                JSONObject sheet = sheets.optJSONObject(i);
                if (sheet == null) throw new IllegalArgumentException("XLSX_SHEET_INVALID");
                String name = sheet.optString("name", "Sheet" + (i + 1));
                name = name.replaceAll("[\\\\/?:*\\[\\]]", " ").trim();
                if (name.isEmpty()) name = "Sheet" + (i + 1);
                if (name.length() > 31) name = name.substring(0, 31);
                JSONArray headers = sheet.optJSONArray("headers");
                JSONArray rows = sheet.optJSONArray("rows");
                if (headers == null) headers = new JSONArray();
                if (rows == null) rows = new JSONArray();
                if (rows.length() > 25000) throw new IllegalArgumentException("XLSX_SHEET_ROW_LIMIT");
                int index = i + 1;
                String sheetPath = "xl/worksheets/sheet" + index + ".xml";
                contentTypes.append("<Override PartName=\"/").append(sheetPath)
                    .append("\" ContentType=\"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml\"/>");
                workbookXml.append("<sheet name=\"").append(xml(name)).append("\" sheetId=\"")
                    .append(index).append("\" r:id=\"rId").append(index).append("\"/>");
                rels.append("<Relationship Id=\"rId").append(index)
                    .append("\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet\" Target=\"worksheets/sheet")
                    .append(index).append(".xml\"/>");
                zipText(zip, sheetPath, worksheetXml(headers, rows));
            }

            contentTypes.append("</Types>");
            workbookXml.append("</sheets></workbook>");
            rels.append("</Relationships>");
            zipText(zip, "[Content_Types].xml", contentTypes.toString());
            zipText(zip, "_rels/.rels",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">" +
                "<Relationship Id=\"rId1\" Type=\"http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument\" Target=\"xl/workbook.xml\"/>" +
                "</Relationships>");
            zipText(zip, "xl/workbook.xml", workbookXml.toString());
            zipText(zip, "xl/_rels/workbook.xml.rels", rels.toString());
            zipText(zip, "xl/styles.xml",
                "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>" +
                "<styleSheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\">" +
                "<fonts count=\"2\"><font><sz val=\"10\"/><name val=\"Aptos\"/></font>" +
                "<font><b/><color rgb=\"FFFFFFFF\"/><sz val=\"10\"/><name val=\"Aptos\"/></font></fonts>" +
                "<fills count=\"2\"><fill><patternFill patternType=\"none\"/></fill>" +
                "<fill><patternFill patternType=\"solid\"><fgColor rgb=\"FF173A56\"/><bgColor indexed=\"64\"/></patternFill></fill></fills>" +
                "<borders count=\"1\"><border><left/><right/><top/><bottom/><diagonal/></border></borders>" +
                "<cellStyleXfs count=\"1\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\"/></cellStyleXfs>" +
                "<cellXfs count=\"2\"><xf numFmtId=\"0\" fontId=\"0\" fillId=\"0\" borderId=\"0\" xfId=\"0\"/>" +
                "<xf numFmtId=\"0\" fontId=\"1\" fillId=\"1\" borderId=\"0\" xfId=\"0\" applyFont=\"1\" applyFill=\"1\"/></cellXfs>" +
                "<cellStyles count=\"1\"><cellStyle name=\"Normal\" xfId=\"0\" builtinId=\"0\"/></cellStyles></styleSheet>");
        }
        return bytes.toByteArray();
    }

    private static String sha256(byte[] value) throws Exception {
        byte[] digest = MessageDigest.getInstance("SHA-256").digest(value);
        StringBuilder hex = new StringBuilder(64);
        for (byte b : digest) hex.append(String.format(java.util.Locale.ROOT, "%02x", b & 0xff));
        return hex.toString();
    }

    private void deliverExportResult(String requestId, JSONObject result) {
        if (webView == null || requestId == null) return;
        final String script = "window.__adminV0ExportResult&&window.__adminV0ExportResult("
            + JSONObject.quote(requestId) + "," + result.toString() + ");";
        runOnUiThread(() -> { if (webView != null) webView.evaluateJavascript(script, null); });
    }

    private void finishExportError(String requestId, String code, String message) {
        JSONObject result = new JSONObject();
        try {
            result.put("ok", false);
            result.put("error", code == null ? "EXPORT_FAILED" : code);
            result.put("message", message == null ? code : message);
        } catch (JSONException ignored) {}
        deliverExportResult(requestId, result);
    }

    private void writeSelectedXlsx(Uri uri, String workbookJson, String requestId, String fileName) {
        executor.execute(() -> {
            try {
                byte[] bytes = buildXlsx(workbookJson);
                if (bytes.length > 20 * 1024 * 1024) throw new IllegalArgumentException("XLSX_FILE_TOO_LARGE");
                String checksum = sha256(bytes);
                try (OutputStream output = getContentResolver().openOutputStream(uri, "w")) {
                    if (output == null) throw new IllegalStateException("EXPORT_DESTINATION_UNAVAILABLE");
                    output.write(bytes);
                    output.flush();
                }
                JSONObject result = new JSONObject();
                result.put("ok", true);
                result.put("file_name", fileName);
                result.put("sha256", checksum);
                result.put("byte_count", bytes.length);
                deliverExportResult(requestId, result);
            } catch (Exception ex) {
                finishExportError(requestId, ex.getMessage(), ex.getMessage());
            }
        });
    }

    @Override protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode != REQUEST_CREATE_XLSX) return;
        String requestId = pendingExportId;
        String workbookJson = pendingExportJson;
        String fileName = pendingExportName;
        pendingExportId = null;
        pendingExportJson = null;
        pendingExportName = null;
        if (resultCode != RESULT_OK || data == null || data.getData() == null) {
            finishExportError(requestId, "EXPORT_CANCELLED", "Penyimpanan Excel dibatalkan.");
            return;
        }
        writeSelectedXlsx(data.getData(), workbookJson, requestId, fileName);
    }

    private void writeXlsxToDownloads(String workbookJson, String requestId, String fileName) {
        executor.execute(() -> {
            Uri destination = null;
            try {
                byte[] bytes = buildXlsx(workbookJson);
                if (bytes.length > 20 * 1024 * 1024)
                    throw new IllegalArgumentException("XLSX_FILE_TOO_LARGE");
                String checksum = sha256(bytes);

                ContentValues values = new ContentValues();
                values.put(MediaStore.MediaColumns.DISPLAY_NAME, fileName);
                values.put(MediaStore.MediaColumns.MIME_TYPE,
                    "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
                values.put(MediaStore.MediaColumns.RELATIVE_PATH,
                    Environment.DIRECTORY_DOWNLOADS + "/AniCoin");
                values.put(MediaStore.MediaColumns.IS_PENDING, 1);

                destination = getContentResolver().insert(
                    MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
                if (destination == null)
                    throw new IllegalStateException("DOWNLOAD_FOLDER_CREATE_FAILED");

                try (OutputStream output = getContentResolver().openOutputStream(destination, "w")) {
                    if (output == null) throw new IllegalStateException("EXPORT_DESTINATION_UNAVAILABLE");
                    output.write(bytes);
                    output.flush();
                }

                ContentValues published = new ContentValues();
                published.put(MediaStore.MediaColumns.IS_PENDING, 0);
                if (getContentResolver().update(destination, published, null, null) <= 0)
                    throw new IllegalStateException("EXPORT_PUBLISH_FAILED");

                JSONObject result = new JSONObject();
                result.put("ok", true);
                result.put("file_name", fileName);
                result.put("file_path", "Download/AniCoin/" + fileName);
                result.put("sha256", checksum);
                result.put("byte_count", bytes.length);
                runOnUiThread(() -> Toast.makeText(MainActivity.this,
                    "Laporan tersimpan di Download/AniCoin", Toast.LENGTH_LONG).show());
                deliverExportResult(requestId, result);
            } catch (Exception ex) {
                if (destination != null) {
                    try { getContentResolver().delete(destination, null, null); } catch (Exception ignored) {}
                }
                finishExportError(requestId, ex.getMessage(), ex.getMessage());
            } finally {
                if (requestId.equals(pendingExportId)) {
                    pendingExportId = null;
                    pendingExportJson = null;
                    pendingExportName = null;
                }
            }
        });
    }

    private void requestXlsxExport(String fileName, String workbookJson, String requestId) {
        if (requestId == null || requestId.length() > 100 || workbookJson == null
                || workbookJson.length() > MAX_EXPORT_JSON_CHARS) {
            finishExportError(requestId, "EXPORT_PAYLOAD_INVALID", "Data Excel kosong atau terlalu besar.");
            return;
        }
        if (pendingExportId != null) {
            finishExportError(requestId, "EXPORT_ALREADY_IN_PROGRESS", "Selesaikan ekspor sebelumnya terlebih dahulu.");
            return;
        }
        try {
            JSONObject parsed = new JSONObject(workbookJson);
            JSONArray sheets = parsed.optJSONArray("sheets");
            if (sheets == null || sheets.length() == 0 || sheets.length() > 20)
                throw new IllegalArgumentException("XLSX_SHEETS_INVALID");
            pendingExportId = requestId;
            pendingExportJson = workbookJson;
            pendingExportName = safeFileName(fileName);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                writeXlsxToDownloads(workbookJson, requestId, pendingExportName);
                return;
            }
            runOnUiThread(() -> {
                try {
                    Intent intent = new Intent(Intent.ACTION_CREATE_DOCUMENT);
                    intent.addCategory(Intent.CATEGORY_OPENABLE);
                    intent.setType("application/vnd.openxmlformats-officedocument.spreadsheetml.sheet");
                    intent.putExtra(Intent.EXTRA_TITLE, pendingExportName);
                    startActivityForResult(intent, REQUEST_CREATE_XLSX);
                } catch (Exception ex) {
                    String id = pendingExportId;
                    pendingExportId = null;
                    pendingExportJson = null;
                    pendingExportName = null;
                    finishExportError(id, "EXPORT_PICKER_UNAVAILABLE", ex.getMessage());
                }
            });
        } catch (Exception ex) {
            finishExportError(requestId, ex.getMessage(), ex.getMessage());
        }
    }

    public final class AdminBridge {
        @JavascriptInterface public String getAppVersion() { return "0.5.3-admin-login-client-ip-forward-preview"; }
        @JavascriptInterface public String getApiBase() { return API_BASE; }
        @JavascriptInterface public String getSecureValue(String key) { return readSecret(key); }
        @JavascriptInterface public boolean saveSecureValue(String key, String value) {
            try { saveSecret(key, value); return true; } catch (Exception ex) { return false; }
        }
        @JavascriptInterface public void clearSecureValue(String key) {
            if (key != null && key.matches("[a-zA-Z0-9_.-]{1,80}"))
                securePrefs().edit().remove(key).apply();
        }
        @JavascriptInterface public void apiRequest(String route, String body, String token, String requestId) {
            if (requestId == null || requestId.length() > 100) return;
            executeRequest(route, body, token, requestId);
        }
        @JavascriptInterface public void exportXlsx(String fileName, String workbookJson, String requestId) {
            requestXlsxExport(fileName, workbookJson, requestId);
        }
        @JavascriptInterface public void copyText(String value) {
            runOnUiThread(() -> {
                try {
                    ClipboardManager manager = (ClipboardManager) getSystemService(Context.CLIPBOARD_SERVICE);
                    manager.setPrimaryClip(ClipData.newPlainText("Admin Android DB v0", value == null ? "" : value));
                    Toast.makeText(MainActivity.this, "Berhasil disalin", Toast.LENGTH_SHORT).show();
                } catch (Exception ex) {
                    Toast.makeText(MainActivity.this, "Gagal menyalin teks", Toast.LENGTH_SHORT).show();
                }
            });
        }
    }

    @Override protected void onDestroy() {
        executor.shutdownNow();
        if (webView != null) {
            webView.stopLoading();
            webView.loadUrl("about:blank");
            webView.removeAllViews();
            webView.destroy();
            webView = null;
        }
        super.onDestroy();
    }
}
