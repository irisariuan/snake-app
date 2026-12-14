package com.ariuan.snake

/*
 * The policy list as a tree: folders can be in folders. Same rules as the
 * Mac app (SnakeKit PolicyList.swift: treeSequence, apply, moveRow), so a
 * list looks and moves the same on every client. Folder.parent says which
 * folder a folder is in; Folder.at places a folder that holds no policies
 * (snake-core config.Folder).
 */

/** One row of the policy list: a folder's header or a policy. */
sealed interface PolicyRow {
    data class FolderRow(val name: String) : PolicyRow
    data class PolicyItem(val id: Int) : PolicyRow
}

/** The folder a row is in (null: the top level). */
fun Config.parentOf(row: PolicyRow): String? = when (row) {
    is PolicyRow.PolicyItem -> policies.firstOrNull { it.id == row.id }?.folder?.takeIf { it.isNotEmpty() && folder(it) != null }
    is PolicyRow.FolderRow -> folder(row.name)?.parent?.takeIf { it.isNotEmpty() && it != row.name && folder(it) != null }
}

/** How deep a row sits (0: the top level), for indenting it. */
fun Config.depthOf(row: PolicyRow): Int = parentOf(row)?.let { folderChain(it).size } ?: 0

/** True when `name` is `ancestor` or inside it, at any depth. */
fun Config.folderIsIn(name: String?, ancestor: String): Boolean =
    name != null && folderChain(name).any { it.name == ancestor }

/** The folders that hold a policy, at any depth. */
private fun Config.foldersWithPolicies(): Set<String> {
    val out = HashSet<String>()
    for (p in policies) folderChain(p.folder).forEach { out += it.name }
    return out
}

/**
 * Every row, open or not, in list order. In one folder, folders and
 * policies sort by where they are: a policy by its place in the order
 * that decides, a folder by its first policy (at any depth) or, empty,
 * by `at`; a folder goes before a policy at the same place.
 */
fun Config.treeSequence(): List<PolicyRow> {
    val index = HashMap<Int, Int>()
    policies.forEachIndexed { i, p -> index.putIfAbsent(p.id, i) }
    val first = HashMap<String, Int>()
    policies.forEachIndexed { i, p -> folderChain(p.folder).forEach { first.putIfAbsent(it.name, i) } }
    val order = HashMap<String, Int>()
    folders.forEachIndexed { i, f -> order.putIfAbsent(f.name, i) }
    fun key(row: PolicyRow): Triple<Int, Int, Int> = when (row) {
        is PolicyRow.PolicyItem -> Triple(index[row.id] ?: 0, 1, 0)
        is PolicyRow.FolderRow -> {
            val at = first[row.name] ?: folder(row.name)?.at ?: policies.size
            Triple(at.coerceIn(0, policies.size), 0, order[row.name] ?: 0)
        }
    }
    val children = HashMap<String, MutableList<PolicyRow>>() // "" = the top level
    for (p in policies) {
        val r = PolicyRow.PolicyItem(p.id)
        children.getOrPut(parentOf(r) ?: "") { ArrayList() } += r
    }
    val seen = HashSet<String>()
    for (f in folders) {
        if (!seen.add(f.name)) continue
        val r = PolicyRow.FolderRow(f.name)
        val p = parentOf(r)
        // A folder in a loop of folders shows at the top level.
        val looped = p != null && folderIsIn(p, f.name)
        children.getOrPut(if (looped) "" else (p ?: "")) { ArrayList() } += r
    }
    val cmp = compareBy<PolicyRow>({ key(it).first }, { key(it).second }, { key(it).third })
    val out = ArrayList<PolicyRow>()
    val visited = HashSet<String>()
    fun walk(parent: String) {
        for (row in (children[parent] ?: emptyList<PolicyRow>()).sortedWith(cmp)) {
            out += row
            if (row is PolicyRow.FolderRow && visited.add(row.name)) walk(row.name)
        }
    }
    walk("")
    return out
}

/** The rows in list order; what is in a closed folder is left out. */
fun Config.policyRows(closed: Set<String> = emptySet()): List<PolicyRow> {
    val rows = ArrayList<PolicyRow>()
    var hiddenUnder: Int? = null // depth of a closed folder being skipped
    for (row in treeSequence()) {
        val d = depthOf(row)
        val h = hiddenUnder
        if (h != null) {
            if (d > h) continue
            hiddenUnder = null
        }
        rows += row
        if (row is PolicyRow.FolderRow && row.name in closed) hiddenUnder = d
    }
    return rows
}

/**
 * Takes a full list order (as treeSequence gives, after a change): the
 * policies follow it, empty folders get their `at`, and the folders are
 * kept in the order their headers show.
 */
fun Config.applySequence(rows: List<PolicyRow>): Config {
    val byId = LinkedHashMap<Int, Policy>()
    policies.forEach { byId.putIfAbsent(it.id, it) }
    val newPolicies = ArrayList<Policy>()
    val placed = HashMap<String, Int>()
    for (row in rows) when (row) {
        is PolicyRow.PolicyItem -> byId.remove(row.id)?.let { newPolicies += it }
        is PolicyRow.FolderRow -> placed[row.name] = newPolicies.size
    }
    newPolicies += policies.filter { byId.containsKey(it.id) }
    val c = copy(policies = newPolicies)
    val has = c.foldersWithPolicies()
    val rank = HashMap<String, Int>()
    rows.forEachIndexed { i, r -> if (r is PolicyRow.FolderRow) rank.putIfAbsent(r.name, i) }
    val fs = c.folders.map { f ->
        // null for none and for the end (the default).
        val at = if (f.name in has) null else placed[f.name]
        f.copy(at = if (at == newPolicies.size) null else at)
    }.withIndex().sortedWith(compareBy({ rank[it.value.name] ?: Int.MAX_VALUE }, { it.index })).map { it.value }
    return c.copy(folders = fs)
}

/** True when a row is inside the folder `name`, at any depth. */
private fun Config.isInside(row: PolicyRow, name: String): Boolean = when (row) {
    is PolicyRow.PolicyItem -> folderIsIn(parentOf(row), name)
    is PolicyRow.FolderRow -> row.name != name && folderIsIn(row.name, name)
}

/**
 * Moves the row at `from` into the gap in front of the row at `to`
 * (`to == rows.size`: the end). `rows` are the rows shown.
 *
 * It lands in the folder of the row below the gap (none at the very
 * end), with two exceptions: right under an empty folder's header it
 * goes into that folder; and right after the last row of its own folder
 * it stays in that folder, unless that is the end of the list. A folder
 * moves with all that is in it and never into itself.
 */
fun Config.moveRow(rows: List<PolicyRow>, from: Int, to: Int): Config {
    if (from !in rows.indices || to !in 0..rows.size || to == from) return this
    val item = rows[from]
    val below = rows.getOrNull(to)
    // The row above the gap, not counting the moved row itself.
    val aboveAt = if (to - 1 == from) from - 1 else to - 1
    val above = rows.getOrNull(aboveAt)
    val full = treeSequence()
    val has = foldersWithPolicies()

    var into: String? = below?.let { parentOf(it) }
    val own = parentOf(item)
    if (above is PolicyRow.FolderRow && above.name !in has && folders.none { it.parent == above.name }) {
        into = above.name // right under an empty folder's header
    } else if (below != null && own != null && above != null) {
        // Right after the last row of its own folder: it stays in it.
        val aboveInOwn = when (above) {
            is PolicyRow.PolicyItem -> folderIsIn(parentOf(above), own)
            is PolicyRow.FolderRow -> folderIsIn(above.name, own)
        }
        if (aboveInOwn && (into == null || !folderIsIn(into, own))) into = own
    }
    if (item is PolicyRow.FolderRow && folderIsIn(into, item.name)) return this

    // The moved rows: the item and, for a folder, all in it.
    val start = full.indexOf(item)
    if (start < 0) return this
    var end = start + 1
    if (item is PolicyRow.FolderRow) while (end < full.size && isInside(full[end], item.name)) end++
    val chunk = full.subList(start, end).toList()
    val rest = full.toMutableList().also { it.subList(start, end).clear() }
    // In front of the row below, else right after the row above and all in it, else the end.
    var at = rest.size
    val bi = below?.let { rest.indexOf(it) } ?: -1
    val ai = above?.let { rest.indexOf(it) } ?: -1
    if (bi >= 0) {
        at = bi
    } else if (ai >= 0) {
        at = ai + 1
        if (above is PolicyRow.FolderRow && into != above.name) while (at < rest.size && isInside(rest[at], above.name)) at++
    }
    rest.addAll(at, chunk)

    val moved = when (item) {
        is PolicyRow.PolicyItem -> copy(policies = policies.map { if (it.id == item.id) it.copy(folder = into ?: "") else it })
        is PolicyRow.FolderRow -> copy(folders = folders.map { if (it.name == item.name) it.copy(parent = into ?: "") else it })
    }
    return moved.applySequence(rest)
}

/**
 * One press of Reorder mode's up or down arrow: the nearest gap above
 * (or below) the row that changes the list, by the rules of moveRow.
 * Down starts after what a folder holds. Returns this when no gap does.
 */
fun Config.stepRow(rows: List<PolicyRow>, i: Int, up: Boolean): Config {
    val r = rows.getOrNull(i) ?: return this
    if (up) {
        for (to in i - 1 downTo 0) {
            val c = moveRow(rows, i, to)
            if (c != this) return c
        }
        return this
    }
    var end = i + 1
    if (r is PolicyRow.FolderRow) while (end < rows.size && isInside(rows[end], r.name)) end++
    // to = end: right under itself (or its folder), which can still change its folder.
    for (to in end..rows.size) {
        val c = moveRow(rows, i, to)
        if (c != this) return c
    }
    return this
}

/** Puts a folder in another one (null: the top level), as its last item. */
fun Config.setParent(name: String, parent: String?): Config {
    if (folder(name) == null || folderIsIn(parent, name)) return this
    val rows = treeSequence()
    val c = copy(folders = folders.map { if (it.name == name) it.copy(parent = parent ?: "") else it })
    val rest = rows.toMutableList()
    val start = rest.indexOf(PolicyRow.FolderRow(name))
    if (start < 0) return c
    var end = start + 1
    while (end < rest.size && isInside(rest[end], name)) end++
    val chunk = rest.subList(start, end).toList()
    rest.subList(start, end).clear()
    var at = rest.size
    if (parent != null) {
        val p = rest.indexOf(PolicyRow.FolderRow(parent))
        if (p >= 0) {
            at = p + 1
            while (at < rest.size && isInside(rest[at], parent)) at++
        }
    }
    rest.addAll(at, chunk)
    return c.applySequence(rest)
}

/** A folder and every folder inside it, at any depth. */
fun Config.folderAndInside(name: String): Set<String> = folders.filter { folderIsIn(it.name, name) }.map { it.name }.toSet()
