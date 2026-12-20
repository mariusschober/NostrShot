package com.nostrpost.app

import android.content.Intent
import androidx.activity.result.PickVisualMediaRequest
import androidx.core.content.FileProvider
import com.nostrpost.app.widget.PHOTO
import com.nostrpost.app.widget.VIDEO
import java.io.File
import androidx.activity.OnBackPressedCallback
import androidx.activity.compose.BackHandler
import com.nostrpost.app.composer.QuickEditor
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import android.net.Uri
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import com.nostrpost.app.composer.ComposerScreen
import com.nostrpost.app.composer.ComposerViewModel
import com.nostrpost.app.nostr.RelayPublisher
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.settings.ConfirmIdentityScreen
import com.nostrpost.app.settings.CreateIdentityScreen
import com.nostrpost.app.settings.ImportScreen
import com.nostrpost.app.settings.SettingsScreen
import com.nostrpost.app.settings.SetupScreen
import com.nostrpost.app.signing.KeyImport
import com.nostrpost.app.signing.Nip55
import com.nostrpost.app.signing.SignerRepository
import com.nostrpost.app.storage.Preferences
import com.nostrpost.app.ui.NostrShotTheme
import com.nostrpost.app.ui.SecureWindow
import kotlinx.coroutines.launch

class MainActivity : ComponentActivity() {

    private var quick: QuickEditor? = null
    private var quickJob: kotlinx.coroutines.Job? = null
    private val quickBack = object : OnBackPressedCallback(false) {
        override fun handleOnBackPressed() { quick?.dismiss() }
    }

    private var composeRequest by mutableIntStateOf(0)
    private lateinit var prefs: Preferences
    private lateinit var secretStore: AndroidKeystoreSecretStore
    private lateinit var signerRepo: SignerRepository
    private lateinit var viewModel: ComposerViewModel

    // For get_public_key
    private val getPubKeyLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        lifecycleScope.launch {
            if (result.resultCode == RESULT_OK) {
                val pair = withContext(Dispatchers.IO) { signerRepo.parseGetPublicKeyResult(result.data) }
                if (pair != null) {
                    try {
                        signerRepo.storeNip55Identity(pair.first, pair.second)
                    } catch (_: Exception) {
                        Toast.makeText(this@MainActivity, R.string.error_storage, Toast.LENGTH_LONG).show()
                        return@launch
                    }
                    Toast.makeText(this@MainActivity, getString(R.string.toast_signer_connected), Toast.LENGTH_SHORT).show()
                } else {
                    Toast.makeText(this@MainActivity, getString(R.string.toast_signer_pubkey_failed), Toast.LENGTH_LONG).show()
                }
            } else {
                Toast.makeText(this@MainActivity, getString(R.string.toast_signer_cancelled), Toast.LENGTH_SHORT).show()
            }
        }
    }

    private val signEventLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        viewModel.onSignerActivityResult(result.data, result.resultCode)
    }

    private val captures get() = File(cacheDir, "captures")
    private var pendingCamera: File? = null
    private val picker = registerForActivityResult(ActivityResultContracts.PickVisualMedia()) { uri ->
        if (uri != null) viewModel.attach(applicationContext, uri)
    }
    private val takePhoto = registerForActivityResult(ActivityResultContracts.TakePicture(), ::cameraResult)
    private val takeVideo = registerForActivityResult(ActivityResultContracts.CaptureVideo(), ::cameraResult)

    private fun cameraUri(file: File) = FileProvider.getUriForFile(this, "$packageName.shots", file)

    private fun cameraResult(ok: Boolean) {
        val file = pendingCamera ?: return
        pendingCamera = null
        val uri = cameraUri(file)
        revokeUriPermission(uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
        if (ok && file.length() > 0) viewModel.attach(applicationContext, uri, file)
        else {
            file.delete()
            if (ok) Toast.makeText(this, R.string.camera_error, Toast.LENGTH_LONG).show()
        }
    }

    private fun openMedia(mode: String?) {
        if (pendingCamera != null || viewModel.state.value.let { it.isPublishing || it.media != null || it.preparing }) return
        try {
            if (mode == null) {
                picker.launch(PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageAndVideo))
                return
            }
            captures.mkdirs()
            val file = File.createTempFile("capture-", if (mode == VIDEO) ".mp4" else ".jpg", captures)
            pendingCamera = file
            if (mode == VIDEO) takeVideo.launch(cameraUri(file)) else takePhoto.launch(cameraUri(file))
        } catch (_: Exception) {
            pendingCamera?.delete()
            pendingCamera = null
            Toast.makeText(this, R.string.camera_error, Toast.LENGTH_LONG).show()
        }
    }

    private fun startCapture(request: Intent) {
        val mode = request.action ?: return
        if (mode != PHOTO && mode != VIDEO) return
        // Never repeat capture on rotation or when restoring a task from recents.
        request.action = Intent.ACTION_MAIN
        if (request.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) openMedia(mode)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        val quickStart = savedInstanceState?.getBoolean("quickEditor") ?: intent.isQuickEntry()
        if (quickStart) setTheme(R.style.Theme_NostrShot) else installSplashScreen()
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        pendingCamera = savedInstanceState?.getString("pendingCamera")?.let { File(captures, it) }
        val app = applicationContext
        prefs = Preferences(app)
        secretStore = AndroidKeystoreSecretStore(app)
        signerRepo = SignerRepository(app, prefs, secretStore)
        viewModel = ViewModelProvider(this, object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T {
                return ComposerViewModel(
                    prefs,
                    signerRepo,
                    RelayPublisher { com.nostrpost.app.nostr.NetworkMonitor.isOnline(app) }
                ) as T
            }
        })[ComposerViewModel::class.java]

        // Share target pre-process: only for a fresh launch, and only after the ViewModel exists.
        // On rotation the activity is recreated with the same launch Intent, which must not be
        // applied a second time.
        if (savedInstanceState == null) {
            handleShareIntent(intent)
        }

        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                viewModel.effect.collect { effect ->
                    if (effect == null) return@collect
                    viewModel.clearEffect()
                    when (effect) {
                        is com.nostrpost.app.composer.ComposerEffect.LaunchSignerIntent -> {
                            try {
                                signEventLauncher.launch(effect.intent)
                            } catch (_: Exception) {
                                viewModel.onSignerActivityResult(null, RESULT_CANCELED)
                                Toast.makeText(this@MainActivity, R.string.toast_signer_launch_failed, Toast.LENGTH_LONG).show()
                            }
                        }
                        com.nostrpost.app.composer.ComposerEffect.CloseApp -> finishAndRemoveTask()
                    }
                }
            }
        }

        onBackPressedDispatcher.addCallback(this, quickBack)
        if (quickStart) showQuickEditor() else showFullEditor()
        if (savedInstanceState == null) startCapture(intent)
        val keep = pendingCamera
        lifecycleScope.launch(Dispatchers.IO) {
            val cutoff = System.currentTimeMillis() - 86400000
            captures.listFiles()?.filter { it != keep && it.lastModified() < cutoff }?.forEach { it.delete() }
            cacheDir.listFiles()?.filter { it.name.startsWith("shot-") && it.lastModified() < cutoff &&
                it != viewModel.state.value.media?.file }?.forEach { it.delete() }
        }
    }

    private fun Intent.isQuickEntry() = action != Intent.ACTION_SEND &&
        getBooleanExtra("quick_compose", false)

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("pendingCamera", pendingCamera?.name)
        outState.putBoolean("quickEditor", quick != null)
        super.onSaveInstanceState(outState)
    }

    private fun showQuickEditor() {
        quick?.let { it.focus(); return }
        if (viewModel.state.value.let { it.preparing || it.media != null || (it.loaded && !it.isSetup) }) {
            showFullEditor()
            return
        }
        val editor = QuickEditor(this, viewModel, ::showFullEditor, ::openMedia)
        quick = editor
        quickBack.isEnabled = true
        quickJob = lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.STARTED) {
                viewModel.state.collect { snapshot ->
                    if (snapshot.media != null || snapshot.preparing || (snapshot.loaded && !snapshot.isSetup)) showFullEditor()
                    else editor.render(snapshot)
                }
            }
        }
    }

    private fun showFullEditor() {
        quickJob?.cancel()
        quick?.detach()
        quick = null
        quickBack.isEnabled = false
        setContent {
            NostrShotTheme {
                androidx.compose.material3.Surface(Modifier.fillMaxSize()) {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
                        AppRoot()
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        composeRequest++
        if (intent.action != Intent.ACTION_SEND) viewModel.onQuickCompose()
        handleShareIntent(intent)
        if (intent.isQuickEntry()) showQuickEditor()
        else if (quick != null) showFullEditor()
        startCapture(intent)
    }

    /**
     * Clears the clipboard only when it still contains the imported secret (never unrelated
     * clipboard content).
     */
    private fun clearClipboardIfMatches(imported: String) {
        try {
            val clipboard = getSystemService(android.content.ClipboardManager::class.java) ?: return
            val clip = clipboard.primaryClip ?: return
            if (clip.itemCount == 0) return
            val current = clip.getItemAt(0).text?.toString() ?: return
            if (current.trim() == imported.trim()) {
                clipboard.clearPrimaryClip()
            }
        } catch (_: Exception) {
            // Clipboard access is best-effort; never fail the import because of it.
        }
    }

    private fun handleShareIntent(intent: Intent?) {
        if (!::viewModel.isInitialized) return
        if (intent?.action == Intent.ACTION_SEND && intent.type?.startsWith("text/") == true) {
            val shared = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim()
            if (!shared.isNullOrBlank()) {
                // The ViewModel decides whether to apply immediately or queue until setup.
                viewModel.onSharedText(shared)
            }
        }
    }

    private fun changeSettings(block: suspend () -> Unit) {
        lifecycleScope.launch {
            try {
                block()
            } catch (e: kotlinx.coroutines.CancellationException) {
                throw e
            } catch (_: Exception) {
                Toast.makeText(this@MainActivity, R.string.error_storage, Toast.LENGTH_LONG).show()
            }
        }
    }

    override fun onPause() {
        super.onPause()
        viewModel.flushDraft()
    }

    @Composable
    private fun AppRoot() {
        val composeState by viewModel.state.collectAsStateWithLifecycle()
        // Only a plain route name: secrets and pending imports stay out of saved instance state.
        var nav by rememberSaveable { mutableStateOf(AppRoute.COMPOSER) }
        var importError by remember { mutableStateOf<String?>(null) }
        var pendingImport by remember { mutableStateOf<KeyImport.Result.Ok?>(null) }
        var pendingImportRaw by remember { mutableStateOf<String?>(null) }
        var importing by remember { mutableStateOf(false) }
        DisposableEffect(pendingImport) {
            val secret = pendingImport?.secret
            onDispose { secret?.fill(0) }
        }
        var signerAvailable by remember { mutableStateOf(false) }
        var signerLabels by remember { mutableStateOf(emptyList<String>()) }
        val context = LocalContext.current
        val lifecycleOwner = LocalLifecycleOwner.current
        val msgSettingsReset = stringResource(R.string.error_settings_reset)
        val msgNoSignerApp = stringResource(R.string.toast_no_signer_app)
        val msgKeyImported = stringResource(R.string.toast_key_imported)
        val msgIdentityCreated = stringResource(R.string.toast_identity_created)
        val msgCopiedNpub = stringResource(R.string.toast_copied_npub)
        val msgKeyRemoved = stringResource(R.string.toast_key_removed)

        // Re-query installed signers whenever Setup is visible again (e.g. the user installed a
        // signer in the browser and came back). Queries are off the main thread.
        LaunchedEffect(lifecycleOwner, composeState.loaded, composeState.isSetup) {
            if (!composeState.loaded || composeState.isSetup) return@LaunchedEffect
            lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                val state = kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                    val packages = Nip55.getSignerPackages(context)
                    Pair(packages.isNotEmpty(), packages.map { Nip55.getSignerLabel(context, it) })
                }
                signerAvailable = state.first
                signerLabels = state.second
            }
        }

        LaunchedEffect(Unit) {
            Preferences.preferencesResetEvents.collect {
                Toast.makeText(
                    context,
                    msgSettingsReset,
                    Toast.LENGTH_LONG
                ).show()
            }
        }

        val route = when {
            composeState.isSetup -> if (nav == AppRoute.SETTINGS) nav else AppRoute.COMPOSER
            nav == AppRoute.COMPOSER || nav == AppRoute.SETTINGS -> AppRoute.SETUP
            else -> AppRoute.resolve(nav, pendingImport != null)
        }
        LaunchedEffect(route, composeState.loaded) { if (composeState.loaded) nav = route }
        LaunchedEffect(composeRequest) {
            if (composeRequest > 0 && composeState.isSetup) nav = AppRoute.COMPOSER
        }
        BackHandler(route == AppRoute.COMPOSER &&
            (composeState.isPublishing || composeState.preparing || composeState.media != null)) {
            moveTaskToBack(true)
        }
        BackHandler(route == AppRoute.SETTINGS) { nav = AppRoute.COMPOSER }
        BackHandler(route == AppRoute.IMPORT) { nav = AppRoute.SETUP }
        BackHandler(route == AppRoute.CONFIRM) {
            if (!importing) {
                pendingImport = null
                pendingImportRaw = null
                nav = AppRoute.IMPORT
            }
        }

        when {
            !composeState.loaded -> {
                Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
            route == AppRoute.SETUP -> {
                SetupScreen(
                    hasSigner = signerAvailable,
                    signerLabels = signerLabels,
                    onConnectSigner = {
                        val perms = Nip55.permissionsForKind1()
                        val intent = Nip55.createGetPublicKeyIntent(perms)
                        try {
                            getPubKeyLauncher.launch(intent)
                        } catch (e: Exception) {
                            Toast.makeText(context, msgNoSignerApp, Toast.LENGTH_SHORT).show()
                        }
                    },
                    onUseLocal = { importError = null; nav = AppRoute.IMPORT },
                    onCreateNew = { nav = AppRoute.CREATE },
                    onInstallAmber = {
                        try {
                            val i = Intent(Intent.ACTION_VIEW, Uri.parse("https://github.com/greenart7c3/Amber"))
                            startActivity(i)
                        } catch (_: Exception) {}
                    }
                )
            }
            route == AppRoute.IMPORT -> {
                // Mark window secure during import
                SecureWindow()
                ImportScreen(
                    onImport = { input ->
                        importError = null
                        when (val parsed = KeyImport.parse(input)) {
                            is KeyImport.Result.Error -> {
                                importError = parsed.message
                            }
                            is KeyImport.Result.Ok -> {
                                // Do not save yet: show the full npub and require confirmation.
                                pendingImport?.secret?.fill(0)
                                pendingImport = parsed
                                pendingImportRaw = input
                                nav = AppRoute.CONFIRM
                            }
                        }
                    },
                    onBack = { nav = AppRoute.SETUP },
                    error = importError
                )
            }
            route == AppRoute.CONFIRM -> {
                val pending = pendingImport
                if (pending == null) {
                    LaunchedEffect(Unit) { nav = AppRoute.IMPORT }
                } else {
                    ConfirmIdentityScreen(
                        pubkeyHex = pending.pubkeyHex,
                        saving = importing,
                        onConfirm = confirm@{
                            if (importing) return@confirm
                            importing = true
                            val copy = pending.secret.copyOf()
                            lifecycleScope.launch {
                                try {
                                    withContext(kotlinx.coroutines.NonCancellable) {
                                        signerRepo.storeLocalIdentity(copy, pending.pubkeyHex)
                                    }
                                    pendingImportRaw?.let { clearClipboardIfMatches(it) }
                                    Toast.makeText(context, msgKeyImported, Toast.LENGTH_SHORT).show()
                                    nav = AppRoute.COMPOSER
                                } catch (e: Exception) {
                                    importError = e.message ?: "Import failed"
                                    nav = AppRoute.IMPORT
                                } finally {
                                    importing = false
                                    copy.fill(0)
                                    pending.secret.fill(0)
                                    pendingImport = null
                                    pendingImportRaw = null
                                }
                            }
                        },
                        onBack = {
                            pending.secret.fill(0)
                            pendingImport = null
                            pendingImportRaw = null
                            nav = AppRoute.IMPORT
                        }
                    )
                }
            }
            route == AppRoute.CREATE -> {
                CreateIdentityScreen(
                    onStore = { secret, pubkeyHex ->
                        signerRepo.storeLocalIdentity(secret, pubkeyHex)
                    },
                    onCreated = {
                        Toast.makeText(context, msgIdentityCreated, Toast.LENGTH_SHORT).show()
                        nav = AppRoute.COMPOSER
                    },
                    onError = { message ->
                        Toast.makeText(context, message, Toast.LENGTH_LONG).show()
                        nav = AppRoute.SETUP
                    },
                    onBack = { nav = AppRoute.SETUP }
                )
            }
            route == AppRoute.SETTINGS -> {
                val relays = composeState.relays
                val pubkey by prefs.pubkeyFlow.collectAsState(initial = null)
                val mode by prefs.signerModeFlow.collectAsState(initial = null)
                val pkg by prefs.signerPackageFlow.collectAsState(initial = null)
                val prot by prefs.keyProtectionFlow.collectAsState(initial = null)

                // Resolve a missing protection level once (e.g. old installs) without a
                // composable side-effect that could render "checking…" forever.
                var resolvedProtection by remember(mode, prot) { mutableStateOf(prot) }
                LaunchedEffect(mode, prot) {
                    resolvedProtection = if (prot != null) {
                        prot
                    } else if (mode == "local") {
                        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
                            secretStore.getProtectionLevel()
                        } ?: "Unknown"
                    } else {
                        null
                    }
                }

                SettingsScreen(
                    blossom = composeState.blossom,
                    onSaveBlossom = prefs::setBlossom,
                    defaultQuality = composeState.defaultQuality,
                    onQuality = { value -> changeSettings { prefs.setQuality(value) } },
                    pubkeyHex = pubkey,
                    signerMode = mode,
                    signerPackage = pkg,
                    protectionLevel = resolvedProtection,
                    relays = relays,
                    onCopyNpub = { npub ->
                        getSystemService(android.content.ClipboardManager::class.java)
                            ?.setPrimaryClip(android.content.ClipData.newPlainText("npub", npub))
                        Toast.makeText(context, msgCopiedNpub, Toast.LENGTH_SHORT).show()
                    },
                    onChangeSigner = {
                        viewModel.removeMedia()
                        changeSettings {
                            signerRepo.clearIdentity()
                            nav = AppRoute.SETUP
                        }
                    },
                    onRemoveKey = {
                        viewModel.removeMedia()
                        changeSettings {
                            signerRepo.clearIdentity()
                            nav = AppRoute.SETUP
                            Toast.makeText(context, msgKeyRemoved, Toast.LENGTH_SHORT).show()
                        }
                    },
                    onAddRelay = { url ->
                        changeSettings {
                            prefs.updateRelays { com.nostrpost.app.nostr.RelayConfig.sanitize(it + url) }
                        }
                    },
                    onRemoveRelay = { url ->
                        changeSettings { prefs.updateRelays { current -> current.filterNot { it == url } } }
                    },
                    onResetRelays = {
                        changeSettings { prefs.setRelays(com.nostrpost.app.nostr.RelayConfig.DEFAULT_RELAYS) }
                    },
                    onBack = { nav = AppRoute.COMPOSER }
                )
            }
            else -> {
                ComposerScreen(
                    state = composeState,
                    onMedia = ::openMedia,
                    onQuality = viewModel::selectQuality,
                    onRemoveMedia = viewModel::removeMedia,
                    onContentChange = { viewModel.onContentChange(it) },
                    onPublish = { viewModel.onPublishClicked() },
                    onBackup = viewModel::onBackupClicked,
                    onSettingsClick = { nav = AppRoute.SETTINGS },
                    onRetry = { viewModel.onRetry() },
                    onDismissError = { viewModel.dismissError() },
                    onOpenSettingsFromError = { nav = AppRoute.SETTINGS },
                    onDone = { viewModel.onDoneAfterPublish() }
                )
            }
        }
    }
}
