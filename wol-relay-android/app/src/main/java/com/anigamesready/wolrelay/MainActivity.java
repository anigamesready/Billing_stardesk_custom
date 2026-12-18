package com.anigamesready.wolrelay;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.text.InputType;
import android.view.View;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import android.widget.Toast;

import org.json.JSONObject;

import java.text.DateFormat;
import java.util.Date;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class MainActivity extends Activity {
    private final ExecutorService executor = Executors.newSingleThreadExecutor();
    private final Handler handler = new Handler(Looper.getMainLooper());
    private EditText enrollmentCode;
    private EditText relayName;
    private TextView statusView;
    private TextView detailView;
    private TextView identityView;
    private TextView pairCodeView;
    private TextView runtimeView;
    private Button registerButton;
    private Button startButton;
    private Button stopButton;
    private Button pairCodeButton;
    private Button revokeButton;
    private CheckBox autoStartBox;
    private boolean staleRelayResumeAttempted;

    private final Runnable refresh = new Runnable() {
        @Override public void run() {
            renderStatus();
            handler.postDelayed(this, 3000);
        }
    };

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        buildUi();
        requestNotificationPermission();
        renderStatus();
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumeStaleRelayIfNeeded();
        handler.post(refresh);
    }

    // The service writes status_updated_at after every successful server poll.
    // If Android/MIUI killed the process, SharedPreferences can otherwise keep
    // showing ONLINE indefinitely even though the server's 90-second lease expired.
    private void resumeStaleRelayIfNeeded() {
        if (staleRelayResumeAttempted || !RelayStore.autoStart(this) ||
                RelayStore.readToken(this) == null) return;

        JSONObject previous = RelayStore.status(this);
        if (!RelayStatusPolicy.isStale(
                previous.optString("status", "BELUM AKTIF"),
                previous.optLong("updatedAt", 0L),
                System.currentTimeMillis())) return;

        staleRelayResumeAttempted = true;
        RelayStore.setStatus(this, "MENCOBA SAMBUNG ULANG",
                "Status Relay sudah lebih dari 90 detik tanpa respons server. Aplikasi mencoba mengaktifkan layanan kembali; pairing tetap dipertahankan.");

        try {
            Intent service = new Intent(this, RelayService.class);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(service);
            else startService(service);
        } catch (RuntimeException ex) {
            RelayStore.setStatus(this, "START_BLOCKED",
                    "Android menolak pemulihan otomatis. Tekan Mulai Relay untuk mencoba lagi: " +
                            ex.getClass().getSimpleName());
        }
    }

    @Override
    protected void onPause() {
        handler.removeCallbacks(refresh);
        super.onPause();
    }

    @Override
    protected void onDestroy() {
        executor.shutdownNow();
        super.onDestroy();
    }

    private void buildUi() {
        ScrollView scroll = new ScrollView(this);
        LinearLayout root = new LinearLayout(this);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(dp(20), dp(24), dp(20), dp(32));
        root.setBackgroundColor(0xFF081323);
        scroll.addView(root);

        root.addView(text("ANI GAMES READY", 13, 0xFF53D9F5, true));
        root.addView(text("WoL MULTI-RELAY", 25, 0xFFFFFFFF, true));
        addGap(root, 8);
        root.addView(text("Satu HP relay dapat melayani banyak PC pada lokasi LAN yang sama. Pasangkan setiap PC satu per satu menggunakan kode sekali pakai; buat kode baru untuk PC berikutnya.", 14, 0xFFB5C7D9, false));

        addSection(root, "STATUS RELAY");
        statusView = text("BELUM AKTIF", 20, 0xFF6EE7B7, true);
        detailView = text("Relay belum dijalankan.", 13, 0xFFCBD5E1, false);
        identityView = text("Relay ID: belum dipasangkan", 12, 0xFF94A3B8, false);
        root.addView(statusView);
        addGap(root, 4);
        root.addView(detailView);
        addGap(root, 4);
        root.addView(identityView);

        addSection(root, "PAIRING OWNER");
        relayName = edit("Nama relay / lokasi, contoh: RELAY-CABANG-A", false);
        root.addView(relayName);
        enrollmentCode = edit("Kode enrollment 12 karakter dari Owner Admin", false);
        enrollmentCode.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS);
        root.addView(enrollmentCode);
        registerButton = button("Pair / Daftarkan Relay");
        root.addView(registerButton);
        registerButton.setOnClickListener(v -> registerRelay());

        addSection(root, "KONTROL LAYANAN");
        LinearLayout controls = new LinearLayout(this);
        controls.setOrientation(LinearLayout.HORIZONTAL);
        startButton = button("Mulai Relay");
        stopButton = button("Stop");
        controls.addView(startButton, new LinearLayout.LayoutParams(0, dp(48), 1f));
        controls.addView(stopButton, new LinearLayout.LayoutParams(0, dp(48), 1f));
        root.addView(controls);
        startButton.setOnClickListener(v -> startRelay());
        stopButton.setOnClickListener(v -> stopRelay());

        autoStartBox = new CheckBox(this);
        autoStartBox.setText("Jalankan kembali setelah perangkat reboot (best effort)");
        autoStartBox.setTextColor(0xFFE2E8F0);
        autoStartBox.setChecked(RelayStore.autoStart(this));
        autoStartBox.setOnCheckedChangeListener((button, checked) -> RelayStore.setAutoStart(this, checked));
        root.addView(autoStartBox);

        Button batteryButton = button("Buka pengaturan baterai aplikasi");
        root.addView(batteryButton);
        batteryButton.setOnClickListener(v -> openBatterySettings());

        addSection(root, "PAIRING BANYAK PC");
        pairCodeView = text("Kode pairing PC belum dibuat.", 22, 0xFF67E8F9, true);
        root.addView(pairCodeView);
        pairCodeButton = button("Buat kode pairing PC berikutnya");
        root.addView(pairCodeButton);
        pairCodeButton.setOnClickListener(v -> createPcPairCode());
        root.addView(text("Di setiap PC tujuan, buka Ani Games Ready Windows Agent → Pair WoL Relay, lalu masukkan kode dari HP relay ini. Setiap kode hanya berlaku satu kali dan kedaluwarsa otomatis. Setelah PC pertama berhasil dipasangkan, buat kode baru untuk PC berikutnya. Semua PC harus berada pada jaringan yang dapat dijangkau relay ini.", 13, 0xFFB5C7D9, false));

        addSection(root, "INFO SISTEM");
        runtimeView = text("", 12, 0xFF94A3B8, false);
        root.addView(runtimeView);

        addSection(root, "REVOKE / PAIRING ULANG");
        root.addView(text("Revoke memutus token relay dan seluruh binding PC yang memakai relay ini. Pairing ulang memerlukan kode enrollment Owner baru.", 13, 0xFFB5C7D9, false));
        revokeButton = button("Revoke relay ini");
        root.addView(revokeButton);
        revokeButton.setOnClickListener(v -> confirmRevoke());

        addGap(root, 16);
        root.addView(text("Penting: relay harus berada pada jaringan LAN/Wi-Fi yang sama dengan PC target. WoL tidak dapat menyeberangi VLAN/router yang memblokir broadcast tanpa konfigurasi jaringan tambahan.", 12, 0xFFFBBF24, false));
        setContentView(scroll);
    }

    private void registerRelay() {
        String code = enrollmentCode.getText().toString().trim().toUpperCase();
        String name = relayName.getText().toString().trim();
        if (!code.matches("^[A-F0-9]{12}$")) {
            toast("Kode enrollment harus 12 karakter heksadesimal.");
            return;
        }
        if (name.isEmpty()) name = "Ani WoL Relay";
        final String relayLabel = name;
        setBusy(true, "Mendaftarkan relay…");
        executor.execute(() -> {
            try {
                JSONObject body = new JSONObject()
                        .put("code", code)
                        .put("relayName", relayLabel)
                        .put("installationId", RelayStore.installationId(this))
                        .put("appVersion", "1.0.2-stardesk-multipc-preview")
                        .put("model", Build.MANUFACTURER + " " + Build.MODEL);
                JSONObject result = GatewayTransport.post("/stardesk/device/wol/enroll", body, null);
                String token = result.optString("relay_token", "");
                String relayId = result.optString("relay_id", "");
                if (token.isEmpty() || relayId.isEmpty()) throw new IllegalStateException("WOL_ENROLL_RESPONSE_INVALID");
                RelayStore.saveToken(this, token);
                RelayStore.setRelay(this, relayId, relayLabel);
                RelayStore.clearPairCode(this);
                runOnUiThread(() -> {
                    enrollmentCode.setText("");
                    setBusy(false, "Relay berhasil dipasangkan. Menjalankan layanan…");
                    startRelay();
                    renderStatus();
                });
            } catch (Exception ex) {
                runOnUiThread(() -> {
                    setBusy(false, "Pendaftaran gagal: " + safeMessage(ex));
                    toast("Pendaftaran gagal: " + safeMessage(ex));
                });
            }
        });
    }

    private void startRelay() {
        if (RelayStore.readToken(this) == null) {
            toast("Pasangkan relay dengan kode Owner terlebih dahulu.");
            return;
        }
        Intent service = new Intent(this, RelayService.class);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(service);
            else startService(service);
            RelayStore.setAutoStart(this, autoStartBox != null && autoStartBox.isChecked());
            setBusy(false, "Memulai foreground service…");
            renderStatus();
        } catch (RuntimeException ex) {
            setBusy(false, "Android menolak memulai layanan: " + ex.getClass().getSimpleName());
        }
    }

    private void stopRelay() {
        stopService(new Intent(this, RelayService.class));
        renderStatus();
    }

    private void createPcPairCode() {
        String token = RelayStore.readToken(this);
        if (token == null) {
            toast("Relay belum dipasangkan.");
            return;
        }
        pairCodeButton.setEnabled(false);
        executor.execute(() -> {
            try {
                JSONObject response = GatewayTransport.post(
                        "/stardesk/device/wol/pair-code", new JSONObject(), token);
                String code = response.optString("code", response.optString("pair_code", ""));
                String expires = response.optString("expires_at", "");
                if (!code.matches("^[A-F0-9]{8}$")) throw new IllegalStateException("WOL_PAIR_CODE_INVALID");
                RelayStore.setPairCode(this, code, expires);
                runOnUiThread(() -> {
                    pairCodeButton.setEnabled(true);
                    renderStatus();
                    toast("Kode pairing PC berhasil dibuat.");
                });
            } catch (Exception ex) {
                runOnUiThread(() -> {
                    pairCodeButton.setEnabled(true);
                    toast("Gagal membuat kode: " + safeMessage(ex));
                });
            }
        });
    }

    private void confirmRevoke() {
        if (RelayStore.readToken(this) == null) {
            toast("Relay ini belum terdaftar.");
            return;
        }
        new AlertDialog.Builder(this)
                .setTitle("Revoke relay?")
                .setMessage("Akses relay akan dicabut dan semua PC yang terikat ke relay ini akan ter-unpair. Untuk pairing ulang, Owner harus membuat kode enrollment baru.")
                .setNegativeButton("Batal", null)
                .setPositiveButton("Revoke", (dialog, which) -> revokeRelay())
                .show();
    }

    private void revokeRelay() {
        String token = RelayStore.readToken(this);
        if (token == null) return;
        setBusy(true, "Mencabut pairing relay…");
        executor.execute(() -> {
            try {
                GatewayTransport.post("/stardesk/device/wol/revoke", new JSONObject(), token);
                stopService(new Intent(this, RelayService.class));
                RelayStore.clearToken(this);
                RelayStore.setStatus(this, "REVOKED", "Relay telah dicabut. Gunakan kode Owner baru untuk pairing ulang.");
                runOnUiThread(() -> {
                    setBusy(false, "Relay berhasil direvoke.");
                    renderStatus();
                    toast("Relay berhasil direvoke.");
                });
            } catch (Exception ex) {
                runOnUiThread(() -> {
                    setBusy(false, "Revoke gagal: " + safeMessage(ex));
                    toast("Revoke gagal: " + safeMessage(ex));
                });
            }
        });
    }

    private void openBatterySettings() {
        try {
            Intent request = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                    Uri.parse("package:" + getPackageName()));
            startActivity(request);
        } catch (Exception ignored) {
            try {
                startActivity(new Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS));
            } catch (Exception ex) {
                toast("Menu pengaturan baterai tidak tersedia pada perangkat ini.");
            }
        }
    }

    private void requestNotificationPermission() {
        if (Build.VERSION.SDK_INT >= 33 &&
                checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, 7402);
        }
    }

    private void renderStatus() {
        JSONObject status = RelayStore.status(this);
        String storedStatus = status.optString("status", "BELUM AKTIF");
        long statusUpdatedAt = status.optLong("updatedAt", 0L);
        boolean stale = RelayStatusPolicy.isStale(
                storedStatus, statusUpdatedAt, System.currentTimeMillis());

        if (stale) {
            statusView.setText("KONEKSI TIDAK TERVERIFIKASI");
            detailView.setText("Status lokal sudah lebih dari 90 detik tanpa respons baru dari server. Jangan anggap Relay ONLINE. Pastikan layanan aktif atau tekan Mulai Relay. Pairing tidak perlu dihapus.");
            statusView.setTextColor(0xFFFFC56E);
        } else {
            statusView.setText(storedStatus);
            detailView.setText(status.optString("detail", ""));
            statusView.setTextColor("ONLINE".equalsIgnoreCase(storedStatus)
                    ? 0xFF6EE7B7 : 0xFFFFC56E);
        }

        identityView.setText("Relay ID: " + (RelayStore.relayId(this).isEmpty() ? "belum dipasangkan" : RelayStore.relayId(this)) +
                " • " + RelayStore.relayName(this));

        String code = RelayStore.pairCode(this);
        String expiry = RelayStore.pairCodeExpires(this);
        pairCodeView.setText(code.isEmpty() ? "Belum ada kode aktif" : code + (expiry.isEmpty() ? "" : "\nBerlaku sampai: " + expiry));
        long heartbeat = RelayStore.lastHeartbeat(this);
        long now = System.currentTimeMillis();
        String heartbeatText = heartbeat <= 0 ? "Belum ada heartbeat" :
                DateFormat.getDateTimeInstance().format(new Date(heartbeat)) +
                " (" + Math.max(0, (now - heartbeat) / 1000) + " detik lalu)";
        JSONObject runtime = RelayStore.runtimeInfo(this);
        runtimeView.setText("Model: " + Build.MANUFACTURER + " " + Build.MODEL +
                "\nAndroid: " + Build.VERSION.RELEASE +
                "\nHeartbeat: " + heartbeatText +
                "\nWoL terakhir: " + runtime.optString("lastWake", "Belum ada"));
        boolean paired = RelayStore.readToken(this) != null;
        registerButton.setEnabled(paired == false);
        pairCodeButton.setEnabled(paired);
        revokeButton.setEnabled(paired);
        startButton.setEnabled(paired);
        stopButton.setEnabled(paired);
    }
    private void setBusy(boolean busy, String message) {
        if (statusView != null) statusView.setText(message);
        if (registerButton != null) registerButton.setEnabled(!busy && RelayStore.readToken(this) == null);
        if (pairCodeButton != null) pairCodeButton.setEnabled(!busy && RelayStore.readToken(this) != null);
    }

    private void addSection(LinearLayout root, String value) {
        addGap(root, 20);
        root.addView(text(value, 12, 0xFF53D9F5, true));
        addGap(root, 7);
    }

    private EditText edit(String hint, boolean password) {
        EditText field = new EditText(this);
        field.setSingleLine(true);
        field.setHint(hint);
        field.setTextColor(0xFFFFFFFF);
        field.setHintTextColor(0xFF94A3B8);
        field.setPadding(dp(12), dp(8), dp(12), dp(8));
        field.setBackgroundColor(0xFF14243A);
        field.setInputType(password ? InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD : InputType.TYPE_CLASS_TEXT);
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(52));
        params.bottomMargin = dp(8);
        field.setLayoutParams(params);
        return field;
    }

    private Button button(String label) {
        Button button = new Button(this);
        button.setText(label);
        button.setTextColor(0xFFFFFFFF);
        button.setAllCaps(false);
        button.setBackgroundTintList(android.content.res.ColorStateList.valueOf(0xFF087E9A));
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(48));
        params.bottomMargin = dp(8);
        button.setLayoutParams(params);
        return button;
    }

    private TextView text(String value, int size, int color, boolean bold) {
        TextView view = new TextView(this);
        view.setText(value);
        view.setTextSize(size);
        view.setTextColor(color);
        if (bold) view.setTypeface(null, android.graphics.Typeface.BOLD);
        return view;
    }

    private void addGap(LinearLayout root, int value) {
        View gap = new View(this);
        root.addView(gap, new LinearLayout.LayoutParams(1, dp(value)));
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    private void toast(String message) {
        Toast.makeText(this, message, Toast.LENGTH_LONG).show();
    }

    private static String safeMessage(Exception ex) {
        String message = ex.getMessage();
        if (message == null || message.trim().isEmpty()) return ex.getClass().getSimpleName();
        String clean = message.replaceAll("[\\r\\n]", " ").trim();
        return clean.length() > 100 ? clean.substring(0, 100) : clean;
    }
}
