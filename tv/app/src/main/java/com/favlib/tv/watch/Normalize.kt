package com.favlib.tv.watch

import java.time.LocalDate
import java.time.YearMonth

// Text normalisation helpers ported from FavCore/Sanitize.swift (norm / normTitle) and the 18+ gate (AgeGate.swift).

private val NON_ALNUM = Regex("[^\\p{L}\\p{N}]+")
private val SPACES = Regex("\\s+")

/** Lowercased, trimmed, single spaces (search / compare). Port of iOS `norm`. */
fun norm(s: String): String = s.lowercase().trim().replace(SPACES, " ")

/** Letters and digits only, separated by one space. Port of iOS `normTitle`. */
fun normTitle(s: String): String = s.lowercase().replace(NON_ALNUM, " ").trim()

/** "http://…" → "https://…" (iOS `httpsRef`). */
fun httpsRef(s: String): String = if (s.startsWith("http://")) "https://" + s.substring(7) else s

private val AGE_RE = Regex("^(\\d{4})(?:-(\\d{1,2}))?(?:-(\\d{1,2}))?(?:$|[T\\s])")

/**
 * 18+ gate (iOS `minorRec`): true when the birth date says under 18 or cannot be understood.
 * Missing dates are blocked. Partial dates use the worst case (year only = 31 Dec).
 */
fun isMinorBirth(birth: String, today: LocalDate = LocalDate.now()): Boolean {
    val s = birth.trim()
    if (s.isEmpty()) return true
    val m = AGE_RE.find(s) ?: return true
    val y = m.groupValues[1].toIntOrNull() ?: return true
    if (y < 1) return true
    val mo = m.groups[2]?.value?.toIntOrNull() ?: 12
    if (mo < 1 || mo > 12) return true
    val last = try { YearMonth.of(y, mo).lengthOfMonth() } catch (e: Exception) { return true }
    val d = m.groups[3]?.value?.toIntOrNull() ?: last
    if (d < 1 || d > last) return true
    val ty = today.year
    val tm = today.monthValue
    val td = today.dayOfMonth
    // birth in the future = invalid
    if (y > ty || (y == ty && (mo > tm || (mo == tm && d > td)))) return true
    var age = ty - y
    // 1 January = the source knows the year only: the worst case there too
    if (tm < mo || (tm == mo && td < d) || (mo == 1 && d == 1 && !(tm == 12 && td == 31))) age -= 1
    return age < 18
}
