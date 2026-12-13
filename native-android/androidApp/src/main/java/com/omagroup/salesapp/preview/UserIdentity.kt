package com.omagroup.salesapp.preview

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.util.Locale

/** Display-only name normalisation; authentication identifiers remain untouched. */
internal fun displayUsername(raw: String): String {
    val value = raw.trim()
    if (value.isEmpty()) return ""
    return value.replaceFirstChar { first ->
        if (first.isLowerCase()) first.titlecase(Locale.ROOT) else first.toString()
    }
}

internal fun isAdminIdentity(role: String, isAdmin: Boolean, isPrimaryAdmin: Boolean): Boolean =
    isAdmin || isPrimaryAdmin || role.equals("admin", ignoreCase = true)

@Composable
internal fun UserRoleBadge(
    role: String,
    isAdmin: Boolean,
    isPrimaryAdmin: Boolean = false,
    modifier: Modifier = Modifier
) {
    val admin = isAdminIdentity(role, isAdmin, isPrimaryAdmin)
    val label = if (admin) "ADMIN" else "STAFF"
    Surface(
        modifier = modifier.semantics { contentDescription = "$label role badge" },
        shape = RoundedCornerShape(50),
        color = if (admin) MaterialTheme.colorScheme.primaryContainer else MaterialTheme.colorScheme.surfaceVariant,
        contentColor = if (admin) MaterialTheme.colorScheme.onPrimaryContainer else MaterialTheme.colorScheme.onSurfaceVariant,
        border = BorderStroke(
            1.dp,
            if (admin) MaterialTheme.colorScheme.primary.copy(alpha = 0.28f)
            else MaterialTheme.colorScheme.outlineVariant
        )
    ) {
        Text(
            text = label,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
            style = MaterialTheme.typography.labelSmall,
            fontWeight = FontWeight.Bold,
            letterSpacing = if (admin) 0.8.sp else 0.5.sp
        )
    }
}

@Composable
internal fun UserIdentityLabel(
    username: String,
    role: String,
    isAdmin: Boolean,
    isPrimaryAdmin: Boolean = false,
    modifier: Modifier = Modifier,
    supportingText: String? = null,
    nameStyle: TextStyle = MaterialTheme.typography.titleMedium
) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(3.dp)) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)
        ) {
            Text(
                text = displayUsername(username).ifBlank { "Team member" },
                modifier = Modifier.weight(1f, fill = false),
                style = nameStyle,
                fontWeight = FontWeight.SemiBold,
                color = MaterialTheme.colorScheme.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            UserRoleBadge(role, isAdmin, isPrimaryAdmin)
        }
        if (!supportingText.isNullOrBlank()) {
            Text(
                supportingText,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1
            )
        }
    }
}
