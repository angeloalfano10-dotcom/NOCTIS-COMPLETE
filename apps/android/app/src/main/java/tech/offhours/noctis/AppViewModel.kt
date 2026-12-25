package tech.offhours.noctis

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.SavedStateHandle
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.flatMapLatest
import kotlinx.coroutines.flow.stateIn
import tech.offhours.noctis.data.Account
import tech.offhours.noctis.data.DataStoreLocalStore
import tech.offhours.noctis.data.FileNightStore
import tech.offhours.noctis.data.KeystoreSecretStore
import tech.offhours.noctis.data.RelayBridgeProvider
import tech.offhours.noctis.data.Weather
import tech.offhours.noctis.preview.Sample
import java.io.File

/** Holds the real model, and the sample-data model while someone is looking around. */
@OptIn(ExperimentalCoroutinesApi::class)
class AppViewModel(app: Application, private val saved: SavedStateHandle) : AndroidViewModel(app) {
    private val real = AppModel(viewModelScope, Account(app), DataStoreLocalStore(app), KeystoreSecretStore(app),
        FileNightStore(File(app.filesDir, "nights")), Weather, RelayBridgeProvider())
    private val current = MutableStateFlow(real)
    private var previewScope: CoroutineScope? = null

    /** The model the screens use: the real one, or the sample one in the preview. */
    val model: AppModel get() = current.value
    val ui: StateFlow<Ui> = current.flatMapLatest { it.ui }.stateIn(viewModelScope, SharingStarted.Eagerly, Ui())

    init {
        real.start()
        // Android can end the app in the background: someone looking around comes back to the sample data.
        if (saved.get<Boolean>(PREVIEW) == true) startPreview()
    }

    fun startPreview() {
        if (model.preview) return
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
        previewScope = scope
        val sample = Sample.model(scope)
        sample.start()
        current.value = sample
        saved[PREVIEW] = true
    }

    fun leavePreview() {
        if (!model.preview) return
        current.value = real
        saved[PREVIEW] = false
        previewScope?.cancel()
        previewScope = null
        real.refresh()
    }

    override fun onCleared() { previewScope?.cancel() }

    private companion object { const val PREVIEW = "preview" }
}
