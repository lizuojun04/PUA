package io.github.ccch1mneyyy.dsh_app.files.saf

internal object SafDocumentsUiPolicy {
    data class Candidate(
        val packageName: String,
        val className: String,
        val exported: Boolean,
        val system: Boolean,
    )

    fun open(
        query: () -> List<Candidate>,
        openRoot: (Candidate) -> Unit,
    ): Boolean {
        val candidates = runCatching(query).getOrDefault(emptyList())
        for (candidate in candidates) {
            if (!candidate.exported || !candidate.system) continue
            if (runCatching { openRoot(candidate) }.isSuccess) return true
        }
        return false
    }
}
