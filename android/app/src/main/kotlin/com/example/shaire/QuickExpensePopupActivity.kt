package com.example.shaire

import android.app.Activity
import android.app.AlertDialog
import android.app.DatePickerDialog
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.Editable
import android.text.TextWatcher
import android.view.View
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.Button
import android.widget.EditText
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.roundToLong

/**
 * Lightweight translucent bottom-sheet popup launched directly from Android
 * home screen widgets so quick friend or personal expenses submit in <100 ms
 * without launching or foregrounding the full Flutter app.
 */
class QuickExpensePopupActivity : Activity() {

    private data class CategoryItem(val id: Int, val label: String)

    private val categories = listOf(
        CategoryItem(1, "Food & Drinks"),
        CategoryItem(2, "Transportation"),
        CategoryItem(3, "Entertainment"),
        CategoryItem(4, "Shopping"),
        CategoryItem(5, "Utilities"),
        CategoryItem(6, "Rent"),
        CategoryItem(7, "Other"),
    )

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var isPersonal = false
    private var friendId = ""
    private var friendName = "Friend"
    private var friendFirstName = "Friend"
    private var isCustom = false
    private var linkedUserId = ""
    private var paidByYou = true
    private var splitEqually = false
    private var selectedCategory = categories.last()
    private var categoryManual = false
    private var selectedDate: Calendar = Calendar.getInstance()
    private var currencyCode = "INR"
    private var currencySymbol = "₹"
    private var isSubmitting = false

    private lateinit var avatarBg: ImageView
    private lateinit var avatarInitials: TextView
    private lateinit var titleView: TextView
    private lateinit var subtitleView: TextView
    private lateinit var signedOutContainer: View
    private lateinit var formContainer: View
    private lateinit var friendControls: View
    private lateinit var paidYouBtn: TextView
    private lateinit var paidFriendBtn: TextView
    private lateinit var splitFullBtn: TextView
    private lateinit var splitHalfBtn: TextView
    private lateinit var amountInput: EditText
    private lateinit var impactPreview: TextView
    private lateinit var descInput: EditText
    private lateinit var tagsContainer: LinearLayout
    private lateinit var dateChip: TextView
    private lateinit var categoryChip: TextView
    private lateinit var errorText: TextView
    private lateinit var submitBtn: Button
    private lateinit var progress: ProgressBar

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_quick_expense_popup)

        bindViews()
        applyIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        applyIntent(intent)
    }

    override fun onDestroy() {
        executor.shutdownNow()
        super.onDestroy()
    }

    private fun bindViews() {
        findViewById<View>(R.id.popup_backdrop).setOnClickListener { finish() }
        findViewById<View>(R.id.popup_sheet).setOnClickListener { /* consume */ }

        avatarBg = findViewById(R.id.popup_avatar_bg)
        avatarInitials = findViewById(R.id.popup_avatar_initials)
        titleView = findViewById(R.id.popup_title)
        subtitleView = findViewById(R.id.popup_subtitle)
        signedOutContainer = findViewById(R.id.popup_signed_out_container)
        formContainer = findViewById(R.id.popup_form_container)
        friendControls = findViewById(R.id.popup_friend_controls)
        paidYouBtn = findViewById(R.id.popup_paid_you)
        paidFriendBtn = findViewById(R.id.popup_paid_friend)
        splitFullBtn = findViewById(R.id.popup_split_full)
        splitHalfBtn = findViewById(R.id.popup_split_half)
        amountInput = findViewById(R.id.popup_amount_input)
        impactPreview = findViewById(R.id.popup_impact_preview)
        descInput = findViewById(R.id.popup_desc_input)
        tagsContainer = findViewById(R.id.popup_tags_container)
        dateChip = findViewById(R.id.popup_date_chip)
        categoryChip = findViewById(R.id.popup_category_chip)
        errorText = findViewById(R.id.popup_error_text)
        submitBtn = findViewById(R.id.popup_submit_btn)
        progress = findViewById(R.id.popup_progress)

        findViewById<View>(R.id.popup_open_full).setOnClickListener { openFullAppForm() }
        findViewById<View>(R.id.popup_sign_in_btn).setOnClickListener { openMainApp() }

        paidYouBtn.setOnClickListener {
            paidByYou = true
            updateToggleStyles()
            updateImpactPreview()
        }
        paidFriendBtn.setOnClickListener {
            paidByYou = false
            updateToggleStyles()
            updateImpactPreview()
        }
        splitFullBtn.setOnClickListener {
            splitEqually = false
            updateToggleStyles()
            updateImpactPreview()
        }
        splitHalfBtn.setOnClickListener {
            splitEqually = true
            updateToggleStyles()
            updateImpactPreview()
        }

        findViewById<View>(R.id.popup_calc_plus).setOnClickListener { appendOp("+") }
        findViewById<View>(R.id.popup_calc_minus).setOnClickListener { appendOp("-") }
        findViewById<View>(R.id.popup_calc_mul).setOnClickListener { appendOp("*") }
        findViewById<View>(R.id.popup_calc_div).setOnClickListener { appendOp("/") }
        findViewById<View>(R.id.popup_calc_eq).setOnClickListener { resolveAmountExpression() }

        amountInput.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                errorText.visibility = View.GONE
                updateImpactPreview()
            }
        })

        descInput.addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence?, start: Int, count: Int, after: Int) {}
            override fun onTextChanged(s: CharSequence?, start: Int, before: Int, count: Int) {}
            override fun afterTextChanged(s: Editable?) {
                if (!categoryManual) {
                    selectedCategory = guessCategory(s?.toString() ?: "")
                    categoryChip.text = selectedCategory.label
                }
            }
        })

        descInput.setOnEditorActionListener { _, actionId, _ ->
            if (actionId == EditorInfo.IME_ACTION_DONE) {
                submit()
                true
            } else {
                false
            }
        }

        dateChip.setOnClickListener { pickDate() }
        categoryChip.setOnClickListener { pickCategory() }
        submitBtn.setOnClickListener { submit() }
    }

    private fun applyIntent(intent: Intent?) {
        val prefs = getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        val signedIn = prefs.getBoolean("shaire_signed_in", false)
        val accessToken = prefs.getString("shaire_access_token", "") ?: ""
        currencyCode = prefs.getString("shaire_currency_code", "INR") ?: "INR"
        currencySymbol = prefs.getString("shaire_currency_symbol", "₹") ?: "₹"
        findViewById<TextView>(R.id.popup_currency_symbol).text = currencySymbol

        if (!signedIn || accessToken.isEmpty()) {
            signedOutContainer.visibility = View.VISIBLE
            formContainer.visibility = View.GONE
            avatarInitials.text = "S"
            titleView.text = "Shaire"
            subtitleView.text = "Sign in required"
            return
        }

        signedOutContainer.visibility = View.GONE
        formContainer.visibility = View.VISIBLE

        val uri = intent?.data
        val host = uri?.host ?: ""
        isPersonal = host == "personal-expense"

        val initialTag = uri?.getQueryParameter("tag")?.trim() ?: ""
        if (initialTag.isNotEmpty()) {
            descInput.setText(initialTag)
            selectedCategory = guessCategory(initialTag)
            categoryManual = false
        } else {
            descInput.setText("")
            selectedCategory = categories.last()
            categoryManual = false
        }

        if (isPersonal) {
            friendControls.visibility = View.GONE
            impactPreview.visibility = View.GONE
            titleView.text = "Personal Expense"
            subtitleView.text = "Just you · tracked in spending"
            avatarInitials.text = "ME"
            avatarBg.setColorFilter(ContextCompat.getColor(this, R.color.widget_primary))
            avatarInitials.setTextColor(ContextCompat.getColor(this, R.color.widget_on_primary))
            submitBtn.text = "Add Personal Expense"
        } else {
            friendControls.visibility = View.VISIBLE
            friendId = uri?.getQueryParameter("friendId") ?: ""
            friendName = uri?.getQueryParameter("name") ?: "Friend"
            friendFirstName = friendName.trim().split(Regex("\\s+")).firstOrNull()?.ifEmpty { "Friend" } ?: "Friend"
            isCustom = uri?.getQueryParameter("isCustom") == "true"
            linkedUserId = uri?.getQueryParameter("linkedUserId") ?: ""

            val bgColor = uri?.getQueryParameter("bgColor")?.toIntOrNull()
                ?: ContextCompat.getColor(this, R.color.widget_avatar_bg)
            val fgColor = uri?.getQueryParameter("fgColor")?.toIntOrNull()
                ?: ContextCompat.getColor(this, R.color.widget_on_primary)

            avatarBg.setColorFilter(bgColor)
            avatarInitials.setTextColor(fgColor)
            avatarInitials.text = initials(friendName)
            titleView.text = friendName
            subtitleView.text = "Quick expense"
            paidFriendBtn.text = friendFirstName
            submitBtn.text = "Add Expense"
        }

        selectedDate = Calendar.getInstance()
        updateDateChip()
        categoryChip.text = selectedCategory.label
        updateToggleStyles()
        populateTags(prefs)

        amountInput.requestFocus()
        mainHandler.postDelayed({
            val imm = getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
            imm?.showSoftInput(amountInput, InputMethodManager.SHOW_IMPLICIT)
        }, 80)
    }

    private fun populateTags(prefs: android.content.SharedPreferences) {
        tagsContainer.removeAllViews()
        val raw = prefs.getString("shaire_quick_tags_json", "[]") ?: "[]"
        val arr = runCatching { JSONArray(raw) }.getOrElse { JSONArray() }
        val tags = mutableListOf<String>()
        for (i in 0 until arr.length()) {
            val t = arr.optString(i).trim()
            if (t.isNotEmpty()) tags.add(t)
        }
        if (tags.isEmpty()) {
            tags.addAll(listOf("🍔 Food", "☕ Coffee", "🚕 Cab"))
        }
        val density = resources.displayMetrics.density
        val padH = (12 * density).toInt()
        val padV = (6 * density).toInt()
        val marginEnd = (8 * density).toInt()

        for (tag in tags) {
            val chip = TextView(this).apply {
                text = tag
                textSize = 12f
                setTextColor(ContextCompat.getColor(context, R.color.widget_text_primary))
                setBackgroundResource(R.drawable.widget_pill_secondary)
                setPadding(padH, padV, padH, padV)
                layoutParams = LinearLayout.LayoutParams(
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                    LinearLayout.LayoutParams.WRAP_CONTENT,
                ).apply { setMargins(0, 0, marginEnd, 0) }
                setOnClickListener {
                    descInput.setText(tag)
                    descInput.setSelection(tag.length)
                    if (!categoryManual) {
                        selectedCategory = guessCategory(tag)
                        categoryChip.text = selectedCategory.label
                    }
                }
            }
            tagsContainer.addView(chip)
        }
    }

    private fun updateToggleStyles() {
        val activeBg = R.drawable.widget_pill_primary
        val inactiveBg = R.drawable.widget_pill_secondary
        val activeText = ContextCompat.getColor(this, R.color.widget_on_primary)
        val inactiveText = ContextCompat.getColor(this, R.color.widget_text_primary)

        paidYouBtn.setBackgroundResource(if (paidByYou) activeBg else inactiveBg)
        paidYouBtn.setTextColor(if (paidByYou) activeText else inactiveText)
        paidFriendBtn.setBackgroundResource(if (!paidByYou) activeBg else inactiveBg)
        paidFriendBtn.setTextColor(if (!paidByYou) activeText else inactiveText)

        splitFullBtn.setBackgroundResource(if (!splitEqually) activeBg else inactiveBg)
        splitFullBtn.setTextColor(if (!splitEqually) activeText else inactiveText)
        splitHalfBtn.setBackgroundResource(if (splitEqually) activeBg else inactiveBg)
        splitHalfBtn.setTextColor(if (splitEqually) activeText else inactiveText)
    }

    private fun updateImpactPreview() {
        if (isPersonal) {
            impactPreview.visibility = View.GONE
            return
        }
        val amount = evaluateAmount(amountInput.text.toString()) ?: 0.0
        if (amount <= 0.0) {
            impactPreview.visibility = View.GONE
            return
        }
        val net = if (splitEqually) amount / 2.0 else amount
        impactPreview.visibility = View.VISIBLE
        if (paidByYou) {
            impactPreview.text = "$friendFirstName will owe you $currencySymbol${String.format(Locale.US, "%.2f", net)}"
            impactPreview.setTextColor(ContextCompat.getColor(this, R.color.widget_positive))
        } else {
            impactPreview.text = "You will owe $friendFirstName $currencySymbol${String.format(Locale.US, "%.2f", net)}"
            impactPreview.setTextColor(ContextCompat.getColor(this, R.color.widget_negative))
        }
    }

    private fun appendOp(op: String) {
        val cur = amountInput.text.toString()
        if (cur.isEmpty()) return
        val last = cur.last()
        val updated = if (last in charArrayOf('+', '-', '*', '/')) {
            cur.dropLast(1) + op
        } else {
            cur + op
        }
        amountInput.setText(updated)
        amountInput.setSelection(updated.length)
    }

    private fun resolveAmountExpression() {
        val evaluated = evaluateAmount(amountInput.text.toString()) ?: return
        val formatted = String.format(Locale.US, "%.2f", evaluated)
        amountInput.setText(formatted)
        amountInput.setSelection(formatted.length)
    }

    private fun pickDate() {
        DatePickerDialog(
            this,
            { _, year, month, day ->
                selectedDate.set(year, month, day)
                updateDateChip()
            },
            selectedDate.get(Calendar.YEAR),
            selectedDate.get(Calendar.MONTH),
            selectedDate.get(Calendar.DAY_OF_MONTH),
        ).apply {
            datePicker.maxDate = System.currentTimeMillis()
        }.show()
    }

    private fun updateDateChip() {
        val now = Calendar.getInstance()
        val isToday = now.get(Calendar.YEAR) == selectedDate.get(Calendar.YEAR) &&
            now.get(Calendar.DAY_OF_YEAR) == selectedDate.get(Calendar.DAY_OF_YEAR)
        val yesterday = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, -1) }
        val isYesterday = yesterday.get(Calendar.YEAR) == selectedDate.get(Calendar.YEAR) &&
            yesterday.get(Calendar.DAY_OF_YEAR) == selectedDate.get(Calendar.DAY_OF_YEAR)

        dateChip.text = when {
            isToday -> "Today"
            isYesterday -> "Yesterday"
            else -> SimpleDateFormat("MMM d", Locale.getDefault()).format(selectedDate.time)
        }
    }

    private fun pickCategory() {
        val labels = categories.map { it.label }.toTypedArray()
        val checked = categories.indexOfFirst { it.id == selectedCategory.id }.coerceAtLeast(0)
        AlertDialog.Builder(this)
            .setTitle("Category")
            .setSingleChoiceItems(labels, checked) { dialog, which ->
                selectedCategory = categories[which]
                categoryManual = true
                categoryChip.text = selectedCategory.label
                dialog.dismiss()
            }
            .show()
    }

    private fun openFullAppForm() {
        val targetUri = if (isPersonal) {
            Uri.parse("shaire://add-expense?personal=true")
        } else {
            Uri.parse("shaire://add-expense")
        }
        startActivity(
            Intent(this, MainActivity::class.java).apply {
                data = targetUri
                action = Intent.ACTION_VIEW
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
        )
        finish()
    }

    private fun openMainApp() {
        startActivity(
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            },
        )
        finish()
    }

    private fun submit() {
        if (isSubmitting) return
        val amount = evaluateAmount(amountInput.text.toString()) ?: 0.0
        if (amount <= 0.0) {
            errorText.text = "Enter an amount greater than 0"
            errorText.visibility = View.VISIBLE
            return
        }

        val totalCents = (amount * 100.0).roundToLong()
        if (totalCents <= 0L) {
            errorText.text = "Enter an amount greater than 0"
            errorText.visibility = View.VISIBLE
            return
        }
        val roundedTotal = totalCents / 100.0

        val prefs = getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        val supabaseUrl = prefs.getString("shaire_supabase_url", "") ?: ""
        val anonKey = prefs.getString("shaire_supabase_anon_key", "") ?: ""
        val userId = prefs.getString("shaire_user_id", "") ?: ""
        val userName = prefs.getString("shaire_user_name", "You") ?: "You"
        val accessToken = prefs.getString("shaire_access_token", "") ?: ""
        val refreshToken = prefs.getString("shaire_refresh_token", "") ?: ""
        val expiresAt = prefs.getInt("shaire_expires_at", 0)

        if (supabaseUrl.isEmpty() || anonKey.isEmpty() || userId.isEmpty() || accessToken.isEmpty()) {
            openMainApp()
            return
        }

        val rawDesc = descInput.text.toString().trim()
        val description = if (rawDesc.isNotEmpty()) {
            rawDesc
        } else if (isPersonal) {
            "Personal expense"
        } else {
            "Expense"
        }
        val isoDate = toIsoUtc(selectedDate.time)
        val clientId = UUID.randomUUID().toString()

        val expensePayload = JSONObject().apply {
            put("description", description)
            put("total_amount", roundedTotal)
            put("currency", currencyCode)
            put("date", isoDate)
            put("split_type", if (!isPersonal && splitEqually) "equal" else "exact")
            put("kind", "expense")
            put("category_id", selectedCategory.id)
        }

        setLoading(true)

        executor.execute {
            try {
                val activeToken = ensureFreshToken(
                    prefs,
                    supabaseUrl,
                    anonKey,
                    accessToken,
                    refreshToken,
                    expiresAt,
                )

                val participants = if (isPersonal) {
                    JSONArray().apply {
                        put(JSONObject().apply {
                            put("user_id", userId)
                            put("share_amount", roundedTotal)
                            put("paid_amount", roundedTotal)
                            put("settled", true)
                        })
                    }
                } else {
                    val yourShareCents: Long
                    val friendShareCents: Long
                    if (splitEqually) {
                        val base = totalCents / 2
                        val rem = totalCents % 2
                        yourShareCents = base + rem
                        friendShareCents = base
                    } else {
                        yourShareCents = if (paidByYou) 0L else totalCents
                        friendShareCents = if (paidByYou) totalCents else 0L
                    }
                    val targetUserId = if (isCustom && linkedUserId.isNotEmpty()) linkedUserId else friendId
                    val isUnlinkedCustom = isCustom && linkedUserId.isEmpty()
                    val friendRefKey = if (isUnlinkedCustom) {
                        resolveCustomFriendRefKey(supabaseUrl, anonKey, activeToken, friendId, friendName)
                    } else {
                        "user_id"
                    }
                    val friendRefVal = if (isUnlinkedCustom) friendId else targetUserId

                    JSONArray().apply {
                        put(JSONObject().apply {
                            put("user_id", userId)
                            put("share_amount", yourShareCents / 100.0)
                            put("paid_amount", if (paidByYou) roundedTotal else 0.0)
                            put("settled", false)
                        })
                        put(JSONObject().apply {
                            put(friendRefKey, friendRefVal)
                            put("share_amount", friendShareCents / 100.0)
                            put("paid_amount", if (paidByYou) 0.0 else roundedTotal)
                            put("settled", false)
                        })
                    }
                }

                val rpcBody = JSONObject().apply {
                    put("p_expense", expensePayload)
                    put("p_participants", participants)
                    put("p_expense_id", JSONObject.NULL)
                    put("p_client_id", clientId)
                }

                val (code, responseText) = postJson(
                    urlStr = "$supabaseUrl/rest/v1/rpc/save_expense_with_participants",
                    anonKey = anonKey,
                    bearerToken = activeToken,
                    body = rpcBody.toString(),
                )

                if (code in 200..299) {
                    val expenseId = responseText.trim().toLongOrNull() ?: 0L
                    if (!isPersonal && !(isCustom && linkedUserId.isEmpty()) && expenseId > 0L) {
                        val targetUid = if (isCustom && linkedUserId.isNotEmpty()) linkedUserId else friendId
                        sendFriendNotification(
                            supabaseUrl = supabaseUrl,
                            anonKey = anonKey,
                            token = activeToken,
                            targetUid = targetUid,
                            actorName = userName,
                            description = description,
                            total = roundedTotal,
                            expenseId = expenseId,
                        )
                    }
                    prefs.edit().putBoolean("shaire_needs_app_refresh", true).apply()
                    refreshAllWidgets()

                    mainHandler.post {
                        Toast.makeText(
                            this,
                            if (isPersonal) {
                                "Personal expense saved ($currencySymbol${String.format(Locale.US, "%.2f", roundedTotal)})"
                            } else {
                                "Saved with $friendFirstName ($currencySymbol${String.format(Locale.US, "%.2f", roundedTotal)})"
                            },
                            Toast.LENGTH_SHORT,
                        ).show()
                        finish()
                    }
                } else {
                    mainHandler.post {
                        setLoading(false)
                        errorText.text = "Could not save ($code). Try opening full app."
                        errorText.visibility = View.VISIBLE
                    }
                }
            } catch (io: IOException) {
                // Offline: queue into shared native queue so OfflineQueueService replays it.
                val fallbackParticipants = if (isPersonal) {
                    JSONArray().apply {
                        put(JSONObject().apply {
                            put("user_id", userId)
                            put("share_amount", roundedTotal)
                            put("paid_amount", roundedTotal)
                            put("settled", true)
                        })
                    }
                } else {
                    val yourShareCents = if (splitEqually) (totalCents / 2 + totalCents % 2) else (if (paidByYou) 0L else totalCents)
                    val friendShareCents = totalCents - yourShareCents
                    val targetUserId = if (isCustom && linkedUserId.isNotEmpty()) linkedUserId else friendId
                    val isUnlinkedCustom = isCustom && linkedUserId.isEmpty()
                    JSONArray().apply {
                        put(JSONObject().apply {
                            put("user_id", userId)
                            put("share_amount", yourShareCents / 100.0)
                            put("paid_amount", if (paidByYou) roundedTotal else 0.0)
                            put("settled", false)
                        })
                        put(JSONObject().apply {
                            put(if (isUnlinkedCustom) "custom_friend_id" else "user_id", if (isUnlinkedCustom) friendId else targetUserId)
                            put("share_amount", friendShareCents / 100.0)
                            put("paid_amount", if (paidByYou) 0.0 else roundedTotal)
                            put("settled", false)
                        })
                    }
                }
                enqueueOfflineMutation(
                    prefs = prefs,
                    userId = userId,
                    clientId = clientId,
                    expense = expensePayload,
                    participants = fallbackParticipants,
                )
                mainHandler.post {
                    Toast.makeText(
                        this,
                        "Saved offline — will sync when online",
                        Toast.LENGTH_SHORT,
                    ).show()
                    finish()
                }
            } catch (e: Exception) {
                mainHandler.post {
                    setLoading(false)
                    errorText.text = "Error: ${e.message ?: "Could not save"}"
                    errorText.visibility = View.VISIBLE
                }
            }
        }
    }

    private fun setLoading(loading: Boolean) {
        isSubmitting = loading
        submitBtn.isEnabled = !loading
        submitBtn.alpha = if (loading) 0.4f else 1f
        progress.visibility = if (loading) View.VISIBLE else View.GONE
    }

    private fun ensureFreshToken(
        prefs: android.content.SharedPreferences,
        supabaseUrl: String,
        anonKey: String,
        currentToken: String,
        refreshToken: String,
        expiresAtSeconds: Int,
    ): String {
        val nowSec = System.currentTimeMillis() / 1000L
        if (expiresAtSeconds > 0 && nowSec < expiresAtSeconds - 60) {
            return currentToken
        }
        if (refreshToken.isEmpty()) return currentToken
        val body = JSONObject().apply { put("refresh_token", refreshToken) }.toString()
        val (code, resp) = postJson(
            urlStr = "$supabaseUrl/auth/v1/token?grant_type=refresh_token",
            anonKey = anonKey,
            bearerToken = anonKey,
            body = body,
        )
        if (code in 200..299) {
            val json = runCatching { JSONObject(resp) }.getOrNull()
            val newAccess = json?.optString("access_token", "") ?: ""
            val newRefresh = json?.optString("refresh_token", "") ?: ""
            val newExp = json?.optInt("expires_at", 0) ?: 0
            if (newAccess.isNotEmpty()) {
                prefs.edit()
                    .putString("shaire_access_token", newAccess)
                    .apply {
                        if (newRefresh.isNotEmpty()) putString("shaire_refresh_token", newRefresh)
                        if (newExp > 0) putInt("shaire_expires_at", newExp)
                    }
                    .apply()
                return newAccess
            }
        }
        return currentToken
    }

    private fun resolveCustomFriendRefKey(
        supabaseUrl: String,
        anonKey: String,
        token: String,
        customId: String,
        name: String,
    ): String {
        return try {
            val conn = (URL("$supabaseUrl/rest/v1/profiles?id=eq.$customId&select=id").openConnection() as HttpURLConnection).apply {
                requestMethod = "GET"
                connectTimeout = 5000
                readTimeout = 5000
                setRequestProperty("apikey", anonKey)
                setRequestProperty("Authorization", "Bearer $token")
            }
            val code = conn.responseCode
            val text = if (code in 200..299) conn.inputStream.bufferedReader().readText() else "[]"
            conn.disconnect()
            val arr = runCatching { JSONArray(text) }.getOrElse { JSONArray() }
            if (arr.length() > 0) return "user_id"

            val safeName = name.replace(" ", "").lowercase(Locale.US)
            val prefix = customId.replace("-", "").take(4)
            val shadow = JSONObject().apply {
                put("id", customId)
                put("username", "custom_${safeName}_$prefix")
                put("full_name", name)
                put("updated_at", toIsoUtc(Date()))
                put("currency", "INR")
            }
            val (postCode, _) = postJson(
                urlStr = "$supabaseUrl/rest/v1/profiles",
                anonKey = anonKey,
                bearerToken = token,
                body = shadow.toString(),
            )
            if (postCode in 200..299) "user_id" else "custom_friend_id"
        } catch (_: Exception) {
            "custom_friend_id"
        }
    }

    private fun sendFriendNotification(
        supabaseUrl: String,
        anonKey: String,
        token: String,
        targetUid: String,
        actorName: String,
        description: String,
        total: Double,
        expenseId: Long,
    ) {
        runCatching {
            val formatted = "$currencySymbol${String.format(Locale.US, "%.2f", total)}"
            val share = if (splitEqually) total / 2.0 else total
            val formattedShare = "$currencySymbol${String.format(Locale.US, "%.2f", share)}"
            val content = if (splitEqually) {
                if (paidByYou) {
                    "$actorName paid $formatted for \"$description\" (split 50/50 — your share: $formattedShare)"
                } else {
                    "$actorName recorded $formatted paid by you for \"$description\" (split 50/50)"
                }
            } else {
                if (paidByYou) {
                    "$actorName paid $formatted for \"$description\" (you owe $formatted)"
                } else {
                    "$actorName recorded that you paid $formatted for \"$description\""
                }
            }
            val notif = JSONObject().apply {
                put("user_id", targetUid)
                put("type", "expense_added")
                put("content", content)
                put("related_entity_id", expenseId)
                put("related_entity_type", "expense")
                put("is_read", false)
            }
            postJson(
                urlStr = "$supabaseUrl/rest/v1/notifications",
                anonKey = anonKey,
                bearerToken = token,
                body = notif.toString(),
            )
        }
    }

    private fun postJson(
        urlStr: String,
        anonKey: String,
        bearerToken: String,
        body: String,
    ): Pair<Int, String> {
        val conn = (URL(urlStr).openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            doOutput = true
            connectTimeout = 8000
            readTimeout = 8000
            setRequestProperty("Content-Type", "application/json")
            setRequestProperty("apikey", anonKey)
            setRequestProperty("Authorization", "Bearer $bearerToken")
        }
        conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
        val code = conn.responseCode
        val stream = if (code in 200..299) conn.inputStream else conn.errorStream
        val text = stream?.bufferedReader()?.readText() ?: ""
        conn.disconnect()
        return code to text
    }

    private fun enqueueOfflineMutation(
        prefs: android.content.SharedPreferences,
        userId: String,
        clientId: String,
        expense: JSONObject,
        participants: JSONArray,
    ) {
        val existingRaw = prefs.getString("shaire_native_popup_queue", "[]") ?: "[]"
        val arr = runCatching { JSONArray(existingRaw) }.getOrElse { JSONArray() }
        val payload = JSONObject().apply {
            put("client_id", clientId)
            put("expense", expense)
            put("participants", participants)
        }
        val item = JSONObject().apply {
            put("id", (System.currentTimeMillis() * 1000L).toString())
            put("type", "create_expense")
            put("user_id", userId)
            put("payload", payload)
            put("queued_at", toIsoUtc(Date()))
        }
        arr.put(item)
        prefs.edit().putString("shaire_native_popup_queue", arr.toString()).apply()
    }

    private fun refreshAllWidgets() {
        val mgr = AppWidgetManager.getInstance(this)
        for (cls in listOf(
            AddExpenseWidgetProvider::class.java,
            QuickFriendsWidgetProvider::class.java,
            QuickAccessWidgetProvider::class.java,
            PersonalExpenseWidgetProvider::class.java,
        )) {
            val ids = mgr.getAppWidgetIds(ComponentName(this, cls))
            if (ids.isNotEmpty()) {
                val intent = Intent(this, cls).apply {
                    action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
                }
                sendBroadcast(intent)
            }
        }
    }

    private fun toIsoUtc(date: Date): String {
        val sdf = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
        sdf.timeZone = TimeZone.getTimeZone("UTC")
        return sdf.format(date)
    }

    private fun initials(name: String): String {
        val parts = name.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (parts.isEmpty()) return "?"
        if (parts.size == 1) return parts[0][0].uppercaseChar().toString()
        return "${parts.first()[0].uppercaseChar()}${parts.last()[0].uppercaseChar()}"
    }

    private fun guessCategory(text: String): CategoryItem {
        val d = text.lowercase(Locale.US)
        return when {
            listOf("food", "coffee", "tea", "lunch", "dinner", "cafe", "snack", "🍔", "☕").any { d.contains(it) } -> categories[0]
            listOf("cab", "uber", "ola", "taxi", "bus", "train", "fuel", "🚕").any { d.contains(it) } -> categories[1]
            listOf("movie", "ticket", "game", "🍿").any { d.contains(it) } -> categories[2]
            listOf("shop", "grocery", "store").any { d.contains(it) } -> categories[3]
            listOf("bill", "wifi", "electric").any { d.contains(it) } -> categories[4]
            d.contains("rent") -> categories[5]
            else -> categories[6]
        }
    }

    /** Lightweight recursive-descent math evaluator matching AmountCalculator. */
    private fun evaluateAmount(raw: String): Double? {
        val clean = raw.replace(" ", "").replace("×", "*").replace("÷", "/")
        if (clean.isEmpty()) return null
        val parser = MathParser(clean)
        val res = parser.parseExpr() ?: return null
        return if (parser.isAtEnd() && res.isFinite()) res else null
    }

    private class MathParser(private val s: String) {
        private var idx = 0

        fun isAtEnd(): Boolean = idx >= s.length

        fun parseExpr(): Double? {
            var v = parseTerm() ?: return null
            while (idx < s.length && (s[idx] == '+' || s[idx] == '-')) {
                val op = s[idx++]
                val rhs = parseTerm() ?: return v
                v = if (op == '+') v + rhs else v - rhs
            }
            return v
        }

        private fun parseTerm(): Double? {
            var v = parseFactor() ?: return null
            while (idx < s.length && (s[idx] == '*' || s[idx] == '/')) {
                val op = s[idx++]
                val rhs = parseFactor() ?: return v
                v = if (op == '*') v * rhs else (if (rhs != 0.0) v / rhs else return null)
            }
            return v
        }

        private fun parseFactor(): Double? {
            if (idx >= s.length) return null
            if (s[idx] == '+') {
                idx++
                return parseFactor()
            }
            if (s[idx] == '-') {
                idx++
                return parseFactor()?.let { -it }
            }
            if (s[idx] == '(') {
                idx++
                val inner = parseExpr() ?: return null
                if (idx < s.length && s[idx] == ')') idx++
                return inner
            }
            val start = idx
            var seenDot = false
            while (idx < s.length) {
                val c = s[idx]
                if (c.isDigit()) {
                    idx++
                } else if (c == '.' && !seenDot) {
                    seenDot = true
                    idx++
                } else {
                    break
                }
            }
            if (idx == start) return null
            return s.substring(start, idx).toDoubleOrNull()
        }
    }
}
