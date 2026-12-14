package com.lexilearn.app.widgets

import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

data class WidgetWord(
    val id: String,
    val word: String,
    val language: String,
    val translation: String,
    val example: String,
    val mastery: String,
)

data class WidgetStats(
    val todayReviews: Int,
    val dailyGoal: Int,
    val dueCount: Int,
    val overdueCount: Int,
    val weakCount: Int,
    val newCount: Int,
    val totalCount: Int,
)

object WidgetStore {
    private const val PREFS_NAME = "lexilearn_home_widgets"
    private const val KEY_WORDS_JSON = "words_json"
    private const val KEY_CURRENT_INDEX = "current_index"
    private const val KEY_IS_REVEALED = "is_revealed"
    private const val KEY_TODAY_REVIEWS = "today_reviews"
    private const val KEY_DAILY_GOAL = "daily_goal"
    private const val KEY_DUE_COUNT = "due_count"
    private const val KEY_OVERDUE_COUNT = "overdue_count"
    private const val KEY_WEAK_COUNT = "weak_count"
    private const val KEY_NEW_COUNT = "new_count"
    private const val KEY_TOTAL_COUNT = "total_count"
    private const val KEY_LAST_AUTO_ADVANCE = "last_auto_advance_ms"

    const val EXTRA_WIDGET_ACTION = "lexilearn_widget_action"
    const val EXTRA_WIDGET_WORD_ID = "lexilearn_widget_word_id"
    const val ACTION_OPEN_WORD = "open_word"
    const val ACTION_START_SESSION = "start_session"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)

    fun saveSnapshot(
        context: Context,
        wordsJson: String,
        todayReviews: Int,
        dailyGoal: Int,
        dueCount: Int,
        overdueCount: Int,
        weakCount: Int,
        newCount: Int,
        totalCount: Int,
    ) {
        val p = prefs(context)
        val oldWords = loadWords(context)
        val oldIdx = p.getInt(KEY_CURRENT_INDEX, 0)
        val oldWordId = oldWords.getOrNull(oldIdx)?.id

        val parsedNew = parseWords(wordsJson)
        val newIdx = if (oldWordId != null) {
            val found = parsedNew.indexOfFirst { it.id == oldWordId }
            if (found >= 0) found else 0
        } else {
            0
        }
        val keepRevealed = oldWordId != null && parsedNew.getOrNull(newIdx)?.id == oldWordId

        p.edit()
            .putString(KEY_WORDS_JSON, wordsJson)
            .putInt(KEY_CURRENT_INDEX, newIdx)
            .putBoolean(KEY_IS_REVEALED, if (keepRevealed) p.getBoolean(KEY_IS_REVEALED, false) else false)
            .putInt(KEY_TODAY_REVIEWS, todayReviews.coerceAtLeast(0))
            .putInt(KEY_DAILY_GOAL, dailyGoal.coerceAtLeast(1))
            .putInt(KEY_DUE_COUNT, dueCount.coerceAtLeast(0))
            .putInt(KEY_OVERDUE_COUNT, overdueCount.coerceAtLeast(0))
            .putInt(KEY_WEAK_COUNT, weakCount.coerceAtLeast(0))
            .putInt(KEY_NEW_COUNT, newCount.coerceAtLeast(0))
            .putInt(KEY_TOTAL_COUNT, totalCount.coerceAtLeast(0))
            .apply()

        refreshAllWidgets(context)
    }

    fun loadWords(context: Context): List<WidgetWord> {
        val raw = prefs(context).getString(KEY_WORDS_JSON, "[]") ?: "[]"
        return parseWords(raw)
    }

    private fun parseWords(raw: String): List<WidgetWord> {
        val out = mutableListOf<WidgetWord>()
        try {
            val arr = JSONArray(raw)
            for (i in 0 until arr.length()) {
                val obj: JSONObject = arr.optJSONObject(i) ?: continue
                val id = obj.optString("id", "").trim()
                val word = obj.optString("word", "").trim()
                if (id.isEmpty() || word.isEmpty()) continue
                out.add(
                    WidgetWord(
                        id = id,
                        word = word,
                        language = obj.optString("language", "en").trim().lowercase(),
                        translation = obj.optString("translation", "").trim(),
                        example = obj.optString("example", "").trim(),
                        mastery = obj.optString("mastery", "New").trim(),
                    ),
                )
            }
        } catch (_: Exception) {}
        return out
    }

    fun getCurrentIndex(context: Context, size: Int): Int {
        if (size <= 0) return 0
        val idx = prefs(context).getInt(KEY_CURRENT_INDEX, 0)
        return ((idx % size) + size) % size
    }

    fun isRevealed(context: Context): Boolean =
        prefs(context).getBoolean(KEY_IS_REVEALED, false)

    fun toggleReveal(context: Context) {
        val p = prefs(context)
        val current = p.getBoolean(KEY_IS_REVEALED, false)
        p.edit().putBoolean(KEY_IS_REVEALED, !current).apply()
    }

    fun advanceWord(context: Context) {
        val words = loadWords(context)
        if (words.isEmpty()) return
        val p = prefs(context)
        val next = (getCurrentIndex(context, words.size) + 1) % words.size
        p.edit()
            .putInt(KEY_CURRENT_INDEX, next)
            .putBoolean(KEY_IS_REVEALED, false)
            .putLong(KEY_LAST_AUTO_ADVANCE, System.currentTimeMillis())
            .apply()
    }

    fun maybeAutoAdvanceHourly(context: Context) {
        val words = loadWords(context)
        if (words.size <= 1) return
        val p = prefs(context)
        val last = p.getLong(KEY_LAST_AUTO_ADVANCE, 0L)
        val now = System.currentTimeMillis()
        if (last == 0L) {
            p.edit().putLong(KEY_LAST_AUTO_ADVANCE, now).apply()
            return
        }
        if (now - last >= 55 * 60 * 1000L) {
            advanceWord(context)
        }
    }

    fun loadStats(context: Context): WidgetStats {
        val p = prefs(context)
        return WidgetStats(
            todayReviews = p.getInt(KEY_TODAY_REVIEWS, 0),
            dailyGoal = p.getInt(KEY_DAILY_GOAL, 20).coerceAtLeast(1),
            dueCount = p.getInt(KEY_DUE_COUNT, 0),
            overdueCount = p.getInt(KEY_OVERDUE_COUNT, 0),
            weakCount = p.getInt(KEY_WEAK_COUNT, 0),
            newCount = p.getInt(KEY_NEW_COUNT, 0),
            totalCount = p.getInt(KEY_TOTAL_COUNT, 0),
        )
    }

    fun refreshAllWidgets(context: Context) {
        val appContext = context.applicationContext
        val manager = AppWidgetManager.getInstance(appContext)

        val wordIds = manager.getAppWidgetIds(
            ComponentName(appContext, WordOfHourWidgetProvider::class.java),
        )
        if (wordIds.isNotEmpty()) {
            WordOfHourWidgetProvider.updateWidgets(appContext, manager, wordIds)
        }

        val goalIds = manager.getAppWidgetIds(
            ComponentName(appContext, DailyGoalWidgetProvider::class.java),
        )
        if (goalIds.isNotEmpty()) {
            DailyGoalWidgetProvider.updateWidgets(appContext, manager, goalIds)
        }
    }
}
