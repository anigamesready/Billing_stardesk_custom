package com.anigamesready.wolrelay;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

public final class NotificationActionReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !"STOP_RELAY".equals(intent.getAction())) return;
        context.stopService(new Intent(context, RelayService.class));
    }
}
