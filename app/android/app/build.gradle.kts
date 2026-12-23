import java.time.OffsetDateTime
import java.time.ZoneOffset
import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProps = Properties().apply {
    rootProject.file("key.properties").takeIf { it.exists() }?.inputStream()?.use { load(it) }
}

val hasWholeReleaseKey = listOf("storeFile", "keyAlias").all { !keyProps.getProperty(it).isNullOrBlank() } &&
    listOf("storePassword", "keyPassword").all { !keyProps.getProperty(it).isNullOrEmpty() } &&
    file(keyProps.getProperty("storeFile")).exists()

val sideBuild = providers.environmentVariable("DSH_SIDE_BUILD").orNull == "1"
val runBuild = providers.environmentVariable("DSH_RUN_BUILD").orNull == "1"
check(!(sideBuild && runBuild)) { "DSH_SIDE_BUILD and DSH_RUN_BUILD cannot both be 1" }
val variantSuffix = when {
    runBuild -> ".run"
    sideBuild -> ".test"
    else -> ""
}
abstract class VariantResources : DefaultTask() {
    @get:InputFile abstract val sourceShortcuts: RegularFileProperty
    @get:Input abstract val suffix: Property<String>
    @get:Input abstract val generateRunIconBackground: Property<Boolean>
    @get:OutputDirectory abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val main = "android:targetPackage=\"io.github.ccch1mneyyy.dsh_app\""
        val text = sourceShortcuts.get().asFile.readText()
        check(main in text) { "shortcuts.xml no longer names the package as $main" }
        val root = outputDir.get().asFile
        val xmlDir = root.resolve("xml")
        xmlDir.mkdirs()
        xmlDir.resolve("shortcuts.xml").writeText(
            text.replace(main, "android:targetPackage=\"io.github.ccch1mneyyy.dsh_app${suffix.get()}\""))
        if (generateRunIconBackground.get()) {
            val drawableDir = root.resolve("drawable")
            drawableDir.mkdirs()
            drawableDir.resolve("ic_launcher_background.xml").writeText(
                """
                <?xml version="1.0" encoding="utf-8"?>
                <!-- DSH Run adaptive launcher background: warm amber-coral gradient to distinguish from PUA's blue. -->
                <vector xmlns:android="http://schemas.android.com/apk/res/android"
                    xmlns:aapt="http://schemas.android.com/aapt"
                    android:width="108dp"
                    android:height="108dp"
                    android:viewportWidth="108"
                    android:viewportHeight="108">
                    <path android:pathData="M0,0h108v108h-108z">
                        <aapt:attr name="android:fillColor">
                            <gradient
                                android:type="linear"
                                android:startX="7.57"
                                android:startY="-5.87"
                                android:endX="100.43"
                                android:endY="113.87">
                                <item android:offset="0" android:color="#FFF5A26B" />
                                <item android:offset="1" android:color="#FFD94E28" />
                            </gradient>
                        </aapt:attr>
                    </path>
                </vector>
                """.trimIndent() + "\n"
            )
        }
    }
}

val runtimeOut = rootProject.file("../../runtime/out")
val tawcrootOut = rootProject.file("../../runtime/out-tawcroot")

fun buildMinuteVersionCode(): Int {
    val t = OffsetDateTime.now(ZoneOffset.ofHours(8))
    return (t.year - 2026) * 100_000_000 + t.monthValue * 1_000_000 + t.dayOfMonth * 10_000 + t.hour * 100 + t.minute
}

android {
    namespace = "io.github.ccch1mneyyy.dsh_app"
    compileSdk = flutter.compileSdkVersion
    useLibrary("android.test.base")
    useLibrary("android.test.runner")
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        resourceConfigurations += listOf("zh", "en")
        applicationId = "io.github.ccch1mneyyy.dsh_app"
        if (variantSuffix.isNotEmpty()) applicationIdSuffix = variantSuffix
        manifestPlaceholders["appLabel"] = when {
            runBuild -> "DSH Run"
            sideBuild -> "PUA 测试"
            else -> "PUA"
        }
        minSdk = 26
        targetSdk = 28
        versionCode = flutter.versionCode.takeIf { it > 1 } ?: buildMinuteVersionCode()
        versionName = flutter.versionName
    }

    flavorDimensions += "abi"
    productFlavors {
        create("arm64") {
            dimension = "abi"
            ndk { abiFilters += "arm64-v8a" }
        }
        create("x64") {
            dimension = "abi"
            ndk { abiFilters += "x86_64" }
        }
    }

    sourceSets {
        getByName("main") {
            jniLibs.srcDir(File(tawcrootOut, "jniLibs"))
        }
        getByName("arm64") {
            assets.srcDir(File(runtimeOut, "arm64-v8a/assets"))
            jniLibs.srcDir(File(runtimeOut, "arm64-v8a/jniLibs"))
        }
        getByName("x64") {
            assets.srcDir(File(runtimeOut, "x86_64/assets"))
            jniLibs.srcDir(File(runtimeOut, "x86_64/jniLibs"))
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            pickFirsts += "**/libonnxruntime.so"
            excludes += "lib/*/libsherpa-onnx-cxx-api.so"
            keepDebugSymbols += listOf("**/libproot.so", "**/libproot-loader.so", "**/libtalloc.so", "**/libandroid-shmem.so", "**/libtawcroot.so")
        }
        resources.excludes += listOf(
            "org/bouncycastle/pqc/crypto/picnic/lowmcL1.bin.properties",
            "org/bouncycastle/pqc/crypto/picnic/lowmcL3.bin.properties",
            "org/bouncycastle/pqc/crypto/picnic/lowmcL5.bin.properties",
            "DebugProbesKt.bin",
            "META-INF/*.version",
            "kotlin-tooling-metadata.json",
        )
    }

    lint {
        disable += "ExpiredTargetSdkVersion"
    }

    androidResources {
        noCompress += listOf("gz", "xz", "zst", "tar")
    }

    signingConfigs {
        if (!keyProps.isEmpty) {
            create("release") {
                storeFile = keyProps.getProperty("storeFile")?.let { file(it) }
                storePassword = keyProps.getProperty("storePassword")
                keyAlias = keyProps.getProperty("keyAlias")
                keyPassword = keyProps.getProperty("keyPassword")
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        debug {
            if (hasWholeReleaseKey) signingConfig = signingConfigs.getByName("release")
        }
        release {
            signingConfig = signingConfigs.getByName(if (keyProps.isEmpty) "debug" else "release")
            proguardFiles("proguard-rules.pro")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

configurations.configureEach {
    resolutionStrategy.force("org.bouncycastle:bcutil-jdk15to18:1.81", "org.bouncycastle:bcprov-jdk15to18:1.81")
}

configurations.matching { it.name.endsWith("UnitTestRuntimeClasspath") }.configureEach {
    exclude(group = "com.microsoft.onnxruntime", module = "onnxruntime-android")
}

dependencies {
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.27.0")
    testImplementation("com.microsoft.onnxruntime:onnxruntime:1.27.0")
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")

    implementation("org.tukaani:xz:1.10")

    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")
    implementation("com.github.MuntashirAkon:libadb-android:3.1.1")
    implementation("org.conscrypt:conscrypt-android:2.8.0")
    implementation("org.bouncycastle:bcpkix-jdk15to18:1.81")
    implementation("androidx.webkit:webkit:1.15.0")
    implementation("androidx.media3:media3-exoplayer:1.8.0")
}

if (variantSuffix.isNotEmpty()) {
    val variantResources = tasks.register<VariantResources>("variantResources") {
        sourceShortcuts.set(file("src/main/res/xml/shortcuts.xml"))
        suffix.set(variantSuffix)
        generateRunIconBackground.set(runBuild)
        outputDir.set(layout.buildDirectory.dir(if (runBuild) "generated/run-res" else "generated/side-res"))
    }
    androidComponents.onVariants(androidComponents.selector().all()) { variant ->
        variant.sources.res?.addGeneratedSourceDirectory(variantResources, VariantResources::outputDir)
    }
}

tasks.withType<Test>().configureEach {
    maxParallelForks = (Runtime.getRuntime().availableProcessors() / 2).coerceAtLeast(1)
}
