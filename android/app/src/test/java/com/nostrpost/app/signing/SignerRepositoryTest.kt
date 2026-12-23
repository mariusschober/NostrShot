package com.nostrpost.app.signing

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.ComponentName
import android.net.Uri
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.MemoryKeys
import com.nostrpost.app.media.Blossom
import com.nostrpost.app.nostr.*
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.storage.Preferences
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.json.JSONArray
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** Who signs, with which key, and what never reaches a signer. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SignerRepositoryTest {
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val prefs = Preferences(app)
    private val keys = MemoryKeys()
    private val file = File(app.filesDir, "signer-test.enc")
    private val signer = SignerRepository(app, prefs, AndroidKeystoreSecretStore(keys, file))
    private val secret = ByteArray(32) { 9 }
    private val owner = NostrCrypto.pubkeyFromPrivBytes(secret)
    private val nsec = Bech32.encode("nsec", secret)

    @After fun tearDown() {
        runBlocking { prefs.clearIdentityOnly() }
        file.delete()
    }

    private fun install(name: String) {
        val component = ComponentName(name, "$name.Sign")
        shadowOf(app.packageManager).run {
            addActivityIfNotPresent(component)
            addIntentFilterForActivity(component, IntentFilter(Intent.ACTION_VIEW).apply { addDataScheme("nostrsigner") })
        }
    }

    @Test fun keyOfSomebodyElseIsNeverStored() = runBlocking {
        val error = runCatching { signer.storeLocalIdentity(secret, "ab".repeat(32)) }.exceptionOrNull()
        assertTrue(error is IllegalArgumentException)
        assertFalse(file.exists())
        assertNull(signer.getStoredPubkey())
    }

    @Test fun backupIsTheStoredKey() = runBlocking {
        signer.storeLocalIdentity(secret, owner)
        assertEquals(nsec, signer.backup())
    }

    @Test fun privateKeyIsNeverSigned() = runBlocking {
        signer.storeLocalIdentity(secret, owner)
        val refused = SignerRepository.SignOutcome.Error(SignerRepository.KEY_IN_NOTE)
        assertEquals(refused, signer.signLocally("My key: $nsec"))
        assertEquals(refused, signer.signLocally("My key: ${Hex.encode(secret)}"))
        assertEquals(refused, signer.signLocally("Hi", tags = listOf(listOf("t", nsec))))
        assertTrue(signer.signLocally("Hi") is SignerRepository.SignOutcome.Signed)

        // The same holds for a signer app: it is not even asked.
        install("signer.good")
        shadowOf(app.packageManager).installPackage(android.content.pm.PackageInfo().apply { packageName = "signer.good" })
        signer.storeNip55Identity(owner, "signer.good")
        assertEquals(refused, signer.tryBackgroundSign("My key: $nsec"))
        assertNull(signer.buildSignIntent("My key: $nsec"))
        assertEquals("signer.good", signer.buildSignIntent("Hi")!!.intent.`package`)
    }

    @Test fun busyKeyStoreOffersToTryAgainAndALostKeyDoesNot() = runBlocking {
        signer.storeLocalIdentity(secret, owner)
        keys.onLook = { throw java.security.ProviderException("busy") }
        assertTrue((signer.signLocally("Hi") as SignerRepository.SignOutcome.Error).canRetry)
        keys.onLook = {}
        keys.key = null
        assertFalse((signer.signLocally("Hi") as SignerRepository.SignOutcome.Error).canRetry)
        assertEquals("the account stays, so its owner can import the key again", owner, signer.getStoredPubkey())
    }

    @Test fun onlyTheChosenSignerIsAskedAndHeard() {
        install("signer.good")
        install("signer.evil")
        val question = Nip55.createGetPublicKeyIntent("signer.good", Nip55.permissions())
        assertEquals("signer.good", question.`package`)
        assertEquals(Uri.parse("nostrsigner:"), question.data)
        val asked = JSONArray(question.getStringExtra("permissions"))
        assertEquals(listOf(1, Blossom.KIND), List(asked.length()) { asked.getJSONObject(it).getInt("kind") })

        fun answer(from: String?) = Intent().putExtra("result", Bech32.toNpub(owner)).putExtra("package", from)
        assertEquals(owner to "signer.good", signer.parseGetPublicKeyResult(answer("signer.good"), "signer.good"))
        assertEquals("a signer may leave its name out", owner to "signer.good", signer.parseGetPublicKeyResult(answer(null), "signer.good"))
        assertNull(signer.parseGetPublicKeyResult(answer("signer.evil"), "signer.good"))
        assertNull("not installed", signer.parseGetPublicKeyResult(answer("signer.gone"), "signer.gone"))
        assertNull(signer.parseGetPublicKeyResult(Intent().putExtra("result", nsec), "signer.good"))
    }

    @Test fun nextIdentityStartsWithoutTheQuestionsOfTheLast() = runBlocking {
        signer.storeLocalIdentity(secret, owner)
        prefs.setAsks(true)
        assertTrue(prefs.asksFlow.first())
        signer.clearIdentity()
        assertFalse(prefs.asksFlow.first())
        assertFalse(file.exists())
        assertNull(keys.key)
    }
}
