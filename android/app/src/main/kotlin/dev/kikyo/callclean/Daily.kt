package dev.kikyo.callclean

import java.time.ZonedDateTime

fun nextRun(now: ZonedDateTime, minute: Int): ZonedDateTime {
    require(minute in 0..1439)
    val time = java.time.LocalTime.of(minute / 60, minute % 60)
    val today = now.toLocalDate().atTime(time).atZone(now.zone)
    return if (today.isAfter(now)) today else now.toLocalDate().plusDays(1).atTime(time).atZone(now.zone)
}
