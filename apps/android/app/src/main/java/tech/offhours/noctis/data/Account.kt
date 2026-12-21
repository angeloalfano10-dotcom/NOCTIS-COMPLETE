package tech.offhours.noctis.data

import android.app.Activity
import android.content.Context
import androidx.credentials.ClearCredentialStateRequest
import androidx.credentials.CredentialManager
import androidx.credentials.CustomCredential
import androidx.credentials.GetCredentialRequest
import androidx.credentials.exceptions.GetCredentialCancellationException
import androidx.credentials.exceptions.GetCredentialException
import androidx.credentials.exceptions.NoCredentialException
import com.google.android.libraries.identity.googleid.GetSignInWithGoogleOption
import com.google.android.libraries.identity.googleid.GoogleIdTokenCredential
import com.google.firebase.FirebaseApp
import com.google.firebase.FirebaseNetworkException
import com.google.firebase.auth.FirebaseAuth
import com.google.firebase.auth.FirebaseAuthInvalidCredentialsException
import com.google.firebase.auth.FirebaseAuthInvalidUserException
import com.google.firebase.auth.FirebaseAuthRecentLoginRequiredException
import com.google.firebase.auth.FirebaseAuthUserCollisionException
import com.google.firebase.auth.FirebaseAuthWeakPasswordException
import com.google.firebase.auth.GoogleAuthProvider
import com.google.firebase.auth.userProfileChangeRequest
import kotlinx.coroutines.tasks.await
import tech.offhours.noctis.BuildConfig

class Cancelled : Exception()

/** Who the owner is. Behind an interface so the model and its tests run without Firebase. */
interface AccountService {
    val configured: Boolean
    fun current(): Person?
    suspend fun google(activity: Activity): Person
    suspend fun signIn(email: String, password: String): Person
    suspend fun create(name: String, email: String, password: String): Person
    suspend fun resetPassword(email: String)
    suspend fun sendVerification()
    suspend fun reload(): Person?
    suspend fun rename(name: String)
    suspend fun signOut()
    suspend fun delete()
}

/** Sign in with Google (Credential Manager) or with email and password, both through Firebase Authentication.
 *  The account only identifies the owner: settings stay on the phone and on NOCTIS's bridge. */
class Account(private val context: Context) : AccountService {
    override val configured: Boolean get() = BuildConfig.FIREBASE && FirebaseApp.getApps(context).isNotEmpty()
    private val auth get() = FirebaseAuth.getInstance()

    override fun current(): Person? {
        if (!configured) return null
        val u = auth.currentUser ?: return null
        return Person(u.uid, u.displayName ?: "", u.email ?: "", u.isEmailVerified, u.providerData.any { it.providerId == "google.com" })
    }

    private fun webClientId(): String? {
        val id = context.resources.getIdentifier("default_web_client_id", "string", context.packageName)
        return if (id == 0) null else context.getString(id)
    }

    override suspend fun google(activity: Activity): Person {
        check(configured) { NOT_SET_UP }
        val client = webClientId() ?: error(NOT_SET_UP)
        val request = GetCredentialRequest.Builder().addCredentialOption(GetSignInWithGoogleOption.Builder(client).build()).build()
        val result = try {
            CredentialManager.create(activity).getCredential(activity, request)
        } catch (e: GetCredentialCancellationException) {
            throw Cancelled()
        }
        val c = result.credential
        if (c !is CustomCredential || c.type != GoogleIdTokenCredential.TYPE_GOOGLE_ID_TOKEN_CREDENTIAL) error("Google didn’t return an account.")
        val google = GoogleIdTokenCredential.createFrom(c.data)
        auth.signInWithCredential(GoogleAuthProvider.getCredential(google.idToken, null)).await()
        return current() ?: error("Sign-in didn’t finish.")
    }

    override suspend fun signIn(email: String, password: String): Person {
        check(configured) { NOT_SET_UP }
        auth.signInWithEmailAndPassword(email.trim(), password).await()
        return current() ?: error("Sign-in didn’t finish.")
    }

    override suspend fun create(name: String, email: String, password: String): Person {
        check(configured) { NOT_SET_UP }
        val r = auth.createUserWithEmailAndPassword(email.trim(), password).await()
        r.user?.updateProfile(userProfileChangeRequest { displayName = name.trim() })?.await()
        runCatching { r.user?.sendEmailVerification()?.await() }
        r.user?.reload()?.await()
        return current() ?: error("Sign-up didn’t finish.")
    }

    override suspend fun resetPassword(email: String) {
        check(configured) { NOT_SET_UP }
        auth.sendPasswordResetEmail(email.trim()).await()
    }

    override suspend fun sendVerification() { auth.currentUser?.sendEmailVerification()?.await() }

    override suspend fun reload(): Person? {
        if (!configured) return null
        runCatching { auth.currentUser?.reload()?.await() }
        return current()
    }

    override suspend fun rename(name: String) {
        auth.currentUser?.updateProfile(userProfileChangeRequest { displayName = name.trim() })?.await()
    }

    override suspend fun signOut() {
        if (!configured) return
        auth.signOut()
        runCatching { CredentialManager.create(context).clearCredentialState(ClearCredentialStateRequest()) }
    }

    override suspend fun delete() {
        auth.currentUser?.delete()?.await()
        runCatching { CredentialManager.create(context).clearCredentialState(ClearCredentialStateRequest()) }
    }

    companion object {
        const val NOT_SET_UP = "Sign-in isn’t set up in this build yet. You can use NOCTIS without an account for now."

        /** Calm, specific copy for what went wrong. */
        fun explain(e: Throwable): String = when (e) {
            is FirebaseAuthUserCollisionException -> "There’s already an account with that email. Sign in instead."
            is FirebaseAuthWeakPasswordException -> "Use a password with at least 6 characters."
            is FirebaseAuthInvalidUserException -> "We couldn’t find an account with that email."
            is FirebaseAuthInvalidCredentialsException -> "That email and password don’t match."
            is FirebaseAuthRecentLoginRequiredException -> "For safety, sign out and back in, then try again."
            is FirebaseNetworkException -> "No connection. Check this phone is online."
            is NoCredentialException -> "There’s no Google account on this phone. Add one in Settings, or use email."
            is GetCredentialException -> "Google sign-in didn’t finish. Try again, or use email."
            is IllegalStateException -> e.message ?: NOT_SET_UP
            else -> e.message?.takeIf { it.length < 120 } ?: "That didn’t work. Try again."
        }
    }
}
