# libatlas_native.so looks up FLIR classes and members by their original JNI names.
-keep class com.flir.** { *; }
# The local SDK references this static-analysis annotation in its remote API.
-dontwarn org.jetbrains.annotations.CheckReturnValue
