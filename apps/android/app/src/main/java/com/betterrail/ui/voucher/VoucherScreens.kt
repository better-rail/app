package com.betterrail.ui.voucher

import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.runtime.CompositionLocalProvider
import android.app.Application
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.rememberTextFieldState
import androidx.compose.foundation.text.input.setTextAndPlaceCursorAtEnd
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LoadingIndicator
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.hilt.lifecycle.viewmodel.compose.hiltViewModel
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewModelScope
import com.betterrail.R
import com.betterrail.data.cache.QueryState
import com.betterrail.data.prefs.Voucher
import com.betterrail.data.stations.StationsRepository
import com.betterrail.data.telemetry.Analytics
import com.betterrail.data.telemetry.Telemetry
import com.betterrail.data.vouchers.CapacityLimit
import com.betterrail.data.vouchers.VoucherAvailability
import com.betterrail.data.vouchers.OrderState
import com.betterrail.data.vouchers.VoucherError
import com.betterrail.data.vouchers.VoucherRepository
import com.betterrail.data.vouchers.VoucherTrain
import com.betterrail.data.vouchers.extractVoucherCode
import com.betterrail.data.vouchers.normalizeIsraeliMobile
import com.betterrail.data.vouchers.voucherError
import com.betterrail.data.vouchers.trackVoucherFailure
import com.betterrail.data.vouchers.arrival
import com.betterrail.data.vouchers.departure
import com.betterrail.data.vouchers.VOUCHER_STATION_ID
import com.betterrail.data.time.IsraelTime
import com.betterrail.ui.components.NavigateUpLabel
import com.betterrail.ui.components.PrimaryButton
import com.betterrail.ui.rememberHaptics
import com.betterrail.ui.theme.BetterRailTheme
import dagger.assisted.Assisted
import dagger.assisted.AssistedFactory
import dagger.assisted.AssistedInject
import dagger.hilt.android.lifecycle.HiltViewModel
import io.sentry.android.replay.sentryReplayMask
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.drop
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import javax.inject.Inject

private const val CODE_LENGTH = 5
private const val RESEND_COOLDOWN_SECONDS = 30


/** "Voucher to Jerusalem" or "from Jerusalem", by where the voucher's leg departs. */
@Composable
fun voucherTitle(fromStationId: Int): String =
    stringResource(if (fromStationId == VOUCHER_STATION_ID) R.string.voucher_titleFrom else R.string.voucher_titleTo)

@Composable
private fun errorText(error: VoucherError): String = when (error) {
    VoucherError.Connection -> stringResource(R.string.voucher_connectionError)
    VoucherError.CodeExpired -> stringResource(R.string.voucher_codeExpired)
    is VoucherError.Known -> stringResource(
        when (error.code) {
            "INVALID_OTP" -> R.string.voucher_errors_INVALID_OTP
            "OTP_NOT_FOUND" -> R.string.voucher_errors_OTP_NOT_FOUND
            else -> R.string.voucher_errors_MAX_PASSENGERS_PER_TRIP_EXCEEDED
        },
    )
    is VoucherError.Message -> error.text
    VoucherError.MaybeOrdered -> stringResource(R.string.voucher_orderMayHaveGoneThrough)
    VoucherError.Generic -> stringResource(R.string.voucher_genericError)
}

private enum class HeaderAction { Close, Back, None }

/** The voucher sheet's header (RN voucher/_layout.tsx): the page color, an accent-colored title and icon. */
@Composable
private fun VoucherScaffold(
    title: String,
    action: HeaderAction,
    onAction: () -> Unit,
    footer: (@Composable () -> Unit)? = null,
    content: @Composable ColumnScope.() -> Unit,
) {
    val colors = BetterRailTheme.colors
    val scrollBehavior = TopAppBarDefaults.pinnedScrollBehavior()
    Scaffold(
        modifier = Modifier.nestedScroll(scrollBehavior.nestedScrollConnection),
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = { Text(title, style = BetterRailTheme.skin.heading(17f, FontWeight.Normal)) },
                navigationIcon = {
                    when (action) {
                        HeaderAction.Close -> IconButton(onClick = onAction) {
                            Icon(Icons.Filled.Close, contentDescription = stringResource(R.string.common_close), tint = colors.accentText)
                        }
                        HeaderAction.Back -> IconButton(onClick = onAction) {
                            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(NavigateUpLabel), tint = colors.accentText)
                        }
                        HeaderAction.None -> Unit
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(containerColor = colors.background, titleContentColor = colors.accentText),
                scrollBehavior = scrollBehavior,
            )
        },
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding).imePadding()) {
            Column(
                Modifier
                    .weight(1f)
                    .verticalScroll(rememberScrollState())
                    .padding(16.dp)
                    .padding(bottom = 4.dp),
                content = content,
            )
            // Pinned below the scrolling content
            footer?.let { Box(Modifier.padding(horizontal = 16.dp).padding(bottom = 16.dp).navigationBarsPadding()) { it() } }
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Phone

@HiltViewModel
class VoucherOrderViewModel @Inject constructor(app: Application, private val vouchers: VoucherRepository) : AndroidViewModel(app) {
    private val _sending = MutableStateFlow(false)
    val sending: StateFlow<Boolean> = _sending.asStateFlow()
    private val _error = MutableStateFlow<VoucherError?>(null)
    val error: StateFlow<VoucherError?> = _error.asStateFlow()
    private val _invalidPhone = MutableStateFlow(false)
    val invalidPhone: StateFlow<Boolean> = _invalidPhone.asStateFlow()
    /** The number the code went to, until the screen moved on (state, so a recreated screen still sees it) */
    private val sent = MutableStateFlow<String?>(null)
    val codeSent: StateFlow<String?> = sent.asStateFlow()
    /** Back from a step whose sign-in expired */
    val signInExpired: StateFlow<Boolean> = vouchers.signInExpired

    fun consumeCodeSent() {
        sent.value = null
    }

    /** The number used last time, or null while it loads */
    val savedPhone: StateFlow<String?> = vouchers.data.map { it.phone }.stateIn(viewModelScope, SharingStarted.Eagerly, null)

    init {
        Analytics.track("voucher_started")
    }

    fun clearError() {
        _error.value = null
        _invalidPhone.value = false
    }

    fun sendCode(phone: String) {
        // The keyboard's send key bypasses the disabled button
        if (_sending.value) return
        val normalized = normalizeIsraeliMobile(phone)
        if (normalized == null) {
            _invalidPhone.value = true
            return
        }
        clearError()
        _sending.value = true
        viewModelScope.launch {
            try {
                // Before sending, since the SMS can arrive before the code screen opens
                SmsUserConsent.start(getApplication())
                vouchers.sendCode(normalized)
                vouchers.setPhone(normalized)
                Analytics.track("voucher_code_sent")
                sent.value = normalized
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                SmsUserConsent.stop(getApplication())
                _error.value = voucherError(e)
                trackVoucherFailure("send_code", e)
            } finally {
                _sending.value = false
            }
        }
    }

    // Closing the flow mid-send would otherwise leave the SMS prompt to show up later
    override fun onCleared() = SmsUserConsent.stop(getApplication())
}

/** First step: the mobile number Israel Rail texts the code and the voucher to (voucher-order-screen.tsx). */
@Composable
fun VoucherOrderScreen(
    train: VoucherTrain,
    stations: StationsRepository,
    onClose: () -> Unit,
    onCodeSent: (phone: String) -> Unit,
    viewModel: VoucherOrderViewModel = hiltViewModel(),
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val sending by viewModel.sending.collectAsStateWithLifecycle()
    val error by viewModel.error.collectAsStateWithLifecycle()
    val invalid by viewModel.invalidPhone.collectAsStateWithLifecycle()
    val saved by viewModel.savedPhone.collectAsStateWithLifecycle()
    val sent by viewModel.codeSent.collectAsStateWithLifecycle()
    val expired by viewModel.signInExpired.collectAsStateWithLifecycle()
    val phone = rememberTextFieldState()
    var prefilled by rememberSaveable { mutableStateOf(false) }
    // Prefilled once the saved number loads
    LaunchedEffect(saved) {
        val number = saved ?: return@LaunchedEffect
        if (prefilled) return@LaunchedEffect
        prefilled = true
        phone.setTextAndPlaceCursorAtEnd(number)
    }
    // Typing before the saved number loads keeps the typed one
    LaunchedEffect(phone) {
        snapshotFlow { phone.text.toString() }.drop(1).collect {
            prefilled = true
            viewModel.clearError()
        }
    }
    LaunchedEffect(sent) {
        val number = sent ?: return@LaunchedEffect
        viewModel.consumeCodeSent()
        onCodeSent(number)
    }
    val focus = remember { FocusRequester() }
    LaunchedEffect(saved) { if (saved == "") runCatching { focus.requestFocus() } }
    val errorMessage = when {
        invalid -> stringResource(R.string.voucher_invalidPhone)
        error != null -> errorText(error!!)
        expired -> stringResource(R.string.voucher_codeExpired)
        else -> null
    }
    val send = { viewModel.sendCode(phone.text.toString()) }

    VoucherScaffold(stringResource(R.string.voucher_orderTitle), HeaderAction.Close, onClose) {
        VoucherHero(train.trainNumber, train.departure, train.arrival, train.originStationId, train.destinationStationId, stations, height = 176.dp)
        Spacer(Modifier.height(16.dp))
        Text(stringResource(R.string.voucher_phoneTitle), style = skin.label(24f, FontWeight.Bold).copy(letterSpacing = (-0.3).sp), color = colors.text)
        Text(stringResource(R.string.voucher_phoneHint), style = skin.label(15f), color = colors.label, modifier = Modifier.padding(top = 4.dp, bottom = 16.dp))
        val shape = RoundedCornerShape(14.dp)
        // A phone number reads left to right in every language, as the code input does
        CompositionLocalProvider(LocalLayoutDirection provides LayoutDirection.Ltr) {
            BasicTextField(
                state = phone,
                lineLimits = TextFieldLineLimits.SingleLine,
                textStyle = skin.label(20f, FontWeight.SemiBold).copy(color = colors.text, fontFeatureSettings = "tnum"),
                cursorBrush = SolidColor(colors.primary),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Phone, imeAction = ImeAction.Send),
                onKeyboardAction = { send() },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(56.dp)
                    .focusRequester(focus)
                    .sentryReplayMask()
                    .semantics { contentType = ContentType.PhoneNumber }
                    .background(colors.inputBackground, shape)
                    .border(if (errorMessage != null) 1.5.dp else 0.5.dp, if (errorMessage != null) colors.error else colors.separator, shape)
                    .padding(horizontal = 16.dp),
                decorator = { field ->
                    Box(Modifier.fillMaxSize(), contentAlignment = androidx.compose.ui.Alignment.CenterStart) {
                        if (phone.text.isEmpty()) Text("050-123-4567", style = skin.label(20f, FontWeight.SemiBold), color = colors.placeholder)
                        field()
                    }
                },
            )
        }
        // Reserved even when empty, so an error doesn't shift the button
        Text(errorMessage.orEmpty(), style = skin.label(13f, FontWeight.SemiBold), color = colors.error, modifier = Modifier.heightIn(min = 20.dp).padding(top = 6.dp))
        Spacer(Modifier.height(8.dp))
        LoadingButton(stringResource(R.string.voucher_sendCode), loading = sending, enabled = !sending && phone.text.isNotEmpty(), onClick = send)
        Text(
            stringResource(R.string.voucher_privacyNote),
            style = skin.label(13f),
            color = colors.label,
            textAlign = TextAlign.Center,
            modifier = Modifier.fillMaxWidth().padding(top = 12.dp),
        )
    }
}

@Composable
private fun LoadingButton(title: String, loading: Boolean, enabled: Boolean, onClick: () -> Unit) {
    Box(contentAlignment = Alignment.Center) {
        PrimaryButton(if (loading) "" else title, onClick = onClick, enabled = enabled || loading)
        if (loading) LoadingIndicator(Modifier.size(36.dp), color = BetterRailTheme.colors.whiteText)
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Code

@HiltViewModel(assistedFactory = VoucherCodeViewModel.Factory::class)
class VoucherCodeViewModel @AssistedInject constructor(
    @Assisted private val phone: String,
    app: Application,
    private val savedState: SavedStateHandle,
    private val vouchers: VoucherRepository,
) : AndroidViewModel(app) {
    @AssistedFactory
    interface Factory {
        fun create(phone: String): VoucherCodeViewModel
    }

    data class Ui(
        val verifying: Boolean = false,
        val error: VoucherError? = null,
        val resendIn: Int = RESEND_COOLDOWN_SECONDS,
        val resent: Boolean = false,
        /** Verified, until the screen moved on (state, so a recreated screen still sees it) */
        val verified: Boolean = false,
    )

    // Digits typed so far survive a process death (a whole code is spent on verifying, so it isn't kept)
    val codeInput = TextFieldState(savedState.get<String>(CODE).orEmpty())
    private val state = MutableStateFlow(Ui())
    val ui: StateFlow<Ui> = state.asStateFlow()
    private var countdown: Job? = null
    private var resending = false

    init {
        // The cooldown is a deadline, so a restored screen doesn't make the rider wait a fresh 30 seconds
        val restored = savedState.get<Long>(RESEND_AT)
        if (restored == null) savedState[RESEND_AT] = System.currentTimeMillis() + RESEND_COOLDOWN_SECONDS * 1000L
        // The listener lives in the process; one that died with it listens again
        else SmsUserConsent.start(getApplication())
        startCountdown()
    }

    private fun startCountdown() {
        countdown?.cancel()
        countdown = viewModelScope.launch {
            while (true) {
                val left = (((savedState.get<Long>(RESEND_AT) ?: 0L) - System.currentTimeMillis() + 999) / 1000).toInt().coerceAtLeast(0)
                state.update { it.copy(resendIn = left) }
                if (left == 0) break
                delay(1000)
            }
        }
    }

    /** Typed covers the keyboard's SMS autofill too */
    fun onCodeChange(value: String, source: String = "typed") {
        savedState[CODE] = value.takeIf { it.length < CODE_LENGTH }.orEmpty()
        if (value.length == CODE_LENGTH) verify(value, source)
    }

    fun onSms(message: String) {
        extractVoucherCode(message, CODE_LENGTH)?.let {
            codeInput.setTextAndPlaceCursorAtEnd(it)
            onCodeChange(it, "sms_consent")
        }
    }

    fun consumeVerified() = state.update { it.copy(verified = false) }

    // SMS autofill can report the full code twice; a second verify of a spent code fails
    private fun verify(code: String, source: String) {
        if (state.value.verifying) return
        state.update { it.copy(verifying = true, error = null) }
        viewModelScope.launch {
            try {
                vouchers.verifyCode(phone, code)
                Analytics.track("voucher_code_verified", mapOf("source" to source))
                state.update { it.copy(verified = true) }
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                codeInput.clearText()
                state.update { it.copy(verifying = false, error = voucherError(e)) }
                trackVoucherFailure("verify", e)
            }
        }
    }

    fun resend() {
        if (resending) return
        resending = true
        savedState[RESEND_AT] = System.currentTimeMillis() + RESEND_COOLDOWN_SECONDS * 1000L
        state.update { it.copy(error = null, resent = false) }
        startCountdown()
        viewModelScope.launch {
            try {
                SmsUserConsent.start(getApplication())
                vouchers.sendCode(phone)
                state.update { it.copy(resent = true) }
                Analytics.track("voucher_code_resent")
            } catch (e: Exception) {
                if (e is kotlinx.coroutines.CancellationException) throw e
                trackVoucherFailure("resend", e)
                // Nothing was sent, so there's nothing to wait for
                savedState[RESEND_AT] = 0L
                startCountdown()
                state.update { it.copy(error = voucherError(e)) }
            } finally {
                resending = false
            }
        }
    }

    override fun onCleared() = SmsUserConsent.stop(getApplication())

    private companion object {
        const val RESEND_AT = "resendAt"
        const val CODE = "code"
    }
}

/** Second step: the code Israel Railways texted (voucher-code-screen.tsx). */
@Composable
fun VoucherCodeScreen(
    phone: String,
    onBack: () -> Unit,
    onVerified: () -> Unit,
    viewModel: VoucherCodeViewModel = hiltViewModel<VoucherCodeViewModel, VoucherCodeViewModel.Factory>(key = "voucher-code-$phone", creationCallback = { it.create(phone) }),
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val haptics = rememberHaptics()
    val ui by viewModel.ui.collectAsStateWithLifecycle()
    LaunchedEffect(ui.verified) {
        if (!ui.verified) return@LaunchedEffect
        viewModel.consumeVerified()
        onVerified()
    }
    LaunchedEffect(ui.error) { if (ui.error != null) haptics.perform(HapticFeedbackType.Reject) }
    // Android: the SMS the rider shares from the system prompt; listening started before the code was sent
    SmsUserConsentEffect(viewModel::onSms)
    // The SMS prompt's code is already being verified, so the change seen here returns early
    LaunchedEffect(viewModel) { snapshotFlow { viewModel.codeInput.text.toString() }.collect { viewModel.onCodeChange(it) } }

    VoucherScaffold("", HeaderAction.Back, onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            Text(stringResource(R.string.voucher_codeTitle), style = skin.label(24f, FontWeight.Bold), color = colors.text)
            Column(Modifier.sentryReplayMask(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                val changeNumber = stringResource(R.string.voucher_changeNumber)
                Text(
                    buildAnnotatedString {
                        append(stringResource(R.string.voucher_codeSentTo, formatPhone(phone)))
                        append("  ")
                        withStyle(SpanStyle(color = colors.accentText, fontWeight = FontWeight.SemiBold)) { append(changeNumber) }
                    },
                    style = skin.label(15f).copy(lineHeight = 21.sp),
                    color = colors.label,
                    modifier = Modifier.padding(top = 0.dp).clickable(role = Role.Button, onClickLabel = changeNumber, onClick = onBack),
                )
                CodeInput(
                    state = viewModel.codeInput,
                    length = CODE_LENGTH,
                    editable = !ui.verifying,
                    hasError = ui.error != null && !ui.verifying,
                    modifier = Modifier.align(Alignment.CenterHorizontally),
                )
            }
            if (ui.verifying) LoadingIndicator(Modifier.align(Alignment.CenterHorizontally).size(36.dp), color = colors.label)
            ui.error?.let {
                Text(errorText(it), style = skin.label(15f, FontWeight.SemiBold), color = colors.error, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
            if (!ui.verifying) {
                val waiting = ui.resendIn > 0
                Text(
                    if (waiting) stringResource(R.string.voucher_resendIn, ui.resendIn.toString()) else stringResource(R.string.voucher_resend),
                    style = skin.label(15f, FontWeight.SemiBold),
                    color = if (waiting) colors.label else colors.accentText,
                    modifier = Modifier
                        .align(Alignment.CenterHorizontally)
                        .clickable(enabled = !waiting, role = Role.Button, onClick = viewModel::resend)
                        .padding(8.dp),
                )
            }
            if (ui.resent && !ui.verifying) {
                Text(stringResource(R.string.voucher_codeResent), style = skin.label(14f), color = colors.greenText, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Passengers

@HiltViewModel(assistedFactory = VoucherPassengersViewModel.Factory::class)
class VoucherPassengersViewModel @AssistedInject constructor(
    @Assisted private val train: VoucherTrain,
    @Assisted private val phone: String,
    private val savedState: SavedStateHandle,
    private val vouchers: VoucherRepository,
) : androidx.lifecycle.ViewModel() {
    @AssistedFactory
    interface Factory {
        fun create(train: VoucherTrain, phone: String): VoucherPassengersViewModel
    }

    val availability: StateFlow<VoucherAvailability> = vouchers.availability(train).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), VoucherAvailability())
    val limit: StateFlow<QueryState<CapacityLimit>> = vouchers.phoneLimit(train.trainNumber, train.departureDate)
        .stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), QueryState(isFetching = true))
    /** The order's progress, held by the repository: it carries on if the rider leaves this screen */
    val order: StateFlow<OrderState> = vouchers.orderState(train).stateIn(viewModelScope, SharingStarted.Eagerly, OrderState.Idle)
    /** An earlier order for this train may have gone through: ordering again waits for Israel Railways' SMS */
    val pendingOrder: StateFlow<Boolean> = vouchers.hasPendingOrder(train).stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), false)
    private val _error = MutableStateFlow<VoucherError?>(null)
    val error: StateFlow<VoucherError?> = _error.asStateFlow()
    /** A ticket the order before the process died already saved */
    private val _recovered = MutableStateFlow<String?>(null)
    val recovered: StateFlow<String?> = _recovered.asStateFlow()

    init {
        savedState.get<Long>(ORDER_STARTED)?.let { since ->
            viewModelScope.launch { _recovered.value = vouchers.orderedSince(train, since) }
        }
    }

    /** A double tap would order twice, and the extra vouchers can only be cancelled by SMS */
    fun order(passengers: Int) {
        if (order.value == OrderState.Ordering) return
        _error.value = null
        savedState[ORDER_STARTED] = System.currentTimeMillis() - 1_000
        vouchers.order(train, passengers, phone)
    }

    /** The "may have gone through" notice was answered: closed, or ordering again; either way the record goes */
    fun answerPendingOrder(passengers: Int, orderAgain: Boolean) {
        _error.value = null
        viewModelScope.launch {
            vouchers.dismissPendingOrder(train)
            if (orderAgain) order(passengers)
        }
    }

    /** The result was taken: a failure stays on screen as its message */
    fun consume(state: OrderState) {
        if (state is OrderState.Failed) _error.value = voucherError(state.error)
        vouchers.consumeOrder(train)
    }

    fun signInExpired() = vouchers.markSignInExpired()

    private companion object {
        const val ORDER_STARTED = "orderStartedAt"
    }
}

/** Last step, once signed in: how many vouchers to order, within what's left for this phone (voucher-passengers-screen.tsx). */
@Composable
fun VoucherPassengersScreen(
    train: VoucherTrain,
    phone: String,
    stations: StationsRepository,
    onBack: () -> Unit,
    onOrdered: (code: String) -> Unit,
    /** The sign-in expired (or died with the process): back to the phone step, which says so */
    onSignInExpired: () -> Unit,
    viewModel: VoucherPassengersViewModel = hiltViewModel<VoucherPassengersViewModel, VoucherPassengersViewModel.Factory>(
        key = "voucher-passengers-${train.trainNumber}-${train.departureTime}",
        creationCallback = { it.create(train, phone) },
    ),
) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val haptics = rememberHaptics()
    val availability by viewModel.availability.collectAsStateWithLifecycle()
    val limit by viewModel.limit.collectAsStateWithLifecycle()
    val order by viewModel.order.collectAsStateWithLifecycle()
    val recovered by viewModel.recovered.collectAsStateWithLifecycle()
    val ordering = order == OrderState.Ordering
    val error by viewModel.error.collectAsStateWithLifecycle()
    val pendingOrder by viewModel.pendingOrder.collectAsStateWithLifecycle()
    var selected by rememberSaveable { mutableStateOf(1) }
    LaunchedEffect(order) {
        when (val state = order) {
            is OrderState.Ordered -> {
                haptics.perform(HapticFeedbackType.Confirm)
                viewModel.consume(state)
                onOrdered(state.code)
            }
            is OrderState.Failed -> {
                viewModel.consume(state)
                if (voucherError(state.error) == VoucherError.CodeExpired) {
                    viewModel.signInExpired()
                    onSignInExpired()
                }
            }
            else -> Unit
        }
    }
    LaunchedEffect(recovered) { recovered?.let(onOrdered) }
    LaunchedEffect(limit.error) {
        if (limit.error?.let(::voucherError) == VoucherError.CodeExpired) {
            viewModel.signInExpired()
            onSignInExpired()
        }
    }
    val data = limit.data
    val forPhone = data?.let { (it.maxPassengersPerCustomerPerTrip - it.currentPassengers).coerceAtLeast(0) } ?: 0
    val remaining = availability.remaining
    val max = if (remaining != null) minOf(forPhone, remaining) else forPhone
    // The cap can drop after a pick (capacity refreshes), so what's shown is also what's ordered
    val passengers = selected.coerceAtMost(max).coerceAtLeast(1)

    VoucherScaffold("", HeaderAction.Back, onBack) {
        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
            VoucherHero(train.trainNumber, train.departure, train.arrival, train.originStationId, train.destinationStationId, stations)
            Text(
                stringResource(R.string.voucher_passengers),
                style = skin.label(24f, FontWeight.Bold).copy(letterSpacing = (-0.3).sp),
                color = colors.text,
                modifier = Modifier.padding(top = 8.dp),
            )
            if (limit.isInitialLoading) LoadingIndicator(Modifier.align(Alignment.CenterHorizontally).size(36.dp), color = colors.label)
            if (limit.error != null && data == null && !limit.isFetching) {
                Text(errorText(voucherError(limit.error!!)), style = skin.label(15f, FontWeight.SemiBold), color = colors.error, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
            if (data != null && max == 0) {
                // The train ran out while the rider signed in, rather than this number reaching its cap
                Text(stringResource(if (remaining == 0 && forPhone > 0) R.string.voucher_soldOut else R.string.voucher_noneLeftForPhone), style = skin.label(15f), color = colors.label, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
            if (data != null && max > 0) {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    PassengerStepper(passengers, max) { selected = it }
                    Text(stringResource(R.string.voucher_upTo, max.toString()), style = skin.label(15f), color = colors.label, textAlign = TextAlign.Center)
                    if (remaining != null) {
                        Text(
                            stringResource(if (availability.isLow) R.string.voucher_almostSoldOut else R.string.voucher_seatsAvailable, remaining.toString()),
                            style = skin.label(15f, FontWeight.SemiBold),
                            color = if (availability.isLow) colors.error else colors.greenText,
                        )
                    }
                }
            }
            // An order with no clear answer is a question for the rider (below), not an error line
            error?.takeIf { it != VoucherError.MaybeOrdered }?.let {
                Text(errorText(it), style = skin.label(15f, FontWeight.SemiBold), color = colors.error, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            }
            if (pendingOrder && !ordering) {
                androidx.compose.material3.AlertDialog(
                    onDismissRequest = { viewModel.answerPendingOrder(passengers, orderAgain = false) },
                    text = { Text(errorText(VoucherError.MaybeOrdered), style = skin.label(16f), color = colors.text) },
                    confirmButton = {
                        androidx.compose.material3.TextButton(onClick = { viewModel.answerPendingOrder(passengers, orderAgain = false) }) {
                            Text(stringResource(R.string.common_close))
                        }
                    },
                    dismissButton = {
                        androidx.compose.material3.TextButton(onClick = { viewModel.answerPendingOrder(passengers, orderAgain = true) }) {
                            Text(stringResource(R.string.common_tryAgain))
                        }
                    },
                )
            }
            if (data != null && max > 0) {
                Box(Modifier.padding(top = 8.dp)) {
                    LoadingButton(stringResource(R.string.voucher_orderVouchers), loading = ordering, enabled = !ordering) { viewModel.order(passengers) }
                }
            }
        }
    }
}

// ---------------------------------------------------------------------------------------------------------------------
// Ticket

@HiltViewModel
class VoucherTicketViewModel @Inject constructor(private val vouchers: VoucherRepository) : androidx.lifecycle.ViewModel() {
    val all: StateFlow<List<Voucher>?> = vouchers.data.map { it.vouchers }.stateIn(viewModelScope, SharingStarted.WhileSubscribed(5_000), null)

    init {
        Analytics.track("voucher_viewed")
    }

    fun remove(code: String) {
        Analytics.track("voucher_removed")
        viewModelScope.launch { vouchers.remove(code) }
    }

    fun prune() = viewModelScope.launch { vouchers.prune() }
}

/** The ordered voucher as a boarding pass (voucher-screen.tsx). Nothing of the order flow is left under it. */
@Composable
fun VoucherTicketScreen(code: String, stations: StationsRepository, onClose: () -> Unit, viewModel: VoucherTicketViewModel = hiltViewModel()) {
    val colors = BetterRailTheme.colors
    val skin = BetterRailTheme.skin
    val all by viewModel.all.collectAsStateWithLifecycle()
    val voucher = all?.firstOrNull { it.confirmationCode == code }
    var confirmRemove by remember { mutableStateOf(false) }
    // Removed, or pruned a day after the trip
    LaunchedEffect(all, voucher) { if (all != null && voucher == null) onClose() }
    // An open ticket goes at its cutoff too, without waiting for another change to the store
    LaunchedEffect(voucher?.confirmationCode) {
        val ticket = voucher ?: return@LaunchedEffect
        delay(IsraelTime.between(IsraelTime.now(), ticket.arrival().plusDays(1)).toMillis().coerceAtLeast(0) + 1_000)
        viewModel.prune()
    }
    if (voucher == null) return

    VoucherScaffold(
        voucherTitle(voucher.fromStationId),
        HeaderAction.Close,
        onClose,
        footer = { PrimaryButton(stringResource(R.string.common_done), onClick = onClose) },
    ) {
        Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
            BoardingPass(
                hero = {
                    VoucherHero(
                        voucher.trainNumber,
                        voucher.departure(),
                        voucher.arrival(),
                        voucher.fromStationId,
                        voucher.toStationId,
                        stations,
                        shape = RoundedCornerShape(0.dp),
                    )
                },
                code = voucher.confirmationCode,
                passengers = pluralStringResource(R.plurals.voucher_forPassengers, voucher.passengers, voucher.passengers.toString()),
                notchColor = colors.background,
            )
            Text(stringResource(R.string.voucher_cancelHint), style = skin.label(14f).copy(lineHeight = 20.sp), color = colors.label, textAlign = TextAlign.Center, modifier = Modifier.fillMaxWidth())
            // The app can't tell when a voucher was cancelled by SMS, so the rider clears it to order again
            Text(
                stringResource(R.string.voucher_removeCancelled),
                style = skin.label(14f, FontWeight.SemiBold),
                color = colors.accentText,
                textAlign = TextAlign.Center,
                modifier = Modifier.fillMaxWidth().padding(top = 0.dp).clickable(role = Role.Button) { confirmRemove = true }.padding(vertical = 4.dp),
            )
        }
    }

    if (confirmRemove) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            title = { Text(stringResource(R.string.voucher_removeTitle)) },
            text = { Text(stringResource(R.string.voucher_removeMessage)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmRemove = false
                    viewModel.remove(voucher.confirmationCode)
                }) { Text(stringResource(R.string.voucher_remove), color = colors.error) }
            },
            dismissButton = { TextButton(onClick = { confirmRemove = false }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}
