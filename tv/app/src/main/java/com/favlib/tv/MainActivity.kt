package com.favlib.tv

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import com.favlib.tv.data.DataModule
import com.favlib.tv.ui.FavTvApp
import com.favlib.tv.ui.theme.FavTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                FavTheme { FavTvApp() }
            }
        }
    }

    override fun onStart() { super.onStart(); DataModule.onForeground(this) }
    override fun onStop() { DataModule.onBackground(this); super.onStop() }
}
