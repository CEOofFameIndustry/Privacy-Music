package com.example.privacymusic.ui.theme

import androidx.compose.material3.Typography
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineHeightStyle
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import com.example.privacymusic.R

/** The voice of titles: Geologica (OFL, licence in desktop/assets/fonts). Text itself is in the phone's own font. */
val Display = FontFamily(Font(R.font.geologica_medium, FontWeight.Medium), Font(R.font.geologica_bold, FontWeight.Bold))

/** A title in the display face. Lines sit close together, as big letters need. */
fun title(size: Int, weight: FontWeight = FontWeight.Bold) = TextStyle(fontFamily = Display, fontWeight = weight, fontSize = size.sp, lineHeight = 1.12.em, letterSpacing = (-0.02).em)

// Every Text without a style of its own is a bodyLarge: its line height follows its size (it used to be 24 sp for any
// size, which tore two-line titles apart) and letters are not spaced out.
private val base = TextStyle(fontFamily = FontFamily.Default, letterSpacing = 0.sp, lineHeight = 1.32.em, lineHeightStyle = LineHeightStyle(LineHeightStyle.Alignment.Center, LineHeightStyle.Trim.None))

val Typography = Typography(
    headlineLarge = title(32), headlineMedium = title(28), headlineSmall = title(22),
    titleLarge = title(21), titleMedium = title(17), titleSmall = title(15),
    bodyLarge = base.copy(fontSize = 16.sp), bodyMedium = base.copy(fontSize = 14.sp), bodySmall = base.copy(fontSize = 12.sp),
    labelLarge = base.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold), labelMedium = base.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
    labelSmall = base.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium),
)
