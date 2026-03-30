// android/settings.gradle.kts

pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    // استخدم أدوات Flutter Gradle من الـ SDK
    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        // مستودعات للبلاجنز
        google()
        mavenCentral()
        gradlePluginPortal()
        // مستودع Flutter للـ artifacts (لبعض البلغنز)
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        // ⚠️ تمت إزالة مستودع Arthenica لأننا لا نستخدم ffmpeg-kit
        // maven { url = uri("https://releases.arthenica.com/maven") }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.6.0" apply false
    id("org.jetbrains.kotlin.android") version "2.2.0" apply false
}

dependencyResolutionManagement {
    // نُفضّل مستودعات هذا الملف
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)

    repositories {
        google()
        mavenCentral()
        // مستودع Flutter
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        // ⚠️ لا نحتاج أي مستودعات إضافية خاصة
    }
}

include(":app")
