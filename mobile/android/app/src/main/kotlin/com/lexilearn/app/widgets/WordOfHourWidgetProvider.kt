package com.lexilearn.app.widgets

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import com.lexilearn.app.MainActivity
import com.lexilearn.app.R

class WordOfHourWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        WidgetStore.maybeAutoAdvanceHourly(context)
        updateWidgets(context, appWidgetManager, appWidgetIds)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        when (intent.action) {
            ACTION_TOGGLE_REVEAL -> {
                WidgetStore.toggleReveal(context)
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, WordOfHourWidgetProvider::class.java),
                )
                updateWidgets(context, manager, ids)
            }
            ACTION_NEXT_WORD -> {
                WidgetStore.advanceWord(context)
                val manager = AppWidgetManager.getInstance(context)
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, WordOfHourWidgetProvider::class.java),
                )
                updateWidgets(context, manager, ids)
            }
        }
    }

    companion object {
        const val ACTION_TOGGLE_REVEAL = "com.lexilearn.app.widget.ACTION_TOGGLE_REVEAL"
        const val ACTION_NEXT_WORD = "com.lexilearn.app.widget.ACTION_NEXT_WORD"

        fun updateWidgets(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetIds: IntArray,
        ) {
            val words = WidgetStore.loadWords(context)
            val revealed = WidgetStore.isRevealed(context)
            val index = WidgetStore.getCurrentIndex(context, words.size)
            val current = words.getOrNull(index)

            for (widgetId in appWidgetIds) {
                val views = RemoteViews(context.packageName, R.layout.widget_word_of_hour)

                if (current == null) {
                    views.setTextViewText(R.id.widget_lang_badge, "LEXI")
                    views.setTextColor(R.id.widget_lang_badge, Color.parseColor("#E0E7FF"))
                    views.setTextViewText(R.id.widget_mastery_badge, "Ready")
                    views.setTextViewText(R.id.widget_word_counter, "")
                    views.setTextViewText(R.id.widget_word_text, "Add your first word")
                    views.setTextViewText(
                        R.id.widget_hint_text,
                        "Open LexiLearn to sync your vocabulary",
                    )
                    views.setViewVisibility(R.id.widget_hint_text, View.VISIBLE)
                    views.setViewVisibility(R.id.widget_translation_text, View.GONE)
                    views.setViewVisibility(R.id.widget_example_text, View.GONE)
                    views.setTextViewText(R.id.widget_btn_reveal, "Open App")
                    views.setViewVisibility(R.id.widget_btn_next, View.GONE)

                    val openAppPending = createOpenAppPendingIntent(context, widgetId, null)
                    views.setOnClickPendingIntent(R.id.widget_word_body, openAppPending)
                    views.setOnClickPendingIntent(R.id.widget_btn_reveal, openAppPending)
                } else {
                    val langCode = current.language.uppercase().ifEmpty { "EN" }
                    views.setTextViewText(R.id.widget_lang_badge, langCode)
                    views.setTextColor(R.id.widget_lang_badge, languageTextColor(current.language))
                    views.setTextViewText(
                        R.id.widget_mastery_badge,
                        current.mastery.ifEmpty { "Due" },
                    )
                    views.setTextViewText(
                        R.id.widget_word_counter,
                        "${index + 1} / ${words.size}",
                    )
                    views.setTextViewText(R.id.widget_word_text, current.word)

                    if (revealed) {
                        views.setViewVisibility(R.id.widget_hint_text, View.GONE)
                        val meaning = current.translation.ifEmpty { "No translation saved" }
                        views.setTextViewText(R.id.widget_translation_text, meaning)
                        views.setViewVisibility(R.id.widget_translation_text, View.VISIBLE)
                        if (current.example.isNotEmpty()) {
                            views.setTextViewText(R.id.widget_example_text, current.example)
                            views.setViewVisibility(R.id.widget_example_text, View.VISIBLE)
                        } else {
                            views.setViewVisibility(R.id.widget_example_text, View.GONE)
                        }
                        views.setTextViewText(R.id.widget_btn_reveal, "Hide")
                    } else {
                        views.setTextViewText(
                            R.id.widget_hint_text,
                            "Tap Reveal to check Arabic meaning",
                        )
                        views.setViewVisibility(R.id.widget_hint_text, View.VISIBLE)
                        views.setViewVisibility(R.id.widget_translation_text, View.GONE)
                        views.setViewVisibility(R.id.widget_example_text, View.GONE)
                        views.setTextViewText(R.id.widget_btn_reveal, "Reveal")
                    }

                    views.setViewVisibility(
                        R.id.widget_btn_next,
                        if (words.size > 1) View.VISIBLE else View.GONE,
                    )

                    views.setOnClickPendingIntent(
                        R.id.widget_word_body,
                        createOpenAppPendingIntent(context, widgetId, current.id),
                    )
                    views.setOnClickPendingIntent(
                        R.id.widget_btn_reveal,
                        createActionPendingIntent(context, ACTION_TOGGLE_REVEAL, 1001),
                    )
                    views.setOnClickPendingIntent(
                        R.id.widget_btn_next,
                        createActionPendingIntent(context, ACTION_NEXT_WORD, 1002),
                    )
                }

                appWidgetManager.updateAppWidget(widgetId, views)
            }
        }

        private fun languageTextColor(code: String): Int = when (code.lowercase()) {
            "fr" -> Color.parseColor("#38BDF8")
            "de" -> Color.parseColor("#FBBF24")
            "ar" -> Color.parseColor("#34D399")
            else -> Color.parseColor("#C7D2FE")
        }

        private fun createActionPendingIntent(
            context: Context,
            action: String,
            requestCode: Int,
        ): PendingIntent {
            val intent = Intent(context, WordOfHourWidgetProvider::class.java).apply {
                this.action = action
            }
            return PendingIntent.getBroadcast(
                context,
                requestCode,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }

        private fun createOpenAppPendingIntent(
            context: Context,
            widgetId: Int,
            wordId: String?,
        ): PendingIntent {
            val intent = Intent(context, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP
                if (!wordId.isNullOrEmpty()) {
                    putExtra(WidgetStore.EXTRA_WIDGET_ACTION, WidgetStore.ACTION_OPEN_WORD)
                    putExtra(WidgetStore.EXTRA_WIDGET_WORD_ID, wordId)
                }
            }
            return PendingIntent.getActivity(
                context,
                2000 + widgetId,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }
}
