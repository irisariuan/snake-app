package com.ariuan.snake

/**
 * A new list in its editor. There are two kinds: rules for sites, and, from
 * before version 2.1, rules for the MITM tab. The page shows them together,
 * and a new list can change from one to the other.
 */
data class OpenList(
    /** The same text, read as each kind. null: not read as that one. */
    val rules: RuleListDraft? = null,
    val mitm: MitmListDraft? = null,
    val isMitm: Boolean = false,
    /** Something was typed before it changed its kind. */
    val typed: Boolean = false,
) {
    /** What the editor starts with. */
    val asRules: RuleListDraft get() = rules ?: RuleListDraft(RuleList(name = ""))
    val asMitm: MitmListDraft get() = mitm ?: MitmListDraft(MitmList(name = ""))

    /**
     * The same as a list of the other kind, with what was typed so far. text:
     * the rules in the editor; null: too many to edit, so they are as they
     * were read.
     */
    fun changed(name: String, source: String, text: String?): OpenList {
        val was = if (isMitm) asMitm.list.text else asRules.list.text
        // Once something was typed, what was read is no longer the same text.
        val same = text == null || text == was
        val now = text ?: was
        val typed = typed || !same || name != (if (isMitm) asMitm.list.name else asRules.list.name) || source != (if (isMitm) asMitm.list.source else asRules.list.source)
        return if (isMitm) {
            val read = rules?.takeIf { same }
                // As they are, also those that are no rules for sites: the editor says which.
                ?: RuleListDraft(RuleList(name = "", domains = if (now.isEmpty()) emptyList() else now.lines()))
            OpenList(read.copy(list = read.list.copy(name = name, source = source)), mitm?.takeIf { same }, false, typed)
        } else {
            val read = mitm?.takeIf { same }
                ?: MitmListDraft(MitmList(name = "", lines = now.lines().map { it.trim() }.filter { it.isNotEmpty() }))
            OpenList(rules?.takeIf { same }, read.copy(list = read.list.copy(name = name, source = source)), true, typed)
        }
    }

    companion object {
        /**
         * Reads the text of a new list, whichever kind it is. Nothing is saved.
         * readMitm null: lists for the MITM tab cannot be saved.
         */
        suspend fun read(
            text: String,
            name: String,
            source: String?,
            readRules: suspend (String) -> RuleListImport,
            readMitm: (suspend (String) -> MitmListImport)?,
        ): OpenList {
            val sites = outcomeOf { readRules(text) }
            val left = sites.getOrNull()?.leftOutCount ?: Int.MAX_VALUE
            // All of it is rules for sites, or it says itself what it is.
            val tab = if (readMitm == null || left == 0 || isHiss(text)) null else outcomeOf { readMitm(text) }.getOrNull()
            val lines = tab?.let { MitmListDraft.of(it, name, source.orEmpty()) }
            val rules = if (lines == null) sites.getOrThrow() else sites.getOrNull()
            return OpenList(rules?.let { RuleListDraft.of(it, name, source) }, lines, isMitm = tab != null && tab.leftOutCount < left)
        }
    }
}
