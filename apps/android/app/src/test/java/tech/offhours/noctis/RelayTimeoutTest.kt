package tech.offhours.noctis

import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import tech.offhours.noctis.data.NtfyRelay
import java.net.ServerSocket
import kotlin.concurrent.thread

class RelayTimeoutTest {
    /** A relay that opens the stream and then says nothing: the wait must still end when its time is up, not at the read time-out. */
    @Test fun aQuietStreamStillTimesOut() {
        ServerSocket(0).use { server ->
            thread(isDaemon = true) {
                runCatching {
                    server.accept().use { s ->
                        s.getOutputStream().apply { write("HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\n\r\n".toByteArray()); flush() }
                        Thread.sleep(20_000)
                    }
                }
            }
            val started = System.currentTimeMillis()
            val got = runBlocking { NtfyRelay("http://127.0.0.1:${server.localPort}/").wait("t", 0, 1.5) { it } }
            assertNull(got)
            assertTrue(System.currentTimeMillis() - started < 6_000)
        }
    }
}
