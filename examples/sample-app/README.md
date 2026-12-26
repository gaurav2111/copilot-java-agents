# sample-app

Throwaway Gradle multi-project used to test the Copilot agent pack
(https://github.com/gaurav2111/copilot-java-agents). Every flaw is deliberate:

| Where | Flaw | Agent that targets it |
|---|---|---|
| `gradle/libs.versions.toml` | Spring Boot 2.7.18 (snakeyaml 1.30, jackson-databind 2.13.5), commons-text 1.9, guava 30.1-jre; see `findings.csv` | security-fixer (`/fix-cves findings.csv \| all \| HIGH`) |
| `order-service/.../OrderService.java` | `javax.annotation.PostConstruct` | upgrader / migrator |
| `legacy-reports` | JUnit 4 + Hamcrest tests | migrator (`/migrate legacy-reports \| junit4 \| junit5`) |
| `order-service/.../PricingEngine.java`, `OrderController.java` | no tests | test-engineer (`/raise-coverage order-service \| 75 \| 4`) |
| `OrderService`, `InMemoryInventoryClient`, `ReportFormatter`, `application.yml`, `log-export.csv` | concatenated and entry/exit logs, INFO in a loop with an email, `System.out`, an error without its cause, framework packages at DEBUG, and a fake log-sink export | log-engineer (`/fix-logs order-service \| log-export.csv \| 0.50`, then `/add-logs order-service \| OrderController`) |
| `build.gradle.kts` | Java 17 bytecode, no toolchain | upgrader (`/upgrade-java order-service \| 21`) |

`.agent-work/2026-10-17-upgrade-order-service-java21/` is the record of a finished Java 17 -> 21 run (facts, decisions,
plan, issues, report), kept as an example of what a task leaves behind; the build file is back at the baseline.

In a command of the table `\|` stands for `|`; select the agent in the picker first.

Build: `./gradlew build` (first run online). Scripts: see `../../TESTING.md`, stage 2.
