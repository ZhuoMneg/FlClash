package com.follow.clash.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.atomic.AtomicReference

class NetworkSelectionTest {
    @Test
    fun `validated cellular outranks wifi after validation changes`() {
        val wifi = dnsNetworkPriority(validated = false, transportPriority = 0, losingPenalty = 0)
        val cellular = dnsNetworkPriority(validated = true, transportPriority = 4, losingPenalty = 0)
        assertTrue(cellular < wifi)
        assertTrue(dnsNetworkPriority(true, 0, 0) < cellular)
    }

    @Test
    fun `package resolution follows a reused uid`() {
        val current = AtomicReference(arrayOf("first.app"))
        val readFirst = CountDownLatch(1)
        val changed = CountDownLatch(1)
        val result = AtomicReference<List<String>>()
        val reader = Thread {
            val first = packageNameForUid(10001) { current.get() }
            readFirst.countDown()
            changed.await()
            result.set(listOf(first, packageNameForUid(10001) { current.get() }))
        }
        reader.start()
        readFirst.await()
        current.set(arrayOf("second.app"))
        changed.countDown()
        reader.join()
        assertEquals(listOf("first.app", "second.app"), result.get())
    }
}
