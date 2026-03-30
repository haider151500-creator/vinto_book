// android/app/build.gradle.kts

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // يجب تطبيق Flutter Gradle Plugin بعد Android و Kotlin
    id("dev.flutter.flutter-gradle-plugin")
    // Google Services (لـ Firebase Messaging وغيرها)
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.flutter_app"

    // قيم Flutter المُدارة (تأتي من flutter.gradle)
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    defaultConfig {
        applicationId = "com.example.flutter_app"

        // minSdk 24: مناسب لـ video_player وعمليات الضغط إن استخدمتها لاحقًا
        minSdk = 24

        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // تمكين MultiDex احتياطًا
        multiDexEnabled = true
    }

    // Java/Kotlin 17
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // تمكين desugaring لو استخدمت java.time على أجهزة قديمة
        isCoreLibraryDesugaringEnabled = true
    }
    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
        freeCompilerArgs += listOf("-Xjvm-default=all")
    }

    buildTypes {
        getByName("debug") {
            isMinifyEnabled = false
            isShrinkResources = false
        }
        getByName("release") {
            // تقليل حجم الـ APK في الإصدار
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                file("proguard-rules.pro")
            )
            // مؤقتًا: توقيع debug لحين إنشاء keystore
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    // استبعادات وتعامل مع تعارضات محتملة
    packaging {
        resources {
            excludes += setOf(
                "META-INF/AL2.0",
                "META-INF/LGPL2.1"
            )
        }
        // احتياطيًا في حال وجود تعارض من مكتبات أصلية أخرى
        jniLibs {
            pickFirsts += listOf("lib/**/libc++_shared.so")
        }
    }

    // لو احتجت BuildConfig لاحقًا
    buildFeatures {
        buildConfig = true
    }
}

// إعداد مسار السورس لمشروع Flutter
flutter {
    source = "../.."
}

// تبعيات أندرويد فقط
dependencies {
    // دعم MultiDex في حال تجاوز عدد الطرق الحد
    implementation("androidx.multidex:multidex:2.0.1")

    // Desugaring لـ java.time على أجهزة أقدم
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}

/*
ملاحظات مهمّة:
- الفيديو يُشغَّل عبر حزمة video_player التي تجلب ExoPlayer بشكل ترانزيتف — لا حاجة لإضافتها يدويًا.
- لو فعّلت التصغير (minify) قد تحتاج قواعد حماية في proguard-rules.pro مثل:
    -keep class com.google.android.exoplayer2.** { *; }
    -dontwarn com.google.android.exoplayer2.**
- بعد أي تعديل بنية:
    flutter clean
    flutter pub get
    flutter run  (أو build apk)
*/
