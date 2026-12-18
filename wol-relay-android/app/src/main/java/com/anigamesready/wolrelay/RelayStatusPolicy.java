package com.anigamesready.wolrelay;

/** Keeps the locally cached Relay status aligned with the server's 90-second liveness lease. */
public final class RelayStatusPolicy {
    public static final long STALE_AFTER_MS = 90_000L;

    private RelayStatusPolicy() {}

    public static boolean isStale(String status, long updatedAt, long now) {
        if (status == null || status.trim().isEmpty()) return false;
        String value = status.trim().toUpperCase(java.util.Locale.ROOT);
        if ("BELUM AKTIF".equals(value)
                || "BELUM DIPASANGKAN".equals(value)
                || "DIHENTIKAN".equals(value)
                || "REVOKED".equals(value)
                || "AKSES DICABUT / TOKEN TIDAK VALID".equals(value)) {
            return false;
        }
        if (updatedAt <= 0L || now < updatedAt) return updatedAt <= 0L;
        return now - updatedAt >= STALE_AFTER_MS;
    }
}
