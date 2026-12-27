# JNA reflects on @Structure.FieldOrder when registering Vosk's native methods.
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep class com.sun.jna.** { *; }
-keep class org.vosk.** { *; }
# JNA's optional desktop window handles are never used on Android.
-dontwarn java.awt.Component
-dontwarn java.awt.GraphicsEnvironment
-dontwarn java.awt.HeadlessException
-dontwarn java.awt.Window
