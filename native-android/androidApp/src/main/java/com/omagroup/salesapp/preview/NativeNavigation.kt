package com.omagroup.salesapp.preview

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Assessment
import androidx.compose.material.icons.rounded.Home
import androidx.compose.material.icons.rounded.Inventory2
import androidx.compose.material.icons.rounded.LocalShipping
import androidx.compose.material.icons.rounded.People
import androidx.compose.material.icons.rounded.Settings
import androidx.compose.material.icons.rounded.ShoppingCart
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp

/** Top-level destinations are modelled independently from the Activity shell. */
internal enum class Page(val title: String) {
    HOME("Overview"),
    SALES("Sales"),
    CUSTOMERS("Customers"),
    PRODUCTS("Products"),
    SHIPPING("Shipping"),
    DELIVERIES("Deliveries"),
    OPERATIONS("More"),
    STAFF("Staff"),
    REPORTS("Reports"),
    SETTINGS("Settings")
}

@Composable
internal fun PageNavigationIcon(page: Page, selected: Boolean) {
    val icon: ImageVector = when (page) {
        Page.HOME -> Icons.Rounded.Home
        Page.SALES -> Icons.Rounded.ShoppingCart
        Page.CUSTOMERS -> Icons.Rounded.People
        Page.PRODUCTS -> Icons.Rounded.Inventory2
        Page.SHIPPING -> Icons.Rounded.LocalShipping
        Page.DELIVERIES -> Icons.Rounded.Inventory2
        Page.OPERATIONS, Page.SETTINGS, Page.STAFF -> Icons.Rounded.Settings
        Page.REPORTS -> Icons.Rounded.Assessment
    }
    val background = if (selected) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant
    val tint = if (selected) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant
    Box(
        Modifier.size(36.dp).clip(OmaDesignTokens.navigationIconShape).background(background),
        contentAlignment = Alignment.Center
    ) {
        Icon(imageVector = icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
    }
}
