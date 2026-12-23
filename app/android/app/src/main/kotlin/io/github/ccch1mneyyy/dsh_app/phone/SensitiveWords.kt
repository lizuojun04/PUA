package io.github.ccch1mneyyy.dsh_app.phone


object SensitiveWords {
    val confirm: List<String> = listOf(
        // l10n:keep external UI matcher
        "发送", "发布", "提交", "支付", "付款", "购买", "下单", "转账", "发红包", "塞钱进红包",
        // l10n:keep external UI matcher
        "删除", "清空", "卸载", "注销", "退出登录", "授权", "拨打",
    )

    private val irreversible = listOf(
        "支付", "付款", "购买", "下单", "转账", "删除", "清空", "卸载", "注销", // l10n:keep external UI matcher
    )
    private val nounAfter = listOf(
        "宝", "记录", "明细", "历史", "详情", "方式", "设置", "管理", "搜索", // l10n:keep external UI matcher
    )
    private val irreversibleEnglish = listOf(
        "pay", "payment", "purchase", "buy", "checkout", "transfer", "delete", "uninstall", "clear all",
        "place order",
    ).map { word -> word to Regex(wholeWords(word).pattern + "(?!\\s+(?:history|details|method|settings))",
        RegexOption.IGNORE_CASE) }
    private const val SHORT_CONTROL = 12
    private const val SHORT_ENGLISH_CONTROL = 32

    val confirmIdWords: Set<String> = setOf(
        "send", "publish", "submit", "pay", "payment", "checkout", "purchase", "buy",
        "transfer", "delete", "uninstall", "logout", "signout",
        "unregister", "authorize", "dial",
    )

    private val confirmEnglish = (confirmIdWords + setOf(
        "post", "call", "log out", "sign out", "place order",
    )).map { word -> word to wholeWords(word) }

    private val autoConfirm = listOf(
        "发送", "发布", "提交", "支付", "付款", "购买", "下单", "转账", "红包", // l10n:keep external UI matcher
        "删除", "清空", "卸载", "注销", "退出登录", "授权", "同意", "拨打", // l10n:keep external UI matcher
    )
    private val autoConfirmIdWords = setOf(
        "send", "publish", "submit", "pay", "payment", "checkout", "purchase", "buy",
        "transfer", "redpacket", "hongbao", "delete", "uninstall", "logout", "signout",
        "unregister", "authorize", "agree", "clear", "dial",
    )
    private val autoConfirmEnglish = (autoConfirmIdWords + setOf(
        "post", "call", "log out", "sign out", "place order", "red packet",
    )).map { wholeWords(it) }

    fun autoTapBlocked(label: String?, viewId: String?): Boolean {
        val text = label?.trim().orEmpty()
        if (text.isNotEmpty()) {
            if (autoConfirm.any { text.contains(it) &&
                    (text.length <= 24 || text.startsWith(it) || text.endsWith(it)) }) return true
            if (autoConfirmEnglish.any { pattern -> pattern.findAll(text).any {
                    text.length <= 24 || it.range.first == 0 || it.range.last == text.lastIndex
                } }) return true
        }
        return idWords(viewId).any { it in autoConfirmIdWords }
    }

    private val nonActionLabels = setOf(
        // l10n:keep external UI matcher
        "支付宝", "购买记录", "订单记录", "发送验证码", "获取验证码",
        // l10n:keep external UI matcher
        "清空搜索历史", "搜索历史", "删除搜索记录", "领红包", "拆红包",
    )

    private val edgeNoise = Regex(
        "^(?:[¥￥\$€£]\\s*)?\\d[\\d,.]*\\s*(?:元|块)?\\s+|" +
            "[\\s:：]*[(（\\[【]?\\s*(?:[¥￥\$€£]\\s*)?\\d[\\d,.]*\\s*(?:元|块|件|个)?\\s*[)）\\]】]?\$|" +
            "[\\s>›»→·•…!！。,，:：]+\$",
    )

    private fun actionText(label: String): String {
        var text = label
        while (true) {
            val next = edgeNoise.replace(text, "").trim()
            if (next == text || next.isEmpty()) return text
            text = next
        }
    }

    private fun wholeWords(word: String): Regex = Regex(
        "(?<![\\p{L}\\p{N}_])" + word.split(' ').joinToString("\\s+") { Regex.escape(it) } +
            "(?![\\p{L}\\p{N}_])", RegexOption.IGNORE_CASE,
    )

    private val otpHint = wholeWords("otp")
    private val oneTimeHint = wholeWords("one-time")

    val secret: List<String> = listOf(
        // l10n:keep external UI matcher
        "支付密码", "密码", "验证码", "校验码", "动态码", "安全码", "cvv", "cvc",
        "password", "passcode", "verification code",
    )

    val secretIdWords: Set<String> = setOf(
        "password", "passwd", "pwd", "passcode", "otp", "cvv", "cvc", "smscode", "verifycode", "authcode",
    )

    fun confirmHit(label: String?, viewId: String?): String? {
        val text = actionText(label?.trim().orEmpty())
        if (text in nonActionLabels) return null
        if (text.isNotEmpty()) {
            for (word in confirm) {
                if (text.startsWith(word) || text.endsWith(word)) return word
            }
            for ((word, pattern) in confirmEnglish) {
                for (match in pattern.findAll(text)) {
                    if (match.range.first == 0 || match.range.last == text.lastIndex)
                        return word
                }
            }
            if (text.length <= SHORT_CONTROL) {
                for (word in irreversible) {
                    var at = text.indexOf(word)
                    while (at >= 0) {
                        val rest = text.substring(at + word.length)
                        if (nounAfter.none { rest.startsWith(it) }) return word
                        at = text.indexOf(word, at + 1)
                    }
                }
            }
            if (text.length <= SHORT_ENGLISH_CONTROL) {
                irreversibleEnglish.firstOrNull { (_, pattern) -> pattern.containsMatchIn(text) }?.let { return it.first }
            }
        }
        return idWords(viewId).firstOrNull { it in confirmIdWords }
    }

    fun secretHit(hint: String?, description: String?, viewId: String?): String? {
        for (value in listOf(hint, description)) {
            val text = value?.lowercase() ?: continue
            secret.firstOrNull { text.contains(it) }?.let { return it }
            if (otpHint.containsMatchIn(text)) return "otp"
            if (oneTimeHint.containsMatchIn(text)) return "one-time"
        }
        return idWords(viewId).firstOrNull { it in secretIdWords }
    }

    fun idWords(viewId: String?): List<String> {
        if (viewId.isNullOrBlank()) return emptyList()
        val tail = viewId.substringAfterLast(":id/").substringAfterLast('/')
        val words = mutableListOf<String>()
        val current = StringBuilder()
        fun flush() { if (current.isNotEmpty()) { words.add(current.toString().lowercase()); current.setLength(0) } }
        for ((index, char) in tail.withIndex()) {
            when {
                !char.isLetterOrDigit() -> flush()
                char.isUpperCase() && index > 0 && tail[index - 1].isLowerCase() -> { flush(); current.append(char) }
                else -> current.append(char)
            }
        }
        flush()
        return words + words.zipWithNext { a, b -> a + b }
    }
}
