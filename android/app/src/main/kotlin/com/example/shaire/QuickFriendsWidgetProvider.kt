package com.example.shaire

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import androidx.core.content.ContextCompat
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONArray

class QuickFriendsWidgetProvider : HomeWidgetProvider() {

    private data class SlotIds(
        val containerId: Int,
        val avatarBgId: Int,
        val initialsId: Int,
        val nameId: Int,
        val balanceId: Int,
    )

    private val slots = listOf(
        SlotIds(R.id.slot_0, R.id.slot_0_avatar_bg, R.id.slot_0_initials, R.id.slot_0_name, R.id.slot_0_balance),
        SlotIds(R.id.slot_1, R.id.slot_1_avatar_bg, R.id.slot_1_initials, R.id.slot_1_name, R.id.slot_1_balance),
        SlotIds(R.id.slot_2, R.id.slot_2_avatar_bg, R.id.slot_2_initials, R.id.slot_2_name, R.id.slot_2_balance),
        SlotIds(R.id.slot_3, R.id.slot_3_avatar_bg, R.id.slot_3_initials, R.id.slot_3_name, R.id.slot_3_balance),
    )

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val signedIn = widgetData.getBoolean("shaire_signed_in", false)
        val rawJson = widgetData.getString("shaire_pinned_friends_json", "[]") ?: "[]"
        val friends = runCatching { JSONArray(rawJson) }.getOrElse { JSONArray() }
        val isNight = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick_friends)

            views.setOnClickPendingIntent(
                R.id.btn_configure_friends,
                WidgetLaunchHelper.launchActivityPendingIntent(
                    context,
                    200,
                    Uri.parse("shaire://configure-widgets"),
                ),
            )

            if (!signedIn || friends.length() == 0) {
                views.setViewVisibility(R.id.widget_empty_state, View.VISIBLE)
                views.setViewVisibility(R.id.widget_friends_grid, View.GONE)
                views.setTextViewText(
                    R.id.widget_empty_state,
                    if (!signedIn) {
                        "Sign in to Shaire to add quick friend expenses"
                    } else {
                        "Tap to select friends for quick expenses"
                    },
                )
                views.setOnClickPendingIntent(
                    R.id.widget_empty_state,
                    WidgetLaunchHelper.launchActivityPendingIntent(
                        context,
                        201,
                        Uri.parse("shaire://configure-widgets"),
                    ),
                )
            } else {
                views.setViewVisibility(R.id.widget_empty_state, View.GONE)
                views.setViewVisibility(R.id.widget_friends_grid, View.VISIBLE)
                views.setViewVisibility(
                    R.id.row_1,
                    if (friends.length() > 2) View.VISIBLE else View.GONE,
                )

                for (index in slots.indices) {
                    val slot = slots[index]
                    if (index >= friends.length()) {
                        views.setViewVisibility(slot.containerId, View.INVISIBLE)
                        continue
                    }

                    val item = friends.optJSONObject(index)
                    if (item == null) {
                        views.setViewVisibility(slot.containerId, View.INVISIBLE)
                        continue
                    }

                    views.setViewVisibility(slot.containerId, View.VISIBLE)
                    val id = item.optString("id")
                    val name = item.optString("name", "Friend")
                    val firstName = item.optString("firstName", name)
                    val initials = item.optString("initials", "?")
                    val isCustom = item.optBoolean("isCustom", false)
                    val linkedUserId = item.optString("linkedUserId", "")
                    val formattedBalance = item.optString("formattedBalance", "Settled")
                    val direction = item.optString("balanceDirection", "zero")

                    val defaultBg = ContextCompat.getColor(context, R.color.widget_avatar_bg)
                    val defaultFg = ContextCompat.getColor(context, R.color.widget_on_primary)
                    val bgColor = if (isNight) {
                        item.optInt("avatarBgDark", defaultBg)
                    } else {
                        item.optInt("avatarBgLight", defaultBg)
                    }
                    val fgColor = if (isNight) {
                        item.optInt("avatarFgDark", defaultFg)
                    } else {
                        item.optInt("avatarFgLight", defaultFg)
                    }

                    views.setTextViewText(slot.initialsId, initials)
                    views.setTextColor(slot.initialsId, fgColor)
                    views.setInt(slot.avatarBgId, "setColorFilter", bgColor)
                    views.setTextViewText(slot.nameId, firstName)
                    views.setTextViewText(slot.balanceId, formattedBalance)

                    val balColor = when (direction) {
                        "positive" -> ContextCompat.getColor(context, R.color.widget_positive)
                        "negative" -> ContextCompat.getColor(context, R.color.widget_negative)
                        else -> ContextCompat.getColor(context, R.color.widget_text_secondary)
                    }
                    views.setTextColor(slot.balanceId, balColor)

                    val uri = Uri.Builder()
                        .scheme("shaire")
                        .authority("quick-expense")
                        .appendQueryParameter("friendId", id)
                        .appendQueryParameter("name", name)
                        .appendQueryParameter("isCustom", isCustom.toString())
                        .appendQueryParameter("bgColor", bgColor.toString())
                        .appendQueryParameter("fgColor", fgColor.toString())
                        .apply {
                            if (linkedUserId.isNotEmpty()) {
                                appendQueryParameter("linkedUserId", linkedUserId)
                            }
                        }
                        .build()

                    views.setOnClickPendingIntent(
                        slot.containerId,
                        WidgetLaunchHelper.launchQuickPopupPendingIntent(
                            context,
                            (appWidgetId * 10) + index + 100,
                            uri,
                        ),
                    )
                }
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
