package com.inbox2.app.cloud

/**
 * The person's order of channel icons, the same on every device
 * (`account/channel-order`; iOS `ChannelOrder.swift`, web `accountOrderPref.js`).
 *
 * The list holds stable ids: a domain's public id, or a connected mailbox's provider and address,
 * because its account key differs per device. Channels not in the list (new ones)
 * keep their natural order at the end. Unified is always first.
 */
object ChannelOrder {
    /** [items] in the saved order; unsaved ones keep their place at the end. */
    fun <T> sorted(items: List<T>, ids: List<String>, idOf: (T) -> String): List<T> {
        if (ids.isEmpty()) return items
        val at = ids.withIndex().associate { it.value to it.index }
        return items.sortedBy { at[idOf(it)] ?: Int.MAX_VALUE }   // stable
    }

    /** The list to save once this device's channels are arranged as [arranged]:
     *  channels only another device has keep their place after them. */
    fun merged(arranged: List<String>, ids: List<String>): List<String> =
        arranged + ids.filter { it !in arranged }

    /** The one check: run from a debug build's first use. */
    fun selfCheck() {
        val list = listOf("dom_a", "dom_b", "gmail:mira@orchard.test")
        check(sorted(list, listOf("gmail:mira@orchard.test", "dom_b")) { it } == listOf("gmail:mira@orchard.test", "dom_b", "dom_a"))
        check(sorted(list, emptyList()) { it } == list)
        check(merged(listOf("dom_b", "dom_a"), listOf("dom_a", "imap:tom@shipyard.test", "dom_b")) == listOf("dom_b", "dom_a", "imap:tom@shipyard.test"))
    }
}
