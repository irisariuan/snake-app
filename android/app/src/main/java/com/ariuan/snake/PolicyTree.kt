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

/** Whether a row stays where it is: a policy that follows a router, in that router's folder. */
fun Config.stays(row: PolicyRow): Boolean = parentOf(row)?.let { folder(it)?.from } != null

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

/** The rows shown while `item` moves: the shown rows without it and, for a folder, without all in it. */
fun Config.dropRows(rows: List<PolicyRow>, item: PolicyRow): List<PolicyRow> =
    rows.filter { it != item && !(item is PolicyRow.FolderRow && isInside(it, item.name)) }

/**
 * The levels a row put in the gap in front of `d[gap]` (d from dropRows)
 * can take: from the level of the row below (that row stays where it is)
 * to the level of the row above, one more under a folder's header. Nothing
 * goes in the folder of a router's policies, so not to its level; between two
 * of its rows there is none.
 */
fun Config.dropLevels(d: List<PolicyRow>, gap: Int): IntRange {
    val above = if (gap in 1..d.size) d[gap - 1] else null
    val below = d.getOrNull(gap)
    var top = 0
    if (above != null) {
        top = depthOf(above)
        if (above is PolicyRow.FolderRow) top += 1 // under a folder's header: into it too
    }
    val low = minOf(below?.let { depthOf(it) } ?: 0, top)
    val deepest = if (above is PolicyRow.FolderRow) above.name else above?.let { parentOf(it) }
    if (deepest != null && folder(deepest)?.from != null) top--
    return low..top
}

/**
 * Moves `item` (a folder with all in it) into the gap `gap` of dropRows,
 * `level` levels in: into that folder on the way to the row above the
 * gap. A folder never goes into itself. Same as the Mac's
 * ClientConfig.drop (SnakeKit PolicyList.swift).
 */
fun Config.dropAt(item: PolicyRow, rows: List<PolicyRow>, gap: Int, level: Int): Config {
    val d = dropRows(rows, item)
    if (gap !in 0..d.size || item !in rows || stays(item)) return this
    val levels = dropLevels(d, gap)
    if (levels.isEmpty()) return this
    val lv = level.coerceIn(levels.first, levels.last)
    val above = if (gap > 0) d[gap - 1] else null
    val below = d.getOrNull(gap)
    // The folders from the top level down to the row above.
    val path = above?.let { a ->
        val inner = if (a is PolicyRow.FolderRow) a.name else parentOf(a)
        inner?.let { folderChain(it).asReversed().map { f -> f.name } } ?: emptyList()
    } ?: emptyList()
    val into = if (lv == 0 || lv > path.size) null else path[lv - 1]
    if (item is PolicyRow.FolderRow && folderIsIn(into, item.name)) return this

    // The moved rows, then where they go in the full list: in front of the row below, else at the end.
    val full = treeSequence()
    val start = full.indexOf(item)
    if (start < 0) return this
    var end = start + 1
    if (item is PolicyRow.FolderRow) while (end < full.size && isInside(full[end], item.name)) end++
    val chunk = full.subList(start, end).toList()
    val rest = full.toMutableList().also { it.subList(start, end).clear() }
    val at = below?.let { rest.indexOf(it) }?.takeIf { it >= 0 } ?: rest.size
    rest.addAll(at, chunk)

    val moved = when (item) {
        is PolicyRow.PolicyItem -> copy(policies = policies.map { if (it.id == item.id) it.copy(folder = into ?: "") else it })
        is PolicyRow.FolderRow -> copy(folders = folders.map { if (it.name == item.name) it.copy(parent = into ?: "") else it })
    }
    return moved.applySequence(rest)
}

/**
 * One press of Reorder mode's up or down arrow. The places a row can go
 * are every gap and, in a gap, every level it allows, top to bottom (in
 * one gap the deepest level is nearest the row above). The arrow takes
 * the next place, up or down, that changes the list; this when none does.
 */
fun Config.stepRow(rows: List<PolicyRow>, i: Int, up: Boolean): Config {
    val item = rows.getOrNull(i) ?: return this
    if (stays(item)) return this
    val d = dropRows(rows, item)
    val places = ArrayList<Pair<Int, Int>>()
    for (gap in 0..d.size) for (lv in dropLevels(d, gap).reversed()) places += gap to lv
    // Where it is now: its own gap, at its own level.
    val here = rows.subList(0, i).count { it in d } to depthOf(item)
    var k = places.indexOf(here)
    if (k < 0) k = places.indexOfFirst { it.first == here.first }.coerceAtLeast(0)
    val range = if (up) (k - 1 downTo 0) else (k + 1 until places.size)
    for (n in range) {
        val (gap, lv) = places[n]
        val c = dropAt(item, rows, gap, lv)
        if (c != this) return c
    }
    return this
}

/** Puts a folder in another one (null: the top level), as its last item. */
fun Config.setParent(name: String, parent: String?): Config {
    if (folder(name) == null || folderIsIn(parent, name) || parent?.let { folder(it)?.from } != null) return this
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
