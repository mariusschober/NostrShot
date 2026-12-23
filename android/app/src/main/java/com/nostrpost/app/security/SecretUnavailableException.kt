package com.nostrpost.app.security

/** The stored private key could not be used. [reason] says whether it is lost or only out of reach. */
class SecretUnavailableException(
    val reason: Reason,
    message: String,
    cause: Throwable? = null
) : Exception(message, cause) {

    enum class Reason {
        /** Android no longer has the key that opens the file (restore, reset, OS cleanup). */
        KEY_MISSING,

        /** Android still has the key but will never let it be used again. */
        KEY_INVALIDATED,

        /** The file does not belong to the key Android has, or it is damaged. */
        CORRUPT,

        /** Reading or writing the encrypted file failed. */
        IO,

        /** Android's key store did not answer. The private key is still there. */
        BUSY
    }

    /** Nothing is lost, and the same request can work in a moment. Never ask for a new import then. */
    val isTemporary: Boolean get() = reason == Reason.BUSY || reason == Reason.IO
}
