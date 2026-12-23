package io.github.ccch1mneyyy.dsh_app.files

import org.junit.Assert.assertEquals
import org.junit.Test

class PdfPagesTest {
    @Test
    fun tallPageKeepsItsAspectRatioAtTheHeightLimit() {
        assertEquals(800 to 4800, pdfPageBitmapSize(200, 1200, 1200))
    }
}
