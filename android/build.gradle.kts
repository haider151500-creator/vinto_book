// android/build.gradle.kts

// لا تضيف أي plugins هنا — الإصدارات تُدار من settings.gradle.kts فقط.
import org.gradle.api.file.Directory
import org.gradle.api.tasks.Delete

// ✅ إعدادات Google Services (Firebase) على مستوى المشروع
buildscript {
    repositories {
        google()
        mavenCentral()
        // ضروري لبعض إضافات Flutter
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        // ⚠️ تمت إزالة مستودع Arthenica لأننا لا نستخدم ffmpeg-kit بعد الآن
    }
    dependencies {
        // ✅ classpath الخاص بـ Google Services
        classpath("com.google.gms:google-services:4.4.2")
    }
}

/**
 * ✅ مهم: نفس المستودعات القياسية فقط (بدون Arthenica).
 */
allprojects {
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }
}

// اجعل build/ على مستوى الجذر لتقليل حجم المجلدات داخل android/
val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    // ✅ تأكد أيضًا أن كل subproject لديه نفس المستودعات
    repositories {
        google()
        mavenCentral()
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }

    // وجّه buildDir لكل موديول تحت build/الجذر
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    layout.buildDirectory.value(newSubprojectBuildDir)

    // تأكَّد أن app يتقيّم أولاً (إن وُجد)
    if (project.name != "app") {
        project.evaluationDependsOn(":app")
    }
}

// مهمة clean الموحّدة
tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
