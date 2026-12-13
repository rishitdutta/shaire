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
import org.json.JSONObject

class QuickAccessWidgetProvider : HomeWidgetProvider() {

    private data class FriendSlotIds(
        val containerId: Int,
        val avatarBgId: Int,
        val initialsId: Int,
        val nameId: Int,
        val balanceId: Int,
    )

    private val friendSlots = listOf(
        FriendSlotIds(
            R.id.qa_friend_0,
            R.id.qa_friend_0_avatar_bg,
            R.id.qa_friend_0_initials,
            R.id.qa_friend_0_name,
            R.id.qa_friend_0_balance,
        ),
        FriendSlotIds(
            R.id.qa_friend_1,
            R.id.qa_friend_1_avatar_bg,
            R.id.qa_friend_1_initials,
            R.id.qa_friend_1_name,
            R.id.qa_friend_1_balance,
        ),
    )

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val signedIn = widgetData.getBoolean("shaire_signed_in", false)
        val eventRaw = widgetData.getString("shaire_qa_event_json", "") ?: ""
        val groupRaw = widgetData.getString("shaire_qa_group_json", "") ?: ""
        val friendsRaw = widgetData.getString("shaire_qa_friends_json", "[]") ?: "[]"

        val eventJson = if (eventRaw.isNotEmpty()) runCatching { JSONObject(eventRaw) }.getOrNull() else null
        val groupJson = if (groupRaw.isNotEmpty()) runCatching { JSONObject(groupRaw) }.getOrNull() else null
        val friendsArr = runCatching { JSONArray(friendsRaw) }.getOrElse { JSONArray() }
        val isNight = (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) ==
            Configuration.UI_MODE_NIGHT_YES

        for (appWidgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick_access)

            views.setOnClickPendingIntent(
                R.id.qa_btn_personal,
                WidgetLaunchHelper.launchQuickPopupPendingIntent(
                    context,
                    300 + appWidgetId,
                    Uri.parse("shaire://personal-expense"),
                ),
            )

            if (!signedIn) {
                views.setViewVisibility(R.id.qa_empty_state, View.VISIBLE)
                views.setViewVisibility(R.id.qa_content_row, View.GONE)
                views.setOnClickPendingIntent(
                    R.id.qa_empty_state,
                    WidgetLaunchHelper.launchActivityPendingIntent(
                        context,
                        301,
                        Uri.parse("shaire://add-expense"),
                    ),
                )
            } else {
                views.setViewVisibility(R.id.qa_empty_state, View.GONE)
                views.setViewVisibility(R.id.qa_content_row, View.VISIBLE)

                // 1. Event card
                if (eventJson != null) {
                    val eid = eventJson.optInt("id", 0)
                    val gid = eventJson.optInt("groupId", 0)
                    val emoji = eventJson.optString("emoji", "").ifEmpty { "📅" }
                    val badge = eventJson.optString("badge", "LIVE")
                    val name = eventJson.optString("name", "Event")
                    val sub = eventJson.optString("subtitle", "")

                    views.setTextViewText(R.id.qa_event_icon, emoji)
                    views.setTextViewText(R.id.qa_event_badge, badge)
                    views.setViewVisibility(R.id.qa_event_badge, View.VISIBLE)
                    views.setTextViewText(R.id.qa_event_name, name)
                    views.setTextViewText(R.id.qa_event_sub, sub)

                    if (eid > 0 && gid > 0) {
                        views.setOnClickPendingIntent(
                            R.id.qa_event_card,
                            WidgetLaunchHelper.launchActivityPendingIntent(
                                context,
                                (appWidgetId * 10) + 310,
                                Uri.parse("shaire://group/$gid/event/$eid"),
                            ),
                        )
                    }
                } else {
                    views.setTextViewText(R.id.qa_event_icon, "📅")
                    views.setViewVisibility(R.id.qa_event_badge, View.GONE)
                    views.setTextViewText(R.id.qa_event_name, "No event")
                    views.setTextViewText(R.id.qa_event_sub, "Tap to add")
                    views.setOnClickPendingIntent(
                        R.id.qa_event_card,
                        WidgetLaunchHelper.launchActivityPendingIntent(
                            context,
                            (appWidgetId * 10) + 310,
                            Uri.parse("shaire://add-expense"),
                        ),
                    )
                }

                // 2. Group card
                if (groupJson != null && groupJson.optInt("id", 0) > 0) {
                    val gid = groupJson.optInt("id", 0)
                    val name = groupJson.optString("name", "Group")
                    val count = groupJson.optInt("memberCount", 0)
                    views.setTextViewText(R.id.qa_group_name, name)
                    views.setTextViewText(R.id.qa_group_sub, "$count members")
                    views.setOnClickPendingIntent(
                        R.id.qa_group_card,
                        WidgetLaunchHelper.launchActivityPendingIntent(
                            context,
                            (appWidgetId * 10) + 311,
                            Uri.parse("shaire://group/$gid"),
                        ),
                    )
                } else {
                    views.setTextViewText(R.id.qa_group_name, "No group")
                    views.setTextViewText(R.id.qa_group_sub, "Tap to open")
                    views.setOnClickPendingIntent(
                        R.id.qa_group_card,
                        WidgetLaunchHelper.launchActivityPendingIntent(
                            context,
                            (appWidgetId * 10) + 311,
                            Uri.parse("shaire://add-expense"),
                        ),
                    )
                }

                // 3. Top 2 Friends (tap opens instant QuickExpensePopupActivity!)
                for (i in friendSlots.indices) {
                    val slot = friendSlots[i]
                    val f = friendsArr.optJSONObject(i)
                    if (f == null) {
                        views.setViewVisibility(slot.containerId, View.INVISIBLE)
                        continue
                    }
                    views.setViewVisibility(slot.containerId, View.VISIBLE)
                    val id = f.optString("id")
                    val name = f.optString("name", "Friend")
                    val firstName = f.optString("firstName", name)
                    val initials = f.optString("initials", "?")
                    val isCustom = f.optBoolean("isCustom", false)
                    val linkedUserId = f.optString("linkedUserId", "")
                    val formattedBalance = f.optString("formattedBalance", "Settled")
                    val direction = f.optString("balanceDirection", "zero")

                    val defaultBg = ContextCompat.getColor(context, R.color.widget_avatar_bg)
                    val defaultFg = ContextCompat.getColor(context, R.color.widget_on_primary)
                    val bgColor = if (isNight) {
                        f.optInt("avatarBgDark", defaultBg)
                    } else {
                        f.optInt("avatarBgLight", defaultBg)
                    }
                    val fgColor = if (isNight) {
                        f.optInt("avatarFgDark", defaultFg)
                    } else {
                        f.optInt("avatarFgLight", defaultFg)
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
                            (appWidgetId * 10) + 320 + i,
                            uri,
                        ),
                    )
                }
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
