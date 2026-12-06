package mx.tildea.chispa

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Servicio en primer plano de tipo micrófono mientras se graba: sin él, Android entrega silencio
 * en cuanto la app pasa a segundo plano (pantalla apagada, cambio de app).
 */
class GrabacionService : Service() {
    companion object {
        private const val CANAL = "grabacion"
        fun start(ctx: Context) = ctx.startForegroundService(Intent(ctx, GrabacionService::class.java))
        fun stop(ctx: Context) = ctx.stopService(Intent(ctx, GrabacionService::class.java))
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel(CANAL, "Grabación", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val n = Notification.Builder(this, CANAL)
            .setSmallIcon(R.drawable.ic_tile)
            .setContentTitle("Chispa")
            .setContentText("Grabando idea…")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
        if (Build.VERSION.SDK_INT >= 30) startForeground(1, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
        else startForeground(1, n)
        return START_NOT_STICKY
    }
}
