package com.anigamesready.wolrelay;

import android.content.Context;
import android.net.wifi.WifiManager;
import android.os.Build;

import java.io.IOException;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.InetAddress;

public final class WakeOnLan {
    private WakeOnLan() {}

    public static void send(Context context, String macAddress, String broadcastAddress, int port) throws IOException {
        byte[] mac = parseMac(macAddress);
        if (port < 1 || port > 65535) throw new IOException("WOL_UDP_PORT_INVALID");
        InetAddress broadcast = parseIpv4(broadcastAddress == null || broadcastAddress.isEmpty()
                ? "255.255.255.255" : broadcastAddress);

        byte[] packet = new byte[6 + 16 * mac.length];
        for (int i = 0; i < 6; i++) packet[i] = (byte) 0xFF;
        for (int i = 0; i < 16; i++) {
            System.arraycopy(mac, 0, packet, 6 + i * mac.length, mac.length);
        }

        WifiManager.WifiLock wifiLock = null;
        try {
            WifiManager wifi = (WifiManager) context.getApplicationContext().getSystemService(Context.WIFI_SERVICE);
            if (wifi != null) {
                int mode = Build.VERSION.SDK_INT >= 29
                        ? WifiManager.WIFI_MODE_FULL_LOW_LATENCY
                        : WifiManager.WIFI_MODE_FULL_HIGH_PERF;
                wifiLock = wifi.createWifiLock(mode, "AniWoLRelay:Packet");
                wifiLock.setReferenceCounted(false);
                wifiLock.acquire(8000L);
            }

            try (DatagramSocket socket = new DatagramSocket()) {
                socket.setBroadcast(true);
                socket.setSoTimeout(3000);
                for (int attempt = 0; attempt < 3; attempt++) {
                    socket.send(new DatagramPacket(packet, packet.length, broadcast, port));
                    if (attempt < 2) {
                        try { Thread.sleep(120); }
                        catch (InterruptedException ex) {
                            Thread.currentThread().interrupt();
                            throw new IOException("WOL_SEND_INTERRUPTED", ex);
                        }
                    }
                }
            }
        } finally {
            if (wifiLock != null && wifiLock.isHeld()) {
                try { wifiLock.release(); } catch (RuntimeException ignored) {}
            }
        }
    }

    private static byte[] parseMac(String value) throws IOException {
        if (value == null) throw new IOException("WOL_MAC_INVALID");
        String normalized = value.replace(":", "").replace("-", "").trim().toUpperCase();
        if (!normalized.matches("^[0-9A-F]{12}$")) throw new IOException("WOL_MAC_INVALID");
        byte[] mac = new byte[6];
        for (int i = 0; i < 6; i++) {
            mac[i] = (byte) Integer.parseInt(normalized.substring(i * 2, i * 2 + 2), 16);
        }
        if ((mac[0] & 1) != 0) throw new IOException("WOL_MAC_MULTICAST_NOT_ALLOWED");
        boolean allZero = true;
        for (byte item : mac) if (item != 0) allZero = false;
        if (allZero) throw new IOException("WOL_MAC_ZERO_NOT_ALLOWED");
        return mac;
    }

    private static InetAddress parseIpv4(String value) throws IOException {
        String[] items = value.split("\\.");
        if (items.length != 4) throw new IOException("WOL_BROADCAST_INVALID");
        byte[] bytes = new byte[4];
        for (int i = 0; i < 4; i++) {
            int n;
            try { n = Integer.parseInt(items[i]); }
            catch (NumberFormatException ex) { throw new IOException("WOL_BROADCAST_INVALID", ex); }
            if (n < 0 || n > 255) throw new IOException("WOL_BROADCAST_INVALID");
            bytes[i] = (byte) n;
        }
        return InetAddress.getByAddress(bytes);
    }
}
