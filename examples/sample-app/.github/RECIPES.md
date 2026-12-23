# Recipe rows and known fixes (looked up with grep; never read whole)

- A recipe row is `keywords | recipe id | artifact | licence | notes`. Look one up with `grep -i '^[^|]*<keyword>' .github/RECIPES.md`, which searches the first column only, using a keyword the way that column writes it. No matching row, or more than one, means a question at G1; a recipe id is never taken from memory.
- The artifact column is the second argument of `scripts/rewrite.sh`; the script adds the version.
- A line that starts with `fix` is `fix | error keywords | cause | fix`; all of them: `grep "^fix" .github/RECIPES.md`.
- MSAL is the Moderne Source Available License: it allows running a recipe on your own private code and forbids offering it as a service or charging clients for running it. Confirm with legal once; see README, "OpenRewrite supply and licensing".

## Version upgrades
```
java 17, java17, java 8 to 17, java 11 to 17 | org.openrewrite.java.migrate.UpgradeToJava17 | org.openrewrite.recipe:rewrite-migrate-java | MSAL | includes syntax modernisation sub-recipes (text blocks, instanceof patterns, switch expressions, pattern matching); for modernisation in a separate PR run the minimal bundle and schedule this composite as a follow-up
java 21, java21 | org.openrewrite.java.migrate.UpgradeToJava21 | org.openrewrite.recipe:rewrite-migrate-java | MSAL | includes syntax modernisation sub-recipes (text blocks, instanceof patterns, switch expressions, pattern matching); for modernisation in a separate PR run the minimal bundle and schedule this composite as a follow-up
java 25, java25 | org.openrewrite.java.migrate.UpgradeToJava25 | org.openrewrite.recipe:rewrite-migrate-java | MSAL | includes syntax modernisation sub-recipes (text blocks, instanceof patterns, switch expressions, pattern matching); for modernisation in a separate PR run the minimal bundle and schedule this composite as a follow-up
java 21 minimal, java21 minimal, build and removed APIs only, no syntax changes | com.example.Java21UpgradeMinimal | org.openrewrite.recipe:rewrite-migrate-java | MSAL | bundle in rewrite.yml
jakarta, javax, javax to jakarta, jakarta ee | org.openrewrite.java.migrate.jakarta.JavaxMigrationToJakarta | org.openrewrite.recipe:rewrite-migrate-java | MSAL | the standalone namespace move
boot 3.0, boot 3.1, boot 3.2, boot 3.3, boot 3.4, boot 3.5, boot 3, boot3, boot 2 to 3 | org.openrewrite.java.spring.boot3.UpgradeSpringBoot_3_<minor> (3_0 .. 3_5) | org.openrewrite.recipe:rewrite-spring | MSAL | the highest minor chains the lower ones, JDK 17, Framework 6, Security 6, Hibernate 6
boot 4.0, boot 4, boot4, boot 3.x to 4.0 | org.openrewrite.java.spring.boot4.UpgradeSpringBoot_4_0 | org.openrewrite.recipe:rewrite-spring | MSAL | chains Framework 7, Security 7, Hibernate 7.1, Jackson 3, Testcontainers 2, modular starters, @MockitoBean
boot 4.1, boot 4.2 | io.moderne.java.spring.boot4.UpgradeSpringBoot_4_1 / _4_2 | io.moderne.recipe:rewrite-spring | Moderne subscription only |
framework 6.0, framework 6.1, framework 6.2, framework 7.0, spring framework only | org.openrewrite.java.spring.framework.UpgradeSpringFramework_6_0 .. _6_2, _7_0 | org.openrewrite.recipe:rewrite-spring | MSAL |
security 5, security 6.0, security 6.1, security 6.2, security 6.3, security 6.4, security 6.5, security 7.0, spring security | org.openrewrite.java.spring.security5.WebSecurityConfigurerAdapter, security6.UpgradeSpringSecurity_6_0 .. _6_5, security7.UpgradeSpringSecurity_7_0 (all under org.openrewrite.java.spring) | org.openrewrite.recipe:rewrite-spring | MSAL |
hibernate 6.0, hibernate 6.1, hibernate 6.2, hibernate 6.3, hibernate 6.4, hibernate 6.5, hibernate 6.6, hibernate 7.0, hibernate 7.1, hibernate 7.2, hibernate 6, hibernate 7, hibernate 5 to 6 | org.openrewrite.hibernate.MigrateToHibernate60 .. 66, 70, 71, 72 | org.openrewrite.recipe:rewrite-hibernate | MSAL |
jackson 3, jackson3, jackson 2 to 3 | org.openrewrite.java.jackson.UpgradeJackson_2_3 | org.openrewrite.recipe:rewrite-jackson | Apache 2.0 | comes with Boot 4
repo bundle, rewrite.yml, local | com.example.<Name> from rewrite.yml | the artifacts its sub-recipes need | | list the names with: grep -n "^name:" rewrite.yml
```

## Framework and library migrations
```
junit4, junit 4, junit 4 to 5 | org.openrewrite.java.testing.junit5.JUnit4to5Migration | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL |
junit5, junit 5, junit6, junit 6, junit 5 to 6 | org.openrewrite.java.testing.junit6.JUnit5to6Migration | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL | needs JDK 17 or later
junit5 best practices, junit 5 best practices | org.openrewrite.java.testing.junit5.JUnit5BestPractices | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL | after the 4 to 5 migration
mockito, mockito 1/2/3/4 to 5 | org.openrewrite.java.testing.mockito.Mockito1to5Migration | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL |
hamcrest, hamcrest to assertj | org.openrewrite.java.testing.hamcrest.MigrateHamcrestToAssertJ | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL |
assertj, junit assertions to assertj | org.openrewrite.java.testing.assertj.JUnitToAssertj | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL | umbrella recipe: org.openrewrite.java.testing.assertj.Assertj
testcontainers, testcontainers 1 to 2 and hygiene | org.openrewrite.java.testing.testcontainers.TestContainersBestPractices | org.openrewrite.recipe:rewrite-testing-frameworks | MSAL |
log4j, log4j1, log4j 1.x to slf4j | org.openrewrite.java.logging.slf4j.Log4jToSlf4j | org.openrewrite.recipe:rewrite-logging-frameworks | MSAL |
log4j, log4j2, log4j 2.x to slf4j | org.openrewrite.java.logging.slf4j.Log4j2ToSlf4j1 | org.openrewrite.recipe:rewrite-logging-frameworks | MSAL |
jul, java.util.logging, commons-logging, jboss logging, to slf4j | org.openrewrite.java.logging.slf4j.JulToSlf4j, CommonsLogging1ToSlf4j1, JBossLoggingToSlf4j | org.openrewrite.recipe:rewrite-logging-frameworks | MSAL |
slf4j hygiene, system.out to logger | org.openrewrite.java.logging.slf4j.Slf4jBestPractices, org.openrewrite.java.logging.SystemPrintToLogging | org.openrewrite.recipe:rewrite-logging-frameworks | MSAL |
guava, guava to jdk | org.openrewrite.java.migrate.guava.NoGuava (also NoGuavaJava11, NoGuavaJava21) | org.openrewrite.recipe:rewrite-migrate-java | MSAL |
lombok hygiene | org.openrewrite.java.migrate.lombok.LombokBestPractices | org.openrewrite.recipe:rewrite-migrate-java | MSAL |
joda, joda-time, joda to java.time | org.openrewrite.java.joda.time.NoJodaTime | org.openrewrite.recipe:rewrite-joda | MSAL |
httpclient, apache httpclient 4 to 5 | org.openrewrite.apache.httpclient5.UpgradeApacheHttpClient_5 | org.openrewrite.recipe:rewrite-apache | MSAL |
spring xml config, requestmapping shortcuts, spring leaf recipes | org.openrewrite.java.spring.* leaf recipes | org.openrewrite.recipe:rewrite-spring | MSAL |
quarkus version hops, quarkus 3, quarkus 4 | org.openrewrite.quarkus.MigrateToQuarkus_v3_<x>_0, _v4_0_0 | org.openrewrite.recipe:rewrite-third-party | Apache 2.0 |
micronaut 2 to 3 to 4 to 5 | org.openrewrite.java.micronaut.Micronaut3to4Migration etc. | org.openrewrite.recipe:rewrite-micronaut | Apache 2.0 |
spring to quarkus, spring to micronaut | no composite exists | | | a manual, strangler-style migration; leaf recipes (ChangeType, ChangePackage) do the mechanical part
cleanup afterwards, unused imports | org.openrewrite.java.RemoveUnusedImports, org.openrewrite.staticanalysis.CodeCleanup | none (core), org.openrewrite.recipe:rewrite-static-analysis | Apache 2.0, MSAL |
leaf recipes, no composite, own bundle | ChangeType, ChangeMethodName, ChangePackage, AddDependency, RemoveDependency, ReplaceConstant | | | compose them in rewrite.yml: a 20-line bundle beats 200 hand edits and is reviewable
```

## Known residue after an upgrade
```
fix | package javax does not exist (after the Jakarta move) | a dependency is still on the old namespace | bump that dependency
fix | sun.misc, javax.xml.bind, javax.annotation, Nashorn, SecurityManager, Thread.stop | the API was removed from the JDK | add the standard replacement dependency (jakarta.xml.bind-api plus a runtime) or rewrite the call; record each in the report
fix | InaccessibleObjectException, reflection at runtime | the library reaches into JDK internals | upgrade the library; where --add-opens is unavoidable it goes in tasks.test { jvmArgs(...) } (Maven: surefire argLine)
fix | WebSecurityConfigurerAdapter, antMatchers, authorizeRequests | Spring Security API removed (antMatchers -> requestMatchers, authorizeRequests -> authorizeHttpRequests) | run the security5.WebSecurityConfigurerAdapter and security6.UpgradeSpringSecurity_6_x recipes first, then hand-fix what remains in the lambda DSL
fix | Spring Boot property renames | properties were renamed between versions | the SpringBootProperties_<version> recipes inside the composite handle the known renames; then add runtimeOnly("org.springframework.boot:spring-boot-properties-migrator") (Maven: runtime scope) once, start the app or an @SpringBootTest, read its startup report, apply the rest, and remove the migrator
fix | Hibernate 6: @Type string names, sequence allocation defaults, boolean and instant mapping | behaviour changes that still compile | list them under risks even when they compile
fix | Jackson, Mockito, JUnit platform version mismatch | versions older than the new BOM expects | align to the versions the new BOM manages; remove explicit overrides that are now older than the BOM
```
