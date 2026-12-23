package com.nostrpost.app.nostr

import com.nostrpost.app.FakeRelays
import java.util.concurrent.CopyOnWriteArrayList
import kotlinx.coroutines.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Every relay the person chose gets the note, not only the fastest one. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RelayDeliveryTest {
    private val relays = listOf("wss://a.example", "wss://b.example", "wss://c.example")
    private val event = SignedEvent("12".repeat(32), "34".repeat(32), 1_700_000_000, 1, emptyList(), "hello", "56".repeat(64))
    private val fake = FakeRelays()
    private val answers = CopyOnWriteArrayList<RelayAttempt>()

    private suspend fun wait(what: String, condition: () -> Boolean) =
        withTimeoutOrNull(5000) { while (!condition()) delay(5) } ?: fail("Waited too long for $what")

    @Test fun slowRelaysStillGetTheirAnswerAfterTheFirstAccept() = runBlocking {
        val result = async(Dispatchers.Default) { RelayPublisher(fake).publish(event, relays) { answers += it } }
        val posts = List(3) { fake.next() }.associateBy { it.relay }
        assertEquals("sent to all at once", relays.toSet(), posts.keys)
        posts.getValue(relays[1]).accept()
        assertTrue(result.await().success)
        assertTrue("nobody else is hung up on", fake.cancelled.isEmpty())
        posts.getValue(relays[0]).accept()
        posts.getValue(relays[2]).refuse("blocked: not today")
        wait("all three answers") { answers.size == 3 }
        assertEquals(relays.toSet(), answers.map { it.relay }.toSet())
        assertEquals(2, answers.count { it.isDelivered })
    }

    @Test fun nothingMoreHappensWhenThePersonLeavesBeforeAnyAccept() = runBlocking {
        val job = launch(Dispatchers.Default) { RelayPublisher(fake).publish(event, relays) { answers += it } }
        repeat(3) { fake.next() }
        job.cancelAndJoin()
        wait("three closed connections") { fake.cancelled.size == 3 }
        assertTrue(answers.isEmpty())
    }

    @Test fun eachRelayAnswersOnceEvenWhenNobodyTakesTheNote() = runBlocking {
        val result = async(Dispatchers.Default) { RelayPublisher(fake).publish(event, relays) { answers += it } }
        repeat(3) { i -> fake.next().run { if (i == 0) refuse("blocked") else drop(); drop() } }
        val failed = result.await()
        assertFalse(failed.success)
        assertEquals(3, failed.failures.size)
        wait("three answers") { answers.size == 3 }
        delay(50)
        assertEquals(3, answers.size)
    }

    @Test fun sameRelayWrittenTwiceGetsTheNoteOnce() = runBlocking {
        val result = async(Dispatchers.Default) {
            RelayPublisher(fake).publish(event, listOf("wss://a.example", "wss://A.example/", "wss://a.example"))
        }
        fake.next().accept()
        assertTrue(result.await().success)
        assertTrue(fake.posts.isEmpty())
    }
}
