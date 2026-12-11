package com.favlib.tv

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import com.favlib.tv.data.DataModule
import com.favlib.tv.data.DemoData
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.ui.FavTvApp
import com.favlib.tv.ui.theme.FavTheme

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // CI screenshots only: fill an empty TV with a neutral demo library and open a given screen.
        if (intent?.getBooleanExtra("demo", false) == true) {
            val lib = Graph.library
            if (lib.snapshot.value.performers.isEmpty() && lib is LibraryStore) lib.replaceSnapshot(DemoData.snapshot())
            DemoLaunch.active = true
            DemoLaunch.route = intent?.getStringExtra("route")
        }
        setContent {
            CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Rtl) {
                FavTheme { FavTvApp() }
            }
        }
    }

    override fun onStart() { super.onStart(); DataModule.onForeground(this) }
    override fun onStop() { DataModule.onBackground(this); super.onStop() }
}
