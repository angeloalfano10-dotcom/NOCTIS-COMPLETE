package tech.offhours.noctis

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import tech.offhours.noctis.ui.NoctisRoot
import tech.offhours.noctis.ui.NoctisTheme

class MainActivity : ComponentActivity() {
    private val vm: AppViewModel by viewModels()
    private var callback: ConnectivityManager.NetworkCallback? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { NoctisTheme { NoctisRoot(vm) } }
        // Coming back to the front asks NOCTIS again (the model skips it if it asked a moment ago).
        lifecycleScope.launch { repeatOnLifecycle(Lifecycle.State.RESUMED) { vm.model.appBecameActive() } }
    }

    override fun onStart() {
        super.onStart()
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) { runOnUiThread { vm.model.connectionChanged(true) } }
        }
        callback = cb
        runCatching { cm.registerDefaultNetworkCallback(cb) }
    }

    override fun onStop() {
        super.onStop()
        callback?.let { cb -> runCatching { (getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager).unregisterNetworkCallback(cb) } }
        callback = null
    }
}
