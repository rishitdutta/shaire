package com.example.shaire

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetProvider

class AddExpenseWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val signedIn = widgetData.getBoolean("shaire_signed_in", false)
        val currencySymbol = widgetData.getString("shaire_currency_symbol", "₹") ?: "₹"
        val youGet = widgetData.getString("shaire_you_get", "${currencySymbol}0.00")
            ?: "${currencySymbol}0.00"
        val youOwe = widgetData.getString("shaire_you_owe", "${currencySymbol}0.00")
            ?: "${currencySymbol}0.00"
        val netSummary = widgetData.getString("shaire_net_summary", "All settled")
            ?: "All settled"
        val liveEventId = widgetData.getString("shaire_live_event_id", "") ?: ""
        val liveEventGroupId = widgetData.getString("shaire_live_event_group_id", "") ?: ""
        val liveEventLabel = widgetData.getString("shaire_live_event_label", "") ?: ""
        val liveEventCurrency = widgetData.getString("shaire_live_event_currency", "") ?: ""

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_add_expense)

            if (signedIn) {
                views.setViewVisibility(R.id.widget_balance_row, View.VISIBLE)
                views.setTextViewText(R.id.widget_you_get, youGet)
                views.setTextViewText(R.id.widget_you_owe, youOwe)
                views.setTextViewText(R.id.widget_net_summary, netSummary)
                val summaryColor = if (netSummary.startsWith("-")) {
                    ContextCompat.getColor(context, R.color.widget_negative)
                } else {
                    ContextCompat.getColor(context, R.color.widget_positive)
                }
                views.setTextColor(R.id.widget_net_summary, summaryColor)

                if (liveEventId.isNotEmpty() && liveEventGroupId.isNotEmpty() && liveEventLabel.isNotEmpty()) {
                    views.setViewVisibility(R.id.btn_live_event, View.VISIBLE)
                    views.setTextViewText(R.id.txt_live_event, "Live: $liveEventLabel")
                    val eventUri = Uri.Builder()
                        .scheme("shaire")
                        .authority("add-expense")
                        .appendQueryParameter("groupId", liveEventGroupId)
                        .appendQueryParameter("eventId", liveEventId)
                        .appendQueryParameter("eventName", liveEventLabel)
                        .apply {
                            if (liveEventCurrency.isNotEmpty()) {
                                appendQueryParameter("eventCurrency", liveEventCurrency)
                            }
                        }
                        .build()
                    views.setOnClickPendingIntent(
                        R.id.btn_live_event,
                        WidgetLaunchHelper.launchActivityPendingIntent(
                            context,
                            12,
                            eventUri,
                        ),
                    )
                } else {
                    views.setViewVisibility(R.id.btn_live_event, View.GONE)
                }
            } else {
                views.setViewVisibility(R.id.widget_balance_row, View.GONE)
                views.setViewVisibility(R.id.btn_live_event, View.GONE)
                views.setTextViewText(R.id.widget_net_summary, "Sign in")
                views.setTextColor(
                    R.id.widget_net_summary,
                    ContextCompat.getColor(context, R.color.widget_text_secondary),
                )
            }

            views.setOnClickPendingIntent(
                R.id.btn_add_expense,
                WidgetLaunchHelper.launchActivityPendingIntent(
                    context,
                    10,
                    Uri.parse("shaire://add-expense"),
                ),
            )
            views.setOnClickPendingIntent(
                R.id.btn_scan_receipt,
                WidgetLaunchHelper.launchActivityPendingIntent(
                    context,
                    11,
                    Uri.parse("shaire://add-expense?scan=true"),
                ),
            )

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
