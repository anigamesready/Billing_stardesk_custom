package com.anigamesready.wolrelay;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.pm.ServiceInfo;
import android.os.BatteryManager;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

import org.json.JSONObject;

import java.util.concurrent.atomic.AtomicBoolean;

public final class RelayService extends Service {
    private static final String CHANNEL_ID = "ani_wol_relay_active";
    private static final int NOTIFICATION_ID = 7401;
    private static final long POLL_INTERVAL_MS = 12000L;
    private static final long HEARTBEAT_INTERVAL_MS = 60000L;
    private final AtomicBoolean running = new AtomicBoolean(false);
    private Thread worker;
    private PowerManager.WakeLock wakeLock;
    private volatile String notificationText = "Menyiapkan relay…";

    @Override
    public void onCreate() {
        super.onCreate();
        createNotificationChannel();
        PowerManager manager = (PowerManager) getSystemService(POWER_SERVICE);
        if (manager != null) {
            wakeLock = manager.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "AniWoLRelay:Cycle");
            wakeLock.setReferenceCounted(false);
        }
        startAsForeground("Menyiapkan koneksi aman…");
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (running.compareAndSet(false, true)) {
            // Keep the CPU awake while the user-visible relay service is running.
            // This improves long-lived LAN polling but consumes more battery.
            if (wakeLock != null && !wakeLock.isHeld()) {
                try { wakeLock.acquire(); }
                catch (RuntimeException ex) {
                    RelayStore.setStatus(this, "WAKE_LOCK_UNAVAILABLE", "Android menolak CPU wake lock; relay tetap berjalan dengan batasan Doze.");
                }
            }
            worker = new Thread(this::runRelayLoop, "AniWoLRelayWorker");
            worker.setDaemon(false);
            worker.start();
        }
        return START_STICKY;
    }

    private void runRelayLoop() {
        long lastHeartbeat = 0L;
        long delayMs = 5000L;
        while (running.get()) {
            String token = RelayStore.readToken(this);
            if (token == null) {
                setStatus("BELUM DIPASANGKAN", "Masukkan kode Owner di aplikasi, lalu tekan Mulai Relay.");
                sleep(15000L);
                continue;
            }

            try {
                long now = System.currentTimeMillis();
                if (now - lastHeartbeat >= HEARTBEAT_INTERVAL_MS) {
                    JSONObject heartbeat = GatewayTransport.post(
                            "/stardesk/device/wol/heartbeat",
                            new JSONObject().put("metrics", batteryMetrics()),
                            token);
                    if (!heartbeat.optBoolean("ok", true)) throw new java.io.IOException("WOL_HEARTBEAT_REJECTED");
                    lastHeartbeat = now;
                    RelayStore.setLastHeartbeat(this, now);
                }

                JSONObject response = GatewayTransport.post(
                        "/stardesk/device/wol/poll", new JSONObject(), token);

                JSONObject probe = response.optJSONObject("probe");
                if (probe != null) {
                    JSONObject probeBody = new JSONObject()
                            .put("probeId", probe.optString("id"))
                            .put("nonce", probe.optString("nonce"))
                            .put("metrics", batteryMetrics());
                    GatewayTransport.post("/stardesk/device/wol/probe-ack", probeBody, token);
                }

                JSONObject command = response.optJSONObject("command");
                if (command != null) executeCommand(command, token);

                String detail = command == null
                        ? "Koneksi aman aktif • menunggu perintah WoL."
                        : "Perintah WoL diproses • " + safeText(command.optString("targetDeviceName", "PC"));
                setStatus("ONLINE", detail);
                notificationText = detail;
                updateNotification();
                delayMs = POLL_INTERVAL_MS;
            } catch (Exception ex) {
                String error = safeCode(ex.getMessage());
                if ("INVALID_WOL_RELAY_TOKEN".equals(error) ||
                        "WOL_RELAY_REVOKED".equals(error) ||
                        "WOL_RELAY_AUTH_REQUIRED".equals(error)) {
                    setStatus("AKSES DICABUT / TOKEN TIDAK VALID", "Relay berhenti setelah token dicabut. Daftarkan ulang melalui Owner.");
                    running.set(false);
                    stopSelf();
                    return;
                } else {
                    setStatus("MENCOBA SAMBUNG ULANG", error + " • coba lagi otomatis.");
                }
                notificationText = "Koneksi tertunda • " + error;
                updateNotification();
                sleep(delayMs);
                delayMs = Math.min(60000L, delayMs * 2L);
                continue;
            }
            sleep(POLL_INTERVAL_MS);
        }
    }

    private void executeCommand(JSONObject command, String token) {
        String commandId = command.optString("id", "");
        String mac = command.optString("targetMac", "");
        String broadcast = command.optString("broadcastAddress", "255.255.255.255");
        int port = command.optInt("udpPort", 9);
        String name = command.optString("targetDeviceName", "PC");
        String resultStatus = "failed";
        JSONObject result = new JSONObject();
        try {
            if (commandId.isEmpty()) throw new IllegalArgumentException("WOL_COMMAND_ID_MISSING");
            WakeOnLan.send(this, mac, broadcast, port);
            resultStatus = "packet_sent";
            result.put("message", "magic_packet_sent");
            result.put("broadcast", broadcast);
            RelayStore.setLastWake(this, "Paket WoL dikirim ke " + safeText(name));
        } catch (Exception ex) {
            try { result.put("message", safeCode(ex.getMessage())); } catch (Exception ignored) {}
            RelayStore.setLastWake(this, "Gagal mengirim WoL: " + safeCode(ex.getMessage()));
        }

        try {
            GatewayTransport.post("/stardesk/device/wol/ack",
                    new JSONObject().put("commandId", commandId).put("status", resultStatus).put("result", result),
                    token);
        } catch (Exception ex) {
            setStatus("ACK TERTUNDA", "Status kiriman menunggu sinkronisasi server.");
        }
    }

    private JSONObject batteryMetrics() {
        JSONObject metrics = new JSONObject();
        try {
            Intent battery = registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (battery != null) {
                int level = battery.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
                int scale = battery.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
                int temperature = battery.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, -1);
                int status = battery.getIntExtra(BatteryManager.EXTRA_STATUS, -1);
                if (level >= 0 && scale > 0) metrics.put("batteryPercent", Math.max(0, Math.min(100, level * 100 / scale)));
                if (temperature >= 0) metrics.put("batteryTemperatureC", temperature / 10.0);
                metrics.put("charging", status == BatteryManager.BATTERY_STATUS_CHARGING ||
                        status == BatteryManager.BATTERY_STATUS_FULL);
            }
            metrics.put("batteryHealth", "reported");
            metrics.put("appVersion", "1.0.1-stardesk-multirelay-preview");
            metrics.put("model", Build.MANUFACTURER + " " + Build.MODEL);
        } catch (Exception ignored) {}
        return metrics;
    }

    private void setStatus(String status, String detail) {
        RelayStore.setStatus(this, status, detail);
        notificationText = detail;
        updateNotification();
    }

    private void sleep(long millis) {
        try { Thread.sleep(millis); }
        catch (InterruptedException ex) { Thread.currentThread().interrupt(); running.set(false); }
    }

    private static String safeCode(String message) {
        if (message == null || message.isEmpty()) return "NETWORK_ERROR";
        String clean = message.toUpperCase().replaceAll("[^A-Z0-9_]", "_");
        return clean.length() > 90 ? clean.substring(0, 90) : clean;
    }

    private static String safeText(String value) {
        if (value == null) return "PC";
        String clean = value.replaceAll("[\\r\\n\\t]", " ").trim();
        return clean.substring(0, Math.min(80, clean.length()));
    }

    private void createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationChannel channel = new NotificationChannel(
                    CHANNEL_ID, "Ani WoL Relay", NotificationManager.IMPORTANCE_LOW);
            channel.setDescription("Status layanan Wake-on-LAN relay");
            channel.setShowBadge(false);
            NotificationManager manager = getSystemService(NotificationManager.class);
            if (manager != null) manager.createNotificationChannel(channel);
        }
    }

    private Notification buildNotification(String text) {
        Intent open = new Intent(this, MainActivity.class);
        PendingIntent openPending = PendingIntent.getActivity(
                this, 1, open, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Intent stop = new Intent(this, NotificationActionReceiver.class).setAction("STOP_RELAY");
        PendingIntent stopPending = PendingIntent.getBroadcast(
                this, 2, stop, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder builder = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CHANNEL_ID)
                : new Notification.Builder(this);
        builder.setSmallIcon(android.R.drawable.ic_lock_power_off)
                .setContentTitle("Ani WoL Relay • " + RelayStore.relayName(this))
                .setContentText(text == null ? "Relay aktif" : text)
                .setStyle(new Notification.BigTextStyle().bigText(text == null ? "Relay aktif" : text))
                .setContentIntent(openPending)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .addAction(android.R.drawable.ic_media_pause, "Hentikan", stopPending);
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) builder.setPriority(Notification.PRIORITY_LOW);
        return builder.build();
    }

    private void startAsForeground(String text) {
        Notification notification = buildNotification(text);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE);
        } else {
            startForeground(NOTIFICATION_ID, notification);
        }
    }

    private void updateNotification() {
        NotificationManager manager = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (manager != null) manager.notify(NOTIFICATION_ID, buildNotification(notificationText));
    }

    @Override
    public void onDestroy() {
        running.set(false);
        if (worker != null) worker.interrupt();
        if (wakeLock != null && wakeLock.isHeld()) {
            try { wakeLock.release(); } catch (RuntimeException ignored) {}
        }
        RelayStore.setStatus(this, "DIHENTIKAN", "Relay dihentikan oleh pengguna atau sistem.");
        NotificationManager manager = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (manager != null) manager.cancel(NOTIFICATION_ID);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
