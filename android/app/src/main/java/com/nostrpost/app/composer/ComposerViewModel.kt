package com.nostrpost.app.composer

import android.content.Intent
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

    /** Terminal/self-explanatory message: only allow dismissing. */
    DISMISS
}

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
    val relays: List<String> = emptyList()
)

sealed class ComposerEffect {
    object CloseApp : ComposerEffect()
    data class LaunchSignerIntent(
        val intent: Intent
    ) : ComposerEffect()
}

class ComposerViewModel(
    private val prefs: Preferences,
    private val signerRepo: SignerRepository,
    private val relayPublisher: RelayPublisher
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
            val (draft, pending, setup, pubkey, relays) = prefs.launchState()
            val merged = mergeSharedText(mergeSharedText(draft, pending), beforeLoad)
            beforeLoad = ""
            _state.value = ComposerState(errorMessage = state.value.errorMessage, loaded = true, content = merged, isSetup = setup,
                pubkey = pubkey, relays = relays, saved = merged == draft)
            if (merged != draft) saveDraftImmediately()
            launch {
                prefs.isSetupFlow.collect {
                    if (!it) retryEvent = null
                    _state.value = state.value.copy(isSetup = it)
                }
            }
            launch { prefs.pubkeyFlow.collect { _state.value = state.value.copy(pubkey = it) } }
            launch { prefs.relaysFlow.collect { _state.value = state.value.copy(relays = it) } }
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
        if (containsSecret(text)) {
            _state.value = state.value.copy(errorMessage = "Shared text contained a private key and was ignored.",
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
        if (containsSecret(text)) {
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
                errorMessage = "Could not save your draft. Check available storage.",
                errorAction = ComposerErrorAction.DISMISS)
            false
        }
    }

    private fun failSensitiveDraft() {
        _state.value = state.value.copy(
            errorMessage = "Private key detected. Remove it to save or publish this draft.",
            errorAction = ComposerErrorAction.DISMISS)
    }

    fun onPublishClicked() {
        val current = state.value
        val content = current.content.trim()
        if (!current.isSetup || current.isPublishing || current.showSuccess || content.isEmpty()) return
        if (containsSecret(content)) {
            failSensitiveDraft()
            return
        }
        draftJob?.cancel()
        _state.value = current.copy(isPublishing = true, errorMessage = null)
        runPublish {
            if (!saveDraftImmediately()) {
                fail("Could not save the draft. Check available storage and retry.")
                return@runPublish
            }
            val cached = retryEvent
            if (cached != null && cached.content == content && cached.pubkey == signerRepo.getStoredPubkey()) {
                publish(cached)
                return@runPublish
            }
            when (signerRepo.getStoredSignerMode()) {
                "local" -> handleSignature(signerRepo.signLocally(content))
                "nip55" -> {
                    val signed = signerRepo.tryBackgroundSign(content)
                    if (signed != null) handleSignature(signed)
                    else {
                        val request = signerRepo.buildSignIntent(content)
                        if (request == null) fail("Signer unavailable.", ComposerErrorAction.OPEN_SETTINGS)
                        else {
                            waitingForSigner = request.unsigned
                            _effect.value = ComposerEffect.LaunchSignerIntent(request.intent)
                        }
                    }
                }
                else -> fail("Choose a signer in Settings.", ComposerErrorAction.OPEN_SETTINGS)
            }
        }
    }

    private fun runPublish(block: suspend () -> Unit) {
        viewModelScope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                fail("Could not finish publishing. Your draft is still here.")
            }
        }
    }

    fun onSignerActivityResult(data: Intent?, resultCode: Int) {
        val expected = waitingForSigner ?: return
        waitingForSigner = null
        if (resultCode != android.app.Activity.RESULT_OK) {
            fail("Signing cancelled.", ComposerErrorAction.DISMISS)
            return
        }
        runPublish {
            handleSignature(withContext(Dispatchers.Default) { signerRepo.parseSignResult(data, expected) })
        }
    }

    private suspend fun handleSignature(result: SignerRepository.SignOutcome) {
        when (result) {
            is SignerRepository.SignOutcome.Signed -> publish(result.event)
            is SignerRepository.SignOutcome.Error -> fail(result.message, ComposerErrorAction.OPEN_SETTINGS)
            SignerRepository.SignOutcome.Cancelled -> fail("Signing cancelled.", ComposerErrorAction.DISMISS)
            SignerRepository.SignOutcome.SignerUnavailable -> fail("Signer unavailable.", ComposerErrorAction.OPEN_SETTINGS)
        }
    }

    private fun fail(message: String, action: ComposerErrorAction = ComposerErrorAction.RETRY) {
        val merged = nextDraft.isNotBlank()
        if (merged) retryEvent = null
        _state.value = state.value.copy(content = draftForStorage(), isPublishing = false,
            errorMessage = if (merged) "$message Shared text was added. Review the draft before publishing." else message,
            errorAction = if (merged) ComposerErrorAction.DISMISS else action)
        nextDraft = ""
    }

    private suspend fun publish(event: SignedEvent) {
        // Re-send the exact event on a retry after a lost acknowledgement.
        retryEvent = event
        val relays = prefs.relaysFlow.first()
        val result = withContext(Dispatchers.IO) { relayPublisher.publish(event, relays) }
        if (!result.success) {
            fail(result.error ?: "No relay acknowledged this note.")
            return
        }
        retryEvent = null
        // Never leak private relay paths, query tokens or unpublished destinations in links.
        val hints = listOfNotNull(result.relay?.takeIf { it in RelayConfig.DEFAULT_RELAYS })
        val nevent = Nip19.nevent(event.id, hints, event.pubkey, event.kind)
        val note = PublishedNote(event.id, Nip19.note(event.id), nevent, Nip19.njumpUrl(nevent),
            PublishErrorFormatter.hostOf(result.relay.orEmpty()))
        val next = nextDraft
        nextDraft = ""
        _state.value = state.value.copy(content = next, saved = false, isPublishing = false,
            showSuccess = next.isEmpty(), publishedNote = note, errorMessage = null)
        saveDraftImmediately()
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

private val nsecPattern = Regex("nsec1[023456789acdefghjklmnpqrstuvwxyz]{58}", RegexOption.IGNORE_CASE)
internal fun containsSecret(content: String): Boolean = nsecPattern.containsMatchIn(content)

/** Merge shared text without truncating it or destroying an existing draft. */
internal fun mergeSharedText(current: String, shared: String): String {
    val trimmedShared = shared.trim()
    if (trimmedShared.isEmpty()) return current
    return if (current.isBlank()) trimmedShared else current.trimEnd() + "\n\n" + trimmedShared
}
