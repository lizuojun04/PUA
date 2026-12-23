package io.github.ccch1mneyyy.dsh_app.phone.a11y


object ScreenMask {
    private val idNumber = Regex("(?<![0-9A-Za-z])[1-9][0-9]{5}(?:19|20)[0-9]{2}(?:0[1-9]|1[0-2])(?:0[1-9]|[12][0-9]|3[01])[0-9]{3}[0-9Xx](?![0-9A-Za-z])")

    private val cardNumber = Regex("(?<![0-9A-Za-z])[0-9](?:[ -]?[0-9]){14,18}(?![0-9A-Za-z])")

    // l10n:keep model masking format
    private val notCardContext = listOf("订单", "单号", "运单", "物流", "快递", "编号", "流水", "交易号", "条码", "序列号", "No.", "NO.")

    fun mask(text: String): String {
        if (text.length < 15 || text.count { it.isDigit() } < 15) return text
        val ids = idNumber.replace(text) { m ->
            // l10n:keep model masking format
            if (idChecksumOk(m.value)) "«身份证 ****${m.value.takeLast(4).uppercase()}»" else m.value
        }
        return cardNumber.replace(ids) { m ->
            val digits = m.value.filter { it.isDigit() }
            val before = ids.substring(maxOf(0, m.range.first - 8), m.range.first)
            if (digits.length in 15..19 && luhnOk(digits) && notCardContext.none { before.contains(it) })
                // l10n:keep model masking format
                "«银行卡 ****${digits.takeLast(4)}»"
            else m.value
        }
    }

    fun luhnOk(digits: String): Boolean {
        var sum = 0
        for ((i, c) in digits.reversed().withIndex()) {
            var d = c - '0'
            if (i % 2 == 1) { d *= 2; if (d > 9) d -= 9 }
            sum += d
        }
        return sum % 10 == 0
    }

    fun idChecksumOk(id: String): Boolean {
        if (id.length != 18) return false
        val weights = intArrayOf(7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2)
        var sum = 0
        for (i in 0 until 17) sum += (id[i] - '0') * weights[i]
        val check = "10X98765432"[sum % 11]
        return id[17].uppercaseChar() == check
    }
}
