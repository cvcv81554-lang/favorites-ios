package com.favlib.tv.ui.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.Radius

// The watch cards are built on ui/components/Cards.kt (MediaCard, Badge, CardText); only the loading grid lives here.

/** Eight flat boxes in the 4-column grid while a tab is computed (no shimmer: cheap on a weak TV). */
@Composable
fun GridSkeleton(modifier: Modifier = Modifier, columns: Int = 4, gap: Dp = 16.dp) {
    Column(modifier, verticalArrangement = Arrangement.spacedBy(gap)) {
        repeat(2) {
            Row(horizontalArrangement = Arrangement.spacedBy(gap)) {
                repeat(columns) {
                    Column(Modifier.weight(1f).background(Fav.surface, Radius.card)) {
                        Box(Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(Fav.surface2, Radius.card))
                        Box(Modifier.padding(12.dp).fillMaxWidth(0.7f).height(14.dp).background(Fav.surface2, Radius.badge))
                        Box(Modifier.padding(start = 12.dp, bottom = 14.dp).fillMaxWidth(0.45f).height(12.dp).background(Fav.surface2, Radius.badge))
                    }
                }
            }
        }
    }
}
