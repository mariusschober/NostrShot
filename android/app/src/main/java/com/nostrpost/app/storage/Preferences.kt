package com.nostrpost.app.storage

import android.content.Context
import com.nostrpost.app.media.MediaQuality
import com.nostrpost.app.media.BlossomServer
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.*
import androidx.datastore.preferences.core.Preferences as DataStorePreferences
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map

private val Context.dataStore by preferencesDataStore(
    name = "nostr_post_prefs",
    corruptionHandler = ReplaceFileCorruptionHandler {
        Preferences.notifyPreferencesReset()
        emptyPreferences()
    }
)

/**
 * DataStore IO errors must never leave the app on a spinner. Fall back to empty preferences so
 * the user still reaches setup/composer; a corrupt file is replaced and reported once.
 */
internal fun Flow<DataStorePreferences>.recoverWithEmpty(): Flow<DataStorePreferences> =
    catch { emit(emptyPreferences()) }

/**
 * Keys that belong to the *identity* only. Clearing the identity (change/remove signer) must
 * never touch the user's draft or relay list.
 */
internal fun identityPreferenceKeys(): Set<DataStorePreferences.Key<*>> = setOf(
    Preferences.KEY_PUBKEY,
    Preferences.KEY_NPUB,
    Preferences.KEY_SIGNER_MODE,
    Preferences.KEY_SIGNER_PACKAGE,
    Preferences.KEY_IS_SETUP,
    Preferences.KEY_KEY_PROTECTION,
    Preferences.KEY_ASKS
)

/** Removes only identity keys; draft and relays stay untouched. */
internal fun clearIdentityKeys(prefs: MutablePreferences) {
    identityPreferenceKeys().forEach { prefs.remove(it) }
}

class Preferences(private val context: Context) {

    companion object {
        private val _preferencesReset = MutableSharedFlow<Unit>(extraBufferCapacity = 1)
        val preferencesResetEvents: SharedFlow<Unit> = _preferencesReset

        internal fun notifyPreferencesReset() {
            _preferencesReset.tryEmit(Unit)
        }

        private val KEY_BLOSSOM = stringPreferencesKey("blossom_base")
        private val KEY_CDN = stringPreferencesKey("blossom_public_origin")
        private val KEY_QUALITY = stringPreferencesKey("media_quality")
        val KEY_DRAFT = stringPreferencesKey("draft")
        val KEY_IS_SETUP = booleanPreferencesKey("is_setup")
        val KEY_SIGNER_MODE = stringPreferencesKey("signer_mode") // "nip55" | "local"
        val KEY_PUBKEY = stringPreferencesKey("pubkey_hex")
        val KEY_SIGNER_PACKAGE = stringPreferencesKey("signer_package")
        val KEY_RELAYS = stringPreferencesKey("relays_json") // JSON array string
        val KEY_KEY_PROTECTION = stringPreferencesKey("key_protection") // StrongBox, Hardware, Software
        val KEY_ASKS = booleanPreferencesKey("asks_before_posting")
        val KEY_NPUB = stringPreferencesKey("npub_cache")
        val KEY_PENDING_SHARE = stringPreferencesKey("pending_share")
    }

    internal data class LaunchState(
        val draft: String, val pendingShare: String, val setup: Boolean,
        val pubkey: String?, val relays: List<String>, val blossom: BlossomServer?, val asks: Boolean
    )

    // Read one coherent snapshot rather than subscribing to DataStore for each key.
    internal suspend fun launchState(): LaunchState {
        val prefs = context.dataStore.data.recoverWithEmpty().first()
        return LaunchState(prefs[KEY_DRAFT].orEmpty(), prefs[KEY_PENDING_SHARE].orEmpty(),
            prefs[KEY_IS_SETUP] == true, prefs[KEY_PUBKEY], readRelays(prefs), readServer(prefs),
            prefs[KEY_ASKS] == true)
    }

    private fun readServer(prefs: DataStorePreferences): BlossomServer? =
        BlossomServer.parse(prefs[KEY_BLOSSOM] ?: BlossomServer.DEFAULT_ADDRESS, prefs[KEY_CDN].orEmpty())

    // A read failure must never route private choices back to a public default.
    val blossomFlow = context.dataStore.data.map(::readServer).catch { emit(null) }

    suspend fun setBlossom(server: BlossomServer) {
        context.dataStore.edit {
            it[KEY_BLOSSOM] = server.address
            it[KEY_CDN] = server.cdn?.toString().orEmpty()
        }
    }

    val qualityFlow = context.dataStore.data.recoverWithEmpty().map { MediaQuality.stored(it[KEY_QUALITY]) }

    suspend fun setQuality(quality: MediaQuality) {
        context.dataStore.edit { it[KEY_QUALITY] = quality.name }
    }

    val draftFlow: Flow<String> = context.dataStore.data.recoverWithEmpty().map { it[KEY_DRAFT] ?: "" }
    val isSetupFlow: Flow<Boolean> = context.dataStore.data.recoverWithEmpty().map { it[KEY_IS_SETUP] ?: false }
    val signerModeFlow: Flow<String?> = context.dataStore.data.recoverWithEmpty().map { it[KEY_SIGNER_MODE] }
    val pubkeyFlow: Flow<String?> = context.dataStore.data.recoverWithEmpty().map { it[KEY_PUBKEY] }
    val signerPackageFlow: Flow<String?> = context.dataStore.data.recoverWithEmpty().map { it[KEY_SIGNER_PACKAGE] }
    val keyProtectionFlow: Flow<String?> = context.dataStore.data.recoverWithEmpty().map { it[KEY_KEY_PROTECTION] }
    /** Whether each post is confirmed with the screen lock. Belongs to the local identity. */
    val asksFlow: Flow<Boolean> = context.dataStore.data.recoverWithEmpty().map { it[KEY_ASKS] ?: false }
    val pendingShareFlow: Flow<String?> = context.dataStore.data.recoverWithEmpty().map { it[KEY_PENDING_SHARE] }

    val relaysFlow: Flow<List<String>> = context.dataStore.data.recoverWithEmpty().map(::readRelays)

    private fun readRelays(prefs: DataStorePreferences): List<String> {
        val json = prefs[KEY_RELAYS]
        return if (json.isNullOrBlank()) com.nostrpost.app.nostr.RelayConfig.DEFAULT_RELAYS
        else {
            try {
                val arr = org.json.JSONArray(json)
                val out = mutableListOf<String>()
                for (i in 0 until arr.length()) out.add(arr.getString(i))
                if (out.isEmpty()) com.nostrpost.app.nostr.RelayConfig.DEFAULT_RELAYS else out
            } catch (_: Exception) { com.nostrpost.app.nostr.RelayConfig.DEFAULT_RELAYS }
        }
    }

    suspend fun setDraft(value: String) {
        var changed = false
        context.dataStore.edit {
            changed = it[KEY_DRAFT].isNullOrBlank() != value.isBlank()
            it[KEY_DRAFT] = value
            it.remove(KEY_PENDING_SHARE)
        }
        if (changed) com.nostrpost.app.widget.QuickPostWidgetReceiver.draftChanged(context)
    }

    suspend fun setIdentity(hex: String, signerPackage: String? = null, protection: String? = null) {
        val npub = com.nostrpost.app.nostr.Bech32.toNpub(hex)
        context.dataStore.edit { prefs ->
            clearIdentityKeys(prefs)
            prefs[KEY_PUBKEY] = hex.lowercase()
            prefs[KEY_NPUB] = npub
            prefs[KEY_SIGNER_MODE] = if (signerPackage == null) "local" else "nip55"
            if (signerPackage != null) prefs[KEY_SIGNER_PACKAGE] = signerPackage
            if (protection != null) prefs[KEY_KEY_PROTECTION] = protection
            prefs[KEY_IS_SETUP] = true
        }
    }

    suspend fun setAsks(value: Boolean) {
        context.dataStore.edit { it[KEY_ASKS] = value }
    }

    suspend fun updateRelays(update: (List<String>) -> List<String>) {
        context.dataStore.edit { prefs ->
            val next = update(readRelays(prefs))
            require(next.isNotEmpty())
            prefs[KEY_RELAYS] = org.json.JSONArray(next).toString()
        }
    }

    suspend fun setRelays(list: List<String>) {
        val json = org.json.JSONArray(list).toString()
        context.dataStore.edit { it[KEY_RELAYS] = json }
    }

    /** Clear the stored identity while keeping the draft and relay configuration. */
    suspend fun clearIdentityOnly() {
        context.dataStore.edit { prefs -> clearIdentityKeys(prefs) }
    }

    suspend fun getDraftOnce(): String {
        return draftFlow.first()
    }
}
