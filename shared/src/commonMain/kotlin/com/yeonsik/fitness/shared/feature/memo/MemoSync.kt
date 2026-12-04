package com.yeonsik.fitness.shared.feature.memo

import kotlinx.datetime.LocalDate
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import kotlin.time.Instant

/** The existing Memo RPC is shared with Android's Room adapter. */
object MemoProtocol {
    const val FUNCTION = "sync_fitness_data_v1"
    val tables = listOf("devices", "workout_records", "workout_exercises", "workout_sets", "meal_records", "weight_records")

    fun request(changes: String, cursors: String, limit: Int): String {
        require(limit in 1..500)
        return buildJsonObject {
            put("p_changes", Json.parseToJsonElement(changes).jsonObject)
            put("p_cursors", Json.parseToJsonElement(cursors).jsonObject)
            put("p_limit", limit)
        }.toString()
    }
}

@Serializable
data class MemoRecord(
    val id: String, val day: String, val kind: String, val title: String,
    val seconds: Int = 0, val sets: Int = 0, val volumeKg: Double = 0.0, val kg: Double = 0.0,
    val calories: Double? = null, val protein: Double? = null, val carbs: Double? = null,
    val fat: Double? = null, val bpm: Double? = null
) {
    internal val table get() = when (kind) {
        "weight" -> "weight_records"
        "meal" -> "meal_records"
        else -> "workout_records"
    }
    internal val key get() = "$table:$id"
}

@Serializable
private data class Snapshot(val account: String, val records: List<MemoRecord>)

private fun JsonObject.text(key: String) = get(key)?.jsonPrimitive?.contentOrNull
private fun JsonObject.number(key: String) = get(key)?.jsonPrimitive?.doubleOrNull
private val visibleTables = setOf("workout_records", "meal_records", "weight_records")

private fun JsonObject.record(table: String): MemoRecord? {
    if (text("deleted_at") != null) return null
    val id = getValue("id").jsonPrimitive.content.lowercase()
    val day = LocalDate.parse(getValue("date").jsonPrimitive.content).toString()
    return when (table) {
        "meal_records" -> MemoRecord(id, day, "meal", text("menu").orEmpty(), calories = number("calories"),
            protein = number("protein_grams"), carbs = number("carbs_grams"), fat = number("fat_grams"))
        "weight_records" -> MemoRecord(id, day, "weight", "체중", kg = requireNotNull(number("weight_kg")))
        else -> {
            val meta = get("metadata") as? JsonObject
            MemoRecord(id, day, text("workout_type") ?: "other", text("exercise_name").orEmpty(),
                seconds = number("duration_seconds")?.toInt() ?: 0,
                sets = meta?.number("completed_sets")?.toInt() ?: 0,
                volumeKg = meta?.number("volume_kg") ?: number("total_volume_kg") ?: 0.0,
                bpm = number("average_heart_rate"))
        }
    }
}

/**
 * One exchange per manual refresh. Pull a complete owner snapshot before planning writes.
 * Only publish finished summaries and weights supplied by the host. A missing local row is
 * never a deletion request. A failed exchange leaves the previous cache intact.
 */
class MemoExchange(private val account: String, private val owner: String, private val device: String,
                   private val local: List<MemoRecord>) {
    private val rows = mutableMapOf<String, JsonObject>()
    private var cursors = JsonObject(emptyMap())
    private var reading = true
    private var batches = emptyList<List<MemoRecord>>()
    private var clock = ""
    private var calls = 0
    var written = 0
        private set
    var conflicts = 0
        private set

    fun functionName() = MemoProtocol.FUNCTION

    @Throws(Exception::class)
    fun cached(raw: String): List<MemoRecord> {
        val snapshot = Json.decodeFromString<Snapshot>(raw)
        require(snapshot.account == account)
        return snapshot.records
    }

    @Throws(Exception::class)
    fun snapshot(): String {
        check(!reading && batches.isEmpty())
        val records = rows.mapNotNull { (key, row) -> row.record(key.substringBefore(':')) }
        return Json.encodeToString(Snapshot.serializer(), Snapshot(account, records.sortedByDescending { it.day }))
    }

    @Throws(Exception::class)
    fun request(): String {
        check(++calls <= 1000 && owner.isNotBlank() && device.isNotBlank())
        val changes = buildJsonObject {
            if (!reading && batches.first().isNotEmpty()) {
                put("devices", buildJsonArray { add(buildJsonObject {
                    put("id", device); put("user_id", owner); put("name", "Fitness iPhone")
                    put("last_seen_at", clock); put("app_version", "ios")
                }) })
                batches.first().groupBy { it.table }.forEach { (table, records) ->
                    put(table, JsonArray(records.map { it.upload() }))
                }
            }
        }
        return MemoProtocol.request(changes.toString(), cursors.toString(), 250)
    }

    private fun MemoRecord.upload() = buildJsonObject {
        val old = rows[key]
        put("id", id); put("user_id", owner); put("date", day); put("device_id", device)
        put("created_at", old?.text("created_at") ?: clock); put("updated_at", clock)
        put("source_app", "fitness"); put("scope", "both"); put("is_backfilled", false)
        put("metadata", buildJsonObject {
            (old?.get("metadata") as? JsonObject)?.forEach { (k, v) -> put(k, v) }
            put("fitness_device", device)
            put("fitness_written_at", clock)
            if (kind != "weight") { put("completed_sets", sets); put("volume_kg", volumeKg) }
        })
        if (kind == "weight") put("weight_kg", kg) else {
            put("workout_type", kind); put("category", if (kind == "cardio") "유산소" else "무산소")
            put("exercise_name", title); put("duration_seconds", seconds); put("total_volume_kg", volumeKg)
            bpm?.let { put("average_heart_rate", it) }
        }
    }

    private fun ingest(group: JsonObject) {
        for ((table, items) in group) {
            require(table in MemoProtocol.tables)
            for (item in items.jsonArray) {
                val row = item.jsonObject
                require(row.text("user_id") == owner)
                if (table in visibleTables) rows["$table:${row.getValue("id").jsonPrimitive.content.lowercase()}"] = row
            }
        }
    }

    private fun plan() {
        require(local.distinctBy { it.key }.size == local.size)
        batches = local.filter { item ->
            require(item.kind in setOf("strength", "cardio", "weight"))
            LocalDate.parse(item.day)
            require(item.id.isNotBlank() && item.seconds >= 0 && item.sets >= 0 &&
                item.volumeKg.isFinite() && item.volumeKg >= 0 &&
                (item.kind != "weight" || item.kg.isFinite() && item.kg > 0))
            val old = rows[item.key] ?: return@filter true
            if (old.record(item.table) == item) return@filter false
            val metadata = old["metadata"] as? JsonObject
            val mine = old.text("device_id") == device && metadata?.text("fitness_device") == device &&
                metadata.text("fitness_written_at")?.let(Instant::parse) == old.text("updated_at")?.let(Instant::parse)
            if (!mine || old.text("deleted_at") != null) { conflicts++; false } else true
        }.chunked(200)
    }

    /** True when another request is needed. Only acknowledge writes echoed by Memo. */
    @Throws(Exception::class)
    fun accept(response: String): Boolean {
        val page = Json.parseToJsonElement(response).jsonObject
        require(page["contract_version"]?.jsonPrimitive?.int == 1)
        val incoming = page.getValue("rows").jsonObject
        val more = page.getValue("has_more").jsonObject
        val next = page.getValue("next_cursors").jsonObject
        require(MemoProtocol.tables.all { it in incoming && it in more && it in next })
        ingest(incoming)
        val pending = more.filterValues { it.jsonPrimitive.boolean }.keys
        require(pending.all { next[it] != null && next[it] != cursors[it] })
        cursors = next
        if (!reading) {
            val echo = page.getValue("echo_rows").jsonObject
            ingest(echo)
            for (sent in batches.first()) {
                val saved = echo.getValue(sent.table).jsonArray.single { it.jsonObject.text("id")?.lowercase() == sent.id }
                if (saved.jsonObject.record(sent.table) == sent) written++ else conflicts++
            }
            batches = batches.drop(1)
        }
        if (reading && pending.isEmpty()) {
            clock = Instant.parse(page.getValue("server_time").jsonPrimitive.content).toString()
            reading = false
            plan()
        }
        if (!reading && batches.isEmpty() && pending.isNotEmpty()) {
            // Drain concurrent changes without planning a second upload.
            batches = listOf(emptyList())
        }
        return reading || batches.isNotEmpty()
    }
}
