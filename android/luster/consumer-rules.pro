# Shipped in the AAR: an app that turns R8 on gets these without asking.

# JNA's native half looks its Java half up by name, and JNA's AAR brings no
# rules of its own. Without them the app crashes as the engine loads.
-keep class com.sun.jna.** { *; }
-keepclassmembers class * extends com.sun.jna.** { public *; }
# JNA mentions AWT, which Android does not have.
-dontwarn java.awt.**

# uniffi's bindings: JNA reads their structures, callbacks and the library
# interface by reflection.
-keep class dev.famio.luster.core.** { *; }
# The order of a structure's fields is an annotation. The Android plugin's
# default rules keep those, but an app can leave the defaults out.
-keepattributes RuntimeVisibleAnnotations

# Filament's native methods are found by name, and its own rules leave them to
# the Android plugin's defaults.
-keepclasseswithmembernames,includedescriptorclasses class com.google.android.filament.** {
    native <methods>;
}
