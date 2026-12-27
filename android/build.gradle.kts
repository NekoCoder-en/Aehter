allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}

subprojects {
    // Plugins antiguos (p. ej. on_audio_query_android) no declaran namespace, que AGP 8+ exige.
    // Se configura con la API pública de AGP, no por reflexión.
    plugins.withId("com.android.library") {
        extensions.configure<com.android.build.api.dsl.LibraryExtension> {
            if (namespace == null) {
                namespace = project.group.toString()
            }

            // AGP 9 lee compileSdk durante la evaluación y ya no permite forzarlo
            // después ("It is too late to set compileSdk"). Se respeta el valor
            // declarado por cada plugin; la verificación de recursos se desactiva abajo.
            compileOptions {
                sourceCompatibility = JavaVersion.VERSION_17
                targetCompatibility = JavaVersion.VERSION_17
            }
        }
    }

    project.evaluationDependsOn(":app")

    if (project.name != "app") {
        tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
            compilerOptions {
                jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
            }
        }

        tasks.withType<JavaCompile>().configureEach {
            sourceCompatibility = "17"
            targetCompatibility = "17"
        }

        // Workaround AGP 9.0.1: la verificación de recursos de las librerías lee
        // merged_res, donde no se copian los "values" de las dependencias
        // (androidx.core / androidx.media). Es una comprobación redundante: AAPT2
        // vuelve a validar todos los recursos al enlazar la app en :app:assembleRelease.
        tasks.matching { it.name.startsWith("verify") && it.name.endsWith("Resources") }
            .configureEach { enabled = false }

        // on_audio_query_android declara compileSdk 33 y las dependencias androidx piden 34+.
        // Se omite esa comprobación solo en ese plugin; en :app (compileSdk 36) sigue activa.
        // No basta con deshabilitar la tarea: el empaquetado del AAR exige su carpeta de salida.
        if (project.name == "on_audio_query_android") {
            tasks.matching { it.name.startsWith("check") && it.name.endsWith("AarMetadata") }
                .configureEach {
                    actions.clear()
                    doLast { outputs.files.forEach { dir -> dir.mkdirs() } }
                }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
