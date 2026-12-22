package com.nostrpost.app.composer

import android.content.Intent
import android.content.Context
import android.net.Uri
import com.nostrpost.app.media.*
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.nostrpost.app.signing.SignerRepository
import com.nostrpost.app.storage.Preferences
import com.nostrpost.app.nostr.*
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch

enum class ComposerErrorAction {
    /** Transient publish failure: show Retry. */
    RETRY,

    /** Signing/configuration problem: send the user to Settings. */
    OPEN_SETTINGS,

    /** The text holds a private key: offer to take it out. */
    REMOVE_KEY,

    /** Terminal/self-explanatory message: only allow dismissing. */
    DISMISS
}

/** What one relay did with the note that is on its way. */
enum class RelayLight { WAITING, ACCEPTED, REFUSED, SILENT }

data class PublishedNote(
    val eventId: String,
    val noteId: String,
    val nevent: String,
    val url: String,
    val relayHost: String
)

data class ComposerState(
    val loaded: Boolean = false,
    val saved: Boolean = true,
    val content: String = "",
    val isPublishing: Boolean = false,
    val showSuccess: Boolean = false,
    val publishedNote: PublishedNote? = null,
    val errorMessage: String? = null,
    val errorAction: ComposerErrorAction = ComposerErrorAction.DISMISS,
    val isSetup: Boolean = false,
    val pubkey: String? = null,
    val relays: List<String> = emptyList(),
    val media: Attachment? = null,
    val preparing: Boolean = false,
    val defaultQuality: MediaQuality = MediaQuality.ADAPTIVE,
    val pendingQuality: MediaQuality? = null,
    val blossom: BlossomServer? = BlossomServer.DEFAULT,
    val uploadServer: BlossomServer? = null,
    val failedUploadServer: BlossomServer? = null,
    val uploaded: Boolean = false,
    val uploadPercent: Int? = null,
    /** One light for each relay of the note on its way, in the order of the relays. */
    val lights: List<RelayLight> = emptyList(),
    /** Each post is confirmed with the phone's screen lock. */
    val asks: Boolean = false
) {
    val accepted: Int get() = lights.count { it == RelayLight.ACCEPTED }

    val canUseBackup: Boolean get() = media != null && !uploaded && !isPublishing && !preparing &&
        errorAction == ComposerErrorAction.RETRY && errorMessage != null &&
        failedUploadServer != null && failedUploadServer == blossom &&
        failedUploadServer.base != BlossomServer.DEFAULT.base
}

sealed class ComposerEffect {
    object CloseApp : ComposerEffect()

    /** Ask for the screen lock, then report to [ComposerViewModel.onOwnerAnswer]. */
    object AskOwner : ComposerEffect()
    data class LaunchSignerIntent(
        val intent: Intent
    ) : ComposerEffect()
}

class ComposerViewModel(
    private val prefs: Preferences,
    private val signerRepo: SignerRepository,
    private val relayPublisher: RelayPublisher,
    private val upload: suspend (BlossomServer, Attachment, SignedEvent, (Int) -> Unit) -> UploadedBlob = Blossom::upload
) : ViewModel() {

    private val _state = MutableStateFlow(ComposerState())
    val state: StateFlow<ComposerState> = _state

    private val _effect = MutableStateFlow<ComposerEffect?>(null)
    val effect: StateFlow<ComposerEffect?> = _effect

    private var draftJob: Job? = null
    private val writes = Mutex()
    private var beforeLoad = ""
    private var waitingForSigner: UnsignedEvent? = null
    private var retryEvent: SignedEvent? = null
    private var nextDraft = ""

    init {
        viewModelScope.launch {
            val (draft, pending, setup, pubkey, relays, server, asks) = prefs.launchState()
            val merged = mergeSharedText(mergeSharedText(draft, pending), beforeLoad)
            beforeLoad = ""
            _state.value = state.value.copy(errorMessage = state.value.errorMessage, loaded = true, content = merged, isSetup = setup,
                pubkey = pubkey, relays = relays, blossom = server, asks = asks, saved = merged == draft)
            if (merged != draft) saveDraftImmediately()
            launch {
                prefs.isSetupFlow.collect {
                    if (!it) retryEvent = null
                    _state.value = state.value.copy(isSetup = it)
                }
            }
            launch { prefs.pubkeyFlow.collect { _state.value = state.value.copy(pubkey = it) } }
            launch { prefs.blossomFlow.collect { _state.value = state.value.copy(blossom = it) } }
            launch { prefs.qualityFlow.collect { _state.value = state.value.copy(defaultQuality = it) } }
            launch { prefs.relaysFlow.collect { _state.value = state.value.copy(relays = it) } }
            launch { prefs.asksFlow.collect { _state.value = state.value.copy(asks = it) } }
        }
    }

    fun onContentChange(new: String) {
        if (!state.value.loaded || state.value.isPublishing || state.value.showSuccess) return
        retryEvent = null
        _state.value = state.value.copy(content = new, errorMessage = null, saved = false)
        draftJob?.cancel()
        draftJob = viewModelScope.launch {
            delay(300)
            saveDraftImmediately()
        }
    }

    fun clearEffect() { _effect.value = null }

    fun onSharedText(text: String) {
        if (text.isBlank()) return
        if (holdsKey(text)) {
            _state.value = state.value.copy(errorMessage = "The shared text held a private key, so it was left out.",
                errorAction = ComposerErrorAction.DISMISS)
            return
        }
        val current = state.value
        when {
            !current.loaded -> {
                beforeLoad = mergeSharedText(beforeLoad, text)
                return
            }
            current.isPublishing -> {
                // A share is a future note, never part of a request already approved.
                nextDraft = mergeSharedText(nextDraft, text)
                _state.value = current.copy(saved = false)
            }
            else -> {
                clearEffect()
                retryEvent = null
                _state.value = current.copy(content = mergeSharedText(current.content, text),
                    saved = false, errorMessage = null, publishedNote = null, showSuccess = false)
            }
        }
        draftJob?.cancel()
        viewModelScope.launch { saveDraftImmediately() }
    }

    private fun draftForStorage() = mergeSharedText(state.value.content, nextDraft)

    fun flushDraft() {
        draftJob?.cancel()
        viewModelScope.launch { withContext(kotlinx.coroutines.NonCancellable) { saveDraftImmediately() } }
    }

    private suspend fun saveDraftImmediately(): Boolean = writes.withLock {
        if (!state.value.loaded || state.value.saved) return@withLock true
        val text = draftForStorage()
        if (holdsKey(text)) {
            failSensitiveDraft()
            return@withLock false
        }
        try {
            prefs.setDraft(text)
            if (text == draftForStorage()) {
                _state.value = state.value.copy(saved = true,
                    errorMessage = if (state.value.showSuccess) null else state.value.errorMessage)
            }
            true
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            _state.value = state.value.copy(saved = false,
                errorMessage = "Your draft couldn’t be saved. Is the storage full?",
                errorAction = ComposerErrorAction.DISMISS)
            false
        }
    }

    private fun holdsKey(text: String) = SecretGuard.containsKey(text, state.value.pubkey)

    private fun failSensitiveDraft() {
        _state.value = state.value.copy(
            errorMessage = "This is a private key. Anyone who sees it can post as you.",
            errorAction = ComposerErrorAction.REMOVE_KEY)
    }

    /** Takes every private key out of the text and keeps the rest. */
    fun removeKey() {
        val current = state.value
        if (!current.loaded || current.isPublishing || current.showSuccess) return
        onContentChange(SecretGuard.redacted(current.content, current.pubkey).trim())
    }

    private var preparation: Job? = null
    private var uploaded: UploadedBlob? = null
    private var mediaAuthor: String? = null
    private var uploadPreference: BlossomServer? = null

    // Hold the original only while the editor owns the attachment. Never feed an
    // earlier lossy export back to the encoder, even after a configuration change.
    private class Source(val app: Context, val uri: Uri, val capture: java.io.File?)
    private var source: Source? = null

    fun attach(context: Context, uri: Uri, capture: java.io.File? = null) {
        val current = state.value
        if (current.isPublishing || current.preparing || current.media != null || current.showSuccess) {
            capture?.delete()
            return
        }
        source = Source(context.applicationContext, uri, capture)
        renderMedia(null)
    }

    fun selectQuality(quality: MediaQuality) {
        val current = state.value
        if (current.isPublishing || current.uploaded || current.pendingQuality == quality) return
        if (current.media?.quality == quality) {
            preparation?.cancel()
            _state.value = current.copy(preparing = false, pendingQuality = null)
            return
        }
        renderMedia(quality)
    }

    private fun renderMedia(override: MediaQuality?) {
        val input = source ?: return
        val old = state.value.media
        val previous = preparation
        previous?.cancel()
        _state.value = state.value.copy(preparing = true, pendingQuality = override, errorMessage = null)
        preparation = viewModelScope.launch {
            try {
                previous?.join()
                val quality = override ?: prefs.qualityFlow.first()
                _state.value = state.value.copy(pendingQuality = quality)
                val item = prepare(input.app, input.uri, quality)
                retryEvent = null
                old?.file?.delete()
                _state.value = state.value.copy(preparing = false, pendingQuality = null, media = item)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                if (old == null) releaseSource()
                _state.value = state.value.copy(preparing = false, pendingQuality = null,
                    errorMessage = if (old != null) "The quality couldn’t be changed. The earlier version is still attached."
                    else "This file couldn’t be prepared safely. Try a smaller photo, or an MP4 video under 150 MB.",
                    errorAction = ComposerErrorAction.DISMISS)
            }
        }
    }

    private fun releaseSource() {
        source?.capture?.delete()
        source = null
    }

    fun removeMedia() {
        if (state.value.isPublishing) return
        preparation?.cancel()
        releaseSource()
        state.value.media?.file?.delete()
        retryEvent = null
        uploaded = null
        mediaAuthor = null
        _state.value = state.value.copy(media = null, uploadServer = null, failedUploadServer = null, uploaded = false, preparing = false, pendingQuality = null, errorMessage = null)
    }

    override fun onCleared() {
        preparation?.cancel()
        releaseSource()
        state.value.media?.file?.delete()
        super.onCleared()
    }

    fun onPublishClicked() = publishDraft(useBackup = false)

    fun onBackupClicked() {
        if (state.value.canUseBackup) publishDraft(useBackup = true)
    }

    /** What the owner of the phone confirmed. The same note can be sent again without asking. */
    private data class Approval(val content: String, val media: String?, val author: String?)
    private var approved: Approval? = null
    private var asking: Pair<Approval, Boolean>? = null

    /** The answer to [ComposerEffect.AskOwner]. */
    fun onOwnerAnswer(isOwner: Boolean) {
        val (approval, useBackup) = asking ?: return
        asking = null
        if (!isOwner) return
        approved = approval
        publishDraft(useBackup)
    }

    private fun publishDraft(useBackup: Boolean) {
        val current = state.value
        val content = current.content.trim()
        if (!current.loaded || !current.isSetup || current.isPublishing || current.showSuccess || current.preparing || (content.isEmpty() && current.media == null)) return
        if (holdsKey(content)) {
            failSensitiveDraft()
            return
        }
        if (!relayPublisher.isOnline()) {
            // Say so before the key is touched or the scene starts.
            _state.value = current.copy(errorMessage = RelayPublisher.OFFLINE, errorAction = ComposerErrorAction.RETRY)
            flushDraft()
            return
        }
        val approval = Approval(content, current.media?.hash, current.pubkey)
        if (current.asks && approved != approval) {
            asking = approval to useBackup
            _effect.value = ComposerEffect.AskOwner
            return
        }
        draftJob?.cancel()
        _state.value = current.copy(isPublishing = true, errorMessage = null, failedUploadServer = null, publishedNote = null,
            lights = List(RelayPublisher.targets(current.relays).size) { RelayLight.WAITING })
        runPublish {
            if (!saveDraftImmediately()) {
                fail("Your draft couldn’t be saved, so nothing was sent. Is the storage full?")
                return@runPublish
            }
            val item = current.media
            if (item != null) {
                if (current.relays.isEmpty()) {
                    fail("Choose a relay before uploading.", ComposerErrorAction.OPEN_SETTINGS)
                    return@runPublish
                }
                val author = signerRepo.getStoredPubkey()
                if (author == null || current.pubkey != author || (mediaAuthor != null && mediaAuthor != author)) {
                    fail("You switched accounts. Remove the file and add it again.", ComposerErrorAction.DISMISS)
                    return@runPublish
                }
                mediaAuthor = author
                if (uploaded == null) {
                    val primary = current.blossom
                    if (primary == null || prefs.blossomFlow.first() != primary) {
                        fail("Check your media server in Settings first.", ComposerErrorAction.OPEN_SETTINGS)
                        return@runPublish
                    }
                    uploadPreference = primary
                    val server = if (useBackup) BlossomServer.DEFAULT else primary
                    // Snapshot across the external signer round trip. A later settings
                    // change must not redirect an authorization or an uploaded retry.
                    _state.value = state.value.copy(uploadServer = server)
                    sign("Upload media to ${server.base.host}", Blossom.KIND,
                        Blossom.authorization(server, item.hash, System.currentTimeMillis()/1000))
                    return@runPublish
                }
            }
            signNote()
        }
    }

    private suspend fun signNote() {
        val item = state.value.media
        val caption = state.value.content.trim()
        val blob = if (item == null) null else requireNotNull(uploaded)
        val content = if (blob == null) caption else listOf(caption, blob.url)
            .filter { it.isNotBlank() }.joinToString("\n\n")
        val tags = if (item == null || blob == null) emptyList() else listOf(listOfNotNull(
            "imeta", "url ${blob.url}", "m ${item.mime}", "x ${blob.hash}", "size ${blob.size}",
            blob.dimensions?.let { "dim $it" }
        ))
        val cached = retryEvent
        if (cached != null && cached.content == content && cached.tags == tags &&
            cached.pubkey == signerRepo.getStoredPubkey()) publish(cached)
        else sign(content, 1, tags)
    }

    private suspend fun sign(content: String, kind: Int, tags: List<List<String>>) {
        when (signerRepo.getStoredSignerMode()) {
            "local" -> handleSignature(signerRepo.signLocally(content, kind, tags))
            "nip55" -> {
                val signed = signerRepo.tryBackgroundSign(content, kind, tags)
                if (signed != null) handleSignature(signed)
                else {
                    val request = signerRepo.buildSignIntent(content, kind, tags)
                    if (request == null) fail("Your signer app isn’t available.", ComposerErrorAction.OPEN_SETTINGS)
                    else {
                        waitingForSigner = request.unsigned
                        _effect.value = ComposerEffect.LaunchSignerIntent(request.intent)
                    }
                }
            }
            else -> fail("Choose who you post as in Settings.", ComposerErrorAction.OPEN_SETTINGS)
        }
    }

    private var publishing: Job? = null

    /** Stops while the file is on its way to the media server. The note itself is not out yet. */
    fun cancelUpload() {
        val percent = state.value.uploadPercent ?: return
        publishing?.cancel()
        val server = state.value.uploadServer?.base?.host
        fail("You stopped before the note was sent. The file may already be public on $server.", ComposerErrorAction.DISMISS)
        // A server keeps nothing of an incomplete file, so there is nothing to tell.
        if (percent < 100) dismissError()
    }

    private fun runPublish(block: suspend () -> Unit) {
        publishing = viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                fail("That didn’t work. Your draft is still here.")
            }
        }
    }

    fun onSignerActivityResult(data: Intent?, resultCode: Int) {
        val expected = waitingForSigner ?: return
        waitingForSigner = null
        if (resultCode != android.app.Activity.RESULT_OK) {
            fail("You didn’t sign it, so nothing was sent.", ComposerErrorAction.DISMISS)
            return
        }
        runPublish {
            handleSignature(withContext(Dispatchers.Default) { signerRepo.parseSignResult(data, expected) })
        }
    }

    private suspend fun handleSignature(result: SignerRepository.SignOutcome) {
        when (result) {
            is SignerRepository.SignOutcome.Signed -> {
                val event = result.event
                if (state.value.media != null && event.pubkey != mediaAuthor) {
                    fail("You switched accounts. Remove the file and add it again.", ComposerErrorAction.DISMISS)
                    return
                }
                if (event.kind == Blossom.KIND) {
                    val item = requireNotNull(state.value.media)
                    val server = requireNotNull(state.value.uploadServer)
                    if (uploadPreference == null || prefs.blossomFlow.first() != uploadPreference) {
                        fail("The media server changed. Check it and publish again.", ComposerErrorAction.DISMISS)
                        return
                    }
                    _state.value = state.value.copy(uploadPercent = 0)
                    try {
                        uploaded = upload(server, item, event) { progress ->
                            viewModelScope.launch {
                                if (state.value.uploadPercent != null)
                                    _state.value = state.value.copy(uploadPercent = progress)
                            }
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (error: Exception) {
                        fail(uploadErrorMessage(server.base.host, error), failedServer = uploadPreference)
                        return
                    }
                    releaseSource()
                    _state.value = state.value.copy(uploadPercent = null, uploaded = true)
                    signNote()
                } else {
                    check(event.kind == 1)
                    publish(event)
                }
            }
            is SignerRepository.SignOutcome.Error -> fail(result.message,
                if (result.canRetry) ComposerErrorAction.RETRY else ComposerErrorAction.OPEN_SETTINGS)
            SignerRepository.SignOutcome.Cancelled -> fail("You didn’t sign it, so nothing was sent.", ComposerErrorAction.DISMISS)
            SignerRepository.SignOutcome.SignerUnavailable -> fail("Your signer app isn’t available.", ComposerErrorAction.OPEN_SETTINGS)
        }
    }

    private fun fail(
        message: String,
        action: ComposerErrorAction = ComposerErrorAction.RETRY,
        failedServer: BlossomServer? = null
    ) {
        val merged = nextDraft.isNotBlank()
        if (merged) retryEvent = null
        _state.value = state.value.copy(content = draftForStorage(), isPublishing = false, uploadPercent = null,
            failedUploadServer = failedServer,
            uploadServer = state.value.uploadServer.takeIf { uploaded != null },
            errorMessage = if (merged) "$message The text you shared meanwhile was added, so read it once more." else message,
            errorAction = if (merged) ComposerErrorAction.DISMISS else action)
        nextDraft = ""
    }

    private suspend fun publish(event: SignedEvent) {
        // Re-send the exact event on a retry after a lost acknowledgement.
        retryEvent = event
        val relays = RelayPublisher.targets(prefs.relaysFlow.first())
        _state.value = state.value.copy(lights = List(relays.size) { RelayLight.WAITING })
        val lights = ++flight
        val result = withContext(Dispatchers.IO) {
            relayPublisher.publish(event, relays) { answer ->
                viewModelScope.launch { if (lights == flight) light(relays.indexOf(answer.relay), answer) }
            }
        }
        if (!result.success) {
            fail(result.error ?: "No relay confirmed your note.")
            return
        }
        retryEvent = null
        approved = null
        // Never leak private relay paths, query tokens or unpublished destinations in links.
        val hints = listOfNotNull(result.relay?.takeIf { it in RelayConfig.DEFAULT_RELAYS })
        val nevent = Nip19.nevent(event.id, hints, event.pubkey, event.kind)
        val note = PublishedNote(event.id, Nip19.note(event.id), nevent, Nip19.njumpUrl(nevent),
            PublishErrorFormatter.hostOf(result.relay.orEmpty()))
        val next = nextDraft
        nextDraft = ""
        state.value.media?.file?.delete()
        uploaded = null
        mediaAuthor = null
        _state.value = state.value.copy(media = null, uploadServer = null, failedUploadServer = null, uploaded = false, content = next, saved = false, isPublishing = false,
            showSuccess = next.isEmpty(), publishedNote = note, errorMessage = null)
        saveDraftImmediately()
    }

    /** Counts the posts, so a late answer never lights a relay of the next one. */
    private var flight = 0

    private fun light(index: Int, answer: RelayAttempt) {
        if (index !in state.value.lights.indices) return
        val light = when {
            answer.isDelivered -> RelayLight.ACCEPTED
            answer is RelayAttempt.Rejected -> RelayLight.REFUSED
            else -> RelayLight.SILENT
        }
        _state.value = state.value.copy(lights = state.value.lights.toMutableList().also { it[index] = light })
    }

    fun onDoneAfterPublish() {
        if (!state.value.showSuccess) return
        if (state.value.saved) _effect.value = ComposerEffect.CloseApp
        else {
            dismissError()
            flushDraft()
        }
    }

    fun onQuickCompose() {
        if (state.value.showSuccess && state.value.saved) {
            clearEffect()
            _state.value = state.value.copy(showSuccess = false, publishedNote = null)
        }
    }

    fun onRetry() = onPublishClicked()
    fun dismissError() { _state.value = state.value.copy(errorMessage = null) }
}

/** Merge shared text without truncating it or destroying an existing draft. */
internal fun mergeSharedText(current: String, shared: String): String {
    val trimmedShared = shared.trim()
    if (trimmedShared.isEmpty()) return current
    return if (current.isBlank()) trimmedShared else current.trimEnd() + "\n\n" + trimmedShared
}
