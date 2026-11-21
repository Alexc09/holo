# Flutter
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# WorkManager (Room-backed; generated *_Impl classes are loaded via reflection)
-keep class androidx.work.** { *; }
-keep class * extends androidx.work.Worker { *; }
-keep class * extends androidx.work.ListenableWorker { *; }
-keep class * extends androidx.work.InputMerger { *; }
-dontwarn androidx.work.**

# Room (WorkManager and any other Room DB rely on generated *_Impl classes)
-keep class * extends androidx.room.RoomDatabase { *; }
-keep class androidx.room.** { *; }
-keep @androidx.room.Entity class * { *; }
-dontwarn androidx.room.paging.**

# androidx.startup InitializationProvider
-keep class androidx.startup.** { *; }

# flutter_foreground_task
-keep class com.pravera.flutter_foreground_task.** { *; }

# home_widget
-keep class es.antonborri.home_widget.** { *; }

# record / record_android
-keep class com.llfbandit.record.** { *; }

# share_plus
-keep class dev.fluttercommunity.plus.share.** { *; }

# ffmpeg_kit — ffmpeg_kit_flutter_new_audio uses the renamed `com.antonkarpenko`
# package. Its native libs call RegisterNatives at JNI_OnLoad for methods like
# AbiDetect.getNativeCpuAbi(); if R8 strips/renames them, JNI_OnLoad returns 0
# ("Bad JNI version") and the app crashes on the first FFmpeg call.
-keep class com.antonkarpenko.ffmpegkit.** { *; }
-keepclasseswithmembernames class com.antonkarpenko.ffmpegkit.** {
    native <methods>;
}
-dontwarn com.antonkarpenko.ffmpegkit.**
# Keep the legacy arthenica package too in case any transitive code references it.
-keep class com.arthenica.ffmpegkit.** { *; }
-dontwarn com.arthenica.ffmpegkit.**

# Pigeon-generated plugin APIs (shared_preferences, home_widget, etc.)
-keep class dev.flutter.pigeon.** { *; }

# flutter_secure_storage
-keep class com.it_nomads.fluttersecurestorage.** { *; }

# Keep annotations and generic signatures (needed by reflection-based libs)
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod

# LiteRT-LM (com.google.ai.edge.litertlm:litertlm-android, on-phone tags and
# gists) ships no consumer rules. Its native library calls back into these
# classes by name over JNI (callbacks, exceptions, handles), and its tool/JSON
# code reads Kotlin metadata with kotlin-reflect and Gson, so nothing in the
# package may be renamed or removed.
-keep class com.google.ai.edge.litertlm.** { *; }
-keep interface com.google.ai.edge.litertlm.** { *; }
-keepclasseswithmembernames class com.google.ai.edge.litertlm.** {
    native <methods>;
}
-keep class kotlin.Metadata { *; }
-dontwarn com.google.ai.edge.litertlm.**
