---
name: dependency-origin
description: "Shows where a library in this Gradle or Maven build comes from and what sets its version, read from the build itself. Use this skill whenever the user asks where a dependency or its version comes from, why the build uses that version, which library pulls another one in, which BOM manages it, or why a changed version has no effect. It only reads. Not for changing a version and not for working through a vulnerability report."
---
# Where a library and its version come from

Answer from the build, never from memory. Change no file, run no git command, download nothing. Run the commands from
the root folder of the repository.

## 1. Ask the build

```
bash scripts/dep-path.sh <library> <module>
```

`<library>` is `group:artifact`; a part of the name will do. Leave `<module>` out when the user names none: then every
module that has the library is reported. Judge each module by its own lines.

| Output | Meaning |
|---|---|
| `WHICH ONE` | Several libraries contain that text: ask the user which one is meant |
| `RESOLVED g:a:1.30` | The version in use; in `1.7.32 -> 1.7.36` it is the second one |
| `REQUESTED BY` | An entry on the way to the library. `<- declared here` marks what the build file of the module names itself: the library comes in through these. Only a BOM among them brings nothing in, it sets versions |
| `MANAGED BY` | Read from all build files together, not for this module: do not answer from it |
| `NOT FOUND` | Not on the runtime classpath; upper and lower case count. Try the other classpaths: `bash -c "GRADLE_CONFIGURATION=testRuntimeClasspath scripts/dep-path.sh <library> <module>"`, then the same with `compileClasspath`, `testCompileClasspath` and `annotationProcessor` |
| `UNRESOLVED`, `CANNOT TELL`, `NO REPORT` | The build cannot say it for these modules: give the cause it prints, and do not fill the gap |

## 2. Find what sets the version

Gradle prints its reasons on the `RESOLVED` line or below it. The entries under the `RESOLVED` line without an arrow
lead to the version in use; those that stand only under `x -> y` asked for x and lost. Take the first row that fits:

| Reason | What sets the version |
|---|---|
| `Dependency Locking` | The lock file of the module. It was written from the build, so name the source behind it as well: with `selected by rule` from section 3, otherwise from the last row. `By ancestor` beside it is the lock itself |
| `selected by rule` | A rule of the build, usually Spring's dependency management: section 3 |
| `forced`, `by ancestor` | A forced or strict version in a build file, or an enforced platform |
| `by constraint`, with a BOM marked `<- declared here` under the line without an arrow | That BOM, or one it brings along. A BOM without the mark, often `jackson-bom` or `junit-bom`, came in with a library and is not the source |
| any other, or none | The request that won, under the line without an arrow. `<module> itself`: the line in its build file or in the version catalog. Otherwise the first entry that is no BOM: a library asks for this version; for a project of this build, repeat step 1 with that module. Neither fits: a `constraints` block in a build file |

## 3. A rule, or a Maven build

Stop at the first point that gives the version in use:

1. The module declares the library itself, and a version stands beside it in the build file or in the version catalog:
   that line sets it. A BOM or a version property has no effect on it then.
2. A build file sets it for this module: a version property of the library, `useVersion`, `force`, or an entry under
   `dependencyManagement`. `dep-path.sh` lists the lines that name the library under `Version catalog / constraints`.
3. `java scripts/BomFix.java <group:artifact> 0 --resolved <version in use>` prints `BOM <name> manages <library>: ...`
   for the BOMs of the whole repository. The one with `this is the version in use` below it sets the version, provided
   that this module applies Spring's plugin, or that this module or a project it depends on names the BOM. `0` means
   that no particular version is wanted. `CANNOT READ ITS POM`: say that this BOM could not be checked; if it is the
   parent in this repository, read its `pom.xml`.
4. A BOM whose version is a variable, or a version property with another name, such as `tomcat.version`: search the
   build files. With Spring's plugin, `bash -c "./gradlew --offline -q :<module>:dependencyManagement"` lists the
   managed versions.

Maven prints no reasons: go through these points at once. The line of the library itself carries the version, the
`DIRECT depth=1` line above it is what the module declares, and `NOT FOUND` covers every scope.

## 4. Answer in this form

```
LIBRARY ORIGIN: <group:artifact>
- Version: <version> in <module>
- Comes in through: <the entries declared here>, <file:line>
- Version set by: <BOM, version catalog, build file, lock file or the library that asks for it>, <file:line>
```

Begin every reply with `LIBRARY ORIGIN:`, also when you ask which library is meant, and when there is none:
`LIBRARY ORIGIN: <name> is on none of these classpaths`, with the ones you looked at. The line shows the user that this
skill was used. Where modules differ, write one line for each.

Take every value from the output or from a line you have read in a build file, and write "the build does not say" where
there is none. For a BOM give the line that names it and its version: `platform(...)`, `mavenBom(...)`, a parent or an
import in a `pom.xml`. Where no build file names `spring-boot-dependencies`, it comes with the Spring Boot plugin: give
the line that holds the version of the plugin. Why somebody chose a version is not in the build either: quote a comment
beside it, if there is one.

If the user wants to change the version, do not do it here. Name the command: `/fix-cves` for a vulnerability, `/plan`
for anything else.
