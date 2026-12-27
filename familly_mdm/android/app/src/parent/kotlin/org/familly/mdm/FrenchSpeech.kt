package org.familly.mdm

import android.content.Context

// The parent build has neither a reading channel nor microphone access.
internal object FrenchSpeech {
    fun listen(context: Context, session: ReadingListener.Session): Nothing = error("Lecture réservée à l’enfant.")
}
