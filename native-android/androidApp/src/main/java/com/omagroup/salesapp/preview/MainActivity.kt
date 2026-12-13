package com.omagroup.salesapp.preview

import android.Manifest
import android.os.Bundle
import android.content.Intent
import android.os.Build
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.content.ContentValues
import android.os.Environment
import android.provider.MediaStore
import android.print.PrintManager
import android.print.PrintAttributes
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.biometric.BiometricManager
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Assessment
import androidx.compose.material.icons.rounded.Payments
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Print
import androidx.compose.material.icons.rounded.Share
import androidx.compose.material.icons.rounded.SyncProblem
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.LocalShipping
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.ShoppingCart
import androidx.biometric.BiometricPrompt
import androidx.fragment.app.FragmentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.compose.setContent
import androidx.compose.foundation.Image
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.nestedscroll.NestedScrollConnection
import androidx.compose.ui.input.nestedscroll.NestedScrollSource
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.omagroup.salesapp.shared.ProductDraft
import com.omagroup.salesapp.shared.ProductInputValidator
import com.omagroup.salesapp.shared.SaleDraft
import com.omagroup.salesapp.shared.SaleInputValidator
import com.omagroup.salesapp.shared.SaleLineDraft
import com.omagroup.salesapp.shared.StockSalePricing
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject

private val Green = Color(NativeBrandPalette.PRIMARY)
private val DeepGreen = Color(NativeBrandPalette.DEEP_GREEN)
private val Orange = Color(NativeBrandPalette.ORANGE_ACCENT)
private val Muted = Color(NativeBrandPalette.MUTED_TEXT_LIGHT)
private val Canvas = Color(NativeBrandPalette.CANVAS_LIGHT)

class MainActivity : FragmentActivity() {
    private val pendingNotification = mutableStateOf<Bundle?>(null)

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        pendingNotification.value = intent.extras
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingNotification.value = intent.extras
        window.statusBarColor = android.graphics.Color.rgb(245, 248, 246)
        window.navigationBarColor = android.graphics.Color.rgb(245, 248, 246)
        window.decorView.systemUiVisibility =
            android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
        setContent {
            val preferences = getSharedPreferences("oma_native_preferences", MODE_PRIVATE)
            val api = remember { OmaApiProvider.create(this@MainActivity) }
            LaunchedEffect(api) {
                // Instrumentation injects a deterministic API fixture. Do not start
                // background sync or Firebase registration during UI contract tests.
                if (OmaApiProvider.testFactory == null && api.hasSession()) {
                    NativeOfflineSyncScheduler.enqueue(this@MainActivity)
                    NativePushTokenRegistrar.register(this@MainActivity, api)
                }
            }
            var darkTheme by remember { mutableStateOf(preferences.getBoolean("dark_theme", false)) }
            SideEffect {
                val bar = if(darkTheme) android.graphics.Color.rgb(16, 23, 19) else android.graphics.Color.rgb(245, 248, 246)
                window.statusBarColor = bar
                window.navigationBarColor = bar
                window.decorView.systemUiVisibility = if(darkTheme) 0 else
                    android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            }
            OmaTheme(darkTheme) {
                OmaSalesNative(
                    api = api,
                    activity = this@MainActivity,
                    darkTheme = darkTheme,
                    onThemeChanged = { enabled ->
                        darkTheme = enabled
                        preferences.edit().putBoolean("dark_theme", enabled).apply()
                    },
                    notificationExtras = pendingNotification.value,
                    onNotificationHandled = { pendingNotification.value = null }
                )
            }
        }
    }
}

private data class CartLine(val productId: Int, val name: String, val quantity: Int, val unitPrice: Double, val variantNote: String, val sharedSpaceEligible: Boolean = false)

private enum class Page(val title: String) {
    HOME("Overview"), SALES("Sales"), CUSTOMERS("Customers"), PRODUCTS("Products"), SHIPPING("Shipping"), DELIVERIES("Deliveries"), OPERATIONS("More"), STAFF("Staff"), REPORTS("Reports"), SETTINGS("Settings")
}

@Composable
private fun PageNavigationIcon(page: Page, selected: Boolean) {
    val icon = when(page) {
        Page.HOME -> Icons.Rounded.Home
        Page.SALES -> Icons.Rounded.ShoppingCart
        Page.CUSTOMERS -> Icons.Rounded.People
        Page.PRODUCTS -> Icons.Rounded.Inventory2
        Page.SHIPPING -> Icons.Rounded.LocalShipping
        Page.DELIVERIES -> Icons.Rounded.Inventory2
        Page.OPERATIONS, Page.SETTINGS, Page.STAFF -> Icons.Rounded.Settings
        Page.REPORTS -> Icons.Rounded.Assessment
    }
    val background = if(selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant
    val tint = if(selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant
    Box(
        Modifier.size(36.dp).clip(OmaDesignTokens.navigationIconShape).background(background),
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
    }
}

@Composable
private fun OmaSalesNative(api: OmaApi, activity: FragmentActivity, darkTheme: Boolean, onThemeChanged: (Boolean) -> Unit, notificationExtras: Bundle?, onNotificationHandled: () -> Unit) {
    var showSplash by remember { mutableStateOf(true) }
    var tokenExists by remember { mutableStateOf(false) }
    var user by remember { mutableStateOf<JSONObject?>(null) }
    var page by remember { mutableStateOf(Page.HOME) }
    var notificationSection by remember { mutableStateOf<String?>(null) }
    var notificationBatchID by remember { mutableStateOf<Int?>(null) }
    var loading by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var notice by remember { mutableStateOf<String?>(null) }
    val biometricAvailable = api.hasBiometricCredential() && BiometricManager.from(activity).canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG) == BiometricManager.BIOMETRIC_SUCCESS
    val scope = rememberCoroutineScope()
    val notificationPermission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { }

    LaunchedEffect(user?.optInt("id")) {
        if (user != null && OmaApiProvider.testFactory == null) {
            NativeOfflineSyncScheduler.enqueue(activity)
            NativePushTokenRegistrar.register(activity, api)
            if (NativePermissionPolicy.shouldRequestNotifications(Build.VERSION.SDK_INT, activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == android.content.pm.PackageManager.PERMISSION_GRANTED)) {
                notificationPermission.launch(Manifest.permission.POST_NOTIFICATIONS)
            }
        }
    }

    suspend fun <T> io(block: () -> T): T = withContext(Dispatchers.IO) { block() }

    LaunchedEffect(notificationExtras) {
        val extras = notificationExtras
        if (extras != null) {
            val type = extras.getString("oma_notification_type").orEmpty().lowercase()
            val batchID = extras.getInt("oma_batch_id", -1).takeIf { it > 0 }
            val messageID = extras.getInt("oma_message_id", -1).takeIf { it > 0 }
            val deliveryID = extras.getInt("oma_delivery_id", -1).takeIf { it > 0 }
            when {
                batchID != null || type.contains("shipment") || type.contains("batch") -> {
                    page = Page.SHIPPING
                    notificationSection = null
                    notificationBatchID = batchID
                }
                messageID != null || type.contains("chat") -> {
                    page = Page.OPERATIONS
                    notificationSection = "chat"
                    notificationBatchID = null
                }
                deliveryID != null || type.contains("delivery") -> {
                    page = Page.DELIVERIES
                    notificationSection = null
                    notificationBatchID = null
                }
            }
            onNotificationHandled()
        }
    }

    fun runTask(success: String? = null, task: suspend () -> Unit) {
        scope.launch {
            loading = true; error = null; notice = null
            try { task(); notice = success }
            catch (e: Exception) { error = NativeNetworkErrorPolicy.message(e) ?: e.message ?: "Something went wrong." }
            finally { loading = false }
        }
    }

    fun startBiometricLogin() {
        val prompt = BiometricPrompt(activity, activity.mainExecutor, object : BiometricPrompt.AuthenticationCallback() {
            override fun onAuthenticationSucceeded(result: BiometricPrompt.AuthenticationResult) {
                runTask {
                    val response = io { api.biometricLogin() }
                    user = response.getJSONObject("user")
                    tokenExists = true
                }
            }
            override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                error = errString.toString()
            }
        })
        val promptInfo = BiometricPrompt.PromptInfo.Builder()
            .setTitle("Sign in to OmaSales")
            .setSubtitle("Confirm your identity to continue")
            .setNegativeButtonText("Use password")
            .setAllowedAuthenticators(BiometricManager.Authenticators.BIOMETRIC_STRONG)
            .build()
        prompt.authenticate(promptInfo)
    }

    LaunchedEffect(Unit) {
        if (api.hasSession()) {
            try {
                user = withContext(Dispatchers.IO) { api.me() }
                tokenExists = true
            } catch (e: Exception) {
                error = e.message ?: "Please sign in again."
            }
        }
        delay(650)
        showSplash = false
    }

    Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
        if(showSplash) {
            NativeSplash()
        } else if (!tokenExists || user == null) {
            LoginScreen(loading, error, biometricAvailable, onBiometric = { startBiometricLogin() }, onLogin = { username, password ->
                runTask {
                    val result = io { api.login(username, password) }
                    user = result.getJSONObject("user")
                    tokenExists = true
                }
            })
        } else {
            BoxWithConstraints(Modifier.fillMaxSize()) {
                val wideLayout = maxWidth >= 840.dp
                Scaffold(
                    containerColor = MaterialTheme.colorScheme.background,
                    bottomBar = {
                        if(!wideLayout) NavigationBar(containerColor = MaterialTheme.colorScheme.surface) {
                            listOf(Page.HOME, Page.SALES, Page.CUSTOMERS, Page.PRODUCTS, Page.SHIPPING, Page.DELIVERIES, Page.OPERATIONS).forEach { item ->
                                NavigationBarItem(
                                    modifier = Modifier.testTag("nav_${item.name.lowercase()}"),
                                    selected = page == item, onClick = { page = item },
                                    icon = { PageNavigationIcon(item, page == item) },
                                    label = { Text(item.title, fontSize = 10.sp) },
                                    colors = NavigationBarItemDefaults.colors(
                                        selectedIconColor = MaterialTheme.colorScheme.primary,
                                        selectedTextColor = MaterialTheme.colorScheme.primary,
                                        indicatorColor = MaterialTheme.colorScheme.primaryContainer,
                                        unselectedIconColor = MaterialTheme.colorScheme.onSurfaceVariant,
                                        unselectedTextColor = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                )
                            }
                        }
                    }
                ) { padding ->
                    Row(Modifier.fillMaxSize().padding(padding)) {
                        if(wideLayout) NavigationRail(containerColor = MaterialTheme.colorScheme.surface) {
                            listOf(Page.HOME, Page.SALES, Page.CUSTOMERS, Page.PRODUCTS, Page.SHIPPING, Page.DELIVERIES, Page.OPERATIONS).forEach { item ->
                                NavigationRailItem(
                                    modifier = Modifier.testTag("nav_${item.name.lowercase()}"),
                                    selected = page == item, onClick = { page = item },
                                    icon = { PageNavigationIcon(item, page == item) },
                                    label = { Text(item.title, fontSize = 10.sp) },
                                    colors = NavigationRailItemDefaults.colors(
                                        selectedIconColor = MaterialTheme.colorScheme.primary,
                                        selectedTextColor = MaterialTheme.colorScheme.primary,
                                        indicatorColor = MaterialTheme.colorScheme.primaryContainer,
                                        unselectedIconColor = MaterialTheme.colorScheme.onSurfaceVariant,
                                        unselectedTextColor = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                )
                            }
                        }
                        var chatRetracted by remember { mutableStateOf(false) }
                        var chatBubbleOpen by remember { mutableStateOf(false) }
                        val chatScrollConnection = remember {
                            object : NestedScrollConnection {
                                override fun onPostScroll(consumed: Offset, available: Offset, source: NestedScrollSource): Offset {
                                    if (kotlin.math.abs(consumed.y) > 1.5f) chatRetracted = true
                                    return Offset.Zero
                                }
                            }
                        }
                        Box(Modifier.weight(1f).fillMaxHeight().nestedScroll(chatScrollConnection), contentAlignment = Alignment.TopCenter) {
                            Column(Modifier.fillMaxWidth().widthIn(max = 760.dp).fillMaxHeight()) {
                                Row(
                                    Modifier.fillMaxWidth()
                                        .background(MaterialTheme.colorScheme.surface)
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                                ) {
                                    OmaBrandLogo(
                                        modifier = Modifier.width(116.dp).height(38.dp)
                                    )
                                    UserIdentityLabel(
                                        username = user?.optString("username").orEmpty(),
                                        role = user?.optString("role").orEmpty(),
                                        isAdmin = user?.optBoolean("is_admin") == true,
                                        isPrimaryAdmin = user?.optBoolean("is_primary_admin") == true,
                                        modifier = Modifier.weight(1f),
                                        nameStyle = MaterialTheme.typography.labelLarge
                                    )
                                    if (loading) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                                    TextButton(onClick = {
                                        runTask {
                                            io { api.logout() }
                                            user = null; tokenExists = false
                                        }
                                    }) { Text("Sign out", color = MaterialTheme.colorScheme.primary, fontSize = 12.sp) }
                                }
                                if(!api.writesAllowed()) Text(
                                    "READ-ONLY PREVIEW · Production records are protected. Configure an approved API base URL before testing changes.",
                                    Modifier.fillMaxWidth().background(Color(0xFFFFF1E5)).padding(horizontal = 14.dp, vertical = 9.dp),
                                    color = Color(0xFF8A4A12), fontSize = 10.sp, fontWeight = FontWeight.SemiBold
                                )
                                if (error != null) MessageStrip(error!!, true) { error = null }
                                if (notice != null) MessageStrip(notice!!, false) { notice = null }
                                when(page) {
                                    Page.HOME -> DashboardPage(api, user!!, ::runTask)
                                    Page.SALES -> SalesPage(api, user!!, ::runTask)
                                    Page.CUSTOMERS -> CustomersPage(api, ::runTask)
                                    Page.PRODUCTS -> ProductsPage(api, user!!, ::runTask)
                                    Page.SHIPPING -> ShippingPage(api, user!!, ::runTask, notificationBatchID)
                                    Page.DELIVERIES -> DeliveryPage(api, user!!, ::runTask)
                                    Page.OPERATIONS -> OperationsPage(api, user!!, ::runTask, initialSection = notificationSection, initialBatchID = notificationBatchID, onReports = { page = Page.REPORTS }, onSettings = { page = Page.SETTINGS }, onStaff = { page = Page.STAFF })
                                    Page.REPORTS -> ReportsPage(api, ::runTask)
                                    Page.SETTINGS -> SettingsPage(api, user!!, ::runTask, darkTheme, onThemeChanged, onStaff = { page = Page.STAFF }, onUsernameChanged = { updated -> user = JSONObject(user!!.toString()).put("username", updated) })
                                    Page.STAFF -> StaffPage(api, user!!, ::runTask)
                                }
                            }
                            TeamChatQuickAccess(
                                retracted = chatRetracted,
                                onRestore = { chatRetracted = false; chatBubbleOpen = true },
                                onOpen = { chatRetracted = false; chatBubbleOpen = true },
                                modifier = Modifier.align(Alignment.BottomEnd).padding(14.dp)
                            )
                            if (chatBubbleOpen) {
                                Dialog(
                                    onDismissRequest = { chatBubbleOpen = false },
                                    properties = DialogProperties(usePlatformDefaultWidth = false)
                                ) {
                                    Surface(
                                        modifier = Modifier.fillMaxWidth(0.94f).heightIn(min = 360.dp, max = 560.dp),
                                        shape = RoundedCornerShape(24.dp),
                                        color = MaterialTheme.colorScheme.surface,
                                        tonalElevation = 8.dp
                                    ) {
                                        Column(Modifier.fillMaxSize()) {
                                            Row(
                                                Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 10.dp),
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.SpaceBetween
                                            ) {
                                                Text("Team Chat", fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface)
                                                TextButton(onClick = { chatBubbleOpen = false }) { Text("Close") }
                                            }
                                            Box(Modifier.weight(1f).fillMaxWidth()) {
                                                TeamChatPage(api, user!!, ::runTask)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

/* The API wrapper intentionally exposes no token getter to UI; session restoration
   is handled through a small authenticated profile request after decrypting storage. */
@Composable
internal fun LoginScreen(loading: Boolean, error: String?, biometricAvailable: Boolean, onBiometric: () -> Unit, onLogin: (String, String) -> Unit) {
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(24.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        item {
            Spacer(Modifier.height(36.dp))
            Brand()
            Spacer(Modifier.height(28.dp))
            Text("A clearer view\nof your business.", fontSize = 34.sp, lineHeight = 40.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface)
            Text("Sign in with your OmaSales staff account to access live business operations.", color = MaterialTheme.colorScheme.onSurfaceVariant, lineHeight = 22.sp)
        }
        item {
            Card(shape = RoundedCornerShape(26.dp), colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(13.dp)) {
                    Text("Welcome back", fontSize = 21.sp, fontWeight = FontWeight.Bold)
                    OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), label = { Text("Staff username") }, singleLine = true)
                    OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), label = { Text("Password") }, singleLine = true, visualTransformation = PasswordVisualTransformation())
                    if (error != null) Text(error, color = MaterialTheme.colorScheme.error, fontSize = 12.sp)
                    Button(onClick = { onLogin(username.trim(), password) }, Modifier.fillMaxWidth().height(52.dp), enabled = !loading && username.isNotBlank() && password.isNotBlank()) {
                        if (loading) CircularProgressIndicator(Modifier.size(18.dp), color = Color.White, strokeWidth = 2.dp) else Text("Sign in")
                    }
                    if(biometricAvailable) OutlinedButton(onClick = onBiometric, modifier = Modifier.fillMaxWidth(), enabled = !loading) { Text("Sign in with biometrics") }
                    Text("Protected staff access · Oma Group", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                }
            }
        }
    }
}

@Composable
private fun NativeSplash() {
    Box(
        Modifier.fillMaxSize().background(
            Brush.verticalGradient(
                listOf(Color(0xFFF7F9F7), Color(0xFFEAF2EC), Color(0xFFF7F9F7))
            )
        ),
        contentAlignment = Alignment.Center
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            Brand()
            Text(
                "Business, in better motion.",
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                fontSize = 14.sp,
                fontWeight = FontWeight.Medium
            )
            Box(Modifier.width(52.dp).height(4.dp).background(Orange, RoundedCornerShape(50)))
        }
        Text(
            "OMA GROUP",
            Modifier.align(Alignment.BottomCenter).padding(bottom = 42.dp),
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            fontSize = 10.sp,
            letterSpacing = 2.2.sp,
            fontWeight = FontWeight.SemiBold
        )
    }
}

@Composable
private fun Brand() {
    OmaBrandLogo(
        modifier = Modifier.width(236.dp).height(78.dp),
        contentDescription = "OmaBuy company logo"
    )
}

@Composable
private fun DashboardPage(api: OmaApi, user: JSONObject, runTask: (String?, suspend () -> Unit) -> Unit) {
    val context = LocalContext.current
    var data by remember { mutableStateOf<JSONObject?>(null) }
    var recentSales by remember { mutableStateOf(JSONArray()) }
    LaunchedEffect(Unit) {
        runTask(null) {
            try {
                data = withContext(Dispatchers.IO) { api.dashboard() }
                recentSales = withContext(Dispatchers.IO) { api.sales() }
            } catch (_: Exception) {
                val cached = NativeOfflineStore.snapshot(context, user.optInt("id"))
                data = cached.optJSONObject("dashboard")
                recentSales = cached.optJSONArray("sales") ?: JSONArray()
            }
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        item {
            Text("Your business, at a glance", fontSize = 24.sp, fontWeight = FontWeight.Bold, color = MaterialTheme.colorScheme.onSurface)
            UserIdentityLabel(
                username = user.optString("username"),
                role = user.optString("role"),
                isAdmin = user.optBoolean("is_admin"),
                isPrimaryAdmin = user.optBoolean("is_primary_admin"),
                supportingText = "Your workspace"
            )
            Text("Live figures from the OmaSales server", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
        }
        if (data == null) item { LoadingCard() } else {
            item {
                Card(colors = CardDefaults.cardColors(containerColor = DeepGreen), shape = RoundedCornerShape(24.dp)) {
                    Column(Modifier.fillMaxWidth().padding(20.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("SALES TODAY", color = Color(NativeBrandPalette.DASHBOARD_LABEL_ON_GREEN), fontSize = 10.sp, letterSpacing = 1.5.sp)
                        Text(naira(data!!.optDouble("sales_today")), color = Color.White, fontSize = 31.sp, fontWeight = FontWeight.Bold)
                        Text("Profit today: ${naira(data!!.optDouble("profit_today"))}", color = Color(0xFFB9F0CD), fontSize = 12.sp)
                    }
                }
            }
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Metric("Pending shipments", data!!.optInt("pending_shipments").toString(), Modifier.weight(1f), Icons.Rounded.LocalShipping)
                    Metric("Shipping owed", naira(data!!.optDouble("shipping_owed")), Modifier.weight(1f), Icons.Rounded.Payments)
                }
            }
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    Metric("Low stock items", data!!.optInt("low_stock_count").toString(), Modifier.weight(1f), Icons.Rounded.Inventory2)
                    Metric("Batches in transit", data!!.optInt("batches_in_transit").toString(), Modifier.weight(1f), Icons.Rounded.LocalShipping)
                }
            }
            item { Metric("Sync exceptions", data!!.optInt("sync_exceptions").toString(), Modifier.fillMaxWidth(), Icons.Rounded.SyncProblem) }
            item {
                val trend = data!!.optJSONObject("sales_last_30_days") ?: JSONObject()
                val values = trend.optJSONArray("values") ?: JSONArray()
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(20.dp)) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Sales trend · last 30 days", fontWeight = FontWeight.Bold)
                        if(values.length() < 2) Text("Not enough sales history to plot a trend.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                        else Canvas(Modifier.fillMaxWidth().height(130.dp)) {
                            val maxValue = (0 until values.length()).maxOf { values.optDouble(it) }.coerceAtLeast(1.0)
                            val path = Path()
                            for(index in 0 until values.length()) {
                                val x = size.width * index / (values.length() - 1).toFloat()
                                val y = size.height - (values.optDouble(index).toFloat() / maxValue.toFloat()) * size.height
                                if(index == 0) path.moveTo(x, y) else path.lineTo(x, y)
                            }
                            drawPath(path, color = Green, style = Stroke(width = 3.dp.toPx(), cap = StrokeCap.Round))
                        }
                    }
                }
            }
            item {
                val counts = data!!.optJSONObject("journey_counts") ?: JSONObject()
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(20.dp)) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Text("Orders by journey stage", fontWeight = FontWeight.Bold)
                        val keys = counts.keys()
                        while(keys.hasNext()) {
                            val key = keys.next()
                            Text("${key.replace('_', ' ').replaceFirstChar { it.uppercase() }} · ${counts.optInt(key)}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                        }
                    }
                }
            }
        }
        item {
            Text("Recent sales", fontWeight = FontWeight.Bold, fontSize = 17.sp)
            if(recentSales.length() == 0) Text("No recent sales to show.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
        }
        items((0 until minOf(recentSales.length(), 4)).mapNotNull { recentSales.optJSONObject(it) }) { sale ->
            Metric(sale.optString("customer_name", "Customer"), "${sale.optString("order_id")} · ${naira(sale.optDouble("subtotal_amount"))} · ${sale.optString("payment_status")}", Modifier.fillMaxWidth())
        }
        item { OutlinedButton(onClick = { runTask(null) { data = withContext(Dispatchers.IO) { api.dashboard() }; recentSales = withContext(Dispatchers.IO) { api.sales() } } }) { Text("Refresh figures") } }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SalesPage(api: OmaApi, currentUser: JSONObject, runTask: (String?, suspend () -> Unit) -> Unit) {
    val context = LocalContext.current
    var saleSyncNotice by remember { mutableStateOf<String?>(null) }
    var rows by remember { mutableStateOf(JSONArray()) }
    var hasMoreSales by remember { mutableStateOf(false) }
    var loadingMoreSales by remember { mutableStateOf(false) }
    var products by remember { mutableStateOf(JSONArray()) }
    var customer by remember { mutableStateOf("") }
    var phone by remember { mutableStateOf("") }
    var address by remember { mutableStateOf("") }
    var city by remember { mutableStateOf("") }
    var state by remember { mutableStateOf("") }
    var notes by remember { mutableStateOf("") }
    var variant by remember { mutableStateOf("") }
    var selectedProduct by remember { mutableStateOf(-1) }
    var qty by remember { mutableStateOf("1") }
    var price by remember { mutableStateOf("") }
    var payment by remember { mutableStateOf("Paid") }
    var cartError by remember { mutableStateOf<String?>(null) }
    var creatingSale by remember { mutableStateOf(false) }
    var pendingSaleOperationId by remember { mutableStateOf<String?>(null) }
    var saleType by remember { mutableStateOf("preorder") }
    var selectedSale by remember { mutableStateOf<JSONObject?>(null) }
    var selectedJourney by remember { mutableStateOf<JSONObject?>(null) }
    var receiptRequest by remember { mutableStateOf<Pair<JSONObject, String>?>(null) }
    val cart = remember { mutableStateListOf<CartLine>() }
    var searchQuery by remember { mutableStateOf("") }
    var salesLoaded by remember { mutableStateOf(false) }
    var salesSearchGeneration by remember { mutableIntStateOf(0) }
    var showCreate by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        runTask(null) {
            try {
                rows = withContext(Dispatchers.IO) { api.sales() }
                hasMoreSales = rows.length() == 100
                products = withContext(Dispatchers.IO) { api.products() }
                salesLoaded = true
            } catch (_: Exception) {
                val cached = NativeOfflineStore.snapshot(context, currentUser.optInt("id"))
                rows = cached.optJSONArray("sales") ?: JSONArray()
                products = cached.optJSONArray("products") ?: JSONArray()
                hasMoreSales = false
                salesLoaded = true
                saleSyncNotice = "Offline mode: showing the last securely cached business records."
            }
        }
    }
    LaunchedEffect(searchQuery, salesLoaded) {
        if (!salesLoaded) return@LaunchedEffect
        val generation = ++salesSearchGeneration
        kotlinx.coroutines.delay(350)
        runTask(null) {
            val page = withContext(Dispatchers.IO) { api.sales(query = searchQuery.trim()) }
            if (generation == salesSearchGeneration) {
                rows = page
                hasMoreSales = page.length() == 100
                selectedSale = null
                selectedJourney = null
            }
        }
    }
    LaunchedEffect(saleType, selectedProduct) {
        val selected = products.findProduct(selectedProduct)
        if(selected != null) {
            val selling = selected.optDouble("selling_price", 0.0)
            if(saleType == "stock") {
                val cost = selected.optDouble("cost", 0.0)
                val savedMarkup = selected.optDouble("markup_percent", -1.0)
                val suggested = StockSalePricing.suggestedUnitPrice(cost, savedMarkup.takeIf { it >= 0 })
                price = suggested?.toLong()?.toString() ?: selling.toString()
            } else price = selling.toString()
        }
    }
    val saleRecords = (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }
    val filteredSales = saleRecords
    val knownCustomers = saleRecords.filter { it.optString("customer_name").isNotBlank() }
        .distinctBy { it.optString("customer_phone").ifBlank { it.optString("customer_name") } }
    val retryLocked = pendingSaleOperationId != null && !creatingSale
    val saleInputLocked = pendingSaleOperationId != null
    LazyColumn(Modifier.fillMaxSize().testTag("sales_list"), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) { Text("Sales", fontSize = 25.sp, fontWeight = FontWeight.Bold); Text("Orders and recent transactions", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp) }
                Button(onClick = { showCreate = !showCreate }, enabled = api.writesAllowed() || showCreate) { Text(if(showCreate) "Close" else "New sale") }
            }
            OutlinedTextField(searchQuery, { searchQuery = it }, Modifier.fillMaxWidth(), label = { Text("Search customer, phone or order ID") }, singleLine = true)
        }
        if (saleSyncNotice != null) item { Text(saleSyncNotice!!, color = MaterialTheme.colorScheme.primary, fontSize = 11.sp) }
        if (showCreate) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(16.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
                    Text(if(retryLocked) "Retry pending sale" else "Create sale", fontWeight = FontWeight.Bold, fontSize = 18.sp)
                    if(retryLocked) Text("The previous request may have reached the server. Retry this exact sale; its original request ID is retained to prevent duplicate orders.", color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                    var customerExpanded by remember { mutableStateOf(false) }
                    if(knownCustomers.isNotEmpty()) {
                        ExposedDropdownMenuBox(customerExpanded, { if(!saleInputLocked) customerExpanded = it }) {
                            OutlinedTextField(value = "Choose an existing customer", onValueChange = {}, readOnly = true, enabled = !saleInputLocked,
                                modifier = Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable), label = { Text("Customer history") })
                            ExposedDropdownMenu(customerExpanded, { customerExpanded = false }) {
                                knownCustomers.forEach { known ->
                                    DropdownMenuItem(
                                        text = { Text(known.optString("customer_name") + " · " + known.optString("customer_phone")) },
                                        onClick = {
                                            if(!saleInputLocked) {
                                            customer = known.optString("customer_name")
                                            phone = known.optString("customer_phone")
                                            address = known.optString("customer_address")
                                            city = known.optString("customer_city")
                                            state = known.optString("customer_state")
                                            customerExpanded = false
                                            }
                                        }
                                    )
                                }
                            }
                        }
                    }
                    OutlinedTextField(customer, { customer = it }, Modifier.fillMaxWidth(), label = { Text("Customer name") }, singleLine = true, enabled = !saleInputLocked)
                    OutlinedTextField(phone, { phone = it }, Modifier.fillMaxWidth(), label = { Text("Phone (optional)") }, singleLine = true, enabled = !saleInputLocked)
                    OutlinedTextField(address, { address = it }, Modifier.fillMaxWidth(), label = { Text("Delivery address") }, enabled = !saleInputLocked)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(city, { city = it }, Modifier.weight(1f), label = { Text("City") }, singleLine = true, enabled = !saleInputLocked)
                        OutlinedTextField(state, { state = it }, Modifier.weight(1f), label = { Text("State (required)") }, singleLine = true, enabled = !saleInputLocked)
                    }
                    OutlinedTextField(notes, { notes = it }, Modifier.fillMaxWidth(), label = { Text("Sale notes (optional)") }, enabled = !saleInputLocked)
                    val customerHistory = if(phone.isNotBlank()) saleRecords.filter { it.optString("customer_phone") == phone } else saleRecords.filter { it.optString("customer_name").equals(customer, true) && customer.isNotBlank() }
                    if(customerHistory.isNotEmpty()) Text("Previous orders: " + customerHistory.take(3).joinToString(" · ") { "${it.optString("order_id")} (${naira(it.optDouble("subtotal_amount"))})" }, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                    var expanded by remember { mutableStateOf(false) }
                    ExposedDropdownMenuBox(expanded, { if(!saleInputLocked) expanded = it }) {
                        OutlinedTextField(
                            value = products.findProduct(selectedProduct)?.optString("name").orEmpty(),
                            onValueChange = {}, readOnly = true, enabled = !saleInputLocked, label = { Text("Product") },
                            modifier = Modifier.fillMaxWidth().menuAnchor(ExposedDropdownMenuAnchorType.PrimaryNotEditable)
                        )
                        ExposedDropdownMenu(expanded, { expanded = false }) {
                            for (productIndex in 0 until products.length()) {
                                val p = products.optJSONObject(productIndex) ?: JSONObject()
                                DropdownMenuItem(
                                    text = { Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(9.dp)) {
                                        ProductThumbnail(api, p.optInt("id"), p.optBoolean("has_image"))
                                        Column { Text(p.optString("name")); Text("Stock " + p.optInt("stock") + " · " + naira(p.optDouble("selling_price")), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp) }
                                    } },
                                    onClick = { if(!saleInputLocked) { selectedProduct = p.optInt("id"); price = p.optDouble("selling_price").toString(); expanded = false } }
                                )
                            }
                        }
                    }
                    OutlinedTextField(variant, { variant = it }, Modifier.fillMaxWidth(), label = { Text("Variant (optional, e.g. Red / Large)") }, singleLine = true, enabled = !saleInputLocked)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedTextField(qty, { qty = it }, Modifier.weight(1f), label = { Text("Quantity") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), singleLine = true, enabled = !saleInputLocked)
                        OutlinedTextField(price, { price = it }, Modifier.weight(1f), label = { Text("Unit price ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true, enabled = !saleInputLocked)
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Payment", Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        listOf("Paid", "Pay Small Small").forEach { TextButton(onClick = { payment = it }, enabled = !saleInputLocked) { Text(if(payment == it) "✓ $it" else it, fontSize = 11.sp) } }
                    }
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text("Sale type", Modifier.weight(1f), color = MaterialTheme.colorScheme.onSurfaceVariant)
                        listOf("preorder" to "Preorder", "stock" to "Stock sale").forEach { (key, label) -> TextButton(onClick = { saleType = key; if(key == "stock") payment = "Paid" }, enabled = !saleInputLocked) { Text(if(saleType == key) "✓ $label" else label) } }
                    }
                    if (saleType == "stock" && payment != "Paid") Text("Stock sales should be recorded as paid at checkout.", color = MaterialTheme.colorScheme.secondary, fontSize = 11.sp)
                    if (saleType == "preorder" && payment == "Pay Small Small") Text("Pay Small Small is for preorder goods only. The first payment covers supplier cost plus packing; shipping is paid separately on arrival.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    OutlinedButton(
                        onClick = {
                            val product = products.findProduct(selectedProduct)
                            if(product != null) {
                                val requested = cart.filter { it.productId == selectedProduct }.sumOf { it.quantity } + qty.toInt()
                                if(saleType == "stock" && requested > product.optInt("stock")) {
                                    cartError = "Not enough stock for ${product.optString("name")} (available ${product.optInt("stock")})."
                                } else {
                                    cart.add(CartLine(selectedProduct, product.optString("name"), qty.toInt(), price.toDouble(), variant.trim()))
                                    cartError = null
                                    selectedProduct = -1; qty = "1"; price = ""; variant = ""
                                }
                            }
                        },
                        enabled = !saleInputLocked && selectedProduct > 0 && (qty.toIntOrNull() ?: 0) > 0 && (price.toDoubleOrNull() ?: -1.0) >= 0
                    ) { Text("Add item to sale") }
                    if(cartError != null) Text(cartError!!, color = MaterialTheme.colorScheme.error, fontSize = 11.sp)
                    if(cart.isNotEmpty()) {
                        Text("Sale items", fontWeight = FontWeight.SemiBold)
                        cart.forEachIndexed { index, line ->
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text("${line.name} × ${line.quantity}${if(line.variantNote.isNotBlank()) " · ${line.variantNote}" else ""} · ${naira(line.quantity * line.unitPrice)}", Modifier.weight(1f), fontSize = 11.sp)
                                TextButton(onClick = { cart.removeAt(index) }, enabled = !saleInputLocked) { Text("Remove") }
                            }
                            if (saleType == "preorder") {
                                Row(verticalAlignment = Alignment.CenterVertically) {
                                    Checkbox(checked = line.sharedSpaceEligible, onCheckedChange = { checked -> cart[index] = line.copy(sharedSpaceEligible = checked) }, enabled = !saleInputLocked, modifier = Modifier.testTag("shared_space_eligible_$index"))
                                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                                        Text("Eligible for shared-space shipping discount", fontSize = 11.sp, fontWeight = FontWeight.Medium)
                                        Text("Tick only after manually confirming the item meets the 20% interior/usable-space rule. OmaSales does not measure packed CBM.", fontSize = 9.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                                    }
                                }
                            }
                        }
                        Text("Subtotal: ${naira(cart.sumOf { it.quantity * it.unitPrice })}", color = Green, fontWeight = FontWeight.Bold)
                    }
                    Button(
                        onClick = {
                            if(pendingSaleOperationId == null) pendingSaleOperationId = java.util.UUID.randomUUID().toString()
                            creatingSale = true
                            runTask(null) {
                            try {
                                val itemPayload = JSONArray().apply {
                                    cart.forEach { line ->
                                        put(JSONObject().put("product_id", line.productId).put("qty", line.quantity)
                                            .put("unit_price", line.unitPrice).put("variant_note", line.variantNote)
                                            .put("shared_space_eligible", saleType == "preorder" && line.sharedSpaceEligible))
                                    }
                                }
                                val payload = api.createSalePayload(
                                    customer, phone, address, city, state, notes, itemPayload,
                                    if (saleType == "stock") "Paid" else payment, saleType, pendingSaleOperationId!!
                                )
                                val result = try {
                                    withContext(Dispatchers.IO) { api.submitSalePayload(payload) }
                                } catch (error: Exception) {
                                    val retryable = error is java.io.IOException ||
                                        (error is ApiException && (error.statusCode == 408 || error.statusCode == 429 || error.statusCode >= 500))
                                    if (!retryable || !api.writesAllowed()) throw error
                                    NativeOfflineStore.enqueueSale(context, payload, currentUser.optInt("id"))
                                    saleSyncNotice = "Sale saved securely on this device. It will sync automatically when the connection returns."
                                    showCreate = false
                                    customer = ""; phone = ""; address = ""; city = ""; state = ""; notes = ""
                                    qty = "1"; price = ""; cart.clear(); cartError = null; pendingSaleOperationId = null
                                    NativeOfflineSyncScheduler.enqueue(context)
                                    return@runTask
                                }
                                val refreshedRows = JSONArray().put(result)
                                for (rowIndex in 0 until rows.length()) refreshedRows.put(rows.opt(rowIndex))
                                rows = refreshedRows
                                saleSyncNotice = null
                                showCreate = false; customer = ""; phone = ""; address = ""; city = ""; state = ""; notes = ""
                                qty = "1"; price = ""; cart.clear(); cartError = null; pendingSaleOperationId = null
                            } catch (e: ApiException) {
                                if (e.statusCode in 400..499) pendingSaleOperationId = null
                                throw e
                            } finally { creatingSale = false }
                        } },
                        enabled = !creatingSale && SaleInputValidator.validate(SaleDraft(customer, saleType, if(saleType == "stock") "Paid" else payment, cart.map { SaleLineDraft(it.productId, it.quantity, it.unitPrice) }, state)) == null && (saleType != "stock" || cart.groupBy { it.productId }.all { (id, lines) -> (products.findProduct(id)?.optInt("stock") ?: 0) >= lines.sumOf { it.quantity } }),
                        modifier = Modifier.fillMaxWidth()
                    ) { if(creatingSale) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp) else Text(if(retryLocked) "Retry sale" else "Save sale") }
                    Text("Sales are submitted with a unique operation ID to prevent duplicate orders on retries.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                }
            }
        }
        selectedSale?.let { detail ->
            item {
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(20.dp)) {
                    Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("Order details", Modifier.weight(1f), fontWeight = FontWeight.Bold, fontSize = 18.sp)
                            TextButton(onClick = { selectedSale = null; selectedJourney = null }) { Text("Close") }
                        }
                        Text(detail.optString("order_id") + " · " + detail.optString("customer_name"), color = MaterialTheme.colorScheme.primary, fontWeight = FontWeight.Bold)
                        Text("Phone: " + detail.optString("customer_phone", "—"), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                        Text(detail.optString("customer_address") + " · " + detail.optString("customer_city") + " · " + detail.optString("customer_state"), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                        Text("Subtotal: " + naira(detail.optDouble("subtotal_amount")) + " · Paid: " + naira(detail.optDouble("amount_paid")), fontSize = 12.sp)
                        Text("Balance: " + naira(detail.optDouble("product_balance")), color = MaterialTheme.colorScheme.secondary, fontWeight = FontWeight.Bold)
                        Text("Payment: " + detail.optString("payment_status") + " · Order: " + detail.optString("order_status"), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            OutlinedButton(onClick = { receiptRequest = detail to "print" }, modifier = Modifier.weight(1f)) {
                                Icon(Icons.Rounded.Print, contentDescription = null)
                                Spacer(Modifier.width(6.dp))
                                Text("Print receipt")
                            }
                            OutlinedButton(onClick = { receiptRequest = detail to "share" }, modifier = Modifier.weight(1f)) {
                                Icon(Icons.Rounded.Share, contentDescription = null)
                                Spacer(Modifier.width(6.dp))
                                Text("Share receipt")
                            }
                        }
                        PaymentLedgerPanel(
                            api = api,
                            sale = detail,
                            isAdmin = currentUser.optBoolean("is_admin"),
                            runTask = runTask,
                            onSaleUpdated = { updated ->
                                selectedSale = updated
                                rows = withContext(Dispatchers.IO) { api.sales() }
                            }
                        )
                        val lines = detail.optJSONArray("items") ?: JSONArray()
                        for (lineIndex in 0 until lines.length()) {
                            val line = lines.optJSONObject(lineIndex) ?: JSONObject()
                            Text("Product #${line.optInt("product_id")} · Qty ${line.optInt("qty")} · ${naira(line.optDouble("unit_price"))}", fontSize = 12.sp)
                        }
                        OutlinedButton(onClick = { runTask(null) { selectedJourney = withContext(Dispatchers.IO) { api.saleJourney(detail.optInt("id")) } } }) { Text("View order journey") }
                        selectedJourney?.let { journey ->
                            Text("Current stage: ${journey.optString("current_label", journey.optString("current"))}", color = Green, fontWeight = FontWeight.Bold, fontSize = 12.sp)
                            Text(journey.optString("current_description"), color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                            Text("Transport: ${journey.optString("batch_transport_mode", "Not assigned")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                            val journeySteps = journey.optJSONArray("steps") ?: JSONArray()
                            for(stepIndex in 0 until journeySteps.length()) {
                                val step = journeySteps.optJSONObject(stepIndex) ?: JSONObject()
                                val stateLabel = when(step.optString("state")) { "done" -> "✓"; "current" -> "●"; "final" -> "✓"; else -> "○" }
                                Text("$stateLabel ${step.optString("label")}" + (if(step.optString("at").isNotBlank()) " · ${step.optString("at")}" else ""), color = if(step.optString("state") == "upcoming") Muted else DeepGreen, fontSize = 11.sp)
                            }
                            val manualStages = journey.optJSONArray("manual_stages") ?: JSONArray()
                            if(manualStages.length() > 0) {
                                Text("Manual milestones", fontWeight = FontWeight.SemiBold, fontSize = 11.sp)
                                Row(horizontalArrangement = Arrangement.spacedBy(3.dp)) {
                                    for(stageIndex in 0 until manualStages.length()) {
                                        val stage = manualStages.optJSONObject(stageIndex) ?: JSONObject()
                                        TextButton(onClick = { runTask("Order journey updated") {
                                            withContext(Dispatchers.IO) { api.updateJourneyStage(detail.optInt("id"), stage.optString("key")) }
                                            selectedJourney = withContext(Dispatchers.IO) { api.saleJourney(detail.optInt("id")) }
                                            selectedSale = withContext(Dispatchers.IO) { api.saleDetail(detail.optInt("id")) }
                                            rows = withContext(Dispatchers.IO) { api.sales() }
                                        } }) { Text(stage.optString("label"), fontSize = 9.sp) }
                                    }
                                }
                            }
                        }
                        Text("Update order progress", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            listOf("New", "Packed", "Shipped", "Cancelled").forEach { status ->
                                TextButton(onClick = { runTask("Order status updated") {
                                    selectedSale = withContext(Dispatchers.IO) { api.updateSaleStatus(detail.optInt("id"), status) }
                                    selectedJourney = null
                                    rows = withContext(Dispatchers.IO) { api.sales() }
                                } }) { Text(status, fontSize = 10.sp) }
                            }
                        }
                    }
                }
            }
        }
        if(filteredSales.isEmpty()) item { EmptyCard(if(rows.length() == 0) "No sales returned for this account." else "No sales match your search.") }
        items(filteredSales) { sale ->
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(18.dp)) {
                Column(Modifier.fillMaxWidth().padding(15.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(sale.optString("customer_name", "Customer"), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                        Text(naira(sale.optDouble("subtotal_amount")), color = Green, fontWeight = FontWeight.Bold)
                    }
                    Text("${sale.optString("order_id")} · ${sale.optString("sale_date")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    Text("${sale.optString("payment_status")} · ${sale.optString("journey_label", sale.optString("order_status"))}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    TextButton(onClick = { runTask(null) { selectedSale = withContext(Dispatchers.IO) { api.saleDetail(sale.optInt("id")) } } }) { Text("View order details") }
                }
            }
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { runTask(null) { rows = withContext(Dispatchers.IO) { api.sales(query = searchQuery.trim()) }; hasMoreSales = rows.length() == 100 } }) { Text("Refresh sales") }
                if(hasMoreSales) OutlinedButton(enabled = !loadingMoreSales, onClick = {
                    loadingMoreSales = true
                    val generation = salesSearchGeneration
                    runTask(null) {
                        try {
                            val next = withContext(Dispatchers.IO) { api.sales(offset = rows.length(), query = searchQuery.trim()) }
                            if (generation != salesSearchGeneration) return@runTask
                            val known = (0 until rows.length()).mapNotNull { rows.optJSONObject(it)?.optInt("id") }.toSet()
                            val merged = JSONArray()
                            for(i in 0 until rows.length()) merged.put(rows.opt(i))
                            for(i in 0 until next.length()) {
                                val sale = next.optJSONObject(i) ?: continue
                                if(sale.optInt("id") !in known) merged.put(sale)
                            }
                            rows = merged
                            hasMoreSales = next.length() == 100
                        } finally { loadingMoreSales = false }
                    }
                }) { Text(if(loadingMoreSales) "Loading…" else "Load more") }
            }
        }
    }
    receiptRequest?.let { request ->
        val sale = request.first
        ReceiptDialog(
            api = api,
            saleId = sale.optInt("id"),
            receiptLabel = sale.optString("order_id").ifBlank { sale.optInt("id").toString() },
            initialAction = request.second,
            onDismiss = { receiptRequest = null }
        )
    }
}

@Composable
private fun ProductsPage(api: OmaApi, user: JSONObject, runTask: (String?, suspend () -> Unit) -> Unit) {
    val context = LocalContext.current
    var rows by remember { mutableStateOf(JSONArray()) }
    var showCreate by remember { mutableStateOf(false) }
    var searchQuery by remember { mutableStateOf("") }
    var stockFilter by remember { mutableStateOf("all") }
    var showCalculator by remember { mutableStateOf(false) }
    var calcCost by remember { mutableStateOf("") }
    var calcLength by remember { mutableStateOf("") }
    var calcWidth by remember { mutableStateOf("") }
    var calcHeight by remember { mutableStateOf("") }
    var calcWeight by remember { mutableStateOf("") }
    var calcMarkup by remember { mutableStateOf("30") }
    var calcMode by remember { mutableStateOf("sea") }
    var calcResult by remember { mutableStateOf<JSONObject?>(null) }
    var name by remember { mutableStateOf("") }
    var sku by remember { mutableStateOf("") }
    var price by remember { mutableStateOf("") }
    var stock by remember { mutableStateOf("0") }
    var supplierCost by remember { mutableStateOf("0") }
    var landedCost by remember { mutableStateOf("0") }
    var inboundShipping by remember { mutableStateOf("0") }
    var markupPercent by remember { mutableStateOf("0") }
    var lengthCm by remember { mutableStateOf("0") }
    var widthCm by remember { mutableStateOf("0") }
    var heightCm by remember { mutableStateOf("0") }
    var weightKg by remember { mutableStateOf("0") }
    var editSupplierCost by remember { mutableStateOf("") }
    var editLandedCost by remember { mutableStateOf("") }
    var editInboundShipping by remember { mutableStateOf("") }
    var editMarkup by remember { mutableStateOf("") }
    var editLength by remember { mutableStateOf("") }
    var editWidth by remember { mutableStateOf("") }
    var editHeight by remember { mutableStateOf("") }
    var editWeight by remember { mutableStateOf("") }
    var detailProduct by remember { mutableStateOf<JSONObject?>(null) }
    var adjustId by remember { mutableStateOf<Int?>(null) }
    var deleteId by remember { mutableStateOf<Int?>(null) }
    var editId by remember { mutableStateOf<Int?>(null) }
    var editName by remember { mutableStateOf("") }
    var editSku by remember { mutableStateOf("") }
    var editPrice by remember { mutableStateOf("") }
    var change by remember { mutableStateOf("") }
    var reason by remember { mutableStateOf("Manual stock adjustment") }
    var photoProductId by remember { mutableStateOf<Int?>(null) }
    val photoPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if(uri != null && photoProductId != null) {
            val productId = photoProductId!!
            runTask("Product photo uploaded") {
                val mime = context.contentResolver.getType(uri) ?: "image/jpeg"
                require(mime in setOf("image/jpeg", "image/png", "image/webp")) { "Choose a JPG, PNG or WebP image." }
                val bytes = withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: error("Could not read selected image.") }
                require(bytes.size <= 2 * 1024 * 1024) { "Product photo must be 2 MB or smaller." }
                withContext(Dispatchers.IO) { api.uploadProductImage(productId, Base64.encodeToString(bytes, Base64.NO_WRAP), mime, uri.lastPathSegment ?: "product-image") }
                rows = withContext(Dispatchers.IO) { api.products() }
                photoProductId = null
            }
        }
    }
    var showHistory by remember { mutableStateOf(false) }
    var stockHistory by remember { mutableStateOf(JSONArray()) }
    LaunchedEffect(Unit) {
        runTask(null) {
            try {
                rows = withContext(Dispatchers.IO) { api.products() }
            } catch (_: Exception) {
                rows = NativeOfflineStore.snapshot(context, user.optInt("id")).optJSONArray("products") ?: JSONArray()
            }
        }
    }
    val filteredProducts = (0 until rows.length()).mapNotNull { rows.optJSONObject(it) }.filter { product ->
        (product.optString("name").contains(searchQuery, true) || product.optString("sku").contains(searchQuery, true)) && when(stockFilter) {
            "in_stock" -> product.optInt("stock") > 0
            "low_stock" -> product.optInt("stock") in 1..4
            "out_of_stock" -> product.optInt("stock") <= 0
            else -> true
        }
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Column(Modifier.weight(1f)) { Text("Products", fontSize = 25.sp, fontWeight = FontWeight.Bold); Text("Catalogue and inventory levels", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp) }
                Row { 
                    TextButton(onClick = { showHistory = !showHistory; if(showHistory) runTask(null) { stockHistory = withContext(Dispatchers.IO) { api.stockLog() } } }) { Text("Stock history") }
                    if(user.optBoolean("is_admin")) TextButton(onClick = { showCalculator = !showCalculator }) { Text("Cost calculator") }
                    Button(onClick = { showCreate = !showCreate }, enabled = api.writesAllowed() || showCreate) { Text("Add product") }
                }
            }
            OutlinedTextField(searchQuery, { searchQuery = it }, Modifier.fillMaxWidth(), label = { Text("Search product name or SKU") }, singleLine = true)
            Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                listOf("all" to "All", "in_stock" to "In stock", "low_stock" to "Low stock", "out_of_stock" to "Out").forEach { (key, label) ->
                    TextButton(onClick = { stockFilter = key }) { Text(if(stockFilter == key) "✓ $label" else label, fontSize = 10.sp) }
                }
            }
        }
        if(showCalculator && user.optBoolean("is_admin")) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Landed-cost calculator", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                    OutlinedTextField(calcCost, { calcCost = it }, Modifier.fillMaxWidth(), label = { Text("Supplier cost ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OutlinedTextField(calcLength, { calcLength = it }, Modifier.weight(1f), label = { Text("Length cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(calcWidth, { calcWidth = it }, Modifier.weight(1f), label = { Text("Width cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(calcHeight, { calcHeight = it }, Modifier.weight(1f), label = { Text("Height cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    }
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        OutlinedTextField(calcWeight, { calcWeight = it }, Modifier.weight(1f), label = { Text("Actual kg") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(calcMarkup, { calcMarkup = it }, Modifier.weight(1f), label = { Text("Markup %") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    }
                    Row { listOf("sea" to "Sea", "air" to "Normal air", "air_express" to "Express air").forEach { (key, label) -> TextButton(onClick = { calcMode = key }) { Text(if(calcMode == key) "✓ $label" else label, fontSize = 10.sp) } } }
                    Button(onClick = { runTask("Landed cost calculated") {
                        calcResult = withContext(Dispatchers.IO) { api.costCalculator(JSONObject()
                            .put("cost", calcCost.toDouble()).put("length_cm", calcLength.toDoubleOrNull() ?: 0.0)
                            .put("width_cm", calcWidth.toDoubleOrNull() ?: 0.0).put("height_cm", calcHeight.toDoubleOrNull() ?: 0.0)
                            .put("actual_weight_kg", calcWeight.toDoubleOrNull() ?: 0.0).put("markup_percent", calcMarkup.toDoubleOrNull() ?: 0.0)
                            .put("mode", calcMode)) }
                    } }, enabled = (calcCost.toDoubleOrNull() ?: -1.0) >= 0 && (calcLength.toDoubleOrNull() ?: -1.0) >= 0 && (calcWidth.toDoubleOrNull() ?: -1.0) >= 0 && (calcHeight.toDoubleOrNull() ?: -1.0) >= 0 && (calcWeight.toDoubleOrNull() ?: -1.0) >= 0 && (calcMarkup.toDoubleOrNull() ?: -1.0) >= 0) { Text("Calculate landed cost") }
                    calcResult?.let { result ->
                        Divider()
                        Metric("Shipping cost", naira(result.optDouble("shipping_cost")), Modifier.fillMaxWidth())
                        Metric("Landed cost", naira(result.optDouble("landed_cost")), Modifier.fillMaxWidth())
                        Metric("Suggested selling price", naira(result.optDouble("selling_price")), Modifier.fillMaxWidth())
                        Text("Rate: ${naira(result.optDouble("volume_rate"))} · Packing/kg: ${naira(result.optDouble("packing_rate_per_kg"))}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                    }
                }
            }
        }
        if(showHistory) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Recent stock movements", fontWeight = FontWeight.Bold)
                    if(stockHistory.length() == 0) Text("No stock movements returned.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                    for(i in 0 until minOf(stockHistory.length(), 30)) {
                        val log = stockHistory.optJSONObject(i) ?: JSONObject()
                        Text("Product #${log.optInt("product_id")} · ${if(log.optInt("change_qty") > 0) "+" else ""}${log.optInt("change_qty")} · ${log.optString("reason")}", fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurface)
                    }
                }
            }
        }
        if(showCreate) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    OutlinedTextField(name, { name = it }, Modifier.fillMaxWidth(), label = { Text("Product name") })
                    OutlinedTextField(sku, { sku = it }, Modifier.fillMaxWidth(), label = { Text("SKU (optional)") })
                    OutlinedTextField(price, { price = it }, Modifier.fillMaxWidth(), label = { Text("Selling price ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    OutlinedTextField(stock, { stock = it }, Modifier.fillMaxWidth(), label = { Text("Opening stock") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                    if(user.optBoolean("is_admin")) {
                        Text("Internal costing and dimensions", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                        OutlinedTextField(supplierCost, { supplierCost = it }, Modifier.fillMaxWidth(), label = { Text("Supplier cost ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(landedCost, { landedCost = it }, Modifier.fillMaxWidth(), label = { Text("Landed cost ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(inboundShipping, { inboundShipping = it }, Modifier.fillMaxWidth(), label = { Text("Inbound shipping ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        OutlinedTextField(markupPercent, { markupPercent = it }, Modifier.fillMaxWidth(), label = { Text("Markup %") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            OutlinedTextField(lengthCm, { lengthCm = it }, Modifier.weight(1f), label = { Text("L cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            OutlinedTextField(widthCm, { widthCm = it }, Modifier.weight(1f), label = { Text("W cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            OutlinedTextField(heightCm, { heightCm = it }, Modifier.weight(1f), label = { Text("H cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        }
                        OutlinedTextField(weightKg, { weightKg = it }, Modifier.fillMaxWidth(), label = { Text("Actual weight kg") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                    }
                    Button(onClick = { runTask("Product added") {
                        val payload = JSONObject().put("name", name).put("sku", sku).put("selling_price", price.toDouble()).put("stock", stock.toInt())
                        if(user.optBoolean("is_admin")) {
                            payload.put("supplier_cost", supplierCost.toDouble()).put("cost", landedCost.toDouble())
                                .put("inbound_shipping_cost", inboundShipping.toDouble()).put("markup_percent", markupPercent.toDouble())
                                .put("length_cm", lengthCm.toDouble()).put("width_cm", widthCm.toDouble()).put("height_cm", heightCm.toDouble())
                                .put("actual_weight_kg", weightKg.toDouble())
                        }
                        withContext(Dispatchers.IO) { api.createProduct(payload) }
                        rows = withContext(Dispatchers.IO) { api.products() }; showCreate = false; name = ""; sku = ""; price = ""; stock = "0"
                    } }, enabled = api.writesAllowed() && ProductInputValidator.validate(ProductDraft(name, price.toDoubleOrNull() ?: -1.0, stock.toIntOrNull() ?: -1)) == null &&
                        (!user.optBoolean("is_admin") || listOf(supplierCost, landedCost, inboundShipping, markupPercent, lengthCm, widthCm, heightCm, weightKg).all { (it.toDoubleOrNull() ?: -1.0) >= 0.0 })) { Text("Save product") }
                }
            }
        }
        if(filteredProducts.isEmpty()) item { EmptyCard(if(rows.length() == 0) "No products found." else "No products match your search.") }
        items(filteredProducts) { product ->
            val id = product.optInt("id")
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(18.dp)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    if(product.optBoolean("has_image")) ProductPhoto(api, id)
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(product.optString("name"), Modifier.weight(1f), fontWeight = FontWeight.Bold)
                        Text("₦" + String.format("%,.0f", product.optDouble("selling_price")), color = Green, fontWeight = FontWeight.Bold)
                    }
                    Text("SKU: ${product.optString("sku", "—")} · In stock: ${product.optInt("stock")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    TextButton(onClick = { detailProduct = product }) { Text("View product details") }
                    Row {
                        TextButton(onClick = { photoProductId = id; photoPicker.launch("image/*") }, enabled = api.writesAllowed()) { Text(if(product.optBoolean("has_image")) "Replace photo" else "Add photo") }
                        TextButton(onClick = { editId = if(editId == id) null else id; editName = product.optString("name"); editSku = product.optString("sku"); editPrice = product.optDouble("selling_price").toString(); editSupplierCost = product.optDouble("supplier_cost").toString(); editLandedCost = product.optDouble("cost").toString(); editInboundShipping = product.optDouble("inbound_shipping_cost").toString(); editMarkup = product.optDouble("markup_percent").toString(); editLength = product.optDouble("length_cm").toString(); editWidth = product.optDouble("width_cm").toString(); editHeight = product.optDouble("height_cm").toString(); editWeight = product.optDouble("actual_weight_kg").toString() }, enabled = api.writesAllowed()) { Text("Edit") }
                    }
                    TextButton(onClick = { deleteId = id }, enabled = api.writesAllowed()) { Text("Delete product", color = MaterialTheme.colorScheme.error) }
                    if(editId == id) {
                        OutlinedTextField(editName, { editName = it }, Modifier.fillMaxWidth(), label = { Text("Product name") })
                        OutlinedTextField(editSku, { editSku = it }, Modifier.fillMaxWidth(), label = { Text("SKU") })
                        OutlinedTextField(editPrice, { editPrice = it }, Modifier.fillMaxWidth(), label = { Text("Selling price ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        if(user.optBoolean("is_admin")) {
                            OutlinedTextField(editSupplierCost, { editSupplierCost = it }, Modifier.fillMaxWidth(), label = { Text("Supplier cost ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            OutlinedTextField(editLandedCost, { editLandedCost = it }, Modifier.fillMaxWidth(), label = { Text("Landed cost ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            OutlinedTextField(editInboundShipping, { editInboundShipping = it }, Modifier.fillMaxWidth(), label = { Text("Inbound shipping ₦") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            OutlinedTextField(editMarkup, { editMarkup = it }, Modifier.fillMaxWidth(), label = { Text("Markup %") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                OutlinedTextField(editLength, { editLength = it }, Modifier.weight(1f), label = { Text("L cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                                OutlinedTextField(editWidth, { editWidth = it }, Modifier.weight(1f), label = { Text("W cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                                OutlinedTextField(editHeight, { editHeight = it }, Modifier.weight(1f), label = { Text("H cm") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                            }
                            OutlinedTextField(editWeight, { editWeight = it }, Modifier.fillMaxWidth(), label = { Text("Actual weight kg") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        }
                        Row {
                            TextButton(onClick = { editId = null }) { Text("Cancel") }
                            Button(onClick = { runTask("Product updated") {
                                withContext(Dispatchers.IO) { api.updateProduct(id, JSONObject().put("name", editName).put("sku", editSku).put("selling_price", editPrice.toDouble()).apply {
                                    if(user.optBoolean("is_admin")) {
                                        put("supplier_cost", editSupplierCost.toDouble()); put("cost", editLandedCost.toDouble())
                                        put("inbound_shipping_cost", editInboundShipping.toDouble()); put("markup_percent", editMarkup.toDouble())
                                        put("length_cm", editLength.toDouble()); put("width_cm", editWidth.toDouble())
                                        put("height_cm", editHeight.toDouble()); put("actual_weight_kg", editWeight.toDouble())
                                    }
                                }) }
                                rows = withContext(Dispatchers.IO) { api.products() }; editId = null
                            } }, enabled = api.writesAllowed() && editName.isNotBlank() && (editPrice.toDoubleOrNull() ?: -1.0) >= 0 && (!user.optBoolean("is_admin") || listOf(editSupplierCost, editLandedCost, editInboundShipping, editMarkup, editLength, editWidth, editHeight, editWeight).all { (it.toDoubleOrNull() ?: -1.0) >= 0.0 })) { Text("Save changes") }
                        }
                    }
                    if(adjustId == id) {
                        OutlinedTextField(change, { change = it }, Modifier.fillMaxWidth(), label = { Text("Change quantity (+/-)") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number))
                        OutlinedTextField(reason, { reason = it }, Modifier.fillMaxWidth(), label = { Text("Reason") })
                        Row {
                            TextButton(onClick = { adjustId = null }) { Text("Cancel") }
                            Button(onClick = { runTask("Stock updated") {
                                withContext(Dispatchers.IO) { api.adjustStock(id, change.toInt(), reason) }
                                rows = withContext(Dispatchers.IO) { api.products() }; adjustId = null; change = ""
                            } }, enabled = api.writesAllowed() && (change.toIntOrNull() ?: 0) != 0) { Text("Apply adjustment") }
                        }
                    } else TextButton(onClick = { adjustId = id; change = "" }, enabled = api.writesAllowed()) { Text("Adjust stock") }
                }
            }
        }
        item { OutlinedButton(onClick = { runTask(null) { rows = withContext(Dispatchers.IO) { api.products() } } }) { Text("Refresh products") } }
    }
    detailProduct?.let { product ->
        val productId = product.optInt("id")
        AlertDialog(
            onDismissRequest = { detailProduct = null },
            title = { Text(product.optString("name", "Product details")) },
            text = {
                Column(
                    Modifier.fillMaxWidth().heightIn(max = 480.dp).verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    if(product.optBoolean("has_image")) ProductPhoto(api, productId)
                    Metric("SKU", product.optString("sku").ifBlank { "—" }, Modifier.fillMaxWidth())
                    Metric("Selling price", naira(product.optDouble("selling_price")), Modifier.fillMaxWidth())
                    Metric("Available stock", product.optInt("stock").toString(), Modifier.fillMaxWidth())
                    Metric("Stock status", when {
                        product.optInt("stock") <= 0 -> "Out of stock"
                        product.optInt("stock") <= 4 -> "Low stock"
                        else -> "In stock"
                    }, Modifier.fillMaxWidth())
                    Metric("Dimensions", "${product.optDouble("length_cm")} × ${product.optDouble("width_cm")} × ${product.optDouble("height_cm")} cm", Modifier.fillMaxWidth())
                    Metric("Actual weight", "${product.optDouble("actual_weight_kg")} kg", Modifier.fillMaxWidth())
                    Metric("Volume", "${product.optDouble("cbm")} CBM", Modifier.fillMaxWidth())
                    Metric("Volumetric weight", "${product.optDouble("volumetric_kg")} kg", Modifier.fillMaxWidth())
                    if(user.optBoolean("is_admin")) {
                        Divider()
                        Text("Internal costing · administrator only", fontWeight = FontWeight.SemiBold)
                        Metric("Supplier cost", naira(product.optDouble("supplier_cost")), Modifier.fillMaxWidth())
                        Metric("Inbound shipping", naira(product.optDouble("inbound_shipping_cost")), Modifier.fillMaxWidth())
                        Metric("Landed cost", naira(product.optDouble("cost")), Modifier.fillMaxWidth())
                        Metric("Markup", "${product.optDouble("markup_percent")}% ", Modifier.fillMaxWidth())
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { detailProduct = null }) { Text("Close") }
            }
        )
    }
    if(deleteId != null) {
        AlertDialog(
            onDismissRequest = { deleteId = null },
            title = { Text("Delete this product?") },
            text = { Text("The server will reject deletion if this product has sales, stock history or remaining stock. This action cannot be undone.") },
            confirmButton = {
                TextButton(onClick = {
                    val targetId = deleteId!!
                    deleteId = null
                    runTask("Product deleted") {
                        withContext(Dispatchers.IO) { api.deleteProduct(targetId) }
                        rows = withContext(Dispatchers.IO) { api.products() }
                    }
                }, enabled = api.writesAllowed()) { Text("Delete", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { deleteId = null }) { Text("Cancel") } }
        )
    }
}

@Composable
private fun ReportsPage(api: OmaApi, runTask: (String?, suspend () -> Unit) -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var reportType by remember { mutableStateOf("sales") }
    var salesReport by remember { mutableStateOf<JSONObject?>(null) }
    var listReport by remember { mutableStateOf(JSONArray()) }
    var startDate by remember { mutableStateOf("") }
    var endDate by remember { mutableStateOf("") }
    var reportLoading by remember { mutableStateOf(false) }
    var reportError by remember { mutableStateOf<String?>(null) }
    fun load() {
        scope.launch {
            reportLoading = true
            reportError = null
            try {
                if(reportType == "sales") {
                    val result = withContext(Dispatchers.IO) { api.reportSales(startDate, endDate) }
                    salesReport = result
                } else {
                    val result = withContext(Dispatchers.IO) {
                        if(reportType == "inventory") api.reportInventory() else api.reportShipping()
                    }
                    listReport = result
                }
            } catch (error: Exception) {
                reportError = NativeNetworkErrorPolicy.message(error) ?: error.message ?: "Could not load this report."
            } finally {
                reportLoading = false
            }
        }
    }
    LaunchedEffect(Unit) { load() }
    LazyColumn(Modifier.fillMaxSize().testTag("reports_list"), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Text("Business reports", fontSize = 25.sp, fontWeight = FontWeight.Bold)
            Text("Live reporting data from the OmaSales server", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
            Row {
                listOf("sales" to "Sales", "inventory" to "Inventory", "shipping" to "Shipping").forEach { (key, label) ->
                    TextButton(onClick = { reportType = key; load() }) { Text(if(reportType == key) "✓ $label" else label) }
                }
            }
        }
        if(reportError != null) {
            item { Text(reportError!!, Modifier.fillMaxWidth().testTag("reports_error"), color = MaterialTheme.colorScheme.error, fontSize = 12.sp) }
        }
        if(reportType == "sales") {
            item {
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                    Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                        Text("Date range (YYYY-MM-DD)", fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
                        OutlinedTextField(startDate, { startDate = it }, Modifier.fillMaxWidth(), label = { Text("Start date") }, singleLine = true)
                        OutlinedTextField(endDate, { endDate = it }, Modifier.fillMaxWidth(), label = { Text("End date") }, singleLine = true)
                        Text("Leave both blank to use the server's default 30-day period.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                        Button(onClick = { load() }, enabled = !reportLoading && ((startDate.isBlank() && endDate.isBlank()) || (startDate.length == 10 && endDate.length == 10))) { Text(if(reportLoading) "Loading…" else "Apply date range") }
                    }
                }
            }
            if(salesReport == null && reportLoading) item { LoadingCard() } else if(salesReport != null) {
                val totals = salesReport!!.optJSONObject("totals") ?: JSONObject()
                item { Metric("Sales subtotal", naira(totals.optDouble("subtotal")), Modifier.fillMaxWidth()) }
                item { Metric("Estimated shipping", naira(totals.optDouble("estimated_shipping")), Modifier.fillMaxWidth()) }
                item { Metric("Actual shipping", naira(totals.optDouble("actual_shipping")), Modifier.fillMaxWidth()) }
                item { Metric("Total sales", naira(totals.optDouble("total")), Modifier.fillMaxWidth()) }
                item { Text("${salesReport!!.optJSONArray("sales")?.length() ?: 0} transactions · ${salesReport!!.optString("start_date")} to ${salesReport!!.optString("end_date")}", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp) }
            }
        } else {
            if(listReport.length() == 0 && reportLoading) item { LoadingCard() } else if(listReport.length() == 0 && reportError == null) item { EmptyCard("No records returned for this report.") }
            items(listReport.length()) { index ->
                val row = listReport.optJSONObject(index) ?: JSONObject()
                if(reportType == "inventory") {
                    Metric(row.optString("name"), "Stock ${row.optInt("stock")} · Price ${naira(row.optDouble("selling_price"))}", Modifier.fillMaxWidth())
                } else {
                    Metric(row.optString("customer_name", "Sale #${row.optInt("sale_id")}"), "${row.optString("batch_name")} · Actual shipping ${naira(row.optDouble("actual_shipping_cost"))}", Modifier.fillMaxWidth())
                }
            }
        }
        item {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedButton(onClick = { load() }) { Text("Refresh report") }
                OutlinedButton(
                    onClick = { printReport(context, "OmaSales ${reportType.replaceFirstChar { it.uppercase() }} report", buildReportHtml(reportType, salesReport, listReport)) },
                    enabled = if(reportType == "sales") salesReport != null else listReport.length() > 0
                ) { Text("Print") }
                Button(onClick = { runTask("CSV exported to Downloads/OmaSales") {
                    val csv = if(reportType == "sales") {
                        val rows = salesReport?.optJSONArray("sales") ?: JSONArray()
                        buildString {
                            appendLine("Order ID,Date,Customer,Subtotal,Paid,Balance,Payment status,Order status")
                            for(i in 0 until rows.length()) {
                                val sale = rows.optJSONObject(i) ?: JSONObject()
                                appendLine(listOf(sale.optString("order_id"), sale.optString("sale_date"), sale.optString("customer_name"),
                                    sale.optDouble("subtotal_amount"), sale.optDouble("amount_paid"), sale.optDouble("product_balance"),
                                    sale.optString("payment_status"), sale.optString("order_status")).joinToString(",") { csvCell(it.toString()) })
                            }
                        }
                    } else if(reportType == "inventory") {
                        buildString {
                            appendLine("Product,SKU,Stock,Selling price")
                            for(i in 0 until listReport.length()) {
                                val product = listReport.optJSONObject(i) ?: JSONObject()
                                appendLine(listOf(product.optString("name"), product.optString("sku"), product.optInt("stock"), product.optDouble("selling_price")).joinToString(",") { csvCell(it.toString()) })
                            }
                        }
                    } else {
                        buildString {
                            appendLine("Sale ID,Customer,Batch,Batch status,Estimated shipping,Actual shipping,Shipping settled")
                            for(i in 0 until listReport.length()) {
                                val row = listReport.optJSONObject(i) ?: JSONObject()
                                appendLine(listOf(row.optInt("sale_id"), row.optString("customer_name"), row.optString("batch_name"), row.optString("batch_status"), row.optDouble("estimated_shipping_cost"), row.optDouble("actual_shipping_cost"), row.optBoolean("shipping_payment_settled")).joinToString(",") { csvCell(it.toString()) })
                            }
                        }
                    }
                    val filename = "omasales-${reportType}-${System.currentTimeMillis()}.csv"
                    withContext(Dispatchers.IO) { saveCsvToDownloads(context, filename, csv) }
                } }, enabled = if(reportType == "sales") salesReport != null else listReport.length() > 0) { Text("Export CSV") }
            }
        }
    }
}

@Composable
internal fun SettingsPage(api: OmaApi, user: JSONObject, runTask: (String?, suspend () -> Unit) -> Unit, darkTheme: Boolean, onThemeChanged: (Boolean) -> Unit, onStaff: () -> Unit, onUsernameChanged: (String) -> Unit) {
    val context = LocalContext.current
    var profile by remember { mutableStateOf<JSONObject?>(null) }
    val avatarPicker = rememberLauncherForActivityResult(ActivityResultContracts.GetContent()) { uri ->
        if(uri != null) runTask("Profile photo updated") {
            val bytes = withContext(Dispatchers.IO) { context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: error("Could not read selected photo.") }
            require(bytes.size <= 4 * 1024 * 1024) { "Profile photo must be 4 MB or smaller." }
            withContext(Dispatchers.IO) { api.updateProfile(user.optString("username"), Base64.encodeToString(bytes, Base64.NO_WRAP)) }
            profile = withContext(Dispatchers.IO) { api.profile() }
        }
    }
    var settings by remember { mutableStateOf<JSONObject?>(null) }
    var notificationInfo by remember { mutableStateOf<JSONObject?>(null) }
    var businessName by remember { mutableStateOf("") }
    var businessPhone by remember { mutableStateOf("") }
    var businessAddress by remember { mutableStateOf("") }
    var packingRate by remember { mutableStateOf("1115") }
    var biometricEnabled by remember { mutableStateOf(api.hasBiometricCredential()) }
    var biometricMaterial by remember { mutableStateOf(api.hasBiometricMaterial()) }
    var accountUsername by remember { mutableStateOf(user.optString("username")) }
    var currentPassword by remember { mutableStateOf("") }
    var newPassword by remember { mutableStateOf("") }
    var clearCounts by remember { mutableStateOf(false) }
    var clearConfirmation by remember { mutableStateOf("") }
    LaunchedEffect(Unit) {
        runTask(null) {
            settings = withContext(Dispatchers.IO) { api.settings() }
            profile = withContext(Dispatchers.IO) { api.profile() }
            businessName = settings?.optString("business_name").orEmpty()
            businessPhone = settings?.optString("business_phone").orEmpty()
            businessAddress = settings?.optString("business_address").orEmpty()
            packingRate = settings?.optDouble("shipping_rate_per_kg", 1115.0)?.toString() ?: "1115"
        }
    }
    LazyColumn(Modifier.fillMaxSize().testTag("settings_list"), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item { Text("Workspace settings", fontSize = 25.sp, fontWeight = FontWeight.Bold); Text("Account and business information", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp) }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Row(Modifier.fillMaxWidth().padding(14.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    if(profile?.optBoolean("has_profile_photo") == true) ProfilePhoto(api, user.optInt("id")) else Box(Modifier.size(54.dp).background(Color(0xFFE6EFE9), RoundedCornerShape(50)), contentAlignment = Alignment.Center) { Text(user.optString("username").take(1).uppercase(), color = DeepGreen, fontWeight = FontWeight.Bold) }
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        UserIdentityLabel(
                            username = user.optString("username"),
                            role = user.optString("role"),
                            isAdmin = user.optBoolean("is_admin"),
                            isPrimaryAdmin = user.optBoolean("is_primary_admin"),
                            supportingText = "Your account"
                        )
                        Row {
                            TextButton(onClick = { avatarPicker.launch("image/*") }) { Text("Change photo") }
                            if(profile?.optBoolean("has_profile_photo") == true) TextButton(onClick = { runTask("Profile photo removed") {
                                withContext(Dispatchers.IO) { api.updateProfile(user.optString("username"), "") }
                                profile = withContext(Dispatchers.IO) { api.profile() }
                            } }) { Text("Remove") }
                        }
                    }
                }
            }
        }
        if(settings != null) {
            item { Metric("Current business", settings!!.optString("business_name", "Oma Group"), Modifier.fillMaxWidth()) }
            if(user.optBoolean("is_admin")) item {
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                    Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Company profile", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                        OutlinedTextField(businessName, { businessName = it }, Modifier.fillMaxWidth(), label = { Text("Business name") })
                        OutlinedTextField(businessPhone, { businessPhone = it }, Modifier.fillMaxWidth(), label = { Text("Business phone") })
                        OutlinedTextField(businessAddress, { businessAddress = it }, Modifier.fillMaxWidth(), label = { Text("Business address") })
                        OutlinedTextField(packingRate, { packingRate = it }, Modifier.fillMaxWidth(), label = { Text("Packing rate per kg (₦)") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal))
                        Button(onClick = { runTask("Company settings saved") {
                            val payload = JSONObject().put("business_name", businessName).put("business_phone", businessPhone)
                                .put("business_address", businessAddress).put("shipping_rate_per_kg", packingRate.toDouble())
                            settings = withContext(Dispatchers.IO) { api.updateSettings(payload) }
                        } }, enabled = businessName.isNotBlank() && (packingRate.toDoubleOrNull() ?: -1.0) >= 0) { Text("Save company settings") }
                    }
                }
            } else item { Metric("Business phone", settings!!.optString("business_phone", "Not set"), Modifier.fillMaxWidth()) }
        }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Text("Push notification diagnostics", fontWeight = FontWeight.Bold)
                    Button(onClick = { runTask("Notification diagnostics refreshed") {
                        notificationInfo = withContext(Dispatchers.IO) { api.notificationDiagnostic() }
                    } }) { Text("Check notification health") }
                    notificationInfo?.let { info ->
                        Text("Firebase configured: ${if(info.optBoolean("firebase_configured")) "Yes" else "No"}", fontSize = 12.sp)
                        Text("Registered devices: ${info.optJSONArray("devices")?.length() ?: 0}", fontSize = 12.sp)
                        Text("Pending notifications: ${info.optInt("pending_outbox")} · Failed: ${info.optInt("failed_outbox")}", fontSize = 12.sp)
                    }
                }
            }
        }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Row(Modifier.fillMaxWidth().padding(15.dp), verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Appearance", fontWeight = FontWeight.Bold)
                        Text(if(darkTheme) "Dark theme" else "Light theme", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    }
                    Switch(checked = darkTheme, onCheckedChange = onThemeChanged, modifier = Modifier.semantics { contentDescription = "Appearance theme" })
                }
            }
        }
        if(biometricMaterial) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Biometric sign-in", fontWeight = FontWeight.Bold)
                    Text("Your device credential is encrypted with Android Keystore. Enable this only on a device you personally control.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    OutlinedButton(onClick = {
                        val next = !biometricEnabled
                        biometricEnabled = next
                        api.setBiometricEnabled(next)
                    }) { Text(if(biometricEnabled) "Disable biometric sign-in" else "Enable biometric sign-in") }
                }
            }
        }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Account username", fontWeight = FontWeight.Bold)
                    OutlinedTextField(accountUsername, { accountUsername = it }, Modifier.fillMaxWidth(), label = { Text("Username") }, singleLine = true)
                    Button(onClick = { runTask("Username updated") {
                        val result = withContext(Dispatchers.IO) { api.changeUsername(accountUsername.trim()) }
                        onUsernameChanged(result.optString("username"))
                    } }, enabled = accountUsername.isNotBlank() && accountUsername.trim() != user.optString("username")) { Text("Update username") }
                }
            }
        }
        item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Change password", fontWeight = FontWeight.Bold, fontSize = 17.sp)
                    OutlinedTextField(currentPassword, { currentPassword = it }, Modifier.fillMaxWidth(), label = { Text("Current password") }, visualTransformation = PasswordVisualTransformation())
                    OutlinedTextField(newPassword, { newPassword = it }, Modifier.fillMaxWidth(), label = { Text("New password (8+ characters)") }, visualTransformation = PasswordVisualTransformation())
                    Button(onClick = { runTask("Password changed") {
                        withContext(Dispatchers.IO) { api.changePassword(currentPassword, newPassword) }
                        currentPassword = ""; newPassword = ""; biometricMaterial = false; biometricEnabled = false
                    } }, enabled = currentPassword.isNotBlank() && newPassword.length >= 8) { Text("Update password") }
                }
            }
        }
        if(user.optBoolean("is_admin")) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.errorContainer)) {
                Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Clear test data", fontWeight = FontWeight.Bold)
                    Text("Permanently removes sales, payments, stock history, shipping batches, deliveries and freight rates. Products and staff accounts are retained. This cannot be undone.", color = MaterialTheme.colorScheme.onErrorContainer, fontSize = 11.sp)
                    OutlinedButton(onClick = { clearCounts = true }, enabled = api.writesAllowed()) { Text("Review data to be cleared") }
                    if (clearCounts) {
                        Text("This operation removes all sales, payments, stock movements, shipping batches, deliveries and courier/monthly freight rates. Products and staff accounts are retained. The server enforces administrator access and the exact confirmation phrase.", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        OutlinedTextField(clearConfirmation, { clearConfirmation = it }, Modifier.fillMaxWidth(), label = { Text("Type DELETE ALL TEST DATA") }, singleLine = true)
                        Button(onClick = { runTask("Test data cleared") {
                            withContext(Dispatchers.IO) { api.clearTestData(clearConfirmation) }
                            clearCounts = false
                            clearConfirmation = ""
                            settings = withContext(Dispatchers.IO) { api.settings() }
                        } }, enabled = api.writesAllowed() && clearConfirmation == "DELETE ALL TEST DATA") { Text("Permanently clear test data") }
                    }
                }
            }
        }
        item { Metric("App build", "${BuildConfig.VERSION_NAME} · Android API ${Build.VERSION.SDK_INT}", Modifier.fillMaxWidth()) }
        if(user.optBoolean("is_admin")) item { Button(onClick = onStaff, modifier = Modifier.fillMaxWidth()) { Text("Manage staff accounts") } }
    }
}

@Composable
internal fun StaffPage(api: OmaApi, user: JSONObject, runTask: (String?, suspend () -> Unit) -> Unit) {
    var users by remember { mutableStateOf(JSONArray()) }
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }
    var role by remember { mutableStateOf("staff") }
    var showAudit by remember { mutableStateOf(false) }
    var resetUserId by remember { mutableStateOf<Int?>(null) }
    var resetPassword by remember { mutableStateOf("") }
    var auditRows by remember { mutableStateOf(JSONArray()) }
    LaunchedEffect(Unit) { runTask(null) { users = withContext(Dispatchers.IO) { api.users() } } }
    LazyColumn(Modifier.fillMaxSize().testTag("staff_list"), contentPadding = PaddingValues(18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
        item {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text("Staff accounts", Modifier.weight(1f), fontSize = 25.sp, fontWeight = FontWeight.Bold)
                TextButton(onClick = { showAudit = !showAudit; if(showAudit) runTask(null) { auditRows = withContext(Dispatchers.IO) { api.auditLog() } } }) { Text(if(showAudit) "Hide audit" else "Audit log") }
            }
        }
        if(showAudit && user.optBoolean("is_admin")) item {
            Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Text("Recent administrative activity", fontWeight = FontWeight.Bold)
                    if(auditRows.length() == 0) Text("No audit records returned.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                    for(index in 0 until minOf(auditRows.length(), 40)) {
                        val event = auditRows.optJSONObject(index) ?: JSONObject()
                        Text("${event.optString("created_at")} · ${event.optString("username")} · ${event.optString("action")} · ${event.optString("outcome")}", color = MaterialTheme.colorScheme.onSurface, fontSize = 10.sp)
                    }
                }
            }
        }
        if(!user.optBoolean("is_admin")) item { EmptyCard("Admin access is required to manage staff.") } else {
            item {
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) {
                    Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Create staff account", fontWeight = FontWeight.Bold)
                        OutlinedTextField(username, { username = it }, Modifier.fillMaxWidth(), label = { Text("Username") })
                        OutlinedTextField(password, { password = it }, Modifier.fillMaxWidth(), label = { Text("Temporary password (8+ characters)") })
                        Row { TextButton(onClick = { role = "staff" }) { Text(if(role=="staff") "✓ Staff" else "Staff") }; TextButton(onClick = { role = "admin" }) { Text(if(role=="admin") "✓ Admin" else "Admin") } }
                        Button(onClick = { runTask("Staff account created") {
                            withContext(Dispatchers.IO) { api.createUser(username, password, role) }
                            users = withContext(Dispatchers.IO) { api.users() }; username = ""; password = ""
                        } }, enabled = username.isNotBlank() && password.length >= 8) { Text("Create account") }
                    }
                }
            }
            items(users.length()) { i ->
                val item = users.optJSONObject(i) ?: JSONObject()
                Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface), shape = RoundedCornerShape(16.dp)) {
                    Column(Modifier.fillMaxWidth().padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            if(item.optBoolean("has_profile_photo")) ProfilePhoto(api, item.optInt("id"))
                            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                UserIdentityLabel(
                                    username = item.optString("username"),
                                    role = item.optString("role"),
                                    isAdmin = item.optBoolean("is_admin"),
                                    isPrimaryAdmin = item.optBoolean("is_primary_admin"),
                                    supportingText = if(item.optBoolean("is_active")) "Active account" else "Inactive account"
                                )
                            }
                        }
                        if(!item.optBoolean("is_primary_admin") && item.optInt("id") != user.optInt("id")) {
                            Row {
                                TextButton(onClick = { runTask("Staff account updated") {
                                    withContext(Dispatchers.IO) { api.updateUser(item.optInt("id"), JSONObject().put("is_active", !item.optBoolean("is_active"))) }
                                    users = withContext(Dispatchers.IO) { api.users() }
                                } }) { Text(if(item.optBoolean("is_active")) "Deactivate" else "Reactivate") }
                                TextButton(onClick = { runTask("Staff role updated") {
                                    withContext(Dispatchers.IO) { api.updateUser(item.optInt("id"), JSONObject().put("role", if(item.optString("role") == "admin") "staff" else "admin")) }
                                    users = withContext(Dispatchers.IO) { api.users() }
                                } }) { Text(if(item.optString("role") == "admin") "Make staff" else "Promote admin") }
                                TextButton(onClick = { resetUserId = item.optInt("id"); resetPassword = "" }) { Text("Reset password") }
                            }
                            if(resetUserId == item.optInt("id")) {
                                OutlinedTextField(resetPassword, { resetPassword = it }, Modifier.fillMaxWidth(),
                                    label = { Text("New temporary password (8+ characters)") },
                                    visualTransformation = PasswordVisualTransformation(), singleLine = true)
                                Row {
                                    Button(onClick = { runTask("Staff password reset; their other sessions are invalidated") {
                                        withContext(Dispatchers.IO) { api.updateUser(item.optInt("id"), JSONObject().put("password", resetPassword)) }
                                        resetUserId = null; resetPassword = ""
                                    } }, enabled = resetPassword.length >= 8) { Text("Save new password") }
                                    TextButton(onClick = { resetUserId = null; resetPassword = "" }) { Text("Cancel") }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun ProfilePhoto(api: OmaApi, userId: Int) {
    var bitmap by remember(userId) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(userId) {
        bitmap = withContext(Dispatchers.IO) {
            api.userAvatar(userId)?.let { bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
        }
    }
    if(bitmap != null) {
        Image(bitmap!!.asImageBitmap(), contentDescription = "Staff profile photo", modifier = Modifier.size(54.dp).clip(RoundedCornerShape(50)), contentScale = ContentScale.Crop)
    }
}


private fun htmlEscape(value: String): String = value
    .replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
    .replace("\"", "&quot;").replace("'", "&#39;")

private fun buildReportHtml(type: String, salesReport: JSONObject?, rows: JSONArray): String {
    val title = "OmaSales ${type.replaceFirstChar { it.uppercase() }} Report"
    val headings: List<String>
    val body = StringBuilder()
    if(type == "sales") {
        val sales = salesReport?.optJSONArray("sales") ?: JSONArray()
        headings = listOf("Order", "Date", "Customer", "Subtotal", "Paid", "Balance", "Payment", "Order status")
        for(i in 0 until sales.length()) {
            val sale = sales.optJSONObject(i) ?: JSONObject()
            val cells = listOf(sale.optString("order_id"), sale.optString("sale_date"), sale.optString("customer_name"),
                naira(sale.optDouble("subtotal_amount")), naira(sale.optDouble("amount_paid")),
                naira(sale.optDouble("product_balance")), sale.optString("payment_status"), sale.optString("order_status"))
            body.append("<tr>").append(cells.joinToString("") { "<td>${htmlEscape(it)}</td>" }).append("</tr>")
        }
    } else if(type == "inventory") {
        headings = listOf("Product", "SKU", "Stock", "Selling price")
        for(i in 0 until rows.length()) {
            val p = rows.optJSONObject(i) ?: JSONObject()
            val cells = listOf(p.optString("name"), p.optString("sku"), p.optInt("stock").toString(), naira(p.optDouble("selling_price")))
            body.append("<tr>").append(cells.joinToString("") { "<td>${htmlEscape(it)}</td>" }).append("</tr>")
        }
    } else {
        headings = listOf("Sale", "Customer", "Batch", "Batch status", "Estimated shipping", "Actual shipping", "Settled")
        for(i in 0 until rows.length()) {
            val item = rows.optJSONObject(i) ?: JSONObject()
            val cells = listOf(item.optInt("sale_id").toString(), item.optString("customer_name"), item.optString("batch_name"),
                item.optString("batch_status"), naira(item.optDouble("estimated_shipping_cost")),
                naira(item.optDouble("actual_shipping_cost")), if(item.optBoolean("shipping_payment_settled")) "Yes" else "No")
            body.append("<tr>").append(cells.joinToString("") { "<td>${htmlEscape(it)}</td>" }).append("</tr>")
        }
    }
    val range = if(type == "sales" && salesReport != null) "<p>${htmlEscape(salesReport.optString("start_date"))} to ${htmlEscape(salesReport.optString("end_date"))}</p>" else ""
    return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body{font-family:Arial,sans-serif;color:#18251f;padding:24px}
        h1{color:#08734a;font-size:22px}p{color:#58665f;font-size:12px}
        table{border-collapse:collapse;width:100%;font-size:10px}
        th{background:#08734a;color:#fff;text-align:left}
        th,td{border:1px solid #d9e2dc;padding:7px;vertical-align:top}
        tr:nth-child(even){background:#f3f7f4}
        </style></head><body><h1>${htmlEscape(title)}</h1>${range}
        <table><thead><tr>${headings.joinToString("") { "<th>${htmlEscape(it)}</th>" }}</tr></thead>
        <tbody>${body}</tbody></table></body></html>
    """.trimIndent()
}

private fun printReport(context: android.content.Context, title: String, html: String) {
    val manager = context.getSystemService(android.content.Context.PRINT_SERVICE) as PrintManager
    val webView = WebView(context)
    webView.settings.javaScriptEnabled = false
    webView.webViewClient = object : WebViewClient() {
        override fun onPageFinished(view: WebView, url: String?) {
            val adapter = view.createPrintDocumentAdapter(title)
            manager.print(
                title,
                adapter,
                PrintAttributes.Builder()
                    .setMediaSize(PrintAttributes.MediaSize.ISO_A4)
                    .setResolution(PrintAttributes.Resolution("omasales_print", "OmaSales print", 300, 300))
                    .setMinMargins(PrintAttributes.Margins.NO_MARGINS)
                    .build()
            )
        }
    }
    webView.loadDataWithBaseURL(null, html, "text/html", "UTF-8", null)
}

private fun csvCell(value: String): String = "\"" + value.replace("\"", "\"\"") + "\""

private fun saveCsvToDownloads(context: android.content.Context, filename: String, content: String) {
    val values = ContentValues().apply {
        put(MediaStore.MediaColumns.DISPLAY_NAME, filename)
        put(MediaStore.MediaColumns.MIME_TYPE, "text/csv")
        put(MediaStore.MediaColumns.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/OmaSales")
    }
    val uri = context.contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
        ?: error("Could not create the CSV export.")
    context.contentResolver.openOutputStream(uri)?.use { it.write(content.toByteArray(Charsets.UTF_8)) }
        ?: error("Could not write the CSV export.")
}

@Composable
private fun ProductThumbnail(api: OmaApi, productId: Int, hasImage: Boolean) {
    var bitmap by remember(productId) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(productId, hasImage) {
        bitmap = if(hasImage) withContext(Dispatchers.IO) {
            api.productImage(productId)?.let { bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
        } else null
    }
    if(bitmap != null) {
        Image(bitmap!!.asImageBitmap(), contentDescription = "Product thumbnail",
            modifier = Modifier.size(44.dp).clip(RoundedCornerShape(9.dp)), contentScale = ContentScale.Crop)
    } else {
        Box(Modifier.size(44.dp).clip(RoundedCornerShape(9.dp)).background(MaterialTheme.colorScheme.surfaceVariant),
            contentAlignment = Alignment.Center) { Text("OMA", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 9.sp, fontWeight = FontWeight.Bold) }
    }
}

@Composable
private fun ProductPhoto(api: OmaApi, productId: Int) {
    var bitmap by remember(productId) { mutableStateOf<Bitmap?>(null) }
    LaunchedEffect(productId) {
        bitmap = withContext(Dispatchers.IO) {
            api.productImage(productId)?.let { bytes -> BitmapFactory.decodeByteArray(bytes, 0, bytes.size) }
        }
    }
    if(bitmap != null) {
        Image(bitmap!!.asImageBitmap(), contentDescription = "Product photograph", modifier = Modifier.fillMaxWidth().height(150.dp), contentScale = ContentScale.Crop)
    }
}

@Composable
private fun Metric(
    label: String,
    value: String,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null
) {
    Card(
        modifier,
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        shape = OmaDesignTokens.cardShape,
        border = androidx.compose.foundation.BorderStroke(1.dp, MaterialTheme.colorScheme.outlineVariant)
    ) {
        Row(
            Modifier.fillMaxWidth().padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                Text(label, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp, fontWeight = FontWeight.Medium)
                Text(value, color = MaterialTheme.colorScheme.onSurface, fontSize = 20.sp, fontWeight = FontWeight.Bold)
            }
            if (icon != null) {
                Box(
                    Modifier.size(36.dp)
                        .clip(OmaDesignTokens.navigationIconShape)
                        .background(MaterialTheme.colorScheme.primaryContainer),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(
                        imageVector = icon,
                        contentDescription = null,
                        tint = MaterialTheme.colorScheme.primary,
                        modifier = Modifier.size(21.dp)
                    )
                }
            }
        }
    }
}

@Composable
private fun EmptyCard(message: String) {
    Card(colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface)) { Text(message, Modifier.padding(18.dp), color = MaterialTheme.colorScheme.onSurfaceVariant) }
}
@Composable
private fun LoadingCard() { Box(Modifier.fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator() } }
@Composable
private fun MessageStrip(message: String, isError: Boolean, dismiss: () -> Unit) {
    Row(Modifier.fillMaxWidth().background(if(isError) Color(0xFFFFE9E7) else Color(0xFFE6F4EB)).padding(10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(message, Modifier.weight(1f), color = if(isError) Color(0xFF9B2C22) else DeepGreen, fontSize = 12.sp)
        TextButton(onClick = dismiss) { Text("×") }
    }
}

private fun JSONArray.findProduct(id: Int): JSONObject? {
    for(i in 0 until length()) { val p = optJSONObject(i); if(p?.optInt("id") == id) return p }
    return null
}
private fun naira(value: Double): String = "₦" + String.format("%,.0f", value)
