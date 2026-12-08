package com.betterrail.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil3.compose.AsyncImage
import com.betterrail.R
import com.betterrail.ui.theme.Heebo

private val HeroShadow = Shadow(Color.Black.copy(alpha = 0.6f), Offset(0f, 2f), 16f)

/** The trip on a dimmed station photo, styled like the home screen widget (voucher-hero.tsx, without the arrival). */
@Composable
fun TripHero(originName: String, destinationName: String, imageUri: String?, departureTime: String, modifier: Modifier = Modifier) {
    val shape = RoundedCornerShape(22.dp)
    Box(modifier.fillMaxWidth().shadow(6.dp, shape).clip(shape).background(Color.Black)) {
        AsyncImage(imageUri, null, contentScale = ContentScale.Crop, modifier = Modifier.matchParentSize().blur(1.5.dp))
        Box(Modifier.matchParentSize().background(Color.Black.copy(alpha = 0.74f)))
        Column(Modifier.padding(16.dp)) {
            Text(
                originName,
                style = TextStyle(fontFamily = Heebo, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = Color.White, shadow = HeroShadow),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(Modifier.padding(top = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                ArrowCircle(15.dp, 9.dp)
                Text(
                    destinationName,
                    style = TextStyle(fontFamily = Heebo, fontSize = 15.sp, fontWeight = FontWeight.Medium, color = Color.White, shadow = HeroShadow),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(
                departureTime,
                style = TextStyle(fontFamily = Heebo, fontSize = 40.sp, lineHeight = 48.sp, fontWeight = FontWeight.ExtraBold, color = Color.White, shadow = HeroShadow),
                modifier = Modifier.padding(top = 12.dp),
            )
        }
    }
}

/** The white disc with the arrow toward the destination, as the widget draws it. */
@Composable
fun ArrowCircle(size: androidx.compose.ui.unit.Dp, arrow: androidx.compose.ui.unit.Dp) {
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    Box(Modifier.size(size).background(Color.White, CircleShape), contentAlignment = Alignment.Center) {
        // The asset points left, which is forward in right-to-left layouts
        TintedIcon(R.drawable.ic_arrow_left, Color.Black, arrow, Modifier.rotate(if (rtl) 0f else 180f))
    }
}
