package com.inbox2.app.ui.components

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The mail body WebView stays on its injected document (MessageBodyWebView.kt). */
class BodyNavigationTest {
    @Test fun aTappedLinkOpensOutside() {
        assertEquals(BodyNav.BROWSER, bodyNavigation("https", hasGesture = true, mainFrame = true))
        assertEquals(BodyNav.BROWSER, bodyNavigation("HTTP", hasGesture = true, mainFrame = true))
        assertEquals(BodyNav.SYSTEM, bodyNavigation("mailto", hasGesture = true, mainFrame = true))
    }

    @Test fun aNavigationWithoutATapIsRefused() {
        // Refresh tag or redirect: no tap.
        assertEquals(BodyNav.BLOCK, bodyNavigation("https", hasGesture = false, mainFrame = true))
        // Sub-frame.
        assertEquals(BodyNav.BLOCK, bodyNavigation("https", hasGesture = true, mainFrame = false))
        for (scheme in listOf("file", "content", "javascript", "data", "intent", null)) {
            assertEquals(BodyNav.BLOCK, bodyNavigation(scheme, hasGesture = true, mainFrame = true))
        }
    }

    @Test fun onlyTheInjectedDocumentIsOurs() {
        assertTrue(isOwnDocument("about:blank"))
        assertTrue(isOwnDocument("about:blank#terms"))
        assertTrue(isOwnDocument(null))
        assertFalse(isOwnDocument("https://lantern.example/post"))
        assertFalse(isOwnDocument("about:blankx"))
        assertFalse(isOwnDocument("data:text/html,<p>x</p>"))
        assertFalse(isOwnDocument("file:///data/data/x"))
    }
}
