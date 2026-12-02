## Gson rules for flutter_local_notifications
-keepattributes *Annotation*

# Gson specific classes
-dontwarn sun.misc.**

# Prevent ProGuard/R8 from stripping interface information from Gson adapters
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer

# Prevent R8 from leaving serialized payload data fields null
-keepclassmembers,allowobfuscation class * {
    @com.google.gson.annotations.SerializedName <fields>;
}

# Retain generic signatures of TypeToken and its subclasses
-keep,allowobfuscation,allowshrinking class com.google.gson.reflect.TypeToken
-keep,allowobfuscation,allowshrinking class * extends com.google.gson.reflect.TypeToken

# Plugin package rules
-keep class com.dexterous.** { *; }
