package com.favlib.tv.data

// TV-side edits of watch prefs and add-ons (v2). Since v2 these sync back to the phone by the larger
// `prefsUpdated` / `addonsUpdated` stamp (tv/SYNC.md «v2»). UI usage:
//   Graph.watch.setWatchPrefs(prefs.copy(autonext = false))
//   Graph.watch.setAddonOn(url, false)

/** Replaces the watch prefs (stamped; wakes the phone). */
fun WatchStateRepo.setWatchPrefs(p: WatchPrefs) {
    (this as? WatchStore)?.updatePrefs(p)
}

/** Replaces the whole add-on list (stamped; wakes the phone). Blank / duplicate URLs are dropped. */
fun WatchStateRepo.setAddons(list: List<AddonEntry>) {
    (this as? WatchStore)?.updateAddons(list)
}

/** Turns one add-on on or off. */
fun WatchStateRepo.setAddonOn(url: String, on: Boolean) {
    setAddons(addons.value.map { if (it.url == url) it.copy(on = on) else it })
}

/** Removes one add-on. */
fun WatchStateRepo.removeAddon(url: String) {
    setAddons(addons.value.filterNot { it.url == url })
}
