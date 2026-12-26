package com.favlib.tv.player

import kotlinx.serialization.Serializable

/** What the player should play. The watch layer resolves streams for `itemKey` (WatchCache) itself. */
@Serializable
data class PlayRequest(
    val itemKey: String,
    /** seconds; < 0 = resume from history if any */
    val startAt: Double = -1.0,
    /** optional: a specific stream id chosen by the user in WatchItemScreen */
    val streamId: String? = null,
    /** «من البداية»: really from the start, not from his usual place. */
    val fromTop: Boolean = false,
)
