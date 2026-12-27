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
    // Select the output before Android configures R8. Keep both signed APKs separate.
    val parentOnly = project.name == "app" && providers.gradleProperty("famillyParentOnly").orNull == "true"
    val newSubprojectBuildDir: Directory = newBuildDir.dir(if (parentOnly) "app-parent" else project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
