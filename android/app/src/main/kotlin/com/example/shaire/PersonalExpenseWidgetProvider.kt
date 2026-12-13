package com.example.shaire

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray

class PersonalExpenseWidgetProvider : HomeWidgetProvider() {

    private val tagViewIds = listOf(
        R.id.personal_tag_0,
        R.id.personal_tag_1,
        R.id.personal_tag_2,
    )

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val signedIn = widgetData.getBoolean("shaire_signed_in", false)
        val symbol = widgetData.getString("shaire_currency_symbol", "₹") ?: "₹"
        val monthTotal = widgetData.getString("shaire_personal_month_total", "${symbol}0.00")
            ?: "${symbol}0.00"
        val rawTags = widgetData.getString("shaire_quick_tags_json", "[]") ?: "[]"
        val parsedTags = runCatching { JSONArray(rawTags) }.getOrElse { JSONArray() }
        val tags = mutableListOf<String>()
        for (i in 0 until parsedTags.length()) {
            val t = parsedTags.optString(i).trim()
            if (t.isNotEmpty()) tags.add(t)
        }
        if (tags.isEmpty()) {
            tags.addAll(listOf("🍔 Food", "☕ Coffee", "🚕 Cab"))
        }

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_personal_expense)

            views.setTextViewText(
                R.id.personal_month_total,
                if (signedIn) monthTotal else "Sign in",
            )

            for (i in tagViewIds.indices) {
                val id = tagViewIds[i]
                if (i < tags.size) {
                    val tag = tags[i]
                    views.setViewVisibility(id, View.VISIBLE)
                    views.setTextViewText(id, tag)
                    val tagUri = Uri.Builder()
                        .scheme("shaire")
                        .authority("personal-expense")
                        .appendQueryParameter("tag", tag)
                        .build()
                    views.setOnClickPendingIntent(
                        id,
                        WidgetLaunchHelper.launchQuickPopupPendingIntent(
                            context,
                            (appWidgetId * 10) + 410 + i,
                            tagUri,
                        ),
                    )
                } else {
                    views.setViewVisibility(id, View.GONE)
                }
            }

            views.setOnClickPendingIntent(
                R.id.btn_add_personal,
                WidgetLaunchHelper.launchQuickPopupPendingIntent(
                    context,
                    400 + appWidgetId,
                    Uri.parse("shaire://personal-expense"),
                ),
            )

            views.setOnClickPendingIntent(
                R.id.btn_scan_personal,
                WidgetLaunchHelper.launchActivityPendingIntent(
                    context,
                    401 + appWidgetId,
                    Uri.parse("shaire://add-expense?personal=true&scan=true"),
                ),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
