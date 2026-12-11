package com.anigamesready.wolrelay;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.os.Build;

public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || intent.getAction() == null) return;
        if (!Intent.ACTION_BOOT_COMPLETED.equals(intent.getAction())
                && !Intent.ACTION_MY_PACKAGE_REPLACED.equals(intent.getAction())) return;
        if (!RelayStore.autoStart(context) || RelayStore.readToken(context) == null) return;

        try {
            Intent service = new Intent(context, RelayService.class);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(service);
            } else {
                context.startService(service);
            }
        } catch (RuntimeException ex) {
            RelayStore.setStatus(context, "BOOT_START_BLOCKED",
                    "Android menolak auto-start. Buka aplikasi dan aktifkan Relay kembali: " + ex.getClass().getSimpleName());
        }
    }
}
