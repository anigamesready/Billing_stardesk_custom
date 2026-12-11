package com.anigamesready.wolrelay;

import android.content.Context;
import android.content.SharedPreferences;
import android.security.keystore.KeyGenParameterSpec;
import android.security.keystore.KeyProperties;
import android.util.Base64;

import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.security.SecureRandom;
import java.util.UUID;

import javax.crypto.Cipher;
import javax.crypto.KeyGenerator;
import javax.crypto.SecretKey;
import javax.crypto.spec.GCMParameterSpec;

public final class RelayStore {
    private static final String PREFS = "ani_wol_relay";
    private static final String KEY_ALIAS = "AniGamesReadyWoLRelayKeyV1";
    private static final String TOKEN_KEY = "relay_token_enc";
    private static final String INSTALLATION_KEY = "installation_id";
    private static final String TAG = "RelayStore";

    private RelayStore() {}

    private static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences(PREFS, Context.MODE_PRIVATE);
    }

    public static synchronized String installationId(Context context) {
        String value = prefs(context).getString(INSTALLATION_KEY, null);
        if (value == null || value.length() < 32) {
            value = UUID.randomUUID().toString() + UUID.randomUUID().toString().replace("-", "");
            prefs(context).edit().putString(INSTALLATION_KEY, value).apply();
        }
        return value;
    }

    private static SecretKey getOrCreateKey() throws Exception {
        KeyStore store = KeyStore.getInstance("AndroidKeyStore");
        store.load(null);
        java.security.Key existing = store.getKey(KEY_ALIAS, null);
        if (existing instanceof SecretKey) return (SecretKey) existing;

        KeyGenerator generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(
                KEY_ALIAS,
                KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setRandomizedEncryptionRequired(true)
                .build());
        return generator.generateKey();
    }

    public static synchronized void saveToken(Context context, String token) throws Exception {
        if (token == null || !token.matches("^[A-Fa-f0-9]{64,128}$")) {
            throw new IllegalArgumentException("WOL_RELAY_TOKEN_INVALID");
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey());
        byte[] encrypted = cipher.doFinal(token.getBytes(StandardCharsets.UTF_8));
        byte[] iv = cipher.getIV();
        byte[] packed = new byte[iv.length + encrypted.length];
        System.arraycopy(iv, 0, packed, 0, iv.length);
        System.arraycopy(encrypted, 0, packed, iv.length, encrypted.length);
        prefs(context).edit().putString(TOKEN_KEY, Base64.encodeToString(packed, Base64.NO_WRAP)).apply();
    }

    public static synchronized String readToken(Context context) {
        try {
            String packedValue = prefs(context).getString(TOKEN_KEY, null);
            if (packedValue == null) return null;
            byte[] packed = Base64.decode(packedValue, Base64.NO_WRAP);
            if (packed.length < 29) return null;
            byte[] iv = new byte[12];
            byte[] encrypted = new byte[packed.length - iv.length];
            System.arraycopy(packed, 0, iv, 0, iv.length);
            System.arraycopy(packed, iv.length, encrypted, 0, encrypted.length);
            Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), new GCMParameterSpec(128, iv));
            String token = new String(cipher.doFinal(encrypted), StandardCharsets.UTF_8);
            return token.matches("^[A-Fa-f0-9]{64,128}$") ? token : null;
        } catch (Exception ignored) {
            return null;
        }
    }

    public static synchronized void clearToken(Context context) {
        prefs(context).edit().remove(TOKEN_KEY).remove("relay_id").remove("relay_name")
                .remove("pair_code").remove("pair_code_expires").apply();
    }

    public static void setRelay(Context context, String id, String name) {
        prefs(context).edit().putString("relay_id", id == null ? "" : id)
                .putString("relay_name", name == null ? "" : name).apply();
    }

    public static String relayId(Context context) {
        return prefs(context).getString("relay_id", "");
    }

    public static String relayName(Context context) {
        return prefs(context).getString("relay_name", "Relay belum dipasangkan");
    }

    public static void setAutoStart(Context context, boolean enabled) {
        prefs(context).edit().putBoolean("auto_start", enabled).apply();
    }

    public static boolean autoStart(Context context) {
        return prefs(context).getBoolean("auto_start", true);
    }

    public static void setStatus(Context context, String status, String detail) {
        prefs(context).edit().putString("service_status", status == null ? "" : status)
                .putString("service_detail", detail == null ? "" : detail)
                .putLong("status_updated_at", System.currentTimeMillis()).apply();
    }

    public static JSONObject status(Context context) {
        SharedPreferences p = prefs(context);
        JSONObject out = new JSONObject();
        try {
            out.put("status", p.getString("service_status", "BELUM AKTIF"));
            out.put("detail", p.getString("service_detail", ""));
            out.put("updatedAt", p.getLong("status_updated_at", 0));
            out.put("relayId", relayId(context));
            out.put("relayName", relayName(context));
        } catch (Exception ignored) {}
        return out;
    }

    public static void setPairCode(Context context, String code, String expiresAt) {
        prefs(context).edit().putString("pair_code", code == null ? "" : code)
                .putString("pair_code_expires", expiresAt == null ? "" : expiresAt).apply();
    }

    public static String pairCode(Context context) {
        return prefs(context).getString("pair_code", "");
    }

    public static String pairCodeExpires(Context context) {
        return prefs(context).getString("pair_code_expires", "");
    }

    public static void clearPairCode(Context context) {
        prefs(context).edit().remove("pair_code").remove("pair_code_expires").apply();
    }

    public static void setLastHeartbeat(Context context, long timestamp) {
        prefs(context).edit().putLong("last_heartbeat", timestamp).apply();
    }

    public static long lastHeartbeat(Context context) {
        return prefs(context).getLong("last_heartbeat", 0);
    }

    public static void setLastWake(Context context, String message) {
        prefs(context).edit().putString("last_wake", message == null ? "" : message)
                .putLong("last_wake_at", System.currentTimeMillis()).apply();
    }

    public static JSONObject runtimeInfo(Context context) {
        SharedPreferences p = prefs(context);
        JSONObject out = new JSONObject();
        try {
            out.put("lastHeartbeat", p.getLong("last_heartbeat", 0));
            out.put("lastWake", p.getString("last_wake", ""));
            out.put("lastWakeAt", p.getLong("last_wake_at", 0));
        } catch (Exception ignored) {}
        return out;
    }
}
