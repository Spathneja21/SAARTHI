package com.auriga.saarthi

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import java.util.Calendar

/**
 * Enzo on the home screen: one tap into his chat. Static, with no data from
 * the app. Taps open `saarthi://chat` links, which MainActivity (singleTop)
 * hands to the app_links plugin like any other deep link.
 */
abstract class EnzoWidget : AppWidgetProvider() {
    abstract val layout: Int

    /** Whether the layout has its own mic button (the wide one). */
    open val hasMic = false

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) manager.updateAppWidget(id, views(context))
    }

    private fun views(context: Context) = RemoteViews(context.packageName, layout).apply {
        setImageViewResource(R.id.enzo_face, faceFor(Calendar.getInstance().get(Calendar.HOUR_OF_DAY)))
        setOnClickPendingIntent(R.id.enzo_widget_root, link(context, "saarthi://chat", 1))
        if (hasMic) setOnClickPendingIntent(R.id.enzo_mic, link(context, "saarthi://chat?voice=1", 2))
    }

    companion object {
        /** Happy in the morning (06–11), awake in the day, sleepy at night. */
        fun faceFor(hour: Int) = when (hour) {
            in 6..10 -> R.drawable.enzo_face_happy
            in 11..21 -> R.drawable.enzo_face_day
            else -> R.drawable.enzo_face_sleepy
        }

        private fun link(context: Context, uri: String, code: Int): PendingIntent {
            val intent = Intent(Intent.ACTION_VIEW, Uri.parse(uri), context, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            return PendingIntent.getActivity(
                context,
                code,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}

/** 4 × 1: Enzo, "How can I help you today?" and a mic. */
class EnzoWideWidget : EnzoWidget() {
    override val layout = R.layout.enzo_widget_wide
    override val hasMic = true
}

/** 2 × 2: Enzo and "Ask Enzo". */
class EnzoSmallWidget : EnzoWidget() {
    override val layout = R.layout.enzo_widget_small
}
