package com.omagroup.salesapp.preview

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.Chat
import androidx.compose.material3.FloatingActionButton
import androidx.compose.material3.Icon
import androidx.compose.material3.SmallFloatingActionButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp

@Composable
internal fun TeamChatQuickAccess(
    retracted: Boolean,
    onRestore: () -> Unit,
    onOpen: () -> Unit,
    modifier: Modifier = Modifier
) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.End) {
        AnimatedVisibility(visible = !retracted) {
            FloatingActionButton(
                onClick = onOpen,
                modifier = Modifier.defaultMinSize(minWidth = 152.dp, minHeight = 56.dp)
                    .semantics { contentDescription = "Open Team Chat" }
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp)
                ) {
                    Icon(Icons.Rounded.Chat, contentDescription = null)
                    Text("Team Chat", maxLines = 1)
                }
            }
        }
        AnimatedVisibility(visible = retracted) {
            SmallFloatingActionButton(
                onClick = onRestore,
                modifier = Modifier.semantics { contentDescription = "Restore Team Chat shortcut" }
            ) {
                Icon(Icons.Rounded.Chat, contentDescription = null)
            }
        }
    }
}
