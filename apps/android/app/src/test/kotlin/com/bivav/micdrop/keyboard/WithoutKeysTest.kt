package com.bivav.micdrop.keyboard

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The keyboard without keys: only its bar, until its first button brings all of them. */
class WithoutKeysTest {
    private val Bench.isBare get() = controller.state.isBare
    private val Bench.offersKeys get() = controller.state.offersKeys

    /** As the app does it. */
    private fun Bench.choose(withoutKeys: Boolean) {
        settings { it.copy(withoutKeys = withoutKeys) }
        reopen()
    }

    private fun Bench.reopen() {
        controller.closed()
        controller.opened()
        pass(10)
    }

    @Test fun `it has keys until the switch is on, and that counts the next time it opens`() = bench {
        assertFalse(isBare || offersKeys)
        controller.tapKeys()
        assertFalse(isBare || offersKeys, "there is no such button")
        choose(true)
        assertTrue(isBare && offersKeys)
        choose(false)
        assertFalse(isBare || offersKeys)
    }

    @Test fun `all the keys are one tap away, until the next or until it closes`() = bench {
        choose(true)
        controller.tapKeys()
        assertFalse(isBare)
        assertTrue(offersKeys, "the same button puts them away")
        controller.tapKeys()
        assertTrue(isBare)
        controller.tapKeys()
        reopen()
        assertTrue(isBare)
    }

    /** It was still there over the emoji, but did nothing. */
    @Test fun `with the emoji open it puts those away too`() = bench {
        choose(true)
        controller.tapKeys()
        typing.showPage(1)
        controller.showEmoji()
        assertTrue(offersKeys)
        controller.tapKeys()
        assertTrue(isBare)
        assertEquals(Screen.KEYS, screen)
        controller.tapKeys()
        assertEquals(0, controller.state.keys.value.page, "the letters come back")
    }

    @Test fun `the clipboard has its own button there, and needs no keys`() = bench {
        settings { it.copy(keepsClipboard = true) }
        choose(true)
        controller.openClipboard()
        assertFalse(offersKeys)
        controller.tapKeys()
        assertEquals(Screen.CLIPBOARD, screen)
        controller.clips.hide()
        assertTrue(isBare)
    }

    @Test fun `a copied text is edited with all the keys`() = bench {
        settings { it.copy(keepsClipboard = true) }
        choose(true)
        copy("one")
        controller.openClipboard()
        pass(10)
        controller.clips.edit(copied.list!!.recent.single())
        assertFalse(isBare)
        typing.type("!")
        assertEquals("one!", draft?.text)
        assertFalse(offersKeys)
    }

    @Test fun `nobody types there, so it suggests nothing`() = bench("Hell") {
        choose(true)
        typing.type("o")
        pass(500)
        assertTrue(shown.isTyping)
        assertFalse(controller.state.showsSuggestions)
        controller.tapKeys()
        assertTrue(controller.state.showsSuggestions)
    }

    /** The mic is off there, and nothing else in the bar types a letter. */
    @Test fun `a box for passwords has all the keys`() = bench {
        choose(true)
        go(PretendBox(), BoxKind(isPassword = true))
        assertFalse(isBare || offersKeys)
        go(PretendBox())
        assertTrue(isBare && offersKeys)
    }

    @Test fun `it closes the menu`() = bench {
        choose(true)
        controller.openMenu()
        assertTrue(shown.menu != null)
        controller.tapKeys()
        assertTrue(shown.menu == null)
    }

    @Test fun `a dictation goes on while the keys come and go`() = bench {
        choose(true)
        controller.dictation.tapMic()
        pass(1000)
        controller.tapKeys()
        assertTrue(mic is Mic.Recording)
        controller.tapKeys()
        assertTrue(mic is Mic.Recording)
    }
}
