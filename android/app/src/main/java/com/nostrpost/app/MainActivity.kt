package com.nostrpost.app

import android.content.Intent
import android.content.pm.ActivityInfo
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
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.view.MotionEvent
import android.view.WindowManager
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import androidx.core.view.doOnPreDraw
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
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
import com.nostrpost.app.security.DeviceOwner
import com.nostrpost.app.security.SecretClip
import com.nostrpost.app.security.SecretUnavailableException
import com.nostrpost.app.settings.BackupScreen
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
import com.nostrpost.app.ui.page
import kotlinx.coroutines.launch

/** How long a tap through another app's window keeps blocking Publish. */
private const val COVERED_MS = 500L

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

    /** The signer that was asked who the person is. Only its answer counts. */
    private var askedSigner: String? = null
    private val getPubKeyLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val asked = askedSigner
        askedSigner = null
        lifecycleScope.launch {
            if (result.resultCode == RESULT_OK && asked != null) {
                val pair = withContext(Dispatchers.IO) { signerRepo.parseGetPublicKeyResult(result.data, asked) }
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

    private fun connectSigner(signer: String) {
        askedSigner = signer
        try {
            getPubKeyLauncher.launch(Nip55.createGetPublicKeyIntent(signer, Nip55.permissions()))
        } catch (_: Exception) {
            askedSigner = null
            Toast.makeText(this, R.string.toast_no_signer_app, Toast.LENGTH_SHORT).show()
        }
    }

    /** What the phone's screen lock is asked to confirm. */
    private enum class Ask(val title: Int) {
        PUBLISH(R.string.owner_post), BACKUP(R.string.owner_backup),
        ASKS_ON(R.string.owner_change), ASKS_OFF(R.string.owner_change)
    }
    private var asked: Ask? = null
    private val ownerLauncher = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val ask = asked
        asked = null
        if (ask != null) onOwnerAnswer(ask, result.resultCode == RESULT_OK)
    }

    private fun askOwner(ask: Ask) {
        val question = DeviceOwner.question(this, getString(ask.title), getString(R.string.owner_reason))
        // A phone without a screen lock has nobody to ask. Its owner chose that.
        if (question == null) return onOwnerAnswer(ask, true)
        asked = ask
        try {
            ownerLauncher.launch(question)
        } catch (_: Exception) {
            asked = null
            onOwnerAnswer(ask, false)
        }
    }

    private fun onOwnerAnswer(ask: Ask, isOwner: Boolean) {
        when (ask) {
            Ask.PUBLISH -> viewModel.onOwnerAnswer(isOwner)
            Ask.BACKUP -> if (isOwner) lifecycleScope.launch {
                try {
                    backupKey = signerRepo.backup()
                } catch (e: kotlinx.coroutines.CancellationException) {
                    throw e
                } catch (_: Exception) {
                    Toast.makeText(this@MainActivity, R.string.backup_failed, Toast.LENGTH_LONG).show()
                }
            }
            Ask.ASKS_ON, Ask.ASKS_OFF -> if (isOwner) changeSettings { prefs.setAsks(ask == Ask.ASKS_ON) }
        }
    }

    /** The private key while its owner looks at it. Never saved, and gone when the app is left. */
    private var backupKey by mutableStateOf<String?>(null)

    override fun onStart() {
        super.onStart()
        if (quick == null) coverWhatIsBehind()
    }

    override fun onStop() {
        super.onStop()
        backupKey = null
        // The next start may be the quick card, which floats over whatever is open.
        if (Build.VERSION.SDK_INT >= 30) setTranslucent(true)
    }

    /**
     * The window can be seen through, for the quick card. Behind a full page that would keep the home screen
     * running unseen and hold this app in its orientation, so a full page says that it covers everything.
     */
    private fun coverWhatIsBehind() {
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_USER
        if (Build.VERSION.SDK_INT < 30) return
        val page = window.decorView
        page.doOnPreDraw {
            // Only after the page is on screen, or there would be a black moment.
            page.post { if (quick == null && lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) setTranslucent(false) }
        }
        page.invalidate()
    }

    private var coveredAt = -COVERED_MS

    /** A window of another app can hide what is really being tapped, so no key screen reacts through one. */
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (event.flags and MotionEvent.FLAG_WINDOW_IS_OBSCURED != 0) {
            coveredAt = SystemClock.uptimeMillis()
            if (window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0) {
                if (event.actionMasked == MotionEvent.ACTION_DOWN) mayPublish()
                return true
            }
        }
        return super.dispatchTouchEvent(event)
    }

    /** False, with a word on why, when the last tap came through another app's window. */
    private fun mayPublish(): Boolean {
        if (SystemClock.uptimeMillis() - coveredAt > COVERED_MS) return true
        Toast.makeText(this, R.string.covered, Toast.LENGTH_LONG).show()
        return false
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) SecretClip.clearIfDue(this)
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
        askedSigner = savedInstanceState?.getString("askedSigner")
        asked = savedInstanceState?.getString("asked")?.let { name -> Ask.entries.find { it.name == name } }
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
                        com.nostrpost.app.composer.ComposerEffect.AskOwner -> askOwner(Ask.PUBLISH)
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
        outState.putString("askedSigner", askedSigner)
        outState.putString("asked", asked?.name)
        super.onSaveInstanceState(outState)
    }

    private fun showQuickEditor() {
        quick?.let { it.focus(); return }
        if (viewModel.state.value.let { it.preparing || it.media != null || (it.loaded && !it.isSetup) }) {
            showFullEditor()
            return
        }
        requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
        if (Build.VERSION.SDK_INT >= 30) setTranslucent(true)
        val editor = QuickEditor(this, viewModel, ::showFullEditor, ::openMedia, ::mayPublish)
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
        if (lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) coverWhatIsBehind()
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
        var signers by remember { mutableStateOf(emptyList<Pair<String, String>>()) }
        val context = LocalContext.current
        val lifecycleOwner = LocalLifecycleOwner.current
        val msgSettingsReset = stringResource(R.string.error_settings_reset)
        val msgCopiedNpub = stringResource(R.string.toast_copied_npub)
        val msgKeyRemoved = stringResource(R.string.toast_key_removed)

        // Re-query installed signers whenever Setup is visible again (e.g. the user installed a
        // signer in the browser and came back). Queries are off the main thread.
        LaunchedEffect(lifecycleOwner, composeState.loaded, composeState.isSetup) {
            if (!composeState.loaded || composeState.isSetup) return@LaunchedEffect
            lifecycleOwner.lifecycle.repeatOnLifecycle(Lifecycle.State.RESUMED) {
                signers = withContext(Dispatchers.IO) {
                    Nip55.getSignerPackages(context).map { it to Nip55.getSignerLabel(context, it) }
                }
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

        val backup = backupKey
        BackHandler(backup != null) { backupKey = null }

        when {
            // The draft is there within a few frames. A spinner would only flash.
            !composeState.loaded -> Box(Modifier.fillMaxSize().page())
            backup != null && composeState.isSetup -> BackupScreen(backup, onDone = { backupKey = null })
            route == AppRoute.SETUP -> {
                SetupScreen(
                    hasSigner = signers.isNotEmpty(),
                    signerLabels = signers.map { it.second },
                    onConnectSigner = { connectSigner(signers[it].first) },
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
                                    pendingImportRaw?.let { SecretClip.clear(context, it) }
                                    nav = AppRoute.COMPOSER
                                } catch (e: Exception) {
                                    importError = (e as? SecretUnavailableException)?.message
                                        ?: "That didn’t work, so nothing was saved. Try again."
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
                    onCreated = { nav = AppRoute.COMPOSER },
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
                    asks = composeState.asks,
                    canAsk = DeviceOwner.canAsk(context),
                    onAsks = { askOwner(if (it) Ask.ASKS_ON else Ask.ASKS_OFF) },
                    onBackup = { askOwner(Ask.BACKUP) },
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
                        // Android 13 and later confirm a copy themselves.
                        if (android.os.Build.VERSION.SDK_INT < 33) Toast.makeText(context, msgCopiedNpub, Toast.LENGTH_SHORT).show()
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
                    onPublish = { if (mayPublish()) viewModel.onPublishClicked() },
                    onBackup = { if (mayPublish()) viewModel.onBackupClicked() },
                    onRemoveKey = viewModel::removeKey,
                    onSettingsClick = { nav = AppRoute.SETTINGS },
                    onRetry = { if (mayPublish()) viewModel.onRetry() },
                    onDismissError = { viewModel.dismissError() },
                    onOpenSettingsFromError = { nav = AppRoute.SETTINGS },
                    onDone = { viewModel.onDoneAfterPublish() },
                    onCancelUpload = viewModel::cancelUpload
                )
            }
        }
    }
}
