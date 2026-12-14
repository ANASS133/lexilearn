package com.lexilearn.app.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import com.lexilearn.app.MainActivity
import com.lexilearn.app.R

class DailyGoalWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        updateWidgets(context, appWidgetManager, appWidgetIds)
    }

    companion object {
        fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray,
        ) {
            val stats = WidgetStore.loadStats(context)
            val goal = stats.dailyGoal.coerceAtLeast(1)
            val progressPct = ((stats.todayReviews * 100) / goal).coerceIn(0, 100)
            val isGoalDone = stats.todayReviews >= goal

            for (widgetId in appWidgetIds) {
                val views = RemoteViews(context.packageName, R.layout.widget_daily_goal)

                views.setTextViewText(R.id.widget_goal_count, stats.todayReviews.toString())
                views.setTextViewText(R.id.widget_goal_target, "/ $goal")

                if (isGoalDone) {
                    views.setTextViewText(R.id.widget_goal_status_badge, "Done ✓")
                    views.setTextColor(R.id.widget_goal_status_badge, Color.parseColor("#6EE7B7"))
                    views.setInt(
                        R.id.widget_goal_status_badge,
                        "setBackgroundResource",
                        R.drawable.widget_pill_emerald,
                    )
                    views.setViewVisibility(R.id.widget_goal_progress, View.GONE)
                    views.setViewVisibility(R.id.widget_goal_progress_done, View.VISIBLE)
                    views.setProgressBar(R.id.widget_goal_progress_done, 100, 100, false)
                } else {
                    views.setTextViewText(R.id.widget_goal_status_badge, "$progressPct%")
                    views.setTextColor(R.id.widget_goal_status_badge, Color.parseColor("#E0E7FF"))
                    views.setInt(
                        R.id.widget_goal_status_badge,
                        "setBackgroundResource",
                        R.drawable.widget_pill_indigo,
                    )
                    views.setViewVisibility(R.id.widget_goal_progress, View.VISIBLE)
                    views.setViewVisibility(R.id.widget_goal_progress_done, View.GONE)
                    views.setProgressBar(R.id.widget_goal_progress, 100, progressPct, false)
                }

                val queueCount = stats.dueCount + stats.newCount
                if (stats.dueCount > 0) {
                    views.setTextViewText(R.id.widget_due_pill, "${stats.dueCount} due")
                    views.setTextColor(R.id.widget_due_pill, Color.parseColor("#FCD34D"))
                    views.setInt(
                        R.id.widget_due_pill,
                        "setBackgroundResource",
                        R.drawable.widget_pill_amber,
                    )
                } else if (queueCount > 0) {
                    views.setTextViewText(R.id.widget_due_pill, "${stats.newCount} new")
                    views.setTextColor(R.id.widget_due_pill, Color.parseColor("#E0E7FF"))
                    views.setInt(
                        R.id.widget_due_pill,
                        "setBackgroundResource",
                        R.drawable.widget_pill_indigo,
                    )
                } else {
                    views.setTextViewText(R.id.widget_due_pill, "Caught up")
                    views.setTextColor(R.id.widget_due_pill, Color.parseColor("#6EE7B7"))
                    views.setInt(
                        R.id.widget_due_pill,
                        "setBackgroundResource",
                        R.drawable.widget_pill_emerald,
                    )
                }

                if (stats.overdueCount > 0) {
                    views.setTextViewText(R.id.widget_overdue_pill, "${stats.overdueCount} late")
                    views.setViewVisibility(R.id.widget_overdue_pill, View.VISIBLE)
                } else {
                    views.setViewVisibility(R.id.widget_overdue_pill, View.GONE)
                }

                if (stats.weakCount > 0 && stats.overdueCount == 0) {
                    views.setTextViewText(R.id.widget_weak_pill, "${stats.weakCount} weak")
                    views.setViewVisibility(R.id.widget_weak_pill, View.VISIBLE)
                } else {
                    views.setViewVisibility(R.id.widget_weak_pill, View.GONE)
                }

                val intent = Intent(context, MainActivity::class.java).apply {
                    flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                    putExtra(WidgetStore.EXTRA_WIDGET_ACTION, WidgetStore.ACTION_START_SESSION)
                }
                val pendingIntent = PendingIntent.getActivity(
                    context,
                    3000 + widgetId,
                    intent,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                )
                views.setOnClickPendingIntent(R.id.widget_goal_root, pendingIntent)

                appWidgetManager.updateAppWidget(widgetId, views)
            }
        }
    }
}
