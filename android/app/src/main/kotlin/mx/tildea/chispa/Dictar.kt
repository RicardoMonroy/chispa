package mx.tildea.chispa

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.quicksettings.TileService
import android.widget.RemoteViews

/** Intent que abre Chispa ya grabando. */
fun dictarIntent(ctx: Context) = Intent(ctx, MainActivity::class.java)
    .setAction(MainActivity.ACTION_DICTAR)
    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)

fun dictarPending(ctx: Context): PendingIntent =
    PendingIntent.getActivity(ctx, 0, dictarIntent(ctx), PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)

/** Tile de Ajustes rápidos: funciona desde la pantalla de bloqueo (pide desbloquear). */
class DictarTile : TileService() {
    override fun onClick() {
        unlockAndRun {
            if (Build.VERSION.SDK_INT >= 34) startActivityAndCollapse(dictarPending(this))
            else @Suppress("DEPRECATION") startActivityAndCollapse(dictarIntent(this))
        }
    }
}

/** Widget de un botón. */
class DictarWidget : AppWidgetProvider() {
    override fun onUpdate(ctx: Context, mgr: AppWidgetManager, ids: IntArray) {
        val views = RemoteViews(ctx.packageName, R.layout.widget_dictar)
        views.setOnClickPendingIntent(R.id.dictar, dictarPending(ctx))
        mgr.updateAppWidget(ids, views)
    }
}
