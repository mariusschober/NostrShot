package com.nostrpost.app.composer

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.media.MediaQuality

@Composable
internal fun qualityName(mode: MediaQuality) = stringResource(when (mode) {
    MediaQuality.ORIGINAL -> R.string.quality_original
    MediaQuality.ADAPTIVE -> R.string.quality_adaptive
    MediaQuality.EFFICIENT -> R.string.quality_efficient
})

@Composable
internal fun QualityPicker(
    mode: MediaQuality, onSelect: (MediaQuality) -> Unit, size: String? = null,
    enabled: Boolean = true, video: Boolean? = null
) {
    var open by remember { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Box {
        Surface(onClick = { open = true }, enabled = enabled, shape = CircleShape,
            color = colors.primary.copy(alpha = .10f), contentColor = colors.primary) {
            Row(Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                val label = qualityName(mode)
                Text(if (size == null) label else stringResource(R.string.quality_size, label, size),
                    Modifier.weight(1f, fill = false), style = MaterialTheme.typography.labelLarge,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Icon(painterResource(R.drawable.ic_down), null, Modifier.padding(start = 5.dp).size(14.dp))
            }
        }
        DropdownMenu(expanded = open && enabled, onDismissRequest = { open = false },
            shape = MaterialTheme.shapes.extraLarge) {
            MediaQuality.entries.forEach { option ->
                val detail = when (option) {
                    MediaQuality.ORIGINAL -> R.string.quality_detail_original
                    MediaQuality.ADAPTIVE -> when (video) {
                        true -> R.string.quality_video_adaptive
                        false -> R.string.quality_photo_adaptive
                        null -> R.string.quality_detail_adaptive
                    }
                    MediaQuality.EFFICIENT -> when (video) {
                        true -> R.string.quality_video_efficient
                        false -> R.string.quality_photo_efficient
                        null -> R.string.quality_detail_efficient
                    }
                }
                DropdownMenuItem(text = {
                    Column {
                        Text(qualityName(option), color = if (option == mode) colors.primary else colors.onSurface)
                        Text(stringResource(detail), style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant)
                    }
                }, trailingIcon = { if (option == mode) Text("✓", color = colors.primary) },
                    onClick = {
                        open = false
                        if (mode != option) onSelect(option)
                    })
            }
        }
    }
}
