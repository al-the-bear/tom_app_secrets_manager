// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

package dev.enterpriseflutter.tom_secrets_mobile

import org.json.JSONObject

/**
 * Who an autofill request is for (part-os-integration, tsm_vuln4), decided
 * from what the system measured, never from what the requesting app
 * claims:
 *
 * - **A web page's domain counts only from a browser** on the
 *   privileged-browser allow-list (res/raw/privileged_browsers.json, the
 *   list Google publishes for credential providers: package name and
 *   signing certificate), as the passkey path checks it. Any other app can
 *   put any `webDomain` into its views; its request is that app's own
 *   ([PrivilegedBrowsers]).
 * - **The domain is the focused field's** (the frame the user is typing
 *   in), and only the login fields of that frame are filled, so a frame of
 *   another site does not receive the top page's login ([FieldChoice]).
 */
object PrivilegedBrowsers {
    /**
     * Whether [packageName], signed with one of [certificates] (SHA-256,
     * upper-case hex with colons), is a browser of the allow-list [json].
     * A list that cannot be read allows nothing.
     */
    fun allows(json: String, packageName: String, certificates: List<String>): Boolean {
        if (certificates.isEmpty()) return false
        val wanted = certificates.map { it.uppercase() }.toSet()
        return try {
            val apps = JSONObject(json).getJSONArray("apps")
            (0 until apps.length()).any { i ->
                val info = apps.getJSONObject(i).optJSONObject("info") ?: return@any false
                if (info.optString("package_name") != packageName) return@any false
                val signatures = info.optJSONArray("signatures") ?: return@any false
                (0 until signatures.length()).any { j ->
                    signatures.getJSONObject(j).optString("cert_fingerprint_sha256").uppercase() in wanted
                }
            }
        } catch (e: Exception) {
            false
        }
    }
}

/** A login-relevant field of a request, its role and where it sits. */
data class FieldCandidate<T>(
    val id: T,
    val role: Role,
    /** The web domain of the field's frame (its own or its nearest ancestor's), or null. */
    val webDomain: String?,
    val webScheme: String?,
    val focused: Boolean,
) {
    enum class Role { USER, PASSWORD, GUESSED_USER, OTHER }
}

/** The fields one request fills and the domain they belong to. */
data class FieldChoice<T>(
    val user: T?,
    val password: T?,
    val webDomain: String?,
    val webScheme: String?,
) {
    companion object {
        /**
         * From [candidates] in view order: the frame is the focused field's
         * (else the password field's, else the first login field's), and
         * the user name and password are taken from that frame alone.
         */
        fun <T> of(candidates: List<FieldCandidate<T>>): FieldChoice<T> {
            val login = candidates.filter { it.role != FieldCandidate.Role.OTHER }
            val anchor = candidates.firstOrNull { it.focused }
                ?: login.firstOrNull { it.role == FieldCandidate.Role.PASSWORD }
                ?: login.firstOrNull()
                ?: return FieldChoice(null, null, null, null)
            val frame = login.filter { it.webDomain == anchor.webDomain }
            val password = frame.firstOrNull { it.role == FieldCandidate.Role.PASSWORD }
            val user = frame.firstOrNull { it.role == FieldCandidate.Role.USER }
                ?: frame.firstOrNull {
                    it.role == FieldCandidate.Role.GUESSED_USER &&
                        (password == null || frame.indexOf(it) < frame.indexOf(password))
                }
            return FieldChoice(user?.id, password?.id, anchor.webDomain, anchor.webScheme)
        }
    }
}
