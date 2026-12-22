package com.nostrpost.app.nostr

/**
 * Minimal, dependency-free parser for NIP-01 relay messages.
 *
 * Relay input is untrusted, so parsing never throws: malformed frames return null and are ignored.
 * Only the `["OK", <id>, <bool>, <reason>?]` shape is interpreted; every other frame is ignored.
 */
internal object RelayMessageParser {

    data class Ok(val id: String, val accepted: Boolean, val reason: String)

    fun parseOk(raw: String): Ok? {
        if (raw.length > 8192) return null
        return try {
            JsonReader(raw).readOk()
        } catch (_: IllegalArgumentException) {
            null
        }
    }

    // Only the flat acknowledgement is relevant. Never recurse into arbitrary JSON.
    private class JsonReader(private val text: String) {
        private var index = 0

        fun readOk(): Ok {
            expect("[")
            require(readString() == "OK")
            expect(",")
            val id = readString()
            expect(",")
            skipWhitespace()
            val accepted = text.startsWith("true", index)
            expect(if (accepted) "true" else "false")
            skipWhitespace()
            val reason = if (text.startsWith(",", index)) {
                expect(",")
                readString()
            } else ""
            expect("]")
            skipWhitespace()
            require(index == text.length)
            return Ok(id, accepted, line(reason))
        }

        /**
         * A relay can write anything here and the app shows it to the person. So it becomes one
         * short line, without the invisible characters that change how the text around it reads.
         */
        private fun line(text: String): String = text
            .map { if (it.isWhitespace() || it.isISOControl()) ' ' else it }
            .filter { Character.getType(it) != Character.FORMAT.toInt() }
            .joinToString("").split(' ').filter { it.isNotEmpty() }.joinToString(" ").take(120)

        private fun readString(): String {
            expect("\"")
            val sb = StringBuilder()
            while (index < text.length) {
                when (val c = text[index++]) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (index >= text.length) throw IllegalArgumentException("bad escape")
                        when (val esc = text[index++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (index + 4 > text.length) throw IllegalArgumentException("bad unicode")
                                val hex = text.substring(index, index + 4)
                                require(hex.all { it in "0123456789abcdefABCDEF" })
                                sb.append(hex.toInt(16).toChar())
                                index += 4
                            }
                            else -> throw IllegalArgumentException("bad escape ${'$'}esc")
                        }
                    }
                    else -> { require(c.code >= 32); sb.append(c) }
                }
            }
            throw IllegalArgumentException("unterminated string")
        }

        private fun skipWhitespace() {
            while (index < text.length && text[index].isWhitespace()) index++
        }

        private fun expect(literal: String) {
            skipWhitespace()
            if (!text.startsWith(literal, index)) throw IllegalArgumentException("expected ${'$'}literal")
            index += literal.length
        }
    }
}
