# kotlinx.serialization keeps generated serializers for @Serializable classes via its bundled rules.
# Retrofit service interfaces are kept by Retrofit's bundled rules.
-keepattributes *Annotation*, InnerClasses, Signature, Exceptions
-dontwarn org.slf4j.impl.StaticLoggerBinder
