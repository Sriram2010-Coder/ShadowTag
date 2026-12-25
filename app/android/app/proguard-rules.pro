-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod
-keep class kotlin.Metadata { *; }

-keep class com.shadowtag.shadowtag.** { *; }
-keep class androidx.health.connect.** { *; }
-keep class io.flutter.plugins.** { *; }
-keep class com.github.dart_lang.jni.** { *; }
-keep class dev.steenbakker.mobile_scanner.** { *; }
-keep class com.llfbandit.record.** { *; }
-keep class xyz.luan.audioplayers.** { *; }
-keep class com.baseflow.geolocator.** { *; }
-keep class com.benjaminabel.vibration.** { *; }
-keep class androidx.camera.** { *; }

-dontwarn androidx.health.connect.**
-dontwarn com.google.errorprone.annotations.**
-dontwarn javax.annotation.**
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.play.core.**
