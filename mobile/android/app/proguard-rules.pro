# Flutter & LexiLearn keep rules
-keep class io.flutter.app.** { *; }
-keep class io.flutter.plugin.** { *; }
-keep class io.flutter.util.** { *; }
-keep class io.flutter.view.** { *; }
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.lexilearn.app.** { *; }

# Plugins used by LexiLearn
-keep class com.tekartik.sqflite.** { *; }
-keep class com.tundralabs.fluttertts.** { *; }
-keep class io.flutter.plugins.sharedpreferences.** { *; }

# Keep Kotlin metadata & reflection helpers
-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-dontwarn kotlin.**
-dontwarn kotlinx.coroutines.**
-dontwarn okhttp3.**
-dontwarn okio.**
-dontwarn java.lang.invoke.**
-dontwarn com.google.android.play.core.**
