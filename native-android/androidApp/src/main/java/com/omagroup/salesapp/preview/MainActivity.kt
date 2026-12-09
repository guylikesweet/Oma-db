package com.omagroup.salesapp.preview

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AccountBalanceWallet
import androidx.compose.material.icons.rounded.ArrowForward
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.MoreHoriz
import androidx.compose.material.icons.rounded.PointOfSale
import androidx.compose.material.icons.rounded.ReceiptLong
import androidx.compose.material.icons.rounded.TrendingUp
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.omagroup.salesapp.shared.AppDestination
import com.omagroup.salesapp.shared.LoginInputValidator
import com.omagroup.salesapp.shared.OmaSalesEnvironment

private val OmaGreen = Color(0xFF08734A)
private val DeepGreen = Color(0xFF064D35)
private val OmaOrange = Color(0xFFF28A35)
private val Ink = Color(0xFF18251F)
private val Muted = Color(0xFF718078)
private val Canvas = Color(0xFFF5F8F6)
private val Border = Color(0xFFE6ECE8)

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.statusBarColor = android.graphics.Color.rgb(245, 248, 246)
        window.navigationBarColor = android.graphics.Color.rgb(245, 248, 246)
        window.decorView.systemUiVisibility =
            android.view.View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or
                android.view.View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR

        setContent {
            OmaTheme {
                OmaSalesApp()
            }
        }
    }
}

@Composable
private fun OmaTheme(content: @Composable () -> Unit) {
    MaterialTheme(
        colorScheme = lightColorScheme(
            primary = OmaGreen,
            onPrimary = Color.White,
            secondary = OmaOrange,
            background = Canvas,
            surface = Color.White,
            onSurface = Ink,
            onSurfaceVariant = Muted
        ),
        content = content
    )
}

@Composable
private fun OmaSalesApp() {
    var showSplash by remember { mutableStateOf(true) }
    var signedInPreview by remember { mutableStateOf(false) }
    var selectedDestination by remember { mutableStateOf(AppDestination.HOME) }

    androidx.compose.runtime.LaunchedEffect(Unit) {
        kotlinx.coroutines.delay(850)
        showSplash = false
    }

    Surface(modifier = Modifier.fillMaxSize(), color = Canvas) {
        AnimatedContent(
            targetState = when {
                showSplash -> "splash"
                !signedInPreview -> "login"
                else -> "home"
            },
            transitionSpec = { fadeIn() togetherWith fadeOut() },
            label = "app-screen"
        ) { screen ->
            when (screen) {
                "splash" -> SplashScreen()
                "login" -> LoginScreen(onPreview = { signedInPreview = true })
                else -> HomeScreen(
                    selected = selectedDestination,
                    onSelect = { selectedDestination = it },
                    onExit = { signedInPreview = false }
                )
            }
        }
    }
}

@Composable
private fun BrandMark(modifier: Modifier = Modifier, compact: Boolean = false) {
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(if (compact) 9.dp else 12.dp)
    ) {
        Box(
            modifier = Modifier
                .size(if (compact) 42.dp else 54.dp)
                .clip(RoundedCornerShape(if (compact) 13.dp else 17.dp))
                .background(Brush.linearGradient(listOf(OmaGreen, DeepGreen))),
            contentAlignment = Alignment.Center
        ) {
            Text("O", color = Color.White, fontSize = if (compact) 25.sp else 32.sp, fontWeight = FontWeight.Black)
            Box(
                modifier = Modifier
                    .size(9.dp)
                    .clip(CircleShape)
                    .background(OmaOrange)
                    .align(Alignment.BottomEnd)
                    .padding(2.dp)
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy((-2).dp)) {
            Text("OMA", fontSize = if (compact) 20.sp else 25.sp, fontWeight = FontWeight.Black, color = DeepGreen, letterSpacing = 2.sp)
            Text("SALES", fontSize = if (compact) 9.sp else 10.sp, fontWeight = FontWeight.Bold, color = OmaOrange, letterSpacing = 3.2.sp)
        }
    }
}

@Composable
private fun SplashScreen() {
    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(Brush.verticalGradient(listOf(Color(0xFFF9FCFA), Color(0xFFEAF4EE)))),
        contentAlignment = Alignment.Center
    ) {
        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(18.dp)) {
            BrandMark()
            Text("Business, in better motion.", color = Muted, fontSize = 14.sp, fontWeight = FontWeight.Medium)
            Box(Modifier.width(42.dp).height(3.dp).clip(CircleShape).background(OmaOrange))
        }
        Text(
            "A PREVIEW OF WHAT'S NEXT",
            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 44.dp),
            color = Muted,
            fontSize = 9.sp,
            letterSpacing = 2.sp,
            fontWeight = FontWeight.Bold
        )
    }
}

@Composable
private fun LoginScreen(onPreview: () -> Unit) {
    var username by remember { mutableStateOf("") }
    var password by remember { mutableStateOf("") }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 24.dp, end = 24.dp, top = 42.dp, bottom = 34.dp),
        verticalArrangement = Arrangement.spacedBy(18.dp)
    ) {
        item { BrandMark() }
        item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Spacer(Modifier.height(24.dp))
                Text("A clearer view
of your business.", fontSize = 34.sp, lineHeight = 39.sp, fontWeight = FontWeight.Bold, color = Ink)
                Text("Your sales, products and operations — brought together in one calm workspace.", color = Muted, fontSize = 15.sp, lineHeight = 23.sp)
            }
        }
        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(26.dp),
                colors = CardDefaults.cardColors(containerColor = Color.White),
                elevation = CardDefaults.cardElevation(defaultElevation = 2.dp)
            ) {
                Column(Modifier.padding(22.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Text("Welcome back", fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Ink)
                        Box(Modifier.size(7.dp).clip(CircleShape).background(OmaOrange))
                    }
                    Text("The sign-in connection is the next integration step. This build is a visual prototype.", color = Muted, fontSize = 12.sp, lineHeight = 18.sp)
                    OutlinedTextField(
                        value = username,
                        onValueChange = { username = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        label = { Text("Staff username") },
                        shape = RoundedCornerShape(15.dp)
                    )
                    OutlinedTextField(
                        value = password,
                        onValueChange = { password = it },
                        modifier = Modifier.fillMaxWidth(),
                        singleLine = true,
                        visualTransformation = PasswordVisualTransformation(),
                        label = { Text("Password") },
                        shape = RoundedCornerShape(15.dp)
                    )
                    Button(
                        onClick = onPreview,
                        modifier = Modifier.fillMaxWidth().height(54.dp),
                        shape = RoundedCornerShape(16.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = DeepGreen),
                    ) {
                        Text("Explore dashboard preview", fontWeight = FontWeight.Bold)
                        Spacer(Modifier.width(8.dp))
                        Icon(Icons.Rounded.ArrowForward, contentDescription = null, modifier = Modifier.size(18.dp))
                    }
                    Text("Preview only · no credentials are sent or stored", color = Muted, fontSize = 11.sp)
                }
            }
        }
        item {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.size(8.dp).clip(CircleShape).background(OmaOrange))
                Text("Designed for the way your team works.", color = DeepGreen, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
        }
    }
}

@Composable
private fun HomeScreen(
    selected: AppDestination,
    onSelect: (AppDestination) -> Unit,
    onExit: () -> Unit
) {
    Scaffold(
        contentWindowInsets = WindowInsets.navigationBars,
        bottomBar = {
            NavigationBar(containerColor = Color.White) {
                NavigationBarItem(
                    selected = selected == AppDestination.HOME,
                    onClick = { onSelect(AppDestination.HOME) },
                    icon = { Icon(Icons.Rounded.TrendingUp, contentDescription = null) },
                    label = { Text("Overview") }
                )
                NavigationBarItem(
                    selected = selected == AppDestination.SALES,
                    onClick = { onSelect(AppDestination.SALES) },
                    icon = { Icon(Icons.Rounded.PointOfSale, contentDescription = null) },
                    label = { Text("Sales") }
                )
                NavigationBarItem(
                    selected = selected == AppDestination.PRODUCTS,
                    onClick = { onSelect(AppDestination.PRODUCTS) },
                    icon = { Icon(Icons.Rounded.Inventory2, contentDescription = null) },
                    label = { Text("Products") }
                )
                NavigationBarItem(
                    selected = selected == AppDestination.MORE,
                    onClick = { onSelect(AppDestination.MORE) },
                    icon = { Icon(Icons.Rounded.MoreHoriz, contentDescription = null) },
                    label = { Text("More") }
                )
            }
        }
    ) { insets ->
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 20.dp, end = 20.dp, top = 18.dp, bottom = insets.calculateBottomPadding() + 18.dp),
            verticalArrangement = Arrangement.spacedBy(17.dp)
        ) {
            item {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween, modifier = Modifier.fillMaxWidth()) {
                    BrandMark(compact = true)
                    Box(
                        modifier = Modifier.clip(RoundedCornerShape(50)).background(Color(0xFFFFF1E5)).padding(horizontal = 11.dp, vertical = 7.dp)
                    ) {
                        Text("PREVIEW MODE", color = Color(0xFFB85D17), fontSize = 9.sp, fontWeight = FontWeight.Bold, letterSpacing = 1.sp)
                    }
                }
            }
            item {
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    Text("Good morning", color = Muted, fontSize = 13.sp)
                    Text(destinationTitle(selected), color = Ink, fontSize = 28.sp, fontWeight = FontWeight.Bold)
                    Text("Here’s the pulse of your business today.", color = Muted, fontSize = 13.sp)
                }
            }
            item {
                Card(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(25.dp),
                    colors = CardDefaults.cardColors(containerColor = DeepGreen)
                ) {
                    Column(Modifier.padding(21.dp), verticalArrangement = Arrangement.spacedBy(15.dp)) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("TODAY'S SALES", color = Color(0xFFB8D7C6), fontSize = 10.sp, letterSpacing = 1.6.sp, fontWeight = FontWeight.Bold)
                            Spacer(Modifier.weight(1f))
                            Icon(Icons.Rounded.TrendingUp, contentDescription = null, tint = Color(0xFF9CE0B7))
                        }
                        Text("₦1,284,500", color = Color.White, fontSize = 31.sp, fontWeight = FontWeight.Bold)
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(7.dp)) {
                            Text("+12.8%", color = Color(0xFFB9F0CD), fontWeight = FontWeight.Bold, fontSize = 12.sp)
                            Text("compared with yesterday", color = Color(0xFFB8D7C6), fontSize = 11.sp)
                        }
                    }
                }
            }
            item {
                Row(horizontalArrangement = Arrangement.spacedBy(11.dp), modifier = Modifier.fillMaxWidth()) {
                    MetricCard("Orders", "38", "Today", Icons.Rounded.ReceiptLong, Modifier.weight(1f))
                    MetricCard("Outstanding", "₦246k", "To collect", Icons.Rounded.AccountBalanceWallet, Modifier.weight(1f))
                }
            }
            item {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text("Recent activity", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Ink)
                    Spacer(Modifier.weight(1f))
                    Text("SAMPLE DATA", fontSize = 9.sp, letterSpacing = 1.sp, color = Muted, fontWeight = FontWeight.Bold)
                }
            }
            item { ActivityRow("New sale recorded", "Order #OMA-2048 · 12:42 PM", "₦84,000") }
            item { ActivityRow("Payment received", "Customer payment · 11:18 AM", "₦35,000") }
            item { ActivityRow("Stock updated", "Product inventory · 10:06 AM", "24 units") }
            item {
                Button(
                    onClick = onExit,
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFE8EFEB), contentColor = DeepGreen),
                    shape = RoundedCornerShape(14.dp)
                ) { Text("Return to welcome screen") }
            }
        }
    }
}

private fun destinationTitle(destination: AppDestination): String = when (destination) {
    AppDestination.HOME -> "Business overview"
    AppDestination.SALES -> "Sales workspace"
    AppDestination.PRODUCTS -> "Product catalogue"
    AppDestination.MORE -> "More tools"
}

@Composable
private fun MetricCard(title: String, value: String, caption: String, icon: androidx.compose.ui.graphics.vector.ImageVector, modifier: Modifier = Modifier) {
    Card(
        modifier = modifier,
        shape = RoundedCornerShape(21.dp),
        colors = CardDefaults.cardColors(containerColor = Color.White),
        elevation = CardDefaults.cardElevation(defaultElevation = 1.dp)
    ) {
        Column(Modifier.padding(15.dp), verticalArrangement = Arrangement.spacedBy(9.dp)) {
            Icon(icon, contentDescription = null, tint = OmaGreen, modifier = Modifier.size(19.dp))
            Text(value, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = Ink)
            Text(title, fontSize = 12.sp, color = Ink, fontWeight = FontWeight.SemiBold)
            Text(caption, fontSize = 10.sp, color = Muted)
        }
    }
}

@Composable
private fun ActivityRow(title: String, detail: String, amount: String) {
    Row(
        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(17.dp)).background(Color.White).padding(15.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box(Modifier.size(38.dp).clip(CircleShape).background(Color(0xFFEAF4EE)), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.ReceiptLong, contentDescription = null, tint = OmaGreen, modifier = Modifier.size(19.dp))
        }
        Spacer(Modifier.width(11.dp))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(title, fontWeight = FontWeight.SemiBold, fontSize = 12.sp, color = Ink)
            Text(detail, fontSize = 10.sp, color = Muted)
        }
        Text(amount, fontSize = 12.sp, fontWeight = FontWeight.Bold, color = DeepGreen)
    }
}
