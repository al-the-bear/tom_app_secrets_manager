// Copyright (c) 2026 Peter Nicolai Alexis Kyaw
// SPDX-License-Identifier: BSD-3-Clause

package dev.enterpriseflutter.tom_secrets_mobile

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Who an autofill request is for (tsm_vuln4): a page's domain only from an
 * allow-listed browser, and the focused field's frame.
 */
class AutofillTargetTest {
    private val allowList = File("src/main/res/raw/privileged_browsers.json").readText()
    private val chromeRelease =
        "F0:FD:6C:5B:41:0F:25:CB:25:C3:B5:33:46:C8:97:2F:AE:30:F8:EE:74:11:DF:91:04:80:AD:6B:2D:60:DB:83"

    @Test
    fun aBrowserOfTheAllowListWithItsCertificate() {
        assertTrue(PrivilegedBrowsers.allows(allowList, "com.android.chrome", listOf(chromeRelease)))
        assertTrue(
            PrivilegedBrowsers.allows(allowList, "com.android.chrome", listOf(chromeRelease.lowercase())),
        )
    }

    @Test
    fun anyOtherAppOrCertificateIsNoBrowser() {
        // The browser's package name with another signing certificate.
        assertFalse(PrivilegedBrowsers.allows(allowList, "com.android.chrome", listOf("AA:BB")))
        // Another package with the browser's certificate.
        assertFalse(PrivilegedBrowsers.allows(allowList, "com.example.evil", listOf(chromeRelease)))
        assertFalse(PrivilegedBrowsers.allows(allowList, "com.android.chrome", emptyList()))
        assertFalse(PrivilegedBrowsers.allows("not json", "com.android.chrome", listOf(chromeRelease)))
    }

    private fun field(
        id: String,
        role: FieldCandidate.Role,
        domain: String?,
        focused: Boolean = false,
    ) = FieldCandidate(id, role, domain, "https", focused)

    @Test
    fun theFocusedFieldsFrameDecides() {
        // The top page's login and, in a frame of another site, its own.
        val fields = listOf(
            field("top-user", FieldCandidate.Role.USER, "bank.example"),
            field("top-pw", FieldCandidate.Role.PASSWORD, "bank.example"),
            field("frame-user", FieldCandidate.Role.USER, "ads.example", focused = true),
            field("frame-pw", FieldCandidate.Role.PASSWORD, "ads.example"),
        )
        val choice = FieldChoice.of(fields)
        assertEquals("ads.example", choice.webDomain)
        assertEquals("frame-user", choice.user)
        assertEquals("frame-pw", choice.password)

        // Focus on the top page: its own fields, never the frame's.
        val top = FieldChoice.of(
            fields.map { it.copy(focused = it.id == "top-pw") },
        )
        assertEquals("bank.example", top.webDomain)
        assertEquals("top-user", top.user)
        assertEquals("top-pw", top.password)
    }

    @Test
    fun aFrameWithoutAPasswordFillsNoOtherFramesPassword() {
        val choice = FieldChoice.of(
            listOf(
                field("frame-search", FieldCandidate.Role.OTHER, "ads.example", focused = true),
                field("top-pw", FieldCandidate.Role.PASSWORD, "bank.example"),
            ),
        )
        assertEquals("ads.example", choice.webDomain)
        assertNull(choice.user)
        assertNull(choice.password)
    }

    @Test
    fun noFocusThePasswordFieldsFrame() {
        val choice = FieldChoice.of(
            listOf(
                field("guess", FieldCandidate.Role.GUESSED_USER, null),
                field("pw", FieldCandidate.Role.PASSWORD, null),
                field("later", FieldCandidate.Role.GUESSED_USER, null),
            ),
        )
        assertNull(choice.webDomain)
        assertEquals("guess", choice.user)
        assertEquals("pw", choice.password)
    }
}
